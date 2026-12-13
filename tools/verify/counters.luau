--!strict

-- Sect counter verifier (`lune run tools/verify/counters.luau`).
--
-- Checks 相剋: the four hero sects form one ring in which each counters exactly one other, the bonus is
-- modest, other factions are neutral, both basic strikes and techniques apply it, and the help text names
-- the ring as BattleConfig has it.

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

local BONUS = BattleConfig.COUNTER_BONUS
check(BONUS > 0 and BONUS <= 0.25, "COUNTER_BONUS must be a modest edge (0..25%)")

-- The hero sects' battle factions, read from LineupBattleSquad's palette.
local squadSource = fs.readFile("src/ServerScriptService/Lineup/LineupBattleSquad.luau")
local palette: { [string]: string } = {}
for _, sect in HeroRoster.FactionOrder do
	local faction = string.match(squadSource, `\n\t{sect} = "(%a+)",`)
	check(faction ~= nil, `LineupBattleSquad has no battle faction for {sect}`)
	palette[sect] = faction or sect
	check(BattleConfig.COUNTERS[palette[sect]] ~= nil, `{sect} counters nothing`)
end

-- One ring through every sect: following the counters from any sect visits all of them and returns.
local count = 0
for _ in BattleConfig.COUNTERS do
	count += 1
end
check(count == #HeroRoster.FactionOrder, "COUNTERS must have one entry per hero sect")
local at = palette[HeroRoster.FactionOrder[1]]
local visited: { [string]: boolean } = {}
for _ = 1, count do
	check(not visited[at], `the ring revisits {at} early`)
	visited[at] = true
	at = BattleConfig.COUNTERS[at] or at
end
check(at == palette[HeroRoster.FactionOrder[1]], "the counters must close into one ring")

local factions = { "jade", "azure", "crimson", "blood", "ink", "bandit", "violet", "gold", "" }
for _, attacker in factions do
	for _, target in factions do
		local want = if BattleConfig.COUNTERS[attacker] == target then 1 + BONUS else 1
		check(
			BattleConfig.counterMultiplier(attacker, target) == want,
			`counterMultiplier({attacker}, {target}) must be {want}`
		)
	end
	check(BattleConfig.counterMultiplier(attacker, attacker) == 1, `{attacker} must not counter itself`)
end

-- Battle: the same strike lands harder on the countered sect.
local function unit(id: string, faction: string): any
	return {
		id = id,
		name = id,
		faction = faction,
		weapon = "sword",
		role = "striker",
		hp = 100000,
		atk = 500,
		def = 100,
		spd = 100,
	}
end
local function firstHit(attacker: string, target: string): number
	local allies = BattleConfig.buildSquad({ unit("a", attacker) }, 1)
	local enemies = BattleConfig.buildSquad({ unit("e", target) }, 1)
	for _, enemy in enemies do
		enemy.side = "enemy"
		enemy.uid = "enemy" .. enemy.uid
	end
	local battle = BattleConfig.newBattle(allies, enemies)
	-- 0.99 everywhere: no crit, top variance.
	local action = BattleConfig.act(battle, allies[1], function()
		return 0.99
	end)
	return if action and action.hits[1] then action.hits[1].amount else 0
end
local neutral = firstHit("jade", "ink")
local countered = firstHit("jade", "blood")
local reversed = firstHit("blood", "jade")
check(neutral > 0, "the test strike must land")
check(math.abs(countered - neutral * (1 + BONUS)) <= 1, `a countered strike dealt {countered}, neutral {neutral}`)
check(reversed == neutral, "the countered sect must not gain the edge in return")

local source = fs.readFile(`{ROOT}/BattleConfig.luau`)
local _, uses = string.gsub(source, "%* BattleConfig%.counterMultiplier%(actor%.faction, target%.faction%)", "")
check(uses == 2, "both basic strikes and technique damage must apply the counter")

local passives = fs.readFile(`{ROOT}/Shared/HeroPassives.luau`)
check(
	has(passives, "BattleConfig.counterMultiplier(actor.faction, foe.faction)")
		and has(passives, "BattleConfig.counterMultiplier(actor.faction, t.faction)"),
	"passive splash and poison, computed from fresh damage, must apply the counter too"
)

local info = fs.readFile(`{ROOT}/Shared/InfoContent.luau`)
check(has(info, "BattleConfig.COUNTER_BONUS * 100"), "the Heroes help must quote the bonus from BattleConfig")
local short = {}
for _, sect in HeroRoster.FactionOrder do
	short[palette[sect]] = HeroRoster.Factions[sect].short
end
for attacker, target in BattleConfig.COUNTERS do
	check(
		has(info, `{short[attacker]} beats {short[target]}`),
		`the help must say {short[attacker]} beats {short[target]}`
	)
end

-- The Storyline names the sect a boss is weak to, before the fight.
for battle, name in BattleConfig.SECT_NAMES do
	check(short[battle] == name, `SECT_NAMES.{battle} must be the sect's short name ({tostring(short[battle])})`)
end
for attacker, target in BattleConfig.COUNTERS do
	check(BattleConfig.counteredBy(target) == attacker, `counteredBy({target}) must be {attacker}`)
	check(
		BattleConfig.counterHint(target) == `Weak: {short[attacker]}`,
		`counterHint({target}) must name {short[attacker]}`
	)
end
for _, junk in { "ink", "bandit", "", 5, false } :: { any } do
	check(BattleConfig.counteredBy(junk) == nil, `nothing counters {tostring(junk)}`)
	check(BattleConfig.counterHint(junk) == nil, `no hint for {tostring(junk)}`)
end
check(BattleConfig.counterHint(nil) == nil, "no hint for nil")
local storyUI = fs.readFile("src/StarterPlayer/StarterPlayerScripts/StorylineUI.client.luau")
check(
	has(storyUI, "BattleConfig.counterHint(stage.boss.faction)"),
	"the Story Stages rows must name the sect each boss is weak to"
)
check(has(storyUI, "Hard power {formatNumber(needed)}{row.weakness}"), "Hard rows must keep the weakness")

-- Boss Rush, the Secret Realm and the Demon Raid fight story bosses and name the same weakness.
for _, mode in { "BossRush", "Realm", "Raid" } do
	local config = fs.readFile(`{ROOT}/Shared/{mode}Config.luau`)
	check(
		has(config, "weakness = if story then BattleConfig.counterHint(story.boss.faction) else nil"),
		`{mode}Config must carry the boss's weakness`
	)
	local ui = fs.readFile(`src/StarterPlayer/StarterPlayerScripts/{mode}UI.client.luau`)
	check(has(ui, ".weakness"), `{mode}UI must show the boss's weakness`)
end

print(`counters: {count} sects in one ring, +{BONUS * 100}% damage, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`counters: {#failures} problem(s)`)
	process.exit(1)
end
print("counters: OK")
