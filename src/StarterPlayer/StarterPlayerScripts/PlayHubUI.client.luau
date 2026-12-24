--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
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

local hero = WebtoonPanel.frame(scroll, {
	name = "ContinueStory",
	surface = darkSurface,
	borderColor = goldShade,
	radius = 6,
})
gradient(hero, raisedNavy, panelNavy)

local function shape(parent: GuiObject, color: Color3, x: number, y: number, width: number, height: number): Frame
	local piece = Instance.new("Frame")
	piece.BorderSizePixel = 0
	piece.BackgroundColor3 = color
	piece.Position = UDim2.fromScale(x, y)
	piece.Size = UDim2.fromScale(width, height)
	piece.Parent = parent
	return piece
end

local function art(parent: GuiObject, accent: Color3): Frame
	local scene = WebtoonPanel.frame(parent, {
		name = "ScenicArt",
		surface = darkSurface,
		borderColor = ink,
		radius = 4,
		clipsDescendants = true,
	})
	gradient(scene, navy, accent:Lerp(navy, 0.65))
	return scene
end

local skyline = art(hero, gold)
skyline.Position = UDim2.fromOffset(5, 5)
local horizon = shape(skyline, gold, 0, 0.42, 1, 0.58)
gradient(horizon, goldShade, navy)
for index, height in { 0.45, 0.28, 0.64, 0.37, 0.24, 0.52, 0.73, 0.36 } do
	local tower = shape(skyline, navy, (index - 1) * 0.13, 1 - height, 0.105, height)
	shape(tower, goldShade, 0.25, 0.15, 0.16, 0.13)
	shape(tower, blue, 0.60, 0.35, 0.16, 0.13)
	if index == 7 then
		shape(skyline, navy, 0.82, 0.12, 0.02, 0.16)
	end
end
local portal = shape(skyline, blueShade, 0.40, 0.12, 0.24, 0.76)
WebtoonPanel.dress(portal, { surface = darkSurface, radius = 22, borderColor = cyan, borderThickness = 3 })
gradient(portal, cyan, blueShade)
local portalCore = shape(portal, white, 0.38, 0.13, 0.24, 0.74)
WebtoonPanel.dress(portalCore, { surface = darkSurface, radius = 8, borderColor = cyan, borderThickness = 1 })
gradient(portalCore, white, cyan)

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
}

local modes: { Mode } = {
	{
		title = "RIFT TOWER",
		status = "Weekly climb\nFloor rewards",
		action = "CLIMB TOWER",
		route = "Tower",
		accent = cyan,
	},
	{
		title = "RAIDS",
		status = "Daily attempts\nWeekly damage",
		action = "VIEW RAIDS",
		route = RaidRemotes.PANEL_NAME,
		accent = gold,
	},
	{
		title = "BOSS RUSH",
		status = "Daily ladder\nBoss streak",
		action = "START RUSH",
		route = BossRushRemotes.PANEL_NAME,
		accent = rgb(251, 103, 114),
	},
	{
		title = "ARENA / DUELS",
		status = "Ranked squads\nDaily matches",
		action = "ENTER ARENA",
		route = DuelRemotes.PANEL_NAME,
		accent = cyan,
	},
	{
		title = "SECRET REALM",
		status = "Two-day runs\nRelic rewards",
		action = "EXPLORE",
		route = RealmRemotes.PANEL_NAME,
		accent = rgb(173, 133, 247),
	},
	{
		title = "FACTION TRIALS",
		status = "Daily trials\nFaction squads",
		action = "VIEW TRIALS",
		route = SectTrialRemotes.PANEL_NAME,
		accent = green,
	},
	{
		title = "DAILY BOUNTIES",
		status = "Daily contracts\nClear for rewards",
		action = "VIEW BOUNTIES",
		route = "Bounties",
		accent = gold,
	},
	{ title = "MORE MODES", status = "Locked\nFuture updates", action = "COMING SOON", accent = slate },
}

local cards = Instance.new("Frame")
cards.Name = "ModeGrid"
cards.BackgroundTransparency = 1
cards.Parent = scroll
local grid = Instance.new("UIGridLayout")
grid.CellPadding = UDim2.fromOffset(gap, gap)
grid.SortOrder = Enum.SortOrder.LayoutOrder
grid.Parent = cards

local function drawMode(scene: Frame, index: number, accent: Color3)
	-- Hard-edged silhouettes read at both card widths.
	if index == 1 then
		for step = 0, 3 do
			shape(
				scene,
				accent:Lerp(navy, step * 0.16),
				0.22 + step * 0.07,
				0.74 - step * 0.20,
				0.56 - step * 0.14,
				0.22
			)
		end
	elseif index == 2 then
		local diamond = shape(scene, accent, 0.41, 0.18, 0.18, 0.62)
		diamond.Rotation = 45
		shape(diamond, navy, 0.26, 0.26, 0.48, 0.48)
		shape(scene, accent, 0.12, 0.57, 0.23, 0.08)
		shape(scene, accent, 0.65, 0.37, 0.23, 0.08)
	elseif index == 3 then
		for slash = 0, 2 do
			shape(scene, accent, 0.29 + slash * 0.16, 0.02, 0.07, 0.96).Rotation = 28
		end
	elseif index == 4 then
		for _, rotation in { -36, 36 } do
			local blade = shape(scene, accent, 0.48, 0.06, 0.06, 0.88)
			blade.Rotation = rotation
			shape(blade, accent, -1.2, 0.68, 3.4, 0.10)
		end
	elseif index == 5 then
		for ring = 0, 2 do
			local arch =
				shape(scene, navy, 0.19 + ring * 0.08, 0.12 + ring * 0.12, 0.62 - ring * 0.16, 0.76 - ring * 0.24)
			WebtoonPanel.dress(arch, { surface = darkSurface, radius = 16, borderColor = accent, borderThickness = 2 })
			arch.BackgroundTransparency = 1
		end
	elseif index == 6 then
		for flag = 0, 2 do
			local standard = shape(scene, accent, 0.26 + flag * 0.19, 0.16 + (flag % 2) * 0.12, 0.10, 0.50)
			shape(standard, accent, 0.08, 0.98, 0.13, 0.45)
		end
	elseif index == 7 then
		local page = shape(scene, accent, 0.34, 0.12, 0.32, 0.76)
		for line = 1, 3 do
			shape(page, navy, 0.20, line * 0.22, if line == 3 then 0.36 else 0.60, 0.08)
		end
	else
		local shackle = shape(scene, navy, 0.42, 0.15, 0.16, 0.52)
		WebtoonPanel.dress(shackle, { surface = darkSurface, radius = 8, borderColor = muted, borderThickness = 3 })
		local lock = shape(scene, slate, 0.36, 0.46, 0.28, 0.40)
		shape(lock, ink, 0.46, 0.25, 0.08, 0.50)
	end
end

for index, mode in modes do
	local route = mode.route
	local card = WebtoonPanel.frame(cards, {
		name = mode.title,
		surface = darkSurface,
		borderColor = ink,
		radius = 6,
		layoutOrder = index,
	})
	gradient(card, if route then raisedNavy else panelNavy, navy)
	local cardTitle = label(card, mode.title, Type.Caption, if route then white else muted)
	cardTitle.Position = UDim2.fromOffset(4, 0)
	cardTitle.Size = UDim2.new(1, -8, 0, 28)
	local scene = art(card, mode.accent)
	scene.Position = UDim2.fromOffset(6, 30)
	scene.Size = UDim2.new(1, -12, 1, -(touch + 82))
	drawMode(scene, index, mode.accent)
	local detail = label(card, mode.status, Type.Caption, muted)
	detail.Position = UDim2.new(0, 4, 1, -(touch + 48))
	detail.Size = UDim2.new(1, -8, 0, 40)
	local action = button(
		card,
		mode.action,
		if route then cyan else ink,
		if route then blue else slate,
		if route then blueShade else panelNavy
	)
	action.Position = UDim2.new(0, 6, 1, -(touch + 5))
	action.Size = UDim2.new(1, -12, 0, touch)
	if route then
		action.Activated:Connect(function()
			PanelRouter.open(route)
		end)
	else
		action.Interactable = false
		action.Active = false
		action.Selectable = false
		action.AutoButtonColor = false
		action.TextColor3 = muted
		action:SetAttribute(AudioConfig.BUTTON_CUE_ATTRIBUTE, "none")
	end
end

local function updateProgress()
	local highest = player:GetAttribute("BattleHighestStage")
	local stage = if type(highest) == "number"
			and highest >= 0
			and highest < math.huge
		then math.floor(highest) + 1
		else 1
	stageLabel.Text = `STAGE {stage} - ACTIVE NOW`

	local total = TowerCampaignConfig.TOTAL_ACTS
	local cleared = player:GetAttribute(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE)
	local count = if type(cleared) == "number" and cleared >= 0 then math.floor(math.min(cleared, total)) else 0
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
	local heroHeight = if narrow then 142 else 100
	local cardHeight = 174
	local gridHeight = (cardHeight + gap) * math.ceil(#modes / columns) - gap
	local heroY = 3 + statusHeight + gap
	local gridY = heroY + heroHeight + gap
	local canvasHeight = gridY + gridHeight + 4
	local top = padding.top + 22
	local height = math.min(canvasHeight + 44, safe.Y - top - padding.bottom)
	local width = math.min(984, safe.X - padding.left - padding.right)
	modal.Size = UDim2.fromOffset(width, height)
	modal.Position = UDim2.new(0.5, 0, 0, top + math.max(0, (safe.Y - top - padding.bottom - height) / 2))

	scroll.Position = UDim2.fromOffset(7, 28)
	scroll.Size = UDim2.new(1, -14, 1, -35)
	scroll.CanvasSize = UDim2.fromOffset(0, canvasHeight)
	status.Size = UDim2.new(1, -12, 0, statusHeight)
	hero.Position = UDim2.fromOffset(3, heroY)
	hero.Size = UDim2.new(1, -12, 0, heroHeight)

	local artWidth = if narrow then 72 else 148
	local textX = artWidth + 13
	local actionWidth = 108
	local textInset = textX + (if narrow then 7 else actionWidth + 16)
	skyline.Size = UDim2.fromOffset(artWidth, if narrow then 82 else heroHeight - 10)
	heroTitle.Position = UDim2.fromOffset(textX, 6)
	heroTitle.Size = UDim2.new(1, -textInset, 0, 27)
	heroTitle.TextSize = if narrow then Type.Speaker else Type.Heading
	worldLabel.Position = UDim2.fromOffset(textX, 33)
	worldLabel.Size = UDim2.new(1, -textInset, 0, 34)
	progressLabel.Position = UDim2.fromOffset(textX, 67)
	progressLabel.Size = UDim2.new(1, -textInset, 0, 20)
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
	layout()
	scroll.CanvasPosition = Vector2.zero
	if not WebtoonPanel.isReducedMotion() then
		WebtoonPanel.reveal(ribbon, { finalPosition = ribbonPosition, slideOffset = 6 })
	else
		ribbon.Position = ribbonPosition
	end
end

layout()
updateProgress()
Viewport.onChanged(layout)
player:GetAttributeChangedSignal("BattleHighestStage"):Connect(updateProgress)
player:GetAttributeChangedSignal(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE):Connect(updateProgress)

gui.Parent = playerGui
PanelRouter.register("PlayHub", { roots = { gui }, close = { backdrop, closeButton }, onOpen = refresh })
