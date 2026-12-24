--!strict

-- Daily Bounties and completion rewards rendered from the server's snapshot.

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
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Snapshot = BountyRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = BountyRemotes.getRemote(BountyRemotes.ACTION)
local syncRemote = BountyRemotes.getRemote(BountyRemotes.SYNC)

local Chrome = UITheme.Webtoon.Chrome
local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces
local TextSize = UITheme.Webtoon.TextSize
local Actions = BountyRemotes.Actions

local PANEL_NAME = "Bounties"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 3
local RESYNC_SECONDS = 5

local SLATE = Chrome.NavyDeep
local TILE = Chrome.NavyElevated
local BORDER = Color3.fromRGB(60, 92, 120)
local ICE = Color3.fromRGB(134, 220, 255)
local LIGHT = Colors.TextLight
local DIM = Colors.TextLightMuted
local TRACK_COLOR = Colors.PanelDark

local ROW_HEIGHT = 80
local ROW_GAP = 10
local ROWS_TOP = 124
local CHEST_TOP = ROWS_TOP + #BountyConfig.Bounties * (ROW_HEIGHT + ROW_GAP) + 6
local CHEST_HEIGHT = 56
local CHEST_ROWS_TOP = CHEST_TOP + 44
local SCROLL_SIZE = Vector2.new(480, CHEST_ROWS_TOP + #BountyConfig.Chests * (CHEST_HEIGHT + ROW_GAP) + 8)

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

local function claimButton(parent: Instance, size: UDim2, position: UDim2): (TextButton, UIStroke)
	local b = Instance.new("TextButton")
	b.Size = size
	b.Position = position
	b.Parent = parent
	local s = WebtoonPanel.chunkyButton(b, { tone = "Gold", text = "Claim" })
	b.Active = false
	b.Selectable = false
	b.AutoButtonColor = false
	b.BackgroundColor3 = TRACK_COLOR
	b.TextColor3 = DIM
	return b, s
end

local function styleClaim(b: TextButton, s: UIStroke, state: string, waitingText: string)
	local ready = state == "ready"
	b.Active = ready
	b.Selectable = ready
	b.AutoButtonColor = ready
	if state == "ready" then
		b.BackgroundTransparency = 0
		b.BackgroundColor3 = Chrome.RibbonFill
		b.TextColor3 = Chrome.InkOuter
		b.Text = "Claim"
		s.Transparency = 0.1
	elseif state == "done" then
		b.BackgroundTransparency = 1
		b.TextColor3 = ICE
		b.Text = "Claimed"
		s.Transparency = 0.55
	else
		b.BackgroundTransparency = 0
		b.BackgroundColor3 = TRACK_COLOR
		b.TextColor3 = DIM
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

local toggle = MurimFrame.dockButton(screenGui, playerGui, "Bounty", "", "Bounty")

local unreadDot = frame(toggle, UDim2.fromOffset(12, 12), UDim2.new(1, -2, 0, 2), Colors.SystemCyan)
unreadDot.AnchorPoint = Vector2.new(0.5, 0.5)
unreadDot.Visible = false
corner(unreadDot, 6)
stroke(unreadDot, SLATE, 0, 2)

local tooltip = frame(toggle, UDim2.fromOffset(116, 24), UDim2.new(0.5, 0, 0, -6), TILE)
tooltip.AnchorPoint = Vector2.new(0.5, 1)
tooltip.Visible = false
corner(tooltip, 4)
stroke(tooltip, BORDER, 0)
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
shade.BackgroundColor3 = SLATE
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

local function measure(room: Vector2): Vector2
	local width = if Viewport.isPhone() then math.min(room.X, SCROLL_SIZE.X) else SCROLL_SIZE.X
	local size = Vector2.new(width, SCROLL_SIZE.Y)
	scroll.Size = UDim2.fromOffset(size.X, size.Y)
	if Viewport.isPhone() then
		-- The sheet centers the board in its holder. Add 16px at each end for the ribbon.
		size += Vector2.new(0, 32)
	end
	return size
end

local function fitScale(): number
	if Viewport.isPhone() then
		-- The phone sheet shows the scroll at its design size and scrolls instead of shrinking it.
		return 1
	end
	local viewport = Viewport.safeSize()
	return math.min(1, (viewport.Y - 48) / SCROLL_SIZE.Y, (viewport.X - 32) / SCROLL_SIZE.X)
end

local body = frame(scroll, UDim2.fromScale(1, 1), UDim2.new())
body.Active = true
WebtoonPanel.chunkyFrame(body, { fill = Chrome.NavyPanel, bevel = Chrome.IceBevel })
WebtoonPanel.titlePlaque(body, "Daily Bounties")

local subtitle = label(body, "", {
	Position = UDim2.fromOffset(16, 72),
	Size = UDim2.new(1, -144, 0, 44),
	TextColor3 = DIM,
	TextWrapped = true,
})

local closeButton = WebtoonPanel.chunkyCloseButton(body, nil, {
	name = "Close",
	position = UDim2.new(1, -12, 0, 24),
})
closeButton.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)
InfoTip.attachBeside(closeButton, "Bounties")

local claimAllButton, claimAllStroke =
	claimButton(body, UDim2.fromOffset(100, Viewport.TOUCH_MIN), UDim2.new(1, -116, 0, 72))
claimAllButton.Name = "ClaimAll"
claimAllButton.Text = "Claim all"
claimAllButton.Activated:Connect(function()
	local s = snapshot
	if s and BountyConfig.hasClaimable(BountyRemotes.toSaveData(s)) then
		actionRemote:FireServer(Actions.ClaimAll)
	end
end)

type RowView = {
	bounty: BountyConfig.Bounty,
	count: TextLabel,
	fill: Frame,
	button: TextButton,
	buttonStroke: UIStroke,
}

local rowViews: { RowView } = {}
for index, bounty in BountyConfig.Bounties do
	local row = frame(
		body,
		UDim2.new(1, -32, 0, ROW_HEIGHT),
		UDim2.fromOffset(16, ROWS_TOP + (index - 1) * (ROW_HEIGHT + ROW_GAP)),
		TILE
	)
	row.Name = bounty.id
	corner(row, 6)
	stroke(row, BORDER, 0.15)

	label(row, bounty.title, {
		Position = UDim2.fromOffset(12, 7),
		Size = UDim2.new(1, -128, 0, 31),
		FontFace = Faces.Heading,
		TextSize = TextSize.Dialogue,
		TextWrapped = true,
	})
	label(row, BountyConfig.formatReward(bounty.reward), {
		Position = UDim2.fromOffset(12, 38),
		Size = UDim2.new(1, -128, 0, 17),
		TextColor3 = ICE,
	})
	local count = label(row, "", {
		Position = UDim2.new(1, -160, 0, 58),
		Size = UDim2.fromOffset(40, 14),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = DIM,
	})

	local track = frame(row, UDim2.new(1, -182, 0, 8), UDim2.fromOffset(12, 61), TRACK_COLOR)
	corner(track, 4)
	local fill = frame(track, UDim2.fromScale(0, 1), UDim2.new(), Colors.SystemCyan)
	corner(fill, 4)

	local button, buttonStroke =
		claimButton(row, UDim2.fromOffset(88, Viewport.TOUCH_MIN), UDim2.new(1, -100, 0.5, -Viewport.TOUCH_MIN / 2))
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

local totalBounties = #BountyConfig.Bounties

label(body, "Completion rewards", {
	Position = UDim2.fromOffset(16, CHEST_TOP),
	Size = UDim2.new(0.5, -16, 0, 20),
	FontFace = Faces.Heading,
	TextSize = TextSize.Speaker,
})
local completionCount = label(body, "", {
	Position = UDim2.new(0.5, 0, 0, CHEST_TOP),
	Size = UDim2.new(0.5, -16, 0, 20),
	TextXAlignment = Enum.TextXAlignment.Right,
	TextColor3 = DIM,
})

local completionTrack = frame(body, UDim2.new(1, -40, 0, 8), UDim2.fromOffset(20, CHEST_TOP + 26), TRACK_COLOR)
corner(completionTrack, 4)
local completionFill = frame(completionTrack, UDim2.fromScale(0, 1), UDim2.new(), ICE)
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
	marker.BackgroundColor3 = BORDER
	stroke(marker, SLATE, 0, 1.5)

	local card = frame(
		body,
		UDim2.new(1, -32, 0, CHEST_HEIGHT),
		UDim2.fromOffset(16, CHEST_ROWS_TOP + (index - 1) * (CHEST_HEIGHT + ROW_GAP)),
		TILE
	)
	card.Name = chest.id
	corner(card, 6)
	stroke(card, BORDER, 0.15)
	label(card, `{chest.required} bounties claimed`, {
		Position = UDim2.fromOffset(10, 4),
		Size = UDim2.new(1, -116, 0, 21),
		FontFace = Faces.Heading,
		TextSize = TextSize.Dialogue,
	})
	label(card, BountyConfig.formatReward(chest.reward), {
		Position = UDim2.fromOffset(10, 26),
		Size = UDim2.new(1, -116, 0, 26),
		TextColor3 = ICE,
		TextWrapped = true,
	})
	local button, buttonStroke =
		claimButton(card, UDim2.fromOffset(88, Viewport.TOUCH_MIN), UDim2.new(1, -100, 0.5, -Viewport.TOUCH_MIN / 2))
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
	subtitle.TextColor3 = DIM
	if not s then
		subtitle.Text = "Loading daily bounties…"
		return
	end
	subtitle.Text = `Resets in {formatCountdown(s.resetsAt - Workspace:GetServerTimeNow())} (UTC)`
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
		view.fill.BackgroundColor3 = if progress >= bounty.target then ICE else Colors.SystemCyanDeep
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
		view.marker.BackgroundColor3 = if claimedCount >= chest.required then ICE else BORDER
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
	subtitle.TextColor3 = if notice.ok then ICE else Colors.ImpactBright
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
		local scale = fitScale()
		if WebtoonPanel.isReducedMotion() then
			shade.BackgroundTransparency = 0.45
			scrollScale.Scale = scale
		else
			TweenService:Create(shade, FADE, { BackgroundTransparency = 0.45 }):Play()
			if Viewport.isPhone() then
				scrollScale.Scale = scale
			else
				scrollScale.Scale = scale * 0.96
				TweenService:Create(scrollScale, FADE, { Scale = scale }):Play()
			end
		end
		lastResync = os.clock()
		actionRemote:FireServer(Actions.Sync)
		render()
	elseif WebtoonPanel.isReducedMotion() then
		shade.BackgroundTransparency = 1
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

for _, view in chestViews do
	local card = view.button.Parent :: Frame
	WebtoonPanel.chunkyFrame(card, { fill = Chrome.NavyElevated, bevel = Chrome.GoldBevel })
end

screenGui.Parent = playerGui
-- The sheet keeps its header and close control pinned above the scrolling board.
shade.ChildAdded:Connect(function(child)
	if child:IsA("Frame") and child:GetAttribute("PhoneSheet") == true then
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
	panel = scroll,
	designSize = SCROLL_SIZE,
	measure = measure,
	scale = scrollScale,
	title = "Daily Bounties",
	style = "webtoon",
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
