--!strict

--[[
	The living pill furnace of the Alchemy Pavilion (丹房), the drawing half. It owns one "stage": a dim
	pavilion alcove with a moon gate, a bronze three-legged 鼎 furnace on a stone dais, the four herb
	beds as tiles around it, and a strip along the foot for the status line / flame name / pill card.
	Everything is plain Frames, UIGradients and UIStrokes; there are no image assets.

	Shared/AlchemyCinematic turns the server's `refine` reply into a timeline of beats, and `play` runs
	those beats on the stage: herbs fly into the furnace, the fire rises (文火 / 武火), qi wisps climb, the
	lid rattles, golden 丹雷 crackles for the top grade, then the pill bursts out with a halo in its
	grade's colour and the 丹成 seal is stamped. With ReduceMotion the pill, seal and card only fade in.

	Display only: nothing here talks to the server or decides an outcome. Every Instance is built once
	in `build` and reused, so a replay creates nothing. A tap on the stage after `skipAfter` seconds
	ends a cinematic, and it always ends by itself.

	To remove the feature: delete this file, Shared/AlchemyCinematic.luau and
	tools/verify/alchemycinematic.luau, then the lines marked "AlchemyCinematic" in tools/verify/verify.luau
	and smoke.luau; AlchemyUI.client.luau is the only caller.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local AudioConfig = require(ReplicatedStorage.AudioConfig)
local Cinematic = require(ReplicatedStorage.Shared.AlchemyCinematic)
local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local HerbConfig = require(ReplicatedStorage.Shared.HerbConfig)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PillConfig = require(ReplicatedStorage.Shared.PillConfig)
local UITheme = require(ReplicatedStorage.Shared.UITheme)

local AlchemyFurnaceFX = {}

-- Width the stage is drawn at; its height follows the panel.
AlchemyFurnaceFX.STAGE_WIDTH = 300
AlchemyFurnaceFX.MIN_HEIGHT = 250

local player = Players.LocalPlayer
local Colors = UITheme.Colors
local Faces = UITheme.Faces
local TextSize = UITheme.TextSize
local rgb = Color3.fromRGB

local ALCOVE_TOP = rgb(30, 16, 15)
local ALCOVE_BOTTOM = rgb(58, 28, 20)
local MOON = rgb(92, 52, 34)
local DAIS = rgb(96, 84, 70)
local BRONZE_LIGHT = rgb(196, 150, 84)
local BRONZE = rgb(122, 84, 44)
local BRONZE_DARK = rgb(64, 40, 24)
local BRONZE_EDGE = rgb(34, 20, 12)
local EMBER = rgb(214, 108, 52)
local GOLD_LIGHT = rgb(255, 226, 150)
local WARN = rgb(244, 164, 140) -- pale cinnabar: failure text on the dark alcove
-- Flame per fire grade: 文火 burns low and amber, 武火 tall and crimson.
local FIRES: { [string]: { core: Color3, glow: Color3, height: number, smoke: Color3 } } = {
	wen = { core = rgb(255, 214, 140), glow = rgb(226, 150, 70), height = 20, smoke = rgb(206, 222, 208) },
	wu = { core = rgb(255, 176, 96), glow = rgb(214, 70, 44), height = 34, smoke = rgb(232, 206, 190) },
}
-- Halo / pill colour per grade. Muted, never neon.
local GRADE_COLORS: { [string]: Color3 } = {
	common = rgb(150, 190, 166),
	rare = rgb(118, 166, 214),
	epic = rgb(166, 128, 226),
	legendary = rgb(244, 206, 120),
}

local FURNACE = Vector2.new(150, 150)
local FOOT = 58 -- strip under the dais for the status line / flame name / pill card
local TILE = 48
local TILE_HEIGHT = 68
local FLAMES = 5
local WISPS = 6
local SPARKS = 14
local BOLT_SEGMENTS = 6
local PILL = 40
local HALO = 64
local SKIP_FADE = 0.2

export type HerbState = "ready" | "locked" | "short"
type Slot = { tile: Frame, rim: UIStroke, count: TextLabel, token: TextLabel }
export type View = {
	stage: Frame,
	scene: Frame,
	furnace: Frame,
	lid: Frame,
	mouth: Frame,
	fire: Frame,
	fireGlow: Frame,
	flames: { Frame },
	wisps: { Frame },
	sparks: { Frame },
	bolt: { Frame },
	flash: Frame,
	halo: Frame,
	haloOuter: Frame,
	ring: Frame,
	ringStroke: UIStroke,
	pill: TextLabel,
	stamp: Frame,
	stampScale: UIScale,
	status: TextLabel,
	flame: Frame,
	flameHanzi: TextLabel,
	flameName: TextLabel,
	card: CanvasGroup,
	cardHanzi: TextLabel,
	cardName: TextLabel,
	cardLine: TextLabel,
	skip: TextButton,
	slots: { [string]: Slot },
	size: Vector2,
	runId: number,
	canSkip: boolean,
	loops: { Tween },
	awake: boolean,
}

export type Refine = {
	pill: PillConfig.Pill,
	rarity: string,
	fire: string,
	herbs: { [string]: number },
	held: number,
}

local rng = Random.new()

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className)
	for key, value in props do
		(instance :: any)[key] = value
	end
	instance.Parent = parent
	return instance
end

local function frame(parent: Instance, name: string, color: Color3?, zIndex: number): Frame
	return make("Frame", {
		Name = name,
		BackgroundColor3 = color or GOLD_LIGHT,
		BackgroundTransparency = if color then 0 else 1,
		BorderSizePixel = 0,
		Active = false,
		ZIndex = zIndex,
	}, parent)
end

local function corner(target: Instance, scale: number, offset: number?)
	make("UICorner", { CornerRadius = UDim.new(scale, offset or 0) }, target)
end

local function edge(target: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	return make("UIStroke", {
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Color = color,
		Thickness = thickness,
		Transparency = transparency or 0,
	}, target)
end

local function shade(target: Instance, top: Color3, bottom: Color3, middle: Color3?)
	local keys = { ColorSequenceKeypoint.new(0, top), ColorSequenceKeypoint.new(1, bottom) }
	if middle then
		table.insert(keys, 2, ColorSequenceKeypoint.new(0.45, middle))
	end
	make("UIGradient", { Rotation = 90, Color = ColorSequence.new(keys) }, target)
end

local function text(parent: Instance, name: string, face: Font, size: number, zIndex: number): TextLabel
	return make("TextLabel", {
		Name = name,
		BackgroundTransparency = 1,
		FontFace = face,
		Text = "",
		TextSize = size,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = zIndex,
	}, parent)
end

local function badge(parent: Instance, name: string, size: number, zIndex: number): TextLabel
	local label = text(parent, name, Faces.Title, size, zIndex)
	MurimFrame.title(label, size)
	return label
end

local function tween(
	instance: Instance,
	seconds: number,
	goals: { [string]: any },
	style: Enum.EasingStyle?,
	direction: Enum.EasingDirection?
)
	TweenService:Create(
		instance,
		TweenInfo.new(seconds, style or Enum.EasingStyle.Sine, direction or Enum.EasingDirection.Out),
		goals
	):Play()
end

-- A tween that breathes back and forth until `quiet` cancels it.
local function loop(view: View, instance: Instance, seconds: number, goals: { [string]: any })
	local breathing = TweenService:Create(
		instance,
		TweenInfo.new(seconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		goals
	)
	table.insert(view.loops, breathing)
	breathing:Play()
end

function AlchemyFurnaceFX.reducedMotion(): boolean
	if player:GetAttribute(CombatVFXConfig.REDUCE_MOTION_ATTRIBUTE) == true then
		return true
	end
	local ok, enabled = pcall(function(): boolean
		return GuiService.ReducedMotionEnabled
	end)
	return ok and enabled == true
end

-- Build (once) -------------------------------------------------------------------------------------------

-- The bronze 鼎: three legs, a round belly with a 丹 medallion, a rim with two ears, and a domed lid.
local function buildFurnace(scene: Frame): (Frame, Frame, Frame, Frame, Frame, { Frame })
	local furnace = frame(scene, "Furnace", nil, 4)
	furnace.AnchorPoint = Vector2.new(0.5, 1)
	furnace.Size = UDim2.fromOffset(FURNACE.X, FURNACE.Y)

	local back = frame(furnace, "LegBack", BRONZE_DARK, 1)
	back.Position = UDim2.fromOffset(67, 114)
	back.Size = UDim2.fromOffset(16, 34)
	corner(back, 0, 4)

	local fire = frame(furnace, "Fire", nil, 2)
	fire.AnchorPoint = Vector2.new(0.5, 1)
	fire.Position = UDim2.fromOffset(FURNACE.X / 2, FURNACE.Y)
	fire.Size = UDim2.fromOffset(96, 56)
	local fireGlow = frame(fire, "Glow", EMBER, 1)
	fireGlow.AnchorPoint = Vector2.new(0.5, 1)
	fireGlow.Position = UDim2.fromScale(0.5, 1)
	fireGlow.Size = UDim2.fromOffset(84, 22)
	fireGlow.BackgroundTransparency = 0.55
	corner(fireGlow, 0.5)
	local flames: { Frame } = {}
	for index = 1, FLAMES do
		local flame = frame(fire, "Flame", FIRES.wen.core, 2)
		flame.AnchorPoint = Vector2.new(0.5, 1)
		flame.Position = UDim2.new(0, 16 + (index - 1) * 16, 1, -2)
		flame.Size = UDim2.fromOffset(12, 6)
		flame.BackgroundTransparency = 0.25
		corner(flame, 0.5)
		flames[index] = flame
	end

	for index, x in { 24, 110 } do
		local leg = frame(furnace, "Leg", BRONZE, 3)
		leg.Position = UDim2.fromOffset(x, 110)
		leg.Size = UDim2.fromOffset(16, 40)
		leg.Rotation = if index == 1 then 9 else -9
		corner(leg, 0, 5)
		shade(leg, BRONZE, BRONZE_DARK)
		edge(leg, BRONZE_EDGE, 1.5)
	end

	local belly = frame(furnace, "Belly", rgb(255, 255, 255), 4)
	belly.Position = UDim2.fromOffset(10, 40)
	belly.Size = UDim2.fromOffset(130, 82)
	corner(belly, 0.42)
	shade(belly, BRONZE_LIGHT, BRONZE_DARK, BRONZE)
	edge(belly, BRONZE_EDGE, 2)
	for _, y in { 20, 60 } do
		local band = frame(belly, "Band", MurimFrame.BRASS, 5)
		band.Position = UDim2.fromOffset(10, y)
		band.Size = UDim2.new(1, -20, 0, 2)
		band.BackgroundTransparency = 0.35
	end
	for index = 1, 4 do
		local rivet = frame(belly, "Rivet", MurimFrame.BRASS, 5)
		rivet.AnchorPoint = Vector2.new(0.5, 0.5)
		rivet.Position = UDim2.new(if index <= 2 then 0.13 else 0.87, 0, 0, if index % 2 == 1 then 30 else 50)
		rivet.Size = UDim2.fromOffset(6, 6)
		corner(rivet, 0.5)
	end
	local medallion = frame(belly, "Medallion", BRONZE_DARK, 5)
	medallion.AnchorPoint = Vector2.new(0.5, 0.5)
	medallion.Position = UDim2.fromScale(0.5, 0.5)
	medallion.Size = UDim2.fromOffset(42, 42)
	corner(medallion, 0.5)
	edge(medallion, MurimFrame.BRASS, 2)
	local mark = badge(medallion, "Mark", TextSize.HanziMin, 6)
	mark.Size = UDim2.fromScale(1, 1)
	mark.Text = "◆"

	for _, x in { 0, 136 } do
		local ear = frame(furnace, "Ear", BRONZE, 4)
		ear.Position = UDim2.fromOffset(x, 12)
		ear.Size = UDim2.fromOffset(14, 28)
		corner(ear, 0, 5)
		shade(ear, BRONZE_LIGHT, BRONZE_DARK)
		edge(ear, BRONZE_EDGE, 1.5)
		local hole = frame(ear, "Hole", BRONZE_EDGE, 5)
		hole.Position = UDim2.fromOffset(4, 6)
		hole.Size = UDim2.fromOffset(6, 10)
		corner(hole, 0, 3)
	end

	-- The glow inside the furnace, seen when the lid lifts.
	local mouth = frame(furnace, "Mouth", GOLD_LIGHT, 5)
	mouth.AnchorPoint = Vector2.new(0.5, 0.5)
	mouth.Position = UDim2.fromOffset(FURNACE.X / 2, 36)
	mouth.Size = UDim2.fromOffset(104, 12)
	mouth.BackgroundTransparency = 1
	corner(mouth, 0.5)

	local rim = frame(furnace, "Rim", rgb(255, 255, 255), 6)
	rim.Position = UDim2.fromOffset(4, 34)
	rim.Size = UDim2.fromOffset(142, 12)
	corner(rim, 0, 4)
	shade(rim, MurimFrame.BRASS, BRONZE_DARK)
	edge(rim, BRONZE_EDGE, 1.5)

	local lid = frame(furnace, "Lid", nil, 7)
	lid.AnchorPoint = Vector2.new(0.5, 1)
	lid.Position = UDim2.fromOffset(FURNACE.X / 2, 36)
	lid.Size = UDim2.fromOffset(112, 32)
	local clip = frame(lid, "DomeClip", nil, 7)
	clip.Position = UDim2.fromOffset(0, 8)
	clip.Size = UDim2.fromOffset(112, 24)
	clip.ClipsDescendants = true
	local dome = frame(clip, "Dome", rgb(255, 255, 255), 7)
	dome.Size = UDim2.fromOffset(112, 48)
	corner(dome, 0.5)
	shade(dome, BRONZE_LIGHT, BRONZE_DARK, BRONZE)
	edge(dome, BRONZE_EDGE, 2)
	local knob = frame(lid, "Knob", MurimFrame.BRASS, 8)
	knob.AnchorPoint = Vector2.new(0.5, 0)
	knob.Position = UDim2.fromScale(0.5, 0)
	knob.Size = UDim2.fromOffset(18, 11)
	corner(knob, 0, 5)
	edge(knob, BRONZE_EDGE, 1.5)

	return furnace, lid, mouth, fire, fireGlow, flames
end

local function buildSlot(scene: Frame, herb: HerbConfig.Herb): Slot
	local tile = frame(scene, "Herb_" .. herb.id, nil, 5)
	tile.Size = UDim2.fromOffset(TILE, TILE_HEIGHT)
	local bed = frame(tile, "Bed", Colors.JadeDark:Lerp(Colors.Lacquer, 0.45), 5)
	bed.Size = UDim2.fromOffset(TILE, TILE)
	corner(bed, 0, 6)
	local rim = edge(bed, Colors.GoldMuted, 1.5, 0.15)
	local glyph = badge(bed, "Glyph", TextSize.Hanzi, 6)
	glyph.Size = UDim2.fromScale(1, 1)
	glyph.Text = string.sub(herb.name, 1, 1)
	local count = text(tile, "Count", Faces.Numbers, TextSize.Min, 6)
	count.Position = UDim2.fromOffset(-6, TILE + 1)
	count.Size = UDim2.fromOffset(TILE + 12, TILE_HEIGHT - TILE - 1)
	MurimFrame.textOn(count, "dark")
	-- The herb that flies into the furnace.
	local token = badge(scene, "Token_" .. herb.id, TextSize.Hanzi, 9)
	token.AnchorPoint = Vector2.new(0.5, 0.5)
	token.Size = UDim2.fromOffset(TILE, TILE)
	token.Text = string.sub(herb.name, 1, 1)
	token.Visible = false
	return { tile = tile, rim = rim, count = count, token = token }
end

-- Builds the stage inside `parent`. Lay it out with `layout` before showing it.
function AlchemyFurnaceFX.build(parent: Instance): View
	local stage = frame(parent, "FurnaceStage", rgb(255, 255, 255), 2)
	stage.ClipsDescendants = true
	corner(stage, 0, 6)
	shade(stage, ALCOVE_TOP, ALCOVE_BOTTOM)
	edge(stage, MurimFrame.BRASS_DARK, 2)

	-- Everything that shakes.
	local scene = frame(stage, "Scene", nil, 2)
	scene.Size = UDim2.fromScale(1, 1)

	local moon = frame(scene, "MoonGate", MOON, 2)
	moon.AnchorPoint = Vector2.new(0.5, 0.5)
	moon.BackgroundTransparency = 0.55
	corner(moon, 0.5)
	edge(moon, Colors.GoldMuted, 2, 0.5)
	local dais = frame(scene, "Dais", DAIS, 3)
	dais.AnchorPoint = Vector2.new(0.5, 0)
	dais.Size = UDim2.fromOffset(196, 8)
	corner(dais, 0, 3)
	shade(dais, DAIS, BRONZE_EDGE)

	local halo = frame(scene, "Halo", GRADE_COLORS.common, 3)
	halo.AnchorPoint = Vector2.new(0.5, 0.5)
	halo.BackgroundTransparency = 1
	corner(halo, 0.5)
	-- A wider, fainter disc around it, so the glow has a soft edge.
	local haloOuter = frame(halo, "Outer", GRADE_COLORS.common, 3)
	haloOuter.AnchorPoint = Vector2.new(0.5, 0.5)
	haloOuter.Position = UDim2.fromScale(0.5, 0.5)
	haloOuter.Size = UDim2.fromScale(1.5, 1.5)
	haloOuter.BackgroundTransparency = 1
	corner(haloOuter, 0.5)
	local ring = frame(scene, "Ring", nil, 3)
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	corner(ring, 0.5)
	local ringStroke = edge(ring, GOLD_LIGHT, 2, 1)

	local furnace, lid, mouth, fire, fireGlow, flames = buildFurnace(scene)

	local wisps: { Frame } = {}
	for index = 1, WISPS do
		local wisp = frame(scene, "Wisp", FIRES.wen.smoke, 8)
		wisp.AnchorPoint = Vector2.new(0.5, 0.5)
		wisp.BackgroundTransparency = 1
		corner(wisp, 0.5)
		wisps[index] = wisp
	end
	local bolt: { Frame } = {}
	for index = 1, BOLT_SEGMENTS do
		local segment = frame(scene, "Bolt", GOLD_LIGHT, 9)
		segment.AnchorPoint = Vector2.new(0.5, 0.5)
		segment.Visible = false
		corner(segment, 0.5)
		bolt[index] = segment
	end
	local sparks: { Frame } = {}
	for index = 1, SPARKS do
		local spark = frame(scene, "Spark", GOLD_LIGHT, 9)
		spark.AnchorPoint = Vector2.new(0.5, 0.5)
		spark.BackgroundTransparency = 1
		corner(spark, 0.5)
		sparks[index] = spark
	end

	local pill: TextLabel = badge(scene, "Pill", TextSize.HanziMin, 10)
	pill.AnchorPoint = Vector2.new(0.5, 0.5)
	pill.Size = UDim2.fromOffset(PILL, PILL)
	pill.BackgroundColor3 = GRADE_COLORS.common
	pill.BackgroundTransparency = 0
	pill.Visible = false
	corner(pill, 0.5)
	edge(pill, GOLD_LIGHT, 2)

	-- 丹成: a cinnabar seal stamped over the furnace.
	local stamp = frame(scene, "Stamp", Colors.Cinnabar, 11)
	stamp.AnchorPoint = Vector2.new(0.5, 0.5)
	stamp.Size = UDim2.fromOffset(84, 46)
	stamp.Rotation = -7
	stamp.Visible = false
	corner(stamp, 0, 5)
	edge(stamp, Colors.GoldPale, 2)
	local stampScale: UIScale = make("UIScale", {}, stamp)
	local stampText = badge(stamp, "Hanzi", TextSize.Body, 12)
	stampText.Size = UDim2.fromScale(1, 1)
	stampText.Text = "READY"

	local slots: { [string]: Slot } = {}
	for _, herb in HerbConfig.List do
		slots[herb.id] = buildSlot(scene, herb)
	end

	local status = text(stage, "Status", Faces.Title, TextSize.Min, 12)
	status.TextWrapped = true
	status.TextTruncate = Enum.TextTruncate.None
	MurimFrame.textOn(status, "dark", "soft")

	local flame = frame(stage, "Flame", nil, 12)
	flame.Visible = false
	local flameHanzi = badge(flame, "Hanzi", TextSize.Hanzi, 12)
	flameHanzi.Size = UDim2.new(0.42, -4, 1, 0)
	flameHanzi.TextXAlignment = Enum.TextXAlignment.Right
	local flameName = text(flame, "Name", Faces.Title, TextSize.Small, 12)
	flameName.Position = UDim2.new(0.42, 4, 0, 0)
	flameName.Size = UDim2.new(0.58, -4, 1, 0)
	flameName.TextXAlignment = Enum.TextXAlignment.Left
	MurimFrame.textOn(flameName, "dark", "accent")

	local card: CanvasGroup = make("CanvasGroup", {
		Name = "Card",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Active = false,
		GroupTransparency = 1,
		Visible = false,
		ZIndex = 12,
	}, stage)
	local face = frame(card, "Face", nil, 1)
	face.Position = UDim2.fromOffset(2, 2)
	face.Size = UDim2.new(1, -4, 1, -4)
	MurimFrame.plaque(face)
	local cardHanzi = badge(face, "Grade", TextSize.HanziMin, 2)
	cardHanzi.Position = UDim2.fromOffset(6, 0)
	cardHanzi.Size = UDim2.new(0, 62, 1, 0)
	local cardName = text(face, "PillName", Faces.Title, TextSize.Small, 2)
	cardName.Position = UDim2.fromOffset(72, 3)
	cardName.Size = UDim2.new(1, -78, 0.5, -2)
	cardName.TextXAlignment = Enum.TextXAlignment.Left
	MurimFrame.textOn(cardName, "dark", "accent")
	local cardLine = text(face, "GradeLine", Faces.Title, TextSize.Min, 2)
	cardLine.Position = UDim2.new(0, 72, 0.5, -1)
	cardLine.Size = UDim2.new(1, -78, 0.5, -2)
	cardLine.TextXAlignment = Enum.TextXAlignment.Left
	MurimFrame.textOn(cardLine, "dark")

	local flash = frame(stage, "Flash", GOLD_LIGHT, 13)
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundTransparency = 1

	-- Tap to skip; only on the stage while a cinematic plays.
	local skip: TextButton = make("TextButton", {
		Name = "Skip",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		Visible = false,
		ZIndex = 14,
	}, stage)
	skip:SetAttribute("AudioCue", "none")

	local view: View = {
		stage = stage,
		scene = scene,
		furnace = furnace,
		lid = lid,
		mouth = mouth,
		fire = fire,
		fireGlow = fireGlow,
		flames = flames,
		wisps = wisps,
		sparks = sparks,
		bolt = bolt,
		flash = flash,
		halo = halo,
		haloOuter = haloOuter,
		ring = ring,
		ringStroke = ringStroke,
		pill = pill,
		stamp = stamp,
		stampScale = stampScale,
		status = status,
		flame = flame,
		flameHanzi = flameHanzi,
		flameName = flameName,
		card = card,
		cardHanzi = cardHanzi,
		cardName = cardName,
		cardLine = cardLine,
		skip = skip,
		slots = slots,
		size = Vector2.new(AlchemyFurnaceFX.STAGE_WIDTH, AlchemyFurnaceFX.MIN_HEIGHT),
		runId = 0,
		canSkip = false,
		loops = {},
		awake = false,
	}
	skip.Activated:Connect(function()
		if view.canSkip then
			AlchemyFurnaceFX.stop(view, SKIP_FADE)
		end
	end)
	stage:SetAttribute("Playing", false)
	AlchemyFurnaceFX.layout(view, view.size)
	return view
end

-- Geometry ---------------------------------------------------------------------------------------------

local function daisY(view: View): number
	return view.size.Y - FOOT - 8
end

-- Centre of the furnace's mouth, where herbs go in and the pill comes out.
local function mouthPoint(view: View): Vector2
	return Vector2.new(view.size.X / 2, daisY(view) - FURNACE.Y + 36)
end

-- Where the finished pill floats.
local function pillPoint(view: View): Vector2
	return Vector2.new(view.size.X / 2, math.max(daisY(view) - FURNACE.Y - 4, PILL / 2 + 6))
end

local function slotPosition(view: View, index: number): UDim2
	local right = index % 2 == 0
	local row = math.floor((index - 1) / 2)
	return UDim2.fromOffset(if right then view.size.X - TILE - 12 else 12, 12 + row * (TILE_HEIGHT + 8))
end

-- Every effect back to its hidden starting state; the furnace cold, the status line showing.
local function rest(view: View)
	local mouth, pill = mouthPoint(view), pillPoint(view)
	view.scene.Position = UDim2.fromOffset(0, 0)
	view.lid.Position = UDim2.fromOffset(FURNACE.X / 2, 36)
	view.lid.Rotation = 0
	view.mouth.BackgroundTransparency = 1
	view.fireGlow.BackgroundColor3 = EMBER
	view.fireGlow.BackgroundTransparency = 0.55
	view.fireGlow.Size = UDim2.fromOffset(84, 22)
	for _, flame in view.flames do
		flame.BackgroundColor3 = FIRES.wen.core
		flame.Size = UDim2.fromOffset(12, 6)
	end
	for _, wisp in view.wisps do
		wisp.BackgroundTransparency = 1
	end
	for _, spark in view.sparks do
		spark.BackgroundTransparency = 1
	end
	for _, segment in view.bolt do
		segment.Visible = false
	end
	for _, slot in pairs(view.slots) do
		slot.token.Visible = false
	end
	view.flash.BackgroundTransparency = 1
	view.halo.Position = UDim2.fromOffset(pill.X, pill.Y)
	view.halo.BackgroundTransparency = 1
	view.haloOuter.BackgroundTransparency = 1
	view.ring.Position = UDim2.fromOffset(pill.X, pill.Y)
	view.ringStroke.Transparency = 1
	view.pill.Position = UDim2.fromOffset(mouth.X, mouth.Y)
	view.pill.Visible = false
	view.pill.BackgroundTransparency = 0
	view.pill.TextTransparency = 0
	view.stamp.Visible = false
	view.stamp.BackgroundTransparency = 0
	view.stampScale.Scale = 1
	view.card.Visible = false
	view.card.GroupTransparency = 1
	view.flame.Visible = false
	view.status.Visible = true
	view.skip.Visible = false
end

local function quiet(view: View)
	for _, breathing in view.loops do
		breathing:Cancel()
	end
	table.clear(view.loops)
end

-- The idle furnace: embers breathing under the belly (still under ReduceMotion).
local function idle(view: View)
	quiet(view)
	rest(view)
	if view.awake and not AlchemyFurnaceFX.reducedMotion() then
		loop(view, view.fireGlow, 1.8, { BackgroundTransparency = 0.3 })
		for index, flame in view.flames do
			loop(view, flame, 0.7 + index * 0.13, { Size = UDim2.fromOffset(12, 11) })
		end
	end
end

-- Sizes the stage; its width is STAGE_WIDTH, `size.Y` is whatever the panel has left.
function AlchemyFurnaceFX.layout(view: View, size: Vector2)
	view.size = Vector2.new(size.X, math.max(size.Y, AlchemyFurnaceFX.MIN_HEIGHT))
	local w, h = view.size.X, view.size.Y
	local ground = daisY(view)
	view.stage.Size = UDim2.fromOffset(w, h)
	view.furnace.Position = UDim2.fromOffset(w / 2, ground)
	local moon = math.min(w - 76, ground - 16)
	local moonGate = view.scene:FindFirstChild("MoonGate") :: Frame
	moonGate.Size = UDim2.fromOffset(moon, moon)
	moonGate.Position = UDim2.fromOffset(w / 2, ground - moon / 2 + 4)
	local dais = view.scene:FindFirstChild("Dais") :: Frame
	dais.Position = UDim2.fromOffset(w / 2, ground - 2)
	view.stamp.Position = UDim2.fromOffset(w / 2, ground - 70)
	for index, herb in HerbConfig.List do
		view.slots[herb.id].tile.Position = slotPosition(view, index)
	end
	local foot = UDim2.fromOffset(8, h - FOOT + 2)
	local footSize = UDim2.fromOffset(w - 16, FOOT - 8)
	view.status.Position, view.status.Size = foot, footSize
	view.flame.Position, view.flame.Size = foot, footSize
	view.card.Position, view.card.Size = foot, footSize
	if not AlchemyFurnaceFX.isPlaying(view) then
		idle(view)
	end
end

-- Panel-facing state ---------------------------------------------------------------------------------------

-- One herb bed: the count under it, and its rim (gold, dim when locked, cinnabar when a recipe is short).
function AlchemyFurnaceFX.setHerb(view: View, herbId: string, label: string, state: HerbState)
	local slot = view.slots[herbId]
	if not slot then
		return
	end
	slot.count.Text = label
	slot.tile:SetAttribute("HerbState", state)
	slot.rim.Color = if state == "short" then Colors.CinnabarBright else Colors.GoldMuted
	slot.rim.Thickness = if state == "short" then 3 else 1.5
	slot.rim.Transparency = if state == "locked" then 0.6 else 0
	MurimFrame.textOn(slot.count, "dark", if state == "locked" then "soft" else "base")
	if state == "short" then
		slot.count.TextColor3 = WARN
		if not AlchemyFurnaceFX.reducedMotion() and not AlchemyFurnaceFX.isPlaying(view) then
			local home = slot.tile.Position
			slot.tile.Position = home + UDim2.fromOffset(5, 0)
			tween(slot.tile, 0.35, { Position = home }, Enum.EasingStyle.Elastic)
		end
	end
end

-- The line along the foot of the stage. `ok` nil is a neutral hint, false a refusal.
function AlchemyFurnaceFX.setStatus(view: View, message: string, ok: boolean?)
	view.status.Text = message
	MurimFrame.textOn(view.status, "dark", if ok == true then "accent" elseif ok == nil then "soft" else "base")
	if ok == false then
		view.status.TextColor3 = WARN
	end
	view.stage:SetAttribute("StatusOk", ok)
end

-- Embers breathe only while the panel is open.
function AlchemyFurnaceFX.setAwake(view: View, awake: boolean)
	view.awake = awake
	if not AlchemyFurnaceFX.isPlaying(view) then
		idle(view)
	end
end

function AlchemyFurnaceFX.isPlaying(view: View): boolean
	return view.stage:GetAttribute("Playing") == true
end

-- Beats --------------------------------------------------------------------------------------------------

type Run = { view: View, spec: Cinematic.Spec, refine: Refine, color: Color3 }
local BEATS: { [string]: (run: Run, params: { [string]: any }) -> () } = {}

function BEATS.cue(_, params)
	-- Silent when the cue has no sound yet; AudioManager owns that rule.
	AudioConfig.cue(params.name)
end

-- Each consumed herb leaves its bed and arcs into the furnace's mouth.
function BEATS.herbs(run, params)
	local view = run.view
	local mouth = mouthPoint(view)
	local order = 0
	for index, herb in HerbConfig.List do
		local slot = view.slots[herb.id]
		if (run.refine.herbs[herb.id] or 0) > 0 then
			local from = slotPosition(view, index) + UDim2.fromOffset(TILE / 2, TILE / 2)
			local token = slot.token
			token.Position = from
			token.TextTransparency = 0
			token.Rotation = 0
			token.Visible = true
			local id = view.runId
			task.delay(order * params.stagger, function()
				if view.runId ~= id then
					return
				end
				tween(
					token,
					params.seconds,
					{ Position = UDim2.fromOffset(mouth.X, mouth.Y), Rotation = 200, TextTransparency = 0.6 },
					Enum.EasingStyle.Quad,
					Enum.EasingDirection.In
				)
				task.delay(params.seconds, function()
					if view.runId == id then
						token.Visible = false
					end
				end)
			end)
			order += 1
		end
	end
end

function BEATS.fire(run, params)
	local view = run.view
	local fire = FIRES[params.fire] or FIRES.wen
	quiet(view)
	view.status.Visible = false
	view.flameHanzi.Text = "▲"
	view.flameName.Text = run.spec.fire.name
	view.flame.Visible = true
	view.fireGlow.BackgroundColor3 = fire.glow
	tween(view.fireGlow, 0.4, { BackgroundTransparency = 0.15, Size = UDim2.fromOffset(92, 26) })
	for index, flame in view.flames do
		local tall = fire.height * (if index % 2 == 1 then 1 else 0.7)
		flame.BackgroundColor3 = if index % 2 == 1 then fire.core else fire.glow
		if params.calm then
			flame.Size = UDim2.fromOffset(12, tall * 0.7)
		else
			flame.Size = UDim2.fromOffset(12, tall * 0.6)
			loop(view, flame, 0.16 + index * 0.03, { Size = UDim2.fromOffset(12, tall) })
		end
	end
end

function BEATS.smoke(run, params)
	local view = run.view
	local fire = FIRES[run.spec.fireId] or FIRES.wen
	local mouth = mouthPoint(view)
	local count = math.clamp(math.floor(params.count), 0, #view.wisps)
	for index = 1, count do
		local wisp = view.wisps[index]
		local id = view.runId
		task.delay((index - 1) * params.seconds / count, function()
			if view.runId ~= id then
				return
			end
			local size = rng:NextInteger(10, 18)
			local x = mouth.X + rng:NextNumber(-34, 34)
			wisp.BackgroundColor3 = fire.smoke
			wisp.Size = UDim2.fromOffset(size, size)
			wisp.Position = UDim2.fromOffset(x, mouth.Y - 20)
			wisp.BackgroundTransparency = 0.5
			tween(wisp, 1.1, {
				Position = UDim2.fromOffset(x + rng:NextNumber(-16, 16), mouth.Y - 20 - rng:NextNumber(50, 90)),
				Size = UDim2.fromOffset(size * 1.8, size * 1.8),
				BackgroundTransparency = 1,
			})
		end)
	end
end

function BEATS.rattle(run, params)
	local view = run.view
	local power = math.clamp(tonumber(params.power) or 0, 0, 1)
	local side = if params.index % 2 == 0 then -1 else 1
	view.lid.Rotation = side * (2 + power * 5)
	view.lid.Position = UDim2.fromOffset(FURNACE.X / 2 + side * 2, 36 - 2 - power * 5)
	view.mouth.BackgroundTransparency = 0.6 - power * 0.3
	tween(
		view.lid,
		params.seconds,
		{ Rotation = 0, Position = UDim2.fromOffset(FURNACE.X / 2, 36) },
		Enum.EasingStyle.Elastic
	)
	tween(view.mouth, params.seconds, { BackgroundTransparency = 1 })
end

-- 丹雷: one jagged golden crackle from the eaves down to the furnace's lid.
function BEATS.thunder(run, params)
	local view = run.view
	local mouth = mouthPoint(view)
	local side = if params.index % 2 == 0 then 1 else -1
	local from = Vector2.new(mouth.X + side * rng:NextNumber(50, 90), 4)
	local target = Vector2.new(mouth.X + side * 10, mouth.Y - 26)
	local start = from
	local width = 2 + (tonumber(params.power) or 0) * 2
	view.flameHanzi.Text = "!"
	view.flameName.Text = Cinematic.THUNDER.name
	for index, segment in view.bolt do
		local alpha = index / #view.bolt
		local jitter = if index == #view.bolt then 0 else rng:NextNumber(-12, 12)
		local to = Vector2.new(start.X + (target.X - start.X) * alpha + jitter, start.Y + (target.Y - start.Y) * alpha)
		local delta = to - from
		segment.Position = UDim2.fromOffset((from.X + to.X) / 2, (from.Y + to.Y) / 2)
		segment.Size = UDim2.fromOffset(delta.Magnitude + width, width)
		segment.Rotation = math.deg(math.atan2(delta.Y, delta.X))
		segment.BackgroundTransparency = 0
		segment.Visible = true
		tween(segment, 0.3, { BackgroundTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		from = to
	end
	view.stage:SetAttribute("Thunder", params.index)
end

-- Photosensitivity guard at draw time: a frame hitch can deliver two beats closer together than the
-- timeline spaced them, so a brightening that would land within 1/3 s of the last one is dropped.
local lastBright = 0
local function mayBrighten(): boolean
	local now = os.clock()
	if now - lastBright < 1 / Cinematic.MAX_FLASH_HZ then
		return false
	end
	lastBright = now
	return true
end

function BEATS.flash(run, params)
	if not mayBrighten() then
		return
	end
	run.view.flash.BackgroundTransparency = 1 - params.alpha
	tween(
		run.view.flash,
		params.seconds,
		{ BackgroundTransparency = 1 },
		Enum.EasingStyle.Quad,
		Enum.EasingDirection.In
	)
end

local function showPill(run: Run, haloScale: number)
	local view = run.view
	local size = HALO * math.clamp(tonumber(haloScale) or 1, 1, 2)
	view.pill.Text = "◆"
	view.pill.BackgroundColor3 = run.color:Lerp(Colors.Lacquer, 0.45)
	view.pill.Visible = true
	view.halo.BackgroundColor3 = run.color
	view.haloOuter.BackgroundColor3 = run.color
	view.halo.Size = UDim2.fromOffset(size, size)
	view.ring.Size = UDim2.fromOffset(PILL, PILL)
	view.ringStroke.Color = run.color
end

-- ReduceMotion: the pill is simply there, above the furnace, in its halo.
function BEATS.reveal(run, params)
	local view = run.view
	local at = pillPoint(view)
	showPill(run, params.halo)
	view.pill.Position = UDim2.fromOffset(at.X, at.Y)
	view.pill.BackgroundTransparency = 1
	view.pill.TextTransparency = 1
	tween(view.pill, params.seconds, { BackgroundTransparency = 0, TextTransparency = 0 })
	tween(view.halo, params.seconds, { BackgroundTransparency = 0.6 })
	tween(view.haloOuter, params.seconds, { BackgroundTransparency = 0.82 })
end

-- The lid jumps, the furnace glows, and the pill leaps out into its halo.
function BEATS.burst(run, params)
	local view = run.view
	local at = pillPoint(view)
	quiet(view)
	showPill(run, params.halo)
	view.lid.Rotation = -16
	tween(
		view.lid,
		params.seconds,
		{ Position = UDim2.fromOffset(FURNACE.X / 2 - 18, 36 - 28), Rotation = -20 },
		Enum.EasingStyle.Back
	)
	view.mouth.BackgroundTransparency = 0.1
	tween(view.pill, params.seconds, { Position = UDim2.fromOffset(at.X, at.Y) }, Enum.EasingStyle.Back)
	tween(view.halo, params.seconds, { BackgroundTransparency = 0.55 })
	tween(view.haloOuter, params.seconds, { BackgroundTransparency = 0.8 })
	view.scene.Position = UDim2.fromOffset(3, -2)
	tween(view.scene, 0.3, { Position = UDim2.fromOffset(0, 0) }, Enum.EasingStyle.Elastic)
	if mayBrighten() then
		local reach = view.halo.Size.X.Offset * 1.9
		view.ringStroke.Transparency = 0.1
		tween(view.ring, params.seconds + 0.2, { Size = UDim2.fromOffset(reach, reach) })
		tween(view.ringStroke, params.seconds + 0.2, { Transparency = 1 })
	end
end

function BEATS.sparks(run, params)
	local view = run.view
	local at = pillPoint(view)
	local count = math.clamp(math.floor(params.count), 0, #view.sparks)
	for index = 1, count do
		local spark = view.sparks[index]
		local angle = index / count * math.pi * 2 + rng:NextNumber(-0.2, 0.2)
		local reach = rng:NextNumber(36, 78)
		local size = rng:NextInteger(3, 6)
		spark.BackgroundColor3 = if params.golden or index % 2 == 0 then GOLD_LIGHT else run.color
		spark.Size = UDim2.fromOffset(size, size)
		spark.Position = UDim2.fromOffset(at.X, at.Y)
		spark.BackgroundTransparency = 0.1
		tween(spark, params.seconds * rng:NextNumber(0.7, 1), {
			Position = UDim2.fromOffset(at.X + math.cos(angle) * reach, at.Y + math.sin(angle) * reach * 0.8 + 14),
			BackgroundTransparency = 1,
		})
	end
end

function BEATS.stamp(run, params)
	local view = run.view
	view.stamp.Visible = true
	if params.slam then
		view.stampScale.Scale = 2.2
		tween(view.stampScale, params.seconds, { Scale = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	else
		view.stamp.BackgroundTransparency = 1
		tween(view.stamp, params.seconds, { BackgroundTransparency = 0 })
	end
	view.stage:SetAttribute("Stamped", true)
end

function BEATS.card(run, params)
	local view = run.view
	view.flame.Visible = false
	view.cardHanzi.Text = "◆"
	view.cardName.Text = run.refine.pill.name
	view.cardLine.Text = `{run.spec.grade.name}  ·  held {run.refine.held}`
	view.card.Visible = true
	tween(view.card, params.seconds, { GroupTransparency = 0 })
end

function BEATS.fade(run, params)
	AlchemyFurnaceFX.stop(run.view, params.seconds)
end

-- Public -----------------------------------------------------------------------------------------------

-- Ends a cinematic: the pill, seal and card fade over `seconds`, then the furnace is cold again.
function AlchemyFurnaceFX.stop(view: View, seconds: number?)
	if not AlchemyFurnaceFX.isPlaying(view) then
		return
	end
	view.runId += 1
	local id = view.runId
	view.canSkip = false
	view.stage:SetAttribute("Playing", false)
	local fade = seconds or 0
	if fade > 0 then
		tween(view.pill, fade, { BackgroundTransparency = 1, TextTransparency = 1 })
		tween(view.halo, fade, { BackgroundTransparency = 1 })
		tween(view.haloOuter, fade, { BackgroundTransparency = 1 })
		tween(view.card, fade, { GroupTransparency = 1 })
		tween(view.lid, fade, { Position = UDim2.fromOffset(FURNACE.X / 2, 36), Rotation = 0 })
	end
	task.delay(fade, function()
		if view.runId == id then
			idle(view)
		end
	end)
end

--[[
	Plays the refining cinematic for a pill the server reports it made. Returns false when it could not
	run; the pill is already in the gourd either way, so the caller only falls back to its status line.
]]
function AlchemyFurnaceFX.play(view: View, refine: Refine, phone: boolean): boolean
	local ok = pcall(function()
		local spec = Cinematic.build({
			rarity = refine.rarity,
			fire = refine.fire,
			reduceMotion = AlchemyFurnaceFX.reducedMotion(),
			phone = phone,
		})
		local run: Run = {
			view = view,
			spec = spec,
			refine = refine,
			color = GRADE_COLORS[spec.rarity] or GRADE_COLORS.common,
		}
		view.runId += 1
		local id = view.runId
		view.canSkip = false
		quiet(view)
		rest(view)
		view.skip.Visible = true
		view.stage:SetAttribute("Playing", true)
		view.stage:SetAttribute("Pill", refine.pill.id)
		view.stage:SetAttribute("Grade", spec.rarity)
		view.stage:SetAttribute("Fire", spec.fireId)
		view.stage:SetAttribute("Stamped", false)
		view.stage:SetAttribute("Thunder", 0)
		for _, beat in spec.beats do
			task.delay(beat.t, function()
				local draw = BEATS[beat.kind]
				if view.runId == id and draw then
					draw(run, beat.params)
				end
			end)
		end
		task.delay(spec.skipAfter, function()
			if view.runId == id then
				view.canSkip = true
			end
		end)
		-- Failsafe: gone shortly after the timeline's end even if a beat errored.
		task.delay(spec.duration + 0.5, function()
			if view.runId == id then
				AlchemyFurnaceFX.stop(view, 0)
			end
		end)
		return true
	end)
	if not ok then
		AlchemyFurnaceFX.stop(view, 0)
	end
	return ok
end

return AlchemyFurnaceFX
