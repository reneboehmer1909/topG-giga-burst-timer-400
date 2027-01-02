-- Slim group frames: one thin row for each member with the name and the health, and under it two
-- fine lines for stamina and magicka.
-- Health of group members is something the game shows to everyone. Stamina and magicka it only shows
-- for oneself, so every member's addon tells the group its own two values in a tiny message. A member
-- who has the library LibGroupResources instead (other addons use it for the same) is read from there.
-- A member with neither simply has no lines.
local DK = DKPerfect
local WM = WINDOW_MANAGER
local max, min, floor = math.max, math.min, math.floor

local ROWS = 12
local W = 220                   -- width of a row
local HP_H, LINE_H = 20, 3      -- height of the health bar and of each fine line
local LOW = 0.3                 -- below this part of the health the bar flashes
local ROW_H = HP_H + 2 * LINE_H + 5
local HEALTH, MAGICKA, STAMINA = COMBAT_MECHANIC_FLAGS_HEALTH, COMBAT_MECHANIC_FLAGS_MAGICKA, COMBAT_MECHANIC_FLAGS_STAMINA
local GOLD, HEALTH_C = DK.Tint("Frames", "warn"), DK.color.health

local STAMINA_C, MAGICKA_C = DK.color.stamina, DK.color.magicka

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local PROTOCOL_ID, PROTOCOL_NAME = 507, "DKPerfectPools"
local POOL_MS = 2000            -- at most one message every 2 seconds
local POOL_STEP = 5             -- and only when a value changed by 5 of 100 or more

local protocol                  -- nil if LibGroupBroadcast is missing
local pools = {}                -- name -> { stamina, magicka } as that member told them (0 to 1)
local sent = { at = -1e9 }      -- what the group last heard from me
local rows = {}
local resources             -- LibGroupResources, false if it is not there
local preview               -- /topg test: samples until this time
local drawnAt, drawn = -1e9, false
local hooked = false

local Hide, Text, Size, Color, Fill, Alpha = DK.Hide, DK.Text, DK.Size, DK.Color, DK.Fill, DK.Alpha

local function Box(parent, w, h)
    local b = WM:CreateControl(nil, parent, CT_BACKDROP)
    b:SetDimensions(w, h)
    b:SetEdgeTexture("", 1, 1, 1)
    return b
end

local function Paint(box, c, alpha) Fill(box, c[1], c[2], c[3], alpha) end

function DK.BuildFrames()
    local sv = DK.sv
    -- Next to the other lists at the left edge of the screen until it is moved by hand.
    if not sv.framesX then sv.framesX, sv.framesY = (sv.ultX or 0) + 264, (sv.potY or -214) end
    local win = DK.NewWindow("Frames", W + 8, ROWS * ROW_H, "framesX", "framesY", "framesSize")
    DK.MoveLabel(win, "Group frames")
    DK.ui.framesWin = win
    for i = 1, ROWS do
        local row = WM:CreateControl(nil, win, CT_CONTROL)
        row:SetDimensions(W, ROW_H)
        row:SetAnchor(TOPLEFT, win, TOPLEFT, 4, (i - 1) * ROW_H)
        row:SetHidden(true)
        local back = Box(row, W, HP_H)
        back:SetAnchor(TOPLEFT, row, TOPLEFT, 0, 0)
        Paint(back, { 0, 0, 0 }, 0.65)
        local hp = Box(row, W, HP_H)
        hp:SetAnchor(TOPLEFT, back, TOPLEFT, 0, 0)
        local name = DK.NewLabel(row, 16, W - 58, HP_H, TEXT_ALIGN_LEFT)
        name:SetAnchor(LEFT, back, LEFT, 4, 0)
        name:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        name:SetDrawLevel(2)
        local text = DK.NewLabel(row, 16, 54, HP_H, TEXT_ALIGN_RIGHT)
        text:SetAnchor(RIGHT, back, RIGHT, -3, 0)
        text:SetDrawLevel(2)
        local stamina = Box(row, W, LINE_H)
        stamina:SetAnchor(TOPLEFT, back, BOTTOMLEFT, 0, 1)
        Paint(stamina, STAMINA_C, 0.95)
        local magicka = Box(row, W, LINE_H)
        magicka:SetAnchor(TOPLEFT, stamina, BOTTOMLEFT, 0, 1)
        Paint(magicka, MAGICKA_C, 0.95)
        rows[i] = { row = row, hp = hp, name = name, text = text, stamina = stamina, magicka = magicka }
    end
    DK.ui.frameRows = rows
end

-- The game's own group frames, hidden for as long as the slim ones take their place.
-- With the slim frames switched off this addon does not touch the game's frames at all, so that
-- the frames of another addon (which may hide or change the game's) work as if this one was not there.
local hidByMe = false
function DK.ApplyGameFrames()
    local frames = ZO_UnitFramesGroups
    if not frames then return end
    if DK.sv.gameFramesOff and DK.sv.framesShow then
        hidByMe = true
        frames:SetHidden(true)
        if not hooked and ZO_PreHookHandler then
            hooked = true
            -- The game shows them again by itself, for example when the group changes.
            ZO_PreHookHandler(frames, "OnEffectivelyShown", function(control)
                if DK.sv.gameFramesOff and DK.sv.framesShow then control:SetHidden(true) end
            end)
        end
    elseif hidByMe then
        -- Only what this addon has hidden is shown again.
        hidByMe = false
        frames:SetHidden(false)
    end
end

local function Resources()
    if resources == nil then
        local LGB = LibGroupBroadcast
        local ok, api = pcall(function() return LGB and LGB.GetHandlerApi and LGB:GetHandlerApi("GroupResources") end)
        resources = ok and api or false
    end
    return resources
end

-- For a library that was switched on later.
function DK.ResetFrames() resources = nil end

-- Part of the stamina and of the magicka this member has left (0 to 1), nil if nobody tells.
local function Pools(tag, me, name)
    if me then
        local s, sMax = GetUnitPower("player", STAMINA)
        local m, mMax = GetUnitPower("player", MAGICKA)
        return (s or 0) / max(1, sMax or 0), (m or 0) / max(1, mMax or 0)
    end
    local told = pools[name]
    if told then return told[1], told[2] end
    local api = Resources()
    if not api then return nil, nil end
    local _, _, stamina = api:GetStamina(tag)
    local _, _, magicka = api:GetMagicka(tag)
    return stamina, magicka
end

local out = {}      -- LibGroupBroadcast packs a message at once and does not keep the table

-- Tells the group my stamina and magicka: seldom, and only when they changed noticeably.
local function Share(now)
    if not protocol or now - sent.at < POOL_MS then return end
    if not DK.grouped then
        if next(pools) then pools = {} end
        return
    end
    if not DK.sv.teamShare or (protocol.IsEnabled and not protocol:IsEnabled()) then return end
    local s, m = Pools("player", true)
    s, m = floor(s * 100 + 0.5), floor(m * 100 + 0.5)
    if sent.s and math.abs(s - sent.s) < POOL_STEP and math.abs(m - sent.m) < POOL_STEP then return end
    out.sta, out.mag = s, m
    if protocol:Send(out) then sent.at, sent.s, sent.m = now, s, m end
end

local function OnData(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    pools[GetUnitDisplayName(tag)] = { data.sta / 100, data.mag / 100 }
end
DK.OnPoolsData = OnData

function DK.InitFrames(LGB, handler)
    local p = handler:DeclareProtocol(PROTOCOL_ID, PROTOCOL_NAME)
    p:AddField(LGB.CreateNumericField("sta", { minValue = 0, maxValue = 100, trimValues = true }))
    p:AddField(LGB.CreateNumericField("mag", { minValue = 0, maxValue = 100, trimValues = true }))
    p:OnData(OnData)
    assert(p:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = true }), "pools protocol not accepted")
    protocol = p
    -- A new member should not wait for my values to change.
    EVENT_MANAGER:RegisterForEvent(DK.name .. "Frames", EVENT_GROUP_MEMBER_JOINED, function() sent.s = nil end)
end

local function Draw(now)
    local n = 0
    -- Low health flashes: bright and dark red take turns, a little over twice a second.
    local bright = (now % 400) < 200
    -- hp: part of the health left (0 to 1); state: "dead", "offline" or nil; far: too far away to help
    local function Add(name, hp, stamina, magicka, state, far, leader)
        if n >= ROWS then return end
        n = n + 1
        local r = rows[n]
        Text(r.name, name)
        -- The burst leader's name is gold.
        if state then Color(r.name, 0.7, 0.7, 0.7, 1)
        elseif leader then Color(r.name, GOLD[1], GOLD[2], GOLD[3], 1)
        else Color(r.name, 1, 1, 1, 1) end
        Text(r.text, state or DK.Percent(floor(hp * 100 + 0.5)))
        Color(r.text, 1, 1, 1, state and 0.7 or 1)
        Hide(r.hp, state ~= nil or hp <= 0)
        if not state and hp > 0 then
            Size(r.hp, max(1, W * min(1, hp)), HP_H)
            local low = hp < LOW
            if low and not bright then Fill(r.hp, HEALTH_C[1] * 0.45, HEALTH_C[2] * 0.45, HEALTH_C[3] * 0.45, 0.6)
            else Paint(r.hp, HEALTH_C, low and 1 or 0.8) end
        end
        Hide(r.stamina, state ~= nil or stamina == nil)
        if not state and stamina then Size(r.stamina, max(1, W * max(0, min(1, stamina))), LINE_H) Paint(r.stamina, STAMINA_C, 0.95) end
        Hide(r.magicka, state ~= nil or magicka == nil)
        if not state and magicka then Size(r.magicka, max(1, W * max(0, min(1, magicka))), LINE_H) Paint(r.magicka, MAGICKA_C, 0.95) end
        Alpha(r.row, far and 0.45 or 1)
        Hide(r.row, false)
    end
    if DK.sv.framesShow and not DK.moving then
        if preview then
            Add("You", 1, 0.8, 0.55, nil, false, true)
            Add("Member 2", 0.64, 0.35, 0.9)
            Add("Member 3", 0.18)
            Add("Member 4", 0, nil, nil, "dead")
        else
            local leader = DK.LeaderTag()
            local list, count = DK.Roster(now)
            for i = 1, count do
                local p = list[i]
                local name = p.me and "You" or p.short
                local isLeader = p.tag == leader       -- both are the game's group tags
                if not p.online then
                    Add(name, 0, nil, nil, "offline", false, isLeader)
                elseif p.dead then
                    Add(name, 0, nil, nil, "dead", false, isLeader)
                else
                    local cur, top = GetUnitPower(p.tag, HEALTH)
                    local stamina, magicka = Pools(p.tag, p.me, p.name)
                    Add(name, (cur or 0) / max(1, top or 0), stamina, magicka, nil, not p.near, isLeader)
                end
            end
        end
    end
    for i = n + 1, ROWS do Hide(rows[i].row, true) end
    return n > 0
end

-- /topg test: what the frames look like.
function DK.FramesPreview()
    preview, drawnAt = GetGameTimeMilliseconds() + 4000, -1e9
end

function DK.UpdateFrames(now)
    if preview and now > preview then preview, drawnAt = nil, -1e9 end
    if now - drawnAt < 100 then return end
    drawnAt = now
    Share(now)
    if DK.sv.framesShow and (preview or DK.grouped or DK.sv.soloShow) or drawn then
        drawn = Draw(now)
    end
end
