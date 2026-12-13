--!strict

-- Technique mastery verifier (`lune run tools/verify/mastery.luau`).
--
-- Checks 參悟: the rank table (costs and level gates rise, every gate is reachable), the sanitiser, that a
-- studied technique deals, heals and shields more in a real battle while a boss gains nothing, and that
-- the rank is saved, published with the lineup, and studied only through the server.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local ROOT = "src/ReplicatedStorage"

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
local function load(path: string): any
	if loaded[path] == nil then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				game = {
					GetService = function(_, name: string): any
						return node(`src/{name}`)
					end,
				},
				Color3 = {
					fromRGB = function(r: number, g: number, b: number): any
						return { R = r / 255, G = g / 255, B = b / 255 }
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

local BattleConfig = load(`{ROOT}/BattleConfig`)
local HeroRoster = load(`{ROOT}/HeroRoster`)

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function has(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

local Techniques = load(`{ROOT}/Shared/Techniques`)

local MAX = Techniques.MAX_MASTERY
check(MAX >= 1, "there must be at least one rank")
check(#Techniques.MASTERY_COSTS == MAX, "one cost per rank")
check(#Techniques.MASTERY_LEVELS == MAX, "one level gate per rank")
check(Techniques.MASTERY_POWER > 0 and Techniques.MASTERY_POWER * MAX <= 1, "a full mastery must stay within +100%")
local topCap = HeroRoster.LEVEL_CAPS[#HeroRoster.LEVEL_CAPS]
local total = 0
for rank = 1, MAX do
	local cost = Techniques.MASTERY_COSTS[rank]
	local level = Techniques.MASTERY_LEVELS[rank]
	total += cost
	check(cost > 0 and cost % 1 == 0, `rank {rank} cost must be a whole number of Coins`)
	check(level >= 1 and level <= topCap, `rank {rank} must be reachable (Lv {level} of {topCap})`)
	if rank > 1 then
		check(cost > Techniques.MASTERY_COSTS[rank - 1], `rank {rank} must cost more than the last`)
		check(level > Techniques.MASTERY_LEVELS[rank - 1], `rank {rank} must need a higher level than the last`)
	end
	check(Techniques.masteryCost(rank - 1) == cost, `masteryCost({rank - 1})`)
	check(Techniques.masteryLevel(rank - 1) == level, `masteryLevel({rank - 1})`)
	check(
		math.abs(Techniques.masteryMultiplier(rank) - (1 + rank * Techniques.MASTERY_POWER)) < 1e-9,
		`masteryMultiplier({rank})`
	)
end
check(Techniques.masteryCost(MAX) == nil, "no cost past the last rank")
check(Techniques.masteryLevel(MAX) == nil, "no level gate past the last rank")
check(Techniques.masteryMultiplier(0) == 1, "an unstudied technique is unchanged")

for _, case in
	{
		{ nil, 0 },
		{ "3", 0 },
		{ {}, 0 },
		{ 0 / 0, 0 },
		{ -4, 0 },
		{ 0, 0 },
		{ 0.9, 0 },
		{ 1, 1 },
		{ 2.7, 2 },
		{ MAX, MAX },
		{ MAX + 1, MAX },
		{ math.huge, MAX },
	} :: { { any } }
do
	check(Techniques.sanitizeMastery(case[1]) == case[2], `sanitizeMastery({tostring(case[1])}) must be {case[2]}`)
end

-- Battle: each hero casts once at rank 0 and once fully studied; what the cast does must scale.
local function template(id: string, mastery: number?): any
	return {
		id = id,
		name = id,
		faction = "ink",
		weapon = "sword",
		role = "striker",
		hp = 1000000,
		atk = 5000,
		def = 100,
		spd = 100,
		mastery = mastery,
	}
end
local function castOnce(heroId: string, mastery: number?, isBoss: boolean): (number, number, number)
	local allies = BattleConfig.buildSquad({ template(heroId, mastery), template("ally", nil) }, 1)
	local enemies = BattleConfig.buildSquad({ template("e1", nil), template("e2", nil) }, 1)
	for _, enemy in enemies do
		enemy.side = "enemy"
		enemy.uid = "enemy" .. enemy.uid
	end
	local battle = BattleConfig.newBattle(allies, enemies)
	local actor = allies[1]
	if isBoss then
		actor.isBoss = true
	end
	for _, ally in allies do
		ally.hp = 1
	end
	actor.energy = Techniques.ENERGY_CAP
	local action = BattleConfig.act(battle, actor, function()
		return 0.5
	end)
	local damage = 0
	if action then
		for _, hit in action.hits do
			damage += hit.amount
		end
	end
	local healed, shield = 0, 0
	for _, ally in allies do
		healed += ally.hp - 1
		shield += ally.shield
	end
	return damage, healed, shield
end
local function scaled(studied: number, plain: number, by: number): boolean
	return math.abs(studied - plain * by) <= math.max(2, plain * 0.001)
end

local full = Techniques.masteryMultiplier(MAX)
local kinds: { [string]: number } = {}
local heroes = 0
for _, hero in HeroRoster.Heroes do
	local technique = Techniques.get(hero.id, false)
	check(technique ~= nil, `{hero.id} has no technique to study`)
	if technique then
		heroes += 1
		kinds[technique.kind] = (kinds[technique.kind] or 0) + 1
		check(Techniques.describeKind(technique) ~= "Technique", `{technique.kind} has no description`)
		local damage0, heal0, shield0 = castOnce(hero.id, 0, false)
		local damageNil, healNil, shieldNil = castOnce(hero.id, nil, false)
		local damage5, heal5, shield5 = castOnce(hero.id, MAX, false)
		check(damage0 + heal0 + shield0 > 0, `{hero.id}'s cast must do something`)
		check(
			damageNil == damage0 and healNil == heal0 and shieldNil == shield0,
			`{hero.id}: a missing rank must fight as rank 0`
		)
		check(scaled(damage5, damage0, full), `{hero.id}: damage {damage0} -> {damage5}, want x{full}`)
		check(scaled(heal5, heal0, full), `{hero.id}: healing {heal0} -> {heal5}, want x{full}`)
		check(scaled(shield5, shield0, full), `{hero.id}: shield {shield0} -> {shield5}, want x{full}`)
		local over, overHeal, overShield = castOnce(hero.id, MAX + 50, false)
		check(
			over == damage5 and overHeal == heal5 and overShield == shield5,
			`{hero.id}: a rank past the cap is capped`
		)
	end
end
check(heroes > 0, "no hero was tested")

-- A boss built from a template carrying a rank gains nothing.
local bossSquad = BattleConfig.buildSquad({ template("boss", MAX) }, 1)
check(bossSquad[1].mastery == MAX, "a hero unit carries its rank")
local source = fs.readFile(`{ROOT}/BattleConfig.luau`)
check(
	has(source, "mastery = if isBoss then 0 else Techniques.sanitizeMastery(template.mastery)"),
	"a boss must be built with no mastery"
)
local _, uses = string.gsub(source, "%* mastery", "")
check(uses == 3, "damage, healing and shield must each be scaled by the mastery")

-- The rank travels: save -> state -> published battle lineup -> every battle that reads the lineup.
local save = fs.readFile("src/ServerScriptService/Lineup/LineupSaveData.luau")
check(has(save, "mastery = Techniques.sanitizeMastery(data.mastery)"), "the save must sanitise the rank")
local squad = fs.readFile("src/ServerScriptService/Lineup/LineupBattleSquad.luau")
check(has(squad, "mastery = Techniques.sanitizeMastery("), "the battle lineup must carry the rank")
for _, path in
	{
		"src/ServerScriptService/AutoBattleService.server.luau",
		"src/ReplicatedStorage/Shared/DuelConfig.luau",
		"src/ServerScriptService/Storyline/StorylineService.server.luau",
	}
do
	check(
		has(fs.readFile(path), "mastery = Techniques.sanitizeMastery(raw.mastery)"),
		`{path} must read the rank from the lineup`
	)
end

local service = fs.readFile("src/ServerScriptService/HeroLineupService.server.luau")
check(has(service, "[Actions.Study] = study"), "the Study action must be handled")
check(has(service, "if hero.level < needLevel then"), "the server must gate the rank on the hero's trained level")
check(has(service, "if not spendGold(player, state, cost) then"), "the server must charge the Coins")
check(has(service, "hero.mastery = rank + 1"), "one rank per study")
check(has(service, 'AnalyticsHook.record(player, "TechniqueStudied", rank + 1)'), "studying must be recorded")
check(
	has(service, "LineupBattleSquad.build(team, result.heroStats, mastery)"),
	"the lineup must be published with ranks"
)
local studyAt = string.find(service, "local function study", 1, true) or 1
local spendAt = string.find(service, "spendGold(player, state, cost)", studyAt, true) or 0
local rankAt = string.find(service, "hero.mastery = rank + 1", studyAt, true) or 0
check(spendAt > 0 and spendAt < rankAt, "the Coins must be taken before the rank is given")

local analytics = fs.readFile(`{ROOT}/Shared/AnalyticsFunnel.luau`)
check(has(analytics, 'TechniqueStudied = "TechniqueStudied"'), "TechniqueStudied must be a known event")
local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
check(has(ui, "send(Actions.Study, hero.id)"), "the Arts tab must send Study")
check(has(ui, "Techniques.masteryCost(rank)"), "the Arts tab must quote the cost from Techniques")
local info = fs.readFile(`{ROOT}/Shared/InfoContent.luau`)
check(has(info, "Techniques.MASTERY_POWER * 100"), "the Heroes help must quote the bonus from Techniques")

local kindList = {}
for kind, n in kinds do
	table.insert(kindList, `{n} {kind}`)
end
table.sort(kindList)
print(
	`mastery: {MAX} ranks, +{Techniques.MASTERY_POWER * 100}% each, {total} Coins a hero, {heroes} heroes ({table.concat(
		kindList,
		", "
	)}), {checks} checks`
)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`mastery: {#failures} problem(s)`)
	process.exit(1)
end
print("mastery: OK")
