--!strict

-- Today displays server snapshots for the campaign, daily rewards and challenges.
-- Claims and expedition requests still go to their own services.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SocialService = game:GetService("SocialService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local AgendaConfig = require(ReplicatedStorage.Shared.AgendaConfig)
local BossRushRemotes = require(ReplicatedStorage.Shared.BossRushRemotes)
local BountyRemotes = require(ReplicatedStorage.BountyRemotes)
local CompanionConfig = require(ReplicatedStorage.Shared.CompanionConfig)
local PlaytimeConfig = require(ReplicatedStorage.Shared.PlaytimeConfig)
local PlaytimeRemotes = require(ReplicatedStorage.Shared.PlaytimeRemotes)
local DuelRemotes = require(ReplicatedStorage.Shared.DuelRemotes)
local FeatRemotes = require(ReplicatedStorage.Shared.FeatRemotes)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local RaidRemotes = require(ReplicatedStorage.Shared.RaidRemotes)
local ExpeditionConfig = require(ReplicatedStorage.Shared.ExpeditionConfig)
local ExpeditionRemotes = require(ReplicatedStorage.Shared.ExpeditionRemotes)
local SeasonArcConfig = require(ReplicatedStorage.Shared.SeasonArcConfig)
local SignInConfig = require(ReplicatedStorage.Shared.SignInConfig)
local SignInRemotes = require(ReplicatedStorage.Shared.SignInRemotes)
local StoryEconomyNet = require(ReplicatedStorage.Shared.StoryEconomyNet)
local TowerRemotes = require(ReplicatedStorage.Shared.TowerRemotes)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local StorylineRemotes = require(ReplicatedStorage.Shared.StorylineRemotes)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local Chrome = UITheme.Webtoon.Chrome
local Theme = UITheme.Webtoon
local Colors = Theme.Colors
local Faces = Theme.Faces
local TextSize = Theme.TextSize

local PANEL_NAME = AgendaConfig.PANEL_NAME
local PANEL_TITLE = "Today"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
-- Seconds between two rounds of refresh requests.
local RESYNC_SECONDS = 5
local REMOTE_WAIT_SECONDS = 2
local SECONDS_PER_DAY = 86400
local STORYLINE_CAMPAIGN_INTENT = "StorylineCampaignIntent"
local BOARD_WIDTH = 684
local BOARD_PAD = 12
local ROW_HEIGHT = 60
local ROW_GAP = 6
local ACTION_WIDTH = 68
local BODY_TOP = 162
local SLATE = Color3.fromRGB(15, 29, 48)
local BORDER = Color3.fromRGB(60, 92, 120)
local ICE = Color3.fromRGB(134, 220, 255)
local LIGHT = Colors.TextLight
local DIM = Colors.TextLightMuted
local DAILY_ROWS = { "signIn", "playtime", "bounty", "expedition", "deal", "friends" }
local CHALLENGE_ROWS = { "tower", "week", "raid", "rush", "duel", "season", "feat" }

local state: AgendaConfig.State = {}
local campaignProgress: TowerCampaignConfig.Progress? = nil
local isOpen = false
local lastResync = 0
local lastDay = 0
-- True when the snapshots may be out of date (a story clear can unlock a mode).
local stale = false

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

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "AgendaUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = PanelRouter.backdrop(screenGui)
shade.Name = "AgendaShade"
shade.BackgroundColor3 = SLATE
shade.BackgroundTransparency = 1
shade.Selectable = false
PanelRouter.hide(shade)

local board = WebtoonPanel.frame(shade, {
	name = "AgendaBoard",
	surface = "dark" :: "dark",
	position = UDim2.fromScale(0.5, 0.5),
	anchorPoint = Vector2.new(0.5, 0.5),
	borderColor = BORDER,
	radius = 8,
	active = true,
})
board.BackgroundColor3 = SLATE
local boardScale = Instance.new("UIScale")
boardScale.Parent = board

-- The seasonal layout verifier supplies the original frame and button helpers.
if WebtoonPanel.titlePlaque then
	local ribbon = WebtoonPanel.titlePlaque(board, "AGENDA", { width = 240 })
	ribbon.plaque.AnchorPoint = Vector2.new(0, 0.5)
	ribbon.plaque.Position = UDim2.fromOffset(12, 25)
	ribbon.plaque.Size = UDim2.new(1, -124, 0, Chrome.RibbonHeight)
end
local subtitle = label(board, "", {
	Name = "Subtitle",
	Position = UDim2.fromOffset(16, 45),
	Size = UDim2.new(1, -32, 0, 18),
	TextColor3 = DIM,
})

local closeButton: TextButton
if WebtoonPanel.chunkyCloseButton then
	closeButton = WebtoonPanel.chunkyCloseButton(board, nil, {
		name = "Close",
		position = UDim2.new(1, -BOARD_PAD, 0, 8),
	})
else
	closeButton = Instance.new("TextButton")
	closeButton.Name = "Close"
	closeButton.Parent = board
end
closeButton.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)
InfoTip.attachBeside(closeButton, "Agenda")

local function createAction(parent: Frame, name: string, caption: string, ready: boolean): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Position = UDim2.new(1, -8, 0.5, 0)
	button.Size = UDim2.fromOffset(ACTION_WIDTH, Viewport.TOUCH_MIN)
	button.Active = ready
	button.Selectable = ready
	button.Parent = parent
	if WebtoonPanel.chunkyButton then
		WebtoonPanel.chunkyButton(button, { tone = "Navy", text = caption, minTouch = false })
	else
		button.Text = caption
	end
	return button
end

local function styleAction(button: TextButton, enabled: boolean, highlight: boolean)
	button.Active = enabled
	button.Selectable = enabled
	button.AutoButtonColor = enabled
	button.BackgroundColor3 = if highlight then Colors.SystemCyanDeep elseif Chrome then Chrome.NavyDeep else SLATE
	button.TextColor3 = if enabled then LIGHT else DIM
end

local campaign = WebtoonPanel.frame(board, {
	name = "Campaign",
	surface = "dark" :: "dark",
	borderColor = BORDER,
	radius = 5,
	position = UDim2.fromOffset(BOARD_PAD, 64),
	size = UDim2.new(1, -BOARD_PAD * 2, 0, 88),
})
if WebtoonPanel.chunkyFrame then
	WebtoonPanel.chunkyFrame(campaign, { fill = Chrome.NavyElevated, bevel = Chrome.GoldBevel })
end
label(campaign, "Manhwa Worlds", {
	Name = "Name",
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -92, 0, 25),
	FontFace = Faces.Heading,
	TextSize = 22,
})
local campaignText = label(campaign, "", {
	Name = "Progress",
	Position = UDim2.fromOffset(12, 35),
	Size = UDim2.new(1, -92, 0, 20),
	TextColor3 = ICE,
})
local campaignNext = label(campaign, "", {
	Name = "NextAct",
	Position = UDim2.fromOffset(12, 57),
	Size = UDim2.new(1, -92, 0, 21),
	TextColor3 = DIM,
})
local campaignButton = createAction(campaign, "Go", "Open", true)
styleAction(campaignButton, true, true)
campaignButton.Activated:Connect(function()
	if not PanelRouter.isOpen(PANEL_NAME) then
		return
	end
	playerGui:SetAttribute(STORYLINE_CAMPAIGN_INTENT, "tower")
	PanelRouter.open(StorylineRemotes.PANEL_NAME)
end)

local function renderCampaign()
	local progress = campaignProgress
	if not progress then
		campaignText.Text = "Campaign progress unavailable"
		campaignNext.Text = "Challenge bosses across " .. TowerCampaignConfig.WORLD_COUNT .. " worlds."
		return
	end
	local cleared = TowerCampaignConfig.totalCleared(progress)
	campaignText.Text = string.format("%d / %d acts cleared", cleared, TowerCampaignConfig.TOTAL_ACTS)
	local stage = TowerCampaignConfig.Stages[cleared + 1]
	local world = if stage then TowerCampaignConfig.getWorld(stage.worldId) else nil
	campaignNext.Text = if stage and world
		then string.format("Next: %s · Act %d", world.shortName, stage.actNumber)
		else "Campaign complete"
end

type RowView = { strip: Frame, text: TextLabel, go: TextButton }
local rows: { [string]: RowView } = {}

local function makeRow(
	id: string,
	nodeName: string,
	title: string,
	buttonName: string,
	caption: string,
	initiallyEnabled: boolean
): RowView
	local strip = WebtoonPanel.frame(board, {
		name = nodeName,
		surface = "dark" :: "dark",
		borderColor = BORDER,
		radius = 5,
	})
	if WebtoonPanel.chunkyFrame then
		WebtoonPanel.chunkyFrame(strip, { fill = Chrome.NavyElevated, bevel = Chrome.IceBevel })
	end
	label(strip, title, {
		Name = "Name",
		Position = UDim2.fromOffset(10, 5),
		Size = UDim2.new(1, -ACTION_WIDTH - 28, 0, 20),
		FontFace = Faces.Heading,
		TextSize = 17,
	})
	local text = label(strip, AgendaConfig.WAITING, {
		Name = "Text",
		Position = UDim2.fromOffset(10, 26),
		Size = UDim2.new(1, -ACTION_WIDTH - 28, 0, 29),
		TextColor3 = DIM,
		TextWrapped = true,
	})
	local go = createAction(strip, buttonName, caption, initiallyEnabled)
	styleAction(go, initiallyEnabled, false)
	local row = { strip = strip, text = text, go = go }
	rows[id] = row
	return row
end

local visibleItems: { [string]: boolean } = {}
local function displayCopy(text: string): string
	return (text:gsub("Sect Trials", "Faction Trials"):gsub("Murim Chronicles", "Legacy Campaign"))
end

for _, group in { DAILY_ROWS, CHALLENGE_ROWS } do
	for _, id in group do
		visibleItems[id] = true
	end
end
for index, entry in AgendaConfig.build({}) do
	if visibleItems[entry.id] then
		local view = makeRow(entry.id, "Row" .. index, displayCopy(entry.name), "Go", "Open", true)
		view.go.Activated:Connect(function()
			PanelRouter.open(entry.panel)
		end)
	end
end

local playtimeRow = makeRow("playtime", "Playtime", "Playtime Gifts", "Claim", "Claim", false)
local playtimeText, claimButton = playtimeRow.text, playtimeRow.go
local signInRow = makeRow("signIn", "SignIn", "Daily Sign-in", "Claim", "Claim", false)
local signInText, signInButton = signInRow.text, signInRow.go
local expeditionRow = makeRow("expedition", "Expedition", "Expedition", "Act", "Send", false)
local expeditionText, expeditionButton = expeditionRow.text, expeditionRow.go
local friendRow = makeRow("friends", "Friends", "Playing With Friends", "Invite", "Invite", true)

local function renderFriends()
	local count = CompanionConfig.readCount(player:GetAttribute(CompanionConfig.COUNT_ATTRIBUTE))
	friendRow.text.Text = CompanionConfig.describe(count)
	friendRow.text.TextColor3 = if count > 0 then ICE else DIM
end
player:GetAttributeChangedSignal(CompanionConfig.COUNT_ATTRIBUTE):Connect(renderFriends)
renderFriends()

local inviting = false
friendRow.go.Activated:Connect(function()
	if inviting or not PanelRouter.isOpen(PANEL_NAME) then
		return
	end
	inviting = true
	local ok, allowed = pcall(function(): boolean
		return SocialService:CanSendGameInviteAsync(player)
	end)
	if ok and allowed and PanelRouter.isOpen(PANEL_NAME) then
		pcall(function()
			SocialService:PromptGameInvite(player)
		end)
	end
	inviting = false
end)

local dailyHeading = label(board, "Daily rewards", {
	Name = "DailyHeading",
	FontFace = Faces.Heading,
	TextSize = 18,
	TextColor3 = ICE,
})
local challengesHeading = label(board, "Challenges", {
	Name = "ChallengesHeading",
	FontFace = Faces.Heading,
	TextSize = 18,
	TextColor3 = ICE,
})
local compact = Viewport.isPhone()
local function refreshFocus()
	local columns: { { TextButton } } = { {}, {} }
	for column, ids in { DAILY_ROWS, CHALLENGE_ROWS } do
		for _, id in ids do
			local button = rows[id].go
			if button.Selectable then
				table.insert(columns[if compact then 1 else column], button)
			end
		end
	end
	local left, right = columns[1], columns[2]
	campaignButton.NextSelectionDown = left[1] or right[1]
	closeButton.NextSelectionDown = campaignButton
	local campaignSelection = campaignButton :: any
	campaignSelection.NextSelectionUp = if compact then nil else closeButton
	for column, buttons in columns do
		local other = columns[3 - column]
		for index, button in buttons do
			local selection = button :: any
			selection.NextSelectionUp = buttons[index - 1] or campaignButton
			selection.NextSelectionDown = buttons[index + 1]
			selection.NextSelectionLeft = if column == 2 then other[math.min(index, #other)] else nil
			selection.NextSelectionRight = if column == 1 then other[math.min(index, #other)] else nil
		end
	end
end

local function measure(room: Vector2, bodyTop: number?): Vector2
	compact = Viewport.isPhone()
	local width = if compact then math.min(540, room.X) else BOARD_WIDTH
	local columnWidth = if compact then width - 2 * BOARD_PAD else (width - 3 * BOARD_PAD) / 2
	local y = bodyTop or BODY_TOP
	local function place(ids: { string }, heading: TextLabel, x: number, top: number): number
		heading.Position = UDim2.fromOffset(x, top)
		heading.Size = UDim2.fromOffset(columnWidth, 24)
		for index, id in ids do
			local strip = rows[id].strip
			strip.Position = UDim2.fromOffset(x, top + 26 + (index - 1) * (ROW_HEIGHT + ROW_GAP))
			strip.Size = UDim2.fromOffset(columnWidth, ROW_HEIGHT)
		end
		return top + 26 + #ids * (ROW_HEIGHT + ROW_GAP)
	end
	local dailyBottom = place(DAILY_ROWS, dailyHeading, BOARD_PAD, y)
	local challengeTop = if compact then dailyBottom + 8 else y
	local challengeX = if compact then BOARD_PAD else 2 * BOARD_PAD + columnWidth
	local challengesBottom = place(CHALLENGE_ROWS, challengesHeading, challengeX, challengeTop)
	local size = Vector2.new(width, math.max(dailyBottom, challengesBottom) + 8)
	board.Size = UDim2.fromOffset(size.X, size.Y)
	refreshFocus()
	return size
end

local function fitScale(): number
	if Viewport.isPhone() then
		return 1
	end
	local viewport = Viewport.safeSize()
	local size = board.Size
	return math.min(1, (viewport.Y - 32) / size.Y.Offset, (viewport.X - 32) / size.X.Offset)
end

local SEASON_ARC_HEIGHT = 94
local seasonCard = WebtoonPanel.frame(board, {
	name = "SeasonArc",
	surface = "dark" :: "dark",
	borderColor = ICE,
	radius = 5,
	position = UDim2.fromOffset(BOARD_PAD, BODY_TOP),
	size = UDim2.new(1, -BOARD_PAD * 2, 0, SEASON_ARC_HEIGHT),
})
if WebtoonPanel.chunkyFrame then
	WebtoonPanel.chunkyFrame(seasonCard, { fill = Chrome.NavyElevated, bevel = Chrome.GoldBevel })
end
seasonCard.Visible = false
local seasonTitle = label(seasonCard, "", {
	Name = "Title",
	Position = UDim2.fromOffset(12, 6),
	Size = UDim2.new(1, -24, 0, 30),
	FontFace = Faces.Heading,
	TextSize = 26,
})
local seasonWorlds = label(seasonCard, "", {
	Name = "Worlds",
	Position = UDim2.fromOffset(12, 36),
	Size = UDim2.new(1, -24, 0, 26),
	TextColor3 = ICE,
	TextSize = 25,
})
local seasonCountdown = label(seasonCard, "", {
	Name = "Countdown",
	Position = UDim2.fromOffset(12, 62),
	Size = UDim2.new(1, -24, 0, 26),
	TextColor3 = LIGHT,
	TextSize = 25,
})

local function renderSeasonArc(): boolean
	local registry = SeasonArcConfig.Registry
	local active = SeasonArcConfig.decode(registry, ReplicatedStorage:GetAttribute(SeasonArcConfig.ACTIVE_ATTRIBUTE))
	local now = Workspace:GetServerTimeNow()
	local wasVisible = seasonCard.Visible
	if active and now < active.endsAt and now < active.leaseUntil then
		local run = registry.runs[active.runId]
		local arc = registry.arcs[run.arcId]
		local worlds = {}
		for _, worldId in arc.worldIds do
			table.insert(worlds, SeasonArcConfig.WorldNames[worldId])
		end
		local seconds = math.ceil(active.endsAt - now)
		local remaining = if seconds >= SECONDS_PER_DAY
			then string.format("%dd %02dh", seconds // SECONDS_PER_DAY, seconds // 3600 % 24)
			elseif seconds >= 3600 then string.format("%dh %02dm", seconds // 3600, seconds // 60 % 60)
			else string.format("%dm %02ds", seconds // 60, seconds % 60)
		seasonTitle.Text = arc.title
		seasonWorlds.Text = table.concat(worlds, " · ")
		seasonCountdown.Text = "Ends in " .. remaining
		seasonCard.Visible = true
	else
		seasonCard.Visible = false
	end
	return seasonCard.Visible ~= wasVisible
end

local function measureAgenda(room: Vector2): Vector2
	local top = if seasonCard.Visible then BODY_TOP + SEASON_ARC_HEIGHT + 10 else BODY_TOP
	return measure(room, top)
end

local seasonSheet: PhoneSheet.Sheet
local openingScale: Tween? = nil
local function refreshSeasonArc()
	if renderSeasonArc() then
		seasonSheet.refresh()
		if not seasonSheet.hosted() then
			measureAgenda(Viewport.safeSize())
			if openingScale then
				openingScale:Cancel()
				openingScale = nil
			end
			boardScale.Scale = fitScale()
		end
	end
end

local playtime: PlaytimeRemotes.Snapshot? = nil
local playtimeWaiting = 0

-- Seconds played today, carried on from the last snapshot up to the daily reset.
local function playedSeconds(snapshot: PlaytimeRemotes.Snapshot): number
	local now = math.min(Workspace:GetServerTimeNow(), snapshot.resetsAt)
	return snapshot.seconds + math.max(now - snapshot.at, 0)
end

-- Returns true when the number of gifts waiting changed.
local function renderPlaytime(): boolean
	local snapshot = playtime
	if not snapshot then
		return false
	end
	local seconds = playedSeconds(snapshot)
	local current = Workspace:GetServerTimeNow() < snapshot.resetsAt
	local waiting = if current then PlaytimeConfig.claimable(seconds, snapshot.claimed) else 0
	playtimeText.Text = if current then PlaytimeConfig.describe(seconds, snapshot.claimed) else AgendaConfig.WAITING
	playtimeText.TextColor3 = if waiting > 0 then ICE else DIM
	styleAction(claimButton, waiting > 0, waiting > 0)
	local changed = waiting ~= playtimeWaiting
	playtimeWaiting = waiting
	return changed
end

claimButton.Activated:Connect(function()
	local snapshot = playtime
	if snapshot and playtimeWaiting > 0 and Workspace:GetServerTimeNow() < snapshot.resetsAt then
		PlaytimeRemotes.getRemote(PlaytimeRemotes.ACTION):FireServer(PlaytimeRemotes.Actions.Claim)
	end
end)

-- Daily sign-in: one gift per UTC day.
local signIn: SignInRemotes.Snapshot? = nil
local signInWaiting = false

local function renderSignIn()
	local snapshot = signIn
	if not snapshot then
		return
	end
	-- A snapshot from before midnight says nothing about today; the daily resync replaces it.
	local current = Workspace:GetServerTimeNow() < snapshot.resetsAt
	signInWaiting = snapshot.claimable and current
	signInText.Text = if current
		then SignInConfig.describe(snapshot.count, snapshot.claimable, snapshot.returning)
		else AgendaConfig.WAITING
	signInText.TextColor3 = if signInWaiting then ICE else DIM
	styleAction(signInButton, signInWaiting, signInWaiting)
end

signInButton.Activated:Connect(function()
	local snapshot = signIn
	if snapshot and signInWaiting and Workspace:GetServerTimeNow() < snapshot.resetsAt then
		SignInRemotes.getRemote(SignInRemotes.ACTION):FireServer(SignInRemotes.Actions.Claim)
	end
end)

-- Expedition availability and payout come from the server.
local expedition: ExpeditionConfig.View? = nil
-- What the button would do now: nil while the heroes are away or nobody is free.
local expeditionAction: string? = nil
local expeditionWaiting = false

local function renderExpedition()
	local view = expedition
	if not view then
		return
	end
	local now = Workspace:GetServerTimeNow()
	local away = view.returnsAt > 0
	local returned = away and now >= view.returnsAt
	expeditionWaiting = returned
	expeditionAction = if returned
		then ExpeditionRemotes.Actions.Claim
		elseif not away and view.heroes > 0 then ExpeditionRemotes.Actions.Send
		else nil
	expeditionText.Text = ExpeditionConfig.describe(view, now)
	expeditionText.TextColor3 = if returned then ICE else DIM
	expeditionButton.Text = if away then "Claim" else "Send"
	styleAction(expeditionButton, expeditionAction ~= nil, returned)
end

expeditionButton.Activated:Connect(function()
	local action = expeditionAction
	if action then
		ExpeditionRemotes.getRemote(ExpeditionRemotes.ACTION):FireServer(action)
	end
end)

-- Rendering --------------------------------------------------------------------------------------------

local function render()
	renderPlaytime()
	renderSignIn()
	renderExpedition()
	renderCampaign()
	local now = Workspace:GetServerTimeNow()
	state.now = now
	state.day = math.floor(now / SECONDS_PER_DAY)
	local items = {}
	for _, entry in AgendaConfig.build(state) do
		local view = rows[entry.id]
		if view then
			table.insert(items, entry)
			view.text.Text = displayCopy(entry.text)
			view.text.TextColor3 = if entry.alert then ICE else DIM
			styleAction(view.go, true, entry.alert)
		end
	end
	local alerts = AgendaConfig.alerts(items)
		+ (if playtimeWaiting > 0 then 1 else 0)
		+ (if signInWaiting then 1 else 0)
		+ (if expeditionWaiting then 1 else 0)
	player:SetAttribute(AgendaConfig.ALERT_ATTRIBUTE, alerts)
	subtitle.Text = if alerts > 0 then string.format("%d ready for you", alerts) else "Rewards and challenges"
	refreshFocus()
	local selected = GuiService.SelectedObject
	if isOpen and selected and selected:IsDescendantOf(board) and not selected.Selectable then
		GuiService.SelectedObject = campaignButton
	end
end

-- Each service may start at a different time. A missing remote leaves only its own snapshot unchanged.
local function requestSnapshot(folderName: string, remoteName: string, ...: string)
	task.spawn(function(...: string)
		local folder = ReplicatedStorage:WaitForChild(folderName, REMOTE_WAIT_SECONDS)
		local remote = if folder then folder:WaitForChild(remoteName, REMOTE_WAIT_SECONDS) else nil
		if remote and remote:IsA("RemoteEvent") then
			remote:FireServer(...)
		end
	end, ...)
end

-- Asks every service for a fresh snapshot (each one rolls its own day and week over first).
local function refreshAll()
	lastResync = os.clock()
	stale = false
	lastDay = math.floor(Workspace:GetServerTimeNow() / SECONDS_PER_DAY)
	requestSnapshot(BountyRemotes.FOLDER_NAME, BountyRemotes.ACTION, BountyRemotes.Actions.Sync)
	requestSnapshot(BossRushRemotes.FOLDER_NAME, BossRushRemotes.ACTION, BossRushRemotes.Actions.Refresh)
	requestSnapshot(DuelRemotes.FOLDER_NAME, DuelRemotes.ACTION, DuelRemotes.Actions.Refresh)
	requestSnapshot(RaidRemotes.FOLDER_NAME, RaidRemotes.ACTION, RaidRemotes.Actions.Refresh)
	requestSnapshot(TowerRemotes.FOLDER_NAME, TowerRemotes.ACTION, TowerRemotes.Actions.Refresh)
	requestSnapshot(StoryEconomyNet.FOLDER_NAME, StoryEconomyNet.StoryEconomySync)
	requestSnapshot(FeatRemotes.FOLDER_NAME, FeatRemotes.ACTION, FeatRemotes.Actions.Refresh)
	requestSnapshot(PlaytimeRemotes.FOLDER_NAME, PlaytimeRemotes.ACTION, PlaytimeRemotes.Actions.Refresh)
	requestSnapshot(SignInRemotes.FOLDER_NAME, SignInRemotes.ACTION, SignInRemotes.Actions.Refresh)
	requestSnapshot(ExpeditionRemotes.FOLDER_NAME, ExpeditionRemotes.ACTION, ExpeditionRemotes.Actions.Refresh)
	requestSnapshot(StorylineRemotes.FOLDER_NAME, StorylineRemotes.ACTION, StorylineRemotes.Actions.Sync)
end

local previousSelection: GuiObject? = nil
local function setOpen(open: boolean)
	if open == isOpen then
		return
	end
	isOpen = open
	local still = WebtoonPanel.isReducedMotion()
	if open then
		refreshSeasonArc()
		if GuiService.SelectedObject then
			task.defer(function()
				if isOpen then
					previousSelection = GuiService.SelectedObject
					GuiService.SelectedObject = campaignButton
				end
			end)
		end
		if still then
			shade.BackgroundTransparency = 0.45
			boardScale.Scale = fitScale()
		else
			boardScale.Scale = fitScale() * 0.96
			TweenService:Create(shade, FADE, { BackgroundTransparency = 0.45 }):Play()
			local tween = TweenService:Create(boardScale, FADE, { Scale = fitScale() })
			openingScale = tween
			tween:Play()
		end
		if os.clock() - lastResync >= RESYNC_SECONDS then
			refreshAll()
		end
		render()
	else
		local selected = GuiService.SelectedObject
		if selected and selected:IsDescendantOf(shade) then
			GuiService.SelectedObject = if previousSelection and previousSelection.Parent
				then previousSelection
				else nil
		end
		previousSelection = nil
		if still then
			shade.BackgroundTransparency = 1
		else
			TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
		end
	end
end

-- Each service's remotes appear when that service starts, so every listener waits on its own.
local function listen(getRemote: (string) -> RemoteEvent, name: string, key: string)
	task.spawn(function()
		getRemote(name).OnClientEvent:Connect(function(snapshot: unknown)
			if type(snapshot) == "table" then
				(state :: any)[key] = snapshot
				render()
			end
		end)
	end)
end
listen(BountyRemotes.getRemote, BountyRemotes.SYNC, "bounty")
listen(BossRushRemotes.getRemote, BossRushRemotes.SYNC, "rush")
listen(DuelRemotes.getRemote, DuelRemotes.SYNC, "duel")
listen(RaidRemotes.getRemote, RaidRemotes.SYNC, "raid")
listen(TowerRemotes.getRemote, TowerRemotes.SYNC, "tower")
listen(StoryEconomyNet.getRemote, StoryEconomyNet.StoryEconomySync, "shop")
listen(FeatRemotes.getRemote, FeatRemotes.SYNC, "feat")
task.spawn(function()
	StorylineRemotes.getRemote(StorylineRemotes.SYNC).OnClientEvent:Connect(function(snapshot: unknown)
		local payload = if type(snapshot) == "table" then (snapshot :: any).towerCampaign else nil
		campaignProgress = if type(payload) == "table" then TowerCampaignConfig.sanitize(payload) else nil
		render()
	end)
end)
task.spawn(function()
	PlaytimeRemotes.getRemote(PlaytimeRemotes.SYNC).OnClientEvent:Connect(function(snapshot: unknown)
		if type(snapshot) ~= "table" then
			return
		end
		local raw = snapshot :: any
		if
			type(raw.seconds) == "number"
			and type(raw.claimed) == "number"
			and type(raw.at) == "number"
			and type(raw.resetsAt) == "number"
		then
			playtime = raw
			render()
		end
	end)
end)

task.spawn(function()
	SignInRemotes.getRemote(SignInRemotes.SYNC).OnClientEvent:Connect(function(snapshot: unknown)
		if type(snapshot) ~= "table" then
			return
		end
		local raw = snapshot :: any
		if type(raw.count) == "number" and type(raw.claimable) == "boolean" and type(raw.resetsAt) == "number" then
			signIn = raw
			render()
		end
	end)
end)

task.spawn(function()
	ExpeditionRemotes.getRemote(ExpeditionRemotes.SYNC).OnClientEvent:Connect(function(view: unknown)
		if type(view) ~= "table" then
			return
		end
		local raw = view :: any
		local reward = raw.reward
		if
			type(raw.returnsAt) == "number"
			and type(raw.heroes) == "number"
			and type(reward) == "table"
			and type(reward.coins) == "number"
			and type(reward.gems) == "number"
		then
			expedition = raw
			render()
		end
	end)
end)

-- A new UTC day brings the fights back and a story clear can unlock a mode: ask again so the list and the
-- dot follow, open or not.
player:GetAttributeChangedSignal(StorylineConfig.STAGE_ATTRIBUTE):Connect(function()
	stale = true
	render()
end)
local elapsed = 0
RunService.Heartbeat:Connect(function(dt: number)
	elapsed += dt
	if elapsed < 1 then
		return
	end
	elapsed = 0
	if isOpen then
		refreshSeasonArc()
	end
	-- A gift coming due lights the dot, open or not.
	local playtimeChanged = renderPlaytime()
	local signInWasWaiting = signInWaiting
	renderSignIn()
	-- The countdown ticks, and a returned expedition lights the dot.
	local wasWaiting = expeditionWaiting
	renderExpedition()
	if playtimeChanged or signInWaiting ~= signInWasWaiting or expeditionWaiting ~= wasWaiting then
		render()
	end
	local day = math.floor(Workspace:GetServerTimeNow() / SECONDS_PER_DAY)
	if (stale or day ~= lastDay) and os.clock() - lastResync >= RESYNC_SECONDS then
		refreshAll()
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

screenGui.Parent = playerGui
renderSeasonArc()
local boardSize = measureAgenda(Viewport.safeSize())
seasonSheet = PhoneSheet.attach({
	panel = board,
	designSize = boardSize,
	scale = boardScale,
	title = PANEL_TITLE,
	style = "webtoon",
	measure = measureAgenda,
	visibleFrom = shade,
	hide = closeButton,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})
if WebtoonPanel.chunkyFrame then
	WebtoonPanel.chunkyFrame(board, { fill = Chrome.NavyDeep, bevel = Chrome.GoldBevel, shadow = true })
end
ReplicatedStorage:GetAttributeChangedSignal(SeasonArcConfig.ACTIVE_ATTRIBUTE):Connect(refreshSeasonArc)
refreshSeasonArc()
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
UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if processed or not isOpen or (input.KeyCode ~= Enum.KeyCode.Escape and input.KeyCode ~= Enum.KeyCode.ButtonB) then
		return
	end
	local help = playerGui:FindFirstChild("MurimInfoTip")
	if not (help and help:IsA("ScreenGui") and help.Enabled) then
		PanelRouter.close(PANEL_NAME)
	end
end)
task.spawn(refreshAll)
