-- Settings panel (Settings > Addons > topG-giga-burst-timer-400). Needs LibAddonMenu-2.0.
local DK = DKPerfect
local NONE = "(none)"
local max = math.max

-- Green-gold menu: headings fade from green to gold, everything else is gold.
local GOLD = "FFC832"
local function Gold(text) return "|c" .. GOLD .. text .. "|r" end
local function Fade(text)
    local out, n = {}, #text
    for i = 1, n do
        local t = n > 1 and (i - 1) / (n - 1) or 0
        out[i] = string.format("|c%02X%02X%02X%s|r", 40 + 215 * t, 215 - 15 * t, 90 - 40 * t, text:sub(i, i))
    end
    return table.concat(out)
end
local function Colored(value, paint)
    if type(value) == "function" then return function() return paint(value()) end end
    return value and paint(value)
end
local function PaintMenu(controls)
    for _, c in ipairs(controls) do
        if c.type == "submenu" then
            c.name = Colored(c.name, Fade)
            PaintMenu(c.controls)
        elseif c.type ~= "header" then      -- headers contain colors already
            c.name = Colored(c.name, Gold)
            c.text = Colored(c.text, Gold)
        end
    end
    return controls
end

function DK.BuildSettings()
    local LAM = LibAddonMenu2
    if not LAM then return end
    local sv, def = DK.sv, DK.defaults
    local skillRefs = {}

    -- Everything on the bars, plus every name already used in a setup.
    local function SkillChoices()
        local seen, list = {}, {}
        local function Add(n) if n and n ~= "" and not seen[n] then seen[n] = true list[#list + 1] = n end end
        for _, n in ipairs(DK.SlottedNames()) do Add(n) end
        for _, s in ipairs(sv.setups) do
            for _, b in ipairs(s.buffs) do Add(b.name) end
            for _, b in ipairs(s.steps) do Add(b.name) end
        end
        table.sort(list)
        table.insert(list, 1, NONE)
        return list
    end
    local function SetupChoices()
        local names, values = {}, {}
        for i, s in ipairs(sv.setups) do names[i], values[i] = i .. ". " .. s.name, i end
        return names, values
    end
    local function RefreshChoices()
        local c = _G["DKPerfectSetupChoice"]
        if c then c:UpdateChoices(SetupChoices()) end
        local skills = SkillChoices()
        for _, ref in ipairs(skillRefs) do
            if _G[ref] then _G[ref]:UpdateChoices(skills) end
        end
    end

    local function Check(name, tip, key)
        return { type = "checkbox", name = name, tooltip = tip, default = def[key],
                 getFunc = function() return sv[key] end, setFunc = function(v) sv[key] = v end }
    end
    local function Slider(name, tip, key, lo, hi, step)
        return { type = "slider", name = name, tooltip = tip, min = lo, max = hi, step = step, default = def[key],
                 getFunc = function() return sv[key] end, setFunc = function(v) sv[key] = v end }
    end
    -- Controls that edit one entry of the active setup. kind = "buffs" or "steps".
    local function Entry(kind, i) return DK.Setup()[kind][i] end
    local function SkillPicker(kind, i)
        local ref = "DKPerfectSkill_" .. kind .. i
        skillRefs[#skillRefs + 1] = ref
        return { type = "dropdown", name = "Skill", tooltip = "Lists the skills on both of your bars.", choices = SkillChoices(),
                 reference = ref, scrollable = 15,
                 getFunc = function() local n = Entry(kind, i).name return n == "" and NONE or n end,
                 setFunc = function(v)
                     Entry(kind, i).name = v == NONE and "" or v
                     if kind == "buffs" then Entry(kind, i).known = false end
                     DK.Reload()
                 end }
    end
    local function EntrySlider(kind, i, name, tip, key, lo, hi, step, after)
        return { type = "slider", name = name, tooltip = tip, min = lo, max = hi, step = step,
                 getFunc = function() return Entry(kind, i)[key] end,
                 setFunc = function(v) Entry(kind, i)[key] = v if after then after(Entry(kind, i)) end end }
    end
    local function Title(kind, i, label)
        return function()
            local n = Entry(kind, i).name
            local t = "|c28D75A" .. label .. " " .. i .. ":|r " .. (n == "" and "|c777777empty|r" or Gold(n))
            if kind == "steps" and n ~= "" and DK.Setup().target == i then t = t .. "  |cFFC832<- hit target|r" end
            return t
        end
    end

    local setupMenu = {
        { type = "dropdown", name = "Setup for this character", choices = (SetupChoices()),
          choicesValues = select(2, SetupChoices()), reference = "DKPerfectSetupChoice",
          getFunc = DK.SetupIndex, setFunc = DK.UseSetup },
        { type = "editbox", name = "Setup name", getFunc = function() return DK.Setup().name end,
          setFunc = function(v) DK.Setup().name = v ~= "" and v or "Setup" RefreshChoices() end },
        { type = "button", name = "New empty setup", width = "half", func = function()
              sv.setups[#sv.setups + 1] = DK.NewSetup("Setup " .. #sv.setups + 1)
              DK.UseSetup(#sv.setups) RefreshChoices()
          end },
        { type = "button", name = "Copy this setup", width = "half", func = function()
              local copy = ZO_DeepTableCopy(DK.Setup())
              copy.name = copy.name .. " copy"
              sv.setups[#sv.setups + 1] = copy
              DK.UseSetup(#sv.setups) RefreshChoices()
          end },
        { type = "button", name = "Delete this setup", width = "half", isDangerous = true, warning = "This cannot be undone.",
          disabled = function() return #sv.setups < 2 end,
          func = function()
              local gone = DK.SetupIndex()
              table.remove(sv.setups, gone)
              for char, i in pairs(sv.charSetup) do
                  if i == gone then sv.charSetup[char] = 1 elseif i > gone then sv.charSetup[char] = i - 1 end
              end
              for _, s in ipairs(sv.setups) do
                  if s.back == gone then s.back = nil elseif s.back and s.back > gone then s.back = s.back - 1 end
              end
              DK.Reload() RefreshChoices()
          end },
    }

    local buffMenu = {
        Check("Enabled", nil, "uptime"),
        Check("Only in combat", nil, "combatOnly"),
        Check("Play a sound", nil, "sound"),
        Slider("Warning icon size", nil, "iconSize", 60, 260, 10),
    }
    for i = 1, DK.MAX_BUFFS do
        buffMenu[#buffMenu + 1] = { type = "header", name = Title("buffs", i, "Buff") }
        buffMenu[#buffMenu + 1] = SkillPicker("buffs", i)
        buffMenu[#buffMenu + 1] = { type = "checkbox", name = "Warn me", getFunc = function() return Entry("buffs", i).on end,
            setFunc = function(v) Entry("buffs", i).on = v end }
        buffMenu[#buffMenu + 1] = EntrySlider("buffs", i, "Warn before it ends (ms)", "0 = the moment it ends.", "warnMs", 0, 8000, 100)
        buffMenu[#buffMenu + 1] = EntrySlider("buffs", i, "Fixed duration (s)", "0 = automatic. Only needed if the automatic timer is wrong.", "manual", 0, 60, 1)
    end

    local burstMenu = {
        { type = "description", text = "The first skill starts the combo. The HIT TARGET is the skill whose hit is the burst moment: "
            .. "all skills set to \"Line up\" are timed so they land together with it." },
        Check("Enabled", nil, "burst"),
        Check("Measure hit times from my own damage", "After 3 measured hits the real delay replaces the setting.", "autoLearn"),
        Slider("Flash this early (ms)", "Your reaction time: press when the flashing starts and you hit the ideal moment.", "leadMs", 0, 800, 25),
        Slider("Flash speed (per second)", nil, "flashHz", 3, 15, 1),
        Slider("+/- text disappears after (ms)", nil, "textMs", 500, 6000, 250),
        { type = "button", name = "Clear measured times", func = DK.ResetLearned },
    }
    local function DropSamples(step) DK.Setup().samples[zo_strlower(step.name)] = nil end
    for i = 1, DK.MAX_STEPS do
        burstMenu[#burstMenu + 1] = { type = "header", name = Title("steps", i, "Skill") }
        burstMenu[#burstMenu + 1] = SkillPicker("steps", i)
        burstMenu[#burstMenu + 1] = { type = "checkbox", name = "This is the hit target",
            getFunc = function() return DK.Setup().target == i end,
            setFunc = function(v) DK.Setup().target = v and i or 1 end }
        burstMenu[#burstMenu + 1] = EntrySlider("steps", i, "Hits after (ms)", "Time from pressing it to its damage. Roughly right is enough, the addon measures it.",
            "hit", 0, 10000, 50, DropSamples)
        burstMenu[#burstMenu + 1] = { type = "dropdown", name = "When to press", choices = { "Line up with the burst", "At a fixed time" },
            choicesValues = { "auto", "fixed" }, disabled = function() return i == 1 or DK.Setup().target == i end,
            getFunc = function() return Entry("steps", i).mode end, setFunc = function(v) Entry("steps", i).mode = v end }
        burstMenu[#burstMenu + 1] = EntrySlider("steps", i, "Fixed time after the first skill (ms)", "For fixed skills, and for the hit target if it is not the first skill.", "at", 0, 10000, 50)
        burstMenu[#burstMenu + 1] = EntrySlider("steps", i, "Land earlier by (ms)", "For debuffs that should be up just before the burst.", "lead", 0, 1000, 25)
        burstMenu[#burstMenu + 1] = EntrySlider("steps", i, "Number of presses", "More than 1 for spammables.", "count", 1, 10, 1)
    end

    local groupMenu = {
        { type = "description", text = "Everyone needs this addon and LibGroupBroadcast. Without a choice the group crown is the burst leader." },
        { type = "button", name = "I am the burst leader", tooltip = "Tells your whole group.", width = "half", func = function() DK.ClaimLead() end },
        { type = "button", name = "Use the crown", width = "half", func = function() DK.SetLeader("crown") end },
        { type = "editbox", name = "Follow this leader", tooltip = "@name of a group member. Only changes it for you.",
          getFunc = function() local t = DK.LeaderTag() return t and GetUnitDisplayName(t) or "" end,
          setFunc = function(v) DK.SetLeader(v) end },
        Check("Red beacon above the leader", nil, "beacon"),
        Check("Join the leader's bursts", "PREPARE popup and timing help when the leader starts.", "joinCalls"),
        { type = "dropdown", name = "As leader, tell the group", choices = { "On my first skill", "On my second skill", "Only with the call key" },
          tooltip = "Second skill: no false alarms if you also cast the first one outside the burst, but the group gets less time.",
          choicesValues = { "first", "second", "key" }, default = def.announce,
          getFunc = function() return sv.announce end, setFunc = function(v) sv.announce = v end },
        Slider("Call key: countdown (ms)", "Head start for the group before your first skill.", "leadIn", 1000, 6000, 250),
        Check("The leader may set up my addon", "Crew plan: the burst leader can see the skills on your bars and send you a setup. Your own setups are kept.", "crewAccept"),
        { type = "button", name = "Back to my own setup", tooltip = "Stops using the leader's crew plan.", func = function() DK.LeaveCrewPlan() end },
        { type = "button", name = "Test as group member", func = function() DK.GroupTest() end },
    }

    ---------------------------------------------------------------------
    -- Crew plan
    ---------------------------------------------------------------------
    local picked                                -- @name of the member being planned
    local crewRefs = {}
    local blank = DK.NewSetup("")
    local function Crew() return picked and sv.crew[picked] end
    local function Planned() local c = Crew() return c and c.setup or blank end
    local function NoCrew() return Crew() == nil end
    local function InGroup()
        local set = {}
        for _, m in ipairs(DK.CrewMembers()) do set[m.name] = true end
        return set
    end
    local function CrewNames()
        local here, names = InGroup(), {}
        for name in pairs(sv.crew) do names[#names + 1] = name end
        table.sort(names, function(a, b)
            if (here[a] or false) ~= (here[b] or false) then return here[a] or false end
            return a < b
        end)
        return names, here
    end
    local function CrewChoices(empty)
        local names, here = CrewNames()
        local texts, values = { empty }, { "" }
        for _, n in ipairs(names) do
            local class = sv.crew[n].class
            texts[#texts + 1] = n .. (class and class ~= "" and " - " .. class or "") .. (here[n] and "" or " (not in group)")
            values[#values + 1] = n
        end
        return texts, values
    end
    local function CrewSkills()
        local texts, values, seen, c = { NONE }, { 0 }, {}, Crew()
        local function Add(ref, note)
            if ref and not seen[ref] then
                seen[ref] = true
                texts[#texts + 1], values[#values + 1] = DK.RefName(ref) .. note, ref
            end
        end
        if c then
            for _, ref in ipairs(c.refs or {}) do Add(ref, "") end
            for _, list in ipairs({ c.setup.steps, c.setup.buffs }) do
                for _, s in ipairs(list) do Add(s.ref, " (not on their bars)") end
            end
        end
        return texts, values
    end
    local function RefreshCrew()
        local names = CrewNames()
        if not Crew() then picked = names[1] end
        if _G["DKPerfectCrewMember"] then _G["DKPerfectCrewMember"]:UpdateChoices(CrewChoices("(press Load crew)")) end
        if _G["DKPerfectCrewCopy"] then _G["DKPerfectCrewCopy"]:UpdateChoices(CrewChoices("(choose)")) end
        local texts, values = CrewSkills()
        for _, ref in ipairs(crewRefs) do
            if _G[ref] then _G[ref]:UpdateChoices(texts, values) end
        end
    end
    local function Seconds(ms) return string.format("%.1f s", ms / 1000) end
    local function CrewOverview()
        local lines, listed = {}, {}
        local function Line(name)
            if listed[name] then return end
            listed[name] = true
            local text = name .. ": " .. (DK.crewState[name] or (sv.crew[name] and "not shared yet" or "not loaded"))
            local needs, gets = DK.CrewTiming(name)
            if needs then
                text = text .. "  |  starts " .. Seconds(needs) .. " before the hit"
                if gets and needs > gets then
                    text = text .. "  |cFF9900(you only give " .. Seconds(max(0, gets)) .. ": "
                        .. (sv.announce == "key" and "raise the countdown" or "use the call key") .. ")|r"
                end
            end
            lines[#lines + 1] = text
        end
        for _, m in ipairs(DK.CrewMembers()) do Line(m.name) end
        if #lines == 0 then return "Nobody in your group yet. Saved plans can still be edited." end
        return table.concat(lines, "\n")
    end
    -- Another member may already have a good time for the same skill.
    local function KnownHit(ref)
        for _, c in pairs(sv.crew) do
            for _, s in ipairs(c.setup.steps) do if s.ref == ref and s.hit > 0 then return s.hit end end
        end
        return 0
    end
    local function CrewPicker(kind, i)
        local ref = "DKPerfectCrew_" .. kind .. i
        crewRefs[#crewRefs + 1] = ref
        local texts, values = CrewSkills()
        return { type = "dropdown", name = "Skill", tooltip = "The skills on this player's bars.", choices = texts, choicesValues = values,
                 reference = ref, scrollable = 15, disabled = NoCrew,
                 getFunc = function() return Planned()[kind][i].ref or 0 end,
                 setFunc = function(v)
                     if NoCrew() then return end
                     local hit = kind == "steps" and v ~= 0 and KnownHit(v)
                     local s = Planned()[kind][i]
                     if s.ref == v then return end
                     s.ref = v ~= 0 and v or nil
                     if hit then s.hit = hit end
                 end }
    end
    local function CrewSlider(kind, i, name, tip, key, lo, hi, step)
        return { type = "slider", name = name, tooltip = tip, min = lo, max = hi, step = step,
                 disabled = function() return Planned()[kind][i].ref == nil end,
                 getFunc = function() return Planned()[kind][i][key] end,
                 setFunc = function(v) if not NoCrew() then Planned()[kind][i][key] = v end end }
    end
    local function CrewTitle(kind, i, label)
        return function()
            local set = Planned()
            local ref = set[kind][i].ref
            return "|c28D75A" .. label .. " " .. i .. ":|r " .. (ref and Gold(DK.RefName(ref)) or "|c777777empty|r")
                .. (kind == "steps" and ref and set.target == i and "  |cFFC832<- hit target|r" or "")
        end
    end

    local crewMenu = {
        { type = "description", text = "For the burst leader. 1. Load crew.  2. Plan each player.  3. Share.\n"
            .. "Your own timing is your active setup under \"Burst combo\"; everyone lands together with your hit target." },
        { type = "button", name = "Load crew", tooltip = "Gets the skills and current setup of everyone in your group. Plans you already made are kept.",
          width = "half", func = function() DK.LoadCrew() end },
        { type = "button", name = "Share setup with crew", tooltip = "Everyone gets their own plan and it becomes active right away. Their own setups are kept.",
          width = "half", func = function() DK.ShareCrew() end },
        { type = "description", text = CrewOverview },
        { type = "dropdown", name = "Plan this player", choices = (CrewChoices("(press Load crew)")),
          choicesValues = select(2, CrewChoices("(press Load crew)")), reference = "DKPerfectCrewMember", scrollable = 15,
          getFunc = function() return Crew() and picked or "" end,
          setFunc = function(v) picked = v ~= "" and v or nil RefreshCrew() end },
        { type = "dropdown", name = "Copy the plan from", tooltip = "For players with the same build.", choices = (CrewChoices("(choose)")),
          choicesValues = select(2, CrewChoices("(choose)")), reference = "DKPerfectCrewCopy", scrollable = 15, disabled = NoCrew,
          getFunc = function() return "" end,
          setFunc = function(v)
              if NoCrew() or v == "" or v == picked or not sv.crew[v] then return end
              Crew().setup = ZO_DeepTableCopy(sv.crew[v].setup)
              RefreshCrew()
          end },
        { type = "button", name = "Share only with this player", width = "half", disabled = NoCrew, func = function() DK.ShareCrew(picked) end },
        { type = "button", name = "Delete this plan", width = "half", disabled = NoCrew, isDangerous = true, warning = "Load crew brings the player back with their own setup.",
          func = function() if picked then sv.crew[picked], DK.crewState[picked] = nil, nil end picked = nil DK.RefreshSettings() end },
    }
    for i = 1, DK.MAX_STEPS do
        local function Add(c) crewMenu[#crewMenu + 1] = c end
        Add({ type = "header", name = CrewTitle("steps", i, "Skill") })
        Add(CrewPicker("steps", i))
        Add({ type = "checkbox", name = "This is the hit target", disabled = function() return Planned().steps[i].ref == nil end,
            getFunc = function() return Planned().target == i end,
            setFunc = function(v) if not NoCrew() then Planned().target = v and i or 1 end end })
        Add(CrewSlider("steps", i, "Hits after (ms)", "Filled in with the player's measured time if they have one.", "hit", 0, 10000, 50))
        Add({ type = "dropdown", name = "When to press", choices = { "Line up with the burst", "At a fixed time" }, choicesValues = { "auto", "fixed" },
            disabled = function() local s = Planned() return s.steps[i].ref == nil or i == 1 or s.target == i end,
            getFunc = function() return Planned().steps[i].mode end,
            setFunc = function(v) if not NoCrew() then Planned().steps[i].mode = v end end })
        Add(CrewSlider("steps", i, "Fixed time after the first skill (ms)", "After this player's own first skill.", "at", 0, 10000, 50))
        Add(CrewSlider("steps", i, "Land earlier by (ms)", "For debuffs that should be up just before the burst.", "lead", 0, 1000, 25))
        Add(CrewSlider("steps", i, "Number of presses", "More than 1 for spammables.", "count", 1, 10, 1))
    end
    for i = 1, DK.MAX_BUFFS do
        crewMenu[#crewMenu + 1] = { type = "header", name = CrewTitle("buffs", i, "Buff") }
        crewMenu[#crewMenu + 1] = CrewPicker("buffs", i)
        crewMenu[#crewMenu + 1] = CrewSlider("buffs", i, "Warn before it ends (ms)", "0 = the moment it ends.", "warnMs", 0, 8000, 100)
    end

    -- For data that arrives while the menu is open.
    local opened = false
    function DK.RefreshSettings(force)
        local panel = _G["DKPerfectPanel"]
        if not force and (not opened or not panel or panel:IsHidden()) then return end
        RefreshChoices()
        RefreshCrew()
        CALLBACK_MANAGER:FireCallbacks("LAM-RefreshPanel", panel)
    end

    LAM:RegisterAddonPanel("DKPerfectPanel", { type = "panel", name = Fade(DK.addon), author = "@RDH",
        version = DK.version, registerForRefresh = true })
    LAM:RegisterOptionControls("DKPerfectPanel", PaintMenu({
        { type = "button", name = "Test", func = DK.Test, width = "half" },
        { type = "button", name = "Move windows", tooltip = "Click again to save.", width = "half",
          func = function() DK.SetMoving(not DK.moving) end },
        { type = "submenu", name = "Setups", controls = setupMenu },
        { type = "submenu", name = "Buff warnings", controls = buffMenu },
        { type = "submenu", name = "Burst combo", controls = burstMenu },
        { type = "submenu", name = "Group burst", controls = groupMenu },
        { type = "submenu", name = "Crew plan (leader)", controls = crewMenu },
    }))
    CALLBACK_MANAGER:RegisterCallback("LAM-PanelOpened", function(panel)
        if panel and panel:GetName() == "DKPerfectPanel" then opened = true DK.Rescan() DK.RefreshSettings(true) end
    end)
end
