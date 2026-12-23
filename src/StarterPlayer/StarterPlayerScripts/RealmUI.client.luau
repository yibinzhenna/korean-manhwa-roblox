--!strict

-- 秘境 Secret Realm: a dark lacquer board with the next floor's guardian, its power and reward, the relics
-- held, the three relics offered after a cleared floor, the attempt cooldown and the time left until the
-- realm resets. Opened from the Tower board. Display only: the client sends an action name (and, for a
-- relic, which of the three) and renders whatever the server syncs back; the floors, the offers, the
-- cooldown and the rewards are all decided by the Secret Realm service.
-- Opens when LocalPlayer.ActivePanel == "Realm".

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
local RealmConfig = require(ReplicatedStorage.Shared.RealmConfig)
local RealmRemotes = require(ReplicatedStorage.Shared.RealmRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Snapshot = RealmRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = RealmRemotes.getRemote(RealmRemotes.ACTION)
local syncRemote = RealmRemotes.getRemote(RealmRemotes.SYNC)

local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces
local BodyFace = Font.fromEnum(Enum.Font.Gotham)
local TextSize = UITheme.TextSize
local Actions = RealmRemotes.Actions

local PANEL_NAME = RealmRemotes.PANEL_NAME
local PANEL_TITLE = "Secret Realm"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 4
local RESYNC_SECONDS = 5
-- PLACEHOLDER (art is paused): a text glyph drawn in code stands in for the board's header art. No images,
-- no asset ids.
local PLACEHOLDER_REALM_BANNER = "SR"
local BOARD_SIZE = Vector2.new(460, 592)
local ROW_HEIGHT = 44
local ROW_GAP = 6
local ROWS_TOP = 112
local FLOOR_HEIGHT = 72
local RELIC_HEIGHT = Viewport.TOUCH_MIN + 8

local LIGHT = Colors.TextLight
local ICE = MurimFrame.BRASS_DARK
local DIM = Colors.TextLightMuted

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0
local lastResync = 0
-- True while the board is closed because this client started a realm fight.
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
screenGui.Name = "RealmUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = Instance.new("TextButton")
shade.Name = "RealmShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = MurimFrame.PAPER_BOTTOM
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board =
	frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), MurimFrame.PAPER_BOTTOM)
board.Name = "RealmBoard"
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

local titleSeal = label(board, PLACEHOLDER_REALM_BANNER, {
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
InfoTip.attachBeside(closeButton, "Realm")

local rule = frame(board, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 104), ICE)
rule.BackgroundTransparency = 0.3

-- The next floor: "Floor 4 of 9 · <guardian>" with its state on the right, its power and reward underneath.
local floorStrip = frame(board, UDim2.new(1, -32, 0, FLOOR_HEIGHT), UDim2.fromOffset(16, ROWS_TOP), MurimFrame.ROSEWOOD)
floorStrip.Name = "Floor"
corner(floorStrip, UITheme.Sizes.CornerRadiusSmall)
stroke(floorStrip, ICE, 0.6)
local floorName = label(floorStrip, "", {
	Name = "Guardian",
	Position = UDim2.fromOffset(12, 6),
	Size = UDim2.new(1, -112, 0, 22),
	TextSize = TextSize.Body,
})
local floorState = label(floorStrip, "", {
	Name = "State",
	Position = UDim2.new(1, -96, 0, 6),
	Size = UDim2.fromOffset(84, 22),
	TextXAlignment = Enum.TextXAlignment.Right,
	TextSize = TextSize.Small,
})
local floorDetail = label(floorStrip, "", {
	Name = "Detail",
	Position = UDim2.fromOffset(12, 30),
	Size = UDim2.new(1, -24, 0, 38),
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
	TextWrapped = true,
	TextYAlignment = Enum.TextYAlignment.Top,
})

-- The relics offered after a cleared floor: one button each, lit only while a choice is waiting.
local RELICS_TOP = ROWS_TOP + FLOOR_HEIGHT + ROW_GAP
local relicCaption = label(board, "", {
	Name = "RelicCaption",
	TextWrapped = true,
	Position = UDim2.fromOffset(20, RELICS_TOP),
	Size = UDim2.new(1, -40, 0, 20),
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
})
local relicButtons: { TextButton } = {}
for index = 1, RealmConfig.OFFER_COUNT do
	local button = Instance.new("TextButton")
	button.Name = `Relic{index}`
	button.AutoButtonColor = false
	button.Size = UDim2.new(1, -32, 0, RELIC_HEIGHT)
	button.Position = UDim2.fromOffset(16, RELICS_TOP + 24 + (index - 1) * (RELIC_HEIGHT + ROW_GAP))
	button.BackgroundColor3 = MurimFrame.ROSEWOOD
	button.FontFace = Faces.Action
	button.TextSize = TextSize.Small
	button.TextColor3 = DIM
	button.TextWrapped = true
	button.Text = ""
	button.Parent = board
	corner(button, UITheme.Sizes.CornerRadiusSmall)
	stroke(button, ICE, 0.4)
	relicButtons[index] = button
end

local INFO_TOP = RELICS_TOP + 24 + RealmConfig.OFFER_COUNT * (RELIC_HEIGHT + ROW_GAP)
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

local boostValue = row(1, "Relics held")
local cooldownValue = row(2, "Next attempt")
local resetValue = row(3, "Realm resets in")

local attemptButton = Instance.new("TextButton")
attemptButton.Name = "Attempt"
attemptButton.AutoButtonColor = false
attemptButton.Size = UDim2.new(1, -32, 0, Viewport.TOUCH_MIN)
attemptButton.Position = UDim2.fromOffset(16, INFO_TOP + 3 * (ROW_HEIGHT + ROW_GAP) + 8)
attemptButton.BackgroundColor3 = Colors.SystemCyanDeep
attemptButton.FontFace = Faces.Action
attemptButton.TextSize = TextSize.Button
attemptButton.TextColor3 = LIGHT
attemptButton.Text = "Enter"
attemptButton.Parent = board
corner(attemptButton, UITheme.Sizes.CornerRadiusSmall)
MurimFrame.button(attemptButton, { textStroke = true })

-- Rendering --------------------------------------------------------------------------------------------

local function cooldownLeft(s: Snapshot): number
	return math.max(0, math.ceil(s.cooldownEndsAt - Workspace:GetServerTimeNow()))
end

local function nextFloor(s: Snapshot): number?
	if not RealmConfig.isUnlocked(s.highestStage) or s.cleared >= RealmConfig.FLOOR_COUNT then
		return nil
	end
	return s.cleared + 1
end

-- The floor whose relics wait to be picked, if any.
local function pendingChoice(s: Snapshot): number?
	if not RealmConfig.isUnlocked(s.highestStage) then
		return nil
	end
	return RealmConfig.pendingChoice({ periodId = s.periodId, cleared = s.cleared, relics = s.relics })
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
		setAttempt("Enter", false)
		return
	end
	local wait = cooldownLeft(s)
	local floor = nextFloor(s)
	resetValue.Text = formatDuration(s.resetsAt - Workspace:GetServerTimeNow())
	if not RealmConfig.isUnlocked(s.highestStage) then
		cooldownValue.Text = "Locked"
		setAttempt(`Clear story stage {RealmConfig.UNLOCK_STAGE}`, false)
	elseif not floor then
		cooldownValue.Text = "Realm conquered"
		setAttempt("Realm conquered", false)
	elseif s.fighting then
		cooldownValue.Text = "Fighting"
		setAttempt("Fighting...", false)
	elseif pendingChoice(s) then
		cooldownValue.Text = "Pick a relic"
		setAttempt("Pick a relic first", false)
	elseif wait > 0 then
		cooldownValue.Text = `in {wait}s`
		setAttempt(`Rest {wait}s`, false)
	else
		cooldownValue.Text = "Ready"
		setAttempt(`Fight floor {floor}`, true)
	end
end

local function renderRelics(s: Snapshot?)
	local choice = if s then pendingChoice(s) else nil
	local offers = if s and choice then RealmConfig.offers(s.periodId, choice, player.UserId) else nil
	relicCaption.Text = if offers
		then `Floor {choice} cleared: pick one relic for the rest of the run`
		else "Clear a floor to be offered three relics"
	relicCaption.TextColor3 = if offers then ICE else DIM
	for index, button in relicButtons do
		local relic = if offers then offers[index] else nil
		button.Text = if relic then `{relic.name}\n{RealmConfig.describeRelic(relic)}` else "-"
		button.BackgroundColor3 = if relic then Colors.SystemCyanDeep else MurimFrame.ROSEWOOD
		button.TextColor3 = if relic then LIGHT else DIM
	end
end

local function render()
	local s = snapshot
	renderRelics(s)
	boostValue.Text = if s then RealmConfig.describeBoost(s.relics) else "..."
	if not s or not RealmConfig.isUnlocked(s.highestStage) then
		floorName.Text = "Floor 1"
		floorName.TextColor3 = DIM
		floorState.Text = if s then "Locked" else "..."
		floorState.TextColor3 = DIM
		floorDetail.Text = if s then `Clear story stage {RealmConfig.UNLOCK_STAGE} to open the Secret Realm.` else "..."
	else
		local index = nextFloor(s)
		local floor = RealmConfig.getFloor(index or RealmConfig.FLOOR_COUNT, s.highestStage)
		floorName.Text = `Floor {floor.floor} of {RealmConfig.FLOOR_COUNT} · {floor.bossName}{if floor.weakness
			then ` · {floor.weakness}`
			else ""}`
		floorName.TextColor3 = if index then LIGHT else DIM
		floorState.Text = if index then "Next" else "Won"
		floorState.TextColor3 = if index then ICE else Colors.SystemCyan
		floorDetail.Text = `Power {formatNumber(floor.power)}\nWin: {RealmConfig.formatReward(floor.reward)}`
	end
	renderClock()
end

local function showSubtitle()
	subtitle.Text = "Nine floors of old foes. Pick a relic after each to grow stronger."
	subtitle.TextColor3 = DIM
end

local function showNotice(notice: RealmRemotes.Notice)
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

attemptButton.Activated:Connect(function()
	local s = snapshot
	if s and nextFloor(s) and not pendingChoice(s) and not s.fighting and cooldownLeft(s) <= 0 then
		actionRemote:FireServer(Actions.Attempt)
	end
end)

for index, button in relicButtons do
	button.Activated:Connect(function()
		local s = snapshot
		if s and pendingChoice(s) and not s.fighting then
			actionRemote:FireServer(Actions.Choose, index)
		end
	end)
end

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: RealmRemotes.Notice?)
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
	relicCaption.Position = UDim2.fromOffset(20, RELICS_TOP - (if narrow then 6 else 0))
	relicCaption.Size = UDim2.new(1, -40, 0, if narrow then 30 else 20)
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
