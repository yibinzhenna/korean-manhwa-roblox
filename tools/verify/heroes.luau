--[[
	Headless check of the hero roster and everything that hangs off a hero id (run with Lune from the repo
	root):

	  lune run tools/verify/heroes.luau          checks
	  lune run tools/verify/heroes.luau --odds   also print the summon chance of every hero

	Roster: legacy and launch heroes, Awakening paths, unique ids, and valid combat definitions.
	Each hero has a technique (names match), a sprite (uploaded, or drawn by Shared/HeroPixelSprites) and
	bond traits that a bond actually counts. Summoning: the tier rates are unchanged and sum to 100, every
	standard hero is in its own tier's pool with an equal share, and a long run of summons lands on those shares.
	Arc IV: Mei Lan (Legendary, heal + ward), Ah Yu (Epic, stun, cannot be stunned), Bai Wuchen (Epic, strike),
	the Witness and Keeper bond, and no hero id written into ProfileSchema.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")

local ROOT = "src/ReplicatedStorage"

-- Loads a ModuleScript from src, resolving `script.Parent.X.Y` requires by file path.
local loaded: { [string]: any } = {}
local function node(path: string): any
	return setmetatable({ __path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return node((string.gsub(path, "/[^/]+$", "")))
			end
			return node(`{path}/{key}`)
		end,
	})
end
local Color3 = {
	fromRGB = function(r: number, g: number, b: number): any
		return { R = r / 255, G = g / 255, B = b / 255 }
	end,
}
local function load(path: string): any
	if loaded[path] == nil then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				Color3 = Color3,
				game = {
					GetService = function(_, name: string)
						return node(`src/{name}`)
					end,
				},
				require = function(target: any): any
					return load(target.__path)
				end,
			},
		})()
	end
	return loaded[path]
end

local HeroRoster = load(`{ROOT}/HeroRoster`)
local BondConfig = load(`{ROOT}/BondConfig`)
local Techniques = load(`{ROOT}/Shared/Techniques`)
local SummoningConfig = load(`{ROOT}/Shared/SummoningConfig`)
local HeroPixelSprites = load(`{ROOT}/Shared/HeroPixelSprites`)
local HeroSpriteAssets = load(`{ROOT}/HeroSpriteAssets`)
local BattleConfig = load(`{ROOT}/BattleConfig`)
local TowerCampaignConfig = load(`{ROOT}/Shared/TowerCampaignConfig`)

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function equal(actual: any, expected: any, what: string)
	check(actual == expected, `{what}: got {tostring(actual)}, expected {tostring(expected)}`)
end

-- Roster ------------------------------------------------------------------------------------------
local LEGACY_IDS = {
	"lin_mei",
	"elder_yun",
	"bai_song",
	"hua_xian",
	"elder_shen",
	"zhang_qing",
	"song_yuan",
	"feng_yu",
	"he_lan",
	"tang_lian",
	"tang_gang",
	"tang_yao",
	"tang_patriarch",
	"tang_xiu",
	"general_wei",
	"xue_ying",
	"mo_gu",
	"xue_mo",
	"mei_lan",
	"ah_yu",
	"wuchen",
	"luo_jing",
	"qiao_ren",
}
local LAUNCH_SIZE = 56
local AWAKENING_COUNT = 14
local POOLS = { Rare = 18, Epic = 21, Legendary = 10, Mythic = 5 }
local WEAPONS = { Jian = 1, Spear = 1, Guandao = 1, Fan = 1, Needles = 1, Saber = 1, Staff = 1, Claw = 1, Chain = 1 }
local HEADGEAR = { Topknot = 1, Crown = 1, Hood = 1, Veil = 1, BambooHat = 1, LongHair = 1, Helm = 1, Bun = 1 }

local SERIES = {
	{
		"Lookism",
		1,
		99,
		{
			{ "Gun Park", 5 },
			{ "Daniel Park (Big)", 5 },
			{ "Goo Kim", 5 },
			{ "Daniel Park (Little)", 3 },
			{ "Johan Seong", 3 },
			{ "Vasco", 3 },
			{ "Zack Lee", 3 },
			{ "Eli Jang", 3 },
			{ "Jay Hong", 2 },
			{ "Warren Chae", 2 },
			{ "Doo Lee", 1 },
			{ "Logan Lee", 1 },
			{ "Samuel Seo", 4 },
		},
	},
	{
		"Solo Leveling",
		100,
		199,
		{
			{ "Sung Jinwoo", 5 },
			{ "Beru", 4 },
			{ "Igris", 4 },
			{ "Cha Hae-In", 4 },
			{ "Choi Jong-In", 3 },
			{ "Woo Jinchul", 3 },
			{ "Yoo Jinho", 2 },
			{ "Iron", 2 },
			{ "E-Rank Hunter", 1 },
			{ "Guild Porter", 1 },
		},
	},
	{
		"unOrdinary",
		200,
		299,
		{
			{ "Seraphina", 5 },
			{ "John Doe", 5 },
			{ "Arlo", 4 },
			{ "Remi", 3 },
			{ "Blyke", 3 },
			{ "Isen", 3 },
			{ "Cecile", 2 },
			{ "Zeke", 2 },
			{ "Turf Guard", 1 },
		},
	},
	{
		"Omniscient Reader's Viewpoint",
		300,
		399,
		{
			{ "Kim Dokja", 4 },
			{ "Yoo Joonghyuk", 4 },
			{ "Han Sooyoung", 3 },
			{ "Jung Heewon", 3 },
			{ "Lee Hyunsung", 3 },
			{ "Lee Gilyoung", 2 },
			{ "Shin Yoosung", 2 },
			{ "Subway Survivor", 1 },
		},
	},
	{
		"Eleceed",
		400,
		499,
		{
			{ "Kayden Break", 5 },
			{ "Kartein", 3 },
			{ "Jiwoo Seo", 4 },
			{ "Jisuk Yoo", 3 },
			{ "Subin Lee", 3 },
			{ "Wooin", 3 },
			{ "Sucheon Kang", 2 },
			{ "Academy Rookie", 1 },
		},
	},
	{
		"The Beginning After the End",
		500,
		599,
		{
			{ "Arthur Leywin", 4 },
			{ "Tessia Eralith", 3 },
			{ "Sylvie", 3 },
			{ "Jasmine Flamesworth", 3 },
			{ "Elijah Knight", 2 },
			{ "Xyrus Apprentice", 1 },
		},
	},
	{ "The Boxer", 600, 601, { { "Yu", 3 }, { "J", 4 } } },
}

local TIER_BY_STARS = { "D", "C", "B", "A", "S", "S+" }
local expectedLaunch: { [string]: boolean } = {}
local artKeys: { [string]: boolean } = {}
local function checkArt(hero: any, expectedKey: string, expectedPath: string)
	equal(hero.artKey, expectedKey, `{hero.id}: art key`)
	check(not artKeys[expectedKey], `{hero.id}: repeated art key {expectedKey}`)
	artKeys[expectedKey] = true
	equal(HeroSpriteAssets.GetArtKey(hero.name), expectedKey, `{hero.id}: art key by display name`)
	equal(HeroSpriteAssets.GetArtPath(hero.id), expectedPath, `{hero.id}: source art path`)
	check(HeroPixelSprites.has(hero.id), `{hero.id}: no placeholder art`)
end

for _, group in SERIES :: { any } do
	local series, first, last, expected = group[1], group[2], group[3], group[4]
	for i, entry in expected do
		local serial = first + i - 1
		local id = string.format("char_%04d", serial)
		local hero = assert(HeroRoster.getHero(id), `missing launch hero {id}`)
		local name, stars = entry[1], entry[2]
		check(serial <= last, `{id}: outside {series} block`)
		equal(hero.name, name, `{id}: launch display name`)
		equal(hero.series, series, `{id}: series`)
		equal(hero.stars, stars, `{id}: stars`)
		equal(hero.tier, TIER_BY_STARS[stars], `{id}: tier`)
		checkArt(hero, id, `art/characters/{id}/idle.png`)
		expectedLaunch[id] = true
	end
end
equal(#HeroRoster.LaunchHeroes, LAUNCH_SIZE, "launch roster size")
for _, hero in HeroRoster.LaunchHeroes do
	check(expectedLaunch[hero.id], `{hero.id}: unexpected or duplicate launch hero`)
	expectedLaunch[hero.id] = nil
end
equal(next(expectedLaunch), nil, "all expected launch heroes are in LaunchHeroes")

local allHeroes = table.clone(HeroRoster.Heroes)
for _, hero in HeroRoster.LaunchHeroes do
	check(table.find(HeroRoster.Heroes, hero) == nil, `{hero.id}: crossover hero appears in the legacy recruit list`)
	table.insert(allHeroes, hero)
end
local expectedAwakenings = {
	char_0002 = { "Daniel Park (Big Ultra Instinct)", 6 },
	char_0003 = { "Goo Kim (50 Technique Moonlight)", 6 },
	char_0004 = { "Daniel Park (Trained)", 6 },
	char_0005 = { "Johan Seong (Legend)", 6 },
	char_0006 = { "Vasco (Justice)", 4 },
	char_0008 = { "Eli Jang (Hostel)", 4 },
	char_0009 = { "Jay Hong (Systema)", 3 },
	char_0010 = { "Warren Chae (Manager's Right Hand)", 5 },
	char_0100 = { "Sung Jinwoo (Shadow Monarch)", 6 },
	char_0201 = { "John (Berserk)", 6 },
	char_0300 = { "Kim Dokja (Demon King)", 6 },
	char_0400 = { "Kayden Break (Awakened)", 6 },
	char_0500 = { "Arthur Leywin (Aether Core)", 6 },
	char_0600 = { "Yu (Awakened)", 6 },
}
local sixStarByMaterial: { [string]: boolean } = {}
local awakeningCount = 0
for baseId, expected in expectedAwakenings do
	local path = assert(HeroRoster.getAwakening(baseId), `missing Awakening for {baseId}`)
	local base = HeroRoster.getHero(baseId)
	local evolved = path.evolved
	equal(path.baseId, baseId, `{baseId}: path source`)
	equal(evolved.awakensFrom, baseId, `{baseId}: evolved source`)
	equal(evolved.series, base.series, `{baseId}: evolved series`)
	equal(evolved.name, expected[1], `{baseId}: evolved name`)
	equal(evolved.stars, expected[2], `{baseId}: evolved stars`)
	equal(evolved.tier, TIER_BY_STARS[evolved.stars], `{baseId}: evolved tier`)
	equal(path.materialId, HeroRoster.AWAKENING_MATERIAL_BY_SERIES[base.series], `{baseId}: series material`)
	if evolved.stars == 6 then
		equal(path.materialCost, 3, `{baseId}: six-star material cost`)
		equal(path.shardCost, 30, `{baseId}: six-star shard cost`)
		sixStarByMaterial[path.materialId] = true
	end
	equal(HeroRoster.getAwakening(evolved.id), nil, `{baseId}: no recursive Awakening`)
	check(table.find(HeroRoster.Heroes, evolved) == nil, `{baseId}: evolved hero appears in the recruit list`)
	equal(path.requirement, if baseId == "char_0005" then "legendTrialCleared" else nil, `{baseId}: requirement`)
	equal(HeroRoster.canAwaken(baseId), baseId ~= "char_0005", `{baseId}: default Awakening access`)
	checkArt(evolved, baseId .. "_evolved", `art/characters/{baseId}/evolved.png`)
	table.insert(allHeroes, evolved)
end
for baseId in HeroRoster.Awakenings do
	awakeningCount += 1
	check(expectedAwakenings[baseId] ~= nil, `{baseId}: unexpected Awakening`)
end
equal(awakeningCount, AWAKENING_COUNT, "Awakening paths")
for _, world in TowerCampaignConfig.Worlds do
	local materialId = world.stages[6].firstClearRewards.awakeningMaterialId
	check(materialId and sixStarByMaterial[materialId], `{world.id}: Act 6 pays for a six-star Awakening`)
end
check(not HeroRoster.canAwaken("char_0005", {}), "Legend requires its completed trial")
check(not HeroRoster.canAwaken("char_0005", { legendTrialCleared = false }), "a failed trial does not unlock Legend")
check(HeroRoster.canAwaken("char_0005", { legendTrialCleared = true }), "a cleared trial unlocks Legend")
check(not HeroRoster.canAwaken("lin_mei", { legendTrialCleared = true }), "a legacy hero has no Awakening path")
for _, id in LEGACY_IDS do
	check(HeroRoster.isHero(id), `legacy id {id} must keep loading from saves`)
end
equal(#HeroRoster.Heroes, #LEGACY_IDS, "legacy roster size")
local seen: { [string]: boolean } = {}
local pools: { [string]: { string } } = {}
for _, hero in allHeroes do
	local id = hero.id
	local pattern = if not hero.series
		then "^[%l_]+$"
		elseif hero.awakensFrom then "^char_%d%d%d%d_awakened$"
		else "^char_%d%d%d%d$"
	check(
		type(id) == "string" and string.match(id, pattern) ~= nil,
		`hero id "{tostring(id)}" is not stable snake_case`
	)
	check(not seen[id], `hero id {id} appears twice`)
	seen[id] = true
	check(HeroRoster.getHero(id) == hero and HeroRoster.isHero(id), `{id}: getHero / isHero`)
	if hero.series then
		check(#hero.name >= 1 and #hero.title >= 3 and hero.chineseName == "", `{id}: crossover display fields`)
	else
		check(
			#hero.name >= 3 and #hero.chineseName >= 6 and #hero.title >= 3,
			`{id}: name, hanzi name or title missing`
		)
	end
	check(HeroRoster.Factions[hero.faction] ~= nil, `{id}: unknown faction {hero.faction}`)
	check(HeroRoster.Rarities[hero.rarity] ~= nil, `{id}: unknown rarity {hero.rarity}`)
	check(HeroRoster.Styles[hero.style] ~= nil, `{id}: unknown style {hero.style}`)
	check(string.find(hero.roles, " / ", 1, true) ~= nil, `{id}: roles "{hero.roles}" is not "Weapon / Role"`)
	for _, stat in HeroRoster.STAT_ORDER do
		local value = hero.base[stat]
		check(type(value) == "number" and value > 0 and value < 5000, `{id}: base {stat} {tostring(value)}`)
	end
	equal(#hero.passives, 3, `{id}: passives`)
	for index, threshold in { 25, 100, 200 } do
		local passive = hero.passives[index]
		check(passive and passive.unlockLevel == threshold, `{id}: passive {index} does not unlock at Lv {threshold}`)
		check(passive and #passive.name >= 3 and #passive.description >= 3, `{id}: passive {index} has no text`)
	end
	check(WEAPONS[hero.visual.weapon] ~= nil, `{id}: unknown weapon shape {hero.visual.weapon}`)
	check(HEADGEAR[hero.visual.headgear] ~= nil, `{id}: unknown headgear {hero.visual.headgear}`)
	local stats = HeroRoster.computeStats(id, 1, 1)
	check(stats.ATK > 0 and stats.HP > 0 and HeroRoster.computeCP(stats) > 0, `{id}: stats at Lv 1`)
	if hero.series and not hero.awakensFrom and not HeroRoster.isLimitedExclusive(id) then
		pools[hero.rarity] = pools[hero.rarity] or {}
		table.insert(pools[hero.rarity], id)
	end

	-- Technique: one per hero, same names as the roster shows.
	local technique = Techniques.get(id)
	check(technique ~= nil, `{id} has no technique`)
	if technique then
		equal(technique.hanzi, hero.techniqueHanzi, `{id}: technique hanzi`)
		equal(technique.english, hero.techniqueName, `{id}: technique name`)
		equal(hero.active.name, hero.techniqueName, `{id}: active skill name`)
		check(table.find(Techniques.KINDS, technique.kind) ~= nil, `{id}: technique kind {technique.kind}`)
		check(technique.power > 0 and technique.power <= 2.5, `{id}: technique power {technique.power}`)
		check(technique.energyCost >= 80 and technique.energyCost <= Techniques.ENERGY_CAP, `{id}: energy cost`)
		check(technique.chargeTurns == nil, `{id}: a hero technique gathers force`)
		check(technique.shield == nil or technique.kind == "heal", `{id}: a ward on a {technique.kind}`)
	end
	check(Techniques.ByBoss[id] == nil, `{id} is also a boss id`)

	-- Sprite: its own upload, its own pixel sprite, or (the older heroes) its faction's representative.
	local exact = HeroSpriteAssets.GetExactKey(id) ~= nil
	local pixel = HeroPixelSprites.has(id)
	check(exact or pixel or HeroSpriteAssets.HasSprite(id, hero.faction), `{id} has no sprite`)
	check(hero.series ~= nil or not (exact and pixel), `{id} has both an uploaded and a pixel sprite`)

	-- Bonds: the hero's faction and style each feed exactly one bond.
	local feeds = { Faction = 0, Trait = 0 }
	for _, bond in BondConfig.Bonds do
		if
			(bond.kind == "Faction" and bond.key == hero.faction) or (bond.kind == "Trait" and bond.key == hero.style)
		then
			feeds[bond.kind] += 1
		end
	end
	equal(feeds.Faction, 1, `{id}: faction bonds`)
	equal(feeds.Trait, 1, `{id}: style bonds`)
end
for _, id in HeroRoster.STARTERS do
	check(seen[id], `starter {id} is not in the roster`)
end

-- Pixel sprites -------------------------------------------------------------------------------------
local pixelSprites = 0
for key, sprite in HeroPixelSprites.Sprites do
	pixelSprites += 1
	check(seen[key], `pixel sprite {key} is not a roster hero`)
	equal(#sprite.rows, HeroPixelSprites.HEIGHT, `{key}: rows`)
	local used: { [string]: boolean } = {}
	local opaque, runs = 0, 0
	local left, right, top, bottom = math.huge, 0, math.huge, 0
	for y, row in sprite.rows do
		equal(#row, HeroPixelSprites.WIDTH, `{key}: width of row {y}`)
		local previous = "."
		for x = 1, #row do
			local char = string.sub(row, x, x)
			if char ~= "." then
				check(sprite.palette[char] ~= nil, `{key}: "{char}" at {x},{y} is not in the palette`)
				used[char] = true
				opaque += 1
				left, right, top, bottom = math.min(left, x), math.max(right, x), math.min(top, y), math.max(bottom, y)
				if char ~= previous then
					runs += 1
				end
			end
			previous = char
		end
	end
	for char in sprite.palette do
		check(#char == 1 and used[char], `{key}: palette colour "{char}" is never drawn`)
	end
	check(opaque >= 500, `{key}: only {opaque} pixels drawn`)
	-- A figure, not a speck: most of the height, standing on the ground, inside the grid.
	check(bottom - top + 1 >= 40 and bottom >= HeroPixelSprites.HEIGHT - 2, `{key}: figure spans rows {top}..{bottom}`)
	check(right - left + 1 >= 20, `{key}: figure spans columns {left}..{right}`)
	-- Each run is one Frame at most; a hero card must stay cheap to build.
	check(runs <= 700, `{key}: {runs} runs to draw`)
	check(sprite.aura ~= nil, `{key}: no aura colour`)
end
equal(pixelSprites, 5 + LAUNCH_SIZE + AWAKENING_COUNT, "pixel sprites")
check(not HeroPixelSprites.has("Mei Lan") and not HeroPixelSprites.has(nil), "pixel sprites answer to a display name")
for _, path in { `{ROOT}/Shared/HeroPixelSprites.luau`, `{ROOT}/HeroRoster.luau`, `{ROOT}/BondConfig.luau` } do
	check(string.find(fs.readFile(path), "rbxassetid", 1, true) == nil, `{path} names an asset id`)
end

-- Limited heroes ----------------------------------------------------------------------------------
do
	local legacy = { luo_jing = "ward_damage", qiao_ren = "guard_backline" }
	equal(#HeroRoster.EXCLUSIVE_IDS, 2, "exclusive hero count")
	check(not HeroRoster.isLimitedExclusive(nil), "nil is not a limited hero")
	check(not HeroRoster.isLimitedExclusive("missing"), "unknown id is not a limited hero")
	check(not HeroRoster.isLimitedExclusive("lin_mei"), "standard hero is not limited")

	local low, high = math.huge, 0
	for _, hero in HeroRoster.Heroes do
		if hero.rarity == "Legendary" and hero.availability ~= "legacy" then
			local cp = HeroRoster.computeCP(HeroRoster.computeStats(hero.id, 1, 1))
			low, high = math.min(low, cp), math.max(high, cp)
		end
	end
	for id, effect in legacy do
		local hero = HeroRoster.getHero(id)
		check(hero and hero.availability == "legacy" and hero.rarity == "Legendary", `{id}: legacy Legendary`)
		check(hero and hero.passives[1].effect == effect, `{id}: tactical passive`)
		check(not HeroRoster.isLimitedExclusive(id), `{id}: retired from Limited`)
		check(not SummoningConfig.isStandardHero(id), `{id}: retired from Standard`)
		check(not SummoningConfig.getOdds(id, true).featuredTierSize, `{id}: no Limited featured odds`)
		check(not SummoningConfig.getOdds(id, false).featuredTierSize, `{id}: no Standard featured odds`)
		check(HeroPixelSprites.has(id), `{id}: own pixel sprite`)
		local cp = HeroRoster.computeCP(HeroRoster.computeStats(id, 1, 1))
		check(cp >= low and cp <= high, `{id}: CP {cp} outside Legendary peer range {low}..{high}`)
		check(not table.find(HeroRoster.STARTERS, id), `{id}: not a starter`)
		check(not table.find(SummoningConfig.wishPool(), id), `{id}: omitted from Wish pool`)
		check(not SummoningConfig.isValidWish(id), `{id}: cannot be set as a Wish`)
		equal(SummoningConfig.sanitize({ wish = id }, 0).wish, "", `{id}: saved legacy Wish is dropped`)
	end

	local server = fs.readFile("src/ServerScriptService/HeroLineupService.server.luau")
	local picker = string.match(server, "local function pickWeightedHero(.-)local function isSlot") or ""
	check(
		string.find(picker, "not HeroRoster.isLimitedExclusive(def.id) and filter(def.id)", 1, true) ~= nil,
		"shared recruit and archive picker excludes limited heroes"
	)
end

-- Arc IV heroes ---------------------------------------------------------------------------------------
do
	local mei, yu, bai = HeroRoster.getHero("mei_lan"), HeroRoster.getHero("ah_yu"), HeroRoster.getHero("wuchen")
	check(mei and yu and bai, "an Arc IV hero is missing")
	if mei and yu and bai then
		equal(mei.rarity, "Legendary", "Mei Lan rarity")
		equal(mei.chineseName, "梅蘭", "Mei Lan hanzi")
		equal(yu.rarity, "Epic", "Ah Yu rarity")
		equal(yu.chineseName, "阿語", "Ah Yu hanzi")
		check(bai.rarity == "Epic" or bai.rarity == "Rare", `Bai Wuchen rarity {bai.rarity}`)
		equal(bai.faction, "Blood", "Bai Wuchen faction")
		equal(string.match(mei.roles, "/ (%a+)$"), "Support", "Mei Lan role")
		local heal, stun, strike = Techniques.get("mei_lan"), Techniques.get("ah_yu"), Techniques.get("wuchen")
		check(heal.kind == "heal" and heal.shield and heal.shield > 0, "Mei Lan's technique is not heal + ward")
		equal(stun.kind, "stun", "Ah Yu technique kind")
		equal(stun.hanzi, "據實", "Ah Yu technique hanzi")
		check(strike.kind == "strike" or strike.kind == "sweep", "Bai Wuchen is not a damage dealer")
		for _, id in { "mei_lan", "ah_yu", "wuchen" } do
			check(HeroPixelSprites.has(id), `{id} has no pixel sprite`)
		end
		-- Not stronger than the rarity above: base stats under every Mythic's total.
		local function total(hero: any): number
			local stats = HeroRoster.computeStats(hero.id, 100, 1)
			return HeroRoster.computeCP(stats)
		end
		for _, hero in HeroRoster.Heroes do
			if hero.rarity == "Mythic" then
				check(total(mei) < total(hero), `Mei Lan out-powers the Mythic {hero.id}`)
			end
			if hero.rarity == "Legendary" and hero.id ~= "mei_lan" then
				check(total(yu) < total(hero) and total(bai) < total(hero), `an Arc IV Epic out-powers {hero.id}`)
			end
		end
	end

	-- Mei Lan's cast: every living ally healed and warded, the fallen left alone, amounts from her ATK.
	local function fighter(uid: string, hp: number): any
		return { uid = uid, hp = hp, maxHp = 1000, atk = 200, def = 50 }
	end
	local allies = { fighter("a1", 400), fighter("a2", 0), fighter("a3", 1000) }
	local technique = Techniques.get("mei_lan")
	local results = Techniques.resolve(technique, allies[1], allies, { fighter("e1", 500) }, function()
		return 0.5
	end)
	equal(#results, 2, "Mei Lan cast: results")
	for _, result in results do
		check(result.targetId ~= "a2", "Mei Lan's cast reached a fallen ally")
		equal(result.heal, math.floor(200 * technique.power), "Mei Lan cast: heal")
		equal(result.shield, math.floor(200 * technique.shield), "Mei Lan cast: ward")
		check(result.damage == nil and result.stunTurns == nil, "Mei Lan's cast hurts someone")
	end
	check(technique.power + technique.shield <= 1.4, "Mei Lan's heal + ward is worth more than 140% ATK a cast")
	local clean = Techniques.sanitizeResults(results)
	check(#clean == 2 and clean[1].heal == results[1].heal and clean[1].shield == results[1].shield, "sanitized cast")
	-- The other heals are unchanged: no ward.
	local plain = Techniques.resolve(Techniques.get("elder_shen"), allies[1], allies, {}, function()
		return 0.5
	end)
	check(plain[1].heal ~= nil and plain[1].shield == nil, "Elder Shen's heal gained a ward")

	-- Ah Yu cannot be stunned, in the arena and in the story sims (both build units with BattleConfig).
	equal(Techniques.Unblinking.ah_yu, true, "Ah Yu unblinking")
	local squad = {}
	for slot, template in BattleConfig.StarterSquad do
		squad[slot] = table.clone(template)
	end
	squad[2].id = "ah_yu"
	local unblinking = 0
	for id in Techniques.Unblinking do
		unblinking += 1
		check(seen[id], `unblinking {id} is not a roster hero`)
	end
	equal(unblinking, 1, "unblinking heroes")
	for _, stage in { 3, 7, 12 } do
		-- Stages whose bosses stun (Ash Bell Strike, Frost Palm, Soul Lantern).
		local state = 12345 + stage
		local function random(): number
			state = (state * 1103515245 + 12345) % 2147483648
			return state / 2147483648
		end
		local battle = BattleConfig.newBattle(BattleConfig.buildSquad(squad, 30), BattleConfig.buildStoryEnemies(stage))
		local yuUnit: any = nil
		for _, unit in battle.units do
			if unit.side == "ally" then
				check((unit.id == "ah_yu") == (unit.stunGuard > 0), `{unit.id} starts with stunGuard {unit.stunGuard}`)
				if unit.id == "ah_yu" then
					yuUnit = unit
				end
			else
				equal(unit.stunGuard, 0, `enemy {unit.id} stunGuard`)
			end
		end
		local stuns = 0
		for _ = 1, 40 do
			for _, actor in BattleConfig.turnOrder(battle) do
				local action = BattleConfig.act(battle, actor, random)
				for _, result in if action and action.results then action.results else {} do
					if result.stunTurns then
						stuns += 1
						check(result.targetId ~= yuUnit.uid, `Ah Yu was stunned at story stage {stage}`)
					end
				end
				check(yuUnit.stun == 0, `Ah Yu lost a turn at story stage {stage}`)
				check(yuUnit.hp <= 0 or yuUnit.stunGuard > 1e8, "Ah Yu's guard ran out")
			end
			if BattleConfig.outcome(battle) then
				break
			end
		end
	end
end

-- Bonds -------------------------------------------------------------------------------------------
do
	local ids: { [string]: boolean } = {}
	local sworn = 0
	for _, bond in BondConfig.Bonds do
		check(not ids[bond.id], `bond id {bond.id} appears twice`)
		ids[bond.id] = true
		check(#bond.hanzi >= 3 and #bond.name >= 3, `{bond.id}: name or hanzi missing`)
		local previous = 1
		for _, tier in bond.tiers do
			check(
				tier.count > previous and tier.count <= HeroRoster.TEAM_SIZE,
				`{bond.id}: tier at {tier.count} heroes`
			)
			previous = tier.count
			for stat, value in tier.bonus do
				check(table.find(HeroRoster.STAT_ORDER, stat) ~= nil, `{bond.id}: unknown stat {stat}`)
				check(value > 0 and value <= 0.25, `{bond.id}: bonus {stat} {value}`)
			end
		end
		if bond.kind == "Faction" then
			check(HeroRoster.Factions[bond.key] ~= nil, `{bond.id}: unknown faction {bond.key}`)
			check(bond.heroes == nil, `{bond.id}: a faction bond names heroes`)
		elseif bond.kind == "Trait" then
			check(HeroRoster.Styles[bond.key] ~= nil, `{bond.id}: unknown style {bond.key}`)
			check(bond.heroes == nil, `{bond.id}: a style bond names heroes`)
		else
			equal(bond.kind, "Sworn", `{bond.id}: kind`)
			sworn += 1
			local named: { [string]: boolean } = {}
			for _, heroId in bond.heroes or {} do
				check(seen[heroId] and not named[heroId], `{bond.id}: hero {heroId} unknown or named twice`)
				named[heroId] = true
			end
			check(bond.heroes and #bond.heroes >= previous, `{bond.id}: top tier needs more heroes than it names`)
		end
	end
	check(sworn <= 1, `{sworn} sworn bonds (at most one new bond)`)
	equal(#BondConfig.Bonds, 9, "bond count")

	local function active(heroIds: { string }): any
		for _, bond in BondConfig.evaluate(heroIds) do
			if bond.id == "witness_and_keeper" then
				return bond
			end
		end
		return nil
	end
	check(active({ "mei_lan" }) == nil, "Witness and Keeper wakes with one hero")
	check(active({ "mei_lan", "mei_lan", "bai_song" }) == nil, "a hero listed twice counts twice")
	check(
		active({ "lin_mei", "elder_yun", "bai_song", "hua_xian" }) == nil,
		"Witness and Keeper wakes without its heroes"
	)
	local two = active({ "ah_yu", "lin_mei", "tang_lian" })
	check(two and two.count == 2 and two.tierCount == 2 and two.nextCount == 3, "Witness and Keeper at two heroes")
	local three = active({ "ah_yu", "lin_mei", "mei_lan", "wuchen", "xue_mo" })
	check(three and three.count == 3 and three.tierCount == 3 and three.nextCount == nil, "Witness and Keeper at three")
	-- Team maths: the sworn bond adds to the multipliers like any other, and old lineups are unchanged.
	local function entries(heroIds: { string }): { any }
		local list = {}
		for _, id in heroIds do
			table.insert(list, { heroId = id, level = 50, stars = 1 })
		end
		return list
	end
	local team = BondConfig.computeTeam(entries({ "ah_yu", "lin_mei", "mei_lan", "wuchen", "xue_mo" }))
	-- Mount Hua x3 (+12% ATK at 2), Blood x2 (+15% HP), Arcane x3 (+18% ATK, +6% SPD), Sworn x3 (+10% HP, +12% DEF).
	check(math.abs(team.multipliers.ATK - 1.3) < 1e-9, `Arc IV team ATK multiplier {team.multipliers.ATK}`)
	check(math.abs(team.multipliers.HP - 1.25) < 1e-9, `Arc IV team HP multiplier {team.multipliers.HP}`)
	check(math.abs(team.multipliers.DEF - 1.12) < 1e-9, `Arc IV team DEF multiplier {team.multipliers.DEF}`)
	local old = BondConfig.computeTeam(entries(HeroRoster.STARTERS))
	for _, bond in old.activeBonds do
		check(bond.kind ~= "Sworn", "the starter lineup woke a sworn bond")
	end
	equal(
		#BondConfig.getProgress({}),
		#BondConfig.Bonds + #BondConfig.SeriesBonds + 1,
		"bond progress rows include Rift Alliance"
	)
end

-- Favoured hero -----------------------------------------------------------------------------------
do
	local SHARE = SummoningConfig.FEATURED_SHARE
	check(SHARE > 0 and SHARE < 1, "FEATURED_SHARE must be between 0 and 1")
	local eligible = 0
	for _, rarityId in SummoningConfig.FEATURED_RARITIES do
		check(pools[rarityId] ~= nil and #pools[rarityId] > 1, `favoured tier {rarityId} needs two heroes or more`)
		eligible += #(pools[rarityId] or {})
	end
	for _, junk in { 0 / 0, math.huge, -math.huge, "3", true, {} } :: { any } do
		check(SummoningConfig.featuredFor(junk) == nil, `featuredFor({tostring(junk)}) must be nil`)
	end
	check(SummoningConfig.featuredFor(nil) == nil, "featuredFor(nil) must be nil")
	-- Every eligible hero gets a week, once per cycle, and the same week always names the same hero.
	local seenInCycle: { [string]: number } = {}
	for weekId = 3000, 3000 + eligible - 1 do
		local id = SummoningConfig.featuredFor(weekId) :: string
		check(not HeroRoster.isLimitedExclusive(id), `week {weekId} favours an exclusive hero`)
		local hero = HeroRoster.getHero(id)
		check(
			hero ~= nil and table.find(SummoningConfig.FEATURED_RARITIES, hero.rarity) ~= nil,
			`week {weekId} favours {tostring(id)}, not a favoured tier`
		)
		equal(SummoningConfig.featuredFor(weekId), id, `week {weekId} is stable`)
		equal(SummoningConfig.featuredFor(weekId + eligible), id, `week {weekId} repeats a cycle later`)
		equal(SummoningConfig.featuredFor(weekId + 0.5), id, `week {weekId} ignores fractions`)
		seenInCycle[id] = (seenInCycle[id] or 0) + 1
	end
	local distinct = 0
	for _, times in seenInCycle do
		distinct += 1
		equal(times, 1, "a hero is favoured once per cycle")
	end
	equal(distinct, eligible, "every Legendary and Mythic hero gets a week")

	math.randomseed(20261212)
	local function random(): number
		return math.random()
	end
	local ROLLS = 300000
	for _, featured in
		{ SummoningConfig.featuredFor(3000) :: string, SummoningConfig.featuredFor(3000 + eligible - 1) :: string }
	do
		local tier = (HeroRoster.getHero(featured) :: any).rarity
		local byHero: { [string]: number } = {}
		local byRarity: { [string]: number } = {}
		for _ = 1, ROLLS do
			local roll = SummoningConfig.rollBatch(random, 0, 1, nil, featured)[1]
			local hero = HeroRoster.getHero(roll.heroId)
			check(hero ~= nil and hero.rarity == roll.rarity, `favoured week summoned {roll.heroId} as {roll.rarity}`)
			byHero[roll.heroId] = (byHero[roll.heroId] or 0) + 1
			byRarity[roll.rarity] = (byRarity[roll.rarity] or 0) + 1
		end
		for _, rarityId in HeroRoster.RarityOrder do
			local rate = SummoningConfig.Rates[rarityId] / 100
			local measured = (byRarity[rarityId] or 0) / ROLLS
			check(
				math.abs(measured - rate) <= 0.004,
				`favoured week: {rarityId} is {measured * 100}% of summons, rate {rate * 100}%`
			)
			local inTier = byRarity[rarityId] or 0
			for _, id in pools[rarityId] do
				local got = (byHero[id] or 0) / math.max(inTier, 1)
				local want = if rarityId ~= tier
					then 1 / #pools[rarityId]
					elseif id == featured then SHARE
					else (1 - SHARE) / (#pools[rarityId] - 1)
				check(
					math.abs(got - want) <= math.max(0.02, want * 0.15),
					`favoured {featured}: {id} is {got * 100}% of {rarityId}, expected {want * 100}%`
				)
			end
		end
	end
	-- The first 10x keeps its ten different heroes whoever is favoured.
	local featured = SummoningConfig.featuredFor(3000) :: string
	for _ = 1, 200 do
		local spread = SummoningConfig.rollBatch(random, 0, SummoningConfig.MULTI_COUNT, 0, featured)
		local used: { [string]: boolean } = {}
		for _, roll in spread do
			check(not used[roll.heroId], "the first 10x repeated a hero in a favoured week")
			used[roll.heroId] = true
		end
	end
	-- A hero id that is not in the roll's tier, or not a hero, changes nothing.
	for _, bogus in { "nobody", pools.Rare[1] } do
		local roll = SummoningConfig.rollBatch(random, 0, 1, nil, bogus)[1]
		check(HeroRoster.getHero(roll.heroId) ~= nil, `favoured id {bogus} broke a summon`)
	end

	local service = (
		string.gsub(fs.readFile("src/ServerScriptService/Summoning/SummoningService.server.luau"), "%s+", " ")
	)
	check(
		string.find(service, "SummoningConfig.featuredFor(TowerConfig.getWeekId(os.time()))", 1, true) ~= nil,
		"the server must pick the favoured hero from its own clock"
	)
	check(
		string.find(service, "state.pity, pullCount, state.totalPulls, featuredHero(), state.wish)", 1, true) ~= nil,
		"summons must roll with the favoured hero"
	)
	check(string.find(service, "featuredHeroId = featuredHero()", 1, true) ~= nil, "the snapshot must name the hero")
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/SummoningHallUI.client.luau")
	check(string.find(ui, "state.featuredHeroId", 1, true) ~= nil, "the Hall must show the server's favoured hero")
	check(string.find(ui, "banner.odds.featuredShare", 1, true) ~= nil, "the Hall must state the server's share")
	check(string.find(ui, "featuredFor", 1, true) == nil, "the Hall must not pick the favoured hero itself")
end

-- Hall reveal presentation ------------------------------------------------------------------------
do
	local Timeline = load("src/StarterPlayer/StarterPlayerScripts/SummonRevealTimeline")
	local single = Timeline.plan(1, false)
	check(single.sealTime > 0, "the ink seal opens before revealing the recruit")
	equal(single.starts[1], single.sealTime, "the first card follows the seal")
	equal(Timeline.cardProgress(single, 1, single.sealTime / 2), 0, "the card is hidden behind the seal")
	check(Timeline.cardProgress(single, 1, (single.sealTime + single.duration) / 2) > 0, "the card fades in")
	equal(Timeline.cardProgress(single, 1, single.duration), 1, "the solo card settles at full visibility")

	for _, count in { 1, 10 } do
		local normal = Timeline.plan(count, false)
		check(normal.duration < 1.5, `{count}x reveal must stay brisk`)
		local instant = Timeline.plan(count, true)
		equal(instant.duration, 0, "skip and reduced motion have no animation")
		equal(instant.sealTime, 0, "skip and reduced motion have no opening seal")
		for index, startsAt in normal.starts do
			check(index == 1 or startsAt > normal.starts[index - 1], `{count}x card {index} must stay in pull order`)
			equal(Timeline.cardProgress(normal, index, startsAt), 0, "card waits for its turn")
			equal(Timeline.cardProgress(normal, index, normal.duration), 1, "card fully shown when timeline ends")
			equal(Timeline.cardProgress(instant, index, 0), 1, "skip shows every card immediately")
		end
	end
	local function reward(pull: { isNew: boolean, shardsGained: number }): (boolean, number)
		return pull.isNew, pull.shardsGained
	end
	equal(
		Timeline.summary({ { isNew = false, shardsGained = 1 } }, reward),
		"0 new · 1 duplicate · +1 shard",
		"single duplicate summary"
	)
	equal(
		Timeline.summary({
			{ isNew = true, shardsGained = 0 },
			{ isNew = false, shardsGained = 4 },
			{ isNew = false, shardsGained = 6 },
		}, reward),
		"1 new · 2 duplicates · +10 shards",
		"mixed duplicate summary"
	)
end

-- Summoning ---------------------------------------------------------------------------------------
local firstMultiBatches = 0
local firstMultiMythicShare = 0
local firstMultiHighShare = 0
do
	local RATES = { Rare = 70, Epic = 22, Legendary = 6.5, Mythic = 1.5 }
	local sum = 0
	for _, rarityId in HeroRoster.RarityOrder do
		equal(SummoningConfig.Rates[rarityId], RATES[rarityId], `{rarityId} summon rate`)
		equal(#(pools[rarityId] or {}), POOLS[rarityId], `{rarityId} pool size`)
		sum += SummoningConfig.Rates[rarityId]
	end
	equal(sum, 100, "summon rates total")
	for rarityId in SummoningConfig.Rates do
		check(HeroRoster.Rarities[rarityId] ~= nil, `summon rate for unknown rarity {rarityId}`)
	end

	-- Single summons with the pity counter at 0, so the plain rates are what is measured.
	-- Luau's own generator, seeded: a small LCG correlates the rarity roll with the hero pick after it.
	math.randomseed(20261201)
	local function random(): number
		return math.random()
	end
	local ROLLS = 400000
	local byHero: { [string]: number } = {}
	local byRarity: { [string]: number } = {}
	for _ = 1, ROLLS do
		local rolls = SummoningConfig.rollBatch(random, 0, 1)
		local roll = rolls[1]
		local hero = HeroRoster.getHero(roll.heroId)
		check(hero ~= nil and hero.rarity == roll.rarity, `summoned {roll.heroId} as {roll.rarity}`)
		byHero[roll.heroId] = (byHero[roll.heroId] or 0) + 1
		byRarity[roll.rarity] = (byRarity[roll.rarity] or 0) + 1
	end
	local odds = table.find(process.args, "--odds") ~= nil
	for _, id in HeroRoster.EXCLUSIVE_IDS do
		check(byHero[id] == nil, `{id} appeared in standard summons`)
	end
	for _, rarityId in HeroRoster.RarityOrder do
		local rate = RATES[rarityId] / 100
		local measured = (byRarity[rarityId] or 0) / ROLLS
		check(math.abs(measured - rate) <= 0.004, `{rarityId}: {measured * 100}% of summons, rate {rate * 100}%`)
		local share = rate / POOLS[rarityId]
		for _, id in pools[rarityId] do
			local got = (byHero[id] or 0) / ROLLS
			check(got > 0, `{id} never came out of {ROLLS} summons`)
			check(
				math.abs(got - share) <= math.max(0.0015, share * 0.12),
				`{id}: {got * 100}% of summons, share {share * 100}%`
			)
			if odds then
				print(
					string.format("odds: %-16s %-10s %6.3f%% (measured %6.3f%%)", id, rarityId, share * 100, got * 100)
				)
			end
		end
	end
	-- A 10x still guarantees an Epic or better, and pity a Legendary or better, with the bigger pools.
	for seed = 1, 300 do
		math.randomseed(seed)
		local rolls, pity =
			SummoningConfig.rollBatch(random, SummoningConfig.PITY_THRESHOLD - 1, SummoningConfig.MULTI_COUNT)
		check(SummoningConfig.isPityRarity(rolls[1].rarity) and rolls[1].pity, "pity summon below Legendary")
		check(pity >= 0 and pity < SummoningConfig.PITY_THRESHOLD, "pity counter out of range")
		local floor = false
		for _, roll in rolls do
			floor = floor
				or HeroRoster.Rarities[roll.rarity].order
					>= HeroRoster.Rarities[SummoningConfig.MULTI_FLOOR_RARITY].order
		end
		check(floor, "a 10x summon with nothing Epic or better")
	end
	-- 命定 Destined hero: a pity-forced Legendary is the named hero; nothing else changes.
	do
		local pool = SummoningConfig.wishPool()
		check(#pool >= 2, "the destined pool needs at least two heroes")
		for _, id in pool do
			equal((HeroRoster.getHero(id) :: any).rarity, SummoningConfig.PITY_MIN_RARITY, `{id} is the pity tier`)
			check(SummoningConfig.isValidWish(id), `{id} is a valid wish`)
		end
		for _, junk in { "", "nobody", 5, true, {}, 0 / 0 } :: { any } do
			check(not SummoningConfig.isValidWish(junk), `wish {tostring(junk)} must be refused`)
			equal(SummoningConfig.sanitize({ wish = junk }, 0).wish, "", `saved wish {tostring(junk)} is dropped`)
		end
		check(not SummoningConfig.isValidWish(nil), "nil wish must be refused")
		equal(SummoningConfig.createDefault().wish, "", "a new save has no destined hero")
		equal(SummoningConfig.sanitize({ wish = pool[2] }, 0).wish, pool[2], "a saved wish is kept")
		-- Stepping walks the whole pool once, then none, then starts again.
		local step = ""
		for index = 1, #pool do
			step = SummoningConfig.nextWish(step)
			equal(step, pool[index], `nextWish step {index}`)
		end
		equal(SummoningConfig.nextWish(step), "", "after the last hero comes none")
		equal(SummoningConfig.nextWish("junk"), pool[1], "an unknown wish steps to the first hero")
		equal(SummoningConfig.nextWish(nil), pool[1], "a missing wish steps to the first hero")

		local wish = pool[#pool]
		local forcedLegendary, forcedHigher, unforcedWish, unforcedLegendary = 0, 0, 0, 0
		for seed = 1, 4000 do
			math.randomseed(seed)
			local with, pityWith =
				SummoningConfig.rollBatch(random, SummoningConfig.PITY_THRESHOLD - 1, 1, nil, nil, wish)
			math.randomseed(seed)
			local without, pityWithout = SummoningConfig.rollBatch(random, SummoningConfig.PITY_THRESHOLD - 1, 1)
			equal(with[1].rarity, without[1].rarity, "the wish must not change the rarity")
			equal(pityWith, pityWithout, "the wish must not change the counter")
			check(with[1].pity, "the forced summon is marked")
			if with[1].rarity == SummoningConfig.PITY_MIN_RARITY then
				forcedLegendary += 1
				equal(with[1].heroId, wish, "a forced Legendary is the destined hero")
			else
				forcedHigher += 1
				equal(with[1].heroId, without[1].heroId, "a forced higher tier is untouched")
			end
			-- An unforced summon ignores the wish entirely.
			math.randomseed(seed)
			local free = SummoningConfig.rollBatch(random, 0, 1, nil, nil, wish)[1]
			math.randomseed(seed)
			local plain = SummoningConfig.rollBatch(random, 0, 1)[1]
			equal(free.heroId, plain.heroId, "an unforced summon ignores the wish")
			if free.rarity == SummoningConfig.PITY_MIN_RARITY then
				unforcedLegendary += 1
				if free.heroId == wish then
					unforcedWish += 1
				end
			end
		end
		check(forcedLegendary > 0 and forcedHigher > 0, "both forced outcomes must be sampled")
		check(unforcedLegendary > 0 and unforcedWish < unforcedLegendary, "unforced Legendaries stay random")
		-- A wish outside the pool does nothing.
		for seed = 1, 200 do
			math.randomseed(seed)
			local bad = SummoningConfig.rollBatch(random, SummoningConfig.PITY_THRESHOLD - 1, 1, nil, nil, "nobody")[1]
			math.randomseed(seed)
			local plain = SummoningConfig.rollBatch(random, SummoningConfig.PITY_THRESHOLD - 1, 1)[1]
			equal(bad.heroId, plain.heroId, "an unknown wish is ignored")
		end
		-- The first 10x spread keeps ten different heroes even with a wish.
		for seed = 1, 100 do
			math.randomseed(seed)
			local spread = SummoningConfig.rollBatch(random, 0, SummoningConfig.MULTI_COUNT, 0, nil, wish)
			local seen = {}
			for _, roll in spread do
				check(not seen[roll.heroId], "the first 10x repeats a hero with a wish set")
				seen[roll.heroId] = true
			end
		end
		local service = (
			string.gsub(fs.readFile("src/ServerScriptService/Summoning/SummoningService.server.luau"), "%s+", " ")
		)
		check(
			string.find(service, "featuredHero(), state.wish)", 1, true) ~= nil,
			"the service must roll with the saved wish"
		)
		check(
			string.find(service, "SummoningConfig.isValidWish(heroId)", 1, true) ~= nil,
			"the service must validate the wish"
		)
		check(string.find(service, "[Actions.Wish] = wish", 1, true) ~= nil, "the Wish action must be handled")
		local ui = (
			string.gsub(fs.readFile("src/StarterPlayer/StarterPlayerScripts/SummoningHallUI.client.luau"), "%s+", " ")
		)
		check(
			string.find(ui, "send(Actions.Wish, SummoningConfig.nextWish(state.wishHeroId))", 1, true) ~= nil,
			"the Hall must ask the server for the next wish"
		)
	end
	-- Ordinary batches above omit totalPulls, so they are not the first-multi spread.
	-- The first 10x (saved totalPulls still 0) is ten different heroes and includes a Legendary or better.
	-- Exhausted tiers step up one rarity at a time. Picking any leftover rarity uniformly put a Mythic in
	-- about 70% of these batches. Nearest-up stays near an ordinary 10x whose last card is forced to
	-- Legendary or better (about 22%). The ceiling catches the uniform fallback without pinning 15%.
	local BATCHES = 5000
	local MYTHIC_BATCH_CEILING = 0.40
	local mythicBatches = 0
	local highBatches = 0
	for seed = 1, BATCHES do
		math.randomseed(seed)
		local spread = SummoningConfig.rollBatch(random, 0, SummoningConfig.MULTI_COUNT, 0)
		local seenHero: { [string]: boolean } = {}
		local legendary = false
		local mythic = false
		equal(#spread, SummoningConfig.MULTI_COUNT, "first 10x length")
		for _, roll in spread do
			check(seenHero[roll.heroId] ~= true, `first 10x repeated {roll.heroId}`)
			seenHero[roll.heroId] = true
			local hero = HeroRoster.getHero(roll.heroId)
			check(hero ~= nil and hero.rarity == roll.rarity, `first 10x rarity mismatch for {roll.heroId}`)
			legendary = legendary or SummoningConfig.isPityRarity(roll.rarity)
			mythic = mythic or roll.rarity == "Mythic"
		end
		check(legendary, "first 10x had no Legendary or better")
		if legendary then
			highBatches += 1
		end
		if mythic then
			mythicBatches += 1
		end
	end
	firstMultiBatches = BATCHES
	firstMultiMythicShare = mythicBatches / BATCHES
	firstMultiHighShare = highBatches / BATCHES
	check(
		firstMultiHighShare == 1,
		`first 10x Legendary-or-better batches: {string.format("%.1f%%", firstMultiHighShare * 100)}`
	)
	check(
		firstMultiMythicShare < MYTHIC_BATCH_CEILING,
		`first 10x Mythic batches {string.format("%.1f%%", firstMultiMythicShare * 100)} of {BATCHES}; `
			.. "uniform leftover-rarity fallback is about 70%, nearest-up is about 22%"
	)
	-- A profile that has already summoned keeps the ordinary 10x, which still repeats heroes.
	local repeatedLater = false
	for seed = 1, 40 do
		math.randomseed(seed)
		local later = SummoningConfig.rollBatch(random, 0, SummoningConfig.MULTI_COUNT, 10)
		local laterSeen: { [string]: boolean } = {}
		for _, roll in later do
			if laterSeen[roll.heroId] then
				repeatedLater = true
			end
			laterSeen[roll.heroId] = true
		end
	end
	check(repeatedLater, "a later 10x was forced into ten different heroes")
end

-- Saved data: heroes are saved by id, so a new hero needs no new key and none was added.
do
	local schema = fs.readFile("src/ServerScriptService/Persistence/ProfileSchema.luau")
	for id in seen do
		if id == "mei_lan" or id == "ah_yu" or id == "wuchen" then
			check(string.find(schema, id, 1, true) == nil, `ProfileSchema names {id}`)
		end
	end
	local save = fs.readFile("src/ServerScriptService/Lineup/LineupSaveData.luau")
	check(
		string.find(save, "HeroRoster.isHero", 1, true) ~= nil
			or string.find(save, "HeroRoster.getHero", 1, true) ~= nil,
		"LineupSaveData no longer validates hero ids against the roster"
	)
end

-- 化魂 Shard exchange: Coins for the shards of a max-star hero, never worth more than a Recruit costs.
do
	local recruitRate = HeroRoster.RECRUIT_GOLD_COST / HeroRoster.RECRUIT_SHARDS
	local previous = 0
	local order: { any } = {}
	for _, rarity in HeroRoster.Rarities do
		table.insert(order, rarity)
	end
	table.sort(order, function(a, b)
		return a.order < b.order
	end)
	for _, rarity in order do
		local rate = HeroRoster.SHARD_EXCHANGE_COINS[rarity.id]
		check(type(rate) == "number" and rate == math.floor(rate) and rate > 0, `{rarity.id} has no exchange rate`)
		check(rate > previous, `{rarity.id} shards must exchange for more than the rarity below`)
		check(rate < recruitRate, `{rarity.id} shards exchange for {rate}, a Recruit shard costs {recruitRate}`)
		previous = rate
	end
	for id in HeroRoster.SHARD_EXCHANGE_COINS do
		check(HeroRoster.Rarities[id] ~= nil, `exchange rate for unknown rarity {id}`)
	end
	for _, hero in HeroRoster.Heroes do
		local rate = HeroRoster.SHARD_EXCHANGE_COINS[hero.rarity]
		equal(HeroRoster.getShardExchange(hero.id, 1), rate, `{hero.id} one shard`)
		equal(HeroRoster.getShardExchange(hero.id, 37), 37 * rate, `{hero.id} 37 shards`)
		equal(HeroRoster.getShardExchange(hero.id, 0), 0, `{hero.id} no shards`)
		equal(HeroRoster.getShardExchange(hero.id, -5), 0, `{hero.id} negative shards`)
		equal(HeroRoster.getShardExchange(hero.id, 0 / 0), 0, `{hero.id} NaN shards`)
	end
	equal(HeroRoster.getShardExchange("nobody", 10), 0, "unknown hero exchange")

	-- 傳功 Passing on power: the level of the fifth-highest hero; nothing with fewer than five.
	equal(HeroRoster.PASSING_MASTERS, HeroRoster.TEAM_SIZE, "the masters are one full team")
	equal(HeroRoster.getPassedLevel({}), 0, "passed level of no heroes")
	equal(HeroRoster.getPassedLevel({ 50, 40, 30, 20 }), 0, "passed level of four heroes")
	equal(HeroRoster.getPassedLevel({ 1, 1, 1, 1, 1 }), 1, "passed level of five starters")
	equal(HeroRoster.getPassedLevel({ 3, 90, 12, 60, 1, 45, 30, 7 }), 12, "passed level is the fifth highest")
	equal(HeroRoster.getPassedLevel({ 80, 80, 80, 80, 80, 1, 1 }), 80, "passed level of an even top five")
	do
		local levels = { 9, 2, 7, 4, 5, 1 }
		HeroRoster.getPassedLevel(levels)
		equal(table.concat(levels, ","), "9,2,7,4,5,1", "getPassedLevel must not reorder its input")
		local lineup = fs.readFile("src/ServerScriptService/HeroLineupService.server.luau")
		local _, uses = string.gsub(lineup, "math%.max%(hero%.level, passed%)", "")
		check(uses == 3, "team stats, the lineup view and Auto's CP must all use the passed level")
		check(
			string.find(lineup, "levels[heroId] = hero.level", 1, true) ~= nil,
			"GetHeroLevels must keep reporting trained levels"
		)
		local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
		check(
			string.find(panel, "math.max(state.level, passedLevel())", 1, true) ~= nil,
			"the Heroes panel must show the level a hero fights at"
		)
	end

	local function has(source: string, text: string): boolean
		return string.find(source, text, 1, true) ~= nil
	end
	local server = fs.readFile("src/ServerScriptService/HeroLineupService.server.luau")
	local from = string.find(server, "local function exchange(", 1, true)
	local to = from and string.find(server, "\nend\n", from, true)
	local body = if from and to then string.sub(server, from, to) else ""
	check(body ~= "", "the server has no exchange action")
	check(has(body, "if hero.stars < HeroRoster.MAX_STARS then"), "only a max-star hero's shards may be exchanged")
	check(has(body, "state.shards[heroId] or 0"), "the server must count the shards itself")
	local taken = string.find(body, "state.shards[heroId] = owned - sellable", 1, true)
	local paid = string.find(body, "grantCoins(player, coins)", 1, true)
	check(taken ~= nil and paid ~= nil and taken < paid, "the shards must be taken before the Coins are paid")
	check(
		has(body, "state.shards[heroId] = (state.shards[heroId] or 0) + sellable"),
		"a failed payment must give the shards back"
	)
	check(has(body, 'AnalyticsHook.record(player, "ShardExchange", sellable)'), "an exchange is not recorded")
	check(has(server, "[Actions.Exchange] = exchange,"), "the exchange action is not wired")
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
	check(has(ui, "send(Actions.Exchange, hero.id)"), "the Heroes panel must offer the exchange")
	check(has(ui, "HeroRoster.getShardExchange(hero.id, sellable)"), "the Heroes panel must show the Coins")
end

-- 散功 Reset: the refund is exactly what the levels cost, and the server takes the levels before it pays.
do
	equal(HeroRoster.getResetRefund(1), 0, "Lv 1 refunds nothing")
	equal(HeroRoster.getResetRefund(2), HeroRoster.getLevelCost(1), "Lv 2 refunds the first level")
	for _, level in { 3, 10, 57, 240 } do
		equal(HeroRoster.getResetRefund(level), HeroRoster.getLevelRangeCost(1, level - 1), `Lv {level} refund`)
		equal(
			HeroRoster.getResetRefund(level) + HeroRoster.getLevelRangeCost(level, 5),
			HeroRoster.getResetRefund(level + 5),
			`Lv {level}: levelling then resetting returns what was paid`
		)
	end
	for _, junk in { 0, -4, 0 / 0, math.huge, "9", {} } :: { any } do
		equal(HeroRoster.getResetRefund(junk), 0, `refund of {tostring(junk)}`)
	end
	equal(HeroRoster.getResetRefund(2.9), HeroRoster.getLevelCost(1), "a fractional level is floored")

	local function has(source: string, text: string): boolean
		return string.find(source, text, 1, true) ~= nil
	end
	local server = fs.readFile("src/ServerScriptService/HeroLineupService.server.luau")
	local from = string.find(server, "local function resetLevel(", 1, true)
	local to = from and string.find(server, "\nend\n", from, true)
	local body = if from and to then string.sub(server, from, to) else ""
	check(body ~= "", "the server has no reset action")
	check(has(body, "HeroRoster.getResetRefund(level)"), "the server must price the refund itself")
	local taken = string.find(body, "hero.level = 1", 1, true)
	local paid = string.find(body, "grantCoins(player, coins)", 1, true)
	check(taken ~= nil and paid ~= nil and taken < paid, "the levels must be taken before the Coins are paid")
	check(has(body, "hero.level = math.max(hero.level, level)"), "a failed payment must give the levels back")
	check(not has(body, "hero.stars =") and not has(body, "hero.ascension ="), "a reset must keep stars and ascensions")
	check(has(body, 'AnalyticsHook.record(player, "HeroReset", level)'), "a reset is not recorded")
	check(has(server, "[Actions.ResetLevel] = resetLevel,"), "the reset action is not wired")
	local funnel = fs.readFile("src/ReplicatedStorage/Shared/AnalyticsFunnel.luau")
	check(has(funnel, 'HeroReset = "HeroReset"'), "HeroReset is not an analytics event")
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
	check(has(ui, "send(Actions.ResetLevel, hero.id)"), "the Heroes panel must offer the reset")
	check(has(ui, "HeroRoster.getResetRefund(state.level)"), "the Heroes panel must show the refund")
	check(has(ui, "os.clock() - armedAt < RESET_CONFIRM_SECONDS"), "the reset must ask twice")
end

-- 齊修 Train team: the cost of raising a team's floor, and the server loop that spends it. The loop is
-- replayed here against a purse to check it levels the lowest heroes first and never overspends.
do
	local cost = HeroRoster.getLevelRangeCost
	equal(HeroRoster.getTeamTrainCost({ 5, 5 }, { 20, 20 }, 5), 0, "train to the current level")
	equal(HeroRoster.getTeamTrainCost({ 5, 9 }, { 20, 20 }, 8), cost(5, 3), "train lifts only heroes below the target")
	equal(HeroRoster.getTeamTrainCost({ 5, 9 }, { 20, 20 }, 12), cost(5, 7) + cost(9, 3), "train lifts both")
	equal(HeroRoster.getTeamTrainCost({ 5, 9 }, { 7, 20 }, 12), cost(5, 2) + cost(9, 3), "train stops at a hero's cap")
	equal(HeroRoster.getTeamTrainCost({}, {}, 50), 0, "train an empty team")

	local function train(levels: { number }, caps: { number }, purse: number): ({ number }, number)
		levels = table.clone(levels)
		local level, top = math.huge, 0
		for index, value in levels do
			if value < caps[index] then
				level = math.min(level, value)
				top = math.max(top, caps[index])
			end
		end
		local step = top - level
		while step >= 1 and level < top do
			step = math.min(step, top - level)
			local target = level + step
			local price = HeroRoster.getTeamTrainCost(levels, caps, target)
			if price > purse then
				step = math.floor(step / 2)
			else
				purse -= price
				for index, value in levels do
					levels[index] = math.max(value, math.min(target, caps[index]))
				end
				level = target
			end
		end
		for index, value in levels do
			if value == level and value < caps[index] then
				local price = HeroRoster.getLevelCost(value)
				if price > purse then
					break
				end
				purse -= price
				levels[index] = value + 1
			end
		end
		return levels, purse
	end
	local cases = {
		{ levels = { 1, 1, 1, 1, 1 }, caps = { 20, 20, 20, 20, 20 } },
		{ levels = { 3, 17, 9, 20, 1 }, caps = { 20, 30, 20, 20, 40 } },
		{ levels = { 5, 20 }, caps = { 10, 30 } },
		{ levels = { 12 }, caps = { 60 } },
	}
	do
		-- Five heroes tied at Lv 1 and Coins for three levels: three of them rise.
		local after, left = train({ 1, 1, 1, 1, 1 }, { 20, 20, 20, 20, 20 }, 3 * cost(1, 1) + 1)
		equal(table.concat(after, ","), "2,2,2,1,1", "train a tied team with Coins for three levels")
		equal(left, 1, "train a tied team: Coins left")
	end
	for caseIndex, case in cases do
		for _, purse in { 0, 20, 500, 5000, 60000, 1e9 } do
			local what = `train case {caseIndex} with {purse} Coins`
			local after, left = train(case.levels, case.caps, purse)
			check(left >= 0, `{what} overspent`)
			local spent, lowest, raisedTop = 0, math.huge, 0
			for index, value in after do
				check(value >= case.levels[index] and value <= case.caps[index], `{what}: hero {index} at {value}`)
				spent += cost(case.levels[index], value - case.levels[index])
				if value < case.caps[index] then
					lowest = math.min(lowest, value)
				end
				if value > case.levels[index] then
					raisedTop = math.max(raisedTop, value)
				end
			end
			equal(spent, purse - left, `{what}: Coins spent`)
			-- Lowest first: no hero was raised more than one level above another that could still be raised.
			check(raisedTop <= lowest + 1, `{what}: a hero was raised to {raisedTop} while one stayed at {lowest}`)
			-- As far as the Coins go: not even one level for one of the lowest heroes is affordable.
			if lowest < math.huge then
				check(HeroRoster.getLevelCost(lowest) > left, `{what}: {left} Coins left could still buy a level`)
			end
		end
	end

	local function has(source: string, text: string): boolean
		return string.find(source, text, 1, true) ~= nil
	end
	local server = fs.readFile("src/ServerScriptService/HeroLineupService.server.luau")
	local from = string.find(server, "local function trainTeam(player: Player, state: PlayerState)", 1, true)
	local to = from and string.find(server, "\nend\n", from, true)
	local body = if from and to then string.sub(server, from, to) else ""
	check(body ~= "", "the server has no Train action that reads only the player")
	check(has(body, "state.teams[state.activeTeam]"), "Train must level the deployed team")
	check(
		has(body, "HeroRoster.getTeamTrainCost(levels, caps, target)"),
		"Train must price levels with the shared rule"
	)
	check(has(body, "if cost > 0 and not spendGold(player, state, cost) then"), "Train must pay before it levels")
	check(has(body, "step = math.floor(step / 2)"), "Train must fall back to smaller steps")
	check(
		has(body, "if not spendGold(player, state, HeroRoster.getLevelCost(hero.level)) then"),
		"Train must spend what is left on single heroes"
	)
	check(has(body, 'AnalyticsHook.record(player, "TeamTrain", gained)'), "a training is not recorded")
	check(has(server, "[Actions.TrainTeam] = trainTeam,"), "the Train action is not wired")
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
	check(has(ui, "send(Actions.TrainTeam)"), "the Heroes panel must offer Train")
end

-- First Standard 10x floor odds ------------------------------------------------------------------
do
	local first = SummoningConfig.getOdds(nil, false, true)
	local later = SummoningConfig.getOdds(nil, false, false)
	for _, rarity in HeroRoster.RarityOrder do
		equal(first.multiFloor[rarity], first.pity[rarity], `first standard 10x floor: {rarity}`)
	end
	check(later.multiFloor.Epic > 0, "later standard 10x floor still includes Epic")
end

-- Limited weekly banners -------------------------------------------------------------------------
do
	local now = 1_800_000_000
	local banner = assert(SummoningConfig.limitedBanner(now))
	local nextBanner = assert(SummoningConfig.limitedBanner(banner.endsAt))
	for id, name in { char_0001 = "Gun Park", char_0400 = "Kayden Break" } do
		local hero = assert(HeroRoster.getHero(id))
		equal(hero.name, name, id .. " featured name")
		equal(hero.rarity, "Mythic", id .. " featured rarity")
		check(HeroRoster.isLimitedExclusive(id) and table.find(HeroRoster.EXCLUSIVE_IDS, id), id .. " is exclusive")
		check(Techniques.get(id) ~= nil, id .. " has a signature technique")
		check(not SummoningConfig.getOdds(id, false).featuredTierSize, id .. " has no Standard featured odds")
		check(table.find(SummoningConfig.LIMITED_EXCLUSIVE_HERO_IDS, id) ~= nil, id .. " is configured for limited")
		check(not SummoningConfig.isStandardHero(id), id .. " is never in Standard")
		check(not SummoningConfig.isValidWish(id), id .. " is never a Standard Wish")
		check(
			banner.featuredHeroId == id or nextBanner.featuredHeroId == id,
			id .. " rotates into the limited spotlight"
		)
		local rotation = if banner.featuredHeroId == id then banner else nextBanner
		local rolls = { 0.99, 0 }
		local pulled, pity = SummoningConfig.rollLimited(function()
			return table.remove(rolls, 1) or 0
		end, SummoningConfig.PITY_THRESHOLD - 1, 1, rotation)
		equal(pulled[1].heroId, id, id .. " is obtainable from its limited banner")
		check(pulled[1].pity and pity == 0, id .. " can satisfy Limited pity")
	end
	local enabled, selected = SummoningConfig.resolveBanner(banner.id, banner.startsAt)
	check(enabled and selected.id == banner.id, "rotation start is inclusive")
	check(SummoningConfig.resolveBanner(banner.id, banner.endsAt - 1), "last second is available")
	check(not SummoningConfig.resolveBanner(banner.id, banner.endsAt), "rotation end is exclusive")
	check(not SummoningConfig.resolveBanner(banner.id, banner.startsAt - 1), "future rotation rejected")
	check(not SummoningConfig.resolveBanner({}, now), "client-defined pools rejected")
	check(not SummoningConfig.resolveBanner("unknown", now), "unknown id rejected without standard fallback")
	SummoningConfig.LIMITED_ENABLED = false
	check(not SummoningConfig.resolveBanner(banner.id, now), "disabled rotation rejected")
	local standard, limited = SummoningConfig.resolveBanner(nil, now)
	check(standard and limited == nil, "omitted banner still selects standard when disabled")
	SummoningConfig.LIMITED_ENABLED = true

	local odds = SummoningConfig.getOdds(banner.featuredHeroId, true)
	equal(odds.base.Rare, 70, "limited base odds")
	equal(odds.multiFloor.Rare, 0, "10x floor odds exclude Rare")
	equal(odds.pity.Epic, 0, "pity odds exclude Epic")
	equal(odds.pity.Legendary, 81.25, "conditional Legendary pity odds")
	equal(odds.featuredShare, 0.75, "limited featured tier share")
	for _, distribution in { odds.base, odds.multiFloor, odds.pity } do
		local total = 0
		for _, rate in distribution do
			total += rate
		end
		check(math.abs(total - 100) < 1e-9, "Limited odds add to 100%")
	end
	local function fixed()
		return 0
	end
	local rolls, pity = SummoningConfig.rollLimited(fixed, 0, 10, banner)
	equal(rolls[10].rarity, "Epic", "limited 10x has a floor, not a first-multi spread")
	equal(pity, 10, "Epic floor advances limited pity")
	rolls, pity = SummoningConfig.rollLimited(fixed, 20, 10, banner)
	check(rolls[10].rarity == "Legendary" and rolls[10].pity, "pity takes precedence over the last-slot floor")
	equal(pity, 0, "limited Legendary resets limited pity")
end

-- Atomic Hall settlement -------------------------------------------------------------------------
do
	local transaction = luau.load(fs.readFile("src/ServerScriptService/Summoning/SummonTransaction.luau"))()
	local session = transaction.newSession()
	local mode = "unavailable"
	local amount, heroes, staged = 10, 0, 0
	local requests = { { heroId = "lin_mei", shards = 5 }, { heroId = "lin_mei", shards = 5 } }
	local function settle()
		amount -= #requests
		return true
	end
	equal(transaction.execute(session, {}, 0, requests, settle), nil, "missing adapter does not debit")
	transaction.registerGrant(function()
		staged += 1
		local commit = function()
			heroes += #requests
		end
		if mode == "error" then
			error("staging failed before completing")
		elseif mode == "partial" then
			return commit, { {} }
		elseif mode == "leave" then
			transaction.close(session)
		elseif mode == "reenter" then
			equal(transaction.execute(session, {}, 0, requests, settle), nil, "in-flight replay rejected")
		end
		return commit, { {}, {} }
	end)
	for _, failure in { "error", "partial", "leave" } do
		mode = failure
		equal(transaction.execute(session, {}, 0, requests, settle), nil, failure .. " aborts the grant")
		equal(amount, 10, failure .. " costs no Edicts")
		equal(heroes, 0, failure .. " grants no heroes")
		equal(session.revision, 0, failure .. " does not advance the revision")
	end
	equal(transaction.execute(session, {}, 0, requests, settle), nil, "closed session cannot replay")
	session = transaction.newSession()
	mode = "reenter"
	check(transaction.execute(session, {}, 0, requests, settle) ~= nil, "valid retry commits")
	equal(transaction.execute(session, {}, 0, requests, settle), nil, "committed revision cannot replay")
	equal(amount, 8, "debit exactly once")
	equal(heroes, 2, "whole grant commits exactly once")
	equal(staged, 4, "replays do not even stage another grant")
end

-- One-time Starter Recruit Draft (Shared/StarterDraftConfig) ------------------------------------------
do
	local StarterDraftConfig = load(`{ROOT}/Shared/StarterDraftConfig`)
	local pool = StarterDraftConfig.eligiblePool()
	check(#pool >= 6, `starter draft pool too small ({#pool})`)
	local starterSet: { [string]: boolean } = {}
	for _, id in HeroRoster.STARTERS do
		starterSet[id] = true
	end
	for _, id in pool do
		check(not starterSet[id], `starter draft pool contains starter hero {id}`)
		local hero = HeroRoster.getHero(id)
		check(
			hero ~= nil and (StarterDraftConfig.Rates[hero.rarity] or 0) > 0,
			`starter draft hero {id} has invalid rarity`
		)
	end
	for _, id in SummoningConfig.LIMITED_EXCLUSIVE_HERO_IDS do
		check(not StarterDraftConfig.isEligibleHero(id), `limited hero {id} is not eligible for the starter draft`)
		check(table.find(pool, id) == nil, `limited hero {id} is not in the starter draft pool`)
	end

	-- Exclusive-hero exclusion contract: an exclusive id is never eligible or rolled.
	local exclusiveId = pool[1]
	local excluded = { [exclusiveId] = true }
	check(not StarterDraftConfig.isEligibleHero(exclusiveId, excluded), "exclusive hero must not be eligible")
	local filteredPool = StarterDraftConfig.eligiblePool(excluded)
	equal(#filteredPool, #pool - 1, "exclusive hero removed from eligiblePool")
	check(table.find(filteredPool, exclusiveId) == nil, "exclusive hero still in filteredPool")

	-- Deterministic RNG for bounded reroll, bank, and claim checks.
	local seed = 1337
	local function rng(): number
		seed = (seed * 1103515245 + 12345) % 2147483648
		return seed / 2147483648
	end

	for _ = 1, 200 do
		local rolled = StarterDraftConfig.rollCandidate(rng, nil, excluded)
		check(rolled ~= exclusiveId, "rollCandidate returned an exclusive hero")
		check(StarterDraftConfig.isEligibleHero(rolled, excluded), `rollCandidate returned ineligible hero {rolled}`)
	end

	local draft = StarterDraftConfig.createDefault()
	equal(draft.status, "pending", "default starter draft is pending")
	equal(StarterDraftConfig.rerollsLeft(draft), StarterDraftConfig.MAX_REROLLS, "default rerolls left")
	check(StarterDraftConfig.ensureInitial(draft, rng), "ensureInitial rolls first candidate")
	local first = draft.current
	check(StarterDraftConfig.isEligibleHero(first), "initial candidate is eligible")
	check(not StarterDraftConfig.ensureInitial(draft, rng), "ensureInitial preserves existing candidate on rejoin")
	equal(draft.current, first, "rejoin keeps same initial candidate")

	-- Banking saves current as alternate; banking same hero again is a no-op.
	check(StarterDraftConfig.applyBank(draft), "bank initial candidate")
	equal(draft.banked, first, "banked equals initial candidate")
	check(not StarterDraftConfig.applyBank(draft), "re-banking identical hero is rejected")

	-- Bounded free rerolls: each reroll avoids repeating current and banked, and stops at MAX_REROLLS.
	for step = 1, StarterDraftConfig.MAX_REROLLS do
		local prev = draft.current
		local ok, nextHero = StarterDraftConfig.applyReroll(draft, rng)
		check(ok and nextHero ~= nil, `reroll {step} failed`)
		check(draft.current ~= prev, `reroll {step} repeated current hero`)
		check(draft.current ~= draft.banked, `reroll {step} repeated banked hero`)
		equal(draft.rerollsUsed, step, `rerollsUsed after reroll {step}`)
	end
	check(not StarterDraftConfig.canReroll(draft), "canReroll must be false at MAX_REROLLS")
	local extraOk = StarterDraftConfig.applyReroll(draft, rng)
	check(not extraOk, "extra reroll past MAX_REROLLS must fail")
	equal(draft.rerollsUsed, StarterDraftConfig.MAX_REROLLS, "rerollsUsed unchanged after rejected reroll")

	-- Only valid server-owned slots ("current" | "banked") resolve to a hero; client hero ids are rejected.
	equal(StarterDraftConfig.heroForSlot(draft, "current"), draft.current, "heroForSlot current")
	equal(StarterDraftConfig.heroForSlot(draft, "banked"), draft.banked, "heroForSlot banked")
	equal(StarterDraftConfig.heroForSlot(draft, "hua_xian"), nil, "client-supplied hero id rejected")
	equal(StarterDraftConfig.heroForSlot(draft, ""), nil, "empty slot rejected")

	-- Server source invariants: grants via existing HeroLineupBridge.GrantSummons, never touches Hall state.
	local function has(source: string, text: string): boolean
		return string.find(source, text, 1, true) ~= nil
	end
	local draftServer = fs.readFile("src/ServerScriptService/StarterDraft/StarterDraftService.server.luau")
	check(has(draftServer, 'WaitForChild("HeroLineupBridge"'), "StarterDraftService must use HeroLineupBridge")
	check(has(draftServer, 'WaitForChild("GrantSummons"'), "StarterDraftService must grant via GrantSummons")
	check(has(draftServer, "StarterDraftConfig.isValidSlot(slot)"), "StarterDraftService must validate slot")
	check(has(draftServer, 'state.status = "claimed"'), "StarterDraftService must mark draft claimed")
	check(not has(draftServer, "profile.summoning"), "StarterDraftService must not mutate Summoning Hall state")
	check(not has(draftServer, "SummoningBridge"), "StarterDraftService must not spend or grant Edicts")
end

-- Fresh starter deployment and the fights used by the arena guide.
do
	local StarterDraftConfig = load(`{ROOT}/Shared/StarterDraftConfig`)
	local HeroLineupRemotes = load(`{ROOT}/HeroLineupRemotes`)
	local HeroPassives = load(`{ROOT}/Shared/HeroPassives`)
	local OnboardingConfig = load(`{ROOT}/Shared/OnboardingConfig`)
	local function noop() end
	local playerAdded: (any) -> () = noop
	local save: (any, any) -> () = noop
	local remote = { OnServerEvent = { Connect = noop }, FireClient = noop }
	local folder = {
		FindFirstChild = function()
			return remote
		end,
	}
	local players = {
		PlayerAdded = {
			Connect = function(_, callback)
				playerAdded = callback
			end,
		},
		PlayerRemoving = { Connect = noop },
		GetPlayers = function()
			return {}
		end,
	}
	local replicatedStorage = node(ROOT)
	replicatedStorage.FindFirstChild = function()
		return folder
	end
	local services = {
		Players = players,
		ReplicatedStorage = replicatedStorage,
		ServerScriptService = node("src/ServerScriptService"),
		ServerStorage = {
			FindFirstChild = function(_, name)
				return if name == "HeroLineupBridge" then folder else nil
			end,
		},
		HttpService = {
			JSONEncode = function(_, value)
				return serde.encode("json", value)
			end,
		},
	}
	local overrides = {
		["src/ServerScriptService/Persistence/PlayerData"] = {
			waitForProfile = function(player)
				return player.profile
			end,
			registerSection = function(_, callback)
				save = callback
			end,
		},
		["src/ServerScriptService/Analytics/AnalyticsHook"] = {},
		["src/ServerScriptService/Gear/GearService"] = { bindHeroes = noop, applyToTeam = noop },
		["src/ServerScriptService/Rebirth/RebirthBonus"] = { onChanged = noop, applyToTeam = noop },
		["src/ServerScriptService/Summoning/SummonTransaction"] = { registerGrant = noop },
	}
	luau.load(fs.readFile("src/ServerScriptService/HeroLineupService.server.luau"), {
		environment = {
			game = {
				GetService = function(_, name)
					return services[name]
				end,
			},
			require = function(target)
				return overrides[target.__path] or load(target.__path)
			end,
		},
	})()

	local function join(profile: any): any
		local player = {
			profile = profile,
			Parent = players,
			GetAttribute = function(self, name)
				return self[name]
			end,
			SetAttribute = function(self, name, value)
				self[name] = value
			end,
			GetAttributeChangedSignal = function()
				return { Connect = noop }
			end,
		}
		playerAdded(player)
		save(player, profile)
		local raw = player[HeroLineupRemotes.Attributes.BattleLineup]
		return if raw then serde.decode("json", raw) else nil
	end

	local fresh = { lastSeen = 0, starterDraft = StarterDraftConfig.createDefault() }
	local templates = join(fresh)
	equal(#templates, 5, "fresh players deploy five heroes")
	local roles, owned, levels = {}, 0, {}
	for heroId, hero in fresh.heroes.heroes do
		check(HeroRoster.getHero(heroId).series ~= nil, `{heroId} is a current-world hero`)
		check(not StarterDraftConfig.isEligibleHero(heroId), `{heroId} is outside the draft pool`)
		equal(hero.level, 1, `{heroId} starts at level one`)
		equal(hero.stars, 1, `{heroId} starts at one upgrade star`)
		levels[heroId] = hero.level
		owned += 1
	end
	equal(owned, 5, "fresh players own exactly their five deployed heroes")
	for slot, entry in templates do
		equal(entry.id, HeroRoster.RIFT_STARTERS[slot], `fresh formation slot {slot}`)
		roles[entry.role] = (roles[entry.role] or 0) + 1
	end
	equal(roles.guardian, 1, "one guardian protects the lineup")
	equal(roles.striker, 2, "two strikers deal damage")
	equal(roles.ranged, 1, "one ranged hero covers the back line")
	equal(roles.support, 1, "one support heals the lineup")

	local legacy = { lastSeen = 100, starterDraft = StarterDraftConfig.sanitize(nil, true) }
	local legacyTemplates = join(legacy)
	for slot, entry in legacyTemplates do
		equal(entry.id, HeroRoster.STARTERS[slot], `older profile without heroes keeps legacy slot {slot}`)
	end
	local pendingReturning = { lastSeen = 100, starterDraft = StarterDraftConfig.createDefault() }
	local pendingTemplates = join(pendingReturning)
	equal(#pendingTemplates, 5, "rejoining a pending draft without saved heroes still deploys five Rift starters")
	for slot, entry in pendingTemplates do
		equal(entry.id, HeroRoster.RIFT_STARTERS[slot], `a partial onboarding save keeps Rift starter slot {slot}`)
	end
	legacy.heroes.heroes.lin_mei.level = 8
	legacy.heroes.teams[1][1], legacy.heroes.teams[1][5] = legacy.heroes.teams[1][5], legacy.heroes.teams[1][1]
	legacy.starterDraft = StarterDraftConfig.createDefault()
	local returning = join(legacy)
	equal(returning[1].id, HeroRoster.STARTERS[5], "saved formation survives a pending draft")
	equal(legacy.heroes.heroes.lin_mei.level, 8, "saved hero level survives rejoin")
	equal(join(fresh)[1].id, templates[1].id, "fresh starter squad survives rejoin")
	fresh.heroes.activeTeam = 2
	equal(join(fresh), nil, "an intentionally empty formation remains empty")

	local function winsStageOne(wave: number?, seed: number): boolean
		local allies = BattleConfig.buildSquad(templates, 1)
		local enemies = if wave then BattleConfig.buildIdleWave(1, wave) else BattleConfig.buildStoryEnemies(1)
		local pstate = HeroPassives.applyToSquad(allies, levels, 1)
		local battle = BattleConfig.newBattle(allies, enemies)
		HeroPassives.attach(battle, pstate)
		local rng = function()
			seed = (seed * 48271) % 2147483647
			return seed / 2147483647
		end
		for round = 1, if wave then BattleConfig.IDLE_ROUND_CAP else BattleConfig.STORY_ROUND_CAP do
			battle.round = round
			HeroPassives.onRoundStart(battle, pstate)
			for _, unit in BattleConfig.turnOrder(battle) do
				local skip, _, preHp = HeroPassives.beforeAct(battle, pstate, unit)
				if not skip then
					local action = BattleConfig.act(battle, unit, rng)
					if action then
						HeroPassives.afterAct(battle, pstate, unit, action, preHp)
					end
				end
				local outcome = BattleConfig.outcome(battle)
				if outcome then
					return outcome == "victory"
				end
			end
		end
		return false
	end

	local seeds, waveWins, bossWins = 24, 0, 0
	for seed = 1, seeds do
		for wave = 1, BattleConfig.WAVES_PER_STAGE do
			if winsStageOne(wave, seed) then
				waveWins += 1
			end
		end
		if winsStageOne(nil, seed) then
			bossWins += 1
		end
	end
	equal(waveWins, seeds * BattleConfig.WAVES_PER_STAGE, "level-one starters can clear every Stage 1 idle wave")
	equal(bossWins, seeds, "level-one starters can defeat the Stage 1 boss")
	check(not OnboardingConfig.acceptsReport(1, "make_recruit"), "the guide requires a server-confirmed recruit")
	check(
		OnboardingConfig.isSatisfied(OnboardingConfig.getStep(4), { highestStage = 1, maxHeroLevel = 2 }),
		"a Stage 1 victory completes the guide's boss step"
	)
end

if #failures > 0 then
	for index, message in failures do
		if index <= 40 then
			print(`FAIL  {message}`)
		end
	end
	print(`heroes: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(
	`heroes: {#HeroRoster.Heroes} heroes, {#BondConfig.Bonds} bonds, {pixelSprites} pixel sprites, {checks} checks passed, `
		.. `first 10x over {firstMultiBatches}: Mythic {string.format("%.1f%%", firstMultiMythicShare * 100)}, `
		.. `Legendary or better {string.format("%.1f%%", firstMultiHighShare * 100)}`
)
