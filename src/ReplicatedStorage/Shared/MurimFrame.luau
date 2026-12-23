--!strict

-- Shared panel chrome in the Webtoon palette. The exported names preserve the existing panel API.

local GuiService = game:GetService("GuiService")

local UITheme = require(script.Parent.UITheme)
local Viewport = require(script.Parent.Viewport)

local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces

local MurimFrame = {}
type TextSurface = "parchment" | "dark" -- mirrors UITheme.textOn
type TextTone = "base" | "accent" | "soft"

MurimFrame.PAPER_TOP = Color3.fromRGB(20, 34, 55)
MurimFrame.PAPER_BOTTOM = Color3.fromRGB(13, 21, 38) -- #0D1526
MurimFrame.ROSEWOOD = Color3.fromRGB(25, 44, 68)
MurimFrame.ROSEWOOD_DARK = MurimFrame.PAPER_BOTTOM
MurimFrame.BRASS = Colors.SystemCyan
MurimFrame.BRASS_DARK = Color3.fromRGB(86, 180, 233) -- #56B4E9
MurimFrame.INK_STROKE = Colors.Border

MurimFrame.ROLLER_HEIGHT = 16
MurimFrame.BUTTON_RADIUS = 4
MurimFrame.BEVEL_HEIGHT = 3
MurimFrame.STROKE = UITheme.Sizes.StrokeThickness

local CHROME = "MurimChrome"
local WHITE = Color3.new(1, 1, 1)
local BLACK = Color3.new(0, 0, 0)

export type DressOptions = {
	paper: boolean?, -- navy gradient backing (default true)
	rollers: boolean?, -- top and bottom bands (default true)
	border: boolean?, -- double border with corner brackets (default true)
	inset: number?, -- gap between the panel edge and the inner frame (default 6)
	zIndex: number?, -- ZIndex of the chrome layer (default -10, behind the panel's own children)
	bleed: number?, -- the panel's UIPadding, so the chrome still reaches the panel edge
}

export type ButtonOptions = {
	color: Color3?, -- face colour; defaults to the button's current BackgroundColor3
	radius: number?,
	textStroke: boolean?, -- force the ink outline on/off; default: only for light text
}

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className) :: any
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

local function block(parent: Instance, name: string, size: UDim2, position: UDim2, color: Color3, zIndex: number): Frame
	return make("Frame", {
		Name = name,
		Size = size,
		Position = position,
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		ZIndex = zIndex,
	}, parent)
end

local function vertical(parent: Instance, top: Color3, bottom: Color3): UIGradient
	return make("UIGradient", { Rotation = 90, Color = ColorSequence.new(top, bottom) }, parent)
end

local function corner(parent: Instance, radius: number)
	local existing = parent:FindFirstChildOfClass("UICorner")
	if existing then
		existing.CornerRadius = UDim.new(0, radius)
	else
		make("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
	end
end

local function luminance(color: Color3): number
	return 0.299 * color.R + 0.587 * color.G + 0.114 * color.B
end

-- A transparent full-size layer that holds the frame chrome, so panel layouts never see the pieces.
local function chromeLayer(target: GuiObject, zIndex: number): Frame
	local existing = target:FindFirstChild(CHROME)
	if existing and existing:IsA("Frame") then
		return existing
	end
	return make("Frame", {
		Name = CHROME,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zIndex,
		Active = false,
	}, target)
end

-- Crisp dark ink outline for text that sits on a coloured or dark surface.
function MurimFrame.inkStroke(target: GuiObject, thickness: number?): UIStroke
	for _, child in target:GetChildren() do
		if child:IsA("UIStroke") and child.ApplyStrokeMode == Enum.ApplyStrokeMode.Contextual then
			child.Color = MurimFrame.INK_STROKE
			child.Thickness = thickness or MurimFrame.STROKE
			return child
		end
	end
	return make("UIStroke", {
		Name = "InkStroke",
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Color = MurimFrame.INK_STROKE,
		Thickness = thickness or MurimFrame.STROKE,
		LineJoinMode = Enum.LineJoinMode.Round,
	}, target)
end

-- Sets text contrast for dark chrome or a light surface supplied by a caller.
function MurimFrame.textOn(target: GuiObject, surface: TextSurface, tone: TextTone?)
	if surface == "parchment" then
		(target :: any).TextColor3 = if tone == "accent"
			then Colors.SystemCyanDeep
			elseif tone == "soft" then Colors.InkMuted
			else Colors.Ink
		for _, child in target:GetChildren() do
			if child:IsA("UIStroke") and child.ApplyStrokeMode == Enum.ApplyStrokeMode.Contextual then
				child:Destroy()
			end
		end
		return
	end
	(target :: any).TextColor3 = if tone == "accent"
		then MurimFrame.BRASS_DARK
		elseif tone == "soft" then Colors.TextLightMuted
		else Colors.TextLight
	MurimFrame.inkStroke(target, MurimFrame.STROKE).Transparency = 0.2
end

-- One horizontal navy band with cyan end caps, `ROLLER_HEIGHT` tall.
function MurimFrame.roller(parent: Instance, position: UDim2, anchor: Vector2?, zIndex: number?): Frame
	local z = zIndex or 1
	local height = MurimFrame.ROLLER_HEIGHT
	local rod = block(parent, "ScrollRoller", UDim2.new(1, 0, 0, height), position, WHITE, z)
	rod.AnchorPoint = anchor or Vector2.zero
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, MurimFrame.ROSEWOOD_DARK),
			ColorSequenceKeypoint.new(0.3, MurimFrame.ROSEWOOD),
			ColorSequenceKeypoint.new(0.45, MurimFrame.ROSEWOOD),
			ColorSequenceKeypoint.new(1, MurimFrame.ROSEWOOD_DARK),
		}),
	}, rod)
	make("UIStroke", { Color = MurimFrame.INK_STROKE, Thickness = 1 }, rod)

	for _, side in { 0, 1 } do
		local cap = block(rod, "BrassCap", UDim2.new(0, 14, 1, 4), UDim2.new(side, 0, 0.5, 0), WHITE, z + 1)
		cap.AnchorPoint = Vector2.new(side, 0.5)
		corner(cap, 3)
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, MurimFrame.BRASS_DARK),
				ColorSequenceKeypoint.new(0.35, MurimFrame.BRASS),
				ColorSequenceKeypoint.new(0.6, MurimFrame.BRASS),
				ColorSequenceKeypoint.new(1, MurimFrame.BRASS_DARK),
			}),
		}, cap)
		make("UIStroke", { Color = MurimFrame.INK_STROKE, Thickness = 1 }, cap)
		local band = block(
			rod,
			"BrassBand",
			UDim2.new(0, 3, 1, 0),
			UDim2.new(side, if side == 0 then 20 else -23, 0, 0),
			MurimFrame.BRASS,
			z + 1
		)
		band.BackgroundTransparency = 0.25
	end
	return rod
end

-- Cyan L-shaped bracket in one corner of `parent` (sx, sy are 0 or 1).
local function bracket(parent: Instance, sx: number, sy: number, inset: number, zIndex: number)
	local arm, thick = 18, 3
	local ox = if sx == 0 then inset else -inset
	local oy = if sy == 0 then inset else -inset
	local anchor = Vector2.new(sx, sy)
	local horizontal =
		block(parent, "Bracket", UDim2.fromOffset(arm, thick), UDim2.new(sx, ox, sy, oy), MurimFrame.BRASS, zIndex)
	horizontal.AnchorPoint = anchor
	local upright =
		block(parent, "Bracket", UDim2.fromOffset(thick, arm), UDim2.new(sx, ox, sy, oy), MurimFrame.BRASS, zIndex)
	upright.AnchorPoint = anchor
end

-- Double inner border with cyan corner brackets.
function MurimFrame.innerFrame(parent: Instance, inset: number, top: number, bottom: number, zIndex: number): Frame
	local outer = make("Frame", {
		Name = "LacquerFrame",
		Size = UDim2.new(1, -inset * 2, 1, -(top + bottom) - inset * 2),
		Position = UDim2.fromOffset(inset, top + inset),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zIndex,
	}, parent)
	make("UIStroke", { Color = Colors.SystemCyanDeep, Thickness = 2, LineJoinMode = Enum.LineJoinMode.Miter }, outer)
	local inner = make("Frame", {
		Name = "GoldFrame",
		Size = UDim2.new(1, -8, 1, -8),
		Position = UDim2.fromOffset(4, 4),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zIndex,
	}, outer)
	make("UIStroke", {
		Color = MurimFrame.BRASS_DARK,
		Thickness = 1,
		Transparency = 0.15,
		LineJoinMode = Enum.LineJoinMode.Miter,
	}, inner)
	for _, sx in { 0, 1 } do
		for _, sy in { 0, 1 } do
			bracket(outer, sx, sy, -1, zIndex + 1)
		end
	end
	return outer
end

-- A tapered horizontal rule.
function MurimFrame.inkDivider(parent: Instance, position: UDim2, size: UDim2, zIndex: number?): Frame
	local rule: Frame = make("Frame", {
		Name = "InkDivider",
		Position = position,
		Size = size,
		BackgroundColor3 = MurimFrame.BRASS_DARK,
		BorderSizePixel = 0,
		ZIndex = zIndex or 1,
	}, parent)
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, rule)
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.9),
			NumberSequenceKeypoint.new(0.08, 0.2),
			NumberSequenceKeypoint.new(0.7, 0.35),
			NumberSequenceKeypoint.new(0.9, 0.75),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, rule)
	return rule
end

-- Styles the panel in a separate layer behind its contents.
function MurimFrame.dress(panel: GuiObject, options: DressOptions?): Frame
	local opts: DressOptions = options or {}
	local z = opts.zIndex or -10
	local layer = chromeLayer(panel, z)
	local bleed = opts.bleed or 0
	layer.Size = UDim2.new(1, bleed * 2, 1, bleed * 2)
	layer.Position = UDim2.fromOffset(-bleed, -bleed)
	local rollers = opts.rollers ~= false
	local edge = if rollers then MurimFrame.ROLLER_HEIGHT else 0

	if opts.paper ~= false and not layer:FindFirstChild("RicePaper") then
		local paper = block(layer, "RicePaper", UDim2.fromScale(1, 1), UDim2.new(), WHITE, z)
		vertical(paper, MurimFrame.PAPER_BOTTOM, MurimFrame.PAPER_TOP)
		panel.BackgroundColor3 = MurimFrame.PAPER_BOTTOM
		MurimFrame.inkDivider(layer, UDim2.new(0.06, 7, 0, edge + 8), UDim2.new(0.88, -14, 0, 3), z)
	end
	if opts.border ~= false and not layer:FindFirstChild("LacquerFrame") then
		MurimFrame.innerFrame(layer, opts.inset or 6, edge, edge, z + 1)
	end
	if rollers and not layer:FindFirstChild("ScrollRoller") then
		MurimFrame.roller(layer, UDim2.new(), nil, z + 3)
		MurimFrame.roller(layer, UDim2.fromScale(0, 1), Vector2.new(0, 1), z + 3)
	end
	return layer
end

-- Card chrome with tight corners and an inset cyan line.
function MurimFrame.carve(target: GuiObject, color: Color3?)
	if color then
		target.BackgroundColor3 = color
	end
	target.BorderSizePixel = 0
	corner(target, MurimFrame.BUTTON_RADIUS)
	if target:GetAttribute("MurimCarve") then
		return
	end
	target:SetAttribute("MurimCarve", true)
	local edge: UIStroke? = nil
	for _, child in target:GetChildren() do
		if
			child:IsA("UIStroke")
			and (child.ApplyStrokeMode == Enum.ApplyStrokeMode.Border or not target:IsA("TextLabel"))
		then
			edge = child
		end
	end
	if not edge then
		edge = make("UIStroke", { ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, target)
	end
	if edge then
		edge.Color = Colors.SystemCyanDeep
		edge.Thickness = MurimFrame.STROKE
		edge.Transparency = 0
	end
	-- A UIStroke on an inset child, parked in a non-layout holder so list/grid layouts ignore it.
	local line = make("Frame", {
		Name = "GoldLine",
		Size = UDim2.new(1, -6, 1, -6),
		Position = UDim2.fromOffset(3, 3),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = target.ZIndex,
		Active = false,
	}, nil)
	make("UIStroke", { Color = MurimFrame.BRASS_DARK, Thickness = 1, Transparency = 0.35 }, line)
	if not target:FindFirstChildWhichIsA("UILayout") and not target:FindFirstChildOfClass("UIPadding") then
		line.Parent = target
	else
		line:Destroy()
	end
end

-- Section header with a navy face and a cyan rim.
function MurimFrame.shelf(target: TextLabel)
	MurimFrame.plaque(target, MurimFrame.ROSEWOOD)
	target.FontFace = Faces.Heading
	target.TextXAlignment = Enum.TextXAlignment.Center
end

-- Round navy badge carrying a stage number or a single glyph.
function MurimFrame.waxSeal(
	parent: Instance,
	text: string,
	diameter: number,
	position: UDim2,
	zIndex: number?
): TextLabel
	local seal: TextLabel = make("TextLabel", {
		Name = "WaxSeal",
		Size = UDim2.fromOffset(diameter, diameter),
		Position = position,
		BackgroundColor3 = MurimFrame.ROSEWOOD,
		BorderSizePixel = 0,
		Text = text,
		TextSize = math.max(UITheme.TextSize.Min, math.floor(diameter * 0.5)),
		FontFace = Faces.Action,
		TextColor3 = Colors.TextLight,
		ZIndex = zIndex or 1,
	}, parent)
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, seal)
	vertical(seal, WHITE, Color3.fromRGB(176, 176, 176))
	make("UIStroke", {
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Color = MurimFrame.BRASS,
		Thickness = 2,
	}, seal)
	if UITheme.isHanzi(text) then
		-- The glyph fills about 65% of the seal and carries no outline, so its strokes stay apart.
		UITheme.applyHanzi(seal, math.floor(diameter * 0.65))
		seal.FontFace = Faces.Caption
		seal.TextColor3 = Colors.TextLight
	else
		MurimFrame.inkStroke(seal)
	end
	return seal
end

-- Restyles an existing header in place with a navy face and cyan rim.
function MurimFrame.plaque(target: GuiObject, color: Color3?)
	target.BackgroundColor3 = color or MurimFrame.ROSEWOOD
	target.BackgroundTransparency = 0
	target.BorderSizePixel = 0
	corner(target, MurimFrame.BUTTON_RADIUS)
	if not target:GetAttribute("MurimPlaque") then
		target:SetAttribute("MurimPlaque", true)
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, WHITE),
				ColorSequenceKeypoint.new(0.5, Color3.fromRGB(226, 226, 226)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(168, 168, 168)),
			}),
		}, target)
		make("UIStroke", {
			Name = "PlaqueRim",
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Color = MurimFrame.BRASS,
			Thickness = 2,
		}, target)
		local carve = make("Frame", {
			Name = "PlaqueCarve",
			Size = UDim2.new(1, -8, 1, -8),
			Position = UDim2.fromOffset(4, 4),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = target.ZIndex,
		}, target)
		make("UIStroke", { Color = MurimFrame.INK_STROKE, Thickness = 1, Transparency = 0.45 }, carve)
	end
	if target:IsA("TextLabel") or target:IsA("TextButton") then
		local text = target :: any
		text.FontFace = Faces.Heading
		text.TextColor3 = Colors.TextLight
		MurimFrame.inkStroke(target)
	end
end

-- Title label with a sans-serif heading face and a dark outline.
function MurimFrame.title(label: TextLabel, size: number?)
	label.FontFace = Faces.Heading
	label.TextColor3 = Colors.TextLight
	if size then
		label.TextSize = size
	end
	MurimFrame.inkStroke(label)
end

-- Tactile game button: vertical highlight gradient, crisp ink border, 3px darker bottom bevel, 4px corners
-- and outlined bold text. Safe to call again after the button's colour changes.
function MurimFrame.button(target: GuiButton, options: ButtonOptions?)
	local opts: ButtonOptions = options or {}
	if opts.color then
		target.BackgroundColor3 = opts.color
	end
	target.BorderSizePixel = 0
	target.AutoButtonColor = true
	corner(target, opts.radius or MurimFrame.BUTTON_RADIUS)

	if not target:GetAttribute("MurimButton") then
		target:SetAttribute("MurimButton", true)
		make("UIGradient", {
			Name = "BevelLight",
			Rotation = 90,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, WHITE),
				ColorSequenceKeypoint.new(0.48, Color3.fromRGB(232, 232, 232)),
				ColorSequenceKeypoint.new(0.52, Color3.fromRGB(206, 206, 206)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(176, 176, 176)),
			}),
		}, target)

		local border: UIStroke? = nil
		for _, child in target:GetChildren() do
			if child:IsA("UIStroke") and child.ApplyStrokeMode == Enum.ApplyStrokeMode.Border then
				border = child
			end
		end
		if not border then
			border = make("UIStroke", { Name = "BevelBorder", ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, target)
		end
		if border then
			border.Color = MurimFrame.INK_STROKE
			border.Thickness = MurimFrame.STROKE
			border.Transparency = 0
		end

		local shine = block(target, "BevelShine", UDim2.new(1, -4, 0, 1), UDim2.fromOffset(2, 1), WHITE, target.ZIndex)
		shine.BackgroundTransparency = 0.7
		shine.Active = false
		local edge = block(
			target,
			"BevelEdge",
			UDim2.new(1, -2, 0, MurimFrame.BEVEL_HEIGHT),
			UDim2.new(0, 1, 1, -MurimFrame.BEVEL_HEIGHT),
			BLACK,
			target.ZIndex
		)
		edge.BackgroundTransparency = 0.55
		edge.Active = false
	end

	if target:IsA("TextButton") then
		target.FontFace = Faces.Action
		local wantStroke = opts.textStroke
		if wantStroke == nil then
			wantStroke = luminance(target.TextColor3) > 0.55
		end
		if wantStroke then
			MurimFrame.inkStroke(target)
		end
	end
end

-- Navy close button with a plain ASCII "X".
function MurimFrame.closeSeal(target: TextButton)
	target.Text = UITheme.Glyphs.Close
	target.FontFace = Faces.Action
	target.TextSize = math.max(target.TextSize, 18)
	target.TextColor3 = Colors.TextLight
	target.BackgroundTransparency = 0
	MurimFrame.button(target, { color = MurimFrame.ROSEWOOD, textStroke = true })
	for _, child in target:GetChildren() do
		if child:IsA("UIStroke") and child.ApplyStrokeMode == Enum.ApplyStrokeMode.Border then
			child.Color = MurimFrame.BRASS
		end
	end
end

-- More menu --------------------------------------------------------------------------------------------

local WebtoonPanel = require(script.Parent.WebtoonPanel)
local dockTheme = UITheme.Webtoon
local DOCK_COUNT = 6
local DOCK_TILE = Vector2.new(104, 56)
local DOCK_GAP = Viewport.GAP_MIN
local DOCK_PAD = 12
local DOCK_HEADER = 62
local DOCK_SURFACE = Color3.fromRGB(16, 29, 48)
local DOCK_TILE_COLOR = Color3.fromRGB(28, 47, 70)
local DOCK_BORDER = Color3.fromRGB(63, 92, 122)
local DOCK_SLOTS = {
	Stages = 1,
	Bounty = 2,
	Tower = 3,
	Shop = false,
	ManhwaIndex = 4,
	Rebirth = false,
	Today = 5,
	Crews = 6,
}

local dockBoard: Frame? = nil
local dockBackdrop: TextButton? = nil
local dockClose: TextButton? = nil
local dockPop: ((boolean, (() -> ())?) -> ())? = nil
local dockRims: { [TextButton]: (boolean) -> () } = {}
local dockOpen = false
local dockFocus: GuiObject? = nil
local dockButtons: { [number]: TextButton } = {}
local dockListeners: { (open: boolean) -> () } = {}

local function layoutDock()
	local board = dockBoard
	if not board then
		return
	end
	local safe = Viewport.safeSize()
	local columns = if safe.X >= 560 then DOCK_COUNT elseif safe.X < 360 and safe.Y >= 300 then 3 else 4
	local rows = math.ceil(DOCK_COUNT / columns)
	local widthPadding = DOCK_PAD * 2 + DOCK_GAP * (columns - 1)
	local heightPadding = DOCK_HEADER + DOCK_PAD + DOCK_GAP * (rows - 1)
	local width =
		math.clamp(math.floor((safe.X - DOCK_GAP * 2 - widthPadding) / columns), Viewport.TOUCH_MIN, DOCK_TILE.X)
	local height =
		math.clamp(math.floor((safe.Y - DOCK_GAP * 2 - heightPadding) / rows), Viewport.TOUCH_MIN, DOCK_TILE.Y)
	board.Size = UDim2.fromOffset(columns * width + widthPadding, rows * height + heightPadding)

	for index, button in dockButtons do
		local column = (index - 1) % columns
		local row = (index - 1) // columns
		button.Size = UDim2.fromOffset(width, height)
		button.TextSize = if width < 68 then 15 else 18
		button.Position =
			UDim2.fromOffset(DOCK_PAD + column * (width + DOCK_GAP), DOCK_HEADER + row * (height + DOCK_GAP))
		-- Clear old links when the column count changes. Roblox's definitions omit the nil default.
		local selection = button :: any
		selection.NextSelectionLeft = if column > 0 then dockButtons[index - 1] else nil
		selection.NextSelectionRight = if column < columns - 1 then dockButtons[index + 1] else nil
		selection.NextSelectionUp = if row == 0 then dockClose else dockButtons[index - columns]
		selection.NextSelectionDown = dockButtons[index + columns]
	end
	if dockClose then
		dockClose.NextSelectionDown = dockButtons[columns] or dockButtons[1]
	end
end

function MurimFrame.setDockOpen(open: boolean)
	local board, backdrop, pop = dockBoard, dockBackdrop, dockPop
	if dockOpen == open or not board or not backdrop or not pop then
		return
	end
	local selected = GuiService.SelectedObject
	dockOpen = open
	backdrop.Visible = open
	if open then
		board.Visible = true
		pop(true)
		dockFocus = if selected and not selected:IsDescendantOf(board) then selected else nil
		if selected then
			GuiService.SelectedObject = dockButtons[1] or dockClose
		end
	else
		if not selected or selected:IsDescendantOf(board) then
			GuiService.SelectedObject = if dockFocus and dockFocus.Parent then dockFocus else nil
		end
		dockFocus = nil
		pop(false, function()
			board.Visible = false
		end)
	end
	for _, listener in dockListeners do
		task.spawn(listener, open)
	end
end

function MurimFrame.onDockChanged(listener: (open: boolean) -> ())
	table.insert(dockListeners, listener)
end

function MurimFrame.isDockOpen(): boolean
	return dockOpen
end

local function closeDock()
	MurimFrame.setDockOpen(false)
end

local function ensureDockBoard(playerGui: Instance): Frame
	if dockBoard then
		return dockBoard
	end
	local gui: ScreenGui = make("ScreenGui", {
		Name = "MurimDock",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
		DisplayOrder = 13,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}, playerGui)
	local backdrop: TextButton = make("TextButton", {
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = dockTheme.Colors.Page,
		BackgroundTransparency = 0.38,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		Visible = false,
	}, gui)
	backdrop.Activated:Connect(closeDock)
	dockBackdrop = backdrop

	local board: Frame = make("Frame", {
		Name = "Board",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Active = true,
		Visible = false,
		ZIndex = 2,
		SelectionGroup = true,
		SelectionBehaviorUp = Enum.SelectionBehavior.Stop,
		SelectionBehaviorDown = Enum.SelectionBehavior.Stop,
		SelectionBehaviorLeft = Enum.SelectionBehavior.Stop,
		SelectionBehaviorRight = Enum.SelectionBehavior.Stop,
	}, gui)
	WebtoonPanel.dress(board, { surface = "dark", borderColor = DOCK_BORDER, radius = 8 })
	board.BackgroundColor3 = DOCK_SURFACE
	local scale = Instance.new("UIScale")
	scale.Parent = board
	WebtoonPanel.shadow(board, scale)
	dockPop = WebtoonPanel.bindPop(board, scale, function()
		return 1
	end)
	make("TextLabel", {
		Name = "Title",
		Size = UDim2.new(1, -80, 0, 56),
		Position = UDim2.fromOffset(DOCK_PAD, 0),
		BackgroundTransparency = 1,
		Text = "More",
		TextSize = 24,
		FontFace = dockTheme.Faces.Heading,
		TextColor3 = dockTheme.Colors.TextLight,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, board)
	make("Frame", {
		Name = "HeaderDivider",
		Position = UDim2.fromOffset(DOCK_PAD, 55),
		Size = UDim2.new(1, -DOCK_PAD * 2, 0, 1),
		BackgroundColor3 = DOCK_BORDER,
		BorderSizePixel = 0,
	}, board)
	local close: TextButton = make("TextButton", {
		Name = "Close",
		Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN),
		Position = UDim2.new(1, -DOCK_PAD - Viewport.TOUCH_MIN, 0, 6),
		ZIndex = 3,
	}, board)
	WebtoonPanel.button(close, { surface = "system", text = UITheme.Glyphs.Close, minTouch = false, radius = 6 })
	close.Activated:Connect(closeDock)
	dockClose = close
	dockBoard = board
	Viewport.onChanged(layoutDock)
	layoutDock()
	return board
end

local function refreshDockButton(button: TextButton)
	local active = button:GetAttribute("DockActive") == true
	button.BackgroundColor3 = if active then dockTheme.Colors.SystemCyanDeep else DOCK_TILE_COLOR
	local rim = dockRims[button]
	if rim then
		rim(active)
	end
end

-- The feature registers the returned button with PanelRouter.
function MurimFrame.dockButton(
	_screenGui: ScreenGui,
	playerGui: Instance,
	slotName: string,
	_hanzi: string,
	caption: string
): TextButton
	local slot = DOCK_SLOTS[slotName]
	assert(slot ~= nil, `unknown dock slot {slotName}`)
	local board = ensureDockBoard(playerGui)

	local button: TextButton = make("TextButton", {
		Name = slotName .. "Button",
		Text = caption,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Visible = slot ~= false,
		ZIndex = 3,
	}, if slot then board else board.Parent)
	button:SetAttribute("MurimDock", true)
	-- Primary routes still return their named opener for the owning panel to register.
	if not slot then
		button.Selectable = false
		return button
	end
	WebtoonPanel.button(button, { surface = "dark", textSize = 18, minTouch = false, radius = 6 })
	WebtoonPanel.bindPress(button, dockTheme.Colors.SystemCyan)
	dockRims[button] = WebtoonPanel.bindNavFeedback(button, button, dockTheme.Colors.SystemCyan, DOCK_BORDER)
	button.Destroying:Connect(function()
		dockRims[button] = nil
	end)
	dockButtons[slot] = button
	refreshDockButton(button)
	layoutDock()
	return button
end

function MurimFrame.setDockActive(button: TextButton, active: boolean)
	button:SetAttribute("DockActive", active)
	refreshDockButton(button)
end

return MurimFrame
