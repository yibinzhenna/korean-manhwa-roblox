--!strict

-- Formations verifier (`lune run tools/verify/formations.luau`).
--
-- Loads Shared/FormationConfig and checks 陣法: the table is well formed, junk indexes mean no formation,
-- Storyline gates, each formation scales only the heroes on its line in whole numbers with CP and totals
-- consistent, SPD is untouched, and only the server sets the formation and applies the bonus.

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

local Config = load(`{ROOT}/Shared/FormationConfig`)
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
local function has(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end

local COUNT = #Config.Formations

-- Table ------------------------------------------------------------------------------------------------

check(COUNT >= 3, "there are at least three formations")
check(Config.FRONT_SLOTS >= 1 and Config.FRONT_SLOTS < HeroRoster.TEAM_SIZE, "both lines hold a hero")
check(table.find(Config.STATS, "SPD") == nil, "SPD decides turn order and must not scale with a formation")
local battle = fs.readFile(`{ROOT}/BattleConfig.luau`)
check(has(battle, "slots 1-2 are the front line, 3-5 the back line"), "BattleConfig's lines have moved")
check(Config.FRONT_SLOTS == 2, "FRONT_SLOTS must match BattleConfig's front line")
local names: { [string]: boolean } = {}
local lastStage = 0
local lines: { [string]: boolean } = {}
for index, formation in Config.Formations do
	local where = `formation {index}`
	check(type(formation.name) == "string" and #formation.name > 0 and #formation.name <= 16, `{where}: name`)
	check(not names[formation.name], `{where}: name is used twice`)
	names[formation.name] = true
	check(type(formation.hanzi) == "string" and string.find(formation.hanzi, "陣", 1, true) ~= nil, `{where}: hanzi`)
	check(formation.stage == math.floor(formation.stage) and formation.stage > lastStage, `{where}: stages must rise`)
	lastStage = formation.stage
	check(formation.line == "all" or formation.line == "front" or formation.line == "back", `{where}: line`)
	lines[formation.line] = true
	local stats = 0
	for stat, share in formation.bonus do
		stats += 1
		check(table.find(Config.STATS, stat) ~= nil, `{where}: {stat} is not a formation stat`)
		check(type(share) == "number" and share > 0 and share <= 0.25, `{where}: {stat} share {share}`)
		check(math.abs(share * 100 - math.floor(share * 100 + 0.5)) < 1e-9, `{where}: {stat} is not a whole percent`)
	end
	check(stats >= 1, `{where}: no bonus`)
	local text = Config.describe(index)
	check(#text <= 44 and string.find(text, "%.%d") == nil, `{where}: describe is untidy: "{text}"`)
end
check(lines.all and lines.front and lines.back, "each line has a formation")
check(lastStage <= 60, "the last formation opens within the first 60 stages")

-- Indexes and gates ------------------------------------------------------------------------------------

for _, junk in { 0, -1, COUNT + 1, 0 / 0, math.huge, "1", {}, true } :: { any } do
	check(Config.sanitize(junk) == 0, `sanitize({tostring(junk)}) must be 0`)
	check(Config.get(junk) == nil, `get({tostring(junk)}) must be nil`)
	check(Config.isUnlocked(junk, 999) == false, `{tostring(junk)} is never unlocked`)
end
check(Config.sanitize(nil) == 0, "sanitize(nil) must be 0")
check(Config.sanitize(1.7) == 1, "a fractional index is floored")
check(Config.describe(0) == "No formation", "describe(0)")
check(Config.describe(2) == "Front line +20% HP, +20% DEF", `describe(2) reads "{Config.describe(2)}"`)
for index, formation in Config.Formations do
	check(Config.sanitize(index) == index, `sanitize({index})`)
	check(Config.isUnlocked(index, formation.stage) == true, `formation {index} opens at its stage`)
	check(Config.isUnlocked(index, formation.stage - 1) == false, `formation {index} is closed before its stage`)
	for _, junk in { nil, "99", {}, 0 / 0 } :: { any } do
		check(Config.isUnlocked(index, junk) == false, `formation {index} with progress {tostring(junk)}`)
	end
	for slot = 1, HeroRoster.TEAM_SIZE do
		local want = formation.line == "all" or (formation.line == "front") == (slot <= Config.FRONT_SLOTS)
		check(Config.covers(formation, slot) == want, `formation {index} slot {slot}`)
	end
end

-- Team results -----------------------------------------------------------------------------------------

local function team(heroIds: { string }, level: number): any
	local entries = {}
	for _, heroId in heroIds do
		if heroId ~= "" then
			table.insert(entries, { heroId = heroId, level = level, stars = 1, gear = {}, ascension = 0 })
		end
	end
	return BondConfig.computeTeam(entries)
end
local full = {}
for slot = 1, HeroRoster.TEAM_SIZE do
	full[slot] = HeroRoster.Heroes[slot].id
end
local gapped = table.clone(full)
gapped[1] = ""
gapped[4] = ""
local squads = { full, gapped, { "", "", "", "", "" }, { full[1] } }
for squadIndex, squad in squads do
	for _, level in { 1, 40, 200 } do
		for index = 0, COUNT do
			local formation = Config.get(index)
			local base = team(squad, level)
			local result = team(squad, level)
			Config.applyToTeam(result, index, squad)
			local name = `squad {squadIndex} Lv{level} formation {index}`
			local sums = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
			local cp = 0
			local raised = 0
			-- Empty slots close up in battle: a hero's line is its place among the deployed heroes.
			local place = 0
			for _, heroId in squad do
				local stats = result.heroStats[heroId]
				if stats then
					place += 1
					local covered = formation ~= nil and Config.covers(formation, place)
					for _, stat in HeroRoster.STAT_ORDER do
						local before = base.heroStats[heroId][stat]
						local share = if covered then formation.bonus[stat] else nil
						local want = if share then before + math.floor(before * share) else before
						check(stats[stat] == want, `{name}: {heroId} {stat} is {stats[stat]}, expected {want}`)
						check(stats[stat] == math.floor(stats[stat]), `{name}: {heroId} {stat} is not whole`)
						sums[stat] += stats[stat]
						if stats[stat] > before then
							raised += 1
						end
					end
					cp += HeroRoster.computeCP(stats)
				end
			end
			for _, stat in HeroRoster.STAT_ORDER do
				check(result.stats[stat] == sums[stat], `{name}: team {stat} does not match its heroes`)
			end
			check(result.stats.SPD == base.stats.SPD, `{name}: SPD changed`)
			check(result.cp == cp, `{name}: CP {result.cp} does not match its heroes ({cp})`)
			check(result.cp >= base.cp, `{name}: a formation lowered CP`)
			if index == 0 then
				check(raised == 0 and result.cp == base.cp, `{name}: no formation must change nothing`)
			end
		end
	end
end
-- With slot 1 empty the hero in slot 3 fights second, on the front line.
do
	local squad = table.clone(full)
	squad[1] = ""
	local base = team(squad, 40)
	local tortoise = team(squad, 40)
	Config.applyToTeam(tortoise, 2, squad)
	check(tortoise.heroStats[squad[3]].HP > base.heroStats[squad[3]].HP, "slot 3 behind a gap is front line")
	check(tortoise.heroStats[squad[4]].HP == base.heroStats[squad[4]].HP, "slot 4 behind a gap is back line")
	local crane = team(squad, 40)
	Config.applyToTeam(crane, 3, squad)
	check(crane.heroStats[squad[3]].ATK == base.heroStats[squad[3]].ATK, "Crane Wing must skip the closed-up front")
	check(crane.heroStats[squad[4]].ATK > base.heroStats[squad[4]].ATK, "Crane Wing covers the closed-up back")
end
check(
	has(fs.readFile("src/ServerScriptService/Lineup/LineupBattleSquad.luau"), "for _, heroId in heroIds do"),
	"LineupBattleSquad no longer closes up empty slots; FormationConfig.applyToTeam counts places the same way"
)

-- Each formation strengthens a full team at a level where every share is at least 1 point.
for index = 1, COUNT do
	local base = team(full, 40)
	local result = team(full, 40)
	Config.applyToTeam(result, index, full)
	check(result.cp > base.cp, `formation {index} adds no power to a full Lv40 team`)
end
for _, junk in { -3, 0 / 0, "2", {}, COUNT + 1 } :: { any } do
	local base = team(full, 40)
	local result = team(full, 40)
	Config.applyToTeam(result, junk, full)
	check(result.cp == base.cp, `applyToTeam with {tostring(junk)} must change nothing`)
end

-- Wiring -----------------------------------------------------------------------------------------------

local service = fs.readFile("src/ServerScriptService/HeroLineupService.server.luau")
local meridianAt = string.find(service, "MeridianConfig.applyToTeam(result, state.meridians)", 1, true)
local formationAt = string.find(service, "FormationConfig.applyToTeam(result, state.formation, team)", 1, true)
local rebirthAt = string.find(service, "RebirthBonus.applyToTeam(player, result)", 1, true)
check(
	meridianAt ~= nil
		and formationAt ~= nil
		and rebirthAt ~= nil
		and meridianAt < formationAt
		and formationAt < rebirthAt,
	"the bonus must sit after the Meridians and before Rebirth, whose stat ceiling stays last"
)
local setAt = string.find(service, "local function setFormation", 1, true)
check(setAt ~= nil, "HeroLineupService must have setFormation")
if setAt then
	local body = string.sub(service, setAt, (string.find(service, "\nend\n", setAt, true)))
	local gateAt = string.find(
		body,
		"FormationConfig.isUnlocked(index, player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE))",
		1,
		true
	)
	local storeAt = string.find(body, "state.formation = index", 1, true)
	check(gateAt ~= nil and storeAt ~= nil and gateAt < storeAt, "setFormation must check the Storyline gate first")
	check(has(body, "index ~= rawIndex"), "setFormation must refuse an index that is not exact")
	check(has(body, 'AnalyticsHook.record(player, "FormationSet", index)'), "a formation change is not recorded")
end
check(has(service, "[Actions.SetFormation] = setFormation"), "the SetFormation action is not routed")
check(has(service, "state.formation = saved.formation"), "the saved formation is not loaded")
local _, saves = string.gsub(service, "formation = state.formation,", "")
check(saves == 2, "the formation must be in both the save and the snapshot")
local saveData = fs.readFile("src/ServerScriptService/Lineup/LineupSaveData.luau")
check(has(saveData, "formation = FormationConfig.sanitize(data.formation)"), "the saved formation must be sanitized")
check(
	has(fs.readFile(`{ROOT}/Shared/AnalyticsFunnel.luau`), 'FormationSet = "FormationSet"'),
	"the event is not declared"
)
local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
check(has(ui, "send(Actions.SetFormation, index)"), "the Bonds list must have the Use button")
check(has(ui, "FormationConfig.describe(index)"), "the Bonds list must show each formation's bonus")
check(not has(ui, "FormationConfig.applyToTeam"), "the client must not apply the bonus")
check(has(ui, "FormationConfig.isUnlocked(index, cleared)"), "the button must read Storyline progress")

print(`formations: {COUNT} formations, last opens at stage {lastStage}, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`formations: {#failures} problem(s)`)
	process.exit(1)
end
print("formations: OK")
