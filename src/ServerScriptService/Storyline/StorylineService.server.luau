--!strict

-- Server-authoritative Storyline (Act I: Hidden Dragon, Act II: Shadow Bamboo Valley, Act III: Tang Clan Citadel,
-- Act IV: Blood Lotus Rising, Act V: The Regent's Seal,
-- Act VI: Bells Over the Azure Throne, Act VII: The Crane Beyond the Passes,
-- Act VIII: The Root Beneath the Mountains, Act IX: The Stair the Living Cannot Descend,
-- Act X: The Tongue of the Bell, Act XI: A Bid in Vermilion,
-- Act XII: What Steel Remembers, Act XIII: The Ground That Walks,
-- Act XIV: The Hammer Falls, Act XV: Two Bowls, Act XVI: What the Well Forgets,
-- Act XVII: The Mirror Terrace, Act XVIII: A Ledger of People, Act XIX: The Tenth Room,
-- Act XX: Every Bell at Once, Act XXI: The Tide Keeps Its Word,
-- Act XXII: In the Hand, Act XXIII: Bought and Held, Act XXIV: The Last Summer).
-- Stage battles are fought in the arena: this service builds the stage's enemy squad and hands it to
-- ServerStorage.ArenaBattleBridge.RunStoryline (AutoBattleService), which streams the fight to the client with
-- the BattleConfig combat rules and the arena squad, and returns the outcome. Progress and rewards are decided here. First clears grant Recruitment Edicts through
-- ServerStorage.SummoningBridge.GrantEdicts and hero shards through HeroLineupBridge.GrantSummons;
-- Act II-XXIV first clears pay Coins/Gems through StoryEconomyBridge.
-- Each act's stages are rejected until every stage of the previous act is cleared (StorylineConfig.isActUnlocked).
-- Progress saves as the optional profile key `storyline` (highest stage cleared + episodes seen).

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local StorylineRemotes = require(ReplicatedStorage.Shared.StorylineRemotes)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)

local BountyProgress = require(script.Parent.Parent.Bounties.BountyProgress)
local CampaignBattleRules = require(script.Parent.Parent.CampaignBattleRules)
local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local FeatProgress = require(script.Parent.Parent.Feats.FeatProgress)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)

type Progress = StorylineConfig.Progress
type TowerProgress = TowerCampaignConfig.Progress
type DifficultyStars = TowerCampaignConfig.DifficultyStars
type ReplayDifficulty = TowerCampaignConfig.ReplayDifficulty
type TowerState = TowerProgress & {
	bestStars: TowerCampaignConfig.BestStars,
	difficultyStars: DifficultyStars,
	difficulties: TowerCampaignConfig.DifficultyProgress,
}
type Unit = BattleConfig.Unit
type UnitTemplate = BattleConfig.UnitTemplate

local SECTION_NAME = "storyline"
local ACTION_COOLDOWN = 0.5
local CHALLENGE_COOLDOWN = 1.5
local MAX_SQUAD_LEVEL = 10000

local Actions = StorylineRemotes.Actions

local states: { [Player]: Progress } = {}
local towerStates: { [Player]: TowerState } = {}
local lastAction: { [Player]: number } = {}
local lastChallenge: { [Player]: number } = {}
local fighting: { [Player]: boolean } = {}
local actionRemote: RemoteEvent
local syncRemote: RemoteEvent
local resultRemote: RemoteEvent

local function createRemotes()
	local folder = ReplicatedStorage:FindFirstChild(StorylineRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = StorylineRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "StorylineRemotes folder missing")

	local function ensure(name: string): RemoteEvent
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if remote then
			return remote
		end
		local created = Instance.new("RemoteEvent")
		created.Name = name
		created.Parent = folder
		return created
	end
	actionRemote = ensure(StorylineRemotes.ACTION)
	syncRemote = ensure(StorylineRemotes.SYNC)
	resultRemote = ensure(StorylineRemotes.RESULT)
end

-- Squad ------------------------------------------------------------------------------------------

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

local function positiveNumber(value: unknown): number?
	if type(value) == "number" and value == value and value > 0 and value < BattleConfig.MAX_TEMPLATE_STAT then
		return value
	end
	return nil
end

local function readTemplate(entry: unknown): UnitTemplate?
	if type(entry) ~= "table" then
		return nil
	end
	local raw = entry :: { [string]: unknown }
	local hp, atk = positiveNumber(raw.hp), positiveNumber(raw.atk)
	local name = if type(raw.name) == "string" then string.sub(raw.name, 1, 24) else nil
	if not (hp and atk and name) then
		return nil
	end
	return {
		id = if type(raw.id) == "string" then raw.id else name,
		name = name,
		faction = if type(raw.faction) == "string" then raw.faction else "jade",
		weapon = VALID_WEAPONS[if type(raw.weapon) == "string" then raw.weapon else ""] or "sword",
		role = VALID_ROLES[if type(raw.role) == "string" then raw.role else ""] or "striker",
		hp = hp,
		atk = atk,
		def = positiveNumber(raw.def) or 0,
		spd = positiveNumber(raw.spd) or 100,
		mastery = Techniques.sanitizeMastery(raw.mastery),
	}
end

-- Same squad the arena fights with: the server-written lineup attribute, else the starters.
local function readLineup(player: Player): { UnitTemplate }
	local raw = player:GetAttribute("MurimLineup")
	if type(raw) == "string" then
		local ok, decoded = pcall(function(): unknown
			return HttpService:JSONDecode(raw)
		end)
		if ok and type(decoded) == "table" then
			local lineup = {}
			for _, entry in ipairs(decoded :: { unknown }) do
				local template = readTemplate(entry)
				if template then
					table.insert(lineup, template)
				end
				if #lineup >= BattleConfig.MAX_SQUAD then
					break
				end
			end
			if #lineup > 0 then
				return lineup
			end
		end
	end
	return BattleConfig.StarterSquad
end

local function readSquadLevel(player: Player): number
	local level = player:GetAttribute("BattleSquadLevel")
	if type(level) == "number" and level == level then
		return math.clamp(math.floor(level), 1, MAX_SQUAD_LEVEL)
	end
	return 1
end

local function buildAllies(player: Player): { Unit }
	return BattleConfig.buildSquad(readLineup(player), readSquadLevel(player))
end

local function buildEnemies(stageIndex: number, hard: boolean): { Unit }
	local templates = if hard
		then StorylineConfig.buildHardEnemyTemplates(stageIndex)
		else StorylineConfig.buildEnemyTemplates(stageIndex)
	local enemies = BattleConfig.buildSquad(templates, 1)
	for slot, unit in enemies do
		unit.side = "enemy"
		unit.uid = `e{slot}`
		-- The boss's technique comes from Shared/Techniques.ByBoss, by its id.
		unit.isBoss = slot == 1
	end
	return enemies
end

local function buildTowerEnemies(stageId: string, difficulty: ReplayDifficulty?): { Unit }
	local templates = TowerCampaignConfig.buildEnemyTemplates(stageId, difficulty)
	local enemies = BattleConfig.buildSquad(templates, 1)
	for slot, unit in enemies do
		unit.side = "enemy"
		unit.uid = `e{slot}`
		unit.isBoss = slot == 1
	end
	return enemies
end

local function teamPower(player: Player): number
	local total = 0
	for _, unit in buildAllies(player) do
		total += BattleConfig.unitPower(unit)
	end
	return total
end

-- Fights the stage in the player's arena and yields until it ends. Nil when it could not be fought (the
-- arena service is missing, the player left, or a Storyline fight is already queued).
local function fightSquad(
	player: Player,
	stageNumber: number,
	stageName: string,
	enemies: { Unit },
	analyticsStage: number?,
	ruleId: CampaignBattleRules.RuleId?,
	campaignStageId: string?
): (StorylineRemotes.Outcome?, number, boolean?)
	local bridge = ServerStorage:FindFirstChild("ArenaBattleBridge")
	local run = if bridge then bridge:FindFirstChild("RunStoryline") else nil
	if not (run and run:IsA("BindableFunction")) then
		warn("[StorylineService] ArenaBattleBridge.RunStoryline missing; stage not fought")
		return nil, 0, nil
	end
	local ok, outcome, rounds, _, allAlliesAlive = pcall(function(): (unknown, unknown, unknown, unknown)
		if analyticsStage ~= nil then
			AnalyticsHook.record(player, "FirstStorylineAttempt", analyticsStage)
		end
		return run:Invoke(player, stageNumber, stageName, enemies, nil, ruleId, campaignStageId)
	end)
	if ok and (outcome == "victory" or outcome == "defeat" or outcome == "timeout") and type(rounds) == "number" then
		return outcome :: StorylineRemotes.Outcome,
			rounds,
			if typeof(allAlliesAlive) == "boolean" then allAlliesAlive else nil
	end
	return nil, 0, nil
end

local function fight(
	player: Player,
	stageIndex: number,
	stageName: string,
	hard: boolean
): (StorylineRemotes.Outcome?, number)
	local outcome, rounds =
		fightSquad(player, stageIndex, stageName, buildEnemies(stageIndex, hard), if hard then 0 else stageIndex)
	return outcome :: StorylineRemotes.Outcome?, rounds
end

-- Rewards ----------------------------------------------------------------------------------------

local function invokeEconomy(player: Player, bridgeFunction: string, amount: number?): boolean
	if not amount or amount <= 0 then
		return false
	end
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild(bridgeFunction) else nil
	if not (grant and grant:IsA("BindableFunction")) then
		warn(`[StorylineService] StoryEconomyBridge.{bridgeFunction} missing; reward skipped`)
		return false
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok or granted ~= true then
		warn(`[StorylineService] StoryEconomyBridge.{bridgeFunction} failed; reward skipped`)
		return false
	end
	return true
end

local function grantRewards(player: Player, rewards: StorylineConfig.Rewards)
	invokeEconomy(player, "GrantCoins", rewards.coins)
	invokeEconomy(player, "GrantGems", rewards.gems)

	local summoning = ServerStorage:FindFirstChild("SummoningBridge")
	local grantEdicts = if summoning then summoning:FindFirstChild("GrantEdicts") else nil
	if grantEdicts and grantEdicts:IsA("BindableEvent") and rewards.edicts > 0 then
		grantEdicts:Fire(player, rewards.edicts)
	elseif rewards.edicts > 0 then
		warn("[StorylineService] SummoningBridge.GrantEdicts missing; Edict reward skipped")
	end

	local shards = rewards.shards
	if shards then
		local lineup = ServerStorage:FindFirstChild("HeroLineupBridge")
		local grantSummons = if lineup then lineup:FindFirstChild("GrantSummons") else nil
		if grantSummons and grantSummons:IsA("BindableFunction") then
			local ok = pcall(function(): unknown
				return grantSummons:Invoke(player, { { heroId = shards.heroId, shards = shards.amount } })
			end)
			if not ok then
				warn("[StorylineService] GrantSummons failed; shard reward skipped")
			end
		else
			warn("[StorylineService] HeroLineupBridge.GrantSummons missing; shard reward skipped")
		end
	end
end

local function grantTowerRewards(player: Player, rewards: TowerCampaignConfig.Rewards)
	if rewards.coins > 0 then
		invokeEconomy(player, "GrantCoins", rewards.coins)
	end
	if rewards.gems > 0 then
		invokeEconomy(player, "GrantGems", rewards.gems)
	end
	if rewards.edicts > 0 then
		local summoning = ServerStorage:FindFirstChild("SummoningBridge")
		local grantEdicts = if summoning then summoning:FindFirstChild("GrantEdicts") else nil
		if grantEdicts and grantEdicts:IsA("BindableEvent") then
			grantEdicts:Fire(player, rewards.edicts)
		else
			warn("[StorylineService] SummoningBridge.GrantEdicts missing; Edict reward skipped")
		end
	end
end

-- Remotes ----------------------------------------------------------------------------------------

local function copyDifficultyMaps(maps: DifficultyStars): DifficultyStars
	return { hard = table.clone(maps.hard), nightmare = table.clone(maps.nightmare) }
end

local function sync(player: Player)
	local state = states[player]
	local towerState = towerStates[player]
	if not state or not towerState then
		return
	end
	local power = teamPower(player)
	if player.Parent ~= Players or states[player] ~= state or towerStates[player] ~= towerState then
		return
	end
	local snapshot: StorylineRemotes.Snapshot = {
		highestStage = state.highestStage,
		hardStage = state.hardStage,
		seenEpisodes = table.clone(state.seenEpisodes),
		teamPower = power,
		towerCampaign = {
			clearedStages = table.clone(towerState.clearedStages),
			awakeningMaterials = table.clone(towerState.awakeningMaterials),
		},
		towerCampaignBestStars = table.clone(towerState.bestStars),
		towerCampaignDifficultyStars = copyDifficultyMaps(towerState.difficultyStars),
		towerCampaignDifficulties = copyDifficultyMaps(towerState.difficulties),
		towerSupportsRequestId = true,
	}
	syncRemote:FireClient(player, snapshot)
end

local function recordStoryWin(player: Player)
	BountyProgress.record(player, "boss")
	FeatProgress.add(player, "storyWin", 1)
end

local function onChallenge(player: Player, state: Progress, stageIndex: unknown, hard: boolean)
	if typeof(stageIndex) ~= "number" or stageIndex ~= math.floor(stageIndex) then
		return
	end
	local unlocked = if hard
		then StorylineConfig.isHardStageUnlocked(state, stageIndex)
		else StorylineConfig.isStageUnlocked(state, stageIndex)
	if not unlocked then
		return
	end
	local now = os.clock()
	if now - (lastChallenge[player] or 0) < CHALLENGE_COOLDOWN then
		return
	end
	lastChallenge[player] = now
	if fighting[player] then
		return
	end

	local stage = StorylineConfig.getStage(stageIndex) :: StorylineConfig.Stage
	fighting[player] = true
	local power = teamPower(player)
	local outcome, rounds = fight(player, stageIndex, if hard then `{stage.name} · Hard` else stage.name, hard)
	fighting[player] = nil
	if not outcome or states[player] ~= state then
		return
	end
	local cleared = if hard then state.hardStage else state.highestStage
	local firstClear = outcome == "victory" and stageIndex > cleared
	local rewards = if hard then StorylineConfig.hardRewards(stageIndex) else stage.rewards
	if outcome == "victory" then
		recordStoryWin(player)
	else
		-- Where players get stuck: the value is the stage that beat them.
		AnalyticsHook.record(player, if hard then "HardLoss" else "StoryLoss", stageIndex)
	end
	if firstClear and hard then
		state.hardStage = stageIndex
		FeatProgress.reach(player, "hard", stageIndex)
		AnalyticsHook.record(player, "HardClear", stageIndex)
		grantRewards(player, rewards)
	elseif firstClear then
		state.highestStage = stageIndex
		player:SetAttribute(StorylineConfig.STAGE_ATTRIBUTE, stageIndex)
		grantRewards(player, rewards)
	end

	local result: StorylineRemotes.Result = {
		stage = stageIndex,
		hard = hard,
		outcome = outcome :: StorylineRemotes.Outcome,
		firstClear = firstClear,
		rounds = rounds,
		rewards = if firstClear then rewards else nil,
		teamPower = power,
	}
	resultRemote:FireClient(player, result)
	sync(player)
end

local function onMarkEpisodeSeen(player: Player, state: Progress, episodeId: unknown)
	if typeof(episodeId) ~= "string" then
		return
	end
	local episode = StorylineConfig.getEpisode(episodeId)
	if not episode or state.seenEpisodes[episode.id] then
		return
	end
	if not StorylineConfig.isStageUnlocked(state, episode.firstStage) then
		return
	end
	state.seenEpisodes[episode.id] = true
	sync(player)
end

local function runTowerChallenge(
	player: Player,
	towerState: TowerState,
	world: TowerCampaignConfig.World,
	stage: TowerCampaignConfig.Stage,
	requestId: number?,
	difficulty: ReplayDifficulty?
)
	local power = teamPower(player)
	if player.Parent ~= Players or towerStates[player] ~= towerState then
		return
	end
	local stageName = `{world.code} Act {stage.actNumber} · {stage.name}`
	if difficulty then
		stageName ..= ` · {TowerCampaignConfig.ReplayDifficultyNames[difficulty]}`
	end
	local ruleId: CampaignBattleRules.RuleId? = TowerCampaignConfig.ruleForStage(stage)
	-- The arena resolves the matching-series perk's world from this server-only stage ID.
	local outcome, rounds, allAlliesAlive =
		fightSquad(player, stage.globalOrder, stageName, buildTowerEnemies(stage.id, difficulty), nil, ruleId, stage.id)
	if not outcome or player.Parent ~= Players or towerStates[player] ~= towerState then
		return
	end

	local firstClear = difficulty == nil and outcome == "victory" and not towerState.clearedStages[stage.id]
	local tierFirstClear: boolean? = nil
	local paidRewards: TowerCampaignConfig.Rewards? = nil
	local attemptStars: number? = nil
	if outcome == "victory" then
		-- Commit campaign progress together before any external grant can yield.
		if firstClear then
			towerState.clearedStages[stage.id] = true
			player:SetAttribute(
				TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE,
				TowerCampaignConfig.clearedThrough(towerState)
			)
		end
		local earned = TowerCampaignConfig.starsForVictory(rounds, allAlliesAlive)
		attemptStars = earned
		if difficulty then
			local best = towerState.difficultyStars[difficulty]
			best[stage.id] = math.max(best[stage.id] or 0, earned)
			local playheads = towerState.difficulties[difficulty]
			if stage.actNumber > (playheads[world.id] or 0) then
				tierFirstClear = true
				playheads[world.id] = stage.actNumber
				local coins = TowerCampaignConfig.difficultyFirstClearCoins(stage, difficulty)
				if invokeEconomy(player, "GrantCoins", coins) then
					paidRewards = { coins = coins, gems = 0, edicts = 0, spiritIron = 0, awakeningMaterialAmount = 0 }
				end
			end
		else
			towerState.bestStars[stage.id] =
				math.max(TowerCampaignConfig.getBestStars(towerState, towerState.bestStars, stage.id), earned)
			paidRewards = TowerCampaignConfig.getRewardsForClear(stage.id, firstClear)
			if paidRewards then
				local materialId = paidRewards.awakeningMaterialId
				if materialId and paidRewards.awakeningMaterialAmount > 0 then
					local current = towerState.awakeningMaterials[materialId] or 0
					towerState.awakeningMaterials[materialId] =
						math.min(TowerCampaignConfig.MAX_MATERIAL_COUNT, current + paidRewards.awakeningMaterialAmount)
				end
			end
		end
		recordStoryWin(player)
		if not difficulty and paidRewards then
			grantTowerRewards(player, paidRewards)
		end
	end
	if player.Parent ~= Players or towerStates[player] ~= towerState then
		return
	end

	local result: StorylineRemotes.Result = {
		stage = stage.globalOrder,
		hard = false,
		outcome = outcome :: StorylineRemotes.Outcome,
		firstClear = firstClear,
		rounds = rounds,
		rewards = nil,
		teamPower = power,
		campaign = "tower",
		worldId = world.id,
		stageId = stage.id,
		towerRewards = paidRewards,
		towerAttemptStars = attemptStars,
		towerRequestId = requestId,
		towerDifficulty = difficulty,
		towerTierFirstClear = tierFirstClear,
	}
	resultRemote:FireClient(player, result)
	sync(player)
end

local function onChallengeTower(
	player: Player,
	towerState: TowerState,
	worldId: unknown,
	stageId: unknown,
	requestId: unknown,
	difficulty: ReplayDifficulty?
)
	if typeof(worldId) ~= "string" or typeof(stageId) ~= "string" or fighting[player] then
		return
	end
	if requestId ~= nil then
		if
			typeof(requestId) ~= "number"
			or not (requestId >= 1 and requestId <= StorylineRemotes.MAX_TOWER_REQUEST_ID and requestId % 1 == 0)
		then
			return
		end
	end
	local world = TowerCampaignConfig.getWorld(worldId)
	local stage = TowerCampaignConfig.getStage(stageId)
	if not world or not stage or stage.worldId ~= world.id then
		return
	end
	local unlocked = if difficulty
		then TowerCampaignConfig.isReplayUnlocked(towerState, towerState.difficulties, stage.id, difficulty)
		else TowerCampaignConfig.isStageUnlocked(towerState, stage.id)
	if not unlocked then
		return
	end
	local now = os.clock()
	if now - (lastChallenge[player] or 0) < CHALLENGE_COOLDOWN then
		return
	end
	lastChallenge[player] = now
	fighting[player] = true
	local ok, err = pcall(function(): unknown
		runTowerChallenge(player, towerState, world, stage, requestId :: number?, difficulty)
		return nil
	end)
	if towerStates[player] == towerState then
		fighting[player] = nil
	end
	if not ok then
		warn(`[StorylineService] Tower challenge failed: {err}`)
	end
end

local function onAction(player: Player, action: unknown, arg1: unknown, arg2: unknown, arg3: unknown, arg4: unknown)
	local state = states[player]
	local towerState = towerStates[player]
	if not state or not towerState or typeof(action) ~= "string" then
		return
	end
	local now = os.clock()
	if now - (lastAction[player] or 0) < ACTION_COOLDOWN then
		return
	end
	lastAction[player] = now

	if action == Actions.Sync then
		sync(player)
	elseif action == Actions.Challenge then
		onChallenge(player, state, arg1, false)
	elseif action == Actions.ChallengeHard then
		onChallenge(player, state, arg1, true)
	elseif action == Actions.MarkEpisodeSeen then
		onMarkEpisodeSeen(player, state, arg1)
	elseif action == Actions.ChallengeTower then
		onChallengeTower(player, towerState, arg1, arg2, arg3, nil)
	elseif action == Actions.ChallengeTowerDifficulty and (arg4 == "hard" or arg4 == "nightmare") then
		onChallengeTower(player, towerState, arg1, arg2, arg3, arg4)
	end
end

-- Lifecycle --------------------------------------------------------------------------------------

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local state = states[player]
	if state then
		profile.storyline = {
			highestStage = state.highestStage,
			hardStage = state.hardStage,
			seenEpisodes = table.clone(state.seenEpisodes),
		}
	end
	local towerState = towerStates[player]
	if towerState then
		profile.towerCampaign = {
			clearedStages = table.clone(towerState.clearedStages),
			awakeningMaterials = table.clone(towerState.awakeningMaterials),
		}
		profile.towerCampaignBestStars = table.clone(towerState.bestStars)
		profile.towerCampaignDifficultyStars = copyDifficultyMaps(towerState.difficultyStars)
		profile.towerCampaignDifficulties = copyDifficultyMaps(towerState.difficulties)
	end
end

local function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent == nil then
		return
	end
	states[player] = StorylineConfig.sanitize(profile.storyline)
	local progress = TowerCampaignConfig.sanitize(profile.towerCampaign)
	local difficulties = TowerCampaignConfig.sanitizeDifficulties(profile.towerCampaignDifficulties, progress)
	towerStates[player] = {
		clearedStages = progress.clearedStages,
		awakeningMaterials = progress.awakeningMaterials,
		bestStars = TowerCampaignConfig.sanitizeBestStars(profile.towerCampaignBestStars, progress),
		difficultyStars = TowerCampaignConfig.sanitizeDifficultyStars(
			profile.towerCampaignDifficultyStars,
			progress,
			difficulties
		),
		difficulties = difficulties,
	}
	player:SetAttribute(StorylineConfig.STAGE_ATTRIBUTE, states[player].highestStage)
	player:SetAttribute(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE, TowerCampaignConfig.clearedThrough(progress))
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	towerStates[player] = nil
	lastAction[player] = nil
	lastChallenge[player] = nil
	fighting[player] = nil
end

local function createBridge()
	local bridge = ServerStorage:FindFirstChild("StorylineBridge")
	if not bridge then
		bridge = Instance.new("Folder")
		bridge.Name = "StorylineBridge"
		bridge.Parent = ServerStorage
	end
	assert(bridge, "StorylineBridge folder missing")

	local existingGet = bridge:FindFirstChild("GetAwakeningContext")
	local getContext: BindableFunction
	if existingGet and existingGet:IsA("BindableFunction") then
		getContext = existingGet
	else
		getContext = Instance.new("BindableFunction")
		getContext.Name = "GetAwakeningContext"
		getContext.Parent = bridge
	end
	getContext.OnInvoke = function(player: Player): ({ [string]: number }, { [string]: boolean })
		local towerState = towerStates[player]
		if not towerState then
			return {}, {}
		end
		local requirements: { [string]: boolean } = {
			legendTrialCleared = towerState.clearedStages["world_lookism_6"] == true,
		}
		return table.clone(towerState.awakeningMaterials), requirements
	end

	local existingSpend = bridge:FindFirstChild("SpendAwakeningMaterial")
	local spendMaterial: BindableFunction
	if existingSpend and existingSpend:IsA("BindableFunction") then
		spendMaterial = existingSpend
	else
		spendMaterial = Instance.new("BindableFunction")
		spendMaterial.Name = "SpendAwakeningMaterial"
		spendMaterial.Parent = bridge
	end
	spendMaterial.OnInvoke = function(player: Player, materialId: unknown, amount: unknown): boolean
		if
			typeof(materialId) ~= "string"
			or typeof(amount) ~= "number"
			or amount ~= math.floor(amount)
			or amount <= 0
		then
			return false
		end
		local towerState = towerStates[player]
		if not towerState then
			return false
		end
		local owned = towerState.awakeningMaterials[materialId] or 0
		if owned < amount then
			return false
		end
		local remaining = owned - amount
		if remaining > 0 then
			towerState.awakeningMaterials[materialId] = remaining
		else
			towerState.awakeningMaterials[materialId] = nil
		end
		sync(player)
		return true
	end
end

createRemotes()
createBridge()
PlayerData.registerSection(SECTION_NAME, writeProfile)
actionRemote.OnServerEvent:Connect(onAction)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
