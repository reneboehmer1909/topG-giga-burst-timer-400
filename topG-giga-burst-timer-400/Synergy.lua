-- Synergy tracker: which synergies are on cooldown, for me and for every member whose addon tells.
-- A player can take the same synergy only once every 20 seconds. The game reports "effect gained"
-- with the synergy's own ability when I take one (this is how the addon Cooldowns finds them, and the
-- list of abilities below is the one it uses). One row per player: the icons of the synergies that
-- are on cooldown, each with the seconds left. A synergy that is ready again is simply not there.
-- The icon is the one of the skill that gives the synergy (the dragonknight's talons for Ignite, the
-- orb for Combustion ...), not the plain icon of the synergy's own ability. When I take a synergy the
-- addon also keeps the icon the game itself showed in the prompt for it, and uses that from then on.
local DK = DKPerfect
local EM, WM = EVENT_MANAGER, WINDOW_MANAGER
local max, min = math.max, math.min

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local PROTOCOL_ID, PROTOCOL_NAME = 510, "DKPerfectSynergy"
local COOLDOWN = 20000
local ROWS, ROW_H = 12, 28
local NAME_W, CELL_W, CELLS = 96, 54, 5
local ICONS = "/esoui/art/icons/"
local GREEN, GOLD = DK.color.good, DK.color.warn

-- The place of a synergy in this list is what the group is told: only ever add at the end.
local SYNERGIES = {
    { 48040, icon = "ability_dragonknight_010" },             -- Ignite (Dragonknight talons)
    { 67717, icon = "ability_dragonknight_006" },             -- Shackle (Dragonknight standard)
    { 48052, 63512, 85434, 95926, icon = "ability_undaunted_004b" }, -- Combustion (orbs) and the shards
    { 43769, icon = "ability_sorcerer_liquid_lightning" },    -- Conduit (lightning splash)
    { 48085, icon = "ability_sorcerer_greater_storm_atronach" }, -- Charged Lightning (atronach)
    { 48938, 48939, icon = "ability_templar_solar_disturbance" }, -- Gravity Crush (nova)
    { 22270, icon = "ability_templar_extended_ritual" },      -- Purify (cleansing ritual)
    { 25172, icon = "ability_nightblade_018" },               -- Soul Leech (soul shred)
    { 37729, icon = "ability_nightblade_015" },               -- Hidden Refresh (consuming darkness)
    { 85576, icon = "ability_warden_007" },                   -- Harvest (healing seed)
    { 88892, icon = "ability_warden_005_b" },                 -- Icy Escape (frozen retreat)
    { 115567, 115571, icon = "ability_necromancer_004_b" },   -- Grave Robber (boneyard)
    { 118610, icon = "ability_necromancer_010_b" },           -- Pure Agony (agony totem)
    { 39451, 41997, 42019, icon = "ability_undaunted_003_b" }, -- Black Widows (trapping webs)
    { 39519, 41965, icon = "ability_undaunted_001_b" },       -- Blood Altar
    { 39424, 42196, icon = "ability_undaunted_005" },         -- Bone Shield
    { 41840, icon = "ability_undaunted_002_a" },              -- Radiate (inner fire)
    { 58813, icon = "ability_werewolf_005_b" },               -- Feeding Frenzy (werewolf)
    { 141971, icon = "ability_u23_bloodball_chokeonit" },     -- Sanguine Burst (lady thorn)
    { 167044, icon = "achievement_trial_cr_flavor_3" },       -- Gryphon's Reprisal
    { 190646, icon = "ability_arcanist_016_b" },              -- Passage (arcanist gate)
    { 191080, icon = "ability_arcanist_004" },                -- Runebreak (arcanist)
    { 241235, icon = "ability_undaunted_002_a" },             -- Recovery Convergence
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

local Short = DK.Nick
local Hide, Text, Color = DK.Hide, DK.Text, DK.Color
local function Clean(name) return name and name ~= "" and zo_strlower(zo_strformat("<<1>>", name)) or "" end

-- The game offers a synergy with a prompt that has the name of the synergy and an icon. Every one it
-- offers me is noted by its name.
local offered = {}
function DK.OnSynergyOffered()
    local has, name, icon = GetCurrentSynergyInfo()
    if has and name and name ~= "" and icon and icon ~= "" then offered[Clean(name)] = icon end
end

-- The icon for a synergy: the one the game showed me for it, else the one of the skill that gives it.
function DK.SynergyIcon(index)
    local seen = DK.sv.synIcons and DK.sv.synIcons[index]
    if seen then return seen end
    local s = SYNERGIES[index]
    return s.icon and ICONS .. s.icon .. ".dds" or GetAbilityIcon(s[1])
end

-- In the game this only gets what I did myself: the filter below sees to it.
function DK.OnSynergyEvent(_, result, isError, _, _, _, _, _, _, _, _, _, _, _, _, _, abilityId)
    local index = byId[abilityId]
    if not index or isError then return end
    if result ~= ACTION_RESULT_EFFECT_GAINED and result ~= ACTION_RESULT_EFFECT_GAINED_DURATION then return end
    local now = GetGameTimeMilliseconds()
    -- The prompt I just used had the game's own icon for this synergy: keep it.
    local icon = offered[Clean(GetAbilityName(abilityId))]
    if icon then
        DK.sv.synIcons = DK.sv.synIcons or {}
        if DK.sv.synIcons[index] ~= icon then
            DK.sv.synIcons[index] = icon
            for _, r in ipairs(rows) do for _, cell in ipairs(r.cells) do cell.index = nil end end
        end
    end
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
    EM:RegisterForEvent(DK.name .. "SynergyOffer", EVENT_SYNERGY_ABILITY_CHANGED, DK.OnSynergyOffered)
    EM:RegisterForEvent(DK.name .. "Synergy", EVENT_COMBAT_EVENT, DK.OnSynergyEvent)
    EM:AddFilterForEvent(DK.name .. "Synergy", EVENT_COMBAT_EVENT, REGISTER_FILTER_SOURCE_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_PLAYER)
end

local order, sortList = {}, nil
local function ByReady(a, b)
    if sortList[a] ~= sortList[b] then return sortList[a] < sortList[b] end
    return a < b
end

local function Draw(now)
    local n = 0
    -- A member whose synergies are all ready again needs no row and no look at all.
    for name, list in pairs(team) do
        for index, ready in pairs(list) do
            if ready <= now then list[index] = nil end
        end
        if next(list) == nil then team[name] = nil end
    end
    -- list: synergy number -> when it is ready again
    local function Add(name, list)
        if next(list) == nil then return end
        for i = #order, 1, -1 do order[i] = nil end
        for index, ready in pairs(list) do
            if ready > now then order[#order + 1] = index else list[index] = nil end
        end
        if #order == 0 or n >= ROWS then return end
        -- The one that is ready first stands first.
        if #order > 1 then
            sortList = list
            table.sort(order, ByReady)
        end
        n = n + 1
        local r = rows[n]
        Text(r.name, name)
        Color(r.name, GOLD[1], GOLD[2], GOLD[3], 1)
        for c, cell in ipairs(r.cells) do
            local index = order[c]
            Hide(cell.icon, index == nil)
            Hide(cell.text, index == nil)
            if index then
                if cell.index ~= index then
                    cell.index = index
                    cell.icon:SetTexture(DK.SynergyIcon(index))
                end
                Text(cell.text, string.format("%.0f", (list[index] - now) / 1000))
                Color(cell.text, GOLD[1], GOLD[2], GOLD[3], 1)
            end
        end
        Hide(r.row, false)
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
    for i = n + 1, ROWS do Hide(rows[i].row, true) end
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
    if not DK.grouped and next(team) then team = {} end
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
