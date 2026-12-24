--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RemotesModule = require(ReplicatedStorage.Shared.Remotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)
local Theme = UITheme.Webtoon
local Chrome = Theme.Chrome
script.Parent:WaitForChild("SummonUI") -- sibling modules may be cloned after this script starts
local SummonUI = require(script.Parent.SummonUI)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

type StateData = {
	qi: number,
	realmIndex: number,
	realmName: string,
	isMeditating: boolean,
	passiveQiPerSec: number,
	meditateQiBonus: number,
	nextRealmName: string?,
	nextRealmQiRequired: number?,
	spiritStones: number,
	qiMultiplier: number,
	prologueCompleted: boolean,
	tutorialSummonClaimed: boolean,
	ownedCharacters: { [string]: number },
	characterCount: number,
	characterQiBonus: number,
}

local currentState: StateData? = nil

local function createHUD(): ScreenGui
	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "CultivationHUD"
	screenGui.ResetOnSpawn = false
	screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local mainFrame = Instance.new("Frame")
	mainFrame.Name = "MainFrame"
	mainFrame.Size = UDim2.new(0, 400, 0, 350)
	mainFrame.Position = UDim2.new(1, -420, 0, 20)
	mainFrame.BackgroundColor3 = Chrome.NavyPanel
	mainFrame.BorderSizePixel = 0
	mainFrame.Parent = screenGui

	WebtoonPanel.chunkyFrame(mainFrame, { bevel = Chrome.GoldBevel })

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, UITheme.Sizes.Padding)
	padding.PaddingBottom = UDim.new(0, UITheme.Sizes.Padding)
	padding.PaddingLeft = UDim.new(0, UITheme.Sizes.Padding)
	padding.PaddingRight = UDim.new(0, UITheme.Sizes.Padding)
	padding.Parent = mainFrame

	local realmLabel = Instance.new("TextLabel")
	realmLabel.Name = "RealmLabel"
	realmLabel.Size = UDim2.new(1, 0, 0, 30)
	realmLabel.Position = UDim2.new(0, 0, 0, 0)
	realmLabel.BackgroundTransparency = 1
	realmLabel.Text = "Training"
	realmLabel.TextColor3 = Chrome.Gold
	realmLabel.FontFace = Theme.Faces.Heading
	realmLabel.TextSize = Theme.TextSize.Heading
	realmLabel.TextXAlignment = Enum.TextXAlignment.Left
	realmLabel.Parent = mainFrame

	local qiLabel = Instance.new("TextLabel")
	qiLabel.Name = "QiLabel"
	qiLabel.Size = UDim2.new(1, 0, 0, 24)
	qiLabel.Position = UDim2.new(0, 0, 0, 40)
	qiLabel.BackgroundTransparency = 1
	qiLabel.Text = "Energy: 0"
	qiLabel.TextColor3 = Chrome.IceText
	qiLabel.FontFace = Theme.Faces.Caption
	qiLabel.TextSize = Theme.TextSize.Dialogue
	qiLabel.TextXAlignment = Enum.TextXAlignment.Left
	qiLabel.Parent = mainFrame

	local qiRateLabel = Instance.new("TextLabel")
	qiRateLabel.Name = "QiRateLabel"
	qiRateLabel.Size = UDim2.new(1, 0, 0, 20)
	qiRateLabel.Position = UDim2.new(0, 0, 0, 68)
	qiRateLabel.BackgroundTransparency = 1
	qiRateLabel.Text = "+1 Energy/sec"
	qiRateLabel.TextColor3 = Chrome.Emerald
	qiRateLabel.FontFace = Theme.Faces.Caption
	qiRateLabel.TextSize = Theme.TextSize.Caption
	qiRateLabel.TextXAlignment = Enum.TextXAlignment.Left
	qiRateLabel.Parent = mainFrame

	local spiritStonesLabel = Instance.new("TextLabel")
	spiritStonesLabel.Name = "SpiritStonesLabel"
	spiritStonesLabel.Size = UDim2.new(1, 0, 0, 20)
	spiritStonesLabel.Position = UDim2.new(0, 0, 0, 90)
	spiritStonesLabel.BackgroundTransparency = 1
	spiritStonesLabel.Text = "Won: 100"
	spiritStonesLabel.TextColor3 = Chrome.IceText
	spiritStonesLabel.FontFace = Theme.Faces.Caption
	spiritStonesLabel.TextSize = Theme.TextSize.Caption
	spiritStonesLabel.TextXAlignment = Enum.TextXAlignment.Left
	spiritStonesLabel.Parent = mainFrame

	local companionsLabel = Instance.new("TextLabel")
	companionsLabel.Name = "CompanionsLabel"
	companionsLabel.Size = UDim2.new(1, 0, 0, 20)
	companionsLabel.Position = UDim2.new(0, 0, 0, 90)
	companionsLabel.BackgroundTransparency = 1
	companionsLabel.Text = ""
	companionsLabel.TextColor3 = Chrome.GoldBevel
	companionsLabel.FontFace = Theme.Faces.Caption
	companionsLabel.TextSize = Theme.TextSize.Caption
	companionsLabel.TextXAlignment = Enum.TextXAlignment.Right
	companionsLabel.Parent = mainFrame

	local progressFrame = Instance.new("Frame")
	progressFrame.Name = "ProgressFrame"
	progressFrame.Size = UDim2.new(1, 0, 0, 24)
	progressFrame.Position = UDim2.new(0, 0, 0, 120)
	progressFrame.BackgroundColor3 = Chrome.NavyElevated
	progressFrame.BorderSizePixel = 0
	progressFrame.Parent = mainFrame

	local progressCorner = Instance.new("UICorner")
	progressCorner.CornerRadius = UDim.new(0, 4)
	progressCorner.Parent = progressFrame

	local progressBar = Instance.new("Frame")
	progressBar.Name = "ProgressBar"
	progressBar.Size = UDim2.new(0, 0, 1, 0)
	progressBar.BackgroundColor3 = Chrome.Emerald
	progressBar.BorderSizePixel = 0
	progressBar.Parent = progressFrame

	local progressBarCorner = Instance.new("UICorner")
	progressBarCorner.CornerRadius = UDim.new(0, 4)
	progressBarCorner.Parent = progressBar

	local progressLabel = Instance.new("TextLabel")
	progressLabel.Name = "ProgressLabel"
	progressLabel.Size = UDim2.new(1, 0, 1, 0)
	progressLabel.BackgroundTransparency = 1
	progressLabel.Text = "0 / 100"
	progressLabel.TextColor3 = Chrome.IceText
	progressLabel.FontFace = Theme.Faces.Action
	progressLabel.TextSize = Theme.TextSize.Caption
	progressLabel.ZIndex = 2
	progressLabel.Parent = progressFrame

	local meditateButton = Instance.new("TextButton")
	meditateButton.Name = "MeditateButton"
	meditateButton.Size = UDim2.new(1, 0, 0, 44)
	meditateButton.Position = UDim2.new(0, 0, 0, 160)
	meditateButton.BackgroundColor3 = Chrome.Ice
	meditateButton.Text = "Begin Training"
	meditateButton.TextColor3 = Chrome.IceText
	meditateButton.FontFace = Theme.Faces.Caption
	meditateButton.TextSize = Theme.TextSize.Dialogue
	meditateButton.BorderSizePixel = 0
	meditateButton.Parent = mainFrame

	WebtoonPanel.chunkyButton(meditateButton, { tone = "Ice" })

	local breakthroughButton = Instance.new("TextButton")
	breakthroughButton.Name = "BreakthroughButton"
	breakthroughButton.Size = UDim2.new(1, 0, 0, 44)
	breakthroughButton.Position = UDim2.new(0, 0, 0, 216)
	breakthroughButton.BackgroundColor3 = Chrome.NavyElevated
	breakthroughButton.Text = "Upgrade Locked"
	breakthroughButton.TextColor3 = Chrome.IceText
	breakthroughButton.FontFace = Theme.Faces.Caption
	breakthroughButton.TextSize = Theme.TextSize.Dialogue
	breakthroughButton.BorderSizePixel = 0
	breakthroughButton.Parent = mainFrame

	WebtoonPanel.chunkyButton(breakthroughButton, { tone = "Navy" })

	local summonButton = Instance.new("TextButton")
	summonButton.Name = "SummonButton"
	summonButton.Size = UDim2.new(1, 0, 0, 44)
	summonButton.Position = UDim2.new(0, 0, 0, 272)
	summonButton.BackgroundColor3 = Chrome.Gold
	summonButton.Text = "Summon Fighters"
	summonButton.TextColor3 = Chrome.InkOuter
	summonButton.FontFace = Theme.Faces.Caption
	summonButton.TextSize = Theme.TextSize.Dialogue
	summonButton.BorderSizePixel = 0
	summonButton.Parent = mainFrame

	WebtoonPanel.chunkyButton(summonButton, { tone = "Gold" })

	return screenGui
end

local function updateHUD(gui: ScreenGui, state: StateData)
	local mainFrame = gui:FindFirstChild("MainFrame") :: Frame
	if not mainFrame then
		return
	end

	local realmLabel = mainFrame:FindFirstChild("RealmLabel") :: TextLabel
	local qiLabel = mainFrame:FindFirstChild("QiLabel") :: TextLabel
	local qiRateLabel = mainFrame:FindFirstChild("QiRateLabel") :: TextLabel
	local spiritStonesLabel = mainFrame:FindFirstChild("SpiritStonesLabel") :: TextLabel
	local companionsLabel = mainFrame:FindFirstChild("CompanionsLabel") :: TextLabel
	local progressFrame = mainFrame:FindFirstChild("ProgressFrame") :: Frame
	local progressBar = progressFrame:FindFirstChild("ProgressBar") :: Frame
	local progressLabel = progressFrame:FindFirstChild("ProgressLabel") :: TextLabel
	local meditateButton = mainFrame:FindFirstChild("MeditateButton") :: TextButton
	local breakthroughButton = mainFrame:FindFirstChild("BreakthroughButton") :: TextButton

	realmLabel.Text = `Training Rank {state.realmIndex}`

	qiLabel.Text = string.format("Energy: %.1f", state.qi)

	local qiPerSec = state.passiveQiPerSec
	if state.isMeditating then
		qiPerSec += state.meditateQiBonus
	end
	qiPerSec *= state.qiMultiplier
	local multiplierText = if state.qiMultiplier > 1.0 then string.format(" (×%.2f)", state.qiMultiplier) else ""
	qiRateLabel.Text = string.format(
		"+%.1f Energy/sec%s%s",
		qiPerSec,
		if state.isMeditating then " [Training]" else "",
		multiplierText
	)

	spiritStonesLabel.Text = string.format("Won: %d", state.spiritStones)
	companionsLabel.Text = if state.characterCount > 0
		then string.format(
			"Companions: %d (Energy +%d%%)",
			state.characterCount,
			math.floor((state.characterQiBonus - 1) * 100 + 0.5)
		)
		else ""

	if state.nextRealmName and state.nextRealmQiRequired then
		local progress = math.clamp(state.qi / state.nextRealmQiRequired, 0, 1)
		progressBar.Size = UDim2.new(progress, 0, 1, 0)
		progressLabel.Text = string.format("%.0f / %d", state.qi, state.nextRealmQiRequired)

		local canBreakthrough = state.qi >= state.nextRealmQiRequired
		breakthroughButton.Text = if canBreakthrough
			then `Upgrade to Rank {state.realmIndex + 1}`
			else `Next: Rank {state.realmIndex + 1}`
		breakthroughButton.BackgroundColor3 = if canBreakthrough then Chrome.Gold else Chrome.NavyElevated
		breakthroughButton.TextColor3 = if canBreakthrough then Chrome.InkOuter else Chrome.IceText
	else
		progressBar.Size = UDim2.new(1, 0, 1, 0)
		progressLabel.Text = "Max Rank"
		breakthroughButton.Text = "Max Rank Reached"
		breakthroughButton.BackgroundColor3 = Chrome.NavyElevated
		breakthroughButton.TextColor3 = Chrome.IceText
	end

	meditateButton.Text = if state.isMeditating then "End Training" else "Begin Training"
	meditateButton.BackgroundColor3 = if state.isMeditating then Chrome.Emerald else Chrome.Ice
end

local function onStateSync(state: StateData)
	currentState = state
	local gui = playerGui:FindFirstChild("CultivationHUD") :: ScreenGui?
	if gui then
		updateHUD(gui, state)
	end
end

local function setupHUD()
	local gui = createHUD()
	-- Retired clicker HUD. Keep its ScreenGui mounted for existing lookups.
	gui.Enabled = false
	gui.Parent = playerGui

	local mainFrame = gui:FindFirstChild("MainFrame") :: Frame
	local meditateButton = mainFrame:FindFirstChild("MeditateButton") :: TextButton
	local breakthroughButton = mainFrame:FindFirstChild("BreakthroughButton") :: TextButton
	local summonButton = mainFrame:FindFirstChild("SummonButton") :: TextButton

	meditateButton.Activated:Connect(function()
		RemotesModule.GetRemote(RemotesModule.ToggleMeditate):FireServer()
	end)

	breakthroughButton.Activated:Connect(function()
		if
			currentState
			and currentState.nextRealmQiRequired
			and currentState.qi >= currentState.nextRealmQiRequired
		then
			RemotesModule.GetRemote(RemotesModule.RequestBreakthrough):FireServer()
		end
	end)

	summonButton.Activated:Connect(function()
		SummonUI.ToggleSummonUI()
	end)

	if currentState then
		updateHUD(gui, currentState)
	end
end

RemotesModule.GetRemote(RemotesModule.StateSync).OnClientEvent:Connect(onStateSync)
setupHUD()
