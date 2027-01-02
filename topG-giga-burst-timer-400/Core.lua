-- topG-giga-burst-timer-400: buff uptime warnings + burst combo timing, for any skills.
-- All times are in milliseconds (GetGameTimeMilliseconds).
--
-- Timing model: a combo has one IMPACT moment. Every "auto" step is pressed at
-- impact - (its own cast-to-hit delay), so different skills land together.
-- In a group the leader shares the impact moment and everyone counts back from it.

-- `name` is internal (control and event names); `addon` must match the folder and manifest.
-- build is the AddOnVersion of the manifest: the number the group compares to tell who has a newer version.
DKPerfect = { name = "DKPerfect", addon = "topG-giga-burst-timer-400", version = "2.33.0", build = 2330,
    url = "https://github.com/reneboehmer1909/topG-giga-burst-timer-400/releases/latest" }
local DK = DKPerfect
local EM, WM = EVENT_MANAGER, WINDOW_MANAGER
local floor, max, min, abs = math.floor, math.max, math.min, math.abs

-- The colours of everything on screen, in three groups that the player can change in the settings.
-- The tables always stay the same ones, so every file can keep its own reference to them.
DK.color = {
    good = { 0.2, 1, 0.2 }, now = { 0.1, 1, 0.1 }, pop = { 0.2, 1, 0.35 },  -- ready, on time, immune, press now, the burst call
    warn = { 1, 0.784, 0.196 }, ready = { 1, 0.867, 0 },                   -- not ready, late, in crowd control, BLOCK, get ready
    alarm = { 1, 0.1, 0.05 }, late = { 1, 0.6, 0 },                        -- a buff is running out, far too early or late
    beam = { 0, 0.5, 1 },           -- the beam and the arrow over the leader
    health = { 0.9, 0.1, 0.1 },     -- the health bars of the group frames
    stamina = { 0.45, 0.85, 0.25 }, magicka = { 0.3, 0.6, 1 },     -- and their two fine lines: the colours the game uses
}
local COLOR_GROUPS = { good = { "good", "now", "pop" }, warn = { "warn", "ready" }, alarm = { "alarm", "late" }, beam = { "beam" },
    health = { "health" }, stamina = { "stamina" }, magicka = { "magicka" } }
local COLOR_BASE, GROUP_OF = {}, {}
for key, c in pairs(DK.color) do COLOR_BASE[key] = { c[1], c[2], c[3] } end
for group, keys in pairs(COLOR_GROUPS) do for _, key in ipairs(keys) do GROUP_OF[key] = group end end

-- Every thing on screen (a list, a big text, the flashing keys) has its own copy of the colours it
-- uses. A copy follows the colour for everything (above) until the player chooses one for that thing
-- alone: sv.tints[thing][group]. The copies stay the same tables, like DK.color.
local tints = {}
local function OwnTint(thing, group)
    local s = DK.sv and DK.sv.tints and DK.sv.tints[thing]
    local c = s and s[group]
    if type(c) == "table" and type(c[1]) == "number" and type(c[2]) == "number" and type(c[3]) == "number" then return c end
end
-- thing: "Ults", "Popup" ... (the name of its window); key: a key of DK.color.
function DK.Tint(thing, key)
    local t = tints[thing]
    if not t then t = {} tints[thing] = t end
    local c = t[key]
    if not c then
        local from = OwnTint(thing, GROUP_OF[key]) or DK.color[key]
        c = { from[1], from[2], from[3] }
        t[key] = c
    end
    return c
end
-- Brings the copies of one group (or of all) up to date.
local function PaintTints(group)
    for thing, t in pairs(tints) do
        for key, c in pairs(t) do
            if group == nil or GROUP_OF[key] == group then
                local from = OwnTint(thing, GROUP_OF[key]) or DK.color[key]
                c[1], c[2], c[3] = from[1], from[2], from[3]
            end
        end
    end
end
DK.PaintTints = PaintTints
function DK.HasTint(thing, group) return OwnTint(thing, group) ~= nil end
function DK.GetTint(thing, group)
    local c = OwnTint(thing, group) or DK.color[group]
    return c[1], c[2], c[3]
end
-- Without r this thing follows the colour for everything again.
function DK.SetTint(thing, group, r, g, b)
    local sv = DK.sv
    local s = sv.tints and sv.tints[thing]
    if r then
        sv.tints = sv.tints or {}
        if not s then s = {} sv.tints[thing] = s end
        s[group] = { r, g, b }
    elseif s then
        s[group] = nil
        if next(s) == nil then sv.tints[thing] = nil end
        if next(sv.tints) == nil then sv.tints = nil end
    end
    PaintTints(group)
end

-- 2140 -> "2.14.0"
function DK.VersionText(build) return string.format("%d.%d.%d", floor(build / 1000), floor(build % 1000 / 10), build % 10) end

-- An addon cannot reach the internet or write files, so it cannot update itself. It can open the
-- download page in the browser; the game asks before it does.
function DK.OpenUpdate()
    RequestOpenUnsafeURL(DK.url)
end

-- For the settings: my version, and whether a group member has a newer one.
function DK.UpdateText()
    local text = "Version " .. DK.version
    if DK.newest then
        return text .. "  -  |cFFC832version " .. DK.VersionText(DK.newest) .. " is out|r (a group member has it). "
            .. "Press the button to open the download page, or run update-addon.bat from it with the game closed."
    end
    return text .. ". The addon cannot update itself: the game lets no addon reach the internet. It tells you here and in the chat "
        .. "when a group member has a newer version."
end

-- The players the group lists show: my group - or, with the lists switched on for playing alone, only me.
function DK.MemberCount()
    if IsUnitGrouped("player") then return GetGroupSize() end
    return DK.sv.soloShow and 1 or 0
end

function DK.MemberTag(i)
    if IsUnitGrouped("player") then return GetGroupUnitTagByIndex(i) end
    return "player"
end

-- The group as the lists need it: one walk for all of them, about ten times a second, into tables
-- that are used again. Returns the list and how many entries count (never use #list).
local roster, rosterN, rosterAt, rosterSize = {}, 0, -1e9, -1
function DK.Roster(now)
    -- A group that grew, shrank or is gone is walked again at once.
    local grouped = IsUnitGrouped("player")
    local size = grouped and GetGroupSize() or DK.sv.soloShow and 1 or 0
    if size == rosterSize and now >= rosterAt and now - rosterAt < 90 then return roster, rosterN end
    rosterAt, rosterN, rosterSize = now, 0, size
    for i = 1, size do
        local tag = "player"
        if grouped then tag = GetGroupUnitTagByIndex(i) end
        if tag then
            rosterN = rosterN + 1
            local m = roster[rosterN]
            if not m then m = {} roster[rosterN] = m end
            m.tag, m.me, m.online, m.dead = tag, AreUnitsEqual(tag, "player"), IsUnitOnline(tag), IsUnitDead(tag)
            m.near = m.me or IsUnitInGroupSupportRange(tag)
            local name = GetUnitDisplayName(tag) or ""
            if m.name ~= name then m.name, m.short = name, (name:gsub("^@", "")) end
        end
    end
    return roster, rosterN
end

---------------------------------------------------------------------------
-- Cheap writes: a control is only told what it does not have yet
---------------------------------------------------------------------------
-- Every setter of a control is a call into the game, and a list would set the same names, colours
-- and sizes again many times a second. These keep the last value on the control. A property that
-- is written through one of them must never be written directly after the control is built.
function DK.Hide(c, hidden)
    hidden = hidden and true or false
    if c.dkHidden ~= hidden then c.dkHidden = hidden c:SetHidden(hidden) end
end
function DK.Text(c, text)
    if c.dkText ~= text then c.dkText = text c:SetText(text) end
end
function DK.Size(c, w, h)
    if c.dkW ~= w or c.dkH ~= h then c.dkW, c.dkH = w, h c:SetDimensions(w, h) end
end
function DK.Alpha(c, a)
    if c.dkAlpha ~= a then c.dkAlpha = a c:SetAlpha(a) end
end
function DK.Color(c, r, g, b, a)
    if c.dkR ~= r or c.dkG ~= g or c.dkB ~= b or c.dkA ~= a then
        c.dkR, c.dkG, c.dkB, c.dkA = r, g, b, a
        c:SetColor(r, g, b, a)
    end
end
-- A box: its middle and its edge in one colour.
function DK.Fill(c, r, g, b, a)
    if c.dkR ~= r or c.dkG ~= g or c.dkB ~= b or c.dkA ~= a then
        c.dkR, c.dkG, c.dkB, c.dkA = r, g, b, a
        c:SetCenterColor(r, g, b, a)
        c:SetEdgeColor(r, g, b, a)
    end
end

-- Texts that come up again and again are built once: a name without its @, and "37%".
local nicks, percents = {}, {}
function DK.Nick(name)
    local s = nicks[name]
    if not s then
        s = name:gsub("^@", "")
        nicks[name] = s
    end
    return s
end
function DK.Percent(n)
    local s = percents[n]
    if not s then
        s = n .. "%"
        percents[n] = s
    end
    return s
end

-- The same for the pictures in the 3D world. What they were told is kept beside them, so that it
-- can all be forgotten after a loading screen and told again.
local seen = {}
local function Seen(t)
    local s = seen[t]
    if not s then s = {} seen[t] = s end
    return s
end
function DK.Show3D(t, on)
    on = on and true or false
    local s = Seen(t)
    if s.on ~= on then s.on = on t:SetHidden(not on) end
end
-- Size, colour and whether the ground hides it (depth; nil leaves it as it is).
function DK.Look3D(t, w, h, r, g, b, a, depth)
    local s = Seen(t)
    if s.w ~= w or s.h ~= h then s.w, s.h = w, h t:Set3DLocalDimensions(w, h) end
    if s.r ~= r or s.g ~= g or s.b ~= b or s.a ~= a then s.r, s.g, s.b, s.a = r, g, b, a t:SetColor(r, g, b, a) end
    if depth ~= nil and s.depth ~= depth then s.depth = depth t:Set3DRenderSpaceUsesDepthBuffer(depth) end
end
function DK.Place3D(t, x, y, z, pitch, yaw)
    local s = Seen(t)
    if s.x ~= x or s.y ~= y or s.z ~= z then s.x, s.y, s.z = x, y, z t:Set3DRenderSpaceOrigin(x, y, z) end
    if s.pitch ~= pitch or s.yaw ~= yaw then s.pitch, s.yaw = pitch, yaw t:Set3DRenderSpaceOrientation(pitch, yaw, 0) end
end
function DK.Forget3D() seen = {} end

-- Key, /topg solo and the switch in the settings: the lists also while I am not in a group.
function DK.ToggleSolo()
    DK.sv.soloShow = not DK.sv.soloShow
    DK.Msg(DK.sv.soloShow and "The lists are shown while you are alone too (your own row). Type /topg solo again to hide them."
        or "The lists are only shown in a group again.")
    if DK.RefreshSettings then DK.RefreshSettings() end
end

-- Colour code for a text, like "33FF33".
function DK.Hex(c) return string.format("%02X%02X%02X", floor(c[1] * 255 + 0.5), floor(c[2] * 255 + 0.5), floor(c[3] * 255 + 0.5)) end

-- The colour of a group and what it is without a choice.
function DK.GetColor(group) local c = DK.color[group] return c[1], c[2], c[3] end
function DK.BaseColor(group) local c = COLOR_BASE[group] return { r = c[1], g = c[2], b = c[3], a = 1 } end

-- group: "good", "warn", "alarm", "beam", "health", "stamina" or "magicka". Without r the colours of that group go back to the standard ones.
function DK.SetColor(group, r, g, b)
    for _, key in ipairs(COLOR_GROUPS[group]) do
        local c, base = DK.color[key], COLOR_BASE[key]
        c[1], c[2], c[3] = r or base[1], r and g or base[2], r and b or base[3]
    end
    if DK.sv then
        DK.sv.colors = DK.sv.colors or {}
        DK.sv.colors[group] = r and { r, g, b } or nil
    end
    PaintTints(group)
end

local FIRST_SLOT, LAST_SLOT = 3, 8
local GCD = 1000
local BARS = { HOTBAR_CATEGORY_PRIMARY, HOTBAR_CATEGORY_BACKUP }
DK.MAX_BUFFS, DK.MAX_STEPS = 8, 8
local TEXT_ROWS = DK.MAX_STEPS + 1
DK.CALL = "ATTENTION - GROUP BURST"     -- the big text when a group burst is called
DK.CALL2 = "ATTENTION - GROUP BURST 2"  -- and when the second burst is called

DK.defaults = {
    uptime = true,
    comboQuiet = true,    -- no buff warnings while my burst combo runs
    burst = true,
    combatOnly = true,
    sound = false,
    flashHz = 8,          -- on/off cycles per second
    leadMs = 250,         -- burst icons start flashing this long before the ideal press (reaction time)
    iconSize = 130,
    warnX = 0, warnY = -190,
    popX = 0, popY = -370,
    blockX = 0, blockY = -230,
    negateX = 0, negateY = -140,
    stunX = 430, stunY = 110,
    synX = 430, synY = 350,
    agonyX = 430, agonyY = -60,
    textMs = 2500,        -- how long the +/- text stays after the last press or hit
    autoLearn = true,
    charSetup = {},       -- character id -> setup number
    -- group
    joinCalls = true,
    leadIn = 2500,        -- call key: time to get ready before the longest combo of the group has to start
    -- leadIn2: the same for the second call key; until it is set it is what leadIn is (DK.LeadIn)
    beacon = true,
    beaconArrow = true,   -- the small arrow over the leader's head
    beaconSize = 100,     -- width of the beam and size of the arrow in percent
    crewAccept = true,    -- the burst leader may send me a setup
    crew = {},            -- as leader: @name -> planned setup
    presets = {},         -- as leader: { id, name, values }: sets of this addon's settings for my members
    presetFor = {},       -- @name -> id of the preset that player gets (-1 = none); presetAll: everyone else
    presetAuto = true,    -- a member who joins gets their preset without a click
    -- mine: { values, from, preset }: my own settings, kept while the leader's are in use
    teamShare = true,     -- the group sees my ultimate and my combo
    buildShare = true,    -- the group may load my SuperStar build
    ultShow = true,       -- list of everyone's ultimate
    barsShow = true,      -- a bar for every combo that is running
    potList = true,       -- everyone's potion cooldown and potion of immovability
    soloShow = false,     -- the lists also while I am not in a group (my own row)
    framesShow = true,    -- the slim group frames: name, health, stamina and magicka
    gameFramesOff = true, -- the slim frames take the place of the game's own group frames
    framesSize = 100,     -- size of the slim frames in percent
    -- size of every other window in percent (the buff warnings have iconSize)
    sizeBurst = 100, sizePopup = 100, sizeBlock = 100, sizeNegate = 100, sizeAgony = 100, sizeStun = 100,
    sizeUlts = 100, sizeBars = 100, sizePots = 100, sizeCC = 100, sizeSynergy = 100, sizeSkills = 100,
    -- tints: { thing = { group = { r, g, b } } }: colours chosen for one thing alone (DK.Tint)
    ccList = true,        -- everyone's crowd control and immunity
    agonyWarn = true,     -- big BLOCK when an enemy's Rush of Agony pulls
    agonyShow = true,     -- when each enemy's Rush of Agony can pull again
    agonyMark = true,     -- the game's target marker on an enemy whose Rush of Agony was seen
    negateWarn = true,    -- big text while I stand in a Negate
    killMark = true,      -- an enemy Sorcerer who streaks through us becomes the kill target
    stunShow = true,      -- which enemies my group has stunned, and when they can be stunned again
    area = {},            -- skill name -> true: its area gets a green frame on the ground
    areaSkillTime = true, -- a frame stays as long as the skill lasts
    areaFixed = 3,        -- otherwise: seconds a frame is shown
    areaAll = false,      -- a frame for every skill with an area, without its own switch
    stackOn = false,      -- as burst leader: a ring around me for the whole group
    stackRadius = 8,      -- its radius in metres
    stackSee = true,      -- show me the burst leader's stack ring
    -- stackColorIn, stackColorOut: { r, g, b } as burst leader, for everyone; nil = the viewer's own colors
    beaconThrough = true, -- the beam over the leader is seen through hills and walls
    synShow = true,       -- the synergies that are on cooldown, for me and the group
    skillBars = true,     -- a bar for every skill with a delay (Incinerate, Soul of Flame ...), for me and the group
    skillInc = true, skillSof = true, skillOther = true,     -- which skills get one
    skillsX = -420, skillsY = 300,
    aimOn = true,         -- as burst leader: a beam where I look when I call a burst, for the whole group
    aimBefore = 0,        -- it appears this many seconds before the hit; 0 = with the call
    aimAfter = 2,         -- and stays this many seconds after the hit
    aimFollow = true,     -- it follows where I look while it is shown
    aimWidth = 1.5,       -- metres
    aimHeight = 40,       -- metres
    aimRange = 28,        -- the farthest it stands from me, metres
    aimColor = { 1, 0.1, 0.1 },
    aimRing = true,       -- the ring on the ground at the foot of the beam
    aimThrough = true,    -- the beam is seen through hills and walls; off: the ground and walls hide it
    aimPulse = true,      -- it pulses
    aimCore = true,       -- it has a bright middle
    aimAlpha = 100,       -- how opaque it is, in percent
    aimRadius = 5,        -- its radius in metres: who stands inside is in the target
    aimSee = true,        -- show me the burst leader's aim beam
    aimDC = true,         -- as burst leader: the beam also when my Dark Convergence set triggers
    aimAgony = false,     -- and when my Rush of Agony set triggers (every 8 s, so off at first)
    aimDCSecs = 4,        -- for this many seconds
    aimOn2 = true,        -- the beam when I call burst 2 (aimOn is burst 1)
    aimSkills = {},       -- skill name -> true: using it puts the beam up
    aimSkillSecs = 0,     -- for this many seconds; 0 = as long as the skill lasts
    aimPlaceBurst = "look", aimPlaceSet = "look", aimPlaceSkill = "look", aimPlaceKey = "look",   -- "look", "me" or "area"
    callText1 = "",       -- as burst leader: the big text my group gets for burst 1 and 2 ("" = the standard text)
    callText2 = "",       -- the colors are callColor1 and callColor2, { r, g, b }, nil = the standard color
    ultBar = "auto",      -- auto | front | back: the ultimate the group sees
    barsX = 0, barsY = 300,
}

---------------------------------------------------------------------------
-- Setups
---------------------------------------------------------------------------
function DK.NewBuff(name, warnMs)
    return { name = name or "", on = true, warnMs = warnMs or 3000, manual = 0, known = false }
end

-- hit: cast -> damage. mode "auto" lines up with the impact, "fixed" is pressed at `at` ms.
function DK.NewStep(name, hit, mode, at)
    return { name = name or "", hit = hit or 0, mode = mode or "auto", at = at or 0, lead = 0, count = 1 }
end

function DK.NewSetup(name)
    local s = { name = name, buffs = {}, steps = {}, target = 1, samples = {} }
    for i = 1, DK.MAX_BUFFS do s.buffs[i] = DK.NewBuff() end
    for i = 1, DK.MAX_STEPS do s.steps[i] = DK.NewStep() end
    return s
end

-- A setup has two burst line-ups. They share the bars, the buff warnings and the measured hit times.
-- steps, target and manual are the live line-up, and set.line says which one that is (nil = 1); the
-- other one waits in set.alt. My own setup is switched with DK.UseLine, because everything here reads
-- setup.steps. Crew plans always keep line-up 1 live and are read and changed through DK.LineOf.
function DK.NewLine()
    local l = { steps = {}, target = 1 }
    for i = 1, DK.MAX_STEPS do l.steps[i] = DK.NewStep() end
    return l
end

-- Makes line-up n the live one. True if that changed anything.
function DK.UseLine(set, n)
    if (set.line or 1) == n then return false end
    local alt = set.alt or DK.NewLine()
    set.alt = { steps = set.steps, target = set.target, manual = set.manual }
    set.steps, set.target, set.manual = alt.steps, alt.target, alt.manual
    set.line = n
    return true
end

-- Line-up n of a setup whose line-up 1 is live: something that reads and writes like the setup itself.
-- nil if there is no second line-up, unless create.
function DK.LineOf(set, n, create)
    if n ~= 2 then return set end
    if not set.alt then
        if not create then return nil end
        set.alt = DK.NewLine()
    end
    local alt = set.alt
    local function Own(k) return k == "steps" or k == "target" or k == "manual" end
    return setmetatable({}, {
        __index = function(_, k) if Own(k) then return alt[k] end return set[k] end,
        __newindex = function(_, k, v) if Own(k) then alt[k] = v else set[k] = v end end,
    })
end

-- The Dragonknight setup, taking over everything that was changed in version 1.
local function FirstSetup(sv)
    local s = DK.NewSetup("DK Burst")
    local n = sv.names or {}
    local function Known(role, default)
        if sv.knownTimer and sv.knownTimer[role] ~= nil then return sv.knownTimer[role] end
        return default
    end
    for i, b in ipairs({ { "cloak", "Quick Cloak", true }, { "vigor", "Echoing Vigor", true },
                         { "heal", "Healing Burst", false }, { "sof", "Soul of Flame", true } }) do
        local role = b[1]
        local buff = DK.NewBuff(n[role] or b[2], role == "sof" and (sv.sofWarnMs or 0) or sv.warnMs or 3000)
        if sv.buffOn and sv.buffOn[role] == false then buff.on = false end
        buff.manual = sv.manualSec and sv.manualSec[role] or 0
        buff.known = Known(role, b[3])
        s.buffs[i] = buff
    end
    s.steps[1] = DK.NewStep(n.inc or "Incinerate", 5000)
    s.steps[2] = DK.NewStep(n.sof or "Soul of Flame", 4000)
    s.steps[3] = DK.NewStep(n.cont or "Contingency", 0, "fixed", sv.contPress or 2000)
    s.steps[4] = DK.NewStep(n.ult or "Colossus", 1000)
    s.steps[4].lead = sv.ultLead or 100     -- applies Major Vulnerability, so it lands first
    s.steps[5] = DK.NewStep(n.blades or "Whirling Blades", 0)
    s.steps[5].count = sv.bladeCount or 4
    local old = sv.samples or {}
    for role, i in pairs({ inc = 1, sof = 2, ult = 4 }) do
        if old[role] and #old[role] > 0 then s.samples[zo_strlower(s.steps[i].name)] = old[role] end
    end
    return s
end

function DK.SetupIndex()
    local i = DK.sv.charSetup[GetCurrentCharacterId()] or 1
    return DK.sv.setups[i] and i or 1
end

local setup             -- the active setup
function DK.Setup() return setup end

function DK.UseSetup(index)
    DK.sv.charSetup[GetCurrentCharacterId()] = index
    DK.Reload()
end

local function Now() return GetGameTimeMilliseconds() end
local function Msg(s) d("|c28D75A[topG|r|cFFC832-400]|r " .. s) end
DK.Msg = Msg
local function Secs(ms) return string.format("%.1f s", ms / 1000) end

-- A message that also shows up in the settings menu, where the chat is hidden.
local notice
function DK.Notice(text)
    notice = { text = text, at = Now() }
    Msg(text)
end
function DK.NoticeText()
    if notice and Now() - notice.at < 30000 then return notice.text end
    return ""
end

---------------------------------------------------------------------------
-- Finding skills on the bars
---------------------------------------------------------------------------
local patterns = {}     -- configured name -> list of lower-case fragments
local loc = {}          -- configured name -> { slot, cat, name, icon, other }

local function Clean(name)
    if not name or name == "" then return "" end
    return zo_strlower(zo_strformat("<<1>>", name))
end

local function PatternOf(name)
    local list = patterns[name]
    if not list then
        list = {}
        for part in name:gmatch("[^,]+") do
            part = zo_strlower((part:gsub("^%s+", ""):gsub("%s+$", "")))
            if part ~= "" then list[#list + 1] = part end
        end
        patterns[name] = list
    end
    return list
end

local function Matches(cleanName, name)
    if cleanName == "" or not name or name == "" then return false end
    for _, p in ipairs(PatternOf(name)) do
        if cleanName:find(p, 1, true) then return true end
    end
    return false
end

-- Every skill on both bars, read once.
local function BarSkills()
    local skills = {}
    for _, cat in ipairs(BARS) do
        for slot = FIRST_SLOT, LAST_SLOT do
            local raw = GetSlotName(slot, cat)
            local clean = Clean(raw)
            if clean ~= "" then skills[#skills + 1] = { slot = slot, cat = cat, raw = raw, clean = clean } end
        end
    end
    return skills
end

-- skills: what BarSkills gave, for looking up many names in a row.
local function Locate(name, skills)
    local first
    if name == "" then return nil end
    for _, s in ipairs(skills or BarSkills()) do
        if Matches(s.clean, name) then
            local e = { slot = s.slot, cat = s.cat, name = zo_strformat("<<1>>", s.raw), icon = GetSlotTexture(s.slot, s.cat) }
            -- A skill can be on both bars: keep both positions.
            if first then first.other = e else first = e end
        end
    end
    return first
end

local damageNames = {}  -- raw combat log name -> list of step numbers
local effectNames = {}  -- raw buff name -> list of buff numbers

function DK.Rescan()
    loc, damageNames, effectNames = {}, {}, {}
    -- The game reports a change of the bars slot by slot, and each report comes here.
    local skills = BarSkills()
    for _, b in ipairs(setup.buffs) do if b.name ~= "" and not loc[b.name] then loc[b.name] = Locate(b.name, skills) end end
    for _, s in ipairs(setup.steps) do if s.name ~= "" and not loc[s.name] then loc[s.name] = Locate(s.name, skills) end end
end

-- Names of everything on both bars, for the settings menu.
function DK.SlottedNames()
    local out = {}
    for _, cat in ipairs(BARS) do
        for slot = FIRST_SLOT, LAST_SLOT do
            local raw = GetSlotName(slot, cat)
            if raw and raw ~= "" then out[#out + 1] = zo_strformat("<<1>>", raw) end
        end
    end
    return out
end

function DK.Loc(name) return loc[name] end

-- Position of a skill, preferring the bar that is active right now.
local function Where(name)
    local l = loc[name]
    if l and l.other and l.cat ~= GetActiveHotbarCategory() and l.other.cat == GetActiveHotbarCategory() then
        return l.other
    end
    return l
end

---------------------------------------------------------------------------
-- UI
---------------------------------------------------------------------------
local ui = { warn = {}, glow = {}, rows = {}, windows = {} }
DK.ui = ui

local function Font(size) return "$(BOLD_FONT)|" .. size .. "|thick-outline" end

local function AddToHud(control)
    local fragment = ZO_HUDFadeSceneFragment:New(control, 0, 0)
    HUD_SCENE:AddFragment(fragment)
    HUD_UI_SCENE:AddFragment(fragment)
end

-- The size of a window in percent is a setting of its own: "size" and the window's name, unless
-- another key is given. A window without such a setting keeps its size.
local function Scale(key)
    local v = DK.sv[key]
    if type(v) == "number" and v >= 20 and v <= 400 then return v / 100 end
    return 1
end
-- A window that has grown wider than the screen must not be kept inside it: the game would push it
-- out of its place.
local function Resize(t)
    t.scaled = Scale(t.sizeKey)
    t:SetScale(t.scaled)
    t:SetClampedToScreen(t.wide * t.scaled <= GuiRoot:GetWidth())
end
local function NewWindow(suffix, w, h, xKey, yKey, sizeKey)
    local t = WM:CreateTopLevelWindow(DK.name .. suffix)
    t:SetDimensions(w, h)
    t.sizeKey, t.wide = sizeKey or "size" .. suffix, w
    t:SetAnchor(CENTER, GuiRoot, CENTER, DK.sv[xKey], DK.sv[yKey])
    Resize(t)
    t:SetMouseEnabled(false)
    t:SetDrawTier(DT_HIGH)
    t:SetHandler("OnMoveStop", function(self)
        local cx, cy = self:GetCenter()
        local gx, gy = GuiRoot:GetCenter()
        DK.sv[xKey], DK.sv[yKey] = floor(cx - gx + 0.5), floor(cy - gy + 0.5)
        self:ClearAnchors()
        self:SetAnchor(CENTER, GuiRoot, CENTER, DK.sv[xKey], DK.sv[yKey])
    end)
    local bg = WM:CreateControl(nil, t, CT_BACKDROP)
    bg:SetAnchorFill(t)
    bg:SetCenterColor(0, 0, 0, 0.5)
    bg:SetEdgeColor(1, 0.5, 0, 1)
    bg:SetEdgeTexture("", 1, 1, 2)
    bg:SetHidden(true)
    t.moveBg = bg
    AddToHud(t)
    ui.windows[#ui.windows + 1] = t
    return t
end
DK.NewWindow = NewWindow
-- After a size was changed in the settings.
function DK.ApplySizes()
    for _, t in ipairs(ui.windows) do
        if t.scaled ~= Scale(t.sizeKey) then Resize(t) end
    end
end

-- Shown while the windows can be dragged. Not part of the HUD, so it is never hidden by a menu.
local function BuildMoveBar()
    local bar = WM:CreateTopLevelWindow(DK.name .. "MoveBar")
    bar:SetDimensions(620, 118)
    bar:SetAnchor(CENTER, GuiRoot, CENTER, 0, 150)
    bar:SetDrawTier(DT_HIGH)
    bar:SetDrawLevel(10)
    bar:SetMouseEnabled(true)
    bar:SetHidden(true)
    local bg = WM:CreateControl(nil, bar, CT_BACKDROP)
    bg:SetAnchorFill(bar)
    bg:SetCenterColor(0, 0, 0, 0.75)
    bg:SetEdgeColor(1, 0.78, 0.2, 1)
    bg:SetEdgeTexture("", 1, 1, 2)
    local text = WM:CreateControl(nil, bar, CT_LABEL)
    text:SetFont("$(BOLD_FONT)|19|soft-shadow-thick")
    text:SetDimensions(600, 54)
    text:SetHorizontalAlignment(TEXT_ALIGN_CENTER)
    text:SetVerticalAlignment(TEXT_ALIGN_CENTER)
    text:SetAnchor(TOP, bar, TOP, 0, 8)
    text:SetColor(1, 0.78, 0.2, 1)
    text:SetText("Drag the boxes to where you want them.\nNo mouse pointer? Press your cursor key (default: the . key).")
    local done = WM:CreateControlFromVirtual(DK.name .. "MoveDone", bar, "ZO_DefaultButton")
    done:SetAnchor(BOTTOM, bar, BOTTOM, 0, -10)
    done:SetWidth(220)
    done:SetText("Done - save positions")
    done:SetHandler("OnClicked", function() DK.SetMoving(false) end)
    return bar
end

local function NewLabel(parent, size, w, h, align)
    local l = WM:CreateControl(nil, parent, CT_LABEL)
    l:SetFont(Font(size))
    l:SetDimensions(w, h)
    l:SetHorizontalAlignment(align or TEXT_ALIGN_CENTER)
    l:SetVerticalAlignment(TEXT_ALIGN_CENTER)
    return l
end
DK.NewLabel = NewLabel

-- The name of a window, shown while it can be dragged.
local function MoveLabel(win, text)
    local l = NewLabel(win, 15, 300, 20, TEXT_ALIGN_LEFT)
    l:SetAnchor(BOTTOMLEFT, win, BOTTOMLEFT, 6, -3)
    l:SetColor(1, 0.6, 0, 1)
    l:SetText(text)
    l:SetHidden(true)
    win.moveLabel = l
end
DK.MoveLabel = MoveLabel

local function BuildUI()
    ui.moveBar = BuildMoveBar()
    ui.warnWin = NewWindow("Warn", 560, 230, "warnX", "warnY")
    for i = 1, DK.MAX_BUFFS do
        local c = WM:CreateControl(nil, ui.warnWin, CT_CONTROL)
        c:SetDimensions(100, 100)
        local border = WM:CreateControl(nil, c, CT_BACKDROP)
        border:SetAnchor(TOPLEFT, c, TOPLEFT, -6, -6)
        border:SetAnchor(BOTTOMRIGHT, c, BOTTOMRIGHT, 6, 6)
        border:SetEdgeTexture("", 1, 1, 6)
        local icon = WM:CreateControl(nil, c, CT_TEXTURE)
        icon:SetAnchorFill(c)
        icon:SetDrawLevel(2)
        local key = NewLabel(c, 34, 220, 44)
        key:SetAnchor(TOP, c, BOTTOM, 0, 8)
        c.border, c.icon, c.key = border, icon, key
        c:SetHidden(true)
        ui.warn[i] = c
    end

    -- Flash overlays live in their own window so they never fight with the bar itself.
    ui.glowWin = WM:CreateTopLevelWindow(DK.name .. "Glow")
    ui.glowWin:SetAnchorFill(GuiRoot)
    ui.glowWin:SetMouseEnabled(false)
    ui.glowWin:SetDrawTier(DT_HIGH)
    AddToHud(ui.glowWin)

    -- Small and at the right screen edge until it is moved by hand.
    if not DK.sv.deltaX then
        DK.sv.deltaX, DK.sv.deltaY = floor(GuiRoot:GetWidth() / 2 - 180), 0
    end
    ui.burstWin = NewWindow("Burst", 340, 215, "deltaX", "deltaY")
    ui.big = NewLabel(ui.burstWin, 26, 330, 32, TEXT_ALIGN_RIGHT)
    ui.big:SetAnchor(TOPRIGHT, ui.burstWin, TOPRIGHT, -5, 0)
    for i = 1, TEXT_ROWS do
        local r = NewLabel(ui.burstWin, 15, 330, 20, TEXT_ALIGN_RIGHT)
        r:SetAnchor(TOPRIGHT, ui.burstWin, TOPRIGHT, -5, 12 + i * 20)
        ui.rows[i] = r
    end

    ui.popWin = NewWindow("Popup", 1300, 124, "popX", "popY")
    ui.pop = NewLabel(ui.popWin, 64, 1300, 78)
    ui.pop:SetAnchor(TOP, ui.popWin, TOP, 0, 0)
    ui.popSub = NewLabel(ui.popWin, 30, 1300, 40)
    ui.popSub:SetAnchor(TOP, ui.pop, BOTTOM, 0, 0)

    MoveLabel(ui.warnWin, "Buff warnings")
    MoveLabel(ui.burstWin, "Timing text")
    MoveLabel(ui.popWin, "Group burst popup")
end

---------------------------------------------------------------------------
-- Big popup
---------------------------------------------------------------------------
local popup
-- countTo: a moment the second line counts down to, in tenths of a second.
function DK.Popup(text, sub, untilMs, color, countTo)
    popup = { ends = untilMs, color = color or DK.Tint("Popup", "pop"), sub = sub or "", countTo = countTo }
    ui.pop:SetText(text)
    ui.popSub:SetText(countTo and string.format("%s%.1f s", popup.sub, max(0, countTo - Now()) / 1000) or popup.sub)
end

local function UpdatePopup(now)
    if not popup then return end
    if now >= popup.ends then
        popup = nil
        ui.pop:SetText("")
        ui.popSub:SetText("")
        return
    end
    local c, lit = popup.color, (now % 300) < 170
    if popup.lit ~= lit then
        popup.lit = lit
        if lit then ui.pop:SetColor(c[1], c[2], c[3], 1) else ui.pop:SetColor(1, 1, 1, 1) end
    end
    if popup.countTo then
        local tenths = floor(max(0, popup.countTo - now) / 100 + 0.5)
        if popup.tenths ~= tenths then
            popup.tenths = tenths
            ui.popSub:SetText(string.format("%s%.1f s", popup.sub, max(0, popup.countTo - now) / 1000))
        end
    end
end

---------------------------------------------------------------------------
-- Flashing the action bar
---------------------------------------------------------------------------
local function ButtonControl(slot)
    local b = ZO_ActionBar_GetButton and ZO_ActionBar_GetButton(slot)
    return (b and b.slot) or _G["ActionButton" .. slot]
end

local function GlowFor(control)
    local g = ui.glow[control]
    if not g then
        g = WM:CreateControl(nil, ui.glowWin, CT_BACKDROP)
        g:SetAnchor(TOPLEFT, control, TOPLEFT, -5, -5)
        g:SetAnchor(BOTTOMRIGHT, control, BOTTOMRIGHT, 5, 5)
        g:SetEdgeTexture("", 1, 1, 5)
        g:SetHidden(true)
        ui.glow[control] = g
    end
    return g
end

local COLOR_WARN  = DK.Tint("Keys", "alarm")    -- the key of a buff that is running out: red
local COLOR_BURST = DK.Tint("Keys", "ready")    -- burst, get ready: yellow
local COLOR_NOW   = DK.Tint("Keys", "now")      -- burst, press now: green
local COLOR_ICON  = DK.Tint("Warn", "alarm")    -- the frame of a buff warning icon
local TEXT_GOOD, TEXT_NEAR, TEXT_FAR, TEXT_HEAD = DK.Tint("Burst", "good"), DK.Tint("Burst", "ready"), DK.Tint("Burst", "late"), DK.Tint("Burst", "warn")

local wanted = {}  -- control -> the colour its glow has in this frame

-- Flash a skill: its own button if its bar is active, otherwise the weapon swap icon.
local function WantFlash(where, color, on)
    if not where then return end
    local control
    if where.cat == GetActiveHotbarCategory() then
        control = ButtonControl(where.slot)
    else
        control = ZO_ActionBar1WeaponSwap
    end
    if control and not control:IsHidden() then
        GlowFor(control)
        wanted[control] = on and color or nil
        return true
    end
end

-- Runs at the end of every frame and empties "wanted" for the next one.
local function ApplyFlashes()
    for control, g in pairs(ui.glow) do
        local c = wanted[control]
        wanted[control] = nil
        if g.lit ~= c then
            g.lit = c
            g:SetHidden(c == nil)
            if c then
                g:SetEdgeColor(c[1], c[2], c[3], 1)
                g:SetCenterColor(c[1], c[2], c[3], 0.35)
            end
        end
    end
end

local function KeyText(where)
    local text
    if ZO_Keybindings_GetHighestPriorityBindingStringFromAction then
        text = ZO_Keybindings_GetHighestPriorityBindingStringFromAction("ACTION_BUTTON_" .. where.slot)
    end
    if not text or text == "" then text = tostring(where.slot - 2) end
    if where.cat ~= GetActiveHotbarCategory() then
        return "|cFFCC00SWAP|r + " .. text
    end
    return text
end
DK.KeyText = KeyText

---------------------------------------------------------------------------
-- Hit delays (configured, then measured)
---------------------------------------------------------------------------
function DK.HitDelay(step)
    local s = setup.samples[zo_strlower(step.name)]
    if DK.sv.autoLearn and s and #s >= 3 then
        local copy = {}
        for i, v in ipairs(s) do copy[i] = v end
        table.sort(copy)
        return copy[floor((#copy + 1) / 2)], true
    end
    return step.hit, false, s and #s or 0
end

local function Learn(step, delay)
    local key = zo_strlower(step.name)
    local s = setup.samples[key] or {}
    setup.samples[key] = s
    s[#s + 1] = delay
    if #s > 9 then table.remove(s, 1) end
end

-- A setting that is more than 0.9 s off can never be fine-tuned, because hits that far away
-- are not trusted. So the first damage after every cast is watched as well: three casts in
-- a row with the same far-off delay are believed.
local probes, far, hinted = {}, {}, {}

local function Probe(step, delay)
    local key = zo_strlower(step.name)
    local known = setup.samples[key]
    if abs(delay - step.hit) <= 900 or (known and #known > 0) then far[key] = nil return end
    local f = far[key] or {}
    far[key] = f
    f[#f + 1] = delay
    if #f > 3 then table.remove(f, 1) end
    if #f < 3 or max(f[1], f[2], f[3]) - min(f[1], f[2], f[3]) > 300 then return end
    far[key] = nil
    local found = floor((f[1] + f[2] + f[3]) / 150 + 0.5) * 50
    if step.hit == 0 and DK.sv.autoLearn then
        step.hit = min(10000, found)
        setup.samples[key] = { f[1], f[2], f[3] }
        Msg(string.format("Measured: |cFFC832%s|r hits %s after the press. The burst timing now uses that.", step.name, Secs(found)))
        if DK.RefreshSettings then DK.RefreshSettings() end
    elseif not hinted[key] then
        hinted[key] = true
        Msg(string.format("|cFF9900%s hits about %s after the press, but its setting says %s.|r Correct \"Hits after\" in the burst combo settings.",
            step.name, Secs(found), Secs(step.hit)))
    end
end

---------------------------------------------------------------------------
-- Uptime
---------------------------------------------------------------------------
local state = {}        -- buff number -> runtime state
DK.buffState = state
local combo             -- running combo, or nil

-- Milliseconds left, or nil if this skill has never shown a timer.
function DK.Remaining(i, now)
    local b, st, l = setup.buffs[i], state[i], loc[setup.buffs[i].name]
    if b.manual > 0 then
        return max(0, (st.castAt or -1e9) + b.manual * 1000 - now)
    end
    -- The game's own action bar timer is the most reliable source, on both bars.
    local r = GetActionSlotEffectTimeRemaining(l.slot, l.cat) or 0
    if l.other then r = max(r, GetActionSlotEffectTimeRemaining(l.other.slot, l.other.cat) or 0) end
    if r > 0 then
        st.slotTimer = true
        b.known = true
        return r
    end
    if not st.slotTimer and st.fallbackEnd then return max(0, st.fallbackEnd - now) end
    if b.known then return 0 end
    return nil
end

local function SlotAbilityId(slot, cat)
    local id = GetSlotBoundId(slot, cat)
    if ACTION_TYPE_CRAFTED_ABILITY and GetSlotType(slot, cat) == ACTION_TYPE_CRAFTED_ABILITY then
        id = GetAbilityIdForCraftedAbilityId(id)
    end
    return id
end
DK.SlotAbilityId = SlotAbilityId

local function OnBuffCast(i, clean, slot, cat, castAt)
    local b, st = setup.buffs[i], state[i]
    st.castAt = castAt
    st.quietUntil = castAt + 700     -- give the server time to refresh the timer
    local id = SlotAbilityId(slot, cat)
    local dur = id and id > 0 and GetAbilityDuration(id) or 0
    if dur and dur >= 4000 then
        st.fallbackEnd = castAt + dur
        b.known = true
        return
    end
    -- Delayed damage skills without a timer: finished when they hit.
    for _, step in ipairs(setup.steps) do
        if step.hit >= 2000 and Matches(clean, step.name) then
            st.fallbackEnd = castAt + DK.HitDelay(step)
            b.known = true
            return
        end
    end
end

-- Another fallback: the buff itself on the player.
local function OnEffectChanged(_, change, _, effectName, _, beginTime, endTime)
    if change == EFFECT_RESULT_FADED or (endTime - beginTime) < 4 then return end
    effectName = effectName or ""
    local list = effectNames[effectName]
    if not list then
        list = {}
        local clean = Clean(effectName)
        for i, b in ipairs(setup.buffs) do
            if Matches(clean, b.name) then list[#list + 1] = i end
        end
        effectNames[effectName] = list
    end
    for _, i in ipairs(list) do
        state[i].fallbackEnd = endTime * 1000
        setup.buffs[i].known = true
    end
end

-- While a skill is still to come in a running combo, the combo decides when to press it.
local function ComboWaitsFor(name)
    if not combo then return false end
    local l = loc[name]
    if not l then return false end
    for i, step in ipairs(setup.steps) do
        if combo.offs[i] and not combo.done[i] then
            local s = loc[step.name]
            if s and s.slot == l.slot and s.cat == l.cat then return true end
        end
    end
    return false
end

local ComboRunning      -- defined with the combo code below

local shown, warnsUp = {}, true     -- the warnings of this frame; whether any icon may be visible

local function HideWarns()
    if not warnsUp then return end
    warnsUp = false
    for i, c in ipairs(ui.warn) do
        c:SetHidden(true)
        c.shownFor = nil
        if state[i] then state[i].shownAt = nil end
    end
end

local function UpdateUptime(now, flashOn)
    local testing = DK.testUntil and now < DK.testUntil
    local allowed = DK.sv.uptime and not IsUnitDead("player")
        and (IsUnitInCombat("player") or not DK.sv.combatOnly)
    -- Nothing may distract from the burst; the warnings are back with the last press.
    if DK.sv.comboQuiet and ComboRunning(now) then allowed = false end
    if not testing and not allowed then HideWarns() return end
    for n = #shown, 1, -1 do shown[n] = nil end
    for i, b in ipairs(setup.buffs) do
        local st, active = state[i], false
        if b.on and loc[b.name] then
            if testing then
                active = true
            elseif allowed and now >= (st.quietUntil or 0) then
                local r = DK.Remaining(i, now)
                active = r ~= nil and r <= b.warnMs and not ComboWaitsFor(b.name)
            end
        end
        if active then
            if not st.shownAt then
                st.shownAt = now
                if DK.sv.sound then PlaySound(SOUNDS.DUEL_START) end
            end
            shown[#shown + 1] = i
            WantFlash(Where(b.name), COLOR_WARN, flashOn)
        elseif st.shownAt or ui.warn[i].shownFor then
            st.shownAt = nil
            ui.warn[i]:SetHidden(true)
            ui.warn[i].shownFor = nil
        end
    end

    local size, gap = DK.sv.iconSize, 40
    if #shown > 0 then warnsUp = true end
    for n, i in ipairs(shown) do
        local c, where = ui.warn[i], Where(setup.buffs[i].name)
        -- Pop: starts oversized and snaps to normal size, then keeps pulsing.
        local age = now - state[i].shownAt
        local scale = age < 180 and (1.7 - 0.7 * age / 180) or (1 + 0.06 * math.sin(age / 70))
        c:SetDimensions(size * scale, size * scale)
        local x = (n - (#shown + 1) / 2) * (size + gap)
        if c.placedAt ~= x then
            c.placedAt = x
            c:ClearAnchors()
            c:SetAnchor(CENTER, ui.warnWin, CENTER, x, -20)
        end
        if c.shownFor ~= where or c.shownBar ~= GetActiveHotbarCategory() then
            c.shownFor, c.shownBar = where, GetActiveHotbarCategory()
            c.icon:SetTexture(where.icon)
            c.border:SetCenterColor(0, 0, 0, 0.6)
            c.key:SetText(KeyText(where))
        end
        local r, g, b = 1, 1, 1
        if flashOn then r, g, b = COLOR_ICON[1], COLOR_ICON[2], COLOR_ICON[3] end
        if c.edgeR ~= r or c.edgeG ~= g or c.edgeB ~= b then
            c.edgeR, c.edgeG, c.edgeB = r, g, b
            c.border:SetEdgeColor(r, g, b, 1)
        end
        c:SetHidden(false)
    end
end

---------------------------------------------------------------------------
-- The two line-ups of my setup
---------------------------------------------------------------------------
local function SetLine(n)
    if DK.UseLine(setup, n) then
        probes = {}
        DK.Rescan()
    end
end
DK.SetLine = SetLine

-- Which of my two line-ups is live: the one of the running combo, else the tab that is open in the
-- combo planner, else the first. So burst 2 only ever runs when it is called.
function DK.SyncLine()
    SetLine(combo and combo.line or DK.PlannerLine and DK.PlannerLine() or 1)
end

-- The press times of my first line-up, also while the second one is live (for the planner's time line).
function DK.FirstLinePlan()
    if (setup.line or 1) == 1 then return DK.Plan() end
    SetLine(1)
    local plan = DK.Plan()
    SetLine(2)
    return plan
end

---------------------------------------------------------------------------
-- Burst plan
---------------------------------------------------------------------------
-- Returns { impact, press = {step -> ms after the first skill}, order = {steps by time},
-- hit = {step -> cast-to-damage delay used} } or nil if the setup has no usable combo.
-- `other` is the planned setup of a crew member, whose skills are known by `ref`.
-- The order is found by itself: sorted by the moment each skill has to be pressed, so that everything lands
-- together. A setup with `manual` is pressed in its own order instead (the player dragged the skills).
-- `byTime` gives the order found by itself in any case.
function DK.Plan(other, byTime)
    local set = other or setup
    local steps, list = set.steps, {}
    local function Hit(s) return other and s.hit or (DK.HitDelay(s)) end
    for i, s in ipairs(steps) do
        if other and s.ref or not other and s.name ~= "" and loc[s.name] then list[#list + 1] = i end
    end
    if #list == 0 then return nil end
    local first = list[1]
    local target = first
    for _, i in ipairs(list) do if i == set.target then target = i end end

    local press, hit = { [first] = 0 }, {}
    for _, i in ipairs(list) do hit[i] = Hit(steps[i]) end
    -- A hit target that is not the first skill is pressed at its fixed time,
    -- or (0 = automatic) so that it lands together with the first skill.
    if target ~= first then
        local at = steps[target].at
        press[target] = at > 0 and max(GCD, at) or max(GCD, hit[first] - hit[target])
    end
    local impact = press[target] + hit[target]
    for _, i in ipairs(list) do
        local s = steps[i]
        if not press[i] then
            press[i] = s.mode == "fixed" and s.at or (impact - hit[i] - s.lead)
        end
    end
    if byTime or not set.manual then
        table.sort(list, function(a, b)
            if a == first or b == first then return a == first and b ~= first end
            if press[a] ~= press[b] then return press[a] < press[b] end
            return a < b
        end)
    end
    -- Skills just before the hit target make room, so that it keeps its moment.
    local pos = 1
    for n, i in ipairs(list) do if i == target then pos = n end end
    -- In an order of the player's own, every skill makes room for the ones after it:
    -- a skill dragged forward is pressed earlier, it does not hold up the rest.
    if set.manual and not byTime then pos = #list end
    for n = pos, 3, -1 do
        local before = list[n - 1]
        press[before] = min(press[before], press[list[n]] - GCD * max(1, steps[before].count or 1))
    end
    -- One global cooldown for every press of the skill before.
    for n = 2, #list do
        local before = list[n - 1]
        press[list[n]] = max(press[list[n]], press[before] + GCD * max(1, steps[before].count or 1))
    end
    impact = press[target] + hit[target]        -- the moment that is really reached
    return { impact = impact, press = press, order = list, target = target, first = first, hit = hit }
end

-- The plan as text, one line per skill. nameOf(step, number) gives the name to show.
function DK.PlanLines(plan, set, nameOf)
    local lines = {}
    for _, i in ipairs(plan.order) do
        local s, notes = set.steps[i], {}
        if i == plan.target then notes[#notes + 1] = "|cFFC832hit target|r" end
        if s.mode == "fixed" and i ~= plan.target and i ~= plan.first then notes[#notes + 1] = "fixed time" end
        if s.mode == "auto" and i ~= plan.target and s.count == 1 then
            local off = plan.press[i] + plan.hit[i] - plan.impact
            if off > 50 then notes[#notes + 1] = "|cFF9900lands " .. Secs(off) .. " late|r"
            elseif off < -50 then notes[#notes + 1] = "lands " .. Secs(-off) .. " early" end
        end
        lines[#lines + 1] = string.format("|cFFFFFF%s|r   %s%s%s", Secs(plan.press[i]), nameOf(s, i),
            s.count > 1 and " x" .. s.count or "", #notes > 0 and "   - " .. table.concat(notes, ", ") or "")
    end
    return lines
end

---------------------------------------------------------------------------
-- Timing text
---------------------------------------------------------------------------
local textUntil = 0

local function ColorFor(delta)
    local a = abs(delta)
    if a <= 75 then return DK.Hex(TEXT_GOOD) elseif a <= 200 then return DK.Hex(TEXT_NEAR) end
    return DK.Hex(TEXT_FAR)
end

local function Signed(ms)
    ms = floor(ms + 0.5)
    return (ms >= 0 and "+" or "-") .. abs(ms)
end

local function ClearText()
    ui.big:SetText("")
    for _, r in ipairs(ui.rows) do r:SetText("") end
end

local StepName

-- "Soul of Flame" -> "SoF", "Incinerate" -> "Inci"
local function Short(name)
    if not name:find(" ") then return name:sub(1, 4) end
    return (name:gsub("(%S)%S*%s*", "%1"))
end
DK.ShortName = Short

local function DrawText()
    local n = 0
    for _, i in ipairs(combo.textOrder) do
        n = n + 1
        ui.rows[n]:SetText(StepName(i) .. "  " .. combo.text[i])
    end
    local ref, parts = combo.hits[combo.target] or combo.impact, {}
    if combo.follow then ref = combo.impact end
    for _, i in ipairs(combo.order) do
        if combo.hits[i] and (combo.follow or i ~= combo.target) then
            local delta = combo.hits[i] - ref
            parts[#parts + 1] = string.format("%s |c%s%s|r", Short(StepName(i)), ColorFor(delta), Signed(delta))
        end
    end
    if #parts > 0 then ui.rows[n + 1]:SetText("|cBBBBBBLanded:|r " .. table.concat(parts, "  ")) end
    textUntil = Now() + DK.sv.textMs
end

local function ShowDelta(i, delta)
    local t = string.format("|c%s%s|r", ColorFor(delta), Signed(delta))
    ui.big:SetText(string.format("|c%s%s ms|r", ColorFor(delta), Signed(delta)))
    if combo.text[i] then
        combo.text[i] = combo.text[i] .. "  " .. t
    else
        combo.text[i] = t
        combo.textOrder[#combo.textOrder + 1] = i
    end
    DrawText()
end

---------------------------------------------------------------------------
-- Running a combo
---------------------------------------------------------------------------
-- impact: absolute time everything should land. follow: the impact belongs to the group leader.
local function NewCombo(impact, plan, follow)
    ClearText()
    local offs = {}
    for i, t in pairs(plan.press) do offs[i] = plan.impact - t end
    combo = {
        impact = impact, offs = offs, order = plan.order, first = plan.first, target = plan.target,
        follow = follow, done = {}, reps = {}, casts = {}, hits = {}, numCasts = 0,
        lastCast = -1e9, text = {}, textOrder = {}, line = setup.line or 1,
    }
    return combo
end

local function CurrentStep()
    for _, i in ipairs(combo.order) do
        if not combo.done[i] then return i end
    end
end

-- First possible press (the global cooldown always wins), and the perfect one.
local function StepTarget(i)
    local ideal = combo.impact - combo.offs[i]
    if (combo.reps[i] or 0) > 0 then ideal = combo.lastCast + GCD end
    return max(ideal, combo.lastCast + GCD), ideal
end

-- For the buff warnings: from the call or the first press until the last skill is pressed.
function ComboRunning(now)
    if not combo or combo.idle then return false end
    local i = CurrentStep()
    if not i then return false end
    -- A skill that is a second overdue: the player is busy with something else, so warn again.
    local due = max(combo.impact - combo.offs[i], (combo.stepAt or -1e9) + GCD)
    if now > due + 1000 then combo.idle = true end
    return not combo.idle
end

-- Start of a combo that is called ahead of time (by key or by the group leader). line: burst 1 or 2.
function DK.StartCalled(impact, follow, line)
    SetLine(line == 2 and 2 or 1)
    local plan = DK.Plan()
    -- I have no second line-up: then the burst I have.
    if not plan and line == 2 then
        SetLine(1)
        plan = DK.Plan()
    end
    if not plan then combo = nil return nil end
    NewCombo(impact, plan, follow)
    local now = Now()
    -- Skills that can no longer land in time are left out.
    for _, i in ipairs(combo.order) do
        if impact - combo.offs[i] < now - 300 then combo.done[i] = true end
    end
    local i = CurrentStep()
    return i and StepTarget(i) or now
end

function DK.MoveImpact(impact)
    if combo then combo.impact = impact end
end

function DK.StopCombo()
    combo = nil
    ClearText()
end

function DK.GetCombo() return combo end

-- When my burst will really land, as far as that can be told now: every press that is still
-- to come before the hit target takes one global cooldown. nil before my first press.
function DK.Landing()
    local c = combo
    if not c or c.numCasts == 0 then return nil end
    local target = c.target
    local hit = c.offs[target]
    if c.casts[target] then return c.casts[target] + hit end
    if c.done[target] then return nil end          -- left out: nothing of mine lands with the group
    local presses = 0
    for _, i in ipairs(c.order) do
        if i == target then break end
        if not c.done[i] then presses = presses + max(1, setup.steps[i].count or 1) - (c.reps[i] or 0) end
    end
    return max(c.impact, c.lastCast + GCD * (presses + 1) + hit)
end

local function StepCast(i, castAt)
    local step = setup.steps[i]
    local playable, ideal = StepTarget(i)
    -- Lined-up skills are judged against the perfect moment, the rest against the first possible one.
    local perfect = step.mode == "auto" and step.count == 1
    local isStart = combo.numCasts == 0 and not combo.follow and not combo.called
    if not isStart then ShowDelta(i, castAt - (perfect and ideal or playable)) end
    combo.casts[i] = combo.casts[i] or castAt
    combo.reps[i] = (combo.reps[i] or 0) + 1
    combo.done[i] = combo.reps[i] >= step.count
    combo.lastCast, combo.lastStep, combo.stepAt = castAt, i, castAt
    combo.numCasts = combo.numCasts + 1
    -- The hit target decides when the burst really lands.
    if i == combo.target and combo.reps[i] == 1 and not combo.follow then
        combo.impact = castAt + DK.HitDelay(step)
    end
    DK.OnLeaderStep(combo)
end

local function StartCombo(plan, castAt)
    NewCombo(castAt + plan.impact, plan, false)
    ui.big:SetText("|c" .. DK.Hex(TEXT_HEAD) .. "BURST|r")
    textUntil = castAt + DK.sv.textMs
    StepCast(plan.first, castAt)
end

local function OnBurstCast(clean, castAt)
    if combo then
        for _, i in ipairs(combo.order) do
            if not combo.done[i] and Matches(clean, setup.steps[i].name) then
                -- Hammering the key inside the same global cooldown is still the same cast.
                if combo.lastStep == i and castAt - combo.lastCast < GCD - 50 then return end
                -- A spammable pressed long before its turn is just filler.
                if setup.steps[i].count > 1 and castAt < StepTarget(i) - 700 then break end
                StepCast(i, castAt)
                return
            end
        end
    end
    local busy = combo and (combo.follow and castAt < combo.impact + 500
        or Matches(clean, setup.steps[combo.first].name) and castAt - (combo.casts[combo.first] or -1e9) < 2 * GCD - 50)
    if not busy then
        local plan = DK.Plan()
        if plan and Matches(clean, setup.steps[plan.first].name) then
            StartCombo(plan, castAt)
            return
        end
    end
    if combo then combo.lastCast = max(combo.lastCast, castAt) end
end

-- No button to light up (gamepad bar, hidden swap icon): show the key as text instead.
local function Cue(where, color, flashOn, now)
    if not WantFlash(where, color, flashOn) then
        ui.big:SetText(KeyText(where))
        textUntil = max(textUntil, now + 200)
    end
end

local function UpdateBurst(now, flashOn)
    if combo then
        local i = CurrentStep()
        if i then
            local t = StepTarget(i)
            local where = Where(setup.steps[i].name)
            -- Other casts push the next possible press back, but only by one cooldown for the deadline:
            -- otherwise a combo would never end while the player keeps fighting.
            local due = max(combo.impact - combo.offs[i], (combo.stepAt or -1e9) + GCD)
            local quick = combo.follow or combo.practice
            if not where or now > min(t, due + GCD) + (quick and 700 or 1500) then
                if where and not quick and not combo.called and combo.numCasts < 2 then
                    -- The first skill was only cast on its own: that was no burst.
                    DK.StopCombo()
                else
                    -- A called burst always runs to its end, also for a leader who presses nothing:
                    -- the group is on its way, and the bars stay until the hit.
                    combo.done[i] = true
                end
            elseif now >= t then
                Cue(where, COLOR_NOW, flashOn, now)
            elseif now >= t - DK.sv.leadMs then
                Cue(where, COLOR_BURST, flashOn, now)
            elseif where.cat ~= GetActiveHotbarCategory() and now >= t - DK.sv.leadMs - 500 then
                Cue(where, COLOR_BURST, flashOn, now)    -- early hint to swap bars
            end
        elseif now > combo.impact + 1500 then            -- wait until every hit has landed
            combo = nil
        end
    end
end

local function OnDamage(_, _, isError, abilityName)
    if isError or not abilityName or abilityName == "" then return end
    local list = damageNames[abilityName]
    if not list then
        list = {}
        local clean = Clean(abilityName)
        for i, s in ipairs(setup.steps) do if Matches(clean, s.name) then list[#list + 1] = i end end
        damageNames[abilityName] = list
    end
    if #list == 0 then return end
    local now = Now()
    for _, i in ipairs(list) do
        local castAt = probes[i]
        if castAt then
            probes[i] = nil
            if now >= castAt and now - castAt <= 12000 then Probe(setup.steps[i], now - castAt) end
        end
    end
    if not combo then return end
    for _, i in ipairs(list) do
        if combo.casts[i] and not combo.hits[i] then
            local step = setup.steps[i]
            local delay = now - combo.casts[i]
            local measured = step.mode == "auto" or i == combo.target or i == combo.first
            if delay >= 0 and (not measured or abs(delay - step.hit) <= 900) then
                if measured then Learn(step, delay) end
                combo.hits[i] = now
                DrawText()
                return
            end
        end
    end
end

---------------------------------------------------------------------------
-- Cast detection
---------------------------------------------------------------------------
local lastStart, pending = -1e9, nil

-- A press during the global cooldown is queued and only goes off when it ends.
local function CastTime(now)
    if pending and pending <= now then lastStart, pending = pending, nil end
    local castAt = max(now, lastStart + GCD)
    if castAt > now then pending = castAt else lastStart = castAt end
    return castAt
end

local function OnSlotUsed(_, slot)
    if slot < FIRST_SLOT or slot > LAST_SLOT then return end
    local cat = GetActiveHotbarCategory()
    if cat ~= BARS[1] and cat ~= BARS[2] then return end
    local castAt = CastTime(Now())
    local clean = Clean(GetSlotName(slot, cat))
    for i, b in ipairs(setup.buffs) do
        if Matches(clean, b.name) then OnBuffCast(i, clean, slot, cat, castAt) end
    end
    -- The skill bars: every burst skill of mine that hits some seconds after the press.
    local delay
    for _, s in ipairs(setup.steps) do
        if not delay and Matches(clean, s.name) then
            local d = DK.HitDelay(s)
            if d >= 2000 then delay = d end
        end
    end
    DK.OnSkillCast(clean, SlotAbilityId(slot, cat), castAt, delay)
    if not DK.sv.burst then return end
    for i, s in ipairs(setup.steps) do
        -- Only skills whose hit time matters for the timing.
        if (s.mode == "auto" or i == setup.target) and Matches(clean, s.name) then probes[i] = castAt end
    end
    OnBurstCast(clean, castAt)
end

---------------------------------------------------------------------------
-- Main loop
---------------------------------------------------------------------------
local function OnUpdate()
    local now = Now()
    DK.SyncLine()
    DK.UpdateGroup(now)
    if DK.moving then
        -- Dragging needs the mouse pointer: ask for it once, as soon as no menu is open any more.
        local scenes = SCENE_MANAGER
        if DK.wantCursor and scenes and scenes.SetInUIMode and not (scenes.IsInUIMode and scenes:IsInUIMode()) then
            DK.wantCursor, DK.gaveCursor = false, true
            scenes:SetInUIMode(true)
        end
        return
    end
    local flashOn = (now * DK.sv.flashHz / 1000) % 1 < 0.6
    UpdatePopup(now)
    local cat = GetActiveHotbarCategory()
    local dead = IsUnitDead("player")
    if (cat == BARS[1] or cat == BARS[2]) and not dead then
        UpdateUptime(now, flashOn)
        UpdateBurst(now, flashOn)      -- after uptime, so burst wins on a shared button
    else                               -- dead, or werewolf, siege, volendrung ...
        HideWarns()
        if dead then
            for _, st in pairs(state) do st.castAt, st.fallbackEnd = nil, nil end      -- buffs are gone
        end
        -- I cannot press any more, but a called burst always runs out: its bar stays until the hit.
        -- A combo I started alone just ends.
        if combo and not ((combo.called or combo.follow) and now <= combo.impact + 1500) then combo = nil end
    end
    if textUntil > 0 and now > textUntil then
        textUntil = 0
        ClearText()
    end
    ApplyFlashes()
end

function DK.SetMoving(on)
    on = on and true or false
    if on == (DK.moving or false) then return end
    if on and IsUnitInCombat("player") then Msg("Not while you are in combat.") return end
    DK.moving, DK.wantCursor = on, on
    ui.moveBar:SetHidden(not on)
    for _, w in ipairs(ui.windows) do
        w:SetMouseEnabled(on)
        w:SetMovable(on)
        w.moveBg:SetHidden(not on)
        w.moveLabel:SetHidden(not on)
    end
    for i, c in ipairs(ui.warn) do
        local l = loc[setup.buffs[i].name]
        local show = on and l and i <= 4
        c:SetHidden(not show)
        c.shownFor = nil
        if show then
            c:SetDimensions(DK.sv.iconSize, DK.sv.iconSize)
            c.placedAt = nil
            c:ClearAnchors()
            c:SetAnchor(CENTER, ui.warnWin, CENTER, (i - 2.5) * (DK.sv.iconSize + 40), -20)
            c.icon:SetTexture(l.icon)
            c.key:SetText(KeyText(l))
        end
    end
    warnsUp = true      -- the icons were shown for dragging: the next frame hides them again
    ApplyFlashes()
    combo, popup, textUntil = nil, nil, 0
    ClearText()
    ui.pop:SetText(on and DK.CALL or "")
    local pop = DK.Tint("Popup", "pop")
    ui.pop:SetColor(pop[1], pop[2], pop[3], 1)
    ui.popSub:SetText("")
    if on then ui.big:SetText("|c" .. DK.Hex(TEXT_GOOD) .. "+12 ms|r") end
    -- Back to the normal camera, if the mouse pointer was only there for dragging.
    local scenes = SCENE_MANAGER
    if not on and DK.gaveCursor and scenes and scenes.IsShowing and scenes:IsShowing("hudui") then scenes:SetInUIMode(false) end
    if not on then DK.gaveCursor = false end
    Msg(on and "Drag the boxes, then click Done (or type /topg move again)." or "Window positions saved.")
end

-- For buttons in the settings menu: the HUD is hidden there, so close the menu first.
function DK.FromMenu(func)
    return function()
        if SCENE_MANAGER and SCENE_MANAGER.ShowBaseScene then SCENE_MANAGER:ShowBaseScene() end
        zo_callLater(func, 500)
    end
end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------
function DK.Test()
    DK.testUntil = Now() + 4000
    local plan = DK.Plan()
    if plan then
        NewCombo(Now() + 1500 + plan.impact, plan, false)
        combo.called, combo.practice = true, true
    end
    local text, color = DK.CallStyle(1)
    DK.Popup(text, "Test", Now() + 1500, color)
    DK.TeamPreview(plan and combo.impact)
    DK.AgonyPreview()
    DK.StunPreview()
    DK.FramesPreview()
    DK.AreaPreview()
    DK.AimPreview()
    DK.SynergyPreview()
    DK.SkillsPreview()
    if plan or next(loc) then Msg("Test: buff warnings for 4 s and a practice burst. Press each skill when its key flashes green.")
    else Msg("|cFF9900Nothing to test yet:|r none of the skills in your setup are on your bars. Type /topg plan to choose them.") end
end

function DK.ResetLearned()
    setup.samples = {}
    Msg("Measured hit times cleared.")
end

function StepName(i)
    local name = setup.steps[i].name
    return loc[name] and loc[name].name or name
end

-- Skills of the active setup: on the bars / configured but missing.
local function Found(list)
    local found, missing = {}, {}
    for _, e in ipairs(list) do
        if e.name ~= "" and e.on ~= false then
            if loc[e.name] then found[#found + 1] = loc[e.name].name else missing[#missing + 1] = e.name end
        end
    end
    return found, missing
end

-- What the addon is doing right now, for the top of the settings menu.
function DK.Summary()
    local buffs, noBuffs = Found(setup.buffs)
    local steps, noSteps = Found(setup.steps)
    local lines = { "Setup: |cFFFFFF" .. setup.name .. "|r"
        .. (setup.crewChar and "  (sent by your burst leader - your changes here are replaced when they share again)" or "") }
    if #buffs + #steps + #noBuffs + #noSteps == 0 then
        lines[#lines + 1] = "|cFF9900Nothing is set up yet.|r Press \"Open combo planner\" below and click the skills on your bars."
    else
        lines[#lines + 1] = "Buff warnings: " .. (not DK.sv.uptime and "turned off" or #buffs > 0 and "|cFFFFFF" .. table.concat(buffs, ", ") .. "|r" or "none")
        local plan = DK.Plan()
        if plan then
            steps = {}
            for _, i in ipairs(plan.order) do steps[#steps + 1] = StepName(i) end      -- in press order
        end
        lines[#lines + 1] = "Burst combo: " .. (not DK.sv.burst and "turned off" or plan and "|cFFFFFF" .. table.concat(steps, " > ")
            .. "|r, lands " .. Secs(plan.impact) .. " after the first press" or "none")
        for _, n in ipairs(noSteps) do noBuffs[#noBuffs + 1] = n end
        if #noBuffs > 0 then lines[#lines + 1] = "|cFF9900Not on your bars: " .. table.concat(noBuffs, ", ") .. "|r" end
    end
    lines[#lines + 1] = DK.GroupStatus()
    local hint = DK.LeaderHint()
    if hint then lines[#lines + 1] = "|cFF9900" .. hint .. "|r" end
    return table.concat(lines, "\n")
end

-- The other addons this one uses, and whether they are there. For the settings menu and /topg status.
function DK.Libraries()
    local function Line(name, loaded, what)
        return name .. ": " .. (loaded and "|c33FF33installed|r" or "|cFF9900missing|r") .. " - " .. what
    end
    return table.concat({
        "Addons this one needs (get them from esoui.com or with Minion). The game lists them under Add-Ons as well:",
        Line("LibAddonMenu-2.0", LibAddonMenu2 ~= nil, "this menu"),
        Line("LibGroupBroadcast", LibGroupBroadcast ~= nil, "everything in a group: burst calls, crew plans, ultimates, combo bars"),
        Line("LibDebugLogger", LibDebugLogger ~= nil, "used by LibGroupBroadcast"),
        Line("SuperStar", type(SuperStar) == "table" and SuperStar.fetchShareLink ~= nil, "the group builds window"),
    }, "\n")
end

-- The burst combo in press order, for the settings menu.
function DK.PlanText()
    local plan = DK.Plan()
    if not plan then return "|cFF9900No burst skill on your bars yet.|r Open the combo planner (/topg plan), click a skill on your bars and put it in the combo." end
    local lines = DK.PlanLines(plan, setup, function(_, i) return StepName(i) end)
    table.insert(lines, 1, "Press order (time after your first skill):")
    lines[#lines + 1] = "Everything lands |cFFFFFF" .. Secs(plan.impact) .. "|r after the first press."
    local measured, waiting = {}, {}
    for _, i in ipairs(plan.order) do
        local s = setup.steps[i]
        if s.mode == "auto" or i == plan.target then
            local hit, learned, count = DK.HitDelay(s)
            if learned then measured[#measured + 1] = string.format("%s %.2f s", StepName(i), hit / 1000)
            elseif DK.sv.autoLearn then waiting[#waiting + 1] = string.format("%s (%d of 3 hits)", StepName(i), count) end
        end
    end
    if #measured > 0 then lines[#lines + 1] = "Measured hit times in use: " .. table.concat(measured, ", ") end
    if #waiting > 0 then lines[#lines + 1] = "Still using the setting: " .. table.concat(waiting, ", ") end
    return table.concat(lines, "\n")
end

function DK.Status()
    DK.Rescan()
    Msg("Setup: |cFFFFFF" .. setup.name .. "|r")
    for i, b in ipairs(setup.buffs) do
        if b.name ~= "" then
            local l = loc[b.name]
            Msg(string.format("Buff %s: %s%s", b.name, l and "|c33FF33on bar|r" or "|cFF9900NOT ON BARS|r",
                l and DK.Remaining(i, Now()) == nil and "  |cFFCC00(no timer seen yet - cast it once)|r" or ""))
        end
    end
    local plan = DK.Plan()
    for i, s in ipairs(setup.steps) do
        if s.name ~= "" and not loc[s.name] then Msg("Burst " .. s.name .. ": |cFF9900NOT ON BARS|r") end
    end
    if plan then
        for n, i in ipairs(plan.order) do
            local hit, learned, count = DK.HitDelay(setup.steps[i])
            Msg(string.format("%d. %s - press at %d ms, hits %d ms later (%s)%s", n, StepName(i), plan.press[i], hit,
                learned and "measured" or "setting, " .. count .. "/3 measured", i == plan.target and " |cFFC832<- hit target|r" or ""))
        end
        Msg("Everything lands " .. floor(plan.impact) .. " ms after the first skill.")
    end
    Msg(DK.GroupStatus())
    for line in DK.Libraries():gmatch("[^\n]+") do Msg(line) end
end

local function Slash(arg)
    local cmd, rest = (arg or ""):match("^%s*(%S*)%s*(.-)%s*$")
    cmd = zo_strlower(cmd or "")
    if cmd == "test" then DK.Test()
    elseif cmd == "" and DK.panel and LibAddonMenu2 and LibAddonMenu2.OpenToPanel then LibAddonMenu2:OpenToPanel(DK.panel)
    elseif cmd == "move" then DK.SetMoving(not DK.moving)
    elseif cmd == "reset" then DK.ResetLearned()
    elseif cmd == "status" then DK.Status()
    elseif cmd == "call" then DK.CallBurst(rest == "2" and 2 or 1)
    elseif cmd == "lead" then DK.ClaimLead()
    elseif cmd == "leader" or cmd == "crown" then DK.SetLeader(cmd == "crown" and "crown" or rest)
    elseif cmd == "grouptest" then DK.GroupTest(rest == "2" and 2 or 1)
    elseif cmd == "builds" then DK.ShowBuilds()
    elseif cmd == "plan" then DK.ShowPlanner()
    elseif cmd == "bars" then DK.SetUpBars()
    elseif cmd == "check" or cmd == "agony" then DK.AgonyDebug()
    elseif cmd == "dump" then DK.DumpEffects()
    elseif cmd == "update" then DK.OpenUpdate()
    elseif cmd == "solo" then DK.ToggleSolo()
    elseif cmd == "stack" then DK.ToggleStack()
    elseif cmd == "aim" then DK.ToggleAim()
    elseif cmd == "presets" or cmd == "preset" then DK.ShowPresets()
    elseif cmd == "mine" then DK.BackToMine()
    elseif cmd == "crew" and rest == "load" then DK.LoadCrew()
    elseif cmd == "crew" and rest == "share" then DK.ShareCrew()
    elseif cmd == "crew" and rest == "off" then DK.LeaveCrewPlan()
    elseif cmd == "crew" and rest:match("^add%s") then DK.AddCrew(rest:sub(5))
    else
        Msg("/topg opens the settings, /topg plan the combo planner (skills and timings). Also: /topg status, test, move, check (lists in the chat why a warning or a bar did not come), dump (saves every effect on you and your group for a bug report), update (opens the download page), solo (the lists also while you are alone), stack (leader: the stack ring on or off), aim (leader: the aim beam where you look on or off), reset (forget measured hit times)")
        Msg("Group: /topg lead (I am the burst leader), /topg crown (give the lead back), /topg call (burst 1), /topg call 2 (burst 2), /topg grouptest, /topg grouptest 2, /topg builds")
        Msg("Group presets: /topg presets (leader: set up this addon for every member and send it), /topg mine (back to my own settings)")
        Msg("Crew plan: /topg plan (leader: plan everyone), /topg crew load, /topg crew add @name, /topg crew share, /topg crew off (back to my own setup), /topg bars (set up my bars as the leader planned)")
    end
end

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
-- Call after changing the setup.
function DK.Reload()
    setup = DK.sv.setups[DK.SetupIndex()]
    combo, probes, far = nil, {}, {}
    for i = 1, DK.MAX_BUFFS do state[i] = {} end
    DK.Rescan()
end

-- Say what is missing instead of silently doing nothing. The skill hint comes once per character.
local greeted = false
local function Greet()
    if not LibAddonMenu2 then Msg("|cFF9900The settings menu needs the addon LibAddonMenu-2.0.|r Install it, then type /topg.") end
    local told, char = DK.sv.told or {}, GetCurrentCharacterId()
    DK.sv.told = told
    if setup.crewChar then
        Msg("You are on your burst leader's crew plan. Type |cFFC832/topg crew off|r to go back to your own setup.")
    end
    if next(loc) == nil and not told[char] then
        told[char] = true
        Msg("None of the skills in your setup \"" .. setup.name .. "\" are on your bars. Type |cFFC832/topg plan|r to set up your skills"
            .. (IsUnitGrouped("player") and ", or let your burst leader send you a plan." or "."))
    end
end

-- The buff warnings of `from` whose skills are on my bars, copied into `to`.
local function TakeBuffs(to, from)
    local n = 0
    for _, b in ipairs(from and from.buffs or {}) do
        if b.name ~= "" and Locate(b.name) and n < DK.MAX_BUFFS then
            n = n + 1
            to.buffs[n] = ZO_DeepTableCopy(b)
        end
    end
    return to
end

-- A new setup of this character's own, named after it. The setup it used before stays as it is;
-- only the buff warnings that fit this character's bars are taken along.
function DK.NewCharSetup()
    local sv = DK.sv
    local base, name, n = zo_strformat("<<1>>", GetUnitName("player")), nil, 1
    local function Taken(text)
        for _, s in ipairs(sv.setups) do if s.name == text then return true end end
        return false
    end
    name = base
    while Taken(name) do
        n = n + 1
        name = base .. " " .. n
    end
    local index = #sv.setups + 1
    sv.setups[index] = TakeBuffs(DK.NewSetup(name), setup)
    sv.charSetup[GetCurrentCharacterId()] = index
    DK.Reload()
    if DK.RefreshSettings then DK.RefreshSettings() end
    return sv.setups[index]
end

-- A character seen for the first time. Setup 1 is used only if its burst combo fits the bars; otherwise
-- the character gets an empty setup of its own, so that picking skills here never changes the setup
-- of another character. (One shared buff skill, like a heal over time, is not a reason to share a setup.)
local function FirstVisit()
    local sv, char = DK.sv, GetCurrentCharacterId()
    if sv.charSetup[char] or #DK.SlottedNames() == 0 then return end
    local one, empty, steps, stepOn, buffOn = sv.setups[1], true, 0, false, false
    for _, b in ipairs(one.buffs) do
        if b.name ~= "" then
            empty = false
            if Locate(b.name) then buffOn = true end
        end
    end
    for _, s in ipairs(one.steps) do
        if s.name ~= "" then
            empty, steps = false, steps + 1
            if Locate(s.name) then stepOn = true end
        end
    end
    local fits = empty or stepOn or (steps == 0 and buffOn)
    if fits then
        sv.charSetup[char] = 1
    elseif sv.fresh and #sv.setups == 1 then
        sv.setups[1] = TakeBuffs(DK.NewSetup("My setup"), one)     -- the untouched example does not fit this character
        sv.charSetup[char] = 1
    else
        local new = DK.NewCharSetup()
        Msg("New empty setup \"" .. new.name .. "\" for this character, because the burst combo of \""
            .. one.name .. "\" is not on your bars. Type |cFFC832/topg plan|r to set up your skills, or |cFFC832/topg|r to choose another setup.")
        sv.told = sv.told or {}
        sv.told[char] = true
    end
    sv.fresh = nil
    DK.Reload()
    if DK.RefreshSettings then DK.RefreshSettings() end
end

local function OnActivated()
    DK.worldsUntil = Now() + 10000
    DK.Forget3D()
    FirstVisit()
    DK.Rescan()
    DK.RestoreLeader()
    DK.AskLeader()
    DK.ApplyGameFrames()
    if not greeted then
        greeted = true
        zo_callLater(Greet, 4000)
    end
end

-- The windows that hold what is drawn in the 3D world (beams, rings, frames). A picture in such a
-- window is placed relative to the window's own place in the world. After a loading screen - a
-- respawn somewhere else, another instance - the game moves the ground that all of this is measured
-- from, and HarvestMap and RdK Group Tool both put their window back in place after each one.
-- This addon did not, and its beams were gone until /reloadui. So every one of these windows is
-- put back to the zero point, has its 3D space and is shown: on every frame for ten seconds after
-- a loading screen, and twice a second at all other times in case the game moved them without one.
DK.worlds = {}
DK.worldsUntil = 0
local worldsAt = -1e9
function DK.NewWorld(name)
    local w = WINDOW_MANAGER:CreateTopLevelWindow(name)
    w:Create3DRenderSpace()
    DK.worlds[#DK.worlds + 1] = w
    return w
end

function DK.KeepWorlds(now)
    if now > DK.worldsUntil and now - worldsAt < 500 then return end
    worldsAt = now
    for _, w in ipairs(DK.worlds) do
        if not w:Has3DRenderSpace() then w:Create3DRenderSpace() DK.Forget3D() end
        w:Set3DRenderSpaceOrigin(0, 0, 0)
        w:SetHidden(false)
    end
end

-- The time everyone gets to get ready after a call, for burst 1 or 2. Burst 2 starts out with the
-- time of burst 1.
function DK.LeadIn(line)
    if line == 2 then return DK.sv.leadIn2 or DK.sv.leadIn end
    return DK.sv.leadIn
end

-- Up to 2.20.0 one number said how long an area frame stays, with 0 for "as long as the skill lasts".
function DK.OldAreaTime()
    local old = DK.sv.areaSecs
    if old == nil then return end
    if old > 0 then DK.sv.areaSkillTime, DK.sv.areaFixed = false, old end
    DK.sv.areaSecs = nil
end

local function OnLoaded(_, addon)
    if addon ~= DK.addon then return end
    EM:UnregisterForEvent(DK.name, EVENT_ADD_ON_LOADED)
    DK.sv = ZO_SavedVars:NewAccountWide("DKPerfect_SV", 1, nil, DK.defaults)
    DK.OldAreaTime()
    for group, c in pairs(DK.sv.colors or {}) do
        if COLOR_GROUPS[group] and type(c) == "table" and c[1] and c[2] and c[3] then DK.SetColor(group, c[1], c[2], c[3]) end
    end
    PaintTints()
    if not DK.sv.setups then
        DK.sv.fresh = DK.sv.names == nil        -- not an update from version 1
        DK.sv.setups = { FirstSetup(DK.sv) }
    end
    DK.Reload()
    BuildUI()
    DK.BuildTeam()
    DK.BuildAgony()
    DK.BuildStun()
    DK.BuildFrames()
    DK.BuildArea()
    DK.BuildAim()
    DK.BuildSynergy()
    DK.BuildSkills()
    DK.InitGroup()
    if DK.BuildSettings then DK.BuildSettings() end

    EM:RegisterForEvent(DK.name, EVENT_ACTION_SLOT_ABILITY_USED, OnSlotUsed)
    EM:RegisterForEvent(DK.name, EVENT_PLAYER_ACTIVATED, OnActivated)
    EM:RegisterForEvent(DK.name, EVENT_PLAYER_COMBAT_STATE, function(_, inCombat)
        if inCombat and DK.moving then DK.SetMoving(false) end      -- never fight with the addon paused
    end)
    -- The bars changed: find the skills again, and show the new bars in the planner if it is open.
    local function OnBars()
        DK.Rescan()
        if DK.RefreshPlanner then DK.RefreshPlanner() end
    end
    EM:RegisterForEvent(DK.name, EVENT_ACTION_SLOT_UPDATED, OnBars)
    EM:RegisterForEvent(DK.name, EVENT_ACTION_SLOTS_ALL_HOTBARS_UPDATED, OnBars)

    EM:RegisterForEvent(DK.name, EVENT_EFFECT_CHANGED, OnEffectChanged)
    -- Only my own casts: an ally's copy of the same buff must not hide my warning.
    EM:AddFilterForEvent(DK.name, EVENT_EFFECT_CHANGED, REGISTER_FILTER_UNIT_TAG, "player",
        REGISTER_FILTER_SOURCE_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_PLAYER)

    for _, result in ipairs({ ACTION_RESULT_DAMAGE, ACTION_RESULT_CRITICAL_DAMAGE,
                              ACTION_RESULT_BLOCKED_DAMAGE, ACTION_RESULT_DAMAGE_SHIELDED }) do
        local id = DK.name .. "Hit" .. result
        EM:RegisterForEvent(id, EVENT_COMBAT_EVENT, OnDamage)
        EM:AddFilterForEvent(id, EVENT_COMBAT_EVENT,
            REGISTER_FILTER_COMBAT_RESULT, result,
            REGISTER_FILTER_SOURCE_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_PLAYER)
    end

    EM:RegisterForUpdate(DK.name, 0, OnUpdate)
    SLASH_COMMANDS["/dkp"] = Slash
    SLASH_COMMANDS["/topg"] = Slash
end

ZO_CreateStringId("SI_BINDING_NAME_DKP_CALL_BURST", "Call group burst (countdown)")
ZO_CreateStringId("SI_BINDING_NAME_DKP_CALL_BURST2", "Call group burst 2 (the second line-up)")
ZO_CreateStringId("SI_BINDING_NAME_DKP_SOLO_LISTS", "Show or hide the lists while alone")
ZO_CreateStringId("SI_BINDING_NAME_DKP_STACK_RING", "Stack ring around me on or off (burst leader)")
EM:RegisterForEvent(DK.name, EVENT_ADD_ON_LOADED, OnLoaded)
