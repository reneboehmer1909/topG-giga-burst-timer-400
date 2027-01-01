-- Aim beam: a tall beam that stands on the ground where the burst leader looks, for everyone in the
-- group to see where the burst goes. The leader sets when it shows (with the call or only in the last
-- seconds before the hit, and how long after), its width, height and color, and can also switch it on
-- with a key at any time.
--
-- Where the leader looks is worked out on the leader's PC: the line from the camera through the
-- crosshair, met with the ground taken to be as high as the leader's feet (the same estimate as for
-- the area frames; only exact on flat ground), at most a set distance away. That place travels as a
-- world position, so the beam stands still for everyone while the leader moves on.
-- The addon RallyPointer finds the place under the crosshair the same way; it then shares it as the
-- game's rally point, which only the group's crown can set. Here it travels in the addon's own message.
local DK = DKPerfect
local EM, WM = EVENT_MANAGER, WINDOW_MANAGER
local max, min, sqrt, floor, abs = math.max, math.min, math.sqrt, math.floor, math.abs

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
-- LibGroupBroadcast writes the number of a protocol with 9 bits: 511 is the highest there is.
local PROTOCOL_ID, PROTOCOL_NAME = 496, "DKPerfectAim"
-- What the game reports to the wearer when their Dark Convergence triggers ("effect gained" with me
-- as the source): the ability the proc trackers Cooldowns and ExoYs Proc Set Timer watch for this set.
local CONVERGENCE = 159388
local ART = DK.addon .. "/art/"
local HALF_PI = math.pi / 2
local DEEP = 3                  -- metres the beam reaches below the leader's feet, for sloping ground
local LIFT = 0.15               -- metres the ring lies above that height
local MOVED = 150               -- cm the place has to move before the group is told again
local KEY_MS = 30000            -- the longest the key keeps the beam on

local protocol                  -- nil if LibGroupBroadcast is missing
local world, camera
local beam, core, ring          -- the pictures: the beam, its bright middle, the ring on the ground
local told = {}                 -- leader's name -> { x, y, z, ends, color, width, height }
local mine                      -- as leader, while my beam is on: { x, y, z, ends }
local burst                     -- my last called burst: when it lands
local keyUntil = 0              -- switched on with the key until then
local keyFixed = false          -- put down with the key: it stays where it is
local keyDownAt, keyWasOn       -- while the key is held: since when, and whether the beam was on before
local HOLD_MS = 350             -- holding the key longer than this is aiming, shorter is a tap
local setUntil = 0              -- my Dark Convergence triggered: on until then
local preview = 0               -- /topg test
local sent                      -- what the group last heard from me: { x, y, z, ends }
local queued                    -- since when a message waits in LibGroupBroadcast
-- Since 2.24.0 the leader sets the radius of the ring at the foot of the beam and can switch the ring
-- off. The fields of the message cannot change any more, so these choices ride on a message without
-- time left, in its color field: 1 + (1 if the ring is on) + 2 * the radius in half metres.
-- To 2.23.0 that is "no beam", which is true in that moment: it is only sent while no beam is on.
local opts = {}                 -- leader's name -> { ring = true or false, radius = metres }
local optSent                   -- the number my group last heard; nil: nothing yet
local optQueued                 -- { since, code }: that message waits in LibGroupBroadcast
local shown                     -- where the beam is drawn right now: { x, y, z }
local drawnAt = 0

local function NewTexture(file)
    local t = WM:CreateControl(nil, world, CT_TEXTURE)
    t:Create3DRenderSpace()
    t:SetTexture(ART .. file)
    t:SetDrawLevel(4)
    t:Set3DRenderSpaceUsesDepthBuffer(false)    -- always seen, also through a hill or a wall
    t:SetHidden(true)
    return t
end

function DK.BuildAim()
    world = WM:CreateTopLevelWindow(DK.name .. "AimWorld")
    world:Create3DRenderSpace()
    world:SetDrawTier(DT_LOW)
    world:SetDrawLayer(DL_BACKGROUND)
    world:SetDrawLevel(0)
    camera = WM:CreateTopLevelWindow(DK.name .. "AimCamera")
    camera:Create3DRenderSpace()
    beam, core = NewTexture("beam.dds"), NewTexture("beam.dds")
    ring = { NewTexture("ring.dds"), NewTexture("ring.dds") }
    DK.ui.aimBeam, DK.ui.aimCore, DK.ui.aimRing = beam, core, ring
    EM:RegisterForEvent(DK.name .. "Aim", EVENT_PLAYER_ACTIVATED, function() told, opts, shown = {}, {}, nil end)
    EM:RegisterForEvent(DK.name .. "AimDC", EVENT_COMBAT_EVENT, DK.OnOwnConvergence)
    EM:AddFilterForEvent(DK.name .. "AimDC", EVENT_COMBAT_EVENT, REGISTER_FILTER_ABILITY_ID, CONVERGENCE,
        REGISTER_FILTER_SOURCE_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_PLAYER)
end

-- My own Dark Convergence triggered: the beam marks the place for the group.
function DK.OnOwnConvergence(_, result, isError, _, _, _, _, _, _, _, _, _, _, _, _, _, abilityId)
    if isError or abilityId ~= CONVERGENCE or not DK.sv.aimDC then return end
    if result ~= ACTION_RESULT_EFFECT_GAINED and result ~= ACTION_RESULT_EFFECT_GAINED_DURATION then return end
    local now = GetGameTimeMilliseconds()
    -- The game reports one trigger more than once.
    if setUntil - now > DK.sv.aimDCSecs * 1000 - 1000 then return end
    setUntil = now + DK.sv.aimDCSecs * 1000
    mine = nil          -- it stands where I look in this moment
end

-- The place on the ground I look at, as a world position.
local function AimPoint()
    local _, wx, wy, wz = GetUnitRawWorldPosition("player")
    local px, py, pz = WorldPositionToGuiRender3DPosition(wx, wy, wz)
    Set3DRenderSpaceToCurrentCamera(camera:GetName())
    local ox, oy, oz = camera:Get3DRenderSpaceOrigin()
    local fx, fy, fz = camera:Get3DRenderSpaceForward()
    local far = DK.sv.aimRange
    local flat = sqrt(fx * fx + fz * fz)
    local hx, hz = 0, 1
    if flat > 0.001 then hx, hz = fx / flat, fz / flat end
    local cx, cz
    if fy < -0.02 then
        -- Where the line from the camera through the crosshair meets the height of my feet.
        local t = (py - oy) / fy
        cx, cz = ox + fx * t, oz + fz * t
        local dx, dz = cx - px, cz - pz
        local d = sqrt(dx * dx + dz * dz)
        if d > far and d > 0 then cx, cz = px + dx / d * far, pz + dz / d * far end
    else
        cx, cz = px + hx * far, pz + hz * far       -- looking up: as far as the beam may go
    end
    local x, _, z = GuiRender3DPositionToWorldPosition(cx, py, cz)
    return x, wy, z
end

-- As the one who calls: should my beam be on right now, and until when? The second value: it stays
-- where it first stood.
local function Wanted(now)
    if preview > now then return preview end
    if IsUnitGrouped("player") and not DK.IsLeader() then keyUntil, burst, setUntil = 0, nil, 0 return nil end
    if keyUntil > now then return keyUntil, keyFixed and not keyDownAt end
    -- The set pulls to the place where it triggered, so there the beam does not follow my view.
    if setUntil > now then return setUntil, true end
    local sv = DK.sv
    local c = DK.GetCombo()
    if c and c.called and not c.follow and not c.practice then burst = c.impact end
    if not burst or not sv.aimOn then return nil end
    local ends = burst + sv.aimAfter * 1000
    if now > ends then burst = nil return nil end
    -- 0: from the call on. Otherwise only in the last seconds before the hit.
    if sv.aimBefore > 0 and now < burst - sv.aimBefore * 1000 then return nil end
    return ends
end

local function CanSend()
    return protocol ~= nil and IsUnitGrouped("player") and DK.IsLeader() and not (protocol.IsEnabled and not protocol:IsEnabled())
end

local function Color15(c)
    return floor(c[1] * 31 + 0.5) * 1024 + floor(c[2] * 31 + 0.5) * 32 + floor(c[3] * 31 + 0.5)
end

-- The group hears where the beam stands when it appears, when it has moved and when it goes early.
-- The message says how long the beam still stays, so it is written again every frame while it waits.
local function Share(now, ends)
    if queued and (DK.sentNow or now - queued.since > 3000) then
        sent, queued = queued.what, nil
    end
    if preview > now then queued = nil return end
    if not CanSend() then sent, queued = nil, nil return end
    local sv = DK.sv
    if mine then
        local moved = not sent or sent.off or abs(mine.x - sent.x) > MOVED or abs(mine.z - sent.z) > MOVED or abs(ends - sent.ends) > 300
        if not (queued or moved) then return end
        local left = ends - now - GetLatency()
        if left < 100 then queued = nil return end
        local ok = protocol:Send({ x = mine.x, y = mine.y, z = mine.z, left = left, color = Color15(sv.aimColor),
                                   width = floor(sv.aimWidth * 4 + 0.5), height = floor(sv.aimHeight / 5 + 0.5) })
        if ok then
            queued = queued or { since = now }
            queued.what = { x = mine.x, y = mine.y, z = mine.z, ends = ends }
        end
    elseif sent and not sent.off and now < sent.ends - 300 or queued and queued.what.off then
        -- Switched off before the time the group was told.
        if protocol:Send({ x = 0, y = 0, z = 0, left = 0, color = 0, width = 2, height = 2 }) then
            queued = queued or { since = now }
            queued.what = { off = true, x = 0, z = 0, ends = 0 }
        end
    elseif sent and now >= sent.ends then
        sent = nil
    end
end

-- Someone is new in the group or has reloaded: they have to hear about my ring.
function DK.AimAgain() optSent = nil end

-- The group hears the radius of my ring and whether it is shown: once, when that changes and when
-- someone new has to know.
local function ShareOptions(now)
    if optQueued and (DK.sentNow or now - optQueued.since > 3000) then
        if DK.sentNow then optSent = optQueued.code end
        optQueued = nil
    end
    -- Not while a beam is on or about to be told: this message would take it away.
    if mine or queued or preview > now or not CanSend() then optQueued = nil return end
    local code = 1 + (DK.sv.aimRing and 1 or 0) + 2 * floor(DK.sv.aimRadius * 2 + 0.5)
    if code == optSent then return end
    if protocol:Send({ x = 0, y = 0, z = 0, left = 0, color = code, width = 2, height = 2 }) then
        optQueued = optQueued or { since = now }
        optQueued.code = code
    end
end

local function OnAim(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    local name = GetUnitDisplayName(tag)
    if data.left <= 0 then
        if data.color >= 1 then
            local v = data.color - 1
            opts[name] = { ring = v % 2 == 1, radius = max(1, floor(v / 2) / 2) }
        else
            told[name] = nil
        end
        return
    end
    local c = data.color
    told[name] = {
        x = data.x, y = data.y, z = data.z, ends = GetGameTimeMilliseconds() + data.left,
        color = { floor(c / 1024) / 31, floor(c / 32) % 32 / 31, c % 32 / 31 },
        width = max(0.5, data.width / 4), height = max(10, data.height * 5),
    }
end
DK.OnAimData = OnAim

local function Hide()
    if not shown then return end
    shown = nil
    beam:SetHidden(true)
    core:SetHidden(true)
    for _, t in ipairs(ring) do t:SetHidden(true) end
end

-- How high the ground is at a place. The game does not tell an addon the height of the ground, only
-- where players stand: so it is the height of the feet of whoever stands nearest to the place, me or
-- a group member, within reach (cm). If nobody does, the height the leader stood at (y).
local function GroundY(x, z, y, reach)
    local best, nearest = y, reach * reach
    local function Try(tag)
        local _, ux, uy, uz = GetUnitRawWorldPosition(tag)
        if not ux or (ux == 0 and uz == 0) then return end
        local d = (ux - x) ^ 2 + (uz - z) ^ 2
        if d <= nearest then best, nearest = uy, d end
    end
    Try("player")
    if IsUnitGrouped("player") then
        local zone = GetUnitZoneIndex("player")
        for i = 1, GetGroupSize() do
            local tag = GetGroupUnitTagByIndex(i)
            if tag and IsUnitOnline(tag) and GetUnitZoneIndex(tag) == zone then Try(tag) end
        end
    end
    return best
end

-- at: { x, y, z } in the world. The beam glides to a new place instead of jumping.
local function Draw(now, at, color, width, height, withRing, radius)
    local step = min(1, max(0, now - drawnAt) / 120)
    drawnAt = now
    local ground = GroundY(at.x, at.z, at.y, max(800, radius * 150))
    if not shown then shown = { x = at.x, y = ground, z = at.z }
    else
        shown.x, shown.y, shown.z = shown.x + (at.x - shown.x) * step, shown.y + (ground - shown.y) * step, shown.z + (at.z - shown.z) * step
    end
    local x, y, z = WorldPositionToGuiRender3DPosition(shown.x, shown.y, shown.z)
    local heading = GetPlayerCameraHeading()
    if heading > math.pi then heading = heading - 2 * math.pi end
    -- It pulses, so that it is found at once.
    local pulse = 0.75 + 0.25 * math.sin(now / 130)
    for n, t in ipairs({ beam, core }) do
        t:Set3DLocalDimensions(n == 1 and width or width * 0.3, height + DEEP)
        t:Set3DRenderSpaceOrigin(x, y + (height - DEEP) / 2, z)
        t:Set3DRenderSpaceOrientation(0, heading, 0)
        if n == 1 then t:SetColor(color[1], color[2], color[3], pulse) else t:SetColor(1, 1, 1, 0.55 * pulse) end
        t:SetHidden(false)
    end
    local size = radius * 2
    for n, t in ipairs(ring) do
        t:Set3DLocalDimensions(size, size)
        t:Set3DRenderSpaceOrigin(x, y + LIFT, z)
        t:Set3DRenderSpaceOrientation(n == 1 and -HALF_PI or HALF_PI, 0, 0)
        t:SetColor(color[1], color[2], color[3], 1)
        t:SetHidden(not withRing)
    end
end

-- The key and /topg aim: the beam on until the key is pressed again, half a minute at most.
function DK.ToggleAim()
    local now = GetGameTimeMilliseconds()
    if IsUnitGrouped("player") and not DK.IsLeader() then
        DK.Notice("Only the burst leader shows the aim beam. Type /topg lead to take the lead.")
        return
    end
    if keyUntil > now then
        keyUntil = 0
        DK.Notice("Aim beam off.")
    else
        keyUntil, keyFixed = now + KEY_MS, false
        DK.Notice("Aim beam on: it stands where you look" .. (IsUnitGrouped("player") and ", for everyone in your group" or "") .. ". Press again to switch it off.")
    end
end

-- The key. A tap switches the beam on or off. Holding it aims: the beam follows my view while the key
-- is down and is put down where I look when I let go.
function DK.AimKey(down)
    local now = GetGameTimeMilliseconds()
    if down then
        if IsUnitGrouped("player") and not DK.IsLeader() then DK.ToggleAim() return end
        keyDownAt, keyWasOn = now, keyUntil > now
        if not keyWasOn then DK.ToggleAim() end
    elseif keyDownAt then
        local held = now - keyDownAt
        keyDownAt = nil
        if held >= HOLD_MS then
            keyUntil, keyFixed = now + KEY_MS, true
        elseif keyWasOn then
            DK.ToggleAim()
        end
    end
end

-- /topg test: what the beam looks like, only for me.
function DK.AimPreview()
    preview = GetGameTimeMilliseconds() + 4000
end

function DK.UpdateAim(now)
    local sv = DK.sv
    local ends, fixed
    if not DK.moving then ends, fixed = Wanted(now) end
    if ends then
        -- While the key is held the beam is being aimed: it follows my view whatever is set.
        if not mine or keyDownAt or (sv.aimFollow and not fixed) then
            local x, y, z = AimPoint()
            mine = mine or {}
            mine.x, mine.y, mine.z = x, y, z
        end
    else
        mine = nil
    end
    Share(now, ends or 0)
    ShareOptions(now)

    if mine then
        Draw(now, mine, sv.aimColor, sv.aimWidth, sv.aimHeight, sv.aimRing, sv.aimRadius)
        return
    end
    -- As a member: the beam of my burst leader.
    local leader = sv.aimSee and not DK.moving and IsUnitGrouped("player") and DK.LeaderTag()
    local t = leader and not AreUnitsEqual(leader, "player") and told[GetUnitDisplayName(leader)]
    if t and now < t.ends and GetUnitZoneIndex(leader) == GetUnitZoneIndex("player") then
        -- A leader on 2.23.0 says nothing about the ring: then it is as wide as that version draws it.
        local o = opts[GetUnitDisplayName(leader)]
        local radius = o and o.radius or max(3, t.width * 3) / 2
        -- I stand inside the ring: for me the beam and the ring are green, I am in the target.
        local _, mx, _, mz = GetUnitRawWorldPosition("player")
        local inside = (mx - t.x) ^ 2 + (mz - t.z) ^ 2 <= (radius * 100) ^ 2
        Draw(now, t, inside and DK.color.good or t.color, t.width, t.height, not o or o.ring, radius)
    else
        Hide()
    end
end

function DK.InitAim(LGB, handler)
    local p = handler:DeclareProtocol(PROTOCOL_ID, PROTOCOL_NAME)
    p:AddField(LGB.CreateNumericField("x", { minValue = -8000000, maxValue = 8000000, precision = 25, trimValues = true }))
    p:AddField(LGB.CreateNumericField("y", { minValue = -100000, maxValue = 500000, precision = 25, trimValues = true }))
    p:AddField(LGB.CreateNumericField("z", { minValue = -8000000, maxValue = 8000000, precision = 25, trimValues = true }))
    p:AddField(LGB.CreateNumericField("left", { minValue = 0, maxValue = 60000, precision = 100, trimValues = true }))
    p:AddField(LGB.CreateNumericField("color", { minValue = 0, maxValue = 32767 }))
    p:AddField(LGB.CreateNumericField("width", { minValue = 2, maxValue = 20, trimValues = true }))
    p:AddField(LGB.CreateNumericField("height", { minValue = 2, maxValue = 20, trimValues = true }))
    p:OnData(OnAim)
    assert(p:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = true }), "aim beam protocol not accepted")
    protocol = p
end

ZO_CreateStringId("SI_BINDING_NAME_DKP_AIM_BEAM", "Aim beam where I look on or off (burst leader)")
