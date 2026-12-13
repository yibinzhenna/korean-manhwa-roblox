--!strict

-- Meridians verifier (`lune run tools/verify/meridians.luau`).
--
-- Loads Shared/MeridianConfig and checks the 經脈 track: 72 acupoints on twelve meridians, rising Coin costs,
-- Storyline gates, a bonus that only grows and stays modest, junk counts give nothing, the team result is
-- scaled in whole numbers with CP and totals consistent, SPD is untouched, and only the server opens
-- acupoints and applies the bonus, from its own saved count.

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

local Config = load(`{ROOT}/Shared/MeridianConfig`)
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

local MAX = Config.MAX_POINTS
local PER = Config.BONUS_PER_POINT

-- Rules ------------------------------------------------------------------------------------------------

check(#Config.NAMES == 12, "there are twelve regular meridians")
check(MAX == #Config.NAMES * Config.POINTS_PER_MERIDIAN, "MAX_POINTS must be meridians times acupoints")
check(MAX % #Config.STATS == 0, "every stat must get the same number of acupoints")
check(PER > 0 and MAX / #Config.STATS * PER <= 0.3, "a full track must add at most 30% per stat")
for _, stat in Config.STATS do
	check(table.find(HeroRoster.STAT_ORDER, stat) ~= nil, `STATS names an unknown stat {stat}`)
end
check(table.find(Config.STATS, "SPD") == nil, "SPD decides turn order and must not scale with meridians")
local seen = {}
for _, name in Config.NAMES do
	check(not seen[name], `meridian {name} is listed twice`)
	seen[name] = true
end

-- Costs and gates --------------------------------------------------------------------------------------

local lastCost, lastStage = 0, 0
for point = 1, MAX do
	local cost = Config.cost(point)
	check(type(cost) == "number" and cost % 1 == 0 and cost > lastCost, `cost({point}) must be a rising integer`)
	lastCost = cost or lastCost
	local meridian = Config.meridianOf(point)
	check(meridian == math.ceil(point / Config.POINTS_PER_MERIDIAN), `meridianOf({point}) is {meridian}`)
	local stage = Config.stageNeeded(point)
	check(stage == (meridian - 1) * Config.STAGES_PER_MERIDIAN and stage >= lastStage, `stageNeeded({point})`)
	lastStage = stage
end
check(Config.stageNeeded(1) == 0, "the first meridian must be open from the start")
check(
	lastStage <= load(`{ROOT}/Shared/StorylineConfig`).STAGE_COUNT,
	"the last meridian must open within the Storyline"
)
for _, bad in { 0, -1, MAX + 1, 1.5 } do
	check(Config.cost(bad) == nil, `cost({bad}) must be nil`)
end

-- Bonus ------------------------------------------------------------------------------------------------

for _, junk in { 0, -1, -math.huge, 0 / 0, "5", true, {} } :: { any } do
	check(Config.sanitize(junk) == 0, `sanitize({tostring(junk)}) must be 0`)
	for _, stat in Config.STATS do
		check(Config.bonus(junk)[stat] == 0, `bonus({tostring(junk)}).{stat} must be 0`)
	end
end
check(Config.sanitize(nil) == 0, "sanitize(nil) must be 0")
check(Config.sanitize(math.huge) == MAX and Config.sanitize(MAX + 9) == MAX, "sanitize caps at MAX_POINTS")
check(Config.sanitize(3.9) == 3, "sanitize counts whole acupoints")
for opened = 1, MAX do
	local before, after = Config.bonus(opened - 1), Config.bonus(opened)
	local raised = 0
	local total = 0
	for index, stat in Config.STATS do
		local step = after[stat] - before[stat]
		check(step > -1e-9, `bonus({opened}).{stat} fell`)
		if step > 1e-9 then
			raised += 1
			check((opened - 1) % #Config.STATS + 1 == index, `acupoint {opened} raised {stat} out of turn`)
			check(math.abs(step - PER) < 1e-9, `acupoint {opened} raised {stat} by {step}`)
		end
		total += after[stat]
	end
	check(raised == 1, `acupoint {opened} must raise exactly one stat`)
	check(math.abs(total - opened * PER) < 1e-9, `bonus({opened}) totals {total}`)
end

-- Team results -----------------------------------------------------------------------------------------

local function team(heroIds: { string }, level: number): any
	local entries = {}
	for _, heroId in heroIds do
		table.insert(entries, { heroId = heroId, level = level, stars = 1, gear = {}, ascension = 0 })
	end
	return BondConfig.computeTeam(entries)
end
for squadIndex, squad in { HeroRoster.STARTERS, {} } :: { { string } } do
	for _, level in { 1, 40, 200 } do
		for opened = 0, MAX, 5 do
			local base = team(squad, level)
			local result = team(squad, level)
			Config.applyToTeam(result, opened)
			local bonus = Config.bonus(opened)
			local name = `squad {squadIndex} Lv{level} with {opened} acupoints`
			local sums = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
			local cp = 0
			for heroId, stats in result.heroStats do
				for _, stat in HeroRoster.STAT_ORDER do
					local before = base.heroStats[heroId][stat]
					local want = if bonus[stat] then before + math.floor(before * bonus[stat]) else before
					check(stats[stat] == want, `{name}: {heroId} {stat} is {stats[stat]}, expected {want}`)
					sums[stat] += stats[stat]
				end
				cp += HeroRoster.computeCP(stats)
			end
			for _, stat in HeroRoster.STAT_ORDER do
				check(result.stats[stat] == sums[stat], `{name}: team {stat} does not match its heroes`)
			end
			check(result.cp == cp, `{name}: CP {result.cp} does not match its heroes ({cp})`)
			check(result.cp >= base.cp, `{name}: meridians lowered CP`)
		end
	end
end
for _, junk in { -3, 0 / 0, "9", {} } :: { any } do
	local base = team(HeroRoster.STARTERS, 40)
	local result = team(HeroRoster.STARTERS, 40)
	Config.applyToTeam(result, junk)
	check(result.cp == base.cp, `applyToTeam with {tostring(junk)} must change nothing`)
end

-- Text -------------------------------------------------------------------------------------------------

check(
	Config.describe(0) == `Meridians 0 / {MAX} · +0% ATK, +0% HP, +0% DEF`,
	`describe(0) reads "{Config.describe(0)}"`
)
check(
	Config.describe(4) == `Meridians 4 / {MAX} · +2% ATK, +1% HP, +1% DEF`,
	`describe(4) reads "{Config.describe(4)}"`
)
check(
	Config.describeNext(0) == "Lung Meridian, acupoint 1: +1% ATK",
	`describeNext(0) reads "{Config.describeNext(0)}"`
)
check(
	Config.describeNext(7) == "Large Intestine Meridian, acupoint 2: +1% HP",
	`describeNext(7) reads "{Config.describeNext(7)}"`
)
check(Config.describeNext(MAX) == nil, "describeNext past the last acupoint must be nil")
for opened = 0, MAX do
	local text = Config.describe(opened)
	check(#text <= 60 and string.find(text, "%.%d%d") == nil, `describe({opened}) is untidy: "{text}"`)
end

-- Wiring -----------------------------------------------------------------------------------------------

local function has(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end
local service = fs.readFile("src/ServerScriptService/HeroLineupService.server.luau")
local collectionAt = string.find(service, "CollectionConfig.applyToTeam(result, countOwned(state))", 1, true)
local meridianAt = string.find(service, "MeridianConfig.applyToTeam(result, state.meridians)", 1, true)
local rebirthAt = string.find(service, "RebirthBonus.applyToTeam(player, result)", 1, true)
check(
	collectionAt ~= nil
		and meridianAt ~= nil
		and rebirthAt ~= nil
		and collectionAt < meridianAt
		and meridianAt < rebirthAt,
	"the bonus must sit after the Collection bonus and before Rebirth, whose stat ceiling stays last"
)
local openAt = string.find(service, "local function openMeridian", 1, true)
check(openAt ~= nil, "HeroLineupService must have openMeridian")
if openAt then
	local body = string.sub(service, openAt, (string.find(service, "\nend\n", openAt, true)))
	local gateAt = string.find(body, "MeridianConfig.stageNeeded(point)", 1, true)
	local spendAt = string.find(body, "spendGold(player, state, cost)", 1, true)
	local setAt = string.find(body, "state.meridians = point", 1, true)
	check(
		gateAt ~= nil and spendAt ~= nil and setAt ~= nil and gateAt < spendAt and spendAt < setAt,
		"openMeridian must check the Storyline gate, then spend, then open"
	)
	check(has(body, 'AnalyticsHook.record(player, "MeridianOpened", point)'), "an opened acupoint is not recorded")
	check(
		has(body, "player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)"),
		"the gate must read Storyline progress, not the arena stage"
	)
end
check(has(service, "[Actions.OpenMeridian] = openMeridian"), "the OpenMeridian action is not routed")
check(has(service, "state.meridians = saved.meridians"), "the saved acupoints are not loaded")
local _, saves = string.gsub(service, "meridians = state.meridians,", "")
check(saves == 2, "acupoints must be in both the save and the snapshot")
local saveData = fs.readFile("src/ServerScriptService/Lineup/LineupSaveData.luau")
check(has(saveData, "meridians = MeridianConfig.sanitize(data.meridians)"), "the saved count must be sanitized")
check(
	has(fs.readFile(`{ROOT}/Shared/AnalyticsFunnel.luau`), 'MeridianOpened = "MeridianOpened"'),
	"the event is not declared"
)
local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
check(has(ui, "send(Actions.OpenMeridian)"), "the Hero Archive must have the Open button")
check(has(ui, "MeridianConfig.describe(opened)"), "the Hero Archive must show the bonus")
check(not has(ui, "MeridianConfig.applyToTeam"), "the client must not apply the bonus")
check(has(ui, "player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)"), "the button must read Storyline progress")

print(`meridians: {MAX} acupoints, up to +{MAX / #Config.STATS * PER * 100}% per stat, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`meridians: {#failures} problem(s)`)
	process.exit(1)
end
print("meridians: OK")
