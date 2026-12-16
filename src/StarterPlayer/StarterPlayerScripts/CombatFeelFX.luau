--!strict

--[[
	Combat feel for the Murim Arena, drawn from the rules in Shared/CombatFeel: the weight of a blow
	(hit-stop, knockback, flash, shake), pooled floating damage numerals, the skill banner with its
	ink-brush streak, the per-kind flourish of a signature technique, the ink wash of a fallen unit and
	the wave-clear stamp, and the telegraph of a boss gathering force (warning plaque, crimson meter pulse
	and edge vignette).

	MurimArenaUI calls in from its BattleAction / BattleEnd handlers; nothing here talks to the server.
	Everything is built once in `mount` and reused, so a running fight creates no Instances. To remove the
	feel pass, delete this module, Shared/CombatFeel and the CombatFeelFX calls in MurimArenaUI.

	Nothing plays until Shared/IntroGate opens, and ReduceMotion (see CombatVFX.isReducedMotion) turns the
	freeze, knockback, shake, white flash, punch and sweeps off.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local UITheme = require(ReplicatedStorage.Shared.UITheme)
local CombatFeel = require(ReplicatedStorage.Shared.CombatFeel)
local IntroGate = require(ReplicatedStorage.Shared.IntroGate)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local AudioConfig = require(ReplicatedStorage.AudioConfig)
local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
script.Parent:WaitForChild("CombatVFX") -- sibling modules may be cloned after this module is required
local CombatVFX = require(script.Parent.CombatVFX)

export type Target = {
	-- The unit's frame on the field (rests at `home`) and the painted figure inside it.
	figure: CanvasGroup,
	home: UDim2,
}

type NumberSlot = { holder: Frame, scale: UIScale, text: TextLabel, line: UIStroke, key: string? }
type SparkSlot = { holder: Frame, core: Frame, cuts: { Frame } }
type Banner = {
	plate: CanvasGroup,
	scale: UIScale,
	fill: UIGradient,
	trim: UIStroke,
	inner: UIStroke,
	sealGlyph: TextLabel,
	bossSlashes: Frame,
	hanzi: TextLabel,
	english: TextLabel,
	streak: Frame,
	strokes: { { frame: Frame, wipe: UIGradient } },
}
type Mark = { holder: Frame, scale: UIScale, ring: Frame, line: UIStroke, petals: Frame, glyph: TextLabel }
type Arc = { frame: Frame, line: UIStroke, wipe: UIGradient }
type Telegraph = {
	plate: CanvasGroup,
	scale: UIScale,
	hanzi: TextLabel,
	english: TextLabel,
	vignette: Frame,
	edges: { Frame },
}
type Stamp = { plate: CanvasGroup, scale: UIScale, hanzi: TextLabel, text: TextLabel }

local Colors = UITheme.Colors
local W = UITheme.Webtoon
local P = CombatVFXConfig.Palette
local rgb = Color3.fromRGB
local WHITE = Color3.new(1, 1, 1)

local NUMBER_COLORS: { [string]: Color3 } = {
	cream = Colors.HanziCream,
	gold = rgb(255, 212, 77),
	jade = rgb(143, 224, 164),
	ember = rgb(255, 160, 84),
}
local FLASH_TINTS: { [string]: Color3 } = {
	tint = rgb(214, 233, 255),
	crimson = P.Signal,
	white = P.Paper,
}
local BANNER_STYLES = {
	hero = {
		top = W.Colors.PanelDarkElevated,
		bottom = P.Ink,
		trim = P.Cyan,
		ink = P.Ink,
		english = P.Paper,
	},
	boss = {
		top = rgb(64, 26, 51),
		bottom = P.Ink,
		trim = P.Signal,
		ink = P.Ink,
		english = P.Paper,
	},
}
-- Per-kind flourish of a signature technique. A strike has none: the banner and the blow carry it.
local FLOURISH_STYLES: { [string]: { color: Color3, ring: boolean, petals: boolean, glyph: string } } = {
	heal = { color = rgb(143, 224, 164), ring = false, petals = true, glyph = "" },
	shield = { color = Colors.Gold, ring = true, petals = false, glyph = "" },
	stun = { color = rgb(168, 132, 214), ring = true, petals = false, glyph = "雷" },
	-- Shattered seal of a broken boss cast: the gold ring with its shards flying apart.
	interrupt = { color = Colors.Gold, ring = true, petals = true, glyph = "" },
}
local TELEGRAPH_CRIMSON = rgb(196, 44, 40)
local BANNER_REST = UDim2.new(0.5, 0, 0.05, 0)
local STAMP_REST = UDim2.new(0.5, 0, 0.3, 0)
local SPARK_ANGLES = { -16, 68, -41, 25 }

local CombatFeelFX = {}

local player = Players.LocalPlayer
local layer: Frame? = nil
local arenaScale: UIScale? = nil
local figureHeight = 150
local speed = 1

local numbers: { NumberSlot } = {}
local numberPool = CombatFeel.newPool(CombatFeel.MAX_NUMBERS)
local stackLive: { [string]: number } = {}
local stackNext: { [string]: number } = {}
local sparks: { SparkSlot } = {}
local sparkPool = CombatFeel.newPool(CombatFeel.MAX_SPARKS)
local washes: { Frame } = {}
local washPool = CombatFeel.newPool(CombatFeel.MAX_WASHES)
local banner: Banner? = nil
local bannerToken = 0
local marks: { Mark } = {}
local markPool = CombatFeel.newPool(CombatFeel.MAX_FLOURISHES)
local arc: Arc? = nil
local arcToken = 0
local lastFlourish = 0 / 0
local telegraph: Telegraph? = nil
local telegraphMeter: Frame? = nil
local telegraphTweens: { Tween } = {}
local stamp: Stamp? = nil
local stampToken = 0
-- Rest position of a figure that is being knocked back, so overlapping blows never drift it.
local knockRest: { [CanvasGroup]: UDim2 } = setmetatable({}, { __mode = "k" }) :: any

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className :: any)
	for key, value in props do
		(instance :: any)[key] = value
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function tween(
	instance: Instance,
	duration: number,
	goals: { [string]: any },
	style: Enum.EasingStyle?,
	direction: Enum.EasingDirection?
)
	TweenService:Create(
		instance,
		TweenInfo.new(duration, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out),
		goals
	):Play()
end

local function seconds(base: number): number
	return CombatVFXConfig.duration(base, speed)
end

local function gateOpen(): boolean
	return player ~= nil and IntroGate.isOpen(player)
end

-- A failing motion check counts as "reduce motion": the still presentation is the safe one.
local function reducedMotion(): boolean
	local ok, still = pcall(CombatVFX.isReducedMotion)
	return not ok or still == true
end

local function context(): CombatFeel.Context
	return { reduceMotion = reducedMotion(), gateOpen = gateOpen(), speed = speed }
end

local function textScale(): number
	local scale = arenaScale
	return CombatFeel.textScale(if scale then scale.Scale else 1, Viewport.isPhone())
end

local function body(at: UDim2): UDim2
	return at + UDim2.fromOffset(0, -math.floor(figureHeight * 0.45))
end

local function round(parent: Instance, radius: UDim?)
	make("UICorner", { CornerRadius = radius or UDim.new(0.5, 0) }, parent)
end

-- Lacquer fill of a banner. It is its own frame because a UIGradient placed on a CanvasGroup tints
-- everything the group draws, text included.
local function lacquer(plate: CanvasGroup, z: number): UIGradient
	local fill: Frame = make("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = WHITE,
		BorderSizePixel = 0,
		ZIndex = z,
	}, plate)
	round(fill, UDim.new(0, 8))
	return make("UIGradient", { Rotation = 90 }, fill)
end

-- Builders (run once, in mount) -------------------------------------------------------------------------

local function buildNumber(parent: Frame): NumberSlot
	local holder: Frame = make("Frame", {
		Name = "DamageNumber",
		Size = UDim2.fromOffset(160, 44),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 8,
	}, parent)
	local scale: UIScale = make("UIScale", {}, holder)
	local text: TextLabel = make("TextLabel", {
		Name = "Value",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		TextSize = CombatFeel.NUMBER_SIZE.normal,
		TextColor3 = NUMBER_COLORS.cream,
		FontFace = UITheme.Faces.Numbers,
		ZIndex = 8,
	}, holder)
	local line: UIStroke = make("UIStroke", { Color = Colors.InkStroke, Thickness = 2 }, text)
	return { holder = holder, scale = scale, text = text, line = line }
end

local function buildSpark(parent: Frame): SparkSlot
	local holder: Frame = make("Frame", {
		Name = "HitSpark",
		Size = UDim2.fromOffset(10, 10),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 6,
	}, parent)
	local function piece(name: string, color: Color3): Frame
		local part: Frame = make("Frame", {
			Name = name,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			BackgroundColor3 = color,
			BorderSizePixel = 0,
			ZIndex = 6,
		}, holder)
		return part
	end
	local core = piece("ImpactDiamond", P.Ink)
	core.Rotation = 45
	make("UIStroke", { Color = P.Signal, Thickness = 2 }, core)
	local cuts = {}
	for index in SPARK_ANGLES do
		cuts[index] = piece(`SpeedLine{index}`, if index % 2 == 0 then P.Paper else P.Signal)
	end
	return { holder = holder, core = core, cuts = cuts }
end

local function buildWash(parent: Frame): Frame
	local wash: Frame = make("Frame", {
		Name = "InkWash",
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Colors.HanziInk,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 5,
	}, parent)
	round(wash)
	-- Soft at both ends, like a loaded brush dragged across wet paper.
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.3, 0.1),
			NumberSequenceKeypoint.new(0.7, 0.25),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, wash)
	return wash
end

-- { y offset, thickness, share of the field's width, sweep delay as a share of the sweep }.
local STREAK_STROKES = { { 0, 14, 1, 0 }, { -22, 5, 0.8, 0.12 }, { 20, 3, 0.9, 0.2 } }

local function buildBanner(parent: Frame): Banner
	local streak: Frame = make("Frame", {
		Name = "InkStreak",
		Size = UDim2.new(1.1, 0, 0, 80),
		Position = UDim2.fromScale(0.5, 0.42),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Rotation = -7,
		Visible = false,
		ZIndex = 4,
	}, parent)
	local strokes = {}
	for index, spec in STREAK_STROKES do
		local frame: Frame = make("Frame", {
			Name = `Stroke{index}`,
			Size = UDim2.new(spec[3], 0, 0, spec[2]),
			Position = UDim2.new(0.5, 0, 0.5, spec[1]),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = Colors.HanziInk,
			BorderSizePixel = 0,
			ZIndex = 4,
		}, streak)
		local wipe: UIGradient = make("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.25, 0.75),
				NumberSequenceKeypoint.new(0.55, 0.2),
				NumberSequenceKeypoint.new(0.7, 0.12),
				NumberSequenceKeypoint.new(0.78, 1),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Offset = Vector2.new(-1, 0),
		}, frame)
		strokes[index] = { frame = frame, wipe = wipe }
	end

	local plate: CanvasGroup = make("CanvasGroup", {
		Name = "SkillBanner",
		Size = UDim2.fromOffset(470, 96),
		Position = BANNER_REST,
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		GroupTransparency = 1,
		Visible = false,
		ZIndex = 12,
	}, parent)
	local scale: UIScale = make("UIScale", {}, plate)
	local trim: UIStroke = make("UIStroke", { Color = Colors.Gold, Thickness = 2.5 }, plate)
	local fill = lacquer(plate, 11)
	local groove: Frame = make("Frame", {
		Name = "Groove",
		Size = UDim2.new(1, -12, 1, -12),
		Position = UDim2.fromOffset(6, 6),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 12,
	}, plate)
	local inner: UIStroke = make("UIStroke", { Color = Colors.Gold, Thickness = 1, Transparency = 0.45 }, groove)

	local bossSlashes: Frame = make("Frame", {
		Name = "BossSlashes",
		Size = UDim2.fromOffset(64, 64),
		Position = UDim2.fromOffset(16, 16),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 12,
	}, plate)
	for index = 1, 3 do
		make("Frame", {
			Size = UDim2.fromOffset(5, 66),
			Position = UDim2.new(0.5, (index - 2) * 22, 0.5, 0),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = P.Signal,
			BackgroundTransparency = 0.35,
			BorderSizePixel = 0,
			Rotation = 32,
			ZIndex = 12,
		}, bossSlashes)
	end
	local seal: Frame = make("Frame", {
		Name = "Seal",
		Size = UDim2.fromOffset(56, 56),
		Position = UDim2.fromOffset(20, 20),
		BackgroundColor3 = P.Ink,
		BorderSizePixel = 0,
		ZIndex = 13,
	}, plate)
	local sealGlyph: TextLabel = make("TextLabel", {
		Name = "Glyph",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		ZIndex = 14,
	}, seal)
	sealGlyph.TextSize = 20
	sealGlyph.Font = Enum.Font.GothamBold
	sealGlyph.TextColor3 = P.Paper

	local hanzi: TextLabel = make("TextLabel", {
		Name = "Hanzi",
		Size = UDim2.new(1, -100, 0, 32),
		Position = UDim2.fromOffset(88, 56),
		BackgroundTransparency = 1,
		Text = "",
		ZIndex = 13,
	}, plate)
	UITheme.applyHanzi(hanzi, CombatFeel.BANNER_HANZI_SIZE)
	local english: TextLabel = make("TextLabel", {
		Name = "English",
		Size = UDim2.new(1, -100, 0, 40),
		Position = UDim2.fromOffset(88, 12),
		BackgroundTransparency = 1,
		Text = "",
		TextSize = W.TextSize.ChapterTitle,
		TextColor3 = Colors.TextGold,
		TextTruncate = Enum.TextTruncate.AtEnd,
		FontFace = W.Faces.Heading,
		ZIndex = 13,
	}, plate)
	make("UIStroke", { Color = Colors.InkStroke, Thickness = 1.5 }, english)

	return {
		plate = plate,
		scale = scale,
		fill = fill,
		trim = trim,
		inner = inner,
		sealGlyph = sealGlyph,
		bossSlashes = bossSlashes,
		hanzi = hanzi,
		english = english,
		streak = streak,
		strokes = strokes,
	}
end

-- One mark serves every kind: a ring (gold seal, violet sigil) and lotus petals (jade heal), shown as needed.
local function buildMark(parent: Frame): Mark
	local holder: Frame = make("Frame", {
		Name = "TechniqueMark",
		Size = UDim2.fromOffset(92, 92),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 7,
	}, parent)
	local scale: UIScale = make("UIScale", {}, holder)
	local ring: Frame = make("Frame", {
		Name = "Ring",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 7,
	}, holder)
	round(ring)
	local line: UIStroke = make("UIStroke", { Color = Colors.Gold, Thickness = 3 }, ring)
	local petals: Frame = make("Frame", {
		Name = "Petals",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 7,
	}, holder)
	for index = 1, 4 do
		local petal: Frame = make("Frame", {
			Size = UDim2.fromScale(0.3, 0.96),
			Position = UDim2.fromScale(0.5, 0.5),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = FLOURISH_STYLES.heal.color,
			BorderSizePixel = 0,
			Rotation = index * 45,
			ZIndex = 7,
		}, petals)
		round(petal)
	end
	local glyph: TextLabel = make("TextLabel", {
		Name = "Glyph",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		ZIndex = 8,
	}, holder)
	UITheme.applyHanzi(glyph, UITheme.TextSize.Hanzi)
	make("UIStroke", { Color = Colors.InkStroke, Thickness = 2 }, glyph)
	return { holder = holder, scale = scale, ring = ring, line = line, petals = petals, glyph = glyph }
end

-- Ink arc of a sweep: one brushed crescent standing in front of the struck row.
local function buildArc(parent: Frame): Arc
	local frame: Frame = make("Frame", {
		Name = "InkArc",
		Size = UDim2.fromScale(0.3, 0.9),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 4,
	}, parent)
	round(frame)
	local line: UIStroke = make("UIStroke", { Color = Colors.HanziInk, Thickness = 12 }, frame)
	local wipe: UIGradient = make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.55, 1),
			NumberSequenceKeypoint.new(0.8, 0.25),
			NumberSequenceKeypoint.new(1, 0.1),
		}),
	}, line)
	return { frame = frame, line = line, wipe = wipe }
end

-- Warning plaque shown while a boss gathers force, and the crimson vignette along the screen edges.
-- `screen` is the full-screen arena root; the vignette sits under the HUD.
local function buildTelegraph(parent: Frame, screen: Instance): Telegraph
	local plate: CanvasGroup = make("CanvasGroup", {
		Name = "ChargePlaque",
		-- Three centred rows, so the longest boss technique name reads in full. Kept to 84px tall: on a
		-- phone anything taller reaches under the bottom nav (both checked by the smoke).
		Size = UDim2.fromOffset(440, 84),
		Position = BANNER_REST + UDim2.fromOffset(0, 104),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 12,
	}, parent)
	local scale: UIScale = make("UIScale", {}, plate)
	round(plate, UDim.new(0, 8))
	make("UIStroke", { Color = Colors.Gold, Thickness = 2.5 }, plate)
	lacquer(plate, 11).Color = ColorSequence.new(Colors.CinnabarBright, rgb(112, 30, 26))
	local title: TextLabel = make("TextLabel", {
		Name = "Title",
		Size = UDim2.new(1, -24, 0, 28),
		Position = UDim2.fromOffset(12, 3),
		BackgroundTransparency = 1,
		Text = `{CombatFeel.TELEGRAPH.hanzi} · {CombatFeel.TELEGRAPH.text}`,
		ZIndex = 13,
	}, plate)
	UITheme.applyHanzi(title, UITheme.TextSize.HanziMin)
	make("UIStroke", { Color = Colors.InkStroke, Thickness = 2 }, title)
	local hanzi: TextLabel = make("TextLabel", {
		Name = "Hanzi",
		Size = UDim2.new(1, -24, 0, 30),
		Position = UDim2.fromOffset(12, 30),
		BackgroundTransparency = 1,
		Text = "",
		ZIndex = 13,
	}, plate)
	UITheme.applyHanzi(hanzi, UITheme.TextSize.Hanzi)
	hanzi.TextColor3 = Colors.TextGold
	make("UIStroke", { Color = Colors.InkStroke, Thickness = 2 }, hanzi)
	local english: TextLabel = make("TextLabel", {
		Name = "English",
		Size = UDim2.new(1, -24, 0, 20),
		Position = UDim2.fromOffset(12, 60),
		BackgroundTransparency = 1,
		Text = "",
		TextSize = UITheme.TextSize.Button,
		TextColor3 = Colors.TextGold,
		FontFace = UITheme.Faces.Title,
		ZIndex = 13,
	}, plate)
	make("UIStroke", { Color = Colors.InkStroke, Thickness = 1.5 }, english)

	local vignette: Frame = make("Frame", {
		Name = "ChargeVignette",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 6,
	}, screen)
	local edges: { Frame } = {}
	-- Left, right, top, bottom: the gradient fades each band toward the middle of the screen.
	local sizes =
		{ UDim2.fromScale(0.1, 1), UDim2.fromScale(0.1, 1), UDim2.fromScale(1, 0.12), UDim2.fromScale(1, 0.12) }
	local spots = { UDim2.fromScale(0, 0), UDim2.fromScale(0.9, 0), UDim2.fromScale(0, 0), UDim2.fromScale(0, 0.88) }
	for index, rotation in { 0, 180, 90, 270 } do
		local edge: Frame = make("Frame", {
			Name = `Edge{index}`,
			Size = sizes[index],
			Position = spots[index],
			BackgroundColor3 = TELEGRAPH_CRIMSON,
			BorderSizePixel = 0,
			ZIndex = 6,
		}, vignette)
		make("UIGradient", {
			Rotation = rotation,
			Transparency = NumberSequence.new(0.55, 1),
		}, edge)
		edges[index] = edge
	end
	return { plate = plate, scale = scale, hanzi = hanzi, english = english, vignette = vignette, edges = edges }
end

local function buildStamp(parent: Frame): Stamp
	local plate: CanvasGroup = make("CanvasGroup", {
		Name = "ClearStamp",
		Size = UDim2.fromOffset(330, 76),
		Position = STAMP_REST,
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		GroupTransparency = 1,
		Rotation = -3,
		Visible = false,
		ZIndex = 14,
	}, parent)
	local scale: UIScale = make("UIScale", {}, plate)
	round(plate, UDim.new(0, 8))
	make("UIStroke", { Color = Colors.Gold, Thickness = 3 }, plate)
	lacquer(plate, 13).Color = ColorSequence.new(Colors.LacquerLight, Colors.Lacquer)
	local groove: Frame = make("Frame", {
		Size = UDim2.new(1, -12, 1, -12),
		Position = UDim2.fromOffset(6, 6),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 14,
	}, plate)
	round(groove, UDim.new(0, 5))
	make("UIStroke", { Color = Colors.Gold, Thickness = 1, Transparency = 0.4 }, groove)
	local hanzi: TextLabel = make("TextLabel", {
		Name = "Hanzi",
		Size = UDim2.fromOffset(76, 76),
		Position = UDim2.fromOffset(10, 0),
		BackgroundTransparency = 1,
		Text = "",
		ZIndex = 15,
	}, plate)
	UITheme.applyHanzi(hanzi, UITheme.TextSize.HanziSeal)
	hanzi.TextColor3 = Colors.TextGold
	local text: TextLabel = make("TextLabel", {
		Name = "Text",
		Size = UDim2.new(1, -104, 1, 0),
		Position = UDim2.fromOffset(88, 0),
		BackgroundTransparency = 1,
		Text = "",
		TextSize = UITheme.TextSize.Title,
		TextColor3 = Colors.TextGold,
		TextXAlignment = Enum.TextXAlignment.Left,
		FontFace = UITheme.Faces.Numbers,
		ZIndex = 15,
	}, plate)
	make("UIStroke", { Color = Colors.InkStroke, Thickness = 2 }, text)
	return { plate = plate, scale = scale, hanzi = hanzi, text = text }
end

-- Public API --------------------------------------------------------------------------------------------

-- `scale` is the arena root's UIScale; text is sized against it so it stays readable on phones.
function CombatFeelFX.mount(field: Frame, figHeight: number, scale: UIScale?)
	if layer then
		layer:Destroy()
	end
	if telegraph then
		telegraph.vignette:Destroy()
	end
	figureHeight = figHeight
	arenaScale = scale
	local created: Frame = make("Frame", {
		Name = "CombatFeel",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 119,
	}, field)
	layer = created
	numberPool.reset()
	sparkPool.reset()
	washPool.reset()
	table.clear(stackLive)
	table.clear(stackNext)
	for slot = 1, CombatFeel.MAX_NUMBERS do
		numbers[slot] = buildNumber(created)
	end
	for slot = 1, CombatFeel.MAX_SPARKS do
		sparks[slot] = buildSpark(created)
	end
	for slot = 1, CombatFeel.MAX_WASHES do
		washes[slot] = buildWash(created)
	end
	markPool.reset()
	for slot = 1, CombatFeel.MAX_FLOURISHES do
		marks[slot] = buildMark(created)
	end
	arc = buildArc(created)
	telegraph = buildTelegraph(created, field.Parent or field)
	banner = buildBanner(created)
	stamp = buildStamp(created)
end

function CombatFeelFX.setSpeed(value: number)
	speed = math.max(1, value)
end

local function leaveStack(entry: NumberSlot)
	local key = entry.key
	if not key then
		return
	end
	entry.key = nil
	local live = (stackLive[key] or 1) - 1
	if live <= 0 then
		stackLive[key] = nil
		stackNext[key] = nil
	else
		stackLive[key] = live
	end
end

local function releaseNumber(slot: number, token: number)
	if numberPool.release(slot, token) then
		local entry = numbers[slot]
		entry.holder.Visible = false
		leaveStack(entry)
	end
end

-- A new battle: numbers and the banner of the last one go; a wave-clear stamp is left to finish.
function CombatFeelFX.clear()
	numberPool.reset()
	for _, entry in numbers do
		entry.holder.Visible = false
		entry.key = nil
	end
	table.clear(stackLive)
	table.clear(stackNext)
	bannerToken += 1
	local parts = banner
	if parts then
		parts.plate.Visible = false
		parts.streak.Visible = false
	end
	markPool.reset()
	for _, mark in marks do
		mark.holder.Visible = false
	end
	arcToken += 1
	if arc then
		arc.frame.Visible = false
	end
	CombatFeelFX.telegraph(nil)
end

-- Floating numeral over the unit standing at `at`. `key` (the unit's uid) groups a burst on one target so
-- its numbers fan out instead of piling up. When every label is busy the oldest one is reused.
-- `counter` marks a hit on the sect the attacker counters (相剋).
function CombatFeelFX.number(
	key: string,
	at: UDim2,
	kind: "hit" | "heal" | "skill",
	amount: number,
	crit: boolean,
	counter: boolean?
)
	if not layer or not gateOpen() then
		return
	end
	local slot, token, stolen = numberPool.acquire(true)
	if not slot then
		return
	end
	local entry = numbers[slot]
	if stolen then
		leaveStack(entry)
	end
	local still = reducedMotion()
	local style = CombatFeel.numberStyle(kind, crit, still, counter)
	local index = stackNext[key] or 0
	stackNext[key] = index + 1
	stackLive[key] = (stackLive[key] or 0) + 1
	entry.key = key

	local scale = textScale()
	local dx, dy = CombatFeel.stackOffset(index)
	local start = body(at) + UDim2.fromOffset(dx * scale, -figureHeight * 0.55 + dy * scale)
	local duration = seconds(CombatFeel.NUMBER_SECONDS)
	local text = entry.text
	text.Text = style.prefix .. CombatFeel.formatAmount(amount) .. style.suffix
	text.TextSize = style.size
	text.TextColor3 = NUMBER_COLORS[style.color]
	text.TextTransparency = 0
	entry.line.Transparency = 0
	entry.holder.ZIndex = if style.kind == "crit" then 9 else 8
	entry.holder.Position = start
	entry.scale.Scale = scale * style.punch
	entry.holder.Visible = true

	if style.punch ~= 1 then
		tween(entry.scale, duration * 0.3, { Scale = scale }, Enum.EasingStyle.Back)
	end
	local rise = if still then 0 else CombatFeel.NUMBER_RISE_PIXELS * scale
	tween(entry.holder, duration, { Position = start + UDim2.fromOffset(0, -rise) })
	task.delay(duration * 0.6, function()
		if numberPool.holds(slot, token) then
			tween(text, duration * 0.4, { TextTransparency = 1 })
			tween(entry.line, duration * 0.4, { Transparency = 1 })
		end
	end)
	task.delay(duration, releaseNumber, slot, token)
end

local function spark(at: UDim2, tier: number, facing: number)
	local slot, token = sparkPool.acquire(false)
	if not slot then
		return
	end
	local parts = sparks[slot]
	local duration = seconds(CombatFeel.FLASH_SECONDS)
	local reach = 46 + tier * 14
	parts.holder.Position = body(at)
	parts.holder.Visible = true
	parts.core.Size = UDim2.fromOffset(18, 18)
	parts.core.BackgroundTransparency = 0.2
	local outline = parts.core:FindFirstChildOfClass("UIStroke")
	if outline then
		outline.Transparency = 0
		tween(outline, duration, { Transparency = 1 })
	end
	tween(parts.core, duration, { BackgroundTransparency = 1 })
	for index, line in parts.cuts do
		local angle = SPARK_ANGLES[index] * facing
		local dx, dy = math.cos(math.rad(angle)), math.sin(math.rad(angle))
		local direction = if index <= 2 then facing else -facing
		line.Rotation = angle
		line.Position = UDim2.new(0.5, dx * direction * 23, 0.5, dy * direction * 23)
		line.Size = UDim2.fromOffset(reach * (if index <= 2 then 0.58 else 0.36), 3)
		line.BackgroundTransparency = 0.1
		tween(line, duration, {
			Position = UDim2.new(0.5, dx * direction * reach, 0.5, dy * direction * reach),
			BackgroundTransparency = 1,
		})
	end
	task.delay(duration + 0.02, function()
		if sparkPool.release(slot, token) then
			parts.holder.Visible = false
		end
	end)
end

-- The weight of one landed blow on `target`: tint or flash, a knockback nudge away from the attacker
-- (`facing` 1 = struck from the left), hit-stop and a shake by damage tier. Returns the seconds of
-- hit-stop so the attacker can hold its pose that long.
function CombatFeelFX.impact(target: Target, blow: CombatFeel.Blow, facing: number): number
	local result = CombatFeel.impact(blow, context())
	if result.flash == "none" then
		return 0
	end
	local figure = target.figure
	figure.GroupColor3 = FLASH_TINTS[result.flash]
	tween(figure, seconds(CombatFeel.FLASH_SECONDS), { GroupColor3 = WHITE })
	if result.flash == "white" then
		spark(target.home, result.tier, facing)
	end
	local hold = if result.hitStop > 0 then CombatVFX.hitStop(result.hitStop, true) else 0
	if result.knockback > 0 then
		local rest = knockRest[figure] or figure.Position
		knockRest[figure] = rest
		-- Snapped out at once (it reads through the freeze), then eased back.
		figure.Position = rest + UDim2.fromOffset(result.knockback * facing, -result.knockback * 0.25)
		task.delay(hold, function()
			if figure.Parent then
				tween(figure, seconds(CombatFeel.KNOCKBACK_RETURN_SECONDS), { Position = rest }, Enum.EasingStyle.Back)
			end
		end)
	end
	if result.shake > 0 then
		CombatVFX.shake(result.shake)
	end
	return hold
end

-- A new cast replaces the current skill panel and its speed lines.
function CombatFeelFX.skill(kind: CombatFeel.BannerKind, hanzi: string, english: string, _glyph: string, facing: number)
	local parts = banner
	if not parts or not parts.plate.Parent or not gateOpen() then
		return
	end
	bannerToken += 1
	local token = bannerToken
	local still = reducedMotion()
	local duration = CombatFeel.bannerSeconds(speed)
	local look = BANNER_STYLES[kind]
	local plate = parts.plate

	parts.fill.Color = ColorSequence.new(look.top, look.bottom)
	parts.trim.Color = look.trim
	parts.inner.Color = look.trim
	parts.bossSlashes.Visible = kind == "boss"
	parts.sealGlyph.Text = if kind == "boss" then "보스" else "스킬"
	parts.hanzi.Text = hanzi
	parts.english.Text = english
	parts.english.TextColor3 = look.english
	local arena = arenaScale
	parts.scale.Scale = CombatFeel.textScale(if arena then arena.Scale else 1, false)
	plate.GroupTransparency = 1
	plate.Position = if still then BANNER_REST else BANNER_REST + UDim2.fromOffset(-56 * facing, 0)
	plate.Visible = true
	tween(plate, duration * 0.16, { GroupTransparency = 0, Position = BANNER_REST }, Enum.EasingStyle.Quart)

	local streak = parts.streak
	streak.Rotation = -7 * facing
	streak.Visible = true
	for index, entry in parts.strokes do
		entry.frame.BackgroundColor3 = look.ink
		entry.frame.BackgroundTransparency = 0
		entry.wipe.Rotation = if facing > 0 then 0 else 180
		if still then
			entry.wipe.Offset = Vector2.new(0.2 * facing, 0)
		else
			entry.wipe.Offset = Vector2.new(-1 * facing, 0)
			task.delay(duration * 0.3 * STREAK_STROKES[index][4], function()
				if token == bannerToken then
					tween(entry.wipe, duration * 0.3, { Offset = Vector2.new(0.2 * facing, 0) }, Enum.EasingStyle.Quart)
				end
			end)
		end
	end
	task.delay(duration * 0.45, function()
		if token == bannerToken then
			for _, entry in parts.strokes do
				tween(entry.frame, duration * 0.4, { BackgroundTransparency = 1 })
			end
		end
	end)
	task.delay(duration * 0.78, function()
		if token == bannerToken then
			tween(plate, duration * 0.22, { GroupTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		end
	end)
	task.delay(duration, function()
		if token == bannerToken then
			plate.Visible = false
			streak.Visible = false
		end
	end)
end

-- Flourish of a signature technique over the units standing at `targets`: "sweep" brushes one ink arc in
-- front of the struck row, "heal" opens a jade lotus, "shield" sets a gold seal ring and "stun" a violet
-- thunder sigil on each target. One soft fade per cast, at most three casts a second; under ReduceMotion
-- the shapes appear at rest and fade without moving.
function CombatFeelFX.flourish(kind: string, targets: { UDim2 }, facing: number)
	local now = os.clock()
	if not layer or #targets == 0 or not gateOpen() or not CombatFeel.flourishAllowed(now, lastFlourish) then
		return
	end
	local still = reducedMotion()
	local duration = math.max(seconds(CombatFeel.FLOURISH_SECONDS), CombatFeel.FLOURISH_MIN_GAP)
	if kind == "sweep" then
		local parts = arc
		if not parts then
			return
		end
		lastFlourish = now
		arcToken += 1
		local token = arcToken
		local x, y = 0, 0
		for _, at in targets do
			x += at.X.Scale / #targets
			y += at.Y.Scale / #targets
		end
		parts.frame.Position = UDim2.new(x - 0.12 * facing, 0, y, -figureHeight * 0.45)
		parts.wipe.Rotation = if facing > 0 then 0 else 180
		parts.frame.Rotation = if still then 0 else -24 * facing
		parts.line.Transparency = 0.1
		parts.frame.Visible = true
		if not still then
			tween(parts.frame, duration, { Rotation = 18 * facing }, Enum.EasingStyle.Quart)
		end
		tween(parts.line, duration, { Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		task.delay(duration, function()
			if token == arcToken then
				parts.frame.Visible = false
			end
		end)
		return
	end
	local look = FLOURISH_STYLES[kind]
	if not look then
		return
	end
	lastFlourish = now
	local rest = textScale()
	for _, at in targets do
		local slot, token = markPool.acquire(false)
		if not slot then
			break
		end
		local mark = marks[slot]
		mark.holder.Position = body(at)
		mark.ring.Visible = look.ring
		mark.line.Color = look.color
		mark.line.Transparency = 0.1
		mark.petals.Visible = look.petals
		mark.glyph.Text = look.glyph
		mark.glyph.TextColor3 = Colors.HanziCream
		mark.glyph.TextTransparency = 0
		for _, petal in mark.petals:GetChildren() do
			(petal :: Frame).BackgroundColor3 = look.color;
			(petal :: Frame).BackgroundTransparency = 0.45
			tween(petal, duration, { BackgroundTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		end
		mark.scale.Scale = if still then rest else rest * 0.55
		mark.holder.Visible = true
		if not still then
			tween(mark.scale, duration * 0.6, { Scale = rest }, Enum.EasingStyle.Quart)
		end
		tween(mark.line, duration, { Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		tween(mark.glyph, duration, { TextTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		task.delay(duration + 0.02, function()
			if markPool.release(slot, token) then
				mark.holder.Visible = false
			end
		end)
	end
end

-- A boss gathers force: the warning plaque names the technique that is coming, the boss's Inner Energy
-- `meter` turns crimson and the screen edges take a crimson vignette; meter and vignette swell slowly
-- (still under ReduceMotion). Pass nil when the cast lands, is broken, or the boss falls.
function CombatFeelFX.telegraph(technique: { hanzi: string, english: string }?, meter: Frame?)
	for _, running in telegraphTweens do
		running:Cancel()
	end
	table.clear(telegraphTweens)
	local previous = telegraphMeter
	if previous and previous.Parent then
		previous.BackgroundTransparency = 0
	end
	telegraphMeter = nil
	local parts = telegraph
	if not parts then
		return
	end
	local show = technique ~= nil and parts.plate.Parent ~= nil and gateOpen()
	parts.plate.Visible = show
	parts.vignette.Visible = show
	if not show or not technique then
		return
	end
	parts.hanzi.Text = technique.hanzi
	parts.english.Text = technique.english
	local arena = arenaScale
	parts.scale.Scale = CombatFeel.textScale(if arena then arena.Scale else 1, false)
	local pulsing: { Frame } = table.clone(parts.edges)
	if meter then
		meter.BackgroundColor3 = TELEGRAPH_CRIMSON
		telegraphMeter = meter
		table.insert(pulsing, meter)
	end
	for _, piece in pulsing do
		piece.BackgroundTransparency = 0
	end
	if reducedMotion() then
		return
	end
	local swell =
		TweenInfo.new(CombatFeel.TELEGRAPH_PULSE_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
	for _, piece in pulsing do
		local running = TweenService:Create(piece, swell, { BackgroundTransparency = 0.5 })
		table.insert(telegraphTweens, running)
		running:Play()
	end
end

-- A fallen unit dissolves into ink wash: the figure darkens to ink and fades while brush washes spread
-- under it. `onDone` runs when the caller may remove the unit (always, even before the intro gate).
function CombatFeelFX.dissolve(figure: CanvasGroup, scale: UIScale?, at: UDim2, onDone: () -> ())
	if not gateOpen() then
		CombatVFX.dissolve(figure, scale, at, onDone)
		return
	end
	local duration = seconds(CombatFeel.DISSOLVE_SECONDS)
	local still = reducedMotion()
	tween(figure, duration * 0.5, { GroupColor3 = rgb(70, 58, 52) })
	local centre = body(at)
	for index = 1, CombatFeel.WASHES_PER_KILL do
		local slot, token = washPool.acquire(false)
		if not slot then
			break
		end
		local wash = washes[slot]
		local width = 70 + index * 34
		local y = (index - 2) * 26 + 18
		wash.Position = centre + UDim2.fromOffset(0, y)
		wash.Size = if still then UDim2.fromOffset(width, 16) else UDim2.fromOffset(18, 10)
		wash.Rotation = (index - 2) * -5
		wash.BackgroundTransparency = 0.25
		wash.Visible = true
		tween(wash, duration, { Size = UDim2.fromOffset(width, 16 + index * 3), BackgroundTransparency = 1 })
		task.delay(duration + 0.02, function()
			if washPool.release(slot, token) then
				wash.Visible = false
			end
		end)
	end
	CombatVFX.dissolve(figure, scale, at, onDone, duration)
end

-- Stamp for a cleared idle wave, a won stage or a status callout.
function CombatFeelFX.stamp(kind: "wave" | "stage" | "broken" | "resisted")
	local parts = stamp
	if not parts or not parts.plate.Parent or not gateOpen() then
		return
	end
	stampToken += 1
	local token = stampToken
	local copy = CombatFeel.STAMPS[kind]
	local duration = seconds(CombatFeel.STAMP_SECONDS)
	local still = reducedMotion()
	local arena = arenaScale
	local rest = CombatFeel.textScale(if arena then arena.Scale else 1, false)
	local plate = parts.plate
	parts.hanzi.Text = copy.hanzi
	parts.text.Text = copy.text
	plate.GroupTransparency = 1
	parts.scale.Scale = if still then rest else rest * 1.7
	plate.Visible = true
	if kind == "wave" then
		AudioConfig.cue("boss_clear")
	end
	tween(plate, duration * 0.12, { GroupTransparency = 0 })
	if not still then
		-- Pressed down like a seal: large to rest with a small settle.
		tween(parts.scale, duration * 0.2, { Scale = rest }, Enum.EasingStyle.Back)
	end
	task.delay(duration * 0.72, function()
		if token == stampToken then
			tween(plate, duration * 0.28, { GroupTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		end
	end)
	task.delay(duration, function()
		if token == stampToken then
			plate.Visible = false
		end
	end)
end

return CombatFeelFX
