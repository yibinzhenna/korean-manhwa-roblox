--[[
	Headless test of 同盟 Alliance (run with Lune from the repo root):

	  lune run tools/verify/alliance.luau

	Loads the real modules from source (AllianceConfig, AllianceRemotes, ProfileSchema and everything they
	require) and runs the real src/ServerScriptService/Alliance/Alliance.server.luau, twice (two game
	servers), against one fake data store, a fake clock and fake currency bridges. Checks:

	  * config: names, milestones rise, shares, points per action name a metric some service counts;
	  * records: sanitize, week rollover, seats, leadership passing on, points, ranking, the open list;
	  * save: defaults, sanitize, rollover, old profiles through the real ProfileSchema.migrate;
	  * the server: locked under UNLOCK_STAGE, founding costs Coins (returned when the store fails), the
	    last seat is given once across two servers, a member the record no longer lists is dropped, points
	    reach the store in rounds and survive a failed round, milestones need the alliance's points and the
	    member's share, are paid once per player per week whatever the alliance, leaving starts the wait and
	    passes the leadership on, and an alliance everyone left is gone.

	The panel and the live remotes are covered by smoke.luau.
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

-- Source tree as script-like nodes ------------------------------------------------------------------------
local function node(name: string, parent: any, path: string?): any
	local self = { Name = name, Parent = parent, __path = path }
	if parent then
		parent[name] = self
	end
	return self
end
local function mount(dir: string, parent: any)
	for _, entry in fs.readDir(dir) do
		local path = `{dir}/{entry}`
		if fs.isDir(path) then
			mount(path, node(entry, parent))
		else
			local stem = string.match(entry, "^(.+)%.luau$")
			if stem and not string.find(stem, "%.") then
				node(stem, parent, path)
			end
		end
	end
end
local ReplicatedStorage = node("ReplicatedStorage", nil)
local ServerScriptService = node("ServerScriptService", nil)
mount("src/ReplicatedStorage", ReplicatedStorage)
mount("src/ServerScriptService", ServerScriptService)

-- Fake world ------------------------------------------------------------------------------------------------
local clock = 0 -- os.time()
local ticks = 0 -- os.clock()
local fakeOs = setmetatable({
	time = function(): number
		return clock
	end,
	clock = function(): number
		return ticks
	end,
}, { __index = os })

local function signal(): any
	local listeners = {}
	return {
		Connect = function(_, listener: (...any) -> ())
			table.insert(listeners, listener)
		end,
		fire = function(...: any)
			for _, listener in listeners do
				listener(...)
			end
		end,
	}
end

local Instance = {}
local instanceMeta = {}
instanceMeta.__index = function(self: any, key: string): any
	return rawget(self, "__methods")[key] or rawget(self, "__children")[key]
end
instanceMeta.__newindex = function(self: any, key: string, value: any)
	if key == "Parent" and value then
		local children = rawget(value, "__children")
		if children then
			children[rawget(self, "Name")] = self
		else
			value[rawget(self, "Name")] = self
		end
	end
	rawset(self, key, value)
end
function Instance.new(className: string): any
	local self: any = { ClassName = className, Name = className, __children = {} }
	self.__methods = {
		IsA = function(_, name: string): boolean
			return name == className
		end,
		FindFirstChild = function(_, name: string): any
			return self.__children[name]
		end,
		WaitForChild = function(_, name: string): any
			return self.__children[name]
		end,
	}
	if className == "RemoteEvent" then
		self.OnServerEvent = signal()
		self.sent = {}
		self.__methods.FireClient = function(_, player: any, ...: any)
			table.insert(self.sent, { player = player, args = { ... } })
		end
	elseif className == "BindableFunction" then
		self.__methods.Invoke = function(_, ...: any): ...any
			return self.OnInvoke(...)
		end
	elseif className == "BindableEvent" then
		self.Event = signal()
		self.__methods.Fire = function(_, ...: any)
			self.Event.fire(...)
		end
	end
	return setmetatable(self, instanceMeta)
end
local function child(className: string, name: string, parent: any): any
	local instance = Instance.new(className)
	instance.Name = name
	instance.Parent = parent
	return instance
end

local DAY = 86400
-- Wednesday 2026-12-09 12:00:00 UTC.
local NOW = 1796817600
clock = NOW

-- One data store shared by every server.
local storeData: { [string]: { [string]: any } } = {}
local storesFail = false
local storeCalls = { get = 0, update = 0 }
-- Runs once inside the next UpdateAsync, before its transform: another server getting in first.
local beforeUpdate: (() -> ())? = nil
-- Runs once after the next UpdateAsync has written: the write coming back late.
local afterUpdate: (() -> ())? = nil
local function copy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for key, inner in value do
		out[key] = copy(inner)
	end
	return out
end
-- Ordered stores shared by every server: name -> key -> value.
local ordered: { [string]: { [string]: number } } = {}
local orderedWrites = 0
local DataStoreService = {
	GetOrderedDataStore = function(_, name: string): any
		ordered[name] = ordered[name] or {}
		local data = ordered[name]
		local store = {}
		function store.UpdateAsync(_, key: string, transform: (any) -> any)
			if storesFail then
				error("store down")
			end
			orderedWrites += 1
			data[key] = transform(data[key])
		end
		function store.GetSortedAsync(_, ascending: boolean, size: number): any
			if storesFail then
				error("store down")
			end
			local rows = {}
			for key, value in data do
				table.insert(rows, { key = key, value = value })
			end
			table.sort(rows, function(a, b)
				if ascending then
					return a.value < b.value
				end
				return a.value > b.value
			end)
			local page = {}
			for index = 1, math.min(size, #rows) do
				page[index] = rows[index]
			end
			return {
				GetCurrentPage = function(): any
					return page
				end,
			}
		end
		return store
	end,
	GetDataStore = function(_, name: string): any
		storeData[name] = storeData[name] or {}
		local data = storeData[name]
		local store = {}
		function store.GetAsync(_, key: string): any
			if storesFail then
				error("store down")
			end
			storeCalls.get += 1
			return copy(data[key])
		end
		function store.UpdateAsync(_, key: string, transform: (any) -> any): any
			if storesFail then
				error("store down")
			end
			storeCalls.update += 1
			local hook = beforeUpdate
			if hook then
				beforeUpdate = nil
				hook()
			end
			local result = transform(copy(data[key]))
			if result == nil then
				return nil
			end
			data[key] = copy(result)
			local late = afterUpdate
			if late then
				afterUpdate = nil
				late()
			end
			return copy(result)
		end
		return store
	end,
}

local Color3 = {
	fromRGB = function(r: number, g: number, b: number): any
		return { R = r, G = g, B = b }
	end,
	fromHex = function(hex: string): any
		return { hex = hex }
	end,
	new = function(r: number, g: number, b: number): any
		return { R = r, G = g, B = b }
	end,
}

type Server = {
	load: (any) -> any,
	players: { any },
	join: (userId: number, name: string, stage: number, profile: any?) -> any,
	quit: (player: any) -> any,
	act: (player: any, ...any) -> any,
	last: (player: any) -> (any, any),
	progress: (player: any, metric: string, amount: number) -> (),
	round: () -> (),
	close: () -> (),
	coins: { [any]: number },
	gems: { [any]: number },
	events: { string },
}

-- One game server: its own services, modules and Alliance script, all on the shared store and clock.
local function boot(): Server
	local Storage = setmetatable({}, { __index = ReplicatedStorage })
	Storage.FindFirstChild = function(self: any, name: string): any
		return rawget(self, name)
	end
	Storage.WaitForChild = Storage.FindFirstChild
	local ServerStorage = Instance.new("ServerStorage")
	local Players = { PlayerAdded = signal(), PlayerRemoving = signal() }
	local online: { any } = {}
	function Players.GetPlayers(): { any }
		return online
	end
	local coins: { [any]: number } = {}
	local gems: { [any]: number } = {}
	local economy = child("Folder", "StoryEconomyBridge", ServerStorage)
	child("BindableFunction", "SpendCoins", economy).OnInvoke = function(player: any, amount: number): boolean
		if (coins[player] or 0) < amount then
			return false
		end
		coins[player] -= amount
		return true
	end
	child("BindableFunction", "GrantCoins", economy).OnInvoke = function(player: any, amount: number): boolean
		coins[player] = (coins[player] or 0) + amount
		return true
	end
	child("BindableFunction", "GrantGems", economy).OnInvoke = function(player: any, amount: number): boolean
		gems[player] = (gems[player] or 0) + amount
		return true
	end

	local services = {
		ReplicatedStorage = Storage,
		ServerStorage = ServerStorage,
		Players = Players,
		DataStoreService = DataStoreService,
	}
	local closers: { () -> () } = {}
	local game = {
		GetService = function(_, name: string): any
			return services[name] or {}
		end,
		BindToClose = function(_, callback: () -> ())
			table.insert(closers, callback)
		end,
	}
	local profiles: { [any]: any } = {}
	local writers: { [string]: (any, any) -> () } = {}
	local events: { string } = {}
	local overrides: { [string]: any } = {
		["src/ServerScriptService/Persistence/PlayerData.luau"] = {
			registerSection = function(name: string, writer: (any, any) -> ())
				writers[name] = writer
			end,
			waitForProfile = function(player: any): any
				return profiles[player]
			end,
			releaseSection = function(player: any, name: string)
				writers[name](player, profiles[player])
			end,
		},
		["src/ServerScriptService/Analytics/AnalyticsHook.luau"] = {
			record = function(_, name: string, value: number)
				table.insert(events, `{name}:{value}`)
			end,
		},
	}
	-- Threads parked in task.wait: the points round.
	local parked: { thread } = {}
	local loaded: { [string]: any } = {}
	local function load(target: any): any
		local path = target.__path
		assert(path, "require of something that is not a module")
		if overrides[path] ~= nil then
			return overrides[path]
		end
		if loaded[path] == nil then
			loaded[path] = luau.load(fs.readFile(path), {
				debugName = path,
				environment = {
					script = target,
					require = load,
					game = game,
					os = fakeOs,
					Color3 = Color3,
					Instance = Instance,
					task = {
						spawn = function(callback: (...any) -> (), ...: any)
							coroutine.wrap(callback)(...)
						end,
						wait = function()
							table.insert(parked, coroutine.running())
							coroutine.yield()
						end,
					},
					warn = function(...: any)
						local message = table.concat({ ... }, " ")
						-- The one warning the tests cause on purpose: the store being down.
						if not string.find(message, "store down", 1, true) then
							table.insert(failures, "warn: " .. message)
						end
					end,
				},
			})() or true
		end
		return loaded[path]
	end

	local Remotes = load(Storage.Shared.AllianceRemotes)
	load(node("Alliance", ServerScriptService.Alliance, "src/ServerScriptService/Alliance/Alliance.server.luau"))
	local folder = Storage:FindFirstChild(Remotes.FOLDER_NAME)
	local action = folder:FindFirstChild(Remotes.ACTION)
	local syncRemote = folder:FindFirstChild(Remotes.SYNC)
	local Progress = load(ServerScriptService.Feats.FeatProgress)

	local server = { load = load, players = online, coins = coins, gems = gems, events = events } :: any
	function server.join(userId: number, name: string, stage: number, profile: any?): any
		local player: any = { UserId = userId, DisplayName = name, Parent = Players }
		local attributes: { [string]: any } = {}
		player.attributes = attributes
		function player.GetAttribute(_: any, attribute: string): any
			if attributes[attribute] ~= nil then
				return attributes[attribute]
			end
			return stage
		end
		function player.SetAttribute(_: any, attribute: string, value: any)
			attributes[attribute] = value
		end
		profiles[player] = profile or {}
		table.insert(online, player)
		Players.PlayerAdded.fire(player)
		return player
	end
	function server.quit(player: any): any
		Players.PlayerRemoving.fire(player)
		table.remove(online, table.find(online, player))
		return profiles[player]
	end
	function server.last(player: any): (any, any)
		for index = #syncRemote.sent, 1, -1 do
			if syncRemote.sent[index].player == player then
				return syncRemote.sent[index].args[1], syncRemote.sent[index].args[2]
			end
		end
		return nil, nil
	end
	function server.act(player: any, ...: any): any
		-- Past the per-player remote cooldown and this server's copy of the records.
		ticks += 30
		local before = #syncRemote.sent
		action.OnServerEvent.fire(player, ...)
		if #syncRemote.sent == before then
			return nil
		end
		local _, notice = server.last(player)
		return notice
	end
	function server.progress(player: any, metric: string, amount: number)
		Progress.add(player, metric, amount)
	end
	function server.round()
		local waiting = parked
		parked = {}
		for _, thread in waiting do
			coroutine.resume(thread)
		end
	end
	function server.close()
		for _, closer in closers do
			closer()
		end
	end
	return server
end

local A = boot()
local B = boot()
local Config = A.load(ReplicatedStorage.Shared.AllianceConfig)
local Remotes = A.load(ReplicatedStorage.Shared.AllianceRemotes)
local Schema = A.load(ServerScriptService.Persistence.ProfileSchema)
local ProgressionStores = A.load(ServerScriptService.Persistence.ProgressionStores)
local ACTIVE_STORE = ProgressionStores.current(Config.STORE)
local Actions = Remotes.Actions
local WEEK = Config.getWeekId(NOW)
local MAX = Config.MAX_MEMBERS
local OPEN = 20

local function has(source: string, text: string): boolean
	return string.find(source, text, 1, true) ~= nil
end
local function stored(id: number): any
	return (storeData[ACTIVE_STORE] or {})[Config.recordKey(id)]
end
local function openIds(): string
	local ids = {}
	for _, entry in Config.sanitizeOpen((storeData[ACTIVE_STORE] or {})[Config.OPEN_KEY]) do
		table.insert(ids, `{entry.id}:{entry.count}`)
	end
	return table.concat(ids, ",")
end

-- Config ----------------------------------------------------------------------------------------------------
do
	check(#Config.NAME_FIRST >= 8 and #Config.NAME_LAST >= 4, "too few name words")
	local names: { [string]: boolean } = {}
	for first = 1, #Config.NAME_FIRST do
		for last = 1, #Config.NAME_LAST do
			local name = Config.name(first, last)
			check(not names[name], `the name {name} appears twice`)
			check(#name <= 26, `the name {name} is {#name} characters`)
			names[name] = true
		end
	end
	for _, odd in { 0, -1, 0 / 0, "2", {}, 99, 1.5 } do
		check(names[Config.name(odd, odd)] == true, `name({tostring(odd)}) is not a listed name`)
	end
	equal(Config.name(2, 3), `{Config.NAME_FIRST[2]} {Config.NAME_LAST[3]}`, "name(2, 3)")
	local previous = 0
	local gems = 0
	for position, milestone in Config.Milestones do
		check(milestone.points > previous, `milestone {position} does not rise`)
		check(milestone.gems > 0, `milestone {position} pays nothing`)
		equal(Config.share(milestone), math.ceil(milestone.points / MAX), `milestone {position} share`)
		check(Config.share(milestone) >= 1, `milestone {position} asks nothing of the member`)
		previous = milestone.points
		gems += milestone.gems
	end
	check(gems <= 150, `the milestones pay {gems} Gems a week`)
	-- Every metric that earns points is one a service counts.
	local server = ""
	local function gather(dir: string)
		for _, entry in fs.readDir(dir) do
			local path = `{dir}/{entry}`
			if fs.isDir(path) then
				gather(path)
			else
				server ..= fs.readFile(path)
			end
		end
	end
	gather("src/ServerScriptService")
	local metrics = 0
	for metric, worth in Config.POINTS do
		metrics += 1
		check(worth >= 1 and worth % 1 == 0, `{metric} is worth {worth}`)
		check(has(server, `FeatProgress.add(player, "{metric}", `), `no service counts {metric}`)
	end
	check(metrics >= 4, "too few ways to earn points")
	equal(Config.POINTS.summon, nil, "summons (bought with Gems) earn alliance points")
	equal(Config.isUnlocked(Config.UNLOCK_STAGE - 1), false, "unlocked one stage early")
	equal(Config.isUnlocked(Config.UNLOCK_STAGE), true, "locked at the unlock stage")
	for _, odd in { 0 / 0, -1, "50", {} } do
		equal(Config.isUnlocked(odd), false, `isUnlocked({tostring(odd)})`)
	end
	check(Config.OPEN_MAX <= MAX, "the open list is longer than the panel's rows")
end

-- Records ---------------------------------------------------------------------------------------------------
do
	local record = Config.newRecord(7, 2, 3, "100", "Founder", NOW)
	equal(record.leader, "100", "founder leads")
	equal(Config.memberCount(record), 1, "founder is the only member")
	equal(record.week, WEEK, "new record week")
	for index = 2, MAX do
		equal(Config.addMember(record, tostring(100 + index), `M{index}`, NOW + index), true, `seat {index}`)
	end
	equal(Config.addMember(record, "999", "Late", NOW + 99), false, "a seat past the last")
	equal(Config.addMember(record, "102", "Renamed", NOW + 99), true, "a member joining again")
	equal(record.members["102"].name, "Renamed", "a member's name is refreshed")
	equal(record.members["102"].joined, NOW + 2, "joining again keeps the join time")
	equal(record.members["102"].seen, NOW + 99, "joining again marks the member as seen")
	equal(record.members["103"].seen, NOW + 3, "a new member is seen when they join")
	do
		-- 逐出 Idle members.
		local hall = Config.newRecord(9, 1, 1, "1", "A", NOW)
		Config.addMember(hall, "2", "B", NOW)
		Config.addMember(hall, "3", "C", NOW)
		local soon = NOW + Config.IDLE_SECONDS - 1
		equal(Config.isIdle(hall, "2", soon), false, "not idle before IDLE_SECONDS")
		equal(Config.isIdle(hall, "2", soon + 1), true, "idle at IDLE_SECONDS")
		equal(Config.isIdle(hall, "9", soon + 1), false, "a stranger is not idle")
		equal(Config.isStale(hall, "2", NOW + Config.SEEN_SECONDS - 1), false, "a fresh mark is not written again")
		equal(Config.isStale(hall, "2", NOW + Config.SEEN_SECONDS), true, "a day-old mark is written again")
		equal(Config.isStale(hall, "9", soon), false, "a stranger has no mark")
		check(Config.SEEN_SECONDS < Config.IDLE_SECONDS, "SEEN_SECONDS is not under IDLE_SECONDS")
		Config.addPoints(hall, { ["2"] = 4 }, soon)
		equal(hall.members["2"].seen, soon, "earning points marks the member as seen")
		equal(hall.members["3"].seen, NOW, "another member's points do not")
		Config.addPoints(hall, { ["3"] = 4 })
		equal(hall.members["3"].seen, NOW, "points added without a time do not mark the member")
		Config.addPoints(hall, { ["2"] = 4 }, NOW)
		equal(hall.members["2"].seen, soon, "an older time does not move the mark back")
		local later = soon + 1
		equal(Config.dismiss(hall, "1", "2", later), false, "an active member is not dismissed")
		equal(Config.dismiss(hall, "3", "3", later), false, "a member does not dismiss themselves")
		equal(Config.dismiss(hall, "9", "3", later), false, "a stranger dismisses nobody")
		equal(Config.dismiss(hall, "2", "9", later), false, "a stranger is not dismissed")
		equal(Config.memberCount(hall), 3, "refused dismissals remove nobody")
		equal(Config.dismiss(hall, "2", "1", later), true, "the idle leader is dismissed")
		equal(hall.leader, "2", "the leadership passes to the longest-standing member")
		equal(hall.points, 12, "the dismissed member's alliance keeps its points")
		-- A record written before `seen` was kept: its members read as seen now, whatever their join time.
		local old = {
			id = 4,
			first = 1,
			last = 1,
			leader = "1",
			week = WEEK,
			points = 0,
			members = {
				["1"] = { name = "A", points = 0, joined = NOW - 90 * DAY },
				["2"] = { name = "B", points = 0, joined = NOW - 90 * DAY, seen = 0 / 0 },
				["3"] = { name = "C", points = 0, joined = NOW - 90 * DAY, seen = NOW - 8 * DAY },
			},
		}
		local read = Config.sanitizeRecord(old, NOW)
		equal(read.members["1"].seen, NOW, "a member without a mark is seen now")
		equal(read.members["2"].seen, NOW, "a junk mark reads as now")
		equal(Config.isIdle(read, "1", NOW), false, "a member without a mark is not idle")
		equal(Config.isIdle(read, "3", NOW), true, "a kept mark is read")
	end
	equal(Config.memberCount(record), MAX, "member count when full")

	Config.addPoints(record, { ["100"] = 5, ["103"] = 9, ["999"] = 50, ["104"] = -3, ["105"] = 0 / 0 })
	equal(record.points, 14, "points of members only")
	equal(record.members["103"].points, 9, "member points")
	local ranked = Config.ranked(record)
	equal(ranked[1].key, "103", "most points first")
	equal(ranked[2].key, "100", "second by points")
	equal(ranked[2].leader, true, "the leader is marked")
	equal(ranked[3].key, "102", "ties by who joined first")
	equal(#ranked, MAX, "ranked length")

	Config.removeMember(record, "100")
	equal(record.leader, "102", "the longest-standing member inherits")
	equal(record.points, 14, "a leaver's points stay in the total")
	Config.removeMember(record, "555")
	equal(Config.memberCount(record), MAX - 1, "removing a stranger")

	local clean = Config.sanitizeRecord(copy(record), NOW)
	equal(clean.points, 14, "sanitize keeps the total")
	equal(clean.leader, "102", "sanitize keeps the leader")
	equal(Config.memberCount(clean), MAX - 1, "sanitize keeps the members")
	local nextWeek = Config.sanitizeRecord(copy(record), NOW + 7 * DAY)
	equal(nextWeek.points, 0, "a new week zeroes the total")
	equal(nextWeek.members["103"].points, 0, "a new week zeroes the members")
	equal(nextWeek.week, WEEK + 1, "a new week is stamped")
	local behind = Config.sanitizeRecord(copy(nextWeek), NOW)
	equal(behind.week, WEEK + 1, "a server whose clock is behind does not turn the week back")

	local lost = copy(record)
	lost.leader = "nobody"
	equal(Config.sanitizeRecord(lost, NOW).leader, "102", "a missing leader is replaced")
	local crowded = copy(record)
	for index = 1, 30 do
		crowded.members[tostring(5000 + index)] = { name = "X", points = 0, joined = NOW }
	end
	equal(Config.memberCount(Config.sanitizeRecord(crowded, NOW)), MAX, "sanitize caps the members")
	for _, odd in { false, 5, "x", {}, { id = 0, members = {} }, { id = 3 }, { id = 3, members = {} } } do
		equal(Config.sanitizeRecord(odd, NOW), nil, `sanitizeRecord of junk`)
	end
	local junk = Config.sanitizeRecord({
		id = 3,
		first = "x",
		last = 99,
		week = WEEK,
		points = 0 / 0,
		members = { ["12"] = { name = 5, points = -4, joined = "x" }, bad = {}, ["13"] = 7 },
	}, NOW)
	equal(Config.memberCount(junk), 1, "junk members are dropped")
	equal(junk.members["12"].name, "Wanderer", "a junk name")
	equal(junk.points, 0, "junk points")
	equal(Config.name(junk.first, junk.last), Config.name(1, #Config.NAME_LAST), "junk name words")
	-- Ranking keys.
	local rank = Config.readRank(Config.rankKey(record), 14)
	equal(rank.id, 7, "rank id")
	equal(Config.name(rank.first, rank.last), Config.name(2, 3), "rank name")
	equal(rank.points, 14, "rank points")
	for _, odd in
		{ { "7_2", 5 }, { "x_1_1", 5 }, { "0_1_1", 5 }, { "7_2_3", 0 }, { "7_2_3", 0 / 0 }, { 7, 5 }, { "7_2_3", "5" } }
	do
		equal(Config.readRank(odd[1], odd[2]), nil, `readRank of junk {tostring(odd[1])}`)
	end
	check(Config.rankStore(WEEK) ~= Config.rankStore(WEEK + 1), "two weeks share a ranking")
	equal(#Config.cleanName(string.rep("n", 99)), Config.NAME_MAX, "a long name is cut")
	-- A cut never splits a character.
	for lead = 0, 3 do
		local cut = Config.cleanName(string.rep("a", lead) .. string.rep("劍", 20))
		check(
			utf8.len(cut) ~= nil and #cut <= Config.NAME_MAX and #cut > Config.NAME_MAX - 3,
			`a name is cut mid-character (lead {lead})`
		)
	end
	equal(Config.cleanName("\255\254"), "Wanderer", "a name that is not UTF-8")

	-- The open list.
	local list = Config.listOpen(nil, 7, clean)
	equal(#list, 1, "an alliance with a free seat is listed")
	equal(list[1].count, MAX - 1, "its seats taken")
	list = Config.listOpen(list, 7, clean)
	equal(#list, 1, "listing twice")
	local full = copy(clean)
	Config.addMember(full, "777", "Full", NOW)
	equal(#Config.listOpen(list, 7, full), 0, "a full alliance is unlisted")
	equal(#Config.listOpen(list, 7, nil), 0, "a gone alliance is unlisted")
	for id = 1, Config.OPEN_MAX + 5 do
		list = Config.listOpen(list, 100 + id, Config.newRecord(100 + id, 1, 1, "1", "A", NOW))
	end
	equal(#list, Config.OPEN_MAX, "the open list is capped")
	equal(list[1].id, 100 + Config.OPEN_MAX + 5, "the newest alliance is listed first")
	equal(#Config.sanitizeOpen({
		{ id = 1, count = MAX },
		{ id = 2, count = 0 },
		5,
		{ id = 3, count = 1 },
		{ id = 3, count = 2 },
	}), 1, "sanitizeOpen")
end

-- Save ------------------------------------------------------------------------------------------------------
do
	local save = Config.defaultSave()
	equal(save.id, 0, "default id")
	equal(save.claimed, 0, "default claimed")
	local kept = Config.sanitize({ id = 4, week = WEEK, claimed = 2, leftAt = NOW - 10 }, NOW)
	equal(kept.id, 4, "sanitize id")
	equal(kept.claimed, 2, "sanitize claimed")
	equal(kept.leftAt, NOW - 10, "sanitize leftAt")
	equal(Config.sanitize({ id = 4, week = WEEK - 1, claimed = 2 }, NOW).claimed, 0, "last week's claims are dropped")
	local ahead = Config.sanitize({ id = 4, week = WEEK + 1, claimed = 2 }, NOW)
	equal(ahead.week, WEEK + 1, "a later week is kept")
	equal(ahead.claimed, 2, "a later week's claims are kept")
	equal(Config.sanitize({ id = -3, claimed = 99, week = WEEK, leftAt = 0 / 0 }, NOW).id, 0, "junk id")
	equal(Config.sanitize({ claimed = 99, week = WEEK }, NOW).claimed, #Config.Milestones, "claimed is capped")
	equal(Config.rollover(kept, NOW), false, "no rollover in the same week")
	equal(Config.rollover(kept, NOW + 7 * DAY), true, "rollover in a new week")
	equal(kept.claimed, 0, "rollover zeroes the claims")
	equal(kept.id, 4, "rollover keeps the alliance")
	equal(Config.rejoinRemaining({ id = 0, week = WEEK, claimed = 0, leftAt = 0 }, NOW), 0, "never left")
	equal(
		Config.rejoinRemaining({ id = 0, week = WEEK, claimed = 0, leftAt = NOW - 60 }, NOW),
		Config.REJOIN_SECONDS - 60,
		"left a minute ago"
	)
	equal(
		Config.rejoinRemaining({ id = 0, week = WEEK, claimed = 0, leftAt = NOW - Config.REJOIN_SECONDS }, NOW),
		0,
		"the wait is over"
	)

	local old = Schema.migrate({ version = 1 })
	equal(old.alliance.id, 0, "an old profile has no alliance")
	local carried = Schema.migrate({ version = 1, alliance = { id = 9, week = WEEK, claimed = 1, leftAt = 5 } })
	equal(carried.alliance.id, 9, "the alliance survives migrate")
	equal(carried.alliance.claimed, 1, "the claims survive migrate")
	equal(Schema.createDefault().alliance.id, 0, "a new profile has no alliance")
end

-- The server ------------------------------------------------------------------------------------------------
local first = Config.Milestones[1]
do
	-- Locked.
	local novice = A.join(1, "Novice", Config.UNLOCK_STAGE - 1)
	A.coins[novice] = 99999
	local notice = A.act(novice, Actions.Create, 1, 1)
	equal(notice and notice.ok, false, "founding while locked")
	equal(A.coins[novice], 99999, "founding while locked costs Coins")
	notice = A.act(novice, Actions.Join, 1)
	equal(notice and notice.ok, false, "joining while locked")
	equal(next(storeData[ACTIVE_STORE] or {}), nil, "a locked player wrote to the store")
	A.quit(novice)

	-- Founding.
	local founder = A.join(100, "Founder", OPEN)
	local snapshot = A.last(founder)
	equal(snapshot.id, 0, "a new player has no alliance")
	equal(#snapshot.open, 0, "no alliance is open yet")
	A.coins[founder] = Config.CREATE_COINS - 1
	notice = A.act(founder, Actions.Create, 2, 3)
	equal(notice and notice.ok, false, "founding without the Coins")
	A.coins[founder] = Config.CREATE_COINS + 5
	storesFail = true
	notice = A.act(founder, Actions.Create, 2, 3)
	equal(notice and notice.ok, false, "founding with the store down")
	equal(A.coins[founder], Config.CREATE_COINS + 5, "Coins are returned when the store is down")
	storesFail = false
	notice = A.act(founder, Actions.Create, 2, 3)
	equal(notice and notice.ok, true, "founding")
	equal(A.coins[founder], 5, "founding costs CREATE_COINS")
	snapshot = A.last(founder)
	equal(snapshot.id, 1, "the first alliance is #1")
	equal(snapshot.name, Config.name(2, 3), "its name")
	equal(#snapshot.members, 1, "its members")
	equal(snapshot.members[1].leader and snapshot.members[1].me, true, "the founder leads")
	equal(openIds(), "1:1", "the new alliance is listed as open")
	equal(A.events[#A.events], "AllianceJoin:1", "founding is recorded")
	notice = A.act(founder, Actions.Create, 1, 1)
	equal(notice and notice.ok, false, "founding a second alliance")
	equal(stored(2), nil, "a second alliance was written")

	-- A founder who leaves the game while the alliance is being written leaves no alliance behind.
	do
		local fleeting = A.join(150, "Fleeting", OPEN)
		A.coins[fleeting] = Config.CREATE_COINS
		local updates = 0
		local function onUpdate()
			updates += 1
			-- The id counter, then the record.
			if updates == 2 then
				A.quit(fleeting)
			else
				beforeUpdate = onUpdate
			end
		end
		beforeUpdate = onUpdate
		A.act(fleeting, Actions.Create, 1, 1)
		equal(updates, 2, "the founder did not leave during the write")
		equal(Config.sanitizeRecord(stored(2), NOW), nil, "a founder who left the game still holds a seat")
		equal(openIds(), "1:1", "an alliance without its founder is listed")
		equal(A.coins[fleeting], Config.CREATE_COINS, "the Coins of a founding undone are kept")
	end

	-- Joining from another server; a full alliance; the last seat is given once.
	local seated = { founder }
	for index = 2, MAX - 1 do
		local member = B.join(100 + index, `M{index}`, OPEN)
		equal(#B.last(member).open, 1, `member {index} is offered the open alliance`)
		notice = B.act(member, Actions.Join, 1)
		equal(notice and notice.ok, true, `member {index} joins`)
		table.insert(seated, member)
	end
	equal(openIds(), `1:{MAX - 1}`, "one seat left")
	local rivalA = A.join(201, "RivalA", OPEN)
	local rivalB = B.join(202, "RivalB", OPEN)
	-- Server B takes the last seat while server A's request is at the store.
	beforeUpdate = function()
		local inner = B.act(rivalB, Actions.Join, 1)
		equal(inner and inner.ok, true, "the rival on the other server gets the last seat")
	end
	notice = A.act(rivalA, Actions.Join, 1)
	equal(notice and notice.ok, false, "the last seat is given twice")
	equal(notice and notice.message, "That alliance is full.", "the full message")
	equal(A.last(rivalA).id, 0, "the refused rival has no alliance")
	equal(Config.memberCount(Config.sanitizeRecord(stored(1), NOW)), MAX, "the alliance is full")
	equal(openIds(), "", "a full alliance is not listed")
	notice = A.act(rivalA, Actions.Join, 77)
	equal(notice and notice.message, "That alliance has disbanded.", "joining an alliance that does not exist")
	notice = A.act(rivalA, Actions.Join, "x")
	equal(notice and notice.ok, false, "joining junk")
	A.quit(rivalA)

	-- Points: counted here, sent in rounds, shown at once, kept through a failed round.
	A.progress(founder, "raid", 2)
	A.progress(founder, "summon", 10)
	A.progress(founder, "storyWin", 1)
	A.act(founder, Actions.Refresh)
	snapshot = A.last(founder)
	equal(snapshot.mine, 2 * Config.POINTS.raid + Config.POINTS.storyWin, "unsent points are shown")
	equal(snapshot.points, snapshot.mine, "unsent points in the total")
	equal(Config.sanitizeRecord(stored(1), NOW).points, 0, "points are sent before the round")
	storesFail = true
	A.round()
	storesFail = false
	equal(Config.sanitizeRecord(stored(1), NOW).points, 0, "a failed round wrote points")
	A.round()
	local mine = snapshot.mine
	equal(Config.sanitizeRecord(stored(1), NOW).points, mine, "the round sends the points")
	equal(Config.sanitizeRecord(stored(1), NOW).members["100"].points, mine, "the round credits the member")
	A.round()
	equal(Config.sanitizeRecord(stored(1), NOW).points, mine, "points are sent twice")
	B.progress(rivalB, "duel", 1)
	B.close()
	equal(Config.sanitizeRecord(stored(1), NOW).points, mine + Config.POINTS.duel, "shutdown sends the points")
	local outsider = A.join(300, "Outsider", OPEN)
	A.progress(outsider, "raid", 5)
	A.round()
	equal(
		Config.sanitizeRecord(stored(1), NOW).points,
		mine + Config.POINTS.duel,
		"a player without an alliance earns points"
	)

	-- Ranking: the round writes the alliance's total, once per change; a refresh shows the top alliances.
	do
		local week = ordered[ProgressionStores.current(Config.rankStore(WEEK))] or {}
		local record = Config.sanitizeRecord(stored(1), NOW)
		equal(week[Config.rankKey(record)], mine, "the round ranks the points of server A")
		local writes = orderedWrites
		A.round()
		equal(orderedWrites, writes, "unchanged points are ranked again")
		-- Another server ranked a newer total first: this server's older one does not replace it.
		week[Config.rankKey(record)] = mine + 50
		A.progress(founder, "storyWin", 1)
		A.round()
		equal(week[Config.rankKey(record)], mine + 50, "an older total replaces a newer one in the ranking")
		mine += 1
		week[Config.rankKey(record)] = mine
		week["77_1_1"] = mine + 500
		week["78_2_2"] = 3
		week["junk"] = 900
		for extra = 1, Config.RANK_MAX do
			week[`{100 + extra}_1_2`] = 1
		end
		ticks += Config.RANK_SECONDS
		A.act(outsider, Actions.Refresh)
		local shown = A.last(outsider).ranking
		equal(#shown, Config.RANK_MAX - 1, "the ranking's length (one junk key dropped)")
		equal(shown[1].id, 77, "most points first")
		equal(shown[2].id, 1, "the alliance is ranked")
		equal(shown[2].points, mine, "its ranked points")
		equal(Config.name(shown[2].first, shown[2].last), Config.name(2, 3), "its ranked name")
		equal(shown[3].id, 78, "third by points")
		-- The store being down keeps the last ranking.
		storesFail = true
		ticks += Config.RANK_SECONDS
		A.act(outsider, Actions.Refresh)
		storesFail = false
		equal(#A.last(outsider).ranking, Config.RANK_MAX - 1, "the ranking is lost while the store is down")
		for key in week do
			if key ~= Config.rankKey(record) then
				week[key] = nil
			end
		end
	end

	-- Milestones.
	notice = A.act(founder, Actions.Claim)
	equal(notice and notice.ok, false, "claiming before the alliance reaches the milestone")
	local need = first.points - Config.sanitizeRecord(stored(1), NOW).points
	B.progress(rivalB, "storyWin", need)
	B.round()
	local poor = seated[2]
	notice = B.act(poor, Actions.Claim)
	equal(notice and notice.ok, false, "claiming without earning a share")
	equal(B.gems[poor], nil, "a member without a share is paid")
	notice = A.act(founder, Actions.Claim)
	equal(notice and notice.ok, true, "claiming the first milestone")
	equal(A.gems[founder], first.gems, "the milestone's Gems")
	equal(A.last(founder).claimed, 1, "claimed count")
	equal(A.events[#A.events], "AllianceClaim:1", "the claim is recorded")
	notice = A.act(founder, Actions.Claim)
	equal(notice and notice.ok, false, "claiming the next milestone early")
	equal(A.gems[founder], first.gems, "a milestone is paid twice")
	-- A claim sends the member's own unsent points first.
	B.progress(poor, "storyWin", Config.share(first))
	notice = B.act(poor, Actions.Claim)
	equal(notice and notice.ok, true, "claiming with points earned since the last round")
	equal(B.gems[poor], first.gems, "the second member's Gems")
	notice = A.act(outsider, Actions.Claim)
	equal(notice and notice.ok, false, "claiming without an alliance")

	-- A free seat the list lost (two servers wrote it out of order) is listed again by the points round.
	do
		local store = storeData[ACTIVE_STORE]
		local kept = copy(store[Config.OPEN_KEY])
		local record = copy(stored(1))
		record.members["202"] = nil
		store[Config.recordKey(1)] = record
		store[Config.OPEN_KEY] = {}
		ticks += 60
		A.progress(founder, "storyWin", 1)
		A.round()
		equal(openIds(), `1:{MAX - 1}`, "a free seat the list lost is not listed again")
		Config.addMember(record, "202", "RivalB", NOW)
		record.points = Config.sanitizeRecord(stored(1), NOW).points
		record.members["100"].points = Config.sanitizeRecord(stored(1), NOW).members["100"].points
		store[Config.recordKey(1)] = record
		store[Config.OPEN_KEY] = kept
	end

	-- Leaving: the wait, the leadership, the seat.
	local profile = A.quit(founder)
	equal(profile.alliance.id, 1, "the alliance is saved")
	equal(profile.alliance.claimed, 1, "the claims are saved")
	founder = B.join(100, "Founder", OPEN, profile)
	equal(B.last(founder).id, 1, "the alliance is found again on another server")
	B.progress(founder, "raid", 1)
	local before = Config.sanitizeRecord(stored(1), NOW).points
	notice = B.act(founder, Actions.Leave)
	equal(notice and notice.ok, true, "leaving")
	local record = Config.sanitizeRecord(stored(1), NOW)
	equal(record.members["100"], nil, "the leaver is removed")
	equal(record.leader, "102", "the leadership passes on")
	equal(record.points, before + Config.POINTS.raid, "the leaver's unsent points stay in the total")
	equal(openIds(), `1:{MAX - 1}`, "the freed seat is listed")
	equal(B.last(founder).id, 0, "the leaver has no alliance")
	notice = B.act(founder, Actions.Join, 1)
	equal(notice and notice.ok, false, "joining again at once")
	B.coins[founder] = Config.CREATE_COINS
	notice = B.act(founder, Actions.Create, 1, 1)
	equal(notice and notice.ok, false, "founding at once after leaving")
	equal(B.coins[founder], Config.CREATE_COINS, "the refused founding costs Coins")
	clock += Config.REJOIN_SECONDS
	notice = B.act(founder, Actions.Create, 4, 5)
	equal(notice and notice.ok, true, "founding after the wait")
	equal(B.last(founder).id, 3, "the next alliance is #3")
	-- The week's claims follow the player, not the alliance.
	B.progress(founder, "storyWin", first.points)
	notice = B.act(founder, Actions.Claim)
	equal(notice and notice.ok, false, "the first milestone is claimed again in a new alliance")
	equal(B.gems[founder], nil, "a milestone is paid again in a new alliance")

	-- An alliance everyone left is gone, and a member it no longer lists is dropped.
	notice = B.act(founder, Actions.Leave)
	equal(notice and notice.ok, true, "the last member leaves")
	equal(Config.sanitizeRecord(stored(3), clock), nil, "an empty alliance remains")
	equal(openIds(), `1:{MAX - 1}`, "an empty alliance is listed")
	local ghost = A.join(400, "Ghost", OPEN, { alliance = { id = 3, week = WEEK, claimed = 0, leftAt = 0 } })
	equal(A.last(ghost).id, 0, "a member of a gone alliance keeps it")
	local stranger = A.join(401, "Stranger", OPEN, { alliance = { id = 1, week = WEEK, claimed = 0, leftAt = 0 } })
	equal(A.last(stranger).id, 0, "a player the record does not list keeps the alliance")
	-- The store being down drops nobody.
	storesFail = true
	local member = A.join(103, "M3", OPEN, { alliance = { id = 1, week = WEEK, claimed = 0, leftAt = 0 } })
	A.act(member, Actions.Refresh)
	equal(A.quit(member).alliance.id, 1, "a member is dropped while the store is down")
	storesFail = false

	-- A new week: points and claims start over.
	clock += 7 * DAY
	local veteran = seated[3]
	B.act(veteran, Actions.Refresh)
	snapshot = B.last(veteran)
	equal(snapshot.points, 0, "a new week zeroes the total shown")
	equal(snapshot.claimed, 0, "a new week zeroes the claims shown")
	B.act(poor, Actions.Refresh)
	equal(B.last(poor).claimed, 0, "last week's claim is forgotten")
	B.progress(poor, "storyWin", first.points)
	notice = B.act(poor, Actions.Claim)
	equal(notice and notice.ok, true, "claiming in the new week")
	equal(B.gems[poor], 2 * first.gems, "the new week's Gems")

	-- The week turns while a claim's points are on their way to the store: last week's points pay nothing.
	do
		local late = seated[4]
		B.progress(late, "storyWin", first.points)
		B.round()
		local paid = B.gems[late]
		B.progress(late, "storyWin", 1)
		afterUpdate = function()
			clock += 7 * DAY
		end
		local lateNotice = B.act(late, Actions.Claim)
		equal(afterUpdate, nil, "the claim did not write its points")
		equal(lateNotice and lateNotice.ok, false, "last week's points claim the new week's milestone")
		equal(B.gems[late], paid, "last week's points are paid in the new week")

		-- 逐出 Dismissing: only a member idle for IDLE_SECONDS, by another member, decided by the record.
		B.progress(late, "storyWin", 1)
		B.round()
		B.act(late, Actions.Refresh)
		local rows = B.last(late).members
		local idle, active = 0, 0
		for _, row in rows do
			if row.idle then
				idle += 1
			else
				active += 1
			end
			check(not (row.me and row.idle), "the viewer is shown as idle to themselves")
		end
		equal(active, 1, "members shown as active")
		equal(idle, #rows - 1, "members shown as idle")
		local count = #rows
		local events = #B.events
		for _, junk in { "104", "999", 110, "x", "", string.rep("1", 30), {} } :: { any } do
			lateNotice = B.act(late, Actions.Dismiss, junk)
			equal(lateNotice and lateNotice.ok, false, `dismissing {tostring(junk)}`)
		end
		equal(
			Config.memberCount(Config.sanitizeRecord(stored(1), clock)),
			count,
			"a refused dismissal removes a member"
		)
		-- An idle member may not dismiss an active one.
		lateNotice = B.act(veteran, Actions.Dismiss, "104")
		equal(lateNotice and lateNotice.ok, false, "dismissing an active member")
		check(Config.sanitizeRecord(stored(1), clock).members["104"] ~= nil, "an active member was dismissed")
		-- Points earned on this server and not yet sent count as activity.
		B.progress(veteran, "storyWin", 1)
		lateNotice = B.act(late, Actions.Dismiss, "103")
		equal(lateNotice and lateNotice.ok, false, "dismissing a member with unsent points")
		B.round()
		lateNotice = B.act(late, Actions.Dismiss, "103")
		equal(lateNotice and lateNotice.ok, false, "dismissing a member whose points were just sent")
		equal(#B.events, events, "a refused dismissal is recorded")
		-- The leader is idle: dismissed, and the leadership passes to the longest-standing member left.
		local leader = Config.sanitizeRecord(stored(1), clock).leader
		equal(leader, "102", "the leader before the dismissal")
		lateNotice = B.act(late, Actions.Dismiss, leader)
		equal(lateNotice and lateNotice.ok, true, "dismissing the idle leader")
		local left = Config.sanitizeRecord(stored(1), clock)
		equal(left.members["102"], nil, "the dismissed member is removed")
		equal(left.leader, "103", "the leadership passes on")
		equal(Config.memberCount(left), count - 1, "one member fewer")
		equal(openIds(), `1:{count - 1}`, "the freed seat is listed")
		equal(B.events[#B.events], "AllianceDismiss:1", "the dismissal is recorded")
		equal(#B.last(late).members, count - 1, "the dismisser sees the member gone")
		-- The dismissed player taps Leave on a board not yet refreshed: no alliance, and no wait to join another.
		local writes = Config.sanitizeRecord(stored(1), clock)
		lateNotice = B.act(poor, Actions.Leave)
		equal(lateNotice and lateNotice.ok, false, "a dismissed player leaving")
		equal(B.last(poor).id, 0, "the dismissed player keeps the alliance")
		equal(B.last(poor).rejoinAt, 0, "the dismissed player waits to join again")
		equal(
			Config.memberCount(Config.sanitizeRecord(stored(1), clock)),
			Config.memberCount(writes),
			"that Leave changed the record"
		)
		-- A member who enters the game is seen again on every server, before earning a point.
		check(Config.isIdle(Config.sanitizeRecord(stored(1), clock), "106", clock), "member 106 is not idle")
		local back = A.join(106, "M6", OPEN, { alliance = { id = 1, week = WEEK, claimed = 0, leftAt = 0 } })
		equal(A.last(back).id, 1, "the returning member keeps the alliance")
		equal(Config.sanitizeRecord(stored(1), clock).members["106"].seen, clock, "entering the game marks the member")
		lateNotice = B.act(late, Actions.Dismiss, "106")
		equal(lateNotice and lateNotice.ok, false, "dismissing a member who just entered on another server")
		check(Config.sanitizeRecord(stored(1), clock).members["106"] ~= nil, "a returning member was dismissed")
		-- The store being down dismisses nobody.
		storesFail = true
		lateNotice = B.act(late, Actions.Dismiss, "105")
		storesFail = false
		equal(lateNotice and lateNotice.ok, false, "dismissing while the store is down")
		check(
			Config.sanitizeRecord(stored(1), clock).members["105"] ~= nil,
			"a member was dismissed with the store down"
		)
	end
end

-- 威望 Renown and the alliance level -----------------------------------------------------------------------
do
	local LEVELS = Config.LEVELS
	equal(LEVELS[1], 0, "every alliance starts at level 1")
	for index = 2, #LEVELS do
		check(LEVELS[index] > LEVELS[index - 1] and LEVELS[index] % 1 == 0, `level {index} must need more renown`)
		equal(Config.level(LEVELS[index] - 1), index - 1, `one renown short of level {index}`)
		equal(Config.level(LEVELS[index]), index, `the renown of level {index}`)
		equal(Config.nextLevelRenown(LEVELS[index] - 1), LEVELS[index], `the renown after level {index - 1}`)
	end
	equal(Config.level(Config.RENOWN_MAX), #LEVELS, "the last level holds")
	equal(Config.nextLevelRenown(LEVELS[#LEVELS]), nil, "nothing follows the last level")
	for _, junk in { -1, 0 / 0, "900", {}, true } :: { any } do
		equal(Config.level(junk), 1, `level({tostring(junk)})`)
		equal(Config.sanitizeLevel(junk), 0, `sanitizeLevel({tostring(junk)})`)
		equal(Config.levelBonus(junk), 0, `levelBonus({tostring(junk)})`)
	end
	equal(Config.level(nil), 1, "level(nil)")
	equal(Config.levelBonus(0), 0, "no alliance gives nothing")
	equal(Config.levelBonus(1), 0, "a new alliance gives nothing")
	equal(Config.sanitizeLevel(#LEVELS + 5), #LEVELS, "the level is capped")
	check((#LEVELS - 1) * Config.LEVEL_BONUS <= 0.1 + 1e-9, "a full alliance adds at most 10%")
	check(table.find(Config.LEVEL_STATS, "SPD") == nil, "SPD decides turn order and must not scale")
	equal(Config.describeBonus(3), "+2% ATK/HP/DEF", "describeBonus(3)")
	equal(Config.describeBonus(0), "+0% ATK/HP/DEF", "describeBonus(0)")

	-- Renown counts every point and outlives the week.
	local hall = Config.newRecord(7, 1, 1, "1", "A", NOW)
	equal(hall.renown, 0, "a new alliance has no renown")
	Config.addPoints(hall, { ["1"] = 30, ["9"] = 50 }, NOW)
	equal(hall.renown, 30, "only members earn renown")
	hall = Config.sanitizeRecord(hall, NOW) :: any
	equal(hall.renown, 30, "renown survives the store")
	local nextWeek = Config.sanitizeRecord(hall, NOW + 8 * DAY) :: any
	equal(nextWeek.points, 0, "the week's points reset")
	equal(nextWeek.renown, 30, "renown does not reset with the week")
	Config.addPoints(nextWeek, { ["1"] = 5 }, NOW + 8 * DAY)
	equal(nextWeek.renown, 35, "renown keeps growing")
	-- A record written before renown was kept starts from its week's points.
	local old: any = Config.newRecord(8, 1, 1, "1", "A", NOW)
	old.points = 44
	old.renown = nil
	equal((Config.sanitizeRecord(old, NOW) :: any).renown, 44, "an old record starts from its points")
	old.renown = 0 / 0
	equal((Config.sanitizeRecord(old, NOW) :: any).renown, 0, "junk renown")
	old.renown = Config.RENOWN_MAX * 5
	equal((Config.sanitizeRecord(old, NOW) :: any).renown, Config.RENOWN_MAX, "renown is capped")

	-- The team bonus: whole numbers, totals and CP consistent.
	local BondConfig = A.load(ReplicatedStorage.BondConfig)
	local HeroRoster = A.load(ReplicatedStorage.HeroRoster)
	local function team(): any
		local entries = {}
		for _, heroId in HeroRoster.STARTERS do
			table.insert(entries, { heroId = heroId, level = 40, stars = 1, gear = {}, ascension = 0 })
		end
		return BondConfig.computeTeam(entries)
	end
	for level = 0, #LEVELS + 1 do
		local base, result = team(), team()
		Config.applyToTeam(result, level)
		local steps = math.max(0, math.min(level, #LEVELS) - 1)
		local cp = 0
		local sums = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
		for heroId, stats in result.heroStats do
			for _, stat in HeroRoster.STAT_ORDER do
				local before = base.heroStats[heroId][stat]
				local want = if table.find(Config.LEVEL_STATS, stat) then before + before * steps // 100 else before
				equal(stats[stat], want, `level {level}: {heroId} {stat}`)
				sums[stat] += stats[stat]
			end
			cp += HeroRoster.computeCP(stats)
		end
		for _, stat in HeroRoster.STAT_ORDER do
			equal(result.stats[stat], sums[stat], `level {level}: team {stat}`)
		end
		equal(result.cp, if steps > 0 then cp else base.cp, `level {level}: CP`)
	end
	for _, junk in { -3, 0 / 0, "9", {} } :: { any } do
		local base, result = team(), team()
		Config.applyToTeam(result, junk)
		equal(result.cp, base.cp, `applyToTeam({tostring(junk)})`)
	end

	-- The server publishes the level and the snapshot carries the renown.
	local S = A
	local chief = S.join(900, "Chief", OPEN)
	equal(chief.attributes[Config.LEVEL_ATTRIBUTE], 0, "a player with no alliance is at level 0")
	S.coins[chief] = Config.CREATE_COINS
	S.act(chief, Actions.Create, 1, 1)
	local snapshot = S.last(chief)
	equal(snapshot.level, 1, "a new alliance is level 1")
	equal(snapshot.renown, 0, "a new alliance has no renown")
	equal(chief.attributes[Config.LEVEL_ATTRIBUTE], 1, "the level is published")
	S.act(chief, Actions.Leave)
	equal(chief.attributes[Config.LEVEL_ATTRIBUTE], 0, "leaving clears the level")
	check(
		has(
			fs.readFile("src/ServerScriptService/Alliance/Alliance.server.luau"),
			"member:SetAttribute(AllianceConfig.LEVEL_ATTRIBUTE, level)"
		),
		"a level reached by the points round is not published to the members online"
	)

	local source = fs.readFile("src/ServerScriptService/Alliance/Alliance.server.luau")
	check(has(source, "player:SetAttribute(AllianceConfig.LEVEL_ATTRIBUTE, level)"), "the level is not published")
	local heroes = fs.readFile("src/ServerScriptService/HeroLineupService.server.luau")
	local beastAt = string.find(heroes, "BeastConfig.applyToTeam(result, state.beast, state.beastLevel)", 1, true)
	local allianceAt = string.find(
		heroes,
		"AllianceConfig.applyToTeam(result, player:GetAttribute(AllianceConfig.LEVEL_ATTRIBUTE))",
		1,
		true
	)
	local rebirthAt = string.find(heroes, "RebirthBonus.applyToTeam(player, result)", 1, true)
	check(
		beastAt ~= nil and allianceAt ~= nil and rebirthAt ~= nil and beastAt < allianceAt and allianceAt < rebirthAt,
		"the alliance bonus must sit after the spirit beast and before Rebirth"
	)
	check(
		has(heroes, "player:GetAttributeChangedSignal(AllianceConfig.LEVEL_ATTRIBUTE):Connect(function()"),
		"the team is not strengthened when the level changes"
	)
	local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AllianceUI.client.luau")
	check(has(panel, "AllianceConfig.describeBonus(s.level)"), "panel: does not show the level bonus")
	check(not has(panel, "AllianceConfig.applyToTeam"), "the client must not apply the bonus")
end

-- 進貢 Tribute --------------------------------------------------------------------------------------------------
do
	check(Config.TRIBUTE_COINS > 0 and Config.TRIBUTE_POINTS > 0, "the tribute pays nothing")
	check(Config.TRIBUTE_POINTS * 7 < Config.Milestones[1].points, "tribute alone reaches a milestone")
	equal(Config.dayId(86400 * 3 + 5), 3, "dayId")
	for _, junk in { -1, 0 / 0, "5", {} } :: { any } do
		equal(Config.dayId(junk), 0, `dayId({tostring(junk)})`)
	end
	local today = Config.dayId(NOW)
	local save = Config.defaultSave()
	equal(save.tributeDay, 0, "a new save has paid no tribute")
	equal(Config.canTribute(save, NOW), false, "no tribute without an alliance")
	save.id = 3
	equal(Config.canTribute(save, NOW), true, "a member can pay tribute")
	save.tributeDay = today
	equal(Config.canTribute(save, NOW), false, "one tribute a day")
	equal(Config.canTribute(save, NOW + DAY), true, "the tribute returns the next day")
	equal(Config.sanitize(save, NOW).tributeDay, today, "the day survives the save")
	equal(Config.sanitize({ id = 3, tributeDay = today + 900 }, NOW).tributeDay, today + 1, "a far day is pulled back")
	for _, junk in { -4, 0 / 0, "7", {} } :: { any } do
		equal(Config.sanitize({ id = 3, tributeDay = junk }, NOW).tributeDay, 0, `tributeDay {tostring(junk)}`)
	end
	equal(Config.sanitize({ id = 3 }, NOW).tributeDay, 0, "an old save has paid no tribute")

	-- The server: Coins once a day, points to the alliance, nothing without a seat.
	local loner = A.join(950, "Loner", OPEN)
	A.coins[loner] = 0
	local notice = A.act(loner, Actions.Tribute)
	equal(notice and notice.ok, false, "tribute without an alliance")
	equal(A.coins[loner], 0, "tribute without an alliance pays Coins")
	A.coins[loner] = Config.CREATE_COINS
	A.act(loner, Actions.Create, 4, 4)
	local snapshot = A.last(loner)
	check(snapshot.id > 0, "the loner founded no alliance")
	equal(snapshot.tribute, true, "a member is offered the tribute")
	local before = snapshot.mine
	notice = A.act(loner, Actions.Tribute)
	equal(notice and notice.ok, true, "paying tribute")
	equal(A.coins[loner], Config.TRIBUTE_COINS, "the tribute pays TRIBUTE_COINS")
	equal(A.events[#A.events], "AllianceTribute:1", "the tribute is recorded")
	snapshot = A.last(loner)
	equal(snapshot.tribute, false, "the tribute is paid for the day")
	equal(snapshot.mine, before + Config.TRIBUTE_POINTS, "the tribute earns the member points")
	equal(snapshot.renown, Config.TRIBUTE_POINTS, "the tribute earns renown")
	notice = A.act(loner, Actions.Tribute)
	equal(notice and notice.ok, false, "a second tribute")
	equal(A.coins[loner], Config.TRIBUTE_COINS, "a second tribute pays Coins")
	-- Leaving and founding again earns no second tribute.
	A.act(loner, Actions.Leave)

	local source = fs.readFile("src/ServerScriptService/Alliance/Alliance.server.luau")
	local markAt = string.find(source, "save.tributeDay = AllianceConfig.dayId(now)", 1, true)
	local payAt = string.find(source, 'invokeEconomy(player, "GrantCoins", AllianceConfig.TRIBUTE_COINS)', 1, true)
	check(markAt ~= nil and payAt ~= nil and markAt < payAt, "the day must be marked before the Coins are paid")
	check(has(source, "[Actions.Tribute] = tribute"), "the tribute is not routed")
	local funnel = fs.readFile("src/ReplicatedStorage/Shared/AnalyticsFunnel.luau")
	check(has(funnel, 'AllianceTribute = "AllianceTribute"'), "AllianceTribute is not an analytics event")
	local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AllianceUI.client.luau")
	check(has(panel, "actionRemote:FireServer(Actions.Tribute)"), "panel: no Tribute button")
	local agenda = fs.readFile("src/ReplicatedStorage/Shared/AgendaConfig.luau")
	check(has(agenda, "snapshot.tribute == true"), "Today does not show a waiting tribute")
end

-- Wiring ----------------------------------------------------------------------------------------------------
do
	local source = fs.readFile("src/ServerScriptService/Alliance/Alliance.server.luau")
	check(has(source, "FeatProgress.observe(onProgress)"), "the service does not observe the counted metrics")
	check(has(source, "game:BindToClose"), "the service does not send points at shutdown")
	check(not has(source, "SetAsync") and not has(source, "RemoveAsync"), "a record is written outside UpdateAsync")
	check(has(source, "PlayerData.registerSection(SECTION_NAME, writeProfile)"), "the save is not registered")
	local funnel = fs.readFile("src/ReplicatedStorage/Shared/AnalyticsFunnel.luau")
	check(has(funnel, 'AllianceJoin = "AllianceJoin"'), "AllianceJoin is not an analytics event")
	check(has(funnel, 'AllianceClaim = "AllianceClaim"'), "AllianceClaim is not an analytics event")
	check(has(funnel, 'AllianceDismiss = "AllianceDismiss"'), "AllianceDismiss is not an analytics event")
	local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AllianceUI.client.luau")
	check(has(panel, "PanelRouter.register(PANEL_NAME"), "panel: not registered")
	check(has(panel, 'InfoTip.attachBeside(closeButton, "Alliance")'), "panel: no help seal")
	check(has(panel, "PhoneSheet.attach"), "panel: no phone sheet")
	check(has(panel, "for index, entry in s.ranking do"), "panel: does not show the ranking")
	check(has(panel, "actionRemote:FireServer(Actions.Dismiss, key)"), "panel: no Dismiss button")
	check(Config.RANK_MAX <= MAX, "the ranking is longer than the panel's rows")
	for _, action in { "Refresh", "Create, pickFirst, pickLast", "Join, id", "Leave", "Claim" } do
		check(has(panel, `actionRemote:FireServer(Actions.{action})`), `panel: does not send {action}`)
	end
	local tower = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")
	check(has(tower, 'PanelRouter.opener(allianceButton, "Alliance")'), "no Alliance opener")
	equal(Remotes.PANEL_NAME, "Alliance", "panel name")
	local progress = fs.readFile("src/ServerScriptService/Feats/FeatProgress.luau")
	check(has(progress, "task.spawn(observer, player, metric, amount)"), "observers are not told of counted metrics")
end

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`alliance: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`alliance: {MAX} seats, {#Config.Milestones} milestones, {checks} checks`)
print("alliance: OK")
