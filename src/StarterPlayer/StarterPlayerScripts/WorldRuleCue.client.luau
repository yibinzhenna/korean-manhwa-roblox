--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local BattleRemotes = require(ReplicatedStorage.BattleRemotes)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)
script.Parent:WaitForChild("ArenaScenery")
local ArenaScenery = require(script.Parent.ArenaScenery)

local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
local INK = Color3.fromRGB(23, 25, 40)
local TBATE_ACCENT = Color3.fromRGB(133, 245, 217)
local ORV_ACCENT = Color3.fromRGB(189, 210, 255)
local SHADOW_ACCENT = Color3.fromRGB(135, 92, 244)
local SHADOW_FILL = Color3.fromRGB(36, 24, 74)
local SHADOW_GLOW = Color3.fromRGB(195, 168, 255)
local LATTICE_READY = "Aether Lattice ready · -15%"
local LATTICE_SPENT = "Aether Lattice spent"

type CuePayload = {
	id: number,
	round: number,
	aetherLattice: BattleRemotes.AetherLatticeCue?,
	scenarioDirective: BattleRemotes.ScenarioDirectiveCue?,
	shadowWave: BattleRemotes.ShadowWaveCue?,
}

type ActiveBattle = {
	id: number,
	worldId: "world_tbate" | "world_orv" | "world_sololeveling",
	allyNames: { [string]: string },
	lastRound: number,
	cueState: CuePayload?,
}

local latestId = 0
local current: ActiveBattle? = nil
local fallbackGui: ScreenGui? = nil
local badge: Frame? = nil
local caption: TextLabel? = nil
local outline: UIStroke? = nil
local flash: Tween? = nil

local function stopFlash()
	if flash then
		flash:Cancel()
		flash:Destroy()
		flash = nil
	end
end

local function clearBadge()
	stopFlash()
	if badge then
		badge:Destroy()
		badge, caption, outline = nil, nil, nil
	end
end

local function showCue(active: ActiveBattle, payload: CuePayload)
	-- Defer mounting until the arena has handled the current batch of battle events.
	if current ~= active or active.cueState ~= payload then
		return
	end
	local lattice = payload.aetherLattice
	local directive = payload.scenarioDirective
	local wave = payload.shadowWave
	local isSoloLeveling = active.worldId == "world_sololeveling"
	local text: string
	local targetUid: string? = nil
	local accent: Color3
	if active.worldId == "world_tbate" and lattice and lattice.round == payload.round then
		text = if lattice.absorbed then LATTICE_SPENT else LATTICE_READY
		accent = TBATE_ACCENT
	elseif active.worldId == "world_orv" and directive and payload.round == 1 then
		text = "Scenario target"
		targetUid = directive.targetUid
		accent = ORV_ACCENT
	elseif isSoloLeveling and wave and wave.round == payload.round and #wave.escortUids > 0 then
		text = if wave.active then "SHADOW WAVE! Escorts +10%" else "Shadow Wave next round"
		accent = SHADOW_FILL
	else
		clearBadge()
		return
	end

	local arena = playerGui:FindFirstChild("MurimArena")
	local root = if arena and arena:IsA("ScreenGui") then arena:FindFirstChild("Root") else nil
	local field = if root then root:FindFirstChild("Field") else nil
	local unit = if targetUid and field then field:FindFirstChild(targetUid) else nil
	local marker = if unit and unit:IsA("Frame") and unit.Visible then unit else nil
	if targetUid and not marker then
		text ..= ": " .. (active.allyNames[targetUid] or "Ally " .. targetUid)
	end

	local stagePanel = if root then root:FindFirstChild("StagePanel") else nil
	local markerOffset = -10
	if marker and stagePanel and stagePanel:IsA("GuiObject") then
		local unitTopLeft, unitSize = marker.AbsolutePosition, marker.AbsoluteSize
		local panelTopLeft, panelSize = stagePanel.AbsolutePosition, stagePanel.AbsoluteSize
		local centerX = unitTopLeft.X + unitSize.X / 2
		local nearHeader = centerX + unitSize.X > panelTopLeft.X
			and centerX < panelTopLeft.X + panelSize.X
			and unitTopLeft.Y + unitSize.Y < panelTopLeft.Y + panelSize.Y + 26
		if nearHeader then
			markerOffset = 14
		end
	end
	local parent: Instance? = marker or stagePanel or (if isSoloLeveling then nil else arena)
	if not parent then
		if not fallbackGui then
			local gui = Instance.new("ScreenGui")
			gui.Name = "WorldRuleCues"
			gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
			gui.DisplayOrder = 2
			gui.ResetOnSpawn = false
			gui.Parent = playerGui
			fallbackGui = gui
		end
		parent = fallbackGui
	end

	if not badge or badge.Parent ~= parent then
		clearBadge()
		local mount = Instance.new("Frame")
		mount.Name = "WorldRuleCue"
		mount.BackgroundTransparency = 1
		mount.AnchorPoint = Vector2.new(0.5, if marker then 1 else 0)
		mount.Size = if marker then UDim2.fromOffset(178, 30) else UDim2.fromOffset(248, 26)
		mount.ZIndex = 35

		local shadow = Instance.new("Frame")
		shadow.BackgroundColor3 = INK
		shadow.BorderSizePixel = 0
		shadow.Position = UDim2.fromOffset(3, 3)
		shadow.Size = UDim2.fromScale(1, 1)
		shadow.ZIndex = 35
		shadow.Parent = mount

		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundColor3 = accent
		label.BorderSizePixel = 0
		label.Font = Enum.Font.GothamBold
		label.TextColor3 = if isSoloLeveling then Color3.fromRGB(245, 239, 255) else INK
		label.TextSize = if marker then 22 else 15
		label.TextTruncate = Enum.TextTruncate.AtEnd
		label.ZIndex = 36
		label.Parent = mount

		local stroke = Instance.new("UIStroke")
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Color = INK
		stroke.Thickness = 2
		stroke.Parent = label
		mount.Parent = parent
		badge, caption, outline = mount, label, stroke
	end

	if badge then
		badge.Position = if marker
			then UDim2.new(0.5, 0, 1, markerOffset)
			elseif stagePanel then UDim2.new(0.5, 0, 0, 114)
			else UDim2.new(0.5, 0, 0, 124)
	end
	if caption and outline then
		local reduced = WebtoonPanel.isReducedMotion()
		if isSoloLeveling and wave then
			outline.Color = if wave.active then SHADOW_GLOW else SHADOW_ACCENT
		elseif reduced then
			stopFlash()
			outline.Color = INK
		elseif caption.Text == LATTICE_READY and text == LATTICE_SPENT then
			stopFlash()
			outline.Color = Color3.new(1, 1, 1)
			local animation = TweenService:Create(outline, TweenInfo.new(0.18), { Color = INK })
			flash = animation
			animation:Play()
		end
		caption.Text = text
	end
end

BattleRemotes.get(BattleRemotes.BattleStart).OnClientEvent:Connect(function(payload: BattleRemotes.StartPayload)
	local previous = current
	if payload.id < latestId or (payload.id == latestId and not previous) then
		return
	end
	latestId = payload.id
	current = nil
	clearBadge()
	if payload.storyline ~= true or payload.mode ~= "story" then
		return
	end
	local worldId = payload.worldId
		or ArenaScenery.worldIdForBattle(payload.mode, payload.storyline, payload.stage, payload.stageName, nil)
	if worldId ~= "world_tbate" and worldId ~= "world_orv" and worldId ~= "world_sololeveling" then
		return
	end
	local allyNames = {}
	for _, ally in payload.allies do
		allyNames[ally.uid] = ally.name
	end
	-- A Shadow Wave resync rebuilds the badge without admitting older round payloads.
	local lastRound = if worldId == "world_sololeveling"
			and previous
			and previous.id == payload.id
		then previous.lastRound
		else 0
	current = { id = payload.id, worldId = worldId, allyNames = allyNames, lastRound = lastRound, cueState = nil }
end)

local function updateCue(payload: CuePayload)
	local active = current
	if not active or payload.id ~= active.id or payload.round < active.lastRound then
		return
	end
	active.lastRound = payload.round
	active.cueState = payload
	task.defer(showCue, active, payload)
end

BattleRemotes.get(BattleRemotes.BattleRound).OnClientEvent:Connect(updateCue)
BattleRemotes.get(BattleRemotes.BattleAction).OnClientEvent:Connect(updateCue)
BattleRemotes.get(BattleRemotes.BattleEnd).OnClientEvent:Connect(function(payload: BattleRemotes.EndPayload)
	if current and payload.id == current.id then
		current = nil
		clearBadge()
	end
end)
