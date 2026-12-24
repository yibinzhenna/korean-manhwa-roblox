--!strict

-- Storyline stage selection for Manhwa Worlds and Legacy Campaign, plus their scene flow.
-- Display only: challenges are StorylineAction requests; StorylineSync / StorylineResult are the truth.
-- Opens when LocalPlayer.ActivePanel == "Storyline" (the Act I button in the arena's stage modal).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local AudioConfig = require(ReplicatedStorage.AudioConfig)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local BattleConfig = require(ReplicatedStorage.BattleConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local BossClearFeedback = require(ReplicatedStorage.Shared.BossClearFeedback)
local CampaignObjectives = require(ReplicatedStorage.Shared.CampaignObjectives)
local AgendaConfig = require(ReplicatedStorage.Shared.AgendaConfig)
script.Parent:WaitForChild("StorylineDialogue") -- sibling modules may be cloned after this script starts
local StorylineDialogue = require(script.Parent.StorylineDialogue)
script.Parent:WaitForChild("BossEntrance")
local BossEntrance = require(script.Parent.BossEntrance)
script.Parent:WaitForChild("TowerCampaignScenes")
local TowerCampaignScenes = require(script.Parent.TowerCampaignScenes)
local StorylineRemotes = require(ReplicatedStorage.Shared.StorylineRemotes)
local BattleRemotes = require(ReplicatedStorage.BattleRemotes)

local m = ReplicatedStorage.Shared:FindFirstChild("AwakeningSources")
local AwakeningSources = if m then require(ReplicatedStorage.Shared.AwakeningSources) else nil

local UNLOCK_NOTICE_SECONDS = 8

type Snapshot = StorylineRemotes.Snapshot
type Result = StorylineRemotes.Result
type Stage = StorylineConfig.Stage
type Act = StorylineConfig.Act
type TowerStage = TowerCampaignConfig.Stage
type TowerWorld = TowerCampaignConfig.World
type TowerProgress = TowerCampaignConfig.Progress
type ReplayDifficulty = TowerCampaignConfig.ReplayDifficulty

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = StorylineRemotes.getRemote(StorylineRemotes.ACTION)
local syncRemote = StorylineRemotes.getRemote(StorylineRemotes.SYNC)
local resultRemote = StorylineRemotes.getRemote(StorylineRemotes.RESULT)
local Actions = StorylineRemotes.Actions
local PANEL_NAME = StorylineRemotes.PANEL_NAME
local STORYLINE_CAMPAIGN_INTENT = StorylineRemotes.CAMPAIGN_INTENT_ATTRIBUTE

local Chrome = UITheme.Webtoon.Chrome
local C = {
	Backdrop = Color3.fromRGB(5, 12, 24),
	Canvas = Chrome.NavyPanel,
	Surface = Chrome.NavyElevated,
	Recessed = Chrome.NavyDeep,
	Border = Color3.fromRGB(64, 108, 140),
	TitlePanel = Color3.fromRGB(202, 236, 255),
	TitleInk = Color3.fromRGB(16, 45, 70),
	Text = UITheme.Webtoon.Colors.TextLight,
	Muted = Color3.fromRGB(162, 194, 219),
	Cyan = Color3.fromRGB(121, 224, 255),
	Selected = Chrome.Ice,
	Warning = Color3.fromRGB(255, 174, 163),
}
local HEADING = UITheme.Webtoon.Faces.Heading
local SANS = UITheme.Faces.Body
local SANS_BOLD = UITheme.Webtoon.Faces.Action

local PANEL_SIZE = Vector2.new(600, 640)
local MODE_WIDTH = 84
local NARROW_CARD_HEIGHT = 158
local NARROW_ACTION_Y = 132
-- The stage is fought in the arena: the fight must start within START_TIMEOUT of the challenge, and its
-- result must arrive within FIGHT_TIMEOUT of that (15 rounds at 1x speed run a little over a minute).
local START_TIMEOUT = 10
local FIGHT_TIMEOUT = 240

local snapshot: Snapshot? = nil
local fightStarted = false
local latestResult: Result? = nil
local lastTowerRequestId = 0
local pendingTowerRequestId: number? = nil
local isOpen = false
local busy = false
local noticeToken = 0
local selectedAct = 1
local selectedCampaign: StorylineRemotes.CampaignKind = "legacy"
local selectedWorld = 1
local selectedDifficulty: ReplayDifficulty? = nil
local needsTowerProgressFocus = true
local userPickedCampaign = false
local narrowStoryline = false

-- Helpers ----------------------------------------------------------------------------------------

local function new(className: string, props: { [string]: any }?, parent: Instance?): any
	local instance = Instance.new(className) :: any
	if props then
		for key, value in props do
			instance[key] = value
		end
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function corner(parent: Instance, radius: number?)
	new("UICorner", { CornerRadius = UDim.new(0, radius or 10) }, parent)
end

local function stroke(parent: Instance, color: Color3, thickness: number)
	new("UIStroke", { Color = color, Thickness = thickness, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, parent)
end

local function text(parent: Instance, props: { [string]: any }): TextLabel
	local label = new("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		FontFace = SANS,
		TextSize = 15,
		TextColor3 = C.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, parent)
	for key, value in props do
		(label :: any)[key] = value
	end
	return label
end

local function formatNumber(value: number): string
	local formatted = tostring(math.floor(value))
	while true do
		local replaced, count = string.gsub(formatted, "^(-?%d+)(%d%d%d)", "%1,%2")
		formatted = replaced
		if count == 0 then
			return formatted
		end
	end
end

local function rewardText(rewards: StorylineConfig.Rewards): string
	local parts = {}
	if rewards.edicts > 0 then
		table.insert(parts, `{rewards.edicts} {if rewards.edicts == 1 then "Summon Ticket" else "Summon Tickets"}`)
	end
	local currencies: { { amount: number?, label: string } } = {
		{ amount = rewards.coins, label = "Won" },
		{ amount = rewards.gems, label = "Gems" },
	}
	for _, currency in currencies do
		local amount = currency.amount
		if amount and amount > 0 then
			table.insert(parts, `{formatNumber(amount)} {currency.label}`)
		end
	end
	local shards = rewards.shards
	if shards then
		local hero = HeroRoster.getHero(shards.heroId)
		table.insert(parts, `{shards.amount} {if hero then hero.name else shards.heroId} shards`)
	end
	return table.concat(parts, ", ")
end

local function towerRewardText(rewards: TowerCampaignConfig.Rewards): string
	local parts = {}
	if rewards.gems > 0 then
		table.insert(parts, `{formatNumber(rewards.gems)} Gems`)
	end
	if rewards.edicts > 0 then
		table.insert(parts, `{rewards.edicts} {if rewards.edicts == 1 then "Summon Ticket" else "Summon Tickets"}`)
	end
	if rewards.coins > 0 then
		table.insert(parts, `{formatNumber(rewards.coins)} Won`)
	end
	local matId = rewards.awakeningMaterialId
	if matId and rewards.awakeningMaterialAmount > 0 then
		local material = TowerCampaignConfig.getMaterial(matId)
		table.insert(parts, `{rewards.awakeningMaterialAmount} {if material then material.name else matId}`)
	end
	return table.concat(parts, ", ")
end

local function send(action: string, ...: any)
	actionRemote:FireServer(action, ...)
end

local function chooseDefaultCampaign(s: Snapshot): StorylineRemotes.CampaignKind
	local tower = s.towerCampaign
	if not tower then
		return "legacy"
	end
	if s.highestStage == 0 or TowerCampaignConfig.totalCleared(tower) > 0 then
		return "tower"
	end
	return "legacy"
end

-- Layout -----------------------------------------------------------------------------------------

local gui = new("ScreenGui", {
	Name = "StorylineScroll",
	ResetOnSpawn = false,
	ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
	DisplayOrder = 8,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})
local shade: TextButton = new("TextButton", {
	Text = "",
	AutoButtonColor = false,
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = C.Backdrop,
	BackgroundTransparency = 0.45,
	BorderSizePixel = 0,
	Active = true,
}, gui)
local panel: CanvasGroup = new("CanvasGroup", {
	Size = UDim2.fromOffset(PANEL_SIZE.X, PANEL_SIZE.Y),
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	BackgroundTransparency = 1,
	Active = true,
}, gui)
local panelScale = new("UIScale", {}, panel)

local body = WebtoonPanel.frame(panel, {
	name = "StorylineWindow",
	size = UDim2.fromOffset(PANEL_SIZE.X - 24, PANEL_SIZE.Y - 24),
	position = UDim2.fromOffset(12, 12),
	surface = "dark" :: WebtoonPanel.Surface,
	borderColor = C.Border,
	radius = 18,
})
WebtoonPanel.chunkyFrame(body, { fill = C.Canvas, bevel = Chrome.GoldBevel })
WebtoonPanel.shadow(body)
local ribbon = WebtoonPanel.titlePlaque(body, "STORYLINE", { width = 240 })
-- The ribbon crosses the window border inside the CanvasGroup's 12px gutter.
ribbon.plaque.Position = UDim2.new(0.5, 0, 0, 12)

local seal = new("Frame", {
	Name = "ChapterBadge",
	Size = UDim2.fromOffset(56, 56),
	Position = UDim2.fromOffset(22, 26),
	BackgroundColor3 = C.TitlePanel,
	BorderSizePixel = 0,
}, body)
corner(seal, 12)
local sealGlyph = text(seal, {
	Size = UDim2.fromScale(1, 1),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = C.TitleInk,
	FontFace = HEADING,
	TextSize = 20,
})
local actTitle = text(body, {
	Name = "ChapterTitle",
	Size = UDim2.new(1, -198, 0, 32),
	Position = UDim2.fromOffset(92, 24),
	FontFace = HEADING,
	TextSize = 28,
})
local progressLabel = text(body, {
	Name = "ChapterProgress",
	Size = UDim2.new(1, -114, 0, 20),
	Position = UDim2.fromOffset(92, 60),
	TextColor3 = C.Muted,
})
local closeButton = WebtoonPanel.chunkyCloseButton(body, nil, { name = "Close" })
closeButton.AnchorPoint = Vector2.zero
local function styleButton(button: TextButton, textSize: number?, tone: WebtoonPanel.ChunkyTone?)
	WebtoonPanel.chunkyButton(button, { tone = tone, textSize = textSize, minTouch = false })
end

local infoButton = InfoTip.attachBeside(closeButton, "Storyline")
if infoButton then
	local glow = infoButton:FindFirstChild("Glow")
	if glow and glow:IsA("Frame") then
		glow.BackgroundColor3 = C.Cyan
	end
	local infoSeal = infoButton:FindFirstChild("Seal")
	if infoSeal and infoSeal:IsA("Frame") then
		infoSeal.BackgroundColor3 = C.Surface
		local rim = infoSeal:FindFirstChild("Rim")
		if rim and rim:IsA("UIStroke") then
			rim.Color = C.Border
		end
		local glyph = infoSeal:FindFirstChild("Glyph")
		if glyph and glyph:IsA("TextLabel") then
			glyph.TextColor3 = C.Cyan
			glyph.FontFace = SANS_BOLD
		end
	end
end
local headerRule = new("Frame", {
	Size = UDim2.new(1, -44, 0, 1),
	Position = UDim2.fromOffset(22, 96),
	BackgroundColor3 = C.Border,
	BorderSizePixel = 0,
}, body)

-- Campaign branch selector: Manhwa Worlds and Legacy Campaign.
local render: () -> ()
local showNotice: (message: string, seconds: number?) -> ()
local campaignBar = new("Frame", {
	Name = "CampaignBar",
	Size = UDim2.new(1, -44, 0, 32),
	Position = UDim2.fromOffset(22, 102),
	BackgroundTransparency = 1,
}, body)
new("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 8),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, campaignBar)
local towerCampaignTab: TextButton = new("TextButton", {
	Name = "TowerCampaignTab",
	Size = UDim2.new(0.5, -4, 1, 0),
	LayoutOrder = 1,
	FontFace = UITheme.Webtoon.Faces.Heading,
	TextSize = 15,
	Text = "Manhwa Worlds",
}, campaignBar)
styleButton(towerCampaignTab)
towerCampaignTab.Activated:Connect(function()
	if not busy then
		userPickedCampaign = true
		selectedCampaign = "tower"
		render()
	end
end)
local legacyCampaignTab: TextButton = new("TextButton", {
	Name = "LegacyCampaignTab",
	Size = UDim2.new(0.5, -4, 1, 0),
	LayoutOrder = 2,
	FontFace = SANS_BOLD,
	TextSize = 15,
	Text = "Legacy Campaign",
}, campaignBar)
styleButton(legacyCampaignTab)
legacyCampaignTab.Activated:Connect(function()
	if not busy then
		userPickedCampaign = true
		selectedCampaign = "legacy"
		render()
	end
end)

-- Act selector tabs: one fixed-width tab per act in a row that scrolls sideways. The plaque above names the act.
local tabBar = new("ScrollingFrame", {
	Size = UDim2.new(1, -44 - MODE_WIDTH - 8, 0, 32),
	Position = UDim2.fromOffset(22, 140),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 0,
	ScrollingDirection = Enum.ScrollingDirection.X,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.X,
}, body)
new("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 8),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, tabBar)
local tabs: { [number]: TextButton } = {}

-- Hard mode switch, at the end of the act tabs. The server decides what Hard allows.
local hardMode = false
local modeButton: TextButton = new("TextButton", {
	Name = "Mode",
	Size = UDim2.fromOffset(MODE_WIDTH, 32),
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -22, 0, 140),
	FontFace = SANS_BOLD,
	TextSize = 15,
	Text = "Normal",
}, body)
styleButton(modeButton)
modeButton.Activated:Connect(function()
	if not busy then
		hardMode = not hardMode
		render()
	end
end)
for _, act in StorylineConfig.Acts do
	local tab: TextButton = new("TextButton", {
		Size = UDim2.new(0, 84, 1, 0),
		LayoutOrder = act.number,
		FontFace = SANS_BOLD,
		TextSize = 15,
		Text = `Act {act.numeral}`,
	}, tabBar)
	styleButton(tab)
	tab.Activated:Connect(function()
		selectedAct = act.number
		render()
	end)
	tabs[act.number] = tab
end
-- Tabs are widened so a whole number of them fills the row: no tab is cut in half at the Mode button.
local TAB_GAP = 8
local WORLD_TAB_WIDTH = 84
local tabPitch = 84 + TAB_GAP
local tabLead = 2
local function revealSelectedAct()
	tabBar.CanvasPosition = Vector2.new(math.max(0, selectedAct - tabLead) * tabPitch, 0)
end

local function fitTabs()
	-- AbsoluteSize is in screen pixels; tab sizes are in the panel's own, scaled, pixels.
	local width = math.floor(tabBar.AbsoluteSize.X / math.max(panelScale.Scale, 0.01))
	if width <= 0 then
		return
	end
	local shown = math.max(1, (width + TAB_GAP) // (84 + TAB_GAP))
	local tabWidth = (width - (shown - 1) * TAB_GAP) // shown
	tabPitch = tabWidth + TAB_GAP
	-- Keep the prior act in view only when the strip can also show the current one.
	tabLead = if shown == 1 then 1 else 2
	for _, tab in tabs do
		tab.Size = UDim2.new(0, tabWidth, 1, 0)
	end
	revealSelectedAct()
end
tabBar:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitTabs)
fitTabs()

local list: ScrollingFrame = new("ScrollingFrame", {
	Size = UDim2.new(1, -36, 1, -230),
	Position = UDim2.fromOffset(18, 182),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 5,
	ScrollBarImageColor3 = C.Cyan,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, body)
new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, list)
new("UIPadding", { PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 4) }, list)

local towerList: ScrollingFrame = new("ScrollingFrame", {
	Name = "TowerCampaignList",
	Size = UDim2.new(1, -36, 1, -230),
	Position = UDim2.fromOffset(18, 182),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 5,
	ScrollBarImageColor3 = UITheme.Webtoon.Colors.SystemCyan,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	Visible = false,
}, body)
new("UIListLayout", { Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }, towerList)
new(
	"UIPadding",
	{ PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 8) },
	towerList
)

local notice = text(body, {
	Size = UDim2.new(1, -44, 0, 24),
	Position = UDim2.new(0, 22, 1, -36),
	TextColor3 = C.Warning,
	TextXAlignment = Enum.TextXAlignment.Center,
})

type StageRow = {
	frame: Frame,
	button: TextButton,
	title: TextLabel,
	status: TextLabel,
	power: TextLabel,
	normalPower: string,
	weakness: string,
}
local rows: { [number]: StageRow } = {}
local episodeHeaders: { [Frame]: number } = {}
local onChallenge: (index: number) -> ()

local order = 0
for _, episode in StorylineConfig.Episodes do
	order += 1
	local header = new("Frame", {
		Size = UDim2.new(1, 0, 0, 52),
		BackgroundTransparency = 1,
		LayoutOrder = order,
	}, list)
	episodeHeaders[header] = episode.actNumber
	text(header, {
		Size = UDim2.new(1, -8, 0, 26),
		Position = UDim2.fromOffset(4, 4),
		Text = `{episode.label or "Episode"} {episode.number} · {episode.title}`,
		FontFace = HEADING,
		TextSize = 20,
		TextColor3 = C.Cyan,
	})
	text(header, {
		Size = UDim2.new(1, -8, 0, 18),
		Position = UDim2.fromOffset(4, 30),
		Text = episode.synopsis,
		FontFace = SANS,
		TextSize = 17,
		TextColor3 = C.Muted,
	})

	for index = episode.firstStage, episode.lastStage do
		local stage = StorylineConfig.getStage(index) :: Stage
		order += 1
		local row = new("Frame", {
			Name = `Stage{index}`,
			Size = UDim2.new(1, 0, 0, 72),
			BackgroundColor3 = C.Surface,
			LayoutOrder = order,
		}, list)
		WebtoonPanel.dress(row, { surface = "dark", borderColor = C.Border, borderThickness = 1, radius = 12 })
		row.BackgroundColor3 = C.Surface
		local badge = text(row, {
			Name = "StageBadge",
			Size = UDim2.fromOffset(44, 44),
			Position = UDim2.fromOffset(12, 14),
			BackgroundTransparency = 0,
			BackgroundColor3 = C.Recessed,
			BorderSizePixel = 0,
			FontFace = HEADING,
			Text = tostring(StorylineConfig.stageNumberInAct(index)),
			TextColor3 = C.Cyan,
			TextSize = 18,
			TextXAlignment = Enum.TextXAlignment.Center,
		})
		corner(badge, 9)
		local title = text(row, {
			Size = UDim2.new(1, -200, 0, 24),
			Position = UDim2.fromOffset(68, 6),
			Text = stage.name,
			FontFace = HEADING,
			TextSize = 18,
		})
		-- The faction whose heroes deal more to this boss, so the team can be chosen before the fight.
		local hint = BattleConfig.counterHint(stage.boss.faction)
		local weakness = if hint then ` · {hint}` else ""
		local normalPower =
			`{stage.boss.name} · Rec. power {formatNumber(StorylineConfig.recommendedPower(index))}{weakness}`
		local power = text(row, {
			Size = UDim2.new(1, -200, 0, 18),
			Position = UDim2.fromOffset(68, 30),
			Text = normalPower,
			TextSize = 15,
			TextColor3 = C.Muted,
		})
		local status = text(row, {
			Size = UDim2.new(1, -200, 0, 16),
			Position = UDim2.fromOffset(68, 49),
			TextSize = 15,
			FontFace = SANS_BOLD,
		})
		local button: TextButton = new("TextButton", {
			Name = "Challenge",
			Size = UDim2.fromOffset(108, if Viewport.isPhone() then Viewport.TOUCH_MIN else 36),
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(1, -120, 0.5, 0),
			FontFace = SANS_BOLD,
			TextSize = 16,
		}, row)
		styleButton(button, 16, "Ice")
		button.Activated:Connect(function()
			onChallenge(index)
		end)
		rows[index] = {
			frame = row,
			button = button,
			title = title,
			status = status,
			power = power,
			normalPower = normalPower,
			weakness = weakness,
		}
	end
end

type TowerStageRow = {
	frame: Frame,
	button: TextButton,
	title: TextLabel,
	status: TextLabel,
	power: TextLabel,
	best: TextLabel,
	rule: TextLabel?,
	stage: TowerStage,
}
local towerRows: { [string]: TowerStageRow } = {}
local worldTabs: { [number]: TextButton } = {}
local onChallengeTower: (worldId: string, stageId: string, difficulty: ReplayDifficulty?) -> ()

local towerResult: { result: Result, stage: TowerStage, difficulty: ReplayDifficulty? }?
local resultCard = WebtoonPanel.frame(body, {
	name = "TowerResultsCard",
	size = UDim2.new(1, -36, 0, 246),
	position = UDim2.fromOffset(18, 98),
	surface = "dark" :: WebtoonPanel.Surface,
	borderColor = C.Border,
	active = true,
})
resultCard.BackgroundColor3 = C.Recessed
resultCard.Visible = false

local resultDetails: ScrollingFrame = new("ScrollingFrame", {
	Size = UDim2.new(1, -24, 1, -Viewport.TOUCH_MIN - 22),
	Position = UDim2.fromOffset(12, 8),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = C.Cyan,
	ScrollingDirection = Enum.ScrollingDirection.Y,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, resultCard)
new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }, resultDetails)

local resultBorder = resultCard:FindFirstChildOfClass("UIStroke") :: UIStroke
local resultBorderThickness = resultBorder.Thickness
local bossClearBanner = new("Frame", {
	Name = "BossClearBanner",
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -24, 0, 64),
	BackgroundTransparency = 1,
	Visible = false,
}, resultCard)
local bossClearBadge = text(bossClearBanner, {
	FontFace = SANS_BOLD,
	TextSize = UITheme.Webtoon.TextSize.Tag,
	Size = UDim2.new(1, 0, 0, 22),
	TextTruncate = Enum.TextTruncate.None,
})
local bossClearSubtitle = text(bossClearBanner, {
	Position = UDim2.fromOffset(0, 22),
	Size = UDim2.new(1, 0, 0, 42),
	TextSize = UITheme.Webtoon.TextSize.Caption,
	TextWrapped = true,
	TextTruncate = Enum.TextTruncate.None,
	TextYAlignment = Enum.TextYAlignment.Top,
})

local bossClearState: { result: Result?, tween: Tween? } = {}

local function stopBossClearTween()
	local tween = bossClearState.tween
	if tween then
		bossClearState.tween = nil
		tween:Cancel()
		tween:Destroy()
	end
end

local function resetBossClear()
	stopBossClearTween()
	bossClearBanner.Visible = false
	resultBorder.Color = C.Border
	resultBorder.Thickness = resultBorderThickness
	resultDetails.Position = UDim2.fromOffset(12, 8)
	resultDetails.Size = UDim2.new(1, -24, 1, -Viewport.TOUCH_MIN - 22)
end

local function clearAttemptResult()
	towerResult = nil
	bossClearState.result = nil
	resetBossClear()
end

local function renderBossClear(result: Result, stage: TowerStage)
	local milestone = BossClearFeedback.evaluate(result, stage, WebtoonPanel.isReducedMotion())
	if busy then
		resetBossClear()
		return
	end
	if bossClearState.result == result then
		if not milestone then
			resetBossClear()
		elseif bossClearBanner.Visible and not milestone.animate then
			stopBossClearTween()
			resultBorder.Thickness = milestone.strokeThickness
		end
		return
	end

	resetBossClear()
	bossClearState.result = result
	if not milestone then
		return
	end

	bossClearBadge.Text = milestone.badgeText
	bossClearSubtitle.Text = milestone.subtitle
	bossClearBanner.Visible = true
	local bannerSpace = bossClearBanner.Size.Y.Offset + 4
	resultDetails.Position = UDim2.fromOffset(12, 8 + bannerSpace)
	resultDetails.Size = UDim2.new(1, -24, 1, -Viewport.TOUCH_MIN - 22 - bannerSpace)
	resultBorder.Color = milestone.accent
	resultBorder.Thickness = milestone.strokeThickness
	if milestone.animate then
		resultBorder.Thickness = milestone.strokeThickness + 1
		local tween = TweenService:Create(
			resultBorder,
			TweenInfo.new(0.22, Enum.EasingStyle.Quad),
			{ Thickness = milestone.strokeThickness }
		)
		bossClearState.tween = tween
		tween.Completed:Once(function()
			if bossClearState.tween == tween then
				bossClearState.tween = nil
				tween:Destroy()
			end
		end)
		tween:Play()
	end
	AudioConfig.cue(milestone.audioCue)
end

local function resultLine(lineOrder: number, size: number, color: Color3): TextLabel
	return text(resultDetails, {
		LayoutOrder = lineOrder,
		Size = UDim2.new(1, -8, 0, size + 4),
		AutomaticSize = Enum.AutomaticSize.Y,
		FontFace = if lineOrder == 1 then SANS_BOLD else SANS,
		TextColor3 = color,
		TextSize = size,
		TextWrapped = true,
		TextTruncate = Enum.TextTruncate.None,
	})
end

local resultTitle = resultLine(1, 17, C.Text)
local resultScore = resultLine(2, 15, C.Cyan)
local resultObjectives: { TextLabel } = {}
for index in CampaignObjectives.OBJECTIVES do
	resultObjectives[index] = resultLine(index + 2, 15, C.Text)
end
local resultRewards = resultLine(6, 15, C.Muted)
local resultUnlock = resultLine(7, 15, C.Cyan)

local function resultButton(label: string, index: number): TextButton
	local button: TextButton = new("TextButton", {
		Name = label,
		Position = UDim2.new((index - 1) / 3, 12, 1, -Viewport.TOUCH_MIN - 8),
		Size = UDim2.new(1 / 3, -16, 0, Viewport.TOUCH_MIN),
	}, resultCard)
	if WebtoonPanel.chunkyButton then
		WebtoonPanel.chunkyButton(button, { text = label, tone = if index == 3 then "Ice" else "Navy" })
	else
		WebtoonPanel.button(button, { text = label, surface = "dark", minTouch = false })
	end
	return button
end

local retryButton = resultButton("Retry", 1)
local editLineupButton = resultButton("Edit Lineup", 2)
local dismissResult = resultButton("Continue", 3)

retryButton.Activated:Connect(function()
	local attempt = towerResult
	if not attempt or busy or pendingTowerRequestId ~= nil then
		return
	end
	onChallengeTower(attempt.stage.worldId, attempt.stage.id, attempt.difficulty)
end)

editLineupButton.Activated:Connect(function()
	local attempt = towerResult
	if not attempt or busy or pendingTowerRequestId ~= nil then
		return
	end
	selectedWorld = attempt.stage.worldOrder
	selectedDifficulty = attempt.difficulty
	resetBossClear()
	PanelRouter.open("Heroes")
end)

dismissResult.Activated:Connect(function()
	clearAttemptResult()
	render()
end)

local renderAttemptResult: (Snapshot?) -> ()

local TOWER_RULE_HEIGHT = 54
local TOWER_RULE_PREVIEWS: { [string]: string } = {
	boxer_ring_tempo = "Ring Tempo · The boss deals 15% more damage on odd rounds and takes 15% more on even rounds.",
	lookism_crew_tag_in = "Crew Tag-In · After the boss falls, surviving escorts deal 15% more damage next round.",
	unordinary_ability_surge = "Ability Surge · Once, surviving a hit that drops the boss to 75% HP or less grants it 25 Energy.",
	eleceed_lightning_step = "Lightning Step · The boss gains 20 Speed for turn order in rounds 1 and 3.",
	tbate_aether_lattice = "Aether Lattice · The first hit against the boss in rounds 2 and 4 deals 15% less damage.",
	orv_scenario_directive = "Scenario Directive · In round 1, the boss aims basic attacks at the target with the lowest HP.",
	solo_shadow_wave = "Shadow Wave · While Jinwoo is alive, his shadows deal 10% more damage in rounds 3 and 6.",
}

local worldBar = new("ScrollingFrame", {
	Name = "WorldTabs",
	Size = UDim2.new(1, -44, 0, 32),
	Position = UDim2.fromOffset(22, 140),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 0,
	ScrollingDirection = Enum.ScrollingDirection.X,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.X,
	Visible = false,
}, body)
new("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, TAB_GAP),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, worldBar)

local lastWorldInView, lastWorldStripWidth = 0, 0
local function revealSelectedWorld()
	if not narrowStoryline then
		lastWorldStripWidth = 0
		return
	end
	if not worldBar.Visible then
		return
	end
	local width = worldBar.AbsoluteSize.X
	if width <= 0 or (lastWorldInView == selectedWorld and lastWorldStripWidth == width) then
		return
	end
	lastWorldInView, lastWorldStripWidth = selectedWorld, width
	local pitch = WORLD_TAB_WIDTH + TAB_GAP
	local first = (selectedWorld - 1) * pitch
	local current = worldBar.CanvasPosition.X
	local target = math.clamp(current, math.min(first, first + WORLD_TAB_WIDTH - width), first)
	local maxScroll = math.max(0, #TowerCampaignConfig.Worlds * pitch - TAB_GAP - width)
	worldBar.CanvasPosition = Vector2.new(math.clamp(target, 0, maxScroll), 0)
end
worldBar:GetPropertyChangedSignal("AbsoluteSize"):Connect(revealSelectedWorld)
worldBar:GetPropertyChangedSignal("AbsoluteCanvasSize"):Connect(function()
	lastWorldStripWidth = 0
	revealSelectedWorld()
end)

local worldHeader: WebtoonPanel.CaptionBox
local towerStarObjectives: TextLabel
local difficultyBar: Frame
local difficultyTabs: { [string]: TextButton } = {}
do
	local WT = UITheme.Webtoon
	for _, world in TowerCampaignConfig.Worlds do
		local tab: TextButton = new("TextButton", {
			Name = world.id,
			Size = UDim2.new(0, WORLD_TAB_WIDTH, 1, 0),
			LayoutOrder = world.order,
			BackgroundColor3 = WT.Colors.PanelDarkElevated,
			FontFace = WT.Faces.Action,
			TextSize = 15,
			TextColor3 = UITheme.webtoonTextOn("dark"),
			Text = world.code,
		}, worldBar)
		styleButton(tab)
		tab.Activated:Connect(function()
			if not busy then
				needsTowerProgressFocus = false
				selectedWorld = world.order
				render()
			end
		end)
		worldTabs[world.order] = tab
	end

	worldHeader = WebtoonPanel.caption(towerList, {
		name = "WorldHeader",
		tag = "",
		text = "",
		surface = "caption",
		accentColor = WT.Colors.SystemCyan,
		textSize = 15,
	})
	worldHeader.root.LayoutOrder = 0
	difficultyBar = new("Frame", {
		Name = "TowerDifficulty",
		Size = UDim2.new(1, 0, 0, 44),
		BackgroundTransparency = 1,
		LayoutOrder = 1,
		Visible = false,
	}, towerList)
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, Viewport.GAP_MIN),
	}, difficultyBar)
	local difficultyNames = {}
	for index, key in CampaignObjectives.DIFFICULTY_ORDER do
		local name = CampaignObjectives.DIFFICULTY_NAMES[key]
		difficultyNames[index] = name
		local difficulty: ReplayDifficulty? = if key == "normal" then nil else key :: ReplayDifficulty
		local tab: TextButton = new("TextButton", {
			Name = key,
			Size = UDim2.new(1 / 3, -math.ceil(2 * Viewport.GAP_MIN / 3), 1, 0),
			LayoutOrder = index,
		}, difficultyBar)
		tab.Text = name
		styleButton(tab, nil, "Ice")
		tab.Activated:Connect(function()
			if not busy and snapshot and snapshot.towerCampaignDifficulties then
				selectedDifficulty = difficulty
				render()
			end
		end)
		difficultyTabs[key] = tab
	end
	local objectives = CampaignObjectives.OBJECTIVES
	towerStarObjectives = text(towerList, {
		Name = "StarObjectives",
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 36),
		Text = `{table.concat(difficultyNames, " → ")}\n{objectives[1].label} · {objectives[2].label} (≤{TowerCampaignConfig.QUICK_CLEAR_ROUNDS} rounds) · {objectives[3].label}`,
		TextWrapped = true,
		TextColor3 = C.Muted,
		Visible = false,
	})

	for _, world in TowerCampaignConfig.Worlds do
		for _, stage in world.stages do
			local card = WebtoonPanel.frame(towerList, {
				name = stage.id,
				surface = "dark" :: "dark",
				borderThickness = if stage.isWorldBoss then WT.Sizes.BorderHeavy else WT.Sizes.Border,
				size = UDim2.new(1, 0, 0, 78),
				padding = 0,
			})
			card.LayoutOrder = stage.globalOrder + 2
			card.Visible = false

			local badge = new("Frame", {
				Name = "ActBadge",
				Size = UDim2.fromOffset(42, 42),
				Position = UDim2.fromOffset(12, 18),
				BackgroundColor3 = WT.Colors.PanelDarkElevated,
				BorderSizePixel = 0,
			}, card)
			corner(badge, 9)
			stroke(badge, if stage.isWorldBoss then WT.Colors.CaptionAccent else world.accent, 1.5)
			new("TextLabel", {
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 1,
				Text = if stage.isWorldBoss then "BOSS" else tostring(stage.actNumber),
				FontFace = WT.Faces.Heading,
				TextSize = if stage.isWorldBoss then 15 else 18,
				TextColor3 = if stage.isWorldBoss then WT.Colors.CaptionAccent else world.accent,
				TextXAlignment = Enum.TextXAlignment.Center,
			}, badge)

			local title = text(card, {
				Size = UDim2.new(1, -196, 0, 24),
				Position = UDim2.fromOffset(66, 8),
				Text = `Act {stage.actNumber} · {stage.name}`,
				FontFace = WT.Faces.Heading,
				TextSize = 17,
				TextColor3 = UITheme.webtoonTextOn("dark"),
			})
			local power = text(card, {
				Size = UDim2.new(1, -196, 0, 18),
				Position = UDim2.fromOffset(66, 33),
				Text = `{stage.boss.name} · Rec. power {formatNumber(TowerCampaignConfig.recommendedPower(stage.id))}`,
				FontFace = SANS,
				TextSize = 15,
				TextColor3 = WT.Colors.TextLightMuted,
			})
			local status = text(card, {
				Size = UDim2.new(1, -196, 0, 18),
				Position = UDim2.fromOffset(66, 53),
				Text = "",
				FontFace = WT.Faces.Caption,
				TextSize = 15,
				TextColor3 = WT.Colors.CaptionAccent,
			})

			local button: TextButton = new("TextButton", {
				Name = "Challenge",
				Size = UDim2.fromOffset(108, if Viewport.isPhone() then Viewport.TOUCH_MIN else 38),
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(1, -120, 0.5, 0),
				BackgroundColor3 = WT.Colors.Impact,
				FontFace = WT.Faces.Heading,
				TextSize = 15,
				TextColor3 = UITheme.webtoonTextOn("dark"),
				Text = "Challenge",
			}, card)
			if WebtoonPanel.chunkyButton then
				WebtoonPanel.chunkyButton(
					button,
					{ tone = "Ice", bevel = WT.Chrome.GoldBevel, textSize = 15, minTouch = false }
				)
			end
			button.Activated:Connect(function()
				onChallengeTower(world.id, stage.id, selectedDifficulty)
			end)
			local best = text(card, {
				Name = "BestStars",
				Size = UDim2.fromOffset(108, 18),
				Position = UDim2.new(1, -120, 0, 55),
				FontFace = WT.Faces.Caption,
				TextColor3 = WT.Colors.CaptionAccent,
				TextXAlignment = Enum.TextXAlignment.Center,
				Visible = false,
			})
			towerRows[stage.id] = {
				frame = card,
				button = button,
				title = title,
				status = status,
				power = power,
				best = best,
				stage = stage,
			}
			local rule = TowerCampaignConfig.ruleForStage(stage)
			if rule then
				local baseHeight = card.Size.Y.Offset
				card.Size += UDim2.fromOffset(0, TOWER_RULE_HEIGHT)
				towerRows[stage.id].rule = text(card, {
					Name = "WorldRule",
					Size = UDim2.new(1, -24, 0, TOWER_RULE_HEIGHT - 8),
					Position = UDim2.fromOffset(12, baseHeight),
					Text = TOWER_RULE_PREVIEWS[rule],
					FontFace = WT.Faces.Caption,
					TextSize = WT.TextSize.Caption,
					TextColor3 = WT.Colors.TextLight,
					TextWrapped = true,
					TextTruncate = Enum.TextTruncate.None,
					TextYAlignment = Enum.TextYAlignment.Top,
				})
			end
		end
	end
end

local function layoutStageCard(row: StageRow | TowerStageRow, phone: boolean, narrow: boolean, tower: boolean)
	local buttonHeight = if phone then Viewport.TOUCH_MIN elseif tower then 38 else 36
	row.button.Size = UDim2.fromOffset(108, buttonHeight)
	if narrow then
		row.title.Size = UDim2.new(1, -80, 0, 36)
		row.title.TextWrapped = true
		row.power.Position = UDim2.fromOffset(12, 47)
		row.power.Size = UDim2.new(1, -24, 0, 32)
		row.power.TextWrapped = true
		row.status.Position = UDim2.fromOffset(12, 79)
		row.status.Size = UDim2.new(1, -24, 0, 28)
		row.status.TextWrapped = true
		row.button.Position = UDim2.new(1, -120, 0, NARROW_ACTION_Y)
	else
		local inset = if tower then 66 else 68
		local textWidth = if tower then -196 else -200
		row.title.Size = UDim2.new(1, textWidth, 0, 24)
		row.title.TextWrapped = false
		row.power.Position = UDim2.fromOffset(inset, if tower then 33 else 30)
		row.power.Size = UDim2.new(1, textWidth, 0, 18)
		row.power.TextWrapped = false
		row.status.Position = UDim2.fromOffset(inset, if tower then 53 else 49)
		row.status.Size = UDim2.new(1, textWidth, 0, if tower then 18 else 16)
		row.status.TextWrapped = false
		row.button.Position = if tower
			then UDim2.new(1, -120, 0, if (row :: TowerStageRow).best.Visible then 31 else 39)
			else UDim2.new(1, -120, 0.5, 0)
	end
end

local layoutPhone: boolean? = nil
local function measureStoryline(room: Vector2): Vector2
	local phone = Viewport.isPhone()
	local width = if phone then math.min(room.X, PANEL_SIZE.X) else PANEL_SIZE.X
	local narrow = phone and width < PANEL_SIZE.X
	local height = if narrow then math.clamp(room.Y, 412, PANEL_SIZE.Y) else PANEL_SIZE.Y
	panel.Size = UDim2.fromOffset(width, height)
	if narrow == narrowStoryline and phone == layoutPhone then
		return Vector2.new(width, height)
	end
	narrowStoryline = narrow
	layoutPhone = phone

	local horizontalInset = if narrow then 12 else 22
	local scrollInset = if narrow then 12 else 18
	local tabHeight = if phone then Viewport.TOUCH_MIN else 32
	local campaignTop = if narrow then 130 else 124
	-- Wide phone sheets still need room for the 44px tab rows.
	local tabsTop = if narrow then 182 elseif phone then 174 else 162
	local listTop = if narrow then 234 elseif phone then 224 else 204
	local listBottom = if narrow then 64 else 48
	body.Size = UDim2.new(1, -24, 1, -24)
	local closeSize = Viewport.TOUCH_MIN
	closeButton.Size = UDim2.fromOffset(closeSize, closeSize)
	closeButton.Position = UDim2.new(1, -horizontalInset - closeSize, 0, if narrow then 36 else 46)
	seal.Position = UDim2.fromOffset(22, 48)
	seal.Visible = not narrow
	actTitle.Position = if narrow then UDim2.fromOffset(12, 38) else UDim2.fromOffset(92, 46)
	actTitle.Size = if narrow then UDim2.new(1, -128, 0, 42) else UDim2.new(1, if phone then -218 else -206, 0, 32)
	actTitle.TextSize = if narrow then 21 else 28
	actTitle.TextWrapped = narrow
	progressLabel.Position = UDim2.fromOffset(if narrow then 12 else 92, 82)
	progressLabel.Size = if narrow then UDim2.new(1, -24, 0, 40) else UDim2.new(1, -114, 0, 20)
	progressLabel.TextWrapped = narrow
	headerRule.Position = UDim2.fromOffset(horizontalInset, if narrow then 124 else 118)
	headerRule.Size = UDim2.new(1, -2 * horizontalInset, 0, 1)
	campaignBar.Position = UDim2.fromOffset(horizontalInset, campaignTop)
	campaignBar.Size = UDim2.new(1, -2 * horizontalInset, 0, tabHeight)
	for _, strip in { tabBar, worldBar } do
		local reserved = if strip == tabBar then MODE_WIDTH + Viewport.GAP_MIN else 0
		strip.Position = UDim2.fromOffset(horizontalInset, tabsTop)
		strip.Size = UDim2.new(1, -2 * horizontalInset - reserved, 0, tabHeight)
		strip.ScrollBarThickness = if narrow then 3 else 0
	end
	modeButton.Position = UDim2.new(1, -horizontalInset, 0, tabsTop)
	modeButton.Size = UDim2.fromOffset(MODE_WIDTH, tabHeight)
	for _, scroll in { list, towerList } do
		scroll.Position = UDim2.fromOffset(scrollInset, listTop)
		scroll.Size = UDim2.new(1, -2 * scrollInset, 1, -listTop - listBottom)
	end
	notice.Position = UDim2.new(0, horizontalInset, 1, if narrow then -56 else -36)
	notice.Size = UDim2.new(1, -2 * horizontalInset, 0, if narrow then 44 else 24)
	notice.TextWrapped = narrow
	towerStarObjectives.Size = UDim2.new(1, 0, 0, if narrow then 54 else 36)

	for _, row in rows do
		row.frame.Size = UDim2.new(1, 0, 0, if narrow then NARROW_CARD_HEIGHT else 72)
		layoutStageCard(row, phone, narrow, false)
	end
	for _, row in towerRows do
		local base = if narrow then NARROW_CARD_HEIGHT else 78
		local ruleHeight = if narrow then 96 else TOWER_RULE_HEIGHT
		row.frame.Size = UDim2.new(1, 0, 0, base + (if row.rule then ruleHeight else 0))
		layoutStageCard(row, phone, narrow, true)
		row.best.Position = if narrow then UDim2.fromOffset(12, 123) else UDim2.new(1, -120, 0, 55)
		row.best.Size = if narrow then UDim2.new(1, -144, 0, 18) else UDim2.fromOffset(108, 18)
		row.best.TextXAlignment = if narrow then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center
		if row.rule then
			row.rule.Position = UDim2.fromOffset(12, base)
			row.rule.Size = UDim2.new(1, -24, 0, ruleHeight - 8)
		end
	end
	return Vector2.new(width, height)
end

-- Rendering --------------------------------------------------------------------------------------

local function renderDifficultyTabs(s: Snapshot?)
	local state = s and s.towerCampaign
	local difficulties = s and s.towerCampaignDifficulties
	local world = TowerCampaignConfig.Worlds[selectedWorld]
	local sequence = CampaignObjectives.difficultySequence(
		state ~= nil and TowerCampaignConfig.isWorldUnlocked(state, world.id),
		state ~= nil
			and difficulties ~= nil
			and TowerCampaignConfig.isDifficultyOpen(state, difficulties, world, "hard"),
		state ~= nil
			and difficulties ~= nil
			and TowerCampaignConfig.isDifficultyOpen(state, difficulties, world, "nightmare")
	)
	local colors = UITheme.Webtoon.Colors
	for _, step in sequence do
		local tab = difficultyTabs[step.key]
		tab.BackgroundColor3 = if step.key == (selectedDifficulty or "normal")
			then colors.SystemCyanDeep
			else colors.PanelDarkElevated
		tab.TextColor3 = if step.state == "locked" then C.Muted else C.Text
	end
end

local function renderTower(s: Snapshot?)
	local WT = UITheme.Webtoon
	local towerState: TowerProgress = if s and s.towerCampaign
		then s.towerCampaign
		else TowerCampaignConfig.createDefault()
	local replayStars = if s then s.towerCampaignDifficultyStars else nil
	local difficulties = if s then s.towerCampaignDifficulties else nil
	local difficulty: ReplayDifficulty? = if difficulties then selectedDifficulty else nil
	local bestStars = if difficulty
		then (if replayStars then replayStars[difficulty] else nil)
		elseif s then s.towerCampaignBestStars
		else nil
	towerStarObjectives.Visible = bestStars ~= nil
	local teamPower = if s then s.teamPower else 0
	local world = TowerCampaignConfig.Worlds[selectedWorld] :: TowerWorld
	local worldOpen = s ~= nil
		and (
			if difficulty and difficulties
				then TowerCampaignConfig.isDifficultyOpen(towerState, difficulties, world, difficulty)
				else TowerCampaignConfig.isWorldUnlocked(towerState, world.id)
		)
	local cleared = if difficulty and difficulties
		then difficulties[difficulty][world.id] or 0
		else TowerCampaignConfig.clearedCountInWorld(towerState, world.id)
	local prerequisite = if difficulty == "hard" then "Normal" else TowerCampaignConfig.ReplayDifficultyNames.hard
	local tierRequirement = `Clear {prerequisite} Act {TowerCampaignConfig.ACTS_PER_WORLD}`
	local material = world.awakeningMaterial
	local owned = towerState.awakeningMaterials[material.id] or 0
	sealGlyph.Text = world.code
	actTitle.Text = world.name
	local previous = TowerCampaignConfig.Worlds[selectedWorld - 1]
	progressLabel.Text = if worldOpen
		then `Cleared {cleared} / {#world.stages}  ·  Team power {formatNumber(teamPower)}`
		elseif difficulty then `Locked · {tierRequirement}`
		elseif previous then `Locked · Clear {previous.name} Act 6 to enter`
		else "Connecting to the Tower…"
	local perk = `{world.heroSeries} heroes gain +{TowerCampaignConfig.MATCHING_SERIES_ATK_PERCENT}% ATK here.`
	worldHeader.text.Text = `{world.synopsis} {material.name}: {owned} owned.\n{perk}`
	if worldHeader.tag then
		worldHeader.tag.Text = world.tierLabel
	end
	worldHeader.accent.BackgroundColor3 = world.accent

	for worldOrder, tab in worldTabs do
		local w = TowerCampaignConfig.Worlds[worldOrder]
		local open = s ~= nil
			and (
				if difficulty and difficulties
					then TowerCampaignConfig.isDifficultyOpen(towerState, difficulties, w, difficulty)
					else TowerCampaignConfig.isWorldUnlocked(towerState, w.id)
			)
		local selected = worldOrder == selectedWorld
		tab.BackgroundColor3 = if selected
			then w.accent
			elseif open then WT.Colors.PanelDarkElevated
			else WT.Colors.InkMuted
		tab.TextColor3 = UITheme.webtoonTextOn("dark")
	end

	for _, row in towerRows do
		local stage = row.stage
		row.frame.Visible = stage.worldId == world.id
		if not row.frame.Visible then
			continue
		end
		local isCleared = if difficulty
			then stage.actNumber <= cleared
			else TowerCampaignConfig.isStageCleared(towerState, stage.id)
		local stageOpen = s ~= nil
			and (
				if difficulty and difficulties
					then TowerCampaignConfig.isReplayUnlocked(towerState, difficulties, stage.id, difficulty)
					else TowerCampaignConfig.isStageUnlocked(towerState, stage.id)
			)
		local needed = TowerCampaignConfig.recommendedPower(stage.id, difficulty)
		if stageOpen and bestStars then
			local best = if difficulty
				then bestStars[stage.id] or 0
				else TowerCampaignConfig.getBestStars(towerState, bestStars, stage.id)
			row.best.Text = `Best {best}/3 stars`
			row.best.Visible = true
		else
			row.best.Visible = false
		end
		local buttonY = if narrowStoryline then NARROW_ACTION_Y elseif row.best.Visible then 31 else 39
		row.button.Position = UDim2.new(1, -120, 0, buttonY)
		row.button.Text = if isCleared then "Replay" elseif stageOpen then "Challenge" else "Locked"
		local chrome = WT.Chrome
		if chrome then
			row.button.BackgroundColor3 = if isCleared
				then chrome.NavyElevated
				elseif stageOpen then chrome.RibbonFill
				else chrome.NavyDeep
			row.button.TextColor3 = if isCleared
				then chrome.IceText
				elseif stageOpen then chrome.InkOuter
				else WT.Colors.TextLightMuted
		end
		row.status.Text = if difficulty and not worldOpen
			then tierRequirement
			elseif difficulty and not stageOpen then `Clear Act {stage.actNumber - 1} first`
			elseif difficulty and isCleared then "Replay: no reward"
			elseif difficulty then `First clear: {formatNumber(
				TowerCampaignConfig.difficultyFirstClearCoins(stage, difficulty)
			)} Won`
			elseif isCleared then `Replay: {towerRewardText(stage.reclearRewards)}`
			else `First clear: {towerRewardText(stage.firstClearRewards)}`
		row.status.TextColor3 = if isCleared then WT.Colors.SystemCyan else WT.Colors.CaptionAccent
		local weak = stageOpen and not isCleared and teamPower < needed
		row.power.Text = `{stage.boss.name} · Rec. power {formatNumber(needed)}`
		row.power.TextColor3 = if weak then WT.Colors.Impact else WT.Colors.TextLightMuted
	end
end

render = function()
	local s = snapshot
	local isTower = selectedCampaign == "tower"
	local showingResult = towerResult ~= nil
	resultCard.Visible = showingResult
	seal.Visible = not showingResult and not narrowStoryline
	actTitle.Visible = not showingResult
	headerRule.Visible = not showingResult
	campaignBar.Visible = not showingResult
	progressLabel.Visible = not showingResult
	tabBar.Visible = not showingResult and not isTower
	modeButton.Visible = not showingResult and not isTower
	list.Visible = not showingResult and not isTower
	towerList.Visible = not showingResult and isTower
	worldBar.Visible = not showingResult and isTower
	if showingResult then
		renderAttemptResult(s)
		return
	end
	ribbon.titleLabel.Text = if isTower then "RIFT TOWER" else "STORYLINE"
	towerCampaignTab.BackgroundColor3 = if isTower then Chrome.RibbonFill else C.Surface
	towerCampaignTab.TextColor3 = if isTower then Chrome.InkOuter else C.Muted
	legacyCampaignTab.BackgroundColor3 = if isTower then C.Surface else Chrome.RibbonFill
	legacyCampaignTab.TextColor3 = if isTower then C.Muted else Chrome.InkOuter

	if isTower then
		local difficultyAvailable = s ~= nil and s.towerCampaignDifficulties ~= nil
		difficultyBar.Visible = difficultyAvailable
		if not difficultyAvailable then
			selectedDifficulty = nil
		end
		renderDifficultyTabs(s)
		renderTower(s)
		revealSelectedWorld()
		return
	end
	local highest = if s then s.highestStage else 0
	local teamPower = if s then s.teamPower else 0
	local act = StorylineConfig.getAct(selectedAct) :: Act
	local actOpen = s ~= nil and StorylineConfig.isActUnlocked(s, act.number)
	sealGlyph.Text = act.numeral
	actTitle.Text = `Act {act.numeral} · {act.title}`
	local actCleared = math.clamp(highest - act.firstStage + 1, 0, act.lastStage - act.firstStage + 1)
	local actTotal = act.lastStage - act.firstStage + 1
	-- Act I has no act before it, and the first render runs before the server's snapshot arrives.
	local previousAct = StorylineConfig.getAct(act.number - 1)
	local hardOpen = s ~= nil and StorylineConfig.isHardOpen(s)
	local hard = hardMode and hardOpen
	local hardHighest = if s then s.hardStage else 0
	if hard then
		actCleared = math.clamp(hardHighest - act.firstStage + 1, 0, actTotal)
	end
	modeButton.Text = if hard then "Hard" else "Normal"
	modeButton.BackgroundColor3 = if hard then C.TitlePanel elseif hardOpen then C.Selected else C.Recessed
	modeButton.TextColor3 = if hard then C.TitleInk elseif hardOpen then C.Text else C.Muted
	progressLabel.Text = if hard
		then `Hard · Cleared {actCleared} / {actTotal}  ·  Team power {formatNumber(teamPower)}`
		elseif actOpen then `Cleared {actCleared} / {actTotal}  ·  Team power {formatNumber(teamPower)}`
		elseif previousAct then `Sealed · Clear Act {previousAct.numeral} to enter`
		else "Unrolling the chronicle…"
	for number, tab in tabs do
		local selected = number == selectedAct
		local open = s ~= nil and StorylineConfig.isActUnlocked(s, number)
		tab.BackgroundColor3 = if selected then C.Selected else C.Surface
		tab.TextColor3 = if selected then C.Cyan elseif open then C.Text else C.Muted
	end
	revealSelectedAct()
	for header, actNumber in episodeHeaders do
		header.Visible = actNumber == selectedAct
	end
	for index, row in rows do
		local stage = StorylineConfig.getStage(index) :: Stage
		row.frame.Visible = stage.actNumber == selectedAct
		if hard and s then
			-- Only the selected act's rows are worked out: the Hard squad is rebuilt for each one.
			if not row.frame.Visible then
				continue
			end
			local cleared = index <= hardHighest
			local open = StorylineConfig.isHardStageUnlocked(s, index)
			local needed = StorylineConfig.hardRecommendedPower(index)
			row.button.Text = if cleared then "Replay" elseif open then "Challenge" else "Locked"
			row.button.BackgroundColor3 = if cleared then C.Surface elseif open then C.Selected else C.Recessed
			row.button.TextColor3 = if open then C.Text else C.Muted
			row.status.Text = if cleared
				then "Hard cleared"
				elseif index > highest then "Clear it on Normal first"
				else `Hard clear: {rewardText(StorylineConfig.hardRewards(index))}`
			row.status.TextColor3 = if cleared then C.Cyan else C.Warning
			row.power.Text = `{stage.boss.name} · Hard power {formatNumber(needed)}{row.weakness}`
			row.power.TextColor3 = if open and not cleared and teamPower < needed then C.Warning else C.Muted
			continue
		end
		row.power.Text = row.normalPower
		local cleared = index <= highest
		local open = s ~= nil and StorylineConfig.isStageUnlocked(s, index)
		row.button.Text = if cleared then "Replay" elseif open then "Challenge" else "Locked"
		row.button.BackgroundColor3 = if cleared then C.Surface elseif open then C.Selected else C.Recessed
		row.button.TextColor3 = if open then C.Text else C.Muted
		row.status.Text = if cleared then "Cleared" else `First clear: {rewardText(stage.rewards)}`
		row.status.TextColor3 = if cleared then C.Cyan else C.Warning
		local weak = open and not cleared and teamPower < StorylineConfig.recommendedPower(index)
		row.power.TextColor3 = if weak then C.Warning else C.Muted
	end
end

showNotice = function(message: string, seconds: number?)
	noticeToken += 1
	local token = noticeToken
	notice.Text = message
	task.delay(seconds or 4, function()
		if token == noticeToken then
			notice.Text = ""
		end
	end)
end

local function fitScale(): number
	if Viewport.isPhone() then
		return 1
	end
	local camera = Workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else PANEL_SIZE
	return math.clamp(math.min(viewport.X / (PANEL_SIZE.X + 40), viewport.Y / (PANEL_SIZE.Y + 40)), 0.5, 1)
end

local popPanel = WebtoonPanel.bindPop(panel, panelScale, fitScale)
local function rescale()
	panelScale.Scale = fitScale()
end

local function layoutResults(room: Vector2, phone: boolean)
	local top = if phone then 92 else 98
	local height = if phone then math.clamp(room.Y - top - 24, 166, 246) else 246
	resultCard.Position = UDim2.fromOffset(18, top)
	resultCard.Size = UDim2.new(1, -36, 0, height)
end

local function focusTowerProgress(s: Snapshot)
	if not needsTowerProgressFocus or not s.towerCampaign then
		return
	end
	needsTowerProgressFocus = false
	local nextAct = math.min(TowerCampaignConfig.totalCleared(s.towerCampaign) + 1, TowerCampaignConfig.TOTAL_ACTS)
	selectedWorld = TowerCampaignConfig.Stages[nextAct].worldOrder
end

local function focusRequestedWorld(): boolean
	local worldId = if AwakeningSources then AwakeningSources.takeRequestedWorld() else nil
	local world = if worldId then TowerCampaignConfig.getWorld(worldId) else nil
	if not world then
		return false
	end

	selectedCampaign = "tower"
	selectedDifficulty = nil
	userPickedCampaign = true
	needsTowerProgressFocus = false
	selectedWorld = world.order
	lastWorldStripWidth = 0
	towerList.CanvasPosition = Vector2.zero
	clearAttemptResult()
	playerGui:SetAttribute(STORYLINE_CAMPAIGN_INTENT, nil)
	return true
end

local function setOpen(open: boolean): boolean
	if open == isOpen then
		return false
	end
	isOpen = open
	if open then
		local intent = playerGui:GetAttribute(STORYLINE_CAMPAIGN_INTENT)
		local firstFight = intent == StorylineRemotes.BOXER_FIRST_FIGHT_INTENT
		-- The Tower and Today entries follow progress. The first-fight guide points to Act 1.
		if not focusRequestedWorld() and (intent == "tower" or firstFight) then
			playerGui:SetAttribute(STORYLINE_CAMPAIGN_INTENT, nil)
			selectedCampaign = "tower"
			selectedDifficulty = nil
			needsTowerProgressFocus = not firstFight
			userPickedCampaign = true
			if firstFight then
				selectedWorld = TowerCampaignConfig.Stages[1].worldOrder
				towerList.CanvasPosition = Vector2.zero
			end
		end
		local s = snapshot
		if s then
			if not userPickedCampaign then
				selectedCampaign = chooseDefaultCampaign(s)
			end
			focusTowerProgress(s)
			local next = StorylineConfig.getActForStage(math.min(s.highestStage + 1, StorylineConfig.STAGE_COUNT))
			selectedAct = if next then next.number else 1
		end
		rescale()
		render()
		send(Actions.Sync)
	end
	return true
end

-- Scene flow -------------------------------------------------------------------------------------

local function waitForResult(index: number, hard: boolean): Result?
	local start = os.clock()
	while os.clock() - start < (if fightStarted then FIGHT_TIMEOUT else START_TIMEOUT) do
		local result = latestResult
		if result and result.campaign ~= "tower" and result.stage == index and result.hard == hard then
			return result
		end
		task.wait(0.1)
	end
	return nil
end

local function waitForTowerResult(stage: TowerStage, difficulty: ReplayDifficulty?): Result?
	local start = os.clock()
	while os.clock() - start < (if fightStarted then FIGHT_TIMEOUT else START_TIMEOUT) do
		local result = latestResult
		if result and result.towerDifficulty == difficulty and TowerCampaignScenes.matches(stage, result) then
			return result
		end
		task.wait(0.1)
	end
	return nil
end

local function playScene(scene: StorylineDialogue.Scene)
	gui.Enabled = false
	StorylineDialogue.play(scene)
	gui.Enabled = true
end

local function towerVictoryNotice(result: Result, message: string): string
	local stars = result.towerAttemptStars
	return if stars then `{stars}/3 stars · {message}` else message
end

renderAttemptResult = function(s: Snapshot?)
	local attempt = towerResult
	if not attempt then
		return
	end
	local result, stage, difficulty = attempt.result, attempt.stage, attempt.difficulty
	renderBossClear(result, stage)
	local difficultyName = CampaignObjectives.DIFFICULTY_NAMES[difficulty or "normal"]
	resultTitle.Text = `Act {stage.actNumber} · {stage.name} · {difficultyName}`
	local outcome = if result.outcome == "victory"
		then "Victory"
		elseif result.outcome == "defeat" then "Defeat"
		else "Timeout"
	local stars = result.towerAttemptStars
	local validStars = stars and stars >= 1 and stars <= 3 and stars % 1 == 0
	local best: number? = nil
	if s then
		if difficulty then
			local tierStars = s.towerCampaignDifficultyStars
			best = if tierStars then tierStars[difficulty][stage.id] else nil
		elseif s.towerCampaign then
			best = TowerCampaignConfig.getBestStars(s.towerCampaign, s.towerCampaignBestStars or {}, stage.id)
		end
	end
	local score = if validStars
		then towerVictoryNotice(result, outcome)
		elseif result.outcome == "victory" then "Victory · Attempt stars unavailable"
		else `{outcome} · 0/3 stars`
	local bestScore = if best then ` · Best {best}/3 stars` else ""
	resultScore.Text = `{score}{bestScore}`

	local met = CampaignObjectives.evaluateAttempt(result)
	local metByKey: { [string]: boolean? } = { win = met.win, quick = met.quick, survival = met.survival }
	for index, objective in CampaignObjectives.OBJECTIVES do
		local state = metByKey[objective.key]
		local status = if state == nil then "Unknown" elseif state then "Met" else "Not met"
		resultObjectives[index].Text = `{objective.label} · {status}`
	end

	local rewards = if result.towerRewards then towerRewardText(result.towerRewards) else ""
	resultRewards.Text = rewards
	resultRewards.Visible = rewards ~= ""
	local nextWorld = TowerCampaignConfig.Worlds[stage.worldOrder + 1]
	resultUnlock.Visible = not difficulty
		and result.outcome == "victory"
		and result.firstClear
		and stage.isWorldBoss
		and nextWorld ~= nil
	resultUnlock.Text = if nextWorld then `{nextWorld.name} is open.` else ""

	local actions = CampaignObjectives.resultsActions(result)
	retryButton.Visible = actions.retry
	editLineupButton.Visible = actions.editLineup
	dismissResult.Text = if actions.continue then "Continue" else "Close"
	local canRetry = not busy and pendingTowerRequestId == nil
	retryButton.Interactable = canRetry
	retryButton.TextColor3 = if canRetry then C.Text else C.Muted
end

onChallengeTower = function(worldId: string, stageId: string, difficulty: ReplayDifficulty?)
	local s = snapshot
	local world = TowerCampaignConfig.getWorld(worldId)
	local stage = TowerCampaignConfig.getStage(stageId)
	if
		busy
		or pendingTowerRequestId ~= nil
		or not s
		or not s.towerCampaign
		or not world
		or not stage
		or stage.worldId ~= world.id
	then
		return
	end
	local difficulties = s.towerCampaignDifficulties
	local unlocked = if difficulty
		then difficulties ~= nil and TowerCampaignConfig.isReplayUnlocked(
			s.towerCampaign,
			difficulties,
			stage.id,
			difficulty
		)
		else TowerCampaignConfig.isStageUnlocked(s.towerCampaign, stage.id)
	if not unlocked then
		return
	end
	busy = true
	render()

	PanelRouter.close(PANEL_NAME)
	task.wait(0.2)
	if not difficulty and not TowerCampaignConfig.isStageCleared(s.towerCampaign, stage.id) then
		TowerCampaignScenes.play(playerGui, TowerCampaignScenes.getOpening(stage), world.accent, "Start fight")
	end

	latestResult = nil
	fightStarted = false
	if s.towerSupportsRequestId then
		lastTowerRequestId = lastTowerRequestId % StorylineRemotes.MAX_TOWER_REQUEST_ID + 1
		pendingTowerRequestId = lastTowerRequestId
	end
	local sent = if difficulty
		then pcall(send, Actions.ChallengeTowerDifficulty, world.id, stage.id, pendingTowerRequestId, difficulty)
		else pcall(send, Actions.ChallengeTower, world.id, stage.id, pendingTowerRequestId)
	local result = if sent then waitForTowerResult(stage, difficulty) else nil
	pendingTowerRequestId = nil
	if not difficulty and result and result.firstClear and PanelRouter.current() == PanelRouter.NONE then
		TowerCampaignScenes.play(playerGui, TowerCampaignScenes.getVictory(stage, result), world.accent, "Continue")
	end
	if PanelRouter.current() == PanelRouter.NONE then
		PanelRouter.open(PANEL_NAME)
	end
	if not result then
		showNotice("The Tower gate did not answer. Try again in a moment.")
	else
		local nextWorld = TowerCampaignConfig.Worlds[world.order + 1]
		if not difficulty and result.outcome == "victory" and result.firstClear and stage.isWorldBoss and nextWorld then
			selectedWorld = nextWorld.order
		end
		if isOpen then
			local sheetScroll = panel:FindFirstAncestorWhichIsA("ScrollingFrame")
			if sheetScroll then
				sheetScroll.CanvasPosition = Vector2.zero
			end
			resultDetails.CanvasPosition = Vector2.zero
			towerResult = { result = result, stage = stage, difficulty = difficulty }
		end
	end

	busy = false
	render()
end

onChallenge = function(index: number)
	local s = snapshot
	local stage = StorylineConfig.getStage(index)
	if busy or not s or not stage then
		return
	end
	local hard = hardMode and StorylineConfig.isHardOpen(s)
	local unlocked = if hard
		then StorylineConfig.isHardStageUnlocked(s, index)
		else StorylineConfig.isStageUnlocked(s, index)
	if not unlocked then
		return
	end
	busy = true
	render()

	local episode = StorylineConfig.getEpisodeForStage(index)
	if not hard and episode and index == episode.firstStage and not s.seenEpisodes[episode.id] then
		playScene({ lines = episode.opening })
		send(Actions.MarkEpisodeSeen, episode.id)
	end

	-- Presentation only: the server decides the fight when Actions.Challenge is sent below.
	local act = StorylineConfig.getActForStage(index)
	-- The finale card is for the first attempt on an act's last stage; replays keep only the boss entrance.
	if not hard and act and index == act.lastStage and index > s.highestStage and BossEntrance.has(stage.boss) then
		gui.Enabled = false
		BossEntrance.finaleCard(act, stage.boss)
		gui.Enabled = true
	end
	if BossEntrance.has(stage.boss) then
		gui.Enabled = false
		BossEntrance.play(stage.boss)
		gui.Enabled = true
	end

	local lastLine = StorylineConfig.getVersusLine(stage)
	playScene({
		title = if hard then `{stage.name} · Hard` else stage.name,
		subtitle = `Act {(StorylineConfig.getActForStage(index) :: Act).numeral} · Stage {StorylineConfig.stageNumberInAct(
			index
		)} · {stage.boss.name}, {stage.boss.title}`,
		versus = { ally = lastLine, enemy = stage.defeat },
		lines = stage.intro,
	})

	-- The fight plays in the arena (BattleStart / BattleAction / BattleEnd), so
	-- this panel steps aside until the server's result arrives, then returns for the outcome scene.
	latestResult = nil
	fightStarted = false
	PanelRouter.close(PANEL_NAME)
	task.wait(0.2)
	send(if hard then Actions.ChallengeHard else Actions.Challenge, index)
	local result = waitForResult(index, hard)
	-- Come back for the outcome scene unless the player opened another panel during the fight.
	if PanelRouter.current() == PanelRouter.NONE then
		PanelRouter.open(PANEL_NAME)
	end
	if not result then
		showNotice("The challenge did not start. Try again in a moment.")
	elseif result.outcome == "victory" then
		local rewards = result.rewards
		local victoryLines = { stage.victory }
		for _, line in stage.outro do
			table.insert(victoryLines, line)
		end
		-- What this clear opened. Said as the scene's last line, which is on screen on every device, and
		-- again in the panel's notice for a player who skipped the scene.
		local opened = if not hard and result.firstClear then AgendaConfig.unlockNotice(index) else nil
		if opened then
			table.insert(victoryLines, { speaker = "", side = "narrator", text = opened })
		end
		playScene({
			banner = if rewards then `Victory · {rewardText(rewards)}` else "Victory",
			lines = victoryLines,
		})
		local nextAct = if act then StorylineConfig.getAct(act.number + 1) else nil
		if not hard and result.firstClear and act and nextAct and index == act.lastStage then
			selectedAct = nextAct.number
			showNotice(`Act {nextAct.numeral} · {nextAct.title} is open.`)
		end
		-- A mode opening matters more than the next act, whose tab is already selected.
		if opened then
			showNotice(opened:gsub("Sect Trials", "Faction Trials"), UNLOCK_NOTICE_SECONDS)
		end
	else
		local needed = if hard
			then StorylineConfig.hardRecommendedPower(index)
			else StorylineConfig.recommendedPower(index)
		local advice = StorylineConfig.defeatAdvice(result.teamPower or s.teamPower, needed, formatNumber)
		playScene({
			banner = if result.outcome == "timeout"
				then "The duel stalls · Train and return"
				else "Defeat · Train and return",
			lines = { stage.defeat, { speaker = "", side = "narrator", text = advice } },
		})
	end

	busy = false
	render()
end

-- Wiring -----------------------------------------------------------------------------------------

if AwakeningSources then
	playerGui:GetAttributeChangedSignal(STORYLINE_CAMPAIGN_INTENT):Connect(function()
		if isOpen and playerGui:GetAttribute(STORYLINE_CAMPAIGN_INTENT) == "tower" and focusRequestedWorld() then
			render()
		end
	end)
end

syncRemote.OnClientEvent:Connect(function(payload: Snapshot)
	snapshot = payload
	focusTowerProgress(payload)
	if not userPickedCampaign then
		selectedCampaign = chooseDefaultCampaign(payload)
	end
	render()
end)

resultRemote.OnClientEvent:Connect(function(payload: Result)
	-- Filter before storing so a delayed result cannot replace the pending attempt's result.
	if type(payload) == "table" and payload.towerRequestId == pendingTowerRequestId then
		latestResult = payload
	end
end)

BattleRemotes.get(BattleRemotes.BattleStart).OnClientEvent:Connect(function(payload: BattleRemotes.StartPayload)
	if type(payload) == "table" and payload.storyline == true then
		fightStarted = true
	end
end)

local function watchViewport()
	rescale()
	local camera = Workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	end
end
watchViewport()
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchViewport)

local function layoutCaptions()
	local buttonTextSize = UITheme.Webtoon.TextSize
	local size = if narrowStoryline then buttonTextSize.Caption else buttonTextSize.Button
	for _, button in { retryButton, editLineupButton, dismissResult } do
		button.TextSize = size
		button.TextWrapped = narrowStoryline
	end
	for _, tab in difficultyTabs do
		tab.TextSize = size
	end
end

render()
gui.Parent = playerGui
measureStoryline(if Viewport.isPhone() then PhoneSheet.room() else Viewport.safeSize())
layoutCaptions()
PhoneSheet.attach({
	panel = panel,
	designSize = PANEL_SIZE,
	measure = function(room)
		local phone = Viewport.isPhone()
		if phone then
			local sheet = panel:FindFirstAncestor("PhoneSheet")
			local sheetClose = if sheet then sheet:FindFirstChild("SheetClose") else nil
			if sheetClose and sheetClose:IsA("TextButton") and not sheetClose:FindFirstChild("ChunkyInnerBevel") then
				WebtoonPanel.chunkyButton(
					sheetClose,
					{ tone = "Crimson", bevel = Chrome.CloseRedHighlight, textSize = 22 }
				)
				sheetClose.BackgroundColor3 = Chrome.CloseRed
			end
		end
		layoutResults(room, phone)
		local size = measureStoryline(room)
		layoutCaptions()
		seal.Visible = towerResult == nil and not narrowStoryline
		return size
	end,
	scale = panelScale,
	title = "Storyline",
	style = "webtoon",
	hide = closeButton,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})
send(Actions.Sync)
PanelRouter.register(PANEL_NAME, {
	roots = { shade, panel },
	close = { closeButton, shade },
	closeDelay = WebtoonPanel.PopCloseTime,
	onOpen = function()
		if setOpen(true) then
			popPanel(true)
		end
	end,
	onClose = function()
		if setOpen(false) then
			clearAttemptResult()
			notice.Text = ""
			PanelRouter.hide(shade)
			popPanel(false, function()
				PanelRouter.hide(panel)
			end)
		end
	end,
})
