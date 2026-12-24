--!strict
-- Static lighting behind the battle. Only the boss vignette and pooled rewards animate.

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
	sky: ColorSequence,
	floor: ColorSequence,
	accent: Color3,
}

local DEFAULT_THEME: Theme = {
	sky = ColorSequence.new(rgb(12, 22, 49), rgb(91, 145, 198)),
	floor = ColorSequence.new(rgb(104, 146, 185), rgb(33, 51, 78)),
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
		sky = ColorSequence.new(rgb(12, 10, 15), rgb(45, 30, 23)),
		floor = ColorSequence.new(rgb(115, 96, 76), rgb(47, 44, 48)),
		accent = rgb(255, 208, 133),
	},
	world_lookism = {
		sky = ColorSequence.new(rgb(7, 10, 32), rgb(34, 24, 66)),
		floor = ColorSequence.new(rgb(32, 44, 62), rgb(12, 18, 31)),
		accent = rgb(245, 66, 190),
	},
	world_unordinary = {
		sky = ColorSequence.new(rgb(69, 55, 104), rgb(176, 115, 124)),
		floor = ColorSequence.new(rgb(80, 80, 101), rgb(40, 45, 62)),
		accent = rgb(244, 194, 102),
	},
	world_eleceed = {
		sky = ColorSequence.new(rgb(12, 23, 53), rgb(33, 74, 126)),
		floor = ColorSequence.new(rgb(35, 86, 126), rgb(16, 37, 68)),
		accent = rgb(147, 239, 255),
	},
	world_tbate = {
		sky = ColorSequence.new(rgb(43, 29, 86), rgb(26, 113, 119)),
		floor = ColorSequence.new(rgb(45, 86, 92), rgb(34, 29, 64)),
		accent = rgb(133, 245, 217),
	},
	world_orv = {
		sky = ColorSequence.new(rgb(3, 5, 15), rgb(18, 25, 44)),
		floor = ColorSequence.new(rgb(58, 62, 72), rgb(19, 23, 35)),
		accent = rgb(189, 210, 255),
	},
	world_sololeveling = {
		sky = ColorSequence.new(rgb(3, 2, 12), rgb(27, 18, 61)),
		floor = ColorSequence.new(rgb(38, 36, 72), rgb(10, 12, 25)),
		accent = rgb(135, 92, 244),
	},
}

function ArenaScenery.worldIdForBattle(
	mode: string,
	storyline: boolean?,
	stage: number,
	stageName: string,
	farmWorldId: string?
): string?
	if mode == "idle" or (mode == "story" and storyline ~= true) then
		return if farmWorldId and WORLD_THEMES[farmWorldId] then farmWorldId else nil
	end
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

local function gradient(target: Instance, rotation: number, colors: ColorSequence?, alpha: NumberSequence?): UIGradient
	local fill = Instance.new("UIGradient")
	fill.Rotation = rotation
	if colors then
		fill.Color = colors
	end
	if alpha then
		fill.Transparency = alpha
	end
	fill.Parent = target
	return fill
end

local function edgeShade(edgeAlpha: number): NumberSequence
	return NumberSequence.new({
		NumberSequenceKeypoint.new(0, edgeAlpha),
		NumberSequenceKeypoint.new(0.25, 1),
		NumberSequenceKeypoint.new(0.75, 1),
		NumberSequenceKeypoint.new(1, edgeAlpha),
	})
end

export type Scenery = {
	setWorld: (worldId: string?) -> (),
	setBossWave: (boss: boolean) -> (),
	sparkle: (position: UDim2) -> (),
}

-- `wallHeight` is the sky's share of the screen.
function ArenaScenery.build(root: Instance, wallHeight: number): Scenery
	local activeWorld: string? = nil
	local hall = frame(root, UDim2.fromScale(1, wallHeight), UDim2.new(), nil)
	hall.Name = "PalaceWall"
	local sky = frame(hall, UDim2.fromScale(1, 1), UDim2.new(), P.Paper)
	sky.Name = "BreachSky"
	local skyGradient = gradient(sky, 90, DEFAULT_THEME.sky)

	local floor = frame(root, UDim2.fromScale(1, 1 - wallHeight), UDim2.fromScale(0, wallHeight), P.Paper)
	floor.Name = "Floor"
	local floorGradient = gradient(floor, 90, DEFAULT_THEME.floor)

	local wash = frame(sky, UDim2.fromScale(1, 1), UDim2.new(), DEFAULT_THEME.accent, 2)
	wash.Name = "SkyWash"
	gradient(
		wash,
		75,
		nil,
		NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.45, 0.96),
			NumberSequenceKeypoint.new(0.78, 0.80),
			NumberSequenceKeypoint.new(1, 0.96),
		})
	)
	local horizonLight = frame(sky, UDim2.fromScale(1, 0.22), UDim2.fromScale(0, 0.78), DEFAULT_THEME.accent, 3)
	horizonLight.Name = "HorizonLight"
	gradient(horizonLight, 90, nil, NumberSequence.new(1, 0.65))

	local floorLight = frame(floor, UDim2.fromScale(1, 0.5), UDim2.new(), DEFAULT_THEME.accent, 2)
	floorLight.Name = "FloorLight"
	gradient(floorLight, 90, nil, NumberSequence.new(0.84, 1))

	local rim = frame(floor, UDim2.new(1, 0, 0, 2), UDim2.new(), DEFAULT_THEME.accent, 3)
	rim.Name = "GroundSeparation"
	gradient(
		rim,
		0,
		nil,
		NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.72),
			NumberSequenceKeypoint.new(0.5, 0.16),
			NumberSequenceKeypoint.new(1, 0.72),
		})
	)

	local atmosphere = frame(root, UDim2.fromScale(1, 1), UDim2.new(), P.Ink, 4)
	atmosphere.Name = "AtmosphericVignette"
	gradient(atmosphere, 0, nil, edgeShade(0.54))
	local verticalShade = frame(atmosphere, UDim2.fromScale(1, 1), UDim2.new(), P.Ink, 4)
	gradient(verticalShade, 90, nil, edgeShade(0.78))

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
	local bossFade = TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
	local bossTweens: { [Frame]: Tween } = {}
	local moteTweens: { [Frame]: Tween } = {}
	local hideMotes: thread? = nil

	local function clearTweens(tweens: { [Frame]: Tween })
		for _, tween in tweens do
			tween:Cancel()
			tween:Destroy()
		end
		table.clear(tweens)
	end

	local function clearBurst()
		if hideMotes then
			task.cancel(hideMotes)
			hideMotes = nil
		end
		clearTweens(moteTweens)
	end

	sparkleLayer.Destroying:Connect(clearBurst)
	vignette.Destroying:Connect(function()
		clearTweens(bossTweens)
	end)

	return {
		setWorld = function(worldId: string?)
			local nextWorld = if worldId and WORLD_THEMES[worldId] then worldId else nil
			if nextWorld == activeWorld then
				return
			end
			activeWorld = nextWorld
			local theme = if nextWorld then WORLD_THEMES[nextWorld] else DEFAULT_THEME
			skyGradient.Color = theme.sky
			floorGradient.Color = theme.floor
			wash.BackgroundColor3 = theme.accent
			horizonLight.BackgroundColor3 = theme.accent
			floorLight.BackgroundColor3 = theme.accent
			rim.BackgroundColor3 = theme.accent
		end,
		setBossWave = function(boss: boolean)
			if boss == bossShown then
				return
			end
			bossShown = boss
			clearTweens(bossTweens)
			for _, side in edges do
				local tween = TweenService:Create(side, bossFade, { BackgroundTransparency = if boss then 0.35 else 1 })
				bossTweens[side] = tween
				tween:Play()
			end
		end,
		sparkle = function(position: UDim2)
			local still = CombatVFX.isReducedMotion()
			clearBurst()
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
				local tween = TweenService:Create(mote, burst, goals)
				moteTweens[mote] = tween
				tween:Play()
			end
			hideMotes = task.delay(0.95, function()
				hideMotes = nil
				clearTweens(moteTweens)
				for _, mote in motes do
					mote.Visible = false
				end
			end)
		end,
	}
end

return ArenaScenery
