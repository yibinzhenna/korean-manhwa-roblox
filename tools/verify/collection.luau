--!strict

-- Collection bonus verifier (`lune run tools/verify/collection.luau`).
--
-- Loads Shared/CollectionConfig and checks the 英雄譜 Collection bonus: a small share per owned hero capped by
-- the roster, junk counts give nothing, the team result is scaled in whole numbers with CP and totals kept
-- consistent, SPD is untouched, and only the server applies it, from its own count of owned heroes.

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

local Config = load(`{ROOT}/Shared/CollectionConfig`)
local HeroRoster = load(`{ROOT}/HeroRoster`)
local BondConfig = load(`{ROOT}/BondConfig`)

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end

local TOTAL = Config.MAX_HEROES
local PER = Config.BONUS_PER_HERO

-- Rules ------------------------------------------------------------------------------------------------

check(PER > 0, "BONUS_PER_HERO must be positive")
check(TOTAL * PER <= 0.15, "a full collection adds over 15%: it must stay a small edge")
check(#Config.STATS > 0, "STATS is empty")
for _, stat in Config.STATS do
	check(table.find(HeroRoster.STAT_ORDER, stat) ~= nil, `STATS names an unknown stat {stat}`)
end
check(table.find(Config.STATS, "SPD") == nil, "SPD decides turn order and must not scale with the collection")

for _, junk in { 0, -1, -math.huge, 0 / 0, "5", true, {} } :: { any } do
	check(Config.bonus(junk) == 0, `bonus({tostring(junk)}) must be 0`)
end
check(Config.bonus(nil) == 0, "bonus(nil) must be 0")
local last = 0
for owned = 1, TOTAL + 5 do
	local bonus = Config.bonus(owned)
	local want = math.min(owned, TOTAL) * PER
	check(math.abs(bonus - want) < 1e-9, `bonus({owned}) is {bonus}, expected {want}`)
	check(bonus >= last, `bonus({owned}) fell`)
	check(Config.bonus(owned + 0.9) == bonus, `bonus({owned}.9) must count whole heroes`)
	last = bonus
end
check(Config.bonus(math.huge) == TOTAL * PER, "bonus(inf) is the roster cap")

-- Team results -----------------------------------------------------------------------------------------

local function team(heroIds: { string }, level: number): any
	local entries = {}
	for _, heroId in heroIds do
		table.insert(entries, { heroId = heroId, level = level, stars = 1, gear = {}, ascension = 0 })
	end
	return BondConfig.computeTeam(entries)
end
local squads: { { string } } = { HeroRoster.STARTERS, {} }
do
	local five = {}
	for index = 1, math.min(HeroRoster.TEAM_SIZE, #HeroRoster.LaunchHeroes) do
		table.insert(five, HeroRoster.LaunchHeroes[#HeroRoster.LaunchHeroes + 1 - index].id)
	end
	table.insert(squads, five)
end
for squadIndex, squad in squads do
	for _, level in { 1, 40, 200 } do
		for owned = 0, TOTAL do
			local base = team(squad, level)
			local result = team(squad, level)
			Config.applyToTeam(result, owned)
			local bonus = Config.bonus(owned)
			local name = `squad {squadIndex} Lv{level} owning {owned}`
			local sums = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
			local cp = 0
			for heroId, stats in result.heroStats do
				for _, stat in HeroRoster.STAT_ORDER do
					local before = base.heroStats[heroId][stat]
					local want = if table.find(Config.STATS, stat) then before + math.floor(before * bonus) else before
					check(stats[stat] == want, `{name}: {heroId} {stat} is {stats[stat]}, expected {want}`)
					sums[stat] += stats[stat]
				end
				cp += HeroRoster.computeCP(stats)
			end
			for _, stat in HeroRoster.STAT_ORDER do
				check(result.stats[stat] == sums[stat], `{name}: team {stat} does not match its heroes`)
			end
			check(result.cp == cp, `{name}: CP {result.cp} does not match its heroes ({cp})`)
			check(result.cp >= base.cp, `{name}: the collection lowered CP`)
		end
	end
end
-- Junk counts leave a result untouched.
for _, junk in { -3, 0 / 0, "9", {} } :: { any } do
	local base = team(HeroRoster.STARTERS, 40)
	local result = team(HeroRoster.STARTERS, 40)
	Config.applyToTeam(result, junk)
	check(result.cp == base.cp, `applyToTeam with {tostring(junk)} must change nothing`)
end

check(Config.describe(1) == `+{PER * 100}% ATK/HP/DEF from 1 hero.`, `describe(1) reads "{Config.describe(1)}"`)
for owned = 0, TOTAL do
	local text = Config.describe(owned)
	check(#text <= 40 and string.find(text, "%.%d%d") == nil, `describe({owned}) is untidy: "{text}"`)
end

-- Wiring -----------------------------------------------------------------------------------------------

local service = fs.readFile("src/ServerScriptService/HeroLineupService.server.luau")
local teamAt = string.find(service, "local result = BondConfig.computeTeam(entries)", 1, true)
local collectionAt = string.find(service, "CollectionConfig.applyToTeam(result, countOwned(state))", 1, true)
local rebirthAt = string.find(service, "RebirthBonus.applyToTeam(player, result)", 1, true)
check(collectionAt ~= nil, "HeroLineupService must apply the bonus from its own count of owned heroes")
check(
	teamAt ~= nil and collectionAt ~= nil and rebirthAt ~= nil and teamAt < collectionAt and collectionAt < rebirthAt,
	"the bonus must sit after base team power and before Rebirth, whose stat ceiling stays last"
)
local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
check(string.find(ui, "CollectionConfig.describe(owned)", 1, true) ~= nil, "the Hero Archive must show the bonus")
check(string.find(ui, "CollectionConfig.applyToTeam", 1, true) == nil, "the client must not apply the bonus")

print(`collection: +{PER * 100}% ATK/HP/DEF per hero, up to +{TOTAL * PER * 100}% at {TOTAL} heroes, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`collection: {#failures} problem(s)`)
	process.exit(1)
end
print("collection: OK")
