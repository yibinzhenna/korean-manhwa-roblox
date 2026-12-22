--!strict

-- The Prestige Tree presents permanent upgrades. RebirthService validates ranks and refunds.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local DaoTreeConfig = require(ReplicatedStorage:WaitForChild("DaoTreeConfig"))
local RebirthRemotes = require(ReplicatedStorage.RebirthRemotes)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Snapshot = RebirthRemotes.Snapshot
type Node = DaoTreeConfig.Node

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = RebirthRemotes.getRemote(RebirthRemotes.ACTION)
local syncRemote = RebirthRemotes.getRemote(RebirthRemotes.SYNC)

local Webtoon = UITheme.Webtoon
local Faces = Webtoon.Faces
local Actions = RebirthRemotes.Actions
local rgb = Color3.fromRGB

local INK = Webtoon.Colors.TextLight
local MUTED = rgb(168, 188, 210)
local BORDER = rgb(77, 124, 157)
local ACCENT = rgb(73, 198, 242)
local PRIMARY = rgb(18, 90, 132)
local OWNED = rgb(19, 78, 105)
local DANGER = rgb(160, 56, 79)
local GOOD = rgb(137, 226, 243)
local ERROR_TEXT = rgb(255, 159, 175)
local SURFACE = rgb(20, 35, 59)
local ROW_COLOR = rgb(28, 53, 80)

local PANEL_NAME = "DaoTree"
local REBIRTH_PANEL = "Rebirth"
local SCROLL_SIZE = Vector2.new(620, 600)
local TREE_HEIGHT = 310
local NODE_HEIGHT = 64
local NODE_MAX_WIDTH = 164
local NOTICE_SECONDS = 3
local CONFIRM_SECONDS = 5

local snapshot: Snapshot? = nil
local selected: string = DaoTreeConfig.NODES[1].id
local noticeToken = 0
local noticeActive = false
local confirmingRespec = false
local confirmToken = 0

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
	l.FontFace = Faces.Dialogue
	l.TextColor3 = INK
	l.TextSize = UITheme.Sizes.BodyText
	l.TextTruncate = Enum.TextTruncate.AtEnd
	l.Text = text
	for key, value in props do
		(l :: any)[key] = value
	end
	l.Parent = parent
	return l
end

local function textButton(parent: Instance, name: string, size: Vector2, position: UDim2): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.AutoButtonColor = false
	Viewport.adapt(
		button,
		{ Size = UDim2.fromOffset(size.X, size.Y) },
		{ Size = UDim2.fromOffset(size.X, math.max(size.Y, Viewport.TOUCH_MIN)) }
	)
	button.Position = position
	button.Parent = parent
	WebtoonPanel.button(button, { surface = "system", textSize = 17, radius = 4, borderThickness = 1 })
	return button
end

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "DaoTreeUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 7

local shade = PanelRouter.backdrop(screenGui)
shade.Name = "DaoTreeShade"
PanelRouter.hide(shade)

local scroll = frame(shade, UDim2.fromOffset(SCROLL_SIZE.X, SCROLL_SIZE.Y), UDim2.fromScale(0.5, 0.5))
scroll.Name = "DaoTreeScroll"
scroll.AnchorPoint = Vector2.new(0.5, 0.5)
scroll.Active = true
local scrollScale = Instance.new("UIScale")
scrollScale.Parent = scroll

local function fitScale(): number
	if Viewport.isPhone() then
		return 1
	end
	local camera = Workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	return math.min(1, (viewport.Y - 32) / SCROLL_SIZE.Y, (viewport.X - 32) / SCROLL_SIZE.X)
end

local body = frame(scroll, UDim2.new(1, -20, 1, -20), UDim2.fromOffset(10, 10))
body.Active = true
WebtoonPanel.dress(body, { surface = "dark", borderColor = BORDER, borderThickness = 2 })

local title = label(body, "Prestige Tree", {
	Position = UDim2.fromOffset(16, 12),
	Size = UDim2.new(1, -116, 0, 34),
	TextSize = 28,
	FontFace = Faces.Heading,
})
local insightLabel = label(body, "", {
	Name = "Insight",
	Position = UDim2.fromOffset(40, 50),
	Size = UDim2.new(1, -80, 0, 38),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = MUTED,
	TextSize = 16,
	FontFace = Faces.Dialogue,
	TextWrapped = true,
})

local closeButton = Instance.new("TextButton")
closeButton.Name = "Close"
closeButton.AutoButtonColor = false
closeButton.Size = UDim2.fromOffset(28, 28)
closeButton.Position = UDim2.new(1, -42, 0, 18)
closeButton.Text = UITheme.Glyphs.Close
closeButton.Parent = body
WebtoonPanel.button(closeButton, { surface = "dark", radius = 3 })
InfoTip.attachBeside(closeButton, "DaoTree")

local rule = frame(body, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 94), BORDER)
rule.BackgroundTransparency = 0.3

-- Tree ------------------------------------------------------------------------------------------------

local tree = frame(body, UDim2.new(1, -24, 0, TREE_HEIGHT), UDim2.new(0.5, 0, 0, 104))
tree.Name = "Tree"
tree.AnchorPoint = Vector2.new(0.5, 0)

local function centre(node: Node, treeWidth: number, nodeWidth: number): Vector2
	return Vector2.new(
		nodeWidth / 2 + node.x * (treeWidth - nodeWidth),
		NODE_HEIGHT / 2 + node.y * (TREE_HEIGHT - NODE_HEIGHT)
	)
end

type Link = { node: Node, parent: Node, line: Frame }
local links: { Link } = {}

for _, node in DaoTreeConfig.NODES do
	local parent = if node.requires then DaoTreeConfig.get(node.requires) else nil
	if parent then
		local line = frame(tree, UDim2.new(), UDim2.new(), BORDER)
		line.Name = `Link_{node.id}`
		line.AnchorPoint = Vector2.new(0.5, 0.5)
		table.insert(links, { node = node, parent = parent, line = line })
	end
end

type NodeView = { node: Node, button: TextButton, border: UIStroke, rank: TextLabel, name: TextLabel }
local views: { [string]: NodeView } = {}

local detailTitle: TextLabel
local render: () -> ()

for _, node in DaoTreeConfig.NODES do
	local button = Instance.new("TextButton")
	button.Name = `Node_{node.id}`
	button.AutoButtonColor = false
	button.AnchorPoint = Vector2.new(0.5, 0.5)
	button.BackgroundColor3 = ROW_COLOR
	button.Text = ""
	button.ZIndex = 2
	button.Parent = tree
	corner(button, 6)
	local border = stroke(button, BORDER, 0.3, 1.5)
	local rank = label(button, "", {
		Name = "Rank",
		Position = UDim2.fromOffset(6, 42),
		Size = UDim2.new(1, -12, 0, 18),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextSize = 15,
		ZIndex = 3,
	})
	local name = label(button, node.name, {
		Name = "NodeName",
		Position = UDim2.fromOffset(6, 4),
		Size = UDim2.new(1, -12, 0, 36),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		TextSize = 15,
		ZIndex = 3,
	})
	views[node.id] = { node = node, button = button, border = border, rank = rank, name = name }
	button.Activated:Connect(function()
		selected = node.id
		render()
	end)
end

-- Detail ----------------------------------------------------------------------------------------------

local detail = frame(body, UDim2.new(1, -32, 0, 84), UDim2.fromOffset(16, 430), ROW_COLOR)
detail.Name = "Detail"
corner(detail, 6)
stroke(detail, BORDER, 0.45)
detailTitle = label(detail, "", {
	Name = "DetailTitle",
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -24, 0, 22),
	TextSize = 18,
	FontFace = Faces.Heading,
})
local detailNow = label(detail, "", {
	Name = "DetailNow",
	Position = UDim2.fromOffset(12, 32),
	Size = UDim2.new(1, -24, 0, 20),
	TextSize = 16,
	FontFace = Faces.Dialogue,
	TextWrapped = true,
})
local detailNext = label(detail, "", {
	Name = "DetailNext",
	Position = UDim2.fromOffset(12, 56),
	Size = UDim2.new(1, -24, 0, 20),
	TextColor3 = MUTED,
	TextSize = 15,
	TextWrapped = true,
})

local buyButton = textButton(body, "Comprehend", Vector2.new(224, 40), UDim2.fromOffset(16, 524))
local respecButton = textButton(body, "Respec", Vector2.new(180, 40), UDim2.new(1, -196, 0, 524))
local backButton = textButton(body, "BackToRebirth", Vector2.new(140, 40), UDim2.fromOffset(248, 524))
backButton.Text = "Prestige"

local function measure(room: Vector2): Vector2
	local width = math.min(SCROLL_SIZE.X, math.floor(room.X))
	local treeWidth = width - 44
	local nodeWidth = math.min(NODE_MAX_WIDTH, 2 * math.floor((treeWidth - 16) / 6))
	local phone = Viewport.isPhone()
	local treeY = if phone then 62 else 104
	title.Visible = not phone
	insightLabel.Position = UDim2.fromOffset(40, if phone then 8 else 50)
	rule.Position = UDim2.fromOffset(16, treeY - 10)
	tree.Position = UDim2.new(0.5, 0, 0, treeY)
	for _, view in views do
		local point = centre(view.node, treeWidth, nodeWidth)
		view.button.Position = UDim2.fromOffset(point.X, point.Y)
		view.button.Size = UDim2.fromOffset(nodeWidth, NODE_HEIGHT)
	end
	for _, link in links do
		local from = centre(link.parent, treeWidth, nodeWidth)
		local to = centre(link.node, treeWidth, nodeWidth)
		local delta = to - from
		local middle = (from + to) / 2
		link.line.Position = UDim2.fromOffset(middle.X, middle.Y)
		link.line.Size = UDim2.fromOffset(delta.Magnitude, 2)
		link.line.Rotation = math.deg(math.atan2(delta.Y, delta.X))
	end
	local narrow = width < 500
	local detailY = treeY + TREE_HEIGHT + 12
	local detailHeight = if narrow then 120 else 84
	detail.Position = UDim2.fromOffset(16, detailY)
	detail.Size = UDim2.new(1, -32, 0, detailHeight)
	detailNow.Size = UDim2.new(1, -24, 0, if narrow then 38 else 20)
	detailNext.Position = UDim2.fromOffset(12, if narrow then 72 else 56)
	detailNext.Size = UDim2.new(1, -24, 0, if narrow then 38 else 20)
	local actionY = detailY + detailHeight + 12
	local actionHeight = if phone then Viewport.TOUCH_MIN else 40
	local available = width - 52
	local sideWidth = math.floor((available - 8) / 2)
	if narrow then
		buyButton.Position = UDim2.fromOffset(16, actionY)
		buyButton.Size = UDim2.fromOffset(available, actionHeight)
		respecButton.Position = UDim2.fromOffset(16, actionY + actionHeight + 8)
		respecButton.Size = UDim2.fromOffset(sideWidth, actionHeight)
		backButton.Position = UDim2.fromOffset(24 + sideWidth, actionY + actionHeight + 8)
		backButton.Size = UDim2.fromOffset(sideWidth, actionHeight)
	else
		local buyWidth = math.floor((available - 16) * 0.4)
		local otherWidth = math.floor((available - 16 - buyWidth) / 2)
		buyButton.Position = UDim2.fromOffset(16, actionY)
		buyButton.Size = UDim2.fromOffset(buyWidth, actionHeight)
		respecButton.Position = UDim2.fromOffset(24 + buyWidth, actionY)
		respecButton.Size = UDim2.fromOffset(otherWidth, actionHeight)
		backButton.Position = UDim2.fromOffset(32 + buyWidth + otherWidth, actionY)
		backButton.Size = UDim2.fromOffset(otherWidth, actionHeight)
	end
	local size = Vector2.new(
		width,
		math.max(SCROLL_SIZE.Y, actionY + actionHeight + (if narrow then actionHeight + 8 else 0) + 28)
	)
	scroll.Size = UDim2.fromOffset(size.X, size.Y)
	return size
end

-- Rendering -------------------------------------------------------------------------------------------

local function ranksNow(): DaoTreeConfig.Ranks
	local s = snapshot
	return if s then s.ranks else {}
end

local function showNotice(notice: RebirthRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	noticeActive = true
	insightLabel.Text = notice.text
	insightLabel.TextColor3 = if notice.ok then GOOD else ERROR_TEXT
	task.delay(NOTICE_SECONDS, function()
		if noticeToken == token then
			noticeActive = false
			render()
		end
	end)
end

render = function()
	local s = snapshot
	local ranks = ranksNow()
	local seals = if s then s.daoSeals else 0
	local insight = if s then s.insight else 0

	if not noticeActive then
		insightLabel.TextColor3 = MUTED
		insightLabel.Text = if s
			then `Insight {insight}  ·  {seals} Prestige Seal{if seals == 1 then "" else "s"} earned`
			else "Loading upgrades…"
	end

	for id, view in views do
		local node = view.node
		local rank = DaoTreeConfig.rank(ranks, id)
		local top = DaoTreeConfig.maxRank(node)
		local parentOwned = not node.requires or DaoTreeConfig.rank(ranks, node.requires) >= 1
		view.rank.Text = `{rank}/{top}`
		view.button.BackgroundColor3 = if rank > 0 then OWNED elseif parentOwned then ROW_COLOR else SURFACE
		view.rank.TextColor3 = if rank >= top then GOOD elseif parentOwned then INK else MUTED
		view.name.TextColor3 = if parentOwned then INK else MUTED
		view.border.Color = if id == selected then ACCENT else BORDER
		view.border.Thickness = if id == selected then 2.5 else 1.5
		view.border.Transparency = if id == selected then 0 else 0.3
	end
	for _, link in links do
		local owned = DaoTreeConfig.rank(ranks, link.node.id) >= 1
		link.line.BackgroundColor3 = if owned then ACCENT else BORDER
	end

	local node = DaoTreeConfig.get(selected) or DaoTreeConfig.NODES[1]
	local rank = DaoTreeConfig.rank(ranks, node.id)
	local top = DaoTreeConfig.maxRank(node)
	detailTitle.Text = `{node.name}  ·  rank {rank} of {top}`
	detailNow.Text = if rank > 0 then `Now: {DaoTreeConfig.describe(node, rank)}` else "No ranks unlocked."
	detailNext.Text = if rank < top
		then `Next: {DaoTreeConfig.describe(node, rank + 1)}  ·  costs {node.costs[rank + 1]} Insight`
		else "Maximum rank reached."

	local cost, reason = DaoTreeConfig.canBuy(ranks, seals, node.id)
	if s and cost then
		buyButton.BackgroundColor3 = PRIMARY
		buyButton.TextColor3 = INK
		buyButton.Text = `Upgrade ({cost} Insight)`
	else
		buyButton.BackgroundColor3 = SURFACE
		buyButton.TextColor3 = MUTED
		buyButton.Text = if rank >= top
			then "Maximum rank"
			elseif reason and string.find(reason, "first", 1, true) then "Path not open"
			else "Not enough Insight"
	end

	local canRespec = s ~= nil and s.canRespec
	if not canRespec then
		confirmingRespec = false
		respecButton.BackgroundColor3 = SURFACE
		respecButton.TextColor3 = MUTED
		respecButton.Text = if next(ranks) == nil then "Refund ranks" else "Refund used"
	elseif confirmingRespec then
		respecButton.BackgroundColor3 = DANGER
		respecButton.TextColor3 = INK
		respecButton.Text = "Confirm: refund all"
	else
		respecButton.BackgroundColor3 = PRIMARY
		respecButton.TextColor3 = INK
		respecButton.Text = "Refund ranks"
	end
end

buyButton.Activated:Connect(function()
	local s = snapshot
	if s and DaoTreeConfig.canBuy(s.ranks, s.daoSeals, selected) then
		actionRemote:FireServer(Actions.BuyNode, selected)
	end
end)

respecButton.Activated:Connect(function()
	local s = snapshot
	if not (s and s.canRespec) then
		return
	end
	if not confirmingRespec then
		confirmingRespec = true
		confirmToken += 1
		local token = confirmToken
		render()
		task.delay(CONFIRM_SECONDS, function()
			if confirmToken == token and confirmingRespec then
				confirmingRespec = false
				render()
			end
		end)
		return
	end
	confirmingRespec = false
	confirmToken += 1
	actionRemote:FireServer(Actions.Respec)
	render()
end)

backButton.Activated:Connect(function()
	PanelRouter.open(REBIRTH_PANEL)
end)

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: RebirthRemotes.Notice?)
	snapshot = newSnapshot
	if notice and PanelRouter.isOpen(PANEL_NAME) then
		showNotice(notice)
	end
	render()
end)

local function onViewportChanged()
	scrollScale.Scale = fitScale()
end
Viewport.onChanged(onViewportChanged)
onViewportChanged()

screenGui.Parent = playerGui
PhoneSheet.attach({
	panel = scroll,
	designSize = SCROLL_SIZE,
	scale = scrollScale,
	title = "Prestige Tree",
	style = "webtoon",
	measure = measure,
	visibleFrom = shade,
	hide = closeButton,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})
render()
PanelRouter.register(PANEL_NAME, {
	roots = { shade },
	close = { closeButton, shade },
	onOpen = function()
		confirmingRespec = false
		scrollScale.Scale = fitScale()
		actionRemote:FireServer(Actions.Sync)
		render()
	end,
})
