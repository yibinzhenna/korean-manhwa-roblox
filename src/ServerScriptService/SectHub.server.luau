--!strict
--[[
	SectHub: raises the walkable 華山 Azure Peak Sect courtyard at server start (see Shared/SectHubConfig).

	Anchored Parts and WedgeParts only, no meshes or asset ids: a white-stone terraced plaza on a cliff, a
	hall / pavilion / gate / stele per station with crimson pillars and upturned jade roofs, a lantern line,
	a bell tower, a pine and plum grove, and a sea of clouds below the south edge. Each station gets a
	hanging plaque and a ProximityPrompt; the client opens the panel (SectHubUI). The server owns nothing
	else: no remotes, nothing saved.

	Avatars spawn here now (this replaces DisableAvatar). They cannot jump, and an unseen wall rings the
	plaza, so nobody can leave the cliff.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterPlayer = game:GetService("StarterPlayer")
local Workspace = game:GetService("Workspace")

local SectHubConfig = require(ReplicatedStorage.Shared.SectHubConfig)
local UITheme = require(ReplicatedStorage.Shared.UITheme)

local Colors = UITheme.Colors
local rgb = Color3.fromRGB

local STONE = rgb(226, 221, 208)
local STONE_SHADE = rgb(198, 192, 178)
local ROCK = rgb(74, 76, 84)
local LACQUER = rgb(132, 34, 30)
local ROSEWOOD = rgb(66, 32, 26)
local JADE_TILE = rgb(46, 104, 88)
local JADE_TILE_DARK = rgb(34, 82, 70)
local GOLD = rgb(204, 166, 84)
local BRONZE = rgb(120, 92, 52)
local PINE = rgb(38, 74, 56)
local PLUM = rgb(206, 150, 160)
local CLOUD = rgb(240, 238, 234)
local LANTERN = rgb(255, 196, 132)
local SMOKE = "rbxasset://textures/particles/smoke_main.dds"

local PLAZA = SectHubConfig.PLAZA
local HALF_X, HALF_Z = PLAZA.X / 2, PLAZA.Z / 2

local folder = Instance.new("Folder")
folder.Name = SectHubConfig.FOLDER

-- Part helpers ----------------------------------------------------------------------------------------

type Look = { material: Enum.Material?, collide: boolean?, transparency: number?, shape: Enum.PartType? }

local function place(part: BasePart, name: string, size: Vector3, cframe: CFrame, color: Color3, look: Look?)
	local options: Look = look or {}
	part.Name = name
	part.Anchored = true
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = options.material or Enum.Material.SmoothPlastic
	part.CanCollide = options.collide ~= false
	part.CanTouch = false
	part.Transparency = options.transparency or 0
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = folder
end

local function block(name: string, size: Vector3, cframe: CFrame, color: Color3, look: Look?): Part
	local part = Instance.new("Part")
	if look and look.shape then
		part.Shape = look.shape
	end
	place(part, name, size, cframe, color, look)
	return part
end

-- A WedgePart rises toward its +Z face.
local function wedge(name: string, size: Vector3, cframe: CFrame, color: Color3, look: Look?)
	place(Instance.new("WedgePart"), name, size, cframe, color, look)
end

-- An upright cylinder (a Cylinder's axis is X, so it is stood on end).
local function column(name: string, height: number, diameter: number, at: CFrame, color: Color3, look: Look?): Part
	local options: Look = if look then table.clone(look) else {}
	options.shape = Enum.PartType.Cylinder
	return block(name, Vector3.new(height, diameter, diameter), at * CFrame.Angles(0, 0, math.rad(90)), color, options)
end

local DECOR: Look = { collide = false }
local TILE: Look = { material = Enum.Material.Slate, collide = false }
local GILT: Look = { material = Enum.Material.Metal, collide = false }
local WOOD: Look = { material = Enum.Material.Wood }
local MARBLE: Look = { material = Enum.Material.Marble }

-- One tier of an upturned roof centred on `origin` (ridge along X): two jade slopes over a wide eave, a gold
-- ridge with end ornaments, and four corner tips that sweep up and outward.
local function roof(origin: CFrame, width: number, depth: number, rise: number)
	block("Eave", Vector3.new(width + 3, 0.6, depth + 3), origin * CFrame.new(0, 0.3, 0), JADE_TILE_DARK, TILE)
	for _, turn in { 0, 180 } do
		wedge(
			"RoofSlope",
			Vector3.new(width, rise, depth / 2),
			origin * CFrame.Angles(0, math.rad(turn), 0) * CFrame.new(0, 0.6 + rise / 2, -depth / 4),
			JADE_TILE,
			TILE
		)
	end
	block("Ridge", Vector3.new(width + 1, 0.8, 1.2), origin * CFrame.new(0, 0.6 + rise + 0.2, 0), GOLD, GILT)
	for _, side in { -1, 1 } do
		block(
			"RidgeEnd",
			Vector3.new(1.4, 2.2, 1.6),
			origin * CFrame.new(side * (width / 2 + 0.4), rise + 1.3, 0),
			GOLD,
			GILT
		)
		for _, front in { -1, 1 } do
			wedge(
				"EaveTip",
				Vector3.new(2.4, 2.2, 5),
				origin
					* CFrame.new(side * (width / 2 + 3.6), 1.4, front * (depth / 2 + 0.2))
					* CFrame.Angles(0, math.rad(side * 90), 0),
				JADE_TILE_DARK,
				TILE
			)
		end
	end
end

local function lantern(at: CFrame, lit: boolean)
	block("LanternCap", Vector3.new(1.6, 0.3, 1.6), at * CFrame.new(0, 1.05, 0), ROSEWOOD, DECOR)
	local glow =
		block("Lantern", Vector3.new(1.3, 1.8, 1.3), at, LANTERN, { material = Enum.Material.Fabric, collide = false })
	if lit then
		local light = Instance.new("PointLight")
		light.Color = LANTERN
		light.Brightness = 0.9
		light.Range = 18
		light.Shadows = false
		light.Parent = glow
	end
end

-- Stations ----------------------------------------------------------------------------------------------

-- Hanging plaque: a lacquer board with gold trim under the eave, and its text on a BillboardGui so the
-- hanzi keeps its pixel size from across the courtyard.
local function plaque(station: SectHubConfig.Station, at: CFrame)
	block("PlaqueTrim", Vector3.new(11.6, 5.6, 0.3), at * CFrame.new(0, 0, -0.1), GOLD, GILT)
	local board = block("Plaque", Vector3.new(11, 5, 0.4), at, LACQUER, DECOR)
	local size = SectHubConfig.PLAQUE_SIZE
	local gui = Instance.new("BillboardGui")
	gui.Name = "PlaqueGui"
	gui.Size = UDim2.fromOffset(size.X, size.Y)
	gui.MaxDistance = SectHubConfig.PLAQUE_MAX_DISTANCE
	gui.LightInfluence = 0
	gui.ResetOnSpawn = false
	local face = Instance.new("Frame")
	face.Name = "Face"
	face.Size = UDim2.new(1, -6, 1, -6)
	face.Position = UDim2.fromOffset(3, 3)
	face.BackgroundColor3 = Colors.Cinnabar
	face.BorderSizePixel = 0
	face.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = face
	local trim = Instance.new("UIStroke")
	trim.Color = Colors.Gold
	trim.Thickness = 3
	trim.Parent = face
	local hanzi = Instance.new("TextLabel")
	hanzi.Name = "Hanzi"
	hanzi.Size = UDim2.new(1, 0, 0, 52)
	hanzi.Position = UDim2.fromOffset(0, 6)
	hanzi.BackgroundTransparency = 1
	hanzi.Text = station.hanzi
	hanzi.Parent = face
	UITheme.applyHanzi(hanzi, SectHubConfig.PLAQUE_HANZI_SIZE)
	local english = Instance.new("TextLabel")
	english.Name = "English"
	english.Size = UDim2.new(1, 0, 0, 24)
	english.Position = UDim2.new(0, 0, 1, -30)
	english.BackgroundTransparency = 1
	english.Text = station.english
	english.TextSize = SectHubConfig.PLAQUE_ENGLISH_SIZE
	english.FontFace = UITheme.Faces.Title
	english.TextColor3 = UITheme.textOn("dark", "accent")
	english.Parent = face
	local ink = Instance.new("UIStroke")
	ink.Color = Colors.InkStroke
	ink.Thickness = 2
	ink.Parent = english
	gui.Adornee = board
	gui.Parent = board
end

local function prompt(station: SectHubConfig.Station, at: CFrame)
	local anchor = block("Prompt", Vector3.new(2, 2, 2), at, STONE, { collide = false, transparency = 1 })
	anchor.CanQuery = false
	local proximity = Instance.new("ProximityPrompt")
	proximity.Name = "Open"
	proximity.ActionText = "Enter"
	proximity.ObjectText = station.english
	proximity.HoldDuration = 0
	proximity.MaxActivationDistance = SectHubConfig.PROMPT_DISTANCE
	proximity.RequiresLineOfSight = false
	proximity:SetAttribute(SectHubConfig.STATION_ATTRIBUTE, station.id)
	proximity.Parent = anchor
end

-- A hall on a stone plinth, open to the front: pillars, a back wall, lintel and `tiers` roofs.
local function hall(station: SectHubConfig.Station, origin: CFrame, tiers: number)
	local width, depth = station.size.X, station.size.Z
	local height = 13
	block("Plinth", Vector3.new(width + 6, 1.6, depth + 6), origin * CFrame.new(0, 0.8, 0), STONE, MARBLE)
	block("Step", Vector3.new(width * 0.5, 0.8, 4), origin * CFrame.new(0, 0.4, depth / 2 + 4.5), STONE_SHADE, MARBLE)
	local columns = if tiers > 1 then 6 else 4
	for index = 0, columns - 1 do
		local x = -width / 2 + index * (width / (columns - 1))
		for _, z in { depth / 2, -depth / 2 } do
			column("Pillar", height, 1.8, origin * CFrame.new(x, 1.6 + height / 2, z), LACQUER)
		end
	end
	block(
		"BackWall",
		Vector3.new(width, height, 1),
		origin * CFrame.new(0, 1.6 + height / 2, -depth / 2 + 1),
		STONE_SHADE
	)
	block(
		"Lintel",
		Vector3.new(width + 2, 1.6, depth + 2),
		origin * CFrame.new(0, 1.6 + height + 0.8, 0),
		ROSEWOOD,
		WOOD
	)
	block(
		"LintelTrim",
		Vector3.new(width + 2.4, 0.4, 0.4),
		origin * CFrame.new(0, 1.6 + height, depth / 2 + 1),
		GOLD,
		GILT
	)
	local top = origin * CFrame.new(0, 1.6 + height + 1.6, 0)
	local span, reach = width + 6, depth + 8
	for tier = 1, tiers do
		roof(top, span, reach, if tier == tiers then 7 else 4)
		if tier < tiers then
			block("Attic", Vector3.new(span * 0.62, 4, reach * 0.55), top * CFrame.new(0, 6, 0), LACQUER)
			top *= CFrame.new(0, 8, 0)
			span, reach = span * 0.7, reach * 0.7
		end
	end
	plaque(station, origin * CFrame.new(0, 1.6 + height - 2.2, depth / 2 + 1.4))
	prompt(station, origin * CFrame.new(0, 3, depth / 2 + 8))
end

-- A three-bay paifang: four pillars, three beams, a small roof over each bay.
local function gate(station: SectHubConfig.Station, origin: CFrame)
	local width = station.size.X
	for index, x in { -width / 2, -width / 6, width / 6, width / 2 } do
		local tall = if index == 2 or index == 3 then 16 else 12
		block("GateFoot", Vector3.new(3, 1.4, 3), origin * CFrame.new(x, 0.7, 0), STONE, MARBLE)
		column("GatePillar", tall, 1.6, origin * CFrame.new(x, 1.4 + tall / 2, 0), LACQUER)
	end
	for _, bay in { { 0, 17.4, width / 3 }, { -width / 3, 13.4, width / 3 }, { width / 3, 13.4, width / 3 } } do
		local x, y, span = bay[1], bay[2], bay[3]
		block("GateBeam", Vector3.new(span + 2, 1.4, 1.6), origin * CFrame.new(x, y - 0.7, 0), ROSEWOOD, WOOD)
		roof(origin * CFrame.new(x, y, 0), span, 5, 2)
	end
	plaque(station, origin * CFrame.new(0, 13.4, 1.2))
	prompt(station, origin * CFrame.new(0, 3, 0))
end

-- A carved stele on a stone tortoise, under a small cap.
local function stele(station: SectHubConfig.Station, origin: CFrame)
	block(
		"SteleBase",
		Vector3.new(station.size.X, 2, station.size.Z),
		origin * CFrame.new(0, 1, 0),
		STONE_SHADE,
		MARBLE
	)
	block("SteleHead", Vector3.new(3, 2, 3), origin * CFrame.new(0, 2.2, station.size.Z / 2 + 0.5), STONE_SHADE, MARBLE)
	block(
		"Stele",
		Vector3.new(7, 13, 1.6),
		origin * CFrame.new(0, 8.5, 0),
		rgb(96, 100, 108),
		{ material = Enum.Material.Slate }
	)
	block("SteleInlay", Vector3.new(5, 10, 0.2), origin * CFrame.new(0, 8.5, 0.85), GOLD, GILT)
	roof(origin * CFrame.new(0, 15, 0), 8, 4, 1.6)
	plaque(station, origin * CFrame.new(0, 19.5, 1))
	prompt(station, origin * CFrame.new(0, 3, station.size.Z / 2 + 4))
end

-- The Alchemy Pavilion keeps a bronze 鼎 on its step, with a thread of smoke.
local function furnace(at: CFrame)
	for _, foot in { Vector3.new(-1.2, 0.7, 0), Vector3.new(0.6, 0.7, 1), Vector3.new(0.6, 0.7, -1) } do
		block("FurnaceFoot", Vector3.new(0.6, 1.4, 0.6), at * CFrame.new(foot), BRONZE, GILT)
	end
	local belly = block("Furnace", Vector3.new(4, 4, 4), at * CFrame.new(0, 3.2, 0), BRONZE, {
		material = Enum.Material.Metal,
		shape = Enum.PartType.Ball,
	})
	column("FurnaceLid", 0.6, 2.6, at * CFrame.new(0, 5.3, 0), GOLD, GILT)
	local smoke = Instance.new("ParticleEmitter")
	smoke.Name = "FurnaceSmoke"
	smoke.Texture = SMOKE
	smoke.Rate = 1.5
	smoke.Lifetime = NumberRange.new(4, 6)
	smoke.Speed = NumberRange.new(1, 1.6)
	smoke.SpreadAngle = Vector2.new(8, 8)
	smoke.Size = NumberSequence.new(1.2, 3.4)
	smoke.Transparency = NumberSequence.new(0.55, 1)
	smoke.Color = ColorSequence.new(rgb(214, 224, 210))
	smoke.EmissionDirection = Enum.NormalId.Top
	smoke.Parent = belly
end

-- Grounds -----------------------------------------------------------------------------------------------

local function grounds()
	local terrace, north = SectHubConfig.TERRACE_HEIGHT, -HALF_Z + SectHubConfig.TERRACE_DEPTH / 2
	block("Cliff", Vector3.new(PLAZA.X + 24, 90, PLAZA.Z + 24), CFrame.new(0, -PLAZA.Y - 45, 0), ROCK, {
		material = Enum.Material.Slate,
	})
	block("Plaza", PLAZA, CFrame.new(0, -PLAZA.Y / 2, 0), STONE, MARBLE)
	block(
		"Terrace",
		Vector3.new(PLAZA.X, terrace, SectHubConfig.TERRACE_DEPTH),
		CFrame.new(0, terrace / 2, north),
		STONE,
		MARBLE
	)
	-- Central way: a darker inlaid path from the spawn to the terrace stairs.
	block(
		"Way",
		Vector3.new(16, 0.1, PLAZA.Z - SectHubConfig.TERRACE_DEPTH - 8),
		CFrame.new(0, 0.05, SectHubConfig.TERRACE_DEPTH / 2),
		STONE_SHADE,
		{
			material = Enum.Material.Slate,
			collide = false,
		}
	)
	block(
		"CrossWay",
		Vector3.new(PLAZA.X - 60, 0.16, 10),
		CFrame.new(0, 0.08, 6),
		STONE_SHADE,
		{ material = Enum.Material.Slate, collide = false }
	)
	local steps = 4
	local foot = -HALF_Z + SectHubConfig.TERRACE_DEPTH
	for step = 1, steps do
		local rise = terrace * (steps - step + 1) / (steps + 1)
		block(
			"Stair",
			Vector3.new(40, rise, 2.4),
			CFrame.new(0, rise / 2, foot + 1.2 + (step - 1) * 2.4),
			STONE_SHADE,
			MARBLE
		)
	end

	-- Balustrade along the cliff, with an unseen wall behind it on every side.
	local posts = 12
	for index = 0, posts do
		local x = -HALF_X + 2 + index * (PLAZA.X - 4) / posts
		block("Post", Vector3.new(1.4, 4.4, 1.4), CFrame.new(x, 2.2, HALF_Z - 2), STONE, MARBLE)
	end
	for index = 0, 8 do
		local z = -HALF_Z + SectHubConfig.TERRACE_DEPTH + 6 + index * (PLAZA.Z - SectHubConfig.TERRACE_DEPTH - 10) / 8
		for _, side in { -1, 1 } do
			block("Post", Vector3.new(1.4, 4.4, 1.4), CFrame.new(side * (HALF_X - 2), 2.2, z), STONE, MARBLE)
		end
	end
	block("Rail", Vector3.new(PLAZA.X - 4, 0.8, 1), CFrame.new(0, 3.4, HALF_Z - 2), STONE_SHADE, MARBLE)
	for _, side in { -1, 1 } do
		block(
			"Rail",
			Vector3.new(1, 0.8, PLAZA.Z - SectHubConfig.TERRACE_DEPTH - 4),
			CFrame.new(side * (HALF_X - 2), 3.4, SectHubConfig.TERRACE_DEPTH / 2),
			STONE_SHADE,
			MARBLE
		)
		block("Bound", Vector3.new(2, 60, PLAZA.Z), CFrame.new(side * (HALF_X - 1), 28, 0), STONE, { transparency = 1 })
		block("Bound", Vector3.new(PLAZA.X, 60, 2), CFrame.new(0, 28, side * (HALF_Z - 1)), STONE, { transparency = 1 })
	end

	-- Lantern line down both sides of the central way; every other lantern carries a light.
	for index = 0, 5 do
		local z = SectHubConfig.SPAWN.Z - 6 - index * 13
		for _, side in { -1, 1 } do
			local at = CFrame.new(side * 11, 0, z)
			block("LanternPost", Vector3.new(0.7, 9, 0.7), at * CFrame.new(0, 4.5, 0), ROSEWOOD, WOOD)
			block("LanternArm", Vector3.new(2.6, 0.4, 0.4), at * CFrame.new(-side * 1, 8.6, 0), ROSEWOOD, DECOR)
			lantern(at * CFrame.new(-side * 2, 7.2, 0), (index + (if side > 0 then 1 else 0)) % 2 == 0)
		end
	end
end

local function bellTower(origin: CFrame)
	block("BellPlinth", Vector3.new(16, 2.4, 16), origin * CFrame.new(0, 1.2, 0), STONE, MARBLE)
	for _, x in { -6, 6 } do
		for _, z in { -6, 6 } do
			column("BellPillar", 16, 1.6, origin * CFrame.new(x, 10.4, z), LACQUER)
		end
	end
	block("BellBeam", Vector3.new(14, 1.2, 1.2), origin * CFrame.new(0, 17.4, 0), ROSEWOOD, WOOD)
	column("Bell", 5, 4.6, origin * CFrame.new(0, 13.6, 0), BRONZE, GILT)
	block(
		"BellCrown",
		Vector3.new(2, 2, 2),
		origin * CFrame.new(0, 16.4, 0),
		BRONZE,
		{ material = Enum.Material.Metal, collide = false, shape = Enum.PartType.Ball }
	)
	roof(origin * CFrame.new(0, 18.4, 0), 18, 18, 4)
	block("BellAttic", Vector3.new(9, 3, 9), origin * CFrame.new(0, 24, 0), LACQUER)
	roof(origin * CFrame.new(0, 25.5, 0), 11, 11, 5)
end

local function petals(parent: Instance)
	local drift = Instance.new("ParticleEmitter")
	drift.Name = "Petals"
	drift.Texture = SMOKE
	drift.Rate = 1.5
	drift.Lifetime = NumberRange.new(9, 13)
	drift.Speed = NumberRange.new(0.6, 1.4)
	drift.SpreadAngle = Vector2.new(60, 60)
	drift.Acceleration = Vector3.new(0.5, -0.5, 0.2)
	drift.Rotation = NumberRange.new(0, 360)
	drift.RotSpeed = NumberRange.new(-40, 40)
	drift.Size = NumberSequence.new(0.3)
	drift.Squash = NumberSequence.new(0.6)
	drift.Transparency = NumberSequence.new(0.3, 1)
	drift.Color = ColorSequence.new(PLUM, rgb(236, 214, 208))
	drift.EmissionDirection = Enum.NormalId.Bottom
	drift.Parent = parent
end

local function grove()
	-- { x, z, height }: pines stand behind the halls and at the corners.
	for _, spot in
		{
			{ -76, -68, 30 },
			{ -58, -70, 24 },
			{ 60, -70, 26 },
			{ 77, -66, 32 },
			{ -78, -34, 22 },
			{ 78, -34, 24 },
			{ 76, 62, 20 },
		}
	do
		local at, height =
			CFrame.new(
				spot[1],
				if spot[2] < -HALF_Z + SectHubConfig.TERRACE_DEPTH then SectHubConfig.TERRACE_HEIGHT else 0,
				spot[2]
			),
			spot[3]
		column("PineTrunk", height * 0.6, 1.6, at * CFrame.new(0, height * 0.3, 0), ROSEWOOD, WOOD)
		for layer = 0, 2 do
			column(
				"PineBough",
				1.6,
				height * (0.62 - layer * 0.16),
				at * CFrame.new(0, height * (0.55 + layer * 0.17), 0),
				PINE,
				{
					material = Enum.Material.Grass,
					collide = false,
				}
			)
		end
	end
	for index, spot in { { -44, 22 }, { -72, 30 }, { 50, 24 }, { 70, 34 }, { -16, 62 } } do
		local at = CFrame.new(spot[1], 0, spot[2])
		column("PlumTrunk", 7, 1, at * CFrame.new(0, 3.5, 0) * CFrame.Angles(0, 0, math.rad(8)), ROSEWOOD, WOOD)
		local crown = block("PlumBlossom", Vector3.new(9, 6, 9), at * CFrame.new(0.6, 9, 0), PLUM, {
			material = Enum.Material.Grass,
			collide = false,
			shape = Enum.PartType.Ball,
		})
		block("PlumBlossom", Vector3.new(6, 4.4, 6), at * CFrame.new(-2.6, 7.4, 1.4), rgb(222, 178, 184), {
			material = Enum.Material.Grass,
			collide = false,
			shape = Enum.PartType.Ball,
		})
		if index % 2 == 1 then
			petals(crown)
		end
	end
end

-- The sea of clouds under the cliff, far ink peaks standing out of it, and slow mist along the edge.
local function cloudSea()
	local FAR: Look = { collide = false, material = Enum.Material.Slate }
	for _, bank in { { 0, -30, 260, 620 }, { -210, -24, -40, 380 }, { 230, -27, 30, 400 }, { 40, -22, -330, 520 } } do
		local slab =
			block("CloudBank", Vector3.new(bank[4], 6, bank[4] * 0.8), CFrame.new(bank[1], bank[2], bank[3]), CLOUD, {
				collide = false,
				transparency = 0.25,
			})
		slab.CastShadow = false
	end
	for _, peak in
		{
			{ -260, 330, 150, 70 },
			{ -90, 420, 210, 90 },
			{ 150, 380, 170, 80 },
			{ 320, 240, 130, 64 },
			{ -340, 60, 160, 76 },
			{ -170, -300, 260, 150 },
			{ 120, -340, 320, 190 },
			{ 340, -200, 220, 120 },
		}
	do
		local height, girth = peak[3], peak[4]
		block(
			"PeakFoot",
			Vector3.new(girth, height * 0.6, girth * 0.8),
			CFrame.new(peak[1], -40 + height * 0.3, peak[2]),
			ROCK,
			FAR
		)
		wedge(
			"PeakCrown",
			Vector3.new(girth * 0.8, height * 0.4, girth * 0.8),
			CFrame.new(peak[1], -40 + height * 0.8, peak[2]) * CFrame.Angles(0, math.rad(peak[1]), 0),
			rgb(92, 96, 106),
			FAR
		)
	end
	for _, x in { -60, 0, 60 } do
		local anchor = block(
			"MistAnchor",
			Vector3.new(70, 1, 30),
			CFrame.new(x, -10, HALF_Z + 24),
			CLOUD,
			{ collide = false, transparency = 1 }
		)
		anchor.CanQuery = false
		local mist = Instance.new("ParticleEmitter")
		mist.Name = "Mist"
		mist.Texture = SMOKE
		mist.Shape = Enum.ParticleEmitterShape.Box
		mist.Rate = 1.2
		mist.Lifetime = NumberRange.new(14, 18)
		mist.Speed = NumberRange.new(0.6, 1.2)
		mist.Rotation = NumberRange.new(0, 360)
		mist.RotSpeed = NumberRange.new(-4, 4)
		mist.Size = NumberSequence.new(22, 34)
		mist.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.3, 0.72),
			NumberSequenceKeypoint.new(1, 1),
		})
		mist.Color = ColorSequence.new(CLOUD)
		mist.LightInfluence = 1
		mist.EmissionDirection = Enum.NormalId.Top
		mist.Parent = anchor
	end
end

-- Build ---------------------------------------------------------------------------------------------------

grounds()
for _, station in SectHubConfig.Stations do
	local raised = station.position.Z < -HALF_Z + SectHubConfig.TERRACE_DEPTH
	local origin = CFrame.new(station.position + Vector3.new(0, if raised then SectHubConfig.TERRACE_HEIGHT else 0, 0))
		* CFrame.Angles(0, math.rad(station.facing), 0)
	if station.kind == "hall" then
		hall(station, origin, 2)
	elseif station.kind == "pavilion" then
		hall(station, origin, 1)
		if station.panel == "Alchemy" then
			furnace(origin * CFrame.new(station.size.X / 2 - 4, 1.6, station.size.Z / 2 + 5))
		end
	elseif station.kind == "gate" then
		gate(station, origin)
	else
		stele(station, origin)
	end
end
bellTower(CFrame.new(62, 0, 52))
grove()
cloudSea()

local spawn = Instance.new("SpawnLocation")
spawn.Neutral = true
spawn.Duration = 0
place(spawn, "SectSpawn", Vector3.new(8, 1, 8), CFrame.new(SectHubConfig.SPAWN + Vector3.new(0, -0.5, 0)), STONE, {
	transparency = 1,
	collide = false,
})

local parts = 0
for _, descendant in folder:GetDescendants() do
	if descendant:IsA("BasePart") then
		parts += 1
	end
end
folder:SetAttribute(SectHubConfig.PART_COUNT_ATTRIBUTE, parts)
folder.Parent = Workspace

-- Avatars walk, they do not jump: nothing here needs it, and it keeps the mobile jump button off the HUD.
StarterPlayer.CharacterWalkSpeed = SectHubConfig.WALK_SPEED
StarterPlayer.CharacterUseJumpPower = true
StarterPlayer.CharacterJumpPower = 0
Players.CharacterAutoLoads = true
