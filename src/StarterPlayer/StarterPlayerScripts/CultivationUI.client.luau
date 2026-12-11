--!strict

-- 經脈 Meridian chart and 武學秘笈 martial arts manuals: a dock plaque (脈) that opens a dark lacquer board with
-- two pages. Meridians: the twelve nodes laid out as a chart, tap one to open it. Manuals: one row per
-- hero's signature technique, tap to raise its tier. Display only: the client sends an action name and an
-- id and renders whatever the Cultivation service syncs back; costs, prerequisites, ownership and the Coins
-- are all decided by the server. Opens when LocalPlayer.ActivePanel == "Meridians".

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local CultivationRemotes = require(ReplicatedStorage.Shared.CultivationRemotes)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local ManualConfig = require(ReplicatedStorage.Shared.ManualConfig)
local MeridianConfig = require(ReplicatedStorage.Shared.MeridianConfig)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Snapshot = CultivationRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = CultivationRemotes.getRemote(CultivationRemotes.ACTION)
local syncRemote = CultivationRemotes.getRemote(CultivationRemotes.SYNC)

local Colors = UITheme.Colors
local Faces = UITheme.Faces
local TextSize = UITheme.TextSize
local Actions = CultivationRemotes.Actions

local PANEL_NAME = "Meridians"
local PANEL_TITLE = "Meridians and Manuals"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 4
-- PLACEHOLDERS (art is paused): text glyphs drawn in code stand in for the dock icon, the board's header
-- art, the meridian node icons (each node shows its own hanzi on a plain lacquer tile, joined by plain
-- lines) and the manual icon. No images, no asset ids.
local PLACEHOLDER_CULTIVATION_DOCK_ICON = "脈"
local PLACEHOLDER_CULTIVATION_BANNER = "經脈 · 武學秘笈"
local PLACEHOLDER_MERIDIAN_NODE_ICON_SIZE = TextSize.Heading
local PLACEHOLDER_MANUAL_ICON = "笈"
local BOARD_SIZE = Vector2.new(460, 560)
local TAB_HEIGHT = Viewport.TOUCH_MIN
local PAGE_TOP = 104 + TAB_HEIGHT + 10
local PAGE_HEIGHT = BOARD_SIZE.Y - PAGE_TOP - 14
local NODE_SIZE = Vector2.new(132, 50)
local NODE_GAP = 6
local MANUAL_ROW_HEIGHT = 56

local CREAM = UITheme.textOn("dark")
local GOLD = UITheme.textOn("dark", "accent")
local DIM = UITheme.textOn("dark", "soft")

local STAT_NAMES: { [string]: string } = { atk = "ATK", hp = "HP", def = "DEF", spd = "SPD" }

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0
local page = "meridians"

local function reducedMotion(): boolean
	if player:GetAttribute(CombatVFXConfig.REDUCE_MOTION_ATTRIBUTE) == true then
		return true
	end
	local ok, enabled = pcall(function(): boolean
		return GuiService.ReducedMotionEnabled
	end)
	return ok and enabled == true
end

local function corner(parent: GuiObject, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function stroke(parent: GuiObject, color: Color3, transparency: number, thickness: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Transparency = transparency
	s.Thickness = thickness or 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function frame(parent: Instance, size: UDim2, position: UDim2, color: Color3?): Frame
	local f = Instance.new("Frame")
	f.Size = size
	f.Position = position
	f.BorderSizePixel = 0
	if color then
		f.BackgroundColor3 = color
	else
		f.BackgroundTransparency = 1
	end
	f.Parent = parent
	return f
end

local function label(parent: Instance, text: string, props: { [string]: any }): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.FontFace = Faces.Serif
	l.TextColor3 = CREAM
	l.TextSize = TextSize.Body
	l.TextTruncate = Enum.TextTruncate.AtEnd
	l.Text = text
	for key, value in props do
		(l :: any)[key] = value
	end
	l.Parent = parent
	return l
end

local function textButton(parent: Instance, name: string, size: UDim2, position: UDim2): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.AutoButtonColor = false
	b.Size = size
	b.Position = position
	b.BackgroundColor3 = Colors.LacquerLight
	b.BorderSizePixel = 0
	b.FontFace = Faces.Button
	b.TextSize = TextSize.Caption
	b.TextColor3 = CREAM
	b.Text = ""
	b.Parent = parent
	return b
end

local function formatNumber(value: number): string
	local text = string.format("%d", value)
	local grouped = string.gsub(string.reverse(text), "(%d%d%d)", "%1,")
	return (string.gsub(string.reverse(grouped), "^,", ""))
end

local function formatPct(pct: number): string
	-- Bonuses are fractions of a percent: "+0.25%", "+1.5%".
	return (string.gsub(string.format("+%.2f", pct * 100), "%.?0+$", "")) .. "%"
end

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "CultivationUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local toggle = MurimFrame.dockButton(screenGui, playerGui, "Meridians", PLACEHOLDER_CULTIVATION_DOCK_ICON, "Meridians")

local shade = Instance.new("TextButton")
shade.Name = "CultivationShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Colors.Lacquer
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board = frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), Colors.Lacquer)
board.Name = "CultivationBoard"
board.AnchorPoint = Vector2.new(0.5, 0.5)
board.Active = true
corner(board, UITheme.Sizes.CornerRadius)
stroke(board, Colors.GoldMuted, 0.15, 2)
local boardScale = Instance.new("UIScale")
boardScale.Parent = board

local function fitScale(): number
	if Viewport.isPhone() then
		-- The phone sheet shows the board at its design size and scrolls instead of shrinking it.
		return 1
	end
	local viewport = Viewport.size()
	return math.min(1, (viewport.Y - 32) / BOARD_SIZE.Y, (viewport.X - 32) / BOARD_SIZE.X)
end

local titleSeal = label(board, PLACEHOLDER_CULTIVATION_BANNER, {
	Name = "TitleSeal",
	Position = UDim2.fromOffset(0, 14),
	Size = UDim2.new(1, 0, 0, 34),
	TextXAlignment = Enum.TextXAlignment.Center,
})
UITheme.applyHanzi(titleSeal, TextSize.Hanzi)
local title = label(board, PANEL_TITLE, {
	Name = "Title",
	Position = UDim2.fromOffset(48, 50),
	Size = UDim2.new(1, -96, 0, 24),
	TextXAlignment = Enum.TextXAlignment.Center,
})
MurimFrame.title(title, TextSize.Heading)
local subtitle = label(board, "", {
	Name = "Subtitle",
	Position = UDim2.fromOffset(20, 78),
	Size = UDim2.new(1, -40, 0, 20),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
})

local closeButton = Instance.new("TextButton")
closeButton.AutoButtonColor = false
closeButton.Size = UDim2.fromOffset(28, 28)
closeButton.Position = UDim2.new(1, -42, 0, 14)
closeButton.BackgroundColor3 = Colors.Cinnabar
closeButton.FontFace = Faces.Title
closeButton.TextSize = TextSize.Caption
closeButton.TextColor3 = Colors.Parchment
closeButton.Text = UITheme.Glyphs.Close
closeButton.Parent = board
MurimFrame.closeSeal(closeButton)
InfoTip.attachBeside(closeButton, "Meridians")

-- Page tabs ---------------------------------------------------------------------------------------------

local tabs: { [string]: TextButton } = {}
local pages: { [string]: GuiObject } = {}

local function tab(id: string, text: string, index: number): TextButton
	local left = if index == 1 then UDim2.new(0, 16, 0, 104) else UDim2.new(0.5, 4, 0, 104)
	local b = textButton(board, `Tab_{id}`, UDim2.new(0.5, -20, 0, TAB_HEIGHT), left)
	b.TextSize = TextSize.Button
	b.Text = text
	corner(b, UITheme.Sizes.CornerRadiusSmall)
	stroke(b, Colors.GoldMuted, 0.5)
	tabs[id] = b
	return b
end

tab("meridians", "Meridians", 1)
tab("manuals", "Manuals", 2)

-- Meridian chart ------------------------------------------------------------------------------------------

local chart = frame(board, UDim2.new(1, -32, 0, PAGE_HEIGHT), UDim2.fromOffset(16, PAGE_TOP))
chart.Name = "MeridianChart"
pages.meridians = chart

local CHART_WIDTH = BOARD_SIZE.X - 32
local function nodeCentre(node: MeridianConfig.Node): Vector2
	local x = (node.column - 0.5) * (CHART_WIDTH / 3)
	local y = (node.row - 0.5) * (NODE_SIZE.Y + NODE_GAP)
	return Vector2.new(x, y)
end

-- PLACEHOLDER channel line: a plain rotated bar from a node to each of its prerequisites.
for _, node in MeridianConfig.Nodes do
	for _, prerequisiteId in node.prerequisites do
		local from = MeridianConfig.get(prerequisiteId)
		if from then
			local a, b = nodeCentre(from), nodeCentre(node)
			local line = frame(
				chart,
				UDim2.fromOffset((b - a).Magnitude, 2),
				UDim2.fromOffset((a.X + b.X) / 2, (a.Y + b.Y) / 2),
				Colors.GoldMuted
			)
			line.Name = `Line_{from.id}_{node.id}`
			line.AnchorPoint = Vector2.new(0.5, 0.5)
			line.BackgroundTransparency = 0.5
			line.Rotation = math.deg(math.atan2(b.Y - a.Y, b.X - a.X))
		end
	end
end

type NodeView = { button: TextButton, edge: UIStroke, icon: TextLabel, detail: TextLabel }
local nodeViews: { [string]: NodeView } = {}

for _, node in MeridianConfig.Nodes do
	local centre = nodeCentre(node)
	local button = textButton(
		chart,
		`Node_{node.id}`,
		UDim2.fromOffset(NODE_SIZE.X, NODE_SIZE.Y),
		UDim2.fromOffset(centre.X, centre.Y)
	)
	button.AnchorPoint = Vector2.new(0.5, 0.5)
	button.ZIndex = 2
	corner(button, UITheme.Sizes.CornerRadiusSmall)
	local edge = stroke(button, Colors.GoldMuted, 0.6)
	-- PLACEHOLDER_MERIDIAN_NODE_ICON: the node's own hanzi as text.
	local icon = label(button, node.hanzi, {
		Name = "PLACEHOLDER_MERIDIAN_NODE_ICON",
		Position = UDim2.fromOffset(4, 0),
		Size = UDim2.new(0, 46, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 3,
	})
	UITheme.applyHanzi(icon, PLACEHOLDER_MERIDIAN_NODE_ICON_SIZE)
	label(button, `{node.name}`, {
		Name = "NodeName",
		Position = UDim2.fromOffset(52, 4),
		Size = UDim2.new(1, -56, 0, 20),
		TextSize = TextSize.Caption,
		ZIndex = 3,
	})
	local detail = label(button, "", {
		Name = "Detail",
		Position = UDim2.fromOffset(52, 25),
		Size = UDim2.new(1, -56, 0, 20),
		TextSize = TextSize.Caption,
		TextColor3 = DIM,
		ZIndex = 3,
	})
	nodeViews[node.id] = { button = button, edge = edge, icon = icon, detail = detail }
	button.Activated:Connect(function()
		actionRemote:FireServer(Actions.OpenNode, node.id)
	end)
end

-- Manuals list ----------------------------------------------------------------------------------------------

local manualList = Instance.new("ScrollingFrame")
manualList.Name = "ManualList"
manualList.Size = UDim2.new(1, -32, 0, PAGE_HEIGHT)
manualList.Position = UDim2.fromOffset(16, PAGE_TOP)
manualList.BackgroundTransparency = 1
manualList.BorderSizePixel = 0
manualList.ScrollBarThickness = 6
manualList.ScrollBarImageColor3 = Colors.GoldMuted
manualList.AutomaticCanvasSize = Enum.AutomaticSize.Y
manualList.CanvasSize = UDim2.new()
manualList.Visible = false
manualList.Parent = board
pages.manuals = manualList
local manualLayout = Instance.new("UIListLayout")
manualLayout.Padding = UDim.new(0, 6)
manualLayout.SortOrder = Enum.SortOrder.LayoutOrder
manualLayout.Parent = manualList

type ManualView = { row: Frame, tier: TextLabel, raise: TextButton }
local manualViews: { [string]: ManualView } = {}

for index, manual in ManualConfig.Manuals do
	local row = frame(manualList, UDim2.new(1, -10, 0, MANUAL_ROW_HEIGHT), UDim2.new(), Colors.LacquerLight)
	row.Name = `Manual_{manual.id}`
	row.LayoutOrder = index
	corner(row, UITheme.Sizes.CornerRadiusSmall)
	stroke(row, Colors.GoldMuted, 0.6)
	local icon = label(row, PLACEHOLDER_MANUAL_ICON, {
		Name = "PLACEHOLDER_MANUAL_ICON",
		Position = UDim2.fromOffset(4, 0),
		Size = UDim2.new(0, 40, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	UITheme.applyHanzi(icon, TextSize.Heading)
	label(row, `{manual.name} ({manual.heroName})`, {
		Name = "ManualName",
		Position = UDim2.fromOffset(48, 6),
		Size = UDim2.new(1, -196, 0, 22),
		TextSize = TextSize.Small,
	})
	local tier = label(row, "", {
		Name = "Tier",
		Position = UDim2.fromOffset(48, 29),
		Size = UDim2.new(1, -196, 0, 20),
		TextSize = TextSize.Caption,
		TextColor3 = DIM,
	})
	local raise = textButton(
		row,
		"Raise",
		UDim2.fromOffset(136, Viewport.TOUCH_MIN),
		UDim2.new(1, -142, 0.5, -Viewport.TOUCH_MIN / 2)
	)
	corner(raise, UITheme.Sizes.CornerRadiusSmall)
	MurimFrame.button(raise, { textStroke = true })
	manualViews[manual.id] = { row = row, tier = tier, raise = raise }
	raise.Activated:Connect(function()
		actionRemote:FireServer(Actions.RaiseManual, manual.id)
	end)
end

-- Rendering --------------------------------------------------------------------------------------------

local function renderNodes(opened: { [string]: boolean })
	for _, node in MeridianConfig.Nodes do
		local view = nodeViews[node.id]
		local bonus = `{formatPct(node.pct)} {STAT_NAMES[node.stat]}`
		local reachable = true
		for _, prerequisiteId in node.prerequisites do
			reachable = reachable and opened[prerequisiteId] == true
		end
		if opened[node.id] then
			view.button.BackgroundColor3 = Colors.JadeDark
			view.edge.Color = Colors.JadePale
			view.detail.Text = `{bonus} · Open`
			view.detail.TextColor3 = CREAM
		elseif reachable then
			view.button.BackgroundColor3 = Colors.LacquerHover
			view.edge.Color = Colors.Gold
			view.detail.Text = `{bonus} · {formatNumber(node.cost)}`
			view.detail.TextColor3 = GOLD
		else
			view.button.BackgroundColor3 = Colors.LacquerLight
			view.edge.Color = Colors.GoldMuted
			view.detail.Text = `{bonus} · Sealed`
			view.detail.TextColor3 = DIM
		end
	end
end

local function renderManuals(tiers: { [string]: number }, owned: { [string]: boolean })
	for _, manual in ManualConfig.Manuals do
		local view = manualViews[manual.id]
		local tier = tiers[manual.id] or 0
		local current = ManualConfig.Tiers[tier]
		local nextTier = ManualConfig.Tiers[tier + 1]
		local stat = STAT_NAMES[manual.stat]
		view.tier.Text = if current
			then `{current.name} · {formatPct(ManualConfig.tierBonus(tier))} {stat}`
			else `Unread · {stat}`
		local ready = false
		if not owned[manual.heroId] then
			view.raise.Text = "Not recruited"
		elseif not nextTier then
			view.raise.Text = "Heavenly"
		else
			ready = true
			view.raise.Text = `{nextTier.name} · {formatNumber(nextTier.cost)}`
		end
		view.raise.BackgroundColor3 = if ready then Colors.Cinnabar else Colors.LacquerHover
		view.raise.TextColor3 = if ready then CREAM else DIM
	end
end

local function render()
	for id, button in tabs do
		button.BackgroundColor3 = if id == page then Colors.Cinnabar else Colors.LacquerLight
		button.TextColor3 = if id == page then CREAM else DIM
		pages[id].Visible = id == page
	end
	local s = snapshot
	renderNodes(if s then s.opened else {})
	renderManuals(if s then s.manuals else {}, if s then s.ownedHeroes else {})
end

for id, button in tabs do
	button.Activated:Connect(function()
		page = id
		render()
	end)
end

local function showSubtitle()
	subtitle.Text = `Small, permanent bonuses. Everything here costs {MeridianConfig.CURRENCY_NAME}.`
	subtitle.TextColor3 = DIM
end

local function showNotice(notice: CultivationRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	subtitle.Text = notice.text
	subtitle.TextColor3 = if notice.ok then Colors.JadePale else GOLD
	task.delay(NOTICE_SECONDS, function()
		if noticeToken == token then
			showSubtitle()
		end
	end)
end

local function setOpen(open: boolean)
	if open == isOpen then
		return
	end
	isOpen = open
	local still = reducedMotion()
	if open then
		if still then
			shade.BackgroundTransparency = 0.45
			boardScale.Scale = fitScale()
		else
			boardScale.Scale = fitScale() * 0.96
			TweenService:Create(shade, FADE, { BackgroundTransparency = 0.45 }):Play()
			TweenService:Create(boardScale, FADE, { Scale = fitScale() }):Play()
		end
		actionRemote:FireServer(Actions.Sync)
		render()
	elseif still then
		shade.BackgroundTransparency = 1
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
	end
end

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: CultivationRemotes.Notice?)
	snapshot = newSnapshot
	render()
	if notice then
		showNotice(notice)
	end
end)

local function onViewportChanged()
	if isOpen then
		boardScale.Scale = fitScale()
	end
end
Viewport.onChanged(onViewportChanged)

local function watchViewport()
	onViewportChanged()
	local camera = Workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(onViewportChanged)
	end
end
watchViewport()
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchViewport)

screenGui.Parent = playerGui
PhoneSheet.attach({
	panel = board,
	designSize = BOARD_SIZE,
	scale = boardScale,
	title = PANEL_TITLE,
	visibleFrom = shade,
	hide = closeButton,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})
showSubtitle()
render()
PanelRouter.register(PANEL_NAME, {
	roots = { shade },
	button = toggle,
	close = { closeButton, shade },
	closeDelay = FADE.Time,
	onOpen = function()
		setOpen(true)
	end,
	onClose = function()
		setOpen(false)
	end,
})
actionRemote:FireServer(Actions.Sync)
