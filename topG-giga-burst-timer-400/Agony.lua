-- Rush of Agony of the enemies: a warning to block when its pull comes, and for every enemy who wears
-- the set the time until it can pull again.
-- Found the way the addon Block Pooky finds it: the game reports "effect gained" for the set's ability
-- when the pull lands on me or on someone next to me, and whoever is hit tells the group.
local DK = DKPerfect
local EM, WM = EVENT_MANAGER, WINDOW_MANAGER
local max, min = math.max, math.min

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local PROTOCOL_ID, PROTOCOL_NAME = 502, "DKPerfectAgony"
local AGONY_ID = 159279
local AGONY_CD = 8000       -- the set works once every 8 seconds, for each enemy who wears it
local WARN_MS = 2500        -- the pull comes 0.8 s after the set triggers, its damage after 2 s
local SAME_MS = 2000        -- reports this close together are the same pull
local FORGET_MS = 45000     -- an enemy whose set was not seen for this long leaves the list
local ROWS, ROW_H = 5, 22
local NAME_W, BAR_W = 130, 80
local GREEN, GOLD = DK.color.good, DK.color.warn

local protocol              -- nil if LibGroupBroadcast is missing
local isAgony = { [AGONY_ID] = true }   -- ability id -> is it the set (other ids are matched by name, once)
local agonyName             -- the set's name in the language of the game, false if unknown
local wearers = {}          -- number made from the enemy's name -> { name, at }
local told = {}             -- the same number -> when I last told my group
local warnedAt, warnUntil = -1e9, 0
local preview               -- /topg test: samples until this time
local head, rows = nil, {}
local blockText, blockSub
local drawnAt, drawn = -1e9, false

local function Clean(name) return name and name ~= "" and zo_strformat("<<1>>", name) or "" end

-- The group learns which enemy it was as a small number, not as a name.
local function Number(name)
    local h = 7
    for i = 1, #name do h = (h * 31 + name:byte(i)) % 65536 end
    return h
end
DK.AgonyNumber = Number

local function IsAgony(id, name)
    local known = isAgony[id]
    if known == nil then
        if agonyName == nil then
            local n = Clean(GetAbilityName(AGONY_ID))
            agonyName = n ~= "" and n or false
        end
        known = agonyName ~= false and Clean(name) == agonyName
        isAgony[id] = known
    end
    return known
end

local function InMyGroup(name)
    if name == Clean(GetUnitName("player")) then return true end
    for i = 1, GetGroupSize() do
        local tag = GetGroupUnitTagByIndex(i)
        if tag and Clean(GetUnitName(tag)) == name then return true end
    end
    return false
end

local function CanShare()
    return protocol ~= nil and DK.sv.teamShare and IsUnitGrouped("player") and not (protocol.IsEnabled and not protocol:IsEnabled())
end

local function Warn(now, name)
    if not DK.sv.agonyWarn or now - warnedAt < WARN_MS then return end
    warnedAt, warnUntil = now, now + WARN_MS
    blockText:SetText("BLOCK")
    blockSub:SetText(name and "Rush of Agony - " .. name or "Rush of Agony")
    blockSub:SetColor(GOLD[1], GOLD[2], GOLD[3], 1)
    if DK.sv.sound then PlaySound(SOUNDS.DUEL_START) end
end

-- An enemy's set just pulled. name is nil when a group member told me. hitMe: the pull landed on me.
local function Pulled(number, name, now, hitMe)
    local w = wearers[number]
    if w and now - w.at < SAME_MS then
        w.name = w.name or name
    else
        wearers[number] = { name = name or (w and w.name), at = now }
        Warn(now, name or (w and w.name))
    end
    if hitMe and CanShare() and now - (told[number] or -1e9) > AGONY_CD / 2 then
        told[number] = now
        protocol:Send({ who = number })
    end
end

-- In the game this only gets "effect gained" that is no error: the filters below see to it.
function DK.OnAgonyEvent(_, result, isError, abilityName, _, _, sourceName, sourceType, _, targetType, _, _, _, _, _, _, abilityId)
    if result ~= ACTION_RESULT_EFFECT_GAINED or isError or not IsAgony(abilityId, abilityName) then return end
    if sourceType == COMBAT_UNIT_TYPE_PLAYER or sourceType == COMBAT_UNIT_TYPE_GROUP then return end
    local name = Clean(sourceName)
    if name == "" or InMyGroup(name) then return end
    Pulled(Number(name), name, GetGameTimeMilliseconds(), targetType == COMBAT_UNIT_TYPE_PLAYER)
end

local function OnData(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    -- On its way for about half a second.
    Pulled(data.who, nil, GetGameTimeMilliseconds() - 500, false)
end
DK.OnAgonyData = OnData

---------------------------------------------------------------------------
-- The warning and the list
---------------------------------------------------------------------------
function DK.BuildAgony()
    local blockWin = DK.NewWindow("Block", 700, 96, "blockX", "blockY")
    DK.MoveLabel(blockWin, "Block warning (Rush of Agony)")
    blockText = DK.NewLabel(blockWin, 58, 700, 64)
    blockText:SetAnchor(TOP, blockWin, TOP, 0, 0)
    blockSub = DK.NewLabel(blockWin, 22, 700, 28)
    blockSub:SetAnchor(TOP, blockText, BOTTOM, 0, 0)
    blockSub:SetColor(GOLD[1], GOLD[2], GOLD[3], 1)

    local w = NAME_W + BAR_W + 70
    local win = DK.NewWindow("Agony", w, (ROWS + 1) * ROW_H, "agonyX", "agonyY")
    DK.MoveLabel(win, "Enemy Rush of Agony")
    head = DK.NewLabel(win, 15, w - 8, ROW_H, TEXT_ALIGN_LEFT)
    head:SetAnchor(TOPLEFT, win, TOPLEFT, 4, 0)
    head:SetHidden(true)
    for i = 1, ROWS do
        local row = WM:CreateControl(nil, win, CT_CONTROL)
        row:SetDimensions(w, ROW_H)
        row:SetAnchor(TOPLEFT, win, TOPLEFT, 4, i * ROW_H)
        row:SetHidden(true)
        local name = DK.NewLabel(row, 15, NAME_W, ROW_H, TEXT_ALIGN_LEFT)
        name:SetAnchor(LEFT, row, LEFT, 0, 0)
        name:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        local back = WM:CreateControl(nil, row, CT_BACKDROP)
        back:SetDimensions(BAR_W, 10)
        back:SetEdgeTexture("", 1, 1, 1)
        back:SetCenterColor(0, 0, 0, 0.6)
        back:SetEdgeColor(0, 0, 0, 0.6)
        back:SetAnchor(LEFT, row, LEFT, NAME_W + 4, 0)
        local fill = WM:CreateControl(nil, row, CT_BACKDROP)
        fill:SetDimensions(BAR_W, 10)
        fill:SetEdgeTexture("", 1, 1, 1)
        fill:SetAnchor(LEFT, back, LEFT, 0, 0)
        local text = DK.NewLabel(row, 15, 56, ROW_H, TEXT_ALIGN_LEFT)
        text:SetAnchor(LEFT, back, RIGHT, 6, 0)
        rows[i] = { row = row, name = name, fill = fill, text = text }
    end
    DK.ui.agonyRows, DK.ui.agonyHead, DK.ui.blockText, DK.ui.blockSub = rows, head, blockText, blockSub

    EM:RegisterForEvent(DK.name .. "Agony", EVENT_COMBAT_EVENT, DK.OnAgonyEvent)
    EM:AddFilterForEvent(DK.name .. "Agony", EVENT_COMBAT_EVENT, REGISTER_FILTER_COMBAT_RESULT, ACTION_RESULT_EFFECT_GAINED)
    EM:AddFilterForEvent(DK.name .. "Agony", EVENT_COMBAT_EVENT, REGISTER_FILTER_IS_ERROR, false)
end

local function Draw(now)
    local n, soonest, ready = 0, nil, false
    -- left: ms until this enemy's set can pull again, nil or 0 = it can
    local function Add(name, left)
        n = n + 1
        if left and left > 0 then soonest = min(soonest or left, left) else ready = true end
        if n > ROWS then return end
        local r = rows[n]
        local c = left and left > 0 and GREEN or GOLD
        r.name:SetText(name)
        r.name:SetColor(c[1], c[2], c[3], 1)
        r.text:SetText(left and left > 0 and string.format("%.1f", left / 1000) or "ready")
        r.text:SetColor(c[1], c[2], c[3], 1)
        r.fill:SetHidden(not (left and left > 0))
        if left and left > 0 then
            r.fill:SetDimensions(max(1, BAR_W * min(1, left / AGONY_CD)), 10)
            r.fill:SetCenterColor(c[1], c[2], c[3], 0.9)
            r.fill:SetEdgeColor(c[1], c[2], c[3], 0.9)
        end
        r.row:SetHidden(false)
    end
    if DK.sv.agonyShow and not DK.moving then
        if preview then
            Add("Enemy One", 5200)
            Add("Enemy Two", 0)
        else
            local list = {}
            for number, w in pairs(wearers) do
                if now - w.at > FORGET_MS then wearers[number] = nil else list[#list + 1] = w end
            end
            -- The one who can pull first is on top.
            table.sort(list, function(a, b) return a.at < b.at end)
            for _, w in ipairs(list) do Add(w.name or "Enemy (via group)", w.at + AGONY_CD - now) end
        end
    end
    for i = min(n, ROWS) + 1, ROWS do rows[i].row:SetHidden(true) end
    head:SetHidden(n == 0)
    if n > 0 then
        if ready then head:SetText("|c" .. DK.Hex(GOLD) .. "Enemy Agony: possible now|r")
        else head:SetText(string.format("|c%sEnemy Agony: next in %.1f s|r", DK.Hex(GREEN), soonest / 1000)) end
    end
    return n > 0
end

-- /topg test: what the warning and the list look like.
function DK.AgonyPreview()
    local now = GetGameTimeMilliseconds()
    preview, drawnAt = now + 4000, -1e9
    if DK.sv.agonyWarn then
        warnUntil = now + 1500
        blockText:SetText("BLOCK")
        blockSub:SetText("Rush of Agony - Enemy One")
        blockSub:SetColor(GOLD[1], GOLD[2], GOLD[3], 1)
    end
end

function DK.UpdateAgony(now)
    if preview and now > preview then preview, drawnAt = nil, -1e9 end
    if warnUntil > 0 then
        if now >= warnUntil or DK.moving then
            warnUntil = 0
            blockText:SetText("")
            blockSub:SetText("")
        elseif (now % 300) < 170 then blockText:SetColor(GOLD[1], GOLD[2], GOLD[3], 1)
        else blockText:SetColor(1, 1, 1, 1) end
    end
    if now - drawnAt < 100 then return end
    drawnAt = now
    if DK.sv.agonyShow and (preview or next(wearers)) or drawn then
        drawn = Draw(now)
    end
end

function DK.InitAgony(LGB, handler)
    local p = handler:DeclareProtocol(PROTOCOL_ID, PROTOCOL_NAME)
    p:AddField(LGB.CreateNumericField("who", { minValue = 0, maxValue = 65535 }))
    p:OnData(OnData)
    assert(p:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = false }), "agony protocol not accepted")
    protocol = p
end
