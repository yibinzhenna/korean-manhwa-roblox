-- Headless test of the real Crew store and remote handler across independent servers.
local fs = require("@lune/fs")
local luau = require("@lune/luau")

local function equal(actual, expected, what)
	assert(actual == expected, `{what}: got {tostring(actual)}, expected {tostring(expected)}`)
end

local function run(path, environment)
	local chunk = luau.load(fs.readFile("src/" .. path .. ".luau"), {
		debugName = path,
		environment = environment,
		injectGlobals = true,
	})
	return chunk()
end

local function copy(value, frozen)
	if type(value) ~= "table" then
		return value
	end
	local clone = {}
	for key, item in value do
		clone[key] = copy(item, frozen)
	end
	return if frozen then table.freeze(clone) else clone
end

local function same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for key, value in a do
		if not same(value, b[key]) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

local config = run("ReplicatedStorage/Shared/CrewConfig", {})
local transformCount = 0
local inTransform = false
local guidCount = 0

local function outsideTransform(what)
	assert(not inTransform, what .. " called from a Crew UpdateAsync callback")
end

local function guid()
	outsideTransform("GUID generator")
	guidCount += 1
	return string.format("a0000000-b000-c000-d000-%012x", guidCount)
end

local function time()
	outsideTransform("clock")
	return 1798000000
end

local function transform(callback, row)
	local thread = coroutine.create(callback)
	inTransform = true
	local ok, value = coroutine.resume(thread, copy(row, true))
	inTransform = false
	assert(ok, tostring(value))
	equal(coroutine.status(thread), "dead", "UpdateAsync callback never yields")
	return value
end

local function world()
	local fake = { data = {}, writes = {}, tick = 0 }
	function fake.get(key)
		outsideTransform("GetAsync")
		if fake.failedRead == key then
			error("read timed out")
		end
		return copy(fake.data[key])
	end
	function fake.update(key, callback)
		outsideTransform("UpdateAsync")
		table.insert(fake.writes, key)
		if fake.capture then
			fake.capture(key, callback)
		end
		if fake.before then
			fake.before(key)
		end
		local row = fake.data[key]
		local result = transform(callback, row)
		equal(same(result, transform(callback, row)), true, "repeated transforms are deterministic")
		transformCount += 1
		if result ~= nil then
			fake.data[key] = copy(result)
		end
		if fake.after then
			fake.after(key)
		end
		return copy(result)
	end
	return fake
end

local function hook(fake, phase, nthWrite, callback)
	fake[phase] = function(key)
		nthWrite -= 1
		if nthWrite == 0 then
			fake[phase] = nil
			callback(key)
		end
	end
end

local function signal()
	local listeners = {}
	return {
		Connect = function(_, listener)
			table.insert(listeners, listener)
		end,
		fire = function(...)
			for _, listener in listeners do
				listener(...)
			end
		end,
	}
end

local function server(fake, withRemote)
	local shared = { CrewConfig = {} }
	local remotes = {}
	function remotes:WaitForChild(name, timeout)
		equal(timeout, 2, "remote wait is bounded")
		return self[name]
	end
	local replicated = { Shared = shared, Remotes = remotes }
	function replicated:WaitForChild(name, timeout)
		equal(timeout, 2, "folder wait is bounded")
		return self[name]
	end
	local players = { PlayerAdded = signal(), PlayerRemoving = signal() }
	function players:GetPlayers()
		return {}
	end
	local function getDataStore(_, name)
		equal(name, config.STUDIO_DATASTORE_NAME, "Studio uses a distinct Crew store")
		return {
			GetAsync = function(_, key, options)
				equal(options.UseCache, false, "reads bypass the Roblox cache")
				return fake.get(key)
			end,
			UpdateAsync = function(_, key, callback)
				return fake.update(key, callback)
			end,
		}
	end
	local services = {
		DataStoreService = { GetDataStore = getDataStore },
		HttpService = {
			GenerateGUID = function(_, braces)
				equal(braces, false, "generate GUID without braces")
				return guid()
			end,
		},
		Players = players,
		ReplicatedStorage = replicated,
		RunService = {
			IsStudio = function()
				return true
			end,
		},
		ServerScriptService = { Persistence = { StudioStores = {} } },
	}
	local moduleValues = { [shared.CrewConfig] = config }
	local env = {
		game = {
			GetService = function(_, name)
				return assert(services[name], name)
			end,
		},
		require = function(module)
			return assert(moduleValues[module], "missing fake module")
		end,
		os = {
			time = time,
			clock = function()
				outsideTransform("request clock")
				return fake.tick
			end,
		},
		Instance = {
			new = function(class)
				return setmetatable({
					IsA = function(_, expected)
						return class == expected
					end,
				}, {
					__newindex = function(instance, key, value)
						rawset(instance, key, value)
						if key == "Parent" then
							value[instance.Name] = instance
						end
					end,
				})
			end,
		},
		task = {
			spawn = function(callback)
				outsideTransform("task.spawn")
				callback()
			end,
			wait = function()
				error("unexpected task.wait")
			end,
		},
	}
	local storeModule = run("ServerScriptService/Crews/CrewStore", env)
	if not withRemote then
		return storeModule.new(fake, time, guid)
	end
	local remoteModule = run("ReplicatedStorage/Shared/CrewRemotes", env)
	equal(remoteModule.getRemote(), nil, "client can start with a missing service")
	shared.CrewRemotes = {}
	moduleValues[shared.CrewRemotes] = remoteModule
	local serverScript = { Parent = { CrewStore = {} } }
	env.script = serverScript
	moduleValues[serverScript.Parent.CrewStore] = storeModule
	moduleValues[services.ServerScriptService.Persistence.StudioStores] = {
		service = function()
			return { GetDataStore = getDataStore }
		end,
	}
	run("ServerScriptService/Crews/CrewService.server", env)
	local remote = assert(remoteModule.getRemote(), "CrewAction was published")
	return remote.OnServerInvoke, players
end

local function member(fake, userId)
	return fake.data["member:" .. userId]
end
local function crew(fake, code)
	return fake.data["crew:" .. code]
end
local function view(response)
	assert(response.ok, response.message)
	return assert(response.snapshot, "expected snapshot")
end
local function create(store, userId, generation)
	return store.mutate(userId, "Player" .. userId, {
		action = "Create",
		nameWordA = 1,
		nameWordB = 1,
		expectedGeneration = generation or 0,
	})
end
local function join(store, userId, code, generation)
	return store.mutate(userId, "Player" .. userId, {
		action = "Join",
		crewCode = code,
		expectedGeneration = generation or 0,
	})
end
local function leave(store, userId, generation)
	return store.mutate(userId, "Player" .. userId, { action = "Leave", expectedGeneration = generation or 1 })
end

local function assertConfirmed(fake, userId, code)
	local saved = assert(member(fake, userId), "missing member row")
	equal(saved.intent, nil, "intent finalized")
	equal(saved.crewId, code, "confirmed Crew")
	if code then
		local seat = assert(crew(fake, code).seats[tostring(userId)], "confirmed member has a crew seat")
		equal(saved.seatToken, seat.seatToken, "both records agree on seat token")
	else
		equal(saved.seatToken, nil, "no token in empty row")
	end
end

local function pair()
	local fake = world()
	return fake, server(fake), server(fake)
end

do
	local fake, a, b = pair()
	local created = view(create(a, 1))
	local code = created.crew.code
	equal(config.isCrewCode(code), true, "canonical GUID code")
	equal(created.crew.name, "Afterdark Circuit", "curated name")
	equal(created.crew.capacity, 20, "capacity")
	equal(table.concat(fake.writes, ","), "member:1,crew:" .. code .. ",member:1", "create commits in order")
	assertConfirmed(fake, 1, code)
	local joined = view(join(b, 2, code))
	equal(#joined.crew.members, 2, "roster includes both seats")
	assertConfirmed(fake, 2, code)
	equal(leave(a, 1).message, config.OWNER_BLOCKED, "owner blocked with other seats")
	assertConfirmed(fake, 1, code)
	local left = view(leave(b, 2))
	equal(left.generation, 2, "leave preserves generation on empty row")
	assertConfirmed(fake, 2, nil)
	assert(not join(a, 2, code, 0).ok, "delayed old-generation join rejected")
	assert(not create(a, 2, 1).ok, "delayed old-generation create rejected")
	equal(view(b.sync(2)).generation, 2, "empty generation survives another server")
	view(leave(a, 1, 2))
	equal(crew(fake, code).retired, true, "owner retirement")
	equal(crew(fake, code).seats, nil, "retirement leaves a compact tombstone")
	assert(crew(fake, code).revision > 1, "tombstone keeps revision")
	assert(not join(b, 2, code, 2).ok, "retired code cannot be joined")
	assertConfirmed(fake, 2, nil)
end

do
	local fake, a, b = pair()
	local code = view(create(a, 1)).crew.code
	for id = 2, 19 do
		view(join(a, id, code))
	end
	local winner
	hook(fake, "before", 2, function()
		winner = join(b, 21, code)
	end)
	local loser = join(a, 20, code)
	equal(#view(winner).crew.members, 20, "only one join takes seat 20")
	equal(loser.message, "This Crew is full.", "competing last-seat join rejected")
	assertConfirmed(fake, 20, nil)
	assertConfirmed(fake, 21, code)
	equal(view(b.sync(20)).generation, 1, "failed claim leaves a fenced empty row")
end

for _, joinFirst in { true, false } do
	local fake, a, b = pair()
	local code = view(create(a, 1)).crew.code
	local ownerResult, joinResult
	if joinFirst then
		hook(fake, "before", 2, function()
			joinResult = join(b, 2, code)
		end)
		ownerResult = leave(a, 1)
		equal(ownerResult.message, config.OWNER_BLOCKED, "join wins the owner race")
		view(joinResult)
		assertConfirmed(fake, 1, code)
		assertConfirmed(fake, 2, code)
	else
		hook(fake, "before", 2, function()
			ownerResult = leave(b, 1)
		end)
		joinResult = join(a, 2, code)
		view(ownerResult)
		assert(not joinResult.ok, "retirement wins the join race")
		assertConfirmed(fake, 1, nil)
		assertConfirmed(fake, 2, nil)
		equal(crew(fake, code).retired, true, "race leaves a retirement tombstone")
	end
end

for _, operation in { "create", "join", "leave", "retire" } do
	for _, interruption in { "after intent", "after crew", "before finalize", "ambiguous crew", "ambiguous finalize" } do
		local fake, a, b = pair()
		local code = if operation == "create" then nil else view(create(a, 1)).crew.code
		local userId = if operation == "join" or operation == "leave" then 2 else 1
		if operation == "leave" then
			view(join(a, userId, code))
		end
		local ambiguous = string.find(interruption, "ambiguous", 1, true) ~= nil
		local phase = if interruption == "before finalize" then "before" else "after"
		local step = if interruption == "after intent"
			then 1
			elseif interruption == "before finalize" or interruption == "ambiguous finalize" then 3
			else 2
		hook(fake, phase, step, function()
			if ambiguous then
				error("write timed out after commit")
			end
			coroutine.yield()
		end)
		local thread = coroutine.create(function()
			if operation == "create" then
				return create(a, userId)
			elseif operation == "join" then
				return join(a, userId, code)
			end
			return leave(a, userId)
		end)
		local ran, result = coroutine.resume(thread)
		assert(ran, tostring(result))
		if ambiguous then
			equal(result.ok, false, "timeout is reported as unavailable")
		else
			equal(coroutine.status(thread), "suspended", "first server interrupted")
		end

		local saved = member(fake, userId)
		code = code or (saved.intent or saved).crewId
		local synced = view(b.sync(userId))
		local shouldBeSeated = (operation == "create" or operation == "join") and interruption ~= "after intent"
		assertConfirmed(fake, userId, if shouldBeSeated then code else nil)
		equal(synced.crew ~= nil, shouldBeSeated, operation .. " reconciled after " .. interruption)
		if operation == "retire" then
			equal(crew(fake, code).retired, true, "interrupted retirement completed")
		end
		if not ambiguous then
			local resumed, err = coroutine.resume(thread)
			assert(resumed, tostring(err))
			assertConfirmed(fake, userId, if shouldBeSeated then code else nil)
			if operation == "join" and interruption == "after intent" then
				equal(crew(fake, code).seats["2"], nil, "late join cannot restore canceled claim")
			elseif operation == "create" and interruption == "after intent" then
				equal(crew(fake, code).retired, true, "late create cannot undo cancellation tombstone")
			end
		end
	end
end

do
	local fake, a, b = pair()
	local code = view(create(a, 1)).crew.code
	hook(fake, "before", 2, function()
		coroutine.yield()
	end)
	local delayed = coroutine.create(function()
		return join(a, 2, code)
	end)
	assert(coroutine.resume(delayed))
	-- A pending claim on an active Crew must survive an unavailable authoritative read.
	local original = copy(member(fake, 2))
	fake.failedRead = "crew:" .. code
	assert(not b.sync(2).ok, "failed Crew read is surfaced")
	assert(same(member(fake, 2), original), "read failure preserves intent")
	fake.failedRead = nil
	equal(view(b.sync(2)).crew, nil, "readable Crew without the matching seat clears intent")
	assertConfirmed(fake, 2, nil)
	assert(coroutine.resume(delayed))
	equal(crew(fake, code).seats["2"], nil, "cleared claim cannot arrive late")
end

do
	local fake, a, b = pair()
	hook(fake, "after", 1, function()
		error("intent write timed out after commit")
	end)
	assert(not create(a, 1).ok, "ambiguous intent write reported")
	local pending = assert(member(fake, 1).intent)
	equal(crew(fake, pending.crewId), nil, "Crew row is truly absent")
	fake.failedRead = "crew:" .. pending.crewId
	assert(not b.sync(1).ok, "absent row and read failure are distinguishable")
	equal(member(fake, 1).intent.seatToken, pending.seatToken, "pending create survives failed read")
	fake.failedRead = nil
	local invoke, players = server(fake, true)
	local user = { UserId = 1, Name = "Owner", Parent = players }
	players.PlayerAdded.fire(user)
	assertConfirmed(fake, 1, nil)
	equal(view(invoke(user, "Sync")).generation, 1, "login reconciles a confirmed absent row")
end

do
	local fake, a, b = pair()
	local lateCreate, lateJoin
	fake.capture = function(key, callback)
		if string.sub(key, 1, 5) == "crew:" then
			lateCreate = callback
		end
	end
	local code = view(create(a, 1)).crew.code
	fake.capture = function(key, callback)
		if key == "crew:" .. code then
			lateJoin = callback
		end
	end
	view(join(a, 2, code))
	fake.capture = nil
	view(leave(b, 2))
	fake.update("crew:" .. code, lateJoin)
	equal(crew(fake, code).seats["2"], nil, "replayed join cannot restore a departed seat")
	view(leave(b, 1))
	local tombstone = copy(crew(fake, code))
	fake.update("crew:" .. code, lateCreate)
	equal(same(crew(fake, code), tombstone), true, "replayed create cannot replace a retirement tombstone")
end

do
	local fake, a, b = pair()
	local code = view(create(a, 1)).crew.code
	view(join(a, 2, code))
	hook(fake, "before", 2, function()
		view(b.sync(1))
		view(leave(b, 2))
	end)
	equal(leave(a, 1).message, config.OWNER_BLOCKED, "old owner departure stays rejected")
	assertConfirmed(fake, 1, code)
	view(leave(b, 1, 2))
end

do
	local fake = world()
	local invoke, players = server(fake, true)
	local user = { UserId = 17, Name = "Player17", Parent = players }
	assert(not invoke(user, "Sync").ok, "uninitialized player rejected")
	players.PlayerAdded.fire(user)
	for _, args in
		{
			{ "Create", 0, 1, 0 },
			{ "Create", 1, 1.5, 0 },
			{ "Join", "", 0 },
			{ "Join", string.rep("A", 33), 0 },
			{ "Join", string.rep("G", 32), 0 },
			{ "Leave", "0" },
			{ "Create", 1, 1, -1 },
			{ "Leave", 0 / 0 },
			{ "Leave", math.huge },
			{ "Invent", 0 },
		}
	do
		fake.tick += 1
		assert(not invoke(user, table.unpack(args)).ok, "invalid input rejected")
	end
	equal(#fake.writes, 0, "validation does not write")
	fake.tick += 2
	for _ = 1, 3 do
		view(invoke(user, "Sync"))
	end
	equal(invoke(user, "Sync").message, "Too many Crew requests. Wait a moment and try again.", "request throttle")
	fake.tick += 2
	hook(fake, "before", 1, function()
		equal(
			invoke(user, "Join", string.rep("A", 32), 0).message,
			"A Crew request is already in progress.",
			"local in-flight lock"
		)
	end)
	local created = view(invoke(user, "Create", 1, 1, 0, 9876))
	equal(created.crew.ownerUserId, user.UserId, "remote uses sender identity")
	equal(member(fake, 9876), nil, "extra client user ID ignored")
	local guest = { UserId = 18, Name = "Player18", Parent = players }
	players.PlayerAdded.fire(guest)
	view(invoke(guest, "Join", string.lower(created.crew.code), 0))
	players.PlayerRemoving.fire(user)
	assert(not invoke(user, "Sync").ok, "removed player state cleared")
end

print(`Crew consistency and remote validation passed ({transformCount} UpdateAsync transforms checked twice)`)
print("crew: OK")
