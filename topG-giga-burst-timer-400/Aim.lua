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
-- The same for Rush of Agony.
local AGONY = 159279
local FIRST_SLOT, LAST_SLOT = 3, 8
local ART = DK.addon .. "/art/"
local HALF_PI = math.pi / 2
local DEEP = 30                 -- metres a beam that the ground hides reaches below the feet, so that it
                                -- stands on the floor wherever the floor is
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
local auto = { ends = 0, place = "look" }   -- one of my sets or skills triggered the beam: on until then, and where
local lastArea                  -- the middle of the area of the last skill with an area I used: { x, y, z, ends }
local lastSet = {}              -- ability -> when that set last triggered
local burstLine = 1             -- whether my last called burst was burst 1 or 2
local skills, skillsAt = nil, -1e9
local preview = 0               -- /topg test
local sent                      -- what the group last heard from me: { x, y, z, ends }
local queued                    -- since when a message waits in LibGroupBroadcast
-- Since 2.24.0 the leader sets the radius of the ring at the foot of the beam and can switch the ring
-- off. The fields of the message cannot change any more, so these choices ride on a message without
-- time left, in its color field: 1 + (1 if the ring is on) + 2 * the radius in half metres.
-- To 2.23.0 that is "no beam", which is true in that moment: it is only sent while no beam is on.
-- Since 2.25.0 the same message carries the leader's colors for the stack ring, in fields that are
-- empty in it: y says which are set (25 * (1 for inside + 2 for outside)), x and z are the two
-- colors (25 * the color in 15 bits). 2.24.0 sends and reads none of this.
-- Since 2.26.0 its width and height carry more of the beam's look. width - 2: 1 = the ground and
-- walls hide it, 2 = it does not pulse, 4 = no bright middle. height - 2: how many steps of 5 % it
-- is more see-through. Older versions send 2 and 2: seen through everything, pulsing, with a middle,
-- fully opaque.
local opts = {}                 -- leader's name -> { ring = true or false, radius = metres, stackIn, stackOut = colors or nil }
local optSent                   -- the number my group last heard; nil: nothing yet
local optQueued                 -- { since, code }: that message waits in LibGroupBroadcast
local shown                     -- where the beam is drawn right now: { x, y, z }
local CAMERA = DK.name .. "AimCamera"
local out = {}                  -- LibGroupBroadcast packs a message at once and does not keep the table
local myLook = {}               -- how my own beam looks, for Draw
local groundTag, groundAt, groundFor = nil, -1e9, nil      -- who stands nearest to the beam, and since when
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
    world = DK.NewWorld(DK.name .. "AimWorld")
    world:SetDrawTier(DT_LOW)
    world:SetDrawLayer(DL_BACKGROUND)
    world:SetDrawLevel(0)
    camera = DK.NewWorld(CAMERA)
    beam, core = NewTexture("beam.dds"), NewTexture("beam.dds")
    ring = { NewTexture("ring.dds"), NewTexture("ring.dds") }
    DK.ui.aimBeam, DK.ui.aimCore, DK.ui.aimRing = beam, core, ring
    -- After a loading screen a beam I was told about may be gone or somewhere else: it is taken
    -- down, and the leader tells it again because my addon asks who leads. What the leader chose
    -- for the look is kept.
    EM:RegisterForEvent(DK.name .. "Aim", EVENT_PLAYER_ACTIVATED, function()
        told = {}
        shown = shown or {}
        DK.HideAim()
    end)
    for key, id in pairs({ AimDC = CONVERGENCE, AimRoA = AGONY }) do
        EM:RegisterForEvent(DK.name .. key, EVENT_COMBAT_EVENT, DK.OnOwnSet)
        EM:AddFilterForEvent(DK.name .. key, EVENT_COMBAT_EVENT, REGISTER_FILTER_ABILITY_ID, id,
            REGISTER_FILTER_SOURCE_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_PLAYER)
    end
    EM:RegisterForEvent(DK.name .. "AimSkill", EVENT_ACTION_SLOT_ABILITY_USED, DK.OnAimSkill)
end

-- One of my sets or skills puts the beam up for secs seconds. place: "look" (where I look in this
-- moment; it stays there), "me" (on me; it moves with me) or "area" (the middle of the area of the
-- skill; spot is that place if the skill that triggered has an area).
local function Fire(secs, place, spot)
    if IsUnitGrouped("player") and not DK.IsLeader() then return end
    auto.ends, auto.place, auto.spot = GetGameTimeMilliseconds() + secs * 1000, place, spot
    mine = nil
end

-- The place for "area": the middle of the area of the skill that triggered, else of the last skill
-- with an area I used, as long as that one runs. nil: there is none, then it is where I look.
local function AreaSpot(now)
    if auto.spot and auto.ends > now then return auto.spot end
    if lastArea and now < lastArea.ends then return lastArea end
end

-- One of my own sets triggered: Dark Convergence or Rush of Agony.
function DK.OnOwnSet(_, result, isError, _, _, _, _, _, _, _, _, _, _, _, _, _, abilityId)
    local sv = DK.sv
    if isError or not (abilityId == CONVERGENCE and sv.aimDC or abilityId == AGONY and sv.aimAgony) then return end
    if result ~= ACTION_RESULT_EFFECT_GAINED and result ~= ACTION_RESULT_EFFECT_GAINED_DURATION then return end
    local now = GetGameTimeMilliseconds()
    -- The game reports one trigger more than once.
    if now - (lastSet[abilityId] or -1e9) < 1000 then return end
    lastSet[abilityId] = now
    Fire(sv.aimDCSecs, sv.aimPlaceSet)
end

local function SlotName(slot, cat)
    local raw = GetSlotName(slot, cat)
    return raw and raw ~= "" and zo_strformat("<<1>>", raw) or nil
end

-- The skills on my two bars, each once, in the order of the bars; after them the ones that are
-- switched on but not on the bars right now, so that they can be seen and switched off.
function DK.AimSkills()
    local now = GetGameTimeMilliseconds()
    if skills and now - skillsAt < 500 then return skills end
    skills, skillsAt = {}, now
    local seen = {}
    for _, name in ipairs(DK.SlottedNames()) do
        if not seen[name] then
            seen[name] = true
            skills[#skills + 1] = { name = name, label = "Beam when I use: " .. name }
        end
    end
    local others = {}
    for name, on in pairs(DK.sv.aimSkills or {}) do
        if on and not seen[name] then others[#others + 1] = name end
    end
    table.sort(others)
    for _, name in ipairs(others) do
        skills[#skills + 1] = { name = name, label = "Beam when I use: " .. name .. " (not on your bars right now)" }
    end
    return skills
end

-- I used a skill that is switched on as a trigger.
function DK.OnAimSkill(_, slot)
    if not slot or slot < FIRST_SLOT or slot > LAST_SLOT then return end
    local sv = DK.sv
    local cat = GetActiveHotbarCategory()
    local id = DK.SlotAbilityId(slot, cat) or 0
    local ms = id > 0 and GetAbilityDuration(id) or 0
    -- Every skill with an area I use is remembered with the middle of its area, for as long as it
    -- lasts: that is where a beam goes that is set to stand in the middle of my skill's area.
    local spot
    local x, y, z = DK.AreaCenter(id)
    if x then
        spot = { x = x, y = y, z = z, ends = GetGameTimeMilliseconds() + (ms > 0 and min(ms, 60000) or 4000) }
        lastArea = spot
    end
    if not sv.aimSkills or next(sv.aimSkills) == nil then return end
    local name = SlotName(slot, cat)
    if not name or not sv.aimSkills[name] then return end
    local secs = sv.aimSkillSecs
    if secs <= 0 then
        -- As long as the skill lasts; a skill without a duration gets 3 seconds.
        secs = ms > 0 and min(30, max(2, ms / 1000)) or 3
    end
    Fire(secs, sv.aimPlaceSkill, sv.aimPlaceSkill == "area" and spot or nil)
end

-- The place on the ground I look at, as a world position.
local function AimPoint()
    local _, wx, wy, wz = GetUnitRawWorldPosition("player")
    local px, py, pz = WorldPositionToGuiRender3DPosition(wx, wy, wz)
    Set3DRenderSpaceToCurrentCamera(CAMERA)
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
-- where it first stood. The third: "look" (where I look) or "me" (on me).
local function Wanted(now)
    if preview > now then return preview, false, "look" end
    if DK.grouped and not DK.IsLeader() then keyUntil, burst, auto.ends = 0, nil, 0 return nil end
    local sv = DK.sv
    if keyUntil > now then return keyUntil, keyFixed and not keyDownAt, sv.aimPlaceKey end
    -- A set pulls to the place where it triggered and a skill lands where it was cast, so there the
    -- beam does not follow my view.
    if auto.ends > now then return auto.ends, true, auto.place end
    local c = DK.GetCombo()
    if c and c.called and not c.follow and not c.practice then burst, burstLine = c.impact, c.line or 1 end
    local on = sv.aimOn
    if burstLine == 2 then on = sv.aimOn2 end
    if not burst or not on then return nil end
    local ends = burst + sv.aimAfter * 1000
    if now > ends then burst = nil return nil end
    -- 0: from the call on. Otherwise only in the last seconds before the hit.
    if sv.aimBefore > 0 and now < burst - sv.aimBefore * 1000 then return nil end
    return ends, false, sv.aimPlaceBurst
end

-- Only asked from the frame's update.
local function CanSend()
    return protocol ~= nil and DK.grouped and DK.IsLeader() and not (protocol.IsEnabled and not protocol:IsEnabled())
end

local function Color15(c)
    return floor(c[1] * 31 + 0.5) * 1024 + floor(c[2] * 31 + 0.5) * 32 + floor(c[3] * 31 + 0.5)
end

-- The group hears where the beam stands when it appears, when it has moved and when it goes early.
-- The message says how long the beam still stays, so it is written again while it waits: whenever
-- what would go out (the place to 25 cm, the time to a tenth of a second) is no longer the same.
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
        local color, width, height = Color15(sv.aimColor), floor(sv.aimWidth * 4 + 0.5), floor(sv.aimHeight / 5 + 0.5)
        local bx, by, bz, bl = floor(mine.x / 25 + 0.5), floor(mine.y / 25 + 0.5), floor(mine.z / 25 + 0.5), floor(left / 100 + 0.5)
        local q = queued
        -- Written again twice a second all the same: a broadcast the game refused is lost otherwise.
        if q and not DK.rewrite and q.bx == bx and q.by == by and q.bz == bz and q.bl == bl
            and q.color == color and q.width == width and q.height == height and now - q.wrote < 500 then return end
        out.x, out.y, out.z, out.left, out.color, out.width, out.height = mine.x, mine.y, mine.z, left, color, width, height
        if protocol:Send(out) then
            queued = queued or { since = now }
            queued.what = { x = mine.x, y = mine.y, z = mine.z, ends = ends }
            queued.bx, queued.by, queued.bz, queued.bl, queued.color, queued.width, queued.height = bx, by, bz, bl, color, width, height
            queued.wrote = now
        end
    elseif sent and not sent.off and now < sent.ends - 300 or queued and queued.what.off then
        -- Switched off before the time the group was told.
        out.x, out.y, out.z, out.left, out.color, out.width, out.height = 0, 0, 0, 0, 0, 2, 2
        if protocol:Send(out) then
            queued = queued or { since = now }
            queued.what, queued.bx = { off = true, x = 0, z = 0, ends = 0 }, nil
        end
    elseif sent and now >= sent.ends then
        sent = nil
    end
end

-- Someone is new in the group, came out of a loading screen or has reloaded: they have to hear about
-- my ring, and about a beam that is up right now.
function DK.AimAgain() optSent, sent = nil, nil end

-- The group hears the radius of my ring and whether it is shown: once, when that changes and when
-- someone new has to know.
local function ShareOptions(now)
    if optQueued and (DK.sentNow or now - optQueued.since > 3000) then
        if DK.sentNow then optSent = optQueued.code end
        optQueued = nil
    end
    -- Not while a beam is on or about to be told: this message would take it away.
    if mine or queued or preview > now or not CanSend() then optQueued = nil return end
    local sv = DK.sv
    local ring = 1 + (sv.aimRing and 1 or 0) + 2 * floor(sv.aimRadius * 2 + 0.5)
    local x = sv.stackColorIn and Color15(sv.stackColorIn) * 25 or 0
    local z = sv.stackColorOut and Color15(sv.stackColorOut) * 25 or 0
    local y = 25 * ((sv.stackColorIn and 1 or 0) + (sv.stackColorOut and 2 or 0))
    local width = 2 + (sv.aimThrough and 0 or 1) + (sv.aimPulse and 0 or 2) + (sv.aimCore and 0 or 4)
    local height = 2 + floor((100 - sv.aimAlpha) / 5 + 0.5)
    -- All of it in one number, to see whether anything changed.
    local code = ring + 256 * (x / 25 + 32768 * (z / 25 + 32768 * (y / 25 + 4 * (width - 2 + 8 * (height - 2)))))
    if code == optSent or (optQueued and optQueued.code == code and now - optQueued.wrote < 500 and not DK.rewrite) then return end
    out.x, out.y, out.z, out.left, out.color, out.width, out.height = x, y, z, 0, ring, width, height
    if protocol:Send(out) then
        optQueued = optQueued or { since = now }
        optQueued.code, optQueued.wrote = code, now
    end
end

local function OnAim(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    local name = GetUnitDisplayName(tag)
    if data.left <= 0 then
        if data.color >= 1 then
            local v = data.color - 1
            local function Rgb(n) n = floor(n / 25 + 0.5) return { floor(n / 1024) / 31, floor(n / 32) % 32 / 31, n % 32 / 31 } end
            local set = floor((data.y or 0) / 25 + 0.5)
            local flags = max(0, (data.width or 2) - 2)
            opts[name] = { ring = v % 2 == 1, radius = max(1, floor(v / 2) / 2),
                           stackIn = set % 2 == 1 and Rgb(data.x) or nil, stackOut = set >= 2 and Rgb(data.z) or nil,
                           through = flags % 2 == 0, pulse = floor(flags / 2) % 2 == 0, core = floor(flags / 4) % 2 == 0,
                           alpha = max(20, 100 - 5 * max(0, (data.height or 2) - 2)) }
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

-- The colors a leader chose for the stack ring (inside, outside); nil for each that is not set.
function DK.StackColors(name)
    local o = opts[name]
    if o then return o.stackIn, o.stackOut end
end

local function Hide()
    if not shown then return end
    shown = nil
    DK.Show3D(beam, false)
    DK.Show3D(core, false)
    for _, t in ipairs(ring) do DK.Show3D(t, false) end
end
DK.HideAim = Hide

-- How high the ground is at a place. The game does not tell an addon the height of the ground, only
-- where players stand: so it is the height of the feet of whoever stands nearest to the place, me or
-- a group member, within reach (cm). If nobody does, the height the leader stood at.
-- This finds who that is; nil if nobody is within reach.
local function NearestTag(x, z, reach)
    local best, nearest = nil, reach * reach
    local _, ux, _, uz = GetUnitRawWorldPosition("player")
    if ux and not (ux == 0 and uz == 0) then
        local d = (ux - x) ^ 2 + (uz - z) ^ 2
        if d <= nearest then best, nearest = "player", d end
    end
    if IsUnitGrouped("player") then
        local zone = GetUnitZoneIndex("player")
        for i = 1, GetGroupSize() do
            local tag = GetGroupUnitTagByIndex(i)
            if tag and IsUnitOnline(tag) and GetUnitZoneIndex(tag) == zone then
                _, ux, _, uz = GetUnitRawWorldPosition(tag)
                if ux and not (ux == 0 and uz == 0) then
                    local d = (ux - x) ^ 2 + (uz - z) ^ 2
                    if d <= nearest then best, nearest = tag, d end
                end
            end
        end
    end
    return best
end

-- at: { x, y, z } in the world. The beam glides to a new place instead of jumping.
-- look: { through, pulse, core, alpha }, or nil for a beam as 2.25.0 drew it.
local function Draw(now, at, color, width, height, withRing, radius, look)
    local step = min(1, max(0, now - drawnAt) / 120)
    drawnAt = now
    -- Who stands nearest is looked up ten times a second (at once for a new place); how high that
    -- player stands is read in every frame, so that the height stays smooth.
    if at ~= groundFor or not shown or now - groundAt >= 100 then
        groundTag, groundAt, groundFor = NearestTag(at.x, at.z, max(800, radius * 150)), now, at
    end
    local ground = at.y
    if groundTag then
        local _, ux, uy, uz = GetUnitRawWorldPosition(groundTag)
        if ux and not (ux == 0 and uz == 0) then ground = uy end
    end
    if not shown then shown = { x = at.x, y = ground, z = at.z }
    else
        shown.x, shown.y, shown.z = shown.x + (at.x - shown.x) * step, shown.y + (ground - shown.y) * step, shown.z + (at.z - shown.z) * step
        -- Arrived: it stands still, and nothing has to be told to the game any more.
        if abs(at.x - shown.x) < 0.001 then shown.x = at.x end
        if abs(ground - shown.y) < 0.001 then shown.y = ground end
        if abs(at.z - shown.z) < 0.001 then shown.z = at.z end
    end
    local x, y, z = WorldPositionToGuiRender3DPosition(shown.x, shown.y, shown.z)
    local heading = GetPlayerCameraHeading()
    if heading > math.pi then heading = heading - 2 * math.pi end
    local through = not look or look.through
    -- Seen through everything, it starts at the floor (as high as the floor is taken to be). Hidden
    -- by the ground and by walls, it reaches far down and the ground cuts it off exactly at the floor.
    local deep = through and 0 or DEEP
    -- It pulses, so that it is found at once.
    local pulse = (not look or look.pulse) and 0.75 + 0.25 * math.sin(now / 130) or 1
    pulse = pulse * (look and look.alpha or 100) / 100
    -- Each picture is only told what is new: its size and look change with a setting, its place
    -- while the beam moves, its turn while my camera turns.
    DK.Look3D(beam, width, height + deep, color[1], color[2], color[3], pulse, not through)
    DK.Place3D(beam, x, y + (height - deep) / 2, z, 0, heading)
    DK.Show3D(beam, true)
    local withCore = look == nil or look.core
    if withCore then
        DK.Look3D(core, width * 0.3, height + deep, 1, 1, 1, 0.55 * pulse, not through)
        DK.Place3D(core, x, y + (height - deep) / 2, z, 0, heading)
    end
    DK.Show3D(core, withCore)
    local size = radius * 2
    for n, t in ipairs(ring) do
        if withRing then
            DK.Look3D(t, size, size, color[1], color[2], color[3], 1)
            DK.Place3D(t, x, y + LIFT, z, n == 1 and -HALF_PI or HALF_PI, 0)
        end
        DK.Show3D(t, withRing)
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
    local ends, fixed, place
    if not DK.moving then ends, fixed, place = Wanted(now) end
    if ends then
        if place == "me" then
            -- On me: it stands where I stand and moves with me.
            local _, x, y, z = GetUnitRawWorldPosition("player")
            mine = mine or {}
            mine.x, mine.y, mine.z = x, y, z
        elseif place == "area" and AreaSpot(now) then
            -- In the middle of my skill's area: it stands there.
            local spot = AreaSpot(now)
            mine = mine or {}
            mine.x, mine.y, mine.z = spot.x, spot.y, spot.z
        -- While the key is held the beam is being aimed: it follows my view whatever is set.
        elseif not mine or keyDownAt or (sv.aimFollow and not fixed) then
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
        myLook.through, myLook.pulse, myLook.core, myLook.alpha = sv.aimThrough, sv.aimPulse, sv.aimCore, sv.aimAlpha
        Draw(now, mine, sv.aimColor, sv.aimWidth, sv.aimHeight, sv.aimRing, sv.aimRadius, myLook)
        return
    end
    -- As a member: the beam of my burst leader.
    local leader = sv.aimSee and not DK.moving and DK.grouped and not DK.IsLeader() and DK.LeaderTag()
    local name = leader and GetUnitDisplayName(leader)
    local t = name and told[name]
    if t and now < t.ends and DK.leaderHere then
        -- A leader on 2.23.0 says nothing about the ring: then it is as wide as that version draws it.
        local o = opts[name]
        local radius = o and o.radius or max(3, t.width * 3) / 2
        -- I stand inside the ring: for me the beam and the ring are green, I am in the target.
        local _, mx, _, mz = GetUnitRawWorldPosition("player")
        local inside = (mx - t.x) ^ 2 + (mz - t.z) ^ 2 <= (radius * 100) ^ 2
        Draw(now, t, inside and DK.color.good or t.color, t.width, t.height, not o or o.ring, radius, o)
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
