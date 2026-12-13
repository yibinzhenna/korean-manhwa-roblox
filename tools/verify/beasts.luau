--!strict

-- Spirit beast verifier (`lune run tools/verify/beasts.luau`).
--
-- Loads Shared/BeastConfig and checks 靈獸: four beasts opened by the Storyline, one bond level with rising
-- Coin costs and Storyline gates, a modest bonus that junk never earns, the team result scaled in whole
-- numbers with CP and totals consistent, SPD untouched, and only the server changes beast, raises the bond
-- and applies the bonus, from its own saved values.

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

local Config = load(`{ROOT}/Shared/BeastConfig`)
local HeroRoster = load(`{ROOT}/HeroRoster`)
local BondConfig = load(`{ROOT}/BondConfig`)
local STAGE_COUNT = load(`{ROOT}/Shared/StorylineConfig`).STAGE_COUNT

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end

local MAX = Config.MAX_LEVEL
local COUNT = #Config.Beasts

-- Rules ------------------------------------------------------------------------------------------------

check(COUNT == 4, "the Four Symbols are four beasts")
check(table.find(Config.STATS, "SPD") == nil, "SPD decides turn order and must not scale with a beast")
local seen: { [string]: boolean } = {}
local lastStage = 0
local best = 0
for index, beast in Config.Beasts do
	check(not seen[beast.name] and not seen[beast.hanzi], `beast {index} repeats a name`)
	seen[beast.name] = true
	seen[beast.hanzi] = true
	check(beast.stage > lastStage and beast.stage <= STAGE_COUNT, `{beast.name} must open later, within the Storyline`)
	lastStage = beast.stage
	local stats = 0
	for stat, share in beast.bonus do
		stats += 1
		check(table.find(Config.STATS, stat) ~= nil, `{beast.name} names an unknown stat {stat}`)
		check(share > 0 and share * MAX <= 0.3 + 1e-9, `{beast.name} {stat} must stay within +30% at full bond`)
		best = math.max(best, share * MAX)
	end
	check(stats >= 1, `{beast.name} gives nothing`)
	check(Config.sanitize(index) == index and Config.get(index) == beast, `beast {index} must be found`)
	check(not Config.isUnlocked(index, beast.stage - 1), `{beast.name} must be shut before stage {beast.stage}`)
	check(Config.isUnlocked(index, beast.stage), `{beast.name} must open at stage {beast.stage}`)
	check(not Config.isUnlocked(index, nil) and not Config.isUnlocked(index, "99"), `{beast.name} needs a number`)
end
for _, junk in { 0, -1, COUNT + 1, 1.5, 0 / 0, math.huge, "2", true, {} } :: { any } do
	check(Config.sanitize(junk) == 0, `sanitize({tostring(junk)}) must be 0`)
	check(Config.get(junk) == nil, `get({tostring(junk)}) must be nil`)
	check(Config.describeBonus(junk, MAX) == "", `describeBonus({tostring(junk)}) must be empty`)
end
check(Config.sanitize(nil) == 0, "sanitize(nil) must be 0")
for _, junk in { 0, -1, 0.9, 0 / 0, -math.huge, "5", true, {} } :: { any } do
	check(Config.sanitizeLevel(junk) == 0, `sanitizeLevel({tostring(junk)}) must be 0`)
end
check(Config.sanitizeLevel(nil) == 0, "sanitizeLevel(nil) must be 0")
check(Config.sanitizeLevel(3.9) == 3, "sanitizeLevel counts whole levels")
check(Config.sanitizeLevel(MAX + 9) == MAX and Config.sanitizeLevel(math.huge) == MAX, "sanitizeLevel caps")

-- Costs and gates --------------------------------------------------------------------------------------

local lastCost, total = 0, 0
local gate = -1
for level = 1, MAX do
	local cost = Config.cost(level)
	check(type(cost) == "number" and cost % 1 == 0 and cost > lastCost, `cost({level}) must be a rising integer`)
	lastCost = cost or lastCost
	total += cost or 0
	local stage = Config.stageNeeded(level)
	check(stage == (level - 1) * Config.STAGES_PER_LEVEL and stage > gate, `stageNeeded({level})`)
	gate = stage
end
check(Config.stageNeeded(1) == 0, "the first bond level needs only a beast")
check(gate <= STAGE_COUNT, "the last bond level must open within the Storyline")
for _, bad in { 0, -1, MAX + 1, 1.5 } do
	check(Config.cost(bad) == nil, `cost({bad}) must be nil`)
end

-- Changing beast ---------------------------------------------------------------------------------------

check(Config.nextUnlocked(0, 0) == 0, "no beast is open at the start")
check(Config.nextUnlocked(0, nil) == 0, "no beast without Storyline progress")
check(Config.nextUnlocked(0, Config.Beasts[1].stage) == 1, "the first beast comes out first")
check(Config.nextUnlocked(1, Config.Beasts[1].stage) == 1, "with one beast open, the next is itself")
for cleared = 0, STAGE_COUNT do
	local open = 0
	for index in Config.Beasts do
		if Config.isUnlocked(index, cleared) then
			open += 1
		end
	end
	local at = 0
	local visited: { [number]: boolean } = {}
	for _ = 1, open do
		at = Config.nextUnlocked(at, cleared)
		check(at ~= 0 and Config.isUnlocked(at, cleared) and not visited[at], `stage {cleared}: Change lands on {at}`)
		visited[at] = true
	end
	check(open == 0 or Config.nextUnlocked(at, cleared) == Config.nextUnlocked(0, cleared), `stage {cleared}: wraps`)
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
		for index, beast in Config.Beasts do
			for bond = 0, MAX do
				local base = team(squad, level)
				local result = team(squad, level)
				Config.applyToTeam(result, index, bond)
				local name = `squad {squadIndex} Lv{level} with {beast.name} at bond {bond}`
				local sums = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
				local cp = 0
				for heroId, stats in result.heroStats do
					for _, stat in HeroRoster.STAT_ORDER do
						local before = base.heroStats[heroId][stat]
						local share = beast.bonus[stat]
						local want = if share then before + before * Config.thousandths(share, bond) // 1000 else before
						check(stats[stat] == want, `{name}: {heroId} {stat} is {stats[stat]}, expected {want}`)
						sums[stat] += stats[stat]
					end
					cp += HeroRoster.computeCP(stats)
				end
				for _, stat in HeroRoster.STAT_ORDER do
					check(result.stats[stat] == sums[stat], `{name}: team {stat} does not match its heroes`)
				end
				check(result.cp == cp, `{name}: CP {result.cp} does not match its heroes ({cp})`)
				check(result.cp >= base.cp, `{name}: the beast lowered CP`)
			end
		end
	end
end
for _, junk in { { 0, MAX }, { 9, MAX }, { 1, 0 }, { 1, "7" }, { "1", 7 }, { 1.5, 7 }, { 1, 0 / 0 } } :: { { any } } do
	local base = team(HeroRoster.STARTERS, 40)
	local result = team(HeroRoster.STARTERS, 40)
	Config.applyToTeam(result, junk[1], junk[2])
	check(result.cp == base.cp, `applyToTeam({tostring(junk[1])}, {tostring(junk[2])}) must change nothing`)
end
do
	-- A bond past the cap fights as the cap.
	local capped = team(HeroRoster.STARTERS, 40)
	local over = team(HeroRoster.STARTERS, 40)
	Config.applyToTeam(capped, 1, MAX)
	Config.applyToTeam(over, 1, MAX + 50)
	check(capped.cp == over.cp, "a bond past the cap must fight as the cap")
end

do
	-- A bonus that is a whole number must not lose a point to decimal rounding.
	local result: any = { stats = { ATK = 0, HP = 2040, DEF = 0, SPD = 0 }, heroStats = {}, cp = 0 }
	result.heroStats.hero = { ATK = 100, HP = 2040, DEF = 100, SPD = 100 }
	Config.applyToTeam(result, 2, 15)
	check(result.heroStats.hero.HP == 2040 + 459, `2,040 HP at +22.5% is {result.heroStats.hero.HP}`)
	for _, beast in Config.Beasts do
		for _, share in beast.bonus do
			check(
				math.abs(share * 1000 - math.floor(share * 1000 + 0.5)) < 1e-9,
				`{beast.name}: shares are thousandths`
			)
			check(Config.thousandths(share, 7) == math.floor(share * 1000 + 0.5) * 7, "thousandths scale with the bond")
		end
	end
end

-- Text -------------------------------------------------------------------------------------------------

check(Config.describe(0, 5) == "No spirit beast", `describe(0) reads "{Config.describe(0, 5)}"`)
check(
	Config.describe(1, 3) == `Azure Dragon, bond 3 / {MAX} · +3% ATK`,
	`describe(1, 3) reads "{Config.describe(1, 3)}"`
)
check(
	Config.describe(4, 5) == `White Tiger, bond 5 / {MAX} · +3% ATK, +3% HP, +3% DEF`,
	`describe(4, 5) reads "{Config.describe(4, 5)}"`
)
for index in Config.Beasts do
	for bond = 0, MAX do
		local text = Config.describe(index, bond)
		check(#text <= 70 and string.find(text, "%.%d%d") == nil, `describe({index}, {bond}) is untidy: "{text}"`)
	end
end

-- Wiring -----------------------------------------------------------------------------------------------

local function has(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end
local service = fs.readFile("src/ServerScriptService/HeroLineupService.server.luau")
local formationAt = string.find(service, "FormationConfig.applyToTeam(result, state.formation, team)", 1, true)
local beastAt = string.find(service, "BeastConfig.applyToTeam(result, state.beast, state.beastLevel)", 1, true)
local rebirthAt = string.find(service, "RebirthBonus.applyToTeam(player, result)", 1, true)
check(
	formationAt ~= nil and beastAt ~= nil and rebirthAt ~= nil and formationAt < beastAt and beastAt < rebirthAt,
	"the bonus must sit after the formation and before Rebirth, whose stat ceiling stays last"
)
local function bodyOf(name: string): string?
	local at = string.find(service, `local function {name}`, 1, true)
	check(at ~= nil, `HeroLineupService must have {name}`)
	return if at then string.sub(service, at, (string.find(service, "\nend\n", at, true))) else nil
end
local feed = bodyOf("feedBeast")
if feed then
	local beastCheck = string.find(feed, "BeastConfig.get(state.beast)", 1, true)
	local gateAt = string.find(feed, "BeastConfig.stageNeeded(level)", 1, true)
	local spendAt = string.find(feed, "spendGold(player, state, cost)", 1, true)
	local setAt = string.find(feed, "state.beastLevel = level", 1, true)
	check(
		beastCheck ~= nil
			and gateAt ~= nil
			and spendAt ~= nil
			and setAt ~= nil
			and beastCheck < gateAt
			and gateAt < spendAt
			and spendAt < setAt,
		"feedBeast must need a beast, check the Storyline gate, then spend, then raise the bond"
	)
	check(has(feed, 'AnalyticsHook.record(player, "BeastFed", level)'), "a raised bond is not recorded")
	check(has(feed, "player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)"), "the gate must read Storyline progress")
end
local set = bodyOf("setBeast")
if set then
	check(
		has(set, "BeastConfig.isUnlocked(index, player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE))"),
		"setBeast must check that the Storyline has opened the beast"
	)
	check(not has(set, "spendGold"), "changing beast is free")
	check(has(set, 'AnalyticsHook.record(player, "BeastSet", index)'), "a changed beast is not recorded")
end
check(has(service, "[Actions.SetBeast] = setBeast"), "the SetBeast action is not routed")
check(has(service, "[Actions.FeedBeast] = feedBeast"), "the FeedBeast action is not routed")
check(has(service, "state.beast = saved.beast"), "the saved beast is not loaded")
check(has(service, "state.beastLevel = saved.beastLevel"), "the saved bond is not loaded")
local _, saves = string.gsub(service, "beastLevel = state.beastLevel,", "")
check(saves == 2, "the bond must be in both the save and the snapshot")
local saveData = fs.readFile("src/ServerScriptService/Lineup/LineupSaveData.luau")
check(has(saveData, "beast = BeastConfig.sanitize(data.beast)"), "the saved beast must be sanitized")
check(has(saveData, "beastLevel = BeastConfig.sanitizeLevel(data.beastLevel)"), "the saved bond must be sanitized")
local funnel = fs.readFile(`{ROOT}/Shared/AnalyticsFunnel.luau`)
check(has(funnel, 'BeastSet = "BeastSet"') and has(funnel, 'BeastFed = "BeastFed"'), "the events are not declared")
local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
check(has(ui, "send(Actions.FeedBeast)"), "the Hero Archive must have the Feed button")
check(has(ui, "send(Actions.SetBeast, nextBeast)"), "the Hero Archive must have the Change button")
check(has(ui, "BeastConfig.describe(index, level)"), "the Hero Archive must show the bonus")
check(not has(ui, "BeastConfig.applyToTeam"), "the client must not apply the bonus")
check(
	has(ui, "player:GetAttributeChangedSignal(StorylineConfig.STAGE_ATTRIBUTE):Connect(function()")
		and has(ui, "\t\trenderMeridians()\n\t\trenderBeast()\n"),
	"the Feed and Open buttons must be redrawn when Storyline progress changes"
)

print(`beasts: {COUNT} beasts, {MAX} bond levels for {total} Coins, up to +{best * 100}% a stat, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`beasts: {#failures} problem(s)`)
	process.exit(1)
end
print("beasts: OK")
