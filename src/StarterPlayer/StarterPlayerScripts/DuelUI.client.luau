--!strict

-- 論劍 Duels: a dark lacquer board with the three rivals this server offers, the duels left today, the
-- week's points and a button to seek new rivals. Opened from the Tower board. Display only: the client
-- sends an action name and, for a duel, which of the offered rivals to fight; the rivals, their teams, the
-- points and the Gems are all decided by the Duels service.
-- Opens when LocalPlayer.ActivePanel == "Duels".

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
local DuelConfig = require(ReplicatedStorage.Shared.DuelConfig)
local FestivalConfig = require(ReplicatedStorage.Shared.FestivalConfig)
local DuelRemotes = require(ReplicatedStorage.Shared.DuelRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Snapshot = DuelRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = DuelRemotes.getRemote(DuelRemotes.ACTION)
local syncRemote = DuelRemotes.getRemote(DuelRemotes.SYNC)

local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces
local BodyFace = Font.fromEnum(Enum.Font.Gotham)
local TextSize = UITheme.TextSize
local Actions = DuelRemotes.Actions

local PANEL_NAME = DuelRemotes.PANEL_NAME
local PANEL_TITLE = "Duels"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 4
local RESYNC_SECONDS = 5
-- PLACEHOLDER (art is paused): a text glyph drawn in code stands in for the board's header art. No images,
-- no asset ids.
local PLACEHOLDER_DUEL_BANNER = "VS"
local LOG_LINE_HEIGHT = 18
local LOG_HEIGHT = 30 + DuelConfig.LOG_SHOWN * LOG_LINE_HEIGHT
local BOARD_SIZE = Vector2.new(460, 516 + LOG_HEIGHT + 6)
local DUEL_WIDTH = 88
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
-- True while the board is closed because this client started a duel.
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
screenGui.Name = "DuelUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = Instance.new("TextButton")
shade.Name = "DuelShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = MurimFrame.PAPER_BOTTOM
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board =
	frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), MurimFrame.PAPER_BOTTOM)
board.Name = "DuelBoard"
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

local titleSeal = label(board, PLACEHOLDER_DUEL_BANNER, {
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
InfoTip.attachBeside(closeButton, "Duels")

local rule = frame(board, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 104), ICE)
rule.BackgroundTransparency = 0.3

-- One rival: its name with its tier on the right, its power and what a win pays underneath, and a button.
type RivalRow = { name: TextLabel, detail: TextLabel, button: TextButton }
local rivalRows: { RivalRow } = {}
local onDuel: (slot: number) -> ()
for index = 1, DuelConfig.RIVAL_COUNT do
	local strip = frame(
		board,
		UDim2.new(1, -32, 0, RUNG_HEIGHT),
		UDim2.fromOffset(16, ROWS_TOP + (index - 1) * (RUNG_HEIGHT + ROW_GAP)),
		MurimFrame.ROSEWOOD
	)
	strip.Name = `Rival{index}`
	corner(strip, UITheme.Sizes.CornerRadiusSmall)
	stroke(strip, ICE, 0.6)
	local button = Instance.new("TextButton")
	button.Name = "Duel"
	button.AutoButtonColor = false
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Size = UDim2.fromOffset(DUEL_WIDTH, Viewport.TOUCH_MIN)
	button.Position = UDim2.new(1, -10, 0.5, 0)
	button.BackgroundColor3 = MurimFrame.ROSEWOOD
	button.FontFace = Faces.Action
	button.TextSize = TextSize.Small
	button.TextColor3 = DIM
	button.Text = "Duel"
	button.Parent = strip
	corner(button, UITheme.Sizes.CornerRadiusSmall)
	MurimFrame.button(button, { textStroke = true })
	button.Activated:Connect(function()
		onDuel(index)
	end)
	rivalRows[index] = {
		name = label(strip, "", {
			Name = "Rival",
			Position = UDim2.fromOffset(12, 6),
			Size = UDim2.new(1, -(DUEL_WIDTH + 32), 0, 22),
			TextSize = TextSize.Body,
		}),
		detail = label(strip, "", {
			Name = "Detail",
			Position = UDim2.fromOffset(12, 30),
			Size = UDim2.new(1, -(DUEL_WIDTH + 32), 0, 38),
			TextColor3 = DIM,
			TextSize = TextSize.Caption,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
		}),
		button = button,
	}
end

local INFO_TOP = ROWS_TOP + DuelConfig.RIVAL_COUNT * (RUNG_HEIGHT + ROW_GAP)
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

local attemptsValue = row(1, "Duels left today")
local pointsValue = row(2, "Points this week")

local rerollButton = Instance.new("TextButton")
rerollButton.Name = "Reroll"
rerollButton.AutoButtonColor = false
rerollButton.Size = UDim2.new(0.5, -20, 0, Viewport.TOUCH_MIN)
rerollButton.Position = UDim2.fromOffset(16, INFO_TOP + 2 * (ROW_HEIGHT + ROW_GAP) + 8)
rerollButton.BackgroundColor3 = MurimFrame.ROSEWOOD
rerollButton.FontFace = Faces.Action
rerollButton.TextSize = TextSize.Small
rerollButton.TextWrapped = true
rerollButton.TextColor3 = LIGHT
rerollButton.Text = "Seek new rivals"
rerollButton.Parent = board
corner(rerollButton, UITheme.Sizes.CornerRadiusSmall)
MurimFrame.button(rerollButton, { textStroke = true })

-- 心魔 Fights the player's own team once a day for DuelConfig.DEMON_GEMS.
local demonButton = Instance.new("TextButton")
demonButton.Name = "Demon"
demonButton.AutoButtonColor = false
demonButton.Size = UDim2.new(0.5, -20, 0, Viewport.TOUCH_MIN)
demonButton.Position = UDim2.new(0.5, 4, 0, INFO_TOP + 2 * (ROW_HEIGHT + ROW_GAP) + 8)
demonButton.BackgroundColor3 = MurimFrame.ROSEWOOD
demonButton.FontFace = Faces.Action
demonButton.TextSize = TextSize.Small
demonButton.TextWrapped = true
demonButton.TextColor3 = DIM
demonButton.Text = DuelConfig.DEMON_NAME
demonButton.Parent = board
corner(demonButton, UITheme.Sizes.CornerRadiusSmall)
MurimFrame.button(demonButton, { textStroke = true })

-- 戰書 Challenges to the player's saved team while they were away, newest first.
local logStrip = frame(
	board,
	UDim2.new(1, -32, 0, LOG_HEIGHT),
	UDim2.fromOffset(16, INFO_TOP + 2 * (ROW_HEIGHT + ROW_GAP) + 8 + Viewport.TOUCH_MIN + ROW_GAP),
	MurimFrame.ROSEWOOD
)
logStrip.Name = "ChallengeLog"
corner(logStrip, UITheme.Sizes.CornerRadiusSmall)
stroke(logStrip, ICE, 0.6)
label(logStrip, "Challenges to your team", {
	Name = "Caption",
	Position = UDim2.fromOffset(12, 4),
	Size = UDim2.new(1, -24, 0, 20),
	TextColor3 = DIM,
	TextSize = TextSize.Small,
})
local logLines: { TextLabel } = {}
for index = 1, DuelConfig.LOG_SHOWN do
	logLines[index] = label(logStrip, "", {
		Name = `Line{index}`,
		Position = UDim2.fromOffset(12, 24 + (index - 1) * LOG_LINE_HEIGHT),
		Size = UDim2.new(1, -(DUEL_WIDTH + 32), 0, LOG_LINE_HEIGHT),
		TextColor3 = LIGHT,
		TextSize = TextSize.Caption,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
end

-- 守擂 Claims the Gems for held challenges when there are any; otherwise 雪恥 duels back the newest
-- challenger who beat the player's team. Hidden when there is neither.
local avengeButton = Instance.new("TextButton")
avengeButton.Name = "Avenge"
avengeButton.AutoButtonColor = false
avengeButton.AnchorPoint = Vector2.new(1, 0.5)
avengeButton.Size = UDim2.fromOffset(DUEL_WIDTH, Viewport.TOUCH_MIN)
avengeButton.Position = UDim2.new(1, -10, 0.5, 0)
avengeButton.BackgroundColor3 = Colors.SystemCyanDeep
avengeButton.FontFace = Faces.Action
avengeButton.TextSize = TextSize.Small
avengeButton.TextWrapped = true
avengeButton.TextColor3 = LIGHT
avengeButton.Text = "Avenge"
avengeButton.Visible = false
avengeButton.Parent = logStrip
corner(avengeButton, UITheme.Sizes.CornerRadiusSmall)
MurimFrame.button(avengeButton, { textStroke = true })

-- Rendering --------------------------------------------------------------------------------------------

local function secondsUntil(serverTime: number): number
	return math.max(0, math.ceil(serverTime - Workspace:GetServerTimeNow()))
end

local function canDuel(s: Snapshot, slot: number): boolean
	local rival = s.rivals[slot]
	return s.unlocked
		and rival ~= nil
		and not rival.beaten
		and not s.fighting
		and s.attemptsLeft > 0
		and secondsUntil(s.cooldownEndsAt) <= 0
end

local function canFaceDemon(s: Snapshot): boolean
	return s.unlocked and s.demonReady and not s.fighting and secondsUntil(s.cooldownEndsAt) <= 0
end

local function renderClock()
	local s = snapshot
	if not s then
		demonButton.Text = DuelConfig.DEMON_NAME
		demonButton.BackgroundColor3 = MurimFrame.ROSEWOOD
		demonButton.TextColor3 = DIM
		attemptsValue.Text = "..."
		pointsValue.Text = "..."
		rerollButton.Text = "Seek new rivals"
		rerollButton.TextColor3 = DIM
		return
	end
	local rest = secondsUntil(s.cooldownEndsAt)
	for slot, rivalRow in rivalRows do
		local rival = s.rivals[slot]
		local ready = canDuel(s, slot)
		rivalRow.button.Text = if rival and rival.beaten
			then "Won"
			elseif rival and s.unlocked and not s.fighting and s.attemptsLeft > 0 and rest > 0 then `{rest}s`
			else "Duel"
		rivalRow.button.BackgroundColor3 = if ready then Colors.SystemCyanDeep else MurimFrame.ROSEWOOD
		rivalRow.button.TextColor3 = if ready then LIGHT else DIM
	end
	attemptsValue.Text = if not s.unlocked
		then "Locked"
		elseif s.attemptsLeft > 0 then `{s.attemptsLeft} / {DuelConfig.DAILY_ATTEMPTS}`
		else `0 · back in {formatDuration(s.resetsAt - Workspace:GetServerTimeNow())}`
	pointsValue.Text = `{formatNumber(s.points)} · {DuelConfig.describeRank(s.points)}`
	local wait = secondsUntil(s.rerollEndsAt)
	local canReroll = s.unlocked and not s.fighting and wait <= 0
	rerollButton.Text = if not s.unlocked
		then `Clear story stage {DuelConfig.UNLOCK_STAGE}`
		elseif wait > 0 then `New rivals in {wait}s`
		else "Seek new rivals"
	rerollButton.TextColor3 = if canReroll then LIGHT else DIM
	demonButton.Text = if not s.unlocked
		then DuelConfig.DEMON_NAME
		elseif not s.demonReady then "Demon quiet today"
		elseif not s.fighting and rest > 0 then `{DuelConfig.DEMON_NAME} {rest}s`
		else `{DuelConfig.DEMON_NAME} · {DuelConfig.DEMON_GEMS} Gems`
	local demonReady = canFaceDemon(s)
	demonButton.BackgroundColor3 = if demonReady then Colors.SystemCyanDeep else MurimFrame.ROSEWOOD
	demonButton.TextColor3 = if demonReady then LIGHT else DIM
end

-- The log line the Avenge button duels back: the newest one that can be, or nil.
local function avengeLine(s: Snapshot): number?
	for index, entry in s.log do
		if entry.canAvenge then
			return index
		end
	end
	return nil
end

local function canAvenge(s: Snapshot): boolean
	return s.unlocked and not s.fighting and s.attemptsLeft > 0 and secondsUntil(s.cooldownEndsAt) <= 0
end

local function renderLog()
	local s = snapshot
	local now = Workspace:GetServerTimeNow()
	local holds = if s and s.unlocked then s.holds else 0
	local target = if s and s.unlocked and holds <= 0 then avengeLine(s) else nil
	avengeButton.Visible = holds > 0 or target ~= nil
	if holds > 0 then
		avengeButton.Text = `Claim {holds * DuelConfig.HOLD_GEMS}`
		avengeButton.BackgroundColor3 = Colors.SystemCyanDeep
		avengeButton.TextColor3 = LIGHT
	elseif s and target then
		local ready = canAvenge(s)
		avengeButton.Text = "Avenge"
		avengeButton.BackgroundColor3 = if ready then Colors.SystemCyanDeep else MurimFrame.ROSEWOOD
		avengeButton.TextColor3 = if ready then LIGHT else DIM
	end
	for index, line in logLines do
		local entry = if s then s.log[index] else nil
		if entry then
			line.Text = (if index == target then "> " else "") .. DuelConfig.logLine(entry, now)
			line.TextColor3 = if entry.won then Colors.SystemCyan else ICE
		else
			line.Text = if index > 1
				then ""
				elseif not s then "..."
				elseif s.unlocked then "No one has challenged your team yet."
				else "Locked"
			line.TextColor3 = DIM
		end
	end
end

local function render()
	renderLog()
	local s = snapshot
	for slot, rivalRow in rivalRows do
		local rival = if s then s.rivals[slot] else nil
		if not s or not rival then
			rivalRow.name.Text = `Rival {slot}`
			rivalRow.name.TextColor3 = DIM
			rivalRow.detail.Text = if not s
				then "..."
				elseif s.unlocked then "Seeking a rival..."
				else `Clear story stage {DuelConfig.UNLOCK_STAGE} to open Duels.`
			continue
		end
		rivalRow.name.Text = rival.name
		rivalRow.name.TextColor3 = if rival.beaten then DIM elseif rival.tier >= 3 then ICE else LIGHT
		rivalRow.detail.Text =
			`{DuelConfig.TIER_NAMES[rival.tier]} · Power {formatNumber(rival.power)}\nWin: {DuelConfig.TIER_POINTS[rival.tier]} points · {FestivalConfig.scale(
				Workspace:GetServerTimeNow(),
				"duel",
				{ gems = DuelConfig.TIER_GEMS[rival.tier] }
			).gems} Gems`
	end
	renderClock()
end

local function showSubtitle()
	local s = snapshot
	subtitle.Text = if s and s.power > 0
		then `Your power {formatNumber(s.power)}. Their teams fight without them.`
		else "Challenge teams built by other players."
	subtitle.TextColor3 = DIM
end

local function showNotice(notice: DuelRemotes.Notice)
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
		lastResync = os.clock()
		actionRemote:FireServer(Actions.Refresh)
		render()
	elseif still then
		shade.BackgroundTransparency = 1
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
	end
end

onDuel = function(slot: number)
	local s = snapshot
	if s and canDuel(s, slot) then
		actionRemote:FireServer(Actions.Attempt, slot)
	end
end

avengeButton.Activated:Connect(function()
	local s = snapshot
	if s and s.unlocked and s.holds > 0 then
		actionRemote:FireServer(Actions.ClaimHolds)
		return
	end
	local line = if s then avengeLine(s) else nil
	if s and line and canAvenge(s) then
		actionRemote:FireServer(Actions.Avenge, line, s.log[line].at)
	end
end)

demonButton.Activated:Connect(function()
	local s = snapshot
	if s and canFaceDemon(s) then
		actionRemote:FireServer(Actions.Demon)
	end
end)

rerollButton.Activated:Connect(function()
	local s = snapshot
	if s and s.unlocked and not s.fighting and secondsUntil(s.rerollEndsAt) <= 0 then
		actionRemote:FireServer(Actions.Reroll)
	end
end)

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: DuelRemotes.Notice?)
	local wasFighting = snapshot ~= nil and snapshot.fighting
	snapshot = newSnapshot
	render()
	if newSnapshot.fighting and not wasFighting and isOpen then
		-- The duel is fought in the arena: step aside so it can be watched.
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
