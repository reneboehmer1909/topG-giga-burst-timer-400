-- Synergy tracker: which synergies are on cooldown, for me and for every member whose addon tells.
-- A player can take the same synergy only once every 20 seconds. The game reports "effect gained"
-- with the synergy's own ability when I take one (this is how the addon Cooldowns finds them, and the
-- list of abilities below is the one it uses). One row per player: the icons of the synergies that
-- are on cooldown, each with the seconds left. A synergy that is ready again is simply not there.
local DK = DKPerfect
local EM, WM = EVENT_MANAGER, WINDOW_MANAGER
local max, min = math.max, math.min

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local PROTOCOL_ID, PROTOCOL_NAME = 510, "DKPerfectSynergy"
local COOLDOWN = 20000
local ROWS, ROW_H = 12, 22
local NAME_W, CELL_W, CELLS = 96, 46, 5
local GREEN, GOLD = DK.color.good, DK.color.warn

-- The place of a synergy in this list is what the group is told: only ever add at the end.
local SYNERGIES = {
    { 48040 },                          -- Ignite (Dragonknight talons)
    { 67717 },                          -- Shackle (Dragonknight standard)
    { 48052, 63512, 85434, 95926 },     -- Combustion (orbs) and the shards
    { 43769 },                          -- Conduit (lightning splash)
    { 48085 },                          -- Charged Lightning (atronach)
    { 48938, 48939 },                   -- Gravity Crush (nova)
    { 22270 },                          -- Purify (cleansing ritual)
    { 25172 },                          -- Soul Leech (soul shred)
    { 37729 },                          -- Hidden Refresh (consuming darkness)
    { 85576 },                          -- Harvest (healing seed)
    { 88892 },                          -- Icy Escape (frozen retreat)
    { 115567, 115571 },                 -- Grave Robber (boneyard)
    { 118610 },                         -- Pure Agony (agony totem)
    { 39451, 41997, 42019 },            -- Black Widows (trapping webs)
    { 39519, 41965 },                   -- Blood Altar
    { 39424, 42196 },                   -- Bone Shield
    { 41840 },                          -- Radiate (inner fire)
    { 58813 },                          -- Feeding Frenzy (werewolf)
    { 141971 },                         -- Sanguine Burst (lady thorn)
    { 167044 },                         -- Gryphon's Reprisal
    { 190646 },                         -- Passage (arcanist gate)
    { 191080 },                         -- Runebreak (arcanist)
    { 241235 },                         -- Recovery Convergence
}
local byId = {}
for index, ids in ipairs(SYNERGIES) do
    for _, id in ipairs(ids) do byId[id] = index end
end

local protocol              -- nil if LibGroupBroadcast is missing
local mine = {}             -- synergy number -> when it is ready again
local team = {}             -- name -> { synergy number -> when it is ready again }
local preview               -- /topg test: samples until this time
local rows = {}
local drawnAt, drawn = -1e9, false

local function Short(name) return (name:gsub("^@", "")) end

-- In the game this only gets what I did myself: the filter below sees to it.
function DK.OnSynergyEvent(_, result, isError, _, _, _, _, _, _, _, _, _, _, _, _, _, abilityId)
    local index = byId[abilityId]
    if not index or isError then return end
    if result ~= ACTION_RESULT_EFFECT_GAINED and result ~= ACTION_RESULT_EFFECT_GAINED_DURATION then return end
    local now = GetGameTimeMilliseconds()
    -- One synergy is reported more than once: the cooldown starts with the first report.
    if mine[index] and mine[index] - now > COOLDOWN - 1000 then return end
    mine[index] = now + COOLDOWN
    if protocol and DK.sv.teamShare and IsUnitGrouped("player") and not (protocol.IsEnabled and not protocol:IsEnabled()) then
        protocol:Send({ syn = index })
    end
end

local function OnData(tag, data)
    if AreUnitsEqual(tag, "player") or not SYNERGIES[data.syn] then return end
    local name = GetUnitDisplayName(tag)
    team[name] = team[name] or {}
    -- On its way for about half a second.
    team[name][data.syn] = GetGameTimeMilliseconds() + COOLDOWN - 500
end
DK.OnSynergyData = OnData

function DK.BuildSynergy()
    local w = NAME_W + CELLS * CELL_W + 8
    local win = DK.NewWindow("Synergy", w, ROWS * ROW_H, "synX", "synY")
    DK.MoveLabel(win, "Synergy cooldowns")
    for i = 1, ROWS do
        local row = WM:CreateControl(nil, win, CT_CONTROL)
        row:SetDimensions(w, ROW_H)
        row:SetAnchor(TOPLEFT, win, TOPLEFT, 4, (i - 1) * ROW_H)
        row:SetHidden(true)
        local name = DK.NewLabel(row, 15, NAME_W - 4, ROW_H, TEXT_ALIGN_LEFT)
        name:SetAnchor(LEFT, row, LEFT, 0, 0)
        name:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        local cells = {}
        for n = 1, CELLS do
            local icon = WM:CreateControl(nil, row, CT_TEXTURE)
            icon:SetDimensions(ROW_H - 2, ROW_H - 2)
            icon:SetAnchor(LEFT, row, LEFT, NAME_W + (n - 1) * CELL_W, 0)
            local text = DK.NewLabel(row, 15, CELL_W - ROW_H, ROW_H, TEXT_ALIGN_LEFT)
            text:SetAnchor(LEFT, icon, RIGHT, 2, 0)
            cells[n] = { icon = icon, text = text }
        end
        rows[i] = { row = row, name = name, cells = cells }
    end
    DK.ui.synergyRows = rows
    EM:RegisterForEvent(DK.name .. "Synergy", EVENT_COMBAT_EVENT, DK.OnSynergyEvent)
    EM:AddFilterForEvent(DK.name .. "Synergy", EVENT_COMBAT_EVENT, REGISTER_FILTER_SOURCE_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_PLAYER)
end

local function Draw(now)
    local n = 0
    -- list: synergy number -> when it is ready again
    local function Add(name, list)
        local order = {}
        for index, ready in pairs(list) do
            if ready > now then order[#order + 1] = index else list[index] = nil end
        end
        if #order == 0 or n >= ROWS then return end
        -- The one that is ready first stands first.
        table.sort(order, function(a, b) if list[a] ~= list[b] then return list[a] < list[b] end return a < b end)
        n = n + 1
        local r = rows[n]
        r.name:SetText(name)
        r.name:SetColor(GOLD[1], GOLD[2], GOLD[3], 1)
        for c, cell in ipairs(r.cells) do
            local index = order[c]
            cell.icon:SetHidden(index == nil)
            cell.text:SetHidden(index == nil)
            if index then
                if cell.index ~= index then
                    cell.index = index
                    cell.icon:SetTexture(GetAbilityIcon(SYNERGIES[index][1]))
                end
                cell.text:SetText(string.format("%.0f", (list[index] - now) / 1000))
                cell.text:SetColor(GOLD[1], GOLD[2], GOLD[3], 1)
            end
        end
        r.row:SetHidden(false)
    end
    if DK.sv.synShow and not DK.moving then
        if preview then
            Add("You", { [1] = now + 14000, [3] = now + 6000 })
            Add("Member 2", { [2] = now + 18000 })
        else
            Add("You", mine)
            for i = 1, GetGroupSize() do
                local tag = GetGroupUnitTagByIndex(i)
                if tag and not AreUnitsEqual(tag, "player") then
                    local name = GetUnitDisplayName(tag)
                    if team[name] then Add(Short(name), team[name]) end
                end
            end
        end
    end
    for i = n + 1, ROWS do rows[i].row:SetHidden(true) end
    return n > 0
end

-- /topg test: what the rows look like.
function DK.SynergyPreview()
    preview, drawnAt = GetGameTimeMilliseconds() + 4000, -1e9
end

function DK.UpdateSynergy(now)
    if preview and now > preview then preview, drawnAt = nil, -1e9 end
    if now - drawnAt < 250 then return end
    drawnAt = now
    if not IsUnitGrouped("player") and next(team) then team = {} end
    if DK.sv.synShow and (preview or next(mine) or next(team)) or drawn then
        drawn = Draw(now)
    end
end

function DK.InitSynergy(LGB, handler)
    local p = handler:DeclareProtocol(PROTOCOL_ID, PROTOCOL_NAME)
    p:AddField(LGB.CreateNumericField("syn", { minValue = 0, maxValue = 63 }))
    p:OnData(OnData)
    assert(p:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = false }), "synergy protocol not accepted")
    protocol = p
end
