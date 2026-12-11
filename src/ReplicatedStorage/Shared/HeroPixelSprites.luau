--!strict

--[[
	Code-authored pixel-art sprites for roster heroes that have no uploaded sprite, in the BossSprites
	format: a 40x48 grid drawn facing right, one character per pixel, "." transparent and every other
	character a key into that sprite's palette. `render` draws the grid with plain Frames (runs of one
	colour are merged), so no asset id or EditableImage is needed.

	HeroSpriteAssets.CreateHeroFigure returns one of these for a hero id listed here, so every hero view
	(Heroes panel, Summoning Hall, arena) shows it without knowing the difference. An uploaded sprite can
	replace one later: register the id in HeroSpriteAssets.Sprites and delete its entry here.
]]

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

HeroPixelSprites.Sprites = {
	-- Lin Mei 林梅: gold and cream robes, long black hair, a crowned red gem, plum blossom at the chest.
	lin_mei = {
		aura = Color3.fromRGB(232, 186, 150),
		palette = {
			b = Color3.fromRGB(216, 150, 148),
			c = Color3.fromRGB(228, 206, 172),
			d = Color3.fromRGB(176, 150, 118),
			G = Color3.fromRGB(224, 192, 120),
			g = Color3.fromRGB(184, 142, 68),
			h = Color3.fromRGB(34, 26, 32),
			j = Color3.fromRGB(214, 208, 196),
			k = Color3.fromRGB(26, 20, 22),
			n = Color3.fromRGB(40, 32, 38),
			p = Color3.fromRGB(206, 96, 118),
			r = Color3.fromRGB(168, 52, 62),
			s = Color3.fromRGB(246, 216, 194),
			w = Color3.fromRGB(246, 240, 226),
		},
		rows = {
			"..............k..r..k...................",
			".............kGGGrGGGk..................",
			"............kggggGggggk.................",
			"...........kGGGGGGGGGGGk................",
			"..........kkggggggggggggkk..............",
			"..........hghhhhhhhhhh..g...............",
			"........khhGsssssssssshhG...............",
			".......khhhgssssssssssshg...............",
			"....k.khhhhhsshhsshhsshk....k...........",
			"......khhhhhssshssshsshk........k.......",
			"......khhhhsbbssssbbshk.......ksk.......",
			".......khhhhssssppsshk......kssk........",
			".....khkhhhhhsssssshk......ksssk........",
			"....khkkhhhhhhhhhhhhk.....kcccck........",
			"....khhhhccccccccccchhh..kccccck........",
			"...khhhhhcccccccccccchh.kcccccck........",
			"...khkhhccccggpggccccchkccccccck........",
			"..khckhcccccpcpcpccccchccccccck.........",
			"..khckhccccpcpGpcpcccchcccccck..........",
			"..khckhhccccpcrcpccccchccccck...........",
			"..khkkhhhcccccpccccccchcccck............",
			"..khkkgGkhccccccccccccckkkk.............",
			"..kkgGggGgkgggrrrggggggh................",
			"...kGknnGwwwwwdwwwwwk.hk................",
			"......knkwwwwwdwwwwwk.hk................",
			".....kjjkwwwwwdwwwwwk.hk................",
			".....kjjkwwwwwdwwwwwwkhk................",
			".....kjjkwwwwwdwwwwwwkhk................",
			".....kjjkwwwwwdwwwwwwkhk................",
			".....kjjkwwwwwdwwwwwwwkk................",
			".....kjjkwwwwwdwwwwwwwkk................",
			".....kjjkwwwwwdwwwwwwwkk................",
			".....kjjkwwwwwdwwwwwwwwk................",
			".....kjjkwwwwwdwwwwwwwwk................",
			".....kjjkwwwwwdwwwwwwwwk................",
			".....kjjkwwwwwdwwwwwwwwwk...............",
			".....kjjkwwwwwdwwwwwwwwwk...............",
			".....kjjkwwwwwdwwwwwwwwwk...............",
			".....kjjkwwwwwdwwwwwwwwwwk..............",
			".....kjjkwwwwwdwwwwwwwwwwk..............",
			".....kjjkwwwwwdwwwwwwwwwwk..............",
			".....kjjkwwwwwdwwwwwwwwwwwk.............",
			".....kjjkwwwwwdwwwwwwwwwwwk.............",
			".........GGGGGGGGGGGGGGGGGk.............",
			"..........kngnnnkkngnnnk................",
			"..........knnnnnkknnnnnk................",
			"...........kkkkk..kkkkk.................",
			"........................................",
		},
	},
	-- Yan Qiu 燕秋: short plum tunic, high tail, a hollow crescent guandao over the shaft.
	yan_qiu = {
		aura = Color3.fromRGB(210, 150, 90),
		palette = {
			b = Color3.fromRGB(196, 110, 120),
			c = Color3.fromRGB(214, 186, 150),
			d = Color3.fromRGB(92, 64, 40),
			G = Color3.fromRGB(220, 170, 90),
			g = Color3.fromRGB(176, 116, 52),
			h = Color3.fromRGB(32, 22, 28),
			k = Color3.fromRGB(28, 18, 24),
			n = Color3.fromRGB(36, 28, 32),
			P = Color3.fromRGB(78, 36, 62),
			p = Color3.fromRGB(132, 64, 96),
			r = Color3.fromRGB(176, 48, 56),
			s = Color3.fromRGB(236, 196, 170),
			w = Color3.fromRGB(255, 248, 240),
		},
		rows = {
			"..................kGGGGk................",
			"...............kGGk....kGGk.............",
			"............kGGgk........kgGGk..........",
			".........kGGgk..............kgGGk.......",
			".......kGGgk.khhhhhhhhkkkkk...dgk.......",
			"......kGgk..khhhhhhhhhk....kkkdgrk......",
			"......kgk..khhhhhhhhhhk......kdgrr......",
			".......k...khhkssssssssk.....kdgkk......",
			"..........khhhkshhsshhsk.....kdgk.......",
			"..........khhhkssssssssk.....kdgk.......",
			"..........khhhkskwsskwsk.....kdgk.......",
			"..........khhhksbssssbsk.....kdgk.......",
			"..........khhhksssppsssk.....kdgk.......",
			"..........khhhkssssssssk.....kdgk.......",
			"..........khhhkkkssskkkkkk...kdgk.......",
			"..........khhhppGGGGGGGGppk..kdgk.......",
			".........kssssppppppppppppk..kdgk.......",
			".........ksssspppppPppppppk..kdgk.......",
			".........ksssspppppPppppppk..kdgk.......",
			".........ksssspppppPppppppk.kkdgk.......",
			".........ksssspppppPppppppkksssgk.......",
			".........ksssspppppPppppppkksssgk.......",
			".........kggggpppppPppppppkksssgk.......",
			"..........kkkkpppppPppppppk.kkdgk.......",
			".............kpppppPppppppk..kdgk.......",
			".............kppppppppppppk..kdgk.......",
			".............kgggggrGgggggk..kdgk.......",
			"..............kcccckkcccck...kdgk.......",
			"..............kcccckkcccck...kdgk.......",
			"..............kcccckkcccck...kdgk.......",
			"..............kcccckkcccck...kdgk.......",
			"..............kcccckkcccck...kdgk.......",
			"..............kcccckkcccck....kk........",
			"..............kcccckkcccck..............",
			"..............kcccckkcccck..............",
			"..............kcccckkcccck..............",
			"..............kcccckkcccck..............",
			"..............kcccckkcccck..............",
			"..............kcccckkcccckk.............",
			".............kggggggkggggggk............",
			".............knnnnnnknnnnnnk............",
			".............knnnnnnknnnnnnk............",
			".............knnnnnnknnnnnnk............",
			".............knnnnnnknnnnnnk............",
			".............knnnnnnknnnnnnk............",
			"..............kkkkkk.kkkkkk.............",
			"........................................",
			"........................................",
		},
	},
	-- Luo Sui 絡穗: hooded charcoal coat, a loop of silver chain.
	luo_sui = {
		aura = Color3.fromRGB(170, 176, 188),
		palette = {
			c = Color3.fromRGB(58, 50, 62),
			d = Color3.fromRGB(32, 28, 36),
			G = Color3.fromRGB(220, 224, 230),
			g = Color3.fromRGB(168, 174, 184),
			k = Color3.fromRGB(20, 16, 22),
			n = Color3.fromRGB(24, 20, 26),
			p = Color3.fromRGB(196, 120, 124),
			r = Color3.fromRGB(176, 52, 48),
			s = Color3.fromRGB(232, 204, 184),
			w = Color3.fromRGB(236, 238, 242),
		},
		rows = {
			"........................................",
			".............kkkkkkkkkkkk...............",
			"............kcccccccccccck..............",
			"............kcccccccccccck..............",
			"............kcddddddddddck..............",
			"............kcddddddddddck..............",
			"............kcddddddddddck..............",
			"..........kkkcddsssssssdck..............",
			".........kdddkddsddsddsdk...............",
			".........kdddkkkskwskwsk................",
			".........kdddk.ksssssssk................",
			".........kdddk.ksrsssrsk................",
			".........kdddk.kssspsssk................",
			".........kdddkkkkkkkkkkkkk.......kkk....",
			".........kdddccccccccccccck..kkkkgGgk...",
			".........kdddccccccccccccckkkssskgdgk...",
			".........kdddcccccdccccccccccssskgggkk..",
			".........kdddcccccdccccccccccssskkkgggk.",
			".........kdddcccccdccccccccccckk..kgdgk.",
			".........kdddcccccdccccccccccck...kgggk.",
			".........kdddcccccdcccccrrrrrrk....kkkk.",
			".........kdddcccccdccccccckkkk.....kGggk",
			".........kdddcrrrrGGrrrrcck........kgdgk",
			".........kdddcccccdccccccck........kgggk",
			"..........kkccccccdccccccck.........kkk.",
			"...........kccccccdccccccck........kgggk",
			"...........kccccccdccccccck........kgdgk",
			"...........kccccccdccccccck........kgggk",
			"...........kccccccdccccccck........kkkk.",
			"...........kccccccdccccccck.......kgggk.",
			"...........kccccccdccccccck.......kgdgk.",
			"...........kccccccdccccccck.......kgggk.",
			"...........kccccccdccccccck......kkkkk..",
			"...........kccccccdccccccckkkk..kgggk...",
			"...........kccccccdccccccckgggk.kgdgk...",
			"...........kccccccdccccccckgdgkkkgggk...",
			"...........kccccccdccccccckggggggkkk....",
			"...........kccccccdccccccckkkkgdgk......",
			"...........kcccccccccccccck..kgggk......",
			"...........kcccccccccccccck...kkk.......",
			"...........kcccccccccccccck.............",
			"...........krrrrrrrrrrrrrrk.............",
			"............kknnnnkknnnnkk..............",
			".............knnnnkknnnnk...............",
			".............knnnnkknnnnk...............",
			".............knnnnkknnnnk...............",
			"..............kkkk..kkkk................",
			"........................................",
		},
	},
	-- Pei Wen 裴文: white and sky-blue scholar's robe, crane fan opened wide.
	pei_wen = {
		aura = Color3.fromRGB(150, 186, 220),
		palette = {
			b = Color3.fromRGB(220, 150, 160),
			C = Color3.fromRGB(46, 82, 130),
			c = Color3.fromRGB(120, 168, 206),
			f = Color3.fromRGB(226, 236, 244),
			G = Color3.fromRGB(236, 214, 150),
			g = Color3.fromRGB(206, 170, 96),
			h = Color3.fromRGB(28, 26, 36),
			k = Color3.fromRGB(24, 28, 40),
			n = Color3.fromRGB(36, 40, 52),
			s = Color3.fromRGB(244, 220, 202),
			w = Color3.fromRGB(246, 248, 252),
		},
		rows = {
			"........................................",
			"........................................",
			"..........kkkkkkkkkk....................",
			".........khhhhhhhhhhk...................",
			".........khhhhhhhhhhk...................",
			"........kkhhhhhhhhhhk...................",
			".......khhhsssssssshk...................",
			".......khhhshhsshhskkkkkkkkkkk..........",
			".......kghhsssssssskfffffffffgkk........",
			"......khhhhskwsskwskffffffffCffgk.......",
			"......khkkksbssssbskffffffffCfffgk......",
			"......khk.ksssbbssskfffffffCfffffgk.....",
			".....khhk.ksssssssskffffffCfffffffgk....",
			".....khhk.ksssssssskfffffCfffffffffgk...",
			".....khhkkkkkssskkkkfffffCfffffffCCfgk..",
			".....khhkwwccccccwwkffffCffffffCCfffgk..",
			".....khhkwwwwwwwwwwkfffCfffffCCffffffgk.",
			".....khhkwwwwCwwwwwkfffCffffCffffffffgk.",
			".....khhkwwwwCwwwwwkffCfffCCffffffffCCgk",
			".....khhkwwwwCwwwwwkfCffCCfffwfCCCCCffgk",
			".....khhkwwwwCwwwwsssfCCfffCcCcfffffffgk",
			".....khhkwwwwCwwwwsssCCCCCCffCffffffffgk",
			".....khhkwwwwCwwwwsssCCCCCCCCCCCCCCCCCCg",
			".....khhkwwwwCwwwwwkCCCCCfffffffffffffgk",
			"......khkggggGgggggkCfCffCCCCfffffffffgk",
			"......khkwwwwCwwwwwkfCfCCffffCCCffffffgk",
			"......khkwwwwCwwwwwkfCfffCffffffCCCCffgk",
			".......kkwwwwCwwwwwkffCfffCCffffffffCgk.",
			"........kwwwwCwwwwwkfffCffffCffffffffgk.",
			"........kwwwwCwwwwwkfffCfffffCCfffffgk..",
			"........kwwwwCwwwwwkffffCffffffCffffgk..",
			"........kwwwwCwwwwwkffffCfffffffCCfgk...",
			"........kwwwwCwwwwwkfffffCffffffffgk....",
			"........kwwwwCwwwwwkffffffCffffffgk.....",
			"........kwwwwCwwwwwkffffffCfffffgk......",
			"........kwwwwCwwwwwkfffffffCfffgk.......",
			"........kwwwwCwwwwwkfffffffCfgkk........",
			"........kwwwwwwwwwwkffffffffgk..........",
			"........kwwwwwwwwwwkkkkkkkkkk...........",
			"........kwwwwwwwwwwk....................",
			"........kwwwwwwwwwwk....................",
			".......kcccccccccccck...................",
			"........kknnnkknnnkk....................",
			".........knnnkknnnk.....................",
			".........knnnkknnnk.....................",
			".........knnnkknnnk.....................",
			"..........kkk..kkk......................",
			"........................................",
		},
	},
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
} :: { [string]: Sprite }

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
	return key ~= nil and HeroPixelSprites.Sprites[key] ~= nil
end

-- Draws the sprite standing on the bottom edge of `parent`, as large as fits. Returns nil for unknown keys.
function HeroPixelSprites.render(key: string, parent: Instance?, options: RenderOptions?): Frame?
	local sprite = HeroPixelSprites.Sprites[key]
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

return HeroPixelSprites
