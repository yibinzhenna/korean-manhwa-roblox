--!strict

-- Prestige previews the existing Rebirth reward and requires a second press before requesting the reset.
-- The route stays "Rebirth" so Arena and dock callers open the same server-authoritative feature.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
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
local RosterPortraits = require(ReplicatedStorage.Shared.RosterPortraits)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

local RebirthCinematicFX = require(script.Parent:WaitForChild("RebirthCinematicFX"))

type Snapshot = RebirthRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = RebirthRemotes.getRemote(RebirthRemotes.ACTION)
local syncRemote = RebirthRemotes.getRemote(RebirthRemotes.SYNC)

local Faces = UITheme.Faces
local Webtoon = UITheme.Webtoon
local Chrome = Webtoon.Chrome
local Actions = RebirthRemotes.Actions
local rgb = Color3.fromRGB

local PANEL = rgb(13, 21, 36)
local CARD = rgb(23, 37, 57)
local SURFACE = rgb(30, 48, 70)
local BORDER = rgb(74, 111, 146)
local TEXT = Chrome.IceText
local MUTED = rgb(178, 203, 225)
local ICE = rgb(145, 219, 255)
local PRIMARY = Chrome.Ice
local DANGER = Chrome.Crimson
local WARNING = rgb(255, 163, 171)
local SUCCESS = rgb(130, 226, 195)

local PANEL_NAME = "Rebirth"
local PRESTIGE_HERO_ID = "char_0100"
local STAGE_ATTRIBUTE = "BattleHighestStage"
local NOTICE_SECONDS = 3
local CONFIRM_SECONDS = 5

local SCROLL_SIZE = Vector2.new(460, 756)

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
	l.TextColor3 = TEXT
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

local toggle = MurimFrame.dockButton(screenGui, playerGui, "Rebirth", "", "Prestige")

local readyDot = frame(toggle, UDim2.fromOffset(12, 12), UDim2.new(1, -2, 0, 2), Webtoon.Colors.SystemCyan)
readyDot.AnchorPoint = Vector2.new(0.5, 0.5)
readyDot.Visible = false
corner(readyDot, 6)
stroke(readyDot, PANEL, 0, 2)

local tooltip = frame(toggle, UDim2.fromOffset(110, 22), UDim2.new(0.5, 0, 0, -6), CARD)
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
shade.BackgroundColor3 = PANEL
shade.BackgroundTransparency = 0.45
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

local popPanel = WebtoonPanel.bindPop(scroll, scrollScale, fitScale)

local body = WebtoonPanel.frame(scroll, {
	name = "PrestigeBody",
	size = UDim2.new(1, -20, 1, -20),
	position = UDim2.fromOffset(10, 10),
	surface = "dark" :: "dark",
	borderColor = BORDER,
	borderThickness = 2,
	radius = 8,
	active = true,
})
scroll.ClipsDescendants = false
body.ClipsDescendants = false
WebtoonPanel.chunkyFrame(body, { fill = Chrome.NavyPanel, bevel = Chrome.GoldBevel })
WebtoonPanel.shadow(body)

local function card(size: UDim2, position: UDim2, fill: Color3, name: string): Frame
	local panel = WebtoonPanel.frame(body, {
		name = name,
		surface = "dark" :: "dark",
		size = size,
		position = position,
		borderColor = BORDER,
		borderThickness = 1,
		radius = 4,
	})
	panel.BackgroundColor3 = fill
	return panel
end

local title = label(body, "PRESTIGE", {
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, -6),
	Size = UDim2.fromOffset(220, Chrome.RibbonHeight),
	TextColor3 = Chrome.InkOuter,
	TextXAlignment = Enum.TextXAlignment.Center,
	TextSize = 24,
	FontFace = Webtoon.Faces.Heading,
	ZIndex = body.ZIndex + 2,
})
WebtoonPanel.chunkyFrame(title, { fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel })
Viewport.adapt(title, { Visible = true }, { Visible = false })

local closeButton = Instance.new("TextButton")
closeButton.Name = "Close"
closeButton.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)
closeButton.AnchorPoint = Vector2.new(1, 0)
closeButton.Position = UDim2.new(1, -16, 0, 6)
closeButton.Parent = body
WebtoonPanel.chunkyButton(closeButton, {
	tone = "Crimson",
	text = UITheme.Glyphs.Close,
	textSize = 22,
	bevel = Chrome.CloseRedHighlight,
	minTouch = false,
})
closeButton.BackgroundColor3 = Chrome.CloseRed
-- Keep the hit target at least 44 screen pixels during the board's scale animation.
scrollScale:GetPropertyChangedSignal("Scale"):Connect(function()
	local size = math.ceil(Viewport.TOUCH_MIN / math.min(1, scrollScale.Scale))
	closeButton.Size = UDim2.fromOffset(size, size)
end)
InfoTip.attachBeside(closeButton, "Rebirth")

local spotlight = card(UDim2.new(1, -32, 0, 94), UDim2.fromOffset(16, 56), CARD, "PrestigeSpotlight")
local portrait = RosterPortraits.create(PRESTIGE_HERO_ID, SURFACE, 2)
portrait.Size = UDim2.fromOffset(72, 70)
portrait.Position = UDim2.fromOffset(12, 12)
corner(portrait, 4)
stroke(portrait, BORDER, 0)
portrait.Parent = spotlight

local hero = RosterPortraits.resolve(PRESTIGE_HERO_ID)
label(spotlight, if hero then hero.name else "Sung Jinwoo", {
	Name = "FeaturedHero",
	Position = UDim2.fromOffset(96, 10),
	Size = UDim2.new(1, -106, 0, 28),
	FontFace = Webtoon.Faces.Heading,
	TextSize = 22,
	TextColor3 = ICE,
})
label(spotlight, "Reset your Arena run to earn permanent Prestige Seals.", {
	Position = UDim2.fromOffset(96, 36),
	Size = UDim2.new(1, -106, 0, 53),
	TextColor3 = MUTED,
	TextWrapped = true,
	TextTruncate = Enum.TextTruncate.None,
	TextYAlignment = Enum.TextYAlignment.Top,
	TextSize = 15,
})

local requirement = card(UDim2.new(1, -32, 0, 58), UDim2.fromOffset(16, 160), CARD, "StageRequirement")
local stageLabel = label(requirement, "", {
	Name = "StageProgress",
	Position = UDim2.fromOffset(12, 7),
	Size = UDim2.new(1, -24, 0, 23),
	FontFace = Webtoon.Faces.Caption,
	TextSize = 17,
})
local track = frame(requirement, UDim2.new(1, -24, 0, 7), UDim2.fromOffset(12, 38), SURFACE)
track.Name = "StageTrack"
corner(track, 3)
local trackFill = frame(track, UDim2.fromScale(0, 1), UDim2.new(), ICE)
trackFill.Name = "StageFill"
corner(trackFill, 3)

local ledger = card(UDim2.new(1, -32, 0, 62), UDim2.fromOffset(16, 228), CARD, "CurrentPrestige")
local sealsLabel = label(ledger, "", {
	Position = UDim2.fromOffset(12, 5),
	Size = UDim2.new(0.58, -12, 0, 25),
	TextColor3 = ICE,
	TextSize = 20,
	FontFace = Webtoon.Faces.Heading,
})
local countLabel = label(ledger, "", {
	Position = UDim2.new(0.58, 0, 0, 5),
	Size = UDim2.new(0.42, -12, 0, 25),
	TextXAlignment = Enum.TextXAlignment.Right,
	TextColor3 = MUTED,
	TextSize = 15,
})
local bonusLabel = label(ledger, "", {
	Position = UDim2.fromOffset(12, 32),
	Size = UDim2.new(1, -24, 0, 22),
	TextSize = 15,
})

local preview = card(UDim2.new(1, -32, 0, 162), UDim2.fromOffset(16, 300), CARD, "Preview")
label(preview, "Prestige preview", {
	Position = UDim2.fromOffset(12, 7),
	Size = UDim2.new(1, -24, 0, 22),
	TextColor3 = ICE,
	TextSize = 19,
	FontFace = Webtoon.Faces.Heading,
})
local previewValues: { [string]: TextLabel } = {}
local previewLabels: { [string]: TextLabel } = {}
for index, id in RebirthPreview.ROW_ORDER do
	local y = 32 + (index - 1) * 21
	previewLabels[id] = label(preview, "", {
		Name = `Label_{id}`,
		Position = UDim2.fromOffset(12, y),
		Size = UDim2.new(0.37, -12, 0, 20),
		TextColor3 = MUTED,
		TextSize = 15,
	})
	previewValues[id] = label(preview, "", {
		Name = `Value_{id}`,
		Position = UDim2.new(0.37, 0, 0, y),
		Size = UDim2.new(0.63, -12, 0, 20),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextSize = 15,
		TextWrapped = true,
		TextTruncate = Enum.TextTruncate.None,
	})
end
local cueLabel = label(preview, "", {
	Name = "Cue",
	Position = UDim2.fromOffset(12, 117),
	Size = UDim2.new(1, -24, 0, 35),
	TextColor3 = MUTED,
	TextSize = 15,
	TextWrapped = true,
	TextTruncate = Enum.TextTruncate.None,
})

local function listCard(x: UDim, heading: string, lines: { string }, accent: Color3): Frame
	local panel = card(UDim2.new(0.5, -21, 0, 114), UDim2.new(x, UDim.new(0, 472)), CARD, heading)
	label(panel, heading, {
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.new(1, -20, 0, 21),
		TextColor3 = accent,
		TextSize = 18,
		FontFace = Webtoon.Faces.Heading,
	})
	for index, text in lines do
		label(panel, text, {
			Position = UDim2.fromOffset(10, 9 + index * 19),
			Size = UDim2.new(1, -20, 0, 19),
			TextSize = 15,
		})
	end
	return panel
end
local resets = listCard(UDim.new(0, 16), "Resets", {
	"Arena progress",
	`Coins to {Economy.STARTING_COINS}`,
	"Unclaimed rewards",
}, WARNING)
local kept = listCard(UDim.new(0.5, 5), "Kept", {
	"Heroes & stars",
	"Gems",
	"Earned Prestige Seals",
}, SUCCESS)

local rebirthButton = Instance.new("TextButton")
rebirthButton.Name = "RebirthConfirm"
rebirthButton.Position = UDim2.fromOffset(16, 596)
rebirthButton.Size = UDim2.new(1, -32, 0, Viewport.TOUCH_MIN)
rebirthButton.Parent = body
WebtoonPanel.chunkyButton(rebirthButton, { tone = "Ice", textSize = 20 })
local pulsePrestige = WebtoonPanel.bindReadyPulse(rebirthButton, ICE)

local subtitle = label(body, "", {
	Name = "PrestigeStatus",
	Position = UDim2.fromOffset(16, 644),
	Size = UDim2.new(1, -32, 0, 30),
	TextColor3 = MUTED,
	TextSize = 15,
	TextWrapped = true,
	TextTruncate = Enum.TextTruncate.None,
})

local function secondaryButton(name: string, text: string, x: UDim, route: string): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.Position = UDim2.new(x, UDim.new(0, 681))
	button.Size = UDim2.new(0.5, -21, 0, Viewport.TOUCH_MIN)
	button.Parent = body
	WebtoonPanel.chunkyButton(button, { tone = "Navy", text = text, textSize = 16 })
	button.BackgroundColor3 = SURFACE
	button.Activated:Connect(function()
		PanelRouter.open(route)
	end)
	return button
end
local spoilsButton = secondaryButton("OpenIdleSpoils", "Collect rewards", UDim.new(0, 16), "IdleSpoils")
local treeButton = secondaryButton("OpenDaoTree", "Prestige Tree", UDim.new(0.5, 5), "DaoTree")

local function measure(room: Vector2): Vector2
	local width = math.min(room.X, SCROLL_SIZE.X)
	local rowHeight = if width < 390 then 38 else 21
	local extra = (rowHeight - 21) * #RebirthPreview.ROW_ORDER
	preview.Size = UDim2.new(1, -32, 0, 162 + extra)
	cueLabel.Position = UDim2.fromOffset(12, 117 + extra)
	for index, id in RebirthPreview.ROW_ORDER do
		local y = 32 + (index - 1) * rowHeight
		previewLabels[id].Position = UDim2.fromOffset(12, y)
		previewValues[id].Position = UDim2.new(0.37, 0, 0, y)
		previewValues[id].Size = UDim2.new(0.63, -12, 0, rowHeight - 1)
	end
	local lowerRows: { [GuiObject]: number } = {
		[resets] = 472,
		[kept] = 472,
		[rebirthButton] = 596,
		[subtitle] = 644,
		[spoilsButton] = 681,
		[treeButton] = 681,
	}
	for object, y in lowerRows do
		object.Position = UDim2.new(object.Position.X, UDim.new(0, y + extra))
	end
	local size = Vector2.new(width, SCROLL_SIZE.Y + extra)
	scroll.Size = UDim2.fromOffset(size.X, size.Y)
	return size
end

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
	subtitle.TextColor3 = MUTED
	subtitle.Text = if confirming
		then "Confirm to reset your Arena run."
		elseif snapshot then ""
		else "Loading Prestige progress…"
end

local function render()
	local s = snapshot
	local required = if s then s.requiredStage else RebirthConfig.REQUIRED_STAGE
	local cleared = currentCleared()
	local seals = if s then s.daoSeals else 0
	treeButton.Text = if s and s.insight > 0 then `Prestige Tree · {s.insight} Insight` else "Prestige Tree"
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
	pulsePrestige(eligible and not confirming)
	sealsLabel.Text = if s then `{seals} Prestige Seals` else "Prestige Seals"
	bonusLabel.Text = if s then `{RebirthConfig.formatBonus(seals)} Team Power & Idle Rewards` else ""
	countLabel.Text = if s then `Prestiges: {s.count}` else ""
	stageLabel.Text = `Arena stages cleared · {math.min(cleared, 1e6)} / {required}`
	trackFill.Size = UDim2.fromScale(math.clamp(cleared / required, 0, 1), 1)
	for _, row in view.rows do
		local value = previewValues[row.id]
		local name = previewLabels[row.id]
		if value and name then
			name.Text = row.label
			value.Text = if s then row.value else ""
		end
	end
	cueLabel.Text = if s then view.cueText else ""
	cueLabel.TextColor3 = if view.cue == "good" then SUCCESS elseif view.cue == "locked" then WARNING else MUTED

	trackFill.BackgroundColor3 = if eligible then SUCCESS else ICE
	rebirthButton.Selectable = eligible
	if not eligible then
		confirming = false
		rebirthButton.BackgroundColor3 = SURFACE
		rebirthButton.TextColor3 = MUTED
		rebirthButton.Text = if not s
			then "Loading…"
			elseif complete then "Seals complete"
			else `Clear Stage {required}`
	elseif confirming then
		rebirthButton.BackgroundColor3 = DANGER
		rebirthButton.TextColor3 = Webtoon.Colors.TextLight
		rebirthButton.Text = "Confirm Prestige"
	else
		rebirthButton.BackgroundColor3 = PRIMARY
		rebirthButton.TextColor3 = Webtoon.Colors.TextLight
		rebirthButton.Text = "Prestige"
	end
	renderSubtitle()
end

local function showNotice(notice: RebirthRemotes.Notice)
	-- Normalize legacy server copy before displaying it.
	noticeToken += 1
	local token = noticeToken
	noticeActive = true
	subtitle.Text = notice.text
		:gsub("^Reborn%.", "Prestige complete.")
		:gsub("Rebirth", "Prestige")
		:gsub("rebirth", "prestige")
		:gsub("Dao Seal", "Prestige Seal")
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
	shade.Interactable = open
	if open then
		popPanel(true)
		actionRemote:FireServer(Actions.Sync)
		render()
	else
		pulsePrestige(false)
		popPanel(false, function()
			PanelRouter.hide(shade)
		end)
	end
end

syncRemote.OnClientEvent:Connect(
	function(newSnapshot: Snapshot, notice: RebirthRemotes.Notice?, summary: RebirthRemotes.Summary?)
		snapshot = newSnapshot
		render()
		-- The server granted a rebirth; play the ceremony for it (display only).
		if summary then
			if RebirthCinematicFX.play(summary, newSnapshot.runStart) then
				local ceremony = playerGui:FindFirstChild(RebirthCinematicFX.GUI_NAME)
				if ceremony and ceremony:IsA("ScreenGui") and ceremony.Enabled then
					WebtoonPanel.comicImpact(ceremony, ICE, 10)
				end
			end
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

-- Style the header controls PhoneSheet already owns.
scroll:GetPropertyChangedSignal("Parent"):Connect(function()
	local sheet = scroll:FindFirstAncestor("PhoneSheet")
	if not sheet then
		return
	end
	local header = sheet:FindFirstChild("Header")
	local sheetTitle = if header then header:FindFirstChild("Title") else nil
	if header and header:IsA("Frame") and sheetTitle and sheetTitle:IsA("TextLabel") then
		WebtoonPanel.chunkyFrame(header, { fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel })
		sheetTitle.TextColor3 = Chrome.InkOuter
		sheetTitle.TextSize = UITheme.Webtoon.TextSize.Button
		sheetTitle.TextWrapped = true
		sheetTitle.TextTruncate = Enum.TextTruncate.None
		sheetTitle.Position = UDim2.fromOffset(8, 0)
		sheetTitle.Size = UDim2.new(1, -16, 1, 0)
	end
	local sheetClose = sheet:FindFirstChild("SheetClose")
	if sheetClose and sheetClose:IsA("TextButton") and not sheetClose:FindFirstChild("ChunkyInnerBevel") then
		WebtoonPanel.chunkyButton(sheetClose, { tone = "Crimson", bevel = Chrome.CloseRedHighlight, textSize = 22 })
		sheetClose.BackgroundColor3 = Chrome.CloseRed
	end
end)
screenGui.Parent = playerGui
PhoneSheet.attach({
	panel = scroll,
	designSize = SCROLL_SIZE,
	scale = scrollScale,
	title = "Prestige",
	style = "webtoon",
	visibleFrom = shade,
	hide = closeButton,
	measure = measure,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})
render()
PanelRouter.register(PANEL_NAME, {
	roots = { shade },
	button = toggle,
	close = { closeButton, shade },
	closeDelay = WebtoonPanel.PopCloseTime,
	onOpen = function()
		setOpen(true)
	end,
	onClose = function()
		setOpen(false)
	end,
})
actionRemote:FireServer(Actions.Sync)
