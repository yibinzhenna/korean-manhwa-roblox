--!strict

-- Original station, skyline fracture, and Tower. All art lives in one 960 × 540 panel at a time.
local PrologueArt = {}

PrologueArt.SIZE = Vector2.new(960, 540)

local rgb = Color3.fromRGB
local Ink = rgb(6, 10, 24)
local Night = rgb(12, 24, 49)
local Roof = rgb(21, 37, 64)
local Dusk = rgb(39, 60, 93)
local Glow = rgb(72, 175, 255)
local White = rgb(182, 230, 255)
local Brass = rgb(255, 185, 118)

local function block(
	parent: Instance,
	x: number,
	y: number,
	width: number,
	height: number,
	color: Color3,
	transparency: number?
): Frame
	local shape = Instance.new("Frame")
	shape.Position = UDim2.fromOffset(x, y)
	shape.Size = UDim2.fromOffset(width, height)
	shape.BackgroundColor3 = color
	shape.BackgroundTransparency = transparency or 0
	shape.BorderSizePixel = 0
	shape.Parent = parent
	return shape
end

local function stroke(parent: Instance, x: number, y: number, ex: number, ey: number, width: number, color: Color3)
	local dx, dy = ex - x, ey - y
	local shape = block(parent, (x + ex) / 2, (y + ey) / 2, math.sqrt(dx * dx + dy * dy), width, color)
	shape.AnchorPoint = Vector2.new(0.5, 0.5)
	shape.Rotation = math.deg(math.atan2(dy, dx))
end

local function gradient(parent: Frame, top: Color3, bottom: Color3)
	local wash = Instance.new("UIGradient")
	wash.Color = ColorSequence.new(top, bottom)
	wash.Rotation = 90
	wash.Parent = parent
end

local function skyline(parent: Frame, horizon: number)
	local heights = { 88, 135, 76, 115, 158, 86, 128, 91, 122, 154, 82, 118, 74 }
	for index, height in heights do
		local x = (index - 1) * 76 - 5
		local color = if index % 2 == 0 then Night else Roof
		block(parent, x, horizon - height, 73, height, color)
		block(parent, x + 12, horizon - height - 10, 34, 10, color)
		for row = 1, 3 do
			local y = horizon - height + row * 17
			block(parent, x + 13 + row % 2 * 10, y, 12, 3, if (row + index) % 4 == 0 then Brass else Dusk)
			block(parent, x + 50, y, 7, 3, Dusk)
		end
	end
end

local function tower(parent: Frame, x: number, ground: number, width: number, height: number)
	local top = ground - height
	for floor = 0, 5 do
		local floorWidth = width * (0.42 + floor * 0.11)
		local left = x - floorWidth / 2
		local y = top + height / 6 * floor
		block(parent, left, y, floorWidth, height / 6 + 1, Ink)
		block(parent, left, y, floorWidth, 2, Dusk)
		block(parent, left + 1, y + 2, 2, height / 6 - 2, Dusk)
	end
	block(parent, x - 3, top - 40, 6, height + 40, Glow, 0.48)
	block(parent, x - 1, top - 42, 2, height + 42, White, 0.3)
end

local function metro(parent: Frame)
	gradient(parent, Night, Ink)
	-- An almost empty platform, all lines running toward the black end of the tracks.
	block(parent, 0, 17, 960, 152, Roof)
	stroke(parent, -30, 160, 751, 223, 5, Dusk)
	stroke(parent, -30, 57, 751, 214, 4, Dusk)
	stroke(parent, 14, 76, 580, 185, 7, White)
	stroke(parent, 48, 95, 518, 186, 2, Glow)
	block(parent, 0, 263, 960, 277, Night)
	stroke(parent, -50, 510, 750, 235, 13, Brass)
	stroke(parent, -25, 530, 750, 239, 4, Dusk)
	stroke(parent, 295, 540, 759, 242, 6, Ink)
	stroke(parent, 501, 540, 764, 248, 5, Dusk)
	for _, x in { 70, 229, 371, 492 } do
		local height = 390 - x / 2.6
		block(parent, x, 115 + x / 6, 28 - x / 32, height, Ink)
	end
	local sign = block(parent, 92, 151, 215, 62, Ink)
	block(sign, 0, 57, 215, 5, Glow)
	for x = 0, 3 do
		block(sign, 15 + 42 * x, 23, 30, 8, White, 0.18)
	end
	block(parent, 646, 244, 27, 27, Ink)
	stroke(parent, 660, 273, 658, 314, 31, Ink)
	stroke(parent, 654, 316, 647, 348, 9, Ink)
	stroke(parent, 663, 316, 674, 348, 9, Ink)
	block(parent, 663, 258, 4, 3, White, 0.32)
	block(parent, 751, 220, 209, 9, Ink)
	block(parent, 781, 238, 44, 3, Glow, 0.4)
end

local function fracture(parent: Frame)
	gradient(parent, Ink, rgb(24, 61, 112))
	for i = 1, 5 do
		block(parent, 27 * i + 354, 8, 44, 475, Glow, 0.94)
	end
	skyline(parent, 493)
	block(parent, 0, 464, 960, 76, Ink)
	block(parent, 0, 444, 270, 19, Roof)
	block(parent, 803, 435, 157, 29, Roof)
	stroke(parent, 0, 431, 263, 431, 5, Ink)
	stroke(parent, 27, 430, 27, 465, 3, Ink)
	stroke(parent, 232, 430, 232, 465, 3, Ink)

	-- A stepped fracture above the skyline, with a dim outer glow instead of a flash.
	local points = {
		Vector2.new(657, -5),
		Vector2.new(606, 75),
		Vector2.new(630, 107),
		Vector2.new(548, 172),
		Vector2.new(570, 225),
		Vector2.new(505, 292),
	}
	for index = 1, #points - 1 do
		local from, to = points[index], points[index + 1]
		stroke(parent, from.X, from.Y, to.X, to.Y, 12, rgb(30, 99, 177))
		stroke(parent, from.X, from.Y, to.X, to.Y, 3, White)
	end
	stroke(parent, 603, 130, 543, 118, 2, Glow)
	stroke(parent, 554, 243, 617, 247, 2, Glow)
end

local function title(parent: Frame)
	gradient(parent, Ink, Night)
	for i = 1, 5 do
		block(parent, 328 + 45 * i, 0, 35, 540, Glow, 0.93)
	end
	tower(parent, 480, 492, 308, 391)
	skyline(parent, 477)
	block(parent, 0, 460, 960, 80, Ink)
	block(parent, 0, 432, 224, 31, Roof)
	block(parent, 751, 428, 209, 36, Roof)
	stroke(parent, 0, 513, 960, 513, 2, Dusk)
end

local DRAWINGS: { [string]: (Frame) -> () } = {
	SubwayPlatform = metro,
	BlueRift = fracture,
	TowerRises = title,
}

PrologueArt.Beats = table.freeze({
	last_train = "SubwayPlatform",
	fracture = "BlueRift",
	title = "TowerRises",
} :: { [string]: string })

-- Fill an individual slot with an uploaded Roblox image URL. The built-in illustration is always
-- present behind it, so the film runs without uploads and never pauses for an image load.
PrologueArt.ASSET_IDS = {
	SubwayPlatform = "rbxassetid://119093199241867",
	BlueRift = "rbxassetid://72551095498258",
	TowerRises = "rbxassetid://95637097707784",
} :: { [string]: string }

function PrologueArt.draw(parent: Frame, name: string): Frame
	local panel = block(parent, 0, 0, PrologueArt.SIZE.X, PrologueArt.SIZE.Y, Color3.new(1, 1, 1))
	panel.Name = name
	panel.ClipsDescendants = true
	DRAWINGS[name](panel)
	local asset = PrologueArt.ASSET_IDS[name]
	if asset and string.match(asset, "^rbxassetid://[1-9]%d*$") then
		local image = Instance.new("ImageLabel")
		image.Name = "UploadedArt"
		image.Size = UDim2.fromScale(1, 1)
		image.BackgroundTransparency = 1
		image.Image = asset
		image.ScaleType = Enum.ScaleType.Crop
		image.ZIndex = 2
		image.Parent = panel
	end
	return panel
end

return PrologueArt
