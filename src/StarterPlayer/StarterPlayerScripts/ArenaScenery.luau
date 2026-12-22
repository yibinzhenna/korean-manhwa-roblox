--!strict
-- A static breach skyline behind the battle; only the boss vignette and pooled rewards animate.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
script.Parent:WaitForChild("CombatVFX")
local CombatVFX = require(script.Parent.CombatVFX)

local ArenaScenery = {}

ArenaScenery.PARTICLE_CAP = 40
local SPARKLES = 10
assert(SPARKLES <= ArenaScenery.PARTICLE_CAP, "scenery particle budget exceeded")
local P = CombatVFXConfig.Palette
local rgb = Color3.fromRGB

export type Theme = {
	kind: string,
	sky: ColorSequence,
	floor: ColorSequence,
	accent: Color3,
}

local DEFAULT_THEME: Theme = {
	kind = "default",
	sky = ColorSequence.new(rgb(139, 185, 227), rgb(213, 236, 251)),
	floor = ColorSequence.new(rgb(139, 176, 204), rgb(77, 111, 147)),
	accent = P.Cyan,
}

local WORLD_IDS = {
	"world_boxer",
	"world_lookism",
	"world_unordinary",
	"world_eleceed",
	"world_tbate",
	"world_orv",
	"world_sololeveling",
}

local WORLD_THEMES: { [string]: Theme } = {
	world_boxer = {
		kind = "ring",
		sky = ColorSequence.new(rgb(12, 10, 15), rgb(45, 30, 23)),
		floor = ColorSequence.new(rgb(115, 96, 76), rgb(47, 44, 48)),
		accent = rgb(255, 208, 133),
	},
	world_lookism = {
		kind = "street",
		sky = ColorSequence.new(rgb(7, 10, 32), rgb(34, 24, 66)),
		floor = ColorSequence.new(rgb(32, 44, 62), rgb(12, 18, 31)),
		accent = rgb(245, 66, 190),
	},
	world_unordinary = {
		kind = "campus",
		sky = ColorSequence.new(rgb(69, 55, 104), rgb(176, 115, 124)),
		floor = ColorSequence.new(rgb(80, 80, 101), rgb(40, 45, 62)),
		accent = rgb(244, 194, 102),
	},
	world_eleceed = {
		kind = "electric",
		sky = ColorSequence.new(rgb(16, 80, 168), rgb(49, 160, 218)),
		floor = ColorSequence.new(rgb(35, 86, 126), rgb(16, 37, 68)),
		accent = rgb(147, 239, 255),
	},
	world_tbate = {
		kind = "mana",
		sky = ColorSequence.new(rgb(43, 29, 86), rgb(26, 113, 119)),
		floor = ColorSequence.new(rgb(45, 86, 92), rgb(34, 29, 64)),
		accent = rgb(133, 245, 217),
	},
	world_orv = {
		kind = "stars",
		sky = ColorSequence.new(rgb(3, 5, 15), rgb(18, 25, 44)),
		floor = ColorSequence.new(rgb(58, 62, 72), rgb(19, 23, 35)),
		accent = rgb(189, 210, 255),
	},
	world_sololeveling = {
		kind = "shadow",
		sky = ColorSequence.new(rgb(3, 2, 12), rgb(27, 18, 61)),
		floor = ColorSequence.new(rgb(38, 36, 72), rgb(10, 12, 25)),
		accent = rgb(135, 92, 244),
	},
}

function ArenaScenery.worldIdForBattle(mode: string, storyline: boolean?, stage: number, stageName: string): string?
	if mode ~= "story" or storyline ~= true or stage < 1 or stage > 42 or stage % 1 ~= 0 then
		return nil
	end
	local code = string.match(stageName, "^W([1-7]) Act ")
	local order = math.ceil(stage / 6)
	if code == nil or tonumber(code) ~= order then
		return nil
	end
	return WORLD_IDS[order]
end

local function frame(parent: Instance, size: UDim2, position: UDim2, color: Color3?, z: number?): Frame
	local f = Instance.new("Frame")
	f.Size = size
	f.Position = position
	f.BorderSizePixel = 0
	if color then
		f.BackgroundColor3 = color
	else
		f.BackgroundTransparency = 1
	end
	f.ZIndex = z or 1
	f.Parent = parent
	return f
end

local function gradient(target: Instance, rotation: number, colors: ColorSequence?, alpha: NumberSequence?)
	local fill = Instance.new("UIGradient")
	fill.Rotation = rotation
	if colors then
		fill.Color = colors
	end
	if alpha then
		fill.Transparency = alpha
	end
	fill.Parent = target
end

local function stroke(target: Instance, color: Color3, thickness: number, transparency: number)
	local outline = Instance.new("UIStroke")
	outline.Color = color
	outline.Thickness = thickness
	outline.Transparency = transparency
	outline.Parent = target
end

local function buildSkyline(hall: Frame)
	local sky = frame(hall, UDim2.fromScale(1, 1), UDim2.new(), P.Paper)
	sky.Name = "BreachSky"
	sky.ClipsDescendants = true
	gradient(sky, 90, DEFAULT_THEME.sky)

	local gate = frame(sky, UDim2.fromScale(0.28, 0.85), UDim2.fromScale(0.36, 0.08), rgb(64, 105, 145), 2)
	gate.Name = "BreachGate"
	gradient(gate, 30, ColorSequence.new(rgb(77, 127, 171), rgb(34, 71, 110)))
	stroke(gate, rgb(189, 232, 252), 2, 0.25)
	local aperture = frame(gate, UDim2.fromScale(0.73, 0.78), UDim2.fromScale(0.135, 0.11), P.Cyan, 2)
	gradient(aperture, 90, ColorSequence.new(rgb(151, 214, 243), rgb(65, 119, 170)))
	stroke(aperture, P.Paper, 1.5, 0.5)
	for _, x in { 0.08, 0.91 } do
		local lamp = frame(gate, UDim2.new(0, 2, 0.46, 0), UDim2.fromScale(x, 0.29), P.Cyan, 2)
		lamp.BackgroundTransparency = 0.35
	end

	for _, base in { 0, 0.66 } do
		for index, height in { 0.26, 0.58, 0.36, 0.48, 0.22 } do
			local x = base + (index - 1) * 0.069
			local block =
				frame(sky, UDim2.fromScale(0.077, height), UDim2.fromScale(x, 1 - height), rgb(61, 94, 131), 3)
			for row = 1, 3 do
				local window = frame(block, UDim2.new(0.6, 0, 0, 2), UDim2.fromScale(0.2, row / 4), P.Cyan, 3)
				window.BackgroundTransparency = 0.72
			end
		end
	end
	frame(hall, UDim2.new(1, 0, 0, 4), UDim2.new(0, 0, 1, -4), rgb(52, 84, 117), 3)
end

local function buildFloor(root: Instance, wallHeight: number)
	local floor = frame(root, UDim2.fromScale(1, 1 - wallHeight), UDim2.fromScale(0, wallHeight), P.Paper)
	floor.Name = "Floor"
	floor.ClipsDescendants = true
	gradient(floor, 90, DEFAULT_THEME.floor)
	for row = 1, 5 do
		local y = (row / 5) ^ 1.7 * 0.94
		local join = frame(floor, UDim2.new(1, 0, 0, 2), UDim2.fromScale(0, y), P.Ink, 2)
		join.BackgroundTransparency = 0.74
	end
	for _, x in { 0.1, 0.24, 0.5, 0.76, 0.9 } do
		local lane = frame(floor, UDim2.new(0, 2, 1.15, 0), UDim2.fromScale(x, 0.5), P.Paper, 2)
		lane.AnchorPoint = Vector2.new(0.5, 0.5)
		lane.Rotation = (0.5 - x) * 82
		lane.BackgroundTransparency = if x == 0.5 then 0.78 else 0.9
	end
end

-- All props are static and stay below the field (5) and banners (7).
local function buildTheme(sky: Frame, floor: Frame, theme: Theme)
	local function prop(
		parent: Frame,
		x: number,
		y: number,
		w: number,
		h: number,
		color: Color3,
		alpha: number,
		rotation: number?
	): Frame
		local part = frame(parent, UDim2.fromScale(w, h), UDim2.fromScale(x, y), color, 2)
		part.BackgroundTransparency = alpha
		part.Rotation = rotation or 0
		return part
	end
	local dark = rgb(10, 14, 28)
	local accent = theme.accent
	if theme.kind == "ring" then
		for _, x in { 0.05, 0.78 } do
			local light = prop(sky, x, -0.1, 0.17, 1.1, accent, 0.65, if x < 0.5 then -18 else 18)
			gradient(light, 90, ColorSequence.new(accent, P.Paper), NumberSequence.new(0.3, 1))
		end
		for index = 1, 10 do
			prop(sky, (index - 1) / 10, 0.79, 0.085, 0.21, dark, 0.1)
		end
		for index = 1, 3 do
			prop(floor, 0, index * 0.045, 1, 0.009, rgb(222, 66, 66), 0.22)
			prop(floor, 0, 0.84 + index * 0.045, 1, 0.009, rgb(64, 136, 242), 0.22)
		end
	elseif theme.kind == "street" then
		for index = 1, 6 do
			local x = (index - 1) * 0.18
			prop(sky, x, 0.52 + (index % 2) * 0.12, 0.16, 0.48, dark, 0.08)
			local neon = if index % 2 == 0 then P.Cyan else accent
			prop(sky, x + 0.025, 0.58 + (index % 2) * 0.12, 0.08, 0.035, neon, 0.22)
			prop(floor, x + 0.025, 0.04, 0.06, 0.18, neon, 0.9)
		end
	elseif theme.kind == "campus" then
		prop(sky, 0.2, 0.43, 0.6, 0.57, dark, 0.14)
		prop(sky, 0.16, 0.4, 0.68, 0.04, dark, 0.1)
		for index = 1, 7 do
			prop(sky, 0.23 + (index - 1) * 0.08, 0.53, 0.035, 0.12, accent, 0.65)
		end
		for _, x in { 0.07, 0.88 } do
			local aura = prop(sky, x, 0.14, 0.05, 0.86, accent, 0.6)
			gradient(aura, 90, nil, NumberSequence.new(1, 0.2))
		end
	elseif theme.kind == "electric" then
		for index = 1, 8 do
			prop(sky, (index - 1) * 0.14, 0.12 + (index % 3) * 0.17, 0.2, 0.006, accent, 0.65, -24)
		end
		for _, x in { 0.08, 0.88 } do
			for index = 1, 4 do
				prop(
					sky,
					x + (index % 2) * 0.025,
					index * 0.18,
					0.012,
					0.22,
					accent,
					0.35,
					if index % 2 == 0 then 28 else -28
				)
			end
		end
	elseif theme.kind == "mana" then
		for index, x in { 0.08, 0.2, 0.77, 0.89 } do
			prop(sky, x, 0.22 + (index % 2) * 0.15, 0.035, 0.28, accent, 0.4, 10)
			local orb = prop(sky, x - 0.015, 0.14 + (index % 2) * 0.15, 0.065, 0.06, accent, 0.68, 45)
			gradient(orb, 90, nil, NumberSequence.new(0.4, 1))
		end
	elseif theme.kind == "stars" then
		prop(sky, 0.3, 0.44, 0.4, 0.56, dark, 0)
		prop(sky, 0.33, 0.48, 0.34, 0.52, rgb(3, 4, 10), 0)
		prop(sky, 0, 0.91, 1, 0.04, accent, 0.65)
		for index = 1, 12 do
			local star = frame(
				sky,
				UDim2.fromOffset(2, 2),
				UDim2.fromScale((index * 0.137) % 1, (index * 0.173) % 0.4),
				accent,
				3
			)
			star.BackgroundTransparency = 0.2
		end
		for _, x in { 0.1, 0.87 } do
			prop(sky, x, 0.25, 0.002, 0.55, accent, 0.65)
			for index = 1, 3 do
				prop(sky, x - 0.003, 0.25 + (index - 1) * 0.27, 0.008, 0.012, accent, 0.1)
			end
		end
	elseif theme.kind == "shadow" then
		prop(sky, 0.32, 0.17, 0.36, 0.83, accent, 0.65)
		prop(sky, 0.35, 0.23, 0.3, 0.77, dark, 0)
		prop(sky, 0.39, 0.1, 0.22, 0.18, dark, 0, 45)
		for index, x in { 0.06, 0.14, 0.23, 0.75, 0.84, 0.92 } do
			local shard = prop(sky, x, 0.65 + (index % 2) * 0.1, 0.035, 0.28, accent, 0.3, if x < 0.5 then -18 else 18)
			gradient(shard, 90, ColorSequence.new(P.Cyan, accent), NumberSequence.new(0.1, 0.8))
		end
	end
end

export type Scenery = {
	setWorld: (worldId: string?) -> (),
	setBossWave: (boss: boolean) -> (),
	sparkle: (position: UDim2) -> (),
}

-- `wallHeight` is the skyline's share of the screen.
function ArenaScenery.build(root: Instance, wallHeight: number): Scenery
	buildFloor(root, wallHeight)

	local hall = frame(root, UDim2.fromScale(1, wallHeight), UDim2.new(), nil)
	hall.Name = "PalaceWall"
	buildSkyline(hall)

	local sky = hall:FindFirstChild("BreachSky") :: Frame
	local floor = root:FindFirstChild("Floor") :: Frame
	local skyGradient = sky:FindFirstChildOfClass("UIGradient") :: UIGradient
	local floorGradient = floor:FindFirstChildOfClass("UIGradient") :: UIGradient
	local originalProps: { Frame } = {}
	for _, parent in { sky, floor } do
		for _, child in parent:GetChildren() do
			if child:IsA("Frame") then
				table.insert(originalProps, child)
			end
		end
	end
	local activeWorld: string? = nil
	local themeContainers: { Frame } = {}

	-- Ink closing in from the screen edges while a boss is on the field.
	local vignette = frame(root, UDim2.fromScale(1, 1), UDim2.new(), nil, 7)
	vignette.Name = "BossVignette"
	local edges: { Frame } = {}
	local function edge(size: UDim2, position: UDim2, rotation: number, alpha: NumberSequence)
		local side = frame(vignette, size, position, P.Ink, 7)
		side.BackgroundTransparency = 1
		gradient(side, rotation, nil, alpha)
		table.insert(edges, side)
	end
	edge(UDim2.fromScale(0.2, 1), UDim2.new(), 0, NumberSequence.new(0, 1))
	edge(UDim2.fromScale(0.2, 1), UDim2.fromScale(0.8, 0), 0, NumberSequence.new(1, 0))
	edge(UDim2.fromScale(1, 0.2), UDim2.new(), 90, NumberSequence.new(0, 1))
	edge(UDim2.fromScale(1, 0.2), UDim2.fromScale(0, 0.8), 90, NumberSequence.new(1, 0))
	local bossShown = false

	-- Pooled cyan shards for level-ups.
	local sparkleLayer = frame(root, UDim2.fromScale(1, 1), UDim2.new(), nil, 44)
	sparkleLayer.Name = "Sparkles"
	local motes: { Frame } = {}
	for _ = 1, SPARKLES do
		local mote = frame(sparkleLayer, UDim2.fromOffset(8, 8), UDim2.new(), P.Cyan, 44)
		mote.AnchorPoint = Vector2.new(0.5, 0.5)
		mote.Rotation = 45
		mote.Visible = false
		table.insert(motes, mote)
	end
	local burst = TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local sparkleToken = 0

	return {
		setWorld = function(worldId: string?)
			local nextWorld = if worldId and WORLD_THEMES[worldId] then worldId else nil
			if nextWorld == activeWorld then
				return
			end
			activeWorld = nextWorld
			for _, container in themeContainers do
				container:Destroy()
			end
			table.clear(themeContainers)
			local theme = if nextWorld then WORLD_THEMES[nextWorld] else DEFAULT_THEME
			skyGradient.Color = theme.sky
			floorGradient.Color = theme.floor
			for _, original in originalProps do
				original.Visible = nextWorld == nil
			end
			if nextWorld then
				local skyProps = frame(sky, UDim2.fromScale(1, 1), UDim2.new(), nil, 2)
				skyProps.Name = "WorldThemeSky"
				local floorProps = frame(floor, UDim2.fromScale(1, 1), UDim2.new(), nil, 2)
				floorProps.Name = "WorldThemeFloor"
				table.insert(themeContainers, skyProps)
				table.insert(themeContainers, floorProps)
				buildTheme(skyProps, floorProps, theme)
			end
		end,
		setBossWave = function(boss: boolean)
			if boss == bossShown then
				return
			end
			bossShown = boss
			for _, side in edges do
				TweenService:Create(
					side,
					TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
					{ BackgroundTransparency = if boss then 0.35 else 1 }
				):Play()
			end
		end,
		sparkle = function(position: UDim2)
			local still = CombatVFX.isReducedMotion()
			sparkleToken += 1
			local token = sparkleToken
			for index, mote in motes do
				if still and index > 1 then
					mote.Visible = false
					continue
				end
				local angle = index / SPARKLES * math.pi * 2
				local reach = 46 + (index % 3) * 22
				mote.Position = position
				mote.Size = UDim2.fromOffset(9, 9)
				mote.BackgroundTransparency = 0
				mote.Visible = true
				local goals: { [string]: any } = { BackgroundTransparency = 1 }
				if not still then
					goals.Position = position + UDim2.fromOffset(math.cos(angle) * reach, math.sin(angle) * reach - 24)
					goals.Size = UDim2.fromOffset(2, 2)
				end
				TweenService:Create(mote, burst, goals):Play()
			end
			task.delay(0.95, function()
				if token == sparkleToken then
					for _, mote in motes do
						mote.Visible = false
					end
				end
			end)
		end,
	}
end

return ArenaScenery
