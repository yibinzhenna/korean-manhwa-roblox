--!strict

--[[
	Asset-free renderers for authored character art and procedural hero sprites. The procedural art is in
	the BossSprites format: a 40x48 grid drawn facing right, one character per pixel, "." transparent and
	every other character a key into that sprite's palette. `render` draws the grid with plain Frames (runs
	of one colour are merged), so no asset id or EditableImage is needed.

	HeroSpriteAssets selects the representation for each hero figure.
]]

local HeroRoster = require(script.Parent.Parent.HeroRoster)

local HeroPixelSprites = {}

export type Sprite = {
	-- Faint glow drawn behind the figure.
	aura: Color3?,
	palette: { [string]: Color3 },
	rows: { string },
}

export type RenderOptions = {
	-- Mirror the sprite so it faces left.
	flipX: boolean?,
	zIndex: number?,
	-- Every pixel in this one colour (the Archive's locked silhouette); no aura.
	tint: Color3?,
	transparency: number?,
}

HeroPixelSprites.WIDTH = 40
HeroPixelSprites.HEIGHT = 48

type AuthoredStrip = {
	x: number,
	y: number,
	width: number,
	color: ColorSequence,
	transparency: NumberSequence?,
}

local authoredCache: { [string]: { AuthoredStrip }? } = {}

local function compileStrip(source: { x: number, y: number, pixels: string }, palette: { Color3 }): AuthoredStrip
	local width = #source.pixels
	local colors = {}
	local transparency = {}
	local hasGap = false
	local x = 1
	while x <= width do
		local ink = string.byte(source.pixels, x)
		local stop = x
		while string.byte(source.pixels, stop + 1) == ink do
			stop += 1
		end
		local clear = ink == string.byte(".")
		hasGap = hasGap or clear
		local color = palette[ink - string.byte("A") + 1] or Color3.new()
		-- Keep transitions narrower than a pixel in the source grid.
		local first = if x == 1 then 0 else (x - 1 + 0.015) / width
		local last = if stop == width then 1 else (stop - 0.015) / width
		table.insert(colors, ColorSequenceKeypoint.new(first, color))
		table.insert(colors, ColorSequenceKeypoint.new(last, color))
		table.insert(transparency, NumberSequenceKeypoint.new(first, if clear then 1 else 0))
		table.insert(transparency, NumberSequenceKeypoint.new(last, if clear then 1 else 0))
		x = stop + 1
	end
	return {
		x = source.x,
		y = source.y,
		width = width,
		color = ColorSequence.new(colors),
		transparency = if hasGap then NumberSequence.new(transparency) else nil,
	}
end

-- Each authored figure uses at most 32 UI strips. Reuse compiled sequences on subsequent renders.
function HeroPixelSprites.renderAuthored(key: string, parent: Instance, options: RenderOptions): boolean
	local data = require(script.Parent.AuthoredHeroSpriteData)[key]
	if not data then
		return false
	end

	local strips = authoredCache[key]
	if not strips then
		local palette = {}
		for offset = 1, #data.palette, 6 do
			table.insert(palette, Color3.fromHex(string.sub(data.palette, offset, offset + 5)))
		end
		local compiled: { AuthoredStrip } = {}
		for index, source in data.strips do
			compiled[index] = compileStrip(source, palette)
		end
		authoredCache[key] = compiled
		strips = compiled
	end

	local size = data.size
	local flip = options.flipX == true
	local zIndex = options.zIndex or 1
	local figure = Instance.new("Frame")
	figure.Name = "AuthoredHeroSprite"
	figure.AnchorPoint = Vector2.new(0.5, 1)
	figure.Position = UDim2.fromScale(0.5, 1)
	figure.Size = UDim2.fromScale(1, 1)
	figure.BackgroundTransparency = 1
	figure.BorderSizePixel = 0
	figure.ZIndex = zIndex
	local ratio = Instance.new("UIAspectRatioConstraint")
	ratio.AspectRatio = 1
	ratio.Parent = figure

	for _, strip in assert(strips, "Authored sprite strips did not compile") do
		local row = Instance.new("Frame")
		local x = if flip then size - strip.x - strip.width else strip.x
		row.Position = UDim2.fromScale(x / size, strip.y / size)
		row.Size = UDim2.fromScale(strip.width / size, 1 / size)
		row.BackgroundColor3 = options.tint or Color3.new(1, 1, 1)
		row.BackgroundTransparency = options.transparency or 0
		row.BorderSizePixel = 0
		row.ZIndex = zIndex

		if options.tint == nil or strip.transparency then
			local gradient = Instance.new("UIGradient")
			gradient.Rotation = if flip then 180 else 0
			if not options.tint then
				gradient.Color = strip.color
			end
			if strip.transparency then
				gradient.Transparency = strip.transparency
			end
			gradient.Parent = row
		end
		row.Parent = figure
	end
	figure.Parent = parent
	return true
end

local sprites = {
	-- Mei Lan 梅蘭: jade guard coat over white, blade at the hip, jade petals off the open palm.
	mei_lan = {
		aura = Color3.fromRGB(150, 214, 176),
		palette = {
			J = Color3.fromRGB(48, 108, 84),
			P = Color3.fromRGB(214, 240, 224),
			W = Color3.fromRGB(206, 202, 190),
			c = Color3.fromRGB(170, 58, 62),
			d = Color3.fromRGB(206, 170, 146),
			g = Color3.fromRGB(214, 176, 96),
			h = Color3.fromRGB(30, 26, 30),
			j = Color3.fromRGB(74, 150, 116),
			k = Color3.fromRGB(26, 20, 22),
			n = Color3.fromRGB(40, 36, 44),
			p = Color3.fromRGB(150, 214, 176),
			s = Color3.fromRGB(240, 214, 190),
			w = Color3.fromRGB(240, 236, 224),
		},
		rows = {
			"...........kkkkkkkk.....................",
			"..........kppphhhhhk....................",
			"...........kkkpppppkkkk.................",
			".............khhhhhpppgk................",
			"............khhhhhhhhhhk................",
			"...........khhhhhhhhhhhk................",
			"..........khhhhhhhhhhhhhk...............",
			"..........khhhhsssshssshk...............",
			"..........khhhhsssssssssk...............",
			".........khhhhhsshhsshhshk..............",
			".........khhhhhssshssshsk.........pP....",
			".........khhhhhsssssssssk...............",
			".........khhhhhsssssssshk......p........",
			".........khhhhssssssdssk.............pP.",
			".........khhhhhsssssssk...............p.",
			".........khhhhhhhdddhkkkk.......kkk.....",
			".........khhjjjjwdddjJwJJkkk...ksssk....",
			"........kJJJJjjjjwjjjwJJjjjjk..kssssk...",
			"........kJJJJjjjjwjjjwJJJjjjjkkksssk....",
			"........kJJJJjjjjjwjwJJJJjjjjjjjsssk..p.",
			".....p..kJJJJjjjjjwjwJJJJkjjjjwwwwk.....",
			".....Pp.kJJJJjjjjjjwjJJJJkjjjjwwwwk.....",
			".......kJJJJjjjjjjjjjJJJJJkjjjjjjjk.pP..",
			".......kJJJJjjjjjjjjjJJJJJkkkkkkkk...p..",
			".......kJJJJjjjjjjjjjJJJJJk.............",
			".......kJJJJjjjjjjjjjJJJJJk.............",
			".......ksssJjjjjjjjjjJJJJJk.............",
			".......ksgggcccccggccccccck......pP.....",
			"........kgggcccccggccccccck.......p.....",
			"........khnnwwwwwwwccwWWWWk.............",
			"........knnwwwwWwwwccwWjWWk.............",
			"........knnwwwwWwwwccwWjWWWk............",
			".......knnwwwwwWwwwccwWjWWWk............",
			"......knnkwwwwWwwwwccwWWjWWk............",
			"......knnkwwwwWwwwwccwWWjWWk............",
			".....knnkkwwwwWwwwwccwWWjWWk............",
			".....knnkwwwwwWwwwwwwwWWjWWWk...........",
			"....knnkkwwwwwWwwwwwwwWWjWWWk...........",
			"...knnk.kwwwwwWwwwwwwwWWjWWWk...........",
			"...knnk.kwwwwwWwwwwwwwWWjWWWk...........",
			"..knnk..kwwwwWwwwwwwwwWWWjWWk...........",
			".kgkk..kwwwwwWwwwwwwwwWWWjWWWk..........",
			"..k....kwwwwwWwwwwwwwwWWWjWWWk..........",
			".......kjjjjjjjjjjjjjjjjjjjjjk..........",
			"........kkkkknnnnnknnnnnnkkkk...........",
			"............knnnnnknnnnnnk..............",
			".............kkkkk.kkkkkk...............",
			"........................................",
		},
	},
	-- Ah Yu 阿語: slate scholar's robe, eyes wide open, the log held to his chest and a brush in hand.
	ah_yu = {
		aura = Color3.fromRGB(190, 200, 224),
		palette = {
			B = Color3.fromRGB(68, 84, 110),
			O = Color3.fromRGB(104, 68, 40),
			b = Color3.fromRGB(98, 118, 146),
			d = Color3.fromRGB(200, 164, 140),
			h = Color3.fromRGB(34, 28, 30),
			k = Color3.fromRGB(24, 20, 24),
			n = Color3.fromRGB(38, 36, 46),
			o = Color3.fromRGB(150, 102, 60),
			s = Color3.fromRGB(236, 208, 182),
			w = Color3.fromRGB(246, 244, 236),
			y = Color3.fromRGB(232, 214, 160),
		},
		rows = {
			"...............khhhhk...................",
			"...............khhhhk...................",
			"..............kyyyyyyk..................",
			".............kkkhhhhkkk.................",
			"............khhhhhhhhhhk................",
			"...........khhhhhhhhhhhk................",
			"...........khhssssssssshk...............",
			"...........khhdssssssssk................",
			"..........khhhdsshhsshhsk...............",
			"..........khhhdsswhsswhsk....k..........",
			"..........khhhdsswhsswhsk...khk.........",
			"...........khhdsssssssssk...khk.........",
			"...........khddssssssssk....khk.........",
			"............khssssssdssk....kOk.........",
			".............khsssssssk.....kOk.........",
			"............kkkkhdddkkkkk..kOk..........",
			"...........kbbbbwdddbbwBBk.kOk..........",
			".........kkkbbbbwbbbbbwBBkkkOk..........",
			"........kBBBBBbbbwbbbwBbbbbbOk..........",
			"........kBBBBBbbbbwbwbBbbbbbOk..........",
			"........kBBBBBBOOoooooooobbbOk..........",
			"........kBBBBBBOOoooooooobbOk...........",
			".........kBBBBBOOoyyyyyoobbOk...........",
			".........kBBBBBOOoooooooobbOk...........",
			".........kBBBsssOoyyyyoosssbk...........",
			".........kBBBsssOooooooosssbk...........",
			"..........kbbsssOooooooosssk............",
			"..........knnnnOOoooooooonk.............",
			"..........knnnnnnnnnnnnnnnk.............",
			"..........kbbbbbbbbbbbBBBBk.............",
			"..........kbbbbbBbbbbbBBBBk.............",
			".........kbbbbbbBbbbbbBBBBBk............",
			".........kbbbbbbBbbbbbBBBBBk............",
			".........kbbbbbbBbbbbbBBBBBk............",
			".........kbbbbbBbbbbbbBBBBBk............",
			".........kbbbbbBbbbbbbBBBBBk............",
			".........kbbbbbBbbbbbbBBBBBk............",
			".........kbbbbbBbbbbbbBBBBBk............",
			".........kbbbbbBbbbbbbBBBBBk............",
			".........kbbbbBbbbbbbbBBBBBk............",
			"........kbbbbbBbbbbbbbBBBBBBk...........",
			"........kbbbbbBbbbbbbbBBBBBBk...........",
			"........kbbbbbBbbbbbbbBBBBBBk...........",
			"........kBBBBBBBBBBBBBBBBBBBk...........",
			".........kkkknnnnnknnnnnnkkk............",
			"............knnnnnknnnnnnk..............",
			".............kkkkk.kkkkkk...............",
			"........................................",
		},
	},
	-- Bai Wuchen 白無塵: white robe lined in crimson, chalk tablet in the off hand, lotus palm thrust out.
	wuchen = {
		aura = Color3.fromRGB(190, 60, 80),
		palette = {
			C = Color3.fromRGB(118, 20, 34),
			W = Color3.fromRGB(208, 200, 200),
			c = Color3.fromRGB(176, 34, 44),
			d = Color3.fromRGB(214, 182, 166),
			g = Color3.fromRGB(214, 176, 96),
			h = Color3.fromRGB(28, 22, 30),
			k = Color3.fromRGB(30, 16, 20),
			n = Color3.fromRGB(46, 40, 48),
			p = Color3.fromRGB(226, 92, 100),
			s = Color3.fromRGB(244, 224, 206),
			w = Color3.fromRGB(246, 242, 234),
		},
		rows = {
			"........................................",
			"................k.......................",
			".............kkkhkkk....................",
			"............khcccccckk..................",
			"...........khhhhhhhhhhk.................",
			"..........khhhhhhhhhhhk.................",
			".........khhhhssssshsshk................",
			".........khhhhsssssssshk................",
			".........khhhhsssssssssk................",
			"........khhhhhsshhsshhshk...............",
			"........khhhhhssshssshsk................",
			"........khhhhhsssssssssk................",
			"........khhhhhsssssssshk................",
			"........khhhhhsssssdssk.................",
			"........khhhhhsssssssk..............p...",
			"........khhhhhhhdddhkkkk........kk......",
			".......khhhwwwwcdddwwcWWkkk....kssk..p..",
			".......kWWWWwwwwcwwwcWWwwwwkkkkksssk....",
			".......kWWWWwwwwcwwwcWWwwwwwwwccsssk..p.",
			".......kWWWWwwwwcwwwcWWwwwwwwwccssskCpCp",
			".......kWWWWwwwwwcwcwWWwwwwwwwccsssk..p.",
			".......kWWWWwwwwwwcwwWWwwwwwwwccsssk....",
			".......kWWWWwwwwwwcwwWWWWkkkkkkkssk..p..",
			".......kWWWWwwwwwwwwwWWWWk......kk......",
			".......kWWWWwwwwwwwwwWWWWk..........p...",
			".......kWWWWwwwwwwwwwWWWWk..............",
			".......kWWWWwwwwwwwwwWWWWk..............",
			".....kkkWsssccccggccccccck..............",
			"....knnnnsssccccggccccccck..............",
			"....knnnnnnnwwwccwwwwWWWWk..............",
			"....knwwwwnnwWwccwwwWWWWWk..............",
			"....knnnnnnnwWwccwwwWWWWWk..............",
			"....knwwwnnnWwwccwwwWWWWWWk.............",
			"....knnnnnnnWwwccwwwwWWWWWk.............",
			"....knnnnnnnWwwccwwwwWWWWWk.............",
			".....kkkkwwwWwwccwwwwWWWWWk.............",
			".......kwwwwWwwccwwwwWWWWWk.............",
			".......kwwwWwwwwwwwwcWWWWWk.............",
			".......kwwwWwwwwwwwcccWWWWk.............",
			".......kwwwWwwwwwwwwCWWWWWk.............",
			".......kwwWwwwwwwwwwwWWWWWWk............",
			"......kwwwWwwwwwwwwwwWWWWWWk............",
			"......kwwwWwwwwwwwwwwWWWWWWk............",
			"......kcccccccccccccccccccck............",
			".......kkkkknnnnnknnnnnnkkk.............",
			"...........knnnnnknnnnnnk...............",
			"............kkkkk.kkkkkk................",
			"........................................",
		},
	},
	luo_jing = {
		aura = Color3.fromRGB(220, 149, 236),
		palette = {
			V = Color3.fromRGB(65, 31, 78),
			d = Color3.fromRGB(168, 114, 102),
			g = Color3.fromRGB(187, 139, 78),
			h = Color3.fromRGB(61, 42, 68),
			k = Color3.fromRGB(36, 25, 43),
			l = Color3.fromRGB(255, 224, 147),
			p = Color3.fromRGB(220, 149, 236),
			s = Color3.fromRGB(226, 179, 146),
			v = Color3.fromRGB(109, 62, 133),
		},
		rows = {
			"...............kkk......................",
			".............kkgggkk....................",
			"...........kkgglgggkk...................",
			"........kkkggllggggggkk.................",
			".....kkkgggllgggggggggkkk...............",
			"....kggggllllllllgggggggggk.............",
			"..kkgggggggggggggggggggggggkk...........",
			".kkkkkkkkkkggggggggkkkkkkkkkkk..........",
			".........khhhhhhhhhkkk..................",
			".........khhhsssssssk...................",
			"........khhhhssshsssk...................",
			"........khhhhssssssssk..........l.......",
			"........khhhhhssssdsk.........lkl.......",
			".........khhhhssdddk.........lgk........",
			"..........khhhkdddk........klggk........",
			".........kVVvvggddkkk....klgglgk........",
			"........kVVvvvggvvvVkk.klgglggk.........",
			".......kVVvvvggvvvvvvVklgglgggk.........",
			"......kVVvvvgggvvvvvvvVkkkkklgglggggk...",
			"......kVVvvvggggvvvvvvvvvvVklglggglgk...",
			".....kVVVvvgggggvvvvvvvvVsksklggglgk....",
			".....kVVVvvvggggvvvkkkkkssssklgglgk.....",
			".....kVVVvvvvggvvvvk....ksklglgk........",
			"......kVVVvvvggvvvvk......kglgk....p....",
			".......kVVVVgggggVVk......kggk...p......",
			".......kgggggglggggk........kk..........",
			"........kVVVVglgvvVk...........p....p...",
			"........kVVVvgllgvVk.......p............",
			"........kVVVvgllgvvVk...................",
			".......kVVVVvgllgvvVk...................",
			".......kVVVVvgllgvvvk...................",
			"......kVVVVvvgllgvvvVk..................",
			"......kVVVvvglllgvvvvVk.................",
			".....kVVVVvvglllgvvvvvVk................",
			".....kVVVVvvglllgvvvvvvVk...............",
			".....kVVVvvvglllgvvvvvvvVk..............",
			"....kVVVVvvvglllgvvvvvvvvVk.............",
			"....kVVVvvvvglllgvvvvvvvvVk.............",
			"....kVVvvvvglllllgvvvvvvvvVk............",
			"...kVVVvvvvglllllgvvvvvvvvvvk...........",
			"...kVVVvvvglllllgvvvvvvvvvvVk...........",
			"...kVVVVvvglllllggggvvvvvvvvVk..........",
			"...kgggggggggggkkkkgggggggggggk.........",
			"....kkkkkkkkkkk.....kkkkkkkkkkk.........",
			"..........khhhk.......khhhk.............",
			".........khhhhk.......khhhhkk...........",
			"........kkkkkkk.......kkkkkkkk..........",
			"........................................",
		},
	},
	qiao_ren = {
		aura = Color3.fromRGB(107, 217, 215),
		palette = {
			T = Color3.fromRGB(33, 82, 98),
			b = Color3.fromRGB(180, 103, 53),
			c = Color3.fromRGB(172, 226, 216),
			d = Color3.fromRGB(138, 94, 78),
			h = Color3.fromRGB(34, 49, 57),
			k = Color3.fromRGB(22, 35, 43),
			m = Color3.fromRGB(66, 108, 116),
			s = Color3.fromRGB(196, 148, 116),
			t = Color3.fromRGB(48, 126, 135),
		},
		rows = {
			"...............kkk......................",
			"..............kmcmk.....................",
			".............kmcccmk.............k......",
			"............kmcccccmk...........kmk.....",
			"...........kmmcccccmk...........kmk.....",
			"..........kmmccccccmk...........kbk.....",
			"..........kmccckkkccmk..........kbk.....",
			".........kmmcckhhhkccmk.........kbk.....",
			".........kmmckhsshhkcmk.........kbk.....",
			".........kmcckhssssskmk.........kbk.....",
			".........kmcckhssshsskk.........kbk.....",
			".........kmmckhsssssssk.........kbk.....",
			".........kmmckhssssdsk..........kbk.....",
			".........kmmcckssddsk...........kbk.....",
			"..........kmmcckkddk............kbk.....",
			".........kkmccmccddkkk..........kbk.....",
			".......kkmmcccccmmccckkk........kbk.....",
			"......kmmccccccmmcccccmkk.......kbk.....",
			".....kmmccmmmccccccccccmkk......kbk.....",
			"....kmmcmmTTmmccccccTttmmkk....kbbk.....",
			"....kmcmmTTTTmmccccTTttccmmkk.ksssk.....",
			"....kmmmTTTTTTmmccTTTTttttcmmmmmkkksssk.",
			".....kmmTTTTTTTTmmTTTTTTtttttttcccccsssk",
			"......kmmTTTTTTTTTTmmTTTTTTTtttttttccsss",
			".......kmmTTTTTTTTTmmTTTTTTtttttkkkkksss",
			".......kmmTTTTTTTTmmTTTTTttttkksssk.....",
			"........kmmTTTTTTTmmTTTTttttk...kbk.....",
			".........kmmTTTTTTmmTTTttttk....kbk.....",
			".........kbbbbbbbbmcmbbbbbk.....kbk.....",
			"........kmmccccmmbbbbmcmmk......kbk.....",
			"........kmmTTTTTTbbbbTTTtk......kbk.....",
			"........kmmTTTTTTbbTbTTTttk.....kbk.....",
			".......kmmTTTTTTbbTTbTTtttk.....kbk.....",
			".......kmmTTTTTbbTTTbTTtttk.....kbk.....",
			"......kmmTTTTTTbbTTTTbTTtttk....kbk.....",
			"......kmmTTTTTbbTTTTTbTTTtttk...kbk.....",
			".....kmmTTTTTTbbTTTTTTbTTTtttk..kbk.....",
			".....kmmTTTTTbbTTTTTTTbTTTTttk..kbk.....",
			"....kmmTTTTTTbbTTTTTTTTbTTTTttk.kbk.....",
			"....kmmTTTTTbbTTTTTTTTTbTTTTttk.kbk.....",
			"....kmmTTTTbbTTTTTTTTTTbTTTTttk.kbk.....",
			"....kmmTTTbbTTTTTTTTTTTbTTTTttk.kbk.....",
			"....kcccccccccccccccccccccccccckkbk.....",
			".....kkkkkkkkkkkk...kkkkkkkkkkk.kbk.....",
			"........khhhhhhk.....khhhhhhk...kbk.....",
			".......khhhhhhhk.....khhhhhhhk..kmk.....",
			"......kkkkkkkkkk.....kkkkkkkkkk.kmk.....",
			"................................k.......",
		},
	},
} :: { [string]: Sprite }

local function crossoverSprite(hero: HeroRoster.Hero): Sprite
	local visual = hero.visual
	local palette = {
		O = Color3.fromRGB(27, 24, 34),
		H = visual.hair,
		S = visual.skin,
		C = visual.robe,
		A = visual.trim,
	}
	local width, height = HeroPixelSprites.WIDTH, HeroPixelSprites.HEIGHT
	local grid: { { string } } = {}
	for y = 1, height do
		grid[y] = table.create(width, ".")
	end
	local function block(left: number, top: number, right: number, bottom: number, ink: string)
		for y = top, bottom do
			for x = left, right do
				grid[y][x] = ink
			end
		end
	end
	local slim = hero.id == "char_0600" or hero.id == "char_0004_awakened"
	local shoulder = if slim then 13 else 10
	local boxer = hero.roles == "Gloves / Duelist"
	local torso = if hero.id == "char_0600_awakened" then "S" else "C"
	block(13, 35, 20, 46, "O")
	block(23, 35, 30, 46, "O")
	block(14, 35, 19, 42, "C")
	block(24, 35, 29, 42, "C")
	block(12, 44, 20, 47, "O")
	block(23, 44, 32, 47, "O")
	block(shoulder, 22, 33, 38, "O")
	block(shoulder + 1, 23, 32, 35, torso)
	block(shoulder + 1, 35, 32, 36, "A")
	block(7, 25, shoulder + 4, 32, "O")
	block(8, 26, shoulder + 3, 30, if boxer then "A" else "S")
	block(28, 25, 36, 31, "O")
	block(29, 26, 35, 29, if boxer then "A" else "S")
	if visual.weapon == "Saber" then
		palette.W = visual.weaponColor
		block(35, 9, 38, 25, "O")
		block(36, 10, 37, 24, "W")
		block(34, 25, 39, 26, "O")
	end
	block(14, 5, 28, 7, "O")
	block(11, 8, 31, 22, "O")
	block(12, 8, 30, 14, "H")
	block(13, 19, 29, 23, "S")
	block(15, 12, 30, 20, "S")
	block(13, 11, 25, 14, "H")
	block(23, 16, 24, 17, "O")
	block(28, 16, 29, 17, "O")
	if hero.awakensFrom then
		block(4, 16, 5, 19, "A")
		block(3, 17, 6, 18, "A")
		block(37, 33, 38, 36, "A")
		block(36, 34, 39, 35, "A")
	end
	local rows: { string } = {}
	for y, row in grid do
		rows[y] = table.concat(row)
	end
	return { rows = rows, palette = palette, aura = visual.aura }
end

local pendingSprites: { [string]: HeroRoster.Hero } = {}
for _, hero in HeroRoster.LaunchHeroes do
	pendingSprites[hero.id] = hero
end
for _, path in HeroRoster.Awakenings do
	pendingSprites[path.evolved.id] = path.evolved
end

type Run = { x: number, y: number, w: number, h: number, color: Color3 }

local runCache: { [string]: { Run } } = {}

-- Horizontal runs of one colour, merged downwards while the next row repeats the same run.
local function runsOf(key: string, sprite: Sprite): { Run }
	local cached = runCache[key]
	if cached then
		return cached
	end
	local runs: { Run } = {}
	local open: { [string]: Run } = {}
	for y, row in sprite.rows do
		local seen: { [string]: Run } = {}
		local x = 1
		while x <= #row do
			local char = string.sub(row, x, x)
			local stop = x
			while string.sub(row, stop + 1, stop + 1) == char do
				stop += 1
			end
			local color = sprite.palette[char]
			if color then
				local id = `{x}:{stop}:{char}`
				local run = open[id] or { x = x - 1, y = y - 1, w = stop - x + 1, h = 0, color = color }
				if run.h == 0 then
					table.insert(runs, run)
				end
				run.h += 1
				seen[id] = run
			end
			x = stop + 1
		end
		open = seen
	end
	runCache[key] = runs
	return runs
end

-- Lookups take a hero id only ("mei_lan"), never a display name, so story dialogue portraits are untouched.
function HeroPixelSprites.has(key: string?): boolean
	return key ~= nil and (sprites[key] ~= nil or pendingSprites[key] ~= nil)
end

-- Draws the sprite standing on the bottom edge of `parent`, as large as fits. Returns nil for unknown keys.
function HeroPixelSprites.render(key: string, parent: Instance?, options: RenderOptions?): Frame?
	local sprite = sprites[key]
	local hero = pendingSprites[key]
	if hero then
		sprite = crossoverSprite(hero)
		sprites[key] = sprite
		pendingSprites[key] = nil
	end
	if not sprite then
		return nil
	end
	local width, height = HeroPixelSprites.WIDTH, HeroPixelSprites.HEIGHT
	local zIndex = if options and options.zIndex then options.zIndex else 1
	local flip = options ~= nil and options.flipX == true
	local tint = if options then options.tint else nil
	local transparency = if options and options.transparency then options.transparency else 0

	local figure = Instance.new("Frame")
	figure.Name = "HeroPixelSprite"
	figure.AnchorPoint = Vector2.new(0.5, 1)
	figure.Position = UDim2.fromScale(0.5, 1)
	figure.Size = UDim2.fromScale(1, 1)
	figure.BackgroundTransparency = 1
	figure.BorderSizePixel = 0
	figure.ZIndex = zIndex
	figure:SetAttribute("SpriteKey", key)
	local ratio = Instance.new("UIAspectRatioConstraint")
	ratio.AspectRatio = width / height
	ratio.Parent = figure

	if sprite.aura and not tint then
		for ring = 1, 3 do
			local glow = Instance.new("Frame")
			glow.Name = "Aura"
			glow.AnchorPoint = Vector2.new(0.5, 0.5)
			glow.Position = UDim2.fromScale(0.5, 0.55)
			glow.Size = UDim2.fromScale(1.3 - ring * 0.22, (1.3 - ring * 0.22) * width / height)
			glow.BackgroundColor3 = sprite.aura
			glow.BackgroundTransparency = 0.9
			glow.BorderSizePixel = 0
			glow.ZIndex = zIndex
			local round = Instance.new("UICorner")
			round.CornerRadius = UDim.new(0.5, 0)
			round.Parent = glow
			glow.Parent = figure
		end
	end

	for _, run in runsOf(key, sprite) do
		local pixel = Instance.new("Frame")
		local x = if flip then width - run.x - run.w else run.x
		pixel.Position = UDim2.fromScale(x / width, run.y / height)
		-- One extra screen pixel hides the seams that rounding leaves between neighbouring runs.
		pixel.Size = UDim2.new(run.w / width, 1, run.h / height, 1)
		pixel.BackgroundColor3 = tint or run.color
		pixel.BackgroundTransparency = transparency
		pixel.BorderSizePixel = 0
		pixel.ZIndex = zIndex
		pixel.Parent = figure
	end

	figure.Parent = parent
	return figure
end

type Catalog = { [string]: Sprite }
type Public = typeof(HeroPixelSprites) & { Sprites: Catalog }

local spriteModule = setmetatable(HeroPixelSprites, {
	__index = function(self: { Sprites: Catalog? }, key: string): Catalog?
		if key ~= "Sprites" then
			return nil
		end
		-- Explicit catalog readers still get the complete ordinary table.
		for id, hero in pendingSprites do
			sprites[id] = crossoverSprite(hero)
		end
		table.clear(pendingSprites)
		self.Sprites = sprites
		return sprites
	end,
})

-- The metatable guarantees a complete catalog whenever the public field is read.
return (spriteModule :: any) :: Public
