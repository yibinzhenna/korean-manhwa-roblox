--!strict

-- 每日登入印 Daily Login Seals: a dock plaque (印) with a red-dot claim badge that opens a dark lacquer
-- 7-day seal ledger. Display only: the client fires LoginSealsClaim with no arguments and renders whatever
-- snapshot the LoginSeals server service pushes back.
-- Opens when LocalPlayer.ActivePanel == "LoginSeals".

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local LoginSealsConfig = require(ReplicatedStorage.Shared.LoginSealsConfig)
local LoginSealsRemotes = require(ReplicatedStorage.Shared.LoginSealsRemotes)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Snapshot = LoginSealsRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local claimRemote = LoginSealsRemotes.getRemote(LoginSealsRemotes.CLAIM)
local syncRemote = LoginSealsRemotes.getRemote(LoginSealsRemotes.SYNC)

local Colors = UITheme.Colors
local Faces = UITheme.Faces
local TextSize = UITheme.TextSize

local PANEL_NAME = "LoginSeals"
local PANEL_TITLE = "Daily Login Seals"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 4
local RESYNC_SECONDS = 5

-- PLACEHOLDERS (art is paused): text glyphs and code-drawn shapes stand in for the dock icon, header banner,
-- per-day seal stamps and the unread claim badge. No images, no asset ids.
local PLACEHOLDER_LOGIN_SEAL_ICON = "印"
local PLACEHOLDER_LOGIN_SEAL_BANNER = "每日登入印"

local BOARD_SIZE = Vector2.new(460, 514)
local ROW_HEIGHT = 44
local ROW_GAP = 5
local ROWS_TOP = 106

local CREAM = UITheme.textOn("dark")
local GOLD = UITheme.textOn("dark", "accent")
local DIM = UITheme.textOn("dark", "soft")

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0
local noticeActive = false
local lastResync = 0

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

local function stroke(parent: GuiObject, color: Color3, transparency: number, thickness: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Transparency = transparency
	s.Thickness = thickness or 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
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

local function formatCountdown(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	return string.format("%02d:%02d:%02d", s // 3600, (s % 3600) // 60, s % 60)
end

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "LoginSealsUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local toggle = MurimFrame.dockButton(screenGui, playerGui, "LoginSeals", PLACEHOLDER_LOGIN_SEAL_ICON, "Seals")

-- PLACEHOLDER_LOGIN_SEAL_BADGE: crimson red-dot indicator driven by server-sent `snapshot.canClaim`.
local claimDot = frame(toggle, UDim2.fromOffset(12, 12), UDim2.new(1, -2, 0, 2), Colors.CinnabarBright)
claimDot.Name = "PLACEHOLDER_LOGIN_SEAL_BADGE"
claimDot.AnchorPoint = Vector2.new(0.5, 0.5)
claimDot.ZIndex = 4
claimDot.Visible = false
corner(claimDot, 6)
stroke(claimDot, Colors.Lacquer, 0, 2)

local shade = Instance.new("TextButton")
shade.Name = "LoginSealsShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Colors.Lacquer
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board = frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), Colors.Lacquer)
board.Name = "LoginSealsBoard"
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

local titleSeal = label(board, PLACEHOLDER_LOGIN_SEAL_BANNER, {
	Name = "TitleSeal",
	Position = UDim2.fromOffset(0, 12),
	Size = UDim2.new(1, 0, 0, 34),
	TextXAlignment = Enum.TextXAlignment.Center,
})
UITheme.applyHanzi(titleSeal, TextSize.Hanzi)

local title = label(board, PANEL_TITLE, {
	Name = "Title",
	Position = UDim2.fromOffset(48, 48),
	Size = UDim2.new(1, -96, 0, 24),
	TextXAlignment = Enum.TextXAlignment.Center,
})
MurimFrame.title(title, TextSize.Heading)

local subtitle = label(board, "", {
	Name = "Subtitle",
	Position = UDim2.fromOffset(20, 74),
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
InfoTip.attachBeside(closeButton, "LoginSeals")

local rule = frame(board, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 98), Colors.GoldMuted)
rule.BackgroundTransparency = 0.3

-- 7-day seal rows ---------------------------------------------------------------------------------------

type SealRowView = {
	day: number,
	strip: Frame,
	stripStroke: UIStroke,
	plaque: Frame,
	plaqueStroke: UIStroke,
	status: TextLabel,
}

local rowViews: { SealRowView } = {}
for index, seal in LoginSealsConfig.Rewards do
	local isGrand = seal.day == LoginSealsConfig.CYCLE_DAYS
	local strip = frame(
		board,
		UDim2.new(1, -32, 0, ROW_HEIGHT),
		UDim2.fromOffset(16, ROWS_TOP + (index - 1) * (ROW_HEIGHT + ROW_GAP)),
		Colors.LacquerLight
	)
	strip.Name = `Day{seal.day}`
	corner(strip, UITheme.Sizes.CornerRadiusSmall)
	local stripStroke = stroke(strip, if isGrand then Colors.Gold else Colors.GoldMuted, if isGrand then 0.25 else 0.6)

	-- PLACEHOLDER_LOGIN_SEAL_DAY_GLYPH: text hanzi plaque (一..七) standing in for seal artwork.
	local plaque = frame(strip, UDim2.fromOffset(34, 34), UDim2.new(0, 8, 0.5, -17), Colors.LacquerHover)
	plaque.Name = "PLACEHOLDER_LOGIN_SEAL_DAY_GLYPH"
	corner(plaque, UITheme.Sizes.CornerRadiusSmall)
	local plaqueStroke = stroke(plaque, Colors.GoldMuted, 0.35)
	local glyph = label(plaque, seal.hanzi, {
		Size = UDim2.fromScale(1, 1),
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	UITheme.applyHanzi(glyph, TextSize.HanziMin)

	label(strip, if isGrand then `{seal.title} · Grand Seal` else seal.title, {
		Position = UDim2.fromOffset(50, 3),
		Size = UDim2.new(1, -148, 0, 18),
		TextColor3 = if isGrand then GOLD else CREAM,
		TextSize = TextSize.Small,
	})
	label(strip, LoginSealsConfig.formatReward(seal.reward), {
		Position = UDim2.fromOffset(50, 22),
		Size = UDim2.new(1, -148, 0, 18),
		TextColor3 = if isGrand then GOLD else DIM,
		TextSize = TextSize.Caption,
	})
	local status = label(strip, "", {
		Name = "Status",
		Position = UDim2.new(1, -92, 0, 0),
		Size = UDim2.new(0, 82, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = DIM,
		TextSize = TextSize.Caption,
	})

	table.insert(rowViews, {
		day = seal.day,
		strip = strip,
		stripStroke = stripStroke,
		plaque = plaque,
		plaqueStroke = plaqueStroke,
		status = status,
	})
end

local CLAIM_TOP = ROWS_TOP + LoginSealsConfig.CYCLE_DAYS * (ROW_HEIGHT + ROW_GAP) + 5
local claimButton = Instance.new("TextButton")
claimButton.Name = "Claim"
claimButton.AutoButtonColor = false
claimButton.Size = UDim2.new(1, -32, 0, Viewport.TOUCH_MIN)
claimButton.Position = UDim2.fromOffset(16, CLAIM_TOP)
claimButton.BackgroundColor3 = Colors.Cinnabar
claimButton.FontFace = Faces.Button
claimButton.TextSize = TextSize.Button
claimButton.TextColor3 = CREAM
claimButton.Text = "Claim Seal"
claimButton.Parent = board
corner(claimButton, UITheme.Sizes.CornerRadiusSmall)
MurimFrame.button(claimButton, { textStroke = true })

-- Rendering --------------------------------------------------------------------------------------------

local function setClaimButton(text: string, ready: boolean)
	claimButton.Text = text
	claimButton.BackgroundColor3 = if ready then Colors.Cinnabar else Colors.LacquerHover
	claimButton.TextColor3 = if ready then CREAM else DIM
end

local function renderClock()
	if noticeActive then
		return
	end
	local s = snapshot
	subtitle.TextColor3 = DIM
	if not s then
		subtitle.Text = "Opening the seal ledger..."
		return
	end
	local left = s.resetsAt - Workspace:GetServerTimeNow()
	if s.canClaim then
		subtitle.Text = `Day {s.nextDay} Seal ready · Next UTC day in {formatCountdown(left)}`
		subtitle.TextColor3 = GOLD
	else
		subtitle.Text = `Stamped for today · Next seal in {formatCountdown(left)} (UTC)`
	end
end

local function render()
	local s = snapshot
	if not s then
		claimDot.Visible = false
		setClaimButton("Claim Seal", false)
		renderClock()
		return
	end

	claimDot.Visible = s.canClaim

	-- When Day 7 was just claimed today, streakIndex wrapped to 0 and canClaim is false: show all 7 as stamped.
	local completedCount = if not s.canClaim
			and s.streakIndex == 0
			and s.lastClaimDay > 0
		then LoginSealsConfig.CYCLE_DAYS
		else s.streakIndex

	for _, view in rowViews do
		local isGrand = view.day == LoginSealsConfig.CYCLE_DAYS
		if view.day <= completedCount then
			view.strip.BackgroundColor3 = Colors.LacquerLight
			view.stripStroke.Color = Colors.Jade
			view.stripStroke.Transparency = 0.45
			view.plaque.BackgroundColor3 = Colors.JadeDark
			view.plaqueStroke.Color = Colors.JadePale
			view.status.Text = "Stamped"
			view.status.TextColor3 = Colors.JadePale
		elseif s.canClaim and view.day == s.nextDay then
			view.strip.BackgroundColor3 = Colors.LacquerHover
			view.stripStroke.Color = Colors.Gold
			view.stripStroke.Transparency = 0.1
			view.plaque.BackgroundColor3 = Colors.Cinnabar
			view.plaqueStroke.Color = Colors.Gold
			view.status.Text = "Ready"
			view.status.TextColor3 = GOLD
		else
			view.strip.BackgroundColor3 = Colors.LacquerLight
			view.stripStroke.Color = if isGrand then Colors.Gold else Colors.GoldMuted
			view.stripStroke.Transparency = if isGrand then 0.35 else 0.65
			view.plaque.BackgroundColor3 = Colors.LacquerHover
			view.plaqueStroke.Color = Colors.GoldMuted
			view.status.Text = if view.day == s.nextDay then "Next" else "Upcoming"
			view.status.TextColor3 = DIM
		end
	end

	if s.canClaim then
		setClaimButton(`Claim Day {s.nextDay} Seal`, true)
	else
		setClaimButton("Stamped Today", false)
	end
	renderClock()
end

local function showNotice(notice: LoginSealsRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	noticeActive = true
	subtitle.Text = notice.message
	subtitle.TextColor3 = if notice.ok then Colors.JadePale else GOLD
	task.delay(NOTICE_SECONDS, function()
		if noticeToken == token then
			noticeActive = false
			renderClock()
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
		syncRemote:FireServer()
		render()
	elseif still then
		shade.BackgroundTransparency = 1
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
	end
end

claimButton.Activated:Connect(function()
	local s = snapshot
	if s and s.canClaim then
		claimRemote:FireServer()
	end
end)

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: LoginSealsRemotes.Notice?)
	snapshot = newSnapshot
	render()
	if notice and isOpen then
		showNotice(notice)
	end
end)

local elapsed = 0
RunService.Heartbeat:Connect(function(dt: number)
	elapsed += dt
	if elapsed < 1 then
		return
	end
	elapsed = 0
	local s = snapshot
	if s and s.resetsAt - Workspace:GetServerTimeNow() <= 0 and os.clock() - lastResync >= RESYNC_SECONDS then
		lastResync = os.clock()
		syncRemote:FireServer()
	end
	if isOpen then
		renderClock()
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
syncRemote:FireServer()
