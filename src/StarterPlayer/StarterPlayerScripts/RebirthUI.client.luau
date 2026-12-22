--!strict

-- Prestige previews the existing Rebirth reward and requires a second press before requesting the reset.
-- The route stays "Rebirth" so Arena and dock callers open the same server-authoritative feature.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Economy = require(ReplicatedStorage.Shared.Economy)
local RebirthConfig = require(ReplicatedStorage.RebirthConfig)
local RebirthPreview = require(ReplicatedStorage:WaitForChild("RebirthPreview"))
local RebirthRemotes = require(ReplicatedStorage.RebirthRemotes)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

local RebirthCinematicFX = require(script.Parent:WaitForChild("RebirthCinematicFX"))

type Snapshot = RebirthRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = RebirthRemotes.getRemote(RebirthRemotes.ACTION)
local syncRemote = RebirthRemotes.getRemote(RebirthRemotes.SYNC)

local Faces = UITheme.Faces
local Webtoon = UITheme.Webtoon
local Actions = RebirthRemotes.Actions
local rgb = Color3.fromRGB

local PAPER = rgb(241, 248, 255)
local SKY = rgb(222, 239, 253)
local BORDER = rgb(154, 188, 219)
local INK = rgb(20, 43, 69)
local INK_SOFT = rgb(53, 82, 111)
local BLUE = rgb(26, 91, 160)
local WARNING = rgb(153, 45, 62)
local SUCCESS = rgb(22, 104, 89)

local PANEL_NAME = "Rebirth"
local STAGE_ATTRIBUTE = "BattleHighestStage"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 3
local CONFIRM_SECONDS = 5

local SCROLL_SIZE = Vector2.new(460, 710)

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0
local noticeActive = false
local confirmToken = 0
local confirming = false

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
	l.FontFace = Faces.Body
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

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "RebirthUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

-- Button ----------------------------------------------------------------------------------------------

local toggle = MurimFrame.dockButton(screenGui, playerGui, "Rebirth", "道", "Prestige")

local readyDot = frame(toggle, UDim2.fromOffset(12, 12), UDim2.new(1, -2, 0, 2), Webtoon.Colors.SystemCyan)
readyDot.AnchorPoint = Vector2.new(0.5, 0.5)
readyDot.Visible = false
corner(readyDot, 6)
stroke(readyDot, INK, 0, 2)

local tooltip = frame(toggle, UDim2.fromOffset(110, 22), UDim2.new(0.5, 0, 0, -6), PAPER)
tooltip.AnchorPoint = Vector2.new(0.5, 1)
tooltip.Visible = false
corner(tooltip, 4)
stroke(tooltip, BORDER, 0)
label(tooltip, "Prestige", {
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
shade.Name = "RebirthShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = INK
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local scroll = frame(shade, UDim2.fromOffset(SCROLL_SIZE.X, SCROLL_SIZE.Y), UDim2.fromScale(0.5, 0.5))
scroll.Name = "RebirthScroll"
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

local body = WebtoonPanel.frame(scroll, {
	name = "PrestigeBody",
	size = UDim2.new(1, -20, 1, -20),
	position = UDim2.fromOffset(10, 10),
	borderColor = BLUE,
	borderThickness = 2,
	radius = 8,
	active = true,
})
body.BackgroundColor3 = PAPER

local function card(size: UDim2, position: UDim2, fill: Color3, name: string?): Frame
	local panel = WebtoonPanel.frame(body, {
		name = name,
		size = size,
		position = position,
		borderColor = BORDER,
		borderThickness = 1,
		radius = 6,
	})
	panel.BackgroundColor3 = fill
	return panel
end

label(body, "Prestige", {
	Position = UDim2.fromOffset(16, 8),
	Size = UDim2.new(1, -132, 0, 44),
	TextColor3 = BLUE,
	TextSize = 32,
	FontFace = Webtoon.Faces.Heading,
})
local subtitle = label(body, "", {
	Position = UDim2.fromOffset(16, 55),
	Size = UDim2.new(1, -32, 0, 32),
	TextColor3 = INK_SOFT,
	TextSize = 15,
	TextWrapped = true,
	TextTruncate = Enum.TextTruncate.None,
})

local closeButton = Instance.new("TextButton")
closeButton.Name = "Close"
closeButton.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)
closeButton.Position = UDim2.new(1, -56, 0, 8)
closeButton.Parent = body
WebtoonPanel.button(closeButton, { surface = "paper", text = UITheme.Glyphs.Close, radius = 6, borderThickness = 1 })
closeButton.BackgroundColor3 = SKY
InfoTip.attachBeside(closeButton, "Rebirth")

local ledger = card(UDim2.new(1, -32, 0, 94), UDim2.fromOffset(16, 90), SKY, "CurrentPrestige")
label(ledger, "Current rewards", {
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -24, 0, 20),
	TextColor3 = BLUE,
	TextSize = 18,
	FontFace = Webtoon.Faces.Heading,
})
local sealsLabel = label(ledger, "", {
	Position = UDim2.fromOffset(12, 30),
	Size = UDim2.new(0.55, -12, 0, 24),
	TextColor3 = BLUE,
	TextSize = 22,
	FontFace = Webtoon.Faces.Heading,
})
local bonusLabel = label(ledger, "", {
	Position = UDim2.fromOffset(12, 58),
	Size = UDim2.new(1, -24, 0, 22),
	TextSize = 16,
})
local countLabel = label(ledger, "", {
	Position = UDim2.new(0.55, 0, 0, 30),
	Size = UDim2.new(0.45, -12, 0, 24),
	TextXAlignment = Enum.TextXAlignment.Right,
	TextColor3 = INK_SOFT,
	TextSize = 15,
})

-- Requirement track.
local stageLabel = label(body, "", {
	Position = UDim2.fromOffset(16, 194),
	Size = UDim2.new(1, -32, 0, 22),
	TextSize = 16,
})
local track = frame(body, UDim2.new(1, -32, 0, 8), UDim2.fromOffset(16, 221), SKY)
corner(track, 4)
local trackFill = frame(track, UDim2.fromScale(0, 1), UDim2.new(), BLUE)
corner(trackFill, 4)
local PREVIEW_ROW = 21
local preview = card(UDim2.new(1, -32, 0, 158), UDim2.fromOffset(16, 241), Webtoon.Colors.DialogueBg, "Preview")
label(preview, "If you prestige now", {
	Position = UDim2.fromOffset(12, 7),
	Size = UDim2.new(1, -24, 0, 22),
	TextColor3 = BLUE,
	TextSize = 19,
	FontFace = Webtoon.Faces.Heading,
})
local previewValues: { [string]: TextLabel } = {}
for index, id in RebirthPreview.ROW_ORDER do
	local y = 33 + (index - 1) * PREVIEW_ROW
	label(preview, "", {
		Name = `Label_{id}`,
		Position = UDim2.fromOffset(12, y),
		Size = UDim2.new(0.38, -12, 0, 20),
		TextColor3 = INK_SOFT,
		TextSize = 15,
	})
	previewValues[id] = label(preview, "", {
		Name = `Value_{id}`,
		Position = UDim2.new(0.38, 0, 0, y),
		Size = UDim2.new(0.62, -12, 0, 20),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextSize = 15,
	})
end
local cueLabel = label(preview, "", {
	Name = "Cue",
	Position = UDim2.fromOffset(12, 119),
	Size = UDim2.new(1, -24, 0, 32),
	TextColor3 = WARNING,
	TextSize = 15,
	TextWrapped = true,
	TextTruncate = Enum.TextTruncate.None,
})

-- Resets / Keeps columns.
local function listCard(x: UDim, title: string, lines: { string }, accent: Color3)
	local panel = card(UDim2.new(0.5, -22, 0, 132), UDim2.new(x, UDim.new(0, 411)), SKY)
	label(panel, title, {
		Position = UDim2.fromOffset(12, 8),
		Size = UDim2.new(1, -24, 0, 22),
		TextColor3 = accent,
		TextSize = 18,
		FontFace = Webtoon.Faces.Heading,
	})
	for index, text in lines do
		label(panel, text, {
			Position = UDim2.fromOffset(12, 10 + index * 23),
			Size = UDim2.new(1, -24, 0, 20),
			TextSize = 15,
		})
	end
end
listCard(UDim.new(0, 16), "What resets", {
	"Stage progress",
	"Squad level & XP",
	`Coins (to {Economy.STARTING_COINS})`,
	"Unclaimed spoils",
}, WARNING)
listCard(UDim.new(0.5, 6), "What you keep", {
	"Heroes & stars",
	"Hero gear",
	"Gems",
	"Earned Dao Seals",
}, SUCCESS)

local rebirthButton = Instance.new("TextButton")
rebirthButton.Name = "RebirthConfirm"
rebirthButton.AnchorPoint = Vector2.new(0.5, 0)
rebirthButton.Size = UDim2.new(1, -32, 0, 44)
rebirthButton.Position = UDim2.new(0.5, 0, 0, 554)
rebirthButton.Parent = body
WebtoonPanel.button(rebirthButton, { surface = "system", textSize = 20, radius = 6, borderThickness = 1 })

label(body, "Collect your idle spoils before you prestige.", {
	Position = UDim2.fromOffset(16, 601),
	Size = UDim2.new(1, -32, 0, 24),
	TextColor3 = INK_SOFT,
	TextSize = 15,
})

-- 悟道 Dao Tree: opens the tree scroll; shows the Insight waiting to be spent.
local treeButton = Instance.new("TextButton")
treeButton.Name = "OpenDaoTree"
treeButton.AnchorPoint = Vector2.new(0.5, 0)
treeButton.Size = UDim2.new(1, -32, 0, 44)
treeButton.Position = UDim2.new(0.5, 0, 0, 632)
treeButton.Parent = body
WebtoonPanel.button(treeButton, { surface = "paper", textSize = 17, radius = 6, borderThickness = 1 })
treeButton.BackgroundColor3 = SKY
treeButton.Activated:Connect(function()
	PanelRouter.open("DaoTree")
end)

-- Rendering -------------------------------------------------------------------------------------------

-- Server-set attribute, so the preview follows stage clears between syncs; the server re-checks on rebirth.
local function currentCleared(): number
	local live = player:GetAttribute(STAGE_ATTRIBUTE)
	if typeof(live) == "number" then
		return live
	end
	local s = snapshot
	return if s then s.highestCleared else 0
end

local function renderSubtitle()
	if noticeActive then
		return
	end
	subtitle.TextColor3 = INK_SOFT
	subtitle.Text = if confirming
		then "Confirm to reset your Arena stage progress."
		elseif snapshot then "Reset your Arena progress to earn permanent Dao Seals."
		else "Loading Prestige progress…"
end

local function render()
	local s = snapshot
	local required = if s then s.requiredStage else RebirthConfig.REQUIRED_STAGE
	local cleared = currentCleared()
	local seals = if s then s.daoSeals else 0
	treeButton.Text = if s and s.insight > 0 then `Dao Tree  ·  {s.insight} Insight to spend` else "Dao Tree"
	local view = RebirthPreview.build({
		daoSeals = seals,
		bestStage = if s then s.bestStage else 0,
		runStart = if s then s.runStart else 0,
		ranks = if s then s.ranks else {},
		cleared = cleared,
	})
	local complete = view.cue == "complete"
	local eligible = s ~= nil and view.eligible

	readyDot.Visible = eligible
	sealsLabel.Text = if s then `{seals} Dao Seals` else "Dao Seals"
	bonusLabel.Text = if s then `{RebirthConfig.formatBonus(seals)} Team Power & Idle Spoils` else ""
	countLabel.Text = if s then `Prestige count: {s.count}` else ""
	stageLabel.Text = `Stage requirement   {math.min(cleared, 1e6)} / {required} cleared`
	trackFill.Size = UDim2.fromScale(math.clamp(cleared / required, 0, 1), 1)
	for _, row in view.rows do
		local value = previewValues[row.id]
		local name = preview:FindFirstChild(`Label_{row.id}`)
		if value and name and name:IsA("TextLabel") then
			name.Text = if row.id == "now" then "New rewards" else row.label
			value.Text = if s then row.value else ""
		end
	end
	cueLabel.Text = if s then (view.cueText:gsub("[Rr]ebirth", "prestige")) else ""
	cueLabel.TextColor3 = if view.cue == "good" then SUCCESS elseif view.cue == "wait" then INK else WARNING

	rebirthButton.AutoButtonColor = eligible
	if not eligible then
		confirming = false
		rebirthButton.BackgroundColor3 = SKY
		rebirthButton.TextColor3 = INK_SOFT
		rebirthButton.Text = if not s
			then "Loading…"
			elseif complete then "Seals complete"
			else `Clear Stage {required}`
	elseif confirming then
		rebirthButton.BackgroundColor3 = WARNING
		rebirthButton.TextColor3 = Webtoon.Colors.TextLight
		rebirthButton.Text = "Confirm Prestige"
	else
		rebirthButton.BackgroundColor3 = BLUE
		rebirthButton.TextColor3 = Webtoon.Colors.TextLight
		rebirthButton.Text = "Prestige"
	end
	renderSubtitle()
end

local function showNotice(notice: RebirthRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	noticeActive = true
	subtitle.Text = notice.text
	subtitle.TextColor3 = if notice.ok then SUCCESS else WARNING
	task.delay(NOTICE_SECONDS, function()
		if noticeToken == token then
			noticeActive = false
			renderSubtitle()
		end
	end)
end

rebirthButton.Activated:Connect(function()
	local s = snapshot
	if
		not s
		or not RebirthPreview.build({
			daoSeals = s.daoSeals,
			bestStage = s.bestStage,
			runStart = s.runStart,
			ranks = s.ranks,
			cleared = currentCleared(),
		}).eligible
	then
		return
	end
	if not confirming then
		confirming = true
		confirmToken += 1
		local token = confirmToken
		render()
		task.delay(CONFIRM_SECONDS, function()
			if confirmToken == token and confirming then
				confirming = false
				render()
			end
		end)
		return
	end
	confirming = false
	confirmToken += 1
	actionRemote:FireServer(Actions.Rebirth)
	render()
end)

local function setOpen(open: boolean)
	if open == isOpen then
		return
	end
	isOpen = open
	tooltip.Visible = false
	confirming = false
	if open then
		local scale = fitScale()
		local animateScale = not Viewport.isPhone()
			and player:GetAttribute(WebtoonPanel.REDUCE_MOTION_ATTRIBUTE) ~= true
		scrollScale.Scale = if animateScale then scale * 0.98 else scale
		TweenService:Create(shade, FADE, { BackgroundTransparency = 0.45 }):Play()
		if animateScale then
			TweenService:Create(scrollScale, FADE, { Scale = scale }):Play()
		end
		actionRemote:FireServer(Actions.Sync)
		render()
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
	end
end

syncRemote.OnClientEvent:Connect(
	function(newSnapshot: Snapshot, notice: RebirthRemotes.Notice?, summary: RebirthRemotes.Summary?)
		snapshot = newSnapshot
		render()
		-- 輪迴: the server granted a rebirth; play the ceremony for it (display only).
		if summary then
			RebirthCinematicFX.play(summary, newSnapshot.runStart)
		end
		if notice and isOpen then
			showNotice(notice)
		end
	end
)

player:GetAttributeChangedSignal(STAGE_ATTRIBUTE):Connect(render)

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
	title = "Prestige",
	visibleFrom = shade,
	hide = closeButton,
	measure = function(room)
		local size = Vector2.new(math.min(room.X, SCROLL_SIZE.X), SCROLL_SIZE.Y)
		scroll.Size = UDim2.fromOffset(size.X, size.Y)
		return size
	end,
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
