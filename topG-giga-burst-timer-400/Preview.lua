-- Preview in the settings menu: a small stage that plays, in a loop, everything the addon shows in a fight.
local DK = DKPerfect
local WM = WINDOW_MANAGER
local max, min, floor = math.max, math.min, math.floor

local W, H = 540, 310
local LOOP = 10500                      -- one run of the little film, ms
local WARN_ON, WARN_OFF = 300, 1900     -- a buff is about to run out / it was pressed
local CALL, IMPACT = 2300, 8300         -- the leader calls / everything lands
local SPAN = 6000                       -- a full combo bar stands for this many ms
local NAME_W, BAR_W = 60, 170
-- The same colours as the real thing (DK.Tint): the keys, the warning icon, the lists.
local RED, YELLOW, GREEN = DK.Tint("Keys", "alarm"), DK.Tint("Keys", "ready"), DK.Tint("Keys", "now")
local ICON_RED, POP = DK.Tint("Warn", "alarm"), DK.Tint("Popup", "pop")
local ULT_GREEN, ULT_GOLD = DK.Tint("Ults", "good"), DK.Tint("Ults", "warn")
local BAR_GREEN, BAR_GOLD = DK.Tint("Bars", "good"), DK.Tint("Bars", "warn")
local TEXT_GOOD, TEXT_NEAR, TEXT_FAR = DK.Tint("Burst", "good"), DK.Tint("Burst", "ready"), DK.Tint("Burst", "late")
local MISSING = "/esoui/art/icons/icon_missing.dds"
local DELTAS = { 12, -40, 90, 5 }       -- sample "how early or late was my press", ms

local p                                 -- the controls, once the menu has built them
local scene                             -- what is played: my own skills where there are any
local lastT = 1e9

---------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------
local function Box(parent, w, h)
    local b = WM:CreateControl(nil, parent, CT_BACKDROP)
    b:SetDimensions(w, h)
    b:SetEdgeTexture("", 1, 1, 1)
    return b
end

local function Paint(box, c, alpha)
    box:SetCenterColor(c[1], c[2], c[3], alpha)
    box:SetEdgeColor(c[1], c[2], c[3], alpha)
end

local function Label(parent, size, w, h, align, x, y)
    local l = DK.NewLabel(parent, size, w, h, align)
    l:SetAnchor(TOPLEFT, parent, TOPLEFT, x, y)
    return l
end

local function Caption(parent, text, w, align, x, y)
    local l = WM:CreateControl(nil, parent, CT_LABEL)
    l:SetFont("ZoFontGameSmall")
    l:SetDimensions(w, 16)
    l:SetHorizontalAlignment(align)
    l:SetColor(0.6, 0.6, 0.6, 1)
    l:SetAnchor(TOPLEFT, parent, TOPLEFT, x, y)
    l:SetText(text)
    return l
end

-- A skill button of the little bar: icon plus the overlay that flashes.
local function Button(parent, size, x, y)
    local back = Box(parent, size, size)
    back:SetAnchor(TOPLEFT, parent, TOPLEFT, x, y)
    Paint(back, { 0.08, 0.08, 0.08 }, 0.9)
    local icon = WM:CreateControl(nil, back, CT_TEXTURE)
    icon:SetAnchor(TOPLEFT, back, TOPLEFT, 2, 2)
    icon:SetAnchor(BOTTOMRIGHT, back, BOTTOMRIGHT, -2, -2)
    local glow = WM:CreateControl(nil, back, CT_BACKDROP)
    glow:SetAnchor(TOPLEFT, back, TOPLEFT, -3, -3)
    glow:SetAnchor(BOTTOMRIGHT, back, BOTTOMRIGHT, 3, 3)
    glow:SetEdgeTexture("", 1, 1, 3)
    glow:SetDrawLevel(3)
    glow:SetHidden(true)
    return { back = back, icon = icon, glow = glow }
end

function DK.BuildPreview(control)
    local w = min(W, control:GetWidth() - 10)
    local stage = WM:CreateControl(nil, control, CT_CONTROL)
    stage:SetDimensions(w, H)
    stage:SetAnchor(TOPLEFT, control, TOPLEFT, 0, 0)
    local bg = WM:CreateControl(nil, stage, CT_BACKDROP)
    bg:SetAnchorFill(stage)
    bg:SetCenterColor(0, 0, 0, 0.6)
    bg:SetEdgeColor(1, 0.78, 0.2, 0.6)
    bg:SetEdgeTexture("", 1, 1, 1)
    p = { stage = stage, ults = {}, rows = {}, bars = {}, buttons = {} }
    DK.preview = p

    -- Group burst popup, top centre
    Caption(stage, "Group burst popup", w, TEXT_ALIGN_CENTER, 0, 4)
    p.pop = Label(stage, 30, w, 34, TEXT_ALIGN_CENTER, 0, 18)
    p.popSub = Label(stage, 14, w, 18, TEXT_ALIGN_CENTER, 0, 50)

    -- Group ultimates, left
    Caption(stage, "Group ultimates", 150, TEXT_ALIGN_LEFT, 10, 72)
    for i = 1, 4 do
        local y = 74 + i * 18
        local icon = WM:CreateControl(nil, stage, CT_TEXTURE)
        icon:SetDimensions(16, 16)
        icon:SetAnchor(TOPLEFT, stage, TOPLEFT, 10, y)
        local name = Label(stage, 13, 54, 18, TEXT_ALIGN_LEFT, 30, y - 1)
        local back = Box(stage, 40, 6)
        back:SetAnchor(TOPLEFT, stage, TOPLEFT, 86, y + 5)
        Paint(back, { 0, 0, 0 }, 0.6)
        local fill = Box(stage, 40, 6)
        fill:SetAnchor(TOPLEFT, back, TOPLEFT, 0, 0)
        local pct = Label(stage, 13, 40, 18, TEXT_ALIGN_RIGHT, 126, y - 1)
        p.ults[i] = { icon = icon, name = name, fill = fill, pct = pct }
    end

    -- Buff warning, centre
    Caption(stage, "Buff warning", w, TEXT_ALIGN_CENTER, 0, 72)
    p.warn = WM:CreateControl(nil, stage, CT_CONTROL)
    p.warn:SetDimensions(46, 46)
    p.warn:SetAnchor(CENTER, stage, TOPLEFT, w / 2, 118)
    p.warnBorder = WM:CreateControl(nil, p.warn, CT_BACKDROP)
    p.warnBorder:SetAnchor(TOPLEFT, p.warn, TOPLEFT, -4, -4)
    p.warnBorder:SetAnchor(BOTTOMRIGHT, p.warn, BOTTOMRIGHT, 4, 4)
    p.warnBorder:SetEdgeTexture("", 1, 1, 4)
    p.warnBorder:SetCenterColor(0, 0, 0, 0.6)
    p.warnIcon = WM:CreateControl(nil, p.warn, CT_TEXTURE)
    p.warnIcon:SetAnchorFill(p.warn)
    p.warnIcon:SetDrawLevel(2)
    p.warnKey = Label(stage, 18, 200, 22, TEXT_ALIGN_CENTER, w / 2 - 100, 150)

    -- Timing text, right
    Caption(stage, "Timing text", 150, TEXT_ALIGN_RIGHT, w - 160, 72)
    p.big = Label(stage, 18, 170, 22, TEXT_ALIGN_RIGHT, w - 180, 90)
    for i = 1, 4 do p.rows[i] = Label(stage, 13, 170, 16, TEXT_ALIGN_RIGHT, w - 180, 96 + i * 16) end

    -- Combo bars, below the centre
    local x0 = floor((w - (NAME_W + BAR_W + 82)) / 2)
    Caption(stage, "Combo bars: the white line is the group's moment", w, TEXT_ALIGN_CENTER, 0, 178)
    for i = 1, 3 do
        local y = 180 + i * 16
        local name = Label(stage, 13, NAME_W, 16, TEXT_ALIGN_RIGHT, x0, y)
        local fill = Box(stage, BAR_W, 8)
        fill:SetAnchor(TOPLEFT, stage, TOPLEFT, x0 + NAME_W + 6, y + 4)
        local text = Label(stage, 13, 76, 16, TEXT_ALIGN_LEFT, x0 + NAME_W + BAR_W + 12, y)
        p.bars[i] = { name = name, fill = fill, text = text }
    end
    p.barX = x0 + NAME_W + 6
    p.marker = Box(stage, 2, 48)
    Paint(p.marker, { 1, 1, 1 }, 0.9)
    p.marker:SetDrawLevel(3)

    -- My skill bar, bottom
    Caption(stage, "Your skill bar: yellow = get ready, green = press now, red = buff runs out", w, TEXT_ALIGN_CENTER, 0, 250)
    local size, gap = 34, 6
    local bx = floor((w - (30 + 10 + 6 * size + 5 * gap)) / 2)
    p.swap = Button(stage, 26, bx, 272)
    p.swapText = Label(stage, 11, 40, 14, TEXT_ALIGN_CENTER, bx - 7, 278)
    p.swapText:SetText("swap")
    for n = 1, 6 do p.buttons[n] = Button(stage, size, bx + 40 + (n - 1) * (size + gap), 268) end

    stage:SetHandler("OnUpdate", function() DK.PreviewTick() end)
    DK.RefreshPreview()
end

---------------------------------------------------------------------------
-- What is played
---------------------------------------------------------------------------
local function Texture(slot)
    local tex = GetSlotTexture(slot, HOTBAR_CATEGORY_PRIMARY)
    return tex and tex ~= "" and tex or nil
end

-- Uses the skills of my own setup where it has some.
local function Scene()
    local front, set = HOTBAR_CATEGORY_PRIMARY, DK.Setup()
    local sc = { icons = {}, steps = {}, ult = Texture(8) or MISSING }
    for n = 1, 6 do sc.icons[n] = Texture(n + 2) end
    local plan = DK.Plan()
    if plan then
        for _, i in ipairs(plan.order) do
            local l = DK.Loc(set.steps[i].name)
            if #sc.steps < 4 and l then
                sc.steps[#sc.steps + 1] = { button = l.cat == front and l.slot - 2 or 0, name = DK.ShortName(l.name) }
            end
        end
    end
    if #sc.steps == 0 then
        for n = 1, 3 do sc.steps[n] = { button = n, name = "Skill " .. n } end
    end
    -- The first press follows the call, the last one comes a second before everything lands.
    local first, last = CALL + 1500, IMPACT - 1000
    for n, s in ipairs(sc.steps) do
        s.at = #sc.steps == 1 and last or first + (last - first) * (n - 1) / (#sc.steps - 1)
    end
    sc.buffButton, sc.buffIcon, sc.buffKey = 1, sc.icons[1] or MISSING, "1"
    for _, b in ipairs(set.buffs) do
        local l = b.on and b.name ~= "" and DK.Loc(b.name)
        if l then
            sc.buffButton, sc.buffIcon, sc.buffKey = l.cat == front and l.slot - 2 or 0, l.icon or MISSING, DK.KeyText(l)
            break
        end
    end
    return sc
end

-- Called by the menu when something changed, for example the setup.
function DK.RefreshPreview()
    if not p then return end
    scene = Scene()
    for n, b in ipairs(p.buttons) do
        b.icon:SetHidden(scene.icons[n] == nil)
        if scene.icons[n] then b.icon:SetTexture(scene.icons[n]) end
    end
    p.swap.icon:SetHidden(true)
    p.warnIcon:SetTexture(scene.buffIcon)
    p.warnKey:SetText(scene.buffKey)
    for _, u in ipairs(p.ults) do u.icon:SetTexture(scene.ult) end
end

---------------------------------------------------------------------------
-- Playing
---------------------------------------------------------------------------
local function Flash(button, color, on)
    local b = button == 0 and p.swap or p.buttons[button]
    if not b then return end
    b.lit = true
    b.glow:SetHidden(not on)
    if on then
        b.glow:SetEdgeColor(color[1], color[2], color[3], 1)
        b.glow:SetCenterColor(color[1], color[2], color[3], 0.35)
    end
end

local function Hex(delta)
    local a = math.abs(delta)
    return DK.Hex(a <= 75 and TEXT_GOOD or a <= 200 and TEXT_NEAR or TEXT_FAR)
end

local function DrawUlt(i, name, pct)
    local u = p.ults[i]
    local c = pct >= 100 and ULT_GREEN or ULT_GOLD
    u.name:SetText(name)
    u.name:SetColor(c[1], c[2], c[3], 1)
    u.pct:SetText(pct .. "%")
    u.pct:SetColor(c[1], c[2], c[3], 1)
    u.fill:SetDimensions(max(1, 40 * pct / 100), 6)
    Paint(u.fill, c, 0.9)
end

local function DrawBar(i, t, name, lands)
    local b = p.bars[i]
    local show = lands ~= nil and t <= lands + 400
    b.name:SetText(show and name or "")
    b.fill:SetHidden(not show)
    if not show then b.text:SetText("") return end
    local left, off = lands - t, lands - IMPACT
    local c = off == 0 and BAR_GREEN or BAR_GOLD
    b.fill:SetDimensions(max(1, BAR_W * min(1, max(0, left) / SPAN)), 8)
    Paint(b.fill, c, 0.85)
    b.text:SetText(left <= 0 and "hit" or string.format(off == 0 and "%.1f" or "%.1f  %+.1f", left / 1000, off / 1000))
    b.text:SetColor(c[1], c[2], c[3], 1)
end

-- t: position in the film, flashOn: the blink phase. Both are only passed in by tests.
function DK.PreviewTick(t, flashOn)
    if not p or not scene then return end
    local now = GetGameTimeMilliseconds()
    if not t then
        t = now % LOOP
        flashOn = (now * DK.sv.flashHz / 1000) % 1 < 0.6
    end
    if t < lastT then DK.RefreshPreview() end      -- a new run: pick up a changed setup
    lastT = t

    p.swap.lit = false
    for _, b in ipairs(p.buttons) do b.lit = false end

    -- 1. A buff is about to run out
    local warn = t >= WARN_ON and t < WARN_OFF
    p.warn:SetHidden(not warn)
    p.warnKey:SetHidden(not warn)
    if warn then
        local age = t - WARN_ON
        local scale = age < 180 and (1.7 - 0.7 * age / 180) or (1 + 0.06 * math.sin(age / 70))
        p.warn:SetDimensions(46 * scale, 46 * scale)
        if flashOn then p.warnBorder:SetEdgeColor(ICON_RED[1], ICON_RED[2], ICON_RED[3], 1) else p.warnBorder:SetEdgeColor(1, 1, 1, 1) end
        Flash(scene.buffButton, RED, flashOn)
    end

    -- 2. The leader calls a burst
    local called = t >= CALL and t < CALL + 1500
    p.pop:SetText(called and DK.CALL or "")
    p.popSub:SetText(called and "Leader" or "")
    if called then
        if (t % 300) < 170 then p.pop:SetColor(POP[1], POP[2], POP[3], 1) else p.pop:SetColor(1, 1, 1, 1) end
    end

    -- 3. My keys, one after the other, and how well each press was timed
    local pressed, last = 0, nil
    for n, s in ipairs(scene.steps) do
        if t >= s.at then
            pressed, last = n, DELTAS[n]
        elseif t >= s.at - 200 then Flash(s.button, GREEN, flashOn)
        elseif t >= s.at - 700 then Flash(s.button, YELLOW, flashOn) end
    end
    local text = pressed > 0 and t < IMPACT + 1700
    p.big:SetText(text and string.format("|c%s%+d ms|r", Hex(last), last) or "")
    for n, r in ipairs(p.rows) do
        local s = scene.steps[n]
        r:SetText(text and s and n <= pressed and string.format("%s  |c%s%+d|r", s.name, Hex(DELTAS[n]), DELTAS[n]) or "")
    end

    -- 4. Everyone's combo as a bar: the mate starts half a second late and catches up
    local running = t >= CALL
    DrawBar(1, t, "You", running and IMPACT or nil)
    DrawBar(2, t, "Leader", running and IMPACT or nil)
    DrawBar(3, t, "Mate", t >= CALL + 1800 and (t < CALL + 3600 and IMPACT + 500 or IMPACT) or nil)
    local line = running and t < IMPACT
    p.marker:SetHidden(not line)
    if line then
        p.marker:ClearAnchors()
        p.marker:SetAnchor(TOPLEFT, p.stage, TOPLEFT, p.barX + BAR_W * min(1, (IMPACT - t) / SPAN), 196)
    end

    -- 5. Everyone's ultimate fills up
    DrawUlt(1, "You", min(100, floor(45 + 70 * t / LOOP)))
    DrawUlt(2, "Leader", 100)
    DrawUlt(3, "Mate", min(100, floor(70 + 25 * t / LOOP)))
    DrawUlt(4, "Sorc", floor(8 + 30 * t / LOOP))

    if not p.swap.lit then p.swap.glow:SetHidden(true) end
    for _, b in ipairs(p.buttons) do
        if not b.lit then b.glow:SetHidden(true) end
    end
end
