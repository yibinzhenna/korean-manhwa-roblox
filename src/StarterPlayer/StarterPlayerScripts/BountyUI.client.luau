--!strict

-- Daily Bounties scroll: a compact crimson-lacquer button beside the bottom-right stack (gold dot when anything is
-- claimable) that opens a parchment scroll with the five daily bounties and the two Daily Completion Chests.
-- Display only: the client sends (action, id) and renders whatever the server syncs back.
-- Opens when LocalPlayer.ActivePanel == "Bounties".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local BountyConfig = require(ReplicatedStorage.BountyConfig)
local BountyRemotes = require(ReplicatedStorage.BountyRemotes)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)

type Snapshot = BountyRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = BountyRemotes.getRemote(BountyRemotes.ACTION)
local syncRemote = BountyRemotes.getRemote(BountyRemotes.SYNC)

local Colors = UITheme.Colors
local Faces = UITheme.Faces
local Actions = BountyRemotes.Actions

local PANEL_NAME = "Bounties"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 3
local RESYNC_SECONDS = 5

local INK = Colors.Lacquer
local INK_SOFT = Colors.Lacquer:Lerp(Colors.ParchmentDim, 0.4)
local CRIMSON = Colors.Cinnabar
local CRIMSON_DEEP = Colors.LacquerLight
local ROW_COLOR = Colors.Parchment:Lerp(Colors.ParchmentDim, 0.25)
local TRACK_COLOR = Colors.ParchmentDim:Lerp(Colors.Lacquer, 0.15)
local OK_COLOR = Colors.JadeDark
local FAIL_COLOR = Colors.Cinnabar

local SCROLL_SIZE = Vector2.new(480, 560)

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0
local noticeActive = false
local lastResync = 0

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
	l.TextColor3 = INK
	l.TextSize = UITheme.Sizes.BodyText
	l.TextTruncate = Enum.TextTruncate.AtEnd
	l.Text = text
	for key, value in props do
		(l :: any)[key] = value
	end
	l.Parent = parent
	return l
end

local function claimButton(parent: Instance, size: UDim2, position: UDim2): (TextButton, UIStroke)
	local b = Instance.new("TextButton")
	b.AutoButtonColor = false
	b.Size = size
	b.Position = position
	b.BackgroundColor3 = CRIMSON
	b.FontFace = Faces.Button
	b.TextSize = 16
	b.TextColor3 = Colors.Parchment
	b.Text = "Claim"
	b.Parent = parent
	corner(b, 4)
	local s = stroke(b, Colors.GoldMuted, 0.2)
	MurimFrame.button(b, { textStroke = true })
	return b, s
end

-- Claim button looks: "ready" crimson lacquer, "waiting" muted parchment, "done" quiet gold text.
local function styleClaim(b: TextButton, s: UIStroke, state: string, waitingText: string)
	if state == "ready" then
		b.BackgroundTransparency = 0
		b.BackgroundColor3 = CRIMSON
		b.TextColor3 = Colors.Parchment
		b.Text = "Claim"
		s.Transparency = 0.1
	elseif state == "done" then
		b.BackgroundTransparency = 1
		b.TextColor3 = Colors.GoldMuted:Lerp(INK, 0.25)
		b.Text = "Claimed"
		s.Transparency = 0.55
	else
		b.BackgroundTransparency = 0
		b.BackgroundColor3 = TRACK_COLOR
		b.TextColor3 = INK_SOFT
		b.Text = waitingText
		s.Transparency = 0.6
	end
end

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "BountyUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

-- Button ----------------------------------------------------------------------------------------------

local toggle = MurimFrame.dockButton(screenGui, playerGui, "Bounty", "賞", "Bounty")

local unreadDot = frame(toggle, UDim2.fromOffset(12, 12), UDim2.new(1, -2, 0, 2), Colors.Gold)
unreadDot.AnchorPoint = Vector2.new(0.5, 0.5)
unreadDot.Visible = false
corner(unreadDot, 6)
stroke(unreadDot, CRIMSON_DEEP, 0, 2)

local tooltip = frame(toggle, UDim2.fromOffset(116, 22), UDim2.new(0.5, 0, 0, -6), Colors.Parchment)
tooltip.AnchorPoint = Vector2.new(0.5, 1)
tooltip.Visible = false
corner(tooltip, 4)
stroke(tooltip, Colors.GoldMuted, 0.3)
label(tooltip, "Daily Bounties", {
	Size = UDim2.fromScale(1, 1),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextSize = 15,
})

toggle.MouseEnter:Connect(function()
	tooltip.Visible = not isOpen
end)
toggle.MouseLeave:Connect(function()
	tooltip.Visible = false
end)

-- Scroll ----------------------------------------------------------------------------------------------

local shade = Instance.new("TextButton")
shade.Name = "BountyShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Colors.Lacquer
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local scroll = frame(shade, UDim2.fromOffset(SCROLL_SIZE.X, SCROLL_SIZE.Y), UDim2.fromScale(0.5, 0.5))
scroll.Name = "BountyScroll"
scroll.AnchorPoint = Vector2.new(0.5, 0.5)
scroll.Active = true
local scrollScale = Instance.new("UIScale")
scrollScale.Parent = scroll

local function fitScale(): number
	if Viewport.isPhone() then
		-- The phone sheet shows the scroll at its design size and scrolls instead of shrinking it.
		return 1
	end
	local camera = Workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	return math.min(1, (viewport.Y - 32) / SCROLL_SIZE.Y, (viewport.X - 32) / SCROLL_SIZE.X)
end

local body = frame(scroll, UDim2.new(1, -20, 1, -20), UDim2.fromOffset(10, 10), Colors.Parchment)
body.Active = true
stroke(body, Colors.GoldMuted, 0.2, 1.5)

MurimFrame.roller(scroll, UDim2.new(), nil, 3)
MurimFrame.roller(scroll, UDim2.fromScale(0, 1), Vector2.new(0, 1), 3)
MurimFrame.dress(body, { rollers = false })

label(body, "Daily Bounties", {
	Position = UDim2.fromOffset(0, 16),
	Size = UDim2.new(1, 0, 0, 30),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = CRIMSON_DEEP,
	TextSize = 28,
})
local subtitle = label(body, "", {
	Position = UDim2.fromOffset(40, 46),
	Size = UDim2.new(1, -80, 0, 18),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = INK_SOFT,
	TextSize = 15,
})

local closeButton = Instance.new("TextButton")
closeButton.AutoButtonColor = false
closeButton.Size = UDim2.fromOffset(28, 28)
closeButton.Position = UDim2.new(1, -42, 0, 18)
closeButton.BackgroundColor3 = CRIMSON
closeButton.FontFace = Faces.Title
closeButton.TextSize = 15
closeButton.TextColor3 = Colors.Parchment
closeButton.Text = UITheme.Glyphs.Close
closeButton.Parent = body
MurimFrame.closeSeal(closeButton)
InfoTip.attachBeside(closeButton, "Bounties")

local claimAllButton, claimAllStroke = claimButton(body, UDim2.fromOffset(84, 28), UDim2.fromOffset(16, 18))
claimAllButton.Name = "ClaimAll"
claimAllButton.TextSize = 15
Viewport.adapt(
	claimAllButton,
	{ Size = UDim2.fromOffset(84, 28), Position = UDim2.fromOffset(16, 18) },
	{ Size = UDim2.fromOffset(84, Viewport.TOUCH_MIN), Position = UDim2.fromOffset(16, 2) }
)
claimAllButton.Activated:Connect(function()
	local s = snapshot
	if s and BountyConfig.hasClaimable(BountyRemotes.toSaveData(s)) then
		actionRemote:FireServer(Actions.ClaimAll)
	end
end)

local rule = frame(body, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 72), Colors.GoldMuted)
rule.BackgroundTransparency = 0.3

type RowView = {
	bounty: BountyConfig.Bounty,
	count: TextLabel,
	fill: Frame,
	button: TextButton,
	buttonStroke: UIStroke,
}

local ROW_HEIGHT = 62
local ROW_GAP = 6
local ROWS_TOP = 82

local rowViews: { RowView } = {}
for index, bounty in BountyConfig.Bounties do
	local row = frame(
		body,
		UDim2.new(1, -32, 0, ROW_HEIGHT),
		UDim2.fromOffset(16, ROWS_TOP + (index - 1) * (ROW_HEIGHT + ROW_GAP)),
		ROW_COLOR
	)
	row.Name = bounty.id
	corner(row, 6)
	stroke(row, Colors.GoldMuted, 0.5)

	local seal = frame(row, UDim2.fromOffset(40, 40), UDim2.new(0, 10, 0.5, -20), CRIMSON)
	corner(seal, 6)
	stroke(seal, Colors.GoldMuted, 0.2)
	label(seal, bounty.glyph, {
		Size = UDim2.fromScale(1, 1),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = UITheme.Colors.HanziCream,
		TextSize = UITheme.TextSize.HanziMin,
		FontFace = Faces.Hanzi,
	})

	label(row, bounty.title, {
		Position = UDim2.fromOffset(60, 7),
		Size = UDim2.new(1, -170, 0, 20),
		TextSize = 18,
	})
	label(row, BountyConfig.formatReward(bounty.reward), {
		Position = UDim2.fromOffset(60, 27),
		Size = UDim2.new(1, -210, 0, 14),
		TextColor3 = CRIMSON,
		TextSize = 15,
	})
	local count = label(row, "", {
		Position = UDim2.new(1, -150, 0, 27),
		Size = UDim2.fromOffset(40, 14),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = INK_SOFT,
		TextSize = 15,
	})

	local track = frame(row, UDim2.new(1, -170, 0, 8), UDim2.fromOffset(60, 45), TRACK_COLOR)
	corner(track, 4)
	local fill = frame(track, UDim2.fromScale(0, 1), UDim2.new(), CRIMSON)
	corner(fill, 4)

	local button, buttonStroke = claimButton(row, UDim2.fromOffset(88, 30), UDim2.new(1, -98, 0.5, -15))
	Viewport.adapt(
		button,
		{ Size = UDim2.fromOffset(88, 30), Position = UDim2.new(1, -98, 0.5, -15) },
		{ Size = UDim2.fromOffset(88, Viewport.TOUCH_MIN), Position = UDim2.new(1, -98, 0.5, -Viewport.TOUCH_MIN / 2) }
	)
	button.Activated:Connect(function()
		local s = snapshot
		if s and BountyConfig.isBountyClaimable(BountyRemotes.toSaveData(s), bounty) then
			actionRemote:FireServer(Actions.Claim, bounty.id)
		end
	end)

	table.insert(rowViews, {
		bounty = bounty,
		count = count,
		fill = fill,
		button = button,
		buttonStroke = buttonStroke,
	})
end

-- Daily Completion Chests -------------------------------------------------------------------------------

local CHEST_TOP = ROWS_TOP + #BountyConfig.Bounties * (ROW_HEIGHT + ROW_GAP) + 6
local totalBounties = #BountyConfig.Bounties

label(body, "Daily Completion", {
	Position = UDim2.fromOffset(16, CHEST_TOP),
	Size = UDim2.new(0.5, -16, 0, 20),
	TextColor3 = CRIMSON_DEEP,
	TextSize = 18,
})
local completionCount = label(body, "", {
	Position = UDim2.new(0.5, 0, 0, CHEST_TOP),
	Size = UDim2.new(0.5, -16, 0, 20),
	TextXAlignment = Enum.TextXAlignment.Right,
	TextColor3 = INK_SOFT,
	TextSize = 15,
})

local completionTrack = frame(body, UDim2.new(1, -40, 0, 8), UDim2.fromOffset(20, CHEST_TOP + 26), TRACK_COLOR)
corner(completionTrack, 4)
local completionFill = frame(completionTrack, UDim2.fromScale(0, 1), UDim2.new(), Colors.GoldMuted)
corner(completionFill, 4)

type ChestView = {
	chest: BountyConfig.Chest,
	marker: Frame,
	button: TextButton,
	buttonStroke: UIStroke,
}

local chestViews: { ChestView } = {}
for index, chest in BountyConfig.Chests do
	local marker =
		frame(completionTrack, UDim2.fromOffset(10, 10), UDim2.fromScale(chest.required / totalBounties, 0.5))
	marker.AnchorPoint = Vector2.new(0.5, 0.5)
	marker.Rotation = 45
	marker.BackgroundTransparency = 0
	marker.BackgroundColor3 = Colors.Parchment
	stroke(marker, CRIMSON_DEEP, 0, 1.5)

	local x = if index == 1 then UDim.new(0, 16) else UDim.new(0.5, 6)
	local card = frame(body, UDim2.new(0.5, -22, 0, 56), UDim2.new(x, UDim.new(0, CHEST_TOP + 44)), ROW_COLOR)
	card.Name = chest.id
	corner(card, 6)
	stroke(card, CRIMSON, 0.35)
	local chestTitle = label(card, `匣  {chest.title}`, {
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.new(1, -90, 0, 22),
		TextColor3 = CRIMSON_DEEP,
		TextSize = 17,
	})
	-- On a phone the half-width card is too narrow for the seal and the name: the name alone, a size down.
	Viewport.adapt(chestTitle, { Text = `匣  {chest.title}`, TextSize = 17 }, { Text = chest.title, TextSize = 15 })
	local reward = label(card, BountyConfig.formatReward(chest.reward), {
		Position = UDim2.fromOffset(10, 32),
		Size = UDim2.new(1, -20, 0, 16),
		TextColor3 = CRIMSON,
		TextSize = 15,
	})
	local button, buttonStroke = claimButton(card, UDim2.fromOffset(70, 24), UDim2.new(1, -78, 0, 6))
	-- Phone: the claim seal fills the card's height, so the reward line stops short of it.
	Viewport.adapt(button, { Size = UDim2.fromOffset(70, 24) }, { Size = UDim2.fromOffset(70, Viewport.TOUCH_MIN) })
	Viewport.adapt(reward, { Size = UDim2.new(1, -20, 0, 16) }, { Size = UDim2.new(1, -96, 0, 16) })
	button.TextSize = 15
	button.Activated:Connect(function()
		local s = snapshot
		if s and BountyConfig.isChestClaimable(BountyRemotes.toSaveData(s), chest) then
			actionRemote:FireServer(Actions.ClaimChest, chest.id)
		end
	end)

	table.insert(chestViews, { chest = chest, marker = marker, button = button, buttonStroke = buttonStroke })
end

-- Rendering -------------------------------------------------------------------------------------------

local function formatCountdown(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	return string.format("%02d:%02d:%02d", s // 3600, (s % 3600) // 60, s % 60)
end

local function renderCountdown()
	if noticeActive then
		return
	end
	local s = snapshot
	subtitle.TextColor3 = INK_SOFT
	if not s then
		subtitle.Text = "Unrolling the bounty board…"
		return
	end
	subtitle.Text = `日課  ·  Renews in {formatCountdown(s.resetsAt - Workspace:GetServerTimeNow())} (UTC)`
end

local function render()
	local s = snapshot
	if not s then
		unreadDot.Visible = false
		renderCountdown()
		return
	end
	local save = BountyRemotes.toSaveData(s)
	local anyReady = BountyConfig.hasClaimable(save)
	unreadDot.Visible = anyReady
	styleClaim(claimAllButton, claimAllStroke, if anyReady then "ready" else "waiting", "Claim all")
	if anyReady then
		claimAllButton.Text = "Claim all"
	end

	for _, view in rowViews do
		local bounty = view.bounty
		local progress = BountyConfig.getProgress(save, bounty)
		view.count.Text = `{progress}/{bounty.target}`
		view.fill.Size = UDim2.fromScale(progress / bounty.target, 1)
		view.fill.BackgroundColor3 = if progress >= bounty.target then Colors.GoldMuted else CRIMSON
		local state = if save.claimed[bounty.id]
			then "done"
			elseif BountyConfig.isBountyClaimable(save, bounty) then "ready"
			else "waiting"
		styleClaim(view.button, view.buttonStroke, state, "Claim")
	end

	local claimedCount = BountyConfig.countClaimed(save)
	completionCount.Text = `{claimedCount}/{totalBounties} claimed`
	completionFill.Size = UDim2.fromScale(claimedCount / totalBounties, 1)
	for _, view in chestViews do
		local chest = view.chest
		view.marker.BackgroundColor3 = if claimedCount >= chest.required then Colors.Gold else Colors.Parchment
		local state = if save.chests[chest.id]
			then "done"
			elseif BountyConfig.isChestClaimable(save, chest) then "ready"
			else "waiting"
		styleClaim(view.button, view.buttonStroke, state, `{chest.required}/{totalBounties}`)
	end
	renderCountdown()
end

local function showNotice(notice: BountyRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	noticeActive = true
	subtitle.Text = notice.text
	subtitle.TextColor3 = if notice.ok then OK_COLOR else FAIL_COLOR
	task.delay(NOTICE_SECONDS, function()
		if noticeToken == token then
			noticeActive = false
			renderCountdown()
		end
	end)
end

local function setOpen(open: boolean)
	if open == isOpen then
		return
	end
	isOpen = open
	tooltip.Visible = false
	if open then
		scrollScale.Scale = fitScale() * 0.96
		TweenService:Create(shade, FADE, { BackgroundTransparency = 0.45 }):Play()
		TweenService:Create(scrollScale, FADE, { Scale = fitScale() }):Play()
		lastResync = os.clock()
		actionRemote:FireServer(Actions.Sync)
		render()
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
	end
end

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: BountyRemotes.Notice?)
	snapshot = newSnapshot
	render()
	if notice and isOpen then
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
		actionRemote:FireServer(Actions.Sync)
	end
	renderCountdown()
end)

local function onViewportChanged()
	if isOpen then
		scrollScale.Scale = fitScale()
	end
end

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
	panel = scroll,
	designSize = SCROLL_SIZE,
	scale = scrollScale,
	title = "Daily Bounties",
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
actionRemote:FireServer(Actions.Sync)
