--!strict

--[[
	Headless checks for Hero Signature Techniques (Shared/Techniques + the cast path in BattleConfig.act).

	  lune run tools/verify/techniques.luau            run the checks
	  lune run tools/verify/techniques.luau --balance  also print clear rounds for a few fixtures

	Loads the modules straight from src and runs fights with a seeded generator.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local Techniques =
	luau.load(fs.readFile("src/ReplicatedStorage/Shared/Techniques.luau"), { debugName = "Techniques" })()
local HeroUpgradeConfig = luau.load(fs.readFile("src/ReplicatedStorage/HeroUpgradeConfig.luau"), {
	debugName = "HeroUpgradeConfig",
})()
local TECHNIQUES_PATH = {}
local HERO_UPGRADE_PATH = {}
local roster = fs.readFile("src/ReplicatedStorage/HeroRoster.luau")
local HeroRoster = luau.load(roster, {
	debugName = "HeroRoster",
	environment = {
		Color3 = roblox.Color3,
		script = { Parent = { Shared = { Techniques = TECHNIQUES_PATH }, HeroUpgradeConfig = HERO_UPGRADE_PATH } },
		require = function(target: any): any
			if target == HERO_UPGRADE_PATH then
				return HeroUpgradeConfig
			end
			assert(target == TECHNIQUES_PATH, "unexpected HeroRoster dependency")
			return Techniques
		end,
	},
})()
local BattleConfig = luau.load(fs.readFile("src/ReplicatedStorage/BattleConfig.luau"), {
	debugName = "BattleConfig",
	environment = {
		script = { Parent = { Shared = { Techniques = TECHNIQUES_PATH } } },
		require = function(target: any): any
			assert(target == TECHNIQUES_PATH, "BattleConfig requires something other than Shared/Techniques")
			return Techniques
		end,
	},
})()

local checks = 0
local failures: { string } = {}

local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end

local function finite(value: any): boolean
	return type(value) == "number" and value == value and math.abs(value) ~= math.huge
end

-- Small deterministic generator (LCG) so every run sees the same fights.
local function seeded(seed: number): () -> number
	local state = seed
	return function(): number
		state = (state * 1103515245 + 12345) % 2147483648
		return state / 2147483648
	end
end

-- Table ---------------------------------------------------------------------------------------------------

local KINDS: { [string]: boolean } = {}
for _, kind in Techniques.KINDS do
	KINDS[kind] = true
end

-- Every hero id in the hero config, plus the arena's starter squad.
local heroCount = 0
for id, english, hanzi in
	string.gmatch(
		roster,
		'\tid = "([%w_]+)",\n[^\n]*\n[^\n]*\n\t\ttechniqueName = "([^"]+)",\n\t\ttechniqueHanzi = "([^"]+)"'
	)
do
	heroCount += 1
	local technique = Techniques.get(id)
	check(technique ~= nil, `hero {id} has no technique`)
	if technique then
		check(technique.hanzi == hanzi, `{id}: hanzi {technique.hanzi} differs from HeroRoster {hanzi}`)
		check(technique.english == english, `{id}: english name differs from HeroRoster "{english}"`)
	end
end
check(heroCount == 23, `only {heroCount} heroes were read from HeroRoster`)
for _, template in BattleConfig.StarterSquad do
	check(Techniques.get(template.id) ~= nil, `starter {template.id} has no technique`)
end

local kindsUsed: { [string]: boolean } = {}
local crossoverCount, awakenedCount = 0, 0
for id, technique in Techniques.ByHero do
	kindsUsed[technique.kind] = true
	check(KINDS[technique.kind] == true, `{id}: unknown kind {technique.kind}`)
	if string.match(id, "^char_%d%d%d%d") then
		crossoverCount += 1
		check(technique.hanzi == "", `{id}: crossover technique must use English display text`)
		if string.match(id, "_awakened$") then
			awakenedCount += 1
			local baseId = string.gsub(id, "_awakened$", "")
			local base = Techniques.get(baseId)
			check(base and base.english ~= technique.english, `{id}: evolved technique must differ from base`)
		end
	else
		check(utf8.len(technique.hanzi) ~= nil and #technique.hanzi >= 6, `{id}: hanzi name is missing`)
	end
	check(not string.find(technique.hanzi, "[%w%s]"), `{id}: hanzi name holds latin text`)
	check(#technique.english >= 4 and #technique.english <= 28, `{id}: english name length`)
	check(
		finite(technique.energyCost) and technique.energyCost >= 60 and technique.energyCost <= Techniques.ENERGY_CAP,
		`{id}: energyCost {technique.energyCost} outside 60..{Techniques.ENERGY_CAP}`
	)
	local low, high = 1.5, 2.5
	if technique.kind == "sweep" then
		low, high = 0.4, 0.9
	elseif technique.kind == "heal" or technique.kind == "shield" then
		low, high = 0.5, 1.5
	elseif technique.kind == "stun" then
		low, high = 0.8, 1.5
	end
	check(
		finite(technique.power) and technique.power >= low and technique.power <= high,
		`{id}: {technique.kind} power {technique.power} outside {low}..{high}`
	)
end
check(crossoverCount == 56 + 14 and awakenedCount == 14, "all crossover fighters have techniques")
for kind in KINDS do
	check(kindsUsed[kind], `no hero uses the {kind} kind`)
end
check(Techniques.DAMAGE_SCALE == BattleConfig.DAMAGE_SCALE, "Techniques.DAMAGE_SCALE differs from BattleConfig")
check(Techniques.ENERGY_CAP == 100, "energy cap is 100")
check(Techniques.ENERGY_PER_ATTACK > 0 and Techniques.ENERGY_PER_ATTACK <= 50, "a cast takes at least two attacks")
check(
	Techniques.ENERGY_PER_HIT_TAKEN > 0 and Techniques.ENERGY_PER_HIT_TAKEN <= Techniques.ENERGY_PER_ATTACK,
	"hit gain"
)
check(Techniques.gain(95, 25) == 100, "energy caps at 100")
check(Techniques.gain(0 / 0, 25) == 25 and Techniques.gain(10, 0 / 0) == 10, "nan energy")
check(Techniques.gain(10, -50) == 0, "energy never goes negative")
check(Techniques.ratio(50, 100) == 0.5 and Techniques.ratio(500, 100) == 1, "meter ratio")
check(Techniques.ratio(0 / 0, 100) == 0 and Techniques.ratio(50, 0) == 0, "meter ratio guards")

-- Resolver ------------------------------------------------------------------------------------------------

local function fighter(uid: string, hp: number, atk: number, def: number): any
	return { uid = uid, hp = hp, maxHp = math.max(hp, 1), atk = atk, def = def, stun = 0, stunGuard = 0 }
end

local function party(): ({ any }, { any })
	local allies = { fighter("a1", 700, 66, 34), fighter("a2", 0, 50, 44), fighter("a3", 300, 72, 18) }
	local enemies = { fighter("e1", 1500, 52, 14), fighter("e2", 120, 40, 10), fighter("e3", 0, 40, 10) }
	return allies, enemies
end

local function encode(results: { any }): string
	local parts = {}
	for _, r in results do
		table.insert(parts, `{r.targetId}:{r.damage}:{r.heal}:{r.shield}:{r.stunTurns}`)
	end
	return table.concat(parts, "|")
end

for id, technique in Techniques.ByHero do
	local allies, enemies = party()
	local before = encode(allies) .. allies[1].hp .. enemies[1].hp
	local first = Techniques.resolve(technique, allies[1], allies, enemies, seeded(7))
	local second = Techniques.resolve(technique, allies[1], allies, enemies, seeded(7))
	check(encode(first) == encode(second), `{id}: resolver is not deterministic for one seed`)
	check(encode(allies) .. allies[1].hp .. enemies[1].hp == before, `{id}: resolver mutated its arguments`)
	check(#first >= 1 and #first <= Techniques.MAX_RESULTS, `{id}: {#first} results`)
	local live = { a1 = true, a3 = true, e1 = true, e2 = true }
	for _, result in first do
		check(live[result.targetId] == true, `{id}: targets fallen or unknown unit {result.targetId}`)
		for _, key in { "damage", "heal", "shield", "stunTurns" } do
			local value = result[key]
			check(value == nil or (finite(value) and value >= 1 and value % 1 == 0), `{id}: {key} is {value}`)
		end
		local hostile = string.sub(result.targetId, 1, 1) == "e"
		check(hostile == (result.damage ~= nil), `{id}: damage on the wrong side`)
		check(hostile or result.heal ~= nil or result.shield ~= nil, `{id}: empty ally result`)
		check(result.stunTurns == nil or technique.kind == "stun", `{id}: stuns without being a stun`)
	end
	if technique.kind == "sweep" then
		check(#first == 2, `{id}: sweep hits every living enemy`)
	elseif technique.kind == "strike" then
		check(#first == 1 and first[1].targetId == "e2", `{id}: strike picks the lowest-HP enemy`)
	elseif technique.kind == "stun" then
		check(first[1].stunTurns == Techniques.STUN_TURNS, `{id}: stun lands on a fresh target`)
		enemies[1].stunGuard = 1
		enemies[2].stunGuard = 1
		local guarded = Techniques.resolve(technique, allies[1], allies, enemies, seeded(7))
		check(guarded[1].stunTurns == nil, `{id}: stun ignores the guard`)
		check(guarded[1].resisted == true, `{id}: a stun on a steadfast target is not marked resisted`)
		check(first[1].resisted == nil, `{id}: a stun that lands is marked resisted`)
	end
	-- Degenerate fighters never produce NaN or infinite numbers.
	local odd = { fighter("e1", 10, 0, 0) }
	for _, result in Techniques.resolve(technique, fighter("a1", 1, 0, 0), { fighter("a1", 1, 0, 0) }, odd, seeded(1)) do
		for _, key in { "damage", "heal", "shield" } do
			check(result[key] == nil or finite(result[key]), `{id}: {key} is not finite for a 0 ATK caster`)
		end
	end
	check(#Techniques.resolve(technique, allies[1], {}, {}, seeded(1)) == 0, `{id}: results with nobody on the field`)
end

do
	local allies, enemies = party()
	local sweep = Techniques.ByHero.luo_jing
	local ward = Techniques.ByHero.qiao_ren
	check(sweep.kind == "sweep" and sweep.power == 0.65, "Eight Gates Unsealed is a low-power sweep")
	local results = Techniques.resolve(ward, allies[1], allies, enemies, seeded(7))
	check(ward.kind == "shield" and #results == 2, "River Holds the Line wards every living ally")
	for index, target in { allies[1], allies[3] } do
		local result = results[index]
		check(
			result and result.targetId == target.uid and result.shield == math.floor(allies[1].atk * 1.05),
			`River Holds the Line gives {target.uid} a ward worth 105% of caster ATK`
		)
	end
end

-- Client-side sanitiser: clamps, drops junk, never throws.
do
	local clean = Techniques.sanitizeResults({
		{ targetId = "e1", damage = 12.9, stunTurns = 99, hp = -5 },
		{ targetId = 4, damage = 5 },
		{ targetId = "a1", heal = 0 / 0, shield = math.huge, damage = -3 },
		"junk",
		{ targetId = "e2", damage = 1 },
	})
	check(#clean == 2, `sanitiser kept {#clean} entries`)
	check(
		clean[1].damage == 12 and clean[1].stunTurns == Techniques.STUN_TURNS and clean[1].hp == 0,
		"sanitiser clamps"
	)
	check(clean[2].heal == nil and clean[2].shield == nil and clean[2].damage == nil, "sanitiser drops nan / inf")
	check(#Techniques.sanitizeResults(nil) == 0 and #Techniques.sanitizeResults("x") == 0, "sanitiser on junk")
	local many = {}
	for index = 1, 50 do
		many[index] = { targetId = "e1", damage = 1 }
	end
	check(#Techniques.sanitizeResults(many) == Techniques.MAX_RESULTS, "sanitiser caps the list")
end

-- Boss table -----------------------------------------------------------------------------------------------

-- Every Story boss in the stage data: the arena's story stages and Storyline Acts I-XXIV. Each has an entry
-- whose English name is the boss's `skill`. A boss who returns in a later act (Bai Wuchen) counts once.
local bossCount = 0
local bossSeen: { [string]: boolean } = {}
local function bossEntry(id: string, skill: string)
	if not bossSeen[id] then
		bossSeen[id] = true
		bossCount += 1
	end
	local technique = Techniques.get(id, true)
	check(technique ~= nil, `story boss {id} has no technique`)
	check(technique == nil or technique.english == skill, `{id}: english name differs from its skill "{skill}"`)
end
for stage = 1, BattleConfig.STORY_STAGE_COUNT do
	local story = BattleConfig.getStoryStage(stage)
	bossEntry(story.boss.id, story.skill)
end
check(bossCount == 15, `{bossCount} arena story bosses were read`)
for _, name in
	{
		"StorylineActI",
		"StorylineConfig",
		"StorylineActIII",
		"StorylineActIV",
		"StorylineActV",
		"StorylineActVI",
		"StorylineActVII",
		"StorylineActVIII",
		"StorylineActIX",
		"StorylineActX",
		"StorylineActXI",
		"StorylineActXII",
		"StorylineActXIII",
		"StorylineActXIV",
		"StorylineActXV",
		"StorylineActXVI",
		"StorylineActXVII",
		"StorylineActXVIII",
		"StorylineActXIX",
		"StorylineActXX",
		"StorylineActXXI",
		"StorylineActXXII",
		"StorylineActXXIII",
		"StorylineActXXIV",
	}
do
	local source = fs.readFile(`src/ReplicatedStorage/Shared/{name}.luau`)
	-- boss( id, name, title, sprite, faction, weapon, skill, ...
	local pattern = 'boss%(\n%s*"([%w_]+)",\n[^\n]*\n[^\n]*\n[^\n]*\n[^\n]*\n[^\n]*\n%s*"([^"]+)",'
	for id, skill in string.gmatch(source, pattern) do
		bossEntry(id, skill)
	end
end
check(bossCount == 138, `{bossCount} story bosses were read from the stage data, expected 138`)
local towerCampaign = fs.readFile("src/ReplicatedStorage/Shared/TowerCampaignConfig.luau")
local towerBossIds: { [string]: string } = {}
local towerBossCount = 0
for bossId, skill in
	string.gmatch(towerCampaign, 'bossId = "([%w_]+)",\n[^\n]*\n[^\n]*\n[^\n]*\n\t\t\t\tskill = "([^"]+)"')
do
	towerBossCount += 1
	towerBossIds[bossId] = skill
	local tech = Techniques.get(bossId, true)
	check(tech ~= nil, `manhwa world boss {bossId} has no technique in Techniques.ByBoss`)
	if tech then
		check(tech.english == skill, `manhwa world boss {bossId}: english "{tech.english}" differs from "{skill}"`)
		check(tech.hanzi == "", `manhwa world boss {bossId}: must use English display text`)
	end
end
check(towerBossCount == 42, `{towerBossCount} manhwa world bosses were read from TowerCampaignConfig, expected 42`)
local bossKinds: { [string]: boolean } = { strike = true, sweep = true, stun = true, rage = true }
local bossRows = 0
local farmBossCount = 0
for id, technique in Techniques.ByBoss do
	bossRows += 1
	local farmBoss = string.match(id, "^farm_[%w_]+_boss$") ~= nil
	if farmBoss then
		farmBossCount += 1
	end
	check(Techniques.ByHero[id] == nil, `{id} is both a hero and a boss`)
	check(bossKinds[technique.kind] == true, `boss {id}: kind {technique.kind}`)
	if towerBossIds[id] or farmBoss then
		check(technique.hanzi == "", `boss {id}: manhwa boss must use English display text`)
	else
		check(not string.find(technique.hanzi, "[%w%s]") and #technique.hanzi >= 6, `boss {id}: hanzi name`)
	end
	check(#technique.english >= 4 and #technique.english <= 28, `boss {id}: english name length`)
	check(technique.energyCost == Techniques.ENERGY_CAP, `boss {id}: energyCost`)
	check(
		technique.chargeTurns == 1 or technique.chargeTurns == 2,
		`boss {id}: chargeTurns {technique.chargeTurns} outside 1..{Techniques.MAX_CHARGE_TURNS}`
	)
	local low, high = 1.8, 3
	if technique.kind == "sweep" then
		low, high = 0.6, 1.4
	elseif technique.kind ~= "strike" then
		low, high = 1, 2
	end
	check(
		finite(technique.power) and technique.power >= low and technique.power <= high,
		`boss {id}: {technique.kind} power {technique.power} outside {low}..{high}`
	)
	local allies, enemies = party()
	local results = Techniques.resolve(technique, enemies[1], enemies, allies, seeded(3))
	local again = Techniques.resolve(technique, enemies[1], enemies, allies, seeded(3))
	check(encode(results) == encode(again), `boss {id}: resolver is not deterministic`)
	for _, result in results do
		for _, key in { "damage", "stunTurns", "rage" } do
			check(result[key] == nil or (finite(result[key]) and result[key] >= 1), `boss {id}: {key}`)
		end
	end
	if technique.kind == "rage" then
		check(results[2] and results[2].rage == Techniques.RAGE_MULTIPLIER, `boss {id}: rage raises ATK`)
		enemies[1].raged = true
		check(#Techniques.resolve(technique, enemies[1], enemies, allies, seeded(3)) == 1, `boss {id}: rage twice`)
	end
end
check(farmBossCount == 7, `ByBoss has {farmBossCount} idle farm bosses, expected seven`)
local expectedBosses = bossCount + towerBossCount + farmBossCount
check(bossRows == expectedBosses, `ByBoss has {bossRows} rows for {expectedBosses} bosses`)
check(Techniques.RAGE_MULTIPLIER == 1.3, "rage is ATK x1.3")

-- A stun prefers the enemy that is gathering force, unless its guard is up.
do
	local stun = Techniques.ByHero.song_yuan
	local allies, enemies = party()
	enemies[2].charging = 1
	local results = Techniques.resolve(stun, allies[1], allies, enemies, seeded(5))
	check(results[1].targetId == "e2" and results[1].stunTurns == 1, "stun goes for the charging enemy")
	enemies[2].stunGuard = 1
	results = Techniques.resolve(stun, allies[1], allies, enemies, seeded(5))
	check(results[1].targetId == "e1", "a guarded charging enemy is not the stun target")
end

-- Steadfast (抗), step by step on one battle: a stun lands, the unit loses one turn, then for
-- STEADFAST_TURNS of its own actions another stun is resisted; after that it can be stunned again.
do
	local stunner = table.clone(BattleConfig.StarterSquad[1])
	stunner.id = "song_yuan"
	local battle = BattleConfig.newBattle(BattleConfig.buildSquad({ stunner }), BattleConfig.buildIdleWave(1, 1))
	local random = seeded(11)
	local hero, foe = battle.units[1], nil
	for _, unit in battle.units do
		if unit.side == "enemy" then
			foe = foe or unit
			unit.hp, unit.maxHp = 1e6, 1e6
		end
	end
	hero.hp, hero.maxHp = 1e6, 1e6
	-- With nobody open the stun goes for the most dangerous enemy: make that `foe`.
	foe.atk = 1000
	local function castStun(): any
		hero.energy = Techniques.ENERGY_CAP
		local action = BattleConfig.act(battle, hero, random)
		assert(action and action.kind == "technique", "the stunner did not cast")
		for _, result in action.results do
			if result.targetId == foe.uid then
				return result
			end
		end
		return {}
	end
	-- Only `foe` can be picked: every other enemy is already steadfast for the whole test.
	for _, unit in battle.units do
		if unit.side == "enemy" and unit ~= foe then
			unit.stunGuard = 1e6
		end
	end
	check(castStun().stunTurns == Techniques.STUN_TURNS and foe.stun == Techniques.STUN_TURNS, "first stun lands")
	check(castStun().resisted == true and foe.stun == Techniques.STUN_TURNS, "a stunned unit is stunned again")
	check(BattleConfig.act(battle, foe, random) == nil and foe.stun == 0, "the stunned unit loses one turn")
	check(foe.stunGuard == Techniques.STEADFAST_TURNS, "no steadfast window after waking")
	for turn = 1, Techniques.STEADFAST_TURNS do
		local result = castStun()
		check(
			result.resisted == true and result.stunTurns == nil and foe.stun == 0,
			`re-stunned inside the steadfast window (action {turn} of {Techniques.STEADFAST_TURNS})`
		)
		check(result.damage ~= nil and result.damage >= 1, "a resisted stun deals no damage")
		check(BattleConfig.act(battle, foe, random) ~= nil, "a steadfast unit lost its turn")
	end
	check(foe.stunGuard == 0, "the steadfast window outlasts its actions")
	check(castStun().stunTurns == Techniques.STUN_TURNS and foe.stun > 0, "stun lands again once the window is over")
end
check(Techniques.STEADFAST_TURNS > Techniques.MAX_CHARGE_TURNS, "a boss can be staggered twice in one gathering")
check(Techniques.STAGGER_POWER > 0 and Techniques.STAGGER_POWER < 1, "a staggered cast is not weakened")

-- Battle sim ----------------------------------------------------------------------------------------------

type Stats = {
	result: string,
	rounds: number,
	casts: number,
	charges: number,
	unleashes: number,
	interrupts: number,
	enemyStunned: number,
	enemyTurns: number,
	maxStreak: number,
	staggers: number,
	weakened: number,
	resists: number,
}

-- Keep the same base stats and turn order in each slot so the lineups differ only in their techniques.
local function lineup(ids: { string }): { any }
	local squad = {}
	for slot, id in ids do
		local template = table.clone(BattleConfig.StarterSquad[slot])
		template.id = id
		squad[slot] = template
	end
	return squad
end
local STARTERS = BattleConfig.StarterSquad
-- Three stunners (北斗陣, 縛鐵網, 白骨牢) in the front and striker slots.
local STUN_HEAVY = lineup({ "tang_gang", "mo_gu", "song_yuan", "jade_archer", "elder_shen" })

-- One stunner (北斗陣) in the striker slot, the rest starters.
local MIXED = lineup({ "general_wei", "iron_monk", "song_yuan", "jade_archer", "elder_shen" })

-- Arc IV heroes. Mei Lan (heal + jade ward) takes the healer's slot of the starter squad; the second lineup
-- fields all three: Ah Yu (stun, cannot be stunned), Bai Wuchen (strike) and Mei Lan.
local MEI_LAN = lineup({ "general_wei", "iron_monk", "lin_mei", "jade_archer", "mei_lan" })
local ARC_IV = lineup({ "general_wei", "ah_yu", "wuchen", "jade_archer", "mei_lan" })

local function trainHeroes(squad: { any }, heroLevel: number): { any }
	local trained = {}
	-- Give each hero the same training so the technique swaps keep comparable stats.
	local growth = 1 + HeroRoster.LEVEL_STAT_GROWTH * (heroLevel - 1)
	for slot, base in squad do
		local hero = table.clone(base)
		hero.hp = math.floor(base.hp * growth)
		hero.atk = math.floor(base.atk * growth)
		hero.def = math.floor(base.def * growth)
		trained[slot] = hero
	end
	return trained
end

local function fight(squad: { any }, enemies: { any }, seed: number, roundCap: number): Stats
	local random = seeded(seed)
	local battle = BattleConfig.newBattle(BattleConfig.buildSquad(squad), enemies)
	local stats: Stats = {
		result = "timeout",
		rounds = roundCap,
		casts = 0,
		charges = 0,
		unleashes = 0,
		interrupts = 0,
		enemyStunned = 0,
		enemyTurns = 0,
		maxStreak = 0,
		staggers = 0,
		weakened = 0,
		resists = 0,
	}
	local streak: { [string]: number } = {}
	local gathering: { [string]: number } = {}
	local secondForms = 0
	local baseAtk: { [string]: number } = {}
	for _, unit in battle.units do
		baseAtk[unit.uid] = unit.atk
	end
	for round = 1, roundCap do
		for _, actor in BattleConfig.turnOrder(battle) do
			local stunned = actor.hp > 0 and actor.stun > 0
			local wasCharging = actor.charging
			local wasStaggered = actor.staggered
			-- Steadfast (抗): who was inside a resist window (or already stunned) before this action.
			local guarded: { [string]: boolean } = {}
			for _, unit in battle.units do
				guarded[unit.uid] = unit.stun > 0 or unit.stunGuard > 0
			end
			local action = BattleConfig.act(battle, actor, random)
			for _, result in if action and action.results then action.results else {} do
				if result.stunTurns or result.interrupt then
					check(
						not guarded[result.targetId],
						`{result.targetId} was stunned or staggered inside its steadfast window (seed {seed})`
					)
				end
				if result.resisted then
					stats.resists += 1
					check(guarded[result.targetId] and not result.stunTurns, "a resisted stun still took")
				end
			end
			if action and action.kind == "technique" and actor.isBoss and wasStaggered then
				stats.weakened += 1
				check(not actor.staggered, "a weakened cast left the boss staggered")
			end
			if actor.side == "enemy" and actor.hp > 0 then
				stats.enemyTurns += 1
				streak[actor.uid] = if stunned then (streak[actor.uid] or 0) + 1 else 0
				stats.maxStreak = math.max(stats.maxStreak, streak[actor.uid])
				if stunned then
					stats.enemyStunned += 1
					check(action == nil, "a stunned unit still acted")
				end
			end
			if action and action.kind == "charge" then
				stats.charges += if wasCharging == 0 then 1 else 0
				gathering[actor.uid] = (gathering[actor.uid] or 0) + 1
				local technique = Techniques.get(action.techniqueId, true)
				check(actor.isBoss and technique ~= nil, "a charge by something other than a story boss")
				check(#action.hits == 0, "a boss attacked while gathering force")
				check(
					technique ~= nil and gathering[actor.uid] <= technique.chargeTurns,
					`{actor.id} gathered force for {gathering[actor.uid]} turns in a row`
				)
				check(action.charging == actor.charging and actor.charging >= 1, "charge turns left")
				if action.phase == 2 then
					secondForms += 1
					check(actor.hp < actor.maxHp * Techniques.PHASE_TWO_HP, "second form above half HP")
				end
			elseif action and (action.kind == "technique" or action.kind == "interrupt") then
				stats.casts += 1
				check(Techniques.get(action.techniqueId, actor.isBoss) ~= nil, "cast of an unknown technique")
				check(action.casterId == actor.uid and actor.energy == 0, "a cast empties the caster's meter")
				check(#action.results >= 1, "a cast with no results")
				if actor.isBoss then
					stats.unleashes += 1
					check(
						wasCharging == 1 and (gathering[actor.uid] or 0) >= 1,
						"a boss unleashed without gathering force"
					)
					gathering[actor.uid] = 0
				end
				local broke = 0
				for _, result in action.results do
					if result.interrupt then
						broke += 1
						local target = battle.byUid[result.targetId]
						check(target.isBoss and target.charging == 0, "a stagger stops the boss gathering")
						check(target.stun == 0 and result.stunTurns == nil, "a staggered boss also lost its turn")
						check(
							target.staggered and target.stunGuard == Techniques.STEADFAST_TURNS,
							"a staggered boss is not steadfast with a weakened cast"
						)
						stats.staggers += 1
						gathering[target.uid] = 0
					end
				end
				stats.interrupts += broke
				check((action.kind == "interrupt") == (broke > 0), "interrupt action kind")
			end
			for _, unit in battle.units do
				check(
					finite(unit.hp) and unit.hp >= 0 and unit.hp <= unit.maxHp,
					`{unit.uid} hp {unit.hp} out of range (seed {seed})`
				)
				check(
					finite(unit.energy) and unit.energy >= 0 and unit.energy <= Techniques.ENERGY_CAP,
					`{unit.uid} energy {unit.energy} out of range`
				)
				check(finite(unit.shield) and unit.shield >= 0, `{unit.uid} shield {unit.shield}`)
				check(unit.side == "ally" or unit.isBoss or unit.energy == 0, "a mob built Inner Energy")
				check(unit.isBoss or unit.charging == 0, "only bosses gather force")
				check(unit.charging >= 0 and unit.charging <= Techniques.MAX_CHARGE_TURNS, "charge turns in range")
				check(unit.stun == 0 or unit.charging == 0, "a stunned unit is still gathering force")
				check(
					finite(unit.atk) and unit.atk <= math.floor(baseAtk[unit.uid] * Techniques.RAGE_MULTIPLIER),
					`{unit.uid} raged more than once`
				)
			end
			local outcome = BattleConfig.outcome(battle)
			if outcome then
				stats.result = outcome
				stats.rounds = round
				break
			end
		end
		if stats.result ~= "timeout" then
			break
		end
	end
	check(secondForms <= 1, `{secondForms} second forms in one fight`)
	return stats
end

type Fixture = { name: string, squad: { any }, heroLevel: number, cap: number, build: () -> { any } }
local function story(name: string, squad: { any }, stage: number, heroLevel: number): Fixture
	return {
		name = `{name}, hero Lv {heroLevel}`,
		squad = squad,
		heroLevel = heroLevel,
		cap = BattleConfig.STORY_ROUND_CAP,
		build = function()
			return BattleConfig.buildStoryEnemies(stage)
		end,
	}
end
local FIXTURES: { Fixture } = {
	{
		name = "idle stage 1 wave 5, hero Lv 1",
		squad = STARTERS,
		heroLevel = 1,
		cap = BattleConfig.IDLE_ROUND_CAP,
		build = function()
			return BattleConfig.buildIdleWave(1, 5)
		end,
	},
	story("story 1 Iron Fang Gou", STARTERS, 1, 1),
	story("story 5 Iron Blood Warlord", STARTERS, 5, 10),
	story("story 5 Iron Blood Warlord", STARTERS, 5, 7),
	story("story 10 Crimson Lotus Elder", STARTERS, 10, 37),
	story("story 10 Crimson Lotus Elder", STARTERS, 10, 32),
	story("stun-heavy vs story 5", STUN_HEAVY, 5, 7),
	story("stun-heavy vs story 10", STUN_HEAVY, 10, 32),
	story("stun-heavy vs story 15", STUN_HEAVY, 15, 73),
	story("stun-heavy vs story 10", STUN_HEAVY, 10, 37),
	story("mixed vs story 10", MIXED, 10, 32),
	story("mixed vs story 10", MIXED, 10, 37),
	-- The Arc IV lineups share the lower training levels used for these Story stages.
	story("mei lan vs story 5", MEI_LAN, 5, 7),
	story("mei lan vs story 10", MEI_LAN, 10, 32),
	story("mei lan vs story 15", MEI_LAN, 15, 73),
	story("arc iv vs story 5", ARC_IV, 5, 7),
	story("arc iv vs story 10", ARC_IV, 10, 32),
	story("arc iv vs story 15", ARC_IV, 15, 73),
}

-- Win-rate ceilings and round floors for the Arc IV lineups at the three Story spots.
local ARC_IV_LIMITS: { [string]: { maxWin: number, minRounds: number } } = {
	["mei lan vs story 5, hero Lv 7"] = { maxWin = 1, minRounds = 7 },
	["mei lan vs story 10, hero Lv 32"] = { maxWin = 0.5, minRounds = 10 },
	["mei lan vs story 15, hero Lv 73"] = { maxWin = 0.1, minRounds = 8 },
	["arc iv vs story 5, hero Lv 7"] = { maxWin = 1, minRounds = 7 },
	["arc iv vs story 10, hero Lv 32"] = { maxWin = 0.7, minRounds = 10 },
	["arc iv vs story 15, hero Lv 73"] = { maxWin = 0.1, minRounds = 8 },
}

local SEEDS = 200
local balance = table.find(process.args, "--balance") ~= nil
local totalCasts, stunned, turns, longest = 0, 0, 0, 0
local charges, unleashes, interrupts, stunHeavyInterrupts = 0, 0, 0, 0
local weakened, resists = 0, 0
for _, fixture in FIXTURES do
	local wins, rounds, broken, begun = 0, 0, 0, 0
	local heroes = trainHeroes(fixture.squad, fixture.heroLevel)
	for seed = 1, SEEDS do
		local stats = fight(heroes, fixture.build(), seed, fixture.cap)
		local again = fight(heroes, fixture.build(), seed, fixture.cap)
		check(
			stats.result == again.result and stats.rounds == again.rounds,
			`{fixture.name}: seed {seed} is not deterministic`
		)
		wins += if stats.result == "victory" then 1 else 0
		rounds += stats.rounds
		totalCasts += stats.casts
		stunned += stats.enemyStunned
		turns += stats.enemyTurns
		longest = math.max(longest, stats.maxStreak)
		begun += stats.charges
		broken += stats.interrupts
		unleashes += stats.unleashes
		weakened += stats.weakened
		resists += stats.resists
		check(stats.interrupts == stats.staggers, `{fixture.name}: interrupt count`)
		check(stats.unleashes <= stats.charges, `{fixture.name}: more casts landed than began`)
	end
	charges += begun
	interrupts += broken
	if fixture.squad == STUN_HEAVY then
		stunHeavyInterrupts += broken
	end
	-- A Mei Lan team does not trivialise a boss: under-levelled squads still mostly lose where the starters
	-- do, and no fixture boss falls in a handful of rounds.
	local limit = ARC_IV_LIMITS[fixture.name]
	if limit then
		check(
			wins / SEEDS <= limit.maxWin,
			`{fixture.name}: wins {wins / SEEDS * 100}% of fights, over the {limit.maxWin * 100}% limit`
		)
		check(rounds / SEEDS >= limit.minRounds, `{fixture.name}: {rounds / SEEDS} rounds on average`)
	end
	if balance then
		print(
			string.format(
				"balance: %-36s win %5.1f%%  mean rounds %5.2f  boss casts %.2f/fight, %2.0f%% staggered",
				fixture.name,
				wins / SEEDS * 100,
				rounds / SEEDS,
				begun / SEEDS,
				if begun > 0 then broken / begun * 100 else 0
			)
		)
	end
end
check(charges >= SEEDS and unleashes >= SEEDS, `bosses gathered force {charges} times and unleashed {unleashes}`)
check(stunHeavyInterrupts >= 50, `the stun-heavy lineup broke only {stunHeavyInterrupts} casts`)
check(interrupts < charges, "every boss cast was interrupted")
check(weakened >= 50, `only {weakened} staggered casts landed weakened`)
check(resists >= 50, `only {resists} stuns were resisted across the fixtures`)
check(totalCasts >= SEEDS, `only {totalCasts} casts across the fixtures`)
check(longest <= Techniques.STUN_TURNS, `an enemy lost {longest} turns in a row to stuns`)
check(turns > 0 and stunned / turns <= 0.34, `enemies lost {stunned}/{turns} turns to stuns`)
-- Story bosses are not trivialised: the first boss still takes more than two rounds on average.
do
	local rounds = 0
	for seed = 1, 50 do
		rounds += fight(STARTERS, BattleConfig.buildStoryEnemies(1), seed, BattleConfig.STORY_ROUND_CAP).rounds
	end
	check(rounds / 50 >= 3, `story 1 clears in {rounds / 50} rounds on average`)
end

print(`techniques: {checks} checks`)
if #failures > 0 then
	print(`techniques: {#failures} failure(s)`)
	for index, message in failures do
		if index > 20 then
			break
		end
		print("  " .. message)
	end
	process.exit(1)
end
print("techniques: OK")
