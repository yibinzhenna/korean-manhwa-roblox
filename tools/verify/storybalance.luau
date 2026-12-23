--!strict

--[[
	Storyline balance report for the Rift starter lineup at uniform individual hero levels.

	  lune run tools/verify/storybalance.luau [firstStage] [lastStage]
	  lune run tools/verify/storybalance.luau --rebirth [maxHours] [heroLevel]
	  lune run tools/verify/storybalance.luau --modes [step]

	Normal, Hard, Boss Rush and Raid samples use five-star fighters with bonds.
	The Prestige report holds hero training fixed and compares the seal curves and Head Start.
	The report omits passive effects and the training economy.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local ROOT = "src/ReplicatedStorage/"
local roblox = require("@lune/roblox")
local SEEDS = 200

-- Loads the pure-data modules straight from src, resolving `script.Parent.X` requires by file.
local loaded: { [string]: any } = {}
local function node(path: string, parent: any): any
	return { path = path, Parent = parent }
end
local replicated: any = {}
local shared: any = { Parent = replicated }
replicated.Shared = shared
for _, name in fs.readDir(ROOT) do
	local stem = string.match(name, "^(.+)%.luau$")
	if stem then
		replicated[stem] = node(ROOT .. name, replicated)
	end
end
for _, name in fs.readDir(ROOT .. "Shared") do
	local stem = string.match(name, "^(.+)%.luau$")
	if stem then
		shared[stem] = node(ROOT .. "Shared/" .. name, shared)
	end
end
local function load(target: any): any
	if loaded[target.path] == nil then
		loaded[target.path] = luau.load(fs.readFile(target.path), {
			debugName = target.path,
			environment = {
				script = { Parent = target.Parent },
				require = load,
				game = {
					GetService = function(_self: any, name: string): any
						return if name == "ReplicatedStorage" then replicated else {}
					end,
				},
				Color3 = roblox.Color3,
			},
		})()
	end
	return loaded[target.path]
end

local BattleConfig = load(replicated.BattleConfig)
local StorylineConfig = load(shared.StorylineConfig)
local HeroRoster = load(replicated.HeroRoster)
local BondConfig = load(replicated.BondConfig)
local LineupBattleSquad = load(node("src/ServerScriptService/Lineup/LineupBattleSquad.luau", nil))
local MAX_LEVEL = HeroRoster.getLevelCap(HeroRoster.MAX_STARS)
local lineups: { [number]: { any } } = {}

local function buildAllies(level: number, multiplier: number?): { any }
	local lineup = lineups[level]
	if not lineup then
		local entries = {}
		for _, id in HeroRoster.RIFT_STARTERS do
			table.insert(entries, { heroId = id, level = level, stars = HeroRoster.MAX_STARS })
		end
		lineup = LineupBattleSquad.build(HeroRoster.RIFT_STARTERS, BondConfig.computeTeam(entries).heroStats)
		lineups[level] = lineup
	end
	local allies = BattleConfig.buildSquad(lineup, 1)
	if multiplier then
		BattleConfig.boostSquad(allies, { hp = multiplier, atk = multiplier, def = multiplier })
	end
	return allies
end

local function seeded(seed: number): () -> number
	local state = seed
	return function(): number
		state = (state * 1103515245 + 12345) % 2147483648
		return state / 2147483648
	end
end

-- Same as StorylineService.buildEnemies.
local function buildEnemies(stage: number): { any }
	local enemies = BattleConfig.buildSquad(StorylineConfig.buildEnemyTemplates(stage), 1)
	for slot, unit in enemies do
		unit.side = "enemy"
		unit.uid = `e{slot}`
		unit.isBoss = slot == 1
	end
	return enemies
end

-- The same, for any squad of story templates (Hard, Boss Rush, Demon Raid).
local function buildFrom(templates: { any }): { any }
	local enemies = BattleConfig.buildSquad(templates, 1)
	for slot, unit in enemies do
		unit.side = "enemy"
		unit.uid = `e{slot}`
		unit.isBoss = slot == 1
	end
	return enemies
end

local function wins(stage: number, level: number, templates: (() -> { any })?): number
	local won = 0
	for seed = 1, SEEDS do
		local random = seeded(seed)
		local battle = BattleConfig.newBattle(
			buildAllies(level),
			if templates then buildFrom(templates()) else buildEnemies(stage)
		)
		local outcome: string? = nil
		for _ = 1, BattleConfig.STORY_ROUND_CAP do
			for _, actor in BattleConfig.turnOrder(battle) do
				BattleConfig.act(battle, actor, random)
			end
			outcome = BattleConfig.outcome(battle)
			if outcome then
				break
			end
		end
		if outcome == "victory" then
			won += 1
		end
	end
	return won / SEEDS
end

local function squadPower(level: number): number
	local total = 0
	for _, unit in buildAllies(level) do
		total += BattleConfig.unitPower(unit)
	end
	return total
end

-- Sect Rebirth careers (--rebirth) ---------------------------------------------------------------

type Curve = {
	seals: (cleared: number, best: number, runStart: number) -> number,
	-- The stage a rebirth restarts from (Rebirth Head Start), given the seals and the record after it.
	restart: ((total: number, best: number) -> number)?,
	multiplier: (total: number) -> number,
	cap: number,
}
type Run = { cleared: number, best: number, stall: number }
type Hit = { seconds: number, rebirths: number, seals: number }

local MILESTONES = { 30, 60, 90 }
local BATTLE_SPEED = 3 -- BattleRemotes.SPEEDS tops out at 3
local BOSS_DIALOGUE_SECONDS = 3 -- tapping through a boss intro and outro
local CEREMONY_SECONDS = 5

local function rebirthReport(maxHours: number, level: number)
	local RebirthConfig = load(replicated.RebirthConfig)

	-- AutoBattleService.runBattle: who won, and how long the fight took to watch.
	local function fight(allies: { any }, enemies: { any }, roundCap: number, random: () -> number): (boolean, number)
		local battle = BattleConfig.newBattle(allies, enemies)
		local actions, rounds = 0, 0
		local outcome: string? = nil
		for round = 1, roundCap do
			battle.round = round
			rounds = round
			for _, actor in BattleConfig.turnOrder(battle) do
				if BattleConfig.act(battle, actor, random) then
					actions += 1
				end
				outcome = BattleConfig.outcome(battle)
				if outcome then
					break
				end
			end
			if outcome then
				break
			end
		end
		local seconds = actions * BattleConfig.ACTION_SECONDS
			+ rounds * BattleConfig.ROUND_GAP_SECONDS
			+ BattleConfig.BETWEEN_BATTLES_SECONDS
		return outcome == "victory", seconds / BATTLE_SPEED
	end

	local function beatsStoryline(multiplier: number, level: number, stage: number): boolean
		local won = 0
		for seed = 1, 5 do
			local random = seeded(seed * 7919 + stage)
			if fight(buildAllies(level, multiplier), buildEnemies(stage), BattleConfig.STORY_ROUND_CAP, random) then
				won += 1
			end
		end
		return won >= 3
	end

	local function career(curve: Curve, shouldRebirth: (Run) -> boolean): ({ [number]: Hit }, { [number]: Hit })
		local random = seeded(20261201)
		local seconds, total, best, rebirths, runStart = 0, 0, 0, 0, 0
		local cleared, wave = 0, 1
		local lastClear, arenaRecord, storyline = 0, 0, 0
		local multiplier = curve.multiplier(total)
		local arenaHits: { [number]: Hit } = {}
		local storyHits: { [number]: Hit } = {}
		local wavesCleared = 0

		local function mark(hits: { [number]: Hit }, stage: number)
			if table.find(MILESTONES, stage) then
				hits[stage] = { seconds = seconds, rebirths = rebirths, seals = total }
			end
		end
		local function checkStoryline()
			while storyline < StorylineConfig.STAGE_COUNT and beatsStoryline(multiplier, level, storyline + 1) do
				storyline += 1
				mark(storyHits, storyline)
			end
		end
		checkStoryline()

		local last = MILESTONES[#MILESTONES]
		while seconds < maxHours * 3600 and not (arenaHits[last] and storyHits[last]) do
			local stage = cleared + 1
			if wavesCleared >= BattleConfig.WAVES_PER_STAGE then
				local enemies = BattleConfig.buildStoryEnemies(stage)
				local won, elapsed =
					fight(buildAllies(level, multiplier), enemies, BattleConfig.STORY_ROUND_CAP, random)
				seconds += elapsed + BOSS_DIALOGUE_SECONDS
				wavesCleared = 0
				if won then
					cleared = stage
					wave = 1
					lastClear = seconds
					if cleared > arenaRecord then
						arenaRecord = cleared
						mark(arenaHits, cleared)
					end
				end
			else
				local enemies = BattleConfig.buildIdleWave(stage, wave)
				local won, elapsed = fight(buildAllies(level, multiplier), enemies, BattleConfig.IDLE_ROUND_CAP, random)
				seconds += elapsed
				if won then
					wavesCleared += 1
					wave = (wave % BattleConfig.WAVES_PER_STAGE) + 1
				end
			end
			local gain = curve.seals(cleared, best, runStart)
			if gain > 0 and shouldRebirth({ cleared = cleared, best = best, stall = seconds - lastClear }) then
				total = math.min(total + gain, curve.cap)
				best = math.max(best, cleared)
				rebirths += 1
				multiplier = curve.multiplier(total)
				-- RebirthConfig.restartStage: never above the stage this rebirth was made from.
				runStart = if curve.restart then math.min(curve.restart(total, best), cleared) else 0
				cleared, wave, wavesCleared = runStart, 1, 0
				seconds += CEREMONY_SECONDS
				lastClear = seconds
				checkStoryline()
			end
		end
		return arenaHits, storyHits
	end

	-- The rules this curve replaced: 1 seal + 1 per 5 stages past 10 (20 a rebirth, 200 in all), flat +5% each.
	local before: Curve = {
		seals = function(cleared: number): number
			return if cleared < 10 then 0 else math.min(1 + (cleared - 10) // 5, 20)
		end,
		multiplier = function(total: number): number
			return 1 + math.min(total, 200) * 0.05
		end,
		cap = 200,
	}
	local after: Curve = {
		seals = function(cleared: number, best: number): number
			return RebirthConfig.sealsForRebirth(cleared, best, 0).total
		end,
		multiplier = RebirthConfig.getMultiplier,
		cap = RebirthConfig.MAX_DAO_SEALS,
	}
	-- The same rules for a player who buys Rebirth Head Start (and the Dao Heart rank it needs) as soon as the
	-- Insight is there. The tree's Qi / spoils / SPD nodes are not simulated.
	local DaoTreeConfig = load(replicated.DaoTreeConfig)
	local headStart: Curve = {
		seals = function(cleared: number, best: number, runStart: number): number
			return RebirthConfig.sealsForRebirth(cleared, best, runStart).total
		end,
		multiplier = RebirthConfig.getMultiplier,
		cap = RebirthConfig.MAX_DAO_SEALS,
		restart = function(total: number, best: number): number
			local ranks = { dao_heart = 0, past_life = 0 }
			for _, id in { "dao_heart", "past_life", "past_life", "past_life", "past_life", "past_life" } do
				if DaoTreeConfig.canBuy(ranks, total, id) then
					ranks[id] += 1
				end
			end
			return DaoTreeConfig.headStartStage(ranks, best)
		end,
	}
	local function pastRecord(stages: number): (Run) -> boolean
		return function(run: Run): boolean
			return run.cleared >= math.max(run.best, RebirthConfig.REQUIRED_STAGE) + stages
		end
	end
	local habits: { { any } } = {
		{
			"never rebirth",
			function(): boolean
				return false
			end,
		},
		{
			"stuck 60s on a stage",
			function(run: Run): boolean
				return run.stall > 60
			end,
		},
		{ "record +10 stages", pastRecord(10) },
		{ "record +20 stages", pastRecord(20) },
		{ "record +30 stages", pastRecord(30) },
	}

	local function cell(hit: Hit?): string
		if not hit then
			return string.format("%-22s", `  > {maxHours}h`)
		end
		return string.format("%5.2fh %3d reb %4d s  ", hit.seconds / 3600, hit.rebirths, hit.seals)
	end
	print(
		`Rift starters at hero level {level}, battle speed x{BATTLE_SPEED}, play time (hours) / rebirths / Dao Seals when a stage is first reached`
	)
	for _, track in { "arena record", "storyline" } do
		print(`\n{track}                          stage 30               stage 60               stage 90`)
		for _, entry in { { "before", before }, { "after ", after }, { "+head ", headStart } } do
			for _, habit in habits do
				local arenaHits, storyHits = career(entry[2], habit[2])
				local hits = if track == "storyline" then storyHits else arenaHits
				print(
					string.format("%s  %-22s", entry[1], habit[1]) .. cell(hits[30]) .. cell(hits[60]) .. cell(hits[90])
				)
			end
		end
	end
	print("\nDao Seals per rebirth (stage + record on a first visit) and the multiplier of that many seals:")
	for _, stage in { 10, 30, 60, 90, 120 } do
		local yield = RebirthConfig.sealsForRebirth(stage, 0)
		print(
			string.format(
				"  stage %3d: %3d + %3d = %3d seals, %s",
				stage,
				yield.stage,
				yield.record,
				yield.total,
				RebirthConfig.formatBonus(yield.total)
			)
		)
	end
end

-- Hard, Boss Rush and Demon Raid (--modes) ---------------------------------------------------------

local function modesReport(step: number)
	local BossRushConfig = load(shared.BossRushConfig)
	local RaidConfig = load(shared.RaidConfig)

	-- The first uniform hero level that wins half its fights, starting at `from`.
	local function levelFor(stage: number, from: number, templates: (() -> { any })?): number?
		for level = from, MAX_LEVEL do
			if wins(stage, level, templates) >= 0.5 then
				return level
			end
		end
		return nil
	end

	-- One raid: the share of the boss's life taken off (mean and best over the seeds), and how often the
	-- squad is still standing when the rounds run out.
	local function raid(stage: number, level: number): (number, number, number)
		local boss = RaidConfig.getBoss(stage)
		local total, best, standing = 0, 0, 0
		local seeds = 50
		for seed = 1, seeds do
			local random = seeded(seed)
			local enemies = buildFrom(boss.templates)
			local battle = BattleConfig.newBattle(buildAllies(level), enemies)
			local outcome: string? = nil
			for _ = 1, BattleConfig.STORY_ROUND_CAP do
				for _, actor in BattleConfig.turnOrder(battle) do
					BattleConfig.act(battle, actor, random)
					outcome = BattleConfig.outcome(battle)
					if outcome then
						break
					end
				end
				if outcome then
					break
				end
			end
			local share = (boss.hp - math.max(enemies[1].hp, 0)) / boss.hp
			total += share
			best = math.max(best, share)
			if outcome ~= "defeat" then
				standing += 1
			end
		end
		return total / seeds, best, standing / seeds
	end

	print(`five-star Rift starters, {SEEDS} seeded fights per cell, round cap {BattleConfig.STORY_ROUND_CAP}`)
	print(
		`Hard x{StorylineConfig.HARD_SCALE}; Boss Rush x{table.concat(BossRushConfig.RUNG_SCALE, " / x")} on the`
			.. ` latest stage each rung can pick; Demon Raid x{RaidConfig.HP_SCALE} life, 0 DEF`
	)
	print("levels are individual hero levels for a 50% win rate")
	print("")
	print(
		"stage  normal  hard          rush 1        rush 2        rush 3        raid at normal or capped Lv: life taken (best), squad standing | at +20 Lv, capped"
	)
	local function cell(level: number?): string
		return string.format("%-14s", if level then `Lv {level}` else "unreached")
	end
	local first = math.max(step, BossRushConfig.UNLOCK_STAGE)
	local stages: { number } = {}
	for stage = first, StorylineConfig.STAGE_COUNT, step do
		table.insert(stages, stage)
	end
	if stages[#stages] ~= StorylineConfig.STAGE_COUNT then
		table.insert(stages, StorylineConfig.STAGE_COUNT)
	end
	for _, stage in stages do
		local normal = levelFor(stage, 1)
		local hard = levelFor(stage, normal or MAX_LEVEL, function()
			return StorylineConfig.buildHardEnemyTemplates(stage)
		end)
		local line = string.format("%5d  %s%s", stage, cell(normal), cell(hard))
		for rung = 1, BossRushConfig.RUNG_COUNT do
			-- The day that picks the latest stage of the rung's band: the hardest that rung gets.
			local day = (BossRushConfig.BAND - 1) * BossRushConfig.BAND ^ (rung - 1)
			local level = levelFor(stage, 1, function()
				return BossRushConfig.getRung(day, rung, stage).templates
			end)
			line ..= cell(level)
		end
		if RaidConfig.isUnlocked(stage) then
			local mean, best, standing = raid(stage, normal or MAX_LEVEL)
			local later, laterBest = raid(stage, math.min((normal or MAX_LEVEL) + 20, MAX_LEVEL))
			line ..= string.format(
				"%.1f%% (%.1f%%), %.0f%% | %.1f%% (%.1f%%)",
				mean * 100,
				best * 100,
				standing * 100,
				later * 100,
				laterBest * 100
			)
		else
			line ..= "locked"
		end
		print(line)
	end
end

if table.find(process.args, "--rebirth") then
	rebirthReport(
		tonumber(process.args[2]) or 40,
		math.clamp(math.floor(tonumber(process.args[3]) or 100), 1, MAX_LEVEL)
	)
elseif table.find(process.args, "--modes") then
	modesReport(math.max(1, math.floor(tonumber(process.args[2]) or 10)))
else
	local first = tonumber(process.args[1]) or 1
	local last = tonumber(process.args[2]) or StorylineConfig.STAGE_COUNT
	print(`five-star Rift starters, {SEEDS} seeded fights per cell, round cap {BattleConfig.STORY_ROUND_CAP}`)
	print("stage  rec.power  boss                       hero level for 50% (team power, win%)   -1 level   +1 level")
	local level = 1
	local flat: { number } = {}
	for stage = first, last do
		local before = level
		-- Win rate rises with level, so walk up from the level the stage before needed.
		local rate = wins(stage, level)
		while rate < 0.5 and level < MAX_LEVEL do
			level += 1
			rate = wins(stage, level)
		end
		print(
			string.format(
				"%5d  %9d  %-26s %-9s (%d, %.0f%%)%s %.0f%%      %.0f%%",
				stage,
				StorylineConfig.recommendedPower(stage),
				StorylineConfig.getStage(stage).boss.id,
				if rate >= 0.5 then `Lv {level}` else "unreached",
				squadPower(level),
				rate * 100,
				string.rep(" ", 6),
				(if level > 1 then wins(stage, level - 1) else 0) * 100,
				wins(stage, math.min(level + 1, MAX_LEVEL)) * 100
			)
		)
		-- The first stage of the range starts the walk at level 1, so it has no stage before it to compare with.
		if stage > first and level == before and rate >= 0.5 then
			table.insert(flat, stage)
		end
	end
	-- A stage that needs no more levels than the one before it is a free clear: worth retuning its boss.
	if #flat == 0 then
		print("0-level stages: none")
	else
		print(`0-level stages: {table.concat(flat, ", ")}`)
	end
end
