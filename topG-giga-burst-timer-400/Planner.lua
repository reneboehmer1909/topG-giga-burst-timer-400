-- Combo planner: the window where every player sets up their own buff warnings and burst combo, and
-- where the burst leader does the same for the crew. It is laid out like the game's skills window (and
-- the skill builders made after it). Left panel: the players. Right: at the bottom the two skill bars
-- as they are in the game, front and back, five skills and the ultimate each. A click on a skill shows
-- what it does: part of the burst combo (with its timing), a buff warning, or both. For a crew member
-- the leader also chooses the skills, from the tree of skill lines and the list of abilities above.
local DK = DKPerfect
local WM = WINDOW_MANAGER
local max, min, floor = math.max, math.min, math.floor

local SCENE = "DKPerfectPlanner"
local ME = "*me"                            -- my own setup, as an entry in the list of players
local MISSING = "/esoui/art/icons/icon_missing.dds"
local FRAME = "EsoUI/Art/ActionBar/abilityFrame64_"
local PAD = 24                              -- distance of everything from the edge of the right panel
local ROWS, ROW_H = 10, 28                  -- players in the list
local TOP_H = 220                           -- height of the skill tree and the ability list
local LIST_ROWS, LIST_H = 16, 60            -- abilities of one skill line
local BAR_Y = 50 + TOP_H + 12               -- where the two skill bars start
local COL2 = 504                            -- where the right column starts
local LINE = 32                             -- distance between two lines of controls
local TL_ROWS, TL_H, TL_NAME, TL_BAR, TL_X = 7, 17, 104, 226, 614

local scene, left, right
local ui = { people = {}, bar = {}, order = {}, list = {}, listHead = {}, lines = {}, tuners = {}, stack = {} }
local picked = ME                           -- whose plan is open: ME or an @name
local sel = 1                               -- the bar slot being edited: 1-6 front bar, 7-12 back bar
local tab = 1                               -- the burst line-up that is open: 1 or 2
local lineKey, lineText = 0, nil            -- skill line shown in the list; -1: the skills on the bars
local own = { mine = true }
local Refresh

---------------------------------------------------------------------------
-- The plan that is open
---------------------------------------------------------------------------
-- My own setup knows its skills by name, a crew plan by the numbers the game gives them.
local function Entry()
    if picked ~= ME then
        if picked and not DK.sv.crew[picked] then picked = DK.CrewKey(picked) end
        if picked and DK.sv.crew[picked] then return DK.sv.crew[picked] end
        picked = ME
    end
    own.setup = DK.Setup()
    return own
end

local function Filled(e, s)
    if e.mine then return s.name ~= "" end
    return s.ref ~= nil
end

local function BarIndex(l) return (l.cat == HOTBAR_CATEGORY_BACKUP and 6 or 0) + l.slot - 2 end

-- Everything the window shows about the open plan, worked out fresh each time.
--   bars[b]: the skill in bar slot b (0 = empty)     step[b], buff[b]: its entry in the combo / the warnings
--   off: skills of the plan that are on no bar       plan: the press times
--   place[i]: when step i is pressed: 1 for the first skill, 2 for the next ... (only skills on a bar)
local function Context()
    DK.SyncLine()           -- my own setup shows the line-up of the open tab
    local e = Entry()
    local c = { e = e, set = e.setup, step = {}, buff = {}, off = {}, place = {}, line = tab }
    -- A crew plan keeps its first line-up live; the second one is read and changed through a view.
    if not e.mine and tab == 2 then c.set = DK.LineOf(e.setup, 2, true) end
    if e.mine then
        c.bars = DK.MyBars()
    else
        if not e.bars then e.bars = DK.PlanBars(e) end
        c.bars = e.bars
    end
    for kind, map in pairs({ steps = c.step, buffs = c.buff }) do
        for i, s in ipairs(c.set[kind]) do
            if Filled(e, s) then
                local found = false
                if e.mine then
                    local l = DK.Loc(s.name)
                    while l do
                        map[BarIndex(l)], found = i, true
                        l = l.other
                    end
                else
                    for b = 1, 12 do
                        if c.bars[b] == s.ref then map[b], found = i, true end
                    end
                end
                if not found then c.off[#c.off + 1] = e.mine and s.name or DK.RefName(s.ref) end
            end
        end
    end
    -- First skill, hit target and press order are the ones the timing really uses.
    if e.mine then c.plan = DK.Plan() else c.plan = DK.Plan(c.set) end
    c.first, c.target = c.plan and c.plan.first or 0, c.plan and c.plan.target or 0
    if c.plan then
        for n, i in ipairs(c.plan.order) do c.place[i] = n end
    end
    return c
end

local function SkillName(c, ref)
    return c.e.mine and DK.SlottedName(ref) or DK.RefName(ref)
end

-- After a change: my own setup takes effect at once, a crew plan is marked as changed by the leader.
local function Changed(c)
    if c.e.mine then
        DK.Reload()
    else
        c.e.edited = true
        DK.crewState[picked] = nil
    end
end

-- Another plan may already have a good hit time for the same skill.
local function KnownHit(c, ref)
    local name = SkillName(c, ref)
    for _, set in ipairs(DK.sv.setups) do
        for _, s in ipairs(set.steps) do if s.name == name and s.hit > 0 then return s.hit end end
    end
    for _, crew in pairs(DK.sv.crew) do
        for _, s in ipairs(crew.setup.steps) do if s.ref == ref and s.hit > 0 then return s.hit end end
    end
    return 0
end

local function SetSkill(c, s, ref)
    if c.e.mine then s.name = SkillName(c, ref) end
    s.ref = ref
end

-- The steps without gaps, in their order; the hit target keeps its skill.
local function Compact(c)
    local steps, kept, target = c.set.steps, {}, nil
    for i, s in ipairs(steps) do
        if Filled(c.e, s) then
            kept[#kept + 1] = s
            if i == c.set.target then target = #kept end
        end
    end
    for i = 1, DK.MAX_STEPS do steps[i] = kept[i] or DK.NewStep() end
    c.set.target = target or 1
end

local function ToggleCombo(c)
    local ref = c.bars[sel]
    if ref == 0 then return end
    local i = c.step[sel]
    if i then
        c.set.steps[i] = DK.NewStep()
        Compact(c)
    else
        Compact(c)
        local function Free()
            for n, s in ipairs(c.set.steps) do if not Filled(c.e, s) then return n end end
        end
        local free = Free()
        if not free then
            -- Skills that are no longer on my bars make room.
            for n in ipairs(c.set.steps) do if not c.place[n] then c.set.steps[n] = DK.NewStep() end end
            Compact(c)
            free = Free()
        end
        if not free then DK.Notice("A burst combo has at most " .. DK.MAX_STEPS .. " skills.") return end
        local s = DK.NewStep("", KnownHit(c, ref))
        SetSkill(c, s, ref)
        c.set.steps[free] = s
    end
    Changed(c)
end

-- The press order is the order of the setup: a skill moves from one place in it to another.
local function MoveOrder(c, from, to)
    if not c.plan or from == to or not c.plan.order[from] or not c.plan.order[to] then return end
    local order, rest = {}, {}
    for n, i in ipairs(c.plan.order) do order[n] = c.set.steps[i] end
    for i, s in ipairs(c.set.steps) do
        if Filled(c.e, s) and not c.place[i] then rest[#rest + 1] = s end      -- on no bar: they stay at the end
    end
    local target = c.set.steps[c.target]
    table.insert(order, to, table.remove(order, from))
    for i = 1, DK.MAX_STEPS do c.set.steps[i] = order[i] or rest[i - #order] or DK.NewStep() end
    for i, s in ipairs(c.set.steps) do if s == target then c.set.target = i end end
    c.set.manual = true
    Changed(c)
end

-- Back to the order the addon finds by itself.
local function AutoOrder(c)
    c.set.manual = nil
    Changed(c)
end

local function ToggleBuff(c)
    local ref = c.bars[sel]
    if ref == 0 then return end
    local i = c.buff[sel]
    if i and c.e.mine then
        c.set.buffs[i].on = not c.set.buffs[i].on       -- keeps its settings
    elseif i then
        c.set.buffs[i] = DK.NewBuff()
    else
        local free
        for n, b in ipairs(c.set.buffs) do if not Filled(c.e, b) then free = n break end end
        if not free then DK.Notice("There can be at most " .. DK.MAX_BUFFS .. " buff warnings.") return end
        local b = DK.NewBuff()
        SetSkill(c, b, ref)
        c.set.buffs[free] = b
    end
    Changed(c)
end

local function IsUltimateSlot(b) return (b - 1) % 6 == 5 end
local function GameSlot(b) return (b - 1) % 6 + 3, b > 6 and HOTBAR_CATEGORY_BACKUP or HOTBAR_CATEGORY_PRIMARY end

-- My own bars are the real ones: the skill goes into the chosen slot in the game (free, outside combat).
-- Only a skill I have in this morph can go there; for any other the window says what is to do.
local function PutOwn(c, ref)
    if IsUnitInCombat("player") then DK.Notice("Your bars can only be changed outside combat.") return end
    if ref ~= 0 then
        local state, todo = DK.SkillState(ref)
        if state == "respec" then
            DK.Notice("You do not have it like this yet: " .. todo .. " in the skills window of the game (changing it there is free), then click it here again.")
            return
        elseif state ~= "slot" then
            DK.Notice(todo .. ".")
            return
        end
    end
    local before = table.concat(c.bars, ",")
    DK.SlotOwn(sel, ref)
    zo_callLater(function()
        if table.concat(DK.MyBars(), ",") == before then
            DK.Notice("The game did not change the slot. It only works outside combat.")
        end
        DK.RefreshPlanner()
    end, 1500)
end

-- Which skill sits in the chosen bar slot. ref 0 empties it. ult: the skill is an ultimate (nil: not known).
local function PutSkill(c, ref, ult)
    if c.bars[sel] == ref then return end
    if ref ~= 0 and ult ~= nil and ult ~= IsUltimateSlot(sel) then
        DK.Notice(ult and "An ultimate goes into an ultimate slot: click the last slot of a bar first."
            or "This slot is for an ultimate: click one of the five skill slots first.")
        return
    end
    if c.e.mine then PutOwn(c, ref) return end
    local i, j = c.step[sel], c.buff[sel]
    if ref ~= 0 then
        for b = 1, 12 do
            if c.bars[b] == ref then DK.Notice(DK.RefName(ref) .. " is already on the bars. Click it there.") return end
        end
    end
    local old = c.bars[sel]
    c.bars[sel] = ref
    -- The other burst line-up uses the same bars: there the new skill takes the old one's place too.
    local other = c.line == 2 and c.e.setup or DK.LineOf(c.e.setup, 2)
    for n, s in ipairs(other and old ~= 0 and other.steps or {}) do
        if s.ref == old then
            other.steps[n] = DK.NewStep("", ref ~= 0 and KnownHit(c, ref) or 0)
            other.steps[n].ref = ref ~= 0 and ref or nil
            if ref == 0 then Compact({ e = c.e, set = other }) end
        end
    end
    -- What the old skill did, the new one does. Its timing starts fresh.
    if i then
        if ref == 0 then
            c.set.steps[i] = DK.NewStep()
            Compact(c)
        else
            local s = DK.NewStep("", KnownHit(c, ref))
            s.ref = ref
            c.set.steps[i] = s
        end
    end
    if j then
        if ref == 0 then c.set.buffs[j] = DK.NewBuff() else c.set.buffs[j].ref = ref end
    end
    Changed(c)
end

-- Drag and drop: a skill changes places with the one in another slot of the two bars.

-- My own bars are the real ones: the two slots change places in the game, the way its own skills
-- window does it (one request to the server, free of charge, only outside combat).
local function SwapInGame(a, b)
    local slotA, barA = GameSlot(a)
    local slotB, barB = GameSlot(b)
    local typeA, idA = GetSlotType(slotA, barA), GetSlotBoundId(slotA, barA)
    local typeB, idB = GetSlotType(slotB, barB), GetSlotBoundId(slotB, barB)
    PrepareSkillPointAllocationRequest(SKILL_POINT_ALLOCATION_MODE_PURCHASE_ONLY, RESPEC_PAYMENT_TYPE_GOLD)
    AddHotbarSlotChangeToAllocationRequest(slotA, barA, typeB, idB)
    AddHotbarSlotChangeToAllocationRequest(slotB, barB, typeA, idA)
    SendSkillPointAllocationRequest()
end

local function MoveSkill(c, from, to)
    if from == to or c.bars[from] == 0 then return end
    if IsUltimateSlot(from) ~= IsUltimateSlot(to) then
        DK.Notice("An ultimate goes into an ultimate slot, a skill into a skill slot.")
        return
    end
    if not c.e.mine then
        c.bars[from], c.bars[to] = c.bars[to], c.bars[from]
        sel = to
        Changed(c)
        return
    end
    -- The game does not allow the same skill twice on one bar.
    if (from > 6) ~= (to > 6) then
        for b = 1, 12 do
            if b ~= from and b ~= to and c.bars[b] ~= 0 then
                local sameBarAsTarget, sameBarAsSource = (b > 6) == (to > 6), (b > 6) == (from > 6)
                if sameBarAsTarget and c.bars[b] == c.bars[from] or sameBarAsSource and c.bars[b] == c.bars[to] then
                    DK.Notice("That skill is already on the other bar.")
                    return
                end
            end
        end
    end
    local before = table.concat(c.bars, ",")
    SwapInGame(from, to)
    sel = to
    zo_callLater(function()
        if table.concat(DK.MyBars(), ",") == before then
            DK.Notice("The game did not move the skill. It only works outside combat.")
        end
        DK.RefreshPlanner()
    end, 1500)
end

-- The press order worked out by the addon: the skill whose damage takes longest is pressed first,
-- so that everything lands in the same moment. Spammables come last.
local function Suggest(c)
    local e, set = c.e, c.set
    local function Delay(s)
        if e.mine then return (DK.HitDelay(s)) end
        return s.hit
    end
    local function Name(s)
        if not e.mine then return DK.RefName(s.ref) end
        local l = DK.Loc(s.name)
        return l and l.name or s.name
    end
    local steps, rest, was = {}, {}, {}
    for i, s in ipairs(set.steps) do
        if Filled(e, s) then
            if c.place[i] then steps[#steps + 1] = s was[s] = #steps else rest[#rest + 1] = s end
        end
    end
    if #steps < 2 then
        DK.Notice("Put at least two skills into the combo first: press \"Pick burst skills\" and click them.")
        return
    end
    local target = set.steps[c.target]
    local function Spam(s) return (s.count or 1) > 1 end
    table.sort(steps, function(a, b)
        if Spam(a) ~= Spam(b) then return Spam(b) end
        local da, db = Delay(a), Delay(b)
        if da ~= db then return da > db end
        return was[a] < was[b]
    end)
    local function Write(list)
        for i = 1, DK.MAX_STEPS do set.steps[i] = list[i] or rest[i - #list] or DK.NewStep() end
        set.target = 1
        for i, s in ipairs(set.steps) do if s == target then set.target = i end end
    end
    Write(steps)
    -- Skills pressed at a fixed time fall into place by that time.
    local plan
    if e.mine then
        DK.Reload()
        plan = DK.Plan(nil, true)
    else
        plan = DK.Plan(set, true)
    end
    if not plan then return end
    local ordered, names, late, unknown = {}, {}, 0, 0
    for _, i in ipairs(plan.order) do
        local s = set.steps[i]
        ordered[#ordered + 1] = s
        names[#names + 1] = Name(s)
        if s.mode ~= "fixed" and not Spam(s) then
            -- "Land earlier" is wanted, so it does not count as being off.
            local lead = (i == plan.first or i == plan.target) and 0 or s.lead
            late = max(late, math.abs(plan.press[i] + plan.hit[i] + lead - plan.impact))
            if Delay(s) == 0 then unknown = unknown + 1 end
        end
    end
    Write(ordered)
    set.manual = nil
    Changed(c)
    local text = "Suggested press order: " .. table.concat(names, " > ") .. ". "
    if late <= 50 then text = text .. "Everything lands in the same moment."
    else text = text .. string.format("The hits land within %.1f s of each other; closer is not possible with one skill per second.", late / 1000) end
    if unknown > 1 then
        text = text .. " " .. unknown .. " skills have no hit time yet (0)" .. (e.mine and ": cast them a few times and the addon measures it." or ": set \"Hits after\" for them.")
    end
    DK.Notice(text)
end

-- Burst 2 starts as a copy of burst 1: the same skills, times and order, to change from there.
local function CopyLine(c)
    if c.line ~= 2 then return end
    -- Mine: burst 2 is live while its tab is open, and burst 1 waits. A crew plan: burst 1 is the plan itself.
    local from = c.e.mine and c.set.alt or c.e.setup
    if not from or from == c.set then return end
    c.set.steps, c.set.target, c.set.manual = ZO_DeepTableCopy(from.steps), from.target, from.manual
    Changed(c)
    DK.Notice("Burst 2 is now a copy of burst 1. Change it here; burst 1 stays.")
end

-- Skills of my setup that are no longer on my bars.
local function CleanUp(c)
    if not c.e.mine then return end
    for _, kind in ipairs({ "steps", "buffs" }) do
        for i, s in ipairs(c.set[kind]) do
            if s.name ~= "" and not DK.Loc(s.name) then c.set[kind][i] = kind == "steps" and DK.NewStep() or DK.NewBuff() end
        end
    end
    Compact(c)
    Changed(c)
end

---------------------------------------------------------------------------
-- Small building blocks
---------------------------------------------------------------------------
local function Paint(label, color) label:SetColor(color:UnpackRGBA()) end

local function Text(parent, font, x, y, w, h, align)
    local l = WM:CreateControl(nil, parent, CT_LABEL)
    l:SetFont(font)
    l:SetDimensions(w, h)
    l:SetAnchor(TOPLEFT, parent, TOPLEFT, x, y)
    l:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    l:SetVerticalAlignment(TEXT_ALIGN_CENTER)
    if align then l:SetHorizontalAlignment(align) end
    return l
end

local function Heading(parent, text, x, y, w)
    local l = Text(parent, "ZoFontHeader2", x, y, w, 24)
    l:SetModifyTextType(MODIFY_TEXT_TYPE_UPPERCASE)
    Paint(l, ZO_NORMAL_TEXT)
    l:SetText(text)
    return l
end

local buttons = 0
local function Button(parent, text, w, x, y, func)
    buttons = buttons + 1
    local b = WM:CreateControlFromVirtual(DK.name .. "PlannerButton" .. buttons, parent, "ZO_DefaultButton")
    b:SetAnchor(TOPLEFT, parent, TOPLEFT, x, y)
    b:SetWidth(w)
    b:SetText(text)
    b:SetHandler("OnClicked", function() func() Refresh() end)
    return b
end

local function Box(parent, w, h, x, y)
    local b = WM:CreateControl(nil, parent, CT_BACKDROP)
    b:SetDimensions(w, h)
    b:SetAnchor(TOPLEFT, parent, TOPLEFT, x, y)
    b:SetEdgeTexture("", 1, 1, 1)
    return b
end

local function Fill(box, r, g, b, a)
    box:SetCenterColor(r, g, b, a)
    box:SetEdgeColor(r, g, b, a)
end

local function ShowTip(control, ref)
    if not ref or ref == 0 or not AbilityTooltip then return end
    local id = floor(ref / 2)
    if ref % 2 == 1 then id = GetAbilityIdForCraftedAbilityId(id) end
    InitializeTooltip(AbilityTooltip, control, BOTTOM, 0, -6, TOP)
    AbilityTooltip:SetAbilityId(id)
end

-- A skill in the look of the game's action bar: frame, icon, and a click.
local function SkillSquare(parent, size, x, y, onClick)
    local mark = WM:CreateControl(nil, parent, CT_BACKDROP)     -- border for "chosen" and "hit target"
    mark:SetDimensions(size + 6, size + 6)
    mark:SetAnchor(TOPLEFT, parent, TOPLEFT, x - 3, y - 3)
    mark:SetEdgeTexture("", 1, 1, 2)
    mark:SetCenterColor(0, 0, 0, 0)
    mark:SetHidden(true)
    local button = WM:CreateControl(nil, parent, CT_BUTTON)
    button:SetDimensions(size, size)
    button:SetAnchor(TOPLEFT, parent, TOPLEFT, x, y)
    button:SetNormalTexture(FRAME .. "up.dds")
    button:SetPressedTexture(FRAME .. "down.dds")
    button:SetMouseOverTexture("EsoUI/Art/ActionBar/actionBar_mouseOver.dds")
    local icon = WM:CreateControl(nil, button, CT_TEXTURE)
    icon:SetAnchor(TOPLEFT, button, TOPLEFT, 2, 2)
    icon:SetAnchor(BOTTOMRIGHT, button, BOTTOMRIGHT, -2, -2)
    local sq = { frame = button, icon = icon, mark = mark }
    button:SetHandler("OnMouseEnter", function() ShowTip(button, sq.ref) end)
    button:SetHandler("OnMouseExit", function() if AbilityTooltip then ClearTooltip(AbilityTooltip) end end)
    button:SetHandler("OnClicked", function()
        PlaySound(SOUNDS.DEFAULT_CLICK)
        onClick(sq)
        Refresh()
    end)
    return sq
end

-- ref 0 or nil: an empty slot.
local function SetSquare(sq, ref, selected, gold, dim)
    local has = ref ~= nil and ref ~= 0
    sq.ref = has and ref or nil
    sq.icon:SetHidden(not has)
    if has then sq.icon:SetTexture(DK.RefIcon(ref) or MISSING) end
    sq.icon:SetDesaturation(dim and 1 or 0)
    sq.icon:SetAlpha(dim and 0.45 or 1)
    sq.mark:SetHidden(sq.gone or not (selected or gold))
    if selected then sq.mark:SetEdgeColor(1, 1, 1, 1) elseif gold then sq.mark:SetEdgeColor(1, 0.78, 0.2, 1) end
end

local function HideSquare(sq, hidden)
    sq.gone = hidden
    sq.frame:SetHidden(hidden)
    if hidden then sq.mark:SetHidden(true) end
end

-- A value with - and + . Shift makes ten steps at once.
--   value(c): the text, or nil if the line does not apply   change(c, dir, factor)   enabled(c)
local function Tuner(x, y, label, value, change, enabled)
    local t = { value = value, enabled = enabled, x = x }
    t.label = Text(right, "ZoFontGame", x, y, 226, 28)
    t.label:SetText(label)
    t.text = Text(right, "ZoFontGameBold", x + 276, y, 84, 28, TEXT_ALIGN_CENTER)
    local function Click(dir)
        local c = Context()
        if t.value(c) ~= nil and (not t.enabled or t.enabled(c)) then change(c, dir, IsShiftKeyDown() and 10 or 1) end
    end
    t.minus = Button(right, "-", 40, x + 232, y, function() Click(-1) end)
    t.plus = Button(right, "+", 40, x + 364, y, function() Click(1) end)
    local parts = { { t.label, 0 }, { t.text, 276 }, { t.minus, 232 }, { t.plus, 364 } }
    t.place = function(newY, shown)
        for _, part in ipairs(parts) do
            part[1]:SetHidden(not shown)
            if shown then
                part[1]:ClearAnchors()
                part[1]:SetAnchor(TOPLEFT, right, TOPLEFT, x + part[2], newY)
            end
        end
    end
    ui.tuners[#ui.tuners + 1] = t
    return t
end

-- A tuner for one value of the chosen skill's combo step or buff warning.
local function FieldTuner(x, y, label, kind, key, step, lo, hi, enabled, only)
    local function Item(c)
        local i = c[kind == "steps" and "step" or "buff"][sel]
        return i and c.set[kind][i]
    end
    local t = Tuner(x, y, label, function(c)
        local s = Item(c)
        if not s or (only and not only(c)) then return nil end
        return tostring(s[key])
    end, function(c, dir, factor)
        local s = Item(c)
        local v = max(lo, min(hi, s[key] + dir * step * factor))
        if v == s[key] then return end
        s[key] = v
        -- My own measured hit time belongs to the old setting.
        if c.e.mine and key == "hit" then c.set.samples[zo_strlower(s.name)] = nil end
        if not c.e.mine then Changed(c) end
    end, enabled)
    t.key = key
    return t
end

---------------------------------------------------------------------------
-- Left: the players
---------------------------------------------------------------------------
local function People()
    local list, seen = { { name = ME, text = "You", class = GetUnitClassId("player"), here = true } }, {}
    for _, m in ipairs(DK.CrewMembers()) do
        DK.CrewEntry(m.name)            -- a plan typed in another spelling now belongs to this member
        list[#list + 1] = { name = m.name, class = GetUnitClassId(m.tag), here = true }
        seen[m.name] = true
    end
    local rest = {}
    for name in pairs(DK.sv.crew) do if not seen[name] then rest[#rest + 1] = name end end
    table.sort(rest)
    for _, name in ipairs(rest) do list[#list + 1] = { name = name } end
    return list
end

local function HasSteps(entry)
    for _, s in ipairs(entry.setup.steps) do if s.ref then return true end end
    return false
end

local function PersonState(p)
    if p.name == ME then return "setup: " .. DK.Setup().name end
    local entry = DK.sv.crew[p.name]
    local state = DK.crewState[p.name]
    if state then return state end
    if not entry then return "skills not loaded" end
    if not HasSteps(entry) then return "no combo planned" end
    return p.here and "not shared yet" or "planned, not in group"
end

local function BuildLeft()
    local panel = ZO_SharedMediumLeftPanelBackground
    left = WM:CreateTopLevelWindow(DK.name .. "PlannerLeft")
    left:SetAnchor(TOPLEFT, panel, TOPLEFT, 0, 0)
    left:SetAnchor(BOTTOMRIGHT, panel, BOTTOMRIGHT, -20, -15)
    left:SetMouseEnabled(true)
    left:SetHidden(true)
    local title = Text(left, "ZoFontHeader3", 18, 4, 300, 30)
    title:SetModifyTextType(MODIFY_TEXT_TYPE_UPPERCASE)
    title:SetText("Players")
    local divider = WM:CreateControlFromVirtual(DK.name .. "PlannerDivider", left, "ZO_LeftPanel_HorizontalDivider")
    divider:SetAnchor(TOPLEFT, left, TOPLEFT, 12, 38)
    divider:SetAnchor(TOPRIGHT, left, TOPRIGHT, -22, 38)
    for i = 1, ROWS do
        local row = WM:CreateControl(nil, left, CT_CONTROL)
        row:SetDimensions(328, ROW_H)
        row:SetAnchor(TOPLEFT, left, TOPLEFT, 16, 54 + (i - 1) * ROW_H)
        row:SetMouseEnabled(true)
        local strip = WM:CreateControlFromVirtual(DK.name .. "PlannerRow" .. i .. "BG", row, "ZO_ThinListBgStrip")
        strip:SetAnchorFill(row)
        strip:SetHidden(i % 2 == 0)
        local icon = WM:CreateControl(nil, row, CT_TEXTURE)
        icon:SetDimensions(ROW_H - 4, ROW_H - 4)
        icon:SetAnchor(TOPLEFT, row, TOPLEFT, 6, 2)
        local r = { row = row, icon = icon }
        r.text = Text(row, "ZoFontGameShadow", ROW_H + 10, 0, 134, ROW_H)
        r.status = Text(row, "ZoFontGameSmall", 174, 0, 148, ROW_H, TEXT_ALIGN_RIGHT)
        row:SetHandler("OnMouseUp", function(_, _, upInside)
            if not upInside or not r.name then return end
            PlaySound(SOUNDS.DEFAULT_CLICK)
            -- A member whose bars were never loaded can be planned all the same.
            picked = (r.name == ME or DK.sv.crew[r.name]) and r.name or DK.AddCrew(r.name) or ME
            sel = 1
            Refresh()
        end)
        ui.people[i] = r
    end
    -- Planning ahead: any player can be added by name, in the group or not.
    local y = 54 + ROWS * ROW_H + 12
    local hint = Text(left, "ZoFontGameSmall", 18, y, 326, 18)
    Paint(hint, ZO_NORMAL_TEXT)
    hint:SetText("Leader: plan for any player, in your group or not:")
    local back = WM:CreateControlFromVirtual(DK.name .. "PlannerAddBG", left, "ZO_EditBackdrop")
    back:SetDimensions(236, 28)
    back:SetAnchor(TOPLEFT, left, TOPLEFT, 18, y + 24)
    local edit = WM:CreateControlFromVirtual(DK.name .. "PlannerAdd", back, "ZO_DefaultEditForBackdrop")
    edit:SetMaxInputChars(40)
    if edit.SetDefaultText then edit:SetDefaultText("@name") end
    local function Add()
        local name = DK.AddCrew(edit:GetText())
        edit:SetText("")
        edit:LoseFocus()
        if name then picked, sel = name, 1 end
    end
    edit:SetHandler("OnEnter", function() Add() Refresh() end)
    ui.add = edit
    ui.addButton = Button(left, "Add", 80, 264, y + 24, Add)
    ui.load = Button(left, "Load crew", 160, 16, y + 64, function() DK.LoadCrew() end)
    ui.shareAll = Button(left, "Share with crew", 160, 184, y + 64, function() DK.ShareCrew() end)
    ui.shareOne = Button(left, "Share with player", 160, 16, y + 100, function() if picked ~= ME then DK.ShareCrew(picked) end end)
    ui.delete = Button(left, "Delete plan", 160, 184, y + 100, function()
        if picked ~= ME then DK.sv.crew[picked], DK.crewState[picked] = nil, nil end
        picked = ME
    end)
end

local function DrawLeft(people)
    for i, r in ipairs(ui.people) do
        local p = people[i]
        r.row:SetHidden(p == nil)
        r.name = p and p.name
        if p then
            local icon = p.class and p.class > 0 and ZO_GetPlatformClassIcon(p.class)
            r.icon:SetHidden(not icon)
            if icon then r.icon:SetTexture(icon) end
            r.text:SetText(p.text or p.name)
            Paint(r.text, p.name == picked and ZO_SELECTED_TEXT or ZO_NORMAL_TEXT)
            r.status:SetText(PersonState(p))
            Paint(r.status, ZO_DISABLED_TEXT)
        end
    end
    ui.shareOne:SetEnabled(picked ~= ME)
    ui.delete:SetEnabled(picked ~= ME)
end

---------------------------------------------------------------------------
-- Right, top: for a crew member the skill tree and the abilities; for me my press order
---------------------------------------------------------------------------
local function ListRow(child)
    local row = WM:CreateControl(nil, child, CT_CONTROL)
    row:SetDimensions(545, LIST_H)
    local r = { row = row, sq = {}, label = {} }
    local function Use(sq) if sq.ref then PutSkill(Context(), sq.ref, r.ult) end end
    -- The base skill, then its two morphs: a click puts that one into the chosen bar slot.
    r.sq[1] = SkillSquare(row, 48, 6, 6, Use)
    r.label[1] = Text(row, "ZoFontGameLargeBold", 64, 6, 140, 48)
    r.sq[2] = SkillSquare(row, 40, 214, 10, Use)
    r.label[2] = Text(row, "ZoFontGame", 262, 10, 112, 40)
    r.sq[3] = SkillSquare(row, 40, 384, 10, Use)
    r.label[3] = Text(row, "ZoFontGame", 432, 10, 110, 40)
    for n = 1, 3 do r.label[n]:SetMaxLineCount(2) end
    return r
end

local function BuildTree(container)
    local tree = ZO_Tree:New(GetControl(container, "ScrollChild"), 60, -10, 300)
    tree:AddTemplate("ZO_IconHeader", function(_, control, data, open)
        control.text:SetModifyTextType(MODIFY_TEXT_TYPE_UPPERCASE)
        control.text:SetText(data.text)
        control.icon:SetTexture(open and data.down or data.up)
        control.iconHighlight:SetTexture(data.over)
        ZO_IconHeader_Setup(control, open)
    end, nil, nil, nil, 0)
    tree:AddTemplate("DKPerfectPlannerNavEntry", function(_, control, data)
        control:SetText(data.key == -1 and picked == ME and "My burst combo" or data.text)
    end, function(control, data, selected)
        control:SetSelected(selected)
        if selected then
            lineKey, lineText = data.key, data.text
            if not ui.building then
                -- Choosing a skill line ends a search.
                if ui.search and ui.search:GetText() ~= "" then ui.search:SetText("") end
                Refresh()
            end
        end
    end, function(a, b) return a.key == b.key end)
    tree:SetExclusive(true)
    tree:SetOpenAnimation("ZO_TreeOpenAnimation")
    local menu = "EsoUI/Art/MainMenu/menuBar_skills_"
    local bars = tree:AddNode("ZO_IconHeader", { text = "Player", up = menu .. "up.dds", down = menu .. "down.dds", over = menu .. "over.dds" },
        nil, SOUNDS.SKILL_TYPE_SELECTED)
    ui.barsNode = tree:AddNode("DKPerfectPlannerNavEntry", { key = -1, text = "Skills on their bars" }, bars, SOUNDS.SKILL_LINE_SELECTED)
    local headers = {}
    for _, line in ipairs(DK.SkillLines()) do
        local skillType = floor(line.key / 1000)
        if not headers[skillType] then
            local down, up, over = ZO_Skills_GetIconsForSkillType(skillType)
            headers[skillType] = tree:AddNode("ZO_IconHeader", { text = GetString("SI_SKILLTYPE", skillType), up = up, down = down, over = over },
                nil, SOUNDS.SKILL_TYPE_SELECTED)
        end
        tree:AddNode("DKPerfectPlannerNavEntry", line, headers[skillType], SOUNDS.SKILL_LINE_SELECTED)
    end
    ui.building = true
    tree:Commit()
    ui.building = false
    return tree
end

local function BuildTop()
    -- Tree of skill lines on the left, the abilities of the chosen line on the right. Its first entry is the
    -- overview: for a crew member the skills on their bars, for me my burst combo.
    ui.nav = WM:CreateControlFromVirtual(DK.name .. "PlannerNav", right, "ZO_ScrollContainer")
    ui.nav:SetDimensions(326, TOP_H)
    ui.nav:SetAnchor(TOPLEFT, right, TOPLEFT, 12, 50)
    ui.tree = BuildTree(ui.nav)
    ui.lineName = Text(right, "ZoFontHeader2", 364, 48, 306, 28)
    ui.lineName:SetModifyTextType(MODIFY_TEXT_TYPE_UPPERCASE)
    ui.lineName:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    -- Search: the skills of all lines whose name, or the name of one of their morphs, has the text in it.
    local back = WM:CreateControlFromVirtual(DK.name .. "PlannerSearchBG", right, "ZO_EditBackdrop")
    back:SetDimensions(226, 28)
    back:SetAnchor(TOPLEFT, right, TOPLEFT, 930 - PAD - 226, 48)
    local search = WM:CreateControlFromVirtual(DK.name .. "PlannerSearch", back, "ZO_DefaultEditForBackdrop")
    search:SetMaxInputChars(30)
    if search.SetDefaultText then search:SetDefaultText("Search a skill") end
    search:SetHandler("OnTextChanged", function() Refresh() end)
    search:SetHandler("OnEnter", function(self) self:LoseFocus() end)
    ui.search = search
    ui.listBox = WM:CreateControlFromVirtual(DK.name .. "PlannerList", right, "ZO_ScrollContainer")
    ui.listBox:SetDimensions(560, TOP_H - 32)
    ui.listBox:SetAnchor(TOPLEFT, right, TOPLEFT, 356, 82)
    local child = GetControl(ui.listBox, "ScrollChild")
    child:SetResizeToFitDescendents(false)
    child:SetWidth(545)
    ui.listChild = child
    for i = 1, LIST_ROWS do ui.list[i] = ListRow(child) end
    for i = 1, 2 do
        ui.listHead[i] = Text(child, "ZoFontHeader2", 4, 0, 540, 30)
        ui.listHead[i]:SetModifyTextType(MODIFY_TEXT_TYPE_UPPERCASE)
        Paint(ui.listHead[i], ZO_SELECTED_TEXT)
    end
    ui.listHint = Text(right, "ZoFontGame", 372, 96, 520, 66)
    ui.listHint:SetMaxLineCount(3)
    ui.listHint:SetVerticalAlignment(TEXT_ALIGN_TOP)
    Paint(ui.listHint, ZO_DISABLED_TEXT)

    -- Me, first entry of the tree: my press order, and what does not fit
    ui.ownPlan = Text(right, "ZoFontGame", 364, 84, 540, TOP_H - 36)
    ui.ownPlan:SetVerticalAlignment(TEXT_ALIGN_TOP)
    ui.ownPlan:SetWrapMode(TEXT_WRAP_MODE_TRUNCATE)
    ui.ownPlan:SetMaxLineCount(10)
    Paint(ui.ownPlan, ZO_SELECTED_TEXT)
    ui.helpText = "|cC5C29EBelow are your two skill bars. Click a skill there and choose what it does: part of your burst combo, "
        .. "a buff warning, or both.\n\nOn the left are all skill lines: open one and click a skill or morph to put it into "
        .. "the bar slot you chose. Greyed-out ones you do not have yet.\n\nQuick way: \"Pick burst skills\", click them all, "
        .. "and the addon suggests the order.|r"
    ui.ownOff = Text(right, "ZoFontGameSmall", 364, 84, 540, 50)
    ui.ownOff:SetVerticalAlignment(TEXT_ALIGN_TOP)
    ui.ownOff:SetMaxLineCount(3)
    Paint(ui.ownOff, ZO_ERROR_COLOR)
    ui.cleanUp = Button(right, "Remove them", 150, 364, 140, function() CleanUp(Context()) end)
    -- The setup was made for other skills (another character): start one for this character
    ui.newSetup = Button(right, "New setup for this character", 240, 364 + 158, 140, function() DK.NewCharSetup() end)
    -- On a crew plan with planned bars: what is still different, and one button to set it up
    ui.setBars = Button(right, "Set up my bars like this", 240, 364, 50 + TOP_H - 30, function() DK.SetUpBars() end)
end

-- What the list shows: { head = text } or { refs = { base, morph, morph } }.
local function ListData(c)
    local out = {}
    if lineKey == -1 then
        for _, ref in ipairs(c.e.refs or {}) do out[#out + 1] = { refs = { ref } } end
        if #out == 0 then
            return out, "The bars of this player are not loaded. Pick the skills from the skill lines on the left - "
                .. "or press Load crew once you are in a group with them."
        end
        return out
    end
    if lineKey <= 0 then return out, "Choose a skill line on the left." end
    local rows = DK.LineRows(lineKey)
    for pass = 1, 2 do
        local first = true
        for _, row in ipairs(rows) do
            if (row.ult == true) == (pass == 1) then
                if first then
                    out[#out + 1] = { head = GetString(pass == 1 and SI_SKILLS_ULTIMATE_ABILITIES or SI_SKILLS_ACTIVE_ABILITIES) }
                    first = false
                end
                out[#out + 1] = { refs = row }
            end
        end
    end
    return out
end

-- The text in the search box in small letters, nil if it is too short to search for.
local function Query()
    local text = ui.search and ui.search:GetText() or ""
    text = zo_strlower((text:gsub("^%s+", ""):gsub("%s+$", "")))
    return #text >= 2 and text or nil
end

-- All skills with the text in their name, from every skill line: the same rows as in a skill line.
local function SearchData(query)
    if not ui.index then
        ui.index = {}
        for _, line in ipairs(DK.SkillLines()) do
            for _, row in ipairs(DK.LineRows(line.key)) do
                local names = {}
                for n = 1, 3 do
                    if row[n] then names[#names + 1] = zo_strlower(DK.RefName(row[n])) end
                end
                ui.index[#ui.index + 1] = { row = row, text = table.concat(names, "\n") }
            end
        end
    end
    local out, found = {}, 0
    for _, e in ipairs(ui.index) do
        if e.text:find(query, 1, true) then
            found = found + 1
            if #out < LIST_ROWS then out[#out + 1] = { refs = e.row } end
        end
    end
    if found == 0 then return out, "No skill has \"" .. query .. "\" in its name.", 0 end
    return out, nil, found
end

local function DrawTop(c)
    local mine = c.e.mine == true
    local query = Query()
    local summary = mine and lineKey == -1 and not query
    if ui.barsNode and ui.barsNode.control then
        ui.barsNode.control:SetText(mine and "My burst combo" or "Skills on their bars")
    end
    ui.listBox:SetHidden(summary)
    -- My leader planned my bars: what is still different, and one button to set it up.
    local planned = mine and DK.PlannedBars() or nil
    local needs = planned and DK.BarNeeds(planned) or {}
    local off = summary and #needs == 0 and #c.off > 0
    -- None of the combo is on my bars: this setup belongs to other skills, most likely to another character.
    local hasSteps = false
    for _, s in ipairs(c.set.steps) do hasSteps = hasSteps or Filled(c.e, s) end
    local other = off and hasSteps and c.plan == nil
    ui.ownPlan:SetHidden(not summary)
    ui.ownOff:SetHidden(not off)
    ui.cleanUp:SetHidden(not off)
    ui.newSetup:SetHidden(not other)
    ui.setBars:SetHidden(not (summary and #needs > 0))
    if summary then
        ui.listHint:SetHidden(true)
        local text, top, count = DK.PlanText(), 84, 10
        if #needs > 0 then
            local lines = {}
            for i, item in ipairs(needs) do
                if i <= 6 then lines[#lines + 1] = (item.state == "slot" and "|cFFFFFF" or "|cFF9900") .. item.todo .. "|r" end
            end
            if #needs > 6 then lines[#lines + 1] = "... and " .. (#needs - 6) .. " more" end
            ui.lineName:SetText("Your leader planned your bars")
            text, count = table.concat(lines, "\n"), 7
        else
            ui.lineName:SetText("Your burst combo")
            if other then
                ui.ownOff:SetText("The setup \"" .. c.set.name .. "\" is for other skills: none of its combo is on your bars. "
                    .. "Start a new setup for this character - \"" .. c.set.name .. "\" stays as it is.")
            elseif off then
                ui.ownOff:SetText("In your setup, but no longer on your bars: " .. table.concat(c.off, ", "))
            end
            if off then top, count = 178, 5
            elseif not c.plan then text = text .. "\n\n" .. ui.helpText end
        end
        ui.ownPlan:SetText(text)
        ui.ownPlan:SetMaxLineCount(count)
        ui.ownPlan:SetDimensions(540, count * 18 + 6)
        ui.ownPlan:ClearAnchors()
        ui.ownPlan:SetAnchor(TOPLEFT, right, TOPLEFT, 364, top)
        return
    end
    local data, hint, found
    if query then
        data, hint, found = SearchData(query)
        ui.lineName:SetText(found > #data and "Search: first " .. #data .. " of " .. found or "Search: " .. found .. " found")
    else
        data, hint = ListData(c)
        ui.lineName:SetText(lineText or "")
    end
    ui.listHint:SetText(hint or "")
    ui.listHint:SetHidden(hint == nil)
    local chosen = c.bars[sel]
    local y, row, head = 0, 0, 0
    for _, d in ipairs(data) do
        if d.head and head < #ui.listHead then
            head = head + 1
            local h = ui.listHead[head]
            h:SetHidden(false)
            h:SetText(d.head)
            h:ClearAnchors()
            h:SetAnchor(TOPLEFT, ui.listChild, TOPLEFT, 4, y)
            y = y + 32
        elseif d.refs and row < #ui.list then
            row = row + 1
            local r = ui.list[row]
            r.row:SetHidden(false)
            r.row:ClearAnchors()
            r.row:SetAnchor(TOPLEFT, ui.listChild, TOPLEFT, 0, y)
            r.ult = d.refs.ult
            for n = 1, 3 do
                local ref = d.refs[n]
                local isChosen = ref ~= nil and ref == chosen
                -- For my own bars: greyed out what I do not have in this morph.
                local dim = mine and ref ~= nil and DK.SkillState(ref) ~= "slot"
                HideSquare(r.sq[n], ref == nil)
                SetSquare(r.sq[n], ref, isChosen, nil, dim)
                r.label[n]:SetHidden(ref == nil)
                if ref then
                    r.label[n]:SetText(DK.RefName(ref))
                    Paint(r.label[n], isChosen and ZO_SELECTED_TEXT or dim and ZO_DISABLED_TEXT or ZO_NORMAL_TEXT)
                end
            end
            y = y + LIST_H
        end
    end
    for i = head + 1, #ui.listHead do ui.listHead[i]:SetHidden(true) end
    for i = row + 1, #ui.list do ui.list[i].row:SetHidden(true) end
    ui.listChild:SetHeight(max(1, y))
end

---------------------------------------------------------------------------
-- Right, bottom: the two skill bars, what the chosen skill does, and everyone's timing
---------------------------------------------------------------------------
local function BarX(b)
    local n = (b - 1) % 6                   -- 0-4 the skills, 5 the ultimate
    return (b > 6 and COL2 - 46 or PAD) + n * 62 + (n == 5 and 14 or 0)
end

-- The icon that follows the mouse while a skill is dragged.
local function StartDrag(ref)
    ui.ghost.icon:SetTexture(DK.RefIcon(ref) or MISSING)
    ui.ghost:SetHidden(false)
end

local function BuildBottom()
    Heading(right, "Front bar", PAD, BAR_Y, 380)
    Heading(right, "Back bar", COL2 - 46, BAR_Y, 112)
    -- The two burst line-ups: the same bars and buff warnings, each its own skills, order and times.
    ui.tabs = {}
    for n = 1, 2 do
        ui.tabs[n] = Button(right, "", 96, 930 - PAD - 124 - (3 - n) * 102, BAR_Y - 4, function()
            tab = n
            ui.picking = false
        end)
    end
    ui.copyLine = Button(right, "Copy burst 1", 124, 930 - PAD - 124, BAR_Y - 4, function() CopyLine(Context()) end)
    local ghost = WM:CreateTopLevelWindow(DK.name .. "PlannerGhost")
    ghost:SetDimensions(48, 48)
    ghost:SetMouseEnabled(false)
    ghost:SetDrawTier(DT_HIGH)
    ghost:SetHidden(true)
    ghost.icon = WM:CreateControl(nil, ghost, CT_TEXTURE)
    ghost.icon:SetAnchorFill(ghost)
    ghost:SetHandler("OnUpdate", function(self)
        local x, y = GetUIMousePosition()
        self:ClearAnchors()
        self:SetAnchor(CENTER, GuiRoot, TOPLEFT, x, y)
    end)
    ui.ghost = ghost
    for b = 1, 12 do
        local x = BarX(b)
        local sq = SkillSquare(right, 56, x, BAR_Y + 28, function()
            sel = b
            -- While burst skills are being picked, every click puts the skill into the combo or takes it out.
            if ui.picking then ToggleCombo(Context()) end
        end)
        sq.frame:SetHandler("OnDragStart", function()
            if not sq.ref then return end
            ui.drag = b
            StartDrag(sq.ref)
        end)
        sq.frame:SetHandler("OnMouseUp", function()
            local from = ui.drag
            if not from then return end
            ui.drag = nil
            ghost:SetHidden(true)
            -- Dropped on another bar slot?
            local over = WM:GetMouseOverControl()
            for to, other in ipairs(ui.bar) do
                if over == other.frame and to ~= from then
                    PlaySound(SOUNDS.DEFAULT_CLICK)
                    MoveSkill(Context(), from, to)
                    Refresh()
                    return
                end
            end
        end)
        sq.order = Text(sq.frame, "ZoFontGameBold", 4, 2, 24, 18)               -- place in the combo
        sq.count = Text(sq.frame, "ZoFontGameBold", 26, 2, 28, 18, TEXT_ALIGN_RIGHT)
        sq.warn = Text(sq.frame, "ZoFontGameSmall", 2, 38, 52, 16, TEXT_ALIGN_CENTER)
        sq.time = Text(right, "ZoFontGameSmall", x - 3, BAR_Y + 88, 62, 16, TEXT_ALIGN_CENTER)
        Paint(sq.order, ZO_SELECTED_TEXT)
        Paint(sq.count, ZO_SELECTED_TEXT)
        ui.bar[b] = sq
    end

    local y = BAR_Y + 114
    ui.slotName = Text(right, "ZoFontGameBold", PAD, y, 630, 26)
    -- Quick way: pick all burst skills in a row, then the addon puts them in order
    ui.pick = Button(right, "", 236, 930 - PAD - 236, y - 2, function()
        ui.picking = not ui.picking
        if not ui.picking then Suggest(Context()) end
    end)

    -- Burst combo, left
    local function Step(c) local i = c.step[sel] return i and c.set.steps[i] end
    local function IsFirst(c) return c.step[sel] == c.first end
    local function IsTarget(c) return c.step[sel] == c.target end
    local function IsFixed(c) local s = Step(c) return s ~= nil and s.mode == "fixed" end
    ui.combo = Button(right, "", 148, PAD, y + LINE, function() ToggleCombo(Context()) end)
    ui.mode = Button(right, "", 186, PAD + 156, y + LINE, function()
        local c = Context()
        local s = Step(c)
        if s and not IsFirst(c) and not IsTarget(c) then
            s.mode = s.mode == "fixed" and "auto" or "fixed"
            if not c.e.mine then Changed(c) end
        end
    end)
    ui.target = Button(right, "Hit target", 106, PAD + 350, y + LINE, function()
        local c = Context()
        local i = c.step[sel]
        if i and c.set.target ~= i then
            c.set.target = i
            if not c.e.mine then Changed(c) end
        end
    end)
    ui.modeOn = function(c) return Step(c) ~= nil and not IsFirst(c) and not IsTarget(c) end
    ui.targetOn = function(c) return Step(c) ~= nil and not IsTarget(c) end

    -- The press order: the skills of the combo as a row of icons. Dragging one changes the order.
    local orderY = y + 2 * LINE + 8
    ui.orderY = orderY
    local caption = Text(right, "ZoFontGame", PAD, orderY, 100, 36)
    Paint(caption, ZO_NORMAL_TEXT)
    caption:SetText("Press order")
    for n = 1, DK.MAX_STEPS do
        local sq = SkillSquare(right, 36, PAD + 104 + (n - 1) * 42, orderY, function(square)
            if square.slot then sel = square.slot end
        end)
        sq.number = Text(sq.frame, "ZoFontGameBold", 3, 1, 20, 16)
        Paint(sq.number, ZO_SELECTED_TEXT)
        sq.frame:SetHandler("OnDragStart", function()
            if not sq.ref then return end
            ui.dragOrder = n
            StartDrag(sq.ref)
        end)
        sq.frame:SetHandler("OnMouseUp", function()
            local from = ui.dragOrder
            if not from then return end
            ui.dragOrder = nil
            ghost:SetHidden(true)
            local over = WM:GetMouseOverControl()
            for to, other in ipairs(ui.order) do
                if over == other.frame and to ~= from then
                    PlaySound(SOUNDS.DEFAULT_CLICK)
                    MoveOrder(Context(), from, to)
                    Refresh()
                    return
                end
            end
        end)
        ui.order[n] = sq
    end
    ui.orderHint = Text(right, "ZoFontGameSmall", PAD + 104, orderY + 40, 330, 16)
    Paint(ui.orderHint, ZO_DISABLED_TEXT)
    ui.autoOrder = Button(right, "Best order", 104, PAD + 346, orderY + 38, function() AutoOrder(Context()) end)

    -- The timing of the chosen skill: only the lines that apply are shown
    ui.stackY = orderY + 72
    FieldTuner(PAD, ui.stackY, "Hits after (ms)", "steps", "hit", 50, 0, 10000, function(c) return not IsFixed(c) or IsTarget(c) or IsFirst(c) end)
    FieldTuner(PAD, ui.stackY, "Fixed time after 1st skill (ms)", "steps", "at", 50, 0, 10000, function(c) return not IsFirst(c) and (IsFixed(c) or IsTarget(c)) end)
    FieldTuner(PAD, ui.stackY, "Land earlier by (ms)", "steps", "lead", 25, 0, 1000, function(c) return not (IsFirst(c) or IsTarget(c) or IsFixed(c)) end)
    FieldTuner(PAD, ui.stackY, "Number of presses", "steps", "count", 1, 1, 10)

    -- Buff warning, right
    ui.warn = Button(right, "", 190, COL2, y + LINE, function() ToggleBuff(Context()) end)
    ui.clear = Button(right, "Empty slot", 110, COL2 + 200, y + LINE, function() PutSkill(Context(), 0) end)
    ui.stackY2 = y + 2 * LINE + 4
    FieldTuner(COL2, ui.stackY2, "Warn before it ends (ms)", "buffs", "warnMs", 100, 0, 8000)
    -- Only for my own buffs: the game's timer is used unless a duration is set here.
    FieldTuner(COL2, ui.stackY2, "Fixed duration (s), 0 = auto", "buffs", "manual", 1, 0, 60, nil, function(c) return c.e.mine == true end)

    -- Everyone's timing on one line: all bars end at the hit
    ui.lineHead = Heading(right, "From the call to the hit", COL2, y + 4 * LINE + 12, 400)
    ui.lineY = y + 4 * LINE + 42
    for i = 1, TL_ROWS do
        local rowY = ui.lineY + (i - 1) * TL_H
        local row = { ticks = {} }
        row.name = Text(right, "ZoFontGameSmall", COL2, rowY, TL_NAME, TL_H, TEXT_ALIGN_RIGHT)
        row.bar = Box(right, TL_BAR, 8, TL_X, rowY + 4)
        for n = 1, DK.MAX_STEPS do
            row.ticks[n] = Box(right, 3, 14, TL_X, rowY + 1)
            Fill(row.ticks[n], 1, 1, 1, 0.9)
            row.ticks[n]:SetDrawLevel(3)
        end
        row.text = Text(right, "ZoFontGameSmall", TL_X + TL_BAR + 6, rowY, 56, TL_H)
        ui.lines[i] = row
    end
end

local function Seconds(ms) return string.format("%.1f s", ms / 1000) end

local function DrawBottom(c)
    local e, set, plan = c.e, c.set, c.plan
    local place = c.place
    for n, button in ipairs(ui.tabs) do button:SetText(n == c.line and "> Burst " .. n .. " <" or "Burst " .. n) end
    ui.copyLine:SetHidden(c.line ~= 2)
    ui.lineHead:SetText(c.line == 2 and "Burst 2: from the call to the hit" or "From the call to the hit")
    for b, sq in ipairs(ui.bar) do
        local ref = c.bars[b]
        local i, j = c.step[b], c.buff[b]
        local buff = j and set.buffs[j]
        SetSquare(sq, ref, b == sel, i ~= nil and i == c.target)
        sq.order:SetText(i and place[i] and tostring(place[i]) or "")
        sq.count:SetText(i and set.steps[i].count > 1 and "x" .. set.steps[i].count or "")
        local warns = buff ~= nil and (not e.mine or buff.on)
        sq.warn:SetText(warns and "warn" or "")
        Paint(sq.warn, ZO_ERROR_COLOR)
        sq.time:SetText(i and plan and plan.press[i] and Seconds(plan.press[i]) or "")
        Paint(sq.time, ZO_SELECTED_TEXT)
    end

    -- The chosen skill
    local ref = c.bars[sel]
    local has = ref ~= 0
    local i, j = c.step[sel], c.buff[sel]
    local step, buff = i and set.steps[i], j and set.buffs[j]
    local where = (sel > 6 and "Back bar, " or "Front bar, ") .. ((sel - 1) % 6 == 5 and "ultimate" or "skill " .. ((sel - 1) % 6 + 1))
    local text = where .. ": " .. (has and SkillName(c, ref) or "empty - click a skill in the list above")
    if step and i == c.target then text = text .. "  |cFFC832(hit target: the burst lands with this skill)|r" end
    if step and e.mine then
        local hit, learned = DK.HitDelay(step)
        if learned then text = text .. string.format("  |c33FF33measured: hits after %.2f s|r", hit / 1000) end
    end
    if ui.picking then text = "Click every skill that belongs to the burst. Then press the button on the right." end
    ui.slotName:SetText(text)
    ui.pick:SetText(ui.picking and "Done - suggest the order" or "Pick burst skills ...")

    ui.combo:SetText(step and "In the combo: yes" or "In the combo: no")
    ui.combo:SetEnabled(has)
    ui.mode:SetText(step and step.mode == "fixed" and "Press: at a fixed time" or "Press: line up with burst")
    ui.mode:SetEnabled(ui.modeOn(c))
    ui.target:SetEnabled(ui.targetOn(c))
    local warns = buff ~= nil and (not e.mine or buff.on)
    ui.warn:SetText(warns and "Buff warning: on" or "Buff warning: off")
    ui.warn:SetEnabled(has)
    ui.clear:SetEnabled(has)
    -- Only the lines that apply to the chosen skill are shown, one below the other.
    local nextY = { [PAD] = ui.stackY, [COL2] = ui.stackY2 }
    for _, t in ipairs(ui.tuners) do
        local value = t.value(c)
        local on = value ~= nil and (not t.enabled or t.enabled(c))
        t.shown = on
        t.place(nextY[t.x], on)
        if on then
            nextY[t.x] = nextY[t.x] + LINE
            t.text:SetText(value)
            Paint(t.label, ZO_NORMAL_TEXT)
            Paint(t.text, ZO_SELECTED_TEXT)
        end
    end

    -- The press order as a row of icons: drag one to another place to change the order.
    for n, sq in ipairs(ui.order) do
        local stepIndex = plan and plan.order[n]
        local s = stepIndex and set.steps[stepIndex]
        HideSquare(sq, s == nil)
        sq.number:SetHidden(s == nil)
        if s then
            local b
            for slot = 1, 12 do if c.step[slot] == stepIndex then b = b or slot end end
            sq.slot = b
            SetSquare(sq, b and c.bars[b] or s.ref, b == sel, stepIndex == c.target)
            sq.number:SetText(tostring(n))
        end
    end
    ui.orderHint:SetText(plan and #plan.order > 1 and (set.manual and "your own order - drag to change it" or "best order - drag to change it")
        or not plan and (c.line == 2 and "burst 2 is empty: \"Copy burst 1\", or click a skill above, then \"In the combo\""
            or "empty: click a skill above, then \"In the combo\"") or "")
    ui.orderHint:ClearAnchors()
    ui.orderHint:SetAnchor(TOPLEFT, right, TOPLEFT, PAD + 104, ui.orderY + (plan and 40 or 10))
    ui.autoOrder:SetHidden(not (plan and set.manual))

    -- Time line: me first, then everyone with a plan
    local rows, longest = {}, 0
    -- Whoever has no second line-up runs burst 1 when burst 2 is called: that goes for me too.
    local mine = DK.Plan() or c.line == 2 and DK.FirstLinePlan()
    if mine then rows[1] = { name = "You", key = ME, plan = mine } end
    for _, p in ipairs(People()) do
        local entry = p.name ~= ME and DK.sv.crew[p.name]
        local theirs = entry and DK.CrewPlan(entry, c.line)
        if theirs and #rows < TL_ROWS then rows[#rows + 1] = { name = p.name, key = p.name, plan = theirs, crew = true } end
    end
    for _, d in ipairs(rows) do longest = max(longest, d.plan.impact) end
    -- The whole cycle is shown: the call key, the time to get ready, then every combo.
    local ready = longest > 0 and DK.LeadIn(c.line) or 0
    if ready > 0 then
        table.insert(rows, 1, { name = "Call key", call = true })
        rows[TL_ROWS + 1] = nil
    end
    local scale = longest > 0 and TL_BAR / (longest + ready) or 0
    for r, row in ipairs(ui.lines) do
        local d = rows[r]
        row.name:SetHidden(d == nil)
        row.bar:SetHidden(d == nil)
        row.text:SetHidden(d == nil)
        for _, tick in ipairs(row.ticks) do tick:SetHidden(true) end
        if d and d.call then
            -- Grey from the call to the hit; the mark is where the longest combo starts.
            local y = ui.lineY + (r - 1) * TL_H
            row.name:SetText(d.name)
            Paint(row.name, ZO_DISABLED_TEXT)
            row.bar:ClearAnchors()
            row.bar:SetAnchor(TOPLEFT, right, TOPLEFT, TL_X, y + 4)
            row.bar:SetDimensions(TL_BAR, 8)
            Fill(row.bar, 0.5, 0.5, 0.5, 0.8)
            row.text:SetText(Seconds(longest + ready))
            Paint(row.text, ZO_DISABLED_TEXT)
            row.ticks[1]:SetHidden(false)
            row.ticks[1]:ClearAnchors()
            row.ticks[1]:SetAnchor(TOPLEFT, right, TOPLEFT, TL_X + ready * scale - 1, y + 1)
        elseif d then
            local width = max(2, d.plan.impact * scale)
            local x0 = TL_X + TL_BAR - width
            local y = ui.lineY + (r - 1) * TL_H
            -- Orange: this player needs more time than my call gives them.
            local needs, gets = nil, nil
            if d.crew then needs, gets = DK.CrewTiming(d.name, c.line) end
            local short = needs ~= nil and gets ~= nil and needs > gets
            row.name:SetText(d.name)
            Paint(row.name, d.key == picked and ZO_SELECTED_TEXT or ZO_NORMAL_TEXT)
            row.bar:ClearAnchors()
            row.bar:SetAnchor(TOPLEFT, right, TOPLEFT, x0, y + 4)
            row.bar:SetDimensions(width, 8)
            if short then Fill(row.bar, 1, 0.6, 0, 0.9) else Fill(row.bar, 0.2, 0.8, 0.3, 0.9) end
            row.text:SetText(Seconds(d.plan.impact))
            Paint(row.text, short and ZO_ERROR_COLOR or ZO_DISABLED_TEXT)
            for k, stepIndex in ipairs(d.plan.order) do
                local tick = row.ticks[k]
                if tick then
                    tick:SetHidden(false)
                    tick:ClearAnchors()
                    tick:SetAnchor(TOPLEFT, right, TOPLEFT, x0 + d.plan.press[stepIndex] * scale - 1, y + 1)
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- The whole window
---------------------------------------------------------------------------
local function BuildRight()
    right = WM:CreateTopLevelWindow(DK.name .. "PlannerRight")
    right:SetDimensions(930, 690)
    right:SetAnchor(RIGHT, GuiRoot, RIGHT, 0, 32)       -- the game's right panel
    right:SetMouseEnabled(true)
    right:SetHidden(true)
    ui.name = Text(right, "ZoFontHeader3", PAD, 10, 410, 30)
    Paint(ui.name, ZO_NORMAL_TEXT)
    ui.note = Text(right, "ZoFontGameSmall", 440, 15, 466, 20, TEXT_ALIGN_RIGHT)
    Paint(ui.note, ZO_SELECTED_TEXT)
    BuildTop()
    BuildBottom()
end

function Refresh()
    if not scene or not right then return end
    local people = People()         -- first: a plan typed in another spelling moves to the member's real name
    local c = Context()
    DrawLeft(people)
    ui.name:SetText(c.e.mine and "You  -  setup: " .. c.set.name or picked .. (c.e.class and c.e.class ~= "" and "  -  " .. c.e.class or ""))
    local note = DK.NoticeText()
    ui.note:SetText(note ~= "" and note or "Tip: open a skill line on the left and click a skill - or drag one to another slot.")
    DrawTop(c)
    DrawBottom(c)
end

-- Data arrived or a plan changed somewhere else.
function DK.RefreshPlanner()
    if scene and SCENE_MANAGER:IsShowing(SCENE) then Refresh() end
end

local function Build()
    BuildLeft()
    BuildRight()
    scene = ZO_Scene:New(SCENE, SCENE_MANAGER)
    scene:AddFragmentGroup(FRAGMENT_GROUP.MOUSE_DRIVEN_UI_WINDOW)
    scene:AddFragment(RIGHT_BG_FRAGMENT)
    scene:AddFragment(MEDIUM_LEFT_PANEL_BG_FRAGMENT)
    scene:AddFragment(TITLE_FRAGMENT)
    scene:AddFragment(ZO_SetTitleFragment:New(SI_DKP_PLANNER_TITLE))
    scene:AddFragment(ZO_FadeSceneFragment:New(left))
    scene:AddFragment(ZO_FadeSceneFragment:New(right))
    DK.ui.planner = ui
end

function DK.ShowPlanner()
    if IsUnitInCombat("player") then DK.Msg("The combo planner is not for combat.") return end
    if not ZO_Scene or not ZO_Tree or not RIGHT_BG_FRAGMENT or not ZO_SharedMediumLeftPanelBackground then
        DK.Msg("|cFF9900The combo planner could not be built on this game version.|r Please report this.")
        return
    end
    if not scene then Build() end
    if not SCENE_MANAGER:IsShowing(SCENE) then tab = 1 end      -- it always opens on burst 1
    DK.Rescan()
    Refresh()
    if SCENE_MANAGER:IsShowing(SCENE) then SCENE_MANAGER:ShowBaseScene() else SCENE_MANAGER:Show(SCENE) end
end

-- While the planner shows burst 2, that is the line-up my own setup has live.
function DK.PlannerLine()
    return scene and SCENE_MANAGER:IsShowing(SCENE) and tab or nil
end

ZO_CreateStringId("SI_DKP_PLANNER_TITLE", "Combo planner")
ZO_CreateStringId("SI_BINDING_NAME_DKP_CREW_PLANNER", "Open the combo planner (my skills and timings, crew plans)")
