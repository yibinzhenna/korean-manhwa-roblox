--!strict

-- 門派試煉 Sect Trials: a dark lacquer board with one strip per sect trial (the next floor, its power and
-- reward, the wins left today and a Fight button), the attempt cooldown and the time left until the daily
-- wins come back. Opened from the Tower board. Display only: the client sends an action name and a trial id
-- and renders whatever the server syncs back; the floors, the daily limit, the cooldown and the rewards are
-- all decided by the Sect Trial service.
-- Opens when LocalPlayer.ActivePanel == "SectTrials".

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
local SectTrialConfig = require(ReplicatedStorage.Shared.SectTrialConfig)
local SectTrialRemotes = require(ReplicatedStorage.Shared.SectTrialRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Snapshot = SectTrialRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = SectTrialRemotes.getRemote(SectTrialRemotes.ACTION)
local syncRemote = SectTrialRemotes.getRemote(SectTrialRemotes.SYNC)

local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces
local BodyFace = Font.fromEnum(Enum.Font.Gotham)
local TextSize = UITheme.TextSize
local Actions = SectTrialRemotes.Actions

local PANEL_NAME = SectTrialRemotes.PANEL_NAME
local PANEL_TITLE = "Faction Trials"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 4
local RESYNC_SECONDS = 5
-- PLACEHOLDER (art is paused): a text glyph drawn in code stands in for the board's header art. No images,
-- no asset ids.
local PLACEHOLDER_TRIAL_BANNER = "TR"
local BOARD_SIZE = Vector2.new(460, 588)
local ROW_HEIGHT = 44
local ROW_GAP = 6
local ROWS_TOP = 112
local TRIAL_HEIGHT = 84
local FIGHT_WIDTH = 96

local LIGHT = Colors.TextLight
local ICE = MurimFrame.BRASS_DARK
local DIM = Colors.TextLightMuted

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0
local lastResync = 0
-- True while the board is closed because this client started a trial fight.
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
screenGui.Name = "SectTrialUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = Instance.new("TextButton")
shade.Name = "SectTrialShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = MurimFrame.PAPER_BOTTOM
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board =
	frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), MurimFrame.PAPER_BOTTOM)
board.Name = "SectTrialBoard"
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

local titleSeal = label(board, PLACEHOLDER_TRIAL_BANNER, {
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
InfoTip.attachBeside(closeButton, "SectTrials")

local rule = frame(board, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 104), ICE)
rule.BackgroundTransparency = 0.3

-- One strip per trial: "華 Mount Hua · Floor 7 of 40" with the wins left today on the right, the floor's
-- power and reward underneath and a Fight button.
type Strip = { name: TextLabel, state: TextLabel, detail: TextLabel, button: TextButton }
local strips: { [string]: Strip } = {}
for index, trial in SectTrialConfig.Trials do
	local strip = frame(
		board,
		UDim2.new(1, -32, 0, TRIAL_HEIGHT),
		UDim2.fromOffset(16, ROWS_TOP + (index - 1) * (TRIAL_HEIGHT + ROW_GAP)),
		MurimFrame.ROSEWOOD
	)
	strip.Name = `Trial{trial.id}`
	corner(strip, UITheme.Sizes.CornerRadiusSmall)
	stroke(strip, ICE, 0.6)
	local name = label(strip, "", {
		Name = "Floor",
		Position = UDim2.fromOffset(12, 6),
		Size = UDim2.new(1, -24 - 110, 0, 22),
		TextSize = TextSize.Body,
	})
	local state = label(strip, "", {
		Name = "State",
		Position = UDim2.new(1, -122, 0, 6),
		Size = UDim2.fromOffset(110, 22),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextSize = TextSize.Small,
	})
	local detail = label(strip, "", {
		Name = "Detail",
		Position = UDim2.fromOffset(12, 32),
		Size = UDim2.new(1, -24 - FIGHT_WIDTH - 8, 0, 46),
		TextColor3 = DIM,
		TextSize = TextSize.Caption,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
	})
	local button = Instance.new("TextButton")
	button.Name = "Fight"
	button.AutoButtonColor = false
	button.Size = UDim2.fromOffset(FIGHT_WIDTH, Viewport.TOUCH_MIN)
	button.Position = UDim2.new(1, -FIGHT_WIDTH - 8, 0, 32)
	button.BackgroundColor3 = MurimFrame.ROSEWOOD
	button.FontFace = Faces.Action
	button.TextSize = TextSize.Small
	button.TextColor3 = DIM
	button.Text = "Fight"
	button.Parent = strip
	corner(button, UITheme.Sizes.CornerRadiusSmall)
	stroke(button, ICE, 0.4)
	strips[trial.id] = { name = name, state = state, detail = detail, button = button }
end

local INFO_TOP = ROWS_TOP + #SectTrialConfig.Trials * (TRIAL_HEIGHT + ROW_GAP)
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
local resetValue = row(2, "Daily wins return in")

-- Rendering --------------------------------------------------------------------------------------------

local function cooldownLeft(s: Snapshot): number
	return math.max(0, math.ceil(s.cooldownEndsAt - Workspace:GetServerTimeNow()))
end

local function whole(value: unknown): number
	return if type(value) == "number" and value == value then math.max(0, math.floor(value)) else 0
end

-- The next floor of the trial, or nil when it is locked or conquered.
local function nextFloor(s: Snapshot, trialId: string): number?
	local cleared = whole(s.cleared[trialId])
	if not SectTrialConfig.isUnlocked(s.highestStage) or cleared >= SectTrialConfig.FLOOR_COUNT then
		return nil
	end
	return cleared + 1
end

local function winsLeft(s: Snapshot, trialId: string): number
	return math.max(0, SectTrialConfig.DAILY_WINS - whole(s.wins[trialId]))
end

local function canFight(s: Snapshot, trialId: string): boolean
	return nextFloor(s, trialId) ~= nil and winsLeft(s, trialId) > 0 and not s.fighting and cooldownLeft(s) <= 0
end

local function renderClock()
	local s = snapshot
	for _, trial in SectTrialConfig.Trials do
		local strip = strips[trial.id]
		local ready = s ~= nil and canFight(s, trial.id)
		local wait = if s then cooldownLeft(s) else 0
		strip.button.Text = if s and s.fighting
			then "Fighting"
			elseif s and wait > 0 and nextFloor(s, trial.id) and winsLeft(s, trial.id) > 0 then `Rest {wait}s`
			else "Fight"
		strip.button.BackgroundColor3 = if ready then Colors.SystemCyanDeep else MurimFrame.ROSEWOOD
		strip.button.TextColor3 = if ready then LIGHT else DIM
	end
	if not s then
		cooldownValue.Text = "..."
		resetValue.Text = "..."
		return
	end
	local wait = cooldownLeft(s)
	resetValue.Text = formatDuration(s.resetsAt - Workspace:GetServerTimeNow())
	cooldownValue.Text = if not SectTrialConfig.isUnlocked(s.highestStage)
		then "Locked"
		elseif s.fighting then "Fighting"
		elseif wait > 0 then `in {wait}s`
		else "Ready"
end

local function render()
	local s = snapshot
	local unlocked = s ~= nil and SectTrialConfig.isUnlocked(s.highestStage)
	for _, trial in SectTrialConfig.Trials do
		local strip = strips[trial.id]
		if not s or not unlocked then
			strip.name.Text = trial.name
			strip.name.TextColor3 = DIM
			strip.state.Text = if s then "Locked" else "..."
			strip.state.TextColor3 = DIM
			strip.detail.Text = if s then `Clear story stage {SectTrialConfig.UNLOCK_STAGE} to open.` else "..."
			continue
		end
		local index = nextFloor(s, trial.id)
		local left = winsLeft(s, trial.id)
		local floor = SectTrialConfig.getFloor(index or SectTrialConfig.FLOOR_COUNT)
		strip.name.Text = `{trial.name} · Floor {floor.floor} of {SectTrialConfig.FLOOR_COUNT}`
		strip.name.TextColor3 = if index then LIGHT else DIM
		strip.state.Text = if not index then "Conquered" elseif left > 0 then `{left} left today` else "Done today"
		strip.state.TextColor3 = if not index then Colors.SystemCyan elseif left > 0 then ICE else DIM
		strip.detail.Text = if index
			then `Power {formatNumber(floor.power)}\nWin: {SectTrialConfig.formatReward(floor.reward)}`
			else `All {SectTrialConfig.FLOOR_COUNT} floors are won.`
	end
	renderClock()
end

local function showSubtitle()
	subtitle.Text = "Match the trial’s faction for full power. Other heroes fight at half strength."
	subtitle.TextColor3 = DIM
end

local function showNotice(notice: SectTrialRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	subtitle.Text = notice.message:gsub("Sect Trials", PANEL_TITLE)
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

for _, trial in SectTrialConfig.Trials do
	strips[trial.id].button.Activated:Connect(function()
		local s = snapshot
		if s and canFight(s, trial.id) then
			actionRemote:FireServer(Actions.Attempt, trial.id)
		end
	end)
end

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: SectTrialRemotes.Notice?)
	local wasFighting = snapshot ~= nil and snapshot.fighting
	snapshot = newSnapshot
	render()
	if newSnapshot.fighting and not wasFighting and isOpen then
		-- The floor is fought in the arena: step aside so it can be watched.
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
