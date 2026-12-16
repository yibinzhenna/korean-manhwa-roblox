--!strict

-- The opening cinematic: ink drops bloom into the Azure Dragon palace, the coming-of-age toast turns to
-- betrayal, the painting tears onto a crimson sky, a jade light carries one stubborn heartbeat down, and
-- 江湖傳說 slams in before the screen hands over to Elder Shen.
--
-- It plays as four ink paintings on silk (palace, throne hall, crimson sky, rebirth), each with a red seal
-- and a vertical verse, its scenery in three planes that drift apart a few pixels for restrained
-- parallax. Everything is drawn from Frames, UIGradients, UIStrokes and tweens inside one ScreenGui; a
-- panel only shows an image when Shared/PrologueArt names an approved backdrop for it. The beats, timings, subtitles and sound hooks live in Shared/PrologueTimeline; this module
-- only draws what that state machine reports. Presentation only: it reads no remotes and grants nothing.
--
-- PrologueCinematic.play(options) yields until the cinematic ends and returns true when it was skipped.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local AudioConfig = require(ReplicatedStorage.AudioConfig)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local MurimVFX = require(ReplicatedStorage.Shared.MurimVFX)
local PrologueArt = require(ReplicatedStorage.Shared.PrologueArt)
local PrologueTimeline = require(ReplicatedStorage.Shared.PrologueTimeline)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
script.Parent:WaitForChild("CombatVFX") -- sibling modules may be cloned after this module is required
local CombatVFX = require(script.Parent.CombatVFX)
script.Parent:WaitForChild("SkipPlaque")
local SkipPlaque = require(script.Parent.SkipPlaque)

local Colors = UITheme.Colors
local Faces = UITheme.Faces
local TextSize = UITheme.TextSize

local PrologueCinematic = {}

export type Options = {
	-- Runs as the cinematic lets go of the screen (natural end or skip), while it is still covered.
	onHandoff: (() -> ())?,
}

PrologueCinematic.GUI_NAME = "PrologueCinematic"
PrologueCinematic.SKIP_GUI_NAME = "PrologueSkip"
PrologueCinematic.DISPLAY_ORDER = 30
-- Failsafe: the film never holds the screen longer than this, whatever went wrong with its clock.
PrologueCinematic.MAX_SECONDS = PrologueTimeline.TOTAL_SECONDS + 6

-- Scene art is laid out on a 1280x720 stage scaled to cover the screen; text sits on a 960x540 overlay
-- scaled to fit inside it, so no subtitle or title is ever cropped on a narrow phone.
local STAGE = Vector2.new(1280, 720)
local OVERLAY = Vector2.new(960, 540)
local STAGE_OVERSCAN = 1.05 -- room for the shake without showing an edge

-- TextSize tops out at 100, so the title is drawn at 100px and enlarged by its UIScale.
local TITLE_SIZE = 100
local TITLE_REST_SCALE = 1.35
local TITLE_LATIN_SIZE = 60
local TITLE_TAGLINE_SIZE = 28
-- Title card rows on the overlay, top to bottom: hanzi, Latin title, rule, tagline. Each row clears the next,
-- and the tagline ends above the subtitle box.
local TITLE_HANZI_Y = 140
local TITLE_LATIN_Y = 276
local TITLE_RULE_Y = 314
local TITLE_TAGLINE_Y = 318 -- top edge
local TITLE_SWASH = Vector2.new(760, 150)
local SUBTITLE_HEIGHT = 120
local SUBTITLE_FOOT = 62
local SUBTITLE_SIZE = 24
local SHOUT_SIZE = 46
local SPEAKER_SIZE = TextSize.PlayerName
local SUBTITLE_BACKING = 0.5
local LETTERBOX = 0.09 -- height of each letterbox bar, as a share of the screen
-- The overlay is scaled down to fit a phone (about 0.7), so the subtitle and speaker are drawn larger there:
-- neither may land under this many pixels on screen.
local MIN_RENDERED = TextSize.Caption

local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)
local INK_WASH = Color3.fromRGB(70, 76, 96)
local INK_WASH_PALE = Color3.fromRGB(128, 132, 150)
local SILK_FIBRE = Color3.fromRGB(236, 222, 196)
local PALACE_SILK_TOP = Color3.fromRGB(30, 32, 44)
local PALACE_SILK_BOTTOM = Color3.fromRGB(48, 42, 50)
local HALL_SILK_TOP = Color3.fromRGB(58, 26, 18)
local REBIRTH_SILK_TOP = Color3.fromRGB(10, 26, 22)
local REBIRTH_SILK_BOTTOM = Color3.fromRGB(2, 6, 6)
local TITLE_SILK_TOP = Color3.fromRGB(30, 12, 10)
local TITLE_SILK_BOTTOM = Color3.fromRGB(5, 2, 2)
local SEAL_RED = Color3.fromRGB(176, 34, 28)
local SEAL_TEXT = Color3.fromRGB(250, 232, 206)
local VERSE_TEXT = Color3.fromRGB(236, 222, 196)
local SILHOUETTE = Color3.fromRGB(10, 8, 12)
local LANTERN = Color3.fromRGB(240, 156, 72)
local LANTERN_PALE = Color3.fromRGB(252, 208, 128)
local HALL_GLOW = Color3.fromRGB(168, 78, 40)
local HALL_DARK = Color3.fromRGB(20, 8, 8)
local CRIMSON = Color3.fromRGB(190, 28, 30)
local CRIMSON_DEEP = Color3.fromRGB(60, 6, 12)
local JADE_LIGHT = Color3.fromRGB(170, 232, 200)
local EMBER = Color3.fromRGB(255, 170, 70)
local TITLE_GOLD_TOP = Color3.fromRGB(255, 236, 170)
local TITLE_GOLD = Color3.fromRGB(217, 169, 78) -- #D9A94E
local TITLE_GOLD_BOTTOM = Color3.fromRGB(184, 128, 44)
local SHOUT_COLOR = Color3.fromRGB(255, 222, 160)

-- Decaying shake offsets as fractions of the strength (x, y).
local SHAKE_STEPS = { { 1, -0.6 }, { -0.8, 0.7 }, { 0.6, 0.4 }, { -0.4, -0.3 }, { 0.2, 0.15 }, { 0, 0 } }
local SHAKE_STEP_SECONDS = 0.04

type Shaken = { target: GuiObject, rest: UDim2 }

type Scene = {
	gui: ScreenGui,
	stage: Frame,
	stageScale: UIScale,
	overlayScale: UIScale,
	palace: CanvasGroup,
	planes: { [string]: Planes },
	lanterns: { Frame },
	throne: CanvasGroup,
	prince: Frame,
	guard: Frame,
	cup: Frame,
	crimson: CanvasGroup,
	crimsonBlaze: Frame,
	rebirth: CanvasGroup,
	beam: Frame,
	orb: Frame,
	title: CanvasGroup,
	swash: Frame,
	embers: Frame,
	flash: Frame,
	curtain: Frame,
	barTop: Frame,
	barBottom: Frame,
	overlay: Frame,
	titleHolder: Frame,
	titleScale: UIScale,
	titleHanzi: TextLabel,
	titleLatin: TextLabel,
	titleTagline: TextLabel,
	titleRule: Frame,
	subtitle: Frame,
	subtitleBacking: Frame,
	speaker: TextLabel,
	line: TextLabel,
	lineScale: UIScale,
	shaken: { Shaken },
	connections: { RBXScriptConnection },
}

local playing = false

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className) :: any
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

local function tween(
	instance: Instance,
	seconds: number,
	goals: { [string]: any },
	style: Enum.EasingStyle?,
	direction: Enum.EasingDirection?
): Tween
	local t = TweenService:Create(
		instance,
		TweenInfo.new(seconds, style or Enum.EasingStyle.Sine, direction or Enum.EasingDirection.Out),
		goals
	)
	t:Play()
	return t
end

local function px(x: number, y: number): UDim2
	return UDim2.fromOffset(x, y)
end

-- Plain block positioned by its top-left corner, in stage pixels.
local function block(parent: Instance, x: number, y: number, w: number, h: number, color: Color3, alpha: number?): Frame
	return make("Frame", {
		Position = px(x, y),
		Size = px(w, h),
		BackgroundColor3 = color,
		BackgroundTransparency = alpha or 0,
		BorderSizePixel = 0,
	}, parent)
end

local function disc(parent: Instance, x: number, y: number, diameter: number, color: Color3, alpha: number?): Frame
	local circle: Frame = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = px(x, y),
		Size = px(diameter, diameter),
		BackgroundColor3 = color,
		BackgroundTransparency = alpha or 0,
		BorderSizePixel = 0,
	}, parent)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, circle)
	return circle
end

local function vertical(parent: Instance, top: Color3, bottom: Color3)
	make("UIGradient", { Rotation = 90, Color = ColorSequence.new(top, bottom) }, parent)
end

local function layer(parent: Instance, name: string, zIndex: number): CanvasGroup
	return make("CanvasGroup", {
		Name = name,
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = BLACK,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		GroupTransparency = 1,
		ZIndex = zIndex,
	}, parent)
end

-- Ink painting kit ---------------------------------------------------------------------------------------
-- Every panel is painted the same way: a silk ground with fibres and a darkened edge, soft ink-wash
-- peaks, tapered brush strokes, a red seal and a vertical verse. Panels hold their scenery in three
-- planes (Far, Mid, Near) that drift apart a few pixels over their beat; an optional illustrated
-- backdrop from PrologueArt sits between the scenery and the actors.

type Planes = { Far: Frame, Mid: Frame, Near: Frame }

local PLANE_Z = { Far = 1, Mid = 2, Near = 4 }
local ART_Z = 3
local MARKS_Z = 5
-- Effects drawn into a panel during its beat (shards, the blade, ash, rings) sit above every plane.
local EFFECT_Z = 6

-- Soft ink-wash peak: a tall rounded stroke, densest at its crown and fading into the mist below it.
local function washPeak(
	parent: Instance,
	x: number,
	baseY: number,
	width: number,
	height: number,
	color: Color3,
	alpha: number
): Frame
	local stroke: Frame = make("Frame", {
		Name = "Peak",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = px(x, baseY),
		Size = px(width, height),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
	}, parent)
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, stroke)
	make("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, alpha),
			NumberSequenceKeypoint.new(0.45, math.min(1, alpha + 0.12)),
			NumberSequenceKeypoint.new(0.85, 1),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, stroke)
	return stroke
end

-- A range of overlapping peaks, so a mountain reads as layered washes rather than one shape.
local function range(parent: Instance, x: number, baseY: number, height: number, color: Color3, alpha: number)
	washPeak(parent, x, baseY, height * 0.55, height, color, alpha)
	washPeak(parent, x - height * 0.32, baseY, height * 0.5, height * 0.72, color, math.min(1, alpha + 0.08))
	washPeak(parent, x + height * 0.3, baseY, height * 0.42, height * 0.6, color, math.min(1, alpha + 0.12))
end

-- Tapered brush stroke from (x, y): heavy where the brush lands, dry and broken where it lifts.
local function brush(
	parent: Instance,
	x: number,
	y: number,
	length: number,
	thickness: number,
	rotation: number,
	color: Color3,
	alpha: number
): Frame
	local stroke: Frame = make("Frame", {
		Name = "Brush",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = px(x, y),
		Size = px(length, thickness),
		Rotation = rotation,
		BackgroundColor3 = color,
		BorderSizePixel = 0,
	}, parent)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, stroke)
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, math.min(1, alpha + 0.25)),
			NumberSequenceKeypoint.new(0.1, alpha),
			NumberSequenceKeypoint.new(0.65, math.min(1, alpha + 0.1)),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, stroke)
	return stroke
end

-- Flattened ink blot: pine needles, cloud, mist.
local function inkBlot(
	parent: Instance,
	x: number,
	y: number,
	w: number,
	h: number,
	color: Color3,
	alpha: number
): Frame
	local shape: Frame = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = px(x, y),
		Size = px(w, h),
		BackgroundColor3 = color,
		BackgroundTransparency = alpha,
		BorderSizePixel = 0,
	}, parent)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, shape)
	return shape
end

-- A pine leaning in from the edge of the frame: the classic foreground of a shan shui scroll.
local function pine(parent: Instance, x: number, y: number, scale: number, color: Color3)
	brush(parent, x, y, 260 * scale, 16 * scale, -64, color, 0.05)
	local tipX = x + math.cos(math.rad(-64)) * 230 * scale
	local tipY = y + math.sin(math.rad(-64)) * 230 * scale
	for index, branch in { { 0.35, 140, -8 }, { 0.6, 110, 10 }, { 0.85, 90, -14 } } do
		local bx = x + (tipX - x) * branch[1]
		local by = y + (tipY - y) * branch[1]
		brush(parent, bx, by, branch[2] * scale, 7 * scale, branch[3], color, 0.1)
		local reach = branch[2] * scale * 0.75
		inkBlot(parent, bx + reach, by - 6 * scale, 120 * scale, 30 * scale, color, 0.12 + index * 0.04)
		inkBlot(parent, bx + reach * 0.55, by - 14 * scale, 90 * scale, 24 * scale, color, 0.2 + index * 0.04)
	end
end

-- Silk ground: tone, fibres and a darkened edge, shared by every panel so they read as one scroll.
local function silk(scene: CanvasGroup, top: Color3, bottom: Color3, seed: number)
	local ground = block(scene, 0, 0, STAGE.X, STAGE.Y, WHITE)
	ground.Name = "Silk"
	vertical(ground, top, bottom)
	local rng = Random.new(seed)
	for _ = 1, 26 do
		local fibre = block(scene, 0, rng:NextInteger(0, STAGE.Y), STAGE.X, 1, SILK_FIBRE, rng:NextNumber(0.9, 0.97))
		fibre.Name = "Fibre"
		fibre.ZIndex = MARKS_Z
	end
	for _ = 1, 12 do
		local fibre = block(scene, rng:NextInteger(0, STAGE.X), 0, 1, STAGE.Y, SILK_FIBRE, rng:NextNumber(0.94, 0.98))
		fibre.Name = "Fibre"
		fibre.ZIndex = MARKS_Z
	end
	-- Aged edges: the scroll darkens toward its border.
	for _, edge in { { 0, 0, STAGE.X, 160, 90 }, { 0, STAGE.Y - 160, STAGE.X, 160, -90 } } do
		local shade = block(scene, edge[1], edge[2], edge[3], edge[4], BLACK)
		shade.Name = "Edge"
		shade.ZIndex = MARKS_Z
		make("UIGradient", { Rotation = edge[5], Transparency = NumberSequence.new(0.45, 1) }, shade)
	end
	for _, edge in { { 0, 0 }, { STAGE.X - 220, 180 } } do
		local shade = block(scene, edge[1], 0, 220, STAGE.Y, BLACK)
		shade.Name = "Edge"
		shade.ZIndex = MARKS_Z
		make("UIGradient", { Rotation = edge[2], Transparency = NumberSequence.new(0.4, 1) }, shade)
	end
end

local function planes(scene: CanvasGroup): Planes
	local made = {}
	for name, zIndex in PLANE_Z do
		made[name] = make("Frame", {
			Name = name,
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = zIndex,
		}, scene)
	end
	return made :: any
end

-- One character per line: hanzi set as a vertical column.
local function stacked(text: string): string
	local chars = {}
	for _, code in utf8.codes(text) do
		table.insert(chars, utf8.char(code))
	end
	return table.concat(chars, "\n")
end

-- The panel's seal (top right) and verse (down the left edge). The holder is kept on the part of the
-- stage the screen actually shows by fit(), so neither is cropped off on any window shape.
local function marks(scene: CanvasGroup, panel: PrologueArt.Panel)
	local holder: Frame = make("Frame", {
		Name = "Marks",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = MARKS_Z,
	}, scene)
	local seal: Frame = make("Frame", {
		Name = "Seal",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -150, LETTERBOX, 80),
		Size = px(64, 64),
		Rotation = -4,
		BackgroundColor3 = SEAL_RED,
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
	}, holder)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, seal)
	make("UIStroke", { Color = SEAL_RED, Thickness = 2, Transparency = 0.35 }, seal)
	local glyphs: TextLabel = make("TextLabel", {
		Name = "Glyphs",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = stacked(panel.seal),
	}, seal)
	UITheme.applyHanzi(glyphs, 26)
	glyphs.LineHeight = 0.9
	glyphs.TextColor3 = SEAL_TEXT

	local verse: TextLabel = make("TextLabel", {
		Name = "Verse",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0, 150, LETTERBOX, 50),
		Size = px(40, 160),
		BackgroundTransparency = 1,
		Text = stacked(panel.verse),
	}, holder)
	UITheme.applyHanzi(verse, 28)
	verse.LineHeight = 1
	verse.TextYAlignment = Enum.TextYAlignment.Top
	verse.TextColor3 = VERSE_TEXT
	verse.TextTransparency = 0.45
end

-- The approved illustrated backdrop, when PrologueArt names one, laid over the painted scenery.
local function backdrop(scene: CanvasGroup, panel: PrologueArt.Panel)
	local image = PrologueArt.imageFor(panel)
	if not image then
		return
	end
	make("ImageLabel", {
		Name = "Art",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Image = image,
		ScaleType = Enum.ScaleType.Crop,
		ZIndex = ART_Z,
	}, scene)
end

-- One painted panel: silk, three planes, its backdrop and marks.
local function paint(scene: CanvasGroup, top: Color3, bottom: Color3, seed: number): Planes
	silk(scene, top, bottom, seed)
	local made = planes(scene)
	local panel = PrologueArt.panel(scene.Name)
	if panel then
		backdrop(scene, panel)
		marks(scene, panel)
	end
	return made
end

-- One palace tier: a hall with lit windows under a wide roof with upturned eaves.
local function tier(parent: Instance, centerX: number, baseY: number, width: number, height: number)
	block(parent, centerX - width / 2, baseY - height, width, height, SILHOUETTE)
	local windows = math.max(2, math.floor(width / 70))
	for index = 1, windows do
		local x = centerX - width / 2 + (index - 0.5) * (width / windows)
		block(parent, x - 7, baseY - height * 0.62, 14, height * 0.36, LANTERN_PALE, 0.35)
	end
	local roofWidth = width + 96
	local roof = block(parent, centerX - roofWidth / 2, baseY - height - 16, roofWidth, 18, SILHOUETTE)
	make("UICorner", { CornerRadius = UDim.new(0, 9) }, roof)
	block(parent, centerX - (width + 30) / 2, baseY - height - 30, width + 30, 16, SILHOUETTE)
	for _, side in { -1, 1 } do
		-- Upturned eave: a short brush flick rising off each end of the roof.
		brush(
			parent,
			centerX + side * (roofWidth / 2 - 18),
			baseY - height - 10,
			34,
			9,
			if side > 0 then -28 else 208,
			SILHOUETTE,
			0
		)
	end
end

-- Panel 1: the Azure Dragon palace on its cliff, a moon in mist, lanterns waking below.
local function buildPalace(scene: CanvasGroup): (Planes, { Frame })
	local layers = paint(scene, PALACE_SILK_TOP, PALACE_SILK_BOTTOM, 907)
	local far, mid, near = layers.Far, layers.Mid, layers.Near

	inkBlot(far, 990, 160, 360, 360, Colors.Parchment, 0.94)
	inkBlot(far, 990, 160, 150, 150, Colors.Parchment, 0.14)
	brush(far, 820, 190, 380, 14, -2, INK_WASH_PALE, 0.55)
	range(far, 180, 600, 420, INK_WASH_PALE, 0.5)
	range(far, 1120, 610, 460, INK_WASH_PALE, 0.45)
	range(far, 470, 620, 300, INK_WASH_PALE, 0.62)

	-- The palace on its cliff: outer wall, gate towers and the three-tiered hall.
	range(mid, 640, 720, 300, INK_WASH, 0.2)
	block(mid, 0, 560, STAGE.X, 160, SILHOUETTE)
	for x = 30, STAGE.X, 64 do
		block(mid, x, 546, 34, 16, SILHOUETTE)
	end
	tier(mid, 250, 560, 150, 70)
	tier(mid, 1040, 560, 150, 70)
	block(mid, 400, 520, 480, 40, SILHOUETTE)
	tier(mid, 640, 520, 420, 96)
	tier(mid, 640, 394, 300, 80)
	tier(mid, 640, 284, 180, 64)
	block(mid, 636, 170, 8, 34, SILHOUETTE)
	disc(mid, 640, 166, 14, LANTERN_PALE, 0.2)
	local mist = block(mid, 0, 440, STAGE.X, 280, INK_WASH_PALE)
	make("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.6, 0.8),
			NumberSequenceKeypoint.new(1, 0.55),
		}),
	}, mist)

	-- Lantern bokeh: soft warm discs, hidden until the "lanterns" cue.
	local rng = Random.new(907)
	local lanterns: { Frame } = {}
	for index = 1, 22 do
		local size = rng:NextInteger(14, 64)
		local lantern = disc(
			near,
			rng:NextInteger(40, 1240),
			rng:NextInteger(330, 690),
			size,
			if index % 3 == 0 then LANTERN_PALE else LANTERN,
			1
		)
		lantern.Name = "Lantern"
		lantern:SetAttribute("Glow", rng:NextNumber(0.55, 0.86))
		make("UIStroke", { Color = LANTERN_PALE, Thickness = 1, Transparency = 1 }, lantern)
		table.insert(lanterns, lantern)
	end
	pine(near, 20, 330, 1.1, SILHOUETTE)
	range(near, 1240, 780, 260, SILHOUETTE, 0.05)
	return layers, lanterns
end

-- A robed silhouette standing on (x, baseY). Returns the holder so the whole figure can move and tilt.
local function figure(parent: Instance, name: string, x: number, baseY: number, height: number): Frame
	local width = height * 0.42
	local holder: Frame = make("Frame", {
		Name = name,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = px(x, baseY),
		Size = px(width, height),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, parent)
	local head = height * 0.17
	disc(holder, width / 2, head / 2, head, SILHOUETTE)
	local shoulders = block(holder, width * 0.08, head * 0.95, width * 0.84, height * 0.34, SILHOUETTE)
	make("UICorner", { CornerRadius = UDim.new(0, math.floor(width * 0.22)) }, shoulders)
	block(holder, width * 0.14, head + height * 0.2, width * 0.72, height * 0.45, SILHOUETTE)
	local hem = block(holder, 0, height * 0.72, width, height * 0.28, SILHOUETTE)
	make("UICorner", { CornerRadius = UDim.new(0, math.floor(width * 0.12)) }, hem)
	-- Sleeves: two loose brush strokes falling from the shoulders.
	brush(holder, width * 0.12, head * 1.3, height * 0.46, width * 0.2, 104, SILHOUETTE, 0)
	brush(holder, width * 0.88, head * 1.3, height * 0.46, width * 0.2, 76, SILHOUETTE, 0)
	return holder
end

-- Panel 2: the coming-of-age banquet in the throne hall, painted in lamp-lit sepia.
local function buildThrone(scene: CanvasGroup): (Planes, Frame, Frame, Frame)
	local layers = paint(scene, HALL_SILK_TOP, HALL_DARK, 41)
	local far, mid, near = layers.Far, layers.Mid, layers.Near

	-- Lit lattice screen behind the dais: what the silhouettes are read against.
	local screen = block(far, 290, 90, 700, 470, HALL_GLOW, 0.2)
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(LANTERN, HALL_GLOW),
		Transparency = NumberSequence.new(0.1, 0.75),
	}, screen)
	for x = 330, 950, 62 do
		block(far, x, 90, 5, 470, HALL_DARK, 0.35)
	end
	for y = 150, 520, 74 do
		block(far, 290, y, 700, 4, HALL_DARK, 0.45)
	end
	-- A coiled dragon brushed onto the screen in dry ink.
	for index, stroke in { { 380, 200, 260, -12 }, { 610, 150, 240, 18 }, { 520, 330, 300, -6 }, { 760, 290, 200, 24 } } do
		brush(far, stroke[1], stroke[2], stroke[3], 10 - index, stroke[4], HALL_DARK, 0.45)
	end

	-- Dais, dragon throne and pillars.
	block(mid, 220, 560, 840, 26, SILHOUETTE)
	block(mid, 140, 586, 1000, 30, SILHOUETTE)
	block(mid, 0, 616, STAGE.X, 104, SILHOUETTE)
	brush(mid, 220, 561, 840, 2, 0, Colors.Gold, 0.55)
	local back = block(mid, 545, 250, 190, 310, SILHOUETTE)
	make("UICorner", { CornerRadius = UDim.new(0, 26) }, back)
	block(mid, 505, 400, 270, 160, SILHOUETTE)
	disc(mid, 545, 250, 54, SILHOUETTE)
	disc(mid, 735, 250, 54, SILHOUETTE)
	disc(mid, 640, 232, 70, SILHOUETTE)
	for _, x in { 250, 970 } do
		block(mid, x, 0, 60, STAGE.Y, SILHOUETTE)
		block(mid, x - 12, 0, 84, 30, SILHOUETTE)
	end

	-- The Regent (tall court hat) and the half-brother flank the prince.
	local regent = figure(near, "Regent", 452, 586, 250)
	block(regent, regent.Size.X.Offset / 2 - 13, -26, 26, 34, SILHOUETTE)
	figure(near, "HalfBrother", 838, 586, 226)

	local prince = figure(near, "Prince", 640, 586, 236)
	local princeWidth = prince.Size.X.Offset
	block(prince, princeWidth / 2 - 16, -8, 32, 7, Colors.Gold)
	block(prince, princeWidth / 2 - 3, -18, 6, 12, Colors.Gold)

	-- Mei Lan waits in the shadow of the last pillar, sword at her side.
	local guard = figure(near, "MeiLan", 1052, 586, 216)
	local guardWidth = guard.Size.X.Offset
	make("Frame", {
		Name = "Sword",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = px(guardWidth * 0.92, 140),
		Size = px(4, 132),
		Rotation = 24,
		BackgroundColor3 = Colors.GoldPale,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
	}, guard)

	-- Foreground pillars and a hanging silk banner frame the scene closest to the viewer.
	for _, x in { 96, 1124 } do
		block(near, x, 0, 60, STAGE.Y, SILHOUETTE)
		block(near, x - 12, 0, 84, 30, SILHOUETTE)
	end
	local banner = block(near, 170, 0, 54, 300, CRIMSON_DEEP, 0.1)
	make("UIGradient", { Rotation = 90, Transparency = NumberSequence.new(0, 0.6) }, banner)

	local cup: Frame = make("Frame", {
		Name = "Cup",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = px(690, 448),
		Size = px(18, 22),
		BackgroundColor3 = Colors.Gold,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, near)
	make("UICorner", { CornerRadius = UDim.new(0, 5) }, cup)
	return layers, prince, guard, cup
end

-- Panel 3: behind the torn painting, a crimson sky over black ink mountains and a dead branch.
local function buildCrimson(scene: CanvasGroup): (Planes, Frame)
	local layers = paint(scene, CRIMSON, CRIMSON_DEEP, 23)
	local far, mid, near = layers.Far, layers.Mid, layers.Near

	inkBlot(far, 640, 250, 560, 560, CRIMSON, 0.7)
	local sun = inkBlot(far, 640, 250, 300, 300, HALL_DARK, 0)
	make("UIStroke", { Color = LANTERN, Thickness = 3, Transparency = 0.2 }, sun)
	brush(far, 300, 300, 700, 16, -3, HALL_DARK, 0.5)
	brush(far, 520, 340, 520, 10, 2, HALL_DARK, 0.6)

	range(mid, 180, 720, 420, SILHOUETTE, 0.15)
	range(mid, 1120, 720, 460, SILHOUETTE, 0.1)
	range(mid, 640, 760, 320, SILHOUETTE, 0)

	-- A dead branch reaching in from the right, its twigs dry-brushed.
	brush(near, 1300, 120, 420, 18, 168, SILHOUETTE, 0)
	brush(near, 1060, 170, 160, 8, 214, SILHOUETTE, 0.05)
	brush(near, 980, 186, 120, 6, 150, SILHOUETTE, 0.1)
	brush(near, 1150, 150, 120, 6, 120, SILHOUETTE, 0.1)

	-- Brightens when the "crimsonSky" cue lands.
	local blaze = block(scene, 0, 0, STAGE.X, STAGE.Y, CRIMSON, 1)
	blaze.Name = "Blaze"
	blaze.ZIndex = ART_Z + 1
	make("UIGradient", { Rotation = 90, Transparency = NumberSequence.new(0, 1) }, blaze)
	return layers, blaze
end

-- Panel 4: darkness, faint jade peaks, and the light that carries him to a new life.
local function buildRebirth(scene: CanvasGroup): (Planes, Frame, Frame)
	local layers = paint(scene, REBIRTH_SILK_TOP, REBIRTH_SILK_BOTTOM, 61)
	local far, mid, near = layers.Far, layers.Mid, layers.Near

	range(far, 260, 640, 380, JADE_LIGHT, 0.9)
	range(far, 1030, 650, 420, JADE_LIGHT, 0.88)
	for index, cloud in { { 300, 220, 420 }, { 980, 260, 360 }, { 640, 140, 500 } } do
		brush(mid, cloud[1] - cloud[3] / 2, cloud[2], cloud[3], 18 - index * 3, 0, JADE_LIGHT, 0.82)
	end

	local beam: Frame = make("Frame", {
		Name = "JadeLight",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = px(640, 0),
		Size = px(220, 520),
		BackgroundColor3 = JADE_LIGHT,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, near)
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.42, 0.55),
			NumberSequenceKeypoint.new(0.5, 0.1),
			NumberSequenceKeypoint.new(0.58, 0.55),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, beam)

	disc(near, 640, 500, 300, JADE_LIGHT, 0.93)
	disc(near, 640, 500, 130, JADE_LIGHT, 0.82)
	local orb = disc(near, 640, 500, 44, JADE_LIGHT, 1)
	orb.Name = "Heart"
	orb.ZIndex = 3
	return layers, beam, orb
end

local function buildTitleBackdrop(scene: CanvasGroup): Frame
	silk(scene, TITLE_SILK_TOP, TITLE_SILK_BOTTOM, 83)
	inkBlot(scene, 640, 330, 900, 900, Colors.Cinnabar, 0.9)
	range(scene, 200, 720, 420, SILHOUETTE, 0.2)
	range(scene, 1090, 720, 460, SILHOUETTE, 0.2)

	local embers: Frame = make("Frame", {
		Name = "Embers",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = EFFECT_Z,
	}, scene)
	return embers
end

local function label(parent: Instance, name: string, props: { [string]: any }): TextLabel
	local text: TextLabel = make("TextLabel", {
		Name = name,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		TextTransparency = 1,
		Active = false,
	}, parent)
	for key, value in props do
		(text :: any)[key] = value
	end
	return text
end

-- Shows or hides a label together with its outline. A UIStroke keeps drawing after TextTransparency reaches 1,
-- which leaves a dark ghost of the words on screen, so the two always move as one.
local function fadeText(text: TextLabel, seconds: number, shown: boolean)
	local alpha = if shown then 0 else 1
	local stroke = text:FindFirstChildOfClass("UIStroke")
	if seconds <= 0 then
		text.TextTransparency = alpha
		if stroke then
			stroke.Transparency = alpha
		end
		return
	end
	tween(text, seconds, { TextTransparency = alpha })
	if stroke then
		tween(stroke, seconds, { Transparency = alpha })
	end
end

-- Gold calligraphy face: white text under a pale-to-deep gold gradient, inside a heavy ink outline.
local function gild(text: TextLabel, outline: number)
	text.TextColor3 = WHITE
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, TITLE_GOLD_TOP),
			ColorSequenceKeypoint.new(0.55, TITLE_GOLD),
			ColorSequenceKeypoint.new(1, TITLE_GOLD_BOTTOM),
		}),
	}, text)
	make("UIStroke", {
		Name = "DarkStroke",
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Color = MurimFrame.INK_STROKE,
		Thickness = outline,
		LineJoinMode = Enum.LineJoinMode.Round,
	}, text)
end

local function buildOverlay(scene: Scene, overlay: Frame)
	local middle = OVERLAY.X / 2

	-- The brush stroke the title lands on: wipes in from the left on the slam.
	local swash: Frame = make("Frame", {
		Name = "BrushStroke",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = px(middle - TITLE_SWASH.X / 2, TITLE_HANZI_Y + 6),
		Size = px(0, TITLE_SWASH.Y),
		Rotation = -3,
		BackgroundColor3 = Color3.fromRGB(104, 22, 18),
		BorderSizePixel = 0,
	}, overlay)
	make("UICorner", { CornerRadius = UDim.new(0, 48) }, swash)
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.5),
			NumberSequenceKeypoint.new(0.12, 0.08),
			NumberSequenceKeypoint.new(0.7, 0.18),
			NumberSequenceKeypoint.new(1, 0.92),
		}),
	}, swash)
	scene.swash = swash

	-- The hero: giant gold hanzi in the sky above the mountains.
	local holder: Frame = make("Frame", {
		Name = "Title",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = px(middle, TITLE_HANZI_Y),
		Size = px(620, 150),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, overlay)
	scene.titleHolder = holder
	scene.titleScale = make("UIScale", { Scale = TITLE_REST_SCALE }, holder)
	scene.titleHanzi = label(holder, "Hanzi", {
		Size = UDim2.fromScale(1, 1),
		Text = PrologueTimeline.TITLE_HANZI,
	})
	UITheme.applyHanzi(scene.titleHanzi, TITLE_SIZE)
	gild(scene.titleHanzi, 5)

	-- Its own row below: the Latin title in the brush display face, same gold.
	scene.titleLatin = label(overlay, "Latin", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = px(middle, TITLE_LATIN_Y),
		Size = px(900, 70),
		Text = PrologueTimeline.TITLE_LATIN,
		FontFace = Faces.Display,
		TextSize = TITLE_LATIN_SIZE,
		ZIndex = 2,
	})
	gild(scene.titleLatin, 4)

	scene.titleRule = make("Frame", {
		Name = "Rule",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = px(middle, TITLE_RULE_Y),
		Size = px(0, 2),
		BackgroundColor3 = Colors.Gold,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, overlay)
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, scene.titleRule)

	-- Tagline: cream, on its own line under the rule.
	scene.titleTagline = label(overlay, "Tagline", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = px(middle, TITLE_TAGLINE_Y),
		Size = px(900, 36),
		Text = PrologueTimeline.TITLE_TAGLINE,
		FontFace = Faces.Title,
		TextSize = TITLE_TAGLINE_SIZE,
		ZIndex = 2,
	})
	MurimFrame.textOn(scene.titleTagline, "dark")

	-- Subtitles sit just above the lower letterbox bar.
	scene.subtitle = make("Frame", {
		Name = "Subtitle",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = px(middle, OVERLAY.Y - SUBTITLE_FOOT),
		Size = px(860, SUBTITLE_HEIGHT),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, overlay)
	-- A soft band of ink behind the words, so a line stays readable over the brightest panel.
	scene.subtitleBacking = make("Frame", {
		Name = "Backing",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, 80, 1, 16),
		BackgroundColor3 = BLACK,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 0,
	}, scene.subtitle)
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.2, 0),
			NumberSequenceKeypoint.new(0.8, 0),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, scene.subtitleBacking)
	scene.speaker = label(scene.subtitle, "Speaker", {
		Size = UDim2.new(1, 0, 0, 26),
		FontFace = Faces.Title,
		TextSize = SPEAKER_SIZE,
	})
	MurimFrame.textOn(scene.speaker, "dark", "accent")
	scene.line = label(scene.subtitle, "Line", {
		Position = px(0, 30),
		Size = UDim2.new(1, 0, 1, -30),
		FontFace = Faces.Serif,
		TextSize = SUBTITLE_SIZE,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		LineHeight = 1.15,
	})
	MurimFrame.textOn(scene.line, "dark")
	scene.lineScale = make("UIScale", { Scale = 1 }, scene.line)

	-- Nothing is on screen until its cue.
	for _, text in { scene.titleHanzi, scene.titleLatin, scene.titleTagline, scene.speaker, scene.line } do
		fadeText(text, 0, false)
	end
end

-- Design size of overlay text that must stay readable once the overlay's UIScale has shrunk it.
local function readable(scene: Scene, design: number): number
	return math.max(design, math.ceil(MIN_RENDERED / scene.overlayScale.Scale))
end

-- The stage covers the whole screen; the text overlay is contained in the safe area.
local function fit(scene: Scene)
	local viewport = Viewport.size()
	local safe = Viewport.safeSize()
	local cover = math.max(viewport.X / STAGE.X, viewport.Y / STAGE.Y) * STAGE_OVERSCAN
	local contain = math.min(safe.X / OVERLAY.X, safe.Y / OVERLAY.Y)
	scene.stageScale.Scale = math.max(cover, 0.1)
	-- The slice of the stage left on screen once it is scaled to cover; the panel marks live inside it.
	local shown = Vector2.new(
		math.min(STAGE.X, viewport.X / scene.stageScale.Scale),
		math.min(STAGE.Y, viewport.Y / scene.stageScale.Scale)
	)
	for _, canvas in { scene.palace, scene.throne, scene.crimson, scene.rebirth } do
		local held = canvas:FindFirstChild("Marks")
		if held and held:IsA("GuiObject") then
			held.Position = px((STAGE.X - shown.X) / 2, (STAGE.Y - shown.Y) / 2)
			held.Size = px(shown.X, shown.Y)
		end
	end
	scene.overlayScale.Scale = math.clamp(contain, 0.3, 2)
	scene.speaker.TextSize = readable(scene, SPEAKER_SIZE)
	if scene.line.TextSize < SHOUT_SIZE then
		scene.line.TextSize = readable(scene, SUBTITLE_SIZE)
	end
	scene.titleTagline.TextSize = readable(scene, TITLE_TAGLINE_SIZE)
end

local function build(playerGui: Instance): Scene
	local gui: ScreenGui = make("ScreenGui", {
		Name = PrologueCinematic.GUI_NAME,
		ResetOnSpawn = false,
		-- full bleed: the film paints edge to edge, under the notch and Roblox's top bar; its text overlay is
		-- kept inside the safe area by fit().
		ScreenInsets = Enum.ScreenInsets.None,
		DisplayOrder = PrologueCinematic.DISPLAY_ORDER,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	})
	-- Black from the first frame, and every tap is swallowed so nothing behind the film can be pressed.
	local catcher: TextButton = make("TextButton", {
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = BLACK,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
	}, gui)
	catcher:SetAttribute("AudioCue", "none")

	local stage: Frame = make("Frame", {
		Name = "Stage",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = px(STAGE.X, STAGE.Y),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, gui)
	local stageScale: UIScale = make("UIScale", {}, stage)

	local palace = layer(stage, "Palace", 1)
	local palacePlanes, lanterns = buildPalace(palace)
	local throne = layer(stage, "ThroneRoom", 2)
	local thronePlanes, prince, guard, cup = buildThrone(throne)
	local crimson = layer(stage, "CrimsonSky", 1)
	local crimsonPlanes, blaze = buildCrimson(crimson)
	local rebirth = layer(stage, "Rebirth", 3)
	local rebirthPlanes, beam, orb = buildRebirth(rebirth)
	local title = layer(stage, "TitleCard", 4)
	local embers = buildTitleBackdrop(title)

	local flash: Frame = make("Frame", {
		Name = "Flash",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = CRIMSON,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 5,
		Active = false,
	}, gui)

	local function bar(name: string, anchorY: number): Frame
		return make("Frame", {
			Name = name,
			AnchorPoint = Vector2.new(0, anchorY),
			Position = UDim2.fromScale(0, anchorY),
			Size = UDim2.fromScale(1, LETTERBOX),
			BackgroundColor3 = BLACK,
			BorderSizePixel = 0,
			ZIndex = 6,
			Active = false,
		}, gui)
	end
	local barTop, barBottom = bar("LetterboxTop", 0), bar("LetterboxBottom", 1)

	local overlay: Frame = make("Frame", {
		Name = "Overlay",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = px(OVERLAY.X, OVERLAY.Y),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 7,
	}, gui)
	local overlayScale: UIScale = make("UIScale", {}, overlay)

	local curtain: Frame = make("Frame", {
		Name = "Curtain",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = BLACK,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 9,
		Active = false,
	}, gui)

	local scene = {
		gui = gui,
		stage = stage,
		stageScale = stageScale,
		overlayScale = overlayScale,
		palace = palace,
		planes = {
			Palace = palacePlanes,
			ThroneRoom = thronePlanes,
			CrimsonSky = crimsonPlanes,
			Rebirth = rebirthPlanes,
		},
		lanterns = lanterns,
		throne = throne,
		prince = prince,
		guard = guard,
		cup = cup,
		crimson = crimson,
		crimsonBlaze = blaze,
		rebirth = rebirth,
		beam = beam,
		orb = orb,
		title = title,
		embers = embers,
		flash = flash,
		curtain = curtain,
		barTop = barTop,
		barBottom = barBottom,
		overlay = overlay,
		connections = {},
	} :: any
	buildOverlay(scene, overlay)
	scene.shaken = {
		{ target = stage, rest = stage.Position },
		{ target = scene.titleHolder, rest = scene.titleHolder.Position },
	}

	local built = scene :: Scene
	fit(built)
	local camera = Workspace.CurrentCamera
	if camera then
		table.insert(
			built.connections,
			camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
				fit(built)
			end)
		)
	end
	gui.Parent = playerGui
	return built
end

-- Playback ---------------------------------------------------------------------------------------------

type Run = {
	scene: Scene,
	still: boolean, -- reduced motion
	alive: boolean,
	subtitleToken: number,
	heartbeats: number,
}

local function later(run: Run, seconds: number, callback: () -> ())
	task.delay(seconds, function()
		if run.alive then
			callback()
		end
	end)
end

local function shake(run: Run, pixels: number)
	if run.still then
		return
	end
	for index, step in SHAKE_STEPS do
		later(run, (index - 1) * SHAKE_STEP_SECONDS, function()
			for _, shaken in run.scene.shaken do
				local rest = shaken.rest
				shaken.target.Position = UDim2.new(
					rest.X.Scale,
					rest.X.Offset + step[1] * pixels,
					rest.Y.Scale,
					rest.Y.Offset + step[2] * pixels
				)
			end
		end)
	end
end

-- Fades the subtitle out and empties it, so no line outlives its cue or its beat.
local function clearSubtitle(run: Run, seconds: number)
	local scene = run.scene
	run.subtitleToken += 1
	local token = run.subtitleToken
	fadeText(scene.speaker, seconds, false)
	fadeText(scene.line, seconds, false)
	tween(scene.subtitleBacking, seconds, { BackgroundTransparency = 1 })
	later(run, seconds, function()
		if run.subtitleToken == token then
			scene.speaker.Text = ""
			scene.line.Text = ""
		end
	end)
end

local function showSubtitle(run: Run, cue: PrologueTimeline.Cue)
	local scene = run.scene
	run.subtitleToken += 1
	local token = run.subtitleToken
	local shout = cue.shout == true
	scene.speaker.Text = cue.speaker or ""
	scene.line.Text = cue.text or ""
	scene.line.FontFace = if shout then Faces.Title else Faces.Serif
	scene.line.TextSize = if shout then SHOUT_SIZE else readable(scene, SUBTITLE_SIZE)
	scene.line.TextColor3 = if shout then SHOUT_COLOR else UITheme.textOn("dark")
	scene.lineScale.Scale = if shout and not run.still then 1.35 else 1
	if shout and not run.still then
		tween(scene.lineScale, 0.22, { Scale = 1 }, Enum.EasingStyle.Back)
	end
	fadeText(scene.speaker, 0.25, true)
	fadeText(scene.line, 0.25, true)
	tween(scene.subtitleBacking, 0.25, { BackgroundTransparency = SUBTITLE_BACKING })
	later(run, cue.hold or 2, function()
		if run.subtitleToken == token then
			clearSubtitle(run, PrologueTimeline.SUBTITLE_FADE)
		end
	end)
end

-- Where each ink drop lands on the stage, and how far the painting has developed after it.
local INK_DROPS = { { 420, 300, 0.78 }, { 880, 420, 0.55 }, { 620, 220, 0.3 } }

local function inkDrop(run: Run, index: number)
	local scene = run.scene
	local drop = INK_DROPS[math.clamp(index, 1, #INK_DROPS)]
	local blot = disc(scene.stage, drop[1], drop[2], 24, INK_WASH, 0.25)
	blot.ZIndex = 3
	tween(blot, 1.5, { Size = px(760, 760), BackgroundTransparency = 1 }, Enum.EasingStyle.Quint)
	local well: Frame = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = px(drop[1], drop[2]),
		Size = px(420, 420),
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, scene.stage)
	MurimVFX.PlayInkRipple(well, Colors.Parchment, 1.5)
	later(run, 1.9, function()
		blot:Destroy()
		well:Destroy()
	end)
	tween(scene.palace, 0.9, { GroupTransparency = drop[3] })
end

local function lightLanterns(run: Run)
	for index, lantern in run.scene.lanterns do
		local glow = lantern:GetAttribute("Glow")
		local level = if type(glow) == "number" then glow else 0.7
		later(run, (index - 1) * 0.07, function()
			tween(lantern, 0.6, { BackgroundTransparency = level })
			local rim = lantern:FindFirstChildOfClass("UIStroke")
			if rim then
				tween(rim, 0.6, { Transparency = 0.6 })
			end
			if not run.still then
				-- Slow breathing so the bokeh never sits still.
				later(run, 0.6, function()
					TweenService:Create(
						lantern,
						TweenInfo.new(
							1.4 + (index % 5) * 0.3,
							Enum.EasingStyle.Sine,
							Enum.EasingDirection.InOut,
							-1,
							true
						),
						{ BackgroundTransparency = math.min(0.95, level + 0.12) }
					):Play()
				end)
			end
		end)
	end
end

local function shatterCup(run: Run)
	local scene = run.scene
	local cup = scene.cup
	tween(cup, 0.3, { Position = px(700, 584), Rotation = 210 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	later(run, 0.3, function()
		cup.Visible = false
		local rng = Random.new(41)
		local shards = if run.still then 5 else 12
		for index = 1, shards do
			local size = rng:NextInteger(4, 10)
			local shard: Frame = make("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = px(700, 584),
				Size = px(size, size),
				Rotation = rng:NextInteger(0, 90),
				BackgroundColor3 = if index % 3 == 0 then CRIMSON else Colors.GoldPale,
				BorderSizePixel = 0,
				ZIndex = EFFECT_Z,
			}, scene.throne)
			local angle = math.rad(rng:NextInteger(200, 340))
			local reach = rng:NextInteger(50, 170)
			tween(shard, 0.9, {
				Position = px(700 + math.cos(angle) * reach, 584 + math.sin(angle) * reach * 0.7),
				Rotation = shard.Rotation + rng:NextInteger(120, 360),
				BackgroundTransparency = 1,
			}, Enum.EasingStyle.Quint)
			later(run, 1, function()
				shard:Destroy()
			end)
		end
	end)
end

local function crimsonFlash(run: Run)
	local scene = run.scene
	if run.still then
		-- No strobe under reduced motion: the hall simply stains red.
		tween(scene.flash, 0.6, { BackgroundTransparency = 0.72 })
		return
	end
	scene.flash.BackgroundTransparency = 0.05
	tween(scene.flash, 0.7, { BackgroundTransparency = 0.72 }, Enum.EasingStyle.Quad)
	-- The blade: one pale line drawn across the prince.
	local blade: Frame = make("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = px(470, 500),
		Size = px(0, 5),
		Rotation = -32,
		BackgroundColor3 = Colors.GoldPale,
		BorderSizePixel = 0,
		ZIndex = EFFECT_Z,
	}, scene.throne)
	tween(blade, 0.12, { Size = px(420, 5) }, Enum.EasingStyle.Quint)
	later(run, 0.12, function()
		tween(blade, 0.5, { BackgroundTransparency = 1, Size = px(460, 1) })
	end)
	later(run, 0.7, function()
		blade:Destroy()
	end)
end

-- Slow motion: the letterbox closes in, the prince tips backward and Mei Lan is already running.
local function slowFall(run: Run)
	local scene = run.scene
	tween(scene.barTop, 0.5, { Size = UDim2.fromScale(1, 0.14) })
	tween(scene.barBottom, 0.5, { Size = UDim2.fromScale(1, 0.14) })
	tween(scene.prince, 2.9, { Rotation = 74, Position = px(602, 600) }, Enum.EasingStyle.Sine)
	tween(scene.guard, if run.still then 1.2 else 0.55, { Position = px(712, 590) }, Enum.EasingStyle.Quint)
	later(run, 0.6, function()
		tween(scene.guard, 1.6, { Rotation = -9 })
	end)
end

-- Splits the throne room into two paper halves with torn white edges and pulls them apart.
local function tearPaper(run: Run)
	local scene = run.scene
	scene.crimson.GroupTransparency = 0
	tween(scene.barTop, 0.4, { Size = UDim2.fromScale(1, 0.09) })
	tween(scene.barBottom, 0.4, { Size = UDim2.fromScale(1, 0.09) })
	tween(scene.flash, 0.5, { BackgroundTransparency = 1 })
	if run.still then
		tween(scene.throne, 0.9, { GroupTransparency = 1 })
		return
	end

	local seam = STAGE.Y * 0.52
	local halves: { CanvasGroup } = {}
	for index = 1, 2 do
		local top = index == 1
		local half: CanvasGroup = make("CanvasGroup", {
			Name = if top then "TornTop" else "TornBottom",
			Position = px(0, if top then 0 else seam),
			Size = px(STAGE.X, if top then seam else STAGE.Y - seam),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = 2,
		}, scene.stage)
		local copy = scene.throne:Clone()
		copy.Name = "Painting"
		copy.Size = px(STAGE.X, STAGE.Y)
		copy.Position = px(0, if top then 0 else -seam)
		copy.GroupTransparency = 0
		copy.Parent = half
		-- Paper teeth along the seam: squares on their corners, cut in half by the edge of the group.
		local rng = Random.new(if top then 11 else 23)
		local x = -10
		while x < STAGE.X + 20 do
			local size = rng:NextInteger(16, 34)
			make("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = px(x, if top then seam else 0),
				Size = px(size, size),
				Rotation = 45 + rng:NextInteger(-12, 12),
				BackgroundColor3 = Colors.Parchment,
				BorderSizePixel = 0,
				ZIndex = 5,
			}, half)
			x += size * 0.9
		end
		table.insert(halves, half)
	end
	scene.throne.GroupTransparency = 1

	tween(
		halves[1],
		1.1,
		{ Position = px(-70, -seam - 80), Rotation = -6 },
		Enum.EasingStyle.Quart,
		Enum.EasingDirection.In
	)
	tween(
		halves[2],
		1.1,
		{ Position = px(60, STAGE.Y + 80), Rotation = 5 },
		Enum.EasingStyle.Quart,
		Enum.EasingDirection.In
	)
	later(run, 1.2, function()
		for _, half in halves do
			half:Destroy()
		end
	end)
end

local function crimsonSky(run: Run)
	local blaze = run.scene.crimsonBlaze
	blaze.BackgroundTransparency = 0.25
	tween(blaze, 1.8, { BackgroundTransparency = 0.8 })
	-- Ash falls through the red.
	local rng = Random.new(5)
	for _ = 1, if run.still then 6 else 18 do
		local x = rng:NextInteger(0, STAGE.X)
		local ash = disc(run.scene.crimson, x, rng:NextInteger(-80, 200), rng:NextInteger(3, 7), HALL_DARK, 0.2)
		ash.ZIndex = EFFECT_Z
		tween(ash, rng:NextNumber(2.4, 3.6), {
			Position = px(x - rng:NextInteger(30, 120), STAGE.Y + 40),
		}, Enum.EasingStyle.Linear)
	end
end

local function jadeLight(run: Run)
	local scene = run.scene
	tween(scene.rebirth, 0.9, { GroupTransparency = 0 })
	tween(scene.beam, 1.5, { Position = px(640, 520) }, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
	tween(scene.orb, 1.6, { BackgroundTransparency = 0.1 })
	MurimVFX.PlayJadeMistDrift(scene.rebirth, JADE_LIGHT, if run.still then 8 else 22)
	later(run, 1, function()
		scene.crimson.GroupTransparency = 1
		scene.palace.GroupTransparency = 1
	end)
end

local function heartbeat(run: Run)
	local scene = run.scene
	run.heartbeats += 1
	local orb = scene.orb
	-- Each beat is a little stronger than the last.
	local swell = 44 + run.heartbeats * 6
	orb.Size = px(swell + 18, swell + 18)
	tween(orb, 0.5, { Size = px(swell, swell) }, Enum.EasingStyle.Quad)
	local ring = disc(scene.rebirth, 640, 500, 60, JADE_LIGHT, 1)
	ring.ZIndex = EFFECT_Z
	local rim: UIStroke = make("UIStroke", { Color = JADE_LIGHT, Thickness = 3, Transparency = 0.15 }, ring)
	local reach = 260 + run.heartbeats * 90
	tween(ring, 0.8, { Size = px(reach, reach) }, Enum.EasingStyle.Quint)
	tween(rim, 0.8, { Transparency = 1, Thickness = 1 })
	later(run, 0.9, function()
		ring:Destroy()
	end)
end

local function titleSlam(run: Run)
	local scene = run.scene
	scene.title.GroupTransparency = 0
	scene.rebirth.GroupTransparency = 1
	-- The title owns the screen: whatever line was still up goes first.
	clearSubtitle(run, 0)
	local swashSize = px(TITLE_SWASH.X, TITLE_SWASH.Y)
	if run.still then
		fadeText(scene.titleHanzi, 0.7, true)
		tween(scene.swash, 0.7, { Size = swashSize })
		return
	end
	scene.titleScale.Scale = TITLE_REST_SCALE * 3.2
	tween(scene.titleScale, 0.2, { Scale = TITLE_REST_SCALE }, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
	fadeText(scene.titleHanzi, 0.14, true)
	later(run, 0.2, function()
		-- Impact: the stroke wipes in under the glyphs, a gold flare and one ripple.
		tween(scene.swash, 0.28, { Size = swashSize }, Enum.EasingStyle.Quint)
		scene.flash.BackgroundColor3 = TITLE_GOLD_TOP
		scene.flash.BackgroundTransparency = 0.45
		tween(scene.flash, 0.5, { BackgroundTransparency = 1 }, Enum.EasingStyle.Quad)
		MurimVFX.PlayInkRipple(scene.titleHolder, Colors.Gold, 1.3)
		scene.titleScale.Scale = TITLE_REST_SCALE * 0.94
		tween(scene.titleScale, 0.35, { Scale = TITLE_REST_SCALE }, Enum.EasingStyle.Back)
	end)
end

local function titleLatin(run: Run)
	fadeText(run.scene.titleLatin, 0.6, true)
end

local function titleTagline(run: Run)
	local scene = run.scene
	tween(scene.titleRule, 0.6, { Size = px(620, 2) }, Enum.EasingStyle.Quint)
	fadeText(scene.titleTagline, 0.6, true)
end

-- The whole title card leaves before the handoff curtain, so nothing sits frozen under it.
local function titleOut(run: Run)
	local scene = run.scene
	local seconds = PrologueTimeline.TITLE_FADE
	for _, text in { scene.titleHanzi, scene.titleLatin, scene.titleTagline } do
		fadeText(text, seconds, false)
	end
	tween(scene.titleRule, seconds, { BackgroundTransparency = 1 })
	tween(scene.swash, seconds, { BackgroundTransparency = 1 })
end

local function embers(run: Run)
	local scene = run.scene
	local rng = Random.new(77)
	local waves = if run.still then 2 else 7
	local perWave = if run.still then 4 else 6
	for wave = 1, waves do
		later(run, (wave - 1) * 0.5, function()
			for _ = 1, perWave do
				local size = rng:NextInteger(3, 8)
				local x = rng:NextInteger(60, STAGE.X - 60)
				local ember =
					disc(scene.embers, x, STAGE.Y + 10, size, EMBER:Lerp(TITLE_GOLD_TOP, rng:NextNumber()), 0.1)
				local life = rng:NextNumber(2.2, 3.8)
				tween(ember, life, {
					Position = px(x + rng:NextInteger(-140, 140), rng:NextInteger(80, 420)),
					BackgroundTransparency = 1,
				}, Enum.EasingStyle.Sine)
				later(run, life + 0.1, function()
					ember:Destroy()
				end)
			end
		end)
	end
end

local EFFECTS: { [string]: (run: Run) -> () } = {
	palace = function(run)
		tween(run.scene.palace, 1.2, { GroupTransparency = 0 })
	end,
	lanterns = lightLanterns,
	throne = function(run)
		tween(run.scene.throne, 0.8, { GroupTransparency = 0 })
		later(run, 0.9, function()
			run.scene.palace.GroupTransparency = 1
		end)
	end,
	cup = shatterCup,
	flash = crimsonFlash,
	fall = slowFall,
	tear = tearPaper,
	crimsonSky = crimsonSky,
	jadeLight = jadeLight,
	heartbeat = heartbeat,
	titleSlam = titleSlam,
	titleLatin = titleLatin,
	titleTagline = titleTagline,
	titleOut = titleOut,
	embers = embers,
	handoff = function(run)
		tween(run.scene.curtain, 0.9, { BackgroundTransparency = 0 })
	end,
}

-- Scene layers each beat can show; the rest are switched off so only two canvases render at a time.
local BEAT_LAYERS: { [string]: { string } } = {
	ink = { "Palace" },
	betrayal = { "Palace", "ThroneRoom" },
	tear = { "ThroneRoom", "CrimsonSky" },
	rebirth = { "CrimsonSky", "Rebirth" },
	title = { "Rebirth", "TitleCard" },
	handoff = { "TitleCard" },
}

local function beatSeconds(id: string): number
	for _, beat in PrologueTimeline.Beats do
		if beat.id == id then
			return beat.duration
		end
	end
	return 0
end

-- Restrained parallax: the panel's planes slide apart a few pixels over its beat, far slowest.
local function drift(run: Run, beat: string)
	local panel = PrologueArt.panelForBeat(beat)
	local layers = if panel then run.scene.planes[panel.layer] else nil
	if run.still or not layers then
		return
	end
	local seconds = beatSeconds(beat) + 1
	for name, plane in layers :: { [string]: Frame } do
		local reach = PrologueArt.DRIFT[string.lower(name)] or 0
		tween(plane, seconds, { Position = px(-reach, 0) }, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
	end
end

local function enterBeat(run: Run, beat: string)
	local scene = run.scene
	scene.gui:SetAttribute("Beat", beat)
	-- A new beat starts with a clean overlay: no line carries over from the one before.
	if scene.line.Text ~= "" or scene.speaker.Text ~= "" then
		clearSubtitle(run, 0.15)
	end
	local wanted = BEAT_LAYERS[beat]
	if not wanted then
		return
	end
	for _, canvas in { scene.palace, scene.throne, scene.crimson, scene.rebirth, scene.title } do
		canvas.Visible = table.find(wanted, canvas.Name) ~= nil
	end
	drift(run, beat)
end

local function runCue(run: Run, cue: PrologueTimeline.Cue, inkDrops: number): number
	if cue.kind == "subtitle" then
		showSubtitle(run, cue)
	elseif cue.kind == "sfx" then
		if cue.name then
			AudioConfig.cue(cue.name)
		end
	elseif cue.kind == "shake" then
		shake(run, cue.pixels or 6)
	elseif cue.name == "inkDrop" then
		inkDrops += 1
		inkDrop(run, inkDrops)
	else
		local effect = if cue.name then EFFECTS[cue.name] else nil
		if effect then
			effect(run)
		end
	end
	return inkDrops
end

function PrologueCinematic.isPlaying(): boolean
	return playing
end

type Session = {
	scene: Scene?,
	run: Run?,
	skip: SkipPlaque.Plaque?,
	stepper: RBXScriptConnection?,
}

-- Builds the film and yields until it ends. Everything it creates is recorded on `session` first, so
-- PrologueCinematic.play can take it all down again even when a line in here throws.
local function film(session: Session, playerGui: Instance): boolean
	local scene = build(playerGui)
	session.scene = scene
	local run: Run = {
		scene = scene,
		still = CombatVFX.isReducedMotion(),
		alive = true,
		subtitleToken = 0,
		heartbeats = 0,
	}
	session.run = run
	local machine = PrologueTimeline.new(run.still)
	local finished = false
	local inkDrops = 0

	-- The end of the film is read from the machine before any drawing, so an effect that throws can
	-- cost its own frame but never the "done" that lets go of the screen.
	local function handle(events: { PrologueTimeline.Event })
		finished = finished or machine.status == "done"
		for _, event in events do
			if event.kind == "cue" and event.cue then
				inkDrops = runCue(run, event.cue, inkDrops)
			elseif event.kind == "beat" and event.beat then
				enterBeat(run, event.beat)
			end
		end
	end

	local skip = SkipPlaque.create({
		name = PrologueCinematic.SKIP_GUI_NAME,
		displayOrder = PrologueCinematic.DISPLAY_ORDER + 1,
		onSkip = function()
			handle(PrologueTimeline.skip(machine))
		end,
	})
	session.skip = skip
	skip.setVisible(true)

	session.stepper = RunService.Heartbeat:Connect(function(dt: number)
		if not finished then
			handle(PrologueTimeline.step(machine, dt))
		end
	end)
	-- Second layer: whatever happens to the clock above, the film ends by MAX_SECONDS.
	local started = os.clock()
	while not finished and os.clock() - started < PrologueCinematic.MAX_SECONDS do
		task.wait()
	end
	return machine.skipped
end

-- Lifts the curtain on whatever the caller has put underneath, then removes the film.
local function lift(scene: Scene, covered: boolean)
	if not covered then
		-- A skip (or a fault) lands mid-scene: cover the film first.
		tween(scene.curtain, 0.25, { BackgroundTransparency = 0 })
		task.wait(0.25)
	end
	for _, child in scene.gui:GetChildren() do
		if child ~= scene.curtain then
			child:Destroy()
		end
	end
end

function PrologueCinematic.play(options: Options?): boolean
	if playing then
		return false
	end
	playing = true

	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local session: Session = {}
	local ok, result = xpcall(film, debug.traceback, session, playerGui)
	if not ok then
		warn(`PrologueCinematic: the film stopped early and was cleared.\n{result}`)
	end
	local skipped = ok and result == true

	-- Cleanup runs however the film ended (played through, skipped, timed out or threw): stop every
	-- pending effect, hand the screen to the caller, and leave nothing of the film in PlayerGui.
	local scene, run = session.scene, session.run
	if run then
		run.alive = false
	end
	if session.stepper then
		session.stepper:Disconnect()
	end
	if session.skip then
		session.skip.destroy()
	end
	local lifted = false
	if scene then
		for _, connection in scene.connections do
			connection:Disconnect()
		end
		lifted = pcall(lift, scene, ok and not skipped)
	end
	if options and options.onHandoff then
		task.spawn(options.onHandoff)
	end
	if scene and lifted then
		tween(scene.curtain, 0.7, { BackgroundTransparency = 1 })
		task.delay(0.75, function()
			scene.gui:Destroy()
		end)
	end
	if not lifted then
		for _, name in { PrologueCinematic.GUI_NAME, PrologueCinematic.SKIP_GUI_NAME } do
			local stray = playerGui:FindFirstChild(name)
			if stray then
				stray:Destroy()
			end
		end
	end
	playing = false
	return skipped
end

return PrologueCinematic
