-- Crew plan: the burst leader loads everyone's skills, plans each member's setup, and shares it.
-- A plan can also be made ahead of time for an @name, with skills picked from the game's skill lines.
-- Skills travel as ability ids, so it works between different game languages.
local DK = DKPerfect
local max, min, floor = math.max, math.min, math.floor

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local PROTOCOL_ID, PROTOCOL_NAME = 498, "DKPerfectCrew"
local REQUEST, LOADOUT, PLAN, RESULT = 0, 1, 2, 3
local FORMAT = 1
local WORD_BITS, WORDS_PER_PART, MAX_PARTS = 24, 7, 8   -- one part always fits into one broadcast
local ANSWER_MS, TRIES = 7000, 4
local FIRST_SLOT, LAST_SLOT = 3, 8
local BARS = { HOTBAR_CATEGORY_PRIMARY, HOTBAR_CATEGORY_BACKUP }
local APPLIED, DECLINED = 1, 2

local protocol
local clock, lastNow = 0, nil       -- runs only outside combat, because nothing is sent in combat
local queue = {}                    -- parts waiting to be sent
local inFlight                      -- { part, since }: handed to LibGroupBroadcast, not sent yet
local jobs = {}                     -- @name -> { kind, words, id, tries, deadline }
local incoming = {}                 -- sender + kind + id -> { parts, count, since }
local pending                       -- plan waiting for the end of combat
local replyDue                      -- a leader asked for my skills
local nextId = 0
DK.crewState = {}                   -- @name -> text for the menu

local function Changed()
    if DK.RefreshSettings then DK.RefreshSettings() end
    if DK.RefreshPlanner then DK.RefreshPlanner() end
end
local function SetState(name, text) DK.crewState[name] = text Changed() end

---------------------------------------------------------------------------
-- Skills as numbers: ability id * 2, +1 for scribed skills
---------------------------------------------------------------------------
local function SlotRef(slot, cat)
    local id = GetSlotBoundId(slot, cat)
    if not id or id <= 0 then return nil end
    local crafted = ACTION_TYPE_CRAFTED_ABILITY and GetSlotType(slot, cat) == ACTION_TYPE_CRAFTED_ABILITY
    return id * 2 + (crafted and 1 or 0)
end

function DK.RefName(ref)
    local id = floor(ref / 2)
    local name
    if ref % 2 == 1 then name = GetCraftedAbilityDisplayName(id) else name = GetAbilityName(id) end
    if not name or name == "" then return "#" .. id end
    return zo_strformat("<<1>>", name)
end

function DK.RefIcon(ref)
    local id = floor(ref / 2)
    if ref % 2 == 1 then
        -- A scribed skill: the icon of its grimoire.
        local icon = GetCraftedAbilityIcon and GetCraftedAbilityIcon(id)
        if icon and icon ~= "" then return icon end
        id = GetAbilityIdForCraftedAbilityId(id)
    end
    return GetAbilityIcon(id)
end

-- Name of the skill as it is on my own bars, or nil.
local function SlottedName(ref)
    for _, cat in ipairs(BARS) do
        for slot = FIRST_SLOT, LAST_SLOT do
            if SlotRef(slot, cat) == ref then return zo_strformat("<<1>>", GetSlotName(slot, cat)) end
        end
    end
    -- A plan made without seeing my bars may know the same skill under another id.
    local want = zo_strlower(DK.RefName(ref))
    for _, cat in ipairs(BARS) do
        for slot = FIRST_SLOT, LAST_SLOT do
            local name = SlotRef(slot, cat) and zo_strformat("<<1>>", GetSlotName(slot, cat))
            if name and zo_strlower(name) == want then return name end
        end
    end
end
DK.SlottedName = SlottedName

-- Everything on my own bars, front bar first, as the numbers the plans use.
function DK.MyRefs()
    local refs, seen = {}, {}
    for _, cat in ipairs(BARS) do
        for slot = FIRST_SLOT, LAST_SLOT do
            local ref = SlotRef(slot, cat)
            if ref and not seen[ref] then seen[ref] = true refs[#refs + 1] = ref end
        end
    end
    return refs
end

-- My two bars as twelve numbers: the front bar first, five skills and then the ultimate; 0 for an empty slot.
function DK.MyBars()
    local bars = {}
    for c, cat in ipairs(BARS) do
        for slot = FIRST_SLOT, LAST_SLOT do bars[(c - 1) * 6 + slot - 2] = SlotRef(slot, cat) or 0 end
    end
    return bars
end

-- The twelve bar slots of a crew plan. Where the positions are not known, the skills are laid out in the
-- order they came. Every skill the plan uses gets a place.
function DK.PlanBars(entry, positions)
    local bars = {}
    for b = 1, 12 do bars[b] = positions and positions[b] or not positions and entry.refs and entry.refs[b] or 0 end
    local function Need(ref)
        if not ref then return end
        for b = 1, 12 do if bars[b] == ref then return end end
        for b = 1, 12 do if bars[b] == 0 then bars[b] = ref return end end
    end
    for _, s in ipairs(entry.setup.steps) do Need(s.ref) end
    for _, s in ipairs(entry.setup.buffs) do Need(s.ref) end
    for _, s in ipairs(entry.setup.alt and entry.setup.alt.steps or {}) do Need(s.ref) end
    return bars
end

-- The number of a skill of my setup, if it is on my bars.
function DK.LocRef(name)
    local l = DK.Loc(name)
    return l and SlotRef(l.slot, l.cat) or nil
end

local function NameHash(name)
    local h = 7
    name = zo_strlower(name)
    for i = 1, #name do h = (h * 33 + name:byte(i)) % 1048573 end
    return h + 1            -- 0 means everyone
end

local function Me() return GetUnitDisplayName("player") end
DK.NameHash = NameHash

-- Other long messages (group builds) wait in the same line: one part per broadcast, crew plans first come first served.
function DK.QueuePart(via, values) queue[#queue + 1] = { via = via, values = values } end

-- A part is with LibGroupBroadcast right now. It nearly fills a broadcast, so small messages wait for it.
function DK.CrewBusy() return inFlight ~= nil end

-- True while a part queued with DK.QueuePart has not left yet.
function DK.PartWaiting(values)
    if inFlight and inFlight.part.values == values then return true end
    for _, part in ipairs(queue) do
        if part.values == values then return true end
    end
    return false
end

---------------------------------------------------------------------------
-- The game's skill lines, for planning a player who is not in the group
---------------------------------------------------------------------------
local lines

-- Every skill line with at least one active skill: { key, text }.
function DK.SkillLines()
    if lines and #lines > 0 then return lines end
    lines = {}
    if not SKILL_TYPE_ITERATION_BEGIN or not GetProgressionSkillMorphSlotAbilityId then return lines end
    for skillType = SKILL_TYPE_ITERATION_BEGIN, SKILL_TYPE_ITERATION_END do
        for index = 1, GetNumSkillLines(skillType) do
            local active = false
            for skill = 1, GetNumSkillAbilities(skillType, index) do
                if not IsSkillAbilityPassive(skillType, index, skill) then active = true break end
            end
            if active then
                local text = zo_strformat("<<1>>", GetSkillLineNameById(GetSkillLineId(skillType, index)))
                local class = skillType == SKILL_TYPE_CLASS and GetSkillLineClassId(skillType, index) or 0
                if class > 0 then text = zo_strformat("<<1>>", GetClassName(GENDER_MALE, class)) .. ": " .. text end
                lines[#lines + 1] = { key = skillType * 1000 + index, text = text }
            end
        end
    end
    return lines
end

-- The active skills of one line, one row per skill: the base skill and its morphs, in the numbers the plans use.
function DK.LineRows(key)
    local rows = {}
    local skillType, index = floor(key / 1000), key % 1000
    if key <= 0 or not GetProgressionSkillMorphSlotAbilityId then return rows end
    for skill = 1, GetNumSkillAbilities(skillType, index) do
        if not IsSkillAbilityPassive(skillType, index, skill) then
            local row = { ult = IsSkillAbilityUltimate ~= nil and IsSkillAbilityUltimate(skillType, index, skill) == true }
            if IsCraftedAbilitySkill and IsCraftedAbilitySkill(skillType, index, skill) then
                local id = GetCraftedAbilitySkillCraftedAbilityId(skillType, index, skill)
                if id and id > 0 then row[1] = id * 2 + 1 end
            else
                local progression = GetProgressionSkillProgressionId(skillType, index, skill)
                for morph = MORPH_SLOT_ITERATION_BEGIN, MORPH_SLOT_ITERATION_END do
                    local id = GetProgressionSkillMorphSlotAbilityId(progression, morph)
                    if id and id > 0 and id < 2 ^ 20 then row[#row + 1] = id * 2 end
                end
            end
            if #row > 0 then rows[#rows + 1] = row end
        end
    end
    return rows
end

function DK.LineRefs(key)
    local refs = {}
    for _, row in ipairs(DK.LineRows(key)) do
        for _, ref in ipairs(row) do refs[#refs + 1] = ref end
    end
    return refs
end

---------------------------------------------------------------------------
-- Packing
---------------------------------------------------------------------------
local function Pack(values)         -- values: { number, bits, number, bits, ... }
    local words, word, used = {}, 0, 0
    for i = 1, #values, 2 do
        local v, n = values[i], values[i + 1]
        v = max(0, min(2 ^ n - 1, floor(v + 0.5)))
        for b = n - 1, 0, -1 do
            word = word * 2 + floor(v / 2 ^ b) % 2
            used = used + 1
            if used == WORD_BITS then words[#words + 1] = word word, used = 0, 0 end
        end
    end
    if used > 0 then words[#words + 1] = word * 2 ^ (WORD_BITS - used) end
    return words
end

local function Reader(words)
    local pos = 0
    return function(n)
        local v = 0
        for _ = 1, n do
            local word = words[floor(pos / WORD_BITS) + 1]
            if not word then error("message too short") end
            v = v * 2 + floor(word / 2 ^ (WORD_BITS - 1 - pos % WORD_BITS)) % 2
            pos = pos + 1
        end
        return v
    end
end

DK.Pack, DK.Reader = Pack, Reader

local function PackStep(out, s)
    local function Add(v, n) out[#out + 1] = v out[#out + 1] = n end
    Add(s.ref, 21) Add(s.hit / 10, 10) Add(s.mode == "fixed" and 1 or 0, 1)
    Add(s.at / 10, 10) Add(s.lead / 25, 6) Add(s.count, 4)
end

local function ReadStep(read, s)
    s.ref, s.hit, s.mode = read(21), min(10000, read(10) * 10), read(1) == 1 and "fixed" or "auto"
    s.at, s.lead, s.count = min(10000, read(10) * 10), min(1000, read(6) * 25), max(1, min(10, read(4)))
end

-- The second line-up of a plan: its skills, hit target and whether the order is the leader's own.
-- 0 skills: there is none.
local function PackLine2(out, set)
    local function Add(v, n) out[#out + 1] = v out[#out + 1] = n end
    local two = DK.LineOf(set, 2)
    local steps, target = {}, 1
    for i, s in ipairs(two and two.steps or {}) do
        if s.ref then
            steps[#steps + 1] = s
            if i == two.target then target = #steps end
        end
    end
    Add(#steps, 4)
    if #steps == 0 then return end
    Add(target - 1, 3) Add(two.manual and 1 or 0, 1)
    for _, s in ipairs(steps) do PackStep(out, s) end
end

local function ReadLine2(read)
    local n = read(4)
    if n == 0 then return nil end
    assert(n <= DK.MAX_STEPS, "bad message")
    local line = DK.NewLine()
    local target, manual = read(3) + 1, read(1) == 1
    for i = 1, n do ReadStep(read, line.steps[i]) end
    line.target, line.manual = target <= n and target or 1, manual or nil
    return line
end

-- steps and buffs with a `ref`; empty ones are left out.
local function PackSetup(out, set)
    local function Add(v, n) out[#out + 1] = v out[#out + 1] = n end
    local steps, buffs, target = {}, {}, 1
    for i, s in ipairs(set.steps) do
        if s.ref then
            steps[#steps + 1] = s
            if i == set.target then target = #steps end
        end
    end
    for _, b in ipairs(set.buffs) do if b.ref then buffs[#buffs + 1] = b end end
    Add(FORMAT, 4) Add(#steps, 4) Add(target - 1, 3) Add(#buffs, 4)
    for _, s in ipairs(steps) do PackStep(out, s) end
    for _, b in ipairs(buffs) do Add(b.ref, 21) Add(b.warnMs / 100, 7) end
    return out
end

local function ReadSetup(read)
    assert(read(4) == FORMAT, "different addon version")
    local set = DK.NewSetup("")
    local numSteps, target, numBuffs = read(4), read(3) + 1, read(4)
    assert(numSteps <= DK.MAX_STEPS and numBuffs <= DK.MAX_BUFFS, "bad message")
    for i = 1, numSteps do ReadStep(read, set.steps[i]) end
    for i = 1, numBuffs do
        set.buffs[i].ref, set.buffs[i].warnMs = read(21), min(8000, read(7) * 100)
    end
    set.target = target <= numSteps and target or 1
    return set
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
local function Enqueue(kind, to, id, words)
    local count = max(1, math.ceil(#words / WORDS_PER_PART))
    if count > MAX_PARTS then return end
    for p = 1, count do
        local part = { kind = kind, to = to, id = id, part = p - 1, parts = count - 1, words = {} }
        for i = (p - 1) * WORDS_PER_PART + 1, min(#words, p * WORDS_PER_PART) do part.words[#part.words + 1] = words[i] end
        queue[#queue + 1] = part
    end
    return queue[#queue]
end

local function NewId()
    nextId = (nextId + 1) % 16
    return nextId
end

local function StartJob(name, kind, words)
    local job = { kind = kind, words = words, id = NewId(), tries = 1 }
    jobs[name] = job
    job.last = Enqueue(kind, NameHash(name), job.id, words)
end

-- True if a crew part may have used the broadcast that just went out.
function DK.CrewPartSent()
    if not inFlight then return false end
    local part = inFlight.part
    inFlight = nil
    for _, job in pairs(jobs) do
        if job.last == part then job.deadline = clock + ANSWER_MS end
    end
    return true
end

---------------------------------------------------------------------------
-- Member side
---------------------------------------------------------------------------
local function SendLoadout(leader, id)
    local refs, seen = {}, {}
    for _, cat in ipairs(BARS) do
        for slot = FIRST_SLOT, LAST_SLOT do
            local ref = SlotRef(slot, cat)
            if ref and not seen[ref] then seen[ref] = true refs[#refs + 1] = ref end
        end
    end
    local out = { #refs, 4 }
    for _, ref in ipairs(refs) do out[#out + 1] = ref out[#out + 1] = 21 end
    -- My current setup is the leader's starting point, with my measured hit times.
    local own = DK.Setup()
    local set = { steps = {}, buffs = {}, target = own.target }
    for i, s in ipairs(own.steps) do
        local l = DK.Loc(s.name)
        set.steps[i] = { ref = l and SlotRef(l.slot, l.cat), hit = DK.HitDelay(s), mode = s.mode, at = s.at, lead = s.lead, count = s.count }
    end
    for i, b in ipairs(own.buffs) do
        local l = b.on and DK.Loc(b.name)
        set.buffs[i] = { ref = l and SlotRef(l.slot, l.cat) or nil, warnMs = b.warnMs }
    end
    PackSetup(out, set)
    -- Since 2.6.0: where each skill sits, twelve slots. Older versions do not read this far.
    local index = {}
    for i, ref in ipairs(refs) do index[ref] = i end
    for _, ref in ipairs(DK.MyBars()) do out[#out + 1] = index[ref] or 0 out[#out + 1] = 4 end
    Enqueue(LOADOUT, NameHash(leader), id, Pack(out))
end

local function FindBuff(name)
    for _, s in ipairs(DK.sv.setups) do
        for _, b in ipairs(s.buffs) do
            if b.name == name and (b.known or b.manual > 0) then return b end
        end
    end
end

local function Median(samples)
    local copy = {}
    for i, v in ipairs(samples) do copy[i] = v end
    table.sort(copy)
    return copy[floor((#copy + 1) / 2)]
end

-- The plan gets its own setup, so nobody's own setups are touched.
local function ApplyPlan(from, plan)
    local sv, char = DK.sv, GetCurrentCharacterId()
    local missing, mask = {}, 0
    local function Name(ref, bit)
        local name = SlottedName(ref)
        if name then return name end
        mask = mask + 2 ^ bit
        missing[#missing + 1] = DK.RefName(ref)
        return missing[#missing]
    end
    local set = DK.NewSetup("Crew plan (" .. from .. ")")
    set.crewChar, set.target, set.bars, set.manual = char, plan.target, plan.bars, plan.manual
    local function Take(s, p, name)
        s.name, s.hit, s.mode, s.at, s.lead, s.count = name, p.hit, p.mode, p.at, p.lead, p.count
        local key = zo_strlower(s.name)
        for _, old in ipairs(sv.setups) do
            local samples = old.samples[key]
            -- Keep my own measurements, unless the leader chose a different time.
            if samples and #samples >= 3 and math.abs(Median(samples) - p.hit) <= 20 then
                set.samples[key] = ZO_DeepTableCopy(samples)
            end
        end
    end
    for i, p in ipairs(plan.steps) do
        if p.ref then Take(set.steps[i], p, Name(p.ref, i - 1)) end
    end
    -- The second line-up uses the same bars, so what is missing there has been said already.
    if plan.alt then
        set.alt = DK.NewLine()
        set.alt.target, set.alt.manual = plan.alt.target, plan.alt.manual
        for i, p in ipairs(plan.alt.steps) do
            if p.ref then Take(set.alt.steps[i], p, SlottedName(p.ref) or DK.RefName(p.ref)) end
        end
    end
    local anyBuff = false
    for i, p in ipairs(plan.buffs) do
        if p.ref then
            anyBuff = true
            local b = set.buffs[i]
            b.name, b.warnMs = Name(p.ref, 7 + i), p.warnMs
            local known = FindBuff(b.name)
            if known then b.known, b.manual = known.known, known.manual end
        end
    end
    if not anyBuff then set.buffs = ZO_DeepTableCopy(DK.Setup().buffs) end

    local current, index = DK.SetupIndex(), nil
    for i, s in ipairs(sv.setups) do if s.crewChar == char then index = i end end
    if index then set.back = index == current and sv.setups[index].back or current
    else index, set.back = #sv.setups + 1, current end
    if set.back == index then set.back = nil end
    sv.setups[index] = set
    DK.UseSetup(index)
    DK.Msg("Crew plan from |cFFC832" .. from .. "|r is active" .. (set.alt and ", with a second burst" or "") .. ". Your own setups are unchanged. Type /topg crew off to go back.")
    if #missing > 0 then DK.Msg("|cFF9900Not on your bars:|r " .. table.concat(missing, ", ")) end
    if set.bars and #DK.BarNeeds(set.bars) > 0 then
        DK.Msg("Your leader also planned your skill bars. Type |cFFC832/topg bars|r to set them up (or look at them with /topg plan).")
    end
    Changed()
    return mask
end

---------------------------------------------------------------------------
-- My bars the way the leader planned them
---------------------------------------------------------------------------
-- What differs between my bars and the planned ones. Every entry says what can be done about it:
--   "slot"    I have the skill in this morph: it only has to go into the slot
--   "respec"  I have to buy the skill or change its morph first (free in the game's skills window)
--   "missing" nothing the addon can help with (skill line not active, skill unknown)
-- Can I put this skill on my bars right now?  "slot": yes.  Otherwise the second value says what is to do.
function DK.SkillState(ref)
    local id, name = floor(ref / 2), DK.RefName(ref)
    local skillType, line, skill, morph
    if ref % 2 == 1 then skillType, line, skill = GetSkillAbilityIndicesFromCraftedAbilityId(id)
    else skillType, line, skill, morph = GetSpecificSkillAbilityKeysByAbilityId(id) end
    if not skillType or skillType == 0 or not line or line == 0 or not skill or skill == 0 then
        return "missing", name .. ": not found among your skills"
    elseif not select(3, GetSkillLineDynamicInfo(skillType, line)) then
        return "missing", name .. ": activate the skill line " .. zo_strformat("<<1>>", GetSkillLineNameById(GetSkillLineId(skillType, line))) .. " first"
    elseif not IsSkillAbilityPurchased(skillType, line, skill) then
        return "respec", "buy " .. name
    elseif morph and GetProgressionSkillCurrentMorphSlot(GetProgressionSkillProgressionId(skillType, line, skill)) ~= morph then
        return "respec", "change the morph to " .. name
    end
    return "slot"
end

function DK.BarNeeds(bars)
    local mine, needs = DK.MyBars(), {}
    for b = 1, 12 do
        local ref = bars[b] or 0
        if ref ~= 0 and mine[b] ~= ref then
            local name = DK.RefName(ref)
            local where = (b > 6 and "back bar " or "front bar ") .. ((b - 1) % 6 == 5 and "ultimate" or "slot " .. ((b - 1) % 6 + 1))
            local state, todo = DK.SkillState(ref)
            needs[#needs + 1] = { b = b, ref = ref, name = name, where = where, state = state, todo = todo or "put " .. name .. " into " .. where }
        end
    end
    return needs
end

local barsWanted            -- planned bars I asked to be set up; what becomes possible later is slotted by itself
local barsUntil = 0

-- Changes my real bars from `cur` to `want` (twelve slots each): one request to the server, the way the
-- game's skills window does it. Free, only outside combat.
local function SendBars(cur, want)
    PrepareSkillPointAllocationRequest(SKILL_POINT_ALLOCATION_MODE_PURCHASE_ONLY, RESPEC_PAYMENT_TYPE_GOLD)
    for b = 1, 12 do
        if want[b] ~= cur[b] then
            local slot, bar = (b - 1) % 6 + 3, b > 6 and HOTBAR_CATEGORY_BACKUP or HOTBAR_CATEGORY_PRIMARY
            local ref = want[b]
            if ref == 0 then AddHotbarSlotChangeToAllocationRequest(slot, bar, ACTION_TYPE_NOTHING, 0)
            elseif ref % 2 == 1 then AddHotbarSlotChangeToAllocationRequest(slot, bar, ACTION_TYPE_CRAFTED_ABILITY, floor(ref / 2))
            else AddHotbarSlotChangeToAllocationRequest(slot, bar, ACTION_TYPE_ABILITY, floor(ref / 2)) end
        end
    end
    SendSkillPointAllocationRequest()
end

-- One skill into one slot of my real bars (0 empties the slot). A skill that is already on that bar
-- changes places with the one in the slot.
function DK.SlotOwn(b, ref)
    local cur, want = DK.MyBars(), DK.MyBars()
    local first = b > 6 and 7 or 1
    for o = first, first + 5 do
        if o ~= b and ref ~= 0 and want[o] == ref then want[o] = cur[b] end
    end
    want[b] = ref
    SendBars(cur, want)
end

-- Puts every planned skill that I own in the right morph into its slot. One request to the server, as the
-- game's skills window does it; free, only outside combat. Returns how many were slotted and what is left.
local function SlotPlanned(bars)
    local needs = DK.BarNeeds(bars)
    local cur, want, n = DK.MyBars(), DK.MyBars(), 0
    for _, item in ipairs(needs) do
        if item.state == "slot" then want[item.b] = item.ref n = n + 1 end
    end
    -- A skill can be on a bar only once: its old slot on that bar becomes free.
    for _, item in ipairs(needs) do
        if item.state == "slot" then
            local first = item.b > 6 and 7 or 1
            for b = first, first + 5 do
                if b ~= item.b and want[b] == item.ref then want[b] = 0 end
            end
        end
    end
    if n > 0 then SendBars(cur, want) end
    local left = {}
    for _, item in ipairs(needs) do if item.state ~= "slot" then left[#left + 1] = item end end
    return n, left
end

-- The planned bars of the crew plan I am on, or nil.
function DK.PlannedBars()
    local set = DK.Setup()
    return set.crewChar and set.bars or nil
end

-- /topg bars, and the button in the planner.
function DK.SetUpBars()
    local bars = DK.PlannedBars()
    if not bars then DK.Notice("There are no planned bars: your burst leader has not sent you a plan with bars.") return end
    if IsUnitInCombat("player") then DK.Notice("Bars can only be set up outside combat.") return end
    local n, left = SlotPlanned(bars)
    barsWanted, barsUntil = bars, GetGameTimeMilliseconds() + 600000
    local respec, todo = 0, {}
    for _, item in ipairs(left) do
        todo[#todo + 1] = item.todo
        if item.state == "respec" then respec = respec + 1 end
    end
    if #left == 0 then
        barsWanted = nil
        DK.Notice(n > 0 and n .. " skill(s) put on your bars. Your bars are as your leader planned." or "Your bars are already as your leader planned.")
        return
    end
    DK.Notice((n > 0 and n .. " skill(s) put on your bars. " or "") .. "Still to do: " .. table.concat(todo, "; ") .. "."
        .. (respec > 0 and " The respec window of the game is opening: make these changes there and confirm. The addon then puts the skills on your bars." or ""))
    -- The game's own respec, started from its skills window, is free. The player makes and confirms the changes there.
    if respec > 0 and StartSkillRespecFromUI then StartSkillRespecFromUI() end
end

-- After a respec or any change of my skills: slot what has become possible.
local function OnSkillsChanged()
    if not barsWanted or GetGameTimeMilliseconds() > barsUntil or IsUnitInCombat("player") then return end
    if DK.PlannedBars() ~= barsWanted then barsWanted = nil return end
    local n, left = SlotPlanned(barsWanted)
    if #left == 0 then
        barsWanted = nil
        DK.Notice("Your bars are as your leader planned.")
    elseif n > 0 then
        DK.Notice(n .. " more skill(s) put on your bars.")
    end
    if DK.RefreshPlanner then DK.RefreshPlanner() end
end
DK.OnSkillsChanged = OnSkillsChanged

function DK.LeaveCrewPlan()
    local set = DK.Setup()
    if not set.crewChar then DK.Notice("You are already using your own setup.") return end
    local back = set.back and DK.sv.setups[set.back] and set.back
    if not back then
        for i, s in ipairs(DK.sv.setups) do if not s.crewChar then back = i break end end
    end
    if not back then DK.Notice("You have no other setup.") return end
    DK.UseSetup(back)
    DK.Notice("Back to your own setup: " .. DK.Setup().name)
    Changed()
end

local function Answer(to, id, code, mask)
    Enqueue(RESULT, NameHash(to), id, Pack({ code, 4, mask or 0, 16 }))
end

---------------------------------------------------------------------------
-- Leader side
---------------------------------------------------------------------------
-- Everyone in the group except me.
local function Members()
    local out = {}
    if not IsUnitGrouped("player") then return out end
    for i = 1, GetGroupSize() do
        local tag = GetGroupUnitTagByIndex(i)
        if tag and not AreUnitsEqual(tag, "player") then
            local name = GetUnitDisplayName(tag)
            if name and name ~= "" and IsUnitOnline(tag) then out[#out + 1] = { name = name, tag = tag } end
        end
    end
    return out
end
DK.CrewMembers = Members

-- A plan made ahead of time may be spelled differently from the real @name.
local function KeyOf(name)
    local crew = DK.sv.crew
    if crew[name] then return name end
    local low = zo_strlower(name)
    for key in pairs(crew) do
        if zo_strlower(key) == low then return key end
    end
end
DK.CrewKey = KeyOf

-- The plan of a group member, filed under their real @name from now on.
local function Entry(name)
    local crew, key = DK.sv.crew, KeyOf(name)
    if key and key ~= name then
        crew[name], crew[key] = crew[key], nil
        DK.crewState[key] = nil
    end
    return crew[name]
end
DK.CrewEntry = Entry

-- Planning ahead: a player who is not in my group right now. Returns the name the plan is filed under.
function DK.AddCrew(name)
    name = (name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then return nil end
    if name:sub(1, 1) ~= "@" then name = "@" .. name end
    if #name < 3 or #name > 40 or name:find("%s") then
        DK.Notice("That does not look like an @name: " .. name)
        return nil
    end
    if zo_strlower(name) == zo_strlower(Me()) then
        DK.Notice("That is you. Your own skills are under \"You\" in the combo planner.")
        return nil
    end
    local key = KeyOf(name)
    if key then
        DK.Notice(key .. " already has a plan. It is chosen below.")
        return key
    end
    for _, m in ipairs(Members()) do
        if zo_strlower(m.name) == zo_strlower(name) then name = m.name end
    end
    DK.sv.crew[name] = { setup = DK.NewSetup(""), refs = {}, edited = true }
    DK.Notice("New plan for " .. name .. ". Pick their skills below. Share it once you are in a group with them.")
    Changed()
    return name
end

local function CanLead()
    if not protocol then DK.Notice(DK.GroupStatus())
    elseif protocol.IsEnabled and not protocol:IsEnabled() then DK.Notice("Crew plans are switched off: turn on \"Allow Sending\" for this addon in the LibGroupBroadcast settings.")
    elseif not IsUnitGrouped("player") then DK.Notice("You are not in a group.")
    elseif not DK.IsLeader() then DK.Notice("Only the burst leader can do this. Choose yourself as burst leader under \"Group burst\" (or type /topg lead).")
    elseif IsUnitInCombat("player") then DK.Notice("Not possible in combat.")
    else return true end
end

function DK.LoadCrew()
    if not CanLead() then return end
    local members = Members()
    for _, m in ipairs(members) do
        StartJob(m.name, REQUEST, {})
        SetState(m.name, "asking ...")
    end
    if #members > 0 then DK.Notice("Asking " .. #members .. " player(s) for their skills. A few seconds each.")
    else DK.Notice("Nobody else in your group is online.") end
end

local function HasSteps(entry)
    for _, s in ipairs(entry.setup.steps) do if s.ref then return true end end
    return false
end

-- name: only this member; nil: everyone.
function DK.ShareCrew(name)
    if not CanLead() then return end
    local sent = 0
    for _, m in ipairs(Members()) do
        if not name or m.name == name then
            local entry = Entry(m.name)
            if not entry then SetState(m.name, "|cFF9900no plan - press Load crew first|r")
            elseif not HasSteps(entry) then SetState(m.name, "|cFF9900no burst skills planned|r")
            else
                local out = PackSetup({}, entry.setup)
                -- Since 2.7.0: also where each skill should sit, twelve slots. Older versions do not read this far.
                if not entry.bars then entry.bars = DK.PlanBars(entry) end
                for b = 1, 12 do out[#out + 1] = entry.bars[b] or 0 out[#out + 1] = 21 end
                -- Since 2.7.1: the leader put the skills into an order of their own.
                out[#out + 1] = entry.setup.manual and 1 or 0 out[#out + 1] = 1
                -- Since 2.22.0: the second burst line-up. Older versions do not read this far.
                PackLine2(out, entry.setup)
                StartJob(m.name, PLAN, Pack(out))
                SetState(m.name, "sending ...")
                sent = sent + 1
            end
        end
    end
    if sent > 0 then DK.Notice("Sharing the plan with " .. sent .. " player(s). A few seconds each.")
    else DK.Notice("Nobody to share with yet. Press \"Load crew\" first, or add the players by @name.") end
end

local function OnLoadout(name, tag, words)
    local read = Reader(words)
    local refs = {}
    for i = 1, read(4) do refs[i] = read(21) end
    local set = ReadSetup(read)
    -- Newer versions also say where each skill sits: front bar, then back bar.
    local positions
    local ok, slots = pcall(function()
        local t = {}
        for b = 1, 12 do t[b] = read(4) end
        return t
    end)
    if ok then
        local any = false
        positions = {}
        for b = 1, 12 do
            positions[b] = refs[slots[b]] or 0
            if positions[b] ~= 0 then any = true end
        end
        if not any then positions = nil end
    end
    local entry = Entry(name)
    local class = zo_strformat("<<1>>", GetUnitClass(tag) or "")
    -- A plan the leader worked on is kept. One that was only loaded, or is for another class, is replaced.
    if not entry or not HasSteps(entry) or entry.edited == false or (entry.class or class) ~= class then
        entry = { setup = set, edited = false }
        DK.sv.crew[name] = entry
        entry.bars = nil
    end
    entry.refs, entry.class = refs, class
    if entry.edited == false or not entry.bars then entry.bars = DK.PlanBars(entry, positions) end
    if jobs[name] and jobs[name].kind == REQUEST then jobs[name] = nil end
    SetState(name, "skills loaded")
end

local function OnResult(name, id, words)
    local read = Reader(words)
    local code, mask = read(4), read(16)
    local job = jobs[name]
    if job then
        if job.id ~= id then return end
        jobs[name] = nil
    end
    if code == DECLINED then SetState(name, "|cFF9900has crew plans turned off|r") return end
    if code ~= APPLIED then return end
    local entry, missing = Entry(name), {}
    if entry then
        local function Check(list, first)
            local n = first
            for _, s in ipairs(list) do
                if s.ref then
                    if floor(mask / 2 ^ n) % 2 == 1 then missing[#missing + 1] = DK.RefName(s.ref) end
                    n = n + 1
                end
            end
        end
        Check(entry.setup.steps, 0)
        Check(entry.setup.buffs, 8)
    end
    if #missing > 0 then SetState(name, "|cFF9900active, but not on their bars: " .. table.concat(missing, ", ") .. "|r")
    else SetState(name, "|c33FF33plan active|r") end
end

-- The press times of a member for burst 1 or 2. Someone without a second line-up runs the first.
function DK.CrewPlan(entry, line)
    local two = line == 2 and DK.LineOf(entry.setup, 2)
    return two and DK.Plan(two) or DK.Plan(entry.setup)
end

-- How long before the hit this member starts, and how much time they get from me.
function DK.CrewTiming(name, line)
    local entry = DK.sv.crew[name]
    if not entry and KeyOf(name) then entry = Entry(name) end
    local theirs, mine = entry and DK.CrewPlan(entry, line), DK.Plan()
    if not theirs then return nil end
    if not mine then return theirs.impact end
    -- The call waits for the longest combo I know of; the message can need about 1.1 s.
    local notice = DK.LeadIn(line) + DK.LongestCombo(line) - 1100
    return theirs.impact, notice
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local function OnMessage(tag, kind, id, words)
    local name = GetUnitDisplayName(tag)
    if kind == REQUEST or kind == PLAN then
        local leader = DK.LeaderTag()
        if not leader or not AreUnitsEqual(tag, leader) then return end
        if not DK.sv.crewAccept then Answer(name, id, DECLINED) return end
        if kind == REQUEST then replyDue = { name = name, id = id }     -- same id on a retry: parts that arrived still count
        else
            local read = Reader(words)
            local plan = ReadSetup(read)
            -- Newer leaders also send the bars they planned for me.
            local ok, bars = pcall(function()
                local t, any = {}, false
                for b = 1, 12 do
                    t[b] = read(21)
                    any = any or t[b] ~= 0
                end
                return any and t or nil
            end)
            plan.bars = ok and bars or nil
            local known, manual = pcall(read, 1)
            plan.manual = known and manual == 1 or nil
            local has, alt = pcall(ReadLine2, read)
            plan.alt = has and alt or nil
            pending = { from = name, id = id, plan = plan }
        end
    elseif DK.IsLeader() then
        if kind == LOADOUT then OnLoadout(name, tag, words) else OnResult(name, id, words) end
    end
end

function DK.OnCrewData(tag, data)
    if AreUnitsEqual(tag, "player") or (data.to ~= 0 and data.to ~= NameHash(Me())) then return end
    local key = GetUnitDisplayName(tag) .. data.kind .. ":" .. data.id
    local now = GetGameTimeMilliseconds()
    local box = incoming[key]
    if not box or box.count ~= data.parts + 1 or now - box.since > 45000 then
        box = { parts = {}, count = data.parts + 1, since = now }
        incoming[key] = box
    end
    box.parts[data.part + 1] = data.words
    local words = {}
    for i = 1, box.count do
        if not box.parts[i] then return end
        for _, w in ipairs(box.parts[i]) do words[#words + 1] = w end
    end
    incoming[key] = nil
    local ok, err = pcall(OnMessage, tag, data.kind, data.id, words)
    if not ok then DK.Msg("|cFF9900Crew plan message from " .. GetUnitDisplayName(tag) .. " not understood.|r Same addon version? " .. tostring(err)) end
end

---------------------------------------------------------------------------
-- Every frame
---------------------------------------------------------------------------
-- busy: a burst message is waiting, which always goes first.
function DK.UpdateCrew(now, busy)
    local step = lastNow and now - lastNow or 0
    lastNow = now
    if not (queue[1] or inFlight or pending or replyDue or next(jobs)) then return end      -- nothing is going on
    if not protocol or DK.fighting then return end
    clock = clock + step
    if not DK.grouped then
        if #queue > 0 or next(jobs) then queue, jobs, inFlight = {}, {}, nil end
        replyDue = nil
    end
    if pending and not DK.GetCombo() then
        local p = pending
        pending = nil
        Answer(p.from, p.id, APPLIED, ApplyPlan(p.from, p.plan))
    end
    if replyDue then
        DK.Rescan()
        SendLoadout(replyDue.name, replyDue.id)
        replyDue = nil
    end
    for name, job in pairs(jobs) do
        if not DK.IsLeader() then
            jobs[name] = nil
            SetState(name, "|cFF9900stopped - you are no longer the burst leader|r")
        elseif job.deadline and clock > job.deadline then
            job.deadline = nil
            if job.tries >= TRIES then
                jobs[name] = nil
                SetState(name, "|cFF9900no answer (addon missing, old version, or in combat)|r")
            else
                job.tries = job.tries + 1
                job.last = Enqueue(job.kind, NameHash(name), job.id, job.words)
            end
        end
    end
    if inFlight and clock - inFlight.since > 5000 then DK.CrewPartSent() end
    if not inFlight and not busy and queue[1] then
        local part = table.remove(queue, 1)
        inFlight = { part = part, since = clock }
        if part.via then part.via:Send(part.values) else protocol:Send(part) end
    end
end

function DK.InitCrew(LGB, handler)
    -- A finished respec may have made planned skills available.
    EVENT_MANAGER:RegisterForEvent(DK.name .. "Bars", EVENT_SKILL_RESPEC_RESULT, function() zo_callLater(OnSkillsChanged, 1000) end)
    nextId = GetGameTimeMilliseconds() % 16
    local p = handler:DeclareProtocol(PROTOCOL_ID, PROTOCOL_NAME)
    p:AddField(LGB.CreateNumericField("kind", { minValue = 0, maxValue = 3 }))
    p:AddField(LGB.CreateNumericField("to", { minValue = 0, maxValue = 1048575 }))
    p:AddField(LGB.CreateNumericField("id", { minValue = 0, maxValue = 15 }))
    p:AddField(LGB.CreateNumericField("part", { minValue = 0, maxValue = MAX_PARTS - 1 }))
    p:AddField(LGB.CreateNumericField("parts", { minValue = 0, maxValue = MAX_PARTS - 1 }))
    p:AddField(LGB.CreateArrayField(LGB.CreateNumericField("words", { minValue = 0, maxValue = 2 ^ WORD_BITS - 1 }), { maxLength = WORDS_PER_PART }))
    p:OnData(DK.OnCrewData)
    assert(p:Finalize({ isRelevantInCombat = false, replaceQueuedMessages = false }), "crew protocol not accepted")
    protocol = p
end
