--!strict

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local TweenService = game:GetService("TweenService")

local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local RaidConfig = require(ReplicatedStorage.Shared.RaidConfig)
local BossRushConfig = require(ReplicatedStorage.Shared.BossRushConfig)
local DuelConfig = require(ReplicatedStorage.Shared.DuelConfig)
local RealmConfig = require(ReplicatedStorage.Shared.RealmConfig)
local SectTrialConfig = require(ReplicatedStorage.Shared.SectTrialConfig)
local ClientSettings = require(ReplicatedStorage.Shared.ClientSettings)
local StorylineRemotes = require(ReplicatedStorage.Shared.StorylineRemotes)
local RaidRemotes = require(ReplicatedStorage.Shared.RaidRemotes)
local BossRushRemotes = require(ReplicatedStorage.Shared.BossRushRemotes)
local DuelRemotes = require(ReplicatedStorage.Shared.DuelRemotes)
local RealmRemotes = require(ReplicatedStorage.Shared.RealmRemotes)
local SectTrialRemotes = require(ReplicatedStorage.Shared.SectTrialRemotes)
local AudioConfig = require(ReplicatedStorage.AudioConfig)

local player = Players.LocalPlayer :: Player
local playerGui = player:WaitForChild("PlayerGui")
local Webtoon = UITheme.Webtoon
local darkSurface: WebtoonPanel.Surface = "dark"
local Type = Webtoon.TextSize
local rgb = Color3.fromRGB
local ink = Webtoon.Colors.Border
local navy = rgb(15, 20, 36)
local panelNavy = rgb(21, 28, 51)
local raisedNavy = rgb(29, 39, 69)
local cyan = Webtoon.Colors.SystemCyan
local blue = rgb(37, 115, 194)
local blueShade = rgb(24, 81, 143)
local gold = Webtoon.Colors.CaptionAccent
local goldShade = rgb(212, 175, 90)
local green = rgb(46, 184, 92)
local slate = rgb(76, 86, 112)
local white = Webtoon.Colors.TextLight
local muted = Webtoon.Colors.TextLightMuted
local touch = Viewport.TOUCH_MIN
local gap = Viewport.GAP_MIN
local ribbonPosition = UDim2.new(0.5, 0, 0, -20)

local gui = Instance.new("ScreenGui")
PanelRouter.hide(gui)
gui.Name = "PlayHubGui"
gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 12

local function gradient(target: GuiObject, light: Color3, dark: Color3): UIGradient
	target.BackgroundColor3 = Color3.new(1, 1, 1)
	local fill = Instance.new("UIGradient")
	fill.Color = ColorSequence.new(light, dark)
	fill.Rotation = 90
	fill.Parent = target
	return fill
end

local function label(parent: GuiObject, value: string, size: number, color: Color3): TextLabel
	local text = Instance.new("TextLabel")
	text.BackgroundTransparency = 1
	text.Text = value
	text.FontFace = Webtoon.Faces.Heading
	text.TextSize = size
	text.TextColor3 = color
	text.TextWrapped = true
	text.Parent = parent
	return text
end

local function button(parent: GuiObject, value: string, border: Color3, light: Color3, dark: Color3): TextButton
	local control = Instance.new("TextButton")
	control.Name = value
	WebtoonPanel.button(control, { text = value, radius = 6, minTouch = false, textSize = Type.Caption })
	control.BackgroundColor3 = light
	local bevel = Instance.new("Frame")
	bevel.Name = "BottomBevel"
	bevel.BackgroundColor3 = dark
	bevel.BorderSizePixel = 0
	bevel.Position = UDim2.new(0, 5, 1, -5)
	bevel.Size = UDim2.new(1, -10, 0, 3)
	bevel.Parent = control
	local trim = control:FindFirstChildOfClass("UIStroke")
	if trim then
		trim.Color = border
	end
	control.Parent = parent
	return control
end

local backdrop = PanelRouter.backdrop(gui, 0.28)
backdrop.BackgroundColor3 = ink

local modal = WebtoonPanel.frame(gui, {
	name = "PlayHub",
	surface = darkSurface,
	borderColor = ink,
	borderThickness = 4,
	radius = 10,
	active = true,
	anchorPoint = Vector2.new(0.5, 0),
})
modal.BackgroundColor3 = goldShade

local bevel = WebtoonPanel.frame(modal, {
	name = "InnerBevel",
	surface = darkSurface,
	borderColor = navy,
	borderThickness = 2,
	radius = 7,
	position = UDim2.fromOffset(4, 4),
	size = UDim2.new(1, -8, 1, -8),
})
gradient(bevel, raisedNavy, navy)

for _, side in { -1, 1 } do
	local fold = WebtoonPanel.frame(modal, {
		name = "RibbonFold",
		surface = darkSurface,
		borderColor = ink,
		radius = 3,
		anchorPoint = Vector2.new(0.5, 0),
		position = UDim2.new(0.5, side * 77, 0, -9),
		size = UDim2.fromOffset(23, 23),
		zIndex = 2,
	})
	fold.Rotation = side * 12
	gradient(fold, goldShade, rgb(138, 89, 38))
end

local ribbon = WebtoonPanel.frame(modal, {
	name = "TitleRibbon",
	surface = darkSurface,
	borderColor = ink,
	borderThickness = 3,
	radius = 6,
	anchorPoint = Vector2.new(0.5, 0),
	position = ribbonPosition,
	size = UDim2.fromOffset(152, 42),
	zIndex = 3,
})
gradient(ribbon, gold, goldShade)
local title = label(ribbon, "PLAY", Type.ChapterTitle, ink)
title.Size = UDim2.fromScale(1, 1)

local closeButton = button(modal, "X", ink, rgb(217, 56, 72), rgb(151, 27, 46))
closeButton.AnchorPoint = Vector2.new(1, 0)
closeButton.Position = UDim2.new(1, 3, 0, -20)
closeButton.Size = UDim2.fromOffset(touch + 4, touch + 4)
closeButton.TextSize = Type.Heading
closeButton.ZIndex = 4

local scroll = Instance.new("ScrollingFrame")
scroll.Name = "Modes"
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 4
scroll.ScrollBarImageColor3 = goldShade
scroll.ScrollingDirection = Enum.ScrollingDirection.Y
scroll.Parent = bevel

local status = WebtoonPanel.frame(scroll, {
	name = "ActiveStage",
	surface = darkSurface,
	borderColor = green,
	radius = 6,
	position = UDim2.fromOffset(3, 3),
})
status.BackgroundColor3 = navy
local stageLabel = label(status, "", Type.Caption, white)
stageLabel.TextXAlignment = Enum.TextXAlignment.Left
stageLabel.Position = UDim2.fromOffset(10, 0)
stageLabel.Size = UDim2.new(1, -136, 1, 0)
local returnButton = button(status, "RETURN TO BATTLE", cyan, blue, blueShade)
returnButton.AnchorPoint = Vector2.new(1, 0.5)
returnButton.Position = UDim2.new(1, -5, 0.5, 0)
returnButton.Size = UDim2.fromOffset(116, touch)
returnButton.Activated:Connect(function()
	PanelRouter.open(PanelRouter.NONE)
end)

local function accentBar(parent: GuiObject, accent: Color3): Frame
	local bar = Instance.new("Frame")
	bar.Name = "AccentBar"
	bar.BorderSizePixel = 0
	bar.Position = UDim2.fromOffset(9, 8)
	bar.Size = UDim2.new(1, -18, 0, 2)
	gradient(bar, accent, navy).Rotation = 0
	bar.Parent = parent
	return bar
end

local hero = WebtoonPanel.frame(scroll, {
	name = "ContinueStory",
	surface = darkSurface,
	borderColor = gold,
	borderThickness = 2,
	radius = 8,
})
gradient(hero, navy, rgb(91, 64, 34)).Rotation = 24
accentBar(hero, gold)

local heroTitle = label(hero, "CONTINUE STORY", Type.Heading, white)
heroTitle.TextXAlignment = Enum.TextXAlignment.Left
local worldLabel = label(hero, "", Type.Caption, gold)
worldLabel.TextXAlignment = Enum.TextXAlignment.Left
local progressLabel = label(hero, "", Type.Caption, muted)
progressLabel.TextXAlignment = Enum.TextXAlignment.Left
local continueButton = button(hero, "CONTINUE", ink, gold, goldShade)
continueButton.TextColor3 = ink
continueButton.Activated:Connect(function()
	playerGui:SetAttribute(StorylineRemotes.CAMPAIGN_INTENT_ATTRIBUTE, "tower")
	PanelRouter.open(StorylineRemotes.PANEL_NAME)
end)

type Mode = {
	title: string,
	status: string,
	action: string,
	route: string?,
	accent: Color3,
	requirement: string?,
	isUnlocked: ((unknown, unknown) -> boolean)?,
}

local function campaignRequirement(actOrder: number, legacyStage: number): string
	local act = TowerCampaignConfig.Stages[actOrder]
	local world = TowerCampaignConfig.Worlds[act.worldOrder]
	return `Clear {world.shortName} Act {act.actNumber}\nor Story Stage {legacyStage}`
end

local modes: { Mode } = {
	{
		title = "RIFT TOWER",
		status = "Weekly floor rewards",
		action = "CLIMB TOWER",
		route = "Tower",
		accent = cyan,
	},
	{
		title = "RAIDS",
		status = "Weekly damage",
		action = "VIEW RAIDS",
		route = RaidRemotes.PANEL_NAME,
		requirement = campaignRequirement(RaidConfig.MANHWA_UNLOCK_STAGE, RaidConfig.UNLOCK_STAGE),
		isUnlocked = function(legacy, cleared)
			return RaidConfig.isUnlocked(RaidConfig.rotationHighest(legacy, cleared))
		end,
		accent = gold,
	},
	{
		title = "BOSS RUSH",
		status = "Daily boss ladder",
		action = "START RUSH",
		route = BossRushRemotes.PANEL_NAME,
		requirement = campaignRequirement(BossRushConfig.MANHWA_UNLOCK_STAGE, BossRushConfig.UNLOCK_STAGE),
		isUnlocked = function(legacy, cleared)
			return BossRushConfig.isUnlocked(BossRushConfig.rotationHighest(legacy, cleared))
		end,
		accent = rgb(251, 103, 114),
	},
	{
		title = "ARENA / DUELS",
		status = "Ranked squads",
		action = "ENTER ARENA",
		route = DuelRemotes.PANEL_NAME,
		requirement = "Clear Story Stage " .. DuelConfig.UNLOCK_STAGE,
		isUnlocked = DuelConfig.isUnlocked,
		accent = cyan,
	},
	{
		title = "SECRET REALM",
		status = "Two-day runs",
		action = "EXPLORE",
		route = RealmRemotes.PANEL_NAME,
		requirement = "Clear Story Stage " .. RealmConfig.UNLOCK_STAGE,
		isUnlocked = RealmConfig.isUnlocked,
		accent = rgb(173, 133, 247),
	},
	{
		title = "FACTION TRIALS",
		status = "Faction squads",
		action = "VIEW TRIALS",
		route = SectTrialRemotes.PANEL_NAME,
		requirement = "Clear Story Stage " .. SectTrialConfig.UNLOCK_STAGE,
		isUnlocked = SectTrialConfig.isUnlocked,
		accent = green,
	},
	{
		title = "DAILY BOUNTIES",
		status = "Daily contracts",
		action = "VIEW BOUNTIES",
		route = "Bounties",
		accent = gold,
	},
	{ title = "MORE MODES", status = "Future updates", action = "COMING SOON", accent = slate },
}

local cards = Instance.new("Frame")
cards.Name = "ModeGrid"
cards.BackgroundTransparency = 1
cards.Parent = scroll
local grid = Instance.new("UIGridLayout")
grid.CellPadding = UDim2.fromOffset(gap, gap)
grid.SortOrder = Enum.SortOrder.LayoutOrder
grid.Parent = cards

local scaleTime = TweenInfo.new(0.13, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local sheenTime = TweenInfo.new(0.42, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local sheenStart = Vector2.new(-1.2, 0)
local sheenEnd = Vector2.new(1.2, 0)
local sheenAlpha = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.43, 1),
	NumberSequenceKeypoint.new(0.5, 0.86),
	NumberSequenceKeypoint.new(0.57, 1),
	NumberSequenceKeypoint.new(1, 1),
})

local function bindFeedback(card: Frame, action: TextButton, rim: UIStroke, scale: UIScale): () -> ()
	local overlay = Instance.new("Frame")
	overlay.Name = "HoverSheen"
	overlay.BorderSizePixel = 0
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.Visible = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = overlay
	local sheen = gradient(overlay, white, white)
	sheen.Transparency = sheenAlpha
	sheen.Rotation = 28
	overlay.Parent = card

	local hovered, focused = false, false
	local pressed: InputObject? = nil
	local scaleTween: Tween? = nil
	local sheenTween: Tween? = nil

	local function stopSheen()
		if sheenTween then
			sheenTween:Cancel()
			sheenTween:Destroy()
			sheenTween = nil
		end
		overlay.Visible = false
	end

	local function updateFeedback()
		if scaleTween then
			scaleTween:Cancel()
			scaleTween:Destroy()
			scaleTween = nil
		end
		rim.Transparency = if pressed then 0 elseif hovered or focused then 0.12 else 0.42
		if not WebtoonPanel.isReducedMotion() then
			local goal = if pressed then 0.975 elseif hovered or focused then 1.02 else 1
			if scale.Scale ~= goal then
				local tween = TweenService:Create(scale, scaleTime, { Scale = goal })
				scaleTween = tween
				tween:Play()
			end
		else
			scale.Scale = 1
			stopSheen()
		end
	end

	card.MouseEnter:Connect(function()
		hovered = true
		updateFeedback()
		stopSheen()
		if
			not WebtoonPanel.isReducedMotion()
			and ClientSettings.getBool("FlashingLights")
			and ClientSettings.getBool("AbilityEffects")
		then
			sheen.Offset = sheenStart
			overlay.Visible = true
			local tween = TweenService:Create(sheen, sheenTime, { Offset = sheenEnd })
			sheenTween = tween
			tween:Play()
		end
	end)
	card.MouseLeave:Connect(function()
		hovered = false
		pressed = nil
		stopSheen()
		updateFeedback()
	end)
	action.SelectionGained:Connect(function()
		focused = true
		updateFeedback()
	end)
	action.SelectionLost:Connect(function()
		focused = false
		pressed = nil
		updateFeedback()
	end)
	action.InputBegan:Connect(function(input)
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			pressed = input
			updateFeedback()
		end
	end)
	action.InputEnded:Connect(function(input)
		if pressed == input then
			pressed = nil
			updateFeedback()
		end
	end)

	local function reset()
		hovered, focused = false, false
		pressed = nil
		stopSheen()
		if scaleTween then
			scaleTween:Cancel()
			scaleTween:Destroy()
			scaleTween = nil
		end
		scale.Scale = 1
		rim.Transparency = 0.42
	end
	card.Destroying:Connect(reset)
	return reset
end

-- The mode configs own normalization so the hub and the server agree on legacy progress.
local function readLegacyProgress(): unknown
	return player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)
end

local function readCampaignProgress(): unknown
	return player:GetAttribute(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE)
end

local function modeUnlocked(mode: Mode, legacy: unknown, cleared: unknown): boolean
	local isUnlocked = mode.isUnlocked
	return mode.route ~= nil and (isUnlocked == nil or isUnlocked(legacy, cleared))
end

local lockUpdates: { (unknown, unknown) -> () } = {}
local feedbackResets: { () -> () } = {}
local lockedFill = ColorSequence.new(navy, panelNavy)
local actionHeight = touch + 2
for index, mode in modes do
	local route = mode.route
	local cell = Instance.new("Frame")
	cell.Name = mode.title
	cell.BackgroundTransparency = 1
	cell.LayoutOrder = index
	cell.Parent = cards

	local card = WebtoonPanel.frame(cell, {
		name = "Card",
		surface = darkSurface,
		borderColor = mode.accent,
		borderThickness = 1.5,
		radius = 8,
		anchorPoint = Vector2.new(0.5, 0.5),
		position = UDim2.fromScale(0.5, 0.5),
		size = UDim2.fromScale(1, 1),
		clipsDescendants = true,
	})
	local rim = card:FindFirstChildOfClass("UIStroke") :: UIStroke
	rim.Transparency = 0.42
	local fill = gradient(card, navy, navy:Lerp(mode.accent, 0.23))
	fill.Rotation = 30
	local normalFill = fill.Color
	local bar = accentBar(card, mode.accent)
	local cardTitle = label(card, mode.title, Type.Caption, if route then white else muted)
	cardTitle.ZIndex = 2
	cardTitle.Position = UDim2.fromOffset(6, 12)
	cardTitle.Size = UDim2.new(1, -12, 0, 24)
	local detail = label(card, mode.status, Type.Caption, muted)
	detail.ZIndex = 2
	detail.Position = UDim2.fromOffset(6, 36)

	local action = button(card, mode.action, cyan, blue, blueShade)
	action.ZIndex = 2
	action.Position = UDim2.new(0, 6, 1, -(actionHeight + 6))
	action.Size = UDim2.new(1, -12, 0, actionHeight)
	action.TextWrapped = true
	if route then
		local scale = Instance.new("UIScale")
		scale.Parent = card
		table.insert(feedbackResets, bindFeedback(card, action, rim, scale))
		action.Activated:Connect(function()
			if modeUnlocked(mode, readLegacyProgress(), readCampaignProgress()) then
				PanelRouter.open(route)
			end
		end)
	else
		action.Interactable = false
		action.Active = false
		action.Selectable = false
		action.AutoButtonColor = false
		action.TextColor3 = muted
		action.BackgroundColor3 = slate
		action:SetAttribute(AudioConfig.BUTTON_CUE_ATTRIBUTE, "none")
	end

	local pill: TextLabel? = nil
	if mode.requirement then
		local badge = label(card, mode.requirement, Type.Caption, gold)
		badge.FontFace = Webtoon.Faces.Caption
		badge.ZIndex = 2
		badge.Name = "LockRequirement"
		WebtoonPanel.dress(badge, { surface = darkSurface, radius = 6, borderColor = goldShade, borderThickness = 1 })
		badge.BackgroundColor3 = navy
		badge.Position = UDim2.fromOffset(4, 60)
		badge.Size = UDim2.new(1, -8, 0, 46)
		pill = badge
	end

	local previousLocked: boolean? = nil
	table.insert(lockUpdates, function(legacy, cleared)
		local locked = route ~= nil and not modeUnlocked(mode, legacy, cleared)
		if locked == previousLocked then
			return
		end
		previousLocked = locked
		if pill then
			pill.Visible = locked
		end
		fill.Color = if locked then lockedFill else normalFill
		rim.Color = if locked then slate else mode.accent
		bar.BackgroundTransparency = if locked then 0.56 else 0
		cardTitle.TextColor3 = if locked or not route then muted else white
		detail.Size = UDim2.new(1, -12, 0, if locked then 22 else 70)
		if route then
			action.Text = if locked then "LOCKED" else mode.action
			action.BackgroundColor3 = if locked then slate else blue
		end
	end)
end

local function updateLocks()
	local legacy = readLegacyProgress()
	local cleared = readCampaignProgress()
	for _, update in lockUpdates do
		update(legacy, cleared)
	end
end

local function resetCardFeedback()
	for _, reset in feedbackResets do
		reset()
	end
end

gui:GetPropertyChangedSignal("Enabled"):Connect(resetCardFeedback)
player:GetAttributeChangedSignal(WebtoonPanel.REDUCE_MOTION_ATTRIBUTE):Connect(resetCardFeedback)
-- Older clients may not expose the platform preference signal.
pcall(function()
	GuiService:GetPropertyChangedSignal("ReducedMotionEnabled"):Connect(resetCardFeedback)
end)
ClientSettings.onChanged("FlashingLights", resetCardFeedback)
ClientSettings.onChanged("AbilityEffects", resetCardFeedback)

local function updateProgress()
	local highest = player:GetAttribute("BattleHighestStage")
	local stage = if type(highest) == "number"
			and highest >= 0
			and highest < math.huge
		then math.floor(highest) + 1
		else 1
	stageLabel.Text = `STAGE {stage} - ACTIVE NOW`

	local total = TowerCampaignConfig.TOTAL_ACTS
	local cleared = readCampaignProgress()
	local count = if type(cleared) == "number"
			and cleared >= 0
			and cleared <= total
			and cleared % 1 == 0
		then cleared
		else 0
	local act = TowerCampaignConfig.Stages[math.min(count + 1, total)]
	local world = TowerCampaignConfig.Worlds[act.worldOrder]
	worldLabel.Text = `{world.shortName} | ACT {act.actNumber}`
	progressLabel.Text = `{count} / {total} ACTS`
end

local function layout()
	local safe = Viewport.safeSize()
	local padding = WebtoonPanel.safePadding({ avoidTopbar = true, margin = 10 })
	local portrait = Viewport.isPhone() and safe.X < safe.Y
	local narrow = safe.X < 560
	local columns = if portrait then 2 else 4
	local statusHeight = touch + 10
	local heroHeight = if narrow then 132 else 100
	local cardHeight = 162
	local gridHeight = (cardHeight + gap) * math.ceil(#modes / columns) - gap
	local heroY = 3 + statusHeight + gap
	local gridY = heroY + heroHeight + gap
	local canvasHeight = gridY + gridHeight + 4
	local top = padding.top + 22
	local height = math.min(canvasHeight + 44, safe.Y - top - padding.bottom)
	local horizontalPadding = if portrait and safe.X < 360 then 10 else padding.left + padding.right
	local width = math.min(984, safe.X - horizontalPadding)
	modal.Size = UDim2.fromOffset(width, height)
	modal.Position = UDim2.new(0.5, 0, 0, top + math.max(0, (safe.Y - top - padding.bottom - height) / 2))

	scroll.Position = UDim2.fromOffset(7, 28)
	scroll.Size = UDim2.new(1, -14, 1, -35)
	scroll.CanvasSize = UDim2.fromOffset(0, canvasHeight)
	status.Size = UDim2.new(1, -12, 0, statusHeight)
	hero.Position = UDim2.fromOffset(3, heroY)
	hero.Size = UDim2.new(1, -12, 0, heroHeight)

	local textX = 11
	local actionWidth = 108
	local textInset = textX + (if narrow then 8 else actionWidth + 16)
	heroTitle.Position = UDim2.fromOffset(textX, 12)
	heroTitle.Size = UDim2.new(1, -textInset, 0, 25)
	heroTitle.TextSize = if narrow then Type.Speaker else Type.Heading
	worldLabel.Position = UDim2.fromOffset(textX, 37)
	worldLabel.Size = UDim2.new(1, -textInset, 0, 24)
	progressLabel.Position = UDim2.fromOffset(textX, 61)
	progressLabel.Size = UDim2.new(1, -textInset, 0, 19)
	continueButton.Position = if narrow
		then UDim2.new(0, 5, 1, -(touch + 5))
		else UDim2.new(1, -(actionWidth + 6), 0.5, -touch / 2)
	continueButton.Size = if narrow then UDim2.new(1, -10, 0, touch) else UDim2.fromOffset(actionWidth, touch)

	cards.Position = UDim2.fromOffset(3, gridY)
	cards.Size = UDim2.new(1, -12, 0, gridHeight)
	grid.FillDirectionMaxCells = columns
	grid.CellSize = UDim2.new(1 / columns, -gap * (columns - 1) / columns, 0, cardHeight)
end

local function refresh()
	updateProgress()
	updateLocks()
	layout()
	scroll.CanvasPosition = Vector2.zero
end

layout()
updateProgress()
updateLocks()
Viewport.onChanged(layout)
player:GetAttributeChangedSignal("BattleHighestStage"):Connect(updateProgress)
player:GetAttributeChangedSignal(StorylineConfig.STAGE_ATTRIBUTE):Connect(updateLocks)
player:GetAttributeChangedSignal(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE):Connect(function()
	updateProgress()
	updateLocks()
end)

gui.Parent = playerGui
PanelRouter.register("PlayHub", { roots = { gui }, close = { backdrop, closeButton }, onOpen = refresh })
