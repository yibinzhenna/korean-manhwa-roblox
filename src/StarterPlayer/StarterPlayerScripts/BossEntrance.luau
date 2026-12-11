--!strict

-- Boss entrance for Storyline boss stages: the screen dims, a crimson-lacquer nameplate slams down with the
-- boss's hanzi epithet, name and title under their pixel sprite, and the arena gives one small shake.
-- Each act's final boss adds a flourish of their own: blood-lotus petals for Bai Wuchen, drifting bamboo
-- leaves for Yan Wuying, violet poison mist for Tang Ruo, an opening blood lotus for Yin Furong,
-- falling seal talismans for Gu Canghai, nine bronze bells for Regent Long Zhenhai,
-- two wings of crane feathers for Ximen Guhe, black roots cracking up from the floor for Gui Yuan,
-- spirit money falling for Long Taizu, a coil of scales rising for the Azure Dragon,
-- embers falling for the Vermilion envoy, a rank of blades standing up for the White Tiger's marshal,
-- shell plates settling for the Black Tortoise's pillar, bidding paddles going up for the Blood Lotus's
-- auctioneer, verdict slips coming down for the judge of the lower bench,
-- drops of soup falling to a still waterline for the Mother of the Rooms, mirror shards closing into one pane
-- for the Keeper of the Mirror, a ledger page ruling itself for the judge of the bench above,
-- the Wheel coming round for its Keeper, court banners let down for the Grand Secretary,
-- the tide rolling in from the east for the Azure Dragon, four claw rakes across the stage for the White Tiger,
-- vermilion plumes rising from the south for the Bird's purse,
-- two phoenix wings folding shut over the pyre for the Vermilion Bird.
-- About two seconds; a tap anywhere skips it.
-- Presentation only. BossEntrance.play(boss) yields until it ends and returns true if it was skipped.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local BossSprites = require(ReplicatedStorage.Shared.BossSprites)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local AudioConfig = require(ReplicatedStorage.AudioConfig)
local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
script.Parent:WaitForChild("CombatVFX") -- sibling modules may be cloned after this module is required
local CombatVFX = require(script.Parent.CombatVFX)

local TextSize = UITheme.TextSize

local STAGE_SIZE = Vector2.new(960, 600)
local PLATE_SIZE = Vector2.new(620, 150)
local PLATE_TOP = 340
local SPRITE_SIZE = Vector2.new(220, 264)
local DIM_TRANSPARENCY = 0.4
local SLAM_SECONDS = 0.18
local HOLD_SECONDS = 1.5
local FADE_SECONDS = 0.3
-- Act-finale card: a tap is ignored for the first second, then skips the rest of the hold.
local CARD_LOCK_SECONDS = 1
local CARD_HOLD_SECONDS = 1.6
local HANZI_SIZE = 40
local NAME_SIZE = 36
local TITLE_SIZE = 20
-- The stage is scaled to fit, so the small lines are drawn larger on a phone to stay legible.
local TITLE_MIN_RENDERED = TextSize.Caption
local HANZI_MIN_RENDERED = TextSize.HanziMin
local PETALS = 14
local PETAL_SECONDS = 1.1
local PETAL_COLORS = { Color3.fromRGB(176, 34, 44), Color3.fromRGB(226, 92, 100) }
local LEAVES = 12
local LEAF_SECONDS = 1.3
local LEAF_COLORS = { Color3.fromRGB(74, 150, 108), Color3.fromRGB(150, 214, 168) }
local MIST_PUFFS = 6
local MIST_SECONDS = 1.4
local MIST_COLORS = { Color3.fromRGB(124, 74, 156), Color3.fromRGB(190, 150, 214) }
local LOTUS_PETALS = 9
local LOTUS_SECONDS = 1.5
local LOTUS_COLORS = { Color3.fromRGB(132, 26, 38), Color3.fromRGB(196, 70, 78) }
local TALISMANS = 10
local TALISMAN_SECONDS = 1.2
local TALISMAN_COLORS = { Color3.fromRGB(214, 170, 82), Color3.fromRGB(150, 34, 40) }
local BELLS = 9
local BELL_SECONDS = 1.4
local BELL_COLORS = { Color3.fromRGB(196, 150, 72), Color3.fromRGB(138, 100, 48) }
local FEATHERS = 14
local FEATHER_SECONDS = 1.5
local FEATHER_COLORS = { Color3.fromRGB(244, 244, 240), Color3.fromRGB(196, 204, 216) }
local ROOTS = 12
local ROOT_SECONDS = 1.6
local ROOT_COLORS = { Color3.fromRGB(34, 26, 46), Color3.fromRGB(74, 50, 110) }
local SLIPS = 16
local SLIP_SECONDS = 1.8
local SLIP_COLORS = { Color3.fromRGB(232, 214, 160), Color3.fromRGB(196, 170, 104) }
local SCALES = 18
local SCALE_SECONDS = 1.8
local SCALE_COLORS = { Color3.fromRGB(110, 200, 190), Color3.fromRGB(40, 100, 170) }
local EMBERS = 16
local EMBER_SECONDS = 1.8
local EMBER_COLORS = { Color3.fromRGB(250, 140, 40), Color3.fromRGB(214, 56, 36), Color3.fromRGB(250, 210, 100) }
local BLADES = 18
local BLADE_SECONDS = 1.8
local BLADE_COLORS = { Color3.fromRGB(226, 230, 236), Color3.fromRGB(150, 158, 172) }
local SLABS = 15
local SLAB_SECONDS = 2
local SLAB_COLORS = { Color3.fromRGB(44, 52, 60), Color3.fromRGB(70, 84, 88), Color3.fromRGB(28, 32, 40) }
local PADDLES = 14
local PADDLE_SECONDS = 1.8
local PADDLE_COLORS = { Color3.fromRGB(176, 36, 40), Color3.fromRGB(236, 220, 184) }
local VERDICTS = 16
local VERDICT_SECONDS = 1.6
local VERDICT_COLORS = { Color3.fromRGB(236, 224, 196), Color3.fromRGB(176, 36, 40) }
local DROPS = 14
local DROP_SECONDS = 1.8
local DROP_COLORS = { Color3.fromRGB(196, 226, 214), Color3.fromRGB(236, 224, 196) }
local SHARDS = 16
local SHARD_SECONDS = 1.9
local SHARD_COLORS = { Color3.fromRGB(226, 234, 240), Color3.fromRGB(172, 188, 204) }
local RULES = 18
local RULE_SECONDS = 1.8
local RULE_COLOR = Color3.fromRGB(236, 224, 196)
local MARGIN_COLOR = Color3.fromRGB(176, 36, 40)
local SPOKES = 12
local FELLOES = 8
local WHEEL_SECONDS = 2
local SPOKE_COLOR = Color3.fromRGB(58, 44, 40)
local FELLOE_COLOR = Color3.fromRGB(214, 176, 84)
local BANNERS = 12
local BANNER_SECONDS = 1.9
local BANNER_COLORS = { Color3.fromRGB(226, 184, 72), Color3.fromRGB(176, 36, 40) }
local TIDE_RANKS = 3
local TIDE_SCALES = 6
local TIDE_SECONDS = 2.1
local TIDE_COLORS = { Color3.fromRGB(36, 104, 150), Color3.fromRGB(58, 150, 170), Color3.fromRGB(206, 232, 232) }
local RAKES = 4
local CLAWS = 4
local CLAW_SECONDS = 1.7
local CLAW_COLORS = { Color3.fromRGB(240, 240, 236), Color3.fromRGB(176, 186, 198) }
local PLUMES = 18
local PLUME_SECONDS = 2.2
local PLUME_COLORS = { Color3.fromRGB(206, 52, 40), Color3.fromRGB(236, 120, 44), Color3.fromRGB(246, 196, 84) }
local WING_POINTS = 9
local WING_SECONDS = 2.3
local WING_COLORS = { Color3.fromRGB(218, 56, 38), Color3.fromRGB(242, 138, 46), Color3.fromRGB(248, 212, 108) }

type Refs = {
	gui: ScreenGui,
	dim: Frame,
	scale: UIScale,
	sprite: Frame,
	plate: CanvasGroup,
	plateScale: UIScale,
	flourish: Frame,
	hanzi: TextLabel,
	name: TextLabel,
	title: TextLabel,
}

local BossEntrance = {}

local refs: Refs? = nil
local playing = false
local skipped = false

local function new(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className) :: any
	for key, value in props do
		instance[key] = value
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function tween(instance: Instance, duration: number, goal: { [string]: any }, style: Enum.EasingStyle?)
	TweenService
		:Create(instance, TweenInfo.new(duration, style or Enum.EasingStyle.Sine, Enum.EasingDirection.Out), goal)
		:Play()
end

local function label(parent: Instance, name: string, top: number, height: number): TextLabel
	return new("TextLabel", {
		Name = name,
		Size = UDim2.new(1, -56, 0, height),
		Position = UDim2.fromOffset(28, top),
		BackgroundTransparency = 1,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = false,
	}, parent)
end

local function build(): Refs
	local gui = new("ScreenGui", {
		Name = "BossEntrance",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
		DisplayOrder = 19,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Enabled = false,
	})
	local dim = new("Frame", {
		Name = "Dim",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = UITheme.Colors.Ink,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, gui)
	local catcher: TextButton = new("TextButton", {
		Name = "SkipCatcher",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
	}, gui)
	catcher.Activated:Connect(function()
		skipped = true
	end)
	local stage = new("Frame", {
		Name = "Stage",
		Size = UDim2.fromOffset(STAGE_SIZE.X, STAGE_SIZE.Y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundTransparency = 1,
	}, gui)
	local scale = new("UIScale", {}, stage)

	local plateLeft = (STAGE_SIZE.X - PLATE_SIZE.X) / 2
	-- The boss stands on the right end of the plate, facing the player's side.
	local sprite = new("Frame", {
		Name = "Sprite",
		Size = UDim2.fromOffset(SPRITE_SIZE.X, SPRITE_SIZE.Y),
		Position = UDim2.fromOffset(plateLeft + PLATE_SIZE.X - SPRITE_SIZE.X - 12, PLATE_TOP + 6 - SPRITE_SIZE.Y),
		BackgroundTransparency = 1,
	}, stage)
	local flourish = new("Frame", {
		Name = "Flourish",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
	}, stage)
	local plate: CanvasGroup = new("CanvasGroup", {
		Name = "NamePlate",
		Size = UDim2.fromOffset(PLATE_SIZE.X, PLATE_SIZE.Y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(STAGE_SIZE.X / 2, PLATE_TOP + PLATE_SIZE.Y / 2),
		GroupTransparency = 1,
	}, stage)
	MurimFrame.plaque(plate)
	local plateScale = new("UIScale", {}, plate)

	local hanzi = label(plate, "Hanzi", 12, 48)
	UITheme.applyHanzi(hanzi, HANZI_SIZE)
	local name = label(plate, "BossName", 60, 46)
	MurimFrame.title(name, NAME_SIZE)
	local title = label(plate, "BossTitle", 108, 28)
	title.FontFace = UITheme.Faces.Serif
	title.TextSize = TITLE_SIZE
	MurimFrame.textOn(title, "dark")

	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	return {
		gui = gui,
		dim = dim,
		scale = scale,
		sprite = sprite,
		plate = plate,
		plateScale = plateScale,
		flourish = flourish,
		hanzi = hanzi,
		name = name,
		title = title,
	}
end

local function rescale(ui: Refs)
	local viewport = Viewport.safeSize()
	local scale = math.clamp(math.min(viewport.X / STAGE_SIZE.X, viewport.Y / STAGE_SIZE.Y), 0.5, 1.25)
	ui.scale.Scale = scale
	ui.title.TextSize = math.max(TITLE_SIZE, math.ceil(TITLE_MIN_RENDERED / scale))
	ui.hanzi.TextSize = math.max(HANZI_SIZE, math.ceil(HANZI_MIN_RENDERED / scale))
end

-- Blood-lotus petals drift outward from the plate in a fixed ring and fade. Under reduced motion they
-- appear already settled and only fade.
local function petalBurst(ui: Refs, still: boolean)
	local center = Vector2.new(STAGE_SIZE.X / 2, PLATE_TOP + PLATE_SIZE.Y / 2)
	for index = 1, PETALS do
		local angle = (index - 1) / PETALS * math.pi * 2
		local reach = 230 + (index % 3) * 45
		local direction = Vector2.new(math.cos(angle), math.sin(angle) * 0.6)
		local rest = center + direction * reach
		local start = if still then rest else center + direction * 60
		local petal = new("Frame", {
			Name = "Petal",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(12, 18),
			Position = UDim2.fromOffset(start.X, start.Y),
			Rotation = index * 37,
			BackgroundColor3 = PETAL_COLORS[index % #PETAL_COLORS + 1],
			BackgroundTransparency = 0.1,
			BorderSizePixel = 0,
		}, ui.flourish)
		new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, petal)
		tween(petal, PETAL_SECONDS, {
			Position = UDim2.fromOffset(rest.X, rest.Y + (if still then 0 else 30)),
			Rotation = index * 37 + (if still then 0 else 140),
			BackgroundTransparency = 1,
		}, Enum.EasingStyle.Quad)
	end
end

-- One rounded flourish piece that moves from `start` to `rest` while it fades out. Under reduced motion the
-- caller passes `start == rest`, so it only fades.
local function drift(
	ui: Refs,
	name: string,
	size: Vector2,
	color: Color3,
	transparency: number,
	start: Vector2,
	rest: Vector2,
	rotation: number,
	spin: number,
	seconds: number
)
	local piece = new("Frame", {
		Name = name,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(size.X, size.Y),
		Position = UDim2.fromOffset(start.X, start.Y),
		Rotation = rotation,
		BackgroundColor3 = color,
		BackgroundTransparency = transparency,
		BorderSizePixel = 0,
	}, ui.flourish)
	new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, piece)
	tween(piece, seconds, {
		Position = UDim2.fromOffset(rest.X, rest.Y),
		Rotation = rotation + spin,
		BackgroundTransparency = 1,
	})
end

-- Bamboo leaves slant down across the stage on one breeze and fade.
local function leafDrift(ui: Refs, still: boolean)
	for index = 1, LEAVES do
		local rest = Vector2.new(170 + index * 56, 330 + (index % 4) * 44)
		local start = if still then rest else rest - Vector2.new(90, 150 + (index % 3) * 30)
		local color = LEAF_COLORS[index % #LEAF_COLORS + 1]
		drift(
			ui,
			"Leaf",
			Vector2.new(20, 6),
			color,
			0.1,
			start,
			rest,
			20 + index * 29,
			if still then 0 else 110,
			LEAF_SECONDS
		)
	end
end

-- Low violet mist rolls outward along the top and bottom edges of the plate and thins away.
local function poisonMist(ui: Refs, still: boolean)
	for index = 1, MIST_PUFFS do
		local side = if index % 2 == 0 then 1 else -1
		local rest = Vector2.new(
			STAGE_SIZE.X / 2 + (index - 3.5) * 130,
			PLATE_TOP + PLATE_SIZE.Y / 2 + side * (PLATE_SIZE.Y / 2 + 6)
		)
		local start = if still then rest else Vector2.new((rest.X + STAGE_SIZE.X / 2) / 2, rest.Y)
		local color = MIST_COLORS[index % #MIST_COLORS + 1]
		drift(ui, "Mist", Vector2.new(230, 64), color, 0.7, start, rest, 0, 0, MIST_SECONDS)
	end
end

-- One blood lotus opens behind the plate: long petals fan up and outward from its top edge and fade.
local function lotusBloom(ui: Refs, still: boolean)
	local heart = Vector2.new(STAGE_SIZE.X / 2, PLATE_TOP + 10)
	for index = 1, LOTUS_PETALS do
		local angle = math.pi * (0.1 + 0.8 * (index - 1) / (LOTUS_PETALS - 1))
		local direction = Vector2.new(-math.cos(angle), -math.sin(angle))
		local rest = heart + direction * (150 + (index % 2) * 40)
		local start = if still then rest else heart + direction * 50
		local color = LOTUS_COLORS[index % #LOTUS_COLORS + 1]
		-- Each petal points along its own ray.
		drift(ui, "Lotus", Vector2.new(30, 96), color, 0.3, start, rest, 90 - math.deg(angle), 0, LOTUS_SECONDS)
	end
end

-- Paper seals drop in two ranks either side of the boss and hang there, gold and cinnabar.
local function sealTalismans(ui: Refs, still: boolean)
	for index = 1, TALISMANS do
		local side = if index % 2 == 0 then 1 else -1
		local rank = math.ceil(index / 2)
		local rest = Vector2.new(STAGE_SIZE.X / 2 + side * (120 + rank * 58), 150 + (rank % 2) * 46)
		local start = if still then rest else rest - Vector2.new(0, 190)
		local color = TALISMAN_COLORS[rank % #TALISMAN_COLORS + 1]
		drift(ui, "Talisman", Vector2.new(22, 70), color, 0.15, start, rest, side * 4, 0, TALISMAN_SECONDS)
	end
end

-- Nine bells swing down in an arch over the boss, the largest in the middle, each tilted mid-peal.
local function nineBells(ui: Refs, still: boolean)
	local middle = (BELLS + 1) / 2
	for index = 1, BELLS do
		local offset = index - middle
		local size = 54 - math.abs(offset) * 5
		local rest = Vector2.new(STAGE_SIZE.X / 2 + offset * 92, 96 + math.abs(offset) * 26)
		local start = if still then rest else rest - Vector2.new(0, 150)
		local color = BELL_COLORS[index % #BELL_COLORS + 1]
		local tilt = if index % 2 == 0 then 12 else -12
		drift(ui, "Bell", Vector2.new(size, size * 1.2), color, 0.1, start, rest, tilt, 0, BELL_SECONDS)
	end
end

-- White feathers open from behind the boss into two wings, longest at the tips, and fade.
local function craneWings(ui: Refs, still: boolean)
	local heart = Vector2.new(STAGE_SIZE.X / 2, 230)
	local perWing = FEATHERS / 2
	for index = 1, FEATHERS do
		local side = if index % 2 == 0 then 1 else -1
		local rank = math.ceil(index / 2)
		local angle = math.rad(-58 + (rank - 1) * 14)
		local reach = 150 + rank * 24
		local rest = heart + Vector2.new(side * math.cos(angle) * reach, math.sin(angle) * reach)
		local start = if still then rest else heart + (rest - heart) * 0.3
		local color = FEATHER_COLORS[rank % #FEATHER_COLORS + 1]
		local size = Vector2.new(34 + (perWing - rank) * 6, 12)
		drift(ui, "Feather", size, color, 0.1, start, rest, side * math.deg(angle), 0, FEATHER_SECONDS)
	end
end

-- Black roots crack up from the floor either side of the boss, tallest nearest, leaning inward, and fade.
local function blackRoots(ui: Refs, still: boolean)
	for index = 1, ROOTS do
		local side = if index % 2 == 0 then 1 else -1
		local rank = math.ceil(index / 2)
		local height = 250 - rank * 26
		local rest = Vector2.new(STAGE_SIZE.X / 2 + side * (110 + rank * 52), STAGE_SIZE.Y - height / 2)
		local start = if still then rest else rest + Vector2.new(0, height)
		local color = ROOT_COLORS[rank % #ROOT_COLORS + 1]
		local lean = -side * (6 + (rank % 3) * 5)
		drift(ui, "Root", Vector2.new(16 - rank, height), color, 0.05, start, rest, lean, 0, ROOT_SECONDS)
	end
end

-- Slips of spirit money, the paper burned for the dead, fall in two staggered rows and fade.
local function spiritMoney(ui: Refs, still: boolean)
	local spacing = STAGE_SIZE.X / (SLIPS + 1)
	for index = 1, SLIPS do
		local row = index % 2
		local rest = Vector2.new(index * spacing, 150 + row * 170 + (index % 5) * 22)
		local start = if still then rest else rest - Vector2.new(0, 120 + row * 40)
		local tilt = (index % 4 - 1.5) * 16
		drift(ui, "Slip", Vector2.new(18, 26), SLIP_COLORS[row + 1], 0.1, start, rest, tilt, 0, SLIP_SECONDS)
	end
end

-- A dragon's body in scales: one coil winding up the stage behind the boss, widest at the floor, then fading.
local function dragonCoil(ui: Refs, still: boolean)
	for index = 1, SCALES do
		local climb = (index - 1) / (SCALES - 1)
		local swing = math.sin(climb * math.pi * 3)
		local rest = Vector2.new(STAGE_SIZE.X / 2 + swing * (300 - climb * 120), STAGE_SIZE.Y - 40 - climb * 420)
		local start = if still then rest else rest + Vector2.new(-swing * 60, 90)
		local girth = 40 - climb * 18
		local color = SCALE_COLORS[index % #SCALE_COLORS + 1]
		drift(ui, "Scale", Vector2.new(girth, girth * 0.6), color, 0.1, start, rest, swing * 40, 0, SCALE_SECONDS)
	end
end

-- Embers off a burning gate tower: small sparks sifting down across the stage, brightest near the top.
local function emberFall(ui: Refs, still: boolean)
	local spacing = STAGE_SIZE.X / (EMBERS + 1)
	for index = 1, EMBERS do
		local row = index % 3
		local rest = Vector2.new(index * spacing, 120 + row * 130 + (index % 5) * 24)
		local start = if still then rest else rest - Vector2.new((row - 1) * 30, 140 + row * 30)
		local size = 10 + (index % 4) * 3
		drift(ui, "Ember", Vector2.new(size, size), EMBER_COLORS[row + 1], 0.1, start, rest, 45, 0, EMBER_SECONDS)
	end
end

-- The city's steel standing on its points: two ranks of thin blades rising from the floor behind the boss.
local function standingBlades(ui: Refs, still: boolean)
	local spacing = STAGE_SIZE.X / (BLADES / 2 + 1)
	for index = 1, BLADES do
		local rank = index % 2
		local column = math.ceil(index / 2)
		local height = 70 + (index % 3) * 22
		local rest = Vector2.new(column * spacing + rank * spacing / 2, STAGE_SIZE.Y - 60 - rank * 90 - height / 2)
		local start = if still then rest else rest + Vector2.new(0, 110)
		local lean = (index % 5 - 2) * 3
		drift(ui, "Blade", Vector2.new(8, height), BLADE_COLORS[rank + 1], 0.1, start, rest, lean, 0, BLADE_SECONDS)
	end
end

-- The Tortoise's shell being set down: three staggered rows of dark plates dropping a little and settling.
local function settlingShell(ui: Refs, still: boolean)
	local perRow = SLABS / 3
	local spacing = STAGE_SIZE.X / (perRow + 1)
	for index = 1, SLABS do
		local row = (index - 1) % 3
		local column = math.ceil(index / 3)
		local rest = Vector2.new(column * spacing + (row % 2) * spacing / 2 - spacing / 4, STAGE_SIZE.Y - 70 - row * 74)
		local start = if still then rest else rest - Vector2.new(0, 60 + row * 20)
		drift(ui, "Slab", Vector2.new(spacing - 10, 64), SLAB_COLORS[row + 1], 0.2, start, rest, 0, 0, SLAB_SECONDS)
	end
end

-- The room bidding: a row of red and cream paddles going up from the floor to uneven heights.
local function raisedPaddles(ui: Refs, still: boolean)
	local spacing = STAGE_SIZE.X / (PADDLES + 1)
	for index = 1, PADDLES do
		local rest = Vector2.new(index * spacing, STAGE_SIZE.Y - 150 - (index % 4) * 46 - (index % 3) * 18)
		local start = if still then rest else rest + Vector2.new(0, 130)
		local tilt = (index % 5 - 2) * 4
		drift(
			ui,
			"Paddle",
			Vector2.new(34, 44),
			PADDLE_COLORS[index % 2 + 1],
			0.1,
			start,
			rest,
			tilt,
			0,
			PADDLE_SECONDS
		)
	end
end

-- The bench ruling: verdict slips drop from above and come to rest square, every fourth one in red ink.
local function fallingVerdicts(ui: Refs, still: boolean)
	local spacing = STAGE_SIZE.X / (VERDICTS / 2 + 1)
	for index = 1, VERDICTS do
		local row = index % 2
		local column = math.ceil(index / 2)
		local rest = Vector2.new(column * spacing + row * spacing / 2, 130 + row * 150 + (index % 3) * 26)
		local start = if still then rest else rest - Vector2.new(0, 170)
		local color = VERDICT_COLORS[if index % 4 == 0 then 2 else 1]
		drift(ui, "Verdict", Vector2.new(20, 62), color, 0.1, start, rest, 0, 0, VERDICT_SECONDS)
	end
end

-- The bowl tipped into the spring: pale drops fall from staggered heights and settle along one waterline.
local function fallingDrops(ui: Refs, still: boolean)
	local spacing = STAGE_SIZE.X / (DROPS + 1)
	for index = 1, DROPS do
		local rest = Vector2.new(index * spacing, STAGE_SIZE.Y - 96 - (index % 2) * 10)
		local start = if still then rest else rest - Vector2.new(0, 150 + (index % 4) * 60)
		drift(ui, "Drop", Vector2.new(10, 22), DROP_COLORS[index % 2 + 1], 0.15, start, rest, 0, 0, DROP_SECONDS)
	end
end

-- The Mirror uncovered: sixteen shards come in from all sides, turning, and close into one four-by-four pane.
local function mirrorPane(ui: Refs, still: boolean)
	local heart = Vector2.new(STAGE_SIZE.X / 2, STAGE_SIZE.Y / 2 - 20)
	for index = 1, SHARDS do
		local column = (index - 1) % 4
		local row = math.floor((index - 1) / 4)
		local rest = heart + Vector2.new((column - 1.5) * 60, (row - 1.5) * 60)
		local start = if still then rest else heart + (rest - heart) * 3.2
		local turn = if still then 0 else (index % 5 - 2) * 35
		local color = SHARD_COLORS[(column + row) % 2 + 1]
		drift(ui, "Shard", Vector2.new(54, 54), color, 0.2, start, rest, turn, -turn, SHARD_SECONDS)
	end
end

-- A ledger page ruling itself: cream lines draw in from the left, row under row, then two red column rules drop.
local function ruledPage(ui: Refs, still: boolean)
	local left = STAGE_SIZE.X * 0.2
	local width = STAGE_SIZE.X * 0.6
	local rows = RULES - 2
	for index = 1, rows do
		local rest = Vector2.new(left + width / 2, 120 + index * 22)
		local start = if still then rest else rest - Vector2.new(140 + (index % 3) * 40, 0)
		drift(ui, "Rule", Vector2.new(width, 3), RULE_COLOR, 0.35, start, rest, 0, 0, RULE_SECONDS)
	end
	for column = 1, 2 do
		local rest = Vector2.new(left + width * column / 3, 120 + (rows + 1) * 11)
		local start = if still then rest else rest - Vector2.new(0, 120)
		drift(ui, "Rule", Vector2.new(3, rows * 22), MARGIN_COLOR, 0.2, start, rest, 0, 0, RULE_SECONDS)
	end
end

-- The Wheel coming round: twelve dark spokes and eight gold rim pieces turn a third of the way into place.
local function turningWheel(ui: Refs, still: boolean)
	local heart = Vector2.new(STAGE_SIZE.X / 2, STAGE_SIZE.Y / 2 - 20)
	local sweep = if still then 0 else 120
	local function place(count: number, index: number, radius: number): (Vector2, Vector2, number)
		local degrees = (index - 1) * 360 / count
		local function at(angle: number): Vector2
			local radians = math.rad(angle)
			return heart + Vector2.new(math.cos(radians), math.sin(radians)) * radius
		end
		return at(degrees - sweep), at(degrees), degrees
	end
	for index = 1, SPOKES do
		local start, rest, degrees = place(SPOKES, index, 95)
		drift(ui, "Spoke", Vector2.new(150, 8), SPOKE_COLOR, 0.1, start, rest, degrees - sweep, sweep, WHEEL_SECONDS)
	end
	for index = 1, FELLOES do
		local start, rest, degrees = place(FELLOES, index, 185)
		drift(ui, "Spoke", Vector2.new(14, 120), FELLOE_COLOR, 0.15, start, rest, degrees - sweep, sweep, WHEEL_SECONDS)
	end
end

-- The old court's canopy: yellow banners let down from above in two ranks, every third one red.
local function courtBanners(ui: Refs, still: boolean)
	local spacing = STAGE_SIZE.X / (BANNERS / 2 + 1)
	for index = 1, BANNERS do
		local rank = index % 2
		local column = math.ceil(index / 2)
		local height = 150 + rank * 50
		local rest = Vector2.new(column * spacing + rank * spacing / 2, 60 + height / 2)
		local start = if still then rest else rest - Vector2.new(0, height)
		local color = BANNER_COLORS[if index % 3 == 0 then 2 else 1]
		drift(ui, "Banner", Vector2.new(26, height), color, 0.15, start, rest, 0, 0, BANNER_SECONDS)
	end
end

-- The Dragon's tide: three ranks of scales roll in from the east and overlap, the foam rank last and highest.
local function risingTide(ui: Refs, still: boolean)
	local width = STAGE_SIZE.X / (TIDE_SCALES - 1)
	for rank = 1, TIDE_RANKS do
		for index = 1, TIDE_SCALES do
			local rest = Vector2.new((index - 1) * width + (rank % 2) * width / 2, STAGE_SIZE.Y - rank * 46)
			local start = if still then rest else rest + Vector2.new(STAGE_SIZE.X * 0.45 + rank * 60, 30)
			local size = Vector2.new(width * 1.15, 54)
			drift(ui, "Tide", size, TIDE_COLORS[rank], 0.1 + rank * 0.1, start, rest, 0, 0, TIDE_SECONDS)
		end
	end
end

-- The Tiger's hand: four rakes of four claw marks each, drawn down the stage from the west, white over steel.
local function clawRake(ui: Refs, still: boolean)
	local spacing = STAGE_SIZE.X / (RAKES + 1)
	for rake = 1, RAKES do
		local lean = if rake % 2 == 0 then 24 else 18
		for claw = 1, CLAWS do
			local length = 260 - math.abs(claw - 2.5) * 50
			local rest = Vector2.new(rake * spacing + (claw - 2.5) * 30, STAGE_SIZE.Y / 2 + (rake % 2) * 50)
			local start = if still then rest else rest - Vector2.new(70, 190)
			local color = CLAW_COLORS[(rake + claw) % 2 + 1]
			drift(ui, "Claw", Vector2.new(12, length), color, 0.15, start, rest, lean, 0, CLAW_SECONDS)
		end
	end
end

-- The south arriving: vermilion plumes rise from the foot of the stage in a fan, the outer ones leaning away
-- from the centre, gold at the tips.
local function summerPlumes(ui: Refs, still: boolean)
	local spacing = STAGE_SIZE.X / (PLUMES + 1)
	for index = 1, PLUMES do
		local spread = (index - (PLUMES + 1) / 2) / (PLUMES / 2)
		local height = 150 - math.abs(spread) * 60
		local rest = Vector2.new(index * spacing, STAGE_SIZE.Y * 0.55 - (1 - math.abs(spread)) * 120 + (index % 3) * 18)
		local start = if still then rest else Vector2.new(rest.X - spread * 60, STAGE_SIZE.Y + height / 2)
		local color = PLUME_COLORS[index % #PLUME_COLORS + 1]
		drift(ui, "Plume", Vector2.new(20, height), color, 0.15, start, rest, spread * 28, 0, PLUME_SECONDS)
	end
end

-- The Vermilion Bird's last summer: 18 ember points across two wide phoenix wings that fold shut toward the
-- centre as they fade; under ReduceMotion they rest folded and fade in place.
local function phoenixWings(ui: Refs, still: boolean)
	local heart = Vector2.new(STAGE_SIZE.X / 2, PLATE_TOP + 20)
	for _, side in { -1, 1 } do
		for index = 1, WING_POINTS do
			local frac = (index - 1) / (WING_POINTS - 1)
			local span = 120 + frac * 310
			local lift = 145 - math.abs(frac - 0.35) * 150
			local wide = Vector2.new(heart.X + side * span, heart.Y - lift)
			local folded = Vector2.new(heart.X + side * (28 + frac * 84), heart.Y - 68 + frac * 116)
			local wideAngle = side * (58 - frac * 34)
			local foldedAngle = side * (-14 - frac * 22)
			local start = if still then folded else wide
			local angle = if still then foldedAngle else wideAngle
			local spin = if still then 0 else foldedAngle - wideAngle
			local length = 76 - math.abs(frac - 0.4) * 34
			local color = WING_COLORS[index % #WING_COLORS + 1]
			drift(ui, "Wing", Vector2.new(16, length), color, 0.12, start, folded, angle, spin, WING_SECONDS)
		end
	end
end

-- The signature flourish of each act's final boss, played as the plate lands.
local FLOURISHES: { [string]: (ui: Refs, still: boolean) -> () } = {
	bai_wuchen = petalBurst,
	yan_wuying = leafDrift,
	matriarch_tang_ruo = poisonMist,
	matriarch_yin_furong = lotusBloom,
	sworn_blade_gu_canghai = sealTalismans,
	regent_long_zhenhai = nineBells,
	astronomer_ximen_guhe = craneWings,
	steward_gui_yuan = blackRoots,
	first_emperor_long_taizu = spiritMoney,
	azure_dragon_landlord = dragonCoil,
	vermilion_envoy_dan_zhu = emberFall,
	white_tiger_marshal_geng = standingBlades,
	black_tortoise_pillar_xuan_ming = settlingShell,
	lotus_auctioneer_hong_lian = raisedPaddles,
	judge_lu_of_the_lower_bench = fallingVerdicts,
	mother_wu_you = fallingDrops,
	lord_qin_guang = mirrorPane,
	judge_yin_furong = ruledPage,
	keeper_zhuan_lun = turningWheel,
	grand_secretary_cheng_gui = courtBanners,
	azure_dragon_at_high_water = risingTide,
	white_tiger_in_possession = clawRake,
	dan_zhu_holder_of_the_debt = summerPlumes,
	vermilion_bird_last_summer = phoenixWings,
}

-- Waits `duration` seconds, or less if the player taps to skip.
local function hold(duration: number)
	local start = os.clock()
	while not skipped and os.clock() - start < duration do
		task.wait()
	end
end

function BossEntrance.isPlaying(): boolean
	return playing
end

-- True when the boss has an entrance of its own (a hanzi epithet in the story data).
function BossEntrance.has(boss: StorylineConfig.Boss): boolean
	return boss.hanzi ~= nil
end

function BossEntrance.play(boss: StorylineConfig.Boss): boolean
	if playing or not boss.hanzi then
		return false
	end
	playing = true
	skipped = false
	local ui = refs or build()
	refs = ui
	rescale(ui)
	local still = CombatVFX.isReducedMotion()

	ui.hanzi.Text = boss.hanzi
	ui.name.Text = boss.name
	ui.title.Text = boss.title
	ui.sprite:ClearAllChildren()
	ui.flourish:ClearAllChildren()
	BossSprites.render(boss.id, ui.sprite, { flipX = true })
	ui.gui:SetAttribute("Boss", boss.id)
	ui.plate.GroupTransparency = 1
	ui.plateScale.Scale = if still then 1 else 1.6
	ui.gui.Enabled = true

	tween(ui.dim, SLAM_SECONDS, { BackgroundTransparency = DIM_TRANSPARENCY })
	tween(ui.plate, SLAM_SECONDS, { GroupTransparency = 0 })
	tween(ui.plateScale, SLAM_SECONDS, { Scale = 1 }, Enum.EasingStyle.Quad)
	hold(SLAM_SECONDS)
	if not skipped then
		-- The plate lands: CombatVFX.shake nudges the arena behind the dim and skips itself under reduced motion.
		CombatVFX.shake(CombatVFXConfig.Timing.SHAKE_BOSS_PIXELS)
		AudioConfig.cue("gong")
		local flourish = FLOURISHES[boss.id]
		if flourish then
			flourish(ui, still)
		end
		hold(HOLD_SECONDS)
	end

	tween(ui.dim, FADE_SECONDS, { BackgroundTransparency = 1 })
	tween(ui.plate, FADE_SECONDS, { GroupTransparency = 1 })
	task.wait(FADE_SECONDS)
	ui.gui.Enabled = false
	ui.sprite:ClearAllChildren()
	ui.flourish:ClearAllChildren()
	playing = false
	return skipped
end

-- The card before an act's last stage: the act's hanzi with the boss's epithet, on the same crimson
-- plaque, with no sprite. It cannot be skipped in its first second. Under reduced motion it fades in
-- at rest instead of slamming.
function BossEntrance.finaleCard(act: StorylineConfig.Act, boss: StorylineConfig.Boss): boolean
	if playing or not boss.hanzi then
		return false
	end
	playing = true
	local ui = refs or build()
	refs = ui
	rescale(ui)
	local still = CombatVFX.isReducedMotion()

	ui.hanzi.Text = `{act.glyph} · {boss.hanzi}`
	ui.name.Text = `Act {act.numeral} Finale`
	ui.title.Text = `{act.title} · {boss.name}, {boss.title}`
	ui.sprite:ClearAllChildren()
	ui.flourish:ClearAllChildren()
	ui.gui:SetAttribute("Boss", boss.id)
	ui.gui:SetAttribute("FinaleAct", act.number)
	ui.plate.GroupTransparency = 1
	ui.plateScale.Scale = if still then 1 else 1.6
	ui.gui.Enabled = true

	tween(ui.dim, SLAM_SECONDS, { BackgroundTransparency = DIM_TRANSPARENCY })
	tween(ui.plate, SLAM_SECONDS, { GroupTransparency = 0 })
	tween(ui.plateScale, SLAM_SECONDS, { Scale = 1 }, Enum.EasingStyle.Quad)
	task.wait(CARD_LOCK_SECONDS)
	skipped = false
	AudioConfig.cue("gong")
	hold(CARD_HOLD_SECONDS)

	tween(ui.dim, FADE_SECONDS, { BackgroundTransparency = 1 })
	tween(ui.plate, FADE_SECONDS, { GroupTransparency = 1 })
	task.wait(FADE_SECONDS)
	ui.gui.Enabled = false
	ui.gui:SetAttribute("FinaleAct", nil)
	playing = false
	return skipped
end

return BossEntrance
