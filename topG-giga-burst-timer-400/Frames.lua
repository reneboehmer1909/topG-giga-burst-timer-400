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
local GOLD, HEALTH_C = DK.color.warn, DK.color.health

local STAMINA_C, MAGICKA_C = { 0.45, 0.85, 0.25 }, { 0.3, 0.6, 1 }      -- the colours the game uses for them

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

local function Short(name) return (name:gsub("^@", "")) end

local function Box(parent, w, h)
    local b = WM:CreateControl(nil, parent, CT_BACKDROP)
    b:SetDimensions(w, h)
    b:SetEdgeTexture("", 1, 1, 1)
    return b
end

local function Paint(box, c, alpha)
    box:SetCenterColor(c[1], c[2], c[3], alpha)
    box:SetEdgeColor(c[1], c[2], c[3], alpha)
end

function DK.BuildFrames()
    local sv = DK.sv
    -- Next to the other lists at the left edge of the screen until it is moved by hand.
    if not sv.framesX then sv.framesX, sv.framesY = (sv.ultX or 0) + 264, (sv.potY or -214) end
    local win = DK.NewWindow("Frames", W + 8, ROWS * ROW_H, "framesX", "framesY")
    DK.MoveLabel(win, "Group frames")
    DK.ui.framesWin = win
    win:SetScale((sv.framesSize or 100) / 100)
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

-- The game's own group frames, hidden for as long as the switch is on.
function DK.ApplyGameFrames()
    local frames = ZO_UnitFramesGroups
    if not frames then return end
    -- Only while the slim frames are there to take their place.
    local hide = DK.sv.gameFramesOff and DK.sv.framesShow
    frames:SetHidden(hide and true or false)
    if not hooked and ZO_PreHookHandler then
        hooked = true
        -- The game shows them again by itself, for example when the group changes.
        ZO_PreHookHandler(frames, "OnEffectivelyShown", function(control)
            if DK.sv.gameFramesOff and DK.sv.framesShow then control:SetHidden(true) end
        end)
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
local function Pools(tag, me)
    if me then
        local s, sMax = GetUnitPower("player", STAMINA)
        local m, mMax = GetUnitPower("player", MAGICKA)
        return (s or 0) / max(1, sMax or 0), (m or 0) / max(1, mMax or 0)
    end
    local told = pools[GetUnitDisplayName(tag)]
    if told then return told[1], told[2] end
    local api = Resources()
    if not api then return nil, nil end
    local _, _, stamina = api:GetStamina(tag)
    local _, _, magicka = api:GetMagicka(tag)
    return stamina, magicka
end

-- Tells the group my stamina and magicka: seldom, and only when they changed noticeably.
local function Share(now)
    if not protocol or now - sent.at < POOL_MS then return end
    if not IsUnitGrouped("player") then
        if next(pools) then pools = {} end
        return
    end
    if not DK.sv.teamShare or (protocol.IsEnabled and not protocol:IsEnabled()) then return end
    local s, m = Pools("player", true)
    s, m = floor(s * 100 + 0.5), floor(m * 100 + 0.5)
    if sent.s and math.abs(s - sent.s) < POOL_STEP and math.abs(m - sent.m) < POOL_STEP then return end
    if protocol:Send({ sta = s, mag = m }) then sent.at, sent.s, sent.m = now, s, m end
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

-- The size of the frames, in percent.
function DK.SizeFrames()
    if DK.ui.framesWin then DK.ui.framesWin:SetScale((DK.sv.framesSize or 100) / 100) end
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
        r.name:SetText(name)
        -- The burst leader's name is gold.
        if state then r.name:SetColor(0.7, 0.7, 0.7, 1)
        elseif leader then r.name:SetColor(GOLD[1], GOLD[2], GOLD[3], 1)
        else r.name:SetColor(1, 1, 1, 1) end
        r.text:SetText(state or string.format("%d%%", floor(hp * 100 + 0.5)))
        r.text:SetColor(1, 1, 1, state and 0.7 or 1)
        r.hp:SetHidden(state ~= nil or hp <= 0)
        if not state and hp > 0 then
            r.hp:SetDimensions(max(1, W * min(1, hp)), HP_H)
            local low = hp < LOW
            if low and not bright then Paint(r.hp, { HEALTH_C[1] * 0.45, HEALTH_C[2] * 0.45, HEALTH_C[3] * 0.45 }, 0.6)
            else Paint(r.hp, HEALTH_C, low and 1 or 0.8) end
        end
        r.stamina:SetHidden(state ~= nil or stamina == nil)
        if not state and stamina then r.stamina:SetDimensions(max(1, W * max(0, min(1, stamina))), LINE_H) end
        r.magicka:SetHidden(state ~= nil or magicka == nil)
        if not state and magicka then r.magicka:SetDimensions(max(1, W * max(0, min(1, magicka))), LINE_H) end
        r.row:SetAlpha(far and 0.45 or 1)
        r.row:SetHidden(false)
    end
    if DK.sv.framesShow and not DK.moving then
        if preview then
            Add("You", 1, 0.8, 0.55, nil, false, true)
            Add("Member 2", 0.64, 0.35, 0.9)
            Add("Member 3", 0.18)
            Add("Member 4", 0, nil, nil, "dead")
        else
            local leader = DK.LeaderTag()
            for i = 1, GetGroupSize() do
                local tag = GetGroupUnitTagByIndex(i)
                if tag then
                    local me = AreUnitsEqual(tag, "player")
                    local name = me and "You" or Short(GetUnitDisplayName(tag) or "")
                    local isLeader = leader ~= nil and AreUnitsEqual(tag, leader)
                    if not IsUnitOnline(tag) then
                        Add(name, 0, nil, nil, "offline", false, isLeader)
                    elseif IsUnitDead(tag) then
                        Add(name, 0, nil, nil, "dead", false, isLeader)
                    else
                        local cur, top = GetUnitPower(tag, HEALTH)
                        local stamina, magicka = Pools(tag, me)
                        Add(name, (cur or 0) / max(1, top or 0), stamina, magicka, nil, not me and not IsUnitInGroupSupportRange(tag), isLeader)
                    end
                end
            end
        end
    end
    for i = n + 1, ROWS do rows[i].row:SetHidden(true) end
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
    if DK.sv.framesShow and (preview or IsUnitGrouped("player")) or drawn then
        drawn = Draw(now)
    end
end
