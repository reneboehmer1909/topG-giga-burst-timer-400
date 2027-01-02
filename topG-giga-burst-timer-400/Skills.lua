-- Skill bars: a bar for every skill that hits some seconds after it was pressed (Incinerate, Soul of
-- Flame ...), for me and for every member whose addon tells. The bar appears with the press and runs
-- out at the moment of the hit. It has nothing to do with a burst call or a running combo: it is
-- there whenever somebody uses such a skill, so that everyone can place their own skills in between.
-- RdK Group Tool has a list like this (its "Detonation / Shalk Tracker"); this one is built on what
-- each player's own addon knows: the press, and the time this skill takes to hit (measured in the
-- player's own fights, see DK.HitDelay). A full bar stands for the same time as a full combo bar, so
-- bars of the same length hit together.
local DK = DKPerfect
local WM = WINDOW_MANAGER
local max, min = math.max, math.min

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local PROTOCOL_ID, PROTOCOL_NAME = 495, "DKPerfectSkills"
local ROWS, ROW_H = 12, 20
local NAME_W, SKILL_W, BAR_W = 120, 48, 170
local SPAN = 6000           -- a full bar stands for this many ms (the same as the combo bars)
local HOLD = 400            -- a bar stays this long after its hit, with the text "hit"
local LONGEST = 10230       -- the longest time a message can tell, ms

-- Skills that get a bar also when they are not part of my burst combo, each with a switch of its own.
-- name: as the English game has it, in small letters. ms: from the press to the hit, measured in the
-- game on 2027-01-02. id: the ability's number where it is known, for game clients in other languages.
-- The place in this list is what the group is told: only ever add at the end.
local KNOWN = {
    { name = "incinerate", label = "Inci", ms = 5600, key = "skillInc" },
    { name = "soul of flame", label = "SoF", ms = 4450, key = "skillSof", id = 32792 },
}
local OTHER_KEY = "skillOther"      -- every other burst skill with a delay
local GOLD, GREEN, WHITE = DK.Tint("Skills", "warn"), DK.Tint("Skills", "good"), { 0.85, 0.85, 0.85 }
local COLORS = { GOLD, GREEN }      -- by place in KNOWN

local protocol              -- nil if LibGroupBroadcast is missing
local mine = {}             -- my running skills: { id, kind, hit, told }
local team = {}             -- name -> the same list for a member
local news = false          -- I pressed one and the group does not know yet
local queued                -- my message is waiting to go out: { since, entry }
local preview               -- /topg test: sample rows until this time
local rows = {}
local shown = 0

local Hide, Text, Size, Color, Fill = DK.Hide, DK.Text, DK.Size, DK.Color, DK.Fill

---------------------------------------------------------------------------
-- My own skills
---------------------------------------------------------------------------
local localNames = {}
local function LocalName(k)
    local name = localNames[k]
    if name == nil then
        name = k.id and zo_strlower(zo_strformat("<<1>>", GetAbilityName(k.id) or "")) or ""
        localNames[k] = name
    end
    return name
end

-- Which entry of KNOWN this skill is, or 0.
local function KindOf(clean, id)
    for kind, k in ipairs(KNOWN) do
        if clean:find(k.name, 1, true) or (k.id and (id == k.id or (LocalName(k) ~= "" and clean == LocalName(k)))) then return kind end
    end
    return 0
end

-- Called by Core when I press a skill. clean: its name in small letters; delay: ms until it hits if
-- it is one of my burst skills with a delay, else nil.
function DK.OnSkillCast(clean, id, castAt, delay)
    if not id or id <= 0 or not clean or clean == "" then return end
    local kind = KindOf(clean, id)
    if kind > 0 then delay = delay or KNOWN[kind].ms end
    if not delay then return end
    local e
    for i = 1, #mine do
        if mine[i].id == id then e = mine[i] end
    end
    if not e then
        e = {}
        mine[#mine + 1] = e
    end
    e.id, e.kind, e.hit, e.told = id, kind, castAt + min(delay, LONGEST), false
    news = true
end

---------------------------------------------------------------------------
-- Telling the group
---------------------------------------------------------------------------
-- One tiny message for one skill: which one, and the time left until it hits. It is kept this small
-- so that it fits into the same broadcast as my status and the aim beam (32 bytes for all of them).
-- Two skills pressed shortly after each other are told one after the other.
local out = {}      -- LibGroupBroadcast packs a message at once and does not keep the table
local function Send(now)
    -- The one that hits first goes first.
    local e
    for i = 1, #mine do
        local m = mine[i]
        if not m.told and m.hit - now > 100 and (not e or m.hit < e.hit) then e = m end
    end
    if not e then return nil end
    out.kind, out.id, out.left = e.kind, e.id, max(10, e.hit - now - GetLatency())
    return protocol:Send(out) and e or nil
end

local function UpdateSending(now)
    if queued and (DK.sentNow or now - queued.since > 3000) then
        -- It has gone out (or never will): the next one, if there is one, can follow.
        queued.entry.told = true
        queued = nil
    end
    if not (news or queued) then return end
    if not protocol or not DK.grouped or not DK.sv.teamShare or (protocol.IsEnabled and not protocol:IsEnabled()) then
        news, queued = false, nil
        for i = 1, #mine do mine[i].told = true end
        return
    end
    -- "Time left" has to be right at the moment the message really goes out: while it waits it is
    -- written again in every frame, like the burst call.
    local e = Send(now)
    if e then
        if not queued or queued.entry ~= e then queued = { since = now, entry = e } end
        DK.rewrite = true
    else
        queued, news = nil, false
    end
end

local function OnData(tag, data)
    if AreUnitsEqual(tag, "player") or data.id <= 0 or data.left <= 0 then return end
    local name, now = GetUnitDisplayName(tag), GetGameTimeMilliseconds()
    local list = team[name]
    if not list then
        list = {}
        team[name] = list
    end
    local e
    for i = 1, #list do
        if list[i].id == data.id then e = list[i] end
    end
    if not e then
        e = {}
        list[#list + 1] = e
    end
    e.id, e.kind, e.hit = data.id, data.kind, now + data.left
end
DK.OnSkillsData = OnData

function DK.InitSkills(LGB, handler)
    local p = handler:DeclareProtocol(PROTOCOL_ID, PROTOCOL_NAME)
    p:AddField(LGB.CreateNumericField("kind", { minValue = 0, maxValue = 3, trimValues = true }))
    p:AddField(LGB.CreateNumericField("id", { minValue = 0, maxValue = 1048575, trimValues = true }))
    p:AddField(LGB.CreateNumericField("left", { minValue = 0, maxValue = LONGEST, precision = 10, trimValues = true }))
    p:OnData(OnData)
    assert(p:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = true }), "skills protocol not accepted")
    protocol = p
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------
function DK.BuildSkills()
    local w = NAME_W + SKILL_W + BAR_W + 70
    local win = DK.NewWindow("Skills", w, ROWS * ROW_H, "skillsX", "skillsY")
    DK.MoveLabel(win, "Group skill bars")
    for i = 1, ROWS do
        local row = WM:CreateControl(nil, win, CT_CONTROL)
        row:SetDimensions(w, ROW_H)
        row:SetAnchor(TOPLEFT, win, TOPLEFT, 4, (i - 1) * ROW_H)
        row:SetHidden(true)
        local name = DK.NewLabel(row, 15, NAME_W, ROW_H, TEXT_ALIGN_RIGHT)
        name:SetAnchor(LEFT, row, LEFT, 0, 0)
        name:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        local skill = DK.NewLabel(row, 15, SKILL_W, ROW_H, TEXT_ALIGN_LEFT)
        skill:SetAnchor(LEFT, row, LEFT, NAME_W + 6, 0)
        skill:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
        local fill = WM:CreateControl(nil, row, CT_BACKDROP)
        fill:SetDimensions(BAR_W, ROW_H - 8)
        fill:SetEdgeTexture("", 1, 1, 1)
        fill:SetAnchor(LEFT, row, LEFT, NAME_W + SKILL_W + 10, 0)
        local text = DK.NewLabel(row, 15, 50, ROW_H, TEXT_ALIGN_LEFT)
        text:SetAnchor(LEFT, row, LEFT, NAME_W + SKILL_W + BAR_W + 16, 0)
        rows[i] = { row = row, name = name, skill = skill, fill = fill, text = text }
    end
    DK.ui.skillRows = rows
end

-- The short name of a skill: "Soul of Flame" -> "SoF", "Incinerate" -> "Inci".
local labels = {}
local function Label(e)
    local known = KNOWN[e.kind]
    if known then return known.label end
    local label = labels[e.id]
    if not label then
        local name = zo_strformat("<<1>>", GetAbilityName(e.id) or "")
        label = name ~= "" and DK.ShortName(name) or "?"
        labels[e.id] = label
    end
    return label
end

local function Wanted(kind)
    local known = KNOWN[kind]
    return DK.sv[known and known.key or OTHER_KEY]
end

-- Forgets the skills that have hit. Gives back whether any is left.
local function Prune(list, now)
    for i = #list, 1, -1 do
        if now > list[i].hit + HOLD then table.remove(list, i) end
    end
    return list[1] ~= nil
end

local count = 0
local function Add(name, list, now)
    for i = 1, #list do
        local e = list[i]
        if count < ROWS and Wanted(e.kind) then
            count = count + 1
            local r = rows[count]
            local left = e.hit - now
            local c = COLORS[e.kind] or WHITE
            Text(r.name, name)
            Text(r.skill, Label(e))
            Color(r.skill, c[1], c[2], c[3], 1)
            Size(r.fill, max(1, BAR_W * min(1, max(0, left) / SPAN)), ROW_H - 8)
            Fill(r.fill, c[1], c[2], c[3], 0.85)
            Text(r.text, left <= 0 and "hit" or string.format("%.1f", left / 1000))
            Color(r.text, c[1], c[2], c[3], 1)
            Hide(r.row, false)
        end
    end
end

local samples
local function Draw(now)
    count = 0
    if DK.sv.skillBars and not DK.moving then
        if preview then
            Add("You", samples[1], now)
            Add("Member 2", samples[2], now)
            Add("Member 3", samples[3], now)
        else
            if DK.grouped or DK.sv.soloShow then Add("You", mine, now) end
            if next(team) then
                local list, members = DK.Roster(now)
                for i = 1, members do
                    local p = list[i]
                    local theirs = not p.me and team[p.name]
                    if theirs then Add(p.short, theirs, now) end
                end
            end
        end
    end
    for i = count + 1, ROWS do Hide(rows[i].row, true) end
    shown = count
end

-- /topg test: what the rows look like.
function DK.SkillsPreview()
    local now = GetGameTimeMilliseconds()
    preview = now + 4000
    samples = {
        { { id = 0, kind = 1, hit = now + 3600 }, { id = 0, kind = 2, hit = now + 2400 } },
        { { id = 0, kind = 1, hit = now + 3600 } },
        { { id = 0, kind = 2, hit = now + 1200 } },
    }
end

function DK.UpdateSkills(now)
    if preview and now > preview then preview, samples = nil, nil end
    UpdateSending(now)
    local running = Prune(mine, now)
    if next(team) then
        if not DK.grouped then team = {}
        else
            for name, list in pairs(team) do
                if not Prune(list, now) then team[name] = nil end
            end
        end
    end
    -- Nothing runs and nothing is on screen: that is most of the time.
    if shown == 0 and not preview and not running and next(team) == nil then return end
    Draw(now)
end
