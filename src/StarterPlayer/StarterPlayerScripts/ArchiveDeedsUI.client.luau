--!strict

-- Archive of Deeds scroll: a lacquer "錄" button above the bottom-right stack (gold dot when a deed is ready)
-- that opens a parchment scroll of one-time Stage Record and Hero Cultivation milestones with Claim seals.
-- Display only: the server re-checks every claim. Opens when LocalPlayer.ActivePanel == "ArchiveDeeds".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local ArchiveConfig = require(ReplicatedStorage.Shared.ArchiveConfig)
local ArchiveRemotes = require(ReplicatedStorage.Shared.ArchiveRemotes)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)

type Snapshot = ArchiveRemotes.Snapshot
type Milestone = ArchiveConfig.Milestone
type Kind = ArchiveConfig.Kind

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = ArchiveRemotes.getRemote(ArchiveRemotes.ACTION)
local syncRemote = ArchiveRemotes.getRemote(ArchiveRemotes.SYNC)

local Faces = UITheme.Faces
local Actions = ArchiveRemotes.Actions
local rgb = Color3.fromRGB

local PARCHMENT = rgb(246, 231, 200) -- #F6E7C8
local PARCHMENT_DEEP = rgb(234, 213, 174) -- #EAD5AE
local LACQUER = rgb(74, 24, 18) -- #4A1812
local LACQUER_DEEP = rgb(46, 20, 16) -- #2E1410
local GOLD = rgb(217, 169, 78) -- #D9A94E
local INK = UITheme.Colors.Ink
local INK_SOFT = UITheme.Colors.InkSoft
local CINNABAR = UITheme.Colors.Cinnabar
local JADE = UITheme.Colors.JadeDark
local TRACK_COLOR = UITheme.Colors.ParchmentShade

local PANEL_NAME = ArchiveRemotes.PANEL_NAME
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 3

-- Left of RebirthUI's "道" button at (1,-76,1,-136), above the Gear|Shop / Alchemy column.
local SCROLL_SIZE = Vector2.new(540, 620)
local ROW_HEIGHT = 72
local ROW_GAP = 8
local ROWS_TOP = 158

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0
local noticeActive = false
local activeKind: Kind = "stage"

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

-- Gold or parchment lettering gets a dark lacquer outline so it reads on any surface.
local function outline(target: GuiObject, transparency: number?)
	local text = target :: any
	text.TextStrokeColor3 = LACQUER_DEEP
	text.TextStrokeTransparency = transparency or 0.25
end

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "ArchiveDeedsUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

-- Button ----------------------------------------------------------------------------------------------

local toggle = MurimFrame.dockButton(screenGui, playerGui, "Deeds", "錄", "Deeds")

local readyDot = frame(toggle, UDim2.fromOffset(12, 12), UDim2.new(1, -2, 0, 2), GOLD)
readyDot.AnchorPoint = Vector2.new(0.5, 0.5)
readyDot.Visible = false
corner(readyDot, 6)
stroke(readyDot, LACQUER, 0, 2)

local tooltip = frame(toggle, UDim2.fromOffset(130, 22), UDim2.new(0.5, 0, 0, -6), PARCHMENT)
tooltip.AnchorPoint = Vector2.new(0.5, 1)
tooltip.Visible = false
corner(tooltip, 4)
stroke(tooltip, GOLD, 0.3)
label(tooltip, "Archive of Deeds", {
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
shade.Name = "ArchiveDeedsShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = LACQUER_DEEP
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local scroll = frame(shade, UDim2.fromOffset(SCROLL_SIZE.X, SCROLL_SIZE.Y), UDim2.fromScale(0.5, 0.5))
scroll.Name = "ArchiveDeedsScroll"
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

local body = frame(scroll, UDim2.new(1, -20, 1, -20), UDim2.fromOffset(10, 10), PARCHMENT)
body.Active = true
stroke(body, GOLD, 0.2, 1.5)

MurimFrame.roller(scroll, UDim2.new(), nil, 3)
MurimFrame.roller(scroll, UDim2.fromScale(0, 1), Vector2.new(0, 1), 3)
MurimFrame.dress(body, { rollers = false })

local title = label(body, "Archive of Deeds", {
	Position = UDim2.fromOffset(0, 16),
	Size = UDim2.new(1, 0, 0, 32),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = GOLD,
	TextSize = 30,
	FontFace = Faces.Display,
})
outline(title, 0)
local subtitle = label(body, "", {
	Position = UDim2.fromOffset(40, 48),
	Size = UDim2.new(1, -80, 0, 18),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = INK_SOFT,
	TextSize = 15,
})

local closeButton = Instance.new("TextButton")
closeButton.Name = "Close"
closeButton.AutoButtonColor = false
closeButton.Size = UDim2.fromOffset(28, 28)
closeButton.Position = UDim2.new(1, -42, 0, 18)
closeButton.BackgroundColor3 = LACQUER
closeButton.FontFace = Faces.Button
closeButton.TextSize = 15
closeButton.TextColor3 = PARCHMENT
closeButton.Text = UITheme.Glyphs.Close
closeButton.Parent = body
outline(closeButton)
MurimFrame.closeSeal(closeButton)
InfoTip.attachBeside(closeButton, "ArchiveDeeds")

local rule = frame(body, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 76), GOLD)
rule.BackgroundTransparency = 0.3

-- Section tabs: lacquer plaques with a gold dot when a deed in that section is ready.
type Tab = { button: TextButton, stroke: UIStroke, dot: Frame }
local tabs: { [Kind]: Tab } = {}
local render: () -> ()

for index, section in ArchiveConfig.Sections do
	local button = Instance.new("TextButton")
	button.Name = `Tab_{section.kind}`
	button.AutoButtonColor = false
	Viewport.adapt(button, { Size = UDim2.new(0.5, -22, 0, 34) }, { Size = UDim2.new(0.5, -22, 0, Viewport.TOUCH_MIN) })
	button.Position = UDim2.new((index - 1) * 0.5, if index == 1 then 16 else 6, 0, 88)
	button.FontFace = Faces.Title
	button.TextSize = 17
	button.Text = `{section.hanzi}  {section.title}`
	button.Parent = body
	outline(button)
	corner(button, 4)
	local tabStroke = stroke(button, GOLD, 0.3, 1.5)
	MurimFrame.button(button)
	local dot = frame(button, UDim2.fromOffset(10, 10), UDim2.new(1, -4, 0, 4), GOLD)
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Visible = false
	corner(dot, 5)
	stroke(dot, LACQUER_DEEP, 0, 1.5)
	tabs[section.kind] = { button = button, stroke = tabStroke, dot = dot }
	button.Activated:Connect(function()
		activeKind = section.kind
		render()
	end)
end

local summaryLabel = label(body, "", {
	Position = UDim2.fromOffset(16, 130),
	Size = UDim2.new(1, -32, 0, 18),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = INK_SOFT,
	TextSize = 15,
})

-- Milestone rows --------------------------------------------------------------------------------------

type Row = {
	milestone: Milestone,
	root: Frame,
	fill: Frame,
	progressText: TextLabel,
	claim: TextButton,
	claimStroke: UIStroke,
}
local rows: { Row } = {}
local rowIndex: { [Kind]: number } = {}

local function buildRow(milestone: Milestone): Row
	local slot = (rowIndex[milestone.kind] or 0) + 1
	rowIndex[milestone.kind] = slot
	local root = frame(
		body,
		UDim2.new(1, -32, 0, ROW_HEIGHT),
		UDim2.fromOffset(16, ROWS_TOP + (slot - 1) * (ROW_HEIGHT + ROW_GAP)),
		PARCHMENT_DEEP
	)
	root.Name = milestone.id
	corner(root, 6)
	stroke(root, GOLD, 0.45)

	local seal = frame(root, UDim2.fromOffset(52, 52), UDim2.new(0, 10, 0.5, -26), LACQUER)
	corner(seal, 6)
	stroke(seal, GOLD, 0.15, 1.5)
	label(seal, milestone.hanzi, {
		Size = UDim2.fromScale(1, 1),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = UITheme.Colors.HanziCream,
		TextSize = 30,
		FontFace = Faces.Hanzi,
	})

	label(root, milestone.title, {
		Position = UDim2.fromOffset(72, 6),
		Size = UDim2.new(1, -190, 0, 20),
		TextColor3 = LACQUER,
		TextSize = 18,
		FontFace = Faces.Title,
	})
	label(root, ArchiveConfig.describe(milestone), {
		Position = UDim2.fromOffset(72, 26),
		Size = UDim2.new(1, -250, 0, 16),
		TextSize = 15,
	})
	local progressText = label(root, "", {
		Position = UDim2.new(1, -178, 0, 26),
		Size = UDim2.fromOffset(60, 16),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = INK_SOFT,
		TextSize = 15,
		FontFace = Faces.Numbers,
	})
	local track = frame(root, UDim2.new(1, -190, 0, 6), UDim2.fromOffset(72, 45), TRACK_COLOR)
	corner(track, 3)
	local fill = frame(track, UDim2.fromScale(0, 1), UDim2.new(), GOLD)
	corner(fill, 3)
	label(root, ArchiveConfig.formatReward(milestone.reward), {
		Position = UDim2.fromOffset(72, 52),
		Size = UDim2.new(1, -190, 0, 16),
		TextColor3 = CINNABAR,
		TextSize = 15,
	})

	local claim = Instance.new("TextButton")
	claim.Name = "Claim"
	claim.AutoButtonColor = false
	claim.AnchorPoint = Vector2.new(1, 0.5)
	Viewport.adapt(claim, { Size = UDim2.fromOffset(96, 34) }, { Size = UDim2.fromOffset(96, Viewport.TOUCH_MIN) })
	claim.Position = UDim2.new(1, -10, 0.5, 0)
	claim.FontFace = Faces.Button
	claim.TextSize = 16
	claim.Parent = root
	corner(claim, 4)
	local claimStroke = stroke(claim, GOLD, 0.2, 1.5)
	MurimFrame.button(claim, { textStroke = true })
	claim.Activated:Connect(function()
		local s = snapshot
		if s and not s.claimed[milestone.id] then
			actionRemote:FireServer(Actions.Claim, milestone.id)
		end
	end)

	return {
		milestone = milestone,
		root = root,
		fill = fill,
		progressText = progressText,
		claim = claim,
		claimStroke = claimStroke,
	}
end

for _, milestone in ArchiveConfig.Milestones do
	table.insert(rows, buildRow(milestone))
end

local footnote = label(body, "Hero collection chests are claimed in Heroes > Archive.", {
	Position = UDim2.fromOffset(16, SCROLL_SIZE.Y - 56),
	Size = UDim2.new(1, -32, 0, 16),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = INK_SOFT,
	TextSize = 15,
})
footnote.TextWrapped = true

-- Rendering -------------------------------------------------------------------------------------------

local function renderSubtitle()
	if noticeActive then
		return
	end
	subtitle.TextColor3 = INK_SOFT
	subtitle.Text = if snapshot then "功錄  ·  Every deed is honoured once" else "Unrolling the sect records…"
end

local function renderSummary(s: Snapshot?)
	if not s then
		summaryLabel.Text = ""
	elseif activeKind == "stage" then
		summaryLabel.Text = `Best stage ever cleared: {s.bestStage}   ·   kept through Prestige`
	else
		local top: { string } = {}
		for index = 1, math.min(5, #s.heroLevels) do
			table.insert(top, tostring(s.heroLevels[index]))
		end
		summaryLabel.Text = if #top > 0 then `Strongest heroes: Lv {table.concat(top, ", ")}` else "No heroes yet."
	end
end

function render()
	local s = snapshot
	local bestStage = if s then s.bestStage else 0
	local levels = if s then s.heroLevels else {}
	local readyByKind: { [string]: boolean } = {}

	for _, row in rows do
		local milestone = row.milestone
		local claimed = s ~= nil and s.claimed[milestone.id] == true
		local progress = ArchiveConfig.getProgress(milestone, bestStage, levels)
		local complete = progress >= milestone.goal
		local ready = s ~= nil and complete and not claimed
		if ready then
			readyByKind[milestone.kind] = true
		end

		row.root.Visible = milestone.kind == activeKind
		row.fill.Size = UDim2.fromScale(math.clamp(progress / milestone.goal, 0, 1), 1)
		row.fill.BackgroundColor3 = if claimed then JADE else GOLD
		row.progressText.Text = `{math.min(progress, milestone.goal)} / {milestone.goal}`

		if claimed then
			row.claim.BackgroundColor3 = PARCHMENT
			row.claim.TextColor3 = CINNABAR
			row.claim.TextStrokeTransparency = 1
			row.claim.Text = "已錄 Sealed"
			row.claimStroke.Color = CINNABAR
			row.claimStroke.Transparency = 0.1
		elseif ready then
			row.claim.BackgroundColor3 = LACQUER
			row.claim.TextColor3 = GOLD
			outline(row.claim, 0.1)
			row.claim.Text = "Claim"
			row.claimStroke.Color = GOLD
			row.claimStroke.Transparency = 0
		else
			row.claim.BackgroundColor3 = TRACK_COLOR
			row.claim.TextColor3 = INK_SOFT
			row.claim.TextStrokeTransparency = 1
			row.claim.Text = "Unearned"
			row.claimStroke.Color = GOLD
			row.claimStroke.Transparency = 0.6
		end
	end

	local anyReady = false
	for kind, tab in tabs do
		local active = kind == activeKind
		tab.button.BackgroundColor3 = if active then LACQUER else LACQUER_DEEP
		tab.button.TextColor3 = if active then GOLD else PARCHMENT_DEEP
		tab.stroke.Transparency = if active then 0 else 0.5
		tab.dot.Visible = readyByKind[kind] == true
		anyReady = anyReady or readyByKind[kind] == true
	end
	readyDot.Visible = anyReady

	renderSummary(s)
	renderSubtitle()
end

local function showNotice(notice: ArchiveRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	noticeActive = true
	subtitle.Text = notice.text
	subtitle.TextColor3 = if notice.ok then JADE else CINNABAR
	task.delay(NOTICE_SECONDS, function()
		if noticeToken == token then
			noticeActive = false
			renderSubtitle()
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
		actionRemote:FireServer(Actions.Sync)
		render()
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
	end
end

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: ArchiveRemotes.Notice?)
	snapshot = newSnapshot
	render()
	if notice and isOpen then
		showNotice(notice)
	end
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
	title = "Archive of Deeds",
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
