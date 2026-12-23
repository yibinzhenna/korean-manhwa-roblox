--!strict

-- Manhwa Worlds (7 worlds x 6 acts = 42 acts) verifier:
--   1. Lore power ordering (The Boxer -> Solo Leveling), smooth monotonic enemy power scaling,
--      first-clear Gem + Edict payouts, reduced re-clear payouts (strictly 0 Gems, 0 Edicts),
--      Act 6 Awakening material drops (+3 first clear, +1 re-clear), and sanitizer rules.
--   2. StorylineService server-authoritative Tower branch: unlock validation, combat runner reuse,
--      first-clear vs re-clear reward enforcement, Act 6 Awakening material persistence, and zero
--      legacy storyline leakage.
--   3. StorylineUI wiring for the 7x6 World/Act selector and campaign cutscenes.
-- Run with: lune run tools/verify/towercampaign.luau

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local SHARED = "src/ReplicatedStorage/Shared"
local SERVICE_PATH = "src/ServerScriptService/Storyline/StorylineService.server.luau"

local checks, failures = 0, {}
local function check(ok: boolean, message: string)
	checks += 1
	if not ok then
		table.insert(failures, message)
	end
end

local function equal(got: any, want: any, what: string)
	check(got == want, `{what}: got {tostring(got)}, want {tostring(want)}`)
end

local function loadModule(path: string, env: { [string]: any }): any
	local chunk = luau.load(fs.readFile(path), { debugName = path, environment = env })
	return chunk()
end

local function makeBaseEnv(overrides: { [string]: any }?): { [string]: any }
	local env: { [string]: any } = {
		Color3 = roblox.Color3,
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Vector2 = roblox.Vector2,
		Font = roblox.Font,
		Enum = roblox.Enum,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		Instance = roblox.Instance,
		TweenInfo = roblox.TweenInfo,
		task = {
			spawn = function(fn: (...any) -> (), ...)
				fn(...)
			end,
			defer = function(fn: (...any) -> (), ...)
				fn(...)
			end,
			wait = function()
				return 0
			end,
		},
	}
	if overrides then
		for k, v in overrides do
			env[k] = v
		end
	end
	return env
end

-- Load shared configs ---------------------------------------------------------------------------

local sharedFake: { [string]: any } = {}
local rootFake: { [string]: any } = { Shared = sharedFake }
sharedFake.Parent = rootFake

local sharedEnv = makeBaseEnv({
	script = { Parent = sharedFake },
	game = {
		GetService = function(_, name: string)
			if name == "ReplicatedStorage" then
				return rootFake
			end
			return {}
		end,
	},
	require = function(target: any)
		return target
	end,
})

for _, name in fs.readDir(SHARED) do
	local stem = string.match(name, "^(StorylineAct.+)%.luau$")
	if stem then
		sharedFake[stem] = loadModule(`{SHARED}/{name}`, sharedEnv)
	end
end
rootFake.EconomyConfig = loadModule("src/ReplicatedStorage/EconomyConfig.luau", makeBaseEnv())

local Techniques = loadModule(`{SHARED}/Techniques.luau`, makeBaseEnv())
sharedFake.Techniques = Techniques

rootFake.HeroUpgradeConfig = loadModule("src/ReplicatedStorage/HeroUpgradeConfig.luau", makeBaseEnv())
local HeroRoster = loadModule(
	"src/ReplicatedStorage/HeroRoster.luau",
	makeBaseEnv({
		script = { Parent = rootFake },
		require = function(target: any)
			return target
		end,
	})
)

local BattleConfig = loadModule(
	"src/ReplicatedStorage/BattleConfig.luau",
	makeBaseEnv({
		script = { Parent = rootFake },
		require = function(target: any)
			return target
		end,
	})
)
rootFake.BattleConfig = BattleConfig

local TowerCampaign = loadModule(`{SHARED}/TowerCampaignConfig.luau`, sharedEnv)
sharedFake.TowerCampaignConfig = TowerCampaign

local StorylineConfig = loadModule(`{SHARED}/StorylineConfig.luau`, sharedEnv)
sharedFake.StorylineConfig = StorylineConfig

local StorylineRemotes = loadModule(`{SHARED}/StorylineRemotes.luau`, sharedEnv)
sharedFake.StorylineRemotes = StorylineRemotes

-- Idle farm themes use the campaign world IDs while retaining the independent Arena stage curve.
do
	local function sameCombatNumbers(actual, expected, context)
		for _, stat in { "hp", "maxHp", "atk", "def", "spd" } do
			equal(actual[stat], expected[stat], context .. " " .. stat)
		end
	end

	local defaultWorld = TowerCampaign.Worlds[1].id
	for _, stage in { 1, 6, 15, 30, 95 } do
		local originalGate = BattleConfig.buildStoryEnemies(stage)
		local defaultWave = BattleConfig.buildIdleWave(stage, 1, defaultWorld)
		local unknownWave = BattleConfig.buildIdleWave(stage, 1, "unknown_world")
		local initialWave = BattleConfig.buildIdleWave(stage, 1)
		for slot, unit in defaultWave do
			equal(initialWave[slot].id, unit.id, "missing world falls back to The Boxer")
			equal(unknownWave[slot].id, unit.id, "unknown world falls back to The Boxer")
		end

		local worldBosses = {}
		for _, world in TowerCampaign.Worlds do
			local gate = BattleConfig.buildIdleBoss(stage, world.id)
			equal(#gate, #originalGate, world.id .. " keeps the original farm gate party size")
			local boss = gate[1]
			check(boss and boss.isBoss and gate[1].role == "boss", world.id .. " leads with one boss")
			check(not worldBosses[boss.id], world.id .. " has its own boss identity")
			worldBosses[boss.id] = true
			equal(
				boss.techniqueOverride,
				Techniques.get(originalGate[1].id, true),
				world.id .. " keeps the gate technique rules"
			)
			local move = Techniques.get(boss.id, true)
			check(move and move.chargeTurns >= 1 and move.hanzi == "", world.id .. " has an English charged move")
			for slot, enemy in gate do
				sameCombatNumbers(enemy, originalGate[slot], world.id .. " farm gate")
				equal(enemy.isBoss, slot == 1, world.id .. " only leads with one boss")
				local visual = BattleConfig.getIdleFarmVisual(enemy.id)
				equal(visual and visual.worldId, world.id, world.id .. " farm gate visual")
			end

			for wave = 1, BattleConfig.WAVES_PER_STAGE do
				local baseline = BattleConfig.buildIdleWave(stage, wave, defaultWorld)
				local themed = BattleConfig.buildIdleWave(stage, wave, world.id)
				equal(#themed, BattleConfig.idleWaveSize(wave), world.id .. " retains farm wave size")
				for slot, enemy in themed do
					sameCombatNumbers(enemy, baseline[slot], world.id .. " farm wave")
					local visual = BattleConfig.getIdleFarmVisual(enemy.id)
					equal(visual and visual.worldId, world.id, world.id .. " farm wave visual")
					check(not enemy.isBoss, world.id .. " does not place a boss in an automatic wave")
				end
			end
		end
	end
end

-- 1. 7 Worlds x 6 Acts power scaling, rewards, and sanitizer -----------------------------------

do
	equal(#TowerCampaign.Worlds, 7, "exactly 7 manhwa worlds")
	equal(#TowerCampaign.Stages, 42, "exactly 42 acts total")

	-- Awakening costs must use the canonical saved Act 6 drop IDs for every series.
	local worldNames: { [string]: boolean } = {}
	for _, world in TowerCampaign.Worlds do
		worldNames[world.name] = true
		local materialId = HeroRoster.AWAKENING_MATERIAL_BY_SERIES[world.name]
		check(materialId ~= nil, `{world.name} has a roster awakening material`)
		equal(materialId, world.awakeningMaterial.id, `{world.name} roster material matches world drop`)
		local act6 = world.stages[6]
		equal(
			materialId,
			act6.firstClearRewards.awakeningMaterialId,
			`{world.name} roster material matches Act 6 first clear`
		)
		equal(
			materialId,
			act6.reclearRewards.awakeningMaterialId,
			`{world.name} roster material matches Act 6 re-clear`
		)
	end
	for series in HeroRoster.AWAKENING_MATERIAL_BY_SERIES do
		check(worldNames[series] == true, `{series} roster awakening material has a world`)
	end

	local expectedOrder = {
		"world_boxer",
		"world_lookism",
		"world_unordinary",
		"world_eleceed",
		"world_tbate",
		"world_orv",
		"world_sololeveling",
	}
	for idx, worldId in expectedOrder do
		local world = TowerCampaign.Worlds[idx]
		equal(world.id, worldId, `world {idx} lore power order`)
		equal(#world.stages, 6, `{world.id} has 6 acts`)
		check(world.awakeningMaterial ~= nil and #world.awakeningMaterial.name > 0, `{world.id} has awakening material`)
	end

	-- Power scaling must be strictly increasing and smooth across all 42 acts.
	local prevPower = 0
	for idx, stage in TowerCampaign.Stages do
		equal(stage.globalOrder, idx, `stage {stage.id} globalOrder`)
		local power = TowerCampaign.recommendedPower(stage.id)
		check(power > 0, `{stage.id} has positive recommended power`)
		if prevPower > 0 then
			local ratio = power / prevPower
			check(
				ratio >= 1.05 and ratio <= 1.60,
				`{stage.id} smooth power step (ratio {string.format("%.2f", ratio)})`
			)
		end
		prevPower = power

		local first = stage.firstClearRewards
		local reclear = stage.reclearRewards
		check(
			first.gems > 0 and first.coins > 0 and first.spiritIron > 0 and first.edicts > 0,
			`{stage.id} first clear rewards positive`
		)
		equal(reclear.gems, 0, `{stage.id} re-clear grants 0 Gems`)
		equal(reclear.edicts, 0, `{stage.id} re-clear grants 0 Edicts`)
		check(reclear.coins > 0 and reclear.coins < first.coins, `{stage.id} re-clear coins reduced`)
		check(
			reclear.spiritIron > 0 and reclear.spiritIron < first.spiritIron,
			`{stage.id} re-clear spiritIron reduced`
		)
		if stage.isWorldBoss then
			equal(first.awakeningMaterialAmount, 3, `{stage.id} Act 6 first clear grants 3 awakening materials`)
			equal(reclear.awakeningMaterialAmount, 1, `{stage.id} Act 6 re-clear grants 1 awakening material`)
			local act5 = TowerCampaign.getStage(`{stage.worldId}_5`)
			check(first.gems > act5.firstClearRewards.gems, `{stage.id} Act 6 has larger Gem bonus than Act 5`)
		else
			equal(first.awakeningMaterialAmount, 0, `{stage.id} non-boss first clear drops 0 awakening materials`)
			equal(reclear.awakeningMaterialAmount, 0, `{stage.id} non-boss re-clear drops 0 awakening materials`)
		end
	end

	-- Sequential unlock rules and sanitizer.
	local fresh = TowerCampaign.createDefault()
	check(TowerCampaign.isWorldUnlocked(fresh, "world_boxer"), "World 1 unlocked on fresh profile")
	check(TowerCampaign.isStageUnlocked(fresh, "world_boxer_1"), "W1 Act 1 unlocked on fresh profile")
	check(not TowerCampaign.isStageUnlocked(fresh, "world_boxer_2"), "W1 Act 2 locked on fresh profile")
	check(not TowerCampaign.isWorldUnlocked(fresh, "world_lookism"), "World 2 locked until World 1 Act 6 cleared")

	local sanitized = TowerCampaign.sanitize({
		clearedStages = { world_boxer_1 = true, world_boxer_3 = true, bogus = true },
		awakeningMaterials = { boxer_tape = 5, bogus_mat = 10, lookism_emblem = -1 },
	})
	equal(sanitized.clearedStages.world_boxer_1, true, "sanitize keeps sequential W1 Act 1")
	equal(sanitized.clearedStages.world_boxer_3, nil, "sanitize drops skipped W1 Act 3")
	equal(sanitized.clearedStages.bogus, nil, "sanitize drops unknown stage")
	equal(sanitized.awakeningMaterials.boxer_tape, 5, "sanitize keeps valid awakening material")
	equal(sanitized.awakeningMaterials.bogus_mat, nil, "sanitize drops unknown awakening material")
	equal(sanitized.awakeningMaterials.lookism_emblem, nil, "sanitize drops negative awakening material")
end

local CampaignBattleRules = loadModule("src/ServerScriptService/CampaignBattleRules.luau", sharedEnv)

type ReplayDifficulty = "hard" | "nightmare"

local function buildCampaignEnemies(stageId: string, difficulty: ReplayDifficulty?): { any }
	local enemies = BattleConfig.buildSquad(TowerCampaign.buildEnemyTemplates(stageId, difficulty), 1)
	for slot, enemy in enemies do
		enemy.side = "enemy"
		enemy.uid = `e{slot}`
		enemy.isBoss = slot == 1
	end
	return enemies
end

do
	local function directHit(round: number, ruleId: string?, attacker: string, effect: string?): number
		local allies = BattleConfig.buildSquad({ BattleConfig.StarterSquad[1] }, 1)
		local enemies = buildCampaignEnemies("world_boxer_1")
		local battle = BattleConfig.newBattle(allies, enemies)
		local actor = battle.byUid[attacker]
		actor.energy = 0
		local target = if actor.side == "ally" then enemies[1] else allies[1]
		-- A second boss-flagged unit still has no modifier.
		enemies[2].isBoss = true
		local isSkill = effect == "cast" or effect == "staggered"
		if isSkill then
			actor.charging = 1
			actor.staggered = effect == "staggered"
		elseif effect == "shield" then
			target.shield = 1000
		end

		local adjusted: number? = nil
		battle.hooks = {
			modifyDamage = function(_actor: any, _target: any, amount: number, skill: boolean)
				equal(adjusted, nil, "Ring Tempo calls the previous damage hook once")
				equal(skill, isSkill, "Ring Tempo preserves skill classification")
				adjusted = amount
				return amount * 0.75
			end,
			shouldDodge = function()
				return effect == "dodge"
			end,
		}
		CampaignBattleRules.attach(battle, ruleId)
		battle.round = round
		local action = BattleConfig.act(battle, actor, function()
			return 0.5
		end)
		local hit = action.hits[1]
		equal(action.kind, if isSkill then "technique" else "hit", "Ring Tempo uses the regular attack action kind")
		equal(
			action.weakened,
			if effect == "staggered" then true else nil,
			"only the staggered cast reports reduced power"
		)
		equal(hit.hp, target.hp, "Ring Tempo streams actual HP")
		if effect == "dodge" then
			equal(adjusted, nil, "dodges skip Ring Tempo's damage path")
		end
		local expectedDamage = if adjusted and effect ~= "shield" then math.max(1, math.floor(adjusted * 0.75)) else 0
		equal(hit.amount, expectedDamage, "damage uses the final passive modifier and normal shielding")
		if effect == "shield" then
			equal(target.shield, 1000 - math.floor((adjusted :: number) * 0.75), "shield absorbs modified damage")
		end
		return adjusted or 0
	end

	local ruleId = "boxer_ring_tempo"
	local bossBasic = directHit(1, nil, "e1")
	local allyBasic = directHit(1, nil, "a1")
	local bossCast = directHit(1, nil, "e1", "cast")
	equal(directHit(1, ruleId, "e1"), bossBasic * 1.15, "odd-round boss basic attack applies Ring Tempo")
	equal(directHit(2, ruleId, "e1"), bossBasic, "even-round boss basic attack is normal")
	equal(directHit(1, ruleId, "a1"), allyBasic, "odd-round allied basic attack is normal")
	equal(directHit(2, ruleId, "a1"), allyBasic * 1.15, "even-round allied basic attack applies Ring Tempo")
	equal(directHit(3, ruleId, "e1", "cast"), bossCast * 1.15, "charged damage uses the odd release round")
	equal(directHit(2, ruleId, "e1", "cast"), bossCast, "charged damage released on an even round is normal")
	equal(
		directHit(2, ruleId, "e1", "staggered"),
		bossCast * Techniques.STAGGER_POWER,
		"staggered Body Hook uses the shared reduced power"
	)
	equal(directHit(1, ruleId, "e2"), directHit(1, nil, "e2"), "escorts gain no damage")
	equal(directHit(0, ruleId, "a1"), allyBasic, "fresh battles have no recovery modifier before round one")
	equal(directHit(1, "unknown", "e1"), bossBasic, "unknown rules are neutral")
	equal(directHit(1, ruleId, "e1", "shield"), bossBasic * 1.15, "Ring Tempo damage can be shielded")
	directHit(1, ruleId, "e1", "dodge")
end

do
	local ruleId = "solo_shadow_wave"
	local function damage(
		round: number,
		actorUid: string,
		withRule: boolean,
		bossAlive: boolean?,
		readCue: boolean?
	): number
		local allies = BattleConfig.buildSquad({ BattleConfig.StarterSquad[1] }, 1)
		local enemies = buildCampaignEnemies("world_sololeveling_6")
		local battle = BattleConfig.newBattle(allies, enemies)
		local raw: number? = nil
		battle.hooks = {
			modifyDamage = function(_actor: any, _target: any, amount: number)
				equal(raw, nil, "Shadow Wave calls the prior damage hook once")
				raw = amount
				return amount
			end,
		}
		local cues = if readCue then {} else nil
		local _, _, shadowWave = CampaignBattleRules.attach(battle, if withRule then ruleId else nil, nil, cues)
		battle.round = round
		enemies[1].hp = if bossAlive == false then 0 else enemies[1].hp
		if cues then
			local getter = assert(cues.shadowWave)
			getter()
			getter()
			equal(raw, nil, "reading Shadow Wave does not call the damage hook")
		else
			equal(shadowWave, nil, "Shadow Wave does not return a getter without a cue table")
		end
		local actor = battle.byUid[actorUid]
		local action = BattleConfig.act(battle, actor, function()
			return 0.5
		end)
		equal(#battle.units, 6, "Shadow Wave adds no combatants")
		equal(action.kind, "hit", "Shadow Wave uses the normal attack event")
		equal(action.hits[1].hp, battle.byUid[action.hits[1].target].hp, "Shadow Wave streams actual target HP")
		return assert(raw)
	end

	for _, uid in { "e2", "e5" } do
		local baseline = damage(3, uid, false)
		for _, round in { 0, 1, 2, 3, 4, 5, 6, 7, 8, 15 } do
			local multiplier = if round == 3 or round == 6 then 1.10 else 1
			equal(damage(round, uid, true), baseline * multiplier, `Shadow Wave round {round} damage for {uid}`)
		end
		equal(damage(3, uid, true, false), baseline, `Shadow Wave ends when Jinwoo falls before {uid} acts`)
	end
	for _, uid in { "a1", "e1" } do
		equal(damage(3, uid, true), damage(3, uid, false), `Shadow Wave excludes {uid}`)
	end
	equal(
		damage(3, "e2", true, true, true),
		damage(3, "e2", true),
		"reading Shadow Wave leaves attack damage unchanged"
	)

	local allies = BattleConfig.buildSquad(BattleConfig.StarterSquad, 1)
	local enemies = buildCampaignEnemies("world_sololeveling_6")
	local overflow = table.clone(enemies[5])
	overflow.uid, overflow.slot = "e6", 6
	table.insert(enemies, overflow)
	enemies[4].isBoss = true
	local battle = BattleConfig.newBattle(allies, enemies)
	local cues = {}
	local crewTagIn, lightningStep = CampaignBattleRules.attach(battle, ruleId, nil, cues)
	equal(crewTagIn, nil, "Shadow Wave keeps the Lookism slot empty")
	equal(lightningStep, nil, "Shadow Wave keeps the Eleceed slot empty")
	equal(cues.aetherLattice, nil, "Shadow Wave has no Aether Lattice getter")
	equal(cues.scenarioDirective, nil, "Shadow Wave has no Scenario Directive getter")
	local wave = assert(cues.shadowWave)
	equal(wave(), nil, "no Shadow Wave before combat")
	for _, round in { 1, 4, 7 } do
		battle.round = round
		equal(wave(), nil, `no Shadow Wave cue in round {round}`)
	end
	for _, round in { 2, 3, 5, 6 } do
		battle.round = round
		local cue = wave()
		equal(cue and cue.round, round, "Shadow Wave reports the current round")
		equal(cue and cue.active, round == 3 or round == 6, `Shadow Wave activation state in round {round}`)
		equal(cue and table.concat(cue.escortUids, ","), "e2,e3,e5", "Shadow Wave lists only eligible escorts")
	end
	battle.round = 3
	enemies[3].hp = 0
	local cue = wave()
	equal(cue and table.concat(cue.escortUids, ","), "e2,e5", "Shadow Wave drops fallen escorts during the round")
	enemies[1].hp = 0
	equal(wave(), nil, "Shadow Wave ends as soon as Jinwoo falls")
	battle.round = 6
	equal(wave(), nil, "defeated Jinwoo cannot start a later wave")
	enemies[1].hp = enemies[1].maxHp
	enemies[2].hp, enemies[5].hp = 0, 0
	equal(wave(), nil, "Shadow Wave ends when all eligible escorts fall")
	battle.round = 5
	equal(wave(), nil, "Shadow Wave does not warn when no eligible escorts remain")

	local incorrectBossBattle = BattleConfig.newBattle({}, buildCampaignEnemies("world_sololeveling_5"))
	local invalidCues = {}
	CampaignBattleRules.attach(incorrectBossBattle, ruleId, nil, invalidCues)
	equal(incorrectBossBattle.hooks, nil, "Shadow Wave requires the Act 6 lead boss")
	equal(next(invalidCues), nil, "other bosses have no Shadow Wave getter")
	local nonBoss = BattleConfig.newBattle({}, buildCampaignEnemies("world_sololeveling_6"))
	nonBoss.byUid.e1.isBoss = false
	CampaignBattleRules.attach(nonBoss, ruleId, nil, invalidCues)
	equal(next(invalidCues), nil, "Jinwoo without the boss flag has no Shadow Wave getter")
end

do
	local ruleId = "lookism_crew_tag_in"
	local function setup(withRule: boolean)
		local allies = BattleConfig.buildSquad({ BattleConfig.StarterSquad[1] }, 1)
		local enemies = buildCampaignEnemies("world_lookism_6")
		local battle = BattleConfig.newBattle(allies, enemies)
		local state = { damage = 0, wounds = 0 }
		battle.hooks = {
			onWound = function()
				state.wounds += 1
			end,
			modifyDamage = function(_actor: any, _target: any, amount: number)
				state.damage = amount
				return amount * 0.75
			end,
		}
		local cues = {}
		local crewTagIn, lightningStep = CampaignBattleRules.attach(battle, if withRule then ruleId else nil, nil, cues)
		equal(lightningStep, nil, "Lookism keeps the Lightning Step slot empty")
		equal(next(cues), nil, "Lookism has neither new cue getter")
		return battle, allies[1], enemies[1], enemies[2], state, crewTagIn
	end

	local battle, ally, boss, crew, state, crewTagIn = setup(true)
	local retry, retryAlly, retryBoss, retryCrew, retryState, retryTagIn = setup(true)
	local baseline, _, _, baselineCrew, baselineState, baselineTagIn = setup(false)
	equal(baselineTagIn, nil, "fights without Crew Tag-In have no presentation")
	equal(crewTagIn(), nil, "Crew Tag-In is hidden before the leader falls")
	local function hitDamage(fight: any, actor: any, observed: any): number
		local before = {}
		for _, unit in fight.units do
			before[unit.uid] = unit.hp
		end
		local action = BattleConfig.act(fight, actor, function()
			return 0.5
		end)
		equal(action.kind, "hit", "Crew Tag-In uses the regular hit event")
		local hit = action.hits[1]
		equal(hit.hp, fight.byUid[hit.target].hp, "Crew Tag-In reports actual HP")
		equal(
			hit.amount,
			math.min(before[hit.target], math.max(1, math.floor(observed.damage * 0.75))),
			"Crew Tag-In preserves passive composition"
		)
		return observed.damage
	end

	local base = hitDamage(baseline, baselineCrew, baselineState)
	battle.round = 2
	BattleConfig.wound(battle, boss, 1)
	equal(state.wounds, 1, "Crew Tag-In preserves the previous wound hook")
	equal(crewTagIn(), nil, "nonlethal damage has no tag-in warning")
	equal(hitDamage(battle, crew, state), base, "wounding the leader does not activate Crew Tag-In")
	battle.round = 3
	equal(hitDamage(battle, crew, state), base, "nonlethal damage does not schedule Crew Tag-In")
	BattleConfig.wound(battle, boss, boss.hp + boss.shield)
	equal(boss.hp, 0, "Crew Tag-In leaves the boss defeated")
	equal(crewTagIn(), "pending", "defeating the leader warns of next round's tag-in")
	equal(hitDamage(battle, crew, state), base, "the knockout round has no damage bonus")
	battle.round = 4
	equal(crewTagIn(), "active", "the warning becomes active exactly when escorts gain damage")
	equal(hitDamage(battle, crew, state), base * 1.15, "the surviving crew gains damage in the next round")
	battle.hooks.modifyDamage(crew, ally, 100, true)
	equal(state.damage, 100 * 1.15, "Crew Tag-In scales enemy crew technique damage")
	battle.hooks.modifyDamage(battle.byUid.e5, ally, 100, false)
	equal(state.damage, 100 * 1.15, "Crew Tag-In covers every surviving escort")
	battle.hooks.modifyDamage(ally, crew, 100, true)
	equal(state.damage, 100, "allied techniques gain no bonus")
	battle.hooks.modifyDamage(crew, boss, 100, false)
	equal(state.damage, 100, "crew damage against its own side gains no bonus")
	battle.hooks.modifyDamage(boss, ally, 100, true)
	equal(state.damage, 100, "the boss gains no bonus")
	battle.round = 5
	equal(crewTagIn(), nil, "the tag-in indicator clears with the damage bonus")
	equal(hitDamage(battle, crew, state), base, "Crew Tag-In lasts one round")

	retry.round = 4
	equal(retryTagIn(), nil, "an unrelated retry has no inherited tag-in indicator")
	equal(hitDamage(retry, retryCrew, retryState), base, "a retry has fresh Crew Tag-In state")
	for _, enemy in retry.units do
		if enemy.side == "enemy" then
			BattleConfig.wound(retry, enemy, enemy.hp + enemy.shield)
		end
	end
	equal(retryTagIn(), nil, "a complete enemy wipe never shows a pending tag-in")
	retry.round = 5
	equal(retryTagIn(), nil, "a complete enemy wipe never shows an active tag-in")
	equal(BattleConfig.outcome(retry), "victory", "Crew Tag-In preserves a full enemy wipe")
	equal(BattleConfig.act(retry, retryCrew, math.random), nil, "a dead crew member gets no action")
	retry.hooks.modifyDamage(retryCrew, retryAlly, 100, false)
	equal(retryState.damage, 100, "a defeated crew member gets no boost")
	equal(retryBoss.hp, 0, "a full wipe leaves the boss defeated")

	local wrongWorld = BattleConfig.newBattle({}, buildCampaignEnemies("world_boxer_6"))
	equal(CampaignBattleRules.attach(wrongWorld, ruleId), nil, "other worlds have no tag-in indicator")
	equal(wrongWorld.hooks, nil, "Crew Tag-In requires a Lookism boss")
end

do
	local ruleId = "unordinary_ability_surge"
	local function setup(withRule: boolean)
		local allies = BattleConfig.buildSquad({ BattleConfig.StarterSquad[1] }, 1)
		local enemies = buildCampaignEnemies("world_unordinary_1")
		local battle = BattleConfig.newBattle(allies, enemies)
		local boss = enemies[1]
		boss.maxHp, boss.hp, boss.energy = 1000, 800, 0
		local wounds = {}
		local surges = {}
		battle.hooks = {
			onWound = function(target: any, lost: number)
				table.insert(wounds, { target = target, lost = lost })
			end,
		}
		CampaignBattleRules.attach(battle, if withRule then ruleId else nil, function(cue: any)
			table.insert(surges, cue)
		end)
		battle.round = 1
		return battle, boss, wounds, surges
	end

	local battle, boss, wounds, surges = setup(true)
	BattleConfig.wound(battle, boss, 49, true)
	equal(boss.energy, 0, "Ability Surge waits for the health threshold")
	equal(#surges, 0, "no cue before the threshold")
	equal(wounds[1].target, boss, "Ability Surge forwards the wounded unit")
	equal(wounds[1].lost, 49, "Ability Surge forwards actual HP loss")
	boss.shield = 1
	BattleConfig.wound(battle, boss, 1, true)
	equal(boss.energy, 0, "a fully shielded hit does not trigger Ability Surge")
	local escort = battle.byUid.e2
	local ally = battle.byUid.a1
	BattleConfig.wound(battle, escort, math.ceil(escort.maxHp * 0.25), true)
	BattleConfig.wound(battle, ally, math.ceil(ally.maxHp * 0.25), true)
	equal(escort.energy, 0, "Ability Surge excludes enemy escorts")
	equal(ally.energy, 0, "Ability Surge excludes allies")
	equal(#surges, 0, "shields and non-boss targets emit no surge cue")
	boss.energy = 65
	BattleConfig.wound(battle, boss, 1)
	equal(boss.hp, 750, "Ability Surge includes exactly 75% health")
	equal(boss.energy, Techniques.ENERGY_CAP, "Ability Surge adds 25 to the regular 10 energy from being hit")
	equal(#surges, 1, "exactly 75% triggers one cue")
	equal(surges[1].targetUid, boss.uid, "the cue names the boss as its target")
	equal(surges[1].energyGained, 25, "the cue excludes ordinary Energy from the hit")
	boss.stun = 1
	equal(BattleConfig.act(battle, boss, math.random), nil, "Ability Surge does not bypass a stunned turn")
	local charge = BattleConfig.act(battle, boss, math.random)
	equal(charge.kind, "charge", "Ability Surge uses the existing boss charge action")
	equal(charge.charging, 1, "Ability Surge uses the regular technique windup")
	local cast = BattleConfig.act(battle, boss, function()
		return 0.5
	end)
	equal(cast.kind, "technique", "Ability Surge uses the regular technique release")
	equal(boss.energy, 0, "the ordinary release consumes the accumulated energy")
	boss.hp = 800
	BattleConfig.wound(battle, boss, 50, true)
	equal(boss.energy, 0, "healing above the threshold cannot retrigger Ability Surge")
	equal(#surges, 1, "the same battle cannot emit another surge cue")

	local retry, retryBoss, _, retrySurges = setup(true)
	equal(#retrySurges, 0, "a retry has fresh surge presentation state")
	BattleConfig.wound(retry, retryBoss, 51, true)
	equal(retryBoss.energy, 25, "Ability Surge is fresh on a retry and grants exactly 25 energy")
	equal(#retrySurges, 1, "the retry can trigger its own cue")
	local capped, cappedBoss, _, cappedSurges = setup(true)
	cappedBoss.energy = 95
	BattleConfig.wound(capped, cappedBoss, 51, true)
	equal(cappedBoss.energy, Techniques.ENERGY_CAP, "Ability Surge respects the energy cap")
	equal(cappedSurges[1].energyGained, 5, "the cue reports the capped Energy gain")
	local full, fullBoss, _, fullSurges = setup(true)
	fullBoss.energy = Techniques.ENERGY_CAP
	BattleConfig.wound(full, fullBoss, 51, true)
	equal(fullSurges[1].energyGained, 0, "the once-only surge is reported even at full Energy")
	local lethal, lethalBoss, _, lethalSurges = setup(true)
	BattleConfig.wound(lethal, lethalBoss, lethalBoss.hp, true)
	equal(lethalBoss.energy, 0, "a lethal hit does not trigger Ability Surge")
	equal(#lethalSurges, 0, "a lethal crossing emits no surge cue")
	local baseline, baselineBoss, _, baselineSurges = setup(false)
	BattleConfig.wound(baseline, baselineBoss, 50, true)
	equal(baselineBoss.energy, 0, "an encounter with no campaign rule keeps the normal energy")
	equal(#baselineSurges, 0, "an encounter with no campaign rule emits no cue")

	local wrongWorld = BattleConfig.newBattle({}, buildCampaignEnemies("world_lookism_6"))
	CampaignBattleRules.attach(wrongWorld, ruleId)
	equal(wrongWorld.hooks, nil, "Ability Surge requires an unOrdinary boss")
end

do
	local ruleId = "eleceed_lightning_step"
	local allies = BattleConfig.buildSquad({
		BattleConfig.StarterSquad[1],
		BattleConfig.StarterSquad[2],
		BattleConfig.StarterSquad[3],
		BattleConfig.StarterSquad[4],
	}, 30)
	local enemies = buildCampaignEnemies("world_eleceed_1")
	local battle = BattleConfig.newBattle(allies, enemies)
	allies[1].spd, allies[2].spd, allies[3].spd, allies[4].spd = 130, 124, 123, 124
	enemies[1].spd, enemies[2].spd, enemies[3].spd = 104, 107, 108
	local calls: { [string]: number } = {}
	battle.hooks = {
		modifyTurnSpeed = function(unit: any, speed: number)
			calls[unit.uid] = (calls[unit.uid] or 0) + 1
			return if unit == enemies[2] then speed + 1 else speed
		end,
	}
	local cues = {}
	local crewTagIn, lightningStep = CampaignBattleRules.attach(battle, ruleId, nil, cues)
	equal(crewTagIn, nil, "Eleceed does not expose Lookism's tag-in cue")
	equal(next(cues), nil, "Eleceed has neither new cue getter")
	local function order(round: number): string
		battle.round = round
		table.clear(calls)
		local uids = {}
		for _, unit in BattleConfig.turnOrder(battle) do
			equal(calls[unit.uid], 1, "turn-speed modifiers run once per living unit")
			table.insert(uids, unit.uid)
		end
		return table.concat(uids, ",")
	end

	local normalOrder = "a1,a2,a4,a3,e2,e3,e1"
	local surgeOrder = "a1,a2,a4,e1,a3,e2,e3"
	for round = 0, 6 do
		local active = round == 1 or round == 3
		equal(order(round), if active then surgeOrder else normalOrder, `Lightning Step round {round}`)
		local cue = lightningStep()
		if active then
			equal(cue and cue.targetUid, "e1", "the round cue names the Eleceed boss")
			equal(cue and cue.speedBonus, 20, "the round cue reports the same Speed bonus")
		else
			equal(cue, nil, "no Lightning Step cue before combat or in an inactive round")
		end
	end
	equal(enemies[1].spd, 104, "Lightning Step leaves the boss's base Speed intact")
	equal(enemies[2].spd, 107, "Lightning Step preserves an escort's base Speed")
	enemies[1].hp = 0
	equal(order(1), "a1,a2,a4,a3,e2,e3", "a defeated boss loses its turn")
	equal(calls.e1, nil, "turn-speed modifiers skip defeated units")
	equal(lightningStep(), nil, "a defeated boss does not appear in a current-round snapshot")
	local wrongWorld = BattleConfig.newBattle({}, buildCampaignEnemies("world_unordinary_6"))
	local _, wrongWorldCue = CampaignBattleRules.attach(wrongWorld, ruleId)
	equal(wrongWorldCue, nil, "the rule never exposes a cue for another world's boss")
	equal(wrongWorld.hooks, nil, "Lightning Step requires an Eleceed boss")
end

do
	local ruleId = "tbate_aether_lattice"
	local function setup(withRule: boolean)
		local allies = BattleConfig.buildSquad({ BattleConfig.StarterSquad[3] }, 1)
		local enemies = buildCampaignEnemies("world_tbate_1")
		local battle = BattleConfig.newBattle(allies, enemies)
		local state = { dodge = false, raw = 0 }
		battle.hooks = {
			canTarget = function(target: any)
				return target == enemies[1]
			end,
			shouldDodge = function()
				return state.dodge
			end,
			modifyDamage = function(_actor: any, _target: any, amount: number)
				state.raw = amount
				return amount * 0.9
			end,
		}
		local cues = {}
		local crewTagIn, lightningStep = CampaignBattleRules.attach(battle, if withRule then ruleId else nil, nil, cues)
		equal(crewTagIn, nil, "TBATE keeps the Lookism slot empty")
		equal(lightningStep, nil, "TBATE keeps the Eleceed slot empty")
		equal(cues.scenarioDirective, nil, "TBATE has no Scenario Directive getter")
		equal(cues.shadowWave, nil, "TBATE has no Shadow Wave getter")
		return battle, enemies[1], allies[1], state, cues.aetherLattice
	end

	local battle, boss, ally, state, lattice = setup(true)
	local function checkLattice(round: number, absorbed: boolean)
		local cue = lattice()
		equal(cue and cue.targetUid, boss.uid, "Aether Lattice names the boss")
		equal(cue and cue.round, round, "Aether Lattice reports the current round")
		equal(cue and cue.absorbed, absorbed, "Aether Lattice reports whether the first hit was absorbed")
	end
	local function attack(round: number, technique: boolean?): any
		battle.round = round
		ally.energy = if technique then Techniques.ENERGY_CAP else 0
		state.raw = 0
		local action = BattleConfig.act(battle, ally, function()
			return 0.5
		end)
		equal(action.kind, if technique then "technique" else "hit", "Aether Lattice uses the ordinary action")
		equal(action.hits[1].target, boss.uid, "Aether Lattice preserves the selected target")
		equal(action.hits[1].hp, boss.hp, "Aether Lattice reports actual HP")
		local damage = if state.dodge then 0 else math.max(1, math.floor(state.raw * 0.9))
		equal(action.hits[1].amount, damage, "Aether Lattice preserves the previous damage hook")
		return action
	end

	equal(lattice(), nil, "no Aether Lattice before combat")
	attack(1)
	equal(lattice(), nil, "no Aether Lattice in round one")
	local basic = state.raw
	attack(1, true)
	local spell = state.raw
	state.dodge = true
	equal(attack(2).hits[1].amount, 0, "the normal dodge still works")
	checkLattice(2, false)
	state.dodge = false
	attack(2)
	checkLattice(2, true)
	equal(state.raw, basic * 0.85, "a dodged hit leaves the first-hit absorption available")
	attack(2)
	equal(state.raw, basic, "the second direct hit in the round lands in full")
	attack(3)
	equal(state.raw, basic, "round three has no lattice")
	equal(lattice(), nil, "round three has no lattice cue")

	battle.round = 4
	equal(BattleConfig.wound(battle, boss, 1, true), 1, "indirect damage bypasses Aether Lattice")
	equal(battle.hooks.modifyDamage(ally, battle.byUid.e2, 100, false), 90, "Aether Lattice excludes escorts")
	equal(battle.hooks.modifyDamage(boss, ally, 100, false), 90, "Aether Lattice excludes allies")
	checkLattice(4, false)
	local technique = attack(4, true)
	checkLattice(4, true)
	equal(state.raw, spell * 0.85, "the first technique hit gets reduced in round four")
	equal(technique.results[1].damage, technique.hits[1].amount, "the technique result reflects absorption")
	attack(4)
	equal(state.raw, basic, "round four also has one absorption")
	attack(5)
	equal(state.raw, basic, "Aether Lattice ends after round four")
	equal(lattice(), nil, "round five has no lattice cue")
	battle.round, boss.hp = 4, 0
	equal(lattice(), nil, "a defeated boss has no lattice cue")

	local retry, retryBoss, retryAlly, retryState, retryLattice = setup(true)
	retry.round = 2
	equal(retryLattice().absorbed, false, "a retry starts with the lattice ready")
	retry.hooks.modifyDamage(retryAlly, retryBoss, 100, false)
	equal(retryState.raw, 85, "a retry has fresh Aether Lattice state")
	local baseline, baselineBoss, baselineAlly, baselineState, baselineLattice = setup(false)
	baseline.round = 2
	equal(baseline.hooks.modifyDamage(baselineAlly, baselineBoss, 100, false), 90, "fights without the rule are normal")
	equal(baselineLattice, nil, "no lattice getter without the rule")
	equal(baselineState.raw, 100, "the normal hook receives the full amount")
	local wrongWorld = BattleConfig.newBattle({}, buildCampaignEnemies("world_eleceed_6"))
	local wrongCues = {}
	CampaignBattleRules.attach(wrongWorld, ruleId, nil, wrongCues)
	equal(wrongCues.aetherLattice, nil, "other bosses have no lattice getter")
	equal(wrongWorld.hooks, nil, "Aether Lattice requires a TBATE boss")
	local nonBoss = BattleConfig.newBattle({}, buildCampaignEnemies("world_tbate_1"))
	nonBoss.byUid.e1.isBoss = false
	CampaignBattleRules.attach(nonBoss, ruleId, nil, wrongCues)
	equal(wrongCues.aetherLattice, nil, "a TBATE unit without the boss flag has no lattice getter")
end

do
	local ruleId = "orv_scenario_directive"
	local allies = BattleConfig.buildSquad(BattleConfig.StarterSquad, 1)
	local enemies = buildCampaignEnemies("world_orv_1")
	local battle = BattleConfig.newBattle(allies, enemies)
	local boss, escort, priorFocus = enemies[1], enemies[2], enemies[3]
	local hidden: any = nil
	local priorCalls = 0
	battle.hooks = {
		canTarget = function(unit: any)
			return unit ~= hidden
		end,
		preferWeakestBasicTarget = function(unit: any)
			priorCalls += 1
			return unit == priorFocus
		end,
	}
	local cues = {}
	local crewTagIn, lightningStep = CampaignBattleRules.attach(battle, ruleId, nil, cues)
	equal(crewTagIn, nil, "ORV keeps the Lookism slot empty")
	equal(lightningStep, nil, "ORV keeps the Eleceed slot empty")
	equal(cues.aetherLattice, nil, "ORV has no Aether Lattice getter")
	equal(cues.shadowWave, nil, "ORV has no Shadow Wave getter")
	local directive = cues.scenarioDirective
	equal(directive(), nil, "no Scenario Directive before round one")
	local function checkDirective(targetUid: string)
		local cue = directive()
		equal(cue and cue.bossUid, boss.uid, "Scenario Directive names the boss")
		equal(cue and cue.targetUid, targetUid, "Scenario Directive names the weakest eligible ally")
	end
	local function refreshHealth()
		for slot, hero in allies do
			hero.hp = (6 - slot) * 1000000
		end
	end
	local function attackTarget(round: number, actor: any): string
		battle.round = round
		actor.energy = 0
		local rolls = 0
		local action = BattleConfig.act(battle, actor, function()
			rolls += 1
			return 0.5
		end)
		equal(action.kind, "hit", "Scenario Directive uses the normal basic action")
		equal(rolls, 2, "Scenario Directive uses the normal basic attack RNG calls")
		equal(action.hits[1].hp, battle.byUid[action.hits[1].target].hp, "the hit reports actual HP")
		return action.hits[1].target
	end

	refreshHealth()
	equal(attackTarget(0, boss), "a1", "the boss targets the front line before the directive")
	refreshHealth()
	battle.round = 1
	checkDirective("a5")
	equal(attackTarget(1, boss), "a5", "the directive targets the lowest current HP")
	refreshHealth()
	hidden = allies[5]
	checkDirective("a4")
	equal(attackTarget(1, boss), "a4", "the directive respects existing target exclusions")
	refreshHealth()
	hidden = nil
	allies[5].hp = 0
	allies[3].hp = allies[4].hp
	checkDirective("a3")
	equal(attackTarget(1, boss), "a3", "the directive excludes dead heroes and ties go to the first slot")
	refreshHealth()
	equal(attackTarget(1, escort), "a1", "the directive excludes enemy escorts")
	refreshHealth()
	equal(attackTarget(1, priorFocus), "a5", "the directive preserves a previous targeting preference")
	refreshHealth()
	equal(attackTarget(2, boss), "a1", "the boss returns to normal targeting in round two")
	equal(directive(), nil, "no Scenario Directive after round one")
	battle.round = 1
	local beforeCast = priorCalls
	boss.charging = 1
	local technique = BattleConfig.act(battle, boss, function()
		return 0.5
	end)
	equal(technique.kind, "technique", "the directive preserves boss technique actions")
	equal(priorCalls, beforeCast, "techniques skip the basic target selection hook")
	local canTarget = battle.hooks.canTarget
	battle.hooks.canTarget = function()
		return false
	end
	checkDirective("a5")
	battle.hooks.canTarget = canTarget
	equal(attackTarget(1, allies[2]), "e1", "the directive excludes allied basic attacks")
	boss.hp = 0
	equal(directive(), nil, "a defeated boss has no Scenario Directive cue")

	local retryAllies = BattleConfig.buildSquad(BattleConfig.StarterSquad, 1)
	local retry = BattleConfig.newBattle(retryAllies, buildCampaignEnemies("world_orv_1"))
	local retryCues = {}
	CampaignBattleRules.attach(retry, ruleId, nil, retryCues)
	local retryDirective = retryCues.scenarioDirective
	equal(retryDirective(), nil, "a retry starts before the directive")
	retry.round = 1
	retryAllies[2].hp = 1
	equal(retryDirective().targetUid, "a2", "the retry uses its own ally HP")
	for _, ally in retryAllies do
		ally.hp = 0
	end
	equal(retryDirective(), nil, "there is no directive target with all allies defeated")

	local wrongWorld = BattleConfig.newBattle({}, buildCampaignEnemies("world_tbate_6"))
	local wrongCues = {}
	CampaignBattleRules.attach(wrongWorld, ruleId, nil, wrongCues)
	equal(wrongCues.scenarioDirective, nil, "other bosses have no directive getter")
	equal(wrongWorld.hooks, nil, "Scenario Directive requires an ORV boss")
	local nonBoss = BattleConfig.newBattle({}, buildCampaignEnemies("world_orv_1"))
	nonBoss.byUid.e1.isBoss = false
	CampaignBattleRules.attach(nonBoss, ruleId, nil, wrongCues)
	equal(wrongCues.scenarioDirective, nil, "an ORV unit without the boss flag has no directive getter")
end

do
	rootFake.HeroUpgradeConfig = loadModule("src/ReplicatedStorage/HeroUpgradeConfig.luau", sharedEnv)
	rootFake.HeroRoster = loadModule(
		"src/ReplicatedStorage/HeroRoster.luau",
		makeBaseEnv({
			script = { Parent = rootFake },
			require = function(target: any)
				return target
			end,
		})
	)
	local HeroPassives = loadModule(`{SHARED}/HeroPassives.luau`, sharedEnv)
	local lineupEnv = makeBaseEnv({
		script = { Parent = rootFake },
		game = sharedEnv.game,
		require = sharedEnv.require,
	})
	local BondConfig = loadModule("src/ReplicatedStorage/BondConfig.luau", lineupEnv)
	rootFake.BondConfig = BondConfig
	local LineupBattleSquad = loadModule("src/ServerScriptService/Lineup/LineupBattleSquad.luau", lineupEnv)
	local CampaignLineupPerks = loadModule("src/ServerScriptService/CampaignLineupPerks.luau", sharedEnv)

	-- Use fixed HP/ATK/DEF bands for mechanic comparisons. The fresh recruit fixture below uses
	-- the actual roster stats without adjustment, and passive unlocks always use individual levels.
	local function simulate(
		stageId: string,
		statScale: number,
		ruleId: string?,
		seeds: number,
		lineup: { any }?,
		heroLevels: { [string]: number }?,
		onAction: ((action: any, seed: number) -> ())?,
		difficulty: ReplayDifficulty?
	)
		local wins, quickWins, intactWins, winningRounds, timeouts = 0, 0, 0, 0, 0
		local waveWins = 0
		for seed = 1, seeds do
			local state = seed * 7919
			local function random(): number
				state = (state * 48271) % 2147483647
				return state / 2147483647
			end

			local allies = BattleConfig.buildSquad(lineup or BattleConfig.StarterSquad, 1)
			BattleConfig.boostSquad(allies, { hp = statScale, atk = statScale, def = statScale })
			local battle = BattleConfig.newBattle(allies, buildCampaignEnemies(stageId, difficulty))
			local passives = HeroPassives.applyToSquad(allies, heroLevels or {}, 1)
			if stageId == "world_boxer_1" then
				CampaignLineupPerks.applyStartingEnergy(allies, stageId, 1)
			end
			HeroPassives.attach(battle, passives)
			CampaignBattleRules.attach(battle, ruleId)
			local outcome: string? = nil
			local waveHit = false
			for round = 1, BattleConfig.STORY_ROUND_CAP do
				battle.round = round
				HeroPassives.onRoundStart(battle, passives)
				for _, actor in BattleConfig.turnOrder(battle) do
					local skip, _, preHp = HeroPassives.beforeAct(battle, passives, actor)
					if not skip then
						local action = BattleConfig.act(battle, actor, random)
						if action then
							if
								ruleId == "solo_shadow_wave"
								and (round == 3 or round == 6)
								and battle.byUid.e1.hp > 0
								and actor.side == "enemy"
								and not actor.isBoss
								and action.kind == "hit"
								and action.hits[1].amount > 0
							then
								waveHit = true
							end
							local extraTurn = HeroPassives.afterAct(battle, passives, actor, action, preHp)
							if onAction then
								onAction(action, seed)
							end
							for _ = 1, HeroPassives.MAX_EXTRA_ACTIONS_PER_TURN do
								if not extraTurn or BattleConfig.outcome(battle) or actor.hp <= 0 then
									break
								end
								local bonusPreHp: { [string]: number } = {}
								for _, unit in battle.units do
									bonusPreHp[unit.uid] = unit.hp
								end
								local bonus = BattleConfig.act(battle, actor, random)
								if not bonus then
									break
								end
								extraTurn = HeroPassives.afterAct(battle, passives, actor, bonus, bonusPreHp)
							end
						end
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
			if outcome == "victory" then
				wins += 1
				waveWins += if waveHit then 1 else 0
				winningRounds += battle.round
				quickWins += if battle.round <= 8 then 1 else 0
				local survivors = 0
				for _, ally in allies do
					survivors += if ally.hp > 0 then 1 else 0
				end
				intactWins += if survivors == #allies then 1 else 0
			elseif not outcome then
				timeouts += 1
			end
		end
		local mean = string.format("%.2f", winningRounds / math.max(wins, 1))
		print(
			`{stageId} fixture stat scale {statScale} ({difficulty or "normal"}, {ruleId or "baseline"}): {wins}/{seeds} wins, mean {mean} rounds, {quickWins} quick, {intactWins} intact, {timeouts} timeouts`
		)
		if ruleId == "solo_shadow_wave" then
			print(`Shadow Wave hits landed in {waveWins}/{wins} victories`)
		end
		return wins, quickWins, intactWins, timeouts, waveWins
	end

	for _, fixture in
		{
			{ act = 1, statScale = 1 },
			{ act = 6, statScale = 1.2321 },
			{ act = 6, statScale = 1.367631 },
			{ act = 6, statScale = 1.870414552161001 },
		}
	do
		local stageId = `world_boxer_{fixture.act}`
		local baseline = simulate(stageId, fixture.statScale, nil, 24)
		local withRule = simulate(stageId, fixture.statScale, "boxer_ring_tempo", 24)
		check(withRule > 0 and withRule >= baseline - 2, `{stageId} still clears with a representative starter squad`)
	end

	for _, fixture in
		{ { id = "world_boxer_1", statScale = 1.2321 }, { id = "world_boxer_6", statScale = 2.30453776971757 } }
	do
		for _, tier: ReplayDifficulty in { "hard", "nightmare" } do
			local wins, _, _, timeouts =
				simulate(fixture.id, fixture.statScale, "boxer_ring_tempo", 24, nil, nil, nil, tier)
			check(wins > 0, `{fixture.id} has starter squad wins on {tier}`)
			equal(timeouts, 0, `{fixture.id} has no timeouts at the sampled starter stats on {tier}`)
		end
	end

	for _, fixture in
		{
			{ act = 1, statScale = 1.367631 },
			{ act = 6, statScale = 3.883280162598558 },
			{ act = 6, statScale = 4.784589488337684 },
		}
	do
		local stageId = `world_lookism_{fixture.act}`
		local baseline = simulate(stageId, fixture.statScale, nil, 24)
		local withRule = simulate(stageId, fixture.statScale, "lookism_crew_tag_in", 24)
		check(withRule > 0 and withRule >= baseline - 2, `{stageId} still clears with a representative starter squad`)
	end

	for _, fixture in
		{
			{ act = 1, statScale = 7.263343726242482 },
			{ act = 6, statScale = 18.57990144623932 },
			{ act = 6, statScale = 25.41044919482173 },
		}
	do
		local stageId = `world_unordinary_{fixture.act}`
		local baseline = simulate(stageId, fixture.statScale, nil, 24)
		local withRule = simulate(stageId, fixture.statScale, "unordinary_ability_surge", 24)
		check(withRule > 0 and withRule >= baseline - 2, `{stageId} still clears with a representative starter squad`)
	end

	for _, fixture in
		{
			{ act = 1, statScale = 25.41044919482173 },
			{ act = 6, statScale = 72.15096270921741 },
			{ act = 6, statScale = 98.67589328096973 },
		}
	do
		local stageId = `world_eleceed_{fixture.act}`
		local heroLevels = {}
		for _, hero in BattleConfig.StarterSquad do
			heroLevels[hero.id] = 42
		end
		local baseline = simulate(stageId, fixture.statScale, nil, 24, nil, heroLevels)
		local withRule = simulate(stageId, fixture.statScale, "eleceed_lightning_step", 24, nil, heroLevels)
		check(withRule > 0 and withRule >= baseline - 2, `{stageId} still clears with a representative starter squad`)
	end

	for _, fixture in
		{
			{ act = 1, statScale = 98.67589328096973 },
			{ act = 1, statScale = 109.5302415418764 },
			{ act = 6, statScale = 311.0024664432125 },
			{ act = 6, statScale = 425.3366141841972 },
		}
	do
		local stageId = `world_tbate_{fixture.act}`
		local baseline = simulate(stageId, fixture.statScale, nil, 24)
		local withRule = simulate(stageId, fixture.statScale, "tbate_aether_lattice", 24)
		check(withRule > 0 and withRule >= baseline - 2, `{stageId} still clears with a representative starter squad`)
	end

	for _, fixture in
		{
			{ act = 1, statScale = 425.3366141841972 },
			{ act = 1, statScale = 524.0572423363495 },
			{ act = 6, statScale = 1340.557776388548 },
			{ act = 6, statScale = 2035.061093230851 },
		}
	do
		local stageId = `world_orv_{fixture.act}`
		local baseline = simulate(stageId, fixture.statScale, nil, 24)
		local withRule = simulate(stageId, fixture.statScale, "orv_scenario_directive", 24)
		check(withRule > 0 and withRule >= baseline - 2, `{stageId} still clears with a representative starter squad`)
	end

	do
		local roster = HeroRoster.RIFT_STARTERS
		local entries, heroLevels = {}, {}
		for _, id in roster do
			local level = if id == "char_0010" then 2 else 1
			table.insert(entries, { heroId = id, level = level, stars = 1, gear = HeroRoster.createGear() })
			heroLevels[id] = level
		end
		local lineup = LineupBattleSquad.build(roster, BondConfig.computeTeam(entries).heroStats)
		local first = TowerCampaign.getStage("world_boxer_1")
		local rule = TowerCampaign.ruleForStage(first)
		local seeds = 16
		do
			local milestones: { [number]: number } = {}
			local wins = simulate(first.id, 1, rule, seeds, lineup, heroLevels, function(action, seed)
				local step = milestones[seed] or 0
				if action.actor == "e1" and action.techniqueId == "boxer_rookie" then
					if action.kind == "charge" and step == 0 then
						milestones[seed] = 1
					elseif action.kind == "technique" and step == 2 and action.weakened then
						if action.hits[1] and action.hits[1].amount > 0 then
							milestones[seed] = 3
						end
					end
				elseif step == 1 and action.kind == "interrupt" and action.techniqueId == "char_0010" then
					for _, result in action.results do
						if result.targetId == "e1" and result.interrupt then
							milestones[seed] = 2
						end
					end
				end
			end)
			equal(wins, seeds, "fresh Rift lineup clears Normal Back-Alley Gym")
			for seed = 1, seeds do
				equal(
					milestones[seed],
					3,
					`Rookie charges, Warren staggers, and weakened Body Hook lands (seed {seed})`
				)
			end
		end

		table.remove(lineup, 2)
		local fullHooks: { [number]: boolean } = {}
		local wins = simulate(first.id, 1, rule, seeds, lineup, heroLevels, function(action, seed)
			if action.actor == "e1" and action.techniqueId == "boxer_rookie" and action.kind == "technique" then
				check(action.weakened == nil, "Body Hook stays at full power without a stun")
				fullHooks[seed] = true
			end
		end)
		equal(wins, seeds, "the remaining starters can win without Warren's stun")
		for seed = 1, seeds do
			check(fullHooks[seed] == true, `Body Hook lands on the lineup without Warren (seed {seed})`)
		end
	end
	for _, fixture in
		{
			{
				roster = rootFake.HeroRoster.STARTERS,
				statScales = { 524.0572423363495, 645.6909282826164, 795.5557927370118 },
			},
			{
				roster = { "char_0100", "char_0101", "char_0600", "char_0201", "elder_shen" },
				statScales = { 345.2127377519659, 383.1861389046821, 472.123641744459 },
				-- The legacy faction mix won 47/64 in the lowest power band. Removing it without series compensation won 3/64.
				minimumWins = { 47, 64, 64 },
			},
		}
	do
		local roster = fixture.roster
		local entries, heroLevels = {}, {}
		for _, id in roster do
			table.insert(entries, { heroId = id, level = 100, stars = 5, gear = rootFake.HeroRoster.createGear() })
			heroLevels[id] = 100
		end
		local lineup = LineupBattleSquad.build(roster, BondConfig.computeTeam(entries).heroStats)
		equal(#lineup, 5, "late campaign fixture has five deployed roster heroes")
		for _, act in { 1, 6 } do
			local stage = TowerCampaign.Worlds[7].stages[act]
			for _, tier: ReplayDifficulty in { "hard", "nightmare" } do
				local wins, _, _, timeouts = simulate(
					stage.id,
					1340.557776388548,
					TowerCampaign.ruleForStage(stage),
					24,
					lineup,
					heroLevels,
					nil,
					tier
				)
				check(wins > 0, `{stage.id} has roster squad wins on {tier}`)
				equal(timeouts, 0, `{stage.id} has no timeouts at the sampled roster stats on {tier}`)
			end
		end
		for index, statScale in fixture.statScales do
			print(`Shadow Wave roster: {table.concat(roster, ", ")}`)
			local baselineWins, baselineQuick, baselineIntact, baselineTimeouts =
				simulate("world_sololeveling_6", statScale, nil, 64, lineup, heroLevels)
			local wins, quickWins, intactWins, timeouts, waveWins =
				simulate("world_sololeveling_6", statScale, "solo_shadow_wave", 64, lineup, heroLevels)
			check(wins >= baselineWins - 3, "Shadow Wave preserves late-campaign clear rates")
			if fixture.minimumWins then
				check(wins >= fixture.minimumWins[index], "Series bonds preserve the mixed Shadow Wave clear rates")
			end
			if baselineWins >= 61 then
				check(timeouts <= baselineTimeouts, "Shadow Wave adds no timeout to a reliable lineup")
			end
			if index == 2 then
				check(
					quickWins >= baselineQuick - 6 and intactWins >= baselineIntact - 6,
					"Shadow Wave preserves star bonus rates near the round threshold"
				)
				check(
					wins > 0 and waveWins >= wins / 2,
					"Shadow Wave lands in at least half the wins near the round threshold"
				)
			end
		end
	end
end

-- 2. StorylineService server-authoritative Tower branch -----------------------------------------

do
	local historical = TowerCampaign.sanitize({ clearedStages = { world_boxer_1 = true } })
	equal(TowerCampaign.getBestStars(historical, {}, "world_boxer_1"), 1, "an old clear starts at one star")
	equal(TowerCampaign.getBestStars(historical, {}, "world_boxer_2"), 0, "an uncleared act has no stars")
	equal(TowerCampaign.starsForVictory(8, nil), 2, "missing survivor metadata still permits a valid speed bonus")
	for _, rounds in { 0, -1, 1.5, 0 / 0, math.huge } do
		equal(TowerCampaign.starsForVictory(rounds, false), 1, `invalid short win at {tostring(rounds)} rounds`)
	end
end

do
	local function makeSignal()
		local listeners: { (...any) -> () } = {}
		return {
			Connect = function(_, fn: (...any) -> ())
				table.insert(listeners, fn)
				return { Disconnect = function() end }
			end,
			fire = function(_, ...)
				for _, fn in listeners do
					fn(...)
				end
			end,
		}
	end

	local function makeNode(className: string, name: string, parent: any?): any
		local children: { [string]: any } = {}
		local node: any
		node = {
			ClassName = className,
			Name = name,
			Parent = parent,
			IsA = function(_, c: string)
				return c == className
			end,
			FindFirstChild = function(_, childName: string)
				return children[childName]
			end,
			GetChildren = function()
				local list = {}
				for _, child in children do
					table.insert(list, child)
				end
				return list
			end,
			_children = children,
		}
		if className == "RemoteEvent" then
			local onServer = makeSignal()
			local sent: { { player: any, payload: any } } = {}
			node.OnServerEvent = onServer
			node._sent = sent
			node.FireClient = function(_, plr: any, payload: any)
				table.insert(sent, { player = plr, payload = payload })
			end
		elseif className == "BindableFunction" then
			node.Invoke = function(self, ...)
				return self.OnInvoke(...)
			end
		elseif className == "BindableEvent" then
			local sig = makeSignal()
			node.Event = sig
			node.Fire = function(_, ...)
				sig:fire(...)
			end
		end
		if parent and parent._children then
			parent._children[name] = node
		end
		return node
	end

	local now = 1000
	local fakeReplicated = makeNode("Folder", "ReplicatedStorage")
	fakeReplicated.BattleConfig = BattleConfig
	fakeReplicated.Shared = sharedFake

	local fakeServerStorage = makeNode("Folder", "ServerStorage")
	local arenaBridge = makeNode("Folder", "ArenaBattleBridge", fakeServerStorage)
	local runStoryline = makeNode("BindableFunction", "RunStoryline", arenaBridge)
	local fights: { { stage: number, name: string, count: number, ruleId: string?, stageId: string?, bossHp: number } } =
		{}
	local nextOutcome: string? = "victory"
	local nextRounds = 8
	local nextAlliesAlive: any = false
	local beforeResult: (() -> ())? = nil
	runStoryline.OnInvoke = function(
		_player: any,
		stageNum: number,
		stageName: string,
		enemies: { any },
		boost: any,
		ruleId: string?,
		stageId: string?
	)
		equal(boost, nil, "campaign rule does not occupy the existing stat boost slot")
		table.insert(fights, {
			stage = stageNum,
			name = stageName,
			count = #enemies,
			ruleId = ruleId,
			stageId = stageId,
			bossHp = enemies[1].hp,
		})
		if beforeResult then
			beforeResult()
		end
		return nextOutcome, nextRounds, 917, nextAlliesAlive
	end

	local profiles: { [any]: any } = {}
	local econBridge = makeNode("Folder", "StoryEconomyBridge", fakeServerStorage)
	local granted = { coins = 0, gems = 0, spiritIron = 0, edicts = 0 }
	local grantCoins = makeNode("BindableFunction", "GrantCoins", econBridge)
	local beforeCoinGrant: (() -> ())? = nil
	grantCoins.OnInvoke = function(player: any, amount: number)
		if beforeCoinGrant then
			beforeCoinGrant()
		end
		granted.coins += amount
		profiles[player].coins = (profiles[player].coins or 0) + amount
		return true
	end
	local grantGems = makeNode("BindableFunction", "GrantGems", econBridge)
	grantGems.OnInvoke = function(_player: any, amount: number)
		granted.gems += amount
		return true
	end
	local summonBridge = makeNode("Folder", "SummoningBridge", fakeServerStorage)
	local grantEdicts = makeNode("BindableEvent", "GrantEdicts", summonBridge)
	grantEdicts.Event:Connect(function(_player: any, amount: number)
		granted.edicts += amount
	end)

	local playerAdded = makeSignal()
	local playerRemoving = makeSignal()
	local activePlayers: { any } = {}
	local fakePlayers = {
		PlayerAdded = playerAdded,
		PlayerRemoving = playerRemoving,
		GetPlayers = function()
			return activePlayers
		end,
	}

	local writers: { [string]: (any, any) -> () } = {}
	local fakePlayerData = {
		registerSection = function(name: string, fn: (any, any) -> ())
			writers[name] = fn
		end,
		waitForProfile = function(plr: any)
			return profiles[plr]
		end,
		releaseSection = function(plr: any, name: string)
			writers[name](plr, profiles[plr])
		end,
	}
	local fakeGearService = {
		grantSpiritIron = function(_plr: any, amount: number)
			granted.spiritIron += amount
		end,
	}
	local wins = { bounty = 0, feat = 0, milestone = 0, analytics = 0 }
	local fakeBounty = {
		record = function()
			wins.bounty += 1
		end,
	}
	local fakeAnalytics = {
		record = function()
			wins.analytics += 1
		end,
	}
	local fakeFeats = {
		add = function()
			wins.feat += 1
		end,
		reach = function()
			wins.milestone += 1
		end,
	}

	local fakeScript = {
		Parent = {
			Parent = {
				Bounties = { BountyProgress = fakeBounty },
				CampaignBattleRules = CampaignBattleRules,
				Gear = { GearService = fakeGearService },
				Analytics = { AnalyticsHook = fakeAnalytics },
				Feats = { FeatProgress = fakeFeats },
				Persistence = { PlayerData = fakePlayerData },
			},
		},
	}

	local serviceEnv = makeBaseEnv({
		script = fakeScript,
		os = {
			clock = function()
				return now
			end,
			time = os.time,
		},
		Instance = {
			new = function(className: string)
				local inst = makeNode(className, className)
				return setmetatable(inst, {
					__newindex = function(self, key: string, value: any)
						rawset(self, key, value)
						if key == "Parent" and value and value._children then
							value._children[self.Name] = self
						elseif key == "Name" and self.Parent and self.Parent._children then
							self.Parent._children[value] = self
						end
					end,
				})
			end,
		},
		game = {
			GetService = function(_, name: string)
				if name == "Players" then
					return fakePlayers
				elseif name == "ReplicatedStorage" then
					return fakeReplicated
				elseif name == "ServerStorage" then
					return fakeServerStorage
				elseif name == "HttpService" then
					return {
						JSONDecode = function()
							return nil
						end,
					}
				end
				return {}
			end,
		},
		require = function(target: any)
			return target
		end,
	})

	loadModule(SERVICE_PATH, serviceEnv)

	local remotesFolder = fakeReplicated:FindFirstChild(StorylineRemotes.FOLDER_NAME)
	local actionRemote = remotesFolder:FindFirstChild(StorylineRemotes.ACTION)
	local syncRemote = remotesFolder:FindFirstChild(StorylineRemotes.SYNC)
	local resultRemote = remotesFolder:FindFirstChild(StorylineRemotes.RESULT)
	local Actions = StorylineRemotes.Actions

	local function makePlayer(id: number): any
		local attrs: { [string]: any } = {}
		return {
			UserId = id,
			Name = `Tester{id}`,
			Parent = fakePlayers,
			GetAttribute = function(_, key: string)
				return attrs[key]
			end,
			SetAttribute = function(_, key: string, value: any)
				attrs[key] = value
			end,
			_attrs = attrs,
		}
	end

	local function send(plr: any, action: string, arg1: any?, arg2: any?, ...: any)
		now += 2
		actionRemote.OnServerEvent:fire(plr, action, arg1, arg2, ...)
	end

	local plr = makePlayer(42)
	profiles[plr] = {
		storyline = StorylineConfig.createDefault(),
		towerCampaign = TowerCampaign.createDefault(),
	}
	table.insert(activePlayers, plr)
	playerAdded:fire(plr)

	local firstSync = syncRemote._sent[#syncRemote._sent].payload
	check(firstSync ~= nil and firstSync.towerCampaign ~= nil, "initial sync includes towerCampaign")
	equal(firstSync.towerSupportsRequestId, true, "initial sync advertises Tower result correlation")
	equal(next(firstSync.towerCampaignDifficultyStars.hard), nil, "initial sync offers Hard without fabricated scores")
	equal(next(firstSync.towerCampaignDifficultyStars.nightmare), nil, "initial sync offers Nightmare without scores")
	equal(next(firstSync.towerCampaignDifficulties.hard), nil, "initial Hard playheads are empty")
	equal(next(firstSync.towerCampaignDifficulties.nightmare), nil, "initial Nightmare playheads are empty")
	equal(firstSync.highestStage, 0, "fresh player starts at legacy stage 0")
	local clearedThrough = TowerCampaign.CLEARED_THROUGH_ATTRIBUTE
	equal(plr:GetAttribute(clearedThrough), 0, "fresh join publishes zero contiguous Normal progress")

	-- Invalid / locked requests are rejected without running combat.
	send(plr, Actions.ChallengeTower, "unknown_world", "world_boxer_1")
	send(plr, Actions.ChallengeTower, "world_boxer", "unknown_stage")
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_2")
	send(plr, Actions.ChallengeTower, "world_lookism", "world_boxer_1")
	send(plr, Actions.ChallengeTower, "world_lookism", "world_lookism_1")
	send(plr, Actions.ChallengeTowerDifficulty, "world_boxer", "world_boxer_1", 1, "hard")
	send(plr, Actions.ChallengeTowerDifficulty, "world_boxer", "world_boxer_1", 1, "nightmare")
	equal(#fights, 0, "invalid and locked World challenges do not run combat")
	local maxRequestId = StorylineRemotes.MAX_TOWER_REQUEST_ID
	for _, invalidId in { "1", true, {}, 0, -1, 1.5, maxRequestId + 1, math.huge, 0 / 0 } do
		send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1", invalidId)
		equal(#fights, 0, `malformed Tower request ID {invalidId} does not run combat`)
	end

	-- Defeat on W1 Act 1 grants no rewards and does not unlock Act 2.
	nextOutcome = "defeat"
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1", maxRequestId)
	equal(#fights, 1, "W1 Act 1 defeat ran through ArenaBattleBridge.RunStoryline")
	equal(fights[1].ruleId, "boxer_ring_tempo", "W1 Act 1 selects Ring Tempo on the server")
	local defeatRes = resultRemote._sent[#resultRemote._sent].payload
	equal(defeatRes.campaign, "tower", "defeat result tags campaign=tower")
	equal(defeatRes.outcome, "defeat", "defeat outcome")
	equal(defeatRes.firstClear, false, "defeat is not firstClear")
	equal(defeatRes.towerRewards, nil, "defeat grants no rewards")
	equal(defeatRes.towerAttemptStars, nil, "defeat grants no score")
	equal(defeatRes.towerRequestId, maxRequestId, "defeat echoes the upper-bound request ID")
	equal(granted.coins + granted.gems + granted.spiritIron + granted.edicts, 0, "defeat grants no currencies")

	-- First clear of W1 Act 1 grants Gems + Edicts + Coins + Spirit Iron; legacy stage untouched.
	nextOutcome = "victory"
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1")
	local s1 = TowerCampaign.getStage("world_boxer_1")
	local winRes = resultRemote._sent[#resultRemote._sent].payload
	equal(winRes.firstClear, true, "W1 Act 1 win is firstClear")
	equal(winRes.towerAttemptStars, 2, "eight rounds earns the speed bonus with a casualty")
	equal(winRes.towerRequestId, nil, "a challenge from an older client omits the request ID")
	equal(granted.gems, s1.firstClearRewards.gems, "W1 Act 1 first clear grants Gems")
	equal(granted.coins, s1.firstClearRewards.coins, "W1 Act 1 first clear grants Coins")
	equal(granted.spiritIron, 0, "W1 Act 1 first clear grants no retired Spirit Iron")
	equal(granted.edicts, s1.firstClearRewards.edicts, "W1 Act 1 first clear grants Edicts")
	equal(plr._attrs[StorylineConfig.STAGE_ATTRIBUTE], 0, "World clear does not mutate legacy StorylineStage attribute")

	-- Re-clear of W1 Act 1 grants reduced Coins & Spirit Iron ONLY (strictly 0 Gems, 0 Edicts).
	local gemsBeforeReplay = granted.gems
	local edictsBeforeReplay = granted.edicts
	local coinsBeforeReplay = granted.coins
	local ironBeforeReplay = granted.spiritIron
	nextRounds, nextAlliesAlive = 9, true
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1", 1)
	local replayRes = resultRemote._sent[#resultRemote._sent].payload
	equal(replayRes.firstClear, false, "W1 Act 1 re-clear is not firstClear")
	equal(replayRes.towerRequestId, 1, "replay echoes its own request ID")
	equal(replayRes.towerAttemptStars, 2, "nine rounds with all allies alive earns just the survival bonus")
	equal(
		syncRemote._sent[#syncRemote._sent].payload.towerCampaignBestStars.world_boxer_1,
		2,
		"bonuses from separate wins do not combine"
	)
	equal(granted.gems, gemsBeforeReplay, "re-clear grants 0 Gems")
	equal(granted.edicts, edictsBeforeReplay, "re-clear grants 0 Edicts")
	equal(granted.coins - coinsBeforeReplay, s1.reclearRewards.coins, "re-clear grants reduced Coins")
	equal(granted.spiritIron - ironBeforeReplay, 0, "re-clear grants no retired Spirit Iron")

	nextRounds = 8
	beforeResult = function()
		beforeResult = nil
		local attempts = #fights
		send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1")
		equal(#fights, attempts, "an in-flight Tower battle blocks another attempt after the cooldown")
	end
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1")
	beforeResult = nil
	equal(
		resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars,
		3,
		"a replay can improve the best to three stars"
	)

	nextRounds, nextAlliesAlive = 9, "truthy"
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1", 3, true)
	equal(
		resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars,
		1,
		"malformed bridge and client metadata cannot add a bonus"
	)
	equal(
		syncRemote._sent[#syncRemote._sent].payload.towerCampaignBestStars.world_boxer_1,
		3,
		"a slower replay cannot lower the best"
	)
	nextOutcome, nextRounds, nextAlliesAlive = "timeout", 1, true
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1", 4)
	local timeout = resultRemote._sent[#resultRemote._sent].payload
	equal(timeout.outcome, "timeout", "timeout is reported")
	equal(timeout.towerRequestId, 4, "timeout echoes its request ID")
	equal(timeout.towerAttemptStars, nil, "timeout grants no score")
	local beforeAbandoned = #resultRemote._sent
	nextOutcome = "interrupted"
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1")
	nextOutcome = nil
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1")
	equal(#resultRemote._sent, beforeAbandoned, "interrupted and abandoned battles send no Tower result")
	nextOutcome, nextRounds = "victory", 8

	-- Clear W1 Acts 2..6 (unlocks W2 Act 1, grants +3 boxer_tape on Act 6 first clear), then farm Act 6 (+1 boxer_tape, 0 Gems).
	for act = 2, 6 do
		local attempts = #fights
		send(plr, Actions.ChallengeTowerDifficulty, "world_boxer", "world_boxer_1", 5, "hard")
		equal(#fights, attempts, `Normal Act {act - 1} leaves Hard locked`)
		send(plr, Actions.ChallengeTower, "world_boxer", `world_boxer_{act}`)
		equal(fights[#fights].ruleId, "boxer_ring_tempo", `W1 Act {act} selects Ring Tempo`)
	end
	local gemsAfterW1 = granted.gems
	beforeCoinGrant = function()
		beforeCoinGrant = nil
		local attempts = #fights
		send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_6")
		equal(#fights, attempts, "Tower reward settlement blocks another attempt after the cooldown")
		local duringSettlement: any = {}
		writers.storyline(plr, duringSettlement)
		equal(duringSettlement.towerCampaignBestStars.world_boxer_6, 3, "score is saved before the external grant")
		equal(
			duringSettlement.towerCampaign.awakeningMaterials.boxer_tape,
			4,
			"replay material is saved with its score"
		)
	end
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_6")
	beforeCoinGrant = nil
	equal(fights[#fights].ruleId, "boxer_ring_tempo", "Act 6 replay selects Ring Tempo")
	equal(granted.gems, gemsAfterW1, "Act 6 re-clear grants 0 Gems")

	-- Crew Tag-In is server-selected on a defeat, retry, and replay.
	local fightsBeforeW2 = #fights
	nextOutcome = "defeat"
	send(plr, Actions.ChallengeTower, "world_lookism", "world_lookism_1")
	equal(#fights, fightsBeforeW2 + 1, "World 2 Act 1 unlocked after World 1 Act 6")
	equal(fights[#fights].ruleId, "lookism_crew_tag_in", "Lookism defeat uses Crew Tag-In")
	equal(plr:GetAttribute(clearedThrough), 6, "a defeat does not advance Normal progress")
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, nil, "Lookism defeat awards no stars")
	equal(resultRemote._sent[#resultRemote._sent].payload.towerRewards, nil, "Lookism defeat grants no rewards")
	send(plr, Actions.ChallengeTower, "world_lookism", "world_lookism_2")
	equal(#fights, fightsBeforeW2 + 1, "Lookism defeat leaves the next act locked")

	nextOutcome, nextRounds, nextAlliesAlive = "victory", 8, true
	for act = 1, 6 do
		if act == 6 then
			equal(plr:GetAttribute(clearedThrough), 11, "Lookism Act 5 leaves the entry milestone locked")
			nextOutcome = "interrupted"
			send(plr, Actions.ChallengeTower, "world_lookism", "world_lookism_6")
			equal(plr:GetAttribute(clearedThrough), 11, "interrupted Lookism boss does not advance Normal progress")
			nextOutcome = "victory"
		end
		local count = #fights
		send(plr, Actions.ChallengeTower, "world_lookism", `world_lookism_{act}`)
		equal(#fights, count + 1, `Lookism Act {act} reaches the arena`)
		equal(fights[#fights].ruleId, "lookism_crew_tag_in", `Lookism Act {act} selects Crew Tag-In`)
	end
	equal(plr:GetAttribute(clearedThrough), 12, "Lookism Act 6 victory publishes the Manhwa unlock milestone")
	equal(plr:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE), 0, "Manhwa progress never writes the legacy stage")
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, 3, "Lookism clear awards the earned stars")
	nextRounds, nextAlliesAlive = 9, false
	local gemsBeforeW2Replay = granted.gems
	send(plr, Actions.ChallengeTower, "world_lookism", "world_lookism_6")
	equal(fights[#fights].ruleId, "lookism_crew_tag_in", "Lookism replay selects Crew Tag-In")
	equal(plr:GetAttribute(clearedThrough), 12, "Normal replay does not increment the progression milestone")
	equal(
		resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars,
		1,
		"Lookism replay tracks the actual result"
	)
	equal(granted.gems, gemsBeforeW2Replay, "Lookism replay grants no Gems")

	local saved: any = {
		storyline = StorylineConfig.createDefault(),
		towerCampaign = TowerCampaign.createDefault(),
	}
	writers.storyline(plr, saved)
	equal(saved.storyline.highestStage, 0, "writeProfile keeps legacy storyline at 0")
	equal(saved.towerCampaign.clearedStages.world_boxer_6, true, "writeProfile saves W1 Act 6 clear")
	equal(saved.towerCampaign.clearedStages.world_lookism_1, true, "writeProfile saves W2 Act 1 clear")
	equal(saved.towerCampaignBestStars.world_lookism_6, 3, "weaker Lookism replay preserves the best score")
	equal(
		saved.towerCampaign.awakeningMaterials.boxer_tape,
		4,
		"writeProfile saves 3 first-clear + 1 re-clear boxer_tape"
	)
	equal(saved.towerCampaignBestStars.world_boxer_1, 3, "writeProfile saves the best replay score")

	do
		local boxer = TowerCampaign.Worlds[1]
		local lookism = TowerCampaign.Worlds[2]
		local act1 = boxer.stages[1]
		local boss = boxer.stages[6]
		local function challenge(stage, tier, requestId)
			send(plr, Actions.ChallengeTowerDifficulty, stage.worldId, stage.id, requestId, tier)
		end

		local beforeDifficulty = #fights
		for _, badTier in { false, {}, 1, "normal", "Hard", "", 0 / 0 } do
			challenge(act1, badTier, 10)
		end
		challenge(act1, nil, 10)
		challenge(act1, "hard", "10")
		challenge(boxer.stages[2], "hard", 10)
		challenge(act1, "nightmare", 10)
		challenge(TowerCampaign.Worlds[3].stages[1], "hard", 10)
		send(plr, Actions.ChallengeTowerDifficulty, lookism.id, act1.id, 10, "hard")
		equal(#fights, beforeDifficulty, "invalid, locked, wrong-world and out-of-sequence requests never fight")

		local coinsBeforeLoss = granted.coins
		local winsBeforeLoss = wins.feat
		for _, loss in { "defeat", "timeout", "abandoned" } do
			nextOutcome = loss
			local count = #resultRemote._sent
			challenge(act1, "hard", 11)
			if loss == "abandoned" then
				equal(#resultRemote._sent, count, "abandonment sends no result")
			else
				local result = resultRemote._sent[count + 1].payload
				equal(result.outcome, loss, "Hard reports the actual outcome")
				equal(result.towerDifficulty, "hard", "Hard loss echoes the tier")
				equal(result.towerRequestId, 11, "Hard loss echoes the request ID")
				equal(result.towerRewards, nil, "Hard loss pays nothing")
				equal(result.towerTierFirstClear, nil, "Hard loss has no tier first clear")
				equal(result.towerAttemptStars, nil, "Hard loss has no score")
			end
			local attempts = #fights
			challenge(boxer.stages[2], "hard", 12)
			equal(#fights, attempts, "a loss leaves Act 2 locked")
		end
		equal(granted.coins, coinsBeforeLoss, "losing attempts grant no Coins")
		equal(wins.feat, winsBeforeLoss, "losing attempts do not count as wins")

		local startingGrants = table.clone(granted)
		local startingWins = table.clone(wins)
		local expectedCoins, victories = 0, 0
		local function checkVictory(stage, difficulty, requestId, first)
			local coinsBefore = granted.coins
			local attempts = #fights
			challenge(stage, difficulty, requestId)
			equal(#fights, attempts + 1, "the unlocked act reaches combat exactly once")
			local fight = fights[#fights]
			local result = resultRemote._sent[#resultRemote._sent].payload
			equal(fight.ruleId, TowerCampaign.ruleForStage(stage), "higher tier keeps the Normal world rule")
			equal(fight.stageId, stage.id, "higher tier passes the stage ID for the matching-series perk")
			equal(fight.bossHp, TowerCampaign.buildEnemyTemplates(stage.id, difficulty)[1].hp, "scaled boss HP")
			local label = TowerCampaign.ReplayDifficultyNames[difficulty]
			local world = TowerCampaign.getWorld(stage.worldId)
			equal(
				fight.name,
				`{world.code} Act {stage.actNumber} · {stage.name} · {label}`,
				"arena name keeps its world prefix"
			)
			equal(result.campaign, "tower", "higher-tier result uses the Tower campaign")
			equal(result.worldId, stage.worldId, "higher-tier result echoes the world")
			equal(result.stageId, stage.id, "higher-tier result echoes the act")
			equal(result.towerDifficulty, difficulty, "higher-tier result echoes the tier")
			equal(result.towerRequestId, requestId, "higher-tier result echoes the request ID")
			equal(result.firstClear, false, "firstClear is reserved for Normal")
			equal(result.hard, false, "legacy Hard result flag is separate")
			equal(result.towerTierFirstClear, if first then true else nil, "tier first clear is reported once")
			if first then
				local payout = stage.reclearRewards.coins * (if difficulty == "hard" then 1 else 2)
				local rewards = result.towerRewards
				equal(rewards.coins, payout, "first-clear result reports the Coins granted")
				equal(rewards.gems + rewards.edicts + rewards.awakeningMaterialAmount, 0, "result has only Coins")
				equal(rewards.awakeningMaterialId, nil, "higher tiers do not award a material")
				equal(granted.coins - coinsBefore, payout, "the wallet receives the tier's first-clear Coins once")
				expectedCoins += payout
			else
				equal(result.towerRewards, nil, "tier replay has no reward payload")
				equal(granted.coins, coinsBefore, "tier replay grants no Coins")
			end
			victories += 1
			return result
		end

		nextOutcome, nextRounds, nextAlliesAlive = "victory", 8, true
		checkVictory(lookism.stages[1], "hard", 13, true)
		local tiers = syncRemote._sent[#syncRemote._sent].payload.towerCampaignDifficulties
		equal(tiers.hard[lookism.id], 1, "Hard Lookism advances independently")
		equal(tiers.hard[boxer.id], nil, "Hard Lookism does not require Hard Boxer")
		beforeResult = function()
			beforeResult = nil
			local attempts = #fights
			challenge(act1, "hard", 99)
			send(plr, Actions.ChallengeTower, boxer.id, act1.id)
			send(plr, Actions.Challenge, 1)
			equal(#fights, attempts, "an in-flight tier attempt blocks tier, Normal, and legacy combat")
		end
		beforeCoinGrant = function()
			beforeCoinGrant = nil
			local attempts = #fights
			challenge(boxer.stages[2], "hard", 99)
			equal(#fights, attempts, "the next act stays blocked while the previous reward is settling")
			local duringSettlement = {}
			writers.storyline(plr, duringSettlement)
			equal(
				duringSettlement.towerCampaignDifficulties.hard[boxer.id],
				1,
				"playhead is committed before the grant"
			)
		end

		for _, stage in boxer.stages do
			local attempts = #fights
			challenge(act1, "nightmare", 14)
			equal(#fights, attempts, "Nightmare stays locked until Hard Act 6")
			checkVictory(stage, "hard", 15, true)
			checkVictory(stage, "hard", 16, false)
		end
		local beforeNightmare = #fights
		challenge(boxer.stages[2], "nightmare", 17)
		challenge(lookism.stages[1], "nightmare", 18)
		equal(#fights, beforeNightmare, "Hard Act 6 unlocks only Nightmare Act 1 of its own world")
		nextRounds, nextAlliesAlive = 9, false
		for _, stage in boxer.stages do
			checkVictory(stage, "nightmare", 19, true)
			checkVictory(stage, "nightmare", 20, false)
		end
		equal(granted.coins - startingGrants.coins, expectedCoins, "only eligible first victories pay Coins")
		equal(granted.gems, startingGrants.gems, "higher tiers grant no Gems")
		equal(granted.edicts, startingGrants.edicts, "higher tiers grant no Edicts")
		equal(wins.bounty - startingWins.bounty, victories, "each tier victory counts once for bounties")
		equal(wins.feat - startingWins.feat, victories, "each tier victory counts once for feats")
		equal(wins.milestone, startingWins.milestone, "higher tiers grant no new feat milestones")
		equal(wins.analytics, startingWins.analytics, "higher tiers emit no legacy analytics")
		checkVictory(boss, "hard", 21, false)
		local difficultySync = syncRemote._sent[#syncRemote._sent].payload
		equal(difficultySync.towerCampaignDifficultyStars.hard[boss.id], 3, "weaker Hard win cannot reduce best")
		equal(difficultySync.towerCampaignDifficultyStars.nightmare[boss.id], 1, "Hard cannot change Nightmare best")
		equal(difficultySync.towerCampaignDifficulties.hard[boxer.id], 6, "Hard clears all six acts")
		equal(difficultySync.towerCampaignDifficulties.nightmare[boxer.id], 6, "Nightmare clears all six acts")
		equal(difficultySync.towerCampaign.awakeningMaterials.boxer_tape, 4, "tiers add no Act 6 materials")
		equal(
			difficultySync.towerCampaignBestStars[boss.id],
			saved.towerCampaignBestStars[boss.id],
			"Normal best stays intact"
		)
		equal(plr:GetAttribute(clearedThrough), 12, "tier victories do not advance Normal progression")
		for _, stage in TowerCampaign.Stages do
			equal(
				difficultySync.towerCampaign.clearedStages[stage.id],
				saved.towerCampaign.clearedStages[stage.id],
				"Normal clear flags stay intact"
			)
		end
		writers.storyline(plr, saved)
		equal(saved.towerCampaignDifficulties.hard[boxer.id], 6, "writer exports the Hard playhead")
		equal(saved.towerCampaignDifficulties.nightmare[boxer.id], 6, "writer exports the Nightmare playhead")
		equal(saved.towerCampaignDifficultyStars.hard[boss.id], 3, "writer exports the Hard score")
		equal(saved.towerCampaignDifficultyStars.nightmare[boss.id], 1, "writer exports the Nightmare score")
	end

	local beforeUnOrdinary = #fights
	send(plr, Actions.ChallengeTower, "world_lookism", "world_unordinary_1")
	send(plr, Actions.ChallengeTower, "world_unordinary", "world_unordinary_2")
	equal(#fights, beforeUnOrdinary, "wrong-world and locked unOrdinary challenges never reach the bridge")
	nextOutcome = "defeat"
	send(plr, Actions.ChallengeTower, "world_unordinary", "world_unordinary_1")
	equal(#fights, beforeUnOrdinary + 1, "unOrdinary unlocks after Lookism Act 6")
	equal(fights[#fights].ruleId, "unordinary_ability_surge", "unOrdinary defeat uses Ability Surge")
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, nil, "unOrdinary defeat awards no stars")
	nextOutcome, nextRounds, nextAlliesAlive = "victory", 8, true
	for act = 1, 6 do
		local count = #fights
		send(plr, Actions.ChallengeTower, "world_unordinary", `world_unordinary_{act}`)
		equal(#fights, count + 1, `unOrdinary Act {act} reaches the arena`)
		equal(fights[#fights].ruleId, "unordinary_ability_surge", `unOrdinary Act {act} selects Ability Surge`)
	end
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, 3, "unOrdinary clear awards earned stars")
	nextRounds, nextAlliesAlive = 9, false
	send(plr, Actions.ChallengeTower, "world_unordinary", "world_unordinary_6")
	equal(fights[#fights].ruleId, "unordinary_ability_surge", "unOrdinary replay selects Ability Surge")
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, 1, "unOrdinary replay tracks the result")
	equal(
		syncRemote._sent[#syncRemote._sent].payload.towerCampaignBestStars.world_unordinary_6,
		3,
		"weaker unOrdinary replay preserves the best score"
	)
	local beforeEleceed = #fights
	send(plr, Actions.ChallengeTower, "world_eleceed", "world_eleceed_2")
	equal(#fights, beforeEleceed, "a locked Eleceed act never reaches the arena")
	nextOutcome = "defeat"
	send(plr, Actions.ChallengeTower, "world_eleceed", "world_eleceed_1")
	equal(#fights, beforeEleceed + 1, "Eleceed unlocks after unOrdinary Act 6")
	equal(fights[#fights].ruleId, "eleceed_lightning_step", "Eleceed defeat uses Lightning Step")
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, nil, "Eleceed defeat awards no stars")
	nextOutcome, nextRounds, nextAlliesAlive = "victory", 8, true
	for act = 1, 6 do
		local count = #fights
		send(plr, Actions.ChallengeTower, "world_eleceed", `world_eleceed_{act}`)
		equal(#fights, count + 1, `Eleceed Act {act} reaches the arena`)
		equal(fights[#fights].ruleId, "eleceed_lightning_step", `Eleceed Act {act} selects Lightning Step`)
	end
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, 3, "Eleceed clear awards earned stars")
	nextRounds, nextAlliesAlive = 9, false
	send(plr, Actions.ChallengeTower, "world_eleceed", "world_eleceed_6")
	equal(fights[#fights].ruleId, "eleceed_lightning_step", "Eleceed replay selects Lightning Step")
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, 1, "Eleceed replay tracks the result")
	equal(
		syncRemote._sent[#syncRemote._sent].payload.towerCampaignBestStars.world_eleceed_6,
		3,
		"weaker Eleceed replay preserves the best score"
	)

	local beforeTBATE = #fights
	send(plr, Actions.ChallengeTower, "world_tbate", "world_tbate_2")
	equal(#fights, beforeTBATE, "a locked TBATE act never reaches the arena")
	nextOutcome = "defeat"
	send(plr, Actions.ChallengeTower, "world_tbate", "world_tbate_1")
	equal(#fights, beforeTBATE + 1, "TBATE unlocks after Eleceed Act 6")
	equal(fights[#fights].ruleId, "tbate_aether_lattice", "TBATE defeat uses Aether Lattice")
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, nil, "TBATE defeat awards no stars")
	nextOutcome, nextRounds, nextAlliesAlive = "victory", 8, true
	for act = 1, 6 do
		local count = #fights
		send(plr, Actions.ChallengeTower, "world_tbate", `world_tbate_{act}`)
		equal(#fights, count + 1, `TBATE Act {act} reaches the arena`)
		equal(fights[#fights].ruleId, "tbate_aether_lattice", `TBATE Act {act} selects Aether Lattice`)
	end
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, 3, "TBATE clear awards earned stars")
	nextRounds, nextAlliesAlive = 9, false
	send(plr, Actions.ChallengeTower, "world_tbate", "world_tbate_6")
	equal(fights[#fights].ruleId, "tbate_aether_lattice", "TBATE replay selects Aether Lattice")
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, 1, "TBATE replay tracks the result")
	equal(
		syncRemote._sent[#syncRemote._sent].payload.towerCampaignBestStars.world_tbate_6,
		3,
		"weaker TBATE replay preserves the best score"
	)

	local beforeORV = #fights
	send(plr, Actions.ChallengeTower, "world_orv", "world_orv_2")
	equal(#fights, beforeORV, "a locked ORV act never reaches the arena")
	nextOutcome = "defeat"
	send(plr, Actions.ChallengeTower, "world_orv", "world_orv_1")
	equal(#fights, beforeORV + 1, "ORV unlocks after TBATE Act 6")
	equal(fights[#fights].ruleId, "orv_scenario_directive", "ORV defeat uses Scenario Directive")
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, nil, "ORV defeat awards no stars")
	nextOutcome, nextRounds, nextAlliesAlive = "victory", 8, true
	for act = 1, 6 do
		local count = #fights
		send(plr, Actions.ChallengeTower, "world_orv", `world_orv_{act}`)
		equal(#fights, count + 1, `ORV Act {act} reaches the arena`)
		equal(fights[#fights].ruleId, "orv_scenario_directive", `ORV Act {act} selects Scenario Directive`)
	end
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, 3, "ORV clear awards earned stars")
	nextRounds, nextAlliesAlive = 9, false
	send(plr, Actions.ChallengeTower, "world_orv", "world_orv_6")
	equal(fights[#fights].ruleId, "orv_scenario_directive", "ORV replay selects Scenario Directive")
	equal(resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars, 1, "ORV replay tracks the result")
	equal(
		syncRemote._sent[#syncRemote._sent].payload.towerCampaignBestStars.world_orv_6,
		3,
		"weaker ORV replay preserves the best score"
	)

	local fightsBeforeLegacy = #fights
	send(plr, Actions.Challenge, 1)
	equal(#fights, fightsBeforeLegacy + 1, "legacy Act 1 uses the same arena bridge")
	equal(fights[#fights].ruleId, nil, "legacy Act 1 does not select Ring Tempo")
	equal(
		resultRemote._sent[#resultRemote._sent].payload.towerAttemptStars,
		nil,
		"legacy victories have no Tower score"
	)

	local reconnected = makePlayer(plr.UserId)
	beforeResult = function()
		playerRemoving:fire(plr)
		plr.Parent = nil
		profiles[reconnected] = profiles[plr]
		playerAdded:fire(reconnected)
	end
	local resultsBeforeDisconnect = #resultRemote._sent
	local coinsBeforeDisconnect = granted.coins
	local walletBeforeDisconnect = profiles[plr].coins
	send(plr, Actions.ChallengeTowerDifficulty, "world_lookism", "world_lookism_2", 25, "hard")
	beforeResult = nil
	equal(#resultRemote._sent, resultsBeforeDisconnect, "late completion does not send a result after disconnect")
	equal(granted.coins, coinsBeforeDisconnect, "late completion does not grant tier first-clear Coins")
	equal(
		syncRemote._sent[#syncRemote._sent].payload.towerCampaignBestStars.world_boxer_1,
		3,
		"reconnect restores the saved best"
	)
	local afterReconnect = syncRemote._sent[#syncRemote._sent].payload.towerCampaignDifficultyStars
	local reconnectTiers = syncRemote._sent[#syncRemote._sent].payload.towerCampaignDifficulties
	equal(reconnectTiers.hard.world_boxer, 6, "reconnect restores Hard progress")
	equal(reconnectTiers.nightmare.world_boxer, 6, "reconnect restores Nightmare progress")
	equal(reconnectTiers.hard.world_lookism, 1, "reconnect restores the settled clear and discards the late victory")
	equal(profiles[reconnected].coins, walletBeforeDisconnect, "wallet retains its settled Coins after reconnect")
	equal(afterReconnect.hard.world_boxer_6, 3, "reconnect restores the Hard best")
	equal(afterReconnect.nightmare.world_boxer_6, 1, "reconnect restores the Nightmare best")
	equal(reconnected:GetAttribute(clearedThrough), 36, "reconnect restores the saved contiguous Normal progress")
	send(reconnected, Actions.ChallengeTowerDifficulty, "world_lookism", "world_lookism_1", 26, "hard")
	local replayAfterReconnect = resultRemote._sent[#resultRemote._sent].payload
	equal(replayAfterReconnect.towerTierFirstClear, nil, "reconnect agrees with the previously settled clear")
	equal(replayAfterReconnect.towerRewards, nil, "reconnect cannot claim first-clear Coins again")
	equal(profiles[reconnected].coins, walletBeforeDisconnect, "replaying after reconnect adds no Coins")

	local soloPlayer = makePlayer(84)
	local soloProgress = TowerCampaign.createDefault()
	for _, stage in TowerCampaign.Stages do
		if stage.id == "world_sololeveling_5" then
			break
		end
		soloProgress.clearedStages[stage.id] = true
	end
	profiles[soloPlayer] = {
		storyline = StorylineConfig.createDefault(),
		towerCampaign = soloProgress,
		towerCampaignDifficultyStars = {
			hard = { world_sololeveling_1 = 3 },
			nightmare = { world_sololeveling_1 = 2 },
		},
	}
	table.insert(activePlayers, soloPlayer)
	playerAdded:fire(soloPlayer)
	local beforeSolo = #fights
	send(soloPlayer, Actions.ChallengeTower, "world_sololeveling", "world_sololeveling_6")
	send(soloPlayer, Actions.ChallengeTowerDifficulty, "world_sololeveling", "world_sololeveling_1", 41, "hard")
	equal(#fights, beforeSolo, "locked Solo Leveling Act 6 never reaches the bridge")
	nextOutcome, nextRounds, nextAlliesAlive = "victory", 8, true
	send(soloPlayer, Actions.ChallengeTower, "world_sololeveling", "world_sololeveling_5")
	equal(fights[#fights].ruleId, nil, "Solo Leveling Act 5 has no Shadow Wave")
	send(soloPlayer, Actions.ChallengeTower, "world_sololeveling", "world_sololeveling_6")
	equal(fights[#fights].ruleId, "solo_shadow_wave", "Solo Leveling Act 6 selects Shadow Wave")
	local firstSolo = resultRemote._sent[#resultRemote._sent].payload
	equal(firstSolo.towerAttemptStars, 3, "Shadow Wave clear preserves the arena survival return")
	equal(firstSolo.towerRewards.awakeningMaterialAmount, 3, "Shadow Wave preserves the first-clear material grant")
	local soloGems = granted.gems
	nextRounds, nextAlliesAlive = 9, false
	send(soloPlayer, Actions.ChallengeTower, "world_sololeveling", "world_sololeveling_6")
	equal(fights[#fights].ruleId, "solo_shadow_wave", "Solo Leveling Act 6 replay selects Shadow Wave")
	local replaySolo = resultRemote._sent[#resultRemote._sent].payload
	equal(replaySolo.towerAttemptStars, 1, "Shadow Wave replay tracks the actual terminal result")
	equal(replaySolo.towerRewards.awakeningMaterialAmount, 1, "Shadow Wave preserves the replay material grant")
	equal(granted.gems, soloGems, "Shadow Wave replay grants no Gems")
	equal(
		syncRemote._sent[#syncRemote._sent].payload.towerCampaignBestStars.world_sololeveling_6,
		3,
		"weaker Shadow Wave replay preserves the best score"
	)
	local attemptsBeforeTiers = #fights
	send(soloPlayer, Actions.ChallengeTowerDifficulty, "world_sololeveling", "world_sololeveling_2", 42, "hard")
	send(soloPlayer, Actions.ChallengeTowerDifficulty, "world_sololeveling", "world_sololeveling_1", 42, "nightmare")
	equal(#fights, attemptsBeforeTiers, "saved difficulty stars cannot unlock acts or tiers")
	for _, difficulty in { "hard", "nightmare" } do
		for _, stage in TowerCampaign.Worlds[7].stages do
			send(soloPlayer, Actions.ChallengeTowerDifficulty, stage.worldId, stage.id, 42, difficulty)
			local result = resultRemote._sent[#resultRemote._sent].payload
			equal(result.stageId, stage.id, "tier result matches the requested act")
			equal(result.towerTierFirstClear, true, "stored stars cannot claim first-clear rewards")
		end
		equal(fights[#fights].ruleId, "solo_shadow_wave", `{difficulty} retains Shadow Wave`)
		equal(fights[#fights].stageId, "world_sololeveling_6", `{difficulty} retains the perk's stage ID`)
		equal(resultRemote._sent[#resultRemote._sent].payload.towerDifficulty, difficulty, `{difficulty} Echo`)
	end
	for act = 1, 4 do
		local previousCount = #fights
		send(soloPlayer, Actions.ChallengeTower, "world_sololeveling", `world_sololeveling_{act}`)
		equal(#fights, previousCount + 1, `Solo Leveling Act {act} reaches the arena`)
		equal(fights[#fights].ruleId, nil, `Solo Leveling Act {act} has no Shadow Wave`)
	end

	local normalPlayer = makePlayer(96)
	profiles[normalPlayer] = { storyline = { highestStage = 10 }, towerCampaign = TowerCampaign.createDefault() }
	playerAdded:fire(normalPlayer)
	nextOutcome = "victory"
	for _, stage in TowerCampaign.Stages do
		for _, firstClear in { true, false } do
			local before = table.clone(granted)
			send(normalPlayer, Actions.ChallengeTower, stage.worldId, stage.id)
			local result = resultRemote._sent[#resultRemote._sent].payload
			local rewards = if firstClear then stage.firstClearRewards else stage.reclearRewards
			equal(result.stageId, stage.id, "existing ChallengeTower callers reach every Normal act")
			equal(result.firstClear, firstClear, "Normal first-clear flag remains compatible")
			equal(result.towerTierFirstClear, nil, "Normal uses only its original flag")
			equal(result.towerRewards.coins, rewards.coins, "Normal result reports the original Coins")
			equal(granted.coins - before.coins, rewards.coins, "Normal grants the original Coins")
			equal(granted.gems - before.gems, rewards.gems, "Normal grants the original Gems")
			equal(granted.edicts - before.edicts, rewards.edicts, "Normal grants the original Edicts")
			equal(
				result.towerRewards.awakeningMaterialId,
				rewards.awakeningMaterialId,
				"Normal material ID is canonical"
			)
			equal(
				result.towerRewards.awakeningMaterialAmount,
				rewards.awakeningMaterialAmount,
				"Normal material payout"
			)
		end
	end
	local normalSync = syncRemote._sent[#syncRemote._sent].payload
	for _, world in TowerCampaign.Worlds do
		equal(normalSync.towerCampaign.awakeningMaterials[world.awakeningMaterial.id], 4, "Act 6 grants three plus one")
	end
	local beforeLegacyHard = table.clone(granted)
	send(normalPlayer, Actions.ChallengeHard, 1)
	local legacyHard = resultRemote._sent[#resultRemote._sent].payload
	equal(legacyHard.hard, true, "legacy Hard uses the original result flag")
	equal(legacyHard.towerDifficulty, nil, "legacy Hard has no Manhwa tier")
	equal(syncRemote._sent[#syncRemote._sent].payload.hardStage, 1, "legacy Hard uses its own playhead")
	local hardRewards = StorylineConfig.hardRewards(1)
	equal(granted.gems - beforeLegacyHard.gems, hardRewards.gems, "legacy Hard pays its original Gems")
	equal(granted.edicts - beforeLegacyHard.edicts, hardRewards.edicts, "legacy Hard pays its original Edicts")
end

for _, stage in TowerCampaign.Stages do
	local normal = TowerCampaign.buildEnemyTemplates(stage.id)
	local hard = TowerCampaign.buildEnemyTemplates(stage.id, "hard")
	local nightmare = TowerCampaign.buildEnemyTemplates(stage.id, "nightmare")
	equal(#hard, #normal, `{stage.id} Hard retains the encounter lineup`)
	equal(#nightmare, #normal, `{stage.id} Nightmare retains the encounter lineup`)
	local normalPower = TowerCampaign.recommendedPower(stage.id)
	local hardPower = TowerCampaign.recommendedPower(stage.id, "hard")
	local nightmarePower = TowerCampaign.recommendedPower(stage.id, "nightmare")
	check(normalPower < hardPower and hardPower < nightmarePower, `{stage.id} recommended power rises with difficulty`)
	local totals = { normal = 0, hard = 0, nightmare = 0 }
	for index, unit in normal do
		equal(unit.id, hard[index].id, `{stage.id} Hard preserves enemy identity`)
		equal(unit.id, nightmare[index].id, `{stage.id} Nightmare preserves enemy identity`)
		equal(hard[index].hp, math.floor(unit.hp * 1.40), `{stage.id} Hard HP rounds down`)
		equal(hard[index].atk, math.floor(unit.atk * 1.25), `{stage.id} Hard ATK rounds down`)
		equal(nightmare[index].hp, math.floor(unit.hp * 1.80), `{stage.id} Nightmare HP rounds down`)
		equal(nightmare[index].atk, math.floor(unit.atk * 1.55), `{stage.id} Nightmare ATK rounds down`)
		for _, stat in { "def", "spd", "weapon", "role", "startingEnergy" } do
			equal(hard[index][stat], unit[stat], `{stage.id} Hard preserves {stat}`)
			equal(nightmare[index][stat], unit[stat], `{stage.id} Nightmare preserves {stat}`)
		end
		totals.normal += BattleConfig.unitPower(unit)
		totals.hard += BattleConfig.unitPower(hard[index])
		totals.nightmare += BattleConfig.unitPower(nightmare[index])
	end
	equal(totals.normal, normalPower, `{stage.id} Normal recommendation reflects actual templates`)
	equal(totals.hard, hardPower, `{stage.id} Hard recommendation reflects actual templates`)
	equal(totals.nightmare, nightmarePower, `{stage.id} Nightmare recommendation reflects actual templates`)
end

-- 3. StorylineUI wiring -------------------------------------------------------------------------

do
	local uiSrc = fs.readFile("src/StarterPlayer/StarterPlayerScripts/StorylineUI.client.luau")
	check(string.find(uiSrc, "TowerCampaignTab", 1, true) ~= nil, "StorylineUI has Manhwa Worlds tab")
	check(string.find(uiSrc, "WorldTabs", 1, true) ~= nil, "StorylineUI has WorldTabs selector")
	check(string.find(uiSrc, "Actions.ChallengeTower", 1, true) ~= nil, "StorylineUI dispatches Actions.ChallengeTower")
	check(
		string.find(uiSrc, "TowerCampaignScenes.getOpening", 1, true) ~= nil,
		"StorylineUI plays Tower opening panels"
	)
	check(
		string.find(uiSrc, "TowerCampaignScenes.getVictory", 1, true) ~= nil,
		"StorylineUI plays Tower victory panels"
	)

	local rulesStart = assert(string.find(uiSrc, "local TOWER_RULE_HEIGHT", 1, true))
	local rulesEnd = assert(string.find(uiSrc, "local worldBar", rulesStart, true))
	local objective = assert(string.find(uiSrc, "towerStarObjectives = text", rulesEnd, true))
	local cardsStart = assert(string.find(uiSrc, "for _, world in TowerCampaignConfig.Worlds do", objective, true))
	local cardsEnd = assert(string.find(uiSrc, "-- Rendering", cardsStart, true))
	local buildCards = string.sub(uiSrc, rulesStart, rulesEnd - 1)
		.. "do\n"
		.. string.sub(uiSrc, cardsStart, cardsEnd - 1)
		.. "\nreturn towerRows"
	local cards = luau.load(buildCards, {
		debugName = "Tower act rule previews",
		environment = makeBaseEnv({
			TowerCampaignConfig = TowerCampaign,
			WT = { Colors = {}, Sizes = {}, Faces = {}, TextSize = { Caption = 15 } },
			towerList = {},
			towerRows = {},
			corner = function() end,
			stroke = function() end,
			new = function(_, props)
				props.Activated = { Connect = function() end }
				return props
			end,
			text = function(parent, props)
				if props.Name then
					parent[props.Name] = props
				end
				return props
			end,
			WebtoonPanel = {
				frame = function(_, opts)
					return { Size = opts.size }
				end,
			},
			UITheme = {
				webtoonTextOn = function()
					return roblox.Color3.new(1, 1, 1)
				end,
			},
			Viewport = {
				TOUCH_MIN = 44,
				isPhone = function()
					return true
				end,
			},
			formatNumber = tostring,
		}),
	})()
	local worldRules =
		{ "Ring Tempo", "Crew Tag-In", "Ability Surge", "Lightning Step", "Aether Lattice", "Scenario Directive" }
	for _, stage in TowerCampaign.Stages do
		local card = cards[stage.id].frame
		local ruleName = worldRules[stage.worldOrder] or (if stage.isWorldBoss then "Shadow Wave" else nil)
		local preview = card.WorldRule
		equal(preview ~= nil, ruleName ~= nil, `{stage.id} shows only applicable combat rules`)
		if preview and ruleName then
			check(string.find(preview.Text, ruleName, 1, true) == 1, `{stage.id} explains {ruleName}`)
			check(
				preview.TextWrapped
					and preview.TextSize >= 15
					and preview.Position.Y.Offset >= 78
					and preview.Position.Y.Offset + preview.Size.Y.Offset < card.Size.Y.Offset,
				`{stage.id} rule copy fits under the existing card controls`
			)
			equal(cards[stage.id].button.Size.Y.Offset, 44, `{stage.id} keeps its phone challenge touch target`)
		end
	end

	local layoutStart = assert(string.find(uiSrc, "local function layoutStageCard", 1, true))
	local layoutEnd = assert(string.find(uiSrc, "-- Rendering", layoutStart, true))
	local phone = true
	local legacyRow = { frame = {}, button = {}, title = {}, status = {}, power = {} }
	local layout = {
		panel = {},
		body = {},
		seal = {},
		actTitle = {},
		progressLabel = {},
		closeButton = {},
		headerRule = {},
		campaignBar = {},
		tabBar = {},
		worldBar = {},
		modeButton = {},
		list = {},
		towerList = {},
		notice = {},
		worldHeader = { root = {} },
		towerStarObjectives = {},
		rows = { legacyRow },
		towerRows = cards,
		Viewport = {
			TOUCH_MIN = 44,
			GAP_MIN = 8,
			isPhone = function()
				return phone
			end,
		},
	}
	local measure = luau.load(
		assert(string.match(uiSrc, "local PANEL_SIZE = [^\n]+"))
			.. "\n"
			.. assert(string.match(uiSrc, "local MODE_WIDTH = [^\n]+"))
			.. "\n"
			.. assert(string.match(uiSrc, "local NARROW_CARD_HEIGHT = [^\n]+"))
			.. "\n"
			.. assert(string.match(uiSrc, "local NARROW_ACTION_Y = [^\n]+"))
			.. "\n"
			.. assert(string.match(uiSrc, "local TOWER_RULE_HEIGHT = [^\n]+"))
			.. "\nlocal narrowStoryline = false\n"
			.. string.sub(uiSrc, layoutStart, layoutEnd - 1)
			.. "\nreturn measureStoryline",
		{ debugName = "Storyline safe geometry", environment = makeBaseEnv(layout) }
	)()
	for _, fixture in
		{
			{ screen = roblox.Vector2.new(390, 844), safe = roblox.Vector2.new(366, 788) },
			{ screen = roblox.Vector2.new(320, 568), safe = roblox.Vector2.new(320, 526) },
		}
	do
		-- PhoneSheet subtracts its margin on both axes, plus the header and footer from the height.
		local room = fixture.safe - roblox.Vector2.new(16, 88)
		local size = measure(room)
		equal(size.X, room.X, "portrait panel follows the safe width with sheet margins")
		check(
			size.X < fixture.screen.X and size.Y <= room.Y,
			"portrait uses the inner act list as its vertical scroller"
		)
		local bodyWidth = size.X + layout.body.Size.X.Offset
		local titleRight = layout.actTitle.Position.X.Offset + bodyWidth + layout.actTitle.Size.X.Offset
		local closeLeft = bodyWidth + layout.closeButton.Position.X.Offset
		local helpLeft = closeLeft - layout.Viewport.GAP_MIN - layout.Viewport.TOUCH_MIN
		equal(layout.closeButton.Size.X.Offset, 44, "portrait Close keeps its touch width")
		check(titleRight < helpLeft, "portrait title clears the help and close controls")
		local bodyHeight = size.Y + layout.body.Size.Y.Offset
		local listTop = layout.towerList.Position.Y.Offset
		local listHeight = bodyHeight + layout.towerList.Size.Y.Offset
		local listBottom = listTop + listHeight
		local campaignBottom = layout.campaignBar.Position.Y.Offset + layout.campaignBar.Size.Y.Offset
		for _, bar in { layout.tabBar, layout.worldBar } do
			check(
				bar.Position.Y.Offset >= campaignBottom + 8 and bar.Size.Y.Offset >= 44,
				"campaign pickers clear each other"
			)
			check(bar.Position.Y.Offset + bar.Size.Y.Offset < listTop, "tabs clear the inner scroll")
		end
		check(listHeight >= 96, "inner act list has room to scroll")
		check(listBottom <= bodyHeight + layout.notice.Position.Y.Offset, "act list clears its notices")
		equal(layout.modeButton.Size.Y.Offset, 44, "legacy difficulty remains tappable")
		for _, row in { legacyRow, cards.world_boxer_6, cards.world_sololeveling_1 } do
			local cardWidth = size.X + layout.body.Size.X.Offset + layout.towerList.Size.X.Offset - 8
			local button = row.button
			local left = cardWidth + button.Position.X.Offset
			local top = button.Position.Y.Offset - button.Size.Y.Offset / 2
			check(left >= 0 and left + button.Size.X.Offset <= cardWidth, "portrait Challenge fits the card width")
			equal(button.Size.Y.Offset, 44, "portrait Challenge keeps its touch height")
			check(row.status.Position.Y.Offset + row.status.Size.Y.Offset <= top, "rewards clear the action")
			check(top + button.Size.Y.Offset < row.frame.Size.Y.Offset, "last action fits the scrollable row")
			if row.rule then
				check(row.rule.Position.Y.Offset > top + button.Size.Y.Offset, "rule preview clears the action")
			end
		end
	end
	local landscape = measure(roblox.Vector2.new(734, 281))
	equal(landscape, roblox.Vector2.new(600, 640), "wide phone restores the landscape design size")
	equal(cards.world_boxer_6.rule.Position.Y.Offset, 78, "landscape restores existing World Rule layout")
	equal(legacyRow.button.Size.Y.Offset, 44, "landscape legacy Challenge keeps its touch height")
	phone = false
	equal(measure(roblox.Vector2.new(1024, 768)), roblox.Vector2.new(600, 640), "desktop design size is preserved")
	equal(cards.world_boxer_6.button.Size.Y.Offset, 38, "desktop retains its prior Challenge dimensions")

	local actTabsStart = assert(string.find(uiSrc, "local TAB_GAP = ", 1, true))
	local actTabsEnd = assert(string.find(uiSrc, "tabBar:GetPropertyChangedSignal", actTabsStart, true))
	local actStrip = {}
	local actTabs = { {}, {}, {} }
	local fitAct = luau.load(string.sub(uiSrc, actTabsStart, actTabsEnd - 1) .. [[
		return function(act, width)
			selectedAct = act
			tabBar.AbsoluteSize = Vector2.new(width, 44)
			fitTabs()
		end
	]], {
		debugName = "Storyline legacy act tab visibility",
		environment = makeBaseEnv({ tabBar = actStrip, tabs = actTabs, panelScale = { Scale = 1 } }),
	})()
	phone = true
	local narrowSize = measure(roblox.Vector2.new(304, 438))
	local narrowTabWidth = narrowSize.X + layout.body.Size.X.Offset + layout.tabBar.Size.X.Offset
	for _, act in { 2, 3 } do
		fitAct(act, narrowTabWidth)
		equal(
			actStrip.CanvasPosition.X,
			(act - 1) * (actTabs[act].Size.X.Offset + 8),
			"one-tab strip shows the selected act"
		)
		equal(actTabs[act].Size.X.Offset, narrowTabWidth, "320px portrait fits one complete act tab")
	end
	fitAct(3, 260)
	equal(
		actStrip.CanvasPosition.X,
		actTabs[3].Size.X.Offset + 8,
		"wider legacy strip keeps the preceding tab as context"
	)

	local worldStart = assert(string.find(uiSrc, "local lastWorldInView", 1, true))
	local worldEnd = assert(string.find(uiSrc, "worldBar:GetPropertyChangedSignal", worldStart, true))
	local worldStrip = {
		Visible = true,
		AbsoluteSize = roblox.Vector2.new(256, 44),
		CanvasPosition = roblox.Vector2.zero,
	}
	local fitWorld = luau.load(
		string.match(uiSrc, "local TAB_GAP = [^\n]+")
			.. "\n"
			.. string.match(uiSrc, "local WORLD_TAB_WIDTH = [^\n]+")
			.. "\n"
			.. string.sub(uiSrc, worldStart, worldEnd - 1)
			.. [[
			return function(world, narrow)
				selectedWorld = world
				narrowStoryline = narrow
				revealSelectedWorld()
			end
		]],
		{
			debugName = "Storyline Manhwa world tab visibility",
			environment = makeBaseEnv({ worldBar = worldStrip, TowerCampaignConfig = TowerCampaign }),
		}
	)()
	fitWorld(7, true)
	equal(worldStrip.CanvasPosition.X, 380, "narrow World strip reveals the last world without overscroll")
	fitWorld(2, true)
	equal(worldStrip.CanvasPosition.X, 92, "selecting an earlier world reveals it")
	worldStrip.CanvasPosition = roblox.Vector2.zero
	fitWorld(2, true)
	equal(worldStrip.CanvasPosition.X, 0, "same-world refresh preserves manual scrolling")
	fitWorld(7, false)
	equal(worldStrip.CanvasPosition.X, 0, "wide World strip retains its previous scrolling behavior")
	worldStrip.AbsoluteSize = roblox.Vector2.new(302, 44)
	fitWorld(7, true)
	equal(worldStrip.CanvasPosition.X, 334, "390px notched portrait also reveals the last world")

	local waiterStart = assert(string.find(uiSrc, "local function waitForResult", 1, true))
	local waiterEnd = assert(string.find(uiSrc, "local function playScene", waiterStart, true))
	local listenerStart = assert(string.find(uiSrc, "resultRemote.OnClientEvent:Connect", 1, true))
	local listenerEnd = assert(string.find(uiSrc, "BattleRemotes.get", listenerStart, true))
	local listener
	local now = 0
	local scenes = loadModule(
		"src/StarterPlayer/StarterPlayerScripts/TowerCampaignScenes.luau",
		makeBaseEnv({
			game = {
				GetService = function()
					return { Shared = { UITheme = { Webtoon = {} } } }
				end,
			},
			require = function(target)
				return target
			end,
		})
	)
	local legacyWait, towerWait = luau.load(
		"local pendingTowerRequestId, latestResult\n"
			.. string.sub(uiSrc, waiterStart, waiterEnd - 1)
			.. string.sub(uiSrc, listenerStart, listenerEnd - 1)
			.. [[
				return waitForResult, function(stage, difficulty, requestId, result)
					pendingTowerRequestId = requestId
					latestResult = nil
					deliver(result)
					return waitForTowerResult(stage, difficulty)
				end
			]],
		{
			environment = makeBaseEnv({
				TowerCampaignScenes = scenes,
				START_TIMEOUT = 1,
				os = {
					clock = function()
						return now
					end,
				},
				task = {
					wait = function()
						now += 1
					end,
				},
				resultRemote = { OnClientEvent = {
					Connect = function(_, fn)
						listener = fn
					end,
				} },
				deliver = function(result)
					listener(result)
				end,
			}),
		}
	)()
	local boxer = TowerCampaign.Worlds[1].stages[1]
	local result = {
		campaign = "tower",
		stage = boxer.globalOrder,
		worldId = boxer.worldId,
		stageId = boxer.id,
		hard = false,
	}
	listener(result)
	equal(
		legacyWait(boxer.globalOrder, false),
		nil,
		"legacy waiter ignores a Tower result with the same stage and hard flag"
	)
	for _, tier in { "normal", "hard", "nightmare" } do
		local difficulty = if tier == "normal" then nil else tier
		result.towerDifficulty = difficulty
		result.towerRequestId = 30
		equal(towerWait(boxer, difficulty, 30, result), result, `{tier} waiter accepts its result`)
		equal(
			towerWait(boxer, difficulty, 31, result),
			nil,
			"the result listener discards another attempt's request ID"
		)
		equal(towerWait(boxer, if difficulty == "hard" then "nightmare" else "hard", 30, result), nil, "tier mismatch")
		equal(towerWait(TowerCampaign.Worlds[1].stages[2], difficulty, 30, result), nil, "act mismatch")
		local wrongWorld = table.clone(result)
		wrongWorld.worldId = "world_lookism"
		equal(towerWait(boxer, difficulty, 30, wrongWorld), nil, "world mismatch")
		local legacy = table.clone(result)
		legacy.campaign = "legacy"
		equal(towerWait(boxer, difficulty, 30, legacy), nil, "campaign mismatch")
	end

	local start = assert(string.find(uiSrc, "local function renderTower", 1, true))
	local finish = assert(string.find(uiSrc, "render = function()", start, true))
	local source = string.sub(uiSrc, start, finish - 1)
	local stage = TowerCampaign.Worlds[1].stages[1]
	local row = { stage = stage, frame = {}, button = {}, best = {}, status = {}, power = {} }
	local snapshot = {
		towerCampaign = TowerCampaign.createDefault(),
		towerCampaignBestStars = { [stage.id] = 3 },
		towerCampaignDifficultyStars = {
			hard = { [stage.id] = 1 },
			nightmare = {},
		},
		towerCampaignDifficulties = { hard = { world_boxer = 6 }, nightmare = {} },
		teamPower = 2000,
	}
	for _, act in TowerCampaign.Worlds[1].stages do
		snapshot.towerCampaign.clearedStages[act.id] = true
	end
	for _, fixture in
		{
			{ difficulty = nil, button = "Replay", stars = "Best 3/3 stars" },
			{ difficulty = "hard", button = "Replay", stars = "Best 1/3 stars" },
			{ difficulty = "nightmare", button = "Challenge", stars = "Best 0/3 stars" },
		}
	do
		local render = luau.load(source .. "return renderTower", {
			debugName = "Tower difficulty card",
			environment = makeBaseEnv({
				TowerCampaignConfig = TowerCampaign,
				UITheme = { Webtoon = { Colors = {} } },
				selectedDifficulty = fixture.difficulty,
				selectedWorld = 1,
				towerStarObjectives = {},
				sealGlyph = {},
				actTitle = {},
				progressLabel = {},
				worldHeader = { text = {}, accent = {} },
				worldTabs = {},
				towerRows = { row },
				formatNumber = tostring,
				towerRewardText = function(rewards)
					return tostring(rewards.coins)
				end,
			}),
		})()
		render(snapshot)
		equal(row.button.Text, fixture.button, `{fixture.difficulty or "Normal"} card reflects its clear`)
		equal(row.best.Text, fixture.stars, `{fixture.difficulty or "Normal"} card has its own best`)
		local needed = TowerCampaign.recommendedPower(stage.id, fixture.difficulty)
		check(string.find(row.power.Text, tostring(needed), 1, true) ~= nil, "card shows the selected tier's power")
		if fixture.difficulty == "hard" then
			equal(row.status.Text, "Replay: no reward", "tier replay copy advertises no payout")
		elseif fixture.difficulty == "nightmare" then
			equal(row.status.Text, `First clear: {stage.reclearRewards.coins * 2} Coins`, "Nightmare shows its payout")
			row.stage = TowerCampaign.Worlds[1].stages[2]
			render(snapshot)
			equal(row.status.Text, "Clear Act 1 first", "locked act names the preceding act")
			row.stage = stage
			snapshot.towerCampaignDifficulties.hard.world_boxer = 5
			render(snapshot)
			equal(row.button.Text, "Locked", "Nightmare card locks without Hard clear")
			equal(row.status.Text, "Clear Hard Act 6", "Nightmare card names its prerequisite")
			equal(row.best.Visible, false, "locked Nightmare card hides its score")
		end
	end
end

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`towercampaign: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(
	`towercampaign: 7 worlds x 6 acts (42 acts, smooth scaling, first-clear Gems + Act 6 Awakening farm), {checks} checks`
)
print("towercampaign: OK")
