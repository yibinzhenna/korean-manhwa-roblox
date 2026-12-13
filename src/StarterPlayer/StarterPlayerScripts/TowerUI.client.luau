--!strict

-- 萬劍塔 Tower of Ten Thousand Swords: a dock plaque (塔) that opens a dark lacquer board with this week's
-- climb: the floor reached, the next floor's enemy power and reward, the attempt cooldown and the time left
-- until the weekly reset. Display only: the client sends an action name and renders whatever the server
-- syncs back; the floor numbers, the cooldown and the rewards are all decided by the Tower service.
-- Opens when LocalPlayer.ActivePanel == "Tower".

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
local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)
local AgendaConfig = require(ReplicatedStorage.Shared.AgendaConfig)
local FestivalConfig = require(ReplicatedStorage.Shared.FestivalConfig)
local TowerRemotes = require(ReplicatedStorage.Shared.TowerRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Snapshot = TowerRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = TowerRemotes.getRemote(TowerRemotes.ACTION)
local syncRemote = TowerRemotes.getRemote(TowerRemotes.SYNC)

local Colors = UITheme.Colors
local Faces = UITheme.Faces
local TextSize = UITheme.TextSize
local Actions = TowerRemotes.Actions

local PANEL_NAME = "Tower"
local PANEL_TITLE = "Tower of Ten Thousand Swords"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 4
local RESYNC_SECONDS = 5
-- PLACEHOLDERS (art is paused): text glyphs drawn in code stand in for the tower's dock icon and for the
-- board's header art. No images, no asset ids.
local PLACEHOLDER_TOWER_ICON = "塔"
local PLACEHOLDER_TOWER_BANNER = "萬劍塔"
-- 686 for the rows down to Today, plus the Alliance button under them.
local BOARD_SIZE = Vector2.new(460, 686 + Viewport.TOUCH_MIN + 8)
local ROW_HEIGHT = 44
local ROW_GAP = 6
local ROWS_TOP = 112
local TRIAL_HEIGHT = 68
local FESTIVAL_HEIGHT = 46

local CREAM = UITheme.textOn("dark")
local GOLD = UITheme.textOn("dark", "accent")
local DIM = UITheme.textOn("dark", "soft")

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0
local lastResync = 0
-- True while the board is closed because this client started a tower fight.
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

local function formatNumber(value: number): string
	local text = string.format("%d", value)
	local grouped = string.gsub(string.reverse(text), "(%d%d%d)", "%1,")
	return (string.gsub(string.reverse(grouped), "^,", ""))
end

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "TowerUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local toggle = MurimFrame.dockButton(screenGui, playerGui, "Tower", PLACEHOLDER_TOWER_ICON, "Tower")

local shade = Instance.new("TextButton")
shade.Name = "TowerShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Colors.Lacquer
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board = frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), Colors.Lacquer)
board.Name = "TowerBoard"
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

local titleSeal = label(board, PLACEHOLDER_TOWER_BANNER, {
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
InfoTip.attachBeside(closeButton, "Tower")

local rule = frame(board, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 104), Colors.GoldMuted)
rule.BackgroundTransparency = 0.3

-- One "caption ........ value" line on a slightly lighter lacquer strip.
local function row(index: number, caption: string): TextLabel
	local strip = frame(
		board,
		UDim2.new(1, -32, 0, ROW_HEIGHT),
		UDim2.fromOffset(16, ROWS_TOP + (index - 1) * (ROW_HEIGHT + ROW_GAP)),
		Colors.LacquerLight
	)
	strip.Name = `Row{index}`
	corner(strip, UITheme.Sizes.CornerRadiusSmall)
	stroke(strip, Colors.GoldMuted, 0.6)
	label(strip, caption, {
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(0, 132, 1, 0),
		TextColor3 = DIM,
		TextSize = TextSize.Small,
	})
	return label(strip, "", {
		Name = "Value",
		Position = UDim2.fromOffset(148, 0),
		Size = UDim2.new(1, -160, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = CREAM,
		TextSize = TextSize.Body,
		TextWrapped = true,
	})
end

local floorValue = row(1, "Floor this week")
local powerValue = row(2, "Next enemy power")
local rewardValue = row(3, "Next reward")
local cooldownValue = row(4, "Next attempt")
local resetValue = row(5, "Week resets in")
floorValue.TextColor3 = GOLD
rewardValue.TextSize = TextSize.Caption

-- This week's trial (TowerConfig.weekTrial): its name and what it does to every floor's enemies.
local TRIAL_TOP = ROWS_TOP + 5 * (ROW_HEIGHT + ROW_GAP)
local trialStrip =
	frame(board, UDim2.new(1, -32, 0, TRIAL_HEIGHT), UDim2.fromOffset(16, TRIAL_TOP), Colors.LacquerLight)
trialStrip.Name = "Trial"
corner(trialStrip, UITheme.Sizes.CornerRadiusSmall)
stroke(trialStrip, Colors.GoldMuted, 0.6)
local trialName = label(trialStrip, "", {
	Name = "TrialName",
	Position = UDim2.fromOffset(12, 4),
	Size = UDim2.new(1, -24, 0, 22),
	TextColor3 = GOLD,
	TextSize = TextSize.Small,
})
local trialText = label(trialStrip, "", {
	Name = "TrialText",
	Position = UDim2.fromOffset(12, 26),
	Size = UDim2.new(1, -24, 0, 38),
	TextColor3 = CREAM,
	TextSize = TextSize.Caption,
	TextWrapped = true,
	TextYAlignment = Enum.TextYAlignment.Top,
})

-- The weekend festival (FestivalConfig): which mode pays more, and when it starts or ends.
local FESTIVAL_TOP = TRIAL_TOP + TRIAL_HEIGHT + 8
local festivalStrip =
	frame(board, UDim2.new(1, -32, 0, FESTIVAL_HEIGHT), UDim2.fromOffset(16, FESTIVAL_TOP), Colors.LacquerLight)
festivalStrip.Name = "Festival"
corner(festivalStrip, UITheme.Sizes.CornerRadiusSmall)
stroke(festivalStrip, Colors.GoldMuted, 0.6)
local festivalName = label(festivalStrip, "", {
	Name = "FestivalName",
	Position = UDim2.fromOffset(12, 3),
	Size = UDim2.new(1, -24, 0, 20),
	TextColor3 = GOLD,
	TextSize = TextSize.Small,
})
local festivalText = label(festivalStrip, "", {
	Name = "FestivalText",
	Position = UDim2.fromOffset(12, 23),
	Size = UDim2.new(1, -24, 0, 20),
	TextColor3 = CREAM,
	TextSize = TextSize.Caption,
})

local ATTEMPT_TOP = FESTIVAL_TOP + FESTIVAL_HEIGHT + 8
local attemptButton = Instance.new("TextButton")
attemptButton.Name = "Attempt"
attemptButton.AutoButtonColor = false
attemptButton.Size = UDim2.new(1, -32, 0, Viewport.TOUCH_MIN)
attemptButton.Position = UDim2.fromOffset(16, ATTEMPT_TOP)
attemptButton.BackgroundColor3 = Colors.Cinnabar
attemptButton.FontFace = Faces.Button
attemptButton.TextSize = TextSize.Button
attemptButton.TextColor3 = CREAM
attemptButton.Text = "Climb"
attemptButton.Parent = board
corner(attemptButton, UITheme.Sizes.CornerRadiusSmall)
MurimFrame.button(attemptButton, { textStroke = true })

-- 輕功 Swift Ascent: shares the Climb row while one is on offer (TowerConfig.sweepTarget); hidden otherwise.
local SWEEP_SHARE = 0.42
local sweepButton = Instance.new("TextButton")
sweepButton.Name = "Sweep"
sweepButton.AutoButtonColor = false
sweepButton.Size = UDim2.new(SWEEP_SHARE, -20, 0, Viewport.TOUCH_MIN)
sweepButton.Position = UDim2.new(1 - SWEEP_SHARE, 4, 0, ATTEMPT_TOP)
sweepButton.BackgroundColor3 = Colors.LacquerLight
sweepButton.FontFace = Faces.Button
sweepButton.TextSize = TextSize.Small
sweepButton.TextColor3 = GOLD
sweepButton.Text = "Swift Ascent"
sweepButton.Visible = false
sweepButton.Parent = board
corner(sweepButton, UITheme.Sizes.CornerRadiusSmall)
stroke(sweepButton, Colors.Gold, 0.2)

-- Opens the 英雄榜 Rankings panel (RankingsUI), which has this week's Tower board.
local rankingsButton = Instance.new("TextButton")
rankingsButton.Name = "Rankings"
rankingsButton.AutoButtonColor = false
rankingsButton.Size = UDim2.new(1 / 4, -14, 0, Viewport.TOUCH_MIN)
rankingsButton.Position = UDim2.fromOffset(16, ATTEMPT_TOP + Viewport.TOUCH_MIN + 8)
rankingsButton.BackgroundColor3 = Colors.LacquerLight
rankingsButton.FontFace = Faces.Button
rankingsButton.TextSize = TextSize.Small
rankingsButton.TextColor3 = CREAM
rankingsButton.Text = "Rankings"
rankingsButton.Parent = board
corner(rankingsButton, UITheme.Sizes.CornerRadiusSmall)
stroke(rankingsButton, Colors.GoldMuted, 0.4)
PanelRouter.opener(rankingsButton, "Rankings")

-- Opens the 群雄戰 Boss Rush panel (BossRushUI), the daily gauntlet.
local rushButton = Instance.new("TextButton")
rushButton.Name = "BossRush"
rushButton.AutoButtonColor = false
rushButton.Size = UDim2.new(1 / 4, -14, 0, Viewport.TOUCH_MIN)
rushButton.Position = UDim2.new(1 / 4, 8, 0, ATTEMPT_TOP + Viewport.TOUCH_MIN + 8)
rushButton.BackgroundColor3 = Colors.LacquerLight
rushButton.FontFace = Faces.Button
rushButton.TextSize = TextSize.Small
rushButton.TextColor3 = CREAM
rushButton.Text = "Boss Rush"
rushButton.Parent = board
corner(rushButton, UITheme.Sizes.CornerRadiusSmall)
stroke(rushButton, Colors.GoldMuted, 0.4)
PanelRouter.opener(rushButton, "BossRush")

-- Opens the 論劍 Duels panel (DuelUI), fights against other players' teams.
local duelButton = Instance.new("TextButton")
duelButton.Name = "Duels"
duelButton.AutoButtonColor = false
duelButton.Size = UDim2.new(1 / 4, -14, 0, Viewport.TOUCH_MIN)
duelButton.Position = UDim2.new(2 / 4, 0, 0, ATTEMPT_TOP + Viewport.TOUCH_MIN + 8)
duelButton.BackgroundColor3 = Colors.LacquerLight
duelButton.FontFace = Faces.Button
duelButton.TextSize = TextSize.Small
duelButton.TextColor3 = CREAM
duelButton.Text = "Duels"
duelButton.Parent = board
corner(duelButton, UITheme.Sizes.CornerRadiusSmall)
stroke(duelButton, Colors.GoldMuted, 0.4)
PanelRouter.opener(duelButton, "Duels")

-- Opens the 功績 Feats panel (FeatUI), the long-term goals.
local featButton = Instance.new("TextButton")
featButton.Name = "Feats"
featButton.AutoButtonColor = false
featButton.Size = UDim2.new(1 / 4, -14, 0, Viewport.TOUCH_MIN)
featButton.Position = UDim2.new(3 / 4, -8, 0, ATTEMPT_TOP + Viewport.TOUCH_MIN + 8)
featButton.BackgroundColor3 = Colors.LacquerLight
featButton.FontFace = Faces.Button
featButton.TextSize = TextSize.Small
featButton.TextColor3 = CREAM
featButton.Text = "Feats"
featButton.Parent = board
corner(featButton, UITheme.Sizes.CornerRadiusSmall)
stroke(featButton, Colors.GoldMuted, 0.4)
PanelRouter.opener(featButton, "Feats")

-- Opens the 伏魔 Demon Raid panel (RaidUI), the weekly damage race.
local raidButton = Instance.new("TextButton")
raidButton.Name = "Raid"
raidButton.AutoButtonColor = false
raidButton.Size = UDim2.new(1 / 3, -16, 0, Viewport.TOUCH_MIN)
raidButton.Position = UDim2.fromOffset(16, ATTEMPT_TOP + 2 * (Viewport.TOUCH_MIN + 8))
raidButton.BackgroundColor3 = Colors.LacquerLight
raidButton.FontFace = Faces.Button
raidButton.TextSize = TextSize.Small
raidButton.TextColor3 = CREAM
raidButton.Text = "Demon Raid"
raidButton.Parent = board
corner(raidButton, UITheme.Sizes.CornerRadiusSmall)
stroke(raidButton, Colors.GoldMuted, 0.4)
PanelRouter.opener(raidButton, "Raid")

-- Opens the 秘境 Secret Realm panel (RealmUI), the relic run.
local realmButton = Instance.new("TextButton")
realmButton.Name = "Realm"
realmButton.AutoButtonColor = false
realmButton.Size = UDim2.new(1 / 3, -16, 0, Viewport.TOUCH_MIN)
realmButton.Position = UDim2.new(1 / 3, 8, 0, ATTEMPT_TOP + 2 * (Viewport.TOUCH_MIN + 8))
realmButton.BackgroundColor3 = Colors.LacquerLight
realmButton.FontFace = Faces.Button
realmButton.TextSize = TextSize.Small
realmButton.TextColor3 = CREAM
realmButton.Text = "Secret Realm"
realmButton.Parent = board
corner(realmButton, UITheme.Sizes.CornerRadiusSmall)
stroke(realmButton, Colors.GoldMuted, 0.4)
PanelRouter.opener(realmButton, "Realm")

-- Opens the 同盟 Alliance panel (AllianceUI), the guild with a shared weekly goal.
local allianceButton = Instance.new("TextButton")
allianceButton.Name = "Alliance"
allianceButton.AutoButtonColor = false
allianceButton.Size = UDim2.new(1 / 2, -20, 0, Viewport.TOUCH_MIN)
allianceButton.Position = UDim2.fromOffset(16, ATTEMPT_TOP + 3 * (Viewport.TOUCH_MIN + 8))
allianceButton.BackgroundColor3 = Colors.LacquerLight
allianceButton.FontFace = Faces.Button
allianceButton.TextSize = TextSize.Small
allianceButton.TextColor3 = CREAM
allianceButton.Text = "Alliance"
allianceButton.Parent = board
corner(allianceButton, UITheme.Sizes.CornerRadiusSmall)
stroke(allianceButton, Colors.GoldMuted, 0.4)
PanelRouter.opener(allianceButton, "Alliance")

-- Opens the 門派試煉 Sect Trials panel (SectTrialUI), the four sect climbs.
local trialButton = Instance.new("TextButton")
trialButton.Name = "SectTrials"
trialButton.AutoButtonColor = false
trialButton.Size = UDim2.new(1 / 2, -20, 0, Viewport.TOUCH_MIN)
trialButton.Position = UDim2.new(1 / 2, 4, 0, ATTEMPT_TOP + 3 * (Viewport.TOUCH_MIN + 8))
trialButton.BackgroundColor3 = Colors.LacquerLight
trialButton.FontFace = Faces.Button
trialButton.TextSize = TextSize.Small
trialButton.TextColor3 = CREAM
trialButton.Text = "Sect Trials"
trialButton.Parent = board
corner(trialButton, UITheme.Sizes.CornerRadiusSmall)
stroke(trialButton, Colors.GoldMuted, 0.4)
PanelRouter.opener(trialButton, "SectTrials")

-- Opens the 日程 Today panel (AgendaUI): what is left to do and to claim across the modes. AgendaUI
-- publishes how many of its rows are alerting; the count shows here and lights a dot on the Tower plaque.
local agendaButton = Instance.new("TextButton")
agendaButton.Name = "Agenda"
agendaButton.AutoButtonColor = false
agendaButton.Size = UDim2.new(1 / 3, -16, 0, Viewport.TOUCH_MIN)
agendaButton.Position = UDim2.new(2 / 3, 0, 0, ATTEMPT_TOP + 2 * (Viewport.TOUCH_MIN + 8))
agendaButton.BackgroundColor3 = Colors.LacquerLight
agendaButton.FontFace = Faces.Button
agendaButton.TextSize = TextSize.Small
agendaButton.TextColor3 = CREAM
agendaButton.Text = "Today"
agendaButton.Parent = board
corner(agendaButton, UITheme.Sizes.CornerRadiusSmall)
stroke(agendaButton, Colors.GoldMuted, 0.4)
PanelRouter.opener(agendaButton, AgendaConfig.PANEL_NAME)

local agendaDot = frame(toggle, UDim2.fromOffset(12, 12), UDim2.new(1, -2, 0, 2), Colors.Gold)
agendaDot.Name = "AgendaDot"
agendaDot.AnchorPoint = Vector2.new(0.5, 0.5)
agendaDot.Visible = false
agendaDot.ZIndex = 4
corner(agendaDot, 6)
stroke(agendaDot, Colors.Cinnabar, 0, 2)

local function renderAgenda()
	local alerts = player:GetAttribute(AgendaConfig.ALERT_ATTRIBUTE)
	local count = if type(alerts) == "number" then alerts else 0
	agendaDot.Visible = count > 0
	agendaButton.Text = if count > 0 then `Today ({count})` else "Today"
	agendaButton.TextColor3 = if count > 0 then GOLD else CREAM
end
player:GetAttributeChangedSignal(AgendaConfig.ALERT_ATTRIBUTE):Connect(renderAgenda)
renderAgenda()

-- Rendering --------------------------------------------------------------------------------------------

local function cooldownLeft(s: Snapshot): number
	return math.max(0, math.ceil(s.cooldownEndsAt - Workspace:GetServerTimeNow()))
end

local function setAttempt(text: string, ready: boolean)
	attemptButton.Text = text
	attemptButton.BackgroundColor3 = if ready then Colors.Cinnabar else Colors.LacquerHover
	attemptButton.TextColor3 = if ready then CREAM else DIM
end

local function renderFestival()
	local now = Workspace:GetServerTimeNow()
	local running = FestivalConfig.active(now)
	local festival = running or FestivalConfig.ofWeek(now)
	if running then
		festivalName.Text = `{festival.name} · ends in {formatDuration(FestivalConfig.endTime(now) - now)}`
		festivalName.TextColor3 = GOLD
	else
		festivalName.Text = `{festival.name} · starts in {formatDuration(FestivalConfig.startTime(now) - now)}`
		festivalName.TextColor3 = DIM
	end
	festivalText.Text = festival.text
end

local function renderClock()
	renderFestival()
	local s = snapshot
	if not s then
		cooldownValue.Text = "..."
		resetValue.Text = "..."
		setAttempt("Climb", false)
		return
	end
	local wait = cooldownLeft(s)
	resetValue.Text = formatDuration(s.resetsAt - Workspace:GetServerTimeNow())
	if not s.nextFloor then
		cooldownValue.Text = "Summit reached"
		setAttempt("Summit reached", false)
	elseif s.fighting then
		cooldownValue.Text = "Fighting"
		setAttempt("Fighting...", false)
	elseif wait > 0 then
		cooldownValue.Text = `in {wait}s`
		setAttempt(`Rest {wait}s`, false)
	else
		cooldownValue.Text = "Ready"
		setAttempt(`Climb to Floor {s.nextFloor}`, true)
	end
end

local function render()
	local s = snapshot
	if not s then
		floorValue.Text = "..."
		powerValue.Text = "..."
		rewardValue.Text = "..."
		trialName.Text = "This week's trial"
		trialText.Text = "..."
		sweepButton.Visible = false
		renderClock()
		return
	end
	floorValue.Text = `{s.highestFloorThisWeek} / {TowerConfig.FLOOR_COUNT}`
	local sweepFloor = s.sweepFloor
	sweepButton.Visible = sweepFloor ~= nil
	attemptButton.Size = if sweepFloor
		then UDim2.new(1 - SWEEP_SHARE, -20, 0, Viewport.TOUCH_MIN)
		else UDim2.new(1, -32, 0, Viewport.TOUCH_MIN)
	if sweepFloor then
		sweepButton.Text = `Swift Ascent to {sweepFloor}`
	end
	local trial = TowerConfig.weekTrial(s.weekId)
	trialName.Text = `This week's trial: {trial.name}`
	trialText.Text = trial.text
	local nextFloor = s.nextFloor
	if nextFloor then
		powerValue.Text = `Floor {nextFloor}: {formatNumber(TowerConfig.weekEnemy(nextFloor, s.weekId).power)}`
		rewardValue.Text = TowerConfig.formatReward(
			FestivalConfig.scale(Workspace:GetServerTimeNow(), "tower", TowerConfig.floorReward(nextFloor))
		)
	else
		powerValue.Text = "None left this week"
		rewardValue.Text = "None left this week"
	end
	renderClock()
end

local function showSubtitle()
	subtitle.Text = "One floor at a time. The climb starts over every Monday."
	subtitle.TextColor3 = DIM
end

local function showNotice(notice: TowerRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	subtitle.Text = notice.message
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
	if s and s.nextFloor and not s.fighting and cooldownLeft(s) <= 0 then
		actionRemote:FireServer(Actions.Attempt)
	end
end)

sweepButton.Activated:Connect(function()
	local s = snapshot
	if s and s.sweepFloor and not s.fighting then
		actionRemote:FireServer(Actions.Sweep)
	end
end)

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: TowerRemotes.Notice?)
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
actionRemote:FireServer(Actions.Refresh)
