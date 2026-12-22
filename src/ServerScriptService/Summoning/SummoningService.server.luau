--!strict

-- Server-authoritative Summoning Hall: 1x / 10x hero summons paid with Recruitment Edicts, with a
-- separate persisted pity counters. Rolls happen here and settle atomically with the lineup grant.
--
-- Other server systems may award Edicts with ServerStorage.SummoningBridge.GrantEdicts:Fire(player, amount).
-- The prologue tutorial claim fires GrantTutorialEdicts (no amount). This service adds TUTORIAL_EDICT_GRANT
-- only while the player has never summoned and still holds at most STARTER_EDICTS, so it cannot be claimed
-- twice and cannot be aimed at a stack the story has already grown.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local HeroRoster = require(ReplicatedStorage.HeroRoster)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)
local SummoningConfig = require(ReplicatedStorage.Shared.SummoningConfig)
local SummoningRemotes = require(ReplicatedStorage.Shared.SummoningRemotes)
local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)

local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local HeraldHook = require(script.Parent.Parent.Herald.HeraldHook)
local BountyProgress = require(script.Parent.Parent.Bounties.BountyProgress)
local FeatProgress = require(script.Parent.Parent.Feats.FeatProgress)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)
local SummonTransaction = require(script.Parent.SummonTransaction)

type Summoning = SummoningConfig.Summoning
type Pull = SummoningRemotes.Pull

local SECTION_NAME = "summoning"
local ACTION_COOLDOWN = 0.4
local MAX_EDICT_GRANT = 1000

local Actions = SummoningRemotes.Actions

local states: { [Player]: Summoning } = {}
local limitedStates: { [Player]: SummoningConfig.LimitedSave } = {}
local sessions: { [Player]: SummonTransaction.Session } = {}
local lastAction: { [Player]: number } = {}
local rng = Random.new()
local actionRemote: RemoteEvent
local syncRemote: RemoteEvent
local resultRemote: RemoteEvent

local function createRemotes()
	local folder = ReplicatedStorage:FindFirstChild(SummoningRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = SummoningRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "SummoningRemotes folder missing")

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
	actionRemote = ensure(SummoningRemotes.ACTION)
	syncRemote = ensure(SummoningRemotes.SYNC)
	resultRemote = ensure(SummoningRemotes.RESULT)
end

-- The week's favoured hero, on the server clock.
local function featuredHero(): string?
	return SummoningConfig.featuredFor(TowerConfig.getWeekId(os.time()))
end

local function bannerSnapshot(
	featured: string?,
	pity: number,
	firstMulti: boolean,
	limited: SummoningConfig.LimitedBanner?
): SummoningRemotes.Banner
	return {
		id = if limited then limited.id else nil,
		startsAt = if limited then limited.startsAt else nil,
		endsAt = if limited then limited.endsAt else nil,
		featuredHeroId = featured,
		odds = SummoningConfig.getOdds(featured, limited ~= nil, firstMulti),
		costPerPull = SummoningConfig.getCost(1),
		pity = pity,
		pityThreshold = SummoningConfig.PITY_THRESHOLD,
		pityRarity = SummoningConfig.PITY_MIN_RARITY,
		multiFloorRarity = if firstMulti then SummoningConfig.PITY_MIN_RARITY else SummoningConfig.MULTI_FLOOR_RARITY,
		firstMultiSpread = firstMulti,
	}
end

local function buildSnapshot(
	state: Summoning,
	limited: SummoningConfig.LimitedSave?,
	revision: number
): SummoningRemotes.Snapshot
	local banner = SummoningConfig.limitedBanner(os.time())
	local featured = featuredHero()
	return {
		edicts = state.edicts,
		pity = state.pity,
		pityThreshold = SummoningConfig.PITY_THRESHOLD,
		totalPulls = state.totalPulls,
		nextEdictIn = SummoningConfig.secondsUntilNext(state, os.time()),
		featuredHeroId = featuredHero(),
		wishHeroId = state.wish,
		standard = bannerSnapshot(
			featured,
			state.pity,
			SummoningConfig.FIRST_MULTI_SPREAD and state.totalPulls == 0,
			nil
		),
		limited = if banner
			then bannerSnapshot(banner.featuredHeroId, if limited then limited.pity else 0, false, banner)
			else nil,
		revision = revision,
	}
end

local function sync(player: Player, notice: SummoningRemotes.Notice?)
	local state = states[player]
	local session = sessions[player]
	if not state or not session or session.closed or player.Parent ~= Players then
		return
	end
	SummoningConfig.accrue(state, os.time())
	syncRemote:FireClient(player, buildSnapshot(state, limitedStates[player], session.revision), notice)
end

local function reply(player: Player, ok: boolean, text: string, requestId: number?)
	sync(player, { ok = ok, text = text, requestId = requestId })
end

local function summon(
	player: Player,
	state: Summoning,
	count: unknown,
	bannerId: unknown,
	revision: unknown,
	rawRequestId: unknown
)
	local requestId: number? = nil
	if rawRequestId ~= nil then
		if
			type(rawRequestId) ~= "number"
			or rawRequestId ~= math.floor(rawRequestId)
			or rawRequestId < 1
			or rawRequestId > SummoningRemotes.MAX_REQUEST_ID
		then
			return
		end
		requestId = rawRequestId
	end
	local session = sessions[player]
	if not SummoningConfig.isValidCount(count) or not session or session.busy or session.closed then
		return
	end
	local accepted, banner = SummoningConfig.resolveBanner(bannerId, os.time())
	if not accepted then
		reply(player, false, "This limited banner is no longer available. No Edicts were spent.", requestId)
		return
	end
	if (banner or revision ~= nil) and revision ~= session.revision then
		reply(player, false, "The Hall has refreshed. Review the banner before summoning.", requestId)
		return
	end
	local pullCount = count :: number
	SummoningConfig.accrue(state, os.time())
	local cost = SummoningConfig.getCost(pullCount)
	if state.edicts < cost then
		reply(
			player,
			false,
			`Summoning {pullCount}x needs {cost} Recruitment Edicts (you have {state.edicts}).`,
			requestId
		)
		return
	end
	local function random(): number
		return rng:NextNumber()
	end
	local limited = limitedStates[player]
	local rolls: { SummoningConfig.Roll }, nextPity: number
	if banner then
		rolls, nextPity = SummoningConfig.rollLimited(random, if limited then limited.pity else 0, pullCount, banner)
	else
		rolls, nextPity =
			SummoningConfig.rollBatch(random, state.pity, pullCount, state.totalPulls, featuredHero(), state.wish)
	end
	local requests: { SummonTransaction.Request } = {}
	for _, roll in rolls do
		table.insert(requests, { heroId = roll.heroId, shards = SummoningConfig.getDuplicateShards(roll.rarity) })
	end
	local grants = SummonTransaction.execute(session, player, revision, requests, function(): boolean
		if states[player] ~= state or player.Parent ~= Players or state.edicts < cost then
			return false
		end
		state.edicts -= cost
		if banner then
			limitedStates[player] = {
				pity = nextPity,
				totalPulls = math.min(
					(if limited then limited.totalPulls else 0) + pullCount,
					SummoningConfig.MAX_TOTAL_PULLS
				),
			}
		else
			state.pity = nextPity
			state.totalPulls = math.min(state.totalPulls + pullCount, SummoningConfig.MAX_TOTAL_PULLS)
		end
		return true
	end)
	if not grants then
		reply(player, false, "The Edict went unanswered. No Edicts were spent.", requestId)
		return
	end

	local pulls: { Pull } = {}
	local best = rolls[1]
	for index, roll in rolls do
		local granted = grants[index]
		table.insert(pulls, {
			heroId = roll.heroId,
			rarity = roll.rarity,
			isNew = granted.isNew == true,
			pity = roll.pity,
			shardsGained = granted.shardsGained,
			shardsOwned = granted.shardsOwned,
			stars = granted.stars,
		})
		if HeroRoster.Rarities[roll.rarity].order > HeroRoster.Rarities[best.rarity].order then
			best = roll
		end
	end
	player:SetAttribute(OnboardingConfig.RECRUITED_ATTRIBUTE, true)
	resultRemote:FireClient(player, {
		count = pullCount,
		pulls = pulls,
		bannerId = if banner then banner.id else nil,
		revision = session.revision,
		requestId = requestId,
		receipt = {
			edictsSpent = cost,
			edictsRemaining = state.edicts,
			pity = nextPity,
			pityThreshold = SummoningConfig.PITY_THRESHOLD,
		},
	})
	local bestHero = HeroRoster.getHero(best.heroId)
	reply(
		player,
		true,
		`{pullCount}x summon complete. Finest: {if bestHero then bestHero.name else best.heroId}.`,
		requestId
	)
	BountyProgress.record(player, "summon", pullCount)
	FeatProgress.add(player, "summon", pullCount)
	AnalyticsHook.record(player, "Summon", pullCount)
	HeraldHook.announce(player, "Mythic", best.heroId)
end

-- 命定: names (or clears) the destined hero. Only an id from SummoningConfig.wishPool is ever stored.
local function wish(player: Player, state: Summoning, heroId: unknown)
	local session = sessions[player]
	if not session or session.busy or session.closed then
		return
	end
	if heroId == "" then
		state.wish = ""
		reply(player, true, "No destined hero.")
	elseif SummoningConfig.isValidWish(heroId) then
		state.wish = heroId :: string
		AnalyticsHook.record(player, "DestinedHero", 1)
		local hero = HeroRoster.getHero(state.wish)
		reply(player, true, `Destined hero: {if hero then hero.name else state.wish}.`)
	end
end

local handlers: { [string]: (Player, Summoning, ...any) -> () } = {
	[Actions.Summon] = summon,
	[Actions.Wish] = wish,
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

local function onGrantEdicts(player: Player, amount: unknown)
	local state = states[player]
	if not state or typeof(amount) ~= "number" or amount ~= math.floor(amount) then
		return
	end
	if amount <= 0 or amount > MAX_EDICT_GRANT then
		return
	end
	-- Edicts earned so far are settled first; a stack at the accrual cap banks none of them.
	SummoningConfig.accrue(state, os.time())
	state.edicts = math.min(state.edicts + amount, SummoningConfig.MAX_EDICTS)
	reply(player, true, `+{amount} Recruitment Edict{if amount == 1 then "" else "s"}.`)
end

-- Server-only. The amount is the config constant; the caller cannot choose it. A second fire in the same
-- session sees the raised stack and does nothing, and a profile that has already summoned or already holds
-- more than the starter grant is left alone.
local function onGrantTutorialEdicts(player: Player)
	local state = states[player]
	if not state then
		warn("[SummoningService] tutorial Edict grant skipped; summoning state is not loaded")
		return
	end
	SummoningConfig.accrue(state, os.time())
	local limited = limitedStates[player]
	if
		state.totalPulls ~= 0
		or (limited and limited.totalPulls ~= 0)
		or state.edicts > SummoningConfig.STARTER_EDICTS
	then
		return
	end
	local amount = SummoningConfig.TUTORIAL_EDICT_GRANT
	if amount <= 0 or amount > MAX_EDICT_GRANT then
		return
	end
	state.edicts = math.min(state.edicts + amount, SummoningConfig.MAX_EDICTS)
	reply(player, true, `+{amount} Recruitment Edict{if amount == 1 then "" else "s"}.`)
end

local function createBridge()
	local bridge = ServerStorage:FindFirstChild("SummoningBridge")
	if not bridge then
		bridge = Instance.new("Folder")
		bridge.Name = "SummoningBridge"
		bridge.Parent = ServerStorage
	end
	assert(bridge, "SummoningBridge folder missing")
	local function ensure(name: string, handler: (...any) -> ())
		local event = bridge:FindFirstChild(name) :: BindableEvent?
		if not event then
			local created = Instance.new("BindableEvent")
			created.Name = name
			created.Parent = bridge
			event = created
		end
		(event :: BindableEvent).Event:Connect(handler)
	end
	ensure("GrantEdicts", onGrantEdicts)
	ensure("GrantTutorialEdicts", onGrantTutorialEdicts)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local state = states[player]
	if not state then
		return
	end
	SummoningConfig.accrue(state, os.time())
	profile.summoning = table.clone(state)
	local limited = limitedStates[player]
	profile.limitedSummoning = if limited then table.clone(limited) else nil
end

local function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent == nil then
		return
	end
	local state = table.clone(profile.summoning)
	SummoningConfig.accrue(state, os.time())
	states[player] = state
	local limited = profile.limitedSummoning
	if limited then
		limitedStates[player] = table.clone(limited)
	end
	sessions[player] = SummonTransaction.newSession()
	sync(player)
end

local function onPlayerRemoving(player: Player)
	local session = sessions[player]
	if session then
		SummonTransaction.close(session)
	end
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	limitedStates[player] = nil
	sessions[player] = nil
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
