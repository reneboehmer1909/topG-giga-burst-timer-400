-- Group builds: every member's SuperStar build, shown in SuperStar's own window, with the list of the
-- group as its left half.
-- SuperStar writes a whole build into one share link. That link travels over the group channel,
-- a few seconds per member and only outside combat, and is then opened as if it had been clicked in chat.
local DK = DKPerfect
local WM = WINDOW_MANAGER
local floor, max, min = math.floor, math.max, math.min

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local PROTOCOL_ID, PROTOCOL_NAME = 500, "DKPerfectBuild"
local REQUEST, DATA = 0, 1
local SETTINGS, ACK_PART = 2, 31        -- group presets ride on this protocol (Presets.lua)
local FORMAT = 1
local WORDS_PER_PART, MAX_PARTS = 6, 32     -- a part leaves room in the broadcast for another addon's small message
local MAX_CHARS, MAX_SCRIBED = 700, 12
local RETRY_MS = 6000                 -- nothing new from a member for this long: ask again
local TRIES, TRIES_LOADING = 6, 10    -- how often, without any answer / once parts have arrived
local ROWS, ROW_H = 12, 26
local SCENE, LINK_TYPE = "SuperStarMain", "sss"

local protocol                      -- nil if LibGroupBroadcast is missing
local builds = {}                   -- @name -> { data, scribed } | { none = true } | { silent = true }
local boxes = {}                    -- @name -> parts of a build that is still arriving
local asked = {}                    -- @name -> { tries, due }: members I am waiting for
local mine = { id = 0 }             -- what I sent last: { id, key, parts }
local answerDue, answeredAt = false, -1e9
local resend                        -- numbers of my parts that someone did not get
local win, rows, picked, fragment
local listOn = false                -- the list is part of SuperStar's window right now
DK.builds = builds

local function Me() return GetUnitDisplayName("player") end
local function Now() return GetGameTimeMilliseconds() end

---------------------------------------------------------------------------
-- My own build, from SuperStar
---------------------------------------------------------------------------
local function Own()
    local ss = SuperStar
    if type(ss) ~= "table" or type(ss.fetchShareLink) ~= "function" then return nil end
    local ok, link = pcall(ss.fetchShareLink, ss)
    if not ok or type(link) ~= "string" then return nil end
    local data = link:match("|H%d:" .. LINK_TYPE .. ":(.-)|h")
    if not data or data == "" or #data > MAX_CHARS then return nil end
    -- Scribed skills come as extra links behind it: the skill and its three scripts.
    local scribed = {}
    for id, a, b, c in link:gmatch("crafted_ability:(%d+):(%d+):(%d+):(%d+)") do
        if #scribed < MAX_SCRIBED then scribed[#scribed + 1] = { tonumber(id), tonumber(a), tonumber(b), tonumber(c) } end
    end
    return { data = data, scribed = scribed }
end

local function CanView()
    return Own() ~= nil and SCENE_MANAGER ~= nil and SCENE_MANAGER.GetScene ~= nil and SCENE_MANAGER:GetScene(SCENE) ~= nil
        and LINK_HANDLER ~= nil and ZO_SharedMediumLeftPanelBackground ~= nil and MEDIUM_LEFT_PANEL_BG_FRAGMENT ~= nil
end

---------------------------------------------------------------------------
-- A build as numbers
---------------------------------------------------------------------------
local function Encode(build)
    local out = { FORMAT, 4, build and #build.data or 0, 10 }
    local function Add(v, n) out[#out + 1] = v out[#out + 1] = n end
    if build then
        for i = 1, #build.data do
            local c = build.data:byte(i) - 32
            if c < 0 or c > 127 then return nil end         -- not the plain text SuperStar uses today
            Add(c, 7)
        end
    end
    Add(build and #build.scribed or 0, 4)
    if build then
        for _, s in ipairs(build.scribed) do Add(s[1], 16) Add(s[2], 12) Add(s[3], 12) Add(s[4], 12) end
    end
    return DK.Pack(out)
end

local function Decode(words)
    local read = DK.Reader(words)
    assert(read(4) == FORMAT, "different addon version")
    local count = read(10)
    if count == 0 then return { none = true } end
    assert(count <= MAX_CHARS, "bad message")
    local chars = {}
    for i = 1, count do chars[i] = string.char(read(7) + 32) end
    local build = { data = table.concat(chars), scribed = {} }
    for i = 1, min(read(4), MAX_SCRIBED) do build.scribed[i] = { read(16), read(12), read(12), read(12) } end
    return build
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
-- name nil: everyone. box: a build that arrived only in part, then just the missing parts are asked for.
local function Ask(name, box)
    local words, part, id = {}, 0, 0
    if box then
        local low, high = 0, 0
        for i = 0, box.count - 1 do
            if not box.parts[i + 1] then
                if i < 24 then low = low + 2 ^ i else high = high + 2 ^ (i - 24) end
            end
        end
        words, part, id = { low, high }, 1, box.id
    end
    DK.QueuePart(protocol, { kind = REQUEST, to = name and DK.NameHash(name) or 0, id = id, part = part, parts = 0, words = words })
end

local function SendMine(now)
    local words = DK.sv.buildShare and Encode(Own()) or nil
    words = words or Encode(nil)
    local count = max(1, math.ceil(#words / WORDS_PER_PART))
    if count > MAX_PARTS then words, count = Encode(nil), 1 end
    -- A new number for a changed build, so that parts of the old and the new one never mix.
    local key = table.concat(words, ",")
    if key ~= mine.key then mine.key, mine.id = key, (mine.id + 1) % 16 end
    mine.parts = {}
    for p = 1, count do
        local part = {}
        for i = (p - 1) * WORDS_PER_PART + 1, min(#words, p * WORDS_PER_PART) do part[#part + 1] = words[i] end
        mine.parts[p] = { kind = DATA, to = 0, id = mine.id, part = p - 1, parts = count - 1, words = part }
        DK.QueuePart(protocol, mine.parts[p])
    end
    answeredAt = now
end

---------------------------------------------------------------------------
-- The list: the left half of SuperStar's window, in the game's own menu style
---------------------------------------------------------------------------
local function Paint(label, color) label:SetColor(color:UnpackRGBA()) end

local function ScribedText(name, build)
    if not build or not build.scribed or #build.scribed == 0 then return "" end
    local lines = { ZO_NORMAL_TEXT:Colorize("Scribed skills of " .. name .. ":") }
    for _, s in ipairs(build.scribed) do
        local scripts = {}
        for i = 2, 4 do
            local text = s[i] > 0 and GetCraftedAbilityScriptDisplayName(s[i]) or ""
            if text ~= "" then scripts[#scripts + 1] = zo_strformat("<<1>>", text) end
        end
        lines[#lines + 1] = zo_strformat("<<1>>", GetCraftedAbilityDisplayName(s[1])) .. ": " .. table.concat(scripts, " / ")
    end
    return table.concat(lines, "\n")
end

-- Text, and how it stands: true = can be opened, false = a problem, nil = still on its way.
local function Status(name)
    if name == Me() then return "ready", true end
    local b = builds[name]
    if asked[name] then
        local box = boxes[name]
        return box and string.format("loading %d/%d", box.got, box.count) or "asking ...", nil
    end
    if b and b.data then return b.old and "ready (not refreshed)" or "ready", true end
    if not protocol then return "needs LibGroupBroadcast", false end
    if not b then return "not loaded - Refresh", false end
    if b.none then return "no SuperStar / not shared", false end
    return "no answer (2.6.0?)", false
end

local function People()
    local list = { { name = Me(), text = "You", class = GetUnitClassId("player") } }
    for _, m in ipairs(DK.CrewMembers()) do
        list[#list + 1] = { name = m.name, text = m.name, class = GetUnitClassId(m.tag) }
    end
    return list
end

local function PaintRow(r)
    if not r.ready then Paint(r.text, ZO_DISABLED_TEXT)
    elseif r.name == picked then Paint(r.text, ZO_SELECTED_TEXT)
    elseif r.over then Paint(r.text, ZO_HIGHLIGHT_TEXT)
    else Paint(r.text, ZO_NORMAL_TEXT) end
end

local function Redraw()
    if not win or not listOn then return end
    local people = People()
    for i, r in ipairs(rows) do
        local person = people[i]
        r.row:SetHidden(person == nil)
        r.name = person and person.name
        if person then
            local status, ready = Status(person.name)
            r.ready = ready == true
            local icon = person.class and person.class > 0 and ZO_GetPlatformClassIcon(person.class)
            r.icon:SetHidden(not icon)
            if icon then r.icon:SetTexture(icon) end
            r.text:SetText(person.text)
            PaintRow(r)
            r.status:SetText(status)
            Paint(r.status, ready == true and ZO_SUCCEEDED_TEXT or ready == false and ZO_ERROR_COLOR or ZO_DISABLED_TEXT)
        end
    end
    local me = picked == Me()
    win.scribed:ClearAnchors()
    win.scribed:SetAnchor(TOPLEFT, win, TOPLEFT, 16, 56 + min(#people, ROWS) * ROW_H)
    win.scribed:SetAnchor(BOTTOMRIGHT, win, BOTTOMRIGHT, -12, -44)
    win.scribed:SetText(ScribedText(me and "you" or picked or "", me and Own() or builds[picked or ""]))
end
local function Changed() Redraw() end

-- Opens the build in SuperStar, exactly as a click on its share link in chat would.
local function Open(name)
    local build = name == Me() and Own() or builds[name]
    if not build or not build.data then return false end
    picked = name
    local link = "|H1:" .. LINK_TYPE .. ":" .. build.data .. "|h[SuperStar]|h"
    local ok, err = pcall(function()
        LINK_HANDLER:FireCallbacks(LINK_HANDLER.LINK_CLICKED_EVENT, link, MOUSE_BUTTON_INDEX_LEFT, "[SuperStar]", LINK_STYLE_DEFAULT, LINK_TYPE, build.data)
    end)
    if not ok then DK.Msg("|cFF9900SuperStar could not show this build.|r Same SuperStar version? " .. tostring(err)) end
    -- SuperStar draws twice, the second time a moment later: put the name on afterwards.
    zo_callLater(function()
        local label = GetControl and GetControl("LMMXMLSceneGroupBarLabel")
        if label and picked == name then label:SetText(name == Me() and zo_strformat("<<1>>", GetUnitName("player")) or name) end
    end, 80)
    Redraw()
    return ok
end
DK.PickBuild = Open

local function Request(all)
    if not protocol or not IsUnitGrouped("player") then return end
    if IsUnitInCombat("player") then DK.Msg("Builds are only loaded outside combat.") return end
    local now, missing = Now(), {}
    for _, m in ipairs(DK.CrewMembers()) do
        local b = builds[m.name]
        if (all or not (b and b.data)) and not asked[m.name] then
            asked[m.name] = { tries = 1, due = now + RETRY_MS }
            missing[#missing + 1] = m.name
        end
    end
    if #missing == 1 then Ask(missing[1]) elseif #missing > 1 then Ask(nil) end
    -- The others want mine as well.
    if #missing > 0 and now - answeredAt > 60000 then answerDue = true end
end

-- Loads everyone's build again, for example after someone changed gear.
function DK.RefreshBuilds()
    Request(true)
    Redraw()
end

-- The list and the game's left panel background join SuperStar's window, and leave when it closes.
local function Dock(on)
    if on == listOn then return end
    listOn = on
    local scene = SCENE_MANAGER:GetScene(SCENE)
    if on then
        scene:AddFragment(MEDIUM_LEFT_PANEL_BG_FRAGMENT)
        scene:AddFragment(fragment)
    else
        scene:RemoveFragment(fragment)
        scene:RemoveFragment(MEDIUM_LEFT_PANEL_BG_FRAGMENT)
    end
end
function DK.BuildsShown() return listOn end

local function NewText(parent, font, align)
    local l = WM:CreateControl(nil, parent, CT_LABEL)
    l:SetFont(font)
    l:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    l:SetVerticalAlignment(TEXT_ALIGN_CENTER)
    if align then l:SetHorizontalAlignment(align) end
    return l
end

-- Built like the game's own left panels (the skills advisor, for one): same place, fonts, colors and divider.
local function BuildWindow()
    local panel = ZO_SharedMediumLeftPanelBackground
    win = WM:CreateTopLevelWindow(DK.name .. "Builds")
    win:SetAnchor(TOPLEFT, panel, TOPLEFT, 0, 0)
    win:SetAnchor(BOTTOMRIGHT, panel, BOTTOMRIGHT, -20, -15)
    win:SetMouseEnabled(true)
    win:SetHidden(true)
    local title = NewText(win, "ZoFontHeader3")
    title:SetModifyTextType(MODIFY_TEXT_TYPE_UPPERCASE)
    title:SetDimensions(300, 30)
    title:SetAnchor(TOPLEFT, win, TOPLEFT, 16, 2)
    title:SetText("Group builds")
    local divider = WM:CreateControlFromVirtual(DK.name .. "BuildsDivider", win, "ZO_LeftPanel_HorizontalDivider")
    divider:SetAnchor(TOPLEFT, win, TOPLEFT, 10, 35)
    divider:SetAnchor(TOPRIGHT, win, TOPRIGHT, -20, 35)
    rows = {}
    for i = 1, ROWS do
        local row = WM:CreateControl(nil, win, CT_CONTROL)
        row:SetHeight(ROW_H)
        row:SetAnchor(TOPLEFT, win, TOPLEFT, 10, 50 + (i - 1) * ROW_H)
        row:SetAnchor(TOPRIGHT, win, TOPRIGHT, -10, 50 + (i - 1) * ROW_H)
        row:SetMouseEnabled(true)
        local strip = WM:CreateControlFromVirtual(DK.name .. "BuildsRow" .. i .. "BG", row, "ZO_ThinListBgStrip")
        strip:SetAnchorFill(row)
        strip:SetHidden(i % 2 == 0)
        local icon = WM:CreateControl(nil, row, CT_TEXTURE)
        icon:SetDimensions(ROW_H - 2, ROW_H - 2)
        icon:SetAnchor(LEFT, row, LEFT, 4, 0)
        local text = NewText(row, "ZoFontGameShadow")
        text:SetDimensions(150, ROW_H)
        text:SetAnchor(LEFT, row, LEFT, ROW_H + 8, 0)
        local status = NewText(row, "ZoFontGameSmall", TEXT_ALIGN_RIGHT)
        status:SetDimensions(150, ROW_H)
        status:SetAnchor(RIGHT, row, RIGHT, -4, 0)
        local r = { row = row, icon = icon, text = text, status = status }
        row:SetHandler("OnMouseEnter", function() r.over = true PaintRow(r) end)
        row:SetHandler("OnMouseExit", function() r.over = false PaintRow(r) end)
        row:SetHandler("OnMouseUp", function(_, _, upInside)
            if upInside and r.name and r.ready then
                PlaySound(SOUNDS.DEFAULT_CLICK)
                Open(r.name)
            end
        end)
        rows[i] = r
    end
    win.scribed = NewText(win, "ZoFontGameSmall")
    win.scribed:SetVerticalAlignment(TEXT_ALIGN_TOP)
    win.scribed:SetWrapMode(TEXT_WRAP_MODE_TRUNCATE)
    Paint(win.scribed, ZO_SELECTED_TEXT)
    local hint = NewText(win, "ZoFontGameSmall")
    hint:SetDimensions(190, 28)
    hint:SetAnchor(BOTTOMLEFT, win, BOTTOMLEFT, 16, -8)
    Paint(hint, ZO_DISABLED_TEXT)
    hint:SetText("Click a name to see the build.")
    local refresh = WM:CreateControlFromVirtual(DK.name .. "BuildsRefresh", win, "ZO_DefaultButton")
    refresh:SetAnchor(BOTTOMRIGHT, win, BOTTOMRIGHT, -10, -8)
    refresh:SetWidth(130)
    refresh:SetText("Refresh")
    refresh:SetHandler("OnClicked", DK.RefreshBuilds)
    fragment = ZO_FadeSceneFragment:New(win)
    SCENE_MANAGER:GetScene(SCENE):RegisterCallback("StateChange", function(_, state)
        if state == SCENE_HIDDEN then Dock(false) end
    end)
    DK.ui.buildWin, DK.ui.buildRows = win, rows
end

function DK.ShowBuilds()
    if IsUnitInCombat("player") then DK.Msg("The group builds window is not for combat.") return end
    if not CanView() then
        DK.Msg("|cFF9900The group builds window needs the addon SuperStar|r (version 8 or newer). Install it, then try again.")
        return
    end
    if not win then BuildWindow() end
    Dock(true)
    Request(false)
    Open(Me())
end

---------------------------------------------------------------------------
-- Receiving, and every frame
---------------------------------------------------------------------------
function DK.OnBuildData(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    if data.kind == SETTINGS then DK.OnPresetData(tag, data) return end
    if data.kind == REQUEST and data.part == ACK_PART and data.parts == ACK_PART then DK.OnPresetAck(tag, data) return end
    local name, now = GetUnitDisplayName(tag), Now()
    if data.kind == REQUEST then
        if data.to ~= 0 and data.to ~= DK.NameHash(Me()) then return end
        if data.to ~= 0 and data.part == 1 and data.id == mine.id and mine.parts then
            -- Only the parts that got lost on the way.
            local low, high = data.words[1] or 0, data.words[2] or 0
            resend = resend or {}
            for i = 0, #mine.parts - 1 do
                local bit = i < 24 and floor(low / 2 ^ i) % 2 or floor(high / 2 ^ (i - 24)) % 2
                if bit == 1 then resend[i + 1] = true end
            end
            return
        end
        -- One answer serves everyone who asked around the same time.
        if now - answeredAt > (data.to ~= 0 and 5000 or 15000) then answerDue = true end
        return
    end
    local box = boxes[name]
    if not box or box.id ~= data.id or box.count ~= data.parts + 1 then
        box = { id = data.id, count = data.parts + 1, parts = {}, got = 0 }
        boxes[name] = box
    end
    if not box.parts[data.part + 1] then box.got = box.got + 1 end
    box.parts[data.part + 1], box.last = data.words, now
    if box.got >= box.count then
        local words = {}
        for i = 1, box.count do
            for _, w in ipairs(box.parts[i]) do words[#words + 1] = w end
        end
        local ok, build = pcall(Decode, words)
        builds[name], boxes[name], asked[name] = ok and build or { none = true }, nil, nil
    end
    Changed()
end

function DK.UpdateBuilds(now)
    if not (answerDue or resend or next(asked) or next(boxes)) then return end      -- nothing is going on
    if not protocol or DK.fighting then return end
    if not DK.grouped then
        if next(asked) or next(boxes) then asked, boxes = {}, {} end
        answerDue, resend = false, nil
        return
    end
    if answerDue then
        answerDue, resend = false, nil
        SendMine(now)
    elseif resend then
        for i in pairs(resend) do DK.QueuePart(protocol, mine.parts[i]) end
        resend = nil
    end
    for name, a in pairs(asked) do
        local box = boxes[name]
        if now > max(a.due, (box and box.last or 0) + RETRY_MS) then
            if a.tries >= (box and TRIES_LOADING or TRIES) then
                asked[name] = nil
                -- A build from an earlier load stays, marked as such.
                if builds[name] and builds[name].data then builds[name].old = true else builds[name] = { silent = true } end
            else
                a.tries, a.due = a.tries + 1, now + RETRY_MS
                Ask(name, box)
            end
            Changed()
        end
    end
end

function DK.InitBuilds(LGB, handler)
    mine.id = GetGameTimeMilliseconds() % 16
    local p = handler:DeclareProtocol(PROTOCOL_ID, PROTOCOL_NAME)
    p:AddField(LGB.CreateNumericField("kind", { minValue = 0, maxValue = 3 }))
    p:AddField(LGB.CreateNumericField("to", { minValue = 0, maxValue = 1048575 }))
    p:AddField(LGB.CreateNumericField("id", { minValue = 0, maxValue = 15 }))
    p:AddField(LGB.CreateNumericField("part", { minValue = 0, maxValue = MAX_PARTS - 1 }))
    p:AddField(LGB.CreateNumericField("parts", { minValue = 0, maxValue = MAX_PARTS - 1 }))
    p:AddField(LGB.CreateArrayField(LGB.CreateNumericField("words", { minValue = 0, maxValue = 2 ^ 24 - 1 }), { maxLength = WORDS_PER_PART }))
    p:OnData(DK.OnBuildData)
    assert(p:Finalize({ isRelevantInCombat = false, replaceQueuedMessages = false }), "build protocol not accepted")
    protocol = p
    DK.buildProtocol = p
    DK.InitPresets()
end

ZO_CreateStringId("SI_BINDING_NAME_DKP_GROUP_BUILDS", "Show group builds (needs SuperStar)")
