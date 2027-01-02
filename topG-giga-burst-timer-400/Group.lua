-- Group burst: leader selection, beacon above the leader, and sharing the impact moment.
local DK = DKPerfect
local EM, WM = EVENT_MANAGER, WINDOW_MANAGER
local abs, max, floor = math.abs, math.max, math.floor

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local PROTOCOL_ID, PROTOCOL_NAME = 497, "DKPerfectBurst"
local CALL, UPDATE, CANCEL, CLAIM = 0, 1, 2, 3
-- Two notes ride on a CANCEL with a "time left" no real message has. Older versions ignore them.
local RELEASE, ASK = 20000, 20010     -- "I give the lead back to the crown" / "who leads?"

local protocol          -- nil if LibGroupBroadcast is missing
local protocolError
local leaderName        -- @name chosen by hand or by a claim; nil = group crown
local iClaimed = false
local outbox = {}       -- CALL/UPDATE/CANCEL share slot "burst", CLAIM uses "claim"
local callId = 0
local heard             -- last call received: { id, impact, updated }
local lastCooldown

-- What a leader's calls look like: the big text and its color, for burst 1 and burst 2.
-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local STYLE_PROTOCOL_ID, STYLE_PROTOCOL_NAME = 511, "DKPerfectCallStyle"
local STYLE_CHARS, NO_COLOR = 24, 32768
local styleProtocol
local styles = {}       -- @name -> { [1 or 2] = { text, color } }: what that leader told
local styleSent = {}    -- burst -> what my group was told
local styleAt = 0

local function Now() return GetGameTimeMilliseconds() end

---------------------------------------------------------------------------
-- Leader
---------------------------------------------------------------------------
local function FindMember(name)
    name = zo_strlower(name)
    if name:sub(1, 1) ~= "@" then name = "@" .. name end
    for i = 1, GetGroupSize() do
        local tag = GetGroupUnitTagByIndex(i)
        if tag and zo_strlower(GetUnitDisplayName(tag) or "") == name then return tag end
    end
end

local lastTag       -- where the chosen leader was found the last time

local function FindLeader()
    if not IsUnitGrouped("player") then return nil end
    local tag = leaderName and (lastTag and GetUnitDisplayName(lastTag) == leaderName and lastTag or FindMember(leaderName))
    lastTag = tag or nil
    -- A chosen leader who is offline hands over to the crown until they are back.
    if not tag or not IsUnitOnline(tag) then tag = GetGroupLeaderUnitTag() end
    if tag == "" then return nil end
    return tag
end

-- Every part of the addon asks who leads, several times a frame. While the frame's update runs
-- (DK.UpdateGroup) they all get the answer that was found at its start; keys, commands, menus and
-- messages from the group ask the game.
local inFrame, frameLeader, frameMine = false, nil, false

function DK.LeaderTag()
    if inFrame then return frameLeader end
    return FindLeader()
end

function DK.IsLeader()
    if inFrame then return frameMine end
    local tag = FindLeader()
    return tag ~= nil and AreUnitsEqual(tag, "player")
end

-- The choice survives /reloadui and a relog, as long as the group is still the same.
local function Remember()
    inFrame = false     -- the leader just changed: ask the game for the rest of this frame
    DK.sv.leaderName, DK.sv.leaderMine, DK.sv.leaderAt = leaderName, iClaimed or nil, leaderName and GetTimeStamp() or nil
    if DK.RefreshSettings then DK.RefreshSettings() end
end

local function CanSend() return protocol ~= nil and (not protocol.IsEnabled or protocol:IsEnabled()) end

function DK.SetLeader(name)
    if not IsUnitGrouped("player") then DK.Notice("You are not in a group.") return end
    if not name or name == "" or zo_strlower(name) == "crown" then
        local mine = iClaimed
        leaderName, iClaimed = nil, false
        Remember()
        -- Everyone followed me, so everyone has to hear that the crown leads again.
        if mine and CanSend() then outbox.claim = { kind = CANCEL, id = 0, code = RELEASE, copies = 2, ends = Now() + 6000 } end
        DK.Notice("Burst leader: the group crown." .. (mine and CanSend() and " Your group has been told." or ""))
        return
    end
    local tag = FindMember(name)
    if not tag then DK.Notice("Not in your group: " .. name) return end
    if AreUnitsEqual(tag, "player") then DK.ClaimLead() return end
    if GetUnitDisplayName(tag) ~= leaderName then
        DK.Notice(GetUnitDisplayName(tag) .. " has to take the lead on their own PC: Group burst > Burst leader > Me.")
    end
end

-- For the settings menu: "crown" or the @name that was chosen.
function DK.LeaderChoice()
    if leaderName and IsUnitGrouped("player") and FindMember(leaderName) then return leaderName end
    return "crown"
end

function DK.LeaderChoices()
    local texts, values = { "The group crown" }, { "crown" }
    if not IsUnitGrouped("player") then return texts, values end
    local crown = GetGroupLeaderUnitTag()
    if crown and crown ~= "" then texts[1] = "The group crown (" .. GetUnitDisplayName(crown) .. ")" end
    texts[2], values[2] = "Me - and tell my group", GetUnitDisplayName("player")
    -- Someone else can only take the lead on their own PC; show them once they have.
    local chosen = DK.LeaderChoice()
    if chosen ~= "crown" and chosen ~= values[2] then texts[3], values[3] = chosen, chosen end
    return texts, values
end

function DK.RestoreLeader()
    local sv = DK.sv
    if leaderName or not sv.leaderName then return end
    local tag = IsUnitGrouped("player") and GetTimeStamp() - (sv.leaderAt or 0) < 6 * 3600 and FindMember(sv.leaderName)
    if not tag then
        sv.leaderName, sv.leaderMine, sv.leaderAt = nil, nil, nil
        return
    end
    leaderName = GetUnitDisplayName(tag)
    iClaimed = sv.leaderMine == true and AreUnitsEqual(tag, "player")
end

-- After a loading screen or a login: someone may have taken the lead meanwhile.
function DK.AskLeader()
    if IsUnitGrouped("player") and CanSend() and not outbox.claim then
        outbox.claim = { kind = CANCEL, id = 0, code = ASK, copies = 1, ends = Now() + 8000 }
    end
end

local function CallKeyBound()
    local ok, bound = pcall(function()
        local layer, category, action = GetActionIndicesFromName("DKP_CALL_BURST")
        if not layer then return true end
        for i = 1, GetMaxBindingsPerAction() do
            local key = GetActionBindingInfo(layer, category, action, i)
            if key and key ~= KEY_INVALID and key ~= 0 then return true end
        end
        return false
    end)
    return not ok or bound
end

-- One line for the leader when the group cannot follow the way things are set.
function DK.LeaderHint()
    if not DK.IsLeader() or not DK.sv.burst then return nil end
    local plan = DK.Plan()
    if not plan then return nil end
    if not CallKeyBound() then return "Bind the call key under Controls > Keybindings > " .. DK.addon .. ", or type /topg call." end
    return nil
end

-- Tells the whole group to follow me.
function DK.ClaimLead()
    if not IsUnitGrouped("player") then DK.Notice("You are not in a group.") return end
    leaderName, iClaimed = GetUnitDisplayName("player"), true
    Remember()
    if CanSend() then
        outbox.claim = { kind = CLAIM, id = 0, copies = 2, ends = Now() + 6000 }
        DK.Notice("You are the burst leader. Your group has been told.")
    else
        DK.Notice("You are the burst leader, but your group could not be told. " .. DK.GroupStatus())
    end
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
-- LibGroupBroadcast packs a message immediately but sends it 0.5s or more later.
-- So the queued message is replaced every frame with a fresh "time until impact" until
-- the broadcast cooldown jumps up, which means it just went out.
local function UpdateOutbox(now)
    if not DK.grouped then
        outbox.burst, outbox.claim, lastCooldown, DK.cooldown, DK.sentNow = nil, nil, nil, nil, false
        return
    end
    local slot = outbox.burst and "burst" or outbox.claim and "claim"
    local cooldown = GetGroupAddOnDataBroadcastCooldownRemainingMS()
    local m = slot and outbox[slot]
    DK.sentNow = lastCooldown ~= nil and cooldown > lastCooldown + 50      -- a broadcast just went out
    if DK.sentNow then
        -- If a part of a crew plan was waiting too, it may have been that one: then send once more.
        local crew = DK.CrewPartSent()
        if m and m.queued then
            if not crew then m.copies = m.copies - 1 end
            m.queued = false
        end
    end
    lastCooldown, DK.cooldown = cooldown, cooldown
    if not m then return end
    local left = m.code or 0
    if m.impact then
        -- One full ping: my press is already ahead of what I see on screen, on the way there and back.
        left = m.impact - now - GetLatency()
    end
    if m.copies <= 0 or now > m.ends or (m.impact and left <= 0) then
        outbox[slot] = nil
        return
    end
    m.queued = protocol:Send({ kind = m.kind, id = m.id, left = left }) or m.queued
end

---------------------------------------------------------------------------
-- The look of a call
---------------------------------------------------------------------------
-- Plain letters only: no color codes, links or pictures in other people's big text.
function DK.CleanCallText(text)
    text = tostring(text or ""):gsub("[^\32-\123\125\126]", "")
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    return text:sub(1, STYLE_CHARS)
end

-- Text and color of the call for burst 1 or 2: my own, or what the leader `from` told.
function DK.CallStyle(line, from)
    local text, color
    if from then
        local s = styles[from] and styles[from][line]
        if s then text, color = s.text, s.color end
    else
        text, color = DK.CleanCallText(DK.sv["callText" .. line]), DK.sv["callColor" .. line]
    end
    if not text or text == "" then text = line == 2 and DK.CALL2 or DK.CALL end
    return text, color or DK.Tint("Popup", "pop")
end

local function MyStyle(line)
    local c = DK.sv["callColor" .. line]
    local color = NO_COLOR
    if c then color = floor(c[1] * 31 + 0.5) * 1024 + floor(c[2] * 31 + 0.5) * 32 + floor(c[3] * 31 + 0.5) end
    return DK.CleanCallText(DK.sv["callText" .. line]), color
end

-- The leader tells the group once, and again when something changes or someone new is there.
local function ShareStyle(now, busy)
    if not styleProtocol or now - styleAt < 500 then return end
    styleAt = now
    if not DK.grouped or not DK.IsLeader() then styleSent = {} return end
    if busy or DK.CrewBusy() or (styleProtocol.IsEnabled and not styleProtocol:IsEnabled()) then return end
    for line = 1, 2 do
        local text, color = MyStyle(line)
        local key = text .. "|" .. color
        if styleSent[line] ~= key then
            local bits = {}
            for i = 1, #text do bits[#bits + 1] = text:byte(i) bits[#bits + 1] = 7 end
            if styleProtocol:Send({ line = line - 1, color = color, words = DK.Pack(bits) }) then styleSent[line] = key end
            return
        end
    end
end

local function OnStyle(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    local name, chars = GetUnitDisplayName(tag), {}
    local read = DK.Reader(data.words)
    for _ = 1, floor(#data.words * 24 / 7) do
        local v = read(7)
        if v == 0 then break end
        chars[#chars + 1] = string.char(v)
    end
    local color
    if data.color < NO_COLOR then
        color = { floor(data.color / 1024) / 31, floor(data.color / 32) % 32 / 31, data.color % 32 / 31 }
    end
    styles[name] = styles[name] or {}
    styles[name][data.line + 1] = { text = DK.CleanCallText(table.concat(chars)), color = color }
end
DK.OnStyleData = OnStyle

local function InitStyle(LGB, handler)
    local p = handler:DeclareProtocol(STYLE_PROTOCOL_ID, STYLE_PROTOCOL_NAME)
    p:AddField(LGB.CreateNumericField("line", { minValue = 0, maxValue = 1 }))
    p:AddField(LGB.CreateNumericField("color", { minValue = 0, maxValue = NO_COLOR }))
    p:AddField(LGB.CreateArrayField(LGB.CreateNumericField("words", { minValue = 0, maxValue = 2 ^ 24 - 1 }), { maxLength = 7 }))
    p:OnData(OnStyle)
    assert(p:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = false }), "call style protocol not accepted")
    styleProtocol = p
end

local function SendBurst(kind, impact)
    if not protocol then return end
    outbox.burst = { kind = kind, id = callId, impact = impact, copies = 2, ends = Now() + 4000 }
end

-- Calls for burst 1 have the numbers 0 to 3, calls for burst 2 the numbers 4 to 7. A version that
-- knows only one burst takes both as a call and runs the burst it has.
local function Announce(combo, line)
    callId = (callId + 1) % 4 + (line == 2 and 4 or 0)
    combo.announced = combo.impact
    SendBurst(CALL, combo.impact)
end

-- Runs after every combo step I press. A group burst is only ever called with the call key (or /topg call):
-- my own skills do not call the group, they only correct the moment of a burst that I called.
function DK.OnLeaderStep(combo)
    if combo.follow or combo.practice or not combo.announced then return end
    if abs(combo.impact - combo.announced) > 60 then
        combo.announced = combo.impact
        -- A call that has not gone out yet simply gets the better time.
        if outbox.burst and outbox.burst.kind == CALL and outbox.burst.copies == 2 then
            outbox.burst.impact = combo.impact
        else
            SendBurst(UPDATE, combo.impact)
        end
    end
end

-- The longest burst combo in my group: mine, and that of every member whose plan I know.
-- line: for burst 1 or 2; mine is then the line-up that is live.
function DK.LongestCombo(line)
    local mine = DK.Plan()
    local longest, who = mine and mine.impact or 0, nil
    if DK.CrewMembers then
        for _, m in ipairs(DK.CrewMembers()) do
            local entry = DK.CrewEntry(m.name)
            local plan = entry and DK.CrewPlan(entry, line)
            if plan and plan.impact > longest then longest, who = plan.impact, m.name end
        end
    end
    return longest, who
end

-- Key: everyone gets time to get ready, then the longest combo of the group starts, and all hits
-- land together at the end. Players with a shorter combo start later.
-- line 2: the second line-up of everyone, with its own key.
function DK.CallBurst(line)
    line = line == 2 and 2 or 1
    if IsUnitGrouped("player") and not DK.IsLeader() then
        DK.Msg("Only the burst leader can call. Type /topg lead to take over.")
        return
    end
    DK.SetLine(line)
    local plan = DK.Plan()
    -- I have no second line-up myself: like everyone else without one I run burst 1.
    if not plan and line == 2 then
        DK.SetLine(1)
        plan = DK.Plan()
    end
    if not plan then DK.Msg("Your setup has no burst skills on your bars.") return end
    local impact = Now() + DK.LeadIn(line) + DK.LongestCombo(line)
    local first = DK.StartCalled(impact, false, line)
    local combo = DK.GetCombo()
    combo.called = true
    local text, color = DK.CallStyle(line)
    DK.Popup(text, "your first skill in ", first - DK.sv.leadMs, color, first)
    if IsUnitGrouped("player") then
        if CanSend() then Announce(combo, line) else DK.Msg("|cFF9900Your group is not told.|r " .. DK.GroupStatus()) end
    end
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
-- mine: a test, shown with my own text and color.
local function Follow(impact, from, line, mine)
    local first = DK.StartCalled(impact, true, line)
    DK.TeamCall(from, impact)
    local now = Now()
    local ends = max(now + 1200, (first or impact) - DK.sv.leadMs)
    local text, color = DK.CallStyle(line, not mine and from or nil)
    DK.Popup(text, from .. (first and ": your first skill in " or ""), ends, color, first)
end

function DK.OnGroupData(tag, data)
    if AreUnitsEqual(tag, "player") then return end
    if data.kind == CANCEL and data.left >= RELEASE - 10 then
        if data.left < ASK then                     -- the sender gives the lead back to the crown
            if leaderName == GetUnitDisplayName(tag) then
                leaderName, iClaimed = nil, false
                Remember()
                DK.Msg("Burst leader: the group crown.")
            end
        else                                        -- someone asks who leads (after a loading screen or /reloadui)
            if iClaimed and CanSend() then outbox.claim = { kind = CLAIM, id = 0, copies = 2, ends = Now() + 8000 } end
            styleSent = {}                          -- and needs the look of my calls again
            DK.AimAgain()
            DK.StackAgain()
        end
        return
    end
    if data.kind == CLAIM then
        local name = GetUnitDisplayName(tag)
        if leaderName ~= name then DK.Msg("Burst leader: |cFFC832" .. name .. "|r") end
        leaderName, iClaimed = name, false
        Remember()
        return
    end
    if not DK.sv.joinCalls or not DK.sv.burst then return end
    local leader = DK.LeaderTag()
    if not leader or not AreUnitsEqual(tag, leader) then return end

    local now = Now()
    local impact = now + data.left
    local same = heard and heard.id == data.id and now < heard.impact + 1000
    if data.kind == CANCEL then
        if same then
            heard = nil
            DK.TeamCall(GetUnitDisplayName(tag), nil)
            local combo = DK.GetCombo()
            if combo and combo.follow then
                DK.StopCombo()
                DK.Popup("CANCELLED", "", now + 1200, { 0.6, 0.6, 0.6 })
            end
        end
    elseif not same then
        -- Not for me if I am dead or somewhere else.
        if IsUnitDead("player") or GetUnitZoneIndex(tag) ~= GetUnitZoneIndex("player")
            or not IsGroupMemberInSameInstanceAsPlayer(tag) then return end
        heard = { id = data.id, impact = impact, updated = data.kind == UPDATE }
        -- Burst 2 only from a leader whose addon knows two bursts: it has told the look of its calls.
        local name = GetUnitDisplayName(tag)
        Follow(impact, name, data.id >= 4 and styles[name] and 2 or 1)
    else
        -- Delays on the way only ever make a message late, so the earliest estimate is the best one.
        if data.kind == UPDATE and not heard.updated then
            heard.updated, heard.impact = true, impact
        elseif data.kind == UPDATE or not heard.updated then
            heard.impact = math.min(heard.impact, impact)
        end
        local combo = DK.GetCombo()
        if combo and combo.follow then DK.MoveImpact(heard.impact) end
        DK.TeamCall(GetUnitDisplayName(tag), heard.impact)
    end
end

-- Shows what a group member sees, without a group.
function DK.GroupTest(line)
    line = line == 2 and 2 or 1
    DK.SetLine(line)
    local plan = DK.Plan()
    if not plan and line == 2 then
        DK.SetLine(1)
        plan = DK.Plan()
    end
    if not plan then DK.Msg("Your setup has no burst skills on your bars.") return end
    DK.Msg(line == 2 and "Pretending the leader called burst 2." or "Pretending the leader called a burst.")
    Follow(Now() + 2000 + plan.impact, "Test leader", line, true)
end

---------------------------------------------------------------------------
-- Beam over the leader
---------------------------------------------------------------------------
-- Built the way RdK Group Tool builds its beam over the crown, because that one is known to work in
-- the game: a top level window with a 3D render space and nothing else; in it a texture 1 metre wide
-- and 256 metres high that stands on the leader's position, uses the depth buffer and always faces
-- the camera. Its picture is white and soft towards the sides, stored the same way as RdK's.
-- The small arrow above the leader's head is this addon's own: it shows through walls.
local world, beam, arrow
local ART = DK.addon .. "/art/"
local BEAM_W, BEAM_H = 1, 256
local HEAD_CM = 260             -- height of the arrow tip above the ground

local function NewWorldTexture(file, usesDepth)
    local t = WM:CreateControl(nil, world, CT_TEXTURE)
    t:Create3DRenderSpace()
    t:SetTexture(ART .. file)
    t:SetDrawLevel(3)
    t:SetHidden(true)
    t:Set3DRenderSpaceUsesDepthBuffer(usesDepth)
    return t
end

local function BuildBeacon()
    world = DK.NewWorld(DK.name .. "World")
    world:SetDrawTier(DT_LOW)
    world:SetDrawLayer(DL_BACKGROUND)
    world:SetDrawLevel(0)
    beam = NewWorldTexture("beam.dds", true)
    beam:Set3DLocalDimensions(BEAM_W, BEAM_H)
    arrow = NewWorldTexture("arrow.dds", false)
    DK.ui.beam, DK.ui.arrow = beam, arrow
end

local function UpdateBeacon(now)
    local tag = DK.sv.beacon and DK.LeaderTag()
    local show = tag and not DK.IsLeader() and IsUnitOnline(tag) and DK.leaderHere and IsGroupMemberInSameInstanceAsPlayer(tag)
    -- /topg test: over my own head for a moment, to see what it looks like.
    if not show and DK.sv.beacon and DK.testUntil and now < DK.testUntil then tag, show = "player", true end
    local x, y, z
    if show then
        _, x, y, z = GetUnitRawWorldPosition(tag)
        if x == 0 and z == 0 then show = false end
    end
    local pointer = show and DK.sv.beaconArrow
    DK.Show3D(beam, show)
    DK.Show3D(arrow, pointer)
    if not show then return end

    local c = DK.color.beam
    local heading = GetPlayerCameraHeading()
    if heading > math.pi then heading = heading - 2 * math.pi end
    -- The beam: on the leader's position. Seen through hills and walls like the aim beam, or hidden
    -- behind them like RdK's. Hidden by the ground it has half of itself under it, like RdK's; seen
    -- through everything it stands on the leader's feet, so that it does not show below the floor.
    local through = DK.sv.beaconThrough and true or false
    local scale = (DK.sv.beaconSize or 100) / 100
    DK.Look3D(beam, BEAM_W * scale, BEAM_H, c[1], c[2], c[3], 0.75, not through)
    local bx, by, bz = WorldPositionToGuiRender3DPosition(x, y, z)
    DK.Place3D(beam, bx, by + (through and BEAM_H / 2 or 0), bz, 0, heading)
    if not pointer then return end
    -- The arrow grows with distance so it stays readable across a battlefield, and bobs a little.
    local _, px, _, pz = GetUnitRawWorldPosition("player")
    local meters = math.sqrt((x - px) ^ 2 + (z - pz) ^ 2) / 100
    local size = max(1.6, meters * 0.06) * scale
    local tip = HEAD_CM + 15 * math.sin(now / 200)
    DK.Look3D(arrow, size, size, c[1], c[2], c[3], 1)
    local ax, ay, az = WorldPositionToGuiRender3DPosition(x, y + tip + size * 50, z)
    DK.Place3D(arrow, ax, ay, az, 0, heading)
end

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
function DK.GroupStatus()
    local text
    if protocol and not CanSend() then text = "Group sync: |cFF9900off|r - turn on \"Allow Sending\" for this addon in the LibGroupBroadcast settings"
    elseif protocol then text = "Group sync: |c33FF33ready|r" .. (protocolError and " (|cFF9900error|r " .. protocolError .. ")" or "")
    elseif protocolError then text = "Group sync: |cFF9900error|r " .. protocolError
    else text = "Group sync: |cFF9900off|r - install and enable the addons LibGroupBroadcast and LibDebugLogger" end
    local tag = DK.LeaderTag()
    if tag then text = text .. "  |  Burst leader: |cFFFFFF" .. GetUnitDisplayName(tag) .. "|r" .. (DK.IsLeader() and " (you)" or "")
    else text = text .. "  |  Not in a group" end
    return text
end

function DK.UpdateGroup(now)
    -- What every part asks in every frame is asked once, here.
    DK.grouped, DK.fighting = IsUnitGrouped("player"), IsUnitInCombat("player")
    frameLeader = FindLeader()
    frameMine = frameLeader ~= nil and AreUnitsEqual(frameLeader, "player")
    inFrame = true
    -- The leader is in my zone: the beams and the ring are only drawn then.
    DK.leaderHere = frameLeader ~= nil and (frameMine or GetUnitZoneIndex(frameLeader) == GetUnitZoneIndex("player"))
    DK.KeepWorlds(now)
    if protocol then UpdateOutbox(now) end
    -- One broadcast holds 32 bytes: a part of a plan or build and the small messages take turns.
    local busy = outbox.burst ~= nil or outbox.claim ~= nil
    ShareStyle(now, busy)
    DK.UpdateCrew(now, busy or DK.TeamQueued())
    -- A small message that waits to go out is only written again when its content changed. While a
    -- call, the leader's name or a part of a plan waits, all of them are written again in every
    -- frame, so that the order in which LibGroupBroadcast sends them stays as it always was.
    DK.rewrite = busy or DK.CrewBusy()
    DK.UpdateTeam(now, busy or (DK.CrewBusy() and not DK.fighting))
    DK.UpdateBuilds(now)
    DK.UpdatePresets(now)
    DK.UpdateAgony(now)
    DK.UpdateStun(now)
    DK.UpdateFrames(now)
    DK.UpdateArea(now)
    DK.UpdateAim(now)
    DK.UpdateSynergy(now)
    DK.UpdateSkills(now)
    UpdateBeacon(now)
    inFrame = false
end

function DK.InitGroup()
    BuildBeacon()
    local LGB = LibGroupBroadcast
    if LGB and LGB.RegisterHandler then
        local ok, result, handler = pcall(function()
            local handler = LGB:RegisterHandler(DK.name)
            handler:SetDisplayName(DK.addon)
            handler:SetDescription("Shares the moment the group burst should land and the look of the call, everyone's ultimate, crowd control, potion and synergy cooldowns, skills that hit with a delay, stamina and magicka, pulls by enemy sets, kill targets, stunned enemies, the leader's stack ring and aim beam, the leader's presets of this addon's settings and, on request, SuperStar builds.")
            local p = handler:DeclareProtocol(PROTOCOL_ID, PROTOCOL_NAME)
            p:AddField(LGB.CreateNumericField("kind", { minValue = 0, maxValue = 3 }))
            p:AddField(LGB.CreateNumericField("id", { minValue = 0, maxValue = 7 }))
            p:AddField(LGB.CreateNumericField("left", { minValue = 0, maxValue = 20470, precision = 10, trimValues = true }))
            p:OnData(DK.OnGroupData)
            assert(p:Finalize({ isRelevantInCombat = true, replaceQueuedMessages = true }), "protocol not accepted")
            return p, handler
        end)
        if ok then protocol = result else protocolError = tostring(result) end
        if ok then
            local crewOk, crewError = pcall(DK.InitCrew, LGB, handler)
            if not crewOk then protocolError = tostring(crewError) end
            local teamOk, teamError = pcall(DK.InitTeam, LGB, handler)
            if not teamOk then protocolError = tostring(teamError) end
            local buildOk, buildError = pcall(DK.InitBuilds, LGB, handler)
            if not buildOk then protocolError = tostring(buildError) end
            local agonyOk, agonyError = pcall(DK.InitAgony, LGB, handler)
            if not agonyOk then protocolError = tostring(agonyError) end
            local stunOk, stunError = pcall(DK.InitStun, LGB, handler)
            if not stunOk then protocolError = tostring(stunError) end
            local framesOk, framesError = pcall(DK.InitFrames, LGB, handler)
            if not framesOk then protocolError = tostring(framesError) end
            local areaOk, areaError = pcall(DK.InitArea, LGB, handler)
            if not areaOk then protocolError = tostring(areaError) end
            local synergyOk, synergyError = pcall(DK.InitSynergy, LGB, handler)
            if not synergyOk then protocolError = tostring(synergyError) end
            local skillsOk, skillsError = pcall(DK.InitSkills, LGB, handler)
            if not skillsOk then protocolError = tostring(skillsError) end
            local styleOk, styleError = pcall(InitStyle, LGB, handler)
            if not styleOk then protocolError = tostring(styleError) end
            local aimOk, aimError = pcall(DK.InitAim, LGB, handler)
            if not aimOk then protocolError = tostring(aimError) end
        end
    end

    EM:RegisterForEvent(DK.name .. "Group", EVENT_GROUP_MEMBER_LEFT, function(_, _, _, isLocalPlayer, _, displayName)
        -- A leader who leaves is no longer the leader, even if invited again.
        if isLocalPlayer or not IsUnitGrouped("player")
            or (leaderName and displayName and zo_strlower(displayName) == zo_strlower(leaderName)) then
            leaderName, iClaimed = nil, false
            Remember()
        elseif DK.RefreshSettings then DK.RefreshSettings() end
    end)
    local warned = false
    EM:RegisterForEvent(DK.name .. "Group", EVENT_GROUP_MEMBER_JOINED, function()
        -- New members need to know who leads, and what my calls and my aim beam look like.
        styleSent = {}
        DK.AimAgain()
        if iClaimed and CanSend() then
            outbox.claim = { kind = CLAIM, id = 0, copies = 2, ends = Now() + 8000 }
        end
        if not protocol and not warned then
            warned = true
            DK.Msg(DK.GroupStatus())
        end
        if DK.RefreshSettings then DK.RefreshSettings() end
    end)
end
