--!strict

-- 經脈 Meridian chart and 武學秘笈 martial arts manuals: the server side (profile keys `meridians` and
-- `manualTiers`). Not the Qi meditation loop, which is CultivationService.
--
-- The client can only name a node to open or a manual to raise. Everything is decided here: the id is
-- checked against MeridianConfig / ManualConfig, prerequisites and hero ownership are read from server
-- state, the cost comes from the config, and the Coins are taken through
-- ServerStorage.StoryEconomyBridge.SpendCoins (all-or-nothing) before anything is granted.
--
-- The resulting stat bonus is published as the player attribute HeroPassives.BONUS_ATTRIBUTE, which
-- AutoBattleService feeds into HeroPassives.applyToSquad.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local CultivationRemotes = require(ReplicatedStorage.Shared.CultivationRemotes)
local HeroPassives = require(ReplicatedStorage.Shared.HeroPassives)
local ManualConfig = require(ReplicatedStorage.Shared.ManualConfig)
local MeridianConfig = require(ReplicatedStorage.Shared.MeridianConfig)
local PlayerData = require(script.Parent.Persistence.PlayerData)

local SECTION_NAME = "meridians"
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 0.3

local Actions = CultivationRemotes.Actions

type State = {
	meridians: MeridianConfig.SaveData,
	manuals: ManualConfig.SaveData,
}

local states: { [Player]: State } = {}
local lastAction: { [Player]: number } = {}
-- True while a purchase is waiting on the Coins service, so a second request cannot interleave.
local busy: { [Player]: boolean } = {}
local syncRemote: RemoteEvent

local REFUSALS: { [string]: string } = {
	bad_request = "That request was not understood.",
	unknown_node = "There is no such meridian.",
	already_open = "That meridian is already open.",
	missing_prerequisite = "Open the meridians leading to it first.",
	unknown_manual = "There is no such manual.",
	hero_not_owned = "Recruit that hero before studying their manual.",
	max_tier = "That manual is already Heavenly.",
	unavailable = "Not ready yet. Try again in a moment.",
}

local function bridgeFunction(folderName: string, name: string): BindableFunction?
	local bridge = ServerStorage:FindFirstChild(folderName)
	local found = if bridge then bridge:FindFirstChild(name) else nil
	return if found and found:IsA("BindableFunction") then found else nil
end

-- Hero ids the player owns, from the lineup service. Nil when it is not ready.
local function ownedHeroes(player: Player): { [string]: boolean }?
	local getLevels = bridgeFunction("HeroLineupBridge", "GetHeroLevels")
	if not getLevels then
		return nil
	end
	local ok, levels = pcall(function(): unknown
		return getLevels:Invoke(player)
	end)
	if not ok or type(levels) ~= "table" then
		return nil
	end
	local owned: { [string]: boolean } = {}
	for heroId in levels :: { [any]: any } do
		if type(heroId) == "string" then
			owned[heroId] = true
		end
	end
	return owned
end

-- Takes exactly `cost` Coins, or nothing. "ok", "insufficient_coins" or "unavailable".
local function spendCoins(player: Player, cost: number): string
	local spend = bridgeFunction("StoryEconomyBridge", "SpendCoins")
	if not spend then
		return "unavailable"
	end
	local ok, paid = pcall(function(): unknown
		return spend:Invoke(player, cost)
	end)
	if not ok then
		return "unavailable"
	end
	return if paid == true then "ok" else "insufficient_coins"
end

local function publishBonus(player: Player, state: State)
	local bonus: HeroPassives.SquadBonus = {
		team = MeridianConfig.totalBonus(state.meridians),
		byHero = ManualConfig.bonuses(state.manuals),
	}
	player:SetAttribute(HeroPassives.BONUS_ATTRIBUTE, HttpService:JSONEncode(bonus))
end

local function sync(player: Player, notice: CultivationRemotes.Notice?)
	local state = states[player]
	if not state then
		return
	end
	local snapshot: CultivationRemotes.Snapshot = {
		opened = state.meridians.opened,
		manuals = state.manuals,
		ownedHeroes = ownedHeroes(player) or {},
	}
	syncRemote:FireClient(player, snapshot, notice)
end

local function refuse(player: Player, reason: string, text: string?)
	sync(player, { ok = false, reason = reason, text = text or REFUSALS[reason] or REFUSALS.bad_request })
end

-- Spends `cost` and, only if it was paid, runs `grant`. The player's state is locked meanwhile.
local function purchase(player: Player, state: State, cost: number, grant: () -> string)
	busy[player] = true
	local paid = spendCoins(player, cost)
	busy[player] = nil
	if states[player] ~= state then
		return
	end
	if paid == "insufficient_coins" then
		refuse(player, paid, `Not enough {MeridianConfig.CURRENCY_NAME}: this costs {cost}.`)
		return
	elseif paid ~= "ok" then
		refuse(player, "unavailable")
		return
	end
	local text = grant()
	publishBonus(player, state)
	sync(player, { ok = true, reason = "ok", text = text })
end

local function openNode(player: Player, state: State, nodeId: unknown)
	local node, refusal = MeridianConfig.planOpen(state.meridians, nodeId)
	if not node then
		refuse(player, refusal or "bad_request")
		return
	end
	purchase(player, state, node.cost, function(): string
		state.meridians.opened[node.id] = true
		local total = MeridianConfig.totalBonus(state.meridians)[node.stat]
		local stat = MeridianConfig.StatNames[node.stat]
		return `{node.name} Meridian opened. Meridians now give {MeridianConfig.formatPct(total)} {stat} squad-wide.`
	end)
end

local function raiseManual(player: Player, state: State, manualId: unknown)
	local owned = ownedHeroes(player)
	if not owned then
		refuse(player, "unavailable")
		return
	end
	local tier, tierIndex, refusal = ManualConfig.planRaise(state.manuals, manualId, owned)
	if not (tier and tierIndex) then
		refuse(player, refusal or "bad_request")
		return
	end
	local manual = ManualConfig.get(manualId :: string)
	purchase(player, state, tier.cost, function(): string
		state.manuals[manualId :: string] = tierIndex
		if not manual then
			return `Manual raised to {tier.name}.`
		end
		local total = MeridianConfig.formatPct(ManualConfig.tierBonus(tierIndex))
		local stat = MeridianConfig.StatNames[manual.stat]
		return `{manual.name} raised to {tier.name}. It now gives {manual.heroName} {total} {stat}.`
	end)
end

local handlers: { [string]: (Player, State, unknown) -> () } = {
	[Actions.Sync] = function(player: Player)
		sync(player)
	end,
	[Actions.OpenNode] = openNode,
	[Actions.RaiseManual] = raiseManual,
}

local function onAction(player: Player, action: unknown, id: unknown)
	local state = states[player]
	if not state or typeof(action) ~= "string" or busy[player] then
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
	handler(player, state, id)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local state = states[player]
	if state then
		profile.meridians = MeridianConfig.sanitize(state.meridians)
		profile.manualTiers = ManualConfig.sanitize(state.manuals)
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
	local state: State = {
		meridians = MeridianConfig.sanitize(profile.meridians),
		manuals = ManualConfig.sanitize(profile.manualTiers),
	}
	states[player] = state
	publishBonus(player, state)
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastAction[player] = nil
	busy[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(CultivationRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = CultivationRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "CultivationRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { CultivationRemotes.ACTION, CultivationRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[CultivationRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[CultivationRemotes.SYNC]
end

syncRemote = createRemotes()
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
