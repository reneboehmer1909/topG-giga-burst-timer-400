-- Settings panel (Settings > Addons > topG-giga-burst-timer-400, or /topg). Needs LibAddonMenu-2.0.
local DK = DKPerfect
local NONE = "(none)"
local max = math.max

-- Green-gold menu: headings fade from green to gold, everything else is gold.
local GOLD = "FFC832"
local function Gold(text) return "|c" .. GOLD .. text:gsub("|r", "|r|c" .. GOLD) .. "|r" end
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
            -- Titles that are worked out while the menu is open bring their own colors.
            if type(c.name) == "string" then c.name = Fade(c.name) end
            PaintMenu(c.controls)
        elseif c.type ~= "header" then
            -- Controls that can be greyed out or are dangerous keep the game's own colours, so that this stays visible.
            if c.disabled == nil and not c.isDangerous then c.name = Colored(c.name, Gold) end
            c.text = Colored(c.text, Gold)
        end
    end
    return controls
end

function DK.BuildSettings()
    local LAM = LibAddonMenu2
    if not LAM then return end
    local sv, def = DK.sv, DK.defaults

    ---------------------------------------------------------------------
    -- Dropdowns whose choices change (skills on the bars, group members ...)
    ---------------------------------------------------------------------
    local ownDrops, crewDrops = {}, {}
    local function Dynamic(list, option, build)
        option.choices, option.choicesValues = build()
        list[#list + 1] = { option = option, build = build }
        return option
    end
    local function Rebuild(list)
        for _, e in ipairs(list) do
            local texts, values = e.build()
            e.option.choices, e.option.choicesValues = texts, values
            local control = _G[e.option.reference]
            if control and control.UpdateChoices then
                control:UpdateChoices(texts, values)
                control:UpdateValue()       -- new choices blank the shown text
            end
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
    local PRESS = { "Line up with the burst", "At a fixed time" }
    local PRESS_TIP = "Line up: the addon works out the moment, so that this skill's damage lands together with the hit target.\n"
        .. "Fixed time: always the same time after your first skill, for skills that do no damage."

    -- First filled step, and the hit target that is really used.
    local function First(set, filled)
        for i, s in ipairs(set.steps) do if filled(s) then return i end end
        return 0
    end
    local function Target(set, filled)
        local s = set.steps[set.target]
        return s and filled(s) and set.target or First(set, filled)
    end
    local function HitChoices(set, filled, nameOf)
        local texts, values = {}, {}
        for i, s in ipairs(set.steps) do
            if filled(s) then texts[#texts + 1], values[#values + 1] = i .. ". " .. nameOf(s), i end
        end
        if #texts == 0 then texts[1], values[1] = "(pick a skill first)", 0 end
        return texts, values
    end

    ---------------------------------------------------------------------
    -- My own setup
    ---------------------------------------------------------------------
    local function Named(s) return s.name ~= "" end
    local function Entry(kind, i) return DK.Setup()[kind][i] end
    local function Empty(kind, i) return Entry(kind, i).name == "" end
    local function RefreshOwn() Rebuild(ownDrops) end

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
    local function SkillPicker(kind, i)
        return Dynamic(ownDrops, {
            type = "dropdown", name = "Skill", tooltip = "Lists the skills on both of your bars.",
            reference = "DKPerfectSkill_" .. kind .. i, scrollable = 15,
            getFunc = function() local n = Entry(kind, i).name return n == "" and NONE or n end,
            setFunc = function(v)
                local name, e = v == NONE and "" or v, Entry(kind, i)
                if name == e.name then return end
                if kind == "buffs" then
                    e.name, e.known, e.manual = name, false, 0
                else
                    -- The old skill's times do not fit the new one. A time known from another slot is taken over.
                    local hit = 0
                    for _, set in ipairs(sv.setups) do
                        for _, other in ipairs(set.steps) do if other.name == name and name ~= "" and other.hit > 0 then hit = other.hit end end
                    end
                    DK.Setup().steps[i] = DK.NewStep(name, hit)
                end
                DK.Reload()
                RefreshOwn()
            end }, SkillChoices)
    end
    local function EntrySlider(kind, i, name, tip, key, lo, hi, step, off, after)
        return { type = "slider", name = name, tooltip = tip, min = lo, max = hi, step = step,
                 disabled = function() return Empty(kind, i) or (off ~= nil and off()) end,
                 getFunc = function() return Entry(kind, i)[key] end,
                 setFunc = function(v) Entry(kind, i)[key] = v if after then after(Entry(kind, i)) end end }
    end
    local function Title(kind, i, label)
        return function()
            local e = Entry(kind, i)
            local t = "|c28D75A" .. label .. " " .. i .. ":|r " .. (e.name == "" and "|c777777empty|r" or Gold(e.name))
            if kind == "steps" and e.name ~= "" and Target(DK.Setup(), Named) == i then t = t .. "  |cFFC832<- hit target|r" end
            if kind == "buffs" and e.name ~= "" and not e.on then t = t .. "  |c777777(off)|r" end
            return t
        end
    end

    local setupMenu = {
        { type = "description", text = "A setup is one set of buff warnings plus one burst combo. Make one per build; every character remembers its own." },
        Dynamic(ownDrops, { type = "dropdown", name = "Setup for this character", reference = "DKPerfectSetupChoice",
            getFunc = DK.SetupIndex, setFunc = function(v) DK.UseSetup(v) RefreshOwn() end },
            function()
                local names, values = {}, {}
                for i, s in ipairs(sv.setups) do names[i], values[i] = i .. ". " .. s.name, i end
                return names, values
            end),
        { type = "editbox", name = "Setup name", reference = "DKPerfectSetupName", getFunc = function() return DK.Setup().name end,
          setFunc = function(v) DK.Setup().name = v ~= "" and v or "Setup" RefreshOwn() end },
        { type = "button", name = "New empty setup", width = "half", func = function()
              sv.setups[#sv.setups + 1] = DK.NewSetup("Setup " .. #sv.setups + 1)
              DK.UseSetup(#sv.setups) RefreshOwn()
          end },
        { type = "button", name = "Copy this setup", width = "half", func = function()
              local copy = ZO_DeepTableCopy(DK.Setup())
              copy.name, copy.crewChar, copy.back = copy.name .. " copy", nil, nil
              sv.setups[#sv.setups + 1] = copy
              DK.UseSetup(#sv.setups) RefreshOwn()
          end },
        { type = "button", name = "Delete this setup", isDangerous = true, warning = "This cannot be undone.",
          disabled = function() return #sv.setups < 2 end,
          func = function()
              local gone = DK.SetupIndex()
              local back = sv.setups[gone].back or 1      -- a crew plan knows the setup that was used before it
              if back > gone then back = back - 1 end
              table.remove(sv.setups, gone)
              for char, i in pairs(sv.charSetup) do
                  if i == gone then sv.charSetup[char] = back elseif i > gone then sv.charSetup[char] = i - 1 end
              end
              for _, s in ipairs(sv.setups) do
                  if s.back == gone then s.back = nil elseif s.back and s.back > gone then s.back = s.back - 1 end
              end
              DK.Reload() RefreshOwn()
          end },
    }

    local buffMenu = {
        { type = "description", text = "Shortly before a buff runs out, its icon pops up in the middle of the screen and its key flashes on your bar." },
        Check("Buff warnings on", nil, "uptime"),
        Check("Only in combat", nil, "combatOnly"),
        Check("Hide during my burst combo", "No buff warnings from the start of your combo until its last skill is pressed. After that they are back at once.", "comboQuiet"),
        Check("Play a sound", "A short sound when a warning pops up.", "sound"),
        Slider("Warning icon size", nil, "iconSize", 60, 260, 10),
    }
    for i = 1, DK.MAX_BUFFS do
        buffMenu[#buffMenu + 1] = { type = "submenu", name = Title("buffs", i, "Buff"), controls = {
            SkillPicker("buffs", i),
            { type = "checkbox", name = "Warn me", disabled = function() return Empty("buffs", i) end,
              getFunc = function() return Entry("buffs", i).on end, setFunc = function(v) Entry("buffs", i).on = v end },
            EntrySlider("buffs", i, "Warn before it ends (ms)", "3000 = three seconds before it runs out. 0 = the moment it ends.", "warnMs", 0, 8000, 100),
            EntrySlider("buffs", i, "Fixed duration (s)", "Leave at 0: the addon reads the game's own timer. Set a number only if the warning comes at the wrong time.", "manual", 0, 60, 1),
        } }
    end

    local function IsFirst(i) return First(DK.Setup(), Named) == i end
    local function IsTarget(i) return Target(DK.Setup(), Named) == i end
    local function Fixed(i) return Entry("steps", i).mode == "fixed" end
    local function DropSamples(step) DK.Setup().samples[zo_strlower(step.name)] = nil end
    local burstMenu = {
        { type = "description", text = "Pick your burst skills in the order you press them. Your first skill starts the combo; "
            .. "from then on the key to press flashes yellow (get ready) and then green (now), so that all the damage lands in the same moment." },
        Check("Burst timing on (solo and group)", "Off: no flashing keys, and you neither send nor follow group bursts.", "burst"),
        { type = "description", text = DK.PlanText },
        Dynamic(ownDrops, { type = "dropdown", name = "Hit target", reference = "DKPerfectHitTarget",
            tooltip = "The skill whose hit is the burst moment. Everything else is timed to land together with it. "
                .. "As burst leader, this is the moment your whole group aims for.",
            getFunc = function() return Target(DK.Setup(), Named) end,
            setFunc = function(v) if v > 0 then DK.Setup().target = v end end },
            function() return HitChoices(DK.Setup(), Named, function(s) return s.name end) end),
    }
    for i = 1, DK.MAX_STEPS do
        burstMenu[#burstMenu + 1] = { type = "submenu", name = Title("steps", i, "Skill"), controls = {
            SkillPicker("steps", i),
            EntrySlider("steps", i, "Hits after (ms)", "Time from pressing the skill to its damage: 0 for instant skills, 5000 for one that explodes after 5 seconds. "
                .. "A rough value is enough, the addon measures the exact time from your own hits.", "hit", 0, 10000, 50,
                function() return Fixed(i) and not IsTarget(i) and not IsFirst(i) end, DropSamples),
            { type = "dropdown", name = "When to press", tooltip = PRESS_TIP, choices = PRESS, choicesValues = { "auto", "fixed" },
              disabled = function() return Empty("steps", i) or IsFirst(i) or IsTarget(i) end,
              getFunc = function() return Entry("steps", i).mode end, setFunc = function(v) Entry("steps", i).mode = v end },
            EntrySlider("steps", i, "Fixed time after the first skill (ms)", "Only for \"At a fixed time\", and for the hit target if it is not your first skill (0 = automatic: it lands together with your first skill).",
                "at", 0, 10000, 50, function() return IsFirst(i) or not (Fixed(i) or IsTarget(i)) end),
            EntrySlider("steps", i, "Land earlier by (ms)", "For debuffs that should be on the enemy just before the burst hits.",
                "lead", 0, 1000, 25, function() return IsFirst(i) or IsTarget(i) or Fixed(i) end),
            EntrySlider("steps", i, "Number of presses", "More than 1 for a spammable that you keep pressing at the end.", "count", 1, 10, 1),
        } }
    end
    burstMenu[#burstMenu + 1] = { type = "submenu", name = "Fine tuning", controls = {
        Check("Measure hit times from my own damage", "After 3 measured hits the real delay replaces the \"Hits after\" setting.", "autoLearn"),
        { type = "button", name = "Reset measured times", tooltip = "Use this after a patch changed your skills.", func = DK.ResetLearned },
        Slider("Flash this early (ms)", "Your reaction time: press when the flashing starts and you hit the ideal moment.", "leadMs", 0, 800, 25),
        Slider("Flash speed (per second)", nil, "flashHz", 3, 15, 1),
        Slider("+/- text disappears after (ms)", "The small text at the screen edge that shows how early (-) or late (+) each press was.", "textMs", 500, 6000, 250),
    } }

    local groupMenu = {
        { type = "description", text = "The burst leader starts, everyone else gets a big PREPARE BURST and their own keys flash, so that the whole group's damage lands "
            .. "on the leader's hit. Everyone needs this addon and LibGroupBroadcast." },
        { type = "description", text = function()
              local note = DK.NoticeText()
              return DK.GroupStatus() .. (note ~= "" and "\n|cFFFFFF" .. note .. "|r" or "")
          end },
        Dynamic(ownDrops, { type = "dropdown", name = "Burst leader", reference = "DKPerfectLeader", scrollable = 15,
            tooltip = "Who starts the burst. Without a choice it is the group crown. Choosing yourself tells your whole group.",
            getFunc = DK.LeaderChoice, setFunc = function(v) DK.SetLeader(v) end }, DK.LeaderChoices),
        Check("Red beacon above the leader", "A red arrow in the world, visible through walls. Without a chosen leader it only shows in PvP zones.", "beacon"),
        Check("Join the leader's bursts", "PREPARE BURST popup and flashing keys when the leader starts.", "joinCalls"),
        { type = "dropdown", name = "As leader, tell the group", choices = { "With the call key", "On my first skill", "On my second skill" },
          tooltip = "Call key: a countdown before you start, so everyone has time for their whole combo. Set the key under Controls > Keybindings > topG-giga-burst-timer-400.\n"
              .. "First skill: no key needed, but members whose combo is as long as yours lose their first skill.\n"
              .. "Second skill: like first, without false alarms when you use your first skill outside the burst.",
          choicesValues = { "key", "first", "second" }, default = def.announce,
          getFunc = function() return sv.announce end, setFunc = function(v) sv.announce = v end },
        Slider("Call key: countdown (ms)", "Head start for the group before your own first skill.", "leadIn", 1000, 6000, 250),
        Check("The leader may set up my addon", "Crew plan: the burst leader can see the skills on your bars and send you a ready-made setup. Your own setups are kept.", "crewAccept"),
        { type = "button", name = "Back to my setup", tooltip = "Stops using the leader's crew plan and returns to the setup you had before.", width = "half",
          disabled = function() return not DK.Setup().crewChar end, func = function() DK.LeaveCrewPlan() end },
        { type = "button", name = "Test as member", tooltip = "Closes the menu and shows what you see when the leader starts a burst.", width = "half",
          func = DK.FromMenu(function() DK.GroupTest() end) },
    }

    local teamMenu = {
        { type = "description", text = "Two small lists for the whole group: everyone's ultimate, and a bar for every burst combo that is running. "
            .. "They show the members who have this addon in version 2.5.0 or newer. Drag them with \"Move windows\"." },
        Check("Show everyone's ultimate", "Each member's ultimate and how full it is. Green means ready.", "ultShow"),
        Check("Show a bar for every combo", "A bar appears when a member starts their burst combo and runs out at the moment their damage lands. "
            .. "The white line is the group's moment. Green lands with the group; gold with +0.4 lands 0.4 s after it, so that player can still adjust.", "barsShow"),
        Check("Share my ultimate and my combo", "Without this the others do not see you in their lists.", "teamShare"),
        { type = "dropdown", name = "My ultimate in the list", choices = { "Automatic", "Front bar", "Back bar" },
          tooltip = "Automatic: the ultimate of your setup, otherwise the one on your front bar.",
          choicesValues = { "auto", "front", "back" }, default = def.ultBar,
          getFunc = function() return sv.ultBar end, setFunc = function(v) sv.ultBar = v end },
    }

    ---------------------------------------------------------------------
    -- Crew plan
    ---------------------------------------------------------------------
    local picked                                -- @name of the member being planned
    local blank = DK.NewSetup("")
    local function Crew() return picked and sv.crew[picked] end
    local function Planned() local c = Crew() return c and c.setup or blank end
    local function NoCrew() return Crew() == nil end
    local function HasRef(s) return s.ref ~= nil end
    local function NoRef(kind, i) return Planned()[kind][i].ref == nil end
    local function CrewFirst(i) return First(Planned(), HasRef) == i end
    local function CrewTarget(i) return Target(Planned(), HasRef) == i end
    local function CrewFixed(i) return Planned().steps[i].mode == "fixed" end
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
        return function()
            local names, here = CrewNames()
            local texts, values = { empty }, { "" }
            if not empty then texts, values = {}, {} end
            for _, n in ipairs(names) do
                local class = sv.crew[n].class
                texts[#texts + 1] = n .. (class and class ~= "" and " - " .. class or "") .. (here[n] and "" or " (not in group)")
                values[#values + 1] = n
            end
            return texts, values
        end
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
        if not Crew() then picked = (CrewNames())[1] end
        Rebuild(crewDrops)
    end
    local function Seconds(ms) return string.format("%.1f s", ms / 1000) end
    local function CrewOverview()
        local lines, note = {}, DK.NoticeText()
        if note ~= "" then lines[1] = "|cFFFFFF" .. note .. "|r" end
        for _, m in ipairs(DK.CrewMembers()) do
            local name = m.name
            local text = name .. ": " .. (DK.crewState[name] or (sv.crew[name] and "plan not shared yet" or "skills not loaded yet"))
            local needs, gets = DK.CrewTiming(name)
            if needs then
                text = text .. "  |  starts " .. Seconds(needs) .. " before the hit"
                if gets and needs > gets then
                    text = text .. "  |cFF9900(you only give " .. Seconds(max(0, gets)) .. ": "
                        .. (sv.announce == "key" and "raise the countdown" or "use the call key") .. " under \"Group burst\")|r"
                end
            end
            lines[#lines + 1] = text
        end
        if #lines == 0 then return "Nobody else is in your group yet. Plans you saved earlier can still be edited below." end
        return table.concat(lines, "\n")
    end
    local function CrewPlanText()
        if NoCrew() then return "No player chosen yet. Press \"Load crew\" while you are in a group." end
        local plan = DK.Plan(Planned())
        if not plan then return picked .. " has no burst skills planned yet. Pick them below, in the order they are pressed." end
        local lines = DK.PlanLines(plan, Planned(), function(s) return DK.RefName(s.ref) end)
        table.insert(lines, 1, "Press order for " .. picked .. " (time after their first skill):")
        return table.concat(lines, "\n")
    end
    -- Another member may already have a good time for the same skill.
    local function KnownHit(ref)
        for _, c in pairs(sv.crew) do
            for _, s in ipairs(c.setup.steps) do if s.ref == ref and s.hit > 0 then return s.hit end end
        end
        return 0
    end
    -- The leader changed this plan: it is no longer what the player has, and Load crew must not replace it.
    local function Edited()
        local c = Crew()
        if c then c.edited = true DK.crewState[picked] = nil end
    end
    local function CrewPicker(kind, i)
        return Dynamic(crewDrops, {
            type = "dropdown", name = "Skill", tooltip = "The skills on this player's bars.",
            reference = "DKPerfectCrew_" .. kind .. i, scrollable = 15, disabled = NoCrew,
            getFunc = function() return Planned()[kind][i].ref or 0 end,
            setFunc = function(v)
                if NoCrew() then return end
                local hit = kind == "steps" and v ~= 0 and KnownHit(v)
                local s = Planned()[kind][i]
                if s.ref == v then return end
                s.ref = v ~= 0 and v or nil
                if kind == "steps" then s.hit, s.mode, s.at, s.lead, s.count = hit or 0, "auto", 0, 0, 1 end
                Edited()
                RefreshCrew()
            end }, CrewSkills)
    end
    local function CrewSlider(kind, i, name, tip, key, lo, hi, step, off)
        return { type = "slider", name = name, tooltip = tip, min = lo, max = hi, step = step,
                 disabled = function() return NoRef(kind, i) or (off ~= nil and off()) end,
                 getFunc = function() return Planned()[kind][i][key] end,
                 setFunc = function(v) if not NoCrew() and Planned()[kind][i][key] ~= v then Planned()[kind][i][key] = v Edited() end end }
    end
    local function CrewTitle(kind, i, label)
        return function()
            local ref = Planned()[kind][i].ref
            return "|c28D75A" .. label .. " " .. i .. ":|r " .. (ref and Gold(DK.RefName(ref)) or "|c777777empty|r")
                .. (kind == "steps" and ref and CrewTarget(i) and "  |cFFC832<- hit target|r" or "")
        end
    end

    local crewMenu = {
        { type = "description", text = "For the burst leader: set up everyone's addon from here.\n1. Load crew   2. Choose a player and plan their skills   3. Share with crew\n"
            .. "Your own combo is your setup under \"Burst combo\". Everyone's damage lands together with your hit target." },
        { type = "button", name = "1. Load crew", tooltip = "Gets the skills and the current setup of everyone in your group. Plans you changed are kept.",
          func = function() DK.LoadCrew() end },
        { type = "description", text = CrewOverview },
        Dynamic(crewDrops, { type = "dropdown", name = "2. Plan this player", reference = "DKPerfectCrewMember", scrollable = 15,
            getFunc = function() return Crew() and picked or "" end,
            setFunc = function(v) picked = v ~= "" and v or nil RefreshCrew() end },
            function()
                if #(CrewNames()) == 0 then return { "(press Load crew)" }, { "" } end
                return CrewChoices(nil)()
            end),
        Dynamic(crewDrops, { type = "dropdown", name = "Copy the plan from", tooltip = "For players with the same build.",
            reference = "DKPerfectCrewCopy", scrollable = 15, disabled = NoCrew,
            getFunc = function() return "" end,
            setFunc = function(v)
                if NoCrew() or v == "" or v == picked or not sv.crew[v] then return end
                Crew().setup = ZO_DeepTableCopy(sv.crew[v].setup)
                Edited()
                RefreshCrew()
            end }, CrewChoices("(choose)")),
        { type = "button", name = "3. Share with crew", tooltip = "Everyone gets their own plan and it becomes active right away. Their own setups are kept.",
          width = "half", func = function() DK.ShareCrew() end },
        { type = "button", name = "Share with player", tooltip = "Sends the plan only to the chosen player.", width = "half", disabled = NoCrew,
          func = function() DK.ShareCrew(picked) end },
        { type = "button", name = "Delete this plan", disabled = NoCrew, isDangerous = true,
          warning = "\"Load crew\" brings the player back with their own setup.",
          func = function() if picked then sv.crew[picked], DK.crewState[picked] = nil, nil end picked = nil RefreshCrew() end },
        { type = "description", text = CrewPlanText },
        Dynamic(crewDrops, { type = "dropdown", name = "Their hit target", reference = "DKPerfectCrewTarget", disabled = NoCrew,
            tooltip = "The skill of this player that should land exactly on your hit. Their other skills are timed around it.",
            getFunc = function() return Target(Planned(), HasRef) end,
            setFunc = function(v) if v > 0 and not NoCrew() and Planned().target ~= v then Planned().target = v Edited() end end },
            function() return HitChoices(Planned(), HasRef, function(s) return DK.RefName(s.ref) end) end),
    }
    for i = 1, DK.MAX_STEPS do
        crewMenu[#crewMenu + 1] = { type = "submenu", name = CrewTitle("steps", i, "Skill"), controls = {
            CrewPicker("steps", i),
            CrewSlider("steps", i, "Hits after (ms)", "Time from pressing the skill to its damage. Filled in with the player's own measured time if they have one.",
                "hit", 0, 10000, 50, function() return CrewFixed(i) and not CrewTarget(i) and not CrewFirst(i) end),
            { type = "dropdown", name = "When to press", tooltip = PRESS_TIP, choices = PRESS, choicesValues = { "auto", "fixed" },
              disabled = function() return NoRef("steps", i) or CrewFirst(i) or CrewTarget(i) end,
              getFunc = function() return Planned().steps[i].mode end,
              setFunc = function(v) if not NoCrew() and Planned().steps[i].mode ~= v then Planned().steps[i].mode = v Edited() end end },
            CrewSlider("steps", i, "Fixed time after the first skill (ms)", "After this player's own first skill.", "at", 0, 10000, 50,
                function() return CrewFirst(i) or not (CrewFixed(i) or CrewTarget(i)) end),
            CrewSlider("steps", i, "Land earlier by (ms)", "For debuffs that should be on the enemy just before the burst hits.", "lead", 0, 1000, 25,
                function() return CrewFirst(i) or CrewTarget(i) or CrewFixed(i) end),
            CrewSlider("steps", i, "Number of presses", "More than 1 for a spammable.", "count", 1, 10, 1),
        } }
    end
    for i = 1, DK.MAX_BUFFS do
        crewMenu[#crewMenu + 1] = { type = "submenu", name = CrewTitle("buffs", i, "Buff"), controls = {
            CrewPicker("buffs", i),
            CrewSlider("buffs", i, "Warn before it ends (ms)", "3000 = three seconds before it runs out. Without any buff here the player keeps their own buff warnings.",
                "warnMs", 0, 8000, 100),
        } }
    end

    ---------------------------------------------------------------------
    -- Panel
    ---------------------------------------------------------------------
    -- For data that arrives while the menu is open.
    local opened, waiting = false, false
    local function Busy()
        for _, list in ipairs({ ownDrops, crewDrops }) do
            for _, e in ipairs(list) do
                local c = _G[e.option.reference]
                if c and c.dropdown and c.dropdown.IsDropdownVisible and c.dropdown:IsDropdownVisible() then return true end
            end
        end
        local name = _G["DKPerfectSetupName"]
        return name ~= nil and name.editbox ~= nil and name.editbox.HasFocus ~= nil and name.editbox:HasFocus()
    end
    function DK.RefreshSettings(force)
        local panel = DK.panel
        if not force and (not opened or not panel or panel:IsHidden()) then return end
        if not force and Busy() then
            if not waiting then
                waiting = true
                zo_callLater(function() waiting = false DK.RefreshSettings() end, 500)
            end
            return
        end
        RefreshOwn()
        RefreshCrew()
        CALLBACK_MANAGER:FireCallbacks("LAM-RefreshPanel", panel)
    end

    DK.panel = LAM:RegisterAddonPanel("DKPerfectPanel", { type = "panel", name = Fade(DK.addon), author = "@RDH",
        version = DK.version, registerForRefresh = true, website = "https://github.com/reneboehmer1909/topG-giga-burst-timer-400" })
    LAM:RegisterOptionControls("DKPerfectPanel", PaintMenu({
        { type = "description", text = DK.Summary },
        { type = "button", name = "Test", tooltip = "Closes the menu and shows every buff warning, a practice burst and the group lists.", width = "half", func = DK.FromMenu(DK.Test) },
        { type = "button", name = "Move windows", tooltip = "Closes the menu so you can drag the warning icons, the timing text, the popup and the group lists to where you want them.",
          width = "half", func = DK.FromMenu(function() DK.SetMoving(true) end) },
        { type = "submenu", name = "Setups", controls = setupMenu },
        { type = "submenu", name = "Buff warnings", controls = buffMenu },
        { type = "submenu", name = "Burst combo", controls = burstMenu },
        { type = "submenu", name = "Group burst", controls = groupMenu },
        { type = "submenu", name = "Group overview", controls = teamMenu },
        { type = "submenu", name = "Crew plan (leader)", controls = crewMenu },
    }))
    local function Ours(panel) return panel and panel.GetName and panel:GetName() == "DKPerfectPanel" end
    -- The lists of skills are from the moment the addon loaded: bring them up to date before they are shown.
    CALLBACK_MANAGER:RegisterCallback("LAM-BeforePanelControlsCreated", function(panel)
        if Ours(panel) then DK.Rescan() RefreshOwn() RefreshCrew() end
    end)
    CALLBACK_MANAGER:RegisterCallback("LAM-PanelOpened", function(panel)
        if Ours(panel) then opened = true DK.Rescan() DK.RefreshSettings(true) end
    end)
end
