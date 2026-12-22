--[[
	Headless test of 英雄榜 Rankings (run with Lune from the repo root):

	  lune run tools/verify/leaderboards.luau

	Loads Shared/LeaderboardConfig and the real
	src/ServerScriptService/Leaderboards/LeaderboardService.luau from source and runs the service against a
	fake OrderedDataStore and clock. Checks:

	  * board ids and store names are unique, and a weekly board's store changes with the Tower week;
	  * scores are sanitized, only go up, and unknown boards are ignored;
	  * a changed score is written once, then at most every WRITE_SECONDS, and once more on leave;
	  * a board's rows come back sorted, capped at TOP_COUNT, with the asking player's row marked;
	  * a client snapshot never reads the store, and a weekly board is empty after the week turns;
	  * a failing store never throws, keeps the last rows, and the score is retried later.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function equal(actual: any, expected: any, what: string)
	check(actual == expected, `{what}: got {tostring(actual)}, expected {tostring(expected)}`)
end

local SHARED = "src/ReplicatedStorage/Shared/"

-- Only TowerConfig's week rules are needed (the module itself pulls in the whole battle config), so they are
-- mirrored here from the constants in its source.
local towerSource = fs.readFile(SHARED .. "TowerConfig.luau")
local weekEpoch = tonumber(string.match(towerSource, "WEEK_EPOCH = (%d+)"))
local weekSeconds = tonumber(string.match(towerSource, "SECONDS_PER_WEEK = (%d+)"))
check(weekEpoch ~= nil and weekSeconds ~= nil, "TowerConfig week constants not found as literals")
local Tower = { WEEK_EPOCH = weekEpoch or 345600, SECONDS_PER_WEEK = weekSeconds or 604800 }
function Tower.getWeekId(now: number): number
	return math.max(0, math.floor((math.floor(now) - Tower.WEEK_EPOCH) / Tower.SECONDS_PER_WEEK))
end
function Tower.getResetTime(now: number): number
	return Tower.WEEK_EPOCH + (Tower.getWeekId(now) + 1) * Tower.SECONDS_PER_WEEK
end

local Config = luau.load(fs.readFile(SHARED .. "LeaderboardConfig.luau"), {
	debugName = "LeaderboardConfig",
	environment = {
		script = { Parent = { TowerConfig = "TowerConfig" } },
		require = function(_module: any): any
			return Tower
		end,
	},
})()

-- Config --------------------------------------------------------------------------------------------------

local WEEK = Tower.SECONDS_PER_WEEK
local NOW = Tower.WEEK_EPOCH + 3000 * WEEK + 5000
local ids: { [string]: boolean } = {}
local stores: { [string]: boolean } = {}
for _, board in Config.Boards do
	check(not ids[board.id], `board id {board.id} repeats`)
	ids[board.id] = true
	check(not stores[board.store], `store {board.store} repeats`)
	stores[board.store] = true
	equal(Config.get(board.id), board, `get {board.id}`)
	local name = Config.storeName(board, Config.period(board, NOW))
	check(#name > 0 and #name <= 50, `store name {name} must be 1..50 characters`)
	local nextName = Config.storeName(board, Config.period(board, NOW + WEEK))
	equal(nextName ~= name, board.weekly, `{board.id} store changes with the week`)
	equal(Config.resetsAt(board, NOW) ~= nil, board.weekly, `{board.id} reset time`)
	check(#board.title > 0 and #board.caption > 0, `{board.id} needs a title and a caption`)
end
for _, id in { "stage", "tower", "rebirth", "power" } do
	check(ids[id], `board {id} is missing`)
end
equal(Config.get("nope"), nil, "unknown board")
equal(Config.get(7), nil, "non-string board id")
equal(Config.sanitizeScore(12.9), 12, "score floors")
equal(Config.sanitizeScore(-4), 0, "negative score")
equal(Config.sanitizeScore(0 / 0), 0, "NaN score")
equal(Config.sanitizeScore("9"), 0, "text score")
equal(Config.sanitizeScore(math.huge), Config.MAX_SCORE, "huge score")
equal(Config.formatScore(Config.get("stage"), 42), "Stage 42", "stage format")
equal(Config.formatScore(Config.get("rebirth"), 3), "3", "rebirth format")
do
	-- Power: a permanent board that never pays a weekly prize, stored as a log score so any team power fits.
	local power = Config.get("power")
	check(power ~= nil and not power.weekly and power.log == true, "power must be a permanent log board")
	equal(Config.formatScore(power, Config.logScore(12345)), "12,345", "power format")
	check(Config.logScore(2e12) > Config.logScore(1e12), "power above MAX_SCORE still ranks")
	equal(Config.logScore(nil), 0, "missing power")
	local gems = Config.prizeFor({ power = 1 })
	equal(gems, 0, "the power board pays no weekly prize")
end
check(Config.TOP_COUNT >= 10 and Config.TOP_COUNT <= 100, "TOP_COUNT must fit one OrderedDataStore page")
-- OrderedDataStore budget is 5 + 2 x players reads per minute, 30 + 5 x players writes per minute.
check(#Config.Boards * 60 / Config.REFRESH_SECONDS <= 5, "refresh reads exceed the one-player budget")
check(#Config.Boards * 60 / Config.WRITE_SECONDS <= 5, "writes per player exceed the per-player budget")

-- The service against a fake store -------------------------------------------------------------------------

local function newWorld()
	local world = { now = NOW, failing = false, reads = 0, writes = {} :: { string }, warnings = 0 }
	local data: { [string]: { [string]: number } } = {}
	world.data = data

	local function getStore(name: string): any
		if world.failing then
			error("datastore down")
		end
		local values = data[name]
		if not values then
			values = {}
			data[name] = values
		end
		local store = {}
		function store.UpdateAsync(_self: any, key: string, transform: (number?) -> number)
			values[key] = transform(values[key])
			table.insert(world.writes, `{name}:{key}={values[key]}`)
		end
		function store.GetSortedAsync(_self: any, ascending: boolean, pageSize: number): any
			world.reads += 1
			check(ascending == false, "boards must be read highest first")
			local items = {}
			for key, value in values do
				table.insert(items, { key = key, value = value })
			end
			table.sort(items, function(a: any, b: any): boolean
				if a.value ~= b.value then
					return a.value > b.value
				end
				return a.key < b.key
			end)
			local page = {}
			for index = 1, math.min(pageSize, #items) do
				page[index] = items[index]
			end
			return {
				GetCurrentPage = function(): { any }
					return page
				end,
			}
		end
		return store
	end

	local modules = { LeaderboardConfig = Config, LeaderboardRemotes = {} }
	local Service = luau.load(fs.readFile("src/ServerScriptService/Leaderboards/LeaderboardService.luau"), {
		debugName = "LeaderboardService",
		environment = {
			game = {
				GetService = function(_self: any, _name: string): any
					return {
						Shared = { LeaderboardConfig = "LeaderboardConfig", LeaderboardRemotes = "LeaderboardRemotes" },
					}
				end,
			},
			require = function(name: string): any
				return modules[name]
			end,
		},
	})()
	world.service = Service.new({
		getStore = getStore,
		getName = function(userId: number): string
			if userId == 404 then
				error("no such user")
			end
			return `User{userId}`
		end,
		now = function(): number
			return world.now
		end,
		warn = function(_message: string)
			world.warnings += 1
		end,
	})
	return world
end

local stage, tower = Config.get("stage"), Config.get("tower")
local towerStore = Config.storeName(tower, Config.period(tower, NOW))

do
	local w = newWorld()
	local s = w.service
	s.report(1, "stage", 12)
	s.report(1, "stage", 9)
	s.report(1, "nope", 99)
	s.report(1, "stage", "40")
	equal(s.score(1, stage), 12, "score only goes up")
	s.flush()
	equal(table.concat(w.writes, "|"), "RankStageV1:1=12", "first flush writes the changed score once")
	s.flush()
	equal(#w.writes, 1, "an unchanged score is not rewritten")
	s.report(1, "stage", 13)
	s.flush()
	equal(#w.writes, 1, "a second write waits WRITE_SECONDS")
	w.now += Config.WRITE_SECONDS
	s.flush()
	equal(w.writes[2], "RankStageV1:1=13", "write after the interval")
	s.report(1, "stage", 14)
	s.report(1, "tower", 0)
	s.forget(1)
	equal(w.writes[3], "RankStageV1:1=14", "leaving writes the pending score at once")
	equal(#w.writes, 3, "a zero score is never written")
	equal(s.score(1, stage), 0, "a player who left is forgotten")
	s.forget(1)
	equal(#w.writes, 3, "forgetting twice writes nothing")
end

do
	local w = newWorld()
	local s = w.service
	local before = s.snapshot(1, "stage")
	equal(before.available, false, "no rows before the first read")
	equal(#before.rows, 0, "no rows before the first read (count)")
	equal(s.snapshot(1, "nope"), nil, "unknown board has no snapshot")
	for userId = 1, Config.TOP_COUNT + 5 do
		s.report(userId, "stage", userId)
	end
	s.report(404, "stage", 1000)
	s.flush()
	s.refresh()
	local reads = w.reads
	equal(reads, #Config.Boards, "one read per board per refresh")
	local snapshot = s.snapshot(Config.TOP_COUNT + 5, "stage")
	equal(w.reads, reads, "a snapshot never reads the store")
	equal(snapshot.available, true, "rows after a read")
	equal(#snapshot.rows, Config.TOP_COUNT, "rows are capped at TOP_COUNT")
	equal(snapshot.rows[1].name, "Wandering Cultivator", "a failed name lookup falls back")
	equal(snapshot.rows[1].score, 1000, "highest first")
	equal(snapshot.rows[2].name, `User{Config.TOP_COUNT + 5}`, "second row name")
	equal(snapshot.rows[2].you, true, "own row is marked")
	equal(snapshot.rows[3].you, false, "other rows are not marked")
	equal(snapshot.rows[2].rank, 2, "ranks count from 1")
	equal(snapshot.rows[1].userId, nil, "user ids are not sent to clients")
	equal(snapshot.yourScore, Config.TOP_COUNT + 5, "own live score")
	equal(snapshot.resetsAt, nil, "permanent board has no reset")
	local low = s.snapshot(1, "stage")
	equal(low.yourScore, 1, "own score outside the top")
	for _, row in low.rows do
		check(not row.you, "a player outside the top has no marked row")
	end
	for index = 2, #snapshot.rows do
		check(snapshot.rows[index - 1].score >= snapshot.rows[index].score, `row {index} out of order`)
	end
end

do
	-- Weekly board: a new week is a new, empty store, and last week's score does not carry over.
	local w = newWorld()
	local s = w.service
	s.report(7, "tower", 30)
	s.flush()
	s.refresh()
	equal(w.data[towerStore]["7"], 30, "tower score lands in this week's store")
	local snapshot = s.snapshot(7, "tower")
	equal(#snapshot.rows, 1, "tower row this week")
	equal(snapshot.resetsAt, Tower.getResetTime(NOW), "tower reset time")
	w.now += WEEK
	local turned = s.snapshot(7, "tower")
	equal(#turned.rows, 0, "rows from last week are not shown after the reset")
	equal(turned.yourScore, 0, "last week's score is gone after the reset")
	s.report(7, "tower", 2)
	equal(s.score(7, tower), 2, "a lower floor counts in the new week")
	s.flush()
	local nextStore = Config.storeName(tower, Config.period(tower, w.now))
	equal(w.data[nextStore]["7"], 2, "new week's score goes to the new store")
	equal(w.data[towerStore]["7"], 30, "last week's store is left alone")
end

do
	-- A failing store never throws and never loses the score.
	local w = newWorld()
	local s = w.service
	s.report(3, "stage", 20)
	s.flush()
	s.refresh()
	w.failing = true
	s.report(3, "stage", 25)
	w.now += Config.WRITE_SECONDS
	local ok = pcall(function()
		s.flush()
		s.refresh()
		s.flush()
	end)
	check(ok, "a failing store must not throw")
	check(w.warnings >= 1 and w.warnings <= 2 * #Config.Boards, "a failing store warns, but not on every call")
	local snapshot = s.snapshot(3, "stage")
	equal(snapshot.rows[1].score, 20, "the last rows are kept while the store fails")
	equal(snapshot.yourScore, 25, "the live score is still shown")
	w.failing = false
	s.flush()
	equal(w.data.RankStageV1["3"], 20, "a failed write is retried only after WRITE_SECONDS")
	w.now += Config.WRITE_SECONDS
	s.flush()
	equal(w.data.RankStageV1["3"], 25, "the failed score is written once the store is back")
end

do
	-- A session that starts from an older profile never lowers the stored record.
	local w = newWorld()
	local s = w.service
	s.report(5, "stage", 80)
	s.forget(5)
	s.report(5, "stage", 60)
	s.flush()
	equal(w.data.RankStageV1["5"], 80, "a lower score from a later session does not lower the record")
end

-- 榜賞 Ranking prizes -----------------------------------------------------------------------------------------

do
	-- Tiers rise in rank and fall in Gems, and end at the last shown row.
	local lastRank, lastGems = 0, math.huge
	for _, tier in Config.Prizes do
		check(tier.maxRank > lastRank, `prize tier {tier.maxRank} is not after {lastRank}`)
		check(
			tier.gems > 0 and tier.gems < lastGems and tier.gems == math.floor(tier.gems),
			`prize tier {tier.maxRank} Gems`
		)
		lastRank, lastGems = tier.maxRank, tier.gems
	end
	equal(Config.Prizes[1].maxRank, 1, "the first tier is rank 1")
	equal(lastRank, Config.TOP_COUNT, "the last tier ends at TOP_COUNT")
	for rank = 1, Config.TOP_COUNT do
		check(Config.prizeGems(rank) > 0, `rank {rank} pays nothing`)
		check(
			Config.prizeGems(rank) <= Config.prizeGems(math.max(1, rank - 1)),
			`rank {rank} pays more than rank {rank - 1}`
		)
	end
	equal(Config.prizeGems(1), Config.Prizes[1].gems, "rank 1 prize")
	equal(Config.prizeGems(Config.TOP_COUNT + 1), 0, "outside the top pays nothing")
	for _, bad in { 0, -1, 1.5, 0 / 0, math.huge, "1", {}, true } :: { any } do
		equal(Config.prizeGems(bad), 0, `prizeGems({tostring(bad)})`)
	end
	equal(Config.prizeGems(nil), 0, "prizeGems(nil)")
	check(#Config.describePrizes() > 0, "describePrizes is empty")

	-- Save
	local thisWeek = Tower.getWeekId(NOW)
	equal(Config.defaultPrizeSave().week, 0, "default prize save")
	equal(Config.sanitizePrizeSave({ week = thisWeek - 1 }, NOW).week, thisWeek - 1, "a valid stamp is kept")
	equal(Config.sanitizePrizeSave({ week = thisWeek }, NOW).week, thisWeek, "this week's stamp is kept")
	equal(Config.sanitizePrizeSave({ week = thisWeek - 1.5 }, NOW).week, thisWeek - 2, "a fractional stamp floors")
	for _, bad in
		{
			false,
			7,
			"x",
			{},
			{ week = "3" },
			{ week = -1 },
			{ week = 0 / 0 },
			{ week = math.huge },
			{ week = thisWeek + 1 },
		} :: { any }
	do
		equal(Config.sanitizePrizeSave(bad, NOW).week, 0, "a bad prize stamp is dropped")
	end
	equal(Config.sanitizePrizeSave(nil, NOW).week, 0, "a missing prize save")

	-- When a week is payable
	local weekStart = Tower.getResetTime(NOW) - WEEK
	local grace = Config.PRIZE_GRACE_SECONDS
	check(grace >= Config.WRITE_SECONDS * 2, "the grace period must outlast the last score writes")
	equal(Config.prizeWait(weekStart), grace, "prizeWait at the reset")
	equal(Config.prizeWait(weekStart + grace - 1), 1, "prizeWait one second before the end of grace")
	equal(Config.prizeWait(weekStart + grace), 0, "prizeWait at the end of grace")
	equal(Config.prizeWait(NOW), 0, "prizeWait mid-week")
	equal(Config.payableWeek({ week = 0 }, NOW), thisWeek - 1, "a new save is paid for last week")
	equal(Config.payableWeek({ week = thisWeek - 2 }, NOW), thisWeek - 1, "an older stamp is paid for last week only")
	equal(Config.payableWeek({ week = thisWeek - 1 }, NOW), nil, "last week is not paid twice")
	equal(Config.payableWeek({ week = thisWeek }, NOW), nil, "a stamp of this week pays nothing")
	equal(Config.payableWeek({ week = 0 }, weekStart + grace - 1), nil, "nothing is paid inside the grace period")
	equal(Config.payableWeek({ week = 0 }, weekStart + grace), thisWeek - 1, "payable once grace is over")
	equal(Config.payableWeek({ week = 0 }, Tower.WEEK_EPOCH + 5000), nil, "there is no week before the first")

	-- prizeFor
	local gems, places = Config.prizeFor({ tower = 1, duel = 7, raid = Config.TOP_COUNT + 1, stage = 1, rebirth = 1 })
	equal(gems, Config.prizeGems(1) + Config.prizeGems(7), "prizeFor adds the weekly boards only")
	equal(#places, 2, "prizeFor lists one place per paid board")
	equal(places[1].board, "tower", "places are in board order")
	equal(places[2].rank, 7, "a place carries its rank")
	local none, nonePlaces = Config.prizeFor({})
	check(none == 0 and #nonePlaces == 0, "no ranks, no prize")
end

do
	-- Final ranks come from last week's stores, once per server.
	local w = newWorld()
	local s = w.service
	local duel = Config.get("duel")
	for userId = 1, Config.TOP_COUNT + 3 do
		s.report(userId, "tower", userId)
	end
	s.report(9, "duel", 500)
	s.report(8, "duel", 400)
	s.flush()
	local week = Tower.getWeekId(NOW)
	w.now += WEEK + Config.PRIZE_GRACE_SECONDS
	-- This week's scores must not count for last week.
	s.report(1, "tower", 999)
	w.now += Config.WRITE_SECONDS
	s.flush()

	local reads = w.reads
	local top = s.finalRanks(Config.TOP_COUNT + 3, week)
	equal(top.tower, 1, "the highest floor last week is rank 1")
	equal(top.duel, nil, "no rank on a board the player was not on")
	equal(w.reads - reads, 3, "one read per weekly board")
	equal(s.finalRanks(9, week).duel, 1, "duel rank 1")
	equal(s.finalRanks(8, week).duel, 2, "duel rank 2")
	equal(s.finalRanks(4, week).tower, Config.TOP_COUNT, "the last ranked row")
	equal(s.finalRanks(3, week).tower, nil, "outside the top has no rank")
	equal(s.finalRanks(1, week).tower, nil, "this week's score does not rank last week")
	equal(w.reads - reads, 3, "final ranks are read once per server")
	equal(w.data[Config.storeName(duel, week)]["9"], 500, "last week's store is untouched")

	-- A score still unwritten when the week turns is written to last week's board, not dropped.
	local l = newWorld()
	l.service.report(6, "tower", 10)
	l.service.flush()
	l.service.report(6, "tower", 25) -- inside WRITE_SECONDS: stays pending
	l.now = Tower.getResetTime(NOW) + 1
	l.service.report(6, "tower", 3)
	l.service.flush()
	equal(l.data[Config.storeName(tower, week)]["6"], 25, "a pending score is written to the week it was made in")
	equal(l.data[Config.storeName(tower, week + 1)]["6"], 3, "the new week's score goes to the new store")
	local written = #l.writes
	l.now += Config.WRITE_SECONDS
	l.service.flush()
	equal(#l.writes, written, "a late score is written once")
	l.now += Config.PRIZE_GRACE_SECONDS
	equal(l.service.finalRanks(6, week).tower, 1, "the late score ranks last week")

	-- A score that could not be written before the late window closed is dropped, so a final board is final.
	check(
		Config.LATE_WRITE_SECONDS < Config.PRIZE_GRACE_SECONDS,
		"late writes must end before boards are read as final"
	)
	check(Config.LATE_WRITE_SECONDS > Config.WRITE_SECONDS, "the late window must outlast one write period")
	local weekStart = Tower.getResetTime(NOW)
	check(not Config.periodClosed(tower, week, weekStart - 1), "the current week is open")
	check(
		not Config.periodClosed(tower, week, weekStart + Config.LATE_WRITE_SECONDS - 1),
		"last week is open in the late window"
	)
	check(
		Config.periodClosed(tower, week, weekStart + Config.LATE_WRITE_SECONDS),
		"last week closes after the late window"
	)
	check(Config.periodClosed(tower, week - 1, weekStart), "older weeks are closed")
	check(not Config.periodClosed(Config.get("stage"), 0, weekStart + WEEK), "a permanent board never closes")
	local c = newWorld()
	c.service.report(6, "tower", 10)
	c.service.flush()
	c.service.report(6, "tower", 25)
	c.failing = true
	c.now = weekStart + 1
	c.service.report(6, "tower", 3)
	c.service.flush()
	c.failing = false
	c.now = weekStart + Config.LATE_WRITE_SECONDS
	c.service.flush()
	equal(c.data[Config.storeName(tower, week)]["6"], 10, "a score is not written to a closed week")
	local closedWrites = #c.writes
	c.now += Config.WRITE_SECONDS
	c.service.flush()
	equal(#c.writes, closedWrites, "a dropped late score is not tried again")

	-- A failed read pays nothing and is asked again.
	local f = newWorld()
	f.service.report(2, "tower", 10)
	f.service.flush()
	f.now += WEEK + Config.PRIZE_GRACE_SECONDS
	f.failing = true
	local ok, ranks = pcall(f.service.finalRanks, 2, week)
	check(ok and ranks == nil, "a failed read must return nil, not throw")
	f.failing = false
	equal(f.service.finalRanks(2, week).tower, 1, "a failed read is not cached")
end

-- Wiring ---------------------------------------------------------------------------------------------------

local serverSource = fs.readFile("src/ServerScriptService/Leaderboards/Leaderboards.server.luau")
check(string.find(serverSource, "GetOrderedDataStore", 1, true) ~= nil, "server must use an OrderedDataStore")
check(
	string.find(serverSource, "GetOrderedDataStore(ProgressionStores.current(name))", 1, true) ~= nil,
	"the live board must use the release namespace for reads and writes"
)
check(
	select(2, string.gsub(serverSource, "OnServerEvent", "")) == 1,
	"the server must listen to exactly one remote (the board request)"
)
do
	local function has(source: string, text: string): boolean
		return string.find(source, text, 1, true) ~= nil
	end
	local from = string.find(serverSource, "local function payPrize", 1, true)
	local to = string.find(serverSource, "local function onPlayerAdded", 1, true)
	check(from ~= nil and to ~= nil and from < to, "Leaderboards.server has no payPrize")
	local body = string.sub(serverSource, from or 1, to or 1)
	local stamped = string.find(body, "save.week = week", 1, true)
	local granted = string.find(body, "local granted = grantGems(player, gems)", 1, true)
	check(has(body, "save.week = paidWeek"), "a refused grant must leave the week owed")
	check(has(body, "elseif granted == nil then"), "a grant that threw must not be retried")
	local told = string.find(body, "prizeRemote:FireClient", 1, true)
	check(
		stamped ~= nil and granted ~= nil and told ~= nil and stamped < granted and granted < told,
		"payPrize must stamp the week, then grant, then tell the client"
	)
	check(
		has(body, "LeaderboardConfig.payableWeek(save, os.time())"),
		"payPrize must take the week from the server clock"
	)
	check(has(body, "save.week >= week"), "payPrize must re-check the stamp after the store read")
	check(
		has(serverSource, "LeaderboardConfig.sanitizePrizeSave(profile.rankPrizes, now)"),
		"the prize save is not loaded"
	)
	check(
		has(serverSource, "PlayerData.registerSection(PRIZE_SECTION, writeProfile)"),
		"the prize save is not registered"
	)
	check(
		has(serverSource, "PlayerData.releaseSection(player, PRIZE_SECTION)"),
		"the prize save is not released on leave"
	)
	check(has(serverSource, "profile.rankPrizes = { week = save.week }"), "the prize stamp is not written")
	for _, banned in { "MarketplaceService", "ProcessReceipt", "Robux" } do
		check(not has(serverSource, banned), `Leaderboards.server mentions {banned}`)
	end
	local schema = fs.readFile("src/ServerScriptService/Persistence/ProfileSchema.luau")
	check(has(schema, "rankPrizes: LeaderboardConfig.PrizeSave,"), "ProfileSchema.Profile has no rankPrizes")
	check(has(schema, "rankPrizes = LeaderboardConfig.defaultPrizeSave(),"), "the default profile has no rankPrizes")
	check(
		has(schema, "rankPrizes = LeaderboardConfig.sanitizePrizeSave(data.rankPrizes, os.time()),"),
		"migrate does not sanitize rankPrizes"
	)
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/RankingsUI.client.luau")
	check(
		has(ui, "LeaderboardRemotes.getRemote(LeaderboardRemotes.PRIZE).OnClientEvent"),
		"the client does not show the prize"
	)
	check(not has(ui, "LeaderboardRemotes.PRIZE):FireServer"), "the client must never send on the prize remote")
end

do
	local server = fs.readFile("src/ServerScriptService/Leaderboards/Leaderboards.server.luau")
	local _, listeners = string.gsub(server, "GetAttributeChangedSignal%(POWER_ATTRIBUTE%)", "")
	equal(listeners, 1, "the power attribute is listened to once per player")
	for _, needle in
		{
			"local POWER_ATTRIBUTE = HeroLineupRemotes.Attributes.BattlePower",
			"player:GetAttributeChangedSignal(POWER_ATTRIBUTE):Connect(reportPower)",
			'service.report(userId, "power", LeaderboardConfig.logScore(player:GetAttribute(POWER_ATTRIBUTE)))',
		}
	do
		check(string.find(server, needle, 1, true) ~= nil, `Leaderboards.server.luau lacks: {needle}`)
	end
	check(
		string.find(
			fs.readFile("src/ServerScriptService/AutoBattleService.server.luau"),
			'player:SetAttribute("BattleTeamPower", power)',
			1,
			true
		) ~= nil,
		"the server must set the team power attribute"
	)
	check(
		string.find(
			fs.readFile("src/ReplicatedStorage/HeroLineupRemotes.luau"),
			'BattlePower = "BattleTeamPower"',
			1,
			true
		) ~= nil,
		"the shared name of the team power attribute must match the one the arena sets"
	)
	check(
		string.find(
			fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau"),
			"player:GetAttribute(HeroLineupRemotes.Attributes.BattlePower)",
			1,
			true
		) ~= nil,
		"the Heroes panel must show the same team power as the arena HUD"
	)
end

for path, call in
	{
		["src/ServerScriptService/Tower.server.luau"] = 'LeaderboardScores.report(player, "tower", floor)',
		["src/ServerScriptService/Rebirth/RebirthService.luau"] = 'LeaderboardScores.report(player, "rebirth", save.count)',
	}
do
	check(string.find(fs.readFile(path), call, 1, true) ~= nil, `{path} must report its score`)
end

print(`leaderboards: {#Config.Boards} boards, top {Config.TOP_COUNT}, {checks} checks`)
if #failures > 0 then
	for _, failure in failures do
		print("  FAIL " .. failure)
	end
	process.exit(1)
end
print("leaderboards: OK")
