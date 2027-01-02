-- A warning to block when an enemy pulls or charges, and for every enemy who wears Rush of Agony
-- or Dark Convergence the time until their set can pull again.
-- Found the way the addon Block Pooky finds it, with the same abilities: the game reports "effect gained"
-- when a pull lands on me or on someone next to me, and a charge shows when its hit lands on me.
-- Whoever is pulled by one of the two sets tells the group.
-- And a big text while I stand in a Negate, also found the way Block Pooky finds it: the field's effect on me.
-- And the kill target: an enemy Sorcerer who goes through us with Streak is remembered, told to the
-- group and marked the first time a crosshair touches them.
local DK = DKPerfect
local EM, WM = EVENT_MANAGER, WINDOW_MANAGER
local max, min = math.max, math.min

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
-- The two sets that pull. Each works once in a while (cd), for each enemy who wears it.
-- Rush of Agony pulls 0.8 s after it triggers, Dark Convergence 1 s after.
local SETS = {
    { id = 159279, cd = 8000, label = "Agony", full = "Rush of Agony", protocolId = 502, protocolName = "DKPerfectAgony" },
    { id = 159385, cd = 25000, label = "DC", full = "Dark Convergence", protocolId = 503, protocolName = "DKPerfectConvergence" },
}
local WARN_MS = 2500        -- the pull comes 0.8 s after the set triggers, its damage after 2 s
local SAME_MS = 2000        -- reports this close together are the same pull
local FORGET_MS = 45000     -- an enemy whose set was not seen for this long leaves the list
local ROWS, ROW_H = 5, 22
local NAME_W, BAR_W = 130, 80
local GREEN, GOLD = DK.Tint("Agony", "good"), DK.Tint("Agony", "warn")         -- the list of pull sets
local BLOCK_GOLD = DK.Tint("Block", "warn")                                      -- the big BLOCK
local NEG_GREEN, NEG_GOLD = DK.Tint("Negate", "good"), DK.Tint("Negate", "warn") -- IN NEGATE, OUT OF NEGATE

-- Pulls, found when their effect lands: Rush of Agony, Dark Convergence, Fiery Grip, Unrelenting Grip,
-- Chains of Devastation, Silver Leash, Teleport Strike, Lotus Fan, Ambush.
local PULLS = { 159279, 159385, 20492, 20496, 20499, 40336, 18346, 25494, 25485 }
-- Charges, which the game only shows when their hit lands: Stampede, Critical Charge, Critical Rush.
local CHARGES = { [21061] = true, [28448] = true, [38782] = true }
local trigger = {}          -- ability id -> its name if it is one of them, false if not (worked out once)
local triggerNames          -- their names in the language of the game: morphs have other numbers
-- The game's own target markers, for the enemies who wear Rush of Agony: one each, then they are used again.
local MARKS = { TARGET_MARKER_TYPE_EIGHT, TARGET_MARKER_TYPE_SEVEN, TARGET_MARKER_TYPE_SIX, TARGET_MARKER_TYPE_FIVE }
local lastMark = 0

-- Streak and Bolt Escape: the skill and the stuns it leaves on the players it went through.
local STREAKS = { 23236, 28482, 132946, 23234, 23235 }
local KILL_PROTOCOL_ID, KILL_PROTOCOL_NAME = 508, "DKPerfectKill"
local KILL_MS = 45000       -- a kill target nobody was hit by for this long is forgotten
local KILL_MARK = TARGET_MARKER_TYPE_ONE    -- its own marker: the pull sets use the last four
local killProtocol          -- nil if LibGroupBroadcast is missing
local streak = {}           -- ability id -> is it one of them (other numbers are matched by name, once)
local streakNames
local kills = {}            -- number made from the enemy's name -> { name, at }
local killTold = {}         -- the same number -> when I last told my group

-- Negate Magic, Suppression Field, Absorption Field: the field puts an effect of that name on me.
local NEGATES = { 27706, 28341, 28348 }
local NEGATE_MAX = 13000    -- a field lasts 12 s: an effect whose end the game never reported is dropped then
local NEGATE_HOLD = 300     -- the field renews its effect: gaps shorter than this are not "out"
local negate = {}           -- ability id -> is it one of them (worked out once)
local negateNames
local negSlots = {}         -- effect slot -> when the game reported the field's effect on me
local negOnAt = -1e9        -- when I was last known to stand in one
local inNegate, negOutUntil = false, 0
local negPreview            -- /topg test: "in" until this time
local negText
local wearers = {}          -- key made from the enemy's name and the set -> { name, at, set, mark }
local told = {}             -- the same key -> when I last told my group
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
local function Key(number, index) return number + 65536 * (index - 1) end

-- The name of this ability if it is a pull or a charge to block, otherwise false.
local function Trigger(id, name)
    local known = trigger[id]
    if known == nil then
        if not triggerNames then
            triggerNames = {}
            for _, list in ipairs({ PULLS, CHARGES }) do
                for key, value in pairs(list) do
                    local n = Clean(GetAbilityName(value == true and key or value))
                    if n ~= "" then triggerNames[n] = true end
                end
            end
            for _, set in ipairs(SETS) do
                local n = Clean(GetAbilityName(set.id))
                set.name = n ~= "" and n or false
            end
        end
        local clean = Clean(name)
        if clean == "" then clean = Clean(GetAbilityName(id)) end
        known = triggerNames[clean] and clean or false
        for _, pull in ipairs(PULLS) do
            if pull == id then known = clean ~= "" and clean or "Pull" end
        end
        if CHARGES[id] then known = clean ~= "" and clean or "Charge" end
        trigger[id] = known
    end
    return known
end

local function InMyGroup(name)
    for i = 1, GetGroupSize() do
        local tag = GetGroupUnitTagByIndex(i)
        if tag and Clean(GetUnitName(tag)) == name then return true end
    end
    return false
end

-- The game tells no addon where an enemy stands, so nothing can be drawn over an enemy's head directly.
-- But its own target marker can be put on the player under my crosshair: the first time I aim at an
-- enemy whose Rush of Agony was seen, they get one, and the game keeps it over their head.
local function MarkUnderCrosshair()
    local pulls, targets = DK.sv.agonyMark and next(wearers) ~= nil, DK.sv.killMark and next(kills) ~= nil
    if not pulls and not targets then return end
    if not DoesUnitExist("reticleover") or not IsUnitPlayer("reticleover") or not IsUnitAttackable("reticleover") then return end
    local name = Clean(GetUnitName("reticleover"))
    if name == "" then return end
    -- The kill target comes first and has its own marker. It also takes the place of another marker;
    -- only the same one is never given twice, because that would take it away again.
    local k = targets and kills[Number(name)]
    if k and (not k.name or k.name == name) then
        k.name = name
        if GetUnitTargetMarkerType("reticleover") ~= KILL_MARK then AssignTargetMarkerToReticleTarget(KILL_MARK) end
        return
    end
    if not pulls then return end
    local w
    for index = 1, #SETS do
        local found = wearers[Key(Number(name), index)]
        if found and (not found.name or found.name == name) then
            found.name = name
            w = w or found
        end
    end
    if not w then return end
    -- A marker somebody already gave them stays; giving the same one twice would take it away again.
    if GetUnitTargetMarkerType("reticleover") ~= TARGET_MARKER_TYPE_NONE then return end
    if not w.mark then
        lastMark = lastMark % #MARKS + 1
        w.mark = MARKS[lastMark]
    end
    AssignTargetMarkerToReticleTarget(w.mark)
end

local function IsNegate(id, name)
    local known = negate[id]
    if known == nil then
        if not negateNames then
            negateNames = {}
            for _, n in ipairs(NEGATES) do
                negate[n] = true
                local text = Clean(GetAbilityName(n))
                if text ~= "" then negateNames[text] = true end
            end
        end
        known = negate[id] or negateNames[Clean(name)] or false
        negate[id] = known
    end
    return known
end

-- The game reports the field's effect on me when I walk in, and its end when I walk out.
function DK.OnNegateEffect(_, change, slot, effectName, _, _, _, _, _, _, _, _, _, _, _, abilityId)
    if not DK.sv.negateWarn or not IsNegate(abilityId, effectName) then return end
    if change == EFFECT_RESULT_FADED then negSlots[slot] = nil
    else negSlots[slot] = GetGameTimeMilliseconds() end
end

-- scan: also look through my buffs, so that a report that never came changes nothing.
local function UpdateNegate(now, scan)
    if not DK.sv.negateWarn then
        if next(negSlots) ~= nil then negSlots = {} end     -- what was seen before it was switched off is old
    elseif scan then
        for slot, at in pairs(negSlots) do
            if now - at > NEGATE_MAX then negSlots[slot] = nil end
        end
        for i = 1, GetNumBuffs("player") do
            local name, _, _, _, _, _, _, _, _, _, id = GetUnitBuffInfo("player", i)
            if IsNegate(id, name) then negOnAt = now break end
        end
    end
    local dead = IsUnitDead("player")
    if dead then negOnAt = -1e9 elseif next(negSlots) ~= nil then negOnAt = now end
    local on = negPreview ~= nil or (DK.sv.negateWarn and not dead and not DK.moving and now - negOnAt < NEGATE_HOLD)
    if on and not inNegate then
        inNegate = true
        negText:SetText("IN NEGATE")
        if DK.sv.sound and not negPreview then PlaySound(SOUNDS.DUEL_START) end
    elseif inNegate and not on then
        inNegate = false
        -- Walking out is said as clearly as walking in.
        if dead or DK.moving or not DK.sv.negateWarn then negOutUntil = 0 negText:SetText("")
        else
            negOutUntil = now + 1500
            negText:SetText("OUT OF NEGATE")
            negText:SetColor(NEG_GREEN[1], NEG_GREEN[2], NEG_GREEN[3], 1)
        end
    end
    if negPreview and now > negPreview then negPreview = nil end
    if inNegate then
        if (now % 300) < 170 then negText:SetColor(NEG_GOLD[1], NEG_GOLD[2], NEG_GOLD[3], 1) else negText:SetColor(1, 1, 1, 1) end
    elseif negOutUntil > 0 and now >= negOutUntil then
        negOutUntil = 0
        negText:SetText("")
    end
end

local function IsStreak(id, name)
    local known = streak[id]
    if known == nil then
        if not streakNames then
            streakNames = {}
            for _, n in ipairs(STREAKS) do
                streak[n] = true
                local text = Clean(GetAbilityName(n))
                if text ~= "" then streakNames[text] = true end
            end
        end
        known = streak[id] or streakNames[Clean(name)] or false
        streak[id] = known
    end
    return known
end

local function CanShare(protocol)
    return protocol ~= nil and DK.sv.teamShare and IsUnitGrouped("player") and not (protocol.IsEnabled and not protocol:IsEnabled())
end

local function Warn(now, what, name)
    if not DK.sv.agonyWarn or now - warnedAt < WARN_MS then return end
    warnedAt, warnUntil = now, now + WARN_MS
    blockText:SetText("BLOCK")
    blockSub:SetText(name and what .. " - " .. name or what)
    blockSub:SetColor(BLOCK_GOLD[1], BLOCK_GOLD[2], BLOCK_GOLD[3], 1)
    if DK.sv.sound then PlaySound(SOUNDS.DUEL_START) end
end

-- An enemy's set (index in SETS) just pulled. name is nil when a group member told me.
-- hitMe: the pull landed on me.
local function Pulled(index, number, name, now, hitMe)
    local set, key = SETS[index], Key(number, index)
    local w = wearers[key]
    if w and now - w.at < SAME_MS then
        w.name = w.name or name
    else
        wearers[key] = { name = name or (w and w.name), at = now, set = set, mark = w and w.mark }
        MarkUnderCrosshair()
        Warn(now, set.name or set.full, name or (w and w.name))
    end
    if hitMe and CanShare(set.protocol) and now - (told[key] or -1e9) > set.cd / 2 then
        told[key] = now
        set.protocol:Send({ who = number })
    end
end

-- A pull or a charge the game reported. Like Block Pooky: the source has a name and is not me.
-- A pull that lands on me always counts, also from a group member (a duel); one that lands on
-- somebody else only if it does not come from my own group.
local function Incoming(what, abilityId, sourceName, sourceType, targetName, targetType)
    local name, me = Clean(sourceName), Clean(GetUnitName("player"))
    if name == "" or name == me then return end
    local hitMe = targetType == COMBAT_UNIT_TYPE_PLAYER or Clean(targetName) == me
    if not hitMe and (sourceType == COMBAT_UNIT_TYPE_GROUP or InMyGroup(name)) then return end
    local now = GetGameTimeMilliseconds()
    for index, set in ipairs(SETS) do
        if abilityId == set.id or what == set.name then
            Pulled(index, Number(name), name, now, hitMe)
            return
        end
    end
    Warn(now, what, name)
end

-- An enemy went through us with Streak: that one is the kill target now. name is nil when a group
-- member told me.
local function Streaked(number, name, now, hitMe)
    local k = kills[number]
    local fresh = not k or now - k.at > SAME_MS
    kills[number] = { name = name or (k and k.name), at = now }
    if fresh and DK.sv.killMark then
        -- Said in the place of the block warning, but only as its small line: it is no order to block.
        if warnUntil <= now then
            warnUntil = now + WARN_MS
            blockText:SetText("")
            blockSub:SetText("KILL TARGET" .. (kills[number].name and " - " .. kills[number].name or ""))
            blockSub:SetColor(BLOCK_GOLD[1], BLOCK_GOLD[2], BLOCK_GOLD[3], 1)
        end
        MarkUnderCrosshair()
    end
    if hitMe and CanShare(killProtocol) and now - (killTold[number] or -1e9) > 5000 then
        killTold[number] = now
        killProtocol:Send({ who = number })
    end
end

-- Streak as the game reports it: the same rule as for a pull. On me it always counts, on somebody
-- else only if it does not come from my own group.
local function StreakEvent(sourceName, sourceType, targetName, targetType)
    local name, me = Clean(sourceName), Clean(GetUnitName("player"))
    if name == "" or name == me then return end
    local hitMe = targetType == COMBAT_UNIT_TYPE_PLAYER or Clean(targetName) == me
    if not hitMe and (sourceType == COMBAT_UNIT_TYPE_GROUP or InMyGroup(name)) then return end
    Streaked(Number(name), name, GetGameTimeMilliseconds(), hitMe)
end

local function OnKillData(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    Streaked(data.who, nil, GetGameTimeMilliseconds(), false)
end
DK.OnKillData = OnKillData

-- In the game this only gets "effect gained" that is no error: the filters below see to it.
function DK.OnAgonyEvent(_, result, isError, abilityName, _, _, sourceName, sourceType, targetName, targetType, _, _, _, _, _, _, abilityId)
    if result ~= ACTION_RESULT_EFFECT_GAINED or isError then return end
    -- Seen before and neither a pull nor Streak: that is nearly every event.
    if trigger[abilityId] == false and streak[abilityId] == false and not DK.checking then return end
    if IsStreak(abilityId, abilityName) then StreakEvent(sourceName, sourceType, targetName, targetType) end
    local what = Trigger(abilityId, abilityName)
    if DK.checking and sourceName and sourceName ~= "" and Clean(sourceName) ~= Clean(GetUnitName("player")) then
        DK.Msg(string.format("effect %s (%d) from %s, on %s%s", Clean(abilityName), abilityId, Clean(sourceName),
            targetType == COMBAT_UNIT_TYPE_PLAYER and "me" or "someone else", what and "  |cFFC832<- block warning|r" or ""))
    end
    if what then Incoming(what, abilityId, sourceName, sourceType, targetName, targetType) end
end

-- In the game this only gets damage that landed on me.
function DK.OnChargeEvent(_, _, isError, abilityName, _, _, sourceName, sourceType, targetName, _, _, _, _, _, _, _, abilityId)
    if isError then return end
    if IsStreak(abilityId, abilityName) then StreakEvent(sourceName, sourceType, targetName, COMBAT_UNIT_TYPE_PLAYER) return end
    if not CHARGES[abilityId] then return end
    Incoming(Trigger(abilityId, abilityName), abilityId, sourceName, sourceType, targetName, COMBAT_UNIT_TYPE_PLAYER)
end

-- /topg check: shows in the chat what the game reports and what the group tells, to find out why
-- a warning or a bar did not come.
function DK.AgonyDebug()
    DK.checking = not DK.checking
    DK.Msg(DK.checking and "Check is on. The chat now lists: every effect that others put on you or on players next to you "
        .. "(a line marked \"block warning\" is one the addon warns about), your own crowd control as the addon sees it, "
        .. "and what your group members tell about theirs. Type /topg check again to switch it off."
        or "Check is off.")
end

local function OnData(index, tag, data)
    if AreUnitsEqual(tag, "player") then return end
    -- On its way for about half a second.
    Pulled(index, data.who, nil, GetGameTimeMilliseconds() - 500, false)
end
DK.OnPullData = OnData
function DK.OnAgonyData(tag, data) OnData(1, tag, data) end

---------------------------------------------------------------------------
-- The warning and the list
---------------------------------------------------------------------------
function DK.BuildAgony()
    local blockWin = DK.NewWindow("Block", 700, 96, "blockX", "blockY")
    DK.MoveLabel(blockWin, "Block warning")
    blockText = DK.NewLabel(blockWin, 58, 700, 64)
    blockText:SetAnchor(TOP, blockWin, TOP, 0, 0)
    blockSub = DK.NewLabel(blockWin, 22, 700, 28)
    blockSub:SetAnchor(TOP, blockText, BOTTOM, 0, 0)
    blockSub:SetColor(BLOCK_GOLD[1], BLOCK_GOLD[2], BLOCK_GOLD[3], 1)

    local negWin = DK.NewWindow("Negate", 700, 64, "negateX", "negateY")
    DK.MoveLabel(negWin, "Negate warning")
    negText = DK.NewLabel(negWin, 52, 700, 60)
    negText:SetAnchor(TOP, negWin, TOP, 0, 0)
    DK.ui.negText = negText
    EM:RegisterForEvent(DK.name .. "Negate", EVENT_EFFECT_CHANGED, DK.OnNegateEffect)
    EM:AddFilterForEvent(DK.name .. "Negate", EVENT_EFFECT_CHANGED, REGISTER_FILTER_UNIT_TAG, "player")

    local w = NAME_W + BAR_W + 110
    local win = DK.NewWindow("Agony", w, (ROWS + 1) * ROW_H, "agonyX", "agonyY")
    DK.MoveLabel(win, "Enemy pull sets")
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
        local text = DK.NewLabel(row, 15, 96, ROW_H, TEXT_ALIGN_LEFT)
        text:SetAnchor(LEFT, back, RIGHT, 6, 0)
        rows[i] = { row = row, name = name, fill = fill, text = text }
    end
    DK.ui.agonyRows, DK.ui.agonyHead, DK.ui.blockText, DK.ui.blockSub = rows, head, blockText, blockSub

    EM:RegisterForEvent(DK.name .. "Agony", EVENT_RETICLE_TARGET_CHANGED, MarkUnderCrosshair)
    EM:RegisterForEvent(DK.name .. "Agony", EVENT_COMBAT_EVENT, DK.OnAgonyEvent)
    EM:AddFilterForEvent(DK.name .. "Agony", EVENT_COMBAT_EVENT, REGISTER_FILTER_COMBAT_RESULT, ACTION_RESULT_EFFECT_GAINED)
    EM:AddFilterForEvent(DK.name .. "Agony", EVENT_COMBAT_EVENT, REGISTER_FILTER_IS_ERROR, false)
    for _, result in ipairs({ ACTION_RESULT_DAMAGE, ACTION_RESULT_CRITICAL_DAMAGE }) do
        local id = DK.name .. "Charge" .. result
        EM:RegisterForEvent(id, EVENT_COMBAT_EVENT, DK.OnChargeEvent)
        EM:AddFilterForEvent(id, EVENT_COMBAT_EVENT, REGISTER_FILTER_TARGET_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_PLAYER)
        EM:AddFilterForEvent(id, EVENT_COMBAT_EVENT, REGISTER_FILTER_COMBAT_RESULT, result)
        EM:AddFilterForEvent(id, EVENT_COMBAT_EVENT, REGISTER_FILTER_IS_ERROR, false)
    end
end

local function Draw(now)
    local n, soonest, ready, pulls, target = 0, nil, false, 0, nil
    -- left: ms until this enemy's set can pull again, 0 or less = it can. Without a set: a kill target.
    local function Add(name, left, set)
        n = n + 1
        if set then
            pulls = pulls + 1
            if left and left > 0 then soonest = min(soonest or left, left) else ready = true end
        else
            target = target or name
        end
        if n > ROWS then return end
        local r = rows[n]
        local c = left and left > 0 and GREEN or GOLD
        r.name:SetText(name)
        r.name:SetColor(c[1], c[2], c[3], 1)
        r.text:SetText(not set and "KILL" or left and left > 0 and string.format("%s %.1f", set.label, left / 1000) or set.label .. " ready")
        r.text:SetColor(c[1], c[2], c[3], 1)
        r.fill:SetHidden(not (left and left > 0))
        if left and left > 0 then
            r.fill:SetDimensions(max(1, BAR_W * min(1, left / set.cd)), 10)
            r.fill:SetCenterColor(c[1], c[2], c[3], 0.9)
            r.fill:SetEdgeColor(c[1], c[2], c[3], 0.9)
        end
        r.row:SetHidden(false)
    end
    -- Kill targets first: the one who streaked last on top.
    if DK.sv.killMark and not DK.moving and not preview then
        local list = {}
        for number, k in pairs(kills) do
            if now - k.at > KILL_MS then kills[number] = nil else list[#list + 1] = k end
        end
        table.sort(list, function(a, b) return a.at > b.at end)
        for _, k in ipairs(list) do Add(k.name or "Sorcerer (via group)") end
    end
    if DK.sv.agonyShow and not DK.moving then
        if preview then
            Add("Enemy Sorc")
            Add("Enemy One", 5200, SETS[1])
            Add("Enemy Two", 0, SETS[2])
        else
            local list = {}
            for key, w in pairs(wearers) do
                if now - w.at > FORGET_MS + w.set.cd then wearers[key] = nil else list[#list + 1] = w end
            end
            -- The one who can pull first is on top.
            table.sort(list, function(a, b) return a.at + a.set.cd < b.at + b.set.cd end)
            for _, w in ipairs(list) do Add(w.name or "Enemy (via group)", w.at + w.set.cd - now, w.set) end
        end
    end
    for i = min(n, ROWS) + 1, ROWS do rows[i].row:SetHidden(true) end
    head:SetHidden(n == 0)
    if n > 0 then
        if pulls == 0 then head:SetText("|c" .. DK.Hex(GOLD) .. "Kill target: " .. target .. "|r")
        elseif ready then head:SetText("|c" .. DK.Hex(GOLD) .. "Enemy pull: possible now|r")
        else head:SetText(string.format("|c%sEnemy pull: next in %.1f s|r", DK.Hex(GREEN), soonest / 1000)) end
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
        blockSub:SetColor(BLOCK_GOLD[1], BLOCK_GOLD[2], BLOCK_GOLD[3], 1)
    end
    if DK.sv.negateWarn then negPreview = now + 2000 end
end

function DK.UpdateAgony(now)
    if preview and now > preview then preview, drawnAt = nil, -1e9 end
    if warnUntil > 0 then
        if now >= warnUntil or DK.moving then
            warnUntil = 0
            blockText:SetText("")
            blockSub:SetText("")
        elseif (now % 300) < 170 then blockText:SetColor(BLOCK_GOLD[1], BLOCK_GOLD[2], BLOCK_GOLD[3], 1)
        else blockText:SetColor(1, 1, 1, 1) end
    end
    local scan = now - drawnAt >= 100
    UpdateNegate(now, scan)
    if not scan then return end
    drawnAt = now
    if DK.sv.agonyShow and (preview or next(wearers)) or DK.sv.killMark and next(kills) or drawn then
        drawn = Draw(now)
    end
end

function DK.InitAgony(LGB, handler)
    -- One tiny message for each set: versions that only know the first are not disturbed by the second.
    for index, set in ipairs(SETS) do
        local p = handler:DeclareProtocol(set.protocolId, set.protocolName)
        p:AddField(LGB.CreateNumericField("who", { minValue = 0, maxValue = 65535 }))
        p:OnData(function(tag, data) OnData(index, tag, data) end)
        assert(p:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = false }), set.full .. " protocol not accepted")
        set.protocol = p
    end
    local k = handler:DeclareProtocol(KILL_PROTOCOL_ID, KILL_PROTOCOL_NAME)
    k:AddField(LGB.CreateNumericField("who", { minValue = 0, maxValue = 65535 }))
    k:OnData(OnKillData)
    assert(k:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = false }), "kill target protocol not accepted")
    killProtocol = k
end
