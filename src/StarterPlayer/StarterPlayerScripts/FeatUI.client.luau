--!strict

-- Feats: a dark-navy board with three tabs: the long tracks, this week's tasks and the season. Each row shows a
-- goal, the progress toward it, what it pays and a Claim button. Opened from the Tower board. Display only: the client sends an action name and,
-- for a track or task claim, its id; the progress, the tier and the reward are decided by the Feats service.
-- Opens when LocalPlayer.ActivePanel == "Feats".

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local FeatConfig = require(ReplicatedStorage.Shared.FeatConfig)
local FeatRemotes = require(ReplicatedStorage.Shared.FeatRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Snapshot = FeatRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = FeatRemotes.getRemote(FeatRemotes.ACTION)
local syncRemote = FeatRemotes.getRemote(FeatRemotes.SYNC)

local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces
local Chrome = UITheme.Webtoon.Chrome
local BodyFace = Font.fromEnum(Enum.Font.Gotham)
local TextSize = UITheme.TextSize
local Actions = FeatRemotes.Actions

local PANEL_NAME = FeatRemotes.PANEL_NAME
local PANEL_TITLE = "Feats"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 4
local CLAIM_WIDTH = 88
local ROW_GAP = 6
local TABS_TOP = 112
local ROWS_TOP = 162
local RUNG_HEIGHT = 58
-- Tall enough for the tab with the most rows (the tracks).
local BOARD_SIZE = Vector2.new(460, ROWS_TOP + #FeatConfig.Tracks * (RUNG_HEIGHT + ROW_GAP) + 20)

local LIGHT = Colors.TextLight
local ICE = Chrome.IceBevel
local DIM = Colors.TextLightMuted

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0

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
	l.FontFace = BodyFace
	l.TextColor3 = LIGHT
	l.TextSize = TextSize.Body
	l.TextTruncate = Enum.TextTruncate.AtEnd
	l.Text = text
	for key, value in props do
		(l :: any)[key] = value
	end
	l.Parent = parent
	return l
end

local function formatNumber(value: number): string
	local text = string.format("%d", value)
	local grouped = string.gsub(string.reverse(text), "(%d%d%d)", "%1,")
	return (string.gsub(string.reverse(grouped), "^,", ""))
end

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "FeatUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = Instance.new("TextButton")
shade.Name = "FeatShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Chrome.NavyDeep
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board = frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), Chrome.NavyDeep)
board.Name = "FeatBoard"
board.AnchorPoint = Vector2.new(0.5, 0.5)
board.Active = true
board.ClipsDescendants = false
WebtoonPanel.chunkyFrame(board, { fill = Chrome.NavyPanel, bevel = Chrome.GoldBevel })
local boardScale = Instance.new("UIScale")
boardScale.Parent = board

local function fitScale(): number
	if Viewport.isPhone() then
		-- The phone sheet reflows the board and scrolls at full scale.
		return 1
	end
	local viewport = Viewport.size()
	return math.min(1, (viewport.Y - 32) / BOARD_SIZE.Y, (viewport.X - 32) / BOARD_SIZE.X)
end

-- Preserve the original header children while the ribbon carries the desktop title.
label(board, "", {
	Name = "TitleSeal",
	Visible = false,
})
local title = label(board, "FEATS", {
	Name = "Title",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, -12),
	Size = UDim2.fromOffset(220, Chrome.RibbonHeight),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = Chrome.InkOuter,
	TextSize = TextSize.Heading,
	FontFace = Faces.Heading,
	ZIndex = board.ZIndex + 2,
})
WebtoonPanel.chunkyFrame(title, { fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel })
Viewport.adapt(title, { Visible = true }, { Visible = false })

local subtitle = label(board, "", {
	Name = "Subtitle",
	Position = UDim2.fromOffset(20, 78),
	Size = UDim2.new(1, -40, 0, 20),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
})

local closeButton = Instance.new("TextButton")
closeButton.Name = "Close"
closeButton.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)
closeButton.AnchorPoint = Vector2.new(1, 0)
closeButton.Position = UDim2.new(1, -12, 0, 16)
closeButton.Parent = board
WebtoonPanel.chunkyButton(closeButton, {
	tone = "Crimson",
	text = UITheme.Glyphs.Close,
	textSize = 22,
	bevel = Chrome.CloseRedHighlight,
	minTouch = false,
})
closeButton.BackgroundColor3 = Chrome.CloseRed
-- Keep the hit target at least 44 screen pixels during the board's scale animation.
boardScale:GetPropertyChangedSignal("Scale"):Connect(function()
	local size = math.ceil(Viewport.TOUCH_MIN / math.min(1, boardScale.Scale))
	closeButton.Size = UDim2.fromOffset(size, size)
end)
InfoTip.attachBeside(closeButton, "Feats")

local rule = frame(board, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 104), ICE)
rule.BackgroundTransparency = 0.3

-- Three tabs share the rows: the long tracks, this week's tasks and the season.
local TABS = { "Feats", "This Week", "Season" }
local SEASON_TAB = 3
-- Season rows: the tier (with the Claim button), today's points, then the ways to earn two to a row.
local SEASON_ROWS = 2 + math.ceil(#FeatConfig.SeasonSources / 2)
local activeTab = 1
local tabButtons: { TextButton } = {}
local onTab: (index: number) -> ()
for index, text in TABS do
	local tab = Instance.new("TextButton")
	tab.Name = `Tab_{index}`
	tab.Size = UDim2.new(1 / #TABS, -14, 0, Viewport.TOUCH_MIN)
	tab.Position = UDim2.new((index - 1) / #TABS, 16 - (index - 1) * 9, 0, TABS_TOP)
	tab.Text = text
	tab.Parent = board
	WebtoonPanel.chunkyButton(tab, { tone = "Navy", textSize = TextSize.Small })
	tab.Activated:Connect(function()
		onTab(index)
	end)
	tabButtons[index] = tab
end

-- One row: a goal with the progress and the reward underneath, and a button. A row shows the track or the
-- weekly task at its position in the open tab.
type Row = { strip: Frame, name: TextLabel, detail: TextLabel, button: TextButton }
local rows: { Row } = {}
local onClaim: (index: number) -> ()
for index = 1, math.max(#FeatConfig.Tracks, #FeatConfig.Tasks, SEASON_ROWS) do
	local strip = frame(
		board,
		UDim2.new(1, -32, 0, RUNG_HEIGHT),
		UDim2.fromOffset(16, ROWS_TOP + (index - 1) * (RUNG_HEIGHT + ROW_GAP)),
		Chrome.NavyElevated
	)
	strip.Name = `Row_{index}`
	corner(strip, UITheme.Sizes.CornerRadiusSmall)
	stroke(strip, ICE, 0.6)
	local button = Instance.new("TextButton")
	button.Name = "Claim"
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Size = UDim2.fromOffset(CLAIM_WIDTH, Viewport.TOUCH_MIN)
	button.Position = UDim2.new(1, -8, 0.5, 0)
	button.Text = "Claim"
	button.Parent = strip
	WebtoonPanel.chunkyButton(button, { tone = "Navy", textSize = TextSize.Small })
	button.Activated:Connect(function()
		onClaim(index)
	end)
	rows[index] = {
		strip = strip,
		name = label(strip, "", {
			Name = "Goal",
			Position = UDim2.fromOffset(12, 6),
			Size = UDim2.new(1, -(CLAIM_WIDTH + 28), 0, 22),
			TextSize = TextSize.Body,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}),
		detail = label(strip, "", {
			Name = "Detail",
			Position = UDim2.fromOffset(12, 30),
			Size = UDim2.new(1, -(CLAIM_WIDTH + 28), 0, 20),
			TextColor3 = DIM,
			TextSize = TextSize.Caption,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}),
		button = button,
	}
end

local function layoutRows(narrow: boolean)
	local season = activeTab == SEASON_TAB
	local height = if not narrow then RUNG_HEIGHT elseif season then 96 else 63
	local top = if narrow then 170 else ROWS_TOP
	local gap = if narrow then 2 else ROW_GAP
	local goalHeight = if season then 60 else Viewport.TOUCH_MIN
	local truncate = if narrow then Enum.TextTruncate.None else Enum.TextTruncate.AtEnd
	for index, row in rows do
		row.strip.Size = UDim2.new(1, -32, 0, height)
		row.strip.Position = UDim2.fromOffset(16, top + (index - 1) * (height + gap))
		row.button.Position = if narrow then UDim2.new(1, -8, 0, Viewport.TOUCH_MIN / 2) else UDim2.new(1, -8, 0.5, 0)

		row.name.Position = UDim2.fromOffset(12, if narrow then 0 else 6)
		row.name.Size = UDim2.new(1, -(CLAIM_WIDTH + 28), 0, if narrow then goalHeight else 22)
		row.name.TextWrapped = narrow
		row.name.TextTruncate = truncate

		-- On a narrow row the detail spans the full strip below the button.
		row.detail.Position = if narrow then UDim2.fromOffset(8, goalHeight) else UDim2.fromOffset(12, 30)
		row.detail.Size = if narrow
			then UDim2.new(1, -16, 0, height - goalHeight)
			else UDim2.new(1, -(CLAIM_WIDTH + 28), 0, 20)
		row.detail.TextWrapped = narrow
		row.detail.TextTruncate = truncate
	end
end

-- Rendering --------------------------------------------------------------------------------------------

local function formatLeft(seconds: number): string
	local hours = math.floor(seconds / 3600)
	if hours >= 24 then
		return `{math.floor(hours / 24)}d {hours % 24}h`
	end
	return `{hours}h {math.floor(seconds % 3600 / 60)}m`
end

local function renderRow(row: Row, name: string, detail: string, done: boolean, ready: boolean)
	row.name.Text = name
	row.name.TextColor3 = if done then DIM elseif ready then ICE else LIGHT
	row.detail.Text = detail
	row.button.Visible = true
	row.button.Text = if done then "Done" else "Claim"
	row.button.BackgroundColor3 = if ready then Chrome.Ice else Chrome.NavyElevated
	row.button.TextColor3 = if ready then LIGHT else DIM
end

local function renderTrack(row: Row, track: FeatConfig.Track)
	local s = snapshot
	local best = if s then s.best[track.id] or 0 else 0
	local tier = (if s then s.claimed[track.id] or 0 else 0) + 1
	if tier > #track.thresholds then
		renderRow(row, `{track.title} · complete`, `All {#track.thresholds} feats claimed.`, true, false)
		return
	end
	local detail =
		`{formatNumber(math.min(best, track.thresholds[tier]))} / {formatNumber(track.thresholds[tier])} · {FeatConfig.formatReward(
			FeatConfig.reward(track, tier)
		)}`
	renderRow(
		row,
		FeatConfig.goalText(track, tier),
		detail,
		false,
		s ~= nil and tier <= FeatConfig.reached(track, best)
	)
end

-- The snapshot's week in the shape FeatConfig's task rules read.
local function weekSave(): FeatConfig.SaveData?
	local s = snapshot
	if not s then
		return nil
	end
	return {
		best = {},
		claimed = {},
		week = { id = 0, progress = s.week.progress, claimed = s.week.claimed },
		season = { id = 0, points = 0, claimed = 0, dayId = 0, today = 0 },
	}
end

local function renderTask(row: Row, weekly: FeatConfig.Task)
	local save = weekSave()
	local done = if save then FeatConfig.taskProgress(save, weekly) else 0
	local detail = `{done} / {weekly.target} · {FeatConfig.formatReward(weekly.reward)}`
	if save and save.week.claimed[weekly.id] then
		renderRow(row, weekly.title, "Claimed this week.", true, false)
	else
		renderRow(row, weekly.title, detail, false, save ~= nil and FeatConfig.taskClaimable(save, weekly))
	end
end

-- A season row that only tells: no button.
local function renderNote(row: Row, name: string, detail: string)
	renderRow(row, name, detail, false, false)
	row.button.Visible = false
end

local function renderSeason(row: Row, index: number)
	local s = snapshot
	local season = if s then s.season else { points = 0, claimed = 0, today = 0 }
	if index == 1 then
		local tier = FeatConfig.seasonTier(season.points)
		local waiting = tier - season.claimed
		local name = `Season tier {tier} / {FeatConfig.SEASON_TIERS}`
		if waiting > 0 then
			name ..= if waiting == 1 then " · 1 reward waiting" else ` · {waiting} rewards waiting`
		end
		if tier >= FeatConfig.SEASON_TIERS then
			renderRow(row, name, "The season is complete.", waiting <= 0, waiting > 0)
			return
		end
		local into = season.points - tier * FeatConfig.SEASON_TIER_POINTS
		local nextReward = FeatConfig.formatReward(FeatConfig.seasonReward(tier + 1))
		renderRow(
			row,
			name,
			`{into} / {FeatConfig.SEASON_TIER_POINTS} to tier {tier + 1} · {nextReward}`,
			false,
			waiting > 0
		)
	elseif index == 2 then
		renderNote(
			row,
			`Today: {season.today} / {FeatConfig.SEASON_DAILY_POINTS} points`,
			"The daily points return at midnight UTC."
		)
	else
		local first = FeatConfig.SeasonSources[(index - 3) * 2 + 1]
		local second = FeatConfig.SeasonSources[(index - 3) * 2 + 2]
		renderNote(row, `{first.label} +{first.points}`, if second then `{second.label} +{second.points}` else "")
	end
end

local function render()
	for index, tab in tabButtons do
		tab.BackgroundColor3 = if index == activeTab then Chrome.Ice else Chrome.NavyElevated
		tab.TextColor3 = if index == activeTab then LIGHT else DIM
	end
	for index, row in rows do
		local track = FeatConfig.Tracks[index]
		local weekly = FeatConfig.Tasks[index]
		local strip = row.strip
		if activeTab == SEASON_TAB then
			strip.Visible = index <= SEASON_ROWS
			if index <= SEASON_ROWS then
				renderSeason(row, index)
			end
		else
			strip.Visible = if activeTab == 1 then track ~= nil else weekly ~= nil
			if activeTab == 1 and track then
				renderTrack(row, track)
			elseif activeTab == 2 and weekly then
				renderTask(row, weekly)
			end
		end
	end
end

local function showSubtitle()
	local s = snapshot
	if activeTab == 1 then
		subtitle.Text = "Long goals. Each pays once, in order."
	elseif activeTab == SEASON_TAB then
		subtitle.Text = if s
			then `Season ends in {formatLeft(s.seasonLeft)}. Claim before then.`
			else "Earn points, climb tiers, claim before the season ends."
	elseif s then
		subtitle.Text = `Weekly tasks. New ones in {formatLeft(s.weekLeft)}.`
	else
		subtitle.Text = "Weekly tasks. New ones every Monday."
	end
	subtitle.TextColor3 = DIM
end

local function showNotice(notice: FeatRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	subtitle.Text = notice.message
	subtitle.TextColor3 = if notice.ok then Colors.SystemCyan else ICE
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
		else
			TweenService:Create(shade, FADE, { BackgroundTransparency = 0.45 }):Play()
		end
		if still or Viewport.isPhone() then
			boardScale.Scale = fitScale()
		else
			boardScale.Scale = fitScale() * 0.96
			TweenService:Create(boardScale, FADE, { Scale = fitScale() }):Play()
		end
		actionRemote:FireServer(Actions.Refresh)
		render()
	elseif still then
		shade.BackgroundTransparency = 1
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
	end
end

onClaim = function(index: number)
	local s = snapshot
	if not s then
		return
	end
	if activeTab == 1 then
		local track = FeatConfig.Tracks[index]
		if track and (s.claimed[track.id] or 0) < FeatConfig.reached(track, s.best[track.id] or 0) then
			actionRemote:FireServer(Actions.Claim, track.id)
		end
	elseif activeTab == SEASON_TAB then
		if index == 1 and FeatConfig.seasonTier(s.season.points) > s.season.claimed then
			actionRemote:FireServer(Actions.ClaimSeason)
		end
	else
		local weekly = FeatConfig.Tasks[index]
		local save = weekSave()
		if weekly and save and FeatConfig.taskClaimable(save, weekly) then
			actionRemote:FireServer(Actions.ClaimWeekly, weekly.id)
		end
	end
end

onTab = function(index: number)
	if index ~= activeTab then
		activeTab = index
		layoutRows(board.Size.X.Offset < BOARD_SIZE.X)
		noticeToken += 1
		showSubtitle()
		render()
	end
end

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: FeatRemotes.Notice?)
	snapshot = newSnapshot
	render()
	if notice and isOpen then
		showNotice(notice)
	elseif subtitle.TextColor3 == DIM then
		showSubtitle()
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

local function measureBoard(room: Vector2): Vector2
	local size = if Viewport.isPhone() then Vector2.new(math.min(BOARD_SIZE.X, room.X), BOARD_SIZE.Y) else BOARD_SIZE
	board.Size = UDim2.fromOffset(size.X, size.Y)
	local narrow = size.X < BOARD_SIZE.X
	subtitle.Position = UDim2.fromOffset(20, if narrow then 74 else 78)
	subtitle.Size = UDim2.new(1, -40, 0, if narrow then 38 else 20)
	subtitle.TextWrapped = narrow
	subtitle.TextTruncate = if narrow then Enum.TextTruncate.None else Enum.TextTruncate.AtEnd
	rule.Position = UDim2.fromOffset(16, if narrow then 114 else 104)
	for index, tab in tabButtons do
		tab.Position = UDim2.new((index - 1) / #TABS, 16 - (index - 1) * 9, 0, if narrow then 120 else TABS_TOP)
	end
	layoutRows(narrow)
	return size
end

screenGui.Parent = playerGui
-- Style the header controls PhoneSheet already owns.
board:GetPropertyChangedSignal("Parent"):Connect(function()
	local sheet = board:FindFirstAncestor("PhoneSheet")
	if not sheet then
		return
	end
	local header = sheet:FindFirstChild("Header")
	local sheetTitle = if header then header:FindFirstChild("Title") else nil
	if header and header:IsA("Frame") and sheetTitle and sheetTitle:IsA("TextLabel") then
		WebtoonPanel.chunkyFrame(header, { fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel })
		sheetTitle.TextColor3 = Chrome.InkOuter
		sheetTitle.TextSize = UITheme.Webtoon.TextSize.Button
		sheetTitle.TextWrapped = true
		sheetTitle.TextTruncate = Enum.TextTruncate.None
		sheetTitle.Position = UDim2.fromOffset(8, 0)
		sheetTitle.Size = UDim2.new(1, -16, 1, 0)
	end
	local sheetClose = sheet:FindFirstChild("SheetClose")
	if sheetClose and sheetClose:IsA("TextButton") and not sheetClose:FindFirstChild("ChunkyInnerBevel") then
		WebtoonPanel.chunkyButton(sheetClose, { tone = "Crimson", bevel = Chrome.CloseRedHighlight, textSize = 22 })
		sheetClose.BackgroundColor3 = Chrome.CloseRed
	end
end)
PhoneSheet.attach({
	panel = board,
	designSize = BOARD_SIZE,
	measure = measureBoard,
	scale = boardScale,
	title = PANEL_TITLE,
	style = "webtoon",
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
	close = { closeButton, shade },
	closeDelay = FADE.Time,
	onOpen = function()
		setOpen(true)
	end,
	onClose = function()
		setOpen(false)
	end,
})
actionRemote:FireServer(Actions.Refresh)
