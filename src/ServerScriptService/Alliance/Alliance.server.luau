--!strict

-- 同盟 Alliance: the server side of the guilds (profile key `alliance`, data store AllianceConfig.STORE).
--
-- The client can only ask to refresh, to found an alliance (two name-word indexes), to join one by id, to
-- leave, or to claim the next weekly milestone. Membership lives in the alliance's record and changes
-- only inside UpdateAsync, so two servers can never seat a member in the last seat twice; the profile's
-- `id` only says which record to read and is cleared when the record no longer lists the player.
--
-- Points: this server counts what its players earn (FeatProgress.observe, AllianceConfig.POINTS) and adds
-- it to the records every AllianceConfig.SYNC_SECONDS, when a member claims or leaves, and at shutdown. A
-- failed call keeps the points for the next round; points still unsent when the week ends are dropped.
-- What a player is shown is the record as last seen plus this server's unsent points.
--
-- Ranking: the points round also writes each alliance's weekly total to an ordered store
-- (AllianceConfig.rankStore), and a refresh shows its top RANK_MAX. Display only; it pays nothing.
--
-- Milestones are counted in the player's own save (once per player per week whatever the alliance) and
-- marked claimed before the Gems are granted, so a milestone is never paid twice.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local AllianceConfig = require(ReplicatedStorage.Shared.AllianceConfig)
local AllianceRemotes = require(ReplicatedStorage.Shared.AllianceRemotes)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local FeatProgress = require(script.Parent.Parent.Feats.FeatProgress)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)
local ProgressionStores = require(script.Parent.Parent.Persistence.ProgressionStores)
local StudioStores = require(script.Parent.Parent.Persistence.StudioStores)

-- Roblox's service, or an in-memory stand-in in a Studio playtest that cannot reach the data stores.
local DataStoreService = StudioStores.service()

type Record = AllianceConfig.Record

local SECTION_NAME = "alliance"
local STAGE_ATTRIBUTE = StorylineConfig.STAGE_ATTRIBUTE
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 1
-- Longest the shutdown spends sending points; well inside Roblox's 30 seconds.
local CLOSE_SECONDS = 15

local Actions = AllianceRemotes.Actions

local states: { [Player]: AllianceConfig.SaveData } = {}
local lastAction: { [Player]: number } = {}
-- True while a request of the player's is out at the store.
local busy: { [Player]: boolean } = {}
-- Records as last seen in the store. `record` nil: the alliance is gone.
local cache: { [number]: { record: Record?, at: number } } = {}
-- Points earned on this server and not yet added to the store: alliance id -> member key -> points.
local pending: { [number]: { [string]: number } } = {}
local pendingWeek = 0
local openList: { AllianceConfig.OpenEntry } = {}
local openAt = -math.huge
-- The week's ranking as last read, and the points this server last wrote to it for each alliance.
local ranking: { AllianceConfig.RankEntry } = {}
local rankingAt = -math.huge
local rankWritten: { [number]: number } = {}
local rankWeek = 0
local syncRemote: RemoteEvent
local store: DataStore? = nil
local warned = false

local function warnOnce(message: string)
	if not warned then
		warned = true
		warn(message)
	end
end

local function getStore(): DataStore?
	if store then
		return store
	end
	local ok, result = pcall(function(): DataStore
		return DataStoreService:GetDataStore(ProgressionStores.current(AllianceConfig.STORE))
	end)
	if ok then
		store = result
	else
		warnOnce(`[Alliance] the data store is unavailable: {result}`)
	end
	return store
end

local function getRankStore(week: number): OrderedDataStore?
	local ok, result = pcall(function(): OrderedDataStore
		return DataStoreService:GetOrderedDataStore(ProgressionStores.current(AllianceConfig.rankStore(week)))
	end)
	return if ok then result else nil
end

-- Writes the alliance's points to the week's ranking when they changed. Yields.
local function writeRank(record: Record?)
	if not record or record.points < 1 then
		return
	end
	if record.week ~= rankWeek then
		rankWeek = record.week
		table.clear(rankWritten)
	end
	if rankWritten[record.id] == record.points then
		return
	end
	local target = getRankStore(record.week)
	if not target then
		return
	end
	local ok = pcall(function()
		-- The week's points only rise: a server writing an older total after a newer one changes nothing.
		target:UpdateAsync(AllianceConfig.rankKey(record), function(stored: unknown): number
			return if type(stored) == "number" then math.max(stored, record.points) else record.points
		end)
	end)
	if ok then
		rankWritten[record.id] = record.points
	end
end

-- Reads the week's ranking unless this server's copy is fresh. Yields.
local function refreshRanking()
	if os.clock() - rankingAt < AllianceConfig.RANK_SECONDS then
		return
	end
	rankingAt = os.clock()
	local target = getRankStore(AllianceConfig.getWeekId(os.time()))
	if not target then
		return
	end
	local ok, page = pcall(function(): { { key: string, value: number } }
		return target:GetSortedAsync(false, AllianceConfig.RANK_MAX):GetCurrentPage()
	end)
	if not ok then
		return
	end
	local list: { AllianceConfig.RankEntry } = {}
	for _, row in page do
		local entry = AllianceConfig.readRank(row.key, row.value)
		if entry then
			table.insert(list, entry)
		end
	end
	ranking = list
end

local function remember(id: number, record: Record?)
	cache[id] = { record = record, at = os.clock() }
end

-- Reads the record. False when the store could not be read. Yields.
local function readRecord(id: number): (boolean, Record?)
	local target = getStore()
	if not target then
		return false, nil
	end
	local ok, stored = pcall(function(): unknown
		return target:GetAsync(AllianceConfig.recordKey(id))
	end)
	if not ok then
		warnOnce(`[Alliance] reading an alliance failed: {stored}`)
		return false, nil
	end
	local record = AllianceConfig.sanitizeRecord(stored, os.time())
	remember(id, record)
	return true, record
end

-- Changes the record in the store: `transform` gets the record as stored (nil when there is none) and
-- returns what to store, or nil to leave it. Returns whether the store answered and the record as it now
-- stands. Yields; `transform` may run more than once.
local function updateRecord(id: number, transform: (Record?) -> Record?): (boolean, Record?)
	local target = getStore()
	if not target then
		return false, nil
	end
	local after: Record? = nil
	local ok, err = pcall(function()
		target:UpdateAsync(AllianceConfig.recordKey(id), function(stored: unknown): unknown
			local now = os.time()
			local record = AllianceConfig.sanitizeRecord(stored, now)
			local result = transform(AllianceConfig.sanitizeRecord(stored, now))
			if result then
				after = AllianceConfig.sanitizeRecord(result, now)
				return result
			end
			after = record
			return nil
		end)
	end)
	if not ok then
		warnOnce(`[Alliance] updating an alliance failed: {err}`)
		return false, nil
	end
	remember(id, after)
	return true, after
end

-- Lists or unlists the alliance among those with a free seat. Yields.
local function updateOpen(id: number, record: Record?)
	local target = getStore()
	if not target then
		return
	end
	local ok, value = pcall(function(): unknown
		return target:UpdateAsync(AllianceConfig.OPEN_KEY, function(stored: unknown): unknown
			return AllianceConfig.listOpen(stored, id, record)
		end)
	end)
	if ok then
		openList = AllianceConfig.sanitizeOpen(value)
		openAt = os.clock()
	end
end

local function refreshOpen()
	if os.clock() - openAt < AllianceConfig.CACHE_SECONDS then
		return
	end
	local target = getStore()
	if not target then
		return
	end
	local ok, value = pcall(function(): unknown
		return target:GetAsync(AllianceConfig.OPEN_KEY)
	end)
	if ok then
		openList = AllianceConfig.sanitizeOpen(value)
		openAt = os.clock()
	end
end

local function enterWeek(now: number)
	local week = AllianceConfig.getWeekId(now)
	if week ~= pendingWeek then
		pendingWeek = week
		table.clear(pending)
	end
end

-- Adds this server's unsent points of the alliance to its record, or reads it when there are none.
-- Returns whether the store answered and the record. Yields.
local function flush(id: number): (boolean, Record?)
	enterWeek(os.time())
	local sending = pending[id]
	if not sending or next(sending) == nil then
		return readRecord(id)
	end
	pending[id] = nil
	local week = pendingWeek
	local ok, record = updateRecord(id, function(stored: Record?): Record?
		if not stored then
			return nil
		end
		AllianceConfig.addPoints(stored, sending, os.time())
		return stored
	end)
	if not ok and week == pendingWeek then
		-- Keep them for the next round, with whatever was earned meanwhile.
		local later = pending[id] or {}
		for key, amount in sending do
			later[key] = (later[key] or 0) + amount
		end
		pending[id] = later
	end
	return ok, record
end

-- Two servers changing one roster can write the free-seat list out of order, leaving an alliance with a
-- free seat unlisted. The points round has the fresh record in hand, so it lists the alliance again.
local function relist(id: number, record: Record?)
	if not record or AllianceConfig.memberCount(record) >= AllianceConfig.MAX_MEMBERS then
		return
	end
	refreshOpen()
	if #openList >= AllianceConfig.OPEN_MAX then
		return
	end
	for _, entry in openList do
		if entry.id == id then
			return
		end
	end
	updateOpen(id, record)
end

local function flushAll(deadline: number?)
	local ids = {}
	for id in pending do
		table.insert(ids, id)
	end
	for _, id in ids do
		if deadline and os.clock() >= deadline then
			return
		end
		local ok, record = flush(id)
		if ok and not deadline then
			-- 威望 A level the round's points reached strengthens the members here at once.
			if record then
				local level = AllianceConfig.level(record.renown)
				for member, save in states do
					if save.id == id and record.members[AllianceConfig.memberKey(member.UserId)] then
						member:SetAttribute(AllianceConfig.LEVEL_ATTRIBUTE, level)
					end
				end
			end
			relist(id, record)
			writeRank(record)
		end
	end
end

-- The record as last seen plus this server's unsent points; nil when unknown or gone.
local function view(id: number): Record?
	local entry = cache[id]
	local record = if entry and entry.record then AllianceConfig.sanitizeRecord(entry.record, os.time()) else nil
	local unsent = pending[id]
	if record and unsent and pendingWeek == record.week then
		AllianceConfig.addPoints(record, unsent, os.time())
	end
	return record
end

local function highestStage(player: Player): number
	local value = player:GetAttribute(STAGE_ATTRIBUTE)
	return if type(value) == "number" and value == value then math.max(0, math.floor(value)) else 0
end

local function sync(player: Player, notice: AllianceRemotes.Notice?)
	local save = states[player]
	if not save then
		return
	end
	local now = os.time()
	AllianceConfig.rollover(save, now)
	local key = AllianceConfig.memberKey(player.UserId)
	local record = if save.id > 0 then view(save.id) else nil
	local members: { AllianceRemotes.MemberRow } = {}
	local mine = 0
	if record then
		for _, row in AllianceConfig.ranked(record) do
			table.insert(members, {
				key = row.key,
				name = row.name,
				points = row.points,
				leader = row.leader,
				me = row.key == key,
				idle = row.key ~= key and AllianceConfig.isIdle(record, row.key, now),
			})
		end
		local member = record.members[key]
		mine = if member then member.points else 0
	end
	-- 威望 The level the Heroes service strengthens the team by. An alliance whose record could not be read
	-- keeps the level last published.
	local level = if record then AllianceConfig.level(record.renown) else 0
	if record or save.id <= 0 then
		player:SetAttribute(AllianceConfig.LEVEL_ATTRIBUTE, level)
	end
	local snapshot: AllianceRemotes.Snapshot = {
		highestStage = highestStage(player),
		id = save.id,
		name = if record then AllianceConfig.name(record.first, record.last) else "",
		points = if record then record.points else 0,
		mine = mine,
		renown = if record then record.renown else 0,
		level = level,
		claimed = save.claimed,
		claimable = AllianceConfig.claimable(save, record, key),
		tribute = record ~= nil and record.members[key] ~= nil and AllianceConfig.canTribute(save, now),
		members = members,
		open = if save.id > 0 then {} else table.clone(openList),
		ranking = table.clone(ranking),
		rejoinAt = if save.leftAt > 0 then save.leftAt + AllianceConfig.REJOIN_SECONDS else 0,
		resetsAt = AllianceConfig.getResetTime(now),
	}
	syncRemote:FireClient(player, snapshot, notice)
end

-- Reads the player's alliance (from this server's copy while it is fresh) and forgets it when its record
-- no longer lists the player. Yields.
local function resolve(player: Player, save: AllianceConfig.SaveData)
	local id = save.id
	if id <= 0 then
		return
	end
	local entry = cache[id]
	local ok, record = true, if entry then entry.record else nil
	if not entry or os.clock() - entry.at >= AllianceConfig.CACHE_SECONDS then
		ok, record = readRecord(id)
	end
	if states[player] ~= save or save.id ~= id or not ok then
		return
	end
	local key = AllianceConfig.memberKey(player.UserId)
	if not record or not record.members[key] then
		save.id = 0
	elseif AllianceConfig.isStale(record, key, os.time()) then
		-- 逐出 A member back in the game is no longer idle, on every server, before they earn a point.
		updateRecord(id, function(stored: Record?): Record?
			local now = os.time()
			if not stored or not AllianceConfig.isStale(stored, key, now) then
				return nil
			end
			stored.members[key].seen = now
			return stored
		end)
	end
end

local function invokeEconomy(player: Player, bridgeFunction: string, amount: number): boolean
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local call = if bridge then bridge:FindFirstChild(bridgeFunction) else nil
	if not (call and call:IsA("BindableFunction")) then
		warn(`[Alliance] StoryEconomyBridge.{bridgeFunction} missing`)
		return false
	end
	local ok, result = pcall(function(): unknown
		return call:Invoke(player, amount)
	end)
	return ok and result == true
end

-- Why the player may not join or found an alliance right now; nil when they may.
local function refuseEntry(player: Player, save: AllianceConfig.SaveData): string?
	if not AllianceConfig.isUnlocked(highestStage(player)) then
		return `Clear story stage {AllianceConfig.UNLOCK_STAGE} to join an alliance.`
	end
	if save.id > 0 then
		return "You already stand with an alliance."
	end
	local wait = AllianceConfig.rejoinRemaining(save, os.time())
	if wait > 0 then
		return `You left an alliance recently. Wait {math.ceil(wait / 60)} min.`
	end
	return nil
end

local function create(player: Player, save: AllianceConfig.SaveData, first: unknown, last: unknown)
	local refusal = refuseEntry(player, save)
	if refusal then
		sync(player, { ok = false, message = refusal })
		return
	end
	local target = getStore()
	if not target then
		sync(player, { ok = false, message = "The alliance hall is closed. Try again later." })
		return
	end
	if not invokeEconomy(player, "SpendCoins", AllianceConfig.CREATE_COINS) then
		sync(player, { ok = false, message = `Founding an alliance costs {AllianceConfig.CREATE_COINS} Coins.` })
		return
	end
	local key = AllianceConfig.memberKey(player.UserId)
	local okId, id = pcall(function(): unknown
		return target:UpdateAsync(AllianceConfig.NEXT_KEY, function(stored: unknown): unknown
			return AllianceConfig.readId(stored) + 1
		end)
	end)
	local newId = if okId then AllianceConfig.readId(id) else 0
	local ok, record = false, nil :: Record?
	if newId > 0 then
		ok, record = updateRecord(newId, function(stored: Record?): Record?
			if stored then
				return nil
			end
			return AllianceConfig.newRecord(newId, first, last, key, player.DisplayName, os.time())
		end)
	end
	if not (ok and record and record.members[key]) then
		invokeEconomy(player, "GrantCoins", AllianceConfig.CREATE_COINS)
		sync(player, { ok = false, message = "The alliance could not be founded. Your Coins were returned." })
		return
	end
	if states[player] ~= save then
		-- The founder left the game while the alliance was being written, so their save does not name it:
		-- take them out again (the alliance, now empty, is gone) and return the Coins if the purse is
		-- still there.
		local removed = updateRecord(newId, function(stored: Record?): Record?
			if not stored then
				return nil
			end
			AllianceConfig.removeMember(stored, key)
			return stored
		end)
		if removed then
			invokeEconomy(player, "GrantCoins", AllianceConfig.CREATE_COINS)
		end
		return
	end
	save.id = newId
	AnalyticsHook.record(player, "AllianceJoin", 1)
	sync(player, { ok = true, message = `{AllianceConfig.name(record.first, record.last)} is founded.` })
	updateOpen(newId, record)
end

local function join(player: Player, save: AllianceConfig.SaveData, rawId: unknown)
	local refusal = refuseEntry(player, save)
	local id = AllianceConfig.readId(rawId)
	if refusal or id <= 0 then
		sync(player, { ok = false, message = refusal or "No such alliance." })
		return
	end
	local key = AllianceConfig.memberKey(player.UserId)
	local ok, record = updateRecord(id, function(stored: Record?): Record?
		if not stored or not AllianceConfig.addMember(stored, key, player.DisplayName, os.time()) then
			return nil
		end
		return stored
	end)
	if not ok then
		sync(player, { ok = false, message = "The alliance hall is closed. Try again later." })
		return
	end
	local joined = record ~= nil and record.members[key] ~= nil
	if states[player] == save then
		if joined and record then
			save.id = id
			AnalyticsHook.record(player, "AllianceJoin", 1)
			sync(player, { ok = true, message = `You joined {AllianceConfig.name(record.first, record.last)}.` })
		end
	elseif joined then
		-- The player left the game while the seat was being taken: give it back.
		ok, record = updateRecord(id, function(stored: Record?): Record?
			if not stored then
				return nil
			end
			AllianceConfig.removeMember(stored, key)
			return stored
		end)
		if not ok then
			return
		end
	end
	updateOpen(id, record)
	if not joined and states[player] == save then
		sync(player, {
			ok = false,
			message = if record then "That alliance is full." else "That alliance has disbanded.",
		})
	end
end

local function leave(player: Player, save: AllianceConfig.SaveData)
	local id = save.id
	if id <= 0 then
		sync(player, { ok = false, message = "You have no alliance to leave." })
		return
	end
	enterWeek(os.time())
	local key = AllianceConfig.memberKey(player.UserId)
	-- The leaver's unsent points go in with the same write; they stay in the week's total.
	local unsent = pending[id]
	local owed = if unsent then unsent[key] else nil
	if unsent then
		unsent[key] = nil
	end
	local member = false
	local ok, record = updateRecord(id, function(stored: Record?): Record?
		member = stored ~= nil and stored.members[key] ~= nil
		if not stored or not member then
			return nil
		end
		if owed then
			AllianceConfig.addPoints(stored, { [key] = owed }, os.time())
		end
		AllianceConfig.removeMember(stored, key)
		return stored
	end)
	if not ok then
		if owed then
			local later = pending[id] or {}
			later[key] = (later[key] or 0) + owed
			pending[id] = later
		end
		sync(player, { ok = false, message = "The alliance hall is closed. Try again later." })
		return
	end
	if states[player] == save and save.id == id then
		save.id = 0
		if member then
			save.leftAt = os.time()
			sync(player, { ok = true, message = "You left the alliance." })
		else
			-- Dismissed, or the alliance is gone: nothing was left, so there is no wait.
			sync(player, { ok = false, message = "You are no longer in that alliance." })
		end
	end
	if member then
		updateOpen(id, record)
	end
end

-- 逐出 Any member may remove a member not seen for IDLE_SECONDS, so a seat is not held
-- by a player who is gone. The record decides who is idle; the client only names the member.
local function dismiss(player: Player, save: AllianceConfig.SaveData, rawTarget: unknown)
	local id = save.id
	local key = AllianceConfig.memberKey(player.UserId)
	if id <= 0 or type(rawTarget) ~= "string" or #rawTarget > 20 or not tonumber(rawTarget) or rawTarget == key then
		sync(player, { ok = false, message = "No such member." })
		return
	end
	local target = rawTarget
	-- Points earned on this server and not yet sent: the member is here and active.
	local unsent = pending[id]
	if unsent and unsent[target] then
		sync(player, { ok = false, message = "That member is active again." })
		return
	end
	local removed = false
	local name = ""
	local ok, record = updateRecord(id, function(stored: Record?): Record?
		removed = false
		if not stored then
			return nil
		end
		local member = stored.members[target]
		name = if member then member.name else ""
		removed = AllianceConfig.dismiss(stored, key, target, os.time())
		return if removed then stored else nil
	end)
	if states[player] ~= save then
		if ok and removed then
			updateOpen(id, record)
		end
		return
	end
	if not ok then
		sync(player, { ok = false, message = "The alliance hall is closed. Try again later." })
		return
	end
	if not removed then
		resolve(player, save)
		sync(player, { ok = false, message = "That member is not idle." })
		return
	end
	AnalyticsHook.record(player, "AllianceDismiss", 1)
	sync(player, { ok = true, message = `{name} was dismissed for {AllianceConfig.IDLE_SECONDS / 86400} idle days.` })
	updateOpen(id, record)
end

local function claim(player: Player, save: AllianceConfig.SaveData)
	local id = save.id
	local key = AllianceConfig.memberKey(player.UserId)
	local ok, record = false, nil :: Record?
	if id > 0 then
		ok, record = flush(id)
	end
	if states[player] ~= save or save.id ~= id then
		return
	end
	if id > 0 and not ok then
		sync(player, { ok = false, message = "The alliance hall is closed. Try again later." })
		return
	end
	local now = os.time()
	AllianceConfig.rollover(save, now)
	-- The points were read before the week turned: they do not count for the new week's milestones.
	if record then
		AllianceConfig.rollRecord(record, now)
	end
	local milestone, refusal = AllianceConfig.planClaim(save, record, key)
	if not milestone then
		local nextMilestone = AllianceConfig.Milestones[save.claimed + 1]
		local message = if refusal == "none"
			then "Join an alliance first."
			elseif refusal == "done" then "Every milestone is claimed this week."
			elseif refusal == "alliance" then `The alliance needs {nextMilestone.points} points this week.`
			else `Earn {AllianceConfig.share(nextMilestone)} points yourself this week to claim it.`
		sync(player, { ok = false, message = message })
		return
	end
	save.claimed += 1
	AnalyticsHook.record(player, "AllianceClaim", save.claimed)
	if invokeEconomy(player, "GrantGems", milestone.gems) then
		sync(player, { ok = true, message = `Alliance milestone {save.claimed}: {milestone.gems} Gems.` })
	else
		warn("[Alliance] StoryEconomyBridge.GrantGems failed; milestone reward skipped")
		sync(player, { ok = false, message = "The reward could not be paid." })
	end
end

local function refresh(player: Player, save: AllianceConfig.SaveData)
	resolve(player, save)
	if states[player] ~= save then
		return
	end
	if save.id <= 0 then
		refreshOpen()
	end
	refreshRanking()
	if states[player] ~= save then
		return
	end
	sync(player)
end

-- Points of a member for their alliance, sent with the next round.
local function addPending(player: Player, save: AllianceConfig.SaveData, points: number)
	enterWeek(os.time())
	local unsent = pending[save.id]
	if not unsent then
		unsent = {}
		pending[save.id] = unsent
	end
	local key = AllianceConfig.memberKey(player.UserId)
	unsent[key] = math.min((unsent[key] or 0) + points, AllianceConfig.POINTS_MAX)
end

-- 進貢 Once a UTC day: Coins for the member and points for the alliance.
local function tribute(player: Player, save: AllianceConfig.SaveData)
	local id = save.id
	local record = if id > 0 then view(id) else nil
	if not record or not record.members[AllianceConfig.memberKey(player.UserId)] then
		sync(player, { ok = false, message = "Join an alliance to pay tribute." })
		return
	end
	local now = os.time()
	if not AllianceConfig.canTribute(save, now) then
		sync(player, { ok = false, message = "You have paid today's tribute. Come back after midnight UTC." })
		return
	end
	-- The day is marked before the Coins are paid, so two taps never pay twice.
	local before = save.tributeDay
	save.tributeDay = AllianceConfig.dayId(now)
	if not invokeEconomy(player, "GrantCoins", AllianceConfig.TRIBUTE_COINS) then
		save.tributeDay = before
		sync(player, { ok = false, message = "The reward could not be paid." })
		return
	end
	if states[player] ~= save then
		return
	end
	if save.id == id then
		addPending(player, save, AllianceConfig.TRIBUTE_POINTS)
	end
	AnalyticsHook.record(player, "AllianceTribute", 1)
	sync(player, {
		ok = true,
		message = `Tribute paid: {AllianceConfig.TRIBUTE_COINS} Coins, {AllianceConfig.TRIBUTE_POINTS} alliance points.`,
	})
end

local handlers: { [string]: (Player, AllianceConfig.SaveData, unknown, unknown) -> () } = {
	[Actions.Refresh] = refresh,
	[Actions.Create] = create,
	[Actions.Join] = join,
	[Actions.Leave] = leave,
	[Actions.Claim] = claim,
	[Actions.Dismiss] = dismiss,
	[Actions.Tribute] = tribute,
}

local function onAction(player: Player, action: unknown, a: unknown, b: unknown)
	local save = states[player]
	if not save or typeof(action) ~= "string" or busy[player] then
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
	busy[player] = true
	local err: unknown = nil
	local ok = xpcall(handler, function(message: unknown)
		err = message
	end, player, save, a, b)
	if busy[player] and states[player] == save then
		busy[player] = nil
	end
	if not ok then
		warn(`[Alliance] {action} failed: {err}`)
	end
end

-- A counted action of a member: points for their alliance, sent with the next round.
local function onProgress(player: Player, metric: string, amount: number)
	local save = states[player]
	local worth = AllianceConfig.POINTS[metric]
	if not save or save.id <= 0 or not worth or type(amount) ~= "number" or amount ~= amount or amount <= 0 then
		return
	end
	addPending(player, save, worth * math.floor(amount))
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.alliance = AllianceConfig.sanitize(save, os.time())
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
	local save = AllianceConfig.sanitize(profile.alliance, os.time())
	states[player] = save
	refresh(player, save)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastAction[player] = nil
	busy[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(AllianceRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = AllianceRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "AllianceRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { AllianceRemotes.ACTION, AllianceRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[AllianceRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[AllianceRemotes.SYNC]
end

syncRemote = createRemotes()
PlayerData.registerSection(SECTION_NAME, writeProfile)
FeatProgress.observe(onProgress)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
task.spawn(function()
	while true do
		task.wait(AllianceConfig.SYNC_SECONDS)
		flushAll()
	end
end)
game:BindToClose(function()
	flushAll(os.clock() + CLOSE_SECONDS)
end)
