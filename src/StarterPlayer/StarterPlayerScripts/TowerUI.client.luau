--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local AgendaConfig = require(ReplicatedStorage.Shared.AgendaConfig)
local FestivalConfig = require(ReplicatedStorage.Shared.FestivalConfig)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)
local TowerRemotes = require(ReplicatedStorage.Shared.TowerRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Snapshot = TowerRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = TowerRemotes.getRemote(TowerRemotes.ACTION)
local syncRemote = TowerRemotes.getRemote(TowerRemotes.SYNC)

local Chrome = UITheme.Webtoon.Chrome
local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces
local TextSize = UITheme.Webtoon.TextSize
local Actions = TowerRemotes.Actions

local PANEL_NAME = "Tower"
local HUB_PANEL = "TowerHub"
local STORYLINE_CAMPAIGN_INTENT = "StorylineCampaignIntent"
local NOTICE_SECONDS = 4
local RESYNC_SECONDS = 5

local CREAM = UITheme.webtoonTextOn("dark")
local GOLD = UITheme.webtoonTextOn("dark", "accent")
local DIM = UITheme.webtoonTextOn("dark", "soft")
local SLATE = Chrome.NavyDeep
local SURFACE = Chrome.NavyElevated
local BORDER = Color3.fromRGB(74, 111, 146)
local ICE = Chrome.IceText
local GUTTER = 12
local ACTION_FILL = Chrome.RibbonFill
local ACTION_TEXT = Chrome.InkOuter

local snapshot: Snapshot? = nil
local noticeToken = 0
local lastResync = 0
local steppedAside = false

local function label(parent: Instance, text: string, props: { [string]: any }): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.FontFace = Faces.Caption
	l.TextColor3 = CREAM
	l.TextSize = TextSize.Caption
	l.Text = text
	for key, value in props do
		(l :: any)[key] = value
	end
	l.Parent = parent
	return l
end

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

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "TowerUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local function button(
	parent: Instance,
	name: string,
	text: string,
	position: UDim2,
	size: UDim2,
	surface: WebtoonPanel.Surface
): TextButton
	local control = Instance.new("TextButton")
	control.Name = name
	control.Position = position
	control.Size = size
	local tone: WebtoonPanel.ChunkyTone = if surface == "system"
		then "Gold"
		elseif surface == "paper" then "Ice"
		else "Navy"
	WebtoonPanel.chunkyButton(control, { text = text, tone = tone })
	control.TextWrapped = true
	control.Parent = parent
	return control
end

local function fitPage(root: Frame)
	local function layout()
		local padding = WebtoonPanel.safePadding({ avoidTopbar = true, margin = GUTTER })
		local top = padding.top + 24
		root.Size = UDim2.new(1, -2 * GUTTER, 1, -(top + padding.bottom))
		root.Position = UDim2.new(0.5, 0, 0.5, (top - padding.bottom) / 2)
	end
	layout()
	Viewport.onChanged(layout)
end

local function page(name: string, title: string, tag: string?, contentHeight: number, headerHeight: number)
	local shade = PanelRouter.backdrop(screenGui, 0.3)
	shade.Name = name .. "Shade"
	shade.BackgroundColor3 = SLATE
	shade:SetAttribute("FullBleed", true)
	PanelRouter.hide(shade)

	local root = WebtoonPanel.frame(shade, {
		name = name,
		surface = "dark" :: WebtoonPanel.Surface,
		size = UDim2.new(1, -24, 1, -24),
		position = UDim2.fromScale(0.5, 0.5),
		anchorPoint = Vector2.new(0.5, 0.5),
		borderColor = BORDER,
		active = true,
	})
	fitPage(root)
	WebtoonPanel.chunkyFrame(root, { fill = Chrome.NavyPanel, bevel = Chrome.IceBevel })
	WebtoonPanel.titlePlaque(root, title)
	WebtoonPanel.chunkyCloseButton(root, function()
		PanelRouter.close(if name == "Hub" then HUB_PANEL else PANEL_NAME)
	end, { name = "Close", position = UDim2.fromOffset(56, 24) })
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(520, headerHeight + contentHeight)
	limit.Parent = root

	label(root, tag or "", {
		Name = "Tag",
		Position = UDim2.fromOffset(64, 36),
		Size = UDim2.new(1, -168, 0, 20),
		TextColor3 = ICE,
		Visible = tag ~= nil,
	})
	local back =
		button(root, "Back", "Arena", UDim2.new(1, -96, 0, 12), UDim2.fromOffset(84, Viewport.TOUCH_MIN), "dark")
	back.Position += UDim2.fromOffset(0, 12)

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Scroll"
	scroll.Size = UDim2.new(1, -8, 1, -headerHeight)
	scroll.Position = UDim2.fromOffset(4, headerHeight)
	scroll.CanvasSize = UDim2.fromOffset(0, contentHeight)
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = 5
	scroll.ScrollBarImageColor3 = ICE
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Parent = root
	return shade, root, scroll, back
end

local function route(parent: Instance, name: string, text: string, y: number, column: number): TextButton
	local inset = if column == 0 then GUTTER else Viewport.GAP_MIN / 2
	local width = UDim2.new(0.5, -GUTTER - Viewport.GAP_MIN / 2, 0, 48)
	local control = button(parent, name, text, UDim2.new(column * 0.5, inset, 0, y), width, "dark")
	control.BackgroundColor3 = SURFACE
	return control
end

local hubShade, _, hub, hubBack = page("Hub", "Tower Hub", nil, 588, 76)
local campaign = WebtoonPanel.frame(hub, {
	name = "Campaign",
	surface = "dark" :: "dark",
	borderColor = BORDER,
	position = UDim2.fromOffset(GUTTER, 4),
	size = UDim2.new(1, -2 * GUTTER, 0, 136),
})
campaign.BackgroundColor3 = SURFACE
label(campaign, "Campaign", {
	Name = "Title",
	Position = UDim2.fromOffset(GUTTER, 8),
	Size = UDim2.new(1, -2 * GUTTER, 0, 24),
	FontFace = Faces.Heading,
	TextSize = 20,
	TextColor3 = ICE,
})
label(campaign, `Challenge bosses across {TowerCampaignConfig.WORLD_COUNT} worlds.`, {
	Name = "CampaignDescription",
	Position = UDim2.fromOffset(GUTTER, 35),
	Size = UDim2.new(1, -2 * GUTTER, 0, 32),
	TextColor3 = DIM,
	TextWrapped = true,
})
local story = button(
	campaign,
	"Storyline",
	"Manhwa Worlds",
	UDim2.fromOffset(GUTTER, 77),
	UDim2.new(1, -2 * GUTTER, 0, 47),
	"system"
)
story.Activated:Connect(function()
	playerGui:SetAttribute(STORYLINE_CAMPAIGN_INTENT, "tower")
	PanelRouter.open("Storyline")
end)

local function hubHeading(name: string, title: string, y: number)
	label(hub, title, {
		Name = name,
		Position = UDim2.fromOffset(GUTTER, y),
		Size = UDim2.new(1, -2 * GUTTER, 0, 22),
		FontFace = Faces.Heading,
		TextSize = 18,
		TextColor3 = ICE,
	})
end

hubHeading("Challenges", "Challenges", 151)
PanelRouter.opener(route(hub, "WeeklyClimb", "Weekly Climb", 179, 0), PANEL_NAME)
local raidButton = route(hub, "Raid", "Demon Raid", 179, 1)
PanelRouter.opener(raidButton, "Raid")
hubHeading("Roster", "Roster", 239)
PanelRouter.opener(route(hub, "SummoningHall", "Summoning Hall", 267, 0), "SummoningHall")
PanelRouter.opener(route(hub, "Heroes", "Heroes", 267, 1), "Heroes")
hubHeading("SideModes", "More activities", 327)

local function sideRoute(name: string, text: string, index: number): TextButton
	return route(hub, name, text, 355 + ((index - 1) // 2) * 56, (index - 1) % 2)
end
local rankingsButton = sideRoute("Rankings", "Rankings", 1)
local rushButton = sideRoute("BossRush", "Boss Rush", 2)
local duelButton = sideRoute("Duels", "Duels", 3)
local featButton = sideRoute("Feats", "Feats", 4)
local realmButton = sideRoute("Realm", "Secret Realm", 5)
local allianceButton = sideRoute("Alliance", "Alliance", 6)
local trialButton = sideRoute("SectTrials", "Faction Trials", 7)
local agendaButton = sideRoute("Agenda", "Today", 8)
PanelRouter.opener(rankingsButton, "Rankings")
PanelRouter.opener(rushButton, "BossRush")
PanelRouter.opener(duelButton, "Duels")
PanelRouter.opener(featButton, "Feats")
PanelRouter.opener(realmButton, "Realm")
PanelRouter.opener(allianceButton, "Alliance")
PanelRouter.opener(trialButton, "SectTrials")
PanelRouter.opener(agendaButton, AgendaConfig.PANEL_NAME)

local agendaDot = Instance.new("Frame")
agendaDot.Name = "AgendaDot"
agendaDot.Size = UDim2.fromOffset(8, 8)
agendaDot.Position = UDim2.new(1, -13, 0, 5)
agendaDot.BackgroundColor3 = Colors.CaptionAccent
agendaDot.BorderSizePixel = 0
agendaDot.ZIndex = 47
task.spawn(function()
	local dock = playerGui:WaitForChild("MurimDock", 5)
	local board = dock and dock:WaitForChild("Board", 5)
	local towerButton = board and board:WaitForChild("TowerButton", 5)
	if towerButton then
		agendaDot.Parent = towerButton
	end
end)

local function renderAgenda()
	local alerts = player:GetAttribute(AgendaConfig.ALERT_ATTRIBUTE)
	local count = if type(alerts) == "number" then alerts else 0
	agendaDot.Visible = count > 0
	agendaButton.Text = if count > 0 then `Today ({count})` else "Today"
	agendaButton.TextColor3 = if count > 0 then GOLD else CREAM
end
player:GetAttributeChangedSignal(AgendaConfig.ALERT_ATTRIBUTE):Connect(renderAgenda)
renderAgenda()

local shade, climb, board, closeButton = page("Climb", "Weekly Climb", nil, 598, 116)
InfoTip.attach(climb, "Tower", UDim2.new(1, -36, 0, 92))
local subtitle = label(climb, "", {
	Name = "Notice",
	Position = UDim2.fromOffset(14, 72),
	Size = UDim2.new(1, -96, 0, 36),
	TextColor3 = DIM,
	TextWrapped = true,
})

local function strip(name: string, y: number, height: number, borderColor: Color3?): Frame
	local panel = WebtoonPanel.frame(board, {
		name = name,
		surface = "dark" :: WebtoonPanel.Surface,
		borderColor = borderColor or Colors.Gutter,
		position = UDim2.fromOffset(10, y),
		size = UDim2.new(1, -20, 0, height),
	})
	panel.BackgroundColor3 = SURFACE
	return panel
end

local progress = strip("Progress", 4, 108, BORDER)
local floorTitle = label(progress, "Loading progress…", {
	Name = "NextFloor",
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -24, 0, 36),
	FontFace = Faces.Heading,
	TextSize = TextSize.ChapterTitle,
})
local floorValue = label(progress, "", {
	Name = "FloorsCleared",
	Position = UDim2.fromOffset(12, 48),
	Size = UDim2.new(1, -24, 0, 24),
	TextColor3 = ICE,
})
local track = Instance.new("Frame")
track.Name = "ProgressTrack"
track.Size = UDim2.new(1, -24, 0, 8)
track.Position = UDim2.fromOffset(12, 82)
track.BackgroundColor3 = SLATE
track.BorderSizePixel = 0
track.Parent = progress
local fill = Instance.new("Frame")
fill.Name = "ProgressFill"
fill.Size = UDim2.fromScale(0, 1)
fill.BackgroundColor3 = Colors.SystemCyan
fill.BorderSizePixel = 0
fill.Parent = track

local encounter = strip("Encounter", 176, 144)
local bandValue = label(encounter, "", {
	Name = "EncounterBand",
	Position = UDim2.fromOffset(12, 6),
	Size = UDim2.new(1, -24, 0, 36),
	TextColor3 = ICE,
	TextWrapped = true,
})
local powerValue = label(encounter, "", {
	Name = "EnemyPower",
	Position = UDim2.fromOffset(12, 50),
	Size = UDim2.new(1, -24, 0, 24),
	FontFace = Faces.Heading,
	TextSize = TextSize.Speaker,
})
label(encounter, "Next reward", {
	Position = UDim2.fromOffset(12, 77),
	Size = UDim2.new(1, -24, 0, 20),
	TextColor3 = DIM,
})
local rewardValue = label(encounter, "", {
	Name = "NextReward",
	Position = UDim2.fromOffset(12, 97),
	Size = UDim2.new(1, -24, 0, 38),
	TextColor3 = ICE,
	TextWrapped = true,
})

local TRIAL_ACCENTS: { [string]: Color3 } = {
	iron = Colors.BorderLight,
	frenzy = Colors.ImpactBright,
	tide = Colors.SystemCyan,
	gale = Colors.CaptionAccent,
}

local trialStrip = strip("Trial", 330, 104, Colors.SystemCyan)
local trialBorder: UIStroke? = nil
local trialName = label(trialStrip, "", {
	Name = "TrialName",
	Position = UDim2.fromOffset(10, 4),
	Size = UDim2.new(1, -20, 0, 22),
	FontFace = Faces.Heading,
	TextSize = TextSize.Speaker,
})
local trialText = label(trialStrip, "", {
	Name = "TrialText",
	Position = UDim2.fromOffset(10, 28),
	Size = UDim2.new(1, -20, 0, 66),
	TextWrapped = true,
	TextYAlignment = Enum.TextYAlignment.Top,
})

local schedule = strip("Schedule", 444, 56)
local cooldownValue = label(schedule, "", {
	Name = "NextAttempt",
	Position = UDim2.fromOffset(10, 5),
	Size = UDim2.new(1, -20, 0, 22),
})
local resetValue = label(schedule, "", {
	Name = "WeekReset",
	Position = UDim2.fromOffset(10, 28),
	Size = UDim2.new(1, -20, 0, 22),
	TextColor3 = DIM,
})

local festivalStrip = strip("Festival", 510, 76)
local festivalName = label(festivalStrip, "", {
	Name = "FestivalName",
	Position = UDim2.fromOffset(10, 4),
	Size = UDim2.new(1, -20, 0, 38),
	TextColor3 = GOLD,
	TextWrapped = true,
})
local festivalText = label(festivalStrip, "", {
	Name = "FestivalText",
	Position = UDim2.fromOffset(10, 42),
	Size = UDim2.new(1, -20, 0, 30),
	TextWrapped = true,
})

local SWEEP_SHARE = 0.42
local attemptButton =
	button(board, "Attempt", "Climb", UDim2.fromOffset(10, 122), UDim2.new(1, -20, 0, Viewport.TOUCH_MIN), "system")
local sweepButton = button(
	board,
	"Sweep",
	"Swift Ascent",
	UDim2.new(1 - SWEEP_SHARE, 4, 0, 122),
	UDim2.new(SWEEP_SHARE, -14, 0, Viewport.TOUCH_MIN),
	"paper"
)
sweepButton.Visible = false

local function cooldownLeft(s: Snapshot, now: number?): number
	return math.max(0, math.ceil(s.cooldownEndsAt - (now or Workspace:GetServerTimeNow())))
end

local function setAttempt(text: string, ready: boolean)
	attemptButton.Text = text
	attemptButton.AutoButtonColor = ready
	attemptButton.BackgroundColor3 = if ready then ACTION_FILL else Colors.PanelDarkElevated
	attemptButton.TextColor3 = if ready then ACTION_TEXT else DIM
end

local function renderFestival(now: number)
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
	local now = Workspace:GetServerTimeNow()
	renderFestival(now)
	local s = snapshot
	if not s then
		cooldownValue.Text = "Checking attempt availability…"
		resetValue.Text = ""
		rewardValue.Text = "Loading…"
		setAttempt("Climb", false)
		return
	end
	local wait = cooldownLeft(s, now)
	resetValue.Text = `Week resets in {formatDuration(s.resetsAt - now)}`
	rewardValue.Text = if s.nextFloor
		then TowerConfig.formatReward(FestivalConfig.scale(now, "tower", TowerConfig.floorReward(s.nextFloor)))
		else "No floors left this week"
	if not s.nextFloor then
		cooldownValue.Text = "All floors cleared"
		setAttempt("Summit reached", false)
	elseif s.fighting then
		cooldownValue.Text = "Attempt in progress"
		setAttempt("Fighting...", false)
	elseif wait > 0 then
		cooldownValue.Text = `Next attempt in {wait}s`
		setAttempt(`Rest {wait}s`, false)
	else
		cooldownValue.Text = "Ready to climb"
		setAttempt(`Climb to Floor {s.nextFloor}`, true)
	end
end

local function render()
	local s = snapshot
	if not s then
		floorTitle.Text = "Loading progress…"
		floorValue.Text = ""
		fill.Size = UDim2.fromScale(0, 1)
		bandValue.Text = ""
		powerValue.Text = "Enemy power"
		trialName.Text = "Weekly trial"
		trialText.Text = "Loading…"
		sweepButton.Visible = false
		renderClock()
		return
	end
	local highest = s.highestFloorThisWeek
	local nextFloor = s.nextFloor
	local worldName, firstFloor, lastFloor = TowerConfig.encounterBand(nextFloor or TowerConfig.FLOOR_COUNT)
	bandValue.Text = `{worldName} · Floors {firstFloor}–{lastFloor}`
	floorTitle.Text = if nextFloor then `Floor {nextFloor}` else "Summit reached"
	floorValue.Text = `{highest} / {TowerConfig.FLOOR_COUNT} floors cleared`
	fill.Size = UDim2.fromScale(math.clamp(highest / TowerConfig.FLOOR_COUNT, 0, 1), 1)
	local sweepFloor = s.sweepFloor
	sweepButton.Visible = sweepFloor ~= nil
	attemptButton.Size = if sweepFloor
		then UDim2.new(1 - SWEEP_SHARE, -20, 0, Viewport.TOUCH_MIN)
		else UDim2.new(1, -20, 0, Viewport.TOUCH_MIN)
	if sweepFloor then
		sweepButton.Text = `Swift Ascent to {sweepFloor}`
	end
	local trial = TowerConfig.weekTrial(s.weekId)
	local accent = TRIAL_ACCENTS[trial.id] or Colors.SystemCyan
	fill.BackgroundColor3 = accent
	if trialBorder then
		trialBorder.Color = accent
	end
	trialName.Text = `Trial · {trial.name}`
	trialText.Text = trial.text
	if nextFloor then
		powerValue.Text = `Enemy power · {formatNumber(TowerConfig.weekEnemy(nextFloor, s.weekId).power)}`
	else
		powerValue.Text = "Weekly rewards complete"
	end
	renderClock()
end

local function showSubtitle()
	subtitle.Text = "Resets Monday at 00:00 UTC."
	subtitle.TextColor3 = DIM
end

local function showNotice(notice: TowerRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	subtitle.Text = notice.message
	subtitle.TextColor3 = if notice.ok then Colors.SystemCyan else GOLD
	task.delay(NOTICE_SECONDS, function()
		if noticeToken == token then
			showSubtitle()
		end
	end)
end

local function openClimb()
	lastResync = os.clock()
	actionRemote:FireServer(Actions.Refresh)
	render()
end

attemptButton.Activated:Connect(function()
	local s = snapshot
	if PanelRouter.isOpen(PANEL_NAME) and s and s.nextFloor and not s.fighting and cooldownLeft(s) <= 0 then
		actionRemote:FireServer(Actions.Attempt)
	end
end)

sweepButton.Activated:Connect(function()
	local s = snapshot
	if PanelRouter.isOpen(PANEL_NAME) and s and s.sweepFloor and not s.fighting then
		actionRemote:FireServer(Actions.Sweep)
	end
end)

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: TowerRemotes.Notice?)
	local wasFighting = snapshot ~= nil and snapshot.fighting
	snapshot = newSnapshot
	render()
	if newSnapshot.fighting and not wasFighting and PanelRouter.isOpen(PANEL_NAME) then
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
	if elapsed < 1 or not PanelRouter.isOpen(PANEL_NAME) then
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

WebtoonPanel.chunkyFrame(campaign, { fill = Chrome.NavyElevated, bevel = Chrome.GoldBevel })
WebtoonPanel.chunkyFrame(progress, { fill = Chrome.NavyElevated, bevel = Chrome.GoldBevel })
for _, card in { encounter, trialStrip, schedule, festivalStrip } do
	WebtoonPanel.chunkyFrame(card, { fill = Chrome.NavyElevated, bevel = Chrome.IceBevel })
end
local trialBevel = trialStrip:FindFirstChild("ChunkyInnerBevel")
trialBorder = if trialBevel then trialBevel:FindFirstChildOfClass("UIStroke") else nil

screenGui.Parent = playerGui
showSubtitle()
render()

PanelRouter.register(HUB_PANEL, {
	roots = { hubShade },
	close = { hubBack, hubShade },
})
PanelRouter.register(PANEL_NAME, {
	roots = { shade },
	close = { closeButton, shade },
	onOpen = openClimb,
})
UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if processed or (input.KeyCode ~= Enum.KeyCode.ButtonB and input.KeyCode ~= Enum.KeyCode.Escape) then
		return
	end
	if PanelRouter.isOpen(HUB_PANEL) or PanelRouter.isOpen(PANEL_NAME) then
		-- The help GUI stays enabled during dismissal even if InfoTip already handled this input.
		local help = playerGui:FindFirstChild("MurimInfoTip")
		if help and help:IsA("ScreenGui") and help.Enabled then
			return
		end
		PanelRouter.close()
	end
end)

actionRemote:FireServer(Actions.Refresh)
