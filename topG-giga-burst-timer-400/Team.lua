-- Group overview: everyone's ultimate, a bar for every burst combo that is running,
-- and (for the leader) everyone's potion of immovability and everyone's crowd control.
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

local GREY = { 0.55, 0.55, 0.55 }
-- Each list has its own colours (DK.Tint): they follow the colours for everything until one is chosen.
local ULT_GREEN, ULT_GOLD = DK.Tint("Ults", "good"), DK.Tint("Ults", "warn")
local BAR_GREEN, BAR_GOLD = DK.Tint("Bars", "good"), DK.Tint("Bars", "warn")
local POT_GREEN = DK.Tint("Pots", "good")
local CC_GREEN, CC_GOLD = DK.Tint("CC", "good"), DK.Tint("CC", "warn")

-- The buff "Unstoppable" of a potion of immovability: brewed, found or from the alliance war, crown store.
-- The addon's own potion icon: a flask (the glass) and what is in it (the liquid). After a potion is
-- drunk the flask is empty and fills up again while the potion is on cooldown.
local POT_GLASS = DK.addon .. "/art/potion_glass.dds"
local POT_LIQUID = DK.addon .. "/art/potion_liquid.dds"
local LIQUID_TOP, LIQUID_BOTTOM = 26 / 64, 54 / 64      -- where the liquid is in its picture
local POT_CD_W = 48
-- Everyone tells the group when they drink: how long their potion is on cooldown.
local POTION_PROTOCOL_ID, POTION_PROTOCOL_NAME = 505, "DKPerfectPotion"
local POTION_CD = 45000     -- the usual cooldown of a potion, until the real one is known
local potProtocol           -- nil if LibGroupBroadcast is missing
local potTeam = {}          -- name -> { readyAt, total }: what that member told
local potMine = { readyAt = 0, total = POTION_CD }
local potSent = {}          -- what the group last heard from me: readyAt
local potQueued             -- my message while it waits in LibGroupBroadcast
-- Everyone tells the group their version once, so that whoever is behind learns that there is a newer one.
local VERSION_PROTOCOL_ID, VERSION_PROTOCOL_NAME = 506, "DKPerfectVersion"
local verProtocol           -- nil if LibGroupBroadcast is missing
local verTold = false       -- the group has heard my version since the last change of members
local potName               -- the name of the buff "Unstoppable" in the language of the game, false if unknown
local potsDrawn = false
-- A brewed potion of immovability puts no buff on its drinker that anybody could see, not even the
-- drinker: only its other effects show. So everyone's own addon notices the potion when it is drunk -
-- the quickslot starts its cooldown - and reads from the potion's link whether it has the effect
-- "Unstoppable" (number 19 among the effects of a brewed potion) and for how long.
local UNSTOPPABLE = 19
local potLinks = {}         -- quickslot -> the potion that was last in it
local potCooldown = 0       -- cooldown of the quickslot when I last looked
local potEvent              -- my own brewed potion of immovability: { from, to }

-- Crowd control. Everyone measures their own and tells the group; what the game shows on a member is used too.
local CC_PROTOCOL_ID, CC_PROTOCOL_NAME = 501, "DKPerfectCC"
local CC_IMMUNE, BREAK_FREE = 38117, 16565      -- the buff "CC Immunity", and breaking free
local CC_NAME = { "Stun", "Fear", "Disorient", "Knockback", "Levitate", "Charm" }
local CC_TYPE = {
    [ABILITY_TYPE_STUN] = 1, [ABILITY_TYPE_FEAR] = 2, [ABILITY_TYPE_DISORIENT] = 3,
    [ABILITY_TYPE_KNOCKBACK] = 4, [ABILITY_TYPE_LEVITATE] = 5,
}
local CC_RESULT = {
    [ACTION_RESULT_STUNNED] = 1, [ACTION_RESULT_FEARED] = 2, [ACTION_RESULT_DISORIENTED] = 3,
    [ACTION_RESULT_KNOCKBACK] = 4, [ACTION_RESULT_LEVITATED] = 5, [ACTION_RESULT_CHARMED] = 6,
}
-- "Stuns" of the game that are no crowd control: mounting, dismounting, the armory, dodging, being revived.
local CC_IGNORE = {
    [37139] = true, [36434] = true, [36419] = true, [36417] = true, [36432] = true,
    [165424] = true, [156451] = true, [28549] = true, [14644] = true, [14646] = true,
}
local CC_HOLD = 8000        -- a crowd control without a known end is dropped after this long
local CC_NAME_W, CC_BAR_W, CC_TEXT_W = 104, 80, 104
local WHITE = { 0.85, 0.85, 0.85 }
local ccProtocol            -- nil if LibGroupBroadcast is missing
-- Everything that makes immune to crowd control: the general buff (two numbers), the potions of
-- immovability (alliance, crown store, old brewed ones) and the poison that gives it.
local IMMUNE_IDS = { CC_IMMUNE, 28301, 45239, 72930, 86698, 92416, 79458, 79460 }
local immuneIds = {}        -- ability id -> makes immune (other numbers are matched by name, once)
for _, id in ipairs(IMMUNE_IDS) do immuneIds[id] = true end
local immuneNames           -- their names in the language of the game
local immEvent              -- an immunity the game reported to me: { id, from, to }
local ccTeam = {}           -- name -> what that member told: { kind, ccFrom, ccTo, open, immFrom, immTo }
local ccMine = {}           -- my own state: kind, ccFrom, ccTo, immFrom, immTo
local ccSent = {}           -- what the group last heard from me
local ccQueued              -- my message while it waits in LibGroupBroadcast
local ccEvent               -- a crowd control the game reported to me: { kind, id, at, ends }
local ccLength              -- a duration the game reported just before its crowd control
local ccRows, ccHead = {}, nil
local ccReadAt = -1e9
local ccDrawn = false

local protocol              -- nil if LibGroupBroadcast is missing
local team = {}             -- name -> { ult, pct, seen, lands, live }
local sent = { at = -1e9 }  -- what the group last heard from me: ult, pct, lands
local queued                -- my message while it waits in LibGroupBroadcast
local preview               -- /topg test: sample rows until this time
local ultRows, barRows, marker, startMark = {}, {}, nil, nil
local potRows = {}
local drawnAt = -1e9
local barsShown = 0
DK.team = team

local Short = DK.Nick
local Hide, Text, Size, Color, Fill = DK.Hide, DK.Text, DK.Size, DK.Color, DK.Fill

---------------------------------------------------------------------------
-- My ultimate
---------------------------------------------------------------------------
local function UltIn(list)
    for _, e in ipairs(list) do
        local l = e.name ~= "" and DK.Loc(e.name)
        if l and l.slot == ULT_SLOT then return l.cat end
    end
end

local function UltBar()
    local choice = DK.sv.ultBar
    if choice == "front" then return HOTBAR_CATEGORY_PRIMARY end
    if choice == "back" then return HOTBAR_CATEGORY_BACKUP end
    -- Automatic: the ultimate of my setup, otherwise the front bar.
    local set = DK.Setup()
    local cat = UltIn(set.steps) or UltIn(set.buffs)
    if cat then return cat end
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
local out = {}      -- LibGroupBroadcast packs a message at once and does not keep the table
local function Send(now, lands, id, pct)
    if not id then id, pct = MyUlt() end
    out.ult, out.pct, out.left = id, pct, lands and max(10, lands - now - GetLatency()) or 0
    if protocol:Send(out) then
        queued = queued or { since = now }
        queued.ult, queued.pct, queued.lands = id, pct, lands
    else
        sent.at = now           -- not accepted: try again with the next ultimate update
    end
end

-- My status is waiting to go out. Long messages let it go first, so that both fit.
function DK.TeamQueued() return queued ~= nil end

local function UpdateSending(now, busy, grouped)
    if not protocol then return end
    if queued and (DK.sentNow or now - queued.since > 5000) then
        sent.ult, sent.pct, sent.lands, sent.at = queued.ult, queued.pct, queued.lands, now
        queued = nil
    end
    if sent.lands and now > sent.lands then sent.lands = nil end
    if not DK.sv.teamShare or not grouped or (protocol.IsEnabled and not protocol:IsEnabled()) then return end

    local combo = DK.GetCombo()
    local real = combo and not combo.practice and DK.Landing() or nil
    local lands = real and real - now > 300 and real or nil
    if queued then
        -- "Time left" has to be right at the moment the message really goes out.
        if queued.lands or lands then Send(now, lands) end
        return
    end
    if busy then return end     -- a burst call or the leader's name goes first

    -- News about my combo goes out at once: started or moved.
    local news = lands and real - now > 700 and (not sent.lands or abs(lands - sent.lands) > 150)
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
    -- A bar always runs out: a member who stops pressing keeps it until the moment it stood for.
    if data.left > 0 then m.lands, m.live = now + data.left, true end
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

local function Paint(box, c, alpha) Fill(box, c[1], c[2], c[3], alpha) end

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

    -- Potions: above the list of ultimates until it is moved by hand. Each row is only the flask,
    -- the name and the seconds until the next potion.
    if not sv.potX then sv.potX, sv.potY = sv.ultX, sv.ultY - ROWS * ULT_H - 10 end
    local potWin = DK.NewWindow("Pots", ULT_H + NAME_W + POT_CD_W, ROWS * ULT_H, "potX", "potY")
    DK.MoveLabel(potWin, "Group potions")
    for i = 1, ROWS do
        local row = NewRow(potWin, i, ULT_H)
        local icon = WM:CreateControl(nil, row, CT_TEXTURE)
        icon:SetDimensions(ULT_H - 2, ULT_H - 2)
        icon:SetAnchor(LEFT, row, LEFT, 0, 0)
        icon:SetTexture(POT_GLASS)
        icon:SetDrawLevel(2)
        -- The liquid is cut off at the top, so it stands as high as the cooldown has run down.
        local liquid = WM:CreateControl(nil, row, CT_TEXTURE)
        liquid:SetDimensions(ULT_H - 2, ULT_H - 2)
        liquid:SetAnchor(BOTTOMLEFT, icon, BOTTOMLEFT, 0, 0)
        liquid:SetTexture(POT_LIQUID)
        liquid:SetDrawLevel(1)
        liquid:SetHidden(true)
        local name = DK.NewLabel(row, 15, NAME_W - 14, ULT_H, TEXT_ALIGN_LEFT)
        name:SetAnchor(LEFT, row, LEFT, ULT_H + 4, 0)
        name:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        local cd = DK.NewLabel(row, 15, POT_CD_W - 4, ULT_H, TEXT_ALIGN_RIGHT)
        cd:SetAnchor(LEFT, row, LEFT, ULT_H + NAME_W - 10, 0)
        potRows[i] = { row = row, icon = icon, liquid = liquid, cd = cd, name = name }
    end
    DK.ui.potRows = potRows

    -- Crowd control: next to the list of ultimates until it is moved by hand.
    local ccW = CC_NAME_W + CC_BAR_W + CC_TEXT_W + 20
    if not sv.ccX then sv.ccX, sv.ccY = sv.ultX + 132 + floor(ccW / 2) + 16, sv.ultY end
    local ccWin = DK.NewWindow("CC", ccW, (ROWS + 1) * ULT_H, "ccX", "ccY")
    DK.MoveLabel(ccWin, "Group crowd control")
    ccHead = DK.NewLabel(ccWin, 15, ccW - 8, ULT_H, TEXT_ALIGN_LEFT)
    ccHead:SetAnchor(TOPLEFT, ccWin, TOPLEFT, 4, 0)
    ccHead:SetHidden(true)
    for i = 1, ROWS do
        local row = NewRow(ccWin, i + 1, ULT_H)
        local name = DK.NewLabel(row, 15, CC_NAME_W, ULT_H, TEXT_ALIGN_LEFT)
        name:SetAnchor(LEFT, row, LEFT, 0, 0)
        name:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        local back = NewBox(row, CC_BAR_W, 10)
        back:SetAnchor(LEFT, row, LEFT, CC_NAME_W + 4, 0)
        Paint(back, { 0, 0, 0 }, 0.6)
        local fill = NewBox(row, CC_BAR_W, 10)
        fill:SetAnchor(LEFT, back, LEFT, 0, 0)
        local text = DK.NewLabel(row, 15, CC_TEXT_W, ULT_H, TEXT_ALIGN_LEFT)
        text:SetAnchor(LEFT, back, RIGHT, 6, 0)
        ccRows[i] = { row = row, name = name, fill = fill, text = text }
    end
    DK.ui.ccRows, DK.ui.ccHead = ccRows, ccHead
    EM:RegisterForEvent(DK.name .. "CC", EVENT_COMBAT_EVENT, DK.OnCCEvent)
    EM:AddFilterForEvent(DK.name .. "CC", EVENT_COMBAT_EVENT, REGISTER_FILTER_TARGET_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_PLAYER)
end

---------------------------------------------------------------------------
-- Potions of the group
---------------------------------------------------------------------------
-- The name of the buff "Unstoppable" in the language of the game, false if unknown.
local function PotName()
    if potName == nil then
        local name = GetAbilityName(45239)
        potName = name and name ~= "" and zo_strformat("<<1>>", name) or false
    end
    return potName
end

local function ImmuneNames()
    if not immuneNames then
        immuneNames = {}
        for _, id in ipairs(IMMUNE_IDS) do
            local n = GetAbilityName(id)
            n = n and n ~= "" and zo_strformat("<<1>>", n)
            if n then immuneNames[n] = true end
        end
    end
    return immuneNames
end

-- Numbers between 3 and 30 in a text: the seconds of an immunity. The other effects of a potion
-- run for 40 seconds and more, and what it restores is counted in thousands.
local function Seconds(text, least)
    -- The game writes its numbers in colour: "for |cffffff10.4|r seconds".
    text = text:gsub("|c%x%x%x%x%x%x", " "):gsub("|r", " ")
    for number in text:gmatch("%d+[%.,]?%d*") do
        local n = tonumber((number:gsub(",", ".")))
        if n and n >= 3 and n <= 30 and (not least or n < least) then least = n end
    end
    return least
end

-- How long a potion makes immune (ms), nil if it does not; and what was read, for a bug report.
-- Two ways, either is enough: the last number of a brewed potion's link holds its three effects, and
-- the text of the effect says "immune" in every language of the game.
local function LinkImmunity(link)
    if not link or link == "" or GetItemLinkItemType(link) ~= ITEMTYPE_POTION then return nil end
    local data = tonumber(link:match(":(%d+)|h")) or 0
    local effects = { floor(data / 65536) % 64, floor(data / 256) % 64, data % 64 }
    local found = effects[1] == UNSTOPPABLE or effects[2] == UNSTOPPABLE or effects[3] == UNSTOPPABLE
    local texts = {}
    local has, _, text = GetItemLinkOnUseAbilityInfo(link)
    if has and text and text ~= "" then texts[#texts + 1] = text end
    for index = 1, 3 do
        local hasTrait, traitText = GetItemLinkTraitOnUseAbilityInfo(link, index)
        if hasTrait and traitText and traitText ~= "" then texts[#texts + 1] = traitText end
    end
    local pot = PotName()
    local secs, inText
    for _, t in ipairs(texts) do
        local lower = zo_strlower(t)
        if lower:find("immun", 1, true) or lower:find("inmun", 1, true) or pot and lower:find(zo_strlower(pot), 1, true) then
            inText = Seconds(t, inText) or inText or false
            found = true
        end
    end
    -- The seconds from the text that speaks of immunity; otherwise the shortest time of all effects.
    secs = inText or nil
    if found and not secs then
        for _, t in ipairs(texts) do secs = Seconds(t, secs) end
    end
    local report = { link = link, effects = table.concat(effects, ","), texts = texts, immune = found and (secs or 10.4) or false }
    return found and (secs or 10.4) * 1000 or nil, report
end

-- Did I just drink a potion? The quickslot's cooldown has begun.
local function WatchPotion(now)
    local slot = GetCurrentQuickslot()
    if not slot then return end
    local remain, duration = GetSlotCooldownInfo(slot, HOTBAR_CATEGORY_QUICKSLOT_WHEEL)
    remain, duration = remain or 0, duration or 0
    local link = GetSlotItemLink(slot, HOTBAR_CATEGORY_QUICKSLOT_WHEEL)
    if link and link ~= "" then potLinks[slot] = link end
    -- My potion's cooldown, for the list: read while a potion is in the quickslot, counted down otherwise.
    if link and link ~= "" and GetItemLinkItemType(link) == ITEMTYPE_POTION then
        if remain > 0 then
            if duration >= 5000 then potMine.total = duration end
            potMine.readyAt = now + remain
        elseif potMine.readyAt > now then
            potMine.readyAt = now
        end
    end
    if duration >= 5000 and remain > potCooldown + 1000 and remain > duration - 1500 then
        local ms, report = LinkImmunity(potLinks[slot])
        if ms then potEvent = { from = now, to = now + ms } end
        -- Kept in the saved settings: what the last potion looked like to the addon.
        report = report or { link = potLinks[slot] or "", immune = false }
        report.time, report.cooldown, report.version = GetTimeString(), duration, DK.version
        DK.sv.lastPotion = report
        if DK.checking then
            DK.Msg(ms and string.format("potion drunk: immune for %.1f s (effects %s)", ms / 1000, report.effects or "?")
                or "potion drunk: no immunity found in it (effects " .. (report.effects or "?") .. ")")
        end
    end
    potCooldown = remain
end

-- Tells the group when I drank: how long until my next potion. Like the other small messages it is
-- replaced every frame while it waits, so that the time is right when it really goes out.
local potOut = {}
local function SharePotion(now, grouped)
    local share = potProtocol and DK.sv.teamShare and grouped and not (potProtocol.IsEnabled and not potProtocol:IsEnabled())
    if potQueued and (not share or DK.sentNow or now - potQueued.since > 3000) then
        if share then potSent.readyAt = potQueued.readyAt end
        potQueued = nil
    end
    if not share then return end
    local ready = max(potMine.readyAt, now)
    -- News: I drank (the cooldown is longer than the group knows), or the group has not heard from me yet.
    if potQueued or potSent.readyAt == nil or ready > max(potSent.readyAt, now) + 1000 then
        potOut.left = max(0, ready - now - GetLatency())
        -- The message that waits already says exactly this (the time goes out in tenths of a second).
        local tenths = floor(potOut.left / 100 + 0.5)
        -- Written again twice a second all the same: a broadcast the game refused is lost otherwise.
        if potQueued and potQueued.tenths == tenths and now - potQueued.wrote < 500 and not DK.rewrite then return end
        if potProtocol:Send(potOut) then
            potQueued = potQueued or { since = now }
            potQueued.readyAt, potQueued.tenths, potQueued.wrote = ready, tenths, now
        end
    end
end

local function ShareVersion(grouped)
    if verTold or not verProtocol or not grouped or DK.fighting
        or (verProtocol.IsEnabled and not verProtocol:IsEnabled()) then return end
    if verProtocol:Send({ build = DK.build }) then verTold = true end
end

local function OnVersion(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    if data.build > DK.build and data.build > (DK.newest or 0) then
        DK.newest = data.build
        DK.Msg("|cFFC832A newer version of this addon is out: " .. DK.VersionText(data.build) .. "|r (you have " .. DK.version .. ", "
            .. GetUnitDisplayName(tag) .. " has the new one). Type |cFFC832/topg update|r to open the download page.")
        if DK.RefreshSettings then DK.RefreshSettings() end
    end
end
DK.OnVersionData = OnVersion

local function OnPotion(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    local name, now = GetUnitDisplayName(tag), GetGameTimeMilliseconds()
    local m = potTeam[name] or { readyAt = 0, total = POTION_CD }
    potTeam[name] = m
    -- A cooldown that is longer than what was left: they just drank, and this is the whole of it.
    if data.left > max(0, m.readyAt - now) + 1000 then m.total = max(data.left, 5000) end
    m.readyAt = now + data.left
end
DK.OnPotionData = OnPotion

local function DrawPots(now)
    local n = 0
    -- cd: ms until the member's next potion (0 = ready, nil = not known), total: the whole cooldown
    local function Add(name, cd, total)
        if n >= ROWS then return end
        n = n + 1
        local r = potRows[n]
        -- The flask is green: full = the next potion is ready, filling up = on cooldown.
        -- An empty grey glass = this member's addon does not tell.
        local c = cd and POT_GREEN or GREY
        local full = not cd and 0 or cd <= 0 and 1 or max(0, 1 - cd / max(1, total or POTION_CD))
        Text(r.name, name)
        Color(r.name, c[1], c[2], c[3], 1)
        Color(r.icon, c[1], c[2], c[3], cd and 1 or 0.5)
        Hide(r.liquid, full <= 0)
        if full > 0 then
            local top = LIQUID_BOTTOM - full * (LIQUID_BOTTOM - LIQUID_TOP)
            Size(r.liquid, ULT_H - 2, (ULT_H - 2) * (1 - top))
            r.liquid:SetTextureCoords(0, 1, top, 1)
            Color(r.liquid, c[1], c[2], c[3], 0.85)
        end
        Text(r.cd, not cd and "" or cd <= 0 and "ready" or string.format("%.0f s", cd / 1000))
        Color(r.cd, c[1], c[2], c[3], 1)
        Hide(r.row, false)
    end
    if DK.sv.potList and not DK.moving then
        if preview then
            Add("You", 38000, 45000)
            Add("Member 2", 12000, 45000)
            Add("Member 3", 0, 45000)
            Add("Member 4")
        else
            local list, count = DK.Roster(now)
            for i = 1, count do
                local p = list[i]
                if p.online then
                    local m = p.me and potMine or potTeam[p.name]
                    Add(p.me and "You" or p.short, m and max(0, m.readyAt - now) or nil, m and m.total or nil)
                end
            end
        end
    end
    for i = n + 1, ROWS do Hide(potRows[i].row, true) end
end

---------------------------------------------------------------------------
-- Crowd control of the group
---------------------------------------------------------------------------
-- My own crowd control and immunity are always visible to my game, so every member measures their own
-- and tells the group in one tiny message. What the game shows me on a member directly is used as well,
-- so a member without the addon is not missing completely.
local function IsImmunity(id, name)
    local known = immuneIds[id]
    if known == nil then
        name = name and name ~= "" and zo_strformat("<<1>>", name)
        known = name and ImmuneNames()[name] or false
        immuneIds[id] = known
    end
    return known
end

-- What the buffs of this unit say: the crowd control with its begin and end, the immunity with its
-- begin and end (all in ms). A crowd control without an end comes back with kind and begin only.
local function ReadCC(tag, now)
    local kind, ccFrom, ccTo, immFrom, immTo, immBy
    for i = 1, GetNumBuffs(tag) do
        local name, began, ends, _, _, _, _, effect, abilityType, _, id = GetUnitBuffInfo(tag, i)
        began, ends = (began or 0) * 1000, (ends or 0) * 1000
        local k = effect == BUFF_EFFECT_TYPE_DEBUFF and not CC_IGNORE[id] and CC_TYPE[abilityType]
        if k then
            if ends <= began then
                if not kind then kind, ccFrom = k, began end
            elseif ends > now and (not ccTo or ends > ccTo) then
                kind, ccFrom, ccTo = k, began, ends
            end
        elseif ends > now and (not immTo or ends > immTo) and IsImmunity(id, name) then
            immFrom, immTo, immBy = began, ends, id
        end
    end
    return kind, ccFrom, ccTo, immFrom, immTo, immBy
end

-- Some crowd control never shows up as a buff: the game only reports that it hit me.
function DK.OnCCEvent(_, result, isError, abilityName, _, _, _, _, _, _, hitValue, _, _, _, _, _, abilityId)
    if abilityId == BREAK_FREE then ccEvent = nil return end
    -- Every hit and every heal on me comes through here: only these three kinds of news matter.
    if not CC_RESULT[result] and result ~= ACTION_RESULT_EFFECT_GAINED_DURATION and result ~= ACTION_RESULT_EFFECT_FADED then return end
    local now = GetGameTimeMilliseconds()
    -- An immunity that is not among my buffs (a potion, perhaps) is still reported with its length.
    if IsImmunity(abilityId, abilityName) then
        if result == ACTION_RESULT_EFFECT_GAINED_DURATION and hitValue and hitValue >= 300 and hitValue <= 60000 then
            immEvent = { id = abilityId, from = now, to = now + hitValue }
        elseif result == ACTION_RESULT_EFFECT_FADED and immEvent and immEvent.id == abilityId then
            immEvent = nil
        end
        return
    end
    local kind = not isError and not CC_IGNORE[abilityId] and CC_RESULT[result]
    if kind then
        local l = ccLength
        ccEvent = { kind = kind, id = abilityId, at = now, ends = l and l.id == abilityId and now - l.at < 100 and l.at + l.ms or nil }
    elseif result == ACTION_RESULT_EFFECT_GAINED_DURATION and hitValue and hitValue >= 300 and hitValue <= 30000 then
        if ccEvent and ccEvent.id == abilityId and now - ccEvent.at < 100 then ccEvent.ends = ccEvent.at + hitValue
        else ccLength = { id = abilityId, at = now, ms = hitValue } end
    elseif result == ACTION_RESULT_EFFECT_FADED and ccEvent and ccEvent.id == abilityId then
        ccEvent = nil
    end
end

local function MyCC(now)
    local kind, ccFrom, ccTo, immFrom, immTo, immBy = ReadCC("player", now)
    local i = immEvent
    if i and (now >= i.to or IsUnitDead("player")) then immEvent, i = nil, nil end
    if i and (not immTo or i.to > immTo) then immFrom, immTo, immBy = i.from, i.to, i.id end
    WatchPotion(now)
    local p = potEvent
    if p and (now >= p.to or IsUnitDead("player")) then potEvent, p = nil, nil end
    if p and (not immTo or p.to > immTo) then immFrom, immTo, immBy = p.from, p.to, "potion" end
    local e = ccEvent
    -- Over: it ran out, I died, immunity began after it, or the game no longer has me stunned.
    if e and (IsUnitDead("player") or (e.ends and now >= e.ends) or now - e.at > CC_HOLD
        or (immFrom and immFrom > e.at + 300)
        or (not e.ends and now - e.at > 1000 and not IsPlayerStunned())) then
        ccEvent, e = nil, nil
    end
    if e and not kind then kind, ccFrom, ccTo = e.kind, e.at, e.ends end
    return kind, ccFrom, ccTo, immFrom, immTo, immBy
end

local function Differs(a, b)
    if a == nil or b == nil then return a ~= b end
    return abs(a - b) > 300
end

-- "Time left" has to be right at the moment the message really goes out: while it waits in
-- LibGroupBroadcast it is replaced every frame, like the burst call.
local ccOut = {}
local function SendCC(now)
    local s, ping = ccMine, GetLatency()
    local cc = s.kind and s.ccTo and max(100, s.ccTo - now - ping) or 0
    local imm = s.immTo and max(0, s.immTo - now - ping) or 0
    -- The message that waits already says exactly this (the times go out in tenths of a second).
    local c, i = floor(cc / 100 + 0.5), floor(imm / 100 + 0.5)
    -- Written again twice a second all the same: a broadcast the game refused is lost otherwise.
    if ccQueued and ccQueued.kind == s.kind and ccQueued.c == c and ccQueued.i == i and now - ccQueued.wrote < 500
        and not DK.rewrite then return end
    ccOut.kind, ccOut.cc, ccOut.imm = s.kind or 0, cc, imm
    if ccProtocol:Send(ccOut) then
        ccQueued = ccQueued or { since = now }
        ccQueued.kind, ccQueued.ccTo, ccQueued.immTo, ccQueued.c, ccQueued.i, ccQueued.wrote = s.kind, s.ccTo, s.immTo, c, i, now
    end
end

-- true: my own state was read again (ten times a second)
local function UpdateCC(now, grouped)
    if not ccQueued and now - ccReadAt < 100 then return false end
    local share = ccProtocol and DK.sv.teamShare and grouped and not (ccProtocol.IsEnabled and not ccProtocol:IsEnabled())
    if ccQueued and (not share or DK.sentNow or now - ccQueued.since > 3000) then
        if share then ccSent = ccQueued end
        ccQueued = nil
    end
    if ccQueued then SendCC(now) end
    if now - ccReadAt < 100 then return false end
    ccReadAt = now
    local s = ccMine
    local was, wasImmune = s.kind, s.immTo ~= nil
    local immBy
    s.kind, s.ccFrom, s.ccTo, s.immFrom, s.immTo, immBy = MyCC(now)
    if DK.checking and (s.kind ~= was or (s.immTo ~= nil) ~= wasImmune) then
        DK.Msg(string.format("my crowd control: %s, immune: %s%s", s.kind and (CC_NAME[s.kind] .. (s.ccTo and string.format(" %.1f s", (s.ccTo - now) / 1000) or "")) or "none",
            s.immTo and string.format("%.1f s by %s", (s.immTo - now) / 1000, immBy == "potion" and "my brewed potion" or zo_strformat("<<1>>", GetAbilityName(immBy) or "") .. " (" .. immBy .. ")") or "no", share and "  (told to the group)" or "  (not told: " .. (ccProtocol and "sharing is off or no group" or "no LibGroupBroadcast") .. ")"))
    end
    if share and not ccQueued then
        -- What ran out needs no message: the others count down by themselves.
        if ccSent.kind and ccSent.ccTo and now >= ccSent.ccTo then ccSent.kind, ccSent.ccTo = nil, nil end
        if ccSent.immTo and now >= ccSent.immTo then ccSent.immTo = nil end
        if s.kind ~= ccSent.kind or Differs(s.ccTo, ccSent.ccTo) or Differs(s.immTo, ccSent.immTo) then SendCC(now) end
    end
    return true
end

local function OnCC(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    local name, now = GetUnitDisplayName(tag), GetGameTimeMilliseconds()
    if DK.checking then
        DK.Msg(string.format("%s tells: %s, immune: %s", name, data.kind > 0 and (CC_NAME[data.kind] or "CC") .. (data.cc > 0 and string.format(" %.1f s", data.cc / 1000) or "") or "no crowd control",
            data.imm > 0 and string.format("%.1f s", data.imm / 1000) or "no"))
    end
    local m = ccTeam[name] or {}
    ccTeam[name] = m
    if data.kind > 0 then
        local to = data.cc > 0 and now + data.cc or nil
        if m.kind ~= data.kind or not m.ccTo or m.ccTo <= now or (to and not m.open and Differs(to, m.ccTo)) then m.ccFrom = now end
        m.kind, m.ccTo, m.open = data.kind, to or now + CC_HOLD, to == nil
    else
        m.kind, m.ccTo, m.open = nil, nil, nil
    end
    if data.imm > 0 then
        local to = now + data.imm
        if not m.immTo or m.immTo <= now or Differs(to, m.immTo) then m.immFrom = now end
        m.immTo = to
    else
        m.immTo = nil
    end
end
DK.OnCCData = OnCC

local ccSeen = {}       -- group tag -> what the last look at that member's buffs gave

-- One member: what they told me and what I can see on them, whichever runs longer.
local function MemberCC(tag, name, now, near)
    local kind, ccFrom, ccTo, immFrom, immTo, open
    if near then
        -- Reading every buff of every member is the dearest part of this list: each member's are
        -- read on every second drawing, and at once when something that was read has run out.
        local s = ccSeen[tag]
        if not s then s = { at = -1e9 } ccSeen[tag] = s end
        if s.name ~= name or now < s.at or now - s.at >= 190 or (s.ccTo and s.ccTo <= now) or (s.immTo and s.immTo <= now) then
            s.name, s.at = name, now
            s.kind, s.ccFrom, s.ccTo, s.immFrom, s.immTo = ReadCC(tag, now)
        end
        kind, ccFrom, ccTo, immFrom, immTo = s.kind, s.ccFrom, s.ccTo, s.immFrom, s.immTo
        open = kind ~= nil and ccTo == nil
    end
    local m = ccTeam[name]
    if m then
        if m.kind and m.ccTo > now and (not kind or open or (not m.open and m.ccTo > ccTo)) then
            kind, ccFrom, ccTo, open = m.kind, m.ccFrom, m.ccTo, m.open
        end
        if m.immTo and m.immTo > now and (not immTo or m.immTo > immTo) then immFrom, immTo = m.immFrom, m.immTo end
    end
    return kind, ccFrom, ccTo, immFrom, immTo, open
end

-- /topg dump: every effect on me and on each group member, as the game shows them to me right now.
-- Kept in the saved settings, so that what a potion or a stun really looks like can be read afterwards.
function DK.DumpEffects()
    local now = GetGameTimeMilliseconds() / 1000
    local dump = { time = GetTimeString(), version = DK.version, units = {} }
    local function Read(tag, label)
        local list, immune = {}, nil
        for i = 1, GetNumBuffs(tag) do
            local name, began, ends, _, _, _, _, effect, abilityType, _, id = GetUnitBuffInfo(tag, i)
            name = zo_strformat("<<1>>", name or "")
            began, ends = began or 0, ends or 0
            -- name | number | seconds in all | seconds left | buff (1) or debuff (2) | kind of ability
            list[#list + 1] = string.format("%s|%d|%.1f|%.1f|%d|%d", name, id or 0, ends - began, ends > 0 and ends - now or 0, effect or 0, abilityType or 0)
            if IsImmunity(id, name) then immune = string.format("%s (%d), %.1f s left", name, id, ends - now) end
        end
        dump.units[#dump.units + 1] = { who = label, near = tag == "player" or IsUnitInGroupSupportRange(tag), effects = list }
        DK.Msg(string.format("%s: %d effects, %s", label, #list, #list == 0 and "the game shows me nothing for this player" or immune and "immune by " .. immune or "no immunity among them"))
    end
    Read("player", "You")
    for i = 1, GetGroupSize() do
        local tag = GetGroupUnitTagByIndex(i)
        if tag and IsUnitOnline(tag) and not AreUnitsEqual(tag, "player") then Read(tag, GetUnitDisplayName(tag)) end
    end
    DK.sv.dump = dump
    DK.Msg("Saved. Type /reloadui so that it is written to the disk.")
end

local function DrawCC(now)
    local n, inCC, immune, free = 0, 0, 0, 0
    -- off: "dead" or "far" instead of a state
    local function Add(name, kind, ccFrom, ccTo, immFrom, immTo, open, off)
        if n >= ROWS then return end
        n = n + 1
        local r = ccRows[n]
        local c, text, part = WHITE, "-", nil
        if off then
            c, text = GREY, off
        elseif kind then
            inCC = inCC + 1
            c, text, part = CC_GOLD, CC_NAME[kind] or "CC", 1
            if ccTo and not open then
                text = string.format("%s %.1f", text, max(0, ccTo - now) / 1000)
                part = (ccTo - now) / max(1, ccTo - ccFrom)
            end
        elseif immTo then
            immune = immune + 1
            c, text, part = CC_GREEN, string.format("immune %.1f", max(0, immTo - now) / 1000), (immTo - now) / max(1, immTo - immFrom)
        else
            free = free + 1
        end
        Text(r.name, name)
        Color(r.name, c[1], c[2], c[3], 1)
        Text(r.text, text)
        Color(r.text, c[1], c[2], c[3], 1)
        Hide(r.fill, not part)
        if part then
            Size(r.fill, max(1, CC_BAR_W * max(0, min(1, part))), 10)
            Paint(r.fill, c, 0.9)
        end
        Hide(r.row, false)
    end
    if DK.sv.ccList and not DK.moving then
        if preview then
            Add("You", 1, now - 900, now + 2100)
            Add("Member 2", nil, nil, nil, now - 2000, now + 5000)
            Add("Member 3")
            Add("Member 4", nil, nil, nil, nil, nil, nil, "far")
        else
            local list, count = DK.Roster(now)
            for i = 1, count do
                local p = list[i]
                if p.online then
                    if p.me then
                        local s = ccMine
                        if p.dead then Add("You", nil, nil, nil, nil, nil, nil, "dead")
                        else Add("You", s.kind, s.ccFrom, s.ccTo, s.immFrom, s.immTo, s.kind ~= nil and s.ccTo == nil) end
                    elseif p.dead then
                        Add(p.short, nil, nil, nil, nil, nil, nil, "dead")
                    -- Too far to see, and they never told me anything: nothing is known.
                    elseif not p.near and not ccTeam[p.name] then
                        Add(p.short, nil, nil, nil, nil, nil, nil, "far")
                    else
                        Add(p.short, MemberCC(p.tag, p.name, now, p.near))
                    end
                end
            end
        end
    end
    for i = n + 1, ROWS do Hide(ccRows[i].row, true) end
    Hide(ccHead, n == 0)
    if n > 0 then
        Text(ccHead, string.format("|c%s%d in CC|r    |c%s%d immune|r    |cD9D9D9%d not immune|r", DK.Hex(CC_GOLD), inCC, DK.Hex(CC_GREEN), immune, free))
    end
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
        local c = dead and GREY or pct >= 100 and ULT_GREEN or ULT_GOLD
        Text(r.name, name)
        Color(r.name, c[1], c[2], c[3], 1)
        Text(r.pct, DK.Percent(pct))
        Color(r.pct, c[1], c[2], c[3], 1)
        Size(r.fill, max(1, FILL_W * pct / 100), 8)
        Paint(r.fill, c, 0.9)
        Hide(r.row, false)
    end
    if DK.sv.ultShow and not DK.moving then
        if preview then
            local id, pct = MyUlt()
            Add("You", id, pct)
            Add("Member 2", id, 100)
            Add("Member 3", id, 64)
            Add("Member 4", id, 12)
        else
            local list, count = DK.Roster(now)
            for i = 1, count do
                local p = list[i]
                if p.online then
                    if p.me then
                        local id, pct = MyUlt()
                        Add(p.short, id, pct, p.dead)
                    else
                        local m = team[p.name]
                        if m and m.seen and now - m.seen < STALE_MS then Add(p.short, m.ult, m.pct, p.dead) end
                    end
                end
            end
        end
    end
    for i = n + 1, ROWS do Hide(ultRows[i].row, true) end
end

local barNames = {}

-- One bar. n: the rows so far; gives back the new number. text: instead of the time left.
local function AddBar(n, name, lands, now, ref, text)
    if n >= ROWS then return n end
    n = n + 1
    local r = barRows[n]
    local left = lands - now
    local off = ref and lands - ref or 0
    local onTime = abs(off) <= ON_TIME
    local c = onTime and BAR_GREEN or BAR_GOLD
    Text(r.name, name)
    Size(r.fill, max(1, BAR_W * min(1, max(0, left) / SPAN)), BAR_H - 8)
    Paint(r.fill, c, 0.85)
    -- "+0.4": lands 0.4 s after the group.
    Text(r.text, text or left <= 0 and "hit" or string.format(onTime and "%.1f" or "%.1f  %+.1f", left / 1000, off / 1000))
    Color(r.text, c[1], c[2], c[3], 1)
    Hide(r.row, false)
    return n
end

local function DrawBars(now)
    local combo = DK.GetCombo()
    local show = DK.sv.barsShow and not DK.moving
    local count = 0
    for name, m in pairs(team) do
        if m.lands and now > m.lands + 400 then m.lands, m.live = nil, nil end
        if m.lands then count = count + 1 barNames[count] = name end
    end
    for i = #barNames, count + 1, -1 do barNames[i] = nil end
    -- Nothing runs and nothing is on screen: that is most of the time.
    if barsShown == 0 and not (show and (combo or count > 0)) then return end
    table.sort(barNames)

    -- The moment to compare with: my own burst, otherwise the burst leader's.
    local ref = combo and combo.impact
    if not ref then
        local tag = DK.LeaderTag()
        local m = tag and team[GetUnitDisplayName(tag)]
        ref = m and m.lands
    end

    local n, startAt = 0, nil
    if show then
        -- My own bar counts down from the call on, the others appear with their first press.
        local mine = combo and (DK.grouped or combo.follow or combo.practice or DK.sv.soloShow) and (DK.Landing() or combo.impact)
        if mine and now <= mine + 400 then
            -- Before my first press: a mark on my bar. When the bar has shrunk to it, I start.
            local start = combo.numCasts == 0 and combo.first and combo.offs[combo.first] and combo.impact - combo.offs[combo.first]
            local text
            if start and start > now then
                startAt = start
                text = string.format("%.1f  go in %.1f", (mine - now) / 1000, (start - now) / 1000)
            end
            n = AddBar(n, "You", mine, now, ref, text)
        end
        for i = 1, count do n = AddBar(n, Short(barNames[i]), team[barNames[i]].lands, now, ref) end
    end
    for i = n + 1, ROWS do Hide(barRows[i].row, true) end
    barsShown = n

    Hide(startMark, startAt == nil)
    if startAt then
        startMark:ClearAnchors()
        startMark:SetAnchor(TOPLEFT, barRows[1].row, TOPLEFT, NAME_W + 6 + BAR_W * min(1, (combo.impact - startAt) / SPAN) - 1, 1)
    end
    local line = n > 0 and ref and ref > now
    Hide(marker, not line)
    if line then
        Size(marker, 2, n * BAR_H)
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

local ccRead = false    -- my own state was read again in the last frame

function DK.UpdateTeam(now, busy)
    local grouped = DK.grouped
    UpdateSending(now, busy, grouped)
    -- While a call or my own status waits to go out, the small messages behind it are written
    -- again in every frame as well, so that the order in which they leave stays the same.
    if queued then DK.rewrite = true end
    -- The potion: while a message waits, when my state was just read, and while the group has not heard from me.
    if potQueued or ccRead or potSent.readyAt == nil then SharePotion(now, grouped) end
    ShareVersion(grouped)
    if preview and now > preview then preview, drawnAt = nil, -1e9 end
    if not grouped then
        for name, m in pairs(team) do
            if m.seen then team[name] = nil end         -- heard in a group that is gone
        end
        if next(ccTeam) then ccTeam = {} end
        if next(potTeam) then potTeam = {} end
    end
    DrawBars(now)
    ccRead = UpdateCC(now, grouped)
    if ccRead and (DK.sv.ccList or ccDrawn) then
        DrawCC(now)
        ccDrawn = DK.sv.ccList
    end
    if now - drawnAt >= 250 then
        drawnAt = now
        DrawUlts(now)
        if DK.sv.potList or potsDrawn then
            DrawPots(now)
            potsDrawn = DK.sv.potList
        end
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
    -- Crowd control has its own tiny message, so that older versions are not disturbed by it.
    local c = handler:DeclareProtocol(CC_PROTOCOL_ID, CC_PROTOCOL_NAME)
    c:AddField(LGB.CreateNumericField("kind", { minValue = 0, maxValue = 7 }))
    c:AddField(LGB.CreateNumericField("cc", { minValue = 0, maxValue = 12700, precision = 100, trimValues = true }))
    c:AddField(LGB.CreateNumericField("imm", { minValue = 0, maxValue = 25500, precision = 100, trimValues = true }))
    c:OnData(OnCC)
    assert(c:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = true }), "crowd control protocol not accepted")
    ccProtocol = c
    -- And one for the potion cooldown.
    local q = handler:DeclareProtocol(POTION_PROTOCOL_ID, POTION_PROTOCOL_NAME)
    q:AddField(LGB.CreateNumericField("left", { minValue = 0, maxValue = 102300, precision = 100, trimValues = true }))
    q:OnData(OnPotion)
    assert(q:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = true }), "potion protocol not accepted")
    potProtocol = q
    -- And the version. Only outside combat: it is never urgent.
    local v = handler:DeclareProtocol(VERSION_PROTOCOL_ID, VERSION_PROTOCOL_NAME)
    v:AddField(LGB.CreateNumericField("build", { minValue = 0, maxValue = 65535, trimValues = true }))
    v:OnData(OnVersion)
    assert(v:Finalize({ isRelevantInCombat = false, replaceQueuedMessages = true }), "version protocol not accepted")
    verProtocol = v
    -- New members and a fresh login should not wait for my ultimate to change,
    -- and they learn that I report my crowd control.
    local function Again() sent.ult, ccSent.kind, potSent.readyAt, verTold = nil, false, nil, false end
    EM:RegisterForEvent(DK.name .. "Team", EVENT_GROUP_MEMBER_JOINED, Again)
    EM:RegisterForEvent(DK.name .. "Team", EVENT_PLAYER_ACTIVATED, Again)
end
