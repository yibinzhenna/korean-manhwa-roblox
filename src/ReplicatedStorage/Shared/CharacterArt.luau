--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)

export type Palette = {
	primary: Color3,
	secondary: Color3,
	accent: Color3,
	inkTint: Color3,
}

export type WeaponShape = "Fans" | "Jian" | "Spear" | "Needles" | "Sword" | "Saber"

export type CharacterProfile = {
	id: string,
	name: string,
	title: string,
	sect: string,
	rarity: string,
	element: string,
	palette: Palette,
	calligraphyMark: string,
	weaponSilhouette: string,
	weaponShape: WeaponShape,
	bio: string,
}

export type RarityStyle = {
	id: string,
	label: string,
	stars: number,
	frame: Color3,
	glow: Color3,
}

local CharacterArt = {}

CharacterArt.Colors = {
	Parchment = Color3.fromRGB(236, 222, 194),
	ParchmentDim = Color3.fromRGB(178, 164, 140),
	Cinnabar = Color3.fromRGB(168, 44, 36),
	Lacquer = Color3.fromRGB(26, 20, 20),
	LacquerWood = Color3.fromRGB(52, 32, 24),
	Shadow = Color3.fromRGB(0, 0, 0),
}

CharacterArt.Fonts = {
	Display = Enum.Font.Garamond,
	Body = Enum.Font.Gotham,
}

-- Muted, rarity-tuned frame tones: pewter, celadon, ink violet, imperial gold, cinnabar crimson.
CharacterArt.RarityStyles = {
	common = {
		id = "common",
		label = "Common",
		stars = 2,
		frame = Color3.fromRGB(138, 136, 128),
		glow = Color3.fromRGB(176, 172, 160),
	},
	rare = {
		id = "rare",
		label = "Rare",
		stars = 3,
		frame = Color3.fromRGB(122, 168, 142),
		glow = Color3.fromRGB(170, 208, 184),
	},
	epic = {
		id = "epic",
		label = "Epic",
		stars = 4,
		frame = Color3.fromRGB(132, 114, 158),
		glow = Color3.fromRGB(184, 168, 204),
	},
	legendary = {
		id = "legendary",
		label = "Legendary",
		stars = 5,
		frame = Color3.fromRGB(196, 160, 90),
		glow = Color3.fromRGB(228, 200, 140),
	},
	heavenly = {
		id = "heavenly",
		label = "Heavenly",
		stars = 6,
		frame = Color3.fromRGB(166, 54, 46),
		glow = Color3.fromRGB(214, 150, 110),
	},
} :: { [string]: RarityStyle }

CharacterArt.Profiles = {
	{
		id = "elder_shen",
		name = "Elder Shen",
		title = "Strategist of the Jade Lotus Archives",
		sect = "Jade Lotus Sect",
		rarity = "rare",
		element = "Jade Wind",
		palette = {
			primary = Color3.fromRGB(112, 158, 132),
			secondary = Color3.fromRGB(38, 62, 54),
			accent = Color3.fromRGB(190, 216, 194),
			inkTint = Color3.fromRGB(16, 24, 22),
		},
		calligraphyMark = "沈",
		weaponSilhouette = "Crane-feather strategist's fan",
		weaponShape = "Fans",
		bio = "Keeper of the Jade Lotus archives, he has read every war that came before this one. One slow stroke of his fan turns the wind, and with it the battle.",
	},
	{
		id = "lin_mei",
		name = "Lin Mei",
		title = "Swift Blade of the Azure Cloud Guard",
		sect = "Azure Cloud Guard",
		rarity = "epic",
		element = "Azure Cloud",
		palette = {
			primary = Color3.fromRGB(104, 134, 168),
			secondary = Color3.fromRGB(34, 46, 66),
			accent = Color3.fromRGB(198, 210, 224),
			inkTint = Color3.fromRGB(14, 18, 28),
		},
		calligraphyMark = "林",
		weaponSilhouette = "Slender willow-leaf jian",
		weaponShape = "Jian",
		bio = "Captain of the Azure Cloud Guard. She crosses rooftops without stirring a tile, and her blade is drawn and sheathed before the leaves stop falling.",
	},
	{
		id = "general_wei",
		name = "General Wei",
		title = "Iron Spear of the Fallen Vanguard",
		sect = "Fallen Imperial Vanguard",
		rarity = "legendary",
		element = "Iron Flame",
		palette = {
			primary = Color3.fromRGB(164, 92, 58),
			secondary = Color3.fromRGB(58, 34, 26),
			accent = Color3.fromRGB(214, 172, 116),
			inkTint = Color3.fromRGB(24, 16, 14),
		},
		calligraphyMark = "魏",
		weaponSilhouette = "Iron-shod war spear with red tassel",
		weaponShape = "Spear",
		bio = "Thirty years the Emperor's spear, then cast out with his prince. He kept the oath anyway; his inner flame burns slow and patient, like coals banked beneath iron.",
	},
	{
		id = "lotus_maiden_su",
		name = "Lotus Maiden Su",
		title = "Mirror of Still Waters",
		sect = "Ink Lotus Hermitage",
		rarity = "epic",
		element = "Ink Lotus",
		palette = {
			primary = Color3.fromRGB(156, 112, 138),
			secondary = Color3.fromRGB(46, 32, 44),
			accent = Color3.fromRGB(224, 196, 202),
			inkTint = Color3.fromRGB(20, 14, 20),
		},
		calligraphyMark = "莲",
		weaponSilhouette = "Lotus-petal silver needles",
		weaponShape = "Needles",
		bio = "A hermit healer whose needles mend meridians and, when she must, seal them forever. Ponds fall silent where she meditates.",
	},
	{
		id = "sword_saint_mo",
		name = "Sword Saint Mo",
		title = "He Who Sheathed the Heavens",
		sect = "Wandering Swordsman",
		rarity = "legendary",
		element = "Starlight Sword",
		palette = {
			primary = Color3.fromRGB(196, 172, 116),
			secondary = Color3.fromRGB(30, 34, 48),
			accent = Color3.fromRGB(232, 226, 204),
			inkTint = Color3.fromRGB(12, 14, 22),
		},
		calligraphyMark = "剑",
		weaponSilhouette = "Unadorned straight jian",
		weaponShape = "Sword",
		bio = "He has not drawn his sword in thirty years, for his intent alone parts the clouds. Those who seek a duel find only a quiet man pouring tea.",
	},
	{
		id = "heavenly_demon_sovereign",
		name = "Heavenly Demon Sovereign",
		title = "Lord of the Blood Moon Cult",
		sect = "Heavenly Demon Cult",
		rarity = "heavenly",
		element = "Blood Moon",
		palette = {
			primary = Color3.fromRGB(138, 38, 42),
			secondary = Color3.fromRGB(36, 14, 18),
			accent = Color3.fromRGB(198, 152, 88),
			inkTint = Color3.fromRGB(14, 6, 8),
		},
		calligraphyMark = "魔",
		weaponSilhouette = "Black-lacquered dao",
		weaponShape = "Saber",
		bio = "The orthodox sects speak his name only in whispers. He rules from beneath a crimson moon, composed and courteous, and utterly without mercy.",
	},
} :: { CharacterProfile }

local DEFAULT_CARD_SIZE = UDim2.fromOffset(200, 300)
-- Cards narrower than this show a shortened title.
local COMPACT_CARD_WIDTH = 180
local HOVER_INFO = TweenInfo.new(0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

function CharacterArt.GetProfile(characterId: string): CharacterProfile?
	for _, profile in CharacterArt.Profiles do
		if profile.id == characterId then
			return profile
		end
	end
	return nil
end

function CharacterArt.GetRarityStyle(rarityId: string): RarityStyle
	return CharacterArt.RarityStyles[rarityId] or CharacterArt.RarityStyles.common
end

local function newFrame(name: string, parent: Instance?, zIndex: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BorderSizePixel = 0
	frame.BackgroundTransparency = 1
	frame.ZIndex = zIndex
	frame.Parent = parent
	return frame
end

local function addCorner(parent: Instance, radius: UDim)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = radius
	corner.Parent = parent
end

local function addStroke(parent: Instance, color: Color3, thickness: number, transparency: number): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Transparency = transparency
	stroke.Parent = parent
	return stroke
end

local function addSquareAspect(parent: Instance)
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.Parent = parent
end

local function addVerticalGradient(parent: Instance, top: Color3, bottom: Color3)
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new(top, bottom)
	gradient.Parent = parent
end

local function newLabel(name: string, parent: Instance, zIndex: number, text: string, font: Enum.Font): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Text = text
	label.Font = font
	label.TextScaled = true
	label.ZIndex = zIndex
	label.Parent = parent
	return label
end

local function capTextSize(label: TextLabel, maxSize: number)
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = maxSize
	constraint.MinTextSize = 15
	constraint.Parent = label
end

local function newCircle(
	name: string,
	parent: Instance,
	zIndex: number,
	center: Vector2,
	diameter: number,
	color: Color3,
	transparency: number
): Frame
	local circle = newFrame(name, parent, zIndex)
	circle.AnchorPoint = Vector2.new(0.5, 0.5)
	circle.Position = UDim2.fromScale(center.X, center.Y)
	circle.Size = UDim2.fromScale(diameter, diameter)
	circle.BackgroundColor3 = color
	circle.BackgroundTransparency = transparency
	addSquareAspect(circle)
	addCorner(circle, UDim.new(1, 0))
	return circle
end

-- Draws a straight stroke between two points expressed in the parent's scale space (parent should be square).
local function placeBar(parent: Instance, from: Vector2, to: Vector2, thickness: number, color: Color3, zIndex: number)
	local delta = to - from
	local mid = (from + to) / 2
	local bar = newFrame("Stroke", parent, zIndex)
	bar.AnchorPoint = Vector2.new(0.5, 0.5)
	bar.Position = UDim2.fromScale(mid.X, mid.Y)
	bar.Size = UDim2.fromScale(delta.Magnitude, thickness)
	bar.Rotation = math.deg(math.atan2(delta.Y, delta.X))
	bar.BackgroundColor3 = color
	bar.BackgroundTransparency = 0
	addCorner(bar, UDim.new(1, 0))
end

local function drawWeapon(parent: Instance, shape: WeaponShape, color: Color3, zIndex: number)
	local v = Vector2.new
	if shape == "Fans" then
		local pivot = v(0.5, 0.74)
		local ribs = 6
		local previousTip: Vector2? = nil
		for i = 0, ribs - 1 do
			local angle = math.rad(-150 + (120 / (ribs - 1)) * i)
			local tip = pivot + v(math.cos(angle), math.sin(angle)) * 0.42
			placeBar(parent, pivot, tip, 0.018, color, zIndex)
			if previousTip then
				placeBar(parent, previousTip, tip, 0.014, color, zIndex)
			end
			previousTip = tip
		end
	elseif shape == "Jian" then
		placeBar(parent, v(0.3, 0.8), v(0.76, 0.2), 0.026, color, zIndex)
		placeBar(parent, v(0.3, 0.68), v(0.4, 0.76), 0.035, color, zIndex)
		placeBar(parent, v(0.3, 0.8), v(0.24, 0.88), 0.04, color, zIndex)
	elseif shape == "Spear" then
		placeBar(parent, v(0.22, 0.86), v(0.66, 0.3), 0.028, color, zIndex)
		placeBar(parent, v(0.6, 0.28), v(0.7, 0.36), 0.04, color, zIndex)
		placeBar(parent, v(0.64, 0.34), v(0.8, 0.13), 0.06, color, zIndex)
		placeBar(parent, v(0.62, 0.36), v(0.56, 0.48), 0.018, color, zIndex)
		placeBar(parent, v(0.64, 0.36), v(0.62, 0.5), 0.018, color, zIndex)
	elseif shape == "Needles" then
		placeBar(parent, v(0.4, 0.28), v(0.44, 0.72), 0.016, color, zIndex)
		placeBar(parent, v(0.5, 0.22), v(0.5, 0.74), 0.016, color, zIndex)
		placeBar(parent, v(0.6, 0.28), v(0.56, 0.72), 0.016, color, zIndex)
		newCircle("Lotus", parent, zIndex, v(0.5, 0.78), 0.08, color, 0)
	elseif shape == "Sword" then
		placeBar(parent, v(0.5, 0.14), v(0.5, 0.68), 0.04, color, zIndex)
		placeBar(parent, v(0.38, 0.68), v(0.62, 0.68), 0.04, color, zIndex)
		placeBar(parent, v(0.5, 0.68), v(0.5, 0.82), 0.05, color, zIndex)
		newCircle("Pommel", parent, zIndex, v(0.5, 0.85), 0.07, color, 0)
	elseif shape == "Saber" then
		placeBar(parent, v(0.36, 0.84), v(0.42, 0.7), 0.05, color, zIndex)
		placeBar(parent, v(0.34, 0.66), v(0.5, 0.74), 0.035, color, zIndex)
		placeBar(parent, v(0.42, 0.7), v(0.53, 0.42), 0.07, color, zIndex)
		placeBar(parent, v(0.53, 0.42), v(0.68, 0.16), 0.05, color, zIndex)
	end
end

--[[
	Layered martial crest: soft halo, ring, octagram of two lacquered squares, ink core and weapon glyph.
	Caller sizes and positions the returned frame; it keeps a square aspect.
]]
function CharacterArt.BuildCrest(profile: CharacterProfile): Frame
	local palette = profile.palette
	local crest = newFrame("Crest", nil, 1)
	crest.AnchorPoint = Vector2.new(0.5, 0.5)
	addSquareAspect(crest)

	local center = Vector2.new(0.5, 0.5)
	newCircle("Halo", crest, 1, center, 1, palette.accent, 0.9)

	local ring = newCircle("Ring", crest, 2, center, 0.9, palette.accent, 1)
	addStroke(ring, palette.accent, 1.25, 0.35)

	local diamond = newFrame("Diamond", crest, 3)
	diamond.AnchorPoint = Vector2.new(0.5, 0.5)
	diamond.Position = UDim2.fromScale(0.5, 0.5)
	diamond.Size = UDim2.fromScale(0.62, 0.62)
	diamond.Rotation = 45
	diamond.BackgroundColor3 = palette.primary
	diamond.BackgroundTransparency = 0.62
	addSquareAspect(diamond)
	addStroke(diamond, palette.accent, 1, 0.45)

	local square = newFrame("Square", crest, 4)
	square.AnchorPoint = Vector2.new(0.5, 0.5)
	square.Position = UDim2.fromScale(0.5, 0.5)
	square.Size = UDim2.fromScale(0.62, 0.62)
	square.BackgroundColor3 = palette.secondary
	square.BackgroundTransparency = 0.55
	addSquareAspect(square)
	addStroke(square, palette.accent, 1, 0.6)

	local core = newCircle("Core", crest, 5, center, 0.44, palette.inkTint, 0.15)
	addStroke(core, palette.primary, 1, 0.3)

	local glyph = newFrame("Weapon", crest, 6)
	glyph.Size = UDim2.fromScale(1, 1)
	drawWeapon(glyph, profile.weaponShape, palette.accent, 1)

	return crest
end

-- Red cinnabar seal with an inset parchment border and the character's calligraphy mark.
-- The character's own uploaded pixel-art sprite (bottom-centre anchored), or nil if none exists yet.
function CharacterArt.BuildSprite(characterId: string, size: UDim2, position: UDim2): ImageLabel?
	return HeroSpriteAssets.CreateSpriteLabel(characterId, nil, {
		exact = true,
		name = "Sprite",
		size = size,
		position = position,
	})
end

function CharacterArt.BuildSealStamp(mark: string): Frame
	local seal = Instance.new("Frame")
	seal.Name = "SealStamp"
	seal.BorderSizePixel = 0
	seal.BackgroundColor3 = CharacterArt.Colors.Cinnabar
	seal.AnchorPoint = Vector2.new(0.5, 0.5)
	addSquareAspect(seal)
	addCorner(seal, UDim.new(0.08, 0))

	local wash = Instance.new("UIGradient")
	wash.Rotation = 35
	wash.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.6, 0.04),
		NumberSequenceKeypoint.new(1, 0.16),
	})
	wash.Parent = seal

	local inset = newFrame("Inset", seal, 2)
	inset.AnchorPoint = Vector2.new(0.5, 0.5)
	inset.Position = UDim2.fromScale(0.5, 0.5)
	inset.Size = UDim2.fromScale(0.8, 0.8)
	addCorner(inset, UDim.new(0.06, 0))
	addStroke(inset, CharacterArt.Colors.Parchment, 1, 0.3)

	local glyph = newLabel("Mark", seal, 3, mark, CharacterArt.Fonts.Display)
	glyph.AnchorPoint = Vector2.new(0.5, 0.5)
	glyph.Position = UDim2.fromScale(0.5, 0.5)
	glyph.Size = UDim2.fromScale(0.68, 0.68)
	glyph.TextColor3 = CharacterArt.Colors.Parchment

	return seal
end

local function buildInkMountains(parent: Instance, palette: Palette)
	local layers = {
		{
			color = palette.secondary:Lerp(palette.accent, 0.3),
			transparency = 0.55,
			peaks = { { 0.18, 0.92, 0.62 }, { 0.72, 0.9, 0.82 } },
		},
		{
			color = palette.secondary:Lerp(palette.inkTint, 0.25),
			transparency = 0.25,
			peaks = { { 0.42, 1.02, 0.7 }, { 0.98, 1.0, 0.6 } },
		},
		{
			color = palette.inkTint,
			transparency = 0.05,
			peaks = { { 0.05, 1.12, 0.62 }, { 0.62, 1.16, 0.74 } },
		},
	}

	for layerIndex, layer in layers do
		for _, peak in layer.peaks do
			local mountain = newFrame("Mountain", parent, 2 + layerIndex * 2)
			mountain.AnchorPoint = Vector2.new(0.5, 0.5)
			mountain.Position = UDim2.fromScale(peak[1], peak[2])
			mountain.Size = UDim2.fromScale(peak[3], peak[3])
			mountain.Rotation = 45
			mountain.BackgroundColor3 = layer.color
			mountain.BackgroundTransparency = 0
			addSquareAspect(mountain)

			-- Rotated 45° locally so the wash reads top-to-bottom on screen: dense ridge, misty base.
			local wash = Instance.new("UIGradient")
			wash.Rotation = 45
			wash.Transparency = NumberSequence.new(layer.transparency, math.min(1, layer.transparency + 0.55))
			wash.Parent = mountain
		end

		if layerIndex < #layers then
			local mist = newFrame("Mist", parent, 3 + layerIndex * 2)
			mist.Position = UDim2.fromScale(0, 0.6 + layerIndex * 0.1)
			mist.Size = UDim2.fromScale(1, 0.16)
			mist.BackgroundColor3 = palette.accent
			mist.BackgroundTransparency = 0
			local mistGradient = Instance.new("UIGradient")
			mistGradient.Rotation = 90
			mistGradient.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0.86),
				NumberSequenceKeypoint.new(1, 1),
			})
			mistGradient.Parent = mist
		end
	end
end

--[[
	Builds a layered hanging-scroll portrait card. Returns a transparent TextButton root so callers can
	listen to `.Activated`; all inner layers scale with the given size.
]]
function CharacterArt.BuildPortraitCard(characterId: string, size: UDim2?): TextButton
	local profile = CharacterArt.GetProfile(characterId)
	if not profile then
		error(`CharacterArt: unknown character id "{characterId}"`)
	end
	local palette = profile.palette
	local rarity = CharacterArt.GetRarityStyle(profile.rarity)
	local colors = CharacterArt.Colors

	local root = Instance.new("TextButton")
	root.Name = "PortraitCard_" .. profile.id
	root.Size = size or DEFAULT_CARD_SIZE
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.AutoButtonColor = false
	root.Text = ""

	local shadow = newFrame("Shadow", root, 1)
	shadow.Size = UDim2.fromScale(1, 1)
	shadow.Position = UDim2.fromOffset(0, 4)
	shadow.BackgroundColor3 = colors.Shadow
	shadow.BackgroundTransparency = 0.6
	addCorner(shadow, UDim.new(0, 8))

	local body = newFrame("Body", root, 2)
	body.Size = UDim2.fromScale(1, 1)
	body.BackgroundColor3 = Color3.new(1, 1, 1)
	body.BackgroundTransparency = 0
	body.ClipsDescendants = false
	addCorner(body, UDim.new(0, 6))
	addVerticalGradient(body, palette.secondary:Lerp(palette.inkTint, 0.55), palette.inkTint)
	local frameStroke = addStroke(body, rarity.frame, 1.5, 0.2)

	local innerBorder = newFrame("InnerBorder", body, 2)
	innerBorder.AnchorPoint = Vector2.new(0.5, 0.5)
	innerBorder.Position = UDim2.fromScale(0.5, 0.5)
	innerBorder.Size = UDim2.new(1, -10, 1, -10)
	addCorner(innerBorder, UDim.new(0, 4))
	addStroke(innerBorder, rarity.frame, 1, 0.68)

	for _, edge in { 0, 1 } do
		local rod = newFrame(if edge == 0 then "TopRod" else "BottomRod", body, 8)
		rod.AnchorPoint = Vector2.new(0.5, 0.5)
		rod.Position = UDim2.fromScale(0.5, edge)
		rod.Size = UDim2.new(1.06, 0, 0, 6)
		rod.BackgroundColor3 = colors.LacquerWood
		rod.BackgroundTransparency = 0
		addCorner(rod, UDim.new(1, 0))
		addStroke(rod, rarity.frame, 1, 0.35)
	end

	local portrait = Instance.new("CanvasGroup")
	portrait.Name = "Portrait"
	portrait.BorderSizePixel = 0
	portrait.Position = UDim2.fromScale(0.07, 0.065)
	portrait.Size = UDim2.fromScale(0.86, 0.57)
	portrait.BackgroundColor3 = palette.secondary
	portrait.ZIndex = 3
	portrait.Parent = body
	addCorner(portrait, UDim.new(0, 4))

	-- A UIGradient on a CanvasGroup tints the whole composite, so the sky wash lives on its own layer.
	local sky = newFrame("Sky", portrait, 0)
	sky.Size = UDim2.fromScale(1, 1)
	sky.BackgroundColor3 = Color3.new(1, 1, 1)
	sky.BackgroundTransparency = 0
	addVerticalGradient(sky, palette.secondary:Lerp(palette.accent, 0.18), palette.inkTint)

	-- CanvasGroups clip border strokes, so the portrait frame line is a sibling overlay.
	local portraitFrame = newFrame("PortraitFrame", body, 4)
	portraitFrame.Position = portrait.Position
	portraitFrame.Size = portrait.Size
	addCorner(portraitFrame, UDim.new(0, 4))
	addStroke(portraitFrame, rarity.frame, 1, 0.55)

	newCircle("MoonHalo", portrait, 1, Vector2.new(0.74, 0.22), 0.4, palette.accent, 0.9)
	newCircle("Moon", portrait, 2, Vector2.new(0.74, 0.22), 0.2, palette.accent, 0.58)
	buildInkMountains(portrait, palette)

	local sprite = CharacterArt.BuildSprite(profile.id, UDim2.fromScale(0.86, 0.86), UDim2.fromScale(0.5, 0.92))
	if sprite then
		sprite.ZIndex = 12
		sprite.Parent = portrait
	else
		local crest = CharacterArt.BuildCrest(profile)
		crest.Position = UDim2.fromScale(0.5, 0.5)
		crest.Size = UDim2.fromScale(0.74, 0.74)
		crest.ZIndex = 12
		crest.Parent = portrait
	end

	local seal = CharacterArt.BuildSealStamp(profile.calligraphyMark)
	seal.AnchorPoint = Vector2.new(0, 0)
	seal.Position = UDim2.fromScale(0.06, 0.05)
	seal.Size = UDim2.fromScale(0.2, 0.2)
	seal.Rotation = -3
	seal.ZIndex = 14
	seal.Parent = portrait

	local elementLabel = newLabel("Element", portrait, 15, string.upper(profile.element), CharacterArt.Fonts.Body)
	elementLabel.AnchorPoint = Vector2.new(0.5, 1)
	elementLabel.Position = UDim2.fromScale(0.5, 0.96)
	elementLabel.Size = UDim2.fromScale(0.8, 0.08)
	elementLabel.TextColor3 = palette.accent
	elementLabel.TextTransparency = 0.2
	capTextSize(elementLabel, 10)

	local nameLabel = newLabel("Name", body, 4, profile.name, CharacterArt.Fonts.Display)
	nameLabel.Position = UDim2.fromScale(0.07, 0.655)
	nameLabel.Size = UDim2.fromScale(0.86, 0.085)
	nameLabel.TextColor3 = colors.Parchment
	capTextSize(nameLabel, 22)

	-- A full title ("Strategist of the Jade Lotus Archives") cannot fit one line of a small card at a
	-- readable size, so small cards carry its opening words ("Strategist") instead.
	local cardWidth = root.Size.X.Offset
	local compact = cardWidth > 0 and cardWidth < COMPACT_CARD_WIDTH
	local titleText = profile.title
	if compact then
		titleText = string.match(titleText, "^(.-) of ") or titleText
	end
	local titleLabel = newLabel("Title", body, 4, titleText, CharacterArt.Fonts.Display)
	titleLabel.Position = UDim2.fromScale(0.07, 0.745)
	titleLabel.Size = UDim2.fromScale(0.86, 0.055)
	titleLabel.TextColor3 = palette.accent
	titleLabel.TextTransparency = 0.15
	capTextSize(titleLabel, 14)
	if compact then
		titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
	end

	local divider = newFrame("Divider", body, 4)
	divider.AnchorPoint = Vector2.new(0.5, 0)
	divider.Position = UDim2.fromScale(0.5, 0.82)
	divider.Size = UDim2.new(0.6, 0, 0, 1)
	divider.BackgroundColor3 = rarity.frame
	divider.BackgroundTransparency = 0
	local dividerGradient = Instance.new("UIGradient")
	dividerGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.5, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	dividerGradient.Parent = divider

	local badge = newFrame("SectBadge", body, 4)
	badge.Position = UDim2.fromScale(0.07, 0.85)
	badge.Size = UDim2.fromScale(0.54, 0.075)
	badge.BackgroundColor3 = palette.secondary
	badge.BackgroundTransparency = 0.1
	addCorner(badge, UDim.new(1, 0))
	addStroke(badge, palette.accent, 1, 0.55)

	local sectLabel = newLabel("Sect", badge, 5, profile.sect, CharacterArt.Fonts.Body)
	sectLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	sectLabel.Position = UDim2.fromScale(0.5, 0.5)
	sectLabel.Size = UDim2.fromScale(0.86, 0.7)
	sectLabel.TextColor3 = palette.accent
	capTextSize(sectLabel, 11)

	local stars = newLabel("Stars", body, 4, string.rep("★", rarity.stars), CharacterArt.Fonts.Body)
	stars.Position = UDim2.fromScale(0.63, 0.85)
	stars.Size = UDim2.fromScale(0.3, 0.075)
	stars.TextColor3 = rarity.glow
	stars.TextXAlignment = Enum.TextXAlignment.Right
	capTextSize(stars, 12)

	local raised = false
	local function setRaised(isRaised: boolean)
		if raised == isRaised then
			return
		end
		raised = isRaised
		TweenService:Create(body, HOVER_INFO, {
			Position = if isRaised then UDim2.fromOffset(0, -6) else UDim2.fromOffset(0, 0),
		}):Play()
		TweenService:Create(shadow, HOVER_INFO, {
			Position = if isRaised then UDim2.fromOffset(0, 8) else UDim2.fromOffset(0, 4),
			BackgroundTransparency = if isRaised then 0.45 else 0.6,
		}):Play()
		TweenService:Create(frameStroke, HOVER_INFO, {
			Transparency = if isRaised then 0 else 0.2,
			Color = if isRaised then rarity.glow else rarity.frame,
		}):Play()
	end

	root.MouseEnter:Connect(function()
		setRaised(true)
	end)
	root.MouseLeave:Connect(function()
		setRaised(false)
	end)
	root.SelectionGained:Connect(function()
		setRaised(true)
	end)
	root.SelectionLost:Connect(function()
		setRaised(false)
	end)

	return root
end

return CharacterArt
