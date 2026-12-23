--!strict

-- Server-authoritative Murim Heroes: roster ownership, 5-slot lineups (4 team presets), levels, gear,
-- star-ups, ascension, shard recruiting and Archive milestones. Publishes the active team's bond-adjusted totals
-- as Player attributes (see HeroLineupRemotes.Attributes) for battle systems to read.
--
-- Coin costs draw first from the Archive Coin reserve, then from story Coins through
-- ServerStorage.StoryEconomyBridge.SpendCoins. Hero state is saved as the optional profile key `heroes`
-- (see Lineup/LineupSaveData). Summoned heroes arrive through ServerStorage.HeroLineupBridge.GrantSummons
-- (see createBridge).

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")

local BondConfig = require(ReplicatedStorage.BondConfig)
local CollectionConfig = require(ReplicatedStorage.Shared.CollectionConfig)
local AllianceConfig = require(ReplicatedStorage.Shared.AllianceConfig)
local BeastConfig = require(ReplicatedStorage.Shared.BeastConfig)
local FormationConfig = require(ReplicatedStorage.Shared.FormationConfig)
local MeridianConfig = require(ReplicatedStorage.Shared.MeridianConfig)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local HeroLineupRemotes = require(ReplicatedStorage.HeroLineupRemotes)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local HeroUpgradeConfig = require(ReplicatedStorage.HeroUpgradeConfig)

local AnalyticsHook = require(ServerScriptService.Analytics.AnalyticsHook)
local RebirthBonus = require(ServerScriptService.Rebirth.RebirthBonus)
local LineupBattleSquad = require(ServerScriptService.Lineup.LineupBattleSquad)
local LineupSaveData = require(ServerScriptService.Lineup.LineupSaveData)
local PlayerData = require(ServerScriptService.Persistence.PlayerData)
local SummonTransaction = require(ServerScriptService.Summoning.SummonTransaction)

type Snapshot = HeroLineupRemotes.Snapshot
type HeroState = HeroLineupRemotes.HeroView

type PlayerState = {
	heroes: { [string]: HeroState },
	shards: { [string]: number },
	teams: { { string } },
	activeTeam: number,
	reserveGold: number,
	reserveGems: number,
	archiveClaimed: { boolean },
	meridians: number,
	formation: number,
	beast: number,
	beastLevel: number,
	awakened: { [string]: boolean },
}

local Actions = HeroLineupRemotes.Actions
local Attributes = HeroLineupRemotes.Attributes
local EMPTY = HeroLineupRemotes.EMPTY_SLOT
local TEAM_SIZE = HeroRoster.TEAM_SIZE
local TEAM_COUNT = HeroRoster.TEAM_COUNT
local ACTION_COOLDOWN = 0.12
local SAVE_SECTION = "heroes"
local MAX_GRANTS_PER_CALL = 10
local MAX_SHARDS_PER_GRANT = 1000

local states: { [Player]: PlayerState } = {}
local lastAction: { [Player]: number } = {}
local actionRemote: RemoteEvent
local syncRemote: RemoteEvent
local spendCoinsFunction: BindableFunction? = nil

local function createRemotes()
	local folder = ReplicatedStorage:FindFirstChild(HeroLineupRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = HeroLineupRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "HeroLineupRemotes folder missing")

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
	actionRemote = ensure(HeroLineupRemotes.ACTION)
	syncRemote = ensure(HeroLineupRemotes.SYNC)
end

export type SummonGrant = { heroId: string, isNew: boolean, shardsGained: number, shardsOwned: number, stars: number }

local sync: (Player, HeroLineupRemotes.Notice?) -> ()

local function validatedGrants(requests: unknown): { SummonTransaction.Request }?
	if typeof(requests) ~= "table" then
		return nil
	end
	local list = requests :: { any }
	if #list == 0 or #list > MAX_GRANTS_PER_CALL then
		return nil
	end
	for _, request in list do
		if typeof(request) ~= "table" or not HeroRoster.isHero(request.heroId) then
			return nil
		end
		local shards = request.shards
		if
			typeof(shards) ~= "number"
			or shards ~= math.floor(shards)
			or shards < 0
			or shards > MAX_SHARDS_PER_GRANT
		then
			return nil
		end
	end
	return list
end

local function applyGrants(
	heroes: { [string]: HeroState },
	shards: { [string]: number },
	list: { SummonTransaction.Request }
): { SummonGrant }
	local grants: { SummonGrant } = {}
	for _, request in list do
		local heroId = request.heroId
		local isNew = heroes[heroId] == nil
		if isNew then
			heroes[heroId] = { level = 1, stars = 1, gear = HeroRoster.createGear(), ascension = 0 }
		else
			shards[heroId] = (shards[heroId] or 0) + request.shards
		end
		table.insert(grants, {
			heroId = heroId,
			isNew = isNew,
			shardsGained = if isNew then 0 else request.shards,
			shardsOwned = shards[heroId] or 0,
			stars = heroes[heroId].stars,
		})
	end
	return grants
end

-- Server-only: GrantSummons:Invoke(player, { { heroId: string, shards: number } }) -> { SummonGrant }?
-- Unowned heroes join the roster; owned heroes gain `shards`. All-or-nothing: nil if anything is invalid.
local function onGrantSummons(player: Player, requests: unknown): { SummonGrant }?
	local state = states[player]
	local list = if state then validatedGrants(requests) else nil
	if not state or not list then
		return nil
	end
	local grants = applyGrants(state.heroes, state.shards, list)
	sync(player)
	return grants
end

local function prepareHallGrant(
	player: Player,
	requests: { SummonTransaction.Request }
): ((() -> ())?, { SummonGrant }?)
	local state = states[player]
	local list = if state then validatedGrants(requests) else nil
	if not state or not list then
		return nil, nil
	end
	local heroes = table.clone(state.heroes)
	local shards = table.clone(state.shards)
	local grants = applyGrants(heroes, shards, list)
	return function()
		state.heroes = heroes
		state.shards = shards
		task.defer(sync, player)
	end, grants
end

-- Server-only, read-only: GetHeroLevels:Invoke(player) -> { [heroId]: level }? (nil until the roster loads).
local function onGetHeroLevels(player: Player): { [string]: number }?
	local state = states[player]
	if not state then
		return nil
	end
	local levels: { [string]: number } = {}
	for heroId, hero in state.heroes do
		levels[heroId] = hero.level
	end
	return levels
end

local function getSpendCoins(): BindableFunction?
	if spendCoinsFunction then
		return spendCoinsFunction
	end
	local bridge = ServerStorage:WaitForChild("StoryEconomyBridge", 5)
	local spend = bridge and bridge:WaitForChild("SpendCoins", 5)
	if spend and spend:IsA("BindableFunction") then
		spendCoinsFunction = spend
		return spend
	end
	warn("[HeroLineupService] StoryEconomyBridge.SpendCoins missing; only Archive Coins can be spent")
	return nil
end

local function invokePurse(player: Player, name: string, amount: number): boolean
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild(name) else nil
	if not grant or not grant:IsA("BindableFunction") then
		return false
	end
	local ok, paid = pcall(function(): boolean
		return grant:Invoke(player, amount) == true
	end)
	return ok and paid
end

-- Archive chests used to pay into a reserve only this service could see: its Gems could not be spent at all
-- and its Coins were missing from the arena wallet. The reserve is now moved into the purse (the Coins and
-- Gems the wallet shows and everything spends). Whatever the purse cannot take yet stays in the reserve.
local function drainReserve(player: Player, state: PlayerState): boolean
	if state.reserveGold > 0 then
		local amount = math.min(state.reserveGold, 1e12)
		if invokePurse(player, "GrantCoins", amount) then
			state.reserveGold -= amount
		end
	end
	if state.reserveGems > 0 then
		local amount = math.min(state.reserveGems, 1e9)
		if invokePurse(player, "GrantGems", amount) then
			state.reserveGems -= amount
		end
	end
	return state.reserveGold == 0 and state.reserveGems == 0
end

-- Takes Coins from what is left of the Archive reserve first, then the purse. All-or-nothing.
local function spendGold(player: Player, state: PlayerState, amount: number): boolean
	if amount <= 0 then
		return true
	end
	local fromReserve = math.min(state.reserveGold, amount)
	local remainder = amount - fromReserve
	if remainder > 0 then
		local spend = getSpendCoins()
		if not spend then
			return false
		end
		local ok, paid = pcall(function(): boolean
			return spend:Invoke(player, remainder) == true
		end)
		if not ok or not paid then
			return false
		end
	end
	state.reserveGold -= fromReserve
	return true
end

local function createTeam(): { string }
	local team = {}
	for slot = 1, TEAM_SIZE do
		team[slot] = EMPTY
	end
	return team
end

local function createState(starters: { string }): PlayerState
	local state: PlayerState = {
		heroes = {},
		shards = {},
		teams = {},
		activeTeam = 1,
		reserveGold = 0,
		reserveGems = 0,
		archiveClaimed = {},
		meridians = 0,
		formation = 0,
		beast = 0,
		beastLevel = 0,
		awakened = {},
	}
	for index = 1, TEAM_COUNT do
		state.teams[index] = createTeam()
	end
	for index = 1, #HeroRoster.ArchiveMilestones do
		state.archiveClaimed[index] = false
	end
	for slot, heroId in starters do
		state.heroes[heroId] = { level = 1, stars = 1, gear = HeroRoster.createGear(), ascension = 0 }
		if slot <= TEAM_SIZE then
			state.teams[1][slot] = heroId
		end
	end
	return state
end

local function applySave(state: PlayerState, saved: LineupSaveData.SaveData)
	state.heroes = {}
	for heroId, hero in saved.heroes do
		state.heroes[heroId] = {
			level = hero.level,
			stars = hero.stars,
			gear = table.clone(hero.gear),
			ascension = hero.ascension,
			mastery = hero.mastery,
		}
	end
	state.shards = table.clone(saved.shards)
	for index, team in saved.teams do
		state.teams[index] = table.clone(team)
	end
	state.activeTeam = saved.activeTeam
	state.reserveGold = saved.reserveGold
	state.reserveGems = saved.reserveGems
	state.archiveClaimed = table.clone(saved.archiveClaimed)
	state.meridians = saved.meridians
	state.formation = saved.formation
	state.beast = saved.beast
	state.beastLevel = saved.beastLevel
end

local function toSave(state: PlayerState): LineupSaveData.SaveData
	local heroes: { [string]: LineupSaveData.SavedHero } = {}
	for heroId, hero in state.heroes do
		heroes[heroId] = {
			level = hero.level,
			stars = hero.stars,
			gear = table.clone(hero.gear),
			ascension = hero.ascension or 0,
			mastery = hero.mastery or 0,
		}
	end
	local teams = {}
	for index, team in state.teams do
		teams[index] = table.clone(team)
	end
	return {
		heroes = heroes,
		shards = table.clone(state.shards),
		teams = teams,
		activeTeam = state.activeTeam,
		reserveGold = state.reserveGold,
		reserveGems = state.reserveGems,
		archiveClaimed = table.clone(state.archiveClaimed),
		meridians = state.meridians,
		formation = state.formation,
		beast = state.beast,
		beastLevel = state.beastLevel,
	}
end

-- 傳功 The level every owned hero fights at, at least (HeroRoster.getPassedLevel).
local function passedLevel(state: PlayerState): number
	local levels = {}
	for _, hero in state.heroes do
		table.insert(levels, hero.level)
	end
	return HeroRoster.getPassedLevel(levels)
end

local function effectiveHeroId(state: PlayerState, heroId: string): string
	if state.awakened[heroId] then
		local path = HeroRoster.getAwakening(heroId)
		if path then
			return path.evolved.id
		end
	end
	return heroId
end

local function readAwakeningContext(player: Player): ({ [string]: number }, { [string]: boolean })
	local bridge = ServerStorage:FindFirstChild("StorylineBridge")
	local fn = if bridge then bridge:FindFirstChild("GetAwakeningContext") else nil
	if fn and fn:IsA("BindableFunction") then
		local ok, materials, requirements = pcall(function()
			return fn:Invoke(player)
		end)
		if ok and typeof(materials) == "table" and typeof(requirements) == "table" then
			return materials :: { [string]: number }, requirements :: { [string]: boolean }
		end
	end
	return {}, {}
end

local function spendAwakeningMaterial(player: Player, materialId: string, amount: number): boolean
	local bridge = ServerStorage:FindFirstChild("StorylineBridge")
	local fn = if bridge then bridge:FindFirstChild("SpendAwakeningMaterial") else nil
	if not (fn and fn:IsA("BindableFunction")) then
		return false
	end
	local ok, spent = pcall(function(): boolean
		return fn:Invoke(player, materialId, amount) == true
	end)
	return ok and spent
end

local function heroCP(heroId: string, hero: HeroState, passed: number, awakened: { [string]: boolean }?): number
	local id = heroId
	if awakened and awakened[heroId] then
		local path = HeroRoster.getAwakening(heroId)
		if path then
			id = path.evolved.id
		end
	end
	return HeroRoster.computeCP(
		HeroRoster.computeStats(id, math.max(hero.level, passed), hero.stars, nil, hero.ascension)
	)
end

local function countOwned(state: PlayerState): number
	local count = 0
	for _ in state.heroes do
		count += 1
	end
	return count
end

local function buildSnapshot(player: Player, state: PlayerState): Snapshot
	local heroes = {}
	for heroId, hero in state.heroes do
		heroes[heroId] = {
			level = hero.level,
			stars = hero.stars,
			gear = table.clone(hero.gear),
			ascension = hero.ascension or 0,
			mastery = hero.mastery or 0,
		}
	end
	local teams = {}
	for index, team in state.teams do
		teams[index] = table.clone(team)
	end
	local materials, requirements = readAwakeningContext(player)
	return {
		heroes = heroes,
		shards = table.clone(state.shards),
		teams = teams,
		activeTeam = state.activeTeam,
		reserveGold = state.reserveGold,
		reserveGems = state.reserveGems,
		archiveClaimed = table.clone(state.archiveClaimed),
		meridians = state.meridians,
		formation = state.formation,
		beast = state.beast,
		beastLevel = state.beastLevel,
		awakened = table.clone(state.awakened),
		awakeningMaterials = materials,
		awakeningRequirements = requirements,
	}
end

local function calculateTeam(player: Player, state: PlayerState)
	local rawTeam = state.teams[state.activeTeam]
	local team: { string } = {}
	local entries: { BondConfig.LineupEntry } = {}
	local passed = passedLevel(state)
	for slot, heroId in rawTeam do
		local effId = effectiveHeroId(state, heroId)
		team[slot] = effId
		local hero = state.heroes[heroId]
		if hero then
			table.insert(entries, {
				heroId = effId,
				level = math.max(hero.level, passed),
				stars = hero.stars,
				ascension = hero.ascension,
			})
		end
	end
	local result = BondConfig.computeTeam(entries)
	CollectionConfig.applyToTeam(result, countOwned(state))
	MeridianConfig.applyToTeam(result, state.meridians)
	FormationConfig.applyToTeam(result, state.formation, team)
	BeastConfig.applyToTeam(result, state.beast, state.beastLevel)
	AllianceConfig.applyToTeam(result, player:GetAttribute(AllianceConfig.LEVEL_ATTRIBUTE))
	RebirthBonus.applyToTeam(player, result)

	local lineup = {}
	for slot, heroId in rawTeam do
		local hero = state.heroes[heroId]
		local effId = team[slot]
		local def = HeroRoster.getHero(effId)
		local stats = result.heroStats[effId]
		if hero and def and stats then
			table.insert(lineup, {
				slot = slot,
				heroId = effId,
				name = def.name,
				faction = def.faction,
				style = def.style,
				level = math.max(hero.level, passed),
				stars = def.stars or hero.stars,
				ATK = stats.ATK,
				HP = stats.HP,
				DEF = stats.DEF,
				SPD = stats.SPD,
				CP = HeroRoster.computeCP(stats),
			})
		end
	end

	local mastery: { [string]: number } = {}
	for slot, heroId in rawTeam do
		local hero = state.heroes[heroId]
		if hero then
			mastery[team[slot]] = hero.mastery or 0
		end
	end
	return result, lineup, LineupBattleSquad.build(team, result.heroStats, mastery)
end

local function publishTeam(player: Player, state: PlayerState)
	local result, lineup, squad = calculateTeam(player, state)
	player:SetAttribute(Attributes.CP, result.cp)
	player:SetAttribute(Attributes.ATK, result.stats.ATK)
	player:SetAttribute(Attributes.HP, result.stats.HP)
	player:SetAttribute(Attributes.DEF, result.stats.DEF)
	player:SetAttribute(Attributes.SPD, result.stats.SPD)
	player:SetAttribute(Attributes.LineupJSON, HttpService:JSONEncode(lineup))
	-- An empty team leaves the attribute unset so the arena falls back to its starter squad.
	player:SetAttribute(Attributes.BattleLineup, if #squad > 0 then HttpService:JSONEncode(squad) else nil)
end

-- Server-only, read-only: fresh battle templates and effective training levels in deployment order.
local function onGetCrewDefenseInput(
	player: unknown
): { templates: { LineupBattleSquad.BattleEntry }, levels: { number } }?
	if typeof(player) ~= "Instance" or not player:IsA("Player") or player.Parent == nil then
		return nil
	end
	local state = states[player]
	if not state or player:GetAttribute(AllianceConfig.LEVEL_ATTRIBUTE) == nil or not RebirthBonus.isLoaded(player) then
		return nil
	end
	local _, lineup, squad = calculateTeam(player, state)
	if #squad == 0 or #squad ~= #lineup then
		return nil
	end
	local levels: { number } = {}
	for index, template in squad do
		local entry = lineup[index]
		if entry.heroId ~= template.id then
			return nil
		end
		levels[index] = entry.level
	end
	return { templates = squad, levels = levels }
end

local function createBridge()
	local bridge = ServerStorage:FindFirstChild("HeroLineupBridge")
	if not bridge then
		bridge = Instance.new("Folder")
		bridge.Name = "HeroLineupBridge"
		bridge.Parent = ServerStorage
	end
	assert(bridge, "HeroLineupBridge folder missing")
	local grant = bridge:FindFirstChild("GrantSummons") :: BindableFunction?
	if not grant then
		local created = Instance.new("BindableFunction")
		created.Name = "GrantSummons"
		created.Parent = bridge
		grant = created
	end
	(grant :: BindableFunction).OnInvoke = onGrantSummons
	local getLevels = bridge:FindFirstChild("GetHeroLevels") :: BindableFunction?
	if not getLevels then
		local created = Instance.new("BindableFunction")
		created.Name = "GetHeroLevels"
		created.Parent = bridge
		getLevels = created
	end
	local levelsFunction = getLevels :: BindableFunction
	levelsFunction.OnInvoke = onGetHeroLevels

	local defenseInput = bridge:FindFirstChild("GetCrewDefenseInput") :: BindableFunction?
	if defenseInput then
		defenseInput.OnInvoke = onGetCrewDefenseInput
	else
		local created = Instance.new("BindableFunction")
		created.Name = "GetCrewDefenseInput"
		created.OnInvoke = onGetCrewDefenseInput
		created.Parent = bridge
	end
end

sync = function(player: Player, notice: HeroLineupRemotes.Notice?)
	local state = states[player]
	if not state then
		return
	end
	publishTeam(player, state)
	syncRemote:FireClient(player, buildSnapshot(player, state), notice)
end

local function reply(player: Player, ok: boolean, text: string)
	sync(player, { ok = ok, text = text })
end

local function heroName(heroId: string): string
	local def = HeroRoster.getHero(heroId)
	return if def then def.name else heroId
end

local function pickWeightedHero(filter: (string) -> boolean): string?
	local total = 0
	local pool: { { id: string, weight: number } } = {}
	for _, def in HeroRoster.LaunchHeroes do
		if not HeroRoster.isLimitedExclusive(def.id) and filter(def.id) then
			local weight = HeroRoster.Rarities[def.rarity].recruitWeight
			total += weight
			table.insert(pool, { id = def.id, weight = weight })
		end
	end
	if total <= 0 then
		return nil
	end
	local roll = math.random() * total
	for _, entry in pool do
		roll -= entry.weight
		if roll <= 0 then
			return entry.id
		end
	end
	return pool[#pool].id
end

local function isSlot(value: unknown): boolean
	return typeof(value) == "number" and value == math.floor(value) and value >= 1 and value <= TEAM_SIZE
end

-- Actions ---------------------------------------------------------------------------------------

local function setActiveTeam(player: Player, state: PlayerState, index: unknown)
	if typeof(index) ~= "number" or index ~= math.floor(index) or index < 1 or index > TEAM_COUNT then
		return
	end
	state.activeTeam = index
	sync(player)
end

local function deploy(player: Player, state: PlayerState, heroId: unknown, slot: unknown)
	if typeof(heroId) ~= "string" or not state.heroes[heroId] then
		return
	end
	if slot ~= nil and not isSlot(slot) then
		return
	end
	local team = state.teams[state.activeTeam]
	local current = table.find(team, heroId)
	local target = slot :: number?
	if current then
		if target and target ~= current then
			team[current], team[target] = team[target], team[current]
			sync(player)
		end
		return
	end
	if not target then
		target = table.find(team, EMPTY)
	end
	if not target then
		reply(player, false, "Lineup is full. Remove a hero first.")
		return
	end
	team[target] = heroId
	sync(player)
end

local function removeSlot(player: Player, state: PlayerState, slot: unknown)
	if not isSlot(slot) then
		return
	end
	state.teams[state.activeTeam][slot :: number] = EMPTY
	sync(player)
end

local function removeAll(player: Player, state: PlayerState)
	state.teams[state.activeTeam] = createTeam()
	sync(player)
end

local function autoDeploy(player: Player, state: PlayerState)
	local ranked: { { id: string, cp: number } } = {}
	local passed = passedLevel(state)
	for heroId, hero in state.heroes do
		table.insert(ranked, { id = heroId, cp = heroCP(heroId, hero, passed, state.awakened) })
	end
	table.sort(ranked, function(a, b)
		if a.cp == b.cp then
			return a.id < b.id
		end
		return a.cp > b.cp
	end)
	local team = createTeam()
	for slot = 1, math.min(TEAM_SIZE, #ranked) do
		team[slot] = ranked[slot].id
	end
	state.teams[state.activeTeam] = team
	sync(player)
end

local function levelUp(player: Player, state: PlayerState, heroId: unknown, amount: unknown)
	if typeof(heroId) ~= "string" then
		return
	end
	local hero = state.heroes[heroId]
	if not hero then
		return
	end
	local cap = HeroRoster.getLevelCap(hero.stars, hero.ascension)
	local headroom = cap - hero.level
	if headroom <= 0 then
		reply(player, false, `{heroName(heroId)} is at the Lv {cap} cap. Ascend or Star Up to raise it.`)
		return
	end
	local requested: number
	if amount == "max" then
		requested = headroom
	elseif amount == 1 or amount == 10 then
		requested = math.min(amount :: number, headroom)
	else
		return
	end

	-- Greedy halving: buy the largest affordable block of levels, then smaller blocks.
	local startLevel = hero.level
	local remaining = requested
	local chunk = remaining
	while chunk >= 1 and remaining > 0 do
		chunk = math.min(chunk, remaining)
		local cost = HeroRoster.getLevelRangeCost(hero.level, chunk)
		if spendGold(player, state, cost) then
			hero.level += chunk
			remaining -= chunk
		else
			chunk = math.floor(chunk / 2)
		end
	end

	local gained = hero.level - startLevel
	if gained == 0 then
		reply(player, false, `Not enough Coins. Next level costs {HeroRoster.getLevelCost(hero.level)} Coins.`)
	else
		reply(player, true, `{heroName(heroId)} reached Lv {hero.level} (+{gained}).`)
	end
end

-- 齊修 Train team: spends Coins on the deployed team's levels, always raising the lowest heroes first, so
-- the team ends as even as the Coins allow. Each hero stops at its own level cap.
local function trainTeam(player: Player, state: PlayerState)
	local trainees: { { hero: any, cap: number } } = {}
	local level, top = math.huge, 0
	for _, heroId in state.teams[state.activeTeam] do
		local hero = if heroId ~= EMPTY then state.heroes[heroId] else nil
		local cap = if hero then HeroRoster.getLevelCap(hero.stars, hero.ascension) else 0
		if hero and hero.level < cap then
			table.insert(trainees, { hero = hero, cap = cap })
			level = math.min(level, hero.level)
			top = math.max(top, cap)
		end
	end
	if #trainees == 0 then
		reply(player, false, "No deployed hero can gain a level. Ascend or Star Up to raise a level cap.")
		return
	end
	local function costTo(target: number): number
		local levels, caps = {}, {}
		for index, trainee in trainees do
			levels[index], caps[index] = trainee.hero.level, trainee.cap
		end
		return HeroRoster.getTeamTrainCost(levels, caps, target)
	end

	-- Greedy halving, as in levelUp: raise the team's floor by the largest affordable step, then smaller.
	local gained = 0
	local nextCost = HeroRoster.getLevelCost(level)
	local step = top - level
	while step >= 1 and level < top do
		step = math.min(step, top - level)
		local target = level + step
		local cost = costTo(target)
		if cost > 0 and not spendGold(player, state, cost) then
			step = math.floor(step / 2)
		else
			for _, trainee in trainees do
				local goal = math.min(target, trainee.cap)
				if trainee.hero.level < goal then
					gained += goal - trainee.hero.level
					trainee.hero.level = goal
				end
			end
			level = target
		end
	end
	-- The Coins left cannot lift every hero on the floor: lift them one at a time, in team order.
	for _, trainee in trainees do
		local hero = trainee.hero
		if hero.level == level and hero.level < trainee.cap then
			if not spendGold(player, state, HeroRoster.getLevelCost(hero.level)) then
				break
			end
			hero.level += 1
			gained += 1
		end
	end

	if gained == 0 then
		reply(player, false, `Not enough Coins. The next level costs {nextCost} Coins.`)
	else
		AnalyticsHook.record(player, "TeamTrain", gained)
		reply(player, true, `The team trained: +{gained} levels.`)
	end
end

local function starUp(player: Player, state: PlayerState, heroId: unknown)
	if typeof(heroId) ~= "string" then
		return
	end
	local hero = state.heroes[heroId]
	if not hero then
		return
	end
	local shardCost, goldCost = HeroRoster.getStarUpCost(hero.stars)
	if not shardCost or not goldCost then
		reply(player, false, `{heroName(heroId)} is already at {HeroRoster.MAX_STARS} stars.`)
		return
	end
	local owned = state.shards[heroId] or 0
	if owned < shardCost then
		reply(player, false, `Star Up needs {shardCost} shards (you have {owned}).`)
		return
	end
	if not spendGold(player, state, goldCost) then
		reply(player, false, `Not enough Coins. Star Up costs {goldCost} Coins.`)
		return
	end
	state.shards[heroId] = owned - shardCost
	hero.stars += 1
	reply(
		player,
		true,
		`{heroName(heroId)} rose to {hero.stars} stars. Level cap {HeroRoster.getLevelCap(hero.stars, hero.ascension)}.`
	)
end

-- Pays story Coins. False when the wallet is not there to take them.
local function grantCoins(player: Player, amount: number): boolean
	return invokePurse(player, "GrantCoins", amount)
end

-- 經脈 Opens the next acupoint for Coins. The meridian it lies on must be unlocked by Storyline progress.
local function openMeridian(player: Player, state: PlayerState)
	local point = state.meridians + 1
	local cost = MeridianConfig.cost(point)
	if not cost then
		reply(player, false, "Every acupoint is open.")
		return
	end
	local needed = MeridianConfig.stageNeeded(point)
	local cleared = player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)
	if needed > 0 and not (typeof(cleared) == "number" and cleared >= needed) then
		local name = MeridianConfig.NAMES[MeridianConfig.meridianOf(point)]
		reply(player, false, `The {name} Meridian opens after Storyline stage {needed}.`)
		return
	end
	if not spendGold(player, state, cost) then
		reply(player, false, `Not enough Coins. The next acupoint costs {cost} Coins.`)
		return
	end
	state.meridians = point
	AnalyticsHook.record(player, "MeridianOpened", point)
	reply(player, true, `Acupoint opened. {MeridianConfig.describe(point)}.`)
end

-- 靈獸 Brings out a spirit beast that Storyline progress has opened, or none (0). Free.
local function setBeast(player: Player, state: PlayerState, rawIndex: unknown)
	if rawIndex == 0 then
		state.beast = 0
		reply(player, true, "No spirit beast walks with the team.")
		return
	end
	local index = BeastConfig.sanitize(rawIndex)
	local beast = BeastConfig.get(index)
	if not beast then
		return
	end
	if not BeastConfig.isUnlocked(index, player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)) then
		reply(player, false, `The {beast.name} answers after Storyline stage {beast.stage}.`)
		return
	end
	if state.beast ~= index then
		state.beast = index
		AnalyticsHook.record(player, "BeastSet", index)
	end
	reply(player, true, `{BeastConfig.describe(index, state.beastLevel)}.`)
end

-- 靈獸 Raises the bond one level for Coins. A beast must be out, and Storyline progress gates the level.
local function feedBeast(player: Player, state: PlayerState)
	local beast = BeastConfig.get(state.beast)
	if not beast then
		reply(player, false, "Bring out a spirit beast first.")
		return
	end
	local level = state.beastLevel + 1
	local cost = BeastConfig.cost(level)
	if not cost then
		reply(player, false, "The bond with your spirit beast is complete.")
		return
	end
	local needed = BeastConfig.stageNeeded(level)
	local cleared = player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)
	if needed > 0 and not (typeof(cleared) == "number" and cleared >= needed) then
		reply(player, false, `Bond {level} opens after Storyline stage {needed}.`)
		return
	end
	if not spendGold(player, state, cost) then
		reply(player, false, `Not enough Coins. Bond {level} costs {cost} Coins.`)
		return
	end
	state.beastLevel = level
	AnalyticsHook.record(player, "BeastFed", level)
	reply(player, true, `{BeastConfig.describe(state.beast, level)}.`)
end

-- 陣法 Puts the team in a formation that Storyline progress has opened, or in none (0). Free.
local function setFormation(player: Player, state: PlayerState, rawIndex: unknown)
	if rawIndex == 0 then
		state.formation = 0
		reply(player, true, "The team fights in no formation.")
		return
	end
	local index = FormationConfig.sanitize(rawIndex)
	local formation = FormationConfig.get(index)
	if not formation or index ~= rawIndex then
		return
	end
	if not FormationConfig.isUnlocked(index, player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)) then
		reply(player, false, `{formation.name} opens after Storyline stage {formation.stage}.`)
		return
	end
	if state.formation ~= index then
		state.formation = index
		AnalyticsHook.record(player, "FormationSet", index)
	end
	reply(player, true, `{formation.name} formation: {FormationConfig.describe(index)}.`)
end

-- 化魂 Shards of a hero at max stars have no other use: all of them are exchanged for Coins at once.
local function exchange(player: Player, state: PlayerState, heroId: unknown)
	if typeof(heroId) ~= "string" then
		return
	end
	local hero = state.heroes[heroId]
	if not hero then
		return
	end
	if hero.stars < HeroRoster.MAX_STARS then
		reply(player, false, `{heroName(heroId)} still needs these shards to Star Up.`)
		return
	end
	local owned = state.shards[heroId] or 0
	local path = HeroRoster.getAwakening(heroId)
	local reserve = if path and not state.awakened[heroId] then path.shardCost else 0
	local sellable = math.max(0, owned - reserve)
	local coins = HeroRoster.getShardExchange(heroId, sellable)
	if coins <= 0 then
		if reserve > 0 and owned > 0 then
			reply(player, false, `{heroName(heroId)} needs {reserve} shards reserved for Awakening.`)
		else
			reply(player, false, `No {heroName(heroId)} shards to exchange.`)
		end
		return
	end
	-- Taken before the payment, given back if it fails: the same shards are never paid twice.
	state.shards[heroId] = owned - sellable
	if not grantCoins(player, coins) then
		state.shards[heroId] = (state.shards[heroId] or 0) + sellable
		reply(player, false, "The exchange could not be paid. Try again.")
		return
	end
	AnalyticsHook.record(player, "ShardExchange", sellable)
	reply(player, true, `Exchanged {sellable} {heroName(heroId)} shards for {coins} Coins.`)
end

-- 散功 Reset: a hero goes back to Lv 1 and the Coins its levels cost are returned in full. Stars, gear and
-- ascensions stay. For Coins spent on a hero who has since left the team.
local function resetLevel(player: Player, state: PlayerState, heroId: unknown)
	if typeof(heroId) ~= "string" then
		return
	end
	local hero = state.heroes[heroId]
	if not hero then
		return
	end
	local level = hero.level
	local coins = HeroRoster.getResetRefund(level)
	if coins <= 0 then
		reply(player, false, `{heroName(heroId)} is at Lv 1 already.`)
		return
	end
	-- Taken before the payment, given back if it fails: the same levels are never refunded twice.
	hero.level = 1
	if not grantCoins(player, coins) then
		hero.level = math.max(hero.level, level)
		reply(player, false, "The reset could not be paid. Try again.")
		return
	end
	AnalyticsHook.record(player, "HeroReset", level)
	reply(player, true, `{heroName(heroId)} returned to Lv 1. {coins} Coins returned.`)
end

-- 參悟 Studies one more rank of the hero's technique for Coins. The hero's own trained level gates it.
local function study(player: Player, state: PlayerState, heroId: unknown)
	if typeof(heroId) ~= "string" then
		return
	end
	local hero = state.heroes[heroId]
	local technique = Techniques.get(effectiveHeroId(state, heroId), false)
	if not hero or not technique then
		return
	end
	local rank = Techniques.sanitizeMastery(hero.mastery)
	local cost = Techniques.masteryCost(rank)
	local needLevel = Techniques.masteryLevel(rank)
	if not cost or not needLevel then
		reply(player, false, `{heroName(heroId)} has mastered {technique.english}.`)
		return
	end
	if hero.level < needLevel then
		reply(player, false, `Train {heroName(heroId)} to Lv {needLevel} to study rank {rank + 1}.`)
		return
	end
	if not spendGold(player, state, cost) then
		reply(player, false, `Not enough Coins. Rank {rank + 1} costs {cost} Coins.`)
		return
	end
	hero.mastery = rank + 1
	AnalyticsHook.record(player, "TechniqueStudied", rank + 1)
	reply(
		player,
		true,
		`{technique.english} rank {rank + 1}: +{math.floor((Techniques.masteryMultiplier(rank + 1) - 1) * 100 + 0.5)}% power.`
	)
end

local function ascend(player: Player, state: PlayerState, heroId: unknown)
	if typeof(heroId) ~= "string" then
		return
	end
	local hero = state.heroes[heroId]
	if not hero then
		return
	end
	local current = HeroUpgradeConfig.clampAscension(hero.ascension)
	local cost = HeroUpgradeConfig.getAscendCost(current)
	if not cost then
		reply(player, false, `{heroName(heroId)} has reached the final ascension.`)
		return
	end
	local cap = HeroRoster.getLevelCap(hero.stars, current)
	if hero.level < cap then
		reply(player, false, `Reach Lv {cap} before ascending.`)
		return
	end
	local needStars = HeroUpgradeConfig.getRequiredStars(current)
	if hero.stars < needStars then
		reply(player, false, `Ascending again needs {needStars} stars. Star Up first.`)
		return
	end
	if not spendGold(player, state, cost) then
		reply(player, false, `Not enough Coins. Ascending costs {cost} Coins.`)
		return
	end
	hero.ascension = current + 1
	reply(
		player,
		true,
		`{heroName(heroId)} broke through to the {HeroUpgradeConfig.getTierName(hero.ascension)}. Level cap {HeroRoster.getLevelCap(
			hero.stars,
			hero.ascension
		)}.`
	)
end

local function unlock(player: Player, state: PlayerState, heroId: unknown)
	if typeof(heroId) ~= "string" or state.heroes[heroId] then
		return
	end
	local def = HeroRoster.getHero(heroId)
	if not def then
		return
	end
	local need = HeroRoster.Rarities[def.rarity].unlockShards
	local owned = state.shards[heroId] or 0
	if owned < need then
		reply(player, false, `{def.name} needs {need} shards to unlock (you have {owned}).`)
		return
	end
	state.shards[heroId] = owned - need
	state.heroes[heroId] = { level = 1, stars = 1, gear = HeroRoster.createGear(), ascension = 0 }
	reply(player, true, `{def.name} joined your roster.`)
end

local function recruit(player: Player, state: PlayerState, currency: unknown)
	if currency == "gems" then
		if state.reserveGems < HeroRoster.RECRUIT_GEM_COST then
			reply(player, false, `Recruiting costs {HeroRoster.RECRUIT_GEM_COST} Jade Gems.`)
			return
		end
		state.reserveGems -= HeroRoster.RECRUIT_GEM_COST
	elseif currency == "gold" then
		if not spendGold(player, state, HeroRoster.RECRUIT_GOLD_COST) then
			reply(player, false, `Recruiting costs {HeroRoster.RECRUIT_GOLD_COST} Coins.`)
			return
		end
	else
		return
	end
	local heroId = pickWeightedHero(function()
		return true
	end) :: string
	state.shards[heroId] = (state.shards[heroId] or 0) + HeroRoster.RECRUIT_SHARDS
	reply(player, true, `Recruited {HeroRoster.RECRUIT_SHARDS} shards of {heroName(heroId)}.`)
end

local function claimArchive(player: Player, state: PlayerState)
	local owned = countOwned(state)
	for index, milestone in HeroRoster.ArchiveMilestones do
		if not state.archiveClaimed[index] and owned >= milestone.owned then
			state.archiveClaimed[index] = true
			state.reserveGold += milestone.gold
			state.reserveGems += milestone.gems
			drainReserve(player, state)
			local shardHero = pickWeightedHero(function(heroId)
				return state.heroes[heroId] == nil
			end) or pickWeightedHero(function()
				return true
			end) :: string
			state.shards[shardHero] = (state.shards[shardHero] or 0) + milestone.shards
			reply(
				player,
				true,
				`Archive {milestone.owned}/16 chest: +{milestone.gold} Coins, +{milestone.gems} Jade Gems, +{milestone.shards} {heroName(
					shardHero
				)} shards.`
			)
			return
		end
	end
	reply(player, false, "No Archive reward ready. Collect more heroes.")
end

-- 6* S+ Awakening evolution: spends Act 6 series materials (from TowerCampaign) + shards to unlock the evolved form.
local function awaken(player: Player, state: PlayerState, heroId: unknown)
	if typeof(heroId) ~= "string" then
		return
	end
	local hero = state.heroes[heroId]
	if not hero then
		return
	end
	local path = HeroRoster.getAwakening(heroId)
	if not path then
		reply(player, false, `{heroName(heroId)} does not have an Awakening evolution.`)
		return
	end
	if state.awakened[heroId] then
		reply(player, false, `{path.evolved.name} is already Awakened.`)
		return
	end
	if (path.evolved.stars or 0) > HeroRoster.MAX_STARS and hero.stars < HeroRoster.MAX_STARS then
		reply(player, false, `Star Up {heroName(heroId)} to {HeroRoster.MAX_STARS}★ before 6★ Awakening.`)
		return
	end
	local materials, requirements = readAwakeningContext(player)
	if not HeroRoster.canAwaken(heroId, requirements) then
		reply(player, false, `Clear Lookism Act 6 (Legend Trial) before awakening {heroName(heroId)}.`)
		return
	end
	local ownedShards = state.shards[heroId] or 0
	if ownedShards < path.shardCost then
		reply(player, false, `Need {path.shardCost} {heroName(heroId)} shards ({ownedShards} owned).`)
		return
	end
	local matDef = TowerCampaignConfig.getMaterial(path.materialId)
	local matName = if matDef then matDef.name else path.materialId
	local ownedMat = materials[path.materialId] or 0
	if ownedMat < path.materialCost then
		reply(player, false, `Need {path.materialCost} {matName} from Act 6 ({ownedMat} owned).`)
		return
	end
	if not spendAwakeningMaterial(player, path.materialId, path.materialCost) then
		reply(player, false, `Could not spend {path.materialCost} {matName}. Try again.`)
		return
	end
	state.shards[heroId] = ownedShards - path.shardCost
	state.awakened[heroId] = true
	AnalyticsHook.record(player, "HeroAwakened", path.evolved.stars or 6)
	local tierLabel = if path.evolved.stars and path.evolved.tier
		then `{path.evolved.stars}* {path.evolved.tier}`
		else "Awakened"
	reply(player, true, `{heroName(heroId)} awakened into {path.evolved.name} ({tierLabel})!`)
end

local handlers: { [string]: (Player, PlayerState, ...any) -> () } = {
	[Actions.SetActiveTeam] = setActiveTeam,
	[Actions.Deploy] = deploy,
	[Actions.RemoveSlot] = removeSlot,
	[Actions.RemoveAll] = removeAll,
	[Actions.Auto] = autoDeploy,
	[Actions.Level] = levelUp,
	[Actions.TrainTeam] = trainTeam,
	[Actions.StarUp] = starUp,
	[Actions.Awaken] = awaken,
	[Actions.Exchange] = exchange,
	[Actions.ResetLevel] = resetLevel,
	[Actions.OpenMeridian] = openMeridian,
	[Actions.Study] = study,
	[Actions.SetFormation] = setFormation,
	[Actions.SetBeast] = setBeast,
	[Actions.FeedBeast] = feedBeast,
	[Actions.Ascend] = ascend,
	[Actions.Unlock] = unlock,
	[Actions.Recruit] = recruit,
	[Actions.ClaimArchive] = claimArchive,
	[Actions.Sync] = function(player: Player)
		sync(player)
	end,
}

local function onAction(player: Player, action: unknown, ...: unknown)
	local state = states[player]
	if not state or typeof(action) ~= "string" then
		return
	end
	local handler = handlers[action]
	if not handler then
		return
	end
	local now = os.clock()
	if now - (lastAction[player] or 0) < ACTION_COOLDOWN then
		return
	end
	lastAction[player] = now
	handler(player, state, ...)
end

local function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent ~= Players or states[player] then
		return
	end
	-- A partial onboarding save can set lastSeen before a lineup has been saved.
	local starters = if profile.heroes
		then {}
		elseif profile.starterDraft.status == "pending" then HeroRoster.RIFT_STARTERS
		else HeroRoster.STARTERS
	local state = createState(starters)
	if profile.heroes then
		applySave(state, profile.heroes)
	end
	if profile.awakenedHeroes then
		for heroId, flag in profile.awakenedHeroes do
			if flag == true and HeroRoster.getAwakening(heroId) ~= nil then
				state.awakened[heroId] = true
			end
		end
	end
	states[player] = state
	sync(player)
	-- 威望 The Alliance service publishes the alliance's level; the team is strengthened as it changes.
	player:GetAttributeChangedSignal(AllianceConfig.LEVEL_ATTRIBUTE):Connect(function()
		if states[player] == state then
			sync(player)
		end
	end)
	-- The purse loads on its own schedule: keep trying until it has taken the old reserve.
	for _ = 1, 30 do
		if states[player] ~= state then
			return
		end
		local had = state.reserveGold + state.reserveGems
		if drainReserve(player, state) then
			if had > 0 then
				sync(player)
			end
			return
		end
		task.wait(2)
	end
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SAVE_SECTION)
	states[player] = nil
	lastAction[player] = nil
end

PlayerData.registerSection(SAVE_SECTION, function(player: Player, profile: PlayerData.Profile)
	local state = states[player]
	if state then
		profile.heroes = toSave(state)
		profile.awakenedHeroes = table.clone(state.awakened)
	end
end)
createRemotes()
createBridge()
SummonTransaction.registerGrant(prepareHallGrant)
RebirthBonus.onChanged(function(player: Player)
	sync(player)
end)
actionRemote.OnServerEvent:Connect(onAction)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
