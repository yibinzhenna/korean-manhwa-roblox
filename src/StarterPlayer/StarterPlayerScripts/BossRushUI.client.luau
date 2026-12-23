--!strict

-- 群雄戰 Boss Rush: a dark lacquer board with today's three bosses, their power and reward, the attempt
-- cooldown and the time left until the daily reset. Opened from the Tower board. Display only: the client
-- sends an action name and renders whatever the server syncs back; the bosses, the cooldown and the rewards
-- are all decided by the Boss Rush service.
-- Opens when LocalPlayer.ActivePanel == "BossRush".

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local BossRushConfig = require(ReplicatedStorage.Shared.BossRushConfig)
local FestivalConfig = require(ReplicatedStorage.Shared.FestivalConfig)
local BossRushRemotes = require(ReplicatedStorage.Shared.BossRushRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Snapshot = BossRushRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = BossRushRemotes.getRemote(BossRushRemotes.ACTION)
local syncRemote = BossRushRemotes.getRemote(BossRushRemotes.SYNC)

local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces
local BodyFace = Font.fromEnum(Enum.Font.Gotham)
local TextSize = UITheme.TextSize
local Actions = BossRushRemotes.Actions

local PANEL_NAME = BossRushRemotes.PANEL_NAME
local PANEL_TITLE = "Boss Rush"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 4
local RESYNC_SECONDS = 5
-- PLACEHOLDER (art is paused): a text glyph drawn in code stands in for the board's header art. No images,
-- no asset ids.
local PLACEHOLDER_RUSH_BANNER = "BR"
local BOARD_SIZE = Vector2.new(460, 516)
local ROW_HEIGHT = 44
local ROW_GAP = 6
local ROWS_TOP = 112
local RUNG_HEIGHT = 72

local LIGHT = Colors.TextLight
local ICE = MurimFrame.BRASS_DARK
local DIM = Colors.TextLightMuted

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0
local lastResync = 0
-- True while the board is closed because this client started a rush fight.
local steppedAside = false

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

local function formatNumber(value: number): string
	local text = string.format("%d", value)
	local grouped = string.gsub(string.reverse(text), "(%d%d%d)", "%1,")
	return (string.gsub(string.reverse(grouped), "^,", ""))
end

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "BossRushUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = Instance.new("TextButton")
shade.Name = "BossRushShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = MurimFrame.PAPER_BOTTOM
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board =
	frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), MurimFrame.PAPER_BOTTOM)
board.Name = "BossRushBoard"
board.AnchorPoint = Vector2.new(0.5, 0.5)
board.Active = true
corner(board, UITheme.Sizes.CornerRadius)
stroke(board, ICE, 0.15, 2)
local boardScale = Instance.new("UIScale")
boardScale.Parent = board

local function fitScale(): number
	if Viewport.isPhone() then
		-- The phone sheet measures the board width and scrolls vertically at full scale.
		return 1
	end
	local viewport = Viewport.size()
	return math.min(1, (viewport.Y - 32) / BOARD_SIZE.Y, (viewport.X - 32) / BOARD_SIZE.X)
end

local titleSeal = label(board, PLACEHOLDER_RUSH_BANNER, {
	Name = "TitleSeal",
	Position = UDim2.fromOffset(0, 14),
	Size = UDim2.new(1, 0, 0, 34),
	TextXAlignment = Enum.TextXAlignment.Center,
})
MurimFrame.title(titleSeal, TextSize.Body)
local title = label(board, PANEL_TITLE, {
	Name = "Title",
	Position = UDim2.fromOffset(48, 50),
	Size = UDim2.new(1, -96, 0, 24),
	TextXAlignment = Enum.TextXAlignment.Center,
})
MurimFrame.title(title, TextSize.Heading)
local subtitle = label(board, "", {
	TextWrapped = true,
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
closeButton.TextSize = TextSize.Caption
closeButton.Parent = board
MurimFrame.closeSeal(closeButton)
InfoTip.attachBeside(closeButton, "BossRush")

local rule = frame(board, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 104), ICE)
rule.BackgroundTransparency = 0.3

-- One boss: "Rung 1 · <boss>" with its state on the right, and its power and reward underneath.
type RungRow = { name: TextLabel, state: TextLabel, detail: TextLabel }
local rungRows: { RungRow } = {}
for index = 1, BossRushConfig.RUNG_COUNT do
	local strip = frame(
		board,
		UDim2.new(1, -32, 0, RUNG_HEIGHT),
		UDim2.fromOffset(16, ROWS_TOP + (index - 1) * (RUNG_HEIGHT + ROW_GAP)),
		MurimFrame.ROSEWOOD
	)
	strip.Name = `Rung{index}`
	corner(strip, UITheme.Sizes.CornerRadiusSmall)
	stroke(strip, ICE, 0.6)
	rungRows[index] = {
		name = label(strip, "", {
			Name = "Boss",
			Position = UDim2.fromOffset(12, 6),
			Size = UDim2.new(1, -112, 0, 22),
			TextSize = TextSize.Body,
		}),
		state = label(strip, "", {
			Name = "State",
			Position = UDim2.new(1, -96, 0, 6),
			Size = UDim2.fromOffset(84, 22),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextSize = TextSize.Small,
		}),
		detail = label(strip, "", {
			Name = "Detail",
			Position = UDim2.fromOffset(12, 30),
			Size = UDim2.new(1, -24, 0, 38),
			TextColor3 = DIM,
			TextSize = TextSize.Caption,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
		}),
	}
end

local INFO_TOP = ROWS_TOP + BossRushConfig.RUNG_COUNT * (RUNG_HEIGHT + ROW_GAP)
-- One "caption ........ value" line on a contrasting strip.
local function row(index: number, caption: string): TextLabel
	local strip = frame(
		board,
		UDim2.new(1, -32, 0, ROW_HEIGHT),
		UDim2.fromOffset(16, INFO_TOP + (index - 1) * (ROW_HEIGHT + ROW_GAP)),
		MurimFrame.ROSEWOOD
	)
	strip.Name = `Row{index}`
	corner(strip, UITheme.Sizes.CornerRadiusSmall)
	stroke(strip, ICE, 0.6)
	label(strip, caption, {
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(0.5, -16, 1, 0),
		TextWrapped = true,
		TextColor3 = DIM,
		TextSize = TextSize.Small,
	})
	return label(strip, "", {
		Name = "Value",
		Position = UDim2.new(0.5, 0, 0, 0),
		Size = UDim2.new(0.5, -12, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = LIGHT,
		TextSize = TextSize.Body,
		TextWrapped = true,
	})
end

local cooldownValue = row(1, "Next attempt")
local resetValue = row(2, "New bosses in")

local attemptButton = Instance.new("TextButton")
attemptButton.Name = "Attempt"
attemptButton.AutoButtonColor = false
attemptButton.Size = UDim2.new(1, -32, 0, Viewport.TOUCH_MIN)
attemptButton.Position = UDim2.fromOffset(16, INFO_TOP + 2 * (ROW_HEIGHT + ROW_GAP) + 8)
attemptButton.BackgroundColor3 = Colors.SystemCyanDeep
attemptButton.FontFace = Faces.Action
attemptButton.TextSize = TextSize.Button
attemptButton.TextColor3 = LIGHT
attemptButton.TextWrapped = true
attemptButton.Text = "Fight"
attemptButton.Parent = board
corner(attemptButton, UITheme.Sizes.CornerRadiusSmall)
MurimFrame.button(attemptButton, { textStroke = true })

-- Rendering --------------------------------------------------------------------------------------------

local function cooldownLeft(s: Snapshot): number
	return math.max(0, math.ceil(s.cooldownEndsAt - Workspace:GetServerTimeNow()))
end

local function nextRung(s: Snapshot): number?
	if not BossRushConfig.isUnlocked(s.highestStage) or s.cleared >= BossRushConfig.RUNG_COUNT then
		return nil
	end
	return s.cleared + 1
end

local function setAttempt(text: string, ready: boolean)
	attemptButton.Text = text
	attemptButton.BackgroundColor3 = if ready then Colors.SystemCyanDeep else MurimFrame.ROSEWOOD
	attemptButton.TextColor3 = if ready then LIGHT else DIM
end

local function renderClock()
	local s = snapshot
	if not s then
		cooldownValue.Text = "..."
		resetValue.Text = "..."
		setAttempt("Fight", false)
		return
	end
	local wait = cooldownLeft(s)
	local rung = nextRung(s)
	resetValue.Text = formatDuration(s.resetsAt - Workspace:GetServerTimeNow())
	if not BossRushConfig.isUnlocked(s.highestStage) then
		cooldownValue.Text = "Locked"
		setAttempt("Locked", false)
	elseif not rung then
		cooldownValue.Text = "Rush won"
		setAttempt("Rush won today", false)
	elseif s.fighting then
		cooldownValue.Text = "Fighting"
		setAttempt("Fighting...", false)
	elseif wait > 0 then
		cooldownValue.Text = `in {wait}s`
		setAttempt(`Rest {wait}s`, false)
	else
		cooldownValue.Text = "Ready"
		setAttempt(`Fight boss {rung}`, true)
	end
end

local function render()
	local s = snapshot
	local unlocked = s ~= nil and BossRushConfig.isUnlocked(s.highestStage)
	for index, rungRow in rungRows do
		if not s or not unlocked then
			rungRow.name.Text = `Boss {index}`
			rungRow.name.TextColor3 = DIM
			rungRow.state.Text = if s then "Locked" else "..."
			rungRow.state.TextColor3 = DIM
			rungRow.detail.Text = if not s
				then "..."
				elseif index == 1 then BossRushConfig.UNLOCK_HINT:gsub("Murim Chronicles", "Legacy Campaign")
				else ""
			continue
		end
		local rung = BossRushConfig.getRung(s.dayId, index, s.highestStage)
		local won = index <= s.cleared
		rungRow.name.Text = `{index}. {rung.bossName}{if rung.weakness then ` · {rung.weakness}` else ""}`
		rungRow.name.TextColor3 = if won then DIM else LIGHT
		rungRow.state.Text = if won then "Won" elseif index == s.cleared + 1 then "Next" else "Waiting"
		rungRow.state.TextColor3 = if won then Colors.SystemCyan elseif index == s.cleared + 1 then ICE else DIM
		rungRow.detail.Text = `Power {formatNumber(rung.power)}\nWin: {BossRushConfig.formatReward(
			FestivalConfig.scale(Workspace:GetServerTimeNow(), "rush", rung.reward)
		)}`
	end
	renderClock()
end

local function showSubtitle()
	subtitle.Text = "Face three boosted bosses from the Legacy Campaign. New lineup daily."
	subtitle.TextColor3 = DIM
end

local function showNotice(notice: BossRushRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	subtitle.Text = notice.message:gsub("Murim Chronicles", "Legacy Campaign")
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
		lastResync = os.clock()
		actionRemote:FireServer(Actions.Refresh)
		render()
	elseif still then
		shade.BackgroundTransparency = 1
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
	end
end

attemptButton.Activated:Connect(function()
	local s = snapshot
	if s and nextRung(s) and not s.fighting and cooldownLeft(s) <= 0 then
		actionRemote:FireServer(Actions.Attempt)
	end
end)

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: BossRushRemotes.Notice?)
	local wasFighting = snapshot ~= nil and snapshot.fighting
	snapshot = newSnapshot
	render()
	if newSnapshot.fighting and not wasFighting and isOpen then
		-- The boss is fought in the arena: step aside so it can be watched.
		steppedAside = true
		PanelRouter.close(PANEL_NAME)
	elseif wasFighting and not newSnapshot.fighting and steppedAside then
		-- Come back with the result, unless the player has opened something else meanwhile.
		steppedAside = false
		if PanelRouter.current() == PanelRouter.NONE then
			PanelRouter.open(PANEL_NAME)
		end
	end
	if notice then
		showNotice(notice)
	end
end)

local elapsed = 0
RunService.Heartbeat:Connect(function(dt: number)
	elapsed += dt
	if elapsed < 1 or not isOpen then
		return
	end
	elapsed = 0
	local s = snapshot
	if s and s.resetsAt - Workspace:GetServerTimeNow() <= 0 and os.clock() - lastResync >= RESYNC_SECONDS then
		lastResync = os.clock()
		actionRemote:FireServer(Actions.Refresh)
	end
	renderClock()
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
local function measureBoard(room: Vector2): Vector2
	local size = if Viewport.isPhone() then Vector2.new(math.min(BOARD_SIZE.X, room.X), BOARD_SIZE.Y) else BOARD_SIZE
	board.Size = UDim2.fromOffset(size.X, size.Y)
	local narrow = size.X < BOARD_SIZE.X
	subtitle.Position = UDim2.fromOffset(20, if narrow then 74 else 78)
	subtitle.Size = UDim2.new(1, -40, 0, if narrow then 30 else 20)
	return size
end

PhoneSheet.attach({
	panel = board,
	designSize = BOARD_SIZE,
	measure = measureBoard,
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
