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
	gradient(sky, 90, ColorSequence.new(rgb(19, 24, 46), rgb(83, 122, 159)))

	local gate = frame(sky, UDim2.fromScale(0.28, 0.85), UDim2.fromScale(0.36, 0.08), rgb(24, 38, 65), 2)
	gate.Name = "BreachGate"
	gradient(gate, 30, ColorSequence.new(rgb(32, 49, 82), rgb(23, 29, 50)))
	stroke(gate, P.Cyan, 2, 0.35)
	local aperture = frame(gate, UDim2.fromScale(0.73, 0.78), UDim2.fromScale(0.135, 0.11), P.Cyan, 2)
	gradient(aperture, 90, ColorSequence.new(rgb(83, 196, 240), rgb(27, 55, 89)))
	stroke(aperture, P.Paper, 1.5, 0.5)
	for _, x in { 0.08, 0.91 } do
		local lamp = frame(gate, UDim2.new(0, 2, 0.46, 0), UDim2.fromScale(x, 0.29), P.Cyan, 2)
		lamp.BackgroundTransparency = 0.35
	end

	for _, base in { 0, 0.66 } do
		for index, height in { 0.26, 0.58, 0.36, 0.48, 0.22 } do
			local x = base + (index - 1) * 0.069
			local block = frame(sky, UDim2.fromScale(0.077, height), UDim2.fromScale(x, 1 - height), P.Ink, 3)
			for row = 1, 3 do
				local window = frame(block, UDim2.new(0.6, 0, 0, 2), UDim2.fromScale(0.2, row / 4), P.Cyan, 3)
				window.BackgroundTransparency = 0.72
			end
		end
	end
	frame(hall, UDim2.new(1, 0, 0, 6), UDim2.new(0, 0, 1, -6), P.Ink, 3)
end

local function buildFloor(root: Instance, wallHeight: number)
	local floor = frame(root, UDim2.fromScale(1, 1 - wallHeight), UDim2.fromScale(0, wallHeight), P.Paper)
	floor.Name = "Floor"
	floor.ClipsDescendants = true
	gradient(floor, 90, ColorSequence.new(rgb(87, 114, 146), rgb(39, 53, 76)))
	for row = 1, 5 do
		local y = (row / 5) ^ 1.7 * 0.94
		local join = frame(floor, UDim2.new(1, 0, 0, 2), UDim2.fromScale(0, y), P.Ink, 2)
		join.BackgroundTransparency = 0.5
	end
	for _, x in { 0.1, 0.24, 0.5, 0.76, 0.9 } do
		local lane = frame(floor, UDim2.new(0, 2, 1.15, 0), UDim2.fromScale(x, 0.5), P.Paper, 2)
		lane.AnchorPoint = Vector2.new(0.5, 0.5)
		lane.Rotation = (0.5 - x) * 82
		lane.BackgroundTransparency = if x == 0.5 then 0.78 else 0.9
	end
end

export type Scenery = {
	setBossWave: (boss: boolean) -> (),
	sparkle: (position: UDim2) -> (),
}

-- `wallHeight` is the skyline's share of the screen.
function ArenaScenery.build(root: Instance, wallHeight: number): Scenery
	buildFloor(root, wallHeight)

	local hall = frame(root, UDim2.fromScale(1, wallHeight), UDim2.new(), nil)
	hall.Name = "PalaceWall"
	buildSkyline(hall)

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
