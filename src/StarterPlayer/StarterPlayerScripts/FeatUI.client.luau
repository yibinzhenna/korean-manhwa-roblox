--!strict

-- 功績 Feats: a dark lacquer board with one row per track: the next goal, the progress toward it, what it
-- pays and a Claim button. Opened from the Tower board. Display only: the client sends an action name and,
-- for a claim, the track's id; the progress, the tier and the reward are decided by the Feats service.
-- Opens when LocalPlayer.ActivePanel == "Feats".

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local FeatConfig = require(ReplicatedStorage.Shared.FeatConfig)
local FeatRemotes = require(ReplicatedStorage.Shared.FeatRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Snapshot = FeatRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = FeatRemotes.getRemote(FeatRemotes.ACTION)
local syncRemote = FeatRemotes.getRemote(FeatRemotes.SYNC)

local Colors = UITheme.Colors
local Faces = UITheme.Faces
local TextSize = UITheme.TextSize
local Actions = FeatRemotes.Actions

local PANEL_NAME = FeatRemotes.PANEL_NAME
local PANEL_TITLE = "Feats"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 4
-- PLACEHOLDER (art is paused): a text glyph drawn in code stands in for the board's header art. No images,
-- no asset ids.
local PLACEHOLDER_FEAT_BANNER = "功績"
local BOARD_SIZE = Vector2.new(460, 516)
local CLAIM_WIDTH = 88
local ROW_GAP = 6
local ROWS_TOP = 112
local RUNG_HEIGHT = 58

local CREAM = UITheme.textOn("dark")
local GOLD = UITheme.textOn("dark", "accent")
local DIM = UITheme.textOn("dark", "soft")

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0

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

local function formatNumber(value: number): string
	local text = string.format("%d", value)
	local grouped = string.gsub(string.reverse(text), "(%d%d%d)", "%1,")
	return (string.gsub(string.reverse(grouped), "^,", ""))
end

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "FeatUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = Instance.new("TextButton")
shade.Name = "FeatShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Colors.Lacquer
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board = frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), Colors.Lacquer)
board.Name = "FeatBoard"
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

local titleSeal = label(board, PLACEHOLDER_FEAT_BANNER, {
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
InfoTip.attachBeside(closeButton, "Feats")

local rule = frame(board, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 104), Colors.GoldMuted)
rule.BackgroundTransparency = 0.3

-- One track: its next goal with the progress on the right of the text, the reward underneath, and a button.
type TrackRow = { name: TextLabel, detail: TextLabel, button: TextButton }
local trackRows: { [string]: TrackRow } = {}
local onClaim: (trackId: string) -> ()
for index, track in FeatConfig.Tracks do
	local strip = frame(
		board,
		UDim2.new(1, -32, 0, RUNG_HEIGHT),
		UDim2.fromOffset(16, ROWS_TOP + (index - 1) * (RUNG_HEIGHT + ROW_GAP)),
		Colors.LacquerLight
	)
	strip.Name = `Track_{track.id}`
	corner(strip, UITheme.Sizes.CornerRadiusSmall)
	stroke(strip, Colors.GoldMuted, 0.6)
	local button = Instance.new("TextButton")
	button.Name = "Claim"
	button.AutoButtonColor = false
	button.AnchorPoint = Vector2.new(1, 0.5)
	button.Size = UDim2.fromOffset(CLAIM_WIDTH, Viewport.TOUCH_MIN)
	button.Position = UDim2.new(1, -8, 0.5, 0)
	button.BackgroundColor3 = Colors.LacquerHover
	button.FontFace = Faces.Button
	button.TextSize = TextSize.Small
	button.TextColor3 = DIM
	button.Text = "Claim"
	button.Parent = strip
	corner(button, UITheme.Sizes.CornerRadiusSmall)
	MurimFrame.button(button, { textStroke = true })
	button.Activated:Connect(function()
		onClaim(track.id)
	end)
	trackRows[track.id] = {
		name = label(strip, track.title, {
			Name = "Goal",
			Position = UDim2.fromOffset(12, 6),
			Size = UDim2.new(1, -(CLAIM_WIDTH + 28), 0, 22),
			TextSize = TextSize.Body,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}),
		detail = label(strip, "", {
			Name = "Detail",
			Position = UDim2.fromOffset(12, 30),
			Size = UDim2.new(1, -(CLAIM_WIDTH + 28), 0, 20),
			TextColor3 = DIM,
			TextSize = TextSize.Caption,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}),
		button = button,
	}
end

-- Rendering --------------------------------------------------------------------------------------------

local function render()
	local s = snapshot
	for _, track in FeatConfig.Tracks do
		local trackRow = trackRows[track.id]
		local best = if s then s.best[track.id] or 0 else 0
		local claimed = if s then s.claimed[track.id] or 0 else 0
		local tier = claimed + 1
		local ready = s ~= nil and tier <= FeatConfig.reached(track, best)
		if tier > #track.thresholds then
			trackRow.name.Text = `{track.title} · complete`
			trackRow.name.TextColor3 = DIM
			trackRow.detail.Text = `All {#track.thresholds} feats claimed.`
			trackRow.button.Text = "Done"
		else
			trackRow.name.Text = FeatConfig.goalText(track, tier)
			trackRow.name.TextColor3 = if ready then GOLD else CREAM
			trackRow.detail.Text = `{formatNumber(math.min(best, track.thresholds[tier]))} / {formatNumber(
				track.thresholds[tier]
			)} · {FeatConfig.formatReward(FeatConfig.reward(track, tier))}`
			trackRow.button.Text = "Claim"
		end
		trackRow.button.BackgroundColor3 = if ready then Colors.Cinnabar else Colors.LacquerHover
		trackRow.button.TextColor3 = if ready then CREAM else DIM
	end
end

local function showSubtitle()
	subtitle.Text = "Long goals. Each pays once, in order."
	subtitle.TextColor3 = DIM
end

local function showNotice(notice: FeatRemotes.Notice)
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
		actionRemote:FireServer(Actions.Refresh)
		render()
	elseif still then
		shade.BackgroundTransparency = 1
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
	end
end

onClaim = function(trackId: string)
	local s = snapshot
	local track = FeatConfig.get(trackId)
	if s and track and (s.claimed[trackId] or 0) < FeatConfig.reached(track, s.best[trackId] or 0) then
		actionRemote:FireServer(Actions.Claim, trackId)
	end
end

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: FeatRemotes.Notice?)
	snapshot = newSnapshot
	render()
	if notice and isOpen then
		showNotice(notice)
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
