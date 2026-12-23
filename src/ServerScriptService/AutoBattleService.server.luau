--!strict

--[[
	Server-authoritative 5v5 auto-battler.
	Idle mode cycles mob waves at the player's current stage; Story mode fights the stage boss squad
	with a round cap. Every hit is resolved here and streamed to the client via BattleRemotes.

	Squad source, in order:
	  1. ServerScriptService.HeroLineupService (ModuleScript) exposing `getBattleSquad(player)`
	  2. Player attribute "MurimLineup" (JSON array)
	  3. BattleConfig.StarterSquad
	Each entry is either a starter hero id ("lin_mei") or a table
	{ id, name, faction, weapon, role, hp, atk, def, spd }.

	Storyline stages are fought here too: StorylineService hands its enemy squad to
	ServerStorage.ArenaBattleBridge.RunStoryline and gets the outcome back. Such a fight streams over the
	same remotes in "story" mode but grants nothing here; StorylineService decides progress and rewards.

	Stage progress and squad level/XP persist through Stages/StageService; the battle wallet is session-only.

	Join flow: the first idle wave never waits on the DataStore. Saved progress loads in parallel; if it
	lands within PROGRESS_GRACE_SECONDS the first wave already uses it, otherwise the player starts at
	Stage 1 and the running idle wave is swapped for their saved stage the moment it loads. Nothing is
	written back (and story challenges stay locked) until the saved progress has been applied.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local BattleRemotes = require(ReplicatedStorage.BattleRemotes)
local CompanionConfig = require(ReplicatedStorage.Shared.CompanionConfig)
local HeroPassives = require(ReplicatedStorage.Shared.HeroPassives)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)

local BountyProgress = require(ServerScriptService.Bounties.BountyProgress)
local CampaignBattleRules = require(ServerScriptService.CampaignBattleRules)
local CampaignLineupPerks = require(ServerScriptService.CampaignLineupPerks)
local StageService = require(ServerScriptService.Stages.StageService)

type Unit = BattleConfig.Unit
type UnitTemplate = BattleConfig.UnitTemplate
type Battle = BattleConfig.Battle
type Mode = BattleRemotes.Mode
type Result = BattleRemotes.Result

-- A Storyline stage waiting for (or in) the arena. `done` is called exactly once, with nil when the
-- player left before the fight ended. `started` is set when the battle loop takes it.
type Encounter = {
	started: boolean,
	stage: number,
	stageName: string,
	enemies: { Unit },
	-- Multipliers on the allies' stats for this fight only (秘境 relics, 門派試煉 sect trials); nil fights at
	-- normal strength.
	boost: BattleConfig.Boost?,
	ruleId: CampaignBattleRules.RuleId?,
	campaignStageId: string?,
	-- `damage` is the life the enemies lost over the fight.
	done: (result: Result?, rounds: number, damage: number, allAlliesAlive: boolean?) -> (),
}

-- A queued Storyline stage that has not started by now is dropped. Under the client's START_TIMEOUT (10s).
local STORYLINE_START_SECONDS = 8

type PlayerState = {
	-- Hundredths of a Coin the companion bonus has earned but not yet paid (wave Coins are small).
	coinCarry: number,
	coinsOwed: number,
	level: number,
	xp: number,
	highestCleared: number,
	wave: number,
	wavesCleared: number,
	speed: number,
	ready: boolean,
	loaded: boolean,
	inStory: boolean,
	pendingStage: number?,
	encounter: Encounter?,
	restage: boolean,
	unsavedXp: number,
	lastChallenge: number,
	resend: (() -> ())?,
}

local remotes: { [string]: RemoteEvent } = {}
for _, name in BattleRemotes.RemoteNames do
	remotes[name] = BattleRemotes.get(name)
end

-- Short head start for a fast profile load / client UI build; neither can delay the first wave longer.
local PROGRESS_GRACE_SECONDS = 1
local CLIENT_READY_GRACE_SECONDS = 3
local RESTAGE_GAP_SECONDS = 0.3

local states: { [Player]: PlayerState } = {}
local rng = Random.new()
local nextBattleId = 0

local function random(): number
	return rng:NextNumber()
end

local VALID_WEAPONS: { [string]: BattleConfig.Weapon } = {
	sword = "sword",
	saber = "saber",
	spear = "spear",
	guandao = "guandao",
	staff = "staff",
	bow = "bow",
	fists = "fists",
	fan = "fan",
}

local VALID_ROLES: { [string]: BattleConfig.Role } = {
	striker = "striker",
	guardian = "guardian",
	ranged = "ranged",
	support = "support",
}

local starterById: { [string]: UnitTemplate } = {}
for _, template in BattleConfig.StarterSquad do
	starterById[template.id] = template
end

local function positiveNumber(value: unknown): number?
	if type(value) == "number" and value == value and value > 0 and value < BattleConfig.MAX_TEMPLATE_STAT then
		return value
	end
	return nil
end

local function sanitizeEntry(entry: unknown): UnitTemplate?
	if type(entry) == "string" then
		return starterById[entry]
	end
	if type(entry) ~= "table" then
		return nil
	end
	local raw = entry :: { [string]: unknown }
	local id = if type(raw.id) == "string" then raw.id else nil
	local fallback = if id then starterById[id] else nil
	local hp = positiveNumber(raw.hp) or (fallback and fallback.hp)
	local atk = positiveNumber(raw.atk) or (fallback and fallback.atk)
	local def = positiveNumber(raw.def) or (fallback and fallback.def) or 0
	local spd = positiveNumber(raw.spd) or (fallback and fallback.spd) or 100
	local name = if type(raw.name) == "string" then raw.name else (fallback and fallback.name)
	if not (hp and atk and name) then
		return nil
	end
	local weapon: BattleConfig.Weapon = VALID_WEAPONS[if type(raw.weapon) == "string" then raw.weapon else ""]
		or (if fallback then fallback.weapon else "sword")
	local role: BattleConfig.Role = VALID_ROLES[if type(raw.role) == "string" then raw.role else ""]
		or (if fallback then fallback.role else "striker")
	return {
		id = id or name,
		name = string.sub(name, 1, 24),
		faction = if type(raw.faction) == "string" then raw.faction else (fallback and fallback.faction or "jade"),
		weapon = weapon,
		role = role,
		hp = hp,
		atk = atk,
		def = def,
		spd = spd,
		mastery = Techniques.sanitizeMastery(raw.mastery),
	}
end

local function sanitizeLineup(value: unknown): { UnitTemplate }?
	if type(value) ~= "table" then
		return nil
	end
	local lineup = {}
	for _, entry in ipairs(value :: { unknown }) do
		local template = sanitizeEntry(entry)
		if template then
			table.insert(lineup, template)
		end
		if #lineup >= BattleConfig.MAX_SQUAD then
			break
		end
	end
	return if #lineup > 0 then lineup else nil
end

local function readLineup(player: Player): ({ UnitTemplate }, boolean)
	local module = ServerScriptService:FindFirstChild("HeroLineupService")
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(function(): unknown
			local service = require(module) :: any
			if type(service) == "table" and type(service.getBattleSquad) == "function" then
				return service.getBattleSquad(player)
			end
			return nil
		end)
		local lineup = if ok then sanitizeLineup(result) else nil
		if lineup then
			return lineup, false
		end
	end

	local raw = player:GetAttribute("MurimLineup")
	if type(raw) == "string" then
		local ok, decoded = pcall(function(): unknown
			return HttpService:JSONDecode(raw)
		end)
		local lineup = if ok then sanitizeLineup(decoded) else nil
		if lineup then
			return lineup, false
		end
	end

	return BattleConfig.StarterSquad, true
end

local function readHeroLevels(player: Player): { [string]: number }
	local levels: { [string]: number } = {}
	local raw = player:GetAttribute("MurimLineupJSON")
	if type(raw) ~= "string" then
		return levels
	end
	local ok, decoded = pcall(function(): unknown
		return HttpService:JSONDecode(raw)
	end)
	if not ok or type(decoded) ~= "table" then
		return levels
	end
	for _, entry in ipairs(decoded :: { unknown }) do
		if type(entry) == "table" then
			local row = entry :: { [string]: unknown }
			if type(row.heroId) == "string" and type(row.level) == "number" and row.level == row.level then
				levels[row.heroId] = math.floor(row.level)
			end
		end
	end
	return levels
end

local function buildAllies(player: Player, state: PlayerState): ({ Unit }, HeroPassives.PassiveState, boolean)
	local templates, usesBackup = readLineup(player)
	local allies = BattleConfig.buildSquad(templates, state.level)
	local pstate = HeroPassives.applyToSquad(allies, readHeroLevels(player), state.level)
	return allies, pstate, usesBackup
end

local function teamPower(squad: { Unit }): number
	local total = 0
	for _, unit in squad do
		total += BattleConfig.unitPower(unit)
	end
	return total
end

local function snapshot(unit: Unit, backupPresentation: boolean, farmBattle: boolean): BattleRemotes.UnitSnapshot
	return {
		uid = unit.uid,
		farmVisualId = if farmBattle and unit.side == "enemy" then unit.id else nil,
		name = unit.name,
		faction = unit.faction,
		weapon = unit.weapon,
		side = unit.side,
		slot = unit.slot,
		hp = unit.hp,
		maxHp = unit.maxHp,
		isBoss = unit.isBoss,
		backupAlly = if backupPresentation and unit.side == "ally" then true else nil,
		energy = BattleConfig.energyRatio(unit),
		techniqueId = if unit.isBoss then unit.id else nil,
		charging = if unit.charging > 0 then unit.charging else nil,
	}
end

local function energyMeters(battle: Battle): { [string]: number }
	local meters = {}
	for _, unit in battle.units do
		local ratio = BattleConfig.energyRatio(unit)
		if ratio and unit.hp > 0 then
			meters[unit.uid] = ratio
		end
	end
	return meters
end

local function chargingBosses(battle: Battle): { [string]: number }
	local charging = {}
	for _, unit in battle.units do
		if unit.charging > 0 and unit.hp > 0 then
			charging[unit.uid] = unit.charging
		end
	end
	return charging
end

local function actionFx(actor: Unit, action: BattleConfig.Action): BattleRemotes.ActionFx
	local crit = false
	for _, hit in action.hits do
		crit = crit or hit.crit
	end
	return {
		faction = actor.faction,
		heroId = actor.id,
		weapon = actor.weapon,
		crit = crit,
		ultimate = action.kind == "technique" or action.kind == "interrupt",
	}
end

local function currentStage(state: PlayerState): number
	return state.highestCleared + 1
end

local function farmWorldId(player: Player): string
	local cleared = player:GetAttribute(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE)
	local worlds = TowerCampaignConfig.Worlds
	if type(cleared) ~= "number" or cleared < 0 or cleared > TowerCampaignConfig.TOTAL_ACTS or cleared % 1 ~= 0 then
		return worlds[1].id
	end
	local order = math.min(cleared // TowerCampaignConfig.ACTS_PER_WORLD + 1, #worlds)
	return worlds[order].id
end

local function sync(player: Player, state: PlayerState)
	local squad = buildAllies(player, state)
	local power = teamPower(squad)
	-- Also named in HeroLineupRemotes.Attributes.BattlePower, for the panels and the Power ranking.
	player:SetAttribute("BattleTeamPower", power)
	player:SetAttribute("BattleHighestStage", state.highestCleared)
	player:SetAttribute("BattleSquadLevel", state.level)
	local payload: BattleRemotes.SyncPayload = {
		level = state.level,
		xp = state.xp,
		xpNext = BattleConfig.xpToNext(state.level),
		teamPower = power,
		highestCleared = state.highestCleared,
		currentStage = currentStage(state),
		worldId = farmWorldId(player),
		wavesCleared = state.wavesCleared,
		wavesPerStage = BattleConfig.WAVES_PER_STAGE,
		speed = state.speed,
	}
	remotes[BattleRemotes.BattleSync]:FireClient(player, payload)
	if state.loaded then
		StageService.recordProgress(player, state.highestCleared, state.level, state.xp)
	end
end

local function isActive(player: Player, state: PlayerState): boolean
	return states[player] == state and player.Parent == Players
end

local function pause(player: Player, state: PlayerState, seconds: number)
	task.wait(seconds / state.speed)
	return isActive(player, state)
end

local function grantXp(state: PlayerState, amount: number): number?
	if not state.loaded then
		state.unsavedXp += amount
	end
	state.xp += amount
	local leveled: number? = nil
	while state.xp >= BattleConfig.xpToNext(state.level) do
		state.xp -= BattleConfig.xpToNext(state.level)
		state.level += 1
		leveled = state.level
	end
	return leveled
end

-- Pays battle Coins into the purse every upgrade spends from (StoryEconomyService), the one the arena
-- wallet shows. Returns what was really paid, so the client never announces Coins that did not arrive.
-- Coins the purse could not take yet (it loads on its own schedule) are owed and paid with the next ones.
local function payCoins(player: Player, state: PlayerState, earned: number): number
	local amount = earned + state.coinsOwed
	if amount <= 0 then
		return 0
	end
	state.coinsOwed = amount
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild("GrantCoins") else nil
	if not (grant and grant:IsA("BindableFunction")) then
		warn("[AutoBattleService] StoryEconomyBridge.GrantCoins missing; battle Coins owed")
		return 0
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok or granted ~= true then
		warn("[AutoBattleService] StoryEconomyBridge.GrantCoins failed; battle Coins owed")
		return 0
	end
	state.coinsOwed = 0
	return amount
end

-- `companions` is the player's CompanionConfig.COUNT_ATTRIBUTE: friends in this server add Coins.
local function applyIdleRewards(
	player: Player,
	state: PlayerState,
	stage: number,
	wave: number,
	companions: unknown
): BattleConfig.Rewards
	local rewards = BattleConfig.idleWaveRewards(stage, wave)
	-- In hundredths, so +10% of a 1-Coin wave is kept and paid as a whole Coin every tenth wave.
	local hundredths = CompanionConfig.scaleCoins(rewards.gold * 100, companions) + state.coinCarry
	state.coinCarry = hundredths % 100
	rewards.gold = payCoins(player, state, hundredths // 100)
	state.wavesCleared = math.min(state.wavesCleared + 1, BattleConfig.WAVES_PER_STAGE)
	state.wave = (state.wave % BattleConfig.WAVES_PER_STAGE) + 1
	return rewards
end

local function applyStoryRewards(player: Player, state: PlayerState, stage: number): (BattleConfig.Rewards, boolean)
	local story = BattleConfig.getStoryStage(stage)
	local firstClear = stage > state.highestCleared
	local xp = BattleConfig.idleWaveRewards(stage, 1).xp * 3
	local rewards: BattleConfig.Rewards = if firstClear
		then { gold = story.firstClearGold, xp = xp }
		else { gold = story.repeatGold, xp = xp }
	rewards.gold = payCoins(player, state, rewards.gold)
	if firstClear then
		state.highestCleared = stage
		state.wave = 1
		state.wavesCleared = 0
	end
	return rewards, firstClear
end

-- Returns the result (nil when the player left) and the round the fight ended on. With `encounter` the
-- enemies are a Storyline stage's: no arena dialogue, rewards, XP or progress.
local function runBattle(
	player: Player,
	state: PlayerState,
	mode: Mode,
	stage: number,
	encounter: Encounter?
): (Result?, number, boolean?)
	local story = if mode == "story" and not encounter then BattleConfig.getStoryStage(stage) else nil
	-- Keep the farm theme fixed for this fight, even if campaign progress changes before a resend.
	local worldId = if encounter then nil else farmWorldId(player)
	local allies, pstate, usesBackup = buildAllies(player, state)
	if encounter and encounter.boost then
		BattleConfig.boostSquad(allies, encounter.boost)
	end
	if encounter and encounter.campaignStageId then
		CampaignLineupPerks.applyStartingEnergy(allies, encounter.campaignStageId, stage)
	end
	local enemies: { Unit } = if encounter
		then encounter.enemies
		elseif mode == "story" then BattleConfig.buildIdleBoss(stage, worldId)
		else BattleConfig.buildIdleWave(stage, state.wave, worldId)
	local campaignStage = if encounter and encounter.campaignStageId
		then TowerCampaignConfig.getStage(encounter.campaignStageId)
		else nil
	if campaignStage then
		local WorldSeriesPerk = require(ServerScriptService.Storyline.WorldSeriesPerk)
		WorldSeriesPerk.apply(campaignStage.worldId, allies)
	end
	local battle: Battle = BattleConfig.newBattle(allies, enemies)
	HeroPassives.attach(battle, pstate)
	local pendingAbilitySurge: BattleRemotes.AbilitySurgeCue? = nil
	local getCrewTagIn
	local getLightningStep
	local cueGetters: CampaignBattleRules.CueGetters = {}
	if encounter and encounter.ruleId then
		local onAbilitySurge = if encounter.ruleId == "unordinary_ability_surge"
			then function(cue: BattleRemotes.AbilitySurgeCue)
				pendingAbilitySurge = cue
			end
			else nil
		local publishCues = campaignStage
			and (
				(campaignStage.worldId == "world_tbate" and encounter.ruleId == "tbate_aether_lattice")
				or (campaignStage.worldId == "world_orv" and encounter.ruleId == "orv_scenario_directive")
				or (campaignStage.worldId == "world_sololeveling" and encounter.ruleId == "solo_shadow_wave")
			)
		getCrewTagIn, getLightningStep = CampaignBattleRules.attach(
			battle,
			encounter.ruleId,
			onAbilitySurge,
			if publishCues then cueGetters else nil
		)
	end
	local roundCap = if mode == "story" then BattleConfig.STORY_ROUND_CAP else BattleConfig.IDLE_ROUND_CAP
	local wave = state.wave

	local function crewTagIn(): BattleRemotes.CrewTagInPhase?
		local phase = if getCrewTagIn then getCrewTagIn() else nil
		-- A knockout on the final round cannot lead to another round.
		return if phase == "pending" and battle.round >= roundCap then nil else phase
	end

	nextBattleId += 1
	local id = nextBattleId
	local reward = if story
		then {
			gold = if stage > state.highestCleared then story.firstClearGold else story.repeatGold,
			xp = 0,
		}
		elseif encounter then { gold = 0, xp = 0 }
		else BattleConfig.idleWaveRewards(stage, wave)

	-- Keep the idle squad's presentation for the life of this battle, including resends.
	local backupPresentation = mode == "idle" and usesBackup
	local farmBattle = worldId ~= nil
	local function startPayload(): BattleRemotes.StartPayload
		local allySnaps, enemySnaps = {}, {}
		for _, unit in battle.units do
			table.insert(
				if unit.side == "ally" then allySnaps else enemySnaps,
				snapshot(unit, backupPresentation, farmBattle)
			)
		end
		return {
			id = id,
			mode = mode,
			stage = stage,
			stageName = if encounter then encounter.stageName else `Stage {stage}`,
			worldId = worldId,
			wave = wave,
			wavesPerStage = BattleConfig.WAVES_PER_STAGE,
			roundCap = roundCap,
			allies = allySnaps,
			enemies = enemySnaps,
			reward = reward,
			storyline = encounter ~= nil,
		}
	end

	local function roundPayload(): BattleRemotes.RoundPayload
		return {
			id = id,
			round = math.max(1, battle.round),
			crewTagIn = crewTagIn(),
			lightningStep = if getLightningStep then getLightningStep() else nil,
			aetherLattice = if cueGetters.aetherLattice then cueGetters.aetherLattice() else nil,
			scenarioDirective = if cueGetters.scenarioDirective then cueGetters.scenarioDirective() else nil,
			shadowWave = if cueGetters.shadowWave then cueGetters.shadowWave() else nil,
		}
	end

	state.inStory = mode == "story"
	state.resend = function()
		remotes[BattleRemotes.BattleStart]:FireClient(player, startPayload())
		remotes[BattleRemotes.BattleRound]:FireClient(player, roundPayload())
	end
	remotes[BattleRemotes.BattleStart]:FireClient(player, startPayload())

	local function emitAction(round: number, actor: Unit, action: BattleConfig.Action): boolean
		local abilitySurge = pendingAbilitySurge
		pendingAbilitySurge = nil
		if abilitySurge then
			local target = battle.byUid[abilitySurge.targetUid]
			if not target or target.hp <= 0 or BattleConfig.outcome(battle) then
				abilitySurge = nil
			end
		end
		local payload: BattleRemotes.ActionPayload = {
			id = id,
			round = round,
			action = action,
			fx = actionFx(actor, action),
			energy = energyMeters(battle),
			charging = chargingBosses(battle),
			crewTagIn = crewTagIn(),
			abilitySurge = abilitySurge,
			aetherLattice = if cueGetters.aetherLattice then cueGetters.aetherLattice() else nil,
			scenarioDirective = if cueGetters.scenarioDirective then cueGetters.scenarioDirective() else nil,
			shadowWave = if cueGetters.shadowWave then cueGetters.shadowWave() else nil,
		}
		remotes[BattleRemotes.BattleAction]:FireClient(player, payload)
		return pause(player, state, BattleConfig.ACTION_SECONDS)
	end

	local result: Result = "timeout"
	local finished = false
	local rounds = roundCap
	for round = 1, roundCap do
		battle.round = round
		rounds = round
		HeroPassives.onRoundStart(battle, pstate)
		remotes[BattleRemotes.BattleRound]:FireClient(player, roundPayload())
		for _, actor in BattleConfig.turnOrder(battle) do
			if mode == "idle" and (state.pendingStage or state.encounter or state.restage) then
				result = "interrupted"
				finished = true
				break
			end
			local skip, poisonHit, preHp = HeroPassives.beforeAct(battle, pstate, actor)
			if poisonHit then
				local dotAction: BattleConfig.Action = { actor = actor.uid, kind = "hit", hits = { poisonHit } }
				if not emitAction(round, actor, dotAction) then
					return nil, rounds, nil
				end
			end
			if not skip then
				local action = BattleConfig.act(battle, actor, random)
				if action then
					local extraTurn = HeroPassives.afterAct(battle, pstate, actor, action, preHp)
					if not emitAction(round, actor, action) then
						return nil, rounds, nil
					end
					local chain = 0
					while
						extraTurn
						and chain < HeroPassives.MAX_EXTRA_ACTIONS_PER_TURN
						and not BattleConfig.outcome(battle)
						and actor.hp > 0
					do
						chain += 1
						local bonusPreHp: { [string]: number } = {}
						for _, u in battle.units do
							bonusPreHp[u.uid] = u.hp
						end
						local bonusAction = BattleConfig.act(battle, actor, random)
						if not bonusAction then
							break
						end
						extraTurn = HeroPassives.afterAct(battle, pstate, actor, bonusAction, bonusPreHp)
						if not emitAction(round, actor, bonusAction) then
							return nil, rounds, nil
						end
					end
				end
			end
			local outcome = BattleConfig.outcome(battle)
			if outcome then
				result = if outcome == "victory" then "victory" else "defeat"
				finished = true
				break
			end
		end
		if finished then
			break
		end
		if not pause(player, state, BattleConfig.ROUND_GAP_SECONDS) then
			return nil, rounds, nil
		end
	end

	state.resend = nil
	state.inStory = false

	local rewards: BattleConfig.Rewards? = nil
	local firstClear = false
	local levelUp: number? = nil
	if result == "victory" and not encounter then
		if story then
			rewards, firstClear = applyStoryRewards(player, state, stage)
		else
			rewards = applyIdleRewards(player, state, stage, wave, player:GetAttribute(CompanionConfig.COUNT_ATTRIBUTE))
		end
		levelUp = grantXp(state, (rewards :: BattleConfig.Rewards).xp)
		BountyProgress.record(player, if story then "boss" else "idleWave")
	end

	local payload: BattleRemotes.EndPayload = {
		id = id,
		mode = mode,
		result = result,
		rewards = rewards,
		firstClear = firstClear,
		levelUp = levelUp,
		storyline = encounter ~= nil,
	}
	remotes[BattleRemotes.BattleEnd]:FireClient(player, payload)
	sync(player, state)

	local allAlliesAlive: boolean? = nil
	if encounter then
		allAlliesAlive = #allies > 0
		for _, ally in allies do
			if not (ally.hp > 0) then
				allAlliesAlive = false
				break
			end
		end
	end
	return result, rounds, allAlliesAlive
end

local function loadProgress(player: Player, state: PlayerState)
	local saved = StageService.waitForProgress(player)
	if not saved or not isActive(player, state) then
		return
	end
	local previousStage = currentStage(state)
	local previousLevel = state.level
	local earnedXp = state.unsavedXp
	state.highestCleared = saved.highestCleared
	state.level = saved.level
	state.xp = saved.xp
	state.unsavedXp = 0
	state.loaded = true
	-- XP won by the warm-up waves fought before the profile arrived is kept on top of the saved squad.
	if earnedXp > 0 then
		grantXp(state, earnedXp)
	end
	if currentStage(state) ~= previousStage then
		state.wave = 1
		state.wavesCleared = 0
	end
	if currentStage(state) ~= previousStage or state.level ~= previousLevel then
		state.restage = true
	end
	if state.ready then
		sync(player, state)
	end
end

local function battleLoop(player: Player, state: PlayerState)
	task.spawn(loadProgress, player, state)
	local started = os.clock()
	while isActive(player, state) do
		local elapsed = os.clock() - started
		local progressSettled = state.loaded or elapsed >= PROGRESS_GRACE_SECONDS
		local clientSettled = state.ready or elapsed >= CLIENT_READY_GRACE_SECONDS
		if progressSettled and clientSettled then
			break
		end
		task.wait()
	end
	while isActive(player, state) do
		local encounter = state.encounter
		local pending = if encounter then nil else state.pendingStage
		if pending then
			state.pendingStage = nil
		end
		state.restage = false
		local result: Result? = nil
		if encounter then
			encounter.started = true
			local rounds: number
			local allAlliesAlive: boolean?
			result, rounds, allAlliesAlive = runBattle(player, state, "story", encounter.stage, encounter)
			state.encounter = nil
			local damage = 0
			for _, enemy in encounter.enemies do
				damage += math.max(enemy.maxHp - math.max(enemy.hp, 0), 0)
			end
			encounter.done(result, rounds, damage, allAlliesAlive)
		elseif pending then
			result = runBattle(player, state, "story", pending)
		else
			result = runBattle(player, state, "idle", currentStage(state))
		end
		local gap = if result == "interrupted" then RESTAGE_GAP_SECONDS else BattleConfig.BETWEEN_BATTLES_SECONDS
		if not pause(player, state, gap) then
			break
		end
	end
end

local function onPlayerAdded(player: Player)
	local state: PlayerState = {
		coinCarry = 0,
		coinsOwed = 0,
		level = 1,
		xp = 0,
		highestCleared = 0,
		wave = 1,
		wavesCleared = 0,
		speed = 1,
		ready = false,
		loaded = false,
		inStory = false,
		pendingStage = nil,
		encounter = nil,
		restage = false,
		unsavedXp = 0,
		lastChallenge = 0,
		resend = nil,
	}
	states[player] = state
	-- Refresh the next battle preview when the lineup or unlocked farm world changes.
	local function refreshPreview()
		if states[player] == state and state.ready then
			sync(player, state)
		end
	end
	player:GetAttributeChangedSignal("MurimLineup"):Connect(refreshPreview)
	player:GetAttributeChangedSignal(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE):Connect(refreshPreview)
	task.spawn(battleLoop, player, state)
end

remotes[BattleRemotes.RequestSync].OnServerEvent:Connect(function(player: Player)
	local state = states[player]
	if not state then
		return
	end
	state.ready = true
	sync(player, state)
	local resend = state.resend
	if resend then
		resend()
	end
end)

remotes[BattleRemotes.SetSpeed].OnServerEvent:Connect(function(player: Player, speed: unknown)
	local state = states[player]
	if not state or type(speed) ~= "number" or not table.find(BattleRemotes.SPEEDS, speed) then
		return
	end
	state.speed = speed
	sync(player, state)
end)

remotes[BattleRemotes.ChallengeStage].OnServerEvent:Connect(function(player: Player, stage: unknown)
	local state = states[player]
	if not state or type(stage) ~= "number" or stage ~= math.floor(stage) then
		return
	end
	if not state.loaded or stage < 1 or stage > currentStage(state) or state.inStory or state.pendingStage then
		return
	end
	if state.encounter then
		return
	end
	local now = os.clock()
	if now - state.lastChallenge < 1 then
		return
	end
	state.lastChallenge = now
	state.pendingStage = stage
end)

StageService.bindBattle({
	grantXp = function(player: Player, amount: number): (boolean, number?)
		local state = states[player]
		if not state or not state.loaded then
			return false, nil
		end
		local leveled = grantXp(state, amount)
		sync(player, state)
		return true, leveled
	end,
	resetProgress = function(player: Player, startCleared: number): boolean
		local state = states[player]
		if not state or not state.loaded or state.inStory or state.pendingStage then
			return false
		end
		state.highestCleared = startCleared
		state.level = 1
		state.xp = 0
		state.unsavedXp = 0
		state.wave = 1
		state.wavesCleared = 0
		state.restage = true
		sync(player, state)
		return true
	end,
})

-- ServerStorage.ArenaBattleBridge.RunStoryline:Invoke(player, stage, stageName, enemies, boost?, ruleId?, campaignStageId?)
-- Returns (result?, rounds, damage, allAlliesAlive?).
-- (server-only). Interrupts the idle wave, streams the Storyline stage to the player's arena and yields
-- until it ends. Returns nil when it was not fought: the player is gone, an arena Story fight is running or
-- queued, another Storyline stage is queued, or the fight did not start within STORYLINE_START_SECONDS
-- (the client has stopped waiting by then, so the stage must never be fought late).
local bridge = Instance.new("Folder")
bridge.Name = "ArenaBattleBridge"
local runStoryline = Instance.new("BindableFunction")
runStoryline.Name = "RunStoryline"
runStoryline.OnInvoke = function(
	player: Player,
	stage: number,
	stageName: string,
	enemies: { Unit },
	boost: BattleConfig.Boost?,
	ruleId: CampaignBattleRules.RuleId?,
	campaignStageId: string?
): (Result?, number, number, boolean?)
	local state = states[player]
	if not state or state.encounter or state.inStory or state.pendingStage then
		return nil, 0, 0, nil
	end
	local finished = false
	local outcome: Result? = nil
	local endedOn = 0
	local dealt = 0
	local allAlliesAlive: boolean? = nil
	local queuedAt = os.clock()
	local encounter: Encounter = {
		started = false,
		stage = stage,
		stageName = stageName,
		enemies = enemies,
		boost = boost,
		ruleId = ruleId,
		campaignStageId = campaignStageId,
		done = function(result: Result?, rounds: number, damage: number, survived: boolean?)
			outcome, endedOn, dealt, allAlliesAlive, finished = result, rounds, damage, survived, true
		end,
	}
	state.encounter = encounter
	while not finished do
		if states[player] ~= state then
			-- The player left; the battle loop is gone and will never call `done`.
			return nil, 0, 0, nil
		end
		if not encounter.started and os.clock() - queuedAt > STORYLINE_START_SECONDS then
			if state.encounter == encounter then
				state.encounter = nil
			end
			return nil, 0, 0, nil
		end
		task.wait(0.1)
	end
	return outcome, endedOn, dealt, allAlliesAlive
end
runStoryline.Parent = bridge
bridge.Parent = ServerStorage

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	states[player] = nil
end)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end
