--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Characters = require(ReplicatedStorage.Shared.Characters)
local Realms = require(ReplicatedStorage.Shared.Realms)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)
local RemotesModule = require(ReplicatedStorage.Shared.Remotes)
local Summons = require(ReplicatedStorage.Shared.Summons)

local AlchemyService = require(script.Parent.Alchemy.AlchemyService)
local PlayerData = require(script.Parent.Persistence.PlayerData)
local RebirthBonus = require(script.Parent.Rebirth.RebirthBonus)
local SectService = require(script.Parent.Sect.SectService)

type Realm = typeof(Realms[1])

type PlayerState = {
	qi: number,
	realmIndex: number,
	isMeditating: boolean,
	lastTickTime: number,
	totalQiEarned: number,
	lastToggleTime: number,
	lastBreakthroughTime: number,
	spiritStones: number,
	-- Spirit Stones bought in the Gem shop that have reached `spiritStones` (profile.spiritStonesCredited).
	stonesCredited: number,
	ownedSummons: { [string]: number },
	qiMultiplier: number,
	lastSummonTime: number,
	ownedCharacters: { [string]: number },
	prologueCompleted: boolean,
	tutorialSummonClaimed: boolean,
	lastPrologueTime: number,
	lastTutorialSummonTime: number,
}

local playerStates: { [Player]: PlayerState } = {}

local TICK_INTERVAL = 0.5
local RATE_LIMIT_TOGGLE = 0.3
local RATE_LIMIT_BREAKTHROUGH = 0.5
local RATE_LIMIT_SUMMON = 1.0
local RATE_LIMIT_STORY_ACTION = 1.0

local function createRemotes()
	local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
	if not remotesFolder then
		remotesFolder = Instance.new("Folder")
		remotesFolder.Name = "Remotes"
		remotesFolder.Parent = ReplicatedStorage
	end

	for _, remoteName in
		{
			RemotesModule.ToggleMeditate,
			RemotesModule.RequestBreakthrough,
			RemotesModule.StateSync,
			RemotesModule.RequestSummon,
			RemotesModule.SummonResult,
			RemotesModule.CompletePrologue,
			RemotesModule.RequestTutorialSummon,
		}
	do
		if not remotesFolder:FindFirstChild(remoteName) then
			local remote = Instance.new("RemoteEvent")
			remote.Name = remoteName
			remote.Parent = remotesFolder
		end
	end
end

local function getRemote(remoteName: string): RemoteEvent
	return RemotesModule.GetRemote(remoteName)
end

local function initializePlayerState(_player: Player): PlayerState
	local now = os.clock()
	return {
		qi = 0,
		realmIndex = 1,
		isMeditating = false,
		lastTickTime = now,
		totalQiEarned = 0,
		lastToggleTime = now,
		lastBreakthroughTime = now,
		spiritStones = Summons.STARTER_GRANT,
		stonesCredited = 0,
		ownedSummons = {},
		qiMultiplier = 1.0,
		lastSummonTime = now,
		ownedCharacters = {},
		prologueCompleted = false,
		tutorialSummonClaimed = false,
		lastPrologueTime = -math.huge,
		lastTutorialSummonTime = -math.huge,
	}
end

local function getCurrentRealm(state: PlayerState): Realm
	return Realms[state.realmIndex]
end

local function getNextRealm(state: PlayerState): Realm?
	return Realms[state.realmIndex + 1]
end

local function calculateQiMultiplier(state: PlayerState): number
	local bestManualMultiplier = 1.0
	for manualId, _count in state.ownedSummons do
		local manual = Summons.getManual(manualId)
		if manual and manual.qiMultiplier > bestManualMultiplier then
			bestManualMultiplier = manual.qiMultiplier
		end
	end
	return bestManualMultiplier * Characters.calculateQiBonus(state.ownedCharacters)
end

local function applyProfile(state: PlayerState, profile: PlayerData.Profile)
	state.qi = profile.qi
	state.realmIndex = profile.realm
	-- Shop Spirit Stones the save paid Gems for but never received (every purchase before this was wired,
	-- or one made while this state was not loaded) are paid now. Crediting is by total, so it pays once.
	local credited, owed = Summons.settlePurchased(profile.spiritStonesPurchased, profile.spiritStonesCredited)
	state.spiritStones = math.min(profile.spiritStones + owed, Summons.MAX_SPIRIT_STONES)
	state.stonesCredited = credited
	state.ownedSummons = table.clone(profile.manuals)
	state.ownedCharacters = table.clone(profile.characters)
	-- Older saves can predate removal of the opening sequence.
	state.prologueCompleted = true
	state.tutorialSummonClaimed = profile.tutorialDone
	state.qiMultiplier = calculateQiMultiplier(state)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local state = playerStates[player]
	if not state then
		return
	end
	profile.qi = state.qi
	profile.realm = state.realmIndex
	profile.spiritStones = state.spiritStones
	profile.spiritStonesCredited = state.stonesCredited
	profile.manuals = table.clone(state.ownedSummons)
	profile.characters = table.clone(state.ownedCharacters)
	profile.story.prologueDone = state.prologueCompleted
	profile.tutorialDone = state.tutorialSummonClaimed
end

local function sendStateSync(player: Player, state: PlayerState)
	local currentRealm = getCurrentRealm(state)
	local nextRealm = getNextRealm(state)

	local stateData = {
		qi = state.qi,
		realmIndex = state.realmIndex,
		realmName = currentRealm.name,
		isMeditating = state.isMeditating,
		passiveQiPerSec = currentRealm.passiveQiPerSec,
		meditateQiBonus = currentRealm.meditateQiBonus,
		nextRealmName = if nextRealm then nextRealm.name else nil,
		nextRealmQiRequired = if nextRealm then nextRealm.qiRequired else nil,
		spiritStones = state.spiritStones,
		-- The Dao Tree's Qi nodes are part of the rate the HUD shows.
		qiMultiplier = state.qiMultiplier * RebirthBonus.getQi(player),
		prologueCompleted = state.prologueCompleted,
		tutorialSummonClaimed = state.tutorialSummonClaimed,
		ownedCharacters = table.clone(state.ownedCharacters),
		characterCount = Characters.countOwned(state.ownedCharacters),
		characterQiBonus = Characters.calculateQiBonus(state.ownedCharacters),
	}

	getRemote(RemotesModule.StateSync):FireClient(player, stateData)
end

local function onPlayerAdded(player: Player)
	local profile = PlayerData.waitForProfile(player)
	if not profile then
		return
	end
	local state = initializePlayerState(player)
	applyProfile(state, profile)
	playerStates[player] = state
	task.wait(0.1)
	sendStateSync(player, state)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, "cultivation")
	playerStates[player] = nil
end

local function onToggleMeditate(player: Player)
	local state = playerStates[player]
	if not state then
		return
	end

	local now = os.clock()
	if now - state.lastToggleTime < RATE_LIMIT_TOGGLE then
		return
	end

	state.lastToggleTime = now
	state.isMeditating = not state.isMeditating
	sendStateSync(player, state)
end

local function onRequestBreakthrough(player: Player)
	local state = playerStates[player]
	if not state then
		return
	end

	local now = os.clock()
	if now - state.lastBreakthroughTime < RATE_LIMIT_BREAKTHROUGH then
		return
	end

	local nextRealm = getNextRealm(state)
	if not nextRealm then
		return
	end

	if state.qi >= nextRealm.qiRequired then
		state.lastBreakthroughTime = now
		state.realmIndex += 1
		state.spiritStones += Summons.BREAKTHROUGH_REWARD
		sendStateSync(player, state)
	end
end

local function rollSummon(rng: Random, guaranteeRarePlus: boolean): string
	local totalWeight = 0
	for _, tier in Summons.RarityTiers do
		totalWeight += tier.weight
	end

	local roll = rng:NextNumber(0, totalWeight)
	local accumulator = 0
	local selectedRarity = "common"

	for _, tier in Summons.RarityTiers do
		accumulator += tier.weight
		if roll <= accumulator then
			selectedRarity = tier.id
			break
		end
	end

	if guaranteeRarePlus and selectedRarity == "common" then
		selectedRarity = "rare"
	end

	local manualsInRarity = {}
	for _, manual in Summons.Manuals do
		if manual.rarity == selectedRarity then
			table.insert(manualsInRarity, manual)
		end
	end

	if #manualsInRarity == 0 then
		return Summons.Manuals[1].id
	end

	return manualsInRarity[rng:NextInteger(1, #manualsInRarity)].id
end

local function getPullRarity(pull: Summons.SummonPull): string?
	if pull.kind == "character" then
		local character = Characters.get(pull.id)
		return if character then character.rarity else nil
	end
	local manual = Summons.getManual(pull.id)
	return if manual then manual.rarity else nil
end

local function grantPulls(player: Player, state: PlayerState, pulls: { Summons.SummonPull }, isTutorial: boolean)
	local highestRarity = "common"

	for _, pull in pulls do
		if pull.kind == "character" then
			state.ownedCharacters[pull.id] = (state.ownedCharacters[pull.id] or 0) + 1
		else
			state.ownedSummons[pull.id] = (state.ownedSummons[pull.id] or 0) + 1
		end

		local rarity = getPullRarity(pull)
		if rarity and Summons.getRarityRank(rarity) > Summons.getRarityRank(highestRarity) then
			highestRarity = rarity
		end
	end

	state.qiMultiplier = calculateQiMultiplier(state)
	sendStateSync(player, state)

	local result: Summons.SummonResult = {
		pulls = pulls,
		highestRarity = highestRarity,
		isTutorial = isTutorial,
	}
	getRemote(RemotesModule.SummonResult):FireClient(player, result)
end

local function onRequestSummon(player: Player, summonType: string)
	local state = playerStates[player]
	if not state then
		return
	end

	local now = os.clock()
	if now - state.lastSummonTime < RATE_LIMIT_SUMMON then
		return
	end

	if summonType ~= "single" and summonType ~= "multi" then
		return
	end

	local cost = if summonType == "single" then Summons.SINGLE_COST else Summons.MULTI_COST
	if state.spiritStones < cost then
		return
	end

	state.lastSummonTime = now
	state.spiritStones -= cost

	local rng = Random.new()
	local pulls: { Summons.SummonPull } = {}
	local pullCount = if summonType == "single" then 1 else Summons.MULTI_COUNT

	for i = 1, pullCount do
		local guaranteeRarePlus = summonType == "multi" and i == pullCount
		table.insert(pulls, { kind = "manual", id = rollSummon(rng, guaranteeRarePlus) })
	end

	grantPulls(player, state, pulls, false)
end

local function onCompletePrologue(player: Player)
	local state = playerStates[player]
	if not state or state.prologueCompleted then
		return
	end

	local now = os.clock()
	if now - state.lastPrologueTime < RATE_LIMIT_STORY_ACTION then
		return
	end

	state.lastPrologueTime = now
	state.prologueCompleted = true
	sendStateSync(player, state)
end

local function onRequestTutorialSummon(player: Player)
	local state = playerStates[player]
	if not state or state.tutorialSummonClaimed then
		return
	end

	local now = os.clock()
	if now - state.lastTutorialSummonTime < RATE_LIMIT_STORY_ACTION then
		return
	end

	state.lastTutorialSummonTime = now
	state.tutorialSummonClaimed = true
	player:SetAttribute(OnboardingConfig.RECRUITED_ATTRIBUTE, true)

	-- Hero Edicts are granted by SummoningService, which ignores the call unless this profile has never
	-- summoned and still holds at most the starter stack. The client does not choose the amount.
	local summoning = ServerStorage:FindFirstChild("SummoningBridge")
	local grantEdicts = if summoning then summoning:FindFirstChild("GrantTutorialEdicts") else nil
	if grantEdicts and grantEdicts:IsA("BindableEvent") then
		grantEdicts:Fire(player)
	else
		warn("[CultivationService] SummoningBridge.GrantTutorialEdicts missing; tutorial Edicts skipped")
	end

	local rng = Random.new()
	local pulls: { Summons.SummonPull } = {}
	for _ = 1, Summons.TUTORIAL_REGULAR_PULLS do
		table.insert(pulls, { kind = "manual", id = rollSummon(rng, false) })
	end
	for _, characterId in Characters.STORY_COMPANION_IDS do
		table.insert(pulls, { kind = "character", id = characterId })
	end

	grantPulls(player, state, pulls, true)
end

local function tickLoop()
	while true do
		task.wait(TICK_INTERVAL)

		local now = os.clock()
		for player, state in playerStates do
			local deltaTime = now - state.lastTickTime
			state.lastTickTime = now

			local currentRealm = getCurrentRealm(state)
			local qiGain = currentRealm.passiveQiPerSec * deltaTime

			if state.isMeditating then
				qiGain += currentRealm.meditateQiBonus * deltaTime
			end

			qiGain *= state.qiMultiplier * AlchemyService.getQiMultiplier(player, state) * RebirthBonus.getQi(player)
			qiGain += SectService.getQiPerSecond(player, state) * deltaTime
			qiGain += AlchemyService.claimQiGrant(player)

			state.qi += qiGain
			state.totalQiEarned += qiGain

			sendStateSync(player, state)
		end
	end
end

-- StoryEconomyService fires this after it has taken the Gems for a shop Spirit Stone item.
local function onSpiritStonesGranted(player: unknown, amount: unknown)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return
	end
	local state = playerStates[player :: Player]
	local stones = Summons.readGrant(amount)
	if not state or not stones then
		return -- not loaded: the purchase stays owed and is paid on the next load
	end
	state.spiritStones = math.min(state.spiritStones + stones, Summons.MAX_SPIRIT_STONES)
	state.stonesCredited += stones
	sendStateSync(player :: Player, state)
end

local function initialize()
	createRemotes()
	task.spawn(function()
		local bridge = ServerStorage:WaitForChild("StoryEconomyBridge", 30)
		local granted = bridge and bridge:WaitForChild("SpiritStonesGranted", 30)
		if granted and granted:IsA("BindableEvent") then
			granted.Event:Connect(onSpiritStonesGranted)
		else
			warn(
				"[CultivationService] StoryEconomyBridge.SpiritStonesGranted missing; shop stones wait for the next load"
			)
		end
	end)
	PlayerData.registerSection("cultivation", writeProfile)

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)

	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end

	getRemote(RemotesModule.ToggleMeditate).OnServerEvent:Connect(onToggleMeditate)
	getRemote(RemotesModule.RequestBreakthrough).OnServerEvent:Connect(onRequestBreakthrough)
	getRemote(RemotesModule.RequestSummon).OnServerEvent:Connect(onRequestSummon)
	getRemote(RemotesModule.CompletePrologue).OnServerEvent:Connect(onCompletePrologue)
	getRemote(RemotesModule.RequestTutorialSummon).OnServerEvent:Connect(onRequestTutorialSummon)

	task.spawn(tickLoop)
end

initialize()
