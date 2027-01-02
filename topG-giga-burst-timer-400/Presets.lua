-- Group presets: the burst leader makes presets of this addon's settings, gives each member one and
-- sends them. The member's addon takes them over, so nobody has to set the addon up themselves.
-- A preset holds every setting of the settings panel: Settings.lua names each of its controls here
-- (DK.ShareControl), and reading, changing and applying a setting goes through that control.
-- The message rides on the group builds protocol (500) as kind 2, so it needs no protocol of its own.
local DK = DKPerfect
local floor, min, max, abs = math.floor, math.min, math.max, math.abs

local REQUEST, SETTINGS = 0, 2          -- kinds of protocol 500
local ACK_PART = 31                     -- a request with part and parts 31 is the answer to settings
local FORMAT = 2                        -- a build starts with 1
local WORDS_PER_PART, MAX_PARTS = 6, 31
local APPLIED, DECLINED = 1, 2
local ANSWER_MS, TRIES = 9000, 4
local NAME_CHARS = 20
local T_BOOL, T_NUMBER, T_CHOICE, T_COLOR, T_TEXT = 0, 1, 2, 3, 4
local KIND = { checkbox = T_BOOL, slider = T_NUMBER, dropdown = T_CHOICE, colorpicker = T_COLOR, editbox = T_TEXT }
local NOTHING = -1                      -- a member who gets no preset

local shared, byKey, byHash = {}, {}, {}
local picked                            -- id of the preset that is open in the panel
local jobs = {}                         -- settings on their way: { id, preset, names = { @name = true }, words, sum, last, tries, deadline }
local state = {}                        -- @name -> text for the panel
local boxes = {}                        -- sender:id -> parts that arrived
local done = {}                         -- sender:id -> the last complete message: { parts, count, sum, code, acked }
local lost = {}                         -- settings that could not get a number of their own (see DK.ShareControl)
local pending                           -- settings that wait for the end of my combo
local known, due, nextLook = {}, {}, 0  -- who is in my group, and who joined and gets their preset
local alone = false                     -- everything here was emptied after I left the group
local nextId = 0

local function Me() return GetUnitDisplayName("player") end
local function Changed() if DK.RefreshPresets then DK.RefreshPresets() end end

---------------------------------------------------------------------------
-- The settings a preset holds
---------------------------------------------------------------------------
-- A setting travels as a number made from its key, so the list may grow and change its order.
local function Hash(key)
    local h = 7
    for i = 1, #key do h = (h * 31 + key:byte(i)) % 65521 end
    return h
end

-- Called by Settings.lua for every control that is a setting. section: the submenu it is in.
-- follows: { unset, reset } for a setting that follows another one until it is set.
function DK.ShareControl(key, ctl, section, follows)
    local kind, hash = KIND[ctl.type], Hash(key)
    if kind == nil or byKey[key] or byHash[hash] then
        lost[#lost + 1] = key       -- a test makes sure this stays empty
        return
    end
    local e, d = { key = key, ctl = ctl, kind = kind, hash = hash, section = section }, ctl.default
    if kind == T_COLOR then e.def = { d.r, d.g, d.b }
    elseif kind == T_BOOL then e.def = d and true or false
    elseif kind == T_TEXT then e.def = d or ""
    else e.def = d end
    if follows then e.unset, e.reset = follows.unset, follows.reset end
    shared[#shared + 1], byKey[key], byHash[hash] = e, e, e
    return e
end
function DK.Shared() return shared, lost end

local function Same(e, a, b)
    if e.kind == T_COLOR then return abs(a[1] - b[1]) < 0.01 and abs(a[2] - b[2]) < 0.01 and abs(a[3] - b[3]) < 0.01 end
    if e.kind == T_NUMBER then return abs(a - b) < 0.0001 end
    return a == b
end

-- A value this setting can have, or nil.
local function Clean(e, v)
    local c = e.ctl
    if e.kind == T_BOOL then
        if type(v) == "boolean" then return v end
    elseif e.kind == T_NUMBER then
        if type(v) == "number" then return max(c.min, min(c.max, v)) end
    elseif e.kind == T_CHOICE then
        for _, x in ipairs(c.choicesValues or c.choices) do if x == v then return v end end
    elseif e.kind == T_COLOR then
        if type(v) == "table" and type(v[1]) == "number" and type(v[2]) == "number" and type(v[3]) == "number" then
            return { max(0, min(1, v[1])), max(0, min(1, v[2])), max(0, min(1, v[3])) }
        end
    elseif type(v) == "string" then
        return v:sub(1, 31)
    end
end

-- My own setting, through the control of my settings panel.
local function Read(e)
    if e.unset and e.unset() then return e.def end     -- it follows another setting: that is its standard
    if e.kind == T_COLOR then
        local r, g, b = e.ctl.getFunc()
        return Clean(e, { r, g, b })
    end
    local v = e.ctl.getFunc()
    if e.kind == T_BOOL then return v and true or false end
    return Clean(e, v)
end
local function Write(e, v)
    if e.reset and Same(e, v, e.def) then e.reset()
    elseif e.kind == T_COLOR then e.ctl.setFunc(v[1], v[2], v[3])
    else e.ctl.setFunc(v) end
end

-- My settings as a preset holds them: only what differs from the standard.
function DK.CaptureSettings()
    local values = {}
    for _, e in ipairs(shared) do
        local v = Read(e)
        if v ~= nil and not Same(e, v, e.def) then values[e.key] = v end
    end
    return values
end

-- Every setting becomes what the preset says, and the standard where it says nothing.
local function Apply(values)
    for _, e in ipairs(shared) do
        local v = values[e.key]
        if v ~= nil then v = Clean(e, v) end
        if v == nil then v = e.def end
        Write(e, v)
    end
    if DK.RefreshSettings then DK.RefreshSettings() end
end

-- Settings from the leader (or a preset I try on myself). My own are kept the first time.
function DK.TakeSettings(values, from, name)
    local sv = DK.sv
    sv.mine = sv.mine or { values = DK.CaptureSettings() }
    sv.mine.from, sv.mine.preset = from, name
    Apply(values)
    Changed()
end

function DK.HasOwnSettings() return DK.sv.mine ~= nil end

-- /topg mine and the button: my own settings, as they were before the leader's.
function DK.BackToMine()
    local mine = DK.sv.mine
    if not mine then DK.Notice("These are your own settings already.") return end
    DK.sv.mine = nil
    Apply(mine.values)
    DK.Notice("Back to your own settings.")
    Changed()
end

---------------------------------------------------------------------------
-- Presets (leader)
---------------------------------------------------------------------------
local function ById(id)
    for i, p in ipairs(DK.sv.presets) do if p.id == id then return p, i end end
end

local function CleanName(text)
    text = tostring(text or ""):gsub("[^\32-\126]", ""):gsub("|", ""):gsub("^%s+", ""):gsub("%s+$", "")
    return text:sub(1, NAME_CHARS)
end

-- The preset that is open in the panel. create: make the first one if there is none yet.
function DK.Preset(create)
    local p = ById(picked) or DK.sv.presets[1]
    if not p and create then p = DK.NewPreset() end
    picked = p and p.id or nil
    return p
end
function DK.PickedPreset() local p = DK.Preset() return p and p.id or 0 end
function DK.PickPreset(id) if ById(id) then picked = id end Changed() end

function DK.NewPreset(name, values)
    local sv = DK.sv
    sv.presetNext = (sv.presetNext or 0) + 1
    name = CleanName(name)
    local p = { id = sv.presetNext, name = name ~= "" and name or "Preset " .. sv.presetNext, values = values or {} }
    sv.presets[#sv.presets + 1] = p
    picked = p.id
    Changed()
    return p
end

function DK.NewPresetFromMine() return DK.NewPreset("My settings", DK.CaptureSettings()) end

function DK.CopyPreset()
    local p = DK.Preset()
    if not p then return end
    return DK.NewPreset(p.name:sub(1, NAME_CHARS - 5) .. " copy", ZO_DeepTableCopy(p.values))
end

function DK.DeletePreset()
    local p, i = DK.Preset()
    if not p then return end
    local sv = DK.sv
    table.remove(sv.presets, i)
    for name, id in pairs(sv.presetFor) do if id == p.id then sv.presetFor[name] = nil end end
    if sv.presetAll == p.id then sv.presetAll = nil end
    picked = nil
    Changed()
end

function DK.RenamePreset(name)
    name = CleanName(name)
    if name == "" and not DK.Preset() then return end      -- leaving the empty box makes no preset
    local p = DK.Preset(true)
    p.name = name ~= "" and name or "Preset " .. p.id
    Changed()
end

-- One setting of the open preset, for the panel.
function DK.PresetValue(key)
    local e, p = byKey[key], DK.Preset()
    local v = p and p.values[key]
    if v ~= nil then v = Clean(e, v) end
    if v == nil then v = e.def end
    return v
end
function DK.SetPresetValue(key, v)
    local e = byKey[key]
    v = Clean(e, v)
    if v == nil or (Same(e, v, e.def) and not DK.Preset()) then return end
    local values = DK.Preset(true).values
    if Same(e, v, e.def) then values[key] = nil else values[key] = v end
end

-- The leader tries the open preset on their own addon.
function DK.UsePresetMyself()
    local p = DK.Preset()
    if not p then DK.Notice("There is no preset yet.") return end
    DK.TakeSettings(p.values, nil, p.name)
    DK.Notice("Your addon now uses the preset \"" .. p.name .. "\". \"Back to my settings\" (or /topg mine) brings your own back.")
end

---------------------------------------------------------------------------
-- Who gets which preset
---------------------------------------------------------------------------
-- 0: like everyone. NOTHING: no preset. Otherwise the id of a preset.
function DK.PresetChoice(name)
    local id = name and DK.sv.presetFor[name]
    if id == NOTHING or (id and ById(id)) then return id end
    return 0
end
function DK.SetPresetChoice(name, id)
    if not name then return end
    DK.sv.presetFor[name] = id ~= 0 and id or nil
    Changed()
end
function DK.PresetForAll()
    local id = DK.sv.presetAll
    return id and ById(id) and id or 0
end
function DK.SetPresetForAll(id)
    DK.sv.presetAll = id ~= 0 and id or nil
    Changed()
end

-- The preset a player gets, or nil.
function DK.PresetFor(name)
    local id = DK.PresetChoice(name)
    if id == NOTHING then return nil end
    if id == 0 then id = DK.PresetForAll() end
    return (ById(id))
end

-- The rows of the panel: my group first, then the players I planned ahead, then whoever has a choice.
function DK.PresetPeople()
    local list, seen = {}, { [zo_strlower(Me() or "")] = true }
    local function Add(name, here)
        local low = zo_strlower(name)
        if seen[low] or #list >= 12 then return end
        seen[low] = true
        list[#list + 1] = { name = name, here = here }
    end
    for _, m in ipairs(DK.CrewMembers()) do Add(m.name, true) end
    local rest = {}
    for name in pairs(DK.sv.crew) do rest[#rest + 1] = name end
    for name in pairs(DK.sv.presetFor) do rest[#rest + 1] = name end
    table.sort(rest)
    for _, name in ipairs(rest) do Add(name, false) end
    return list
end

---------------------------------------------------------------------------
-- A preset as numbers
---------------------------------------------------------------------------
local function Encode(preset, names)
    local out = { FORMAT, 4, #names, 4 }
    local function Add(v, n) out[#out + 1] = v out[#out + 1] = n end
    for _, name in ipairs(names) do Add(DK.NameHash(name), 20) end
    local title = CleanName(preset.name)
    Add(#title, 5)
    for i = 1, #title do Add(title:byte(i), 7) end
    local entries = {}
    for _, e in ipairs(shared) do
        local v = preset.values[e.key]
        if v ~= nil then v = Clean(e, v) end
        if v ~= nil and not Same(e, v, e.def) then entries[#entries + 1] = { e, v } end
    end
    Add(#entries, 8)
    for _, pair in ipairs(entries) do
        local e, v = pair[1], pair[2]
        Add(e.hash, 16) Add(e.kind, 3)
        if e.kind == T_BOOL then Add(v and 1 or 0, 1)
        elseif e.kind == T_NUMBER then Add(v < 0 and 1 or 0, 1) Add(abs(v) * 100, 23)
        elseif e.kind == T_CHOICE then
            for i, x in ipairs(e.ctl.choicesValues or e.ctl.choices) do if x == v then Add(i - 1, 4) end end
        elseif e.kind == T_COLOR then Add(v[1] * 255, 8) Add(v[2] * 255, 8) Add(v[3] * 255, 8)
        else
            Add(#v, 5)
            for i = 1, #v do Add(v:byte(i) % 128, 7) end
        end
    end
    return DK.Pack(out)
end

local function Decode(words)
    local read = DK.Reader(words)
    assert(read(4) == FORMAT, "different addon version")
    local msg = { to = {}, values = {} }
    for i = 1, read(4) do msg.to[i] = read(20) end
    local chars = {}
    for i = 1, read(5) do chars[i] = string.char(read(7)) end
    msg.name = CleanName(table.concat(chars))
    for _ = 1, read(8) do
        local hash, kind = read(16), read(3)
        local v
        if kind == T_BOOL then v = read(1) == 1
        elseif kind == T_NUMBER then
            local negative = read(1) == 1
            v = read(23) / 100
            if negative then v = -v end
        elseif kind == T_CHOICE then v = read(4) + 1
        elseif kind == T_COLOR then v = { read(8) / 255, read(8) / 255, read(8) / 255 }
        elseif kind == T_TEXT then
            local text = {}
            for i = 1, read(5) do text[i] = string.char(read(7)) end
            v = table.concat(text)
        else break end          -- a kind of a newer version: what came before it still counts
        -- A setting this version does not have is passed over.
        local e = byHash[hash]
        if e and e.kind == kind then
            if kind == T_CHOICE then v = (e.ctl.choicesValues or e.ctl.choices)[v] end
            msg.values[e.key] = v
        end
    end
    return msg
end
DK.EncodePreset, DK.DecodePreset = Encode, Decode

---------------------------------------------------------------------------
-- Sending (leader)
---------------------------------------------------------------------------
local function Protocol() return DK.buildProtocol end

local function CanSend()
    local p = Protocol()
    if not p then DK.Notice(DK.GroupStatus())
    elseif p.IsEnabled and not p:IsEnabled() then DK.Notice("Sending is switched off: turn on \"Allow Sending\" for this addon in the LibGroupBroadcast settings.")
    elseif not IsUnitGrouped("player") then DK.Notice("You are not in a group. The presets are kept and can be sent once you lead a group.")
    elseif not DK.IsLeader() then DK.Notice("Only the burst leader can send settings. Choose yourself as burst leader under \"Group burst\" (or type /topg lead).")
    elseif IsUnitInCombat("player") then DK.Notice("Not possible in combat.")
    else return true end
end

-- Tells two messages with the same number apart.
local function Sum(words)
    local s = 0
    for i, w in ipairs(words) do s = (s * 31 + w + i) % 16777213 end
    return s
end

-- All parts of a job go out, also again: the same number and the same words, so that parts which
-- arrived the first time still count. A single player left is addressed alone, the others then stay quiet.
local function Transmit(job)
    local words, count, names = job.words, max(1, math.ceil(#job.words / WORDS_PER_PART)), {}
    for name in pairs(job.names) do names[#names + 1] = name end
    for p = 1, count do
        local part = {}
        for i = (p - 1) * WORDS_PER_PART + 1, min(#words, p * WORDS_PER_PART) do part[#part + 1] = words[i] end
        -- "parts" tells one part more than there is. Versions before 2.31.0 take every kind but a
        -- request for a build: this way they wait for a part that never comes and keep what they had.
        job.last = { kind = SETTINGS, to = #names == 1 and DK.NameHash(names[1]) or 0, id = job.id, part = p - 1, parts = count, words = part }
        DK.QueuePart(Protocol(), job.last)
    end
    job.deadline = nil
end

-- One message for everyone who gets the same preset.
local function Queue(preset, names)
    local words = Encode(preset, names)
    if math.ceil(#words / WORDS_PER_PART) > MAX_PARTS or #names > 15 then
        for _, name in ipairs(names) do state[name] = "|cFF9900not sent: the preset is too large|r" end
        return
    end
    nextId = (nextId + 1) % 16
    local job = { id = nextId, preset = preset.id, names = {}, words = words, sum = Sum(words), tries = 1 }
    for _, name in ipairs(names) do job.names[name] = true end
    Transmit(job)
    jobs[#jobs + 1] = job
end

-- only: just this member. Returns how many players get something.
local function Send(only)
    local groups, order, sent = {}, {}, 0
    for _, m in ipairs(DK.CrewMembers()) do
        if not only or m.name == only then
            local p = DK.PresetFor(m.name)
            -- Whoever is still waiting for an older message gets the new one instead.
            for _, job in ipairs(jobs) do job.names[m.name] = nil end
            if p then
                if not groups[p.id] then
                    groups[p.id] = { preset = p, names = {} }
                    order[#order + 1] = groups[p.id]
                end
                local names = groups[p.id].names
                names[#names + 1] = m.name
                state[m.name] = "sending ..."
                sent = sent + 1
            else state[m.name] = nil end
        end
    end
    for _, g in ipairs(order) do Queue(g.preset, g.names) end
    return sent
end

function DK.SendPresets()
    if not CanSend() then Changed() return end
    local sent = Send()
    if sent > 0 then DK.Notice("Sending the settings to " .. sent .. " player(s). A few seconds each.")
    elseif #DK.CrewMembers() == 0 then DK.Notice("Nobody else in your group is online.")
    else DK.Notice("Nobody gets a preset yet: choose one for \"Everyone in my group\" or for single players first.") end
    Changed()
end

function DK.PresetState(name) return state[name] end

-- What the panel says above the list.
function DK.PresetStatus()
    local text = DK.GroupStatus()
    local lines = {}
    for _, m in ipairs(DK.CrewMembers()) do
        local p = DK.PresetFor(m.name)
        lines[#lines + 1] = m.name:gsub("^@", "") .. ": " .. (p and "|cFFFFFF" .. p.name .. "|r" or "no preset")
            .. (state[m.name] and " - " .. state[m.name] or "")
    end
    if #lines > 0 then text = text .. "\n" .. table.concat(lines, "\n") end
    local mine = DK.sv.mine
    if mine then
        text = text .. "\nYour own addon runs on " .. (mine.from and "the settings your burst leader " .. mine.from .. " sent" or "a preset")
            .. (mine.preset and mine.preset ~= "" and " (\"" .. mine.preset .. "\")" or "") .. "."
    end
    local note = DK.NoticeText()
    return text .. (note ~= "" and "\n|cFFFFFF" .. note .. "|r" or "")
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local function Ack(to, id, code, sum)
    DK.QueuePart(Protocol(), { kind = REQUEST, to = DK.NameHash(to), id = id, part = ACK_PART, parts = ACK_PART, words = { code, sum } })
end

local function SameWords(a, b)
    if not a or #a ~= #b then return false end
    for i = 1, #a do if a[i] ~= b[i] then return false end end
    return true
end

-- A part of settings from the leader (kind 2 of protocol 500, handed over by Builds.lua).
function DK.OnPresetData(tag, data)
    if data.to ~= 0 and data.to ~= DK.NameHash(Me()) then return end
    local from, now, count = GetUnitDisplayName(tag), GetGameTimeMilliseconds(), data.parts
    if count < 1 or data.part >= count then return end
    local key = from .. ":" .. data.id
    -- A part of the message I answered last: the leader did not get my answer, so say it again.
    local d = done[key]
    if d and d.code and d.count == count and now - d.acked > 5000 and SameWords(d.parts[data.part + 1], data.words) then
        d.acked = now
        Ack(from, data.id, d.code, d.sum)
    end
    local box = boxes[key]
    if not box or box.count ~= count or now - box.since > 60000 then
        box = { parts = {}, count = count }
        boxes[key] = box
    end
    box.parts[data.part + 1], box.since = data.words, now
    local words = {}
    for i = 1, count do
        if not box.parts[i] then return end
        for _, w in ipairs(box.parts[i]) do words[#words + 1] = w end
    end
    boxes[key], done[key] = nil, nil
    local ok, msg = pcall(Decode, words)
    if not ok then
        DK.Msg("|cFF9900Settings from " .. from .. " not understood.|r Same addon version? " .. tostring(msg))
        return
    end
    if #msg.to > 0 then
        local mine, me = false, DK.NameHash(Me())
        for _, hash in ipairs(msg.to) do mine = mine or hash == me end
        if not mine then return end
    end
    local leader = DK.LeaderTag()
    if not leader or not AreUnitsEqual(tag, leader) then return end
    d = { parts = box.parts, count = count, sum = Sum(words), acked = now }
    done[key] = d
    if not DK.sv.crewAccept then
        d.code = DECLINED
        Ack(from, data.id, DECLINED, d.sum)
        return
    end
    pending = { from = from, id = data.id, name = msg.name, values = msg.values, done = d }
end

-- A member's answer (a request with part and parts 31, handed over by Builds.lua).
function DK.OnPresetAck(tag, data)
    if data.to ~= DK.NameHash(Me()) then return end
    local name = GetUnitDisplayName(tag)
    for _, job in ipairs(jobs) do
        if job.id == data.id and job.sum == data.words[2] and job.names[name] then
            job.names[name] = nil
            state[name] = data.words[1] == APPLIED and "|c33FF33applied|r"
                or "|cFF9900not taken: \"The leader may set up my addon\" is off there|r"
            Changed()
        end
    end
end

---------------------------------------------------------------------------
-- Every frame
---------------------------------------------------------------------------
function DK.UpdatePresets(now)
    if pending and not DK.GetCombo() then
        local p = pending
        pending = nil
        DK.TakeSettings(p.values, p.from, p.name)
        DK.Notice("Your burst leader " .. p.from .. " set up your addon" .. (p.name ~= "" and " (\"" .. p.name .. "\")" or "")
            .. ". Your own settings are kept: /topg mine brings them back.")
        if Protocol() then
            p.done.code, p.done.acked = APPLIED, now
            Ack(p.from, p.id, APPLIED, p.done.sum)
        end
    end
    if not Protocol() then return end
    if not DK.grouped then
        if not alone then
            alone = true
            jobs, state, known, due, boxes, done = {}, {}, {}, {}, {}, {}
        end
        return
    end
    alone = false
    if #jobs == 0 and now < nextLook then return end    -- nothing is being sent: the next look comes soon enough
    if DK.fighting then
        for _, job in ipairs(jobs) do job.deadline = nil end
        return
    end
    local leader = DK.IsLeader()
    for i = #jobs, 1, -1 do
        local job = jobs[i]
        if not leader then
            table.remove(jobs, i)
            for name in pairs(job.names) do state[name] = "|cFF9900stopped - you are no longer the burst leader|r" end
            Changed()
        elseif not next(job.names) then table.remove(jobs, i)
        elseif DK.PartWaiting(job.last) then job.deadline = nil
        elseif not job.deadline then job.deadline = now + ANSWER_MS
        elseif now > job.deadline then
            if job.tries < TRIES then
                job.tries = job.tries + 1
                Transmit(job)
            else
                table.remove(jobs, i)
                for name in pairs(job.names) do state[name] = "|cFF9900no answer (needs version 2.31.0 or newer, or is in combat)|r" end
                Changed()
            end
        end
    end
    -- Whoever joins gets their preset without a click.
    if now >= nextLook then
        nextLook = now + 2000
        local here, differs = {}, false
        for _, m in ipairs(DK.CrewMembers()) do
            here[m.name] = true
            if known and not known[m.name] then due[m.name], differs = now + 5000, true end
        end
        for name in pairs(known or {}) do
            if not here[name] then state[name], differs = nil, true end
        end
        known = here
        if differs then Changed() end
        for name, at in pairs(due) do
            if not here[name] then due[name] = nil
            elseif now >= at then
                due[name] = nil
                if leader and DK.sv.presetAuto and DK.PresetFor(name) then
                    Send(name)
                    Changed()
                end
            end
        end
    end
end

-- After /reloadui inside a group nobody counts as new.
function DK.InitPresets()
    nextId = GetGameTimeMilliseconds() % 16
    if IsUnitGrouped("player") then known = nil else known = {} end
end
