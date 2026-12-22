--!strict

-- 伏魔 Demon Raid: a dark lacquer board with the raid boss, this week's damage, the raids left today and
-- the time left until the weekly ranking starts over. Opened from the Tower board. Display only: the client
-- sends an action name and renders whatever the server syncs back; the boss, the damage and the rewards are
-- all decided by the Raid service.
-- Opens when LocalPlayer.ActivePanel == "Raid".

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
local RaidConfig = require(ReplicatedStorage.Shared.RaidConfig)
local RaidRemotes = require(ReplicatedStorage.Shared.RaidRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Snapshot = RaidRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = RaidRemotes.getRemote(RaidRemotes.ACTION)
local syncRemote = RaidRemotes.getRemote(RaidRemotes.SYNC)

local Colors = UITheme.Colors
local Faces = UITheme.Faces
local TextSize = UITheme.TextSize
local Webtoon = UITheme.Webtoon
local Actions = RaidRemotes.Actions

local PANEL_NAME = RaidRemotes.PANEL_NAME
local PANEL_TITLE = "Demon Raid"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 4
local RESYNC_SECONDS = 5
local BOARD_SIZE = Vector2.new(460, 564)
local ROW_HEIGHT = 44
local ROW_GAP = 6
local ROWS_TOP = 112
local BOSS_HEIGHT = 72

local CREAM = UITheme.textOn("dark")
local GOLD = UITheme.textOn("dark", "accent")
local DIM = UITheme.textOn("dark", "soft")

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0
local lastResync = 0
-- True while the board is closed because this client started a raid fight.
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

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "RaidUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = Instance.new("TextButton")
shade.Name = "RaidShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Colors.Lacquer
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board = frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), Colors.Lacquer)
board.Name = "RaidBoard"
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

local bossStage = label(board, "", {
	Name = "BossStage",
	Position = UDim2.fromOffset(70, 20),
	Size = UDim2.new(1, -140, 0, 20),
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = Webtoon.Faces.Caption,
	TextSize = Webtoon.TextSize.Tag,
})
label(board, PANEL_TITLE, {
	Name = "Title",
	Position = UDim2.fromOffset(48, 44),
	Size = UDim2.new(1, -96, 0, 32),
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = Webtoon.Faces.Heading,
	TextSize = Webtoon.TextSize.ChapterTitle,
})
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
InfoTip.attachBeside(closeButton, "Raid")

local rule = frame(board, UDim2.new(1, -32, 0, 2), UDim2.fromOffset(16, 104), Webtoon.Colors.CaptionAccent)

-- The boss: its name, its life and what a raid pays.
local bossStrip = frame(board, UDim2.new(1, -32, 0, BOSS_HEIGHT), UDim2.fromOffset(16, ROWS_TOP))
bossStrip.Name = "Boss"
local bossBorder = WebtoonPanel.dress(bossStrip, {
	surface = "dark" :: WebtoonPanel.Surface,
	borderColor = Webtoon.Colors.CaptionAccent,
})
bossStrip.BackgroundColor3 = Webtoon.Colors.PanelDarkElevated
local bossName = label(bossStrip, "", {
	Name = "Name",
	Position = UDim2.fromOffset(12, 6),
	Size = UDim2.new(1, -24, 0, 22),
	FontFace = Webtoon.Faces.Heading,
	TextSize = Webtoon.TextSize.Speaker,
})
local bossDetail = label(bossStrip, "", {
	Name = "Detail",
	Position = UDim2.fromOffset(12, 30),
	Size = UDim2.new(1, -24, 0, 38),
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
	TextWrapped = true,
	TextYAlignment = Enum.TextYAlignment.Top,
})

local INFO_TOP = ROWS_TOP + BOSS_HEIGHT + ROW_GAP
-- One "caption ........ value" line on a slightly lighter lacquer strip.
local function row(index: number, caption: string): TextLabel
	local strip = frame(
		board,
		UDim2.new(1, -32, 0, ROW_HEIGHT),
		UDim2.fromOffset(16, INFO_TOP + (index - 1) * (ROW_HEIGHT + ROW_GAP)),
		Colors.LacquerLight
	)
	strip.Name = `Row{index}`
	corner(strip, UITheme.Sizes.CornerRadiusSmall)
	stroke(strip, Colors.GoldMuted, 0.6)
	label(strip, caption, {
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(0, 152, 1, 0),
		TextColor3 = DIM,
		TextSize = TextSize.Small,
	})
	return label(strip, "", {
		Name = "Value",
		Position = UDim2.fromOffset(168, 0),
		Size = UDim2.new(1, -180, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = CREAM,
		TextSize = TextSize.Body,
		TextWrapped = true,
	})
end

local damageValue = row(1, "Damage this week")
local bestValue = row(2, "Best raid this week")
local attemptsValue = row(3, "Raids left today")
local resetValue = row(4, "Ranking starts over in")
-- 群英 Joint Subjugation: the week's raids by every player, against the next shared goal.
local jointValue = row(5, "All players' raids")
local ROW_COUNT = 5

local attemptButton = Instance.new("TextButton")
attemptButton.Name = "Attempt"
attemptButton.AutoButtonColor = false
attemptButton.Size = UDim2.new(1, -32, 0, Viewport.TOUCH_MIN)
attemptButton.Position = UDim2.fromOffset(16, INFO_TOP + ROW_COUNT * (ROW_HEIGHT + ROW_GAP) + 8)
attemptButton.BackgroundColor3 = Colors.Cinnabar
attemptButton.FontFace = Faces.Button
attemptButton.TextSize = TextSize.Button
attemptButton.TextColor3 = CREAM
attemptButton.Text = "Raid"
attemptButton.Parent = board
corner(attemptButton, UITheme.Sizes.CornerRadiusSmall)
MurimFrame.button(attemptButton, { textStroke = true })

local claimButton = Instance.new("TextButton")
claimButton.Name = "JointClaim"
claimButton.AutoButtonColor = false
claimButton.Size = UDim2.new(1, -32, 0, Viewport.TOUCH_MIN)
claimButton.Position =
	UDim2.fromOffset(16, INFO_TOP + ROW_COUNT * (ROW_HEIGHT + ROW_GAP) + 8 + Viewport.TOUCH_MIN + ROW_GAP)
claimButton.BackgroundColor3 = Colors.LacquerHover
claimButton.FontFace = Faces.Button
claimButton.TextSize = TextSize.Button
claimButton.TextColor3 = DIM
claimButton.Text = "Joint reward"
claimButton.Parent = board
corner(claimButton, UITheme.Sizes.CornerRadiusSmall)
MurimFrame.button(claimButton, { textStroke = true })

-- Rendering --------------------------------------------------------------------------------------------

local function cooldownLeft(s: Snapshot): number
	return math.max(0, math.ceil(s.cooldownEndsAt - Workspace:GetServerTimeNow()))
end

local function attemptsLeft(s: Snapshot): number
	return math.max(RaidConfig.ATTEMPTS_PER_DAY - s.used, 0)
end

local function setAttempt(text: string, ready: boolean)
	attemptButton.Text = text
	attemptButton.BackgroundColor3 = if ready then Colors.Cinnabar else Colors.LacquerHover
	attemptButton.TextColor3 = if ready then CREAM else DIM
end

local function renderClock()
	local s = snapshot
	if not s then
		attemptsValue.Text = "..."
		resetValue.Text = "..."
		setAttempt("Raid", false)
		return
	end
	local now = Workspace:GetServerTimeNow()
	local wait = cooldownLeft(s)
	local left = attemptsLeft(s)
	resetValue.Text = formatDuration(s.weekResetsAt - now)
	attemptsValue.Text = if left > 0
		then `{left} of {RaidConfig.ATTEMPTS_PER_DAY}`
		else `0 · back in {formatDuration(s.resetsAt - now)}`
	if not RaidConfig.isUnlocked(s.highestStage) then
		attemptsValue.Text = "Locked"
		setAttempt(`Clear story stage {RaidConfig.UNLOCK_STAGE}`, false)
	elseif left <= 0 then
		setAttempt("No raids left today", false)
	elseif s.fighting then
		setAttempt("Fighting...", false)
	elseif wait > 0 then
		setAttempt(`Rest {wait}s`, false)
	else
		setAttempt("Raid", true)
	end
end

-- Gems the player could claim from the joint goals now.
local function jointGems(s: Snapshot): number
	local save = RaidConfig.defaultSave()
	save.fights = s.fights
	save.claimed = s.claimed
	return (RaidConfig.worldClaim(save, s.worldTotal))
end

local function renderJoint()
	local s = snapshot
	if not s or not RaidConfig.isUnlocked(s.highestStage) then
		jointValue.Text = if s then "Locked" else "..."
		claimButton.Text = "Joint reward"
		claimButton.BackgroundColor3 = Colors.LacquerHover
		claimButton.TextColor3 = DIM
		return
	end
	local goal = RaidConfig.nextWorldGoal(s.worldTotal)
	jointValue.Text = if goal
		then `{s.worldTotal} / {goal.raids} · {goal.gems} Gems`
		else `{s.worldTotal} · all goals reached`
	local gems = jointGems(s)
	local ready = gems > 0
	claimButton.Text = if ready
		then `Claim joint reward: {gems} Gems`
		elseif s.fights <= 0 then "Raid this week to share the joint reward"
		elseif goal then `Joint reward at {goal.raids} raids`
		else "Joint rewards claimed"
	claimButton.BackgroundColor3 = if ready then Colors.Jade else Colors.LacquerHover
	claimButton.TextColor3 = if ready then CREAM else DIM
end

local function render()
	renderJoint()
	local s = snapshot
	local boss = if s and RaidConfig.isUnlocked(s.highestStage) then RaidConfig.getBoss(s.highestStage) else nil
	local accent = Webtoon.Colors.CaptionAccent
	bossStage.Text = ""
	if boss then
		local template = boss.templates[1]
		accent = CombatVFXConfig.resolveStyle(template.faction, template.id, template.name).arc
		bossStage.Text = `Story stage {boss.stage}`
	end
	bossStage.TextColor3 = accent
	rule.BackgroundColor3 = accent
	bossBorder.Color = accent
	if not s then
		bossName.Text = "..."
		bossDetail.Text = "..."
		damageValue.Text = "..."
		bestValue.Text = "..."
	elseif not boss then
		bossName.Text = "Locked"
		bossName.TextColor3 = DIM
		bossDetail.Text = `Clear story stage {RaidConfig.UNLOCK_STAGE} to open the Demon Raid.`
		damageValue.Text = "0"
		bestValue.Text = "0"
	else
		bossName.Text = if boss.weakness then `{boss.bossName} · {boss.weakness}` else boss.bossName
		bossName.TextColor3 = CREAM
		bossDetail.Text =
			`Life {RaidConfig.formatDamage(boss.hp)} · no Defense\nEach raid: {RaidConfig.formatReward(boss.reward)}`
		damageValue.Text = RaidConfig.formatDamage(s.damage)
		bestValue.Text = RaidConfig.formatDamage(s.best)
	end
	renderClock()
end

local function showSubtitle()
	subtitle.Text = "Damage counts toward this week's ranking."
	subtitle.TextColor3 = DIM
end

local function showNotice(notice: RaidRemotes.Notice)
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

claimButton.Activated:Connect(function()
	local s = snapshot
	if s and jointGems(s) > 0 then
		actionRemote:FireServer(Actions.Claim)
	end
end)

attemptButton.Activated:Connect(function()
	local s = snapshot
	if
		s
		and RaidConfig.isUnlocked(s.highestStage)
		and attemptsLeft(s) > 0
		and not s.fighting
		and cooldownLeft(s) <= 0
	then
		actionRemote:FireServer(Actions.Attempt)
	end
end)

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: RaidRemotes.Notice?)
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
	if
		s
		and math.min(s.resetsAt, s.weekResetsAt) - Workspace:GetServerTimeNow() <= 0
		and os.clock() - lastResync >= RESYNC_SECONDS
	then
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
