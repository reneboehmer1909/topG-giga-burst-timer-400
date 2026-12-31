-- Group burst: leader selection, beacon above the leader, and sharing the impact moment.
local DK = DKPerfect
local EM, WM = EVENT_MANAGER, WINDOW_MANAGER
local abs, max, floor = math.abs, math.max, math.floor

-- NOTE: must be reserved on https://wiki.esoui.com/LibGroupBroadcast_IDs before a public release.
local PROTOCOL_ID, PROTOCOL_NAME = 497, "DKPerfectBurst"
local CALL, UPDATE, CANCEL, CLAIM = 0, 1, 2, 3

local protocol          -- nil if LibGroupBroadcast is missing
local protocolError
local leaderName        -- @name chosen by hand or by a claim; nil = group crown
local iClaimed = false
local outbox = {}       -- CALL/UPDATE/CANCEL share slot "burst", CLAIM uses "claim"
local callId = 0
local heard             -- last call received: { id, impact, updated }
local lastCooldown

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

function DK.LeaderTag()
    if not IsUnitGrouped("player") then return nil end
    local tag = leaderName and FindMember(leaderName) or GetGroupLeaderUnitTag()
    if tag == "" then return nil end
    return tag
end

function DK.IsLeader()
    local tag = DK.LeaderTag()
    return tag ~= nil and AreUnitsEqual(tag, "player")
end

-- The choice survives /reloadui and a relog, as long as the group is still the same.
local function Remember()
    DK.sv.leaderName, DK.sv.leaderMine, DK.sv.leaderAt = leaderName, iClaimed or nil, leaderName and GetTimeStamp() or nil
    if DK.RefreshSettings then DK.RefreshSettings() end
end

function DK.SetLeader(name)
    if not IsUnitGrouped("player") then DK.Notice("You are not in a group.") return end
    if not name or name == "" or zo_strlower(name) == "crown" then
        leaderName, iClaimed = nil, false
        Remember()
        DK.Notice("Burst leader: the group crown.")
        return
    end
    local tag = FindMember(name)
    if not tag then DK.Notice("Not in your group: " .. name) return end
    if AreUnitsEqual(tag, "player") then DK.ClaimLead() return end
    leaderName, iClaimed = GetUnitDisplayName(tag), false
    Remember()
    DK.Notice("Burst leader (only for you): " .. leaderName)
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
    for i = 1, GetGroupSize() do
        local tag = GetGroupUnitTagByIndex(i)
        local name = tag and GetUnitDisplayName(tag)
        if name and name ~= "" then
            texts[#texts + 1] = AreUnitsEqual(tag, "player") and "Me - and tell my group" or name
            values[#values + 1] = name
        end
    end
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
    if iClaimed and protocol then outbox.claim = { kind = CLAIM, id = 0, copies = 2, ends = Now() + 8000 } end
end

function DK.LeaderFromTarget()
    local name = GetUnitDisplayName("reticleover")
    if not name or name == "" then DK.Msg("Aim at a group member first.") return end
    DK.SetLeader(name)
end

-- Tells the whole group to follow me.
function DK.ClaimLead()
    if not IsUnitGrouped("player") then DK.Notice("You are not in a group.") return end
    leaderName, iClaimed = GetUnitDisplayName("player"), true
    Remember()
    if protocol then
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
    local slot = outbox.burst and "burst" or outbox.claim and "claim"
    local cooldown = GetGroupAddOnDataBroadcastCooldownRemainingMS()
    local m = slot and outbox[slot]
    if lastCooldown and cooldown > lastCooldown + 50 then
        -- If a part of a crew plan was waiting too, it may have been that one: then send once more.
        local crew = DK.CrewPartSent()
        if m and m.queued then
            if not crew then m.copies = m.copies - 1 end
            m.queued = false
        end
    end
    lastCooldown = cooldown
    if not m then return end
    local left = 0
    if m.impact then
        -- One full ping: my press is already ahead of what I see on screen, on the way there and back.
        left = m.impact - now - GetLatency()
    end
    if m.copies <= 0 or now > m.ends or (m.impact and left <= 0) or not IsUnitGrouped("player") then
        outbox[slot] = nil
        return
    end
    m.queued = protocol:Send({ kind = m.kind, id = m.id, left = left }) or m.queued
end

local function SendBurst(kind, impact)
    if not protocol then return end
    outbox.burst = { kind = kind, id = callId, impact = impact, copies = 2, ends = Now() + 4000 }
end

local function Announce(combo)
    callId = (callId + 1) % 8
    combo.announced = combo.impact
    SendBurst(CALL, combo.impact)
end

-- Runs after every combo step I press.
function DK.OnLeaderStep(combo)
    if combo.follow or combo.practice then return end
    if combo.announced then
        if abs(combo.impact - combo.announced) > 60 then
            combo.announced = combo.impact
            -- A call that has not gone out yet simply gets the better time.
            if outbox.burst and outbox.burst.kind == CALL and outbox.burst.copies == 2 then
                outbox.burst.impact = combo.impact
            else
                SendBurst(UPDATE, combo.impact)
            end
        end
        return
    end
    local mode = DK.sv.announce
    if (mode == "first" or (mode == "second" and combo.numCasts >= 2)) and DK.IsLeader() then Announce(combo) end
end

function DK.OnComboAbandoned(combo)
    if combo.announced then SendBurst(CANCEL) end
end

-- Key: countdown first, so that even slow combos fit in.
function DK.CallBurst()
    if IsUnitGrouped("player") and not DK.IsLeader() then
        DK.Msg("Only the burst leader can call. Type /topg lead to take over.")
        return
    end
    local plan = DK.Plan()
    if not plan then DK.Msg("Your setup has no burst skills on your bars.") return end
    local start = Now() + DK.sv.leadIn
    DK.StartCalled(start + plan.impact, false)
    local combo = DK.GetCombo()
    combo.called = true
    DK.Popup("PREPARE BURST", "Start when your first skill flashes", start - DK.sv.leadMs)
    if IsUnitGrouped("player") then Announce(combo) end
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local function Follow(impact, from)
    local first = DK.StartCalled(impact, true)
    local now = Now()
    local ends = max(now + 1200, (first or impact) - DK.sv.leadMs)
    DK.Popup("PREPARE BURST", from, ends)
end

function DK.OnGroupData(tag, data)
    if AreUnitsEqual(tag, "player") then return end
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
            local combo = DK.GetCombo()
            if combo and combo.follow then
                DK.StopCombo()
                DK.Popup("CANCELLED", "", now + 1200, { 0.6, 0.6, 0.6 })
            end
        end
    elseif not same then
        heard = { id = data.id, impact = impact, updated = data.kind == UPDATE }
        Follow(impact, GetUnitDisplayName(tag))
    else
        -- Delays on the way only ever make a message late, so the earliest estimate is the best one.
        if data.kind == UPDATE and not heard.updated then
            heard.updated, heard.impact = true, impact
        elseif data.kind == UPDATE or not heard.updated then
            heard.impact = math.min(heard.impact, impact)
        end
        local combo = DK.GetCombo()
        if combo and combo.follow then DK.MoveImpact(heard.impact) end
    end
end

-- Shows what a group member sees, without a group.
function DK.GroupTest()
    local plan = DK.Plan()
    if not plan then DK.Msg("Your setup has no burst skills on your bars.") return end
    DK.Msg("Pretending the leader called a burst.")
    Follow(Now() + 2000 + plan.impact, "Test leader")
end

---------------------------------------------------------------------------
-- Beacon
---------------------------------------------------------------------------
local world, beam, arrow
local ART = DK.addon .. "/art/"
local HEAD_CM = 260             -- height of the arrow tip above the ground

local function NewWorldTexture(file)
    local t = WM:CreateControl(nil, world, CT_TEXTURE)
    t:Create3DRenderSpace()
    t:SetTexture(ART .. file)
    t:SetColor(1, 0.05, 0.02, 1)
    t:Set3DRenderSpaceUsesDepthBuffer(false)    -- visible through walls and players
    t:SetHidden(true)
    return t
end

local function BuildBeacon()
    world = WM:CreateTopLevelWindow(DK.name .. "World")
    world:SetAnchorFill(GuiRoot)
    world:SetMouseEnabled(false)
    world:SetDrawLayer(DL_BACKGROUND)
    world:SetDrawTier(DT_LOW)
    world:Create3DRenderSpace()
    local fragment = ZO_SimpleSceneFragment:New(world)
    HUD_SCENE:AddFragment(fragment)
    HUD_UI_SCENE:AddFragment(fragment)
    beam, arrow = NewWorldTexture("beam.dds"), NewWorldTexture("arrow.dds")
end

local function UpdateBeacon(now)
    local tag = DK.sv.beacon and DK.LeaderTag()
    local show = tag and not AreUnitsEqual(tag, "player") and IsUnitOnline(tag)
        and GetUnitZoneIndex(tag) == GetUnitZoneIndex("player") and IsGroupMemberInSameInstanceAsPlayer(tag)
    local x, y, z
    if show then
        _, x, y, z = GetUnitWorldPosition(tag)
        if x == 0 and z == 0 then show = false end
    end
    beam:SetHidden(not show)
    arrow:SetHidden(not show)
    if not show then return end

    local _, px, _, pz = GetUnitWorldPosition("player")
    local meters = math.sqrt((x - px) ^ 2 + (z - pz) ^ 2) / 100
    local heading = GetPlayerCameraHeading()
    -- Grows with distance so it stays readable across a battlefield; bobs a little to catch the eye.
    local size = max(1.6, meters * 0.06)
    local tip = HEAD_CM + 15 * math.sin(now / 200)
    arrow:Set3DLocalDimensions(size, size)
    arrow:Set3DRenderSpaceOrigin(WorldPositionToGuiRender3DPosition(x, y + tip + size * 50, z))
    arrow:Set3DRenderSpaceOrientation(0, heading, 0)
    local height = 80
    beam:Set3DLocalDimensions(max(0.8, meters * 0.02), height)
    beam:Set3DRenderSpaceOrigin(WorldPositionToGuiRender3DPosition(x, y + tip + size * 100 + height * 50, z))
    beam:Set3DRenderSpaceOrientation(0, heading, 0)
end

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
function DK.GroupStatus()
    local text
    if protocol then text = "Group sync: |c33FF33ready|r" .. (protocolError and " (crew plans: |cFF9900error|r " .. protocolError .. ")" or "")
    elseif protocolError then text = "Group sync: |cFF9900error|r " .. protocolError
    else text = "Group sync: |cFF9900off|r - install and enable the addons LibGroupBroadcast and LibDebugLogger" end
    local tag = DK.LeaderTag()
    if tag then text = text .. "  |  Burst leader: |cFFFFFF" .. GetUnitDisplayName(tag) .. "|r" .. (DK.IsLeader() and " (you)" or "")
    else text = text .. "  |  Not in a group" end
    return text
end

function DK.UpdateGroup(now)
    if protocol then UpdateOutbox(now) end
    DK.UpdateCrew(now, outbox.burst ~= nil or outbox.claim ~= nil)
    UpdateBeacon(now)
end

function DK.InitGroup()
    BuildBeacon()
    local LGB = LibGroupBroadcast
    if LGB and LGB.RegisterHandler then
        local ok, result, handler = pcall(function()
            local handler = LGB:RegisterHandler(DK.name)
            handler:SetDisplayName(DK.addon)
            handler:SetDescription("Shares the moment the group burst should land.")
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
        end
    end

    EM:RegisterForEvent(DK.name .. "Group", EVENT_GROUP_MEMBER_LEFT, function()
        if not IsUnitGrouped("player") then
            leaderName, iClaimed = nil, false
            Remember()
        elseif DK.RefreshSettings then DK.RefreshSettings() end
    end)
    local warned = false
    EM:RegisterForEvent(DK.name .. "Group", EVENT_GROUP_MEMBER_JOINED, function()
        -- New members need to know who leads.
        if iClaimed and protocol then
            outbox.claim = { kind = CLAIM, id = 0, copies = 2, ends = Now() + 8000 }
        end
        if not protocol and not warned then
            warned = true
            DK.Msg(DK.GroupStatus())
        end
        if DK.RefreshSettings then DK.RefreshSettings() end
    end)
end
