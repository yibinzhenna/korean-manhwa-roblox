--!strict

-- Server-authoritative hero gear and the Spirit Iron wallet (see GearConfig / EconomyConfig).
-- Clients only send (action, ids); costs, ownership and stats are checked here.
--
-- Wiring:
--   HeroLineupService calls `GearService.bindHeroes(isOwned, onChanged)` once and
--   `GearService.applyToTeam(player, result)` after BondConfig.computeTeam, so gear counts toward Team Power.
--   AutoBattleService calls `GearService.grantArenaRewards(player, mode, stage, firstClear)` on each victory.
-- Saved as the profile key `heroGear`.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BondConfig = require(ReplicatedStorage.BondConfig)
local EconomyConfig = require(ReplicatedStorage.EconomyConfig)
local GearConfig = require(ReplicatedStorage.GearConfig)
local GearRemotes = require(ReplicatedStorage.GearRemotes)
local HeroRoster = require(ReplicatedStorage.HeroRoster)

local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local BountyProgress = require(script.Parent.Parent.Bounties.BountyProgress)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)

type Armory = GearConfig.Armory

local SECTION_NAME = "heroGear"
local ACTION_COOLDOWN = 0.12
local Actions = GearRemotes.Actions

local GearService = {}

local states: { [Player]: Armory } = {}
local lastAction: { [Player]: number } = {}
local syncRemote: RemoteEvent
local started = false

local ownershipCheck: ((Player, string) -> boolean)? = nil
local changedCallback: ((Player) -> ())? = nil

function GearService.bindHeroes(isOwned: (Player, string) -> boolean, onChanged: (Player) -> ())
	ownershipCheck = isOwned
	changedCallback = onChanged
end

local function isHeroOwned(player: Player, heroId: string): boolean
	local check = ownershipCheck
	return check ~= nil and check(player, heroId)
end

local function onEquipmentChanged(player: Player)
	local callback = changedCallback
	if callback then
		callback(player)
	end
end

-- Adds each deployed hero's flat gear stats to a BondConfig.computeTeam result in place and recomputes CP.
function GearService.applyToTeam(player: Player, result: BondConfig.TeamResult)
	local armory = states[player]
	if not armory then
		return
	end
	local cp = 0
	for key, stats in result.heroStats do
		local def = HeroRoster.getHero(key)
		local heroId = if armory.heroes[key] then key elseif def and def.awakensFrom then def.awakensFrom else key
		local bonus = GearConfig.getHeroBonus(armory.heroes[heroId])
		for _, stat in HeroRoster.STAT_ORDER do
			stats[stat] += bonus[stat]
			result.stats[stat] += bonus[stat]
		end
		cp += HeroRoster.computeCP(stats)
	end
	result.cp = cp
end

local function sync(player: Player, notice: GearRemotes.Notice?)
	local armory = states[player]
	if not armory then
		return
	end
	player:SetAttribute(EconomyConfig.BALANCE_ATTRIBUTE, armory.spiritIron)
	syncRemote:FireClient(player, armory, notice)
end

local function reply(player: Player, ok: boolean, text: string)
	sync(player, { ok = ok, text = text })
end

function GearService.grantArenaRewards(player: Player, mode: string, stage: number, firstClear: boolean)
	local armory = states[player]
	if not armory then
		return
	end
	local amount = if mode == "story"
		then EconomyConfig.getStageClearReward(stage, firstClear)
		else EconomyConfig.getWaveReward(stage)
	armory.spiritIron = math.min(armory.spiritIron + amount, GearConfig.MAX_SPIRIT_IRON)
	sync(player)
end

-- Server-only. `count` idle Spirit Iron caches at `stage`'s idle-wave rate, in one grant and one sync.
function GearService.grantIdleCaches(player: Player, stage: number, count: number)
	local armory = states[player]
	if not armory or count ~= count or count <= 0 then
		return
	end
	local amount = EconomyConfig.getWaveReward(stage) * math.floor(count)
	armory.spiritIron = math.min(armory.spiritIron + amount, GearConfig.MAX_SPIRIT_IRON)
	sync(player)
end

-- Server-only flat Spirit Iron grant (e.g. Daily Bounties). Returns false when the armory is not loaded.
function GearService.grantSpiritIron(player: Player, amount: number): boolean
	local armory = states[player]
	if not armory or amount ~= amount or amount <= 0 then
		return false
	end
	armory.spiritIron = math.min(armory.spiritIron + math.floor(amount), GearConfig.MAX_SPIRIT_IRON)
	sync(player)
	return true
end

local function heroName(heroId: string): string
	local def = HeroRoster.getHero(heroId)
	return if def then def.name else heroId
end

local function getSlot(armory: Armory, heroId: string, slotId: string): GearConfig.SlotState
	local heroGear = armory.heroes[heroId]
	if not heroGear then
		heroGear = {}
		armory.heroes[heroId] = heroGear
	end
	local slot = heroGear[slotId]
	if not slot then
		slot = { item = "", refine = 0 }
		heroGear[slotId] = slot
	end
	return slot
end

local function returnToInventory(armory: Armory, itemId: string)
	if itemId ~= "" then
		armory.inventory[itemId] = (armory.inventory[itemId] or 0) + 1
	end
end

local function forge(player: Player, armory: Armory, itemId: unknown)
	local item = GearConfig.getItem(itemId)
	if not item then
		return
	end
	local owned = armory.inventory[item.id] or 0
	if owned >= GearConfig.MAX_ITEM_COUNT then
		return
	end
	if armory.spiritIron < item.forgeCost then
		reply(player, false, `Forging {item.name} needs {item.forgeCost} {EconomyConfig.CURRENCY_NAME}.`)
		return
	end
	armory.spiritIron -= item.forgeCost
	armory.inventory[item.id] = owned + 1
	BountyProgress.record(player, "forge")
	reply(player, true, `Forged {item.name}.`)
end

local function equip(player: Player, armory: Armory, heroId: unknown, itemId: unknown)
	local item = GearConfig.getItem(itemId)
	if typeof(heroId) ~= "string" or not item or not isHeroOwned(player, heroId) then
		return
	end
	local owned = armory.inventory[item.id] or 0
	if owned <= 0 then
		reply(player, false, `Forge {item.name} first.`)
		return
	end
	local slot = getSlot(armory, heroId, item.slot)
	if slot.item == item.id then
		return
	end
	if owned > 1 then
		armory.inventory[item.id] = owned - 1
	else
		armory.inventory[item.id] = nil
	end
	returnToInventory(armory, slot.item)
	slot.item = item.id
	onEquipmentChanged(player)
	reply(player, true, `{heroName(heroId)} equipped {item.name}.`)
end

local function unequip(player: Player, armory: Armory, heroId: unknown, slotId: unknown)
	if typeof(heroId) ~= "string" or not GearConfig.isSlot(slotId) or not isHeroOwned(player, heroId) then
		return
	end
	local slot = getSlot(armory, heroId, slotId :: string)
	if slot.item == "" then
		return
	end
	returnToInventory(armory, slot.item)
	slot.item = ""
	onEquipmentChanged(player)
	reply(player, true, `Returned to the armory.`)
end

local function upgrade(player: Player, armory: Armory, heroId: unknown, slotId: unknown)
	if typeof(heroId) ~= "string" or not GearConfig.isSlot(slotId) or not isHeroOwned(player, heroId) then
		return
	end
	local slot = getSlot(armory, heroId, slotId :: string)
	local item = GearConfig.getItem(slot.item)
	if not item then
		reply(player, false, "Equip an item before refining.")
		return
	end
	local cost = GearConfig.getRefineCost(slot.refine, item.tier)
	if not cost then
		reply(player, false, `{item.name} is fully refined.`)
		return
	end
	if armory.spiritIron < cost then
		reply(player, false, `Refining needs {cost} {EconomyConfig.CURRENCY_NAME}.`)
		return
	end
	armory.spiritIron -= cost
	slot.refine += 1
	BountyProgress.record(player, "forge")
	onEquipmentChanged(player)
	reply(player, true, `{heroName(heroId)}'s {item.name} refined to +{slot.refine}.`)
end

local function upgradeAll(player: Player, armory: Armory, heroId: unknown)
	if typeof(heroId) ~= "string" or not isHeroOwned(player, heroId) then
		return
	end
	local heroGear = armory.heroes[heroId]
	local plan = GearConfig.planRefineAll(heroGear, armory.spiritIron)
	if not heroGear or plan.levels == 0 then
		local open = GearConfig.planRefineAll(heroGear, math.huge).levels > 0
		reply(
			player,
			false,
			if open
				then `Not enough {EconomyConfig.CURRENCY_NAME} for another refine.`
				else "Nothing equipped is left to refine."
		)
		return
	end
	armory.spiritIron -= plan.cost
	for slotId, refine in plan.refine do
		heroGear[slotId].refine = refine
	end
	BountyProgress.record(player, "forge", plan.levels)
	AnalyticsHook.record(player, "GearRefineAll", plan.levels)
	onEquipmentChanged(player)
	reply(
		player,
		true,
		`{heroName(heroId)}'s gear refined {plan.levels} {if plan.levels == 1 then "time" else "times"} for {plan.cost} {EconomyConfig.CURRENCY_NAME}.`
	)
end

local handlers: { [string]: (Player, Armory, ...any) -> () } = {
	[Actions.Forge] = forge,
	[Actions.Equip] = equip,
	[Actions.Unequip] = unequip,
	[Actions.Upgrade] = upgrade,
	[Actions.UpgradeAll] = upgradeAll,
	[Actions.Sync] = function(player: Player)
		sync(player)
	end,
}

local function onAction(player: Player, action: unknown, ...: unknown)
	local armory = states[player]
	if not armory or typeof(action) ~= "string" then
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
	handler(player, armory, ...)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local armory = states[player]
	if armory then
		profile.heroGear = GearConfig.sanitize(armory)
	end
end

local function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent ~= Players or states[player] then
		return
	end
	states[player] = GearConfig.sanitize(profile.heroGear)
	onEquipmentChanged(player)
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastAction[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(GearRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = GearRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "GearRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { GearRemotes.ACTION, GearRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[GearRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[GearRemotes.SYNC]
end

function GearService.start()
	if started then
		return
	end
	started = true
	syncRemote = createRemotes()
	PlayerData.registerSection(SECTION_NAME, writeProfile)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
end

return GearService
