-- Which enemies can be stunned: a list of the enemies my group has put into hard crowd control, each
-- with the time until their immunity is over.
-- This is an estimate. The game shows no addon an enemy's immunity, where an enemy stands or which
-- enemies are near. What it does report is what my own crowd control did: that it landed, how long it
-- lasts and when it ended. After it ends, or is broken, the enemy is immune for 7 seconds.
-- Every member tells the group about the enemies they stunned, so the list is the whole group's.
-- Enemies nobody of us has stunned are not on it: they may be immune by a potion or by someone else.
local DK = DKPerfect
local EM, WM = EVENT_MANAGER, WINDOW_MANAGER
local max, min, floor = math.max, math.min, math.floor

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local PROTOCOL_ID, PROTOCOL_NAME = 504, "DKPerfectStun"
local IMMUNE_MS = 7000      -- immunity after a crowd control ends or is broken
local GUESS_MS = 2500       -- a crowd control whose length the game did not report
local FORGET_MS = 20000     -- stunnable again for this long: off the list
local WORDS = 7             -- enemies in one message: it always fits into one broadcast
local ROWS, ROW_H = 8, 22
local NAME_W, BAR_W = 130, 80
local GREEN, GOLD = DK.Tint("Stun", "good"), DK.Tint("Stun", "warn")
local CC_RESULT = {
    [ACTION_RESULT_STUNNED] = true, [ACTION_RESULT_FEARED] = true, [ACTION_RESULT_DISORIENTED] = true,
    [ACTION_RESULT_KNOCKBACK] = true, [ACTION_RESULT_LEVITATED] = true, [ACTION_RESULT_CHARMED] = true,
}

local protocol              -- nil if LibGroupBroadcast is missing
local enemies = {}          -- number made from the enemy's name -> { name, from, ccTo, immTo }
local applied = {}          -- ability and unit (one number) -> the enemy that crowd control of mine is on
local lengths = {}          -- ability and unit -> { at, ms }: a length the game reported just before its crowd control
local pending = {}          -- numbers of the enemies the group has to be told about
local queued                -- my message while it waits in LibGroupBroadcast: { numbers, since }
local preview               -- /topg test: samples until this time
local head, rows = nil, {}
local drawnAt, drawn = -1e9, false

local function Clean(name) return name and name ~= "" and zo_strformat("<<1>>", name) or "" end
local Hide, Text, Size, Color, Fill = DK.Hide, DK.Text, DK.Size, DK.Color, DK.Fill

-- Only where players fight players: Cyrodiil and the Imperial City, battlegrounds, and a duel.
local function InArea()
    return IsPlayerInAvAWorld() or IsActiveWorldBattleground() or GetDuelInfo() == DUEL_STATE_DUELING
end

local function CanShare()
    return protocol ~= nil and DK.sv.teamShare and IsUnitGrouped("player") and not (protocol.IsEnabled and not protocol:IsEnabled())
end

-- The crowd control of this enemy runs until ccTo; immunity follows it.
local function Set(e, now, ccTo)
    e.ccTo, e.immTo, e.at = ccTo, ccTo + IMMUNE_MS, now
    pending[e.number] = true
end

-- In the game this only gets what my own skills did: the filter below sees to it.
function DK.OnStunEvent(_, result, isError, _, _, _, _, _, targetName, targetType, hitValue, _, _, _, _, targetUnitId, abilityId)
    if isError or targetType == COMBAT_UNIT_TYPE_PLAYER or targetType == COMBAT_UNIT_TYPE_GROUP
        or targetType == COMBAT_UNIT_TYPE_PLAYER_PET or not targetUnitId or targetUnitId == 0 then return end
    -- Every hit of mine comes through here: only crowd control, a reported length and an end matter.
    local cc = CC_RESULT[result]
    local gained = result == ACTION_RESULT_EFFECT_GAINED_DURATION and hitValue and hitValue >= 300 and hitValue <= 30000
    if not (cc or gained or (result == ACTION_RESULT_EFFECT_FADED and next(applied))) then return end
    if (cc or gained) and not InArea() then return end
    local key = targetUnitId * 1048576 + abilityId
    local now = GetGameTimeMilliseconds()
    if cc then
        local name = Clean(targetName)
        if name == "" then return end
        local number = DK.AgonyNumber(name)
        local e = enemies[number] or { number = number }
        enemies[number] = e
        local l = lengths[key]
        e.name, e.from = name, now
        Set(e, now, now + (l and now - l.at < 100 and l.ms or GUESS_MS))
        applied[key], lengths[key] = e, nil
    elseif gained then
        local e = applied[key]
        if e and now - e.from < 100 then Set(e, now, e.from + hitValue)
        else lengths[key] = { at = now, ms = hitValue } end
    else
        -- It ended: it ran out, or the enemy broke free. Immunity counts from now.
        local e = applied[key]
        if e then
            applied[key] = nil
            if e.ccTo > now then Set(e, now, now) end
        end
    end
end

-- A member tells: these enemies are immune for that long.
local function OnData(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    local now = GetGameTimeMilliseconds()
    for _, word in ipairs(data.words) do
        local number, left = floor(word / 256), (word % 256) * 100
        local e = enemies[number] or { number = number }
        -- What I saw myself a moment ago is better than what I am told.
        if not (e.name and e.at and now - e.at < 1500) and (not e.immTo or e.immTo < now + left - 300 or e.immTo > now + left + 300) then
            enemies[number] = e
            if not e.from or not e.immTo or e.immTo <= now then e.from = now end
            e.immTo, e.ccTo = now + left, min(e.ccTo or 0, now)
        end
    end
end
DK.OnStunData = OnData

-- "Time left" has to be right at the moment the message really goes out: while it waits in
-- LibGroupBroadcast it is replaced every frame, like the burst call.
local function Share(now)
    if queued and (DK.sentNow or now - queued.since > 3000) then queued = nil end
    if not queued and next(pending) == nil then return end
    if not CanShare() then pending, queued = {}, nil return end
    local numbers = queued and queued.numbers or {}
    local have = {}
    for _, number in ipairs(numbers) do have[number] = true end
    for number in pairs(pending) do
        if #numbers >= WORDS then break end
        pending[number] = nil
        if not have[number] then numbers[#numbers + 1] = number end
    end
    local words, ping = {}, GetLatency()
    for _, number in ipairs(numbers) do
        local e = enemies[number]
        local left = e and e.immTo - now - ping or 0
        if left > 0 then words[#words + 1] = number * 256 + min(255, floor(left / 100 + 0.5)) end
    end
    if #words > 0 and protocol:Send({ words = words }) then
        queued = queued or { since = now }
        queued.numbers = numbers
        DK.rewrite = true       -- the aim beam's message comes after this one, as it always did
    else
        queued = nil
    end
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------
function DK.BuildStun()
    local w = NAME_W + BAR_W + 120
    local win = DK.NewWindow("Stun", w, (ROWS + 1) * ROW_H, "stunX", "stunY")
    DK.MoveLabel(win, "Enemy stun immunity")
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
        local text = DK.NewLabel(row, 15, 106, ROW_H, TEXT_ALIGN_LEFT)
        text:SetAnchor(LEFT, back, RIGHT, 6, 0)
        rows[i] = { row = row, name = name, fill = fill, text = text }
    end
    DK.ui.stunRows, DK.ui.stunHead = rows, head

    EM:RegisterForEvent(DK.name .. "Stun", EVENT_COMBAT_EVENT, DK.OnStunEvent)
    EM:AddFilterForEvent(DK.name .. "Stun", EVENT_COMBAT_EVENT, REGISTER_FILTER_SOURCE_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_PLAYER)
end

local function Draw(now)
    local n, free, last = 0, 0, 0
    -- ccLeft: ms the crowd control still runs, immLeft: ms until the enemy can be stunned again
    local function Add(name, ccLeft, immLeft, whole)
        n = n + 1
        if immLeft <= 0 then free = free + 1 else last = max(last, immLeft) end
        if n > ROWS then return end
        local r = rows[n]
        local c = immLeft <= 0 and GREEN or GOLD
        Text(r.name, name)
        Color(r.name, c[1], c[2], c[3], 1)
        Text(r.text, immLeft <= 0 and "stunnable" or string.format(ccLeft > 0 and "in CC %.1f" or "immune %.1f", immLeft / 1000))
        Color(r.text, c[1], c[2], c[3], 1)
        Hide(r.fill, immLeft <= 0)
        if immLeft > 0 then
            Size(r.fill, max(1, BAR_W * min(1, immLeft / max(1, whole))), 10)
            Fill(r.fill, c[1], c[2], c[3], 0.9)
        end
        Hide(r.row, false)
    end
    if DK.sv.stunShow and not DK.moving then
        if preview then
            Add("Enemy One", 1800, 8800, 9500)
            Add("Enemy Two", 0, 5200, 9500)
            Add("Enemy Three", 0, 0, 1)
        else
            local list = {}
            for number, e in pairs(enemies) do
                if now > e.immTo + FORGET_MS then enemies[number] = nil else list[#list + 1] = e end
            end
            -- Who keeps the group waiting longest is on top, who can be stunned at the bottom.
            table.sort(list, function(a, b)
                if a.immTo ~= b.immTo then return a.immTo > b.immTo end
                return a.number < b.number
            end)
            for _, e in ipairs(list) do
                Add(e.name or string.format("Enemy #%04X", e.number), e.ccTo - now, e.immTo - now, e.immTo - e.from)
            end
        end
    end
    for i = min(n, ROWS) + 1, ROWS do Hide(rows[i].row, true) end
    Hide(head, n == 0)
    if n > 0 then
        local text = string.format("%d%% stunnable (%d of %d)", floor(free / n * 100 + 0.5), free, n)
        if free < n then text = text .. string.format(" - all in %.1f s", last / 1000) end
        Text(head, "|c" .. DK.Hex(free == n and GREEN or GOLD) .. text .. "|r")
    end
    return n > 0
end

-- /topg test: what the list looks like.
function DK.StunPreview()
    preview, drawnAt = GetGameTimeMilliseconds() + 4000, -1e9
end

function DK.UpdateStun(now)
    if preview and now > preview then preview, drawnAt = nil, -1e9 end
    Share(now)
    if now - drawnAt < 100 then return end
    drawnAt = now
    for key, l in pairs(lengths) do
        if now - l.at > 1000 then lengths[key] = nil end
    end
    for key, e in pairs(applied) do
        if now > e.immTo then applied[key] = nil end
    end
    if DK.sv.stunShow and (preview or next(enemies)) or drawn then
        drawn = Draw(now)
    end
end

function DK.InitStun(LGB, handler)
    local p = handler:DeclareProtocol(PROTOCOL_ID, PROTOCOL_NAME)
    -- One word for each enemy: the number made from the name, and the tenths of a second of immunity left.
    p:AddField(LGB.CreateArrayField(LGB.CreateNumericField("words", { minValue = 0, maxValue = 2 ^ 24 - 1 }), { maxLength = WORDS }))
    p:OnData(OnData)
    assert(p:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = true }), "stun protocol not accepted")
    protocol = p
end
