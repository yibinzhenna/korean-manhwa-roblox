--!strict

-- 英雄榜 Rankings: a dark lacquer board with one tab per global board (story stage, weekly Tower floor,
-- Rebirths), the top rows and the player's own score. Display only: the client asks for a board by name and
-- renders whatever the Leaderboards service syncs back; it never sends a score.
-- Opens when LocalPlayer.ActivePanel == "Rankings" (from the Rankings button on the Tower board).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local LeaderboardConfig = require(ReplicatedStorage.Shared.LeaderboardConfig)
local LeaderboardRemotes = require(ReplicatedStorage.Shared.LeaderboardRemotes)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Snapshot = LeaderboardRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local requestRemote = LeaderboardRemotes.getRemote(LeaderboardRemotes.REQUEST)
local syncRemote = LeaderboardRemotes.getRemote(LeaderboardRemotes.SYNC)

local Colors = UITheme.Colors
local Faces = UITheme.Faces
local TextSize = UITheme.TextSize

local PANEL_NAME = LeaderboardRemotes.PANEL_NAME
local PANEL_TITLE = "Rankings"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
-- Seconds between two requests for the board on screen while the panel is open.
local RESYNC_SECONDS = 30
-- PLACEHOLDER (art is paused): a text glyph drawn in code stands in for the board's header art.
local PLACEHOLDER_BANNER = "英雄榜"
local BOARD_SIZE = Vector2.new(460, 540)
local TAB_TOP = 86
local TAB_HEIGHT = Viewport.TOUCH_MIN
local CAPTION_TOP = TAB_TOP + TAB_HEIGHT + 6
local LIST_TOP = CAPTION_TOP + 26
local FOOTER_HEIGHT = 44
local ROW_HEIGHT = 32

local CREAM = UITheme.textOn("dark")
local GOLD = UITheme.textOn("dark", "accent")
local DIM = UITheme.textOn("dark", "soft")

local snapshots: { [string]: Snapshot } = {}
local selected = LeaderboardConfig.Boards[1]
local isOpen = false
local lastRequest = 0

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

local function stroke(parent: GuiObject, color: Color3, transparency: number, thickness: number?)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Transparency = transparency
	s.Thickness = thickness or 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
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

-- "2d 03h", "4h 12m", "3m 05s"
local function formatDuration(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	if s >= 86400 then
		return string.format("%dd %02dh", s // 86400, (s % 86400) // 3600)
	elseif s >= 3600 then
		return string.format("%dh %02dm", s // 3600, (s % 3600) // 60)
	end
	return string.format("%dm %02ds", s // 60, s % 60)
end

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "RankingsUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = Instance.new("TextButton")
shade.Name = "RankingsShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Colors.Lacquer
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board = frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), Colors.Lacquer)
board.Name = "RankingsBoard"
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

local titleSeal = label(board, PLACEHOLDER_BANNER, {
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
InfoTip.attachBeside(closeButton, "Rankings")

-- Tabs --------------------------------------------------------------------------------------------------

local tabs: { [string]: TextButton } = {}
local boardCount = #LeaderboardConfig.Boards
local TAB_GAP = 8
for index, entry in LeaderboardConfig.Boards do
	local tab = Instance.new("TextButton")
	tab.Name = `Tab_{entry.id}`
	tab.AutoButtonColor = false
	tab.Size = UDim2.new(1 / boardCount, -(32 + TAB_GAP * (boardCount - 1)) / boardCount, 0, TAB_HEIGHT)
	tab.Position = UDim2.new(
		(index - 1) / boardCount,
		16 + (index - 1) * (TAB_GAP - (32 + TAB_GAP * (boardCount - 1)) / boardCount),
		0,
		TAB_TOP
	)
	tab.BackgroundColor3 = Colors.LacquerLight
	tab.FontFace = Faces.Button
	tab.TextSize = TextSize.Small
	tab.TextColor3 = DIM
	tab.Text = entry.title
	tab.Parent = board
	corner(tab, UITheme.Sizes.CornerRadiusSmall)
	stroke(tab, Colors.GoldMuted, 0.6)
	tabs[entry.id] = tab
end

local caption = label(board, "", {
	Name = "Caption",
	Position = UDim2.fromOffset(20, CAPTION_TOP),
	Size = UDim2.new(1, -40, 0, 20),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
})

-- Rows --------------------------------------------------------------------------------------------------

local list = Instance.new("ScrollingFrame")
list.Name = "Rows"
list.Position = UDim2.fromOffset(16, LIST_TOP)
list.Size = UDim2.new(1, -32, 1, -(LIST_TOP + FOOTER_HEIGHT + 22))
list.BackgroundColor3 = Colors.LacquerLight
list.BackgroundTransparency = 0.4
list.BorderSizePixel = 0
list.ScrollBarThickness = 6
list.ScrollBarImageColor3 = Colors.GoldMuted
list.ScrollingDirection = Enum.ScrollingDirection.Y
list.CanvasSize = UDim2.fromOffset(0, 0)
list.Parent = board
corner(list, UITheme.Sizes.CornerRadiusSmall)
stroke(list, Colors.GoldMuted, 0.6)

local emptyLabel = label(list, "", {
	Name = "Empty",
	Position = UDim2.fromOffset(12, 0),
	Size = UDim2.new(1, -24, 0, 96),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = DIM,
	TextSize = TextSize.Small,
	TextWrapped = true,
})

type RowLabels = { root: Frame, rank: TextLabel, name: TextLabel, score: TextLabel }
local rowPool: { RowLabels } = {}

local function rowAt(index: number): RowLabels
	local existing = rowPool[index]
	if existing then
		return existing
	end
	local root = frame(list, UDim2.new(1, -10, 0, ROW_HEIGHT), UDim2.fromOffset(0, (index - 1) * ROW_HEIGHT))
	root.Name = `Row{index}`
	local created: RowLabels = {
		root = root,
		rank = label(root, "", {
			Position = UDim2.fromOffset(10, 0),
			Size = UDim2.new(0, 44, 1, 0),
			TextSize = TextSize.Small,
		}),
		name = label(root, "", {
			Position = UDim2.fromOffset(58, 0),
			Size = UDim2.new(1, -178, 1, 0),
			TextSize = TextSize.Small,
		}),
		score = label(root, "", {
			Position = UDim2.new(1, -116, 0, 0),
			Size = UDim2.new(0, 108, 1, 0),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextSize = TextSize.Small,
		}),
	}
	rowPool[index] = created
	return created
end

local footer =
	frame(board, UDim2.new(1, -32, 0, FOOTER_HEIGHT), UDim2.new(0, 16, 1, -(FOOTER_HEIGHT + 14)), Colors.LacquerLight)
footer.Name = "Yours"
corner(footer, UITheme.Sizes.CornerRadiusSmall)
stroke(footer, Colors.GoldMuted, 0.6)
local yoursLabel = label(footer, "", {
	Name = "Value",
	Position = UDim2.fromOffset(12, 0),
	Size = UDim2.new(1, -24, 1, 0),
	TextColor3 = GOLD,
	TextSize = TextSize.Small,
})

-- Rendering --------------------------------------------------------------------------------------------

local function renderCaption()
	local s = snapshots[selected.id]
	local resetsAt = if s then s.resetsAt else nil
	if resetsAt then
		caption.Text = `{selected.caption} Resets in {formatDuration(resetsAt - Workspace:GetServerTimeNow())}.`
	else
		caption.Text = selected.caption
	end
end

local function render()
	for id, tab in tabs do
		local active = id == selected.id
		tab.BackgroundColor3 = if active then Colors.Cinnabar else Colors.LacquerLight
		tab.TextColor3 = if active then CREAM else DIM
	end
	renderCaption()

	local s = snapshots[selected.id]
	local rows: { LeaderboardRemotes.Row } = if s then s.rows else {}
	local yourRank: number? = nil
	for index, data in rows do
		local row = rowAt(index)
		local color = if data.you then GOLD else CREAM
		row.root.Visible = true
		row.rank.Text = `{data.rank}`
		row.rank.TextColor3 = if data.rank <= 3 then GOLD else DIM
		row.name.Text = data.name
		row.name.TextColor3 = color
		row.score.Text = LeaderboardConfig.formatScore(selected, data.score)
		row.score.TextColor3 = color
		if data.you then
			yourRank = data.rank
		end
	end
	for index = #rows + 1, #rowPool do
		rowPool[index].root.Visible = false
	end
	list.CanvasSize = UDim2.fromOffset(0, #rows * ROW_HEIGHT)

	emptyLabel.Visible = #rows == 0
	if not s then
		emptyLabel.Text = "Unrolling the scroll..."
	elseif not s.available then
		emptyLabel.Text = "The rankings cannot be read right now. Try again in a little while."
	else
		emptyLabel.Text = "No names on this board yet. Yours could be the first."
	end

	if not s then
		yoursLabel.Text = "You: ..."
	elseif s.yourScore <= 0 then
		yoursLabel.Text = "You: not ranked yet"
	elseif yourRank then
		yoursLabel.Text = `You: {LeaderboardConfig.formatScore(selected, s.yourScore)}, rank {yourRank}`
	else
		yoursLabel.Text =
			`You: {LeaderboardConfig.formatScore(selected, s.yourScore)}, outside the top {LeaderboardConfig.TOP_COUNT}`
	end
end

local function request()
	lastRequest = os.clock()
	requestRemote:FireServer(selected.id)
end

for _, entry in LeaderboardConfig.Boards do
	tabs[entry.id].Activated:Connect(function()
		if selected.id ~= entry.id then
			selected = entry
			list.CanvasPosition = Vector2.zero
			render()
			request()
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
		render()
		request()
	elseif still then
		shade.BackgroundTransparency = 1
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
	end
end

syncRemote.OnClientEvent:Connect(function(snapshot: Snapshot)
	snapshots[snapshot.board] = snapshot
	if snapshot.board == selected.id then
		render()
	end
end)

-- 榜賞: a notice that last week's ranking prize was paid. Shown over whatever is open; tap to dismiss.
local PRIZE_SECONDS = 10
local prizeNotice = Instance.new("TextButton")
prizeNotice.Name = "RankingPrize"
prizeNotice.AutoButtonColor = false
prizeNotice.AnchorPoint = Vector2.new(0.5, 0)
prizeNotice.Position = UDim2.new(0.5, 0, 0, 96)
prizeNotice.Size = UDim2.fromOffset(340, 64)
prizeNotice.BackgroundColor3 = Colors.Lacquer
prizeNotice.FontFace = Faces.Serif
prizeNotice.TextSize = TextSize.Small
prizeNotice.TextColor3 = GOLD
prizeNotice.TextWrapped = true
prizeNotice.Text = ""
prizeNotice.Visible = false
prizeNotice.ZIndex = 20
prizeNotice.Parent = screenGui
corner(prizeNotice, UITheme.Sizes.CornerRadiusSmall)
stroke(prizeNotice, Colors.GoldMuted, 0.15, 2)
local prizePadding = Instance.new("UIPadding")
prizePadding.PaddingLeft = UDim.new(0, 12)
prizePadding.PaddingRight = UDim.new(0, 12)
prizePadding.Parent = prizeNotice
local prizeShown = 0

prizeNotice.Activated:Connect(function()
	prizeNotice.Visible = false
end)

LeaderboardRemotes.getRemote(LeaderboardRemotes.PRIZE).OnClientEvent:Connect(function(prize: LeaderboardRemotes.Prize)
	local parts = {}
	for _, place in prize.places do
		table.insert(parts, `{place.title} rank {place.rank}`)
	end
	prizeNotice.Text = `Last week's rankings: {table.concat(parts, ", ")}.\nPrize: {prize.gems} Gems.`
	prizeNotice.Visible = true
	prizeShown += 1
	local shown = prizeShown
	task.delay(PRIZE_SECONDS, function()
		if prizeShown == shown then
			prizeNotice.Visible = false
		end
	end)
end)

local elapsed = 0
RunService.Heartbeat:Connect(function(dt: number)
	elapsed += dt
	if elapsed < 1 or not isOpen then
		return
	end
	elapsed = 0
	if os.clock() - lastRequest >= RESYNC_SECONDS then
		request()
	end
	renderCaption()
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
render()
PanelRouter.register(PANEL_NAME, {
	roots = { shade },
	close = { closeButton, shade },
	closeDelay = FADE.Time,
	onOpen = function()
		setOpen(true)
	end,
	onClose = function()
		setOpen(false)
	end,
})
