--!strict

-- Demon Raid renders the current boss, personal damage, and shared goals from the Raid service snapshot.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local RaidConfig = require(ReplicatedStorage.Shared.RaidConfig)
local RaidRemotes = require(ReplicatedStorage.Shared.RaidRemotes)
local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Snapshot = RaidRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = RaidRemotes.getRemote(RaidRemotes.ACTION)
local syncRemote = RaidRemotes.getRemote(RaidRemotes.SYNC)

local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces
local TextSize = UITheme.Webtoon.TextSize
local Actions = RaidRemotes.Actions

local PANEL_NAME = RaidRemotes.PANEL_NAME
local PANEL_TITLE = "Demon Raid"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 4
local RESYNC_SECONDS = 5
local BOARD_SIZE = Vector2.new(504, 624)
-- The headless layout fixture supplies a minimal theme without chrome.
local Chrome = UITheme.Webtoon and UITheme.Webtoon.Chrome
local SLATE = if Chrome then Chrome.NavyDeep else Colors.PanelDark
local TILE = if Chrome then Chrome.NavyElevated else Colors.PanelDarkElevated
local LIGHT = Colors.TextLight
local DIM = Colors.TextLightMuted

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0
local lastResync = 0
-- True while the board is closed because this client started a raid fight.
local steppedAside = false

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
	l.FontFace = Faces.Caption
	l.TextColor3 = LIGHT
	l.TextSize = TextSize.Caption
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

local shade = PanelRouter.backdrop(screenGui, 1)
shade.Name = "RaidShade"
shade.BackgroundColor3 = SLATE
PanelRouter.hide(shade)

local board = frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), SLATE)
board.Name = "RaidBoard"
board.AnchorPoint = Vector2.new(0.5, 0.5)
board.Active = true
if Chrome then
	WebtoonPanel.chunkyFrame(board, { fill = Chrome.NavyPanel, bevel = Chrome.IceBevel })
	WebtoonPanel.titlePlaque(board, PANEL_TITLE)
end

local subtitle = label(board, "", {
	Name = "Subtitle",
	TextColor3 = DIM,
	TextWrapped = true,
	TextTruncate = Enum.TextTruncate.None,
	TextYAlignment = Enum.TextYAlignment.Center,
})

local closeButton = if Chrome
	then WebtoonPanel.chunkyCloseButton(board, nil, { name = "Close", position = UDim2.new(1, -12, 0, 24) })
	else Instance.new("TextButton")
closeButton.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)
InfoTip.attachBeside(closeButton, "Raid")

local content = Instance.new("ScrollingFrame")
content.Name = "RaidDetails"
content.Active = true
content.BackgroundTransparency = 1
content.BorderSizePixel = 0
content.ScrollBarThickness = 4
content.ScrollBarImageColor3 = Colors.SystemCyan
content.ScrollingDirection = Enum.ScrollingDirection.Y
content.AutomaticCanvasSize = Enum.AutomaticSize.Y
content.CanvasSize = UDim2.new()
content.Parent = board
local list = Instance.new("UIListLayout")
list.Padding = UDim.new(0, Viewport.GAP_MIN)
list.SortOrder = Enum.SortOrder.LayoutOrder
list.Parent = content

local function measureRaid(room: Vector2): Vector2
	local phone = Viewport.isPhone()
	local available = if phone then room else Viewport.safeSize() - Vector2.new(24, 24)
	-- Reserve room for the plaque above the board on either host.
	local ribbonRoom = if phone then 32 else 24
	available -= Vector2.new(0, ribbonRoom)
	local size = Vector2.new(math.min(available.X, BOARD_SIZE.X), math.min(available.Y, BOARD_SIZE.Y))
	local header = 76
	board.Size = UDim2.fromOffset(size.X, size.Y)
	subtitle.Position = UDim2.fromOffset(14, 24)
	subtitle.Size = UDim2.new(1, -124, 0, 48)
	content.Position = UDim2.fromOffset(12, header)
	content.Size = UDim2.new(1, -18, 1, -header - 10)
	if phone then
		size += Vector2.new(0, ribbonRoom)
	end
	return size
end

local function card(name: string, order: number, height: number): (Frame, UIStroke?)
	local strip = frame(content, UDim2.new(1, -6, 0, height), UDim2.new(), TILE)
	strip.Name = name
	strip.LayoutOrder = order
	if Chrome then
		WebtoonPanel.chunkyFrame(strip, { fill = Chrome.NavyElevated, bevel = Chrome.IceBevel })
		local bevel = strip:FindFirstChild("ChunkyInnerBevel")
		return strip, bevel and bevel:FindFirstChildOfClass("UIStroke")
	end
	return strip, nil
end

local function action(parent: Instance, name: string, caption: string, y: number): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.Position = UDim2.fromOffset(12, y)
	button.Size = UDim2.new(1, -24, 0, Viewport.TOUCH_MIN)
	button.Parent = parent
	button.Text = caption
	if Chrome then
		WebtoonPanel.chunkyButton(button, { tone = "Gold" })
	end
	button.TextWrapped = true
	return button
end

local bossStrip, bossBorder = card("Boss", 1, 218)
local bossStage = label(bossStrip, "", {
	Name = "BossStage",
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -24, 0, 18),
	TextColor3 = Colors.SystemCyan,
})
local bossName = label(bossStrip, "", {
	Name = "Name",
	Position = UDim2.fromOffset(12, 28),
	Size = UDim2.new(1, -24, 0, 34),
	FontFace = Faces.Heading,
	TextSize = TextSize.Heading,
	TextWrapped = true,
})
local bossDetail = label(bossStrip, "", {
	Name = "Detail",
	Position = UDim2.fromOffset(12, 65),
	Size = UDim2.new(1, -24, 0, 34),
	TextColor3 = DIM,
	TextWrapped = true,
})
local bossReward = label(bossStrip, "", {
	Name = "Reward",
	Position = UDim2.fromOffset(12, 103),
	Size = UDim2.new(1, -24, 0, 34),
	TextColor3 = Colors.SystemCyan,
	TextWrapped = true,
})
local attemptsValue = label(bossStrip, "", {
	Name = "Attempts",
	Position = UDim2.fromOffset(12, 138),
	Size = UDim2.new(1, -24, 0, 20),
	TextColor3 = DIM,
})
local attemptButton = action(bossStrip, "Attempt", "Raid", 162)

local personal = card("PersonalDamage", 2, 123)
label(personal, "Weekly damage", {
	Name = "Title",
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -24, 0, 20),
	FontFace = Faces.Heading,
	TextSize = TextSize.Speaker,
})

local function metric(name: string, caption: string, column: number): TextLabel
	local x = UDim2.new(column * 0.5, 12, 0, 33)
	label(personal, caption, {
		Position = x,
		Size = UDim2.new(0.5, -24, 0, 20),
		TextColor3 = DIM,
	})
	return label(personal, "...", {
		Name = name,
		Position = x + UDim2.fromOffset(0, 23),
		Size = UDim2.new(0.5, -24, 0, 28),
		FontFace = Faces.Heading,
		TextSize = TextSize.Heading,
	})
end
local damageValue = metric("TotalDamage", "Total damage", 0)
local bestValue = metric("BestDamage", "Best attempt", 1)
local resetValue = label(personal, "", {
	Name = "Reset",
	Position = UDim2.fromOffset(12, 93),
	Size = UDim2.new(1, -24, 0, 20),
	TextColor3 = DIM,
})

local community = card("Community", 3, 167)
label(community, "Community rewards", {
	Name = "Title",
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -24, 0, 22),
	FontFace = Faces.Heading,
	TextSize = TextSize.Speaker,
})
local jointValue = label(community, "", {
	Name = "CompletedRaids",
	Position = UDim2.fromOffset(12, 37),
	Size = UDim2.new(1, -24, 0, 22),
})
local jointReward = label(community, "", {
	Name = "NextGoal",
	Position = UDim2.fromOffset(12, 61),
	Size = UDim2.new(1, -24, 0, 22),
	TextColor3 = DIM,
})
local goalTrack = frame(community, UDim2.new(1, -24, 0, 6), UDim2.fromOffset(12, 91), Colors.Gutter)
goalTrack.Name = "GoalTrack"
local goalFill = frame(goalTrack, UDim2.fromScale(0, 1), UDim2.new(), Colors.SystemCyan)
local claimButton = action(community, "JointClaim", "Community reward", 111)

-- Rendering --------------------------------------------------------------------------------------------

local function previewWeek(s: Snapshot): number
	return TowerConfig.getWeekId(s.weekResetsAt - 1)
end

local function cooldownLeft(s: Snapshot): number
	return math.max(0, math.ceil(s.cooldownEndsAt - Workspace:GetServerTimeNow()))
end

local function attemptsLeft(s: Snapshot): number
	return math.max(RaidConfig.ATTEMPTS_PER_DAY - s.used, 0)
end

local function styleAction(button: TextButton, text: string, ready: boolean)
	button.Text = text
	button.Active = ready
	button.Selectable = ready
	button.AutoButtonColor = ready
	if Chrome then
		button.BackgroundColor3 = if ready then Chrome.RibbonFill else Chrome.NavyDeep
		button.TextColor3 = if ready then Chrome.InkOuter else DIM
	end
end

local function renderClock()
	local s = snapshot
	if not s then
		attemptsValue.Text = "..."
		resetValue.Text = "..."
		styleAction(attemptButton, "Raid", false)
		return
	end
	local now = Workspace:GetServerTimeNow()
	local wait = cooldownLeft(s)
	local left = attemptsLeft(s)
	resetValue.Text = `Ranking resets in {formatDuration(s.weekResetsAt - now)}`
	attemptsValue.Text = if left > 0
		then `{left} of {RaidConfig.ATTEMPTS_PER_DAY} raids left today`
		else `Attempts reset in {formatDuration(s.resetsAt - now)}`
	if not RaidConfig.isUnlocked(s.highestStage) then
		attemptsValue.Text = ""
		styleAction(attemptButton, "Raid locked", false)
	elseif s.fighting then
		styleAction(attemptButton, "Raid in progress", false)
	elseif now >= s.weekResetsAt then
		styleAction(attemptButton, "Updating raid boss…", false)
	elseif left <= 0 then
		styleAction(attemptButton, "No raids left today", false)
	elseif wait > 0 then
		styleAction(attemptButton, `Next raid in {wait}s`, false)
	else
		styleAction(attemptButton, "Start raid", true)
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
	if not s then
		jointValue.Text = "..."
		jointReward.Text = ""
		goalFill.Size = UDim2.fromScale(0, 1)
		styleAction(claimButton, "Community reward", false)
		return
	end
	local goal = RaidConfig.nextWorldGoal(s.worldTotal)
	jointValue.Text = if goal
		then `Raids completed this week: {s.worldTotal} / {goal.raids}`
		else `Raids completed this week: {s.worldTotal}`
	jointReward.Text = if goal then `Next goal pays {goal.gems} Gems` else "All community goals reached"
	local previousGoal = RaidConfig.WORLD_GOALS[RaidConfig.worldReached(s.worldTotal)]
	local previousCount = if previousGoal then previousGoal.raids else 0
	local progress = if goal then math.clamp((s.worldTotal - previousCount) / (goal.raids - previousCount), 0, 1) else 1
	goalFill.Size = UDim2.fromScale(progress, 1)
	local gems = jointGems(s)
	local ready = gems > 0
	local caption = if ready
		then `Claim {gems} Gems`
		elseif s.fights <= 0 then "Raid this week to qualify"
		elseif goal then "Waiting for the next goal"
		else "Community rewards claimed"
	styleAction(claimButton, caption, ready and not s.fighting)
end

local function render()
	renderJoint()
	local s = snapshot
	local boss = if s and RaidConfig.isUnlocked(s.highestStage)
		then RaidConfig.getBoss(s.highestStage, previewWeek(s))
		else nil
	local accent = Colors.SystemCyan
	bossStage.Text = ""
	if boss then
		local template = boss.templates[1]
		accent = CombatVFXConfig.resolveStyle(template.faction, template.id, template.name).arc
		bossStage.Text = if boss.variantWorld
			then `Weekly Raid variant · Tier {boss.stage}`
			else `Raid Tier {boss.stage}`
	end
	bossStage.TextColor3 = accent
	if bossBorder and accent then
		bossBorder.Color = accent
	end
	if not s then
		bossName.Text = "Loading boss…"
		bossName.TextColor3 = DIM
		bossDetail.Text = ""
		bossReward.Text = ""
		damageValue.Text = "..."
		bestValue.Text = "..."
	elseif not boss then
		bossName.Text = "Locked"
		bossName.TextColor3 = DIM
		bossDetail.Text = RaidConfig.UNLOCK_HINT
		bossReward.Text = ""
		damageValue.Text = "0"
		bestValue.Text = "0"
	else
		bossName.Text = boss.bossName
		bossName.TextColor3 = LIGHT
		bossDetail.Text = `{RaidConfig.formatDamage(boss.hp)} HP per attempt · No Defense{if boss.weakness
			then "\n" .. boss.weakness
			else ""}`
		bossReward.Text = `Per raid: {RaidConfig.formatReward(boss.reward)}`
		damageValue.Text = RaidConfig.formatDamage(s.damage)
		bestValue.Text = RaidConfig.formatDamage(s.best)
	end
	renderClock()
end

local function showSubtitle()
	subtitle.Text = "Your damage counts toward the weekly Raid rankings."
	subtitle.TextColor3 = DIM
end

local function showNotice(notice: RaidRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	subtitle.Text = notice.message
	subtitle.TextColor3 = if notice.ok then Colors.SystemCyan else Colors.CaptionAccent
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
	local still = WebtoonPanel.isReducedMotion()
	if open then
		if still then
			shade.BackgroundTransparency = 0.45
		else
			TweenService:Create(shade, FADE, { BackgroundTransparency = 0.45 }):Play()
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
	if s and PanelRouter.isOpen(PANEL_NAME) and not s.fighting and jointGems(s) > 0 then
		actionRemote:FireServer(Actions.Claim)
	end
end)

attemptButton.Activated:Connect(function()
	local s = snapshot
	if s and Workspace:GetServerTimeNow() >= s.weekResetsAt then
		renderClock()
		return
	end
	if
		s
		and PanelRouter.isOpen(PANEL_NAME)
		and RaidConfig.isUnlocked(s.highestStage)
		and attemptsLeft(s) > 0
		and not s.fighting
		and cooldownLeft(s) <= 0
	then
		actionRemote:FireServer(Actions.Attempt, previewWeek(s))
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

screenGui.Parent = playerGui
measureRaid(if Viewport.isPhone() then PhoneSheet.room() else Viewport.safeSize())
-- The sheet keeps its header and close control pinned above the scrolling board.
shade.ChildAdded:Connect(function(child)
	if Chrome and child:IsA("Frame") and child:GetAttribute("PhoneSheet") == true then
		local header = child:FindFirstChild("Header") :: Frame
		local title = header:FindFirstChild("Title") :: TextLabel
		local close = child:FindFirstChild("SheetClose") :: TextButton
		WebtoonPanel.chunkyFrame(child, { fill = Chrome.NavyDeep, bevel = Chrome.IceBevel })
		WebtoonPanel.chunkyFrame(header, { fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel })
		title.TextColor3 = Chrome.InkOuter
		WebtoonPanel.chunkyButton(close, { tone = "Crimson", bevel = Chrome.CloseRedHighlight })
		close.BackgroundColor3 = Chrome.CloseRed
	end
end)
PhoneSheet.attach({
	panel = board,
	designSize = BOARD_SIZE,
	measure = measureRaid,
	title = "Raid",
	style = "webtoon",
	visibleFrom = shade,
	hide = closeButton,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})
Viewport.onChanged(function()
	if not Viewport.isPhone() then
		measureRaid(Viewport.safeSize())
	end
end)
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
