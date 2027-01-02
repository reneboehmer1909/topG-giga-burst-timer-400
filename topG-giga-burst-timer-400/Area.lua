-- Area frames: a green frame on the ground around the area of my own skills, with one switch per skill.
--
-- What the game tells an addon about a skill: its radius, the distance to the left and right of the
-- caster (then the area is a rectangle: radius long, twice that distance wide), its range and how long
-- it lasts. What it does not tell is where a skill that is aimed with the crosshair was put. So:
--   a rectangle  is drawn in front of me, in the direction I look            (exact)
--   a circle of a skill without range  is drawn around the place I stood     (exact)
--   a circle of a skill with range  is drawn where my crosshair meets the ground, taking the ground
--     to be as high as my feet                                               (an estimate)
-- The frame lies flat at the height of my feet; on a slope it does not follow the ground.
local DK = DKPerfect
local EM, WM = EVENT_MANAGER, WINDOW_MANAGER
local max, min, sqrt, floor = math.max, math.min, math.sqrt, math.floor

local ART = DK.addon .. "/art/"
local LIFT = 0.12               -- metres above my feet
local THICK = 0.18              -- thickness of the lines of a rectangle in metres
local MAX = 6                   -- frames at the same time
local FIRST_SLOT, LAST_SLOT = 3, 8
local BARS = { HOTBAR_CATEGORY_PRIMARY, HOTBAR_CATEGORY_BACKUP }
local HALF_PI = math.pi / 2

local world, camera

-- The stack ring: a ring on the ground around the burst leader that shows how close everyone has to
-- stay. The leader switches it on for the whole group and sets its radius.
-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local STACK_PROTOCOL_ID, STACK_PROTOCOL_NAME = 509, "DKPerfectStack"
local stackProtocol             -- nil if LibGroupBroadcast is missing
local stackRing                 -- its two pictures
local stackTold = {}            -- leader's name -> the radius in metres they switched on
local stackSent                 -- what the group last heard from me as leader (0 = off)
local stackCheckedAt = -1e9
local frames = {}               -- the frames on the ground: { ends, lines = { 8 textures }, rings = { 2 textures } }
local skills, skillsAt = nil, -1e9

local function Clean(name) return name and name ~= "" and zo_strformat("<<1>>", name) or "" end

local function Meters(n)
    return n == floor(n) and tostring(n) or string.format("%.1f", n)
end

-- The area of a skill: nil if it has none.
--   kind "box": radius metres long and width metres wide, in front of me
--   kind "ring": a circle of radius metres around me
--   kind "aim": a circle of radius metres where I aim, at most range metres away
function DK.AreaOf(id)
    local radius = id and id > 0 and GetAbilityRadius(id) or 0
    if not radius or radius <= 0 then return nil end
    local half = GetAbilityAngleDistance(id) or 0
    local _, far = GetAbilityRange(id)
    local a = { radius = radius / 100, range = (far or 0) / 100 }
    if half > 0 then
        a.kind, a.width = "box", half * 2 / 100
        a.text = Meters(a.radius) .. " x " .. Meters(a.width) .. " m in front of you"
    elseif a.range > 0 then
        a.kind = "aim"
        a.text = "circle of " .. Meters(a.radius) .. " m where you aim (estimated)"
    else
        a.kind = "ring"
        a.text = "circle of " .. Meters(a.radius) .. " m around you"
    end
    return a
end

-- The skills on my two bars that have an area, in the order of the bars; after them the skills that
-- have a switch switched on but are not on the bars right now, so that they can be seen and switched off.
function DK.AreaSkills()
    local now = GetGameTimeMilliseconds()
    if skills and now - skillsAt < 500 then return skills end
    skills, skillsAt = {}, now
    local seen = {}
    for _, cat in ipairs(BARS) do
        for slot = FIRST_SLOT, LAST_SLOT do
            local id = DK.SlotAbilityId(slot, cat)
            local name = id and id > 0 and Clean(GetAbilityName(id)) or ""
            local area = name ~= "" and not seen[name] and DK.AreaOf(id)
            if area then
                seen[name] = true
                skills[#skills + 1] = { name = name, id = id, area = area, label = name .. "  -  " .. area.text }
            end
        end
    end
    local others = {}
    for name, on in pairs(DK.sv.area or {}) do
        if on and not seen[name] then others[#others + 1] = name end
    end
    table.sort(others)
    for _, name in ipairs(others) do
        skills[#skills + 1] = { name = name, label = name .. "  -  not on your bars right now" }
    end
    return skills
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local function NewTexture(file)
    local t = WM:CreateControl(nil, world, CT_TEXTURE)
    t:Create3DRenderSpace()
    t:SetTexture(ART .. file)
    t:SetDrawLevel(2)
    t:Set3DRenderSpaceUsesDepthBuffer(false)    -- the frame is always seen, also through a hill
    t:SetHidden(true)
    return t
end

function DK.BuildArea()
    -- A top level window with a 3D render space and nothing else, like the one of the leader's beam.
    world = DK.NewWorld(DK.name .. "AreaWorld")
    world:SetDrawTier(DT_LOW)
    world:SetDrawLayer(DL_BACKGROUND)
    world:SetDrawLevel(0)
    camera = DK.NewWorld(DK.name .. "AreaCamera")
    DK.ui.areaFrames = frames
    stackRing = { NewTexture("ring.dds"), NewTexture("ring.dds") }
    DK.ui.stackRing = stackRing
    EM:RegisterForEvent(DK.name .. "Area", EVENT_ACTION_SLOT_ABILITY_USED, DK.OnAreaCast)
    EM:RegisterForEvent(DK.name .. "Area", EVENT_PLAYER_ACTIVATED, function()
        for _, f in ipairs(frames) do f.ends = 0 end
    end)
end

-- A picture lying flat on the ground. Every picture is there twice, facing up and facing down, so
-- that it is seen whichever side the game draws.
local function Lay(pair, x, y, z, w, h, yaw, c)
    for n, t in ipairs(pair) do
        t:Set3DLocalDimensions(w, h)
        t:Set3DRenderSpaceOrigin(x, y, z)
        t:Set3DRenderSpaceOrientation(n == 1 and -HALF_PI or HALF_PI, yaw, 0)
        t:SetColor(c[1], c[2], c[3], 0.95)
        t:SetHidden(false)
    end
end

-- A skill has one frame: using it again moves its frame.
local function Frame(now, name)
    local oldest
    if name then
        for _, f in ipairs(frames) do
            if f.name == name and f.ends > now then return f end
        end
    end
    for _, f in ipairs(frames) do
        if f.ends <= now then return f end
        if not oldest or f.ends < oldest.ends then oldest = f end
    end
    if #frames < MAX then
        local f = { ends = 0, lines = {}, rings = { NewTexture("ring.dds"), NewTexture("ring.dds") } }
        for i = 1, 8 do f.lines[i] = NewTexture("line.dds") end
        frames[#frames + 1] = f
        return f
    end
    return oldest
end

-- Puts a frame on the ground for this area, from now for ms. With the skill's name and follow, the
-- frame then goes by the skill's effect on me (see Follow).
function DK.ShowArea(area, ms, name, follow)
    local now = GetGameTimeMilliseconds()
    local _, wx, wy, wz = GetUnitRawWorldPosition("player")
    local px, py, pz = WorldPositionToGuiRender3DPosition(wx, wy, wz)
    -- Where the camera is and where it looks: that is where my crosshair points.
    Set3DRenderSpaceToCurrentCamera(camera:GetName())
    local ox, oy, oz = camera:Get3DRenderSpaceOrigin()
    local fx, fy, fz = camera:Get3DRenderSpaceForward()
    local flat = sqrt(fx * fx + fz * fz)
    local hx, hz = 0, 1
    if flat > 0.001 then hx, hz = fx / flat, fz / flat end      -- the direction I look, on the ground
    local rx, rz = hz, -hx                                      -- and to the side
    -- A picture that is turned by the camera's heading has its width across my view and its height
    -- along it: that is how the beam over the leader faces the camera.
    local yaw = GetPlayerCameraHeading()
    if yaw > math.pi then yaw = yaw - 2 * math.pi end
    local y = py + LIFT
    local c = DK.Tint("Area", "good")

    local f = Frame(now, name)
    for _, t in ipairs(f.lines) do t:SetHidden(true) end
    for _, t in ipairs(f.rings) do t:SetHidden(true) end
    f.ends, f.kind = now + ms, area.kind
    f.name, f.cast, f.follow, f.bound, f.looked = name, now, follow and name ~= nil, false, now
    if area.kind == "box" then
        local long, wide = area.radius, area.width
        local cx, cz = px + hx * long / 2, pz + hz * long / 2
        f.x, f.z, f.w, f.h = cx, cz, wide, long
        -- near and far line, then the two sides
        Lay({ f.lines[1], f.lines[2] }, px, y, pz, wide + THICK, THICK, yaw, c)
        Lay({ f.lines[3], f.lines[4] }, px + hx * long, y, pz + hz * long, wide + THICK, THICK, yaw, c)
        Lay({ f.lines[5], f.lines[6] }, cx + rx * wide / 2, y, cz + rz * wide / 2, THICK, long, yaw, c)
        Lay({ f.lines[7], f.lines[8] }, cx - rx * wide / 2, y, cz - rz * wide / 2, THICK, long, yaw, c)
    else
        local cx, cz = px, pz
        if area.kind == "aim" then
            -- Where the line from the camera through the crosshair meets the height of my feet.
            local far = area.range
            if fy < -0.02 then
                local t = (py - oy) / fy
                cx, cz = ox + fx * t, oz + fz * t
                local dx, dz = cx - px, cz - pz
                local d = sqrt(dx * dx + dz * dz)
                if d > far and d > 0 then cx, cz = px + dx / d * far, pz + dz / d * far end
            else
                cx, cz = px + hx * far, pz + hz * far       -- looking up: as far as the skill reaches
            end
        end
        f.x, f.z, f.w, f.h = cx, cz, area.radius * 2, area.radius * 2
        Lay(f.rings, cx, y, cz, area.radius * 2, area.radius * 2, yaw, c)
    end
    return f
end

-- When my own effect of this skill, begun with this use of it, ends (ms), or nil if there is none.
local function EffectEnd(name, castAt)
    local best
    for i = 1, GetNumBuffs("player") do
        local buff, began, ends, _, _, _, _, _, _, _, _, _, mine = GetUnitBuffInfo("player", i)
        if mine and began and ends and ends > began and began * 1000 >= castAt - 1500 and Clean(buff) == name then
            if not best or ends > best then best = ends end
        end
    end
    return best and best * 1000
end

-- The frame is bound to the skill's time: while the skill's effect runs on me the frame ends with it,
-- also when the effect lasts longer than the skill's text says or ends early. A skill that puts no
-- effect on me keeps the time from its text.
local function Follow(f, now)
    if now - f.looked < 200 then return end
    f.looked = now
    local ends = EffectEnd(f.name, f.cast)
    if ends then
        f.bound, f.ends = true, min(ends, f.cast + 60000)
    elseif f.bound then
        f.ends = now
    end
end

-- The middle of the area of a skill I use in this moment, as a world position; nil if the skill has
-- no area. A circle around me: where I stand. A rectangle in front of me: its middle. A circle I aim:
-- where my crosshair meets the ground, at most as far as the skill reaches (an estimate, as for the frame).
function DK.AreaCenter(id)
    local area = DK.AreaOf(id)
    if not area then return nil end
    local _, wx, wy, wz = GetUnitRawWorldPosition("player")
    local px, py, pz = WorldPositionToGuiRender3DPosition(wx, wy, wz)
    Set3DRenderSpaceToCurrentCamera(camera:GetName())
    local ox, oy, oz = camera:Get3DRenderSpaceOrigin()
    local fx, fy, fz = camera:Get3DRenderSpaceForward()
    local flat = sqrt(fx * fx + fz * fz)
    local hx, hz = 0, 1
    if flat > 0.001 then hx, hz = fx / flat, fz / flat end
    local cx, cz = px, pz
    if area.kind == "box" then
        cx, cz = px + hx * area.radius / 2, pz + hz * area.radius / 2
    elseif area.kind == "aim" then
        local far = area.range
        if fy < -0.02 then
            local t = (py - oy) / fy
            cx, cz = ox + fx * t, oz + fz * t
            local dx, dz = cx - px, cz - pz
            local d = sqrt(dx * dx + dz * dz)
            if d > far and d > 0 then cx, cz = px + dx / d * far, pz + dz / d * far end
        else
            cx, cz = px + hx * far, pz + hz * far
        end
    end
    local x, _, z = GuiRender3DPositionToWorldPosition(cx, py, cz)
    return x, wy, z
end

-- I used a skill: if its switch is on, its area gets a frame - for as long as the skill lasts, or
-- for the fixed seconds set in the menu.
function DK.OnAreaCast(_, slot)
    if not slot or slot < FIRST_SLOT or slot > LAST_SLOT then return end
    local on, all = DK.sv.area or {}, DK.sv.areaAll
    if not all and next(on) == nil then return end
    local id = DK.SlotAbilityId(slot, GetActiveHotbarCategory())
    local name = id and id > 0 and Clean(GetAbilityName(id)) or ""
    -- With "every skill" switched on no skill needs its own switch, also not one I slot later.
    if name == "" or not (all or on[name]) then return end
    local area = DK.AreaOf(id)
    if not area then return end
    if DK.sv.areaSkillTime then
        local ms = GetAbilityDuration(id) or 0
        DK.ShowArea(area, ms > 0 and min(ms, 60000) or 2000, name, true)
    else
        DK.ShowArea(area, max(1, DK.sv.areaFixed or 3) * 1000, name)
    end
end

-- /topg test: a rectangle in front of me and a circle around me, to see what a frame looks like.
function DK.AreaPreview()
    DK.ShowArea({ kind = "box", radius = 15, width = 6, range = 0 }, 4000)
    DK.ShowArea({ kind = "ring", radius = 5, range = 0 }, 4000)
end

---------------------------------------------------------------------------
-- The stack ring
---------------------------------------------------------------------------
-- Key, /topg stack and the switch in the settings. Only the burst leader's ring is shown to the group.
function DK.ToggleStack()
    if IsUnitGrouped("player") and not DK.IsLeader() then
        DK.Msg("Only the burst leader shows the stack ring. Type /topg lead to take over.")
        return
    end
    DK.sv.stackOn = not DK.sv.stackOn
    DK.Msg(DK.sv.stackOn and "Stack ring on: a ring of " .. DK.sv.stackRadius .. " m around you" .. (IsUnitGrouped("player") and ", for everyone in your group." or ".")
        or "Stack ring off.")
    if DK.RefreshSettings then DK.RefreshSettings() end
end

local function OnStack(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    stackTold[GetUnitDisplayName(tag)] = data.radius > 0 and data.radius or nil
end
DK.OnStackData = OnStack

-- Someone came out of a loading screen or reloaded: they have to hear about my ring again.
function DK.StackAgain() stackSent = nil end

-- As leader: tell the group when the ring is switched, when its radius changes and when someone joins.
local function ShareStack(now)
    if now - stackCheckedAt < 500 then return end
    stackCheckedAt = now
    if not DK.grouped then
        stackSent = nil
        if next(stackTold) then stackTold = {} end
        return
    end
    if not DK.IsLeader() then
        -- I lead no longer: my ring goes for the others.
        if stackSent and stackSent > 0 and stackProtocol and stackProtocol:Send({ radius = 0 }) then stackSent = nil end
        if stackSent == 0 then stackSent = nil end
        return
    end
    if not stackProtocol or (stackProtocol.IsEnabled and not stackProtocol:IsEnabled()) then return end
    local want = DK.sv.stackOn and DK.sv.stackRadius or 0
    if want ~= stackSent and (want > 0 or stackSent ~= nil) then
        if stackProtocol:Send({ radius = want }) then stackSent = want end
    end
end

local function DrawStack()
    local center, radius = nil, nil
    -- The colors are the leader's if the leader chose any, else the ones of my own Colors menu.
    local inside, outside = DK.sv.stackColorIn, DK.sv.stackColorOut
    if DK.sv.stackSee and not DK.moving then
        if DK.grouped then
            local leader = DK.LeaderTag()
            if leader then
                if DK.IsLeader() then radius = DK.sv.stackOn and DK.sv.stackRadius or nil
                else
                    local name = GetUnitDisplayName(leader)
                    radius = stackTold[name]
                    inside, outside = DK.StackColors(name)
                end
                if radius and DK.leaderHere and IsUnitOnline(leader) and not IsUnitDead(leader) then center = leader end
            end
        elseif DK.sv.stackOn then
            center, radius = "player", DK.sv.stackRadius        -- alone: my own ring, to look at it
        end
    end
    if not center then
        for _, t in ipairs(stackRing) do DK.Show3D(t, false) end
        return
    end
    local _, lx, ly, lz = GetUnitRawWorldPosition(center)
    local _, mx, _, mz = GetUnitRawWorldPosition("player")
    local away = sqrt((lx - mx) ^ 2 + (lz - mz) ^ 2) / 100
    local x, y, z = WorldPositionToGuiRender3DPosition(lx, ly, lz)
    -- Green while I am inside, gold when I am too far from the leader. The two pictures are only
    -- told what is new: the place while the leader moves, the colour when I step in or out.
    local c = away <= radius and (inside or DK.color.good) or (outside or DK.color.warn)
    for n, t in ipairs(stackRing) do
        DK.Look3D(t, radius * 2, radius * 2, c[1], c[2], c[3], 0.95)
        DK.Place3D(t, x, y + LIFT, z, n == 1 and -HALF_PI or HALF_PI, 0)
        DK.Show3D(t, true)
    end
end

function DK.InitArea(LGB, handler)
    local p = handler:DeclareProtocol(STACK_PROTOCOL_ID, STACK_PROTOCOL_NAME)
    p:AddField(LGB.CreateNumericField("radius", { minValue = 0, maxValue = 31, trimValues = true }))
    p:OnData(OnStack)
    assert(p:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = true }), "stack ring protocol not accepted")
    stackProtocol = p
    -- A new member should see the ring at once.
    EM:RegisterForEvent(DK.name .. "Stack", EVENT_GROUP_MEMBER_JOINED, function() stackSent = nil end)
end

function DK.UpdateArea(now)
    ShareStack(now)
    DrawStack()
    for _, f in ipairs(frames) do
        if f.follow and f.ends > now then Follow(f, now) end
        if f.ends > 0 and now >= f.ends then
            f.ends, f.follow = 0, false
            for _, t in ipairs(f.lines) do t:SetHidden(true) end
            for _, t in ipairs(f.rings) do t:SetHidden(true) end
        end
    end
end
