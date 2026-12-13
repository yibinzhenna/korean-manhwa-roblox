--!strict

-- Shared Murim craft for every client panel: hanging-scroll frames (rosewood rollers with brass caps over a
-- rice-paper body), lacquer + antique-gold inner borders with corner brackets, crimson signboard plaques,
-- and tactile bevelled buttons. Everything is plain Frames/UIStrokes/UIGradients, no image assets.

local UITheme = require(script.Parent.UITheme)
local Viewport = require(script.Parent.Viewport)

local Colors = UITheme.Colors
local Faces = UITheme.Faces

local MurimFrame = {}
type TextSurface = "parchment" | "dark" -- mirrors UITheme.textOn
type TextTone = "base" | "accent" | "soft"

MurimFrame.PAPER_TOP = Color3.fromRGB(245, 233, 206) -- #F5E9CE
MurimFrame.PAPER_BOTTOM = Color3.fromRGB(229, 210, 167) -- #E5D2A7
MurimFrame.ROSEWOOD = Color3.fromRGB(74, 32, 26)
MurimFrame.ROSEWOOD_DARK = Color3.fromRGB(38, 16, 14)
MurimFrame.BRASS = Color3.fromRGB(214, 176, 92)
MurimFrame.BRASS_DARK = Color3.fromRGB(128, 94, 40)
MurimFrame.INK_STROKE = Colors.InkStroke

MurimFrame.ROLLER_HEIGHT = 16
MurimFrame.BUTTON_RADIUS = 4
MurimFrame.BEVEL_HEIGHT = 3
MurimFrame.STROKE = UITheme.Sizes.StrokeThickness

local CHROME = "MurimChrome"
local WHITE = Color3.new(1, 1, 1)
local BLACK = Color3.new(0, 0, 0)

export type DressOptions = {
	paper: boolean?, -- rice-paper gradient backing (default true)
	rollers: boolean?, -- top and bottom scroll rollers (default true)
	border: boolean?, -- double lacquer + gold frame with corner brackets (default true)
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

-- Applies the UITheme.textOn colour rule to a label or button: cream/gold with a soft ink outline on dark
-- surfaces, plain ink (no outline) on parchment.
function MurimFrame.textOn(target: GuiObject, surface: TextSurface, tone: TextTone?)
	(target :: any).TextColor3 = UITheme.textOn(surface, tone)
	if surface == "parchment" then
		for _, child in target:GetChildren() do
			if child:IsA("UIStroke") and child.ApplyStrokeMode == Enum.ApplyStrokeMode.Contextual then
				child:Destroy()
			end
		end
		return
	end
	MurimFrame.inkStroke(target, MurimFrame.STROKE).Transparency = 0.2
end

-- One horizontal rosewood roller with brass end caps, `ROLLER_HEIGHT` tall.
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
			ColorSequenceKeypoint.new(0.45, Color3.fromRGB(112, 54, 42)),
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
				ColorSequenceKeypoint.new(0.35, Colors.GoldPale),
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

-- Gold L-shaped bracket in one corner of `parent` (sx, sy are 0 or 1).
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

-- Double inner frame: a lacquer line, then a thinner antique-gold line inside it, with gold corner brackets.
function MurimFrame.innerFrame(parent: Instance, inset: number, top: number, bottom: number, zIndex: number): Frame
	local outer = make("Frame", {
		Name = "LacquerFrame",
		Size = UDim2.new(1, -inset * 2, 1, -(top + bottom) - inset * 2),
		Position = UDim2.fromOffset(inset, top + inset),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zIndex,
	}, parent)
	make("UIStroke", { Color = Colors.LacquerLight, Thickness = 2, LineJoinMode = Enum.LineJoinMode.Miter }, outer)
	local inner = make("Frame", {
		Name = "GoldFrame",
		Size = UDim2.new(1, -8, 1, -8),
		Position = UDim2.fromOffset(4, 4),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = zIndex,
	}, outer)
	make("UIStroke", {
		Color = Colors.GoldMuted,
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

-- Auspicious-cloud (祥雲) curl for a scroll corner: three nested brass rings, the classic ruyi cloud head.
local function cloudCorner(parent: Instance, sx: number, sy: number, inset: number, zIndex: number)
	local cloud = make("Frame", {
		Name = "CloudCorner",
		AnchorPoint = Vector2.new(sx, sy),
		Position = UDim2.new(sx, if sx == 0 then inset else -inset, sy, if sy == 0 then inset else -inset),
		Size = UDim2.fromOffset(44, 30),
		BackgroundTransparency = 1,
		ZIndex = zIndex,
	}, parent)
	local curls = { { 0, 8, 22 }, { 14, 0, 18 }, { 26, 10, 16 } }
	for _, curl in curls do
		local x = if sx == 0 then curl[1] else 44 - curl[1] - curl[3]
		local y = if sy == 0 then curl[2] else 30 - curl[2] - curl[3]
		local ring = make("Frame", {
			Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(curl[3], curl[3]),
			BackgroundTransparency = 1,
			ZIndex = zIndex,
		}, cloud)
		make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, ring)
		make("UIStroke", { Color = MurimFrame.BRASS_DARK, Thickness = 1.5, Transparency = 0.35 }, ring)
		local eye = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.4, 0.4),
			BackgroundTransparency = 1,
			ZIndex = zIndex,
		}, ring)
		make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, eye)
		make("UIStroke", { Color = MurimFrame.BRASS_DARK, Thickness = 1, Transparency = 0.5 }, eye)
	end
end

-- Ink-brush rule: heavy where the brush lands, fading to a dry tail.
function MurimFrame.inkDivider(parent: Instance, position: UDim2, size: UDim2, zIndex: number?): Frame
	local rule: Frame = make("Frame", {
		Name = "InkDivider",
		Position = position,
		Size = size,
		BackgroundColor3 = Colors.HanziInk,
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

-- Painted detail on the rice paper: a faint mountain-and-mist watermark along the foot, an ink rule under
-- the top roller, cloud curls in the corners and a cinnabar collector's seal. All of it sits behind content.
local function ornaments(layer: Frame, edge: number, zIndex: number)
	local art: Frame = make("Frame", {
		Name = "Ornaments",
		Position = UDim2.fromOffset(8, edge + 2),
		Size = UDim2.new(1, -16, 1, -(edge * 2 + 4)),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		ZIndex = zIndex,
	}, layer)
	-- Watermark hills: wide ovals rising from below the bottom edge, plus two mist bands.
	local hills = { { 0.12, 0.46, 150 }, { 0.38, 0.56, 210 }, { 0.68, 0.5, 170 }, { 0.92, 0.42, 190 } }
	for _, hill in hills do
		local oval = make("Frame", {
			Name = "WatermarkHill",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(hill[1], 0, 1, -math.floor(hill[3] * 0.42)),
			Size = UDim2.new(hill[2], 0, 0, hill[3]),
			BackgroundColor3 = Color3.fromRGB(96, 110, 112),
			BackgroundTransparency = 0.9,
			BorderSizePixel = 0,
			ZIndex = zIndex,
		}, art)
		make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, oval)
	end
	for index = 1, 2 do
		local mist = make("Frame", {
			Name = "WatermarkMist",
			Position = UDim2.new(0.1 * index, 0, 1, -18 - index * 22),
			Size = UDim2.new(0.6, 0, 0, 10),
			BackgroundColor3 = WHITE,
			BackgroundTransparency = 0.55,
			BorderSizePixel = 0,
			ZIndex = zIndex,
		}, art)
		make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, mist)
		make("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}, mist)
	end
	MurimFrame.inkDivider(art, UDim2.new(0.06, 0, 0, 6), UDim2.new(0.88, 0, 0, 3), zIndex)
	for _, sx in { 0, 1 } do
		for _, sy in { 0, 1 } do
			cloudCorner(art, sx, sy, 6, zIndex)
		end
	end
	-- Collector's seal, pressed slightly askew in the lower right.
	local stamp: TextLabel = make("TextLabel", {
		Name = "CinnabarStamp",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -56, 1, -10),
		Size = UDim2.fromOffset(40, 40),
		BackgroundColor3 = Colors.Cinnabar,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Rotation = -5,
		Text = "武",
		ZIndex = zIndex,
	}, art)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, stamp)
	UITheme.applyHanzi(stamp, UITheme.TextSize.HanziMin)
	stamp.TextTransparency = 0.15
end

-- Turns an existing panel into a hanging scroll. The chrome sits in its own layer behind the panel's content
-- (rollers overlap the top and bottom `ROLLER_HEIGHT` px), so it is safe on panels that use layouts.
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
		vertical(paper, MurimFrame.PAPER_TOP, MurimFrame.PAPER_BOTTOM)
		panel.BackgroundColor3 = MurimFrame.PAPER_BOTTOM
		ornaments(layer, edge, z)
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

-- Carved card / battle plaque: tight corners, an ink edge and a thin antique-gold line set just inside it.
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
		edge.Color = Colors.LacquerLight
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
	make("UIStroke", { Color = Colors.GoldMuted, Thickness = 1, Transparency = 0.35 }, line)
	if not target:FindFirstChildWhichIsA("UILayout") and not target:FindFirstChildOfClass("UIPadding") then
		line.Parent = target
	else
		line:Destroy()
	end
end

-- Wooden shelf / section header: a rosewood board with a brass rim and outlined pale-gold text.
function MurimFrame.shelf(target: TextLabel)
	MurimFrame.plaque(target, MurimFrame.ROSEWOOD)
	target.FontFace = Faces.Title
	target.TextXAlignment = Enum.TextXAlignment.Center
end

-- Round cinnabar wax seal carrying a stage number or a single hanzi.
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
		BackgroundColor3 = Colors.Cinnabar,
		BorderSizePixel = 0,
		Text = text,
		TextSize = math.max(UITheme.TextSize.Min, math.floor(diameter * 0.5)),
		FontFace = Faces.Numbers,
		TextColor3 = Colors.GoldPale,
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
	else
		MurimFrame.inkStroke(seal)
	end
	return seal
end

-- Carved crimson-lacquer signboard: gold-rimmed plaque with outlined title text. Restyles `target` in place
-- when it is given a frame, and returns the plaque's gradient face so callers can keep their own children.
function MurimFrame.plaque(target: GuiObject, color: Color3?)
	target.BackgroundColor3 = color or Colors.Cinnabar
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
		(target :: any).TextColor3 = Colors.GoldPale
		MurimFrame.inkStroke(target)
	end
end

-- Title label for a plaque or banner: Title face, pale gold, ink outline.
function MurimFrame.title(label: TextLabel, size: number?)
	label.FontFace = Faces.Title
	label.TextColor3 = Colors.GoldPale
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
		local wantStroke = opts.textStroke
		if wantStroke == nil then
			wantStroke = luminance(target.TextColor3) > 0.55
		end
		if wantStroke then
			MurimFrame.inkStroke(target)
		end
	end
end

-- Square cinnabar close seal with a plain ASCII "X".
function MurimFrame.closeSeal(target: TextButton)
	target.Text = UITheme.Glyphs.Close
	target.FontFace = Faces.Button
	target.TextSize = math.max(target.TextSize, 18)
	target.TextColor3 = Colors.GoldPale
	target.BackgroundTransparency = 0
	MurimFrame.button(target, { color = Colors.Cinnabar, textStroke = true })
	for _, child in target:GetChildren() do
		if child:IsA("UIStroke") and child.ApplyStrokeMode == Enum.ApplyStrokeMode.Border then
			child.Color = MurimFrame.BRASS
		end
	end
end

-- HUD dock ---------------------------------------------------------------------------------------------
-- Every side feature (Alchemy, Sect, Gear, Shop, Codex, Bounties, Rebirth, Deeds, Ladder) lives in its own ScreenGui,
-- so the dock is a shared slot grid: each script asks for a numbered slot and gets an identical plaque. The
-- dock sits in the empty bottom-right corner of the arena's nav strip and scales with the arena, so it can
-- never drift over the battlefield or the centred Battle/Heroes/Story medallions.

MurimFrame.DOCK_COLUMNS = 5
MurimFrame.DOCK_ROWS = 2
MurimFrame.DOCK_PLAQUE = Vector2.new(84, 62)
MurimFrame.DOCK_GAP = 4
MurimFrame.DOCK_PAD = 6
MurimFrame.DOCK_MARGIN = Vector2.new(10, 5)
MurimFrame.DOCK_SLOTS = {
	Bounty = 1,
	Rebirth = 2,
	Deeds = 3,
	Codex = 4,
	Ladder = 5,
	Gear = 6,
	Shop = 7,
	Alchemy = 8,
	Sect = 9,
	Tower = 10,
}

-- Matches MurimArenaUI's root scale so the dock tracks the arena at every resolution.
local ARENA_REF_HEIGHT = 720
local ARENA_MIN_WIDTH = 1280

local dockPlaques: { [TextButton]: number } = {}
local dockBoard: Frame? = nil
local dockWatching = false

local function arenaScale(): number
	local viewport = Viewport.size()
	local scale = math.clamp(viewport.Y / ARENA_REF_HEIGHT, 0.6, 2)
	if viewport.X / scale < ARENA_MIN_WIDTH then
		scale = viewport.X / ARENA_MIN_WIDTH
	end
	return math.max(scale, 0.3)
end

-- On a phone the dock is a fan-out: hidden until the bottom bar's More (更多) button opens it, then drawn at
-- full size above the bar with touch-sized gaps.
local dockOpen = false

local function dockSize(gap: number): Vector2
	local plaque, pad = MurimFrame.DOCK_PLAQUE, MurimFrame.DOCK_PAD
	return Vector2.new(
		MurimFrame.DOCK_COLUMNS * plaque.X + (MurimFrame.DOCK_COLUMNS - 1) * gap + pad * 2,
		MurimFrame.DOCK_ROWS * plaque.Y + (MurimFrame.DOCK_ROWS - 1) * gap + pad * 2
	)
end

local function layoutDock()
	local phone = Viewport.isPhone()
	local scale = if phone then 1 else arenaScale()
	local plaque, pad = MurimFrame.DOCK_PLAQUE, MurimFrame.DOCK_PAD
	local gap = if phone then Viewport.GAP_MIN else MurimFrame.DOCK_GAP
	local margin = if phone then Vector2.new(Viewport.GAP_MIN, Viewport.PHONE_BAR + 6) else MurimFrame.DOCK_MARGIN
	local size = dockSize(gap)
	local shown = dockOpen or not phone
	if dockBoard then
		dockBoard.Visible = shown
		dockBoard.Size = UDim2.fromOffset(size.X, size.Y)
		dockBoard.Position = UDim2.new(1, -margin.X * scale, 1, -margin.Y * scale)
		local boardScale = dockBoard:FindFirstChildOfClass("UIScale")
		if boardScale then
			boardScale.Scale = scale
		end
	end
	for button, slot in dockPlaques do
		local column = (slot - 1) % MurimFrame.DOCK_COLUMNS
		local row = (slot - 1) // MurimFrame.DOCK_COLUMNS
		local left = margin.X + size.X - pad - column * (plaque.X + gap)
		local top = margin.Y + size.Y - pad - row * (plaque.Y + gap)
		button.Visible = shown
		button.Position = UDim2.new(1, -left * scale, 1, -top * scale)
		local buttonScale = button:FindFirstChildOfClass("UIScale")
		if buttonScale then
			buttonScale.Scale = scale
		end
	end
end

local function watchDock()
	if dockWatching then
		return
	end
	dockWatching = true
	local connection: RBXScriptConnection? = nil
	local function bind()
		if connection then
			connection:Disconnect()
		end
		local camera = workspace.CurrentCamera
		if camera then
			connection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(layoutDock)
		end
		layoutDock()
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bind)
	Viewport.onChanged(layoutDock)
	bind()
end

-- Opens or folds the phone fan-out (no effect on tablet / desktop, where the dock is always shown).
local dockListeners: { (open: boolean) -> () } = {}
function MurimFrame.setDockOpen(open: boolean)
	if dockOpen ~= open then
		dockOpen = open
		layoutDock()
		for _, listener in dockListeners do
			task.spawn(listener, open)
		end
	end
end

-- Calls `listener` whenever the phone fan-out opens or folds.
function MurimFrame.onDockChanged(listener: (open: boolean) -> ())
	table.insert(dockListeners, listener)
end

function MurimFrame.isDockOpen(): boolean
	return dockOpen
end

-- The lacquer board behind the plaques; created once, by whichever feature script asks for a slot first.
local function ensureDockBoard(playerGui: Instance)
	if dockBoard then
		return
	end
	local gui: ScreenGui = make("ScreenGui", {
		Name = "MurimDock",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
		DisplayOrder = 3,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}, playerGui)
	local size = dockSize(MurimFrame.DOCK_GAP)
	local board: Frame = make("Frame", {
		Name = "Board",
		AnchorPoint = Vector2.new(1, 1),
		Size = UDim2.fromOffset(size.X, size.Y),
		BackgroundColor3 = Colors.Lacquer,
		BorderSizePixel = 0,
	}, gui)
	make("UIScale", {}, board)
	corner(board, MurimFrame.BUTTON_RADIUS)
	vertical(board, WHITE, Color3.fromRGB(190, 190, 190))
	make("UIStroke", { Color = MurimFrame.BRASS_DARK, Thickness = 2 }, board)
	local rim = make("Frame", {
		Name = "Rim",
		Size = UDim2.new(1, -4, 1, -4),
		Position = UDim2.fromOffset(2, 2),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, board)
	make("UIStroke", { Color = MurimFrame.INK_STROKE, Thickness = 1 }, rim)
	dockBoard = board
end

-- Creates the plaque for one dock slot: a hanzi seal over a short caption. Returns the button; the caller
-- only connects `Activated`. Every plaque lives in the dock's own ScreenGui, below all feature panels, so an
-- open panel always covers the dock instead of a plaque stealing its clicks.
function MurimFrame.dockButton(
	_screenGui: ScreenGui,
	playerGui: Instance,
	slotName: string,
	hanzi: string,
	caption: string
): TextButton
	local slot = MurimFrame.DOCK_SLOTS[slotName]
	assert(slot, `unknown dock slot {slotName}`)
	ensureDockBoard(playerGui)

	local plaque = MurimFrame.DOCK_PLAQUE
	local button: TextButton = make("TextButton", {
		Name = slotName .. "Button",
		AnchorPoint = Vector2.new(0, 0),
		Size = UDim2.fromOffset(plaque.X, plaque.Y),
		BackgroundColor3 = Colors.LacquerLight,
		Text = "",
		ZIndex = 2,
	}, if dockBoard then dockBoard.Parent else nil)
	button:SetAttribute("MurimDock", true)
	make("UIScale", {}, button)
	MurimFrame.button(button, { color = Colors.LacquerHover })
	local edges: { UIStroke } = {}
	for _, child in button:GetChildren() do
		if child:IsA("UIStroke") then
			child.Color = MurimFrame.BRASS_DARK
			table.insert(edges, child)
		end
	end

	local seal: TextLabel = make("TextLabel", {
		Name = "Seal",
		Size = UDim2.new(1, 0, 0, 36),
		Position = UDim2.fromOffset(0, 3),
		BackgroundTransparency = 1,
		Text = hanzi,
		ZIndex = 3,
	}, button)
	UITheme.applyHanzi(seal, UITheme.TextSize.Hanzi + 2)
	local name: TextLabel = make("TextLabel", {
		Name = "Caption",
		Size = UDim2.new(1, 0, 0, 18),
		Position = UDim2.new(0, 0, 1, -22),
		BackgroundTransparency = 1,
		Text = caption,
		TextSize = 15,
		FontFace = Faces.Button,
		TextColor3 = Colors.Text,
		ZIndex = 3,
	}, button)
	MurimFrame.inkStroke(name)

	-- Hover lifts the glyph and brightens the gold edge; pressing sinks it like a bevelled tile.
	local function pose(lift: number, color: Color3)
		seal.Position = UDim2.fromOffset(0, 3 - lift)
		name.Position = UDim2.new(0, 0, 1, -22 - lift)
		for _, edge in edges do
			edge.Color = color
		end
	end
	button.MouseEnter:Connect(function()
		pose(2, MurimFrame.BRASS)
	end)
	button.MouseLeave:Connect(function()
		pose(0, MurimFrame.BRASS_DARK)
	end)
	button.MouseButton1Down:Connect(function()
		pose(-2, MurimFrame.BRASS)
	end)
	button.MouseButton1Up:Connect(function()
		pose(0, MurimFrame.BRASS_DARK)
	end)

	dockPlaques[button] = slot
	watchDock()
	layoutDock()
	return button
end

-- Lights a dock plaque while its panel is open.
function MurimFrame.setDockActive(button: TextButton, active: boolean)
	button.BackgroundColor3 = if active then Colors.Cinnabar else Colors.LacquerHover
end

return MurimFrame
