-- Settings panel (Settings > Addons > topG-giga-burst-timer-400, or /topg). Needs LibAddonMenu-2.0.
local DK = DKPerfect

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
    local ownDrops = {}
    local function Dynamic(list, option, build)
        option.choices, option.choicesValues = build()
        list[#list + 1] = { option = option, build = build }
        return option
    end
    -- LibAddonMenu writes the name of a control once, when the menu is built. Rows whose name changes
    -- (a skill on my bars, a member of my group) get it written again whenever the menu is refreshed.
    local ownNames, presetNames = {}, {}
    local function Named(list, option) list[#list + 1] = option return option end
    local function Rename(list)
        for _, o in ipairs(list) do
            local c = _G[o.reference]
            if c and c.label and c.label.SetText then c.label:SetText(o.name()) end
        end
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

    -- Every control that is a setting of the addon gets a name here. A group preset holds exactly
    -- these, and reads, changes and applies them through the control itself (Presets.lua).
    -- follows: for a setting that follows another one until it is set (a color that is each player's
    -- own, the time of burst 2): { unset = is it following, reset = make it follow again }.
    local shareKey, shareFollows, presetText = {}, {}, {}
    local function Share(key, control, follows) shareKey[control], shareFollows[control] = key, follows return control end
    local function Unset(key) return { unset = function() return sv[key] == nil end } end
    local function Check(name, tip, key)
        return Share(key, { type = "checkbox", name = name, tooltip = tip, default = def[key],
                 getFunc = function() return sv[key] end, setFunc = function(v) sv[key] = v end })
    end
    local function Slider(name, tip, key, lo, hi, step)
        return Share(key, { type = "slider", name = name, tooltip = tip, min = lo, max = hi, step = step, default = def[key],
                 getFunc = function() return sv[key] end, setFunc = function(v) sv[key] = v end })
    end
    local function RefreshOwn() Rebuild(ownDrops) end
    local PLANNER = "Skills, buff warnings and timings are set up in the combo planner: your two skill bars as they are in the game, "
        .. "and for each skill whether it is part of your burst combo, gets a buff warning, or both."
    local function PlannerButton()
        return { type = "button", name = "Open combo planner", tooltip = "Closes the menu and opens the planner window. Also: /topg plan, or the key under Controls > Keybindings > "
            .. DK.addon .. ".", func = DK.FromMenu(function() DK.ShowPlanner() end) }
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
        { type = "description", text = "Shortly before a buff runs out, its icon pops up in the middle of the screen and its key flashes on your bar. "
            .. "Which skills get a warning is chosen in the combo planner." },
        Check("Buff warnings on", nil, "uptime"),
        Check("Only in combat", nil, "combatOnly"),
        Check("Hide during my burst combo", "No buff warnings from the start of your combo until its last skill is pressed. After that they are back at once.", "comboQuiet"),
        Check("Play a sound", "A short sound when a warning pops up.", "sound"),
        { type = "description", text = "The size of the icon and its colors are under Size and colors." },
    }

    local burstMenu = {
        { type = "description", text = "Your first skill starts the combo; from then on the key to press flashes yellow (get ready) and then green (now), "
            .. "so that all the damage lands in the same moment. The skills and their order are chosen in the combo planner." },
        Check("Burst timing on (solo and group)", "Off: no flashing keys, and you neither send nor follow group bursts.", "burst"),
        { type = "description", text = DK.PlanText },
    }
    burstMenu[#burstMenu + 1] = { type = "submenu", name = "Fine tuning", controls = {
        Check("Measure hit times from my own damage", "After 3 measured hits the real delay replaces the \"Hits after\" setting.", "autoLearn"),
        { type = "button", name = "Reset measured times", tooltip = "Use this after a patch changed your skills.", func = DK.ResetLearned },
        Slider("Flash this early (ms)", "Your reaction time: press when the flashing starts and you hit the ideal moment.", "leadMs", 0, 800, 25),
        Slider("Flash speed (per second)", nil, "flashHz", 3, 15, 1),
        Slider("+/- text disappears after (ms)", "The small text at the screen edge that shows how early (-) or late (+) each press was.", "textMs", 500, 6000, 250),
    } }

    -- As burst leader: the colors of the stack ring for everyone. The standard is not stored, so that
    -- everyone keeps their own colors (Size and colors).
    local function StackColor(name, key, group, tip)
        local base = DK.BaseColor(group)
        return Share(key, { type = "colorpicker", name = name, tooltip = tip, default = base,
                 getFunc = function()
                     local c = sv[key]
                     if c then return c[1], c[2], c[3] end
                     return DK.GetColor(group)
                 end,
                 setFunc = function(r, g, b)
                     if not (r and g and b) then return end
                     if math.abs(r - base.r) < 0.01 and math.abs(g - base.g) < 0.01 and math.abs(b - base.b) < 0.01 then sv[key] = nil
                     else sv[key] = { r, g, b } end
                 end }, Unset(key))
    end
    -- As burst leader: the big text my group gets when I call burst 1 or 2, and its color.
    local function CallText(n)
        return Share("callText" .. n, { type = "editbox", name = "Burst " .. n .. ": text for the group", isMultiline = false, maxChars = 24,
                 tooltip = "The big text everyone in your group sees when you call burst " .. n .. ". Up to 24 letters, digits and signs. "
                     .. "Empty: " .. (n == 2 and DK.CALL2 or DK.CALL) .. ". Try it with /topg test" .. (n == 2 and " (burst 1) or /topg grouptest 2." or "."),
                 default = "", getFunc = function() return sv["callText" .. n] or "" end,
                 setFunc = function(v) sv["callText" .. n] = DK.CleanCallText(v) end })
    end
    local function CallColor(n)
        local base = DK.BaseColor("good")
        return Share("callColor" .. n, { type = "colorpicker", name = "Burst " .. n .. ": color of the text", default = base,
                 tooltip = "The color the text for burst " .. n .. " flashes in, for everyone in your group. To get the standard back: the button \"Standard look\" under Size and colors.",
                 getFunc = function()
                     local c = sv["callColor" .. n]
                     if c then return c[1], c[2], c[3] end
                     return DK.GetColor("good")
                 end,
                 setFunc = function(r, g, b)
                     if not (r and g and b) then return end
                     -- The standard color is not stored, so that it follows the colors of this menu.
                     if math.abs(r - base.r) < 0.01 and math.abs(g - base.g) < 0.01 and math.abs(b - base.b) < 0.01 then sv["callColor" .. n] = nil
                     else sv["callColor" .. n] = { r, g, b } end
                 end }, Unset("callColor" .. n))
    end

    local groupMenu = {
        { type = "description", text = "The burst leader calls, everyone gets a big ATTENTION - GROUP BURST and their own keys flash at the right moments, so that the whole group's damage lands "
            .. "on the leader's hit. Everyone needs this addon and LibGroupBroadcast." },
        { type = "description", text = function()
              local note = DK.NoticeText()
              return DK.GroupStatus() .. (note ~= "" and "\n|cFFFFFF" .. note .. "|r" or "")
          end },
        Dynamic(ownDrops, { type = "dropdown", name = "Burst leader", reference = "DKPerfectLeader", scrollable = 15,
            tooltip = "Who starts the burst. Without a choice it is the group crown. Choosing yourself tells your whole group.",
            getFunc = DK.LeaderChoice, setFunc = function(v) DK.SetLeader(v) end }, DK.LeaderChoices),
        Check("Beam over the leader", "A tall beam in the world on the burst leader's position, as in RdK Group Tool, and a small arrow above their head. "
            .. "It shows wherever you are in a group with a burst leader (the crown, or whoever took the lead). Not shown for yourself: "
            .. "\"Test\" puts it over your own head for a moment so you can see it. Its size and color are under Size and colors.", "beacon"),
        Check("Arrow over the leader's head", "The small arrow above the burst leader's head that shows through walls. Off: only the beam.", "beaconArrow"),
        Check("Leader beam is seen through hills and walls", "On: the beam over the leader is always visible. Off: hills, walls and buildings hide it, as in RdK Group Tool.", "beaconThrough"),
        { type = "checkbox", name = "Stack ring around me for everyone", tooltip = "As burst leader: a ring on the ground around you that everyone in your group sees. "
            .. "It shows how close they have to stay to you, for heals and everything else that only reaches so far. "
            .. "For each player the ring is green while they are inside and gold when they are too far away. Also: /topg stack, or the key under Controls > Keybindings.",
          default = def.stackOn, getFunc = function() return sv.stackOn end, setFunc = function(v) if v ~= sv.stackOn then DK.ToggleStack() end end },
        Slider("Radius of the stack ring", "In metres. How close to you everyone should stay.", "stackRadius", 3, 20, 1),
        StackColor("Stack ring: color inside", "stackColorIn", "good", "The color of the stack ring for a player who is inside it, for everyone in your group. "
            .. "Standard: each player's own color \"Good\" (green). Back to it: the button \"Standard look\" under Size and colors."),
        StackColor("Stack ring: color outside", "stackColorOut", "warn", "The color of the stack ring for a player who is too far away, for everyone in your group. "
            .. "Standard: each player's own color \"Attention\" (gold). Back to it: the button \"Standard look\" under Size and colors."),
        Check("Show me the leader's stack ring", "The ring on the ground around the burst leader, if the leader has switched it on.", "stackSee"),
        Check("Join the leader's bursts", "The big ATTENTION - GROUP BURST and flashing keys when the leader calls.", "joinCalls"),
        { type = "description", text = "As leader you call a group burst with the call key only: set it under Controls > Keybindings > " .. DK.addon
            .. " (or type /topg call). Your own skills never call the group, so you can use them freely." },
        Slider("Burst 1: time to get ready (ms)", "When you press the first call key, everyone gets this long to get ready. Then the longest combo of your group starts "
            .. "(of the plans you loaded or made in the combo planner), players with a shorter combo start later, and all hits land together.", "leadIn", 1500, 6000, 250),
        Share("leadIn2", { type = "slider", name = "Burst 2: time to get ready (ms)", min = 1500, max = 6000, step = 250, default = def.leadIn,
          tooltip = "The same for the second call key: how long everyone gets to get ready before the longest combo of burst 2 starts. "
              .. "A short time for a quick burst, a long one for a burst everyone has to set up for. Until you move this slider, burst 2 takes the time of burst 1.",
          getFunc = function() return DK.LeadIn(2) end, setFunc = function(v) sv.leadIn2 = v end },
          { unset = function() return sv.leadIn2 == nil end, reset = function() sv.leadIn2 = nil end }),
        { type = "description", text = "Two bursts: every setup has a second burst line-up, for example a short and a long burst. "
            .. "In the combo planner the buttons \"Burst 1\" and \"Burst 2\" switch between them; burst 2 can start as a copy of burst 1 and then gets its own skills, order and times, "
            .. "for you and for every crew member. Burst 2 has its own call key under Controls > Keybindings (or type /topg call 2). "
            .. "Whoever has no second line-up runs burst 1 when burst 2 is called. Below you choose the big text and its color that your group gets for each of them." },
        CallText(1), CallColor(1), CallText(2), CallColor(2),
        -- The member's own switch: never part of a preset.
        { type = "checkbox", name = "The leader may set up my addon", default = def.crewAccept,
          tooltip = "The burst leader can set this addon up for you, so you do not have to. Crew plan: the leader sees the skills on your bars and sends you a ready-made setup "
              .. "(skills, order and timings). Group presets: the leader sends you ready-made settings of this addon (which lists and warnings show, sizes, colors and so on). "
              .. "Your own setups and your own settings are kept: the two buttons below bring them back.",
          getFunc = function() return sv.crewAccept end, setFunc = function(v) sv.crewAccept = v end },
        { type = "button", name = "Back to my setup", tooltip = "Stops using the leader's crew plan and returns to the setup you had before.", width = "half",
          disabled = function() return not DK.Setup().crewChar end, func = function() DK.LeaveCrewPlan() end },
        { type = "button", name = "Back to my settings", tooltip = "Your burst leader sent you settings for this addon (a group preset). This brings back the settings you had before. Also: /topg mine.",
          width = "half", disabled = function() return not DK.HasOwnSettings() end, func = function() DK.BackToMine() end },
        { type = "button", name = "Test as member", tooltip = "Closes the menu and shows what you see when the leader starts a burst.", width = "half",
          func = DK.FromMenu(function() DK.GroupTest() end) },
    }

    ---------------------------------------------------------------------
    -- Size and colors: first the colors for everything, then one block for each thing on the screen
    ---------------------------------------------------------------------
    local function Color(name, tip, group, width)
        return Share("color." .. group, { type = "colorpicker", name = name, tooltip = tip, default = DK.BaseColor(group), width = width,
                 getFunc = function() return DK.GetColor(group) end,
                 setFunc = function(r, g, b) DK.SetColor(group, r, g, b) end })
    end
    -- The color of one thing alone. Until one is chosen it follows the color for everything.
    local GROUP_NAME = { good = "Good", warn = "Attention", alarm = "Warning" }
    local function Tint(thing, group, name)
        local base = DK.BaseColor(group)
        return Share("tint." .. thing .. "." .. group, { type = "colorpicker", name = name, width = "half", default = base,
                 tooltip = "For this part alone. Until you choose a color here it has the color \"" .. GROUP_NAME[group] .. "\" from the top of this page.",
                 getFunc = function() return DK.GetTint(thing, group) end,
                 setFunc = function(r, g, b)
                     if not (r and g and b) then return end
                     -- The standard color is not stored: then it follows the color for everything again.
                     if math.abs(r - base.r) < 0.01 and math.abs(g - base.g) < 0.01 and math.abs(b - base.b) < 0.01 then DK.SetTint(thing, group)
                     else DK.SetTint(thing, group, r, g, b) end
                 end },
                 { unset = function() return not DK.HasTint(thing, group) end, reset = function() DK.SetTint(thing, group) end })
    end
    local sizeKeys = {}
    local function Size(key, lo, hi, step, name, tip)
        sizeKeys[#sizeKeys + 1] = key
        return Share(key, { type = "slider", name = name or "Size (%)", tooltip = tip or "100 is the normal size.", min = lo or 50, max = hi or 200, step = step or 5,
                 default = def[key], getFunc = function() return sv[key] end, setFunc = function(v) sv[key] = v DK.ApplySizes() end })
    end
    local function Part(title, text) return { type = "description", title = title, text = text } end
    local lookMenu = {
        { type = "description", text = "Every list, text and beam of the addon has its own size and its own colors here. "
            .. "To see a change, close the menu and press \"Test\" or \"Move windows\". Chat messages and this menu keep their colors. "
            .. "The aim beam and the stack ring are for the whole group: the burst leader sets them under Aim beam and Group burst." },
        Part("Colors for everything", "These three are used everywhere. A part that has a color of its own further down keeps that one."),
        Color("Good", "Ready, on time, immune, \"press now\" and the group burst call. Standard: green.", "good"),
        Color("Attention", "Not ready, late, in crowd control, BLOCK and \"get ready\". Standard: gold.", "warn"),
        Color("Warning", "A buff that is running out, and a press that was far too early or too late. Standard: red and orange.", "alarm"),

        Part("Buff warnings", "The big icon before a buff runs out."),
        Size("iconSize", 60, 260, 10, "Icon size", "In pixels. Standard: 130."),
        Tint("Warn", "alarm", "Frame of the icon"),

        Part("Flashing keys", "Your skill buttons when it is time to press. They have the size of the game's buttons."),
        Tint("Keys", "warn", "Get ready"), Tint("Keys", "good", "Press now"), Tint("Keys", "alarm", "Buff runs out"),

        Part("Timing text", "The small text that shows how early or late each press was."),
        Size("sizeBurst"),
        Tint("Burst", "good", "On time"), Tint("Burst", "warn", "A little off"), Tint("Burst", "alarm", "Far off"),

        Part("Group burst call", "The big text when the leader calls. A color the leader chose for the call comes first."),
        Size("sizePopup"),
        Tint("Popup", "good", "Text"),

        Part("Block warning", "The big BLOCK."),
        Size("sizeBlock"),
        Tint("Block", "warn", "Text"),

        Part("Negate warning", "IN NEGATE and OUT OF NEGATE."),
        Size("sizeNegate"),
        Tint("Negate", "warn", "In Negate"), Tint("Negate", "good", "Out of Negate"),

        Part("Enemy pull sets", "The list that shows when an enemy can pull again."),
        Size("sizeAgony"),
        Tint("Agony", "good", "Cannot pull yet"), Tint("Agony", "warn", "Can pull"),

        Part("Enemy stun list", "The list of the enemies your group has stunned."),
        Size("sizeStun"),
        Tint("Stun", "good", "Can be stunned"), Tint("Stun", "warn", "Immune"),

        Part("Group frames", "The slim rows with name, health, stamina and magicka."),
        Size("framesSize"),
        Color("Health", "The health bars. Standard: red.", "health", "half"), Tint("Frames", "warn", "Leader's name"),
        Color("Stamina", "The fine line for stamina. Standard: green.", "stamina", "half"),
        Color("Magicka", "The fine line for magicka. Standard: blue.", "magicka", "half"),

        Part("Group ultimates", "Everyone's ultimate and how full it is."),
        Size("sizeUlts"),
        Tint("Ults", "good", "Ready"), Tint("Ults", "warn", "Not ready"),

        Part("Combo bars", "A bar for every burst combo that is running."),
        Size("sizeBars"),
        Tint("Bars", "good", "Lands with the group"), Tint("Bars", "warn", "Lands late"),

        Part("Group potions", "The flasks that show when everyone's next potion is ready."),
        Size("sizePots"),
        Tint("Pots", "good", "Flask"),

        Part("Group crowd control", "Who is stunned or feared and who is immune."),
        Size("sizeCC"),
        Tint("CC", "warn", "In crowd control"), Tint("CC", "good", "Immune"),

        Part("Synergy cooldowns", "The synergies that are on cooldown."),
        Size("sizeSynergy"),
        Tint("Synergy", "warn", "Names and seconds"),

        Part("Skill bars", "The bars for skills that hit some seconds after the press. Other skills are white."),
        Size("sizeSkills"),
        Tint("Skills", "warn", "Incinerate"), Tint("Skills", "good", "Soul of Flame"),

        Part("Leader beam", "The beam and the arrow over the burst leader."),
        Size("beaconSize", 50, 300, 10, "Size (%)", "How wide the beam is and how big the arrow. 100 is the normal size."),
        Color("Color", "The beam and the arrow over the burst leader. Standard: blue.", "beam", "half"),

        Part("Area frames", "The frame on the ground around the area of your skills. It is as large as the area itself."),
        Tint("Area", "good", "Frame"),

        { type = "button", name = "Standard look", isDangerous = true,
          warning = "Every size and every color goes back to the standard, also the leader's colors for the stack ring and the call texts.",
          tooltip = "Sets every size and color of this page back to the standard. Each part then follows the colors for everything again. "
              .. "Also takes back the colors chosen for the stack ring and the call texts under Group burst.",
          func = function()
              for _, group in ipairs({ "good", "warn", "alarm", "beam", "health", "stamina", "magicka" }) do DK.SetColor(group) end
              sv.tints = nil
              DK.PaintTints()
              for _, key in ipairs(sizeKeys) do sv[key] = def[key] end
              sv.stackColorIn, sv.stackColorOut, sv.callColor1, sv.callColor2 = nil, nil, nil, nil
              DK.ApplySizes()
              DK.RefreshSettings()
          end },
    }

    local enemyMenu = {
        { type = "description", text = "What the enemies do to you: a big text when you have to block or stand in a Negate, a small list of the enemies "
            .. "whose pull set was seen, and one of the enemies your group has stunned. Drag the texts and the list with \"Move windows\", see them with \"Test\". "
            .. "Something does not show although it should? Type /topg check and the chat lists what the game reports." },
        Check("Warn me to block", "A big BLOCK when an enemy pulls you or someone next to you: Rush of Agony, Dark Convergence, a Dragonknight's chains, "
            .. "Silver Leash, Teleport Strike, Lotus Fan or Ambush. A charge (Stampede, Critical Charge, Critical Rush) shows when its hit lands. "
            .. "A member who is pulled by Rush of Agony or Dark Convergence tells the group, so everyone is warned. "
            .. "No warning although there should be one? Type /topg check and the chat lists what the game reports.", "agonyWarn"),
        Check("Warn me when I stand in a Negate", "A big IN NEGATE for as long as you stand in a Negate Magic field (or one of its morphs), "
            .. "and OUT OF NEGATE when you have left it.", "negateWarn"),
        Check("Show when the enemies' pull sets are ready", "A small list of the enemies whose Rush of Agony or Dark Convergence was seen. "
            .. "Rush of Agony works once every 8 seconds, Dark Convergence (DC) once every 25: "
            .. "green with a bar means this enemy cannot pull yet, gold means the pull can come again. The line on top shows the next possible pull.", "agonyShow"),
        Check("Kill target: Sorcerers who streak us", "An enemy Sorcerer who goes through you or someone next to you with Streak (or Bolt Escape) becomes the kill target: "
            .. "the name is shown, the group is told, and the first time a crosshair touches that Sorcerer they get the game's first target marker over their head. "
            .. "The game only lets an addon mark the player under your crosshair. Forgotten after 45 seconds without another streak.", "killMark"),
        Check("Show which enemies can be stunned", "A list of the enemies your group has stunned, feared or knocked down, each with the time until they can be stunned again "
            .. "(they are immune for 7 seconds after it ends or they break free), and on top how many of them can be stunned right now. "
            .. "It is an estimate: the game shows no addon an enemy's immunity or where enemies stand, so only your own group's crowd control counts. "
            .. "An enemy who is not on the list may still be immune, by a potion or by another group. Only in Cyrodiil, battlegrounds and duels.", "stunShow"),
        Check("Mark enemies who wear a pull set", "Puts one of the game's target markers over the head of an enemy whose Rush of Agony or Dark Convergence was seen. "
            .. "The game only lets an addon mark the player under your crosshair, so the marker appears the first time you aim at that enemy after the pull. "
            .. "A marker the enemy already has is left alone.", "agonyMark"),
    }

    -- One switch for each skill on my bars that has an area. The bars change, so the rows are filled
    -- in when the menu is shown: row 1 is the first such skill, and so on.
    -- The beam where the burst leader looks
    local function Place(key, what)
        return Share(key, { type = "dropdown", name = "Where it stands: " .. what, choices = { "Where I look", "On me", "In the middle of my skill's area" }, choicesValues = { "look", "me", "area" },
                 tooltip = "\"Where I look\": on the ground where your crosshair points. \"On me\": on you, and it moves with you - a mark to stack on. "
                     .. "\"In the middle of my skill's area\": exactly in the middle of the area of your skill - of the skill that put the beam up, "
                     .. "or of the last skill with an area you used, for as long as that one lasts. For a circle around you that is where you stood, "
                     .. "for a rectangle in front of you its middle, and for a skill you aim with the crosshair the place where it was put (an estimate on a slope). "
                     .. "If there is no such skill, the beam stands where you look.",
                 default = def[key], getFunc = function() return sv[key] end, setFunc = function(v) sv[key] = v end })
    end
    local aimMenu = {
        { type = "description", text = "As burst leader: a tall beam stands on the ground where you look, or on you, and everyone in your group sees it there. "
            .. "It shows where the burst goes. Below you choose what it looks like for everyone and what makes it appear: a burst you call, one of your sets, "
            .. "skills you pick, and a key. The place where you look is where your crosshair meets the ground, taking the ground to be as high as your feet: "
            .. "exact on flat ground, an estimate on a slope. \"Test\" shows the beam for a moment, only for you." },
        Check("Show me the leader's aim beam", "The beam your burst leader puts up. Switch it off if you do not want to see it.", "aimSee"),

        { type = "description", title = "What it looks like", text = "These apply to everyone who sees your beam." },
        Slider("Width (m)", "How wide the beam is, for everyone.", "aimWidth", 0.5, 5, 0.25),
        Slider("Height (m)", "How tall the beam is, for everyone.", "aimHeight", 10, 100, 5),
        Share("aimColor", { type = "colorpicker", name = "Color of the beam", tooltip = "The color of the beam, for everyone. Standard: red.", default = { r = 1, g = 0.1, b = 0.1, a = 1 },
          getFunc = function() return sv.aimColor[1], sv.aimColor[2], sv.aimColor[3] end,
          setFunc = function(r, g, b) if r and g and b then sv.aimColor = { r, g, b } end end }),
        Check("Seen through hills and walls", "On: the beam is always visible and starts at the floor, as high as the addon takes the floor to be "
            .. "(the height of whoever stands nearest; the game does not tell an addon how high the ground is), so on uneven ground it can start a little above or below it. "
            .. "Off: the ground and walls hide the beam like any object in the world. It then stands exactly on the floor everywhere, but a hill or a wall in front of it hides it.", "aimThrough"),
        Slider("Opacity (%)", "How solid the beam is. Lower values let the world shine through it.", "aimAlpha", 20, 100, 5),
        Check("The beam pulses", "On: it pulses, so that it is found at once. Off: it stands still.", "aimPulse"),
        Check("Bright middle", "A white line in the middle of the beam.", "aimCore"),
        Check("Ring on the ground around the beam", "The ring at the foot of the beam, in the beam's color. Switch it off to show the beam alone, for you and for everyone in your group. "
            .. "Members who still have version 2.23.0 always see the ring.", "aimRing"),
        Slider("Radius of the ring (m)", "How wide the target is. A member who stands inside the ring sees the beam and the ring in green: they are in the target. "
            .. "The ring lies at the height of whoever stands nearest to the place (the game does not tell an addon how high the ground is); "
            .. "where nobody stands it lies at the height you stood at.", "aimRadius", 1, 20, 0.5),
        Slider("Farthest distance (m)", "The beam never stands farther from you than this, also when you look at the horizon.", "aimRange", 5, 60, 1),

        { type = "description", title = "When I call a burst", text = "Each of your two bursts has its own switch." },
        Check("When I call burst 1", "A burst you call with the first call key puts the beam up, for the whole group.", "aimOn"),
        Check("When I call burst 2", "A burst you call with the second call key puts the beam up, for the whole group.", "aimOn2"),
        Slider("Appears before the hit (s), 0 = with the call", "0: the beam is there from the call on. Otherwise it only appears this many seconds before the burst lands.", "aimBefore", 0, 10, 0.5),
        Slider("Stays after the hit (s)", "How long the beam stays after the burst has landed.", "aimAfter", 0, 10, 0.5),
        Check("The beam follows where I look", "On: while the beam of a burst or of the key is shown it moves with your crosshair, and your group sees it move. "
            .. "Off: it stays where you looked when it appeared.", "aimFollow"),
        Place("aimPlaceBurst", "bursts"),

        { type = "description", title = "When one of my sets triggers", text = "If you wear the set: every time it triggers, the beam appears and stays at that place, "
            .. "so your group sees where the pull happens. The addon cannot know the exact place of the pull, only where you look or stand." },
        Check("When my Dark Convergence triggers", "Dark Convergence can trigger every 25 seconds.", "aimDC"),
        Check("When my Rush of Agony triggers", "Rush of Agony can trigger every 8 seconds, so the beam is there often. Off at first.", "aimAgony"),
        Slider("Stays after a set triggers (s)", "How long the beam stays when one of these sets has triggered.", "aimDCSecs", 1, 10, 0.5),
        Place("aimPlaceSet", "sets"),

        (function(d) presetText[d] = "Which skills put the beam up is chosen by every player for their own bars. A preset holds how long the beam then stays and where it stands." return d end)(
        { type = "description", title = "When I use a skill", text = "Below are the skills on your two bars (the list follows your bars). Switch on the ones that should put the beam up, "
            .. "for example your ultimate or the skill you open a fight with. It appears in the moment you use the skill and stays at that place." }),
        Slider("Stays after a skill (s), 0 = as long as it lasts", "0: as long as the skill lasts by its text (30 seconds at most; a skill without a duration gets 3 seconds). "
            .. "Otherwise this many seconds.", "aimSkillSecs", 0, 30, 0.5),
        Place("aimPlaceSkill", "skills"),
    }
    for i = 1, 12 do
        local function Skill() return DK.AimSkills()[i] end
        aimMenu[#aimMenu + 1] = Named(ownNames, { type = "checkbox", default = false, reference = "DKPerfectAimRow" .. i,
            name = function() local s = Skill() return s and s.label or "-" end,
            tooltip = "Using this skill puts the beam up, for everyone in your group.",
            disabled = function() return Skill() == nil end,
            getFunc = function() local s = Skill() return s ~= nil and sv.aimSkills[s.name] == true end,
            setFunc = function(v) local s = Skill() if s then sv.aimSkills[s.name] = v and true or nil end end })
    end
    aimMenu[#aimMenu + 1] = { type = "description", title = "With the key", text = "The key \"Aim beam\" under Controls > Keybindings (or /topg aim) switches the beam at any time: "
        .. "a tap switches it on or off, and if you hold the key the beam follows your view and is put down where you look when you let go. It stays for half a minute at most." }
    aimMenu[#aimMenu + 1] = Place("aimPlaceKey", "the key")

    local areaMenu = {
        { type = "description", text = "A green frame on the ground around the area of your own skills. Below are the skills on your two bars that have an area (the list follows your bars; a skill you switched on stays in it when you take it off the bars): "
            .. "switch on the ones you want a frame for. It appears when you use the skill and stays for as long as the skill lasts, or for a fixed time you set here. "
            .. "A rectangle is drawn in front of you and a circle around you, exactly as large as the game says. "
            .. "For a skill you aim with the crosshair the game does not tell where it was put: its circle is drawn where your crosshair meets the ground, "
            .. "which is only exact on flat ground. \"Test\" shows a sample rectangle and a circle around you." },
        Check("Frame stays as long as the skill lasts", "The frame goes when the skill ends. The addon reads that from your own running effect of the skill, "
            .. "so it also fits when the effect lasts longer than the skill's text says or ends early; without such an effect it takes the time from the skill's text. "
            .. "A skill without a duration gets its frame for 2 seconds. Using a skill again moves its frame. Switch this off to set a fixed time instead.", "areaSkillTime"),
        (function()
            local s = Slider("Fixed time (seconds)", "How long a frame stays when it does not go by the skill's time.", "areaFixed", 1, 60, 1)
            s.disabled = function() return sv.areaSkillTime end
            return s
        end)(),
        Check("Frame for every skill with an area", "Every skill with an area that you use gets a frame, also one you put on your bars later. "
            .. "The single switches below are then not needed. Only your own skills can get a frame: the game does not tell an addon where the areas of other players are.", "areaAll"),
    }
    for i = 1, 12 do
        local function Skill() return DK.AreaSkills()[i] end
        areaMenu[#areaMenu + 1] = Named(ownNames, { type = "checkbox", default = false, reference = "DKPerfectAreaRow" .. i,
            name = function() local s = Skill() return s and s.label or "-" end,
            tooltip = "The color of the frame is under Size and colors.",
            disabled = function() return Skill() == nil or (sv.areaAll and Skill().area ~= nil) end,
            getFunc = function() local s = Skill() return s ~= nil and (sv.area[s.name] == true or (sv.areaAll and s.area ~= nil)) end,
            setFunc = function(v) local s = Skill() if s then sv.area[s.name] = v and true or nil end end })
    end

    local featureMenu = {
        { type = "description", text = "Your own play\n"
            .. "- Buff warnings: a big icon with the key to press before a buff runs out\n"
            .. "- Burst combo: your skill keys flash when it is time to press\n"
            .. "- Combo planner: skills, press order and timings in one window (/topg plan)\n"
            .. "- Area frames: a green frame on the ground around the area of the skills you choose" },
        { type = "description", text = "Your group\n"
            .. "- Group burst: the leader calls it, and everyone's damage lands in the same moment\n"
            .. "- Two bursts: a second line-up with its own call key, and the leader chooses text and color of each call\n"
            .. "- Leader beam: a tall beam and an arrow over the burst leader\n"
            .. "- Stack ring: a ring around the burst leader that shows how close everyone has to stay\n"
            .. "- Aim beam: a tall beam where the burst leader looks, to show where the burst goes\n"
            .. "- Crew plans: the leader plans bars and timings for every member (/topg bars sets up yours)\n"
            .. "- Group presets: the leader sets up this addon for every member and sends it (/topg presets)\n"
            .. "- Group frames: a slim row for each member with name, health, stamina and magicka\n"
            .. "- Ultimates: everyone's ultimate and how full it is\n"
            .. "- Combo bars: a bar for every burst combo that is running\n"
            .. "- Crowd control: who is stunned or feared and who is immune, with bars that run down\n"
            .. "- Potions: for every member a flask that shows when their next potion is ready\n"
            .. "- Synergies: which synergies are on cooldown, for you and every member\n"
            .. "- Skill bars: when everyone's Incinerate, Soul of Flame and other delayed skills hit\n"
            .. "- Group builds: everyone's SuperStar build (/topg builds)" },
        { type = "description", text = "The enemies\n"
            .. "- Block warning: a big BLOCK when an enemy pulls or charges\n"
            .. "- Negate warning: IN NEGATE while you stand in one, OUT OF NEGATE when you have left it\n"
            .. "- Pull sets: when each enemy's Rush of Agony (8 s) or Dark Convergence (25 s) can pull again\n"
            .. "- Markers: a target marker over enemies who wear a pull set\n"
            .. "- Kill target: an enemy Sorcerer who streaks through you is named, told to the group and marked\n"
            .. "- Stun list: which enemies your group has stunned, and when they can be stunned again" },
        { type = "description", text = "Look and checks\n"
            .. "- Size and colors: every list, text and beam has its own size and its own colors\n"
            .. "- Move windows (/topg move), Test (/topg test), Check (/topg check), Status (/topg status)\n"
            .. "- Solo: the lists also while you are alone, with your own row (/topg solo)\n"
            .. "- Updates: a notice when a group member has a newer version, and the download page (/topg update)" },
    }

    local teamMenu = {
        { type = "description", text = "Small lists for the whole group: everyone's ultimate, a bar for every burst combo that is running, "
            .. "everyone's potions and everyone's crowd control. The first two show the members who have this addon in version 2.5.0 or newer. "
            .. "Drag them with \"Move windows\". Their sizes and colors are under Size and colors." },
        Check("Show the lists while alone too", "The lists below normally only show in a group. With this they also show while you are alone, with your own row: "
            .. "group frames, ultimate, potion, crowd control and your combo bar. Also: /topg solo, or the key under Controls > Keybindings > " .. DK.addon .. ".", "soloShow"),
        Share("framesShow", { type = "checkbox", name = "Show the slim group frames", tooltip = "One row for each member: the name and the health, and under it two fine lines for stamina (green) and magicka (blue). "
            .. "The health bar is red and flashes below 30%; the burst leader's name is gold; a member too far away to help is faded. "
            .. "Stamina and magicka of a member are told by their own addon, so they need version 2.15.0 or newer (or the library LibGroupResources); "
            .. "a member with neither has no lines.", default = def.framesShow,
          getFunc = function() return sv.framesShow end, setFunc = function(v) sv.framesShow = v DK.ApplyGameFrames() end }),
        Share("gameFramesOff", { type = "checkbox", name = "Hide the game's group frames", tooltip = "The slim frames take the place of the group frames of the game itself. "
            .. "Switch this off to get the game's own frames back as well. With the slim frames switched off, this addon does not touch the game's frames at all, "
            .. "so the group frames of another addon work as usual (after switching them off, type /reloadui once).", default = def.gameFramesOff,
          getFunc = function() return sv.gameFramesOff end, setFunc = function(v) sv.gameFramesOff = v DK.ApplyGameFrames() end }),
        Check("Show everyone's ultimate", "Each member's ultimate and how full it is. Green means ready.", "ultShow"),
        Check("Show a bar for every combo", "A bar appears when a member starts their burst combo and runs out at the moment their damage lands. "
            .. "The white line is the group's moment. Green lands with the group; gold with +0.4 lands 0.4 s after it, so that player can still adjust.", "barsShow"),
        Check("Show everyone's potions", "One row for each member: a green flask, the name and the seconds until their next potion. "
            .. "Right after a potion the flask is empty and fills up again; full with \"ready\" means the next potion can be drunk. "
            .. "Each member's own addon tells when they drink, so they need version 2.13.0 or newer; "
            .. "a grey empty flask means that member's addon does not tell.", "potList"),
        Check("Show everyone's crowd control", "Who is stunned, feared or otherwise out of control, and who is immune, each with a bar that runs down. "
            .. "Gold: in crowd control. Green: immune (after breaking free, or by an immovable potion). White: not immune. Grey: dead or too far away. "
            .. "A member is only shown reliably if they have this addon in version 2.10.0 or newer themselves, with sharing switched on. "
            .. "Nothing shown although it should be? Type /topg check and the chat lists what is seen and told.", "ccList"),
        Check("Show synergy cooldowns", "A player can take the same synergy only once every 20 seconds. One row for you and for each member whose addon tells: "
            .. "the icons of the synergies that are on cooldown, each with the seconds left. A synergy that is ready again is not shown. "
            .. "The icon is the one of the skill that gives the synergy (the talons, the orb ...). "
            .. "Members need version 2.20.0 or newer to be listed.", "synShow"),
        Check("Show skill bars (Incinerate, Soul of Flame ...)", "A bar for every skill that hits some seconds after it is pressed, for you and for each member whose addon tells "
            .. "(version 2.33.0 or newer). The bar appears when the skill is pressed and runs out at the moment it hits. "
            .. "It does not depend on a burst call or a running combo: it is there whenever somebody uses such a skill, so you can place your own skills in between. "
            .. "A full bar is 6 seconds, as in the combo bars: bars of the same length hit together.", "skillBars"),
        Check("Skill bars: Incinerate", "Bars for Incinerate, also for a player who does not have it in their burst combo.", "skillInc"),
        Check("Skill bars: Soul of Flame", "Bars for Soul of Flame, also for a player who does not have it in their burst combo.", "skillSof"),
        Check("Skill bars: other skills with a delay", "Bars for every other skill of a player's burst combo that hits 2 seconds or more after it is pressed. "
            .. "The time is the one that player's addon has measured for it.", "skillOther"),
        Check("Share my ultimate, combo and crowd control", "Also your delayed skills, your potion and synergy cooldowns, your stamina and your magicka. Without this the others do not see you in their lists, and you do not tell them about a pull.", "teamShare"),
        Share("ultBar", { type = "dropdown", name = "My ultimate in the list", choices = { "Automatic", "Front bar", "Back bar" },
          tooltip = "Automatic: the ultimate of your setup, otherwise the one on your front bar.",
          choicesValues = { "auto", "front", "back" }, default = def.ultBar,
          getFunc = function() return sv.ultBar end, setFunc = function(v) sv.ultBar = v end }),
        { type = "description", text = "Group builds: see what everyone wears and has slotted, in SuperStar's own window. Everyone needs the addon SuperStar for it. "
            .. "Loading takes about 15 seconds and only works outside combat. There is a key for it under Controls > Keybindings > " .. DK.addon .. "." },
        { type = "button", name = "Show group builds", tooltip = "Closes the menu and opens the list of your group. Click a name to see that build in SuperStar. Also: /topg builds",
          width = "half", func = DK.FromMenu(function() DK.ShowBuilds() end) },
        Check("Share my build (SuperStar)", "Lets the members of your group load your build: gear, skills, champion points and stats.", "buildShare"),
    }

    ---------------------------------------------------------------------
    -- Panel
    ---------------------------------------------------------------------
    ---------------------------------------------------------------------
    -- Group presets: a second panel. Its lower half is the settings of this panel once more,
    -- but they read and change the preset that is open instead of my own settings.
    ---------------------------------------------------------------------
    local presetDrops = {}
    local function Mirror(e)
        local c, key = e.ctl, e.key
        local m = { type = c.type, name = c.name, tooltip = c.tooltip, default = c.default, min = c.min, max = c.max, step = c.step,
                    choices = c.choices, choicesValues = c.choicesValues, isMultiline = c.isMultiline, maxChars = c.maxChars }
        if c.type == "colorpicker" then
            m.getFunc = function() local v = DK.PresetValue(key) return v[1], v[2], v[3] end
            m.setFunc = function(r, g, b) if r and g and b then DK.SetPresetValue(key, { r, g, b }) end end
        else
            m.getFunc = function() return DK.PresetValue(key) end
            m.setFunc = function(v) DK.SetPresetValue(key, v) end
        end
        return m
    end
    local presetSections = {}
    for _, s in ipairs({ { "Buff warnings", buffMenu }, { "Burst combo", burstMenu }, { "Group burst", groupMenu }, { "Group overview", teamMenu },
                         { "Enemy warnings", enemyMenu }, { "Aim beam", aimMenu }, { "Area frames", areaMenu }, { "Size and colors", lookMenu } }) do
        local controls = {}
        local function Walk(list)
            for _, c in ipairs(list) do
                if c.type == "submenu" then Walk(c.controls)
                elseif shareKey[c] then
                    local e = DK.ShareControl(shareKey[c], c, s[1], shareFollows[c])
                    if e then controls[#controls + 1] = Mirror(e) end
                elseif c.type == "description" and c.title then
                    controls[#controls + 1] = { type = "description", title = c.title, text = presetText[c] or c.text }
                end
            end
        end
        Walk(s[2])
        presetSections[#presetSections + 1] = { type = "submenu", name = s[1], controls = controls }
    end

    -- The presets as choices of a dropdown, after some fixed choices.
    local function PresetChoices(first)
        return function()
            local names, values = {}, {}
            for _, f in ipairs(first) do names[#names + 1], values[#values + 1] = f[1], f[2] end
            for i, p in ipairs(sv.presets) do names[#names + 1], values[#values + 1] = i .. ". " .. p.name, p.id end
            return names, values
        end
    end
    local function NoPreset() return DK.Preset() == nil end
    local presetMenu = {
        { type = "description", text = "As burst leader you set this addon up for the members of your group here, so that nobody has to do it themselves. "
            .. "A preset is a full set of this addon's settings, for example one for damage dealers and one for healers. "
            .. "Make presets, choose who gets which one, and send them. Each member's addon takes the settings over at once. "
            .. "Their own settings are kept and come back with \"Back to my settings\" (or /topg mine). "
            .. "Members need version 2.31.0 or newer and the switch \"The leader may set up my addon\", which is on at first. "
            .. "Skills, bars and timings are not part of a preset: those are the crew plans in the combo planner." },
        { type = "description", text = function() return DK.PresetStatus() end },

        { type = "header", name = "Presets" },
        Dynamic(presetDrops, { type = "dropdown", name = "Preset", reference = "DKPerfectPresetChoice", scrollable = 12,
            tooltip = "The preset you are working on. Its settings are at the bottom of this page.",
            getFunc = DK.PickedPreset, setFunc = function(v) DK.PickPreset(v) end },
            function()
                if #sv.presets == 0 then return { "No preset yet" }, { 0 } end
                return PresetChoices({})()
            end),
        { type = "editbox", name = "Name", reference = "DKPerfectPresetName", isMultiline = false, maxChars = 20,
          tooltip = "Up to 20 letters. The member sees this name when the settings arrive.",
          getFunc = function() local p = DK.Preset() return p and p.name or "" end, setFunc = function(v) DK.RenamePreset(v) end },
        { type = "button", name = "New preset", tooltip = "A new preset with every setting at its standard.", width = "half", func = function() DK.NewPreset() end },
        { type = "button", name = "New from my settings", tooltip = "A new preset that holds the settings your own addon has right now.", width = "half",
          func = function() DK.NewPresetFromMine() end },
        { type = "button", name = "Copy this preset", tooltip = "A second preset with the same settings, to change a few of them.", width = "half",
          disabled = NoPreset, func = function() DK.CopyPreset() end },
        { type = "button", name = "Delete this preset", width = "half", isDangerous = true, warning = "This cannot be undone.",
          disabled = NoPreset, func = function() DK.DeletePreset() end },
        { type = "button", name = "Use it myself", tooltip = "Your own addon takes over the settings of this preset, to see what your members get. "
            .. "Your own settings are kept: \"Back to my settings\" brings them back.", width = "half", disabled = NoPreset, func = function() DK.UsePresetMyself() end },
        { type = "button", name = "Back to my settings", tooltip = "Brings back the settings your addon had before it took over a preset. Also: /topg mine.", width = "half",
          disabled = function() return not DK.HasOwnSettings() end, func = function() DK.BackToMine() end },

        { type = "header", name = "Who gets which preset" },
        Dynamic(presetDrops, { type = "dropdown", name = "Everyone in my group", reference = "DKPerfectPresetAll", scrollable = 12,
            tooltip = "The preset for every member who has no choice of their own below.",
            getFunc = DK.PresetForAll, setFunc = function(v) DK.SetPresetForAll(v) end }, PresetChoices({ { "No preset", 0 } })),
    }
    for i = 1, 12 do
        local function Who() return DK.PresetPeople()[i] end
        presetMenu[#presetMenu + 1] = Named(presetNames, Dynamic(presetDrops, { type = "dropdown", reference = "DKPerfectPresetFor" .. i, scrollable = 12,
            name = function() local w = Who() return w and w.name .. (w.here and "" or " (not in my group)") or "-" end,
            tooltip = "The preset this player gets. The choice is remembered by the player's @name, also for the next time you play together.",
            disabled = function() return Who() == nil end,
            getFunc = function() local w = Who() return w and DK.PresetChoice(w.name) or 0 end,
            setFunc = function(v) local w = Who() if w then DK.SetPresetChoice(w.name, v) end end },
            PresetChoices({ { "Like everyone in my group", 0 }, { "No preset", -1 } })))
    end
    for _, c in ipairs({
        { type = "editbox", name = "Add a player by @name", reference = "DKPerfectPresetAdd", isMultiline = false, maxChars = 40,
          tooltip = "For a player who is not in your group yet: type the @name and press Enter. The player appears in the list above with the preset that is open on top; "
              .. "change it there. \"Like everyone in my group\" takes a player who is not in your group off the list again.",
          getFunc = function() return "" end,
          setFunc = function(v)
              v = tostring(v or ""):gsub("%s", "")
              if v == "" or v == "@" then return end
              if v:sub(1, 1) ~= "@" then v = "@" .. v end
              DK.SetPresetChoice(v, DK.Preset() and DK.Preset().id or -1)
          end },
        Check("Send to members when they join", "A member who joins your group (or comes back online) gets their preset a few seconds later, without a click. "
            .. "Off: only the button below sends.", "presetAuto"),
        { type = "button", name = "Send to my group", tooltip = "Sends every member their preset now. Only the burst leader can do this, and only outside combat. "
            .. "The list on top of this page shows who has taken it over.", func = function() DK.SendPresets() end },
        { type = "header", name = "The settings of the preset" },
        { type = "description", text = function()
              local p = DK.Preset()
              return p and "These are the settings of the preset |cFFFFFF" .. p.name .. "|r, in the same order as in the addon's own menu. They do not change your own addon. "
                  .. "Settings that only matter for a burst leader (call texts, aim beam, stack ring) are part of a preset too, for the case that the member leads."
                  or "There is no preset yet. Press \"New preset\", or just change a setting below: that makes the first one."
          end },
    }) do presetMenu[#presetMenu + 1] = c end
    for _, s in ipairs(presetSections) do presetMenu[#presetMenu + 1] = s end

    -- For data that arrives while a menu is open.
    local function Refresher(panel, drops, edits, names)
        local st = { opened = false, waiting = false }
        local function Busy()
            for _, e in ipairs(drops) do
                local c = _G[e.option.reference]
                if c and c.dropdown and c.dropdown.IsDropdownVisible and c.dropdown:IsDropdownVisible() then return true end
            end
            for _, ref in ipairs(edits) do
                local c = _G[ref]
                if c ~= nil and c.editbox ~= nil and c.editbox.HasFocus ~= nil and c.editbox:HasFocus() then return true end
            end
            return false
        end
        local function Refresh(force)
            local p = panel()
            if not force and (not st.opened or not p or p:IsHidden()) then return end
            if not force and Busy() then
                if not st.waiting then
                    st.waiting = true
                    zo_callLater(function() st.waiting = false Refresh() end, 500)
                end
                return
            end
            Rebuild(drops)
            Rename(names)
            CALLBACK_MANAGER:FireCallbacks("LAM-RefreshPanel", p)
        end
        return Refresh, st
    end
    local own, presets
    DK.RefreshSettings, own = Refresher(function() return DK.panel end, ownDrops, { "DKPerfectSetupName" }, ownNames)
    DK.RefreshPresets, presets = Refresher(function() return DK.presetPanel end, presetDrops, { "DKPerfectPresetName", "DKPerfectPresetAdd" }, presetNames)

    DK.presetPanel = LAM:RegisterAddonPanel("DKPerfectPresets", { type = "panel", name = Fade("topG group presets"), author = "@RDH",
        version = DK.version, registerForRefresh = true, website = DK.url })
    LAM:RegisterOptionControls("DKPerfectPresets", PaintMenu(presetMenu))

    DK.panel = LAM:RegisterAddonPanel("DKPerfectPanel", { type = "panel", name = Fade(DK.addon), author = "@RDH",
        version = DK.version, registerForRefresh = true, website = DK.url })
    LAM:RegisterOptionControls("DKPerfectPanel", PaintMenu({
        { type = "description", text = DK.Summary },
        { type = "button", name = "Test", tooltip = "Closes the menu and shows every buff warning, a practice burst and the group lists.", width = "half", func = DK.FromMenu(DK.Test) },
        { type = "button", name = "Move windows", tooltip = "Closes the menu so you can drag the warning icons, the timing text, the popup and the group lists to where you want them.",
          width = "half", func = DK.FromMenu(function() DK.SetMoving(true) end) },
        { type = "description", text = PLANNER .. " As burst leader you plan your crew there too, for players in your group or not." },
        PlannerButton(),
        { type = "button", name = "Group presets", tooltip = "As burst leader: set up this addon for every member of your group, so that they do not have to. "
            .. "Make presets of all settings, give each member one and send it. Also: /topg presets.", func = function() DK.ShowPresets() end },
        { type = "submenu", name = "Preview", controls = {
            { type = "description", text = "What the addon shows in a fight, played in a loop: first a buff warning, then a group burst from the leader's call to the hit. "
                .. "It uses the skills of your setup. To see it on your real screen, press \"Test\"." },
            { type = "custom", reference = "DKPerfectPreview", createFunc = DK.BuildPreview, refreshFunc = DK.RefreshPreview,
              minHeight = 314, maxHeight = 314 },
        } },
        { type = "submenu", name = "All features", controls = featureMenu },
        { type = "submenu", name = "Setups", controls = setupMenu },
        { type = "submenu", name = "Buff warnings", controls = buffMenu },
        { type = "submenu", name = "Burst combo", controls = burstMenu },
        { type = "submenu", name = "Group burst", controls = groupMenu },
        { type = "submenu", name = "Group overview", controls = teamMenu },
        { type = "submenu", name = "Enemy warnings", controls = enemyMenu },
        { type = "submenu", name = "Aim beam", controls = aimMenu },
        { type = "submenu", name = "Area frames", controls = areaMenu },
        { type = "submenu", name = "Size and colors", controls = lookMenu },
        { type = "description", text = DK.UpdateText },
        { type = "button", name = "Open download page", tooltip = "Opens the newest version on GitHub in your browser (the game asks first). "
            .. "Also: /topg update. On that page is also update-addon.bat, which installs the newest version for you while the game is closed.",
          func = function() DK.OpenUpdate() end },
        { type = "description", text = DK.Libraries },
    }))
    local function Which(panel) return panel and panel.GetName and panel:GetName() end
    -- The lists of skills are from the moment the addon loaded: bring them up to date before they are shown.
    CALLBACK_MANAGER:RegisterCallback("LAM-BeforePanelControlsCreated", function(panel)
        local name = Which(panel)
        if name == "DKPerfectPanel" then DK.Rescan() RefreshOwn()
        elseif name == "DKPerfectPresets" then Rebuild(presetDrops) end
    end)
    CALLBACK_MANAGER:RegisterCallback("LAM-PanelOpened", function(panel)
        local name = Which(panel)
        if name == "DKPerfectPanel" then own.opened = true DK.Rescan() DK.RefreshSettings(true)
        elseif name == "DKPerfectPresets" then presets.opened = true DK.RefreshPresets(true) end
    end)
end

-- /topg presets and the button in the menu: the panel where the burst leader sets the addon up for the group.
function DK.ShowPresets()
    if DK.presetPanel and LibAddonMenu2 and LibAddonMenu2.OpenToPanel then LibAddonMenu2:OpenToPanel(DK.presetPanel)
    else DK.Msg("|cFF9900The group presets need the addon LibAddonMenu-2.0.|r Install it, then type /topg presets.") end
end
