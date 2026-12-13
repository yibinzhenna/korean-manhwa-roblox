--!strict

-- 日程 Today: a dark lacquer board listing what is left to do and to claim across the daily and weekly
-- modes, each row opening that mode's own panel. Opened from the Tower board. The rows are display only:
-- the board listens to the sync events the other panels already use, asks each service to refresh, and
-- never claims or fights for them. Its one own reward is the Play-time gift strip, claimed here. It also publishes how many rows are alerting as a LocalPlayer attribute for the Tower plaque's dot.
-- Opens when LocalPlayer.ActivePanel == "Agenda".

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SocialService = game:GetService("SocialService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local AgendaConfig = require(ReplicatedStorage.Shared.AgendaConfig)
local BossRushRemotes = require(ReplicatedStorage.Shared.BossRushRemotes)
local RealmRemotes = require(ReplicatedStorage.Shared.RealmRemotes)
local SectTrialRemotes = require(ReplicatedStorage.Shared.SectTrialRemotes)
local AllianceRemotes = require(ReplicatedStorage.Shared.AllianceRemotes)
local BountyRemotes = require(ReplicatedStorage.BountyRemotes)
local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local CompanionConfig = require(ReplicatedStorage.Shared.CompanionConfig)
local PlaytimeConfig = require(ReplicatedStorage.Shared.PlaytimeConfig)
local PlaytimeRemotes = require(ReplicatedStorage.Shared.PlaytimeRemotes)
local DuelRemotes = require(ReplicatedStorage.Shared.DuelRemotes)
local FeatRemotes = require(ReplicatedStorage.Shared.FeatRemotes)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local RaidRemotes = require(ReplicatedStorage.Shared.RaidRemotes)
local ExpeditionConfig = require(ReplicatedStorage.Shared.ExpeditionConfig)
local ExpeditionRemotes = require(ReplicatedStorage.Shared.ExpeditionRemotes)
local SignInConfig = require(ReplicatedStorage.Shared.SignInConfig)
local SignInRemotes = require(ReplicatedStorage.Shared.SignInRemotes)
local StoryEconomyNet = require(ReplicatedStorage.Shared.StoryEconomyNet)
local TowerRemotes = require(ReplicatedStorage.Shared.TowerRemotes)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local Colors = UITheme.Colors
local Faces = UITheme.Faces
local TextSize = UITheme.TextSize

local PANEL_NAME = AgendaConfig.PANEL_NAME
local PANEL_TITLE = "Today"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
-- Seconds between two rounds of refresh requests.
local RESYNC_SECONDS = 5
local SECONDS_PER_DAY = 86400
-- PLACEHOLDER (art is paused): a text glyph drawn in code stands in for the board's header art. No images,
-- no asset ids.
local PLACEHOLDER_AGENDA_BANNER = "日程"
local ROW_HEIGHT = 48
local ROW_GAP = 6
local ROWS_TOP = 112
local GO_WIDTH = 64
local INVITE_WIDTH = 84
local COMPANION_TOP = ROWS_TOP + AgendaConfig.ROW_COUNT * (ROW_HEIGHT + ROW_GAP) + 6
local PLAYTIME_TOP = COMPANION_TOP + ROW_HEIGHT + ROW_GAP
local SIGN_IN_TOP = PLAYTIME_TOP + ROW_HEIGHT + ROW_GAP
local EXPEDITION_TOP = SIGN_IN_TOP + ROW_HEIGHT + ROW_GAP
local BOARD_SIZE = Vector2.new(460, EXPEDITION_TOP + ROW_HEIGHT + 14)

local CREAM = UITheme.textOn("dark")
local GOLD = UITheme.textOn("dark", "accent")
local DIM = UITheme.textOn("dark", "soft")

local state: AgendaConfig.State = {}
local isOpen = false
local lastResync = 0
local lastDay = 0
-- True when the snapshots may be out of date (a story clear can unlock a mode).
local stale = false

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

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "AgendaUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = Instance.new("TextButton")
shade.Name = "AgendaShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Colors.Lacquer
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board = frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), Colors.Lacquer)
board.Name = "AgendaBoard"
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

local titleSeal = label(board, PLACEHOLDER_AGENDA_BANNER, {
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
InfoTip.attachBeside(closeButton, "Agenda")

local rule = frame(board, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 104), Colors.GoldMuted)
rule.BackgroundTransparency = 0.3

-- Rows -------------------------------------------------------------------------------------------------

type RowView = { name: TextLabel, text: TextLabel, go: TextButton, panel: string }
local rows: { RowView } = {}

for index, entry in AgendaConfig.build({}) do
	local strip = frame(
		board,
		UDim2.new(1, -32, 0, ROW_HEIGHT),
		UDim2.fromOffset(16, ROWS_TOP + (index - 1) * (ROW_HEIGHT + ROW_GAP)),
		Colors.LacquerLight
	)
	strip.Name = `Row{index}`
	corner(strip, UITheme.Sizes.CornerRadiusSmall)
	stroke(strip, Colors.GoldMuted, 0.6)
	local name = label(strip, entry.name, {
		Name = "Name",
		Position = UDim2.fromOffset(12, 4),
		Size = UDim2.new(1, -GO_WIDTH - 32, 0, 20),
		TextSize = TextSize.Small,
	})
	local text = label(strip, entry.text, {
		Name = "Text",
		Position = UDim2.fromOffset(12, 24),
		Size = UDim2.new(1, -GO_WIDTH - 32, 0, 20),
		TextColor3 = DIM,
		TextSize = TextSize.Caption,
	})
	local go = Instance.new("TextButton")
	go.Name = "Go"
	go.AutoButtonColor = false
	go.AnchorPoint = Vector2.new(1, 0.5)
	go.Size = UDim2.fromOffset(GO_WIDTH, Viewport.TOUCH_MIN)
	go.Position = UDim2.new(1, -2, 0.5, 0)
	go.BackgroundColor3 = Colors.LacquerHover
	go.FontFace = Faces.Button
	go.TextSize = TextSize.Small
	go.TextColor3 = CREAM
	go.Text = "Go"
	go.Parent = strip
	corner(go, UITheme.Sizes.CornerRadiusSmall)
	local view: RowView = { name = name, text = text, go = go, panel = entry.panel }
	go.Activated:Connect(function()
		PanelRouter.open(view.panel)
	end)
	rows[index] = view
end

-- 結義 Sworn Companions: friends in this server add Coins to arena waves (CompanionConfig). The count is the
-- server's; Invite opens Roblox's own invite prompt.
local companionStrip =
	frame(board, UDim2.new(1, -32, 0, ROW_HEIGHT), UDim2.fromOffset(16, COMPANION_TOP), Colors.LacquerLight)
companionStrip.Name = "Companions"
corner(companionStrip, UITheme.Sizes.CornerRadiusSmall)
stroke(companionStrip, Colors.GoldMuted, 0.6)
label(companionStrip, "Sworn Companions", {
	Name = "Name",
	Position = UDim2.fromOffset(12, 4),
	Size = UDim2.new(1, -INVITE_WIDTH - 32, 0, 20),
	TextSize = TextSize.Small,
})
local companionText = label(companionStrip, "", {
	Name = "Text",
	Position = UDim2.fromOffset(12, 24),
	Size = UDim2.new(1, -INVITE_WIDTH - 32, 0, 20),
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
})
local inviteButton = Instance.new("TextButton")
inviteButton.Name = "Invite"
inviteButton.AutoButtonColor = false
inviteButton.AnchorPoint = Vector2.new(1, 0.5)
inviteButton.Size = UDim2.fromOffset(INVITE_WIDTH, Viewport.TOUCH_MIN)
inviteButton.Position = UDim2.new(1, -2, 0.5, 0)
inviteButton.BackgroundColor3 = Colors.LacquerHover
inviteButton.FontFace = Faces.Button
inviteButton.TextSize = TextSize.Small
inviteButton.TextColor3 = CREAM
inviteButton.Text = "Invite"
inviteButton.Parent = companionStrip
corner(inviteButton, UITheme.Sizes.CornerRadiusSmall)

local function renderCompanions()
	local count = CompanionConfig.readCount(player:GetAttribute(CompanionConfig.COUNT_ATTRIBUTE))
	companionText.Text = CompanionConfig.describe(count)
	companionText.TextColor3 = if count > 0 then GOLD else DIM
end
player:GetAttributeChangedSignal(CompanionConfig.COUNT_ATTRIBUTE):Connect(renderCompanions)
renderCompanions()

local inviting = false
inviteButton.Activated:Connect(function()
	if inviting then
		return
	end
	inviting = true
	-- Both calls can fail (no friends, invites switched off, Studio): the button then does nothing.
	local ok, allowed = pcall(function(): boolean
		return SocialService:CanSendGameInviteAsync(player)
	end)
	if ok and allowed then
		pcall(function()
			SocialService:PromptGameInvite(player)
		end)
	end
	inviting = false
end)

-- 駐足 Play-time gifts: Gems for time spent in the game today (PlaytimeConfig). The server counts the time
-- and pays; the count shown here runs on from the server's last snapshot for display only.
local playtimeStrip =
	frame(board, UDim2.new(1, -32, 0, ROW_HEIGHT), UDim2.fromOffset(16, PLAYTIME_TOP), Colors.LacquerLight)
playtimeStrip.Name = "Playtime"
corner(playtimeStrip, UITheme.Sizes.CornerRadiusSmall)
stroke(playtimeStrip, Colors.GoldMuted, 0.6)
label(playtimeStrip, "Play-time Gift", {
	Name = "Name",
	Position = UDim2.fromOffset(12, 4),
	Size = UDim2.new(1, -INVITE_WIDTH - 32, 0, 20),
	TextSize = TextSize.Small,
})
local playtimeText = label(playtimeStrip, AgendaConfig.WAITING, {
	Name = "Text",
	Position = UDim2.fromOffset(12, 24),
	Size = UDim2.new(1, -INVITE_WIDTH - 32, 0, 20),
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
})
local claimButton = Instance.new("TextButton")
claimButton.Name = "Claim"
claimButton.AutoButtonColor = false
claimButton.AnchorPoint = Vector2.new(1, 0.5)
claimButton.Size = UDim2.fromOffset(INVITE_WIDTH, Viewport.TOUCH_MIN)
claimButton.Position = UDim2.new(1, -2, 0.5, 0)
claimButton.BackgroundColor3 = Colors.LacquerHover
claimButton.FontFace = Faces.Button
claimButton.TextSize = TextSize.Small
claimButton.TextColor3 = DIM
claimButton.Text = "Claim"
claimButton.Parent = playtimeStrip
corner(claimButton, UITheme.Sizes.CornerRadiusSmall)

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
	local waiting = PlaytimeConfig.claimable(seconds, snapshot.claimed)
	playtimeText.Text = PlaytimeConfig.describe(seconds, snapshot.claimed)
	playtimeText.TextColor3 = if waiting > 0 then GOLD else DIM
	claimButton.BackgroundColor3 = if waiting > 0 then Colors.Cinnabar else Colors.LacquerHover
	claimButton.TextColor3 = if waiting > 0 then CREAM else DIM
	local changed = waiting ~= playtimeWaiting
	playtimeWaiting = waiting
	return changed
end

claimButton.Activated:Connect(function()
	if playtimeWaiting > 0 then
		PlaytimeRemotes.getRemote(PlaytimeRemotes.ACTION):FireServer(PlaytimeRemotes.Actions.Claim)
	end
end)

-- 簽到 Daily sign-in: one gift a day on a 7-day cycle (SignInConfig). The server decides the day and pays.
local signInStrip =
	frame(board, UDim2.new(1, -32, 0, ROW_HEIGHT), UDim2.fromOffset(16, SIGN_IN_TOP), Colors.LacquerLight)
signInStrip.Name = "SignIn"
corner(signInStrip, UITheme.Sizes.CornerRadiusSmall)
stroke(signInStrip, Colors.GoldMuted, 0.6)
label(signInStrip, "Daily Sign-in", {
	Name = "Name",
	Position = UDim2.fromOffset(12, 4),
	Size = UDim2.new(1, -INVITE_WIDTH - 32, 0, 20),
	TextSize = TextSize.Small,
})
local signInText = label(signInStrip, AgendaConfig.WAITING, {
	Name = "Text",
	Position = UDim2.fromOffset(12, 24),
	Size = UDim2.new(1, -INVITE_WIDTH - 32, 0, 20),
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
})
local signInButton = Instance.new("TextButton")
signInButton.Name = "Claim"
signInButton.AutoButtonColor = false
signInButton.AnchorPoint = Vector2.new(1, 0.5)
signInButton.Size = UDim2.fromOffset(INVITE_WIDTH, Viewport.TOUCH_MIN)
signInButton.Position = UDim2.new(1, -2, 0.5, 0)
signInButton.BackgroundColor3 = Colors.LacquerHover
signInButton.FontFace = Faces.Button
signInButton.TextSize = TextSize.Small
signInButton.TextColor3 = DIM
signInButton.Text = "Claim"
signInButton.Parent = signInStrip
corner(signInButton, UITheme.Sizes.CornerRadiusSmall)

local signIn: SignInRemotes.Snapshot? = nil
local signInWaiting = false

local function renderSignIn()
	local snapshot = signIn
	if not snapshot then
		return
	end
	-- A snapshot from before midnight says nothing about today; the daily resync replaces it.
	signInWaiting = snapshot.claimable and Workspace:GetServerTimeNow() < snapshot.resetsAt
	signInText.Text = SignInConfig.describe(snapshot.count, snapshot.claimable, snapshot.returning)
	signInText.TextColor3 = if signInWaiting then GOLD else DIM
	signInButton.BackgroundColor3 = if signInWaiting then Colors.Cinnabar else Colors.LacquerHover
	signInButton.TextColor3 = if signInWaiting then CREAM else DIM
end

signInButton.Activated:Connect(function()
	if signInWaiting then
		SignInRemotes.getRemote(SignInRemotes.ACTION):FireServer(SignInRemotes.Actions.Claim)
	end
end)

-- 遠征 Expedition: the bench heroes leave for 8 hours and return with Coins and Gems (ExpeditionConfig).
-- The server keeps the clock, counts the heroes and pays.
local expeditionStrip =
	frame(board, UDim2.new(1, -32, 0, ROW_HEIGHT), UDim2.fromOffset(16, EXPEDITION_TOP), Colors.LacquerLight)
expeditionStrip.Name = "Expedition"
corner(expeditionStrip, UITheme.Sizes.CornerRadiusSmall)
stroke(expeditionStrip, Colors.GoldMuted, 0.6)
label(expeditionStrip, "Expedition", {
	Name = "Name",
	Position = UDim2.fromOffset(12, 4),
	Size = UDim2.new(1, -INVITE_WIDTH - 32, 0, 20),
	TextSize = TextSize.Small,
})
local expeditionText = label(expeditionStrip, AgendaConfig.WAITING, {
	Name = "Text",
	Position = UDim2.fromOffset(12, 24),
	Size = UDim2.new(1, -INVITE_WIDTH - 32, 0, 20),
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
})
local expeditionButton = Instance.new("TextButton")
expeditionButton.Name = "Act"
expeditionButton.AutoButtonColor = false
expeditionButton.AnchorPoint = Vector2.new(1, 0.5)
expeditionButton.Size = UDim2.fromOffset(INVITE_WIDTH, Viewport.TOUCH_MIN)
expeditionButton.Position = UDim2.new(1, -2, 0.5, 0)
expeditionButton.BackgroundColor3 = Colors.LacquerHover
expeditionButton.FontFace = Faces.Button
expeditionButton.TextSize = TextSize.Small
expeditionButton.TextColor3 = DIM
expeditionButton.Text = "Send"
expeditionButton.Parent = expeditionStrip
corner(expeditionButton, UITheme.Sizes.CornerRadiusSmall)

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
	expeditionText.TextColor3 = if returned then GOLD else DIM
	expeditionButton.Text = if away then "Claim" else "Send"
	expeditionButton.BackgroundColor3 = if expeditionAction then Colors.Cinnabar else Colors.LacquerHover
	expeditionButton.TextColor3 = if expeditionAction then CREAM else DIM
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
	local now = Workspace:GetServerTimeNow()
	state.now = now
	state.day = math.floor(now / SECONDS_PER_DAY)
	local highestStage = player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)
	state.story = if type(highestStage) == "number" then { highestStage = highestStage } else nil
	local items = AgendaConfig.build(state)
	local alerts = AgendaConfig.alerts(items)
		+ (if playtimeWaiting > 0 then 1 else 0)
		+ (if signInWaiting then 1 else 0)
		+ (if expeditionWaiting then 1 else 0)
	player:SetAttribute(AgendaConfig.ALERT_ATTRIBUTE, alerts)
	for index, entry in items do
		local view = rows[index]
		view.text.Text = entry.text
		view.text.TextColor3 = if entry.alert then GOLD else DIM
		view.name.TextColor3 = if entry.locked then DIM else CREAM
		view.go.BackgroundColor3 = if entry.alert then Colors.Cinnabar else Colors.LacquerHover
		view.go.TextColor3 = if entry.locked then DIM else CREAM
	end
	subtitle.Text = if alerts > 0 then "Gold rows have something waiting." else "Nothing is waiting right now."
end

-- Asks every service for a fresh snapshot (each one rolls its own day and week over first).
local function refreshAll()
	lastResync = os.clock()
	stale = false
	lastDay = math.floor(Workspace:GetServerTimeNow() / SECONDS_PER_DAY)
	BountyRemotes.getRemote(BountyRemotes.ACTION):FireServer(BountyRemotes.Actions.Sync)
	BossRushRemotes.getRemote(BossRushRemotes.ACTION):FireServer(BossRushRemotes.Actions.Refresh)
	RealmRemotes.getRemote(RealmRemotes.ACTION):FireServer(RealmRemotes.Actions.Refresh)
	SectTrialRemotes.getRemote(SectTrialRemotes.ACTION):FireServer(SectTrialRemotes.Actions.Refresh)
	AllianceRemotes.getRemote(AllianceRemotes.ACTION):FireServer(AllianceRemotes.Actions.Refresh)
	DuelRemotes.getRemote(DuelRemotes.ACTION):FireServer(DuelRemotes.Actions.Refresh)
	RaidRemotes.getRemote(RaidRemotes.ACTION):FireServer(RaidRemotes.Actions.Refresh)
	TowerRemotes.getRemote(TowerRemotes.ACTION):FireServer(TowerRemotes.Actions.Refresh)
	StoryEconomyNet.getRemote(StoryEconomyNet.StoryEconomySync):FireServer()
	FeatRemotes.getRemote(FeatRemotes.ACTION):FireServer(FeatRemotes.Actions.Refresh)
	PlaytimeRemotes.getRemote(PlaytimeRemotes.ACTION):FireServer(PlaytimeRemotes.Actions.Refresh)
	SignInRemotes.getRemote(SignInRemotes.ACTION):FireServer(SignInRemotes.Actions.Refresh)
	ExpeditionRemotes.getRemote(ExpeditionRemotes.ACTION):FireServer(ExpeditionRemotes.Actions.Refresh)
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
		if os.clock() - lastResync >= RESYNC_SECONDS then
			refreshAll()
		end
		render()
	elseif still then
		shade.BackgroundTransparency = 1
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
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
listen(RealmRemotes.getRemote, RealmRemotes.SYNC, "realm")
listen(SectTrialRemotes.getRemote, SectTrialRemotes.SYNC, "trials")
listen(AllianceRemotes.getRemote, AllianceRemotes.SYNC, "alliance")
listen(DuelRemotes.getRemote, DuelRemotes.SYNC, "duel")
listen(RaidRemotes.getRemote, RaidRemotes.SYNC, "raid")
listen(TowerRemotes.getRemote, TowerRemotes.SYNC, "tower")
listen(StoryEconomyNet.getRemote, StoryEconomyNet.StoryEconomySync, "shop")
listen(FeatRemotes.getRemote, FeatRemotes.SYNC, "feat")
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
	-- A gift coming due lights the dot, open or not.
	if renderPlaytime() then
		render()
	end
	-- The countdown ticks, and a returned expedition lights the dot.
	local wasWaiting = expeditionWaiting
	renderExpedition()
	if expeditionWaiting ~= wasWaiting then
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
task.spawn(refreshAll)
