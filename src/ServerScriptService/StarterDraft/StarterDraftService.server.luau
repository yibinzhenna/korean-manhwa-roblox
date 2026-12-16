--!strict

-- Server-authoritative one-time Starter Recruit Draft with bounded free rerolls and one bankable alternate.
-- Owns the optional profile key `starterDraft` and mirrors status to Player attribute `StarterDraftStatus`.
-- Grants the chosen recruit through ServerStorage.HeroLineupBridge.GrantSummons without touching
-- Summoning Hall Edicts, pity, or the prologue tutorial companion/manual gift.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local HeroRoster = require(ReplicatedStorage.HeroRoster)
local StarterDraftConfig = require(ReplicatedStorage.Shared.StarterDraftConfig)
local StarterDraftRemotes = require(ReplicatedStorage.Shared.StarterDraftRemotes)
local SummoningConfig = require(ReplicatedStorage.Shared.SummoningConfig)

local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)

type SaveData = StarterDraftConfig.SaveData
type Snapshot = StarterDraftRemotes.Snapshot
type Notice = StarterDraftRemotes.Notice
type Claimed = StarterDraftRemotes.Claimed

local SECTION_NAME = "starterDraft"
local ACTION_COOLDOWN = 0.25

local Actions = StarterDraftRemotes.Actions

local states: { [Player]: SaveData } = {}
local busy: { [Player]: boolean } = {}
local lastAction: { [Player]: number } = {}
local rng = Random.new()
local actionRemote: RemoteEvent
local syncRemote: RemoteEvent
local grantSummonsFunction: BindableFunction? = nil

local function nextRandom(): number
	return rng:NextNumber()
end

local function createRemotes()
	local folder = ReplicatedStorage:FindFirstChild(StarterDraftRemotes.FOLDER_NAME)
	if not folder then
		local created = Instance.new("Folder")
		created.Name = StarterDraftRemotes.FOLDER_NAME
		created.Parent = ReplicatedStorage
		folder = created
	end
	assert(folder, "StarterDraftRemotes folder missing")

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

	actionRemote = ensure(StarterDraftRemotes.ACTION)
	syncRemote = ensure(StarterDraftRemotes.SYNC)
end

local function getGrantSummons(): BindableFunction?
	if grantSummonsFunction then
		return grantSummonsFunction
	end
	local bridge = ServerStorage:WaitForChild("HeroLineupBridge", 5)
	local grant = bridge and bridge:WaitForChild("GrantSummons", 5)
	if grant and grant:IsA("BindableFunction") then
		grantSummonsFunction = grant
		return grant
	end
	warn("[StarterDraftService] HeroLineupBridge.GrantSummons missing; starter draft claim unavailable")
	return nil
end

local function publishStatus(player: Player, state: SaveData)
	player:SetAttribute(StarterDraftConfig.ATTRIBUTE, state.status)
end

local function buildSnapshot(state: SaveData, autoOpen: boolean?, claimed: Claimed?): Snapshot
	return {
		status = state.status,
		current = state.current,
		banked = state.banked,
		rerollsUsed = state.rerollsUsed,
		rerollsLeft = StarterDraftConfig.rerollsLeft(state),
		maxRerolls = StarterDraftConfig.MAX_REROLLS,
		claimedHeroId = state.claimedHeroId,
		autoOpen = autoOpen,
		claimed = claimed,
	}
end

local function sync(player: Player, notice: Notice?, autoOpen: boolean?, claimed: Claimed?)
	local state = states[player]
	if not state then
		return
	end
	syncRemote:FireClient(player, buildSnapshot(state, autoOpen, claimed), notice)
end

local function reply(player: Player, ok: boolean, text: string)
	sync(player, { ok = ok, text = text })
end

local function handleSync(player: Player, state: SaveData)
	if state.status == "pending" and state.current == "" then
		StarterDraftConfig.ensureInitial(state, nextRandom)
	end
	sync(player)
end

local function handleBank(player: Player, state: SaveData)
	if busy[player] or state.status ~= "pending" then
		sync(player)
		return
	end
	if state.current == "" then
		StarterDraftConfig.ensureInitial(state, nextRandom)
	end
	if not StarterDraftConfig.applyBank(state) then
		reply(player, false, "This recruit is already saved as your alternate.")
		return
	end
	local hero = HeroRoster.getHero(state.banked)
	reply(player, true, `Saved {if hero then hero.name else state.banked} as your alternate.`)
end

local function handleReroll(player: Player, state: SaveData)
	if busy[player] or state.status ~= "pending" then
		sync(player)
		return
	end
	if state.current == "" then
		StarterDraftConfig.ensureInitial(state, nextRandom)
		sync(player)
		return
	end
	local ok, heroId = StarterDraftConfig.applyReroll(state, nextRandom)
	if not ok or not heroId then
		reply(player, false, "No free rerolls remaining. Choose your current recruit or saved alternate.")
		return
	end
	local hero = HeroRoster.getHero(heroId)
	local left = StarterDraftConfig.rerollsLeft(state)
	reply(player, true, `New candidate: {if hero then hero.name else heroId} ({left} free rerolls left).`)
end

local function handleClaim(player: Player, state: SaveData, slot: unknown)
	if busy[player] or state.status ~= "pending" then
		sync(player)
		return
	end
	if not StarterDraftConfig.isValidSlot(slot) then
		sync(player)
		return
	end
	local heroId = StarterDraftConfig.heroForSlot(state, slot)
	if not heroId or not StarterDraftConfig.isEligibleHero(heroId) then
		reply(player, false, "No recruit is in that slot.")
		return
	end
	local hero = HeroRoster.getHero(heroId)
	if not hero then
		return
	end
	local grant = getGrantSummons()
	if not grant then
		reply(player, false, "The Recruit Draft is closed right now. Try again shortly.")
		return
	end

	busy[player] = true
	local ok, grants = pcall(function(): any
		return grant:Invoke(player, {
			{ heroId = heroId, shards = SummoningConfig.getDuplicateShards(hero.rarity) },
		})
	end)
	busy[player] = nil

	if states[player] ~= state then
		return
	end
	if not ok or typeof(grants) ~= "table" or #grants ~= 1 then
		reply(player, false, "Could not complete recruitment right now. Your draft choices are safe.")
		return
	end

	local granted = grants[1]
	state.status = "claimed"
	state.claimedHeroId = heroId
	state.current = ""
	state.banked = ""
	publishStatus(player, state)

	local claimed: Claimed = {
		heroId = heroId,
		isNew = granted.isNew == true,
		shardsGained = granted.shardsGained or 0,
	}
	sync(player, { ok = true, text = `{hero.name} joined your sect!` }, false, claimed)
end

local function handleSkip(player: Player, state: SaveData)
	if busy[player] or state.status ~= "pending" then
		sync(player)
		return
	end
	state.status = "skipped"
	state.current = ""
	state.banked = ""
	publishStatus(player, state)
	sync(player)
end

local handlers: { [string]: (Player, SaveData, ...any) -> () } = {
	[Actions.Sync] = handleSync,
	[Actions.Bank] = handleBank,
	[Actions.Reroll] = handleReroll,
	[Actions.Claim] = handleClaim,
	[Actions.Skip] = handleSkip,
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
		sync(player)
		return
	end
	lastAction[player] = now
	handler(player, state, ...)
end

local function onOfferDraft(player: Player)
	local state = states[player]
	if not state or state.status ~= "pending" then
		return
	end
	StarterDraftConfig.ensureInitial(state, nextRandom)
	sync(player, nil, true)
end

local function onSkipDraft(player: Player)
	local state = states[player]
	if not state or state.status ~= "pending" or busy[player] then
		return
	end
	state.status = "skipped"
	state.current = ""
	state.banked = ""
	publishStatus(player, state)
	sync(player)
end

local function createBridge()
	local bridge = ServerStorage:FindFirstChild("StarterDraftBridge")
	if not bridge then
		local created = Instance.new("Folder")
		created.Name = "StarterDraftBridge"
		created.Parent = ServerStorage
		bridge = created
	end
	assert(bridge, "StarterDraftBridge folder missing")

	local function ensure(name: string, handler: (Player) -> ())
		local event = bridge:FindFirstChild(name) :: BindableEvent?
		if not event then
			local created = Instance.new("BindableEvent")
			created.Name = name
			created.Parent = bridge
			event = created
		end
		(event :: BindableEvent).Event:Connect(handler)
	end

	ensure("OfferDraft", onOfferDraft)
	ensure("SkipDraft", onSkipDraft)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local state = states[player]
	if state then
		profile.starterDraft = table.clone(state)
	end
end

local function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent ~= Players then
		return
	end
	local state = table.clone(profile.starterDraft)
	if state.status == "pending" and state.current == "" then
		StarterDraftConfig.ensureInitial(state, nextRandom)
	end
	states[player] = state
	publishStatus(player, state)
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	busy[player] = nil
	lastAction[player] = nil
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
