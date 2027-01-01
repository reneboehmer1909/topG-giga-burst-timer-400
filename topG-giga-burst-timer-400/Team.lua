-- Group overview: everyone's ultimate, and a bar for every burst combo that is running.
local DK = DKPerfect
local EM, WM = EVENT_MANAGER, WINDOW_MANAGER
local abs, max, min, floor = math.abs, math.max, math.min, math.floor

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local PROTOCOL_ID, PROTOCOL_NAME = 499, "DKPerfectTeam"
local ULT_SLOT = 8
local ULT = COMBAT_MECHANIC_FLAGS_ULTIMATE or POWERTYPE_ULTIMATE
local ULT_MS = 2000         -- at most one ultimate update every 2 s, like RdK Group Tool
local ALIVE_MS = 20000      -- repeated without a change, for members who joined or reloaded
local STALE_MS = 65000      -- nothing heard for this long: that member no longer shares
local ROWS = 12
local ULT_H, BAR_H = 22, 20
local NAME_W, BAR_W, FILL_W = 120, 170, 60
local SPAN = 6000           -- a full combo bar stands for this many ms
local ON_TIME = 200         -- lands this close to the group: green

local GREEN, GOLD, GREY = { 0.2, 1, 0.2 }, { 1, 0.78, 0.2 }, { 0.55, 0.55, 0.55 }

local protocol              -- nil if LibGroupBroadcast is missing
local team = {}             -- name -> { ult, pct, seen, lands, live }
local sent = { at = -1e9 }  -- what the group last heard from me: ult, pct, lands
local queued                -- my message while it waits in LibGroupBroadcast
local preview               -- /topg test: sample rows until this time
local ultRows, barRows, marker, startMark = {}, {}, nil, nil
local drawnAt = -1e9
local barsShown = 0
DK.team = team

local function Short(name) return (name:gsub("^@", "")) end

---------------------------------------------------------------------------
-- My ultimate
---------------------------------------------------------------------------
local function UltBar()
    local choice = DK.sv.ultBar
    if choice == "front" then return HOTBAR_CATEGORY_PRIMARY end
    if choice == "back" then return HOTBAR_CATEGORY_BACKUP end
    -- Automatic: the ultimate of my setup, otherwise the front bar.
    local set = DK.Setup()
    for _, list in ipairs({ set.steps, set.buffs }) do
        for _, e in ipairs(list) do
            local l = e.name ~= "" and DK.Loc(e.name)
            if l and l.slot == ULT_SLOT then return l.cat end
        end
    end
    if (GetSlotBoundId(ULT_SLOT, HOTBAR_CATEGORY_PRIMARY) or 0) == 0 then return HOTBAR_CATEGORY_BACKUP end
    return HOTBAR_CATEGORY_PRIMARY
end

-- Ability id and how full it is, 0 to 100. Without an ultimate: 0, 0.
local function MyUlt()
    local cat = UltBar()
    local id = DK.SlotAbilityId(ULT_SLOT, cat) or 0
    if id <= 0 then return 0, 0 end
    local cost = GetSlotAbilityCost(ULT_SLOT, ULT, cat) or 0
    if cost <= 0 then cost = GetAbilityCost(id, ULT) or 0 end
    if cost <= 0 then return id, 0 end
    return id, min(100, floor((GetUnitPower("player", ULT) or 0) / cost * 100))
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
-- One small message holds everything: my ultimate, how full it is, and the time until my combo lands.
local function Send(now, lands, id, pct)
    if not id then id, pct = MyUlt() end
    local left = lands and max(10, lands - now - GetLatency()) or 0
    if protocol:Send({ ult = id, pct = pct, left = left }) then
        queued = queued or { since = now }
        queued.ult, queued.pct, queued.lands = id, pct, lands
    else
        sent.at = now           -- not accepted: try again with the next ultimate update
    end
end

-- My status is waiting to go out. Long messages let it go first, so that both fit.
function DK.TeamQueued() return queued ~= nil end

local function UpdateSending(now, busy)
    if not protocol then return end
    if queued and (DK.sentNow or now - queued.since > 5000) then
        sent.ult, sent.pct, sent.lands, sent.at = queued.ult, queued.pct, queued.lands, now
        queued = nil
    end
    if sent.lands and now > sent.lands then sent.lands = nil end
    if not DK.sv.teamShare or not IsUnitGrouped("player") or (protocol.IsEnabled and not protocol:IsEnabled()) then return end

    local combo = DK.GetCombo()
    local real = combo and not combo.practice and DK.Landing() or nil
    local lands = real and real - now > 300 and real or nil
    if queued then
        -- "Time left" has to be right at the moment the message really goes out.
        if queued.lands or lands then Send(now, lands) end
        return
    end
    if busy then return end     -- a burst call or the leader's name goes first

    -- News about my combo goes out at once: started, moved, or given up.
    local news = lands and real - now > 700 and (not sent.lands or abs(lands - sent.lands) > 150)
        or not real and sent.lands and sent.lands - now > 300
    local age = now - sent.at
    if not news and age < ULT_MS then return end
    local id, pct = MyUlt()
    if news or id ~= sent.ult or pct ~= sent.pct or age >= ALIVE_MS then Send(now, lands, id, pct) end
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local function OnData(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    local name, now = GetUnitDisplayName(tag), GetGameTimeMilliseconds()
    local m = team[name] or {}
    team[name] = m
    m.ult, m.pct, m.seen = data.ult, data.pct, now
    if data.left > 0 then
        m.lands, m.live = now + data.left, true
    elseif m.live and m.lands and m.lands - now > 300 then
        m.lands, m.live = nil, nil              -- they gave up their combo
    end
end
DK.OnTeamData = OnData

-- The burst leader's call is also their bar, until they report themselves. nil: the call was cancelled.
function DK.TeamCall(name, lands)
    local m = team[name] or {}
    team[name] = m
    if not lands then m.lands, m.live = nil, nil
    elseif not m.live then m.lands = lands end
end

---------------------------------------------------------------------------
-- The two lists
---------------------------------------------------------------------------
local function NewBox(parent, w, h)
    local b = WM:CreateControl(nil, parent, CT_BACKDROP)
    b:SetDimensions(w, h)
    b:SetEdgeTexture("", 1, 1, 1)
    return b
end

local function Paint(box, c, alpha)
    box:SetCenterColor(c[1], c[2], c[3], alpha)
    box:SetEdgeColor(c[1], c[2], c[3], alpha)
end

local function NewRow(win, i, height)
    local row = WM:CreateControl(nil, win, CT_CONTROL)
    row:SetDimensions(win:GetWidth(), height)
    row:SetAnchor(TOPLEFT, win, TOPLEFT, 4, (i - 1) * height)
    row:SetHidden(true)
    return row
end

function DK.BuildTeam()
    local sv = DK.sv
    -- At the left screen edge until it is moved by hand.
    if not sv.ultX then sv.ultX, sv.ultY = -floor(GuiRoot:GetWidth() / 2 - 150), 60 end
    local ultWin = DK.NewWindow("Ults", 264, ROWS * ULT_H, "ultX", "ultY")
    DK.MoveLabel(ultWin, "Group ultimates")
    for i = 1, ROWS do
        local row = NewRow(ultWin, i, ULT_H)
        local icon = WM:CreateControl(nil, row, CT_TEXTURE)
        icon:SetDimensions(ULT_H - 2, ULT_H - 2)
        icon:SetAnchor(LEFT, row, LEFT, 0, 0)
        local name = DK.NewLabel(row, 15, NAME_W, ULT_H, TEXT_ALIGN_LEFT)
        name:SetAnchor(LEFT, row, LEFT, ULT_H + 4, 0)
        name:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        local back = NewBox(row, FILL_W, 8)
        back:SetAnchor(LEFT, row, LEFT, ULT_H + NAME_W + 8, 0)
        Paint(back, { 0, 0, 0 }, 0.6)
        local fill = NewBox(row, FILL_W, 8)
        fill:SetAnchor(LEFT, back, LEFT, 0, 0)
        local pct = DK.NewLabel(row, 15, 46, ULT_H, TEXT_ALIGN_RIGHT)
        pct:SetAnchor(LEFT, back, RIGHT, 2, 0)
        ultRows[i] = { row = row, icon = icon, name = name, fill = fill, pct = pct }
    end

    local barWin = DK.NewWindow("Bars", 400, ROWS * BAR_H, "barsX", "barsY")
    DK.MoveLabel(barWin, "Group combo bars")
    for i = 1, ROWS do
        local row = NewRow(barWin, i, BAR_H)
        local name = DK.NewLabel(row, 15, NAME_W, BAR_H, TEXT_ALIGN_RIGHT)
        name:SetAnchor(LEFT, row, LEFT, 0, 0)
        name:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        local fill = NewBox(row, BAR_W, BAR_H - 8)
        fill:SetAnchor(LEFT, row, LEFT, NAME_W + 6, 0)
        local text = DK.NewLabel(row, 15, 90, BAR_H, TEXT_ALIGN_LEFT)
        text:SetAnchor(LEFT, row, LEFT, NAME_W + BAR_W + 12, 0)
        barRows[i] = { row = row, name = name, fill = fill, text = text }
    end
    -- White line: the moment the group burst lands.
    marker = NewBox(barWin, 2, BAR_H)
    Paint(marker, { 1, 1, 1 }, 0.9)
    marker:SetDrawLevel(3)
    marker:SetHidden(true)
    -- Yellow mark on my own bar: where I have to start
    startMark = NewBox(barWin, 3, BAR_H - 2)
    Paint(startMark, { 1, 0.9, 0 }, 1)
    startMark:SetDrawLevel(4)
    startMark:SetHidden(true)
    DK.ui.ultRows, DK.ui.barRows, DK.ui.barMarker, DK.ui.barStart = ultRows, barRows, marker, startMark
end

local function DrawUlts(now)
    local n = 0
    local function Add(name, id, pct, dead)
        if n >= ROWS or not id or id <= 0 then return end
        n = n + 1
        local r = ultRows[n]
        if r.id ~= id then
            r.id = id
            r.icon:SetTexture(GetAbilityIcon(id))
        end
        local c = dead and GREY or pct >= 100 and GREEN or GOLD
        r.name:SetText(name)
        r.name:SetColor(c[1], c[2], c[3], 1)
        r.pct:SetText(pct .. "%")
        r.pct:SetColor(c[1], c[2], c[3], 1)
        r.fill:SetDimensions(max(1, FILL_W * pct / 100), 8)
        Paint(r.fill, c, 0.9)
        r.row:SetHidden(false)
    end
    if DK.sv.ultShow and not DK.moving then
        if preview then
            local id, pct = MyUlt()
            Add("You", id, pct)
            Add("Member 2", id, 100)
            Add("Member 3", id, 64)
            Add("Member 4", id, 12)
        else
            for i = 1, GetGroupSize() do
                local tag = GetGroupUnitTagByIndex(i)
                if tag and IsUnitOnline(tag) then
                    local name = GetUnitDisplayName(tag)
                    if AreUnitsEqual(tag, "player") then
                        local id, pct = MyUlt()
                        Add(Short(name), id, pct, IsUnitDead(tag))
                    else
                        local m = team[name]
                        if m and m.seen and now - m.seen < STALE_MS then Add(Short(name), m.ult, m.pct, IsUnitDead(tag)) end
                    end
                end
            end
        end
    end
    for i = n + 1, ROWS do ultRows[i].row:SetHidden(true) end
end

local function DrawBars(now)
    local combo = DK.GetCombo()
    if not combo and barsShown == 0 and next(team) == nil then return end      -- nothing to do, most of the time
    local show = DK.sv.barsShow and not DK.moving
    local names = {}
    for name, m in pairs(team) do
        if m.lands and now > m.lands + 400 then m.lands, m.live = nil, nil end
        if m.lands then names[#names + 1] = name end
    end
    table.sort(names)

    -- The moment to compare with: my own burst, otherwise the burst leader's.
    local ref = combo and combo.impact
    if not ref then
        local tag = DK.LeaderTag()
        local m = tag and team[GetUnitDisplayName(tag)]
        ref = m and m.lands
    end

    local n, startAt = 0, nil
    local function Add(name, lands)
        if n >= ROWS then return end
        n = n + 1
        local r = barRows[n]
        local left = lands - now
        local off = ref and lands - ref or 0
        local onTime = abs(off) <= ON_TIME
        local c = onTime and GREEN or GOLD
        r.name:SetText(name)
        r.fill:SetDimensions(max(1, BAR_W * min(1, max(0, left) / SPAN)), BAR_H - 8)
        Paint(r.fill, c, 0.85)
        -- "+0.4": lands 0.4 s after the group.
        r.text:SetText(left <= 0 and "hit" or string.format(onTime and "%.1f" or "%.1f  %+.1f", left / 1000, off / 1000))
        r.text:SetColor(c[1], c[2], c[3], 1)
        r.row:SetHidden(false)
    end
    if show then
        -- My own bar counts down from the call on, the others appear with their first press.
        local mine = combo and (IsUnitGrouped("player") or combo.follow or combo.practice) and (DK.Landing() or combo.impact)
        if mine and now <= mine + 400 then
            Add("You", mine)
            -- Before my first press: a mark on my bar. When the bar has shrunk to it, I start.
            local start = combo.numCasts == 0 and combo.first and combo.offs[combo.first] and combo.impact - combo.offs[combo.first]
            if start and start > now then
                startAt = start
                barRows[1].text:SetText(string.format("%.1f  go in %.1f", (mine - now) / 1000, (start - now) / 1000))
            end
        end
        for _, name in ipairs(names) do Add(Short(name), team[name].lands) end
    end
    for i = n + 1, ROWS do barRows[i].row:SetHidden(true) end
    barsShown = n

    startMark:SetHidden(startAt == nil)
    if startAt then
        startMark:ClearAnchors()
        startMark:SetAnchor(TOPLEFT, barRows[1].row, TOPLEFT, NAME_W + 6 + BAR_W * min(1, (combo.impact - startAt) / SPAN) - 1, 1)
    end
    local line = n > 0 and ref and ref > now
    marker:SetHidden(not line)
    if line then
        marker:SetDimensions(2, n * BAR_H)
        marker:ClearAnchors()
        marker:SetAnchor(TOPLEFT, barRows[1].row, TOPLEFT, NAME_W + 6 + BAR_W * min(1, (ref - now) / SPAN), 0)
    end
end

-- /topg test: what the lists look like with a group.
function DK.TeamPreview(lands)
    preview = GetGameTimeMilliseconds() + 4000
    drawnAt = -1e9
    if lands then
        DK.TeamCall("Member 2", lands)
        DK.TeamCall("Member 3", lands + 500)
    end
end

function DK.UpdateTeam(now, busy)
    UpdateSending(now, busy)
    if preview and now > preview then preview, drawnAt = nil, -1e9 end
    if not IsUnitGrouped("player") then
        for name, m in pairs(team) do
            if m.seen then team[name] = nil end         -- heard in a group that is gone
        end
    end
    DrawBars(now)
    if now - drawnAt >= 250 then
        drawnAt = now
        DrawUlts(now)
    end
end

function DK.InitTeam(LGB, handler)
    local p = handler:DeclareProtocol(PROTOCOL_ID, PROTOCOL_NAME)
    p:AddField(LGB.CreateNumericField("ult", { minValue = 0, maxValue = 1048575, trimValues = true }))
    p:AddField(LGB.CreateNumericField("pct", { minValue = 0, maxValue = 100, trimValues = true }))
    p:AddField(LGB.CreateNumericField("left", { minValue = 0, maxValue = 20470, precision = 10, trimValues = true }))
    p:OnData(OnData)
    assert(p:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = true }), "protocol not accepted")
    protocol = p
    -- New members and a fresh login should not wait for my ultimate to change.
    local function Again() sent.ult = nil end
    EM:RegisterForEvent(DK.name .. "Team", EVENT_GROUP_MEMBER_JOINED, Again)
    EM:RegisterForEvent(DK.name .. "Team", EVENT_PLAYER_ACTIVATED, Again)
end
