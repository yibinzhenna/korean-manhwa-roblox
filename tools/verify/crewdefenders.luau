--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

local function equal(actual: any, expected: any, what: string)
	assert(actual == expected, `{what}: got {tostring(actual)}, expected {tostring(expected)}`)
end

local function copy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local result = {}
	for key, child in value do
		result[key] = copy(child)
	end
	return result
end

local function same(actual: any, expected: any, path: string)
	if type(actual) == "table" and type(expected) == "table" then
		for key, value in expected do
			same(actual[key], value, `{path}.{key}`)
		end
		for key in actual do
			assert(expected[key] ~= nil, `{path}: unexpected key {key}`)
		end
	else
		equal(actual, expected, path)
	end
end

-- Fake Roblox signals, clock, and task scheduler. All gameplay modules run from source.
local elapsed = 0
local clockJump = 0
local pending: { [thread]: number } = {}

local function now(): number
	return 1800000000 + math.floor(elapsed) + clockJump
end

local function resume(thread: thread, ...: any)
	local ok, delay = coroutine.resume(thread, ...)
	assert(ok, tostring(delay))
	if coroutine.status(thread) ~= "dead" and delay ~= nil then
		pending[thread] = elapsed + delay
	end
end

local function spawn(callback: (...any) -> (), ...: any)
	resume(coroutine.create(callback), ...)
end

local function advance(seconds: number)
	local target = elapsed + seconds
	while true do
		local nextThread: thread? = nil
		local nextTime = target
		for thread, at in pending do
			if at <= nextTime then
				nextThread, nextTime = thread, at
			end
		end
		if not nextThread then
			break
		end
		elapsed = nextTime
		pending[nextThread] = nil
		resume(nextThread)
	end
	elapsed = target
end

local function signal(): any
	local listeners: { (...any) -> () } = {}
	local waiters: { thread } = {}
	return {
		Connect = function(_, listener: (...any) -> ())
			table.insert(listeners, listener)
		end,
		Wait = function()
			table.insert(waiters, coroutine.running())
			return coroutine.yield()
		end,
		fire = function(...: any)
			local ready = waiters
			waiters = {}
			for _, thread in ready do
				resume(thread, ...)
			end
			for _, listener in listeners do
				spawn(listener, ...)
			end
		end,
	}
end

local instanceMetatable = {
	__newindex = function(instance: any, key: string, value: any)
		if key == "Parent" and value then
			value[instance.Name] = instance
		end
		rawset(instance, key, value)
	end,
}
local remoteNames: { [string]: boolean } = {}
local function instance(class: string): any
	local self: any = setmetatable({
		Name = class,
		IsA = function(_, name: string)
			return name == class
		end,
		FindFirstChild = function(object: any, name: string)
			return rawget(object, name)
		end,
	}, instanceMetatable)
	if class == "RemoteEvent" then
		self.OnServerEvent = signal()
		self.FireClient = function()
			remoteNames[self.Name] = true
		end
	elseif class == "BindableFunction" then
		self.Invoke = function(_, ...: any)
			return self.OnInvoke(...)
		end
	elseif class == "BindableEvent" then
		self.Event = signal()
		self.Fire = function(_, ...: any)
			self.Event.fire(...)
		end
	end
	return self
end

local function fakeTypeof(value: any): string
	return if getmetatable(value) == instanceMetatable then "Instance" else typeof(value)
end

local function mount(path: string, parent: any)
	for _, name in fs.readDir(path) do
		local childPath = path .. "/" .. name
		if fs.isDir(childPath) then
			local folder = instance("Folder")
			folder.Name = name
			folder.Parent = parent
			mount(childPath, folder)
		else
			local stem = string.match(name, "^([^%.]+)%.luau$")
			if stem then
				local module = instance("ModuleScript")
				module.Name = stem
				module.path = childPath
				module.Parent = parent
			end
		end
	end
end

local replicated = instance("ReplicatedStorage")
local server = instance("ServerScriptService")
local storage = instance("ServerStorage")
mount("src/ReplicatedStorage", replicated)
mount("src/ServerScriptService", server)

local players = {
	PlayerAdded = signal(),
	PlayerRemoving = signal(),
	GetPlayers = function()
		return {}
	end,
}

local rows: { [string]: any } = {}
local writeDenied: { [string]: boolean } = {}
local afterWrite: { [string]: () -> () } = {}
local writes = 0
local database = {
	UpdateAsync = function(_, key: string, transform: (any) -> any)
		if writeDenied[key] then
			error("DataStore write unavailable")
		end
		local value = transform(copy(rows[key]))
		if value ~= nil then
			rows[key] = copy(value)
			writes += 1
			local hook = afterWrite[key]
			if hook then
				hook()
			end
		end
		return value
	end,
}
local services: { [string]: any } = {
	DataStoreService = {
		GetDataStore = function()
			return database
		end,
	},
	HttpService = {
		JSONEncode = function(_, value: any)
			return serde.encode("json", value)
		end,
	},
	Players = players,
	ReplicatedStorage = replicated,
	ServerScriptService = server,
	ServerStorage = storage,
	RunService = {
		IsStudio = function()
			return false
		end,
	},
}

local modules: { [string]: any } = {}
local function loadModule(target: any): any
	local path: string = assert(target.path, "missing module path")
	if target == server.Analytics.AnalyticsHook then
		return { record = function() end }
	end
	if modules[path] == nil then
		modules[path] = luau.load(fs.readFile(path), {
			debugName = path,
			environment = {
				require = loadModule,
				script = target,
				game = {
					JobId = "crew-defenders-test",
					GetService = function(_, name: string)
						return assert(services[name], name)
					end,
					BindToClose = function() end,
				},
				Instance = { new = instance },
				Color3 = roblox.Color3,
				Vector2 = roblox.Vector2,
				UDim2 = roblox.UDim2,
				Enum = roblox.Enum,
				typeof = fakeTypeof,
				os = {
					time = now,
					clock = function()
						return elapsed
					end,
				},
				task = {
					spawn = spawn,
					wait = function(seconds: number?)
						return coroutine.yield(seconds or 0.05)
					end,
					delay = function(seconds: number, callback: () -> ())
						pending[coroutine.create(callback)] = elapsed + seconds
					end,
				},
				warn = function() end,
			},
		})()
	end
	return modules[path]
end

local lineupPath = "src/ServerScriptService/HeroLineupService.server.luau"
loadModule({ path = lineupPath, Parent = server })
local Defense = loadModule(server.Crews.CrewDefenseSnapshot)
local PlayerData = loadModule(server.Persistence.PlayerData)
local Store = loadModule(server.Persistence.ProfileStore)
local Schema = loadModule(server.Persistence.ProfileSchema)
local Rebirth = loadModule(server.Rebirth.RebirthBonus)
local Roster = loadModule(replicated.HeroRoster)
local Battle = loadModule(replicated.BattleConfig)
local Squad = loadModule(server.Lineup.LineupBattleSquad)
local Bond = loadModule(replicated.BondConfig)
local Alliance = loadModule(replicated.Shared.AllianceConfig)
local Remotes = loadModule(replicated.HeroLineupRemotes)
local getter = storage.HeroLineupBridge.GetCrewDefenseInput
assert(getter:IsA("BindableFunction"), "server capture bridge missing")

local base = "lin_mei"
local awakeningBase = "char_0003"
local evolved = Roster.getAwakening(awakeningBase).evolved.id
local ranks = { dao_heart = 1, full_granary = 1, swift_step = 3 }
local context = {
	weekId = "2026-W52",
	crewId = "CREW42",
	seatToken = "seat-42",
	defenseRevision = 0,
	operationId = "capture-1",
	capturedAt = now(),
}

local function fixture(team: { [number]: string }?, version: number?): any
	local heroes: { [string]: any } = {
		[base] = { level = 9, stars = 3, mastery = 2 },
		[awakeningBase] = { level = 82, stars = 4, ascension = 2, mastery = 5 },
	}
	for index, id in { "elder_yun", "zhang_qing", "elder_shen", "tang_lian" } do
		heroes[id] = { level = 60 + index }
	end
	return {
		version = version or Schema.VERSION,
		heroes = {
			heroes = heroes,
			teams = { team or { [2] = awakeningBase, [5] = base } },
			meridians = 6,
			formation = 4,
			beast = 1,
			beastLevel = 8,
		},
		awakenedHeroes = { [awakeningBase] = true },
	}
end

local function makePlayer(userId: number): any
	local attributes: { [string]: any } = {}
	local changed: { [string]: any } = {}
	local player = instance("Player")
	player.UserId = userId
	player.Parent = players
	player.attributes = attributes
	player.attributeReads = {}
	player.SetAttribute = function(_, key: string, value: any)
		if attributes[key] ~= value then
			attributes[key] = value
			if changed[key] then
				changed[key].fire()
			end
		end
	end
	player.GetAttribute = function(_, key: string)
		table.insert(player.attributeReads, key)
		return attributes[key]
	end
	player.GetAttributeChangedSignal = function(_, key: string)
		changed[key] = changed[key] or signal()
		return changed[key]
	end
	return player
end

local function loadRebirth(player: any, multiplier: number, tree: { [string]: number })
	Rebirth.setTree(player, tree)
	Rebirth.set(player, multiplier)
end

local function join(userId: number, profile: any): any
	rows[`player_{userId}`] = profile
	local player = makePlayer(userId)
	player:SetAttribute(Alliance.LEVEL_ATTRIBUTE, 0)
	players.PlayerAdded.fire(player)
	loadRebirth(player, 1, {})
	return player
end

local function refused(player: any, reason: string)
	local snapshot, why = Defense.capture(player, context)
	equal(snapshot, nil, "capture refused")
	equal(why, reason, "capture refusal reason")
end

local player = makePlayer(42)
refused(player, "noWritableSession")
equal(getter:Invoke(player), nil, "unloaded lineup")
equal(getter:Invoke({ UserId = 42, Parent = players }), nil, "non-Player bridge argument")
equal(getter:Invoke(instance("Folder")), nil, "non-Player instance bridge argument")
rows.player_42 = fixture()
players.PlayerAdded.fire(player)
assert(PlayerData.hasWritableSession(player), "acquire established a writable lease")
refused(player, "lineupUnavailable")
player:SetAttribute(Alliance.LEVEL_ATTRIBUTE, 0)
refused(player, "lineupUnavailable")
Rebirth.setTree(player, ranks)
refused(player, "lineupUnavailable")
Rebirth.set(player, 1)
assert(Defense.capture(player, context), "alliance 0 and default rebirth multiplier are ready")
Rebirth.clear(player)
refused(player, "lineupUnavailable")
loadRebirth(player, 1.7, ranks)
player:SetAttribute(Alliance.LEVEL_ATTRIBUTE, 4)

-- Independently compute the publication from the fixture using the existing rules and order.
local team = { "", evolved, "", "", base }
local result = Bond.computeTeam({
	{ heroId = evolved, level = 82, stars = 4, ascension = 2 },
	{ heroId = base, level = 61, stars = 3, ascension = 0 },
})
local function applyModifier(apply: (...any) -> (), ...: any)
	local cp = result.cp
	apply(result, ...)
	assert(result.cp > cp, "fixture must exercise each stat modifier")
end
applyModifier(loadModule(replicated.Shared.CollectionConfig).applyToTeam, 6)
applyModifier(loadModule(replicated.Shared.MeridianConfig).applyToTeam, 6)
applyModifier(loadModule(replicated.Shared.FormationConfig).applyToTeam, 4, team)
applyModifier(loadModule(replicated.Shared.BeastConfig).applyToTeam, 1, 8)
applyModifier(Alliance.applyToTeam, 4)
local speedBefore = result.stats.SPD
Rebirth.applyToTeam(player, result)
assert(result.stats.SPD > speedBefore, "fixture exercises Dao Tree speed")
local expectedSquad = Squad.build(team, result.heroStats, { [base] = 2, [evolved] = 5 })
local expectedLineup = {}
for index, id in { evolved, base } do
	local def = Roster.getHero(id)
	local stats = result.heroStats[id]
	expectedLineup[index] = {
		slot = if index == 1 then 2 else 5,
		heroId = id,
		name = def.name,
		faction = def.faction,
		style = def.style,
		level = if index == 1 then 82 else 61,
		stars = def.stars or (if index == 1 then 4 else 3),
		ATK = stats.ATK,
		HP = stats.HP,
		DEF = stats.DEF,
		SPD = stats.SPD,
		CP = Roster.computeCP(stats),
	}
end

local attrs = Remotes.Attributes
equal(player.attributes[attrs.BattleLineup], serde.encode("json", expectedSquad), "published battle JSON bytes")
equal(player.attributes[attrs.LineupJSON], serde.encode("json", expectedLineup), "published lineup JSON bytes")
equal(player.attributes[attrs.CP], result.cp, "published CP")
for _, stat in { "HP", "ATK", "DEF", "SPD" } do
	equal(player.attributes[attrs[stat]], result.stats[stat], `published {stat}`)
end

local bridgeInput = getter:Invoke(player)
same(bridgeInput.templates, expectedSquad, "bridge templates")
same(bridgeInput.levels, { 82, 61 }, "bridge levels in deployment order")
bridgeInput.templates[1].hp = 0
bridgeInput.levels[2] = 1

local published = copy(player.attributes)
local writesBefore = writes
local snapshot = assert(Defense.capture(player, context))
same(player.attributes, published, "capture leaves publication untouched")
equal(writes, writesBefore, "capture performs no store writes")
equal(snapshot.userId, 42, "captured UserId")
equal(snapshot.squadLevel, 1, "archived squad level")
for name, value in context do
	equal(snapshot[name], value, `capture context {name}`)
end
for index, entry in snapshot.fighters do
	same(entry.template, expectedSquad[index], `captured template {index}`)
	equal(entry.level, expectedLineup[index].level, `captured level {index}`)
end

for _, attr in { attrs.CP, attrs.ATK, attrs.HP, attrs.DEF, attrs.SPD, attrs.BattleLineup, attrs.LineupJSON } do
	player:SetAttribute(attr, "forged")
end
table.clear(player.attributeReads)
local again = assert(Defense.capture(player, context))
same(again, snapshot, "capture ignores forged attributes")
assert(#player.attributeReads > 0, "capture reads the alliance attribute")
for _, attr in player.attributeReads do
	equal(attr, Alliance.LEVEL_ATTRIBUTE, "capture reads only the alliance attribute")
end
assert(again ~= snapshot and again.fighters ~= snapshot.fighters, "captures share no containers")
assert(again.fighters[1].template ~= snapshot.fighters[1].template, "captures share no templates")

local raw = copy(snapshot)
local validated = assert(Defense.validate(raw))
raw.fighters[1].template.hp = 1
same(validated, snapshot, "store read produces an independent snapshot")
for _, value in { snapshot, validated } do
	for _, frozen in { value, value.fighters, value.fighters[1], value.fighters[1].template } do
		assert(table.isfrozen(frozen), "all snapshot containers are frozen")
		equal(
			pcall(function()
				frozen.changed = true
			end),
			false,
			"mutation of a snapshot container fails"
		)
	end
end

local units = Battle.buildSquad({ snapshot.fighters[1].template, snapshot.fighters[2].template }, 1)
local summary = Defense.summary(snapshot)
same(summary, {
	unitCount = 2,
	weekId = context.weekId,
	power = Battle.unitPower(units[1]) + Battle.unitPower(units[2]),
}, "summary computed from fresh battle units")
units[1].hp = 0
units[2].atk = 0
same(Defense.summary(snapshot), summary, "summary remains deterministic after battle unit mutation")
same(snapshot, again, "battle unit mutation leaves defense snapshot untouched")

local empty = join(43, fixture({}))
equal(getter:Invoke(empty), nil, "empty team has no starter fallback")
equal(empty.attributes[attrs.BattleLineup], nil, "arena's empty publication stays unset")
refused(empty, "lineupUnavailable")
local duplicate = join(44, fixture({ base, base }))
equal(#assert(Defense.capture(duplicate, context)).fighters, 1, "lineup sanitizer removes repeated hero")
local bothForms = fixture({ awakeningBase, evolved })
bothForms.heroes.heroes[evolved] = { level = 1 }
local duplicateIdentity = join(45, bothForms)
refused(duplicateIdentity, "invalidTemplate")

-- A bridge error and a lease that expires during the bridge read both fail closed.
local invoke = getter.OnInvoke
getter.OnInvoke = function()
	error("bridge failed")
end
refused(player, "lineupUnavailable")
getter.OnInvoke = function(current: any)
	local inputs = invoke(current)
	clockJump = 180
	return inputs
end
refused(player, "noWritableSession")
assert(not PlayerData.hasWritableSession(player), "lease expires at its deadline")
refused(player, "noWritableSession")
getter.OnInvoke = invoke
clockJump = 0

-- Verify renewal, failed saves, read-only loads, lock loss, and removal through PlayerData.
equal(rows.player_42._sessionLock.expiresAt, now() + 180, "acquire wrote its lease deadline")
advance(60)
equal(rows.player_42._sessionLock.expiresAt, now() + 180, "autosave acknowledged a renewal")
clockJump = 120
assert(PlayerData.hasWritableSession(player), "renewed lease outlives initial acquisition")
assert(Defense.capture(player, context), "capture uses the renewed lease")
clockJump = 0
writeDenied.player_42 = true
advance(63)
clockJump = 117
assert(not PlayerData.hasWritableSession(player), "failed autosave cannot advance the acknowledged lease")
refused(player, "noWritableSession")
clockJump = 0
writeDenied.player_42 = nil
rows.player_42._sessionLock.id = "different-server"
advance(57)
assert(not PlayerData.hasWritableSession(player), "confirmed lock loss invalidates a still-unexpired lease")
refused(player, "noWritableSession")

writeDenied.player_46 = true
local failed = join(46, fixture())
assert(not PlayerData.hasWritableSession(failed), "loading session is unavailable")
advance(3)
assert(PlayerData.waitForProfile(failed), "failed load returns defaults")
assert(not PlayerData.hasWritableSession(failed), "failed load has no writable session")
refused(failed, "noWritableSession")

local readOnly = join(47, fixture(nil, Schema.VERSION + 1))
assert(PlayerData.waitForProfile(readOnly), "read-only profile still loads")
assert(not PlayerData.hasWritableSession(readOnly), "newer profile has no writable session")
refused(readOnly, "noWritableSession")
local departing = join(48, fixture())
departing.Parent = nil
refused(departing, "noWritableSession")
equal(getter:Invoke(departing), nil, "bridge rejects a detached Player")
players.PlayerRemoving.fire(departing)
equal(rows.player_48._sessionLock.expiresAt, 0, "finished session releases the lease")
refused(departing, "noWritableSession")

-- Existing return positions still work, and the deadline is the one actually committed.
rows.player_90 = { version = Schema.VERSION }
local acquired, loaded, revision, lockedReadOnly, deadline = Store.acquire(90, "direct-session")
assert(acquired and loaded and not lockedReadOnly)
equal(revision, 1, "legacy acquire revision")
equal(deadline, now() + 180, "acquire fifth return")
local saved, nextRevision, lost, renewed = Store.save(90, Schema.createDefault(), "direct-session", revision)
assert(saved and not lost)
equal(nextRevision, 2, "legacy save revision")
equal(renewed, rows.player_90._sessionLock.expiresAt, "save fourth return")
local committedDeadline = 0
afterWrite.player_90 = function()
	afterWrite.player_90 = nil
	committedDeadline = rows.player_90._sessionLock.expiresAt
	error("response lost after commit")
end
spawn(function()
	local retried, retryRevision, retryLost, retryDeadline =
		Store.save(90, Schema.createDefault(), "direct-session", nextRevision)
	assert(retried and not retryLost)
	equal(retryRevision, 3, "renewal retry preserves original revision")
	equal(retryDeadline, committedDeadline, "renewal retry does not invent a later expiry")
end)
advance(1)
local released, releaseRevision, releaseLost, releaseDeadline =
	Store.save(90, Schema.createDefault(), "direct-session", 3, true)
assert(released and not releaseLost)
equal(releaseRevision, 4, "release revision")
equal(releaseDeadline, 0, "released lease deadline")
local savedAfterRelease, _, lostAfterRelease, lostDeadline = Store.save(90, Schema.createDefault(), "direct-session", 4)
assert(not savedAfterRelease and lostAfterRelease)
equal(lostDeadline, 0, "lost lease deadline")
local newer, _, _, newerReadOnly, newerDeadline = Store.acquire(47, "another-session")
assert(newer and newerReadOnly)
equal(newerDeadline, 0, "read-only acquisition deadline")

local function rejects(mutate: (any) -> (), label: string)
	local record = copy(snapshot)
	mutate(record)
	equal(Defense.validate(record), nil, label)
end

equal(Defense.validate("record"), nil, "non-table record")
for _, value in { 0 / 0, math.huge, -math.huge, 1.25, -1, 0, Battle.MAX_TEMPLATE_STAT + 1, "5" } do
	for _, stat in { "hp", "atk", "def", "spd" } do
		rejects(function(record)
			record.fighters[1].template[stat] = value
		end, `invalid {stat} {tostring(value)}`)
	end
end

for _, test in
	{
		{ "faction", "neutral" },
		{ "weapon", "claw" },
		{ "role", "boss" },
		{ "id", "unknown_hero" },
		{ "name", false },
		{ "name", "" },
		{ "mastery", -1 },
		{ "mastery", 6 },
		{ "mastery", 2.5 },
		{ "startingEnergy", math.huge },
		{ "startingEnergy", 0 / 0 },
		{ "startingEnergy", 101 },
		{ "startingEnergy", -1 },
		{ "extra", true },
	}
do
	rejects(function(record)
		record.fighters[1].template[test[1]] = test[2]
	end, `invalid template {test[1]}`)
end
for _, missing in { "mastery", "hp", "weapon" } do
	rejects(function(record)
		record.fighters[1].template[missing] = nil
	end, `missing template {missing}`)
end
for _, value in { 0, -1, 1.5, 0 / 0, math.huge, 10000 } do
	rejects(function(record)
		record.fighters[1].level = value
	end, `invalid effective level {value}`)
end
for _, test in
	{
		{ "schemaVersion", 2 },
		{ "rulesVersion", 2 },
		{ "squadLevel", 2 },
		{ "squadLevel", "1" },
		{ "weekId", "" },
		{ "crewId", string.rep("c", 129) },
		{ "seatToken", true },
		{ "operationId", "" },
		{ "defenseRevision", -1 },
		{ "capturedAt", 1.5 },
		{ "capturedAt", math.huge },
		{ "userId", 0 },
		{ "userId", 1.5 },
		{ "extra", true },
	}
do
	rejects(function(record)
		record[test[1]] = test[2]
	end, `invalid record {test[1]}`)
end
rejects(function(record)
	record.fighters[1].extra = true
end, "extra fighter field")
rejects(function(record)
	record.fighters = {}
end, "empty fighters")
for _, key in { 0, 1.5, 8, "extra" } do
	rejects(function(record)
		record.fighters[key] = copy(record.fighters[1])
	end, `invalid fighter array key {key}`)
end
rejects(function(record)
	record.fighters[1] = nil
end, "sparse fighter array")
rejects(function(record)
	for index = 3, 6 do
		record.fighters[index] = copy(record.fighters[1])
	end
end, "oversized fighters")
rejects(function(record)
	record.fighters[2].template = copy(record.fighters[1].template)
end, "duplicate hero")
rejects(function(record)
	record.fighters[2].template.id = awakeningBase
end, "duplicate awakened base identity")

local withEnergy = copy(snapshot)
withEnergy.fighters[1].template.startingEnergy = 35
assert(Defense.validate(withEnergy), "valid optional starting energy")
for _, invalidStat in { math.huge, 0 / 0, Battle.MAX_TEMPLATE_STAT + 1 } do
	local build = Battle.buildSquad
	Battle.buildSquad = function(templates: any, level: number)
		equal(level, 1, "battle validation uses archived level")
		templates[1].name = "battle copy"
		local squad = build(templates, level)
		squad[1].hp = invalidStat
		return squad
	end
	equal(Defense.validate(snapshot), nil, "reject overflow after building fresh units")
	Battle.buildSquad = build
end
same(snapshot, again, "battle build validation uses fresh template copies")

local capturePlayer = join(49, fixture())
local unavailable, unavailableReason = Defense.capture(capturePlayer, context, {
	findBridge = function()
		return nil
	end,
})
equal(unavailable, nil, "capture is unavailable before the bridge exists")
equal(unavailableReason, "lineupUnavailable", "missing bridge reason")
local invalidContext = copy(context)
invalidContext.defenseRevision = -1
local invalid, reason = Defense.capture(capturePlayer, invalidContext)
equal(invalid, nil, "capture validates its context")
equal(reason, "invalidContext", "invalid server context reason")
getter.OnInvoke = function(current: any)
	local input = invoke(current)
	input.levels[2] = nil
	return input
end
refused(capturePlayer, "invalidLineup")
getter.OnInvoke = invoke

local snapshotSource = fs.readFile(server.Crews.CrewDefenseSnapshot.path)
local lineupSource = fs.readFile(lineupPath)
for _, source in { snapshotSource, lineupSource } do
	assert(not string.find(source, "StageService", 1, true), "no StageService dependency")
	assert(not string.find(source, "GearService", 1, true), "no GearService dependency")
end
assert(not string.find(snapshotSource, "Remote", 1, true), "snapshot source has no client remote")
local _, lineupRemoteCount = string.gsub(lineupSource, 'Instance%.new%("RemoteEvent"%)', "")
equal(lineupRemoteCount, 1, "lineup creates remotes through its existing helper only")
assert(remoteNames[Remotes.SYNC], "existing lineup sync published")
assert(storage.HeroLineupBridge.GetCrewDefenseInput:IsA("BindableFunction"), "defense bridge stays in ServerStorage")

print("crew defenders: authoritative capture, immutable validation, and writable lease checks passed")

-- Independent Crew servers with one authoritative store and a real Stage 1 capture on each server.
local function runSource(path: string, environment: any): any
	return luau.load(fs.readFile(path), { debugName = path, environment = environment, injectGlobals = true })()
end

local function frozenCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local result = {}
	for key, child in value do
		result[key] = frozenCopy(child)
	end
	return table.freeze(result)
end

local function world(): any
	local fake: any = { data = {}, attempts = 0, commits = 0, timestamp = now(), tick = 0, captures = 0, warnings = 0 }
	function fake.outside()
		assert(not fake.inTransform, "Crew callback called an external dependency")
	end
	function fake.get(key: string)
		fake.outside()
		if fake.failedRead == key then
			error("read unavailable")
		end
		return copy(fake.data[key])
	end
	function fake.apply(callback: (any) -> any, row: any): any
		local thread = coroutine.create(callback)
		fake.inTransform = true
		local ok, result = coroutine.resume(thread, frozenCopy(row))
		fake.inTransform = false
		assert(ok, tostring(result))
		equal(coroutine.status(thread), "dead", "Crew callback does not yield")
		return result
	end
	function fake.update(key: string, callback: (any) -> any)
		fake.outside()
		fake.attempts += 1
		if fake.before then
			fake.before(key, callback)
		end
		local row = fake.data[key]
		local result = fake.apply(callback, row)
		same(fake.apply(callback, row), result, "repeated Crew callback")
		if result ~= nil then
			fake.data[key] = copy(result)
			fake.commits += 1
		end
		if fake.after then
			fake.after(key, callback, result)
		end
		return copy(result)
	end
	return fake
end

local function onWrite(fake: any, phase: string, key: string, action: (...any) -> ())
	fake[phase] = function(writtenKey: string, ...: any)
		if key == writtenKey then
			fake[phase] = nil
			action(...)
		end
	end
end

local function peer(fake: any, serverId: number): any
	local localPlayers = {
		PlayerAdded = signal(),
		PlayerRemoving = signal(),
		GetPlayers = function()
			return {}
		end,
	}
	local remotes = {}
	local guidCount = 0
	local localReplicated = setmetatable({ Remotes = remotes }, { __index = replicated })
	local localModules: { [any]: any } = {}
	local localStorage = instance("ServerStorage")
	local bridge = instance("Folder")
	bridge.Name = "HeroLineupBridge"
	bridge.Parent = localStorage
	local input = instance("BindableFunction")
	input.Name = "GetCrewDefenseInput"
	input.Parent = bridge
	input.OnInvoke = function(player)
		fake.outside()
		fake.captures += 1
		bridge.lastPlayer = player
		if bridge.beforeCapture then
			bridge.beforeCapture(player)
		end
		return bridge.input
	end
	bridge.input = { templates = {}, levels = {} }
	for index, fighter in snapshot.fighters do
		bridge.input.templates[index] = copy(fighter.template)
		bridge.input.levels[index] = fighter.level
	end
	local crewConfig = loadModule(replicated.Shared.CrewConfig)
	local localServices: { [string]: any } = {
		ReplicatedStorage = localReplicated,
		Players = localPlayers,
		ServerStorage = localStorage,
		ServerScriptService = server,
		RunService = services.RunService,
		HttpService = {
			GenerateGUID = function()
				fake.outside()
				guidCount += 1
				return string.format("%016x%016x", serverId, guidCount)
			end,
		},
		DataStoreService = {
			GetDataStore = function(_, namespace)
				equal(namespace, crewConfig.DATASTORE_NAME, "existing Crew namespace")
				return {
					GetAsync = function(_, key, options)
						equal(options.UseCache, false, "authoritative uncached Crew read")
						return fake.get(key)
					end,
					UpdateAsync = function(_, key, callback)
						return fake.update(key, callback)
					end,
				}
			end,
		},
	}
	local function loadCrew(target: any): any
		if target == server.Persistence.PlayerData then
			return {
				hasWritableSession = function(player)
					fake.outside()
					return player.writable and player.Parent == localPlayers
				end,
			}
		end
		if target == server.Persistence.StudioStores then
			return {}
		end
		if target.Parent ~= server.Crews and target ~= replicated.Shared.CrewRemotes then
			return loadModule(target)
		end
		if not localModules[target] then
			localModules[target] = runSource(target.path, {
				script = target,
				game = {
					GetService = function(_, name)
						return assert(localServices[name], name)
					end,
				},
				require = loadCrew,
				Instance = { new = instance },
				os = {
					time = function()
						fake.outside()
						return fake.timestamp
					end,
					clock = function()
						return fake.tick
					end,
				},
				warn = function(message, detail)
					assert(message == "[Crews] Invalid defender:", tostring(detail))
					fake.outside()
					fake.warnings += 1
				end,
				task = { spawn = spawn },
			})
		end
		return localModules[target]
	end
	loadCrew({ Parent = server.Crews, path = "src/ServerScriptService/Crews/CrewService.server.luau" })
	return {
		bridge = bridge,
		connect = function(userId: number)
			local player: any = { UserId = userId, Name = `Player {userId}`, Parent = localPlayers, writable = true }
			localPlayers.PlayerAdded.fire(player)
			return player
		end,
		disconnect = function(player)
			localPlayers.PlayerRemoving.fire(player)
			player.Parent = nil
		end,
		request = function(...: any)
			return remotes.CrewAction.OnServerInvoke(...)
		end,
	}
end

local function expectDefense(response: any, state: string, revision: number): any
	local defense = assert(response.defense, tostring(response.message))
	equal(defense.state, state, "defender state")
	equal(defense.revision, revision, "defender revision")
	if state == "ready" then
		assert(type(defense.weekId) == "string" and defense.unitCount > 0 and defense.power > 0)
	else
		same(defense, { state = state, revision = revision }, "readiness without a valid publication")
	end
	return response
end

local fake = world()
local a, b = peer(fake, 1), peer(fake, 2)
local owner, member = a.connect(101), a.connect(102)
local ownerB, memberB = b.connect(101), b.connect(102)
local function request(peerServer: any, player: any, ...: any): any
	fake.tick += 2
	return peerServer.request(player, ...)
end
local function succeeded(response: any): any
	assert(response.ok, tostring(response.message))
	return response
end
local crew = succeeded(request(a, owner, "Create", 1, 1, 0)).snapshot.crew
local key = "crew:" .. crew.code
equal(fake.data[key].defendersByUserId, nil, "legacy Crew row is supported")
expectDefense(succeeded(request(b, ownerB, "Sync")), "needs-publish", 0)
expectDefense(succeeded(request(a, member, "Join", crew.code, 0)), "needs-publish", 0)

local function row(): any
	return fake.data[key]
end
local function stored(userId: number): any
	return row().defendersByUserId[tostring(userId)]
end

local startingRevision = row().revision
local firstWrite = request(a, owner, "PublishDefense", 1, 0, member.UserId, {
	userId = 102,
	weekId = "client-week",
	fighters = {},
	crewId = "client-crew",
	seatToken = "client-seat",
	opposingTeam = {},
	operationId = "client-operation",
})
expectDefense(succeeded(firstWrite), "ready", 1)
local firstRecord = assert(Defense.validate(stored(101)))
local tower = loadModule(replicated.Shared.TowerConfig)
same(firstWrite.defense, {
	state = "ready",
	revision = 1,
	unitCount = #firstRecord.fighters,
	power = Defense.summary(firstRecord).power,
	weekId = tostring(tower.getWeekId(fake.timestamp)),
}, "server-derived summary")
same(firstRecord.fighters, snapshot.fighters, "server-derived fighters")
equal(firstRecord.userId, owner.UserId, "server-derived sender")
equal(firstRecord.crewId, crew.code, "server-derived crew")
equal(firstRecord.seatToken, row().seats["101"].seatToken, "server-derived seat")
equal(a.bridge.lastPlayer, owner, "capture uses the invoking Player")
equal(row().revision, startingRevision + 1, "publication increments Crew revision once")
equal(fake.captures, 1, "one capture across repeated callbacks")
equal(stored(102), nil, "other player was not targeted")
expectDefense(succeeded(request(b, memberB, "Sync")), "needs-publish", 0)

local attempts, captures = fake.attempts, fake.captures
for _, value in { "0", {}, true, -1, 0.5, 0 / 0, math.huge, 2 ^ 53 } do
	assert(not request(a, owner, "PublishDefense", value, 1).ok)
	assert(not request(a, owner, "PublishDefense", 1, value).ok)
end
assert(not request(a, owner, "PublishDefense", 1).ok)
equal(fake.attempts, attempts, "invalid revisions make no writes")
equal(fake.captures, captures, "invalid revisions make no captures")

-- Lose an acknowledgment after committing. Replay the exact callback against the committed
-- row before recovery, as a backend may do when retrying the same UpdateAsync.
local revision = row().revision
captures = fake.captures
onWrite(fake, "after", key, function(callback, result)
	local record = result.defendersByUserId["101"]
	assert(not table.isfrozen(record) and not table.isfrozen(record.fighters))
	assert(not table.isfrozen(record.fighters[1]) and not table.isfrozen(record.fighters[1].template))
	equal(fake.apply(callback, row()), nil, "same operation replay cancels the write")
	error("acknowledgment lost")
end)
expectDefense(succeeded(request(a, owner, "PublishDefense", 1, 1)), "ready", 2)
equal(row().revision, revision + 1, "ambiguous write advances the Crew once")
equal(fake.captures, captures + 1, "ambiguous write captures once")

revision = row().revision
local winner: any
onWrite(fake, "before", key, function()
	winner = succeeded(request(b, ownerB, "PublishDefense", 1, 2))
end)
local loser = expectDefense(request(a, owner, "PublishDefense", 1, 2), "ready", 3)
assert(not loser.ok and loser.message:find("Refresh"))
expectDefense(winner, "ready", 3)
equal(row().revision, revision + 1, "only one same-seat write wins")
captures = fake.captures
assert(not request(a, owner, "PublishDefense", 1, 2).ok)
equal(fake.captures, captures, "stale revision refused before capture")

local third = b.connect(103)
revision = row().revision
row().defendersByUserId["999"] = copy(firstRecord)
onWrite(fake, "before", key, function()
	expectDefense(succeeded(request(b, memberB, "PublishDefense", 1, 0)), "ready", 1)
	expectDefense(succeeded(request(b, third, "Join", crew.code, 0)), "needs-publish", 0)
end)
local published = expectDefense(succeeded(request(a, owner, "PublishDefense", 1, 3)), "ready", 4)
equal(row().revision, revision + 3, "independent seats and membership can advance the same row")
equal(stored(102).defenseRevision, 1, "other defender preserved")
equal(stored(999), nil, "orphan defender pruned")
local function privateView(response: any)
	local encoded = serde.encode("json", response)
	for _, field in { "defendersByUserId", "defenseRevision", "fighters", "template", "seatToken", "operationId" } do
		assert(not string.find(encoded, '"' .. field .. '"', 1, true), "remote leaked " .. field)
	end
end
privateView(published)
privateView(expectDefense(succeeded(request(b, memberB, "Sync")), "ready", 1))
local blocked = request(a, owner, "Leave", 1)
assert(not blocked.ok)
expectDefense(blocked, "ready", 4)
equal(stored(102).defenseRevision, 1, "owner leave refusal preserves other defenders")

local originalSeat = stored(102).seatToken
onWrite(fake, "before", key, function()
	succeeded(request(b, memberB, "Leave", 1))
	equal(stored(102), nil, "departure removes defender atomically")
	expectDefense(succeeded(request(b, memberB, "Join", crew.code, 2)), "needs-publish", 0)
end)
assert(not request(a, member, "PublishDefense", 1, 1).ok)
assert(row().seats["102"].seatToken ~= originalSeat)
equal(stored(102), nil, "blocked writer cannot restore a rejoined seat's defender")
assert(not request(a, member, "PublishDefense", 1, 0).ok, "stale membership cannot target a new seat")
expectDefense(succeeded(request(a, member, "PublishDefense", 3, 0)), "ready", 1)

local solo = a.connect(104)
local soloB = b.connect(104)
local soloCode = succeeded(request(a, solo, "Create", 1, 1, 0)).snapshot.crew.code
local soloKey = "crew:" .. soloCode
succeeded(request(a, solo, "PublishDefense", 1, 0))
onWrite(fake, "before", soloKey, function()
	succeeded(request(b, soloB, "Leave", 1))
end)
assert(not request(a, solo, "PublishDefense", 1, 1).ok)
same(fake.data[soloKey], { retired = true, revision = 3 }, "retirement clears all defender data")

local oldWeek = stored(101).weekId
onWrite(fake, "before", key, function()
	fake.timestamp = tower.getResetTime(fake.timestamp)
end)
expectDefense(succeeded(request(a, owner, "PublishDefense", 2, 4)), "needs-publish", 5)
equal(stored(101).weekId, oldWeek, "blocked writer keeps the captured week")
local beforeSync = fake.attempts
expectDefense(succeeded(request(b, ownerB, "Sync")), "needs-publish", 5)
equal(fake.attempts, beforeSync, "rollover does not write")
expectDefense(succeeded(request(a, owner, "PublishDefense", 2, 5)), "ready", 6)
equal(stored(101).weekId, tostring(tower.getWeekId(fake.timestamp)), "replacement uses current week")

stored(101).rulesVersion += 1
local warnings = fake.warnings
expectDefense(succeeded(request(b, ownerB, "Sync")), "needs-publish", 6)
equal(fake.warnings, warnings + 1, "unsupported defender logged")
expectDefense(succeeded(request(a, owner, "PublishDefense", 2, 6)), "ready", 7)
stored(101).fighters[1].template.atk = -1
expectDefense(succeeded(request(b, ownerB, "Sync")), "needs-publish", 7)
expectDefense(succeeded(request(a, owner, "PublishDefense", 2, 7)), "ready", 8)

owner.writable = false
local oldRecord = copy(stored(101))
expectDefense(request(a, owner, "PublishDefense", 2, 8), "unavailable", 8)
same(stored(101), oldRecord, "capture failure preserves confirmed defender")
owner.writable = true

-- Exercise busy and rate limiting while one request holds the membership guard.
local memberResponse: any
onWrite(fake, "before", key, function()
	local busy = a.request(owner, "PublishDefense", 2, 8)
	assert(not busy.ok and busy.message:find("in progress"))
	local busyAgain = a.request(owner, "Leave", 2)
	assert(not busyAgain.ok and busyAgain.message:find("in progress"))
	local rate = a.request(owner, "PublishDefense", 2, 8)
	assert(not rate.ok and rate.message:find("Too many"))
	memberResponse = request(b, memberB, "Sync")
end)
onWrite(fake, "after", key, function()
	fake.failedRead = key
	error("write committed but recovery read unavailable")
end)
expectDefense(request(a, owner, "PublishDefense", 2, 8), "unavailable", 0)
expectDefense(succeeded(memberResponse), "needs-publish", 1)
equal(stored(101).defenseRevision, 9, "ambiguous write committed exactly once")
expectDefense(request(b, ownerB, "Sync"), "unavailable", 0)
fake.failedRead = nil
a.disconnect(owner)
b.disconnect(ownerB)
local offline = assert(Defense.validate(stored(101)))
equal(offline.defenseRevision, 9, "offline defender validates without a Player instance")
local reconnected = b.connect(101)
local ready = expectDefense(succeeded(request(b, reconnected, "Sync")), "ready", 9)
same(stored(101), offline, "reconnect recovers exact committed publication")
privateView(ready)

-- A member can disconnect or acquire a pending intent while capture is in progress.
local beforeCapture = fake.attempts
b.bridge.beforeCapture = function(player)
	b.disconnect(player)
end
expectDefense(request(b, reconnected, "PublishDefense", 2, 9), "pending", 0)
equal(fake.attempts, beforeCapture, "disconnect during capture prevents publication")
b.bridge.beforeCapture = nil
local memberKey = "member:102"
local confirmed = fake.data[memberKey]
onWrite(fake, "before", key, function()
	error("membership update interrupted")
end)
expectDefense(request(b, memberB, "Leave", 3), "unavailable", 0)
assert(fake.data[memberKey].intent and confirmed.seatToken)
beforeCapture = fake.captures
expectDefense(request(a, member, "PublishDefense", 3, 1), "pending", 0)
equal(fake.captures, beforeCapture, "pending membership cannot capture")
print("crew defenders: two-server publication, fencing, and remote checks passed")

-- Run the Crew LocalScript and its Webtoon styling at both layout breakpoints.
local function checkPanel(width: number, height: number)
	local viewport = roblox.Vector2.new(width, height)
	local nodes: { any } = {}
	local function absoluteSize(node: any): Vector2
		if not node.Size then
			return viewport
		end
		local parentSize = if node.Parent then absoluteSize(node.Parent) else viewport
		local size = node.Size
		local limit = if node.UISizeConstraint then node.UISizeConstraint.MaxSize else viewport
		return roblox.Vector2.new(
			math.min(limit.X, parentSize.X * size.X.Scale + size.X.Offset),
			math.min(limit.Y, parentSize.Y * size.Y.Scale + size.Y.Offset)
		)
	end
	local function newGui(class: string): any
		local node: any = {
			ClassName = class,
			Name = class,
			Visible = true,
			Activated = signal(),
			IsA = function(_, expected)
				return expected == class
			end,
			GetChildren = function(self)
				local children = {}
				for _, child in nodes do
					if child.Parent == self then
						table.insert(children, child)
					end
				end
				return children
			end,
			FindFirstChildOfClass = function(self, expected)
				for _, child in self:GetChildren() do
					if child:IsA(expected) then
						return child
					end
				end
				return nil
			end,
			GetPropertyChangedSignal = function()
				return signal()
			end,
			SetAttribute = function() end,
			Destroy = function(self)
				self.Parent = nil
			end,
		}
		setmetatable(node, {
			__index = function(self, property)
				return if property == "AbsoluteSize" then absoluteSize(self) else nil
			end,
			__newindex = instanceMetatable.__newindex,
		})
		table.insert(nodes, node)
		return node
	end
	local playerGui = newGui("PlayerGui")
	local localPlayer = {
		UserId = owner.UserId,
		WaitForChild = function(_, name)
			equal(name, "PlayerGui", "Crew UI parent")
			return playerGui
		end,
	}
	local onOpen
	local router = {
		backdrop = function(gui)
			local shade = newGui("TextButton")
			shade.Size = roblox.UDim2.fromScale(1, 1)
			shade.Parent = gui
			return shade
		end,
		hide = function(shade)
			shade.Visible = false
		end,
		register = function(name, panel)
			equal(name, "Crews", "Crew panel route")
			onOpen = panel.onOpen
		end,
	}
	local reply: any = copy(ready)
	local calls: { any } = {}
	local duringRequest: (() -> ())? = nil
	local remote = {
		IsA = function(_, class)
			return class == "RemoteFunction"
		end,
		InvokeServer = function(_, ...: any)
			table.insert(calls, table.pack(...))
			if duringRequest then
				duringRequest()
			end
			return copy(reply)
		end,
	}
	local remoteFolder = {
		WaitForChild = function(_, name)
			equal(name, "CrewAction", "publish uses existing remote")
			return remote
		end,
	}
	local uiReplicated = {
		Shared = replicated.Shared,
		WaitForChild = function(_, name)
			equal(name, "Remotes", "Crew remote folder")
			return remoteFolder
		end,
	}
	local shared = replicated.Shared
	local uiModules: { [any]: any } = {
		[shared.PanelRouter] = router,
		[shared.Viewport] = {},
	}
	local function loadUI(target: any): any
		if uiModules[target] == nil then
			uiModules[target] = runSource(target.path, {
				script = target,
				require = loadUI,
				game = {
					GetService = function(_, name)
						return if name == "ReplicatedStorage"
							then uiReplicated
							elseif name == "Players" then { LocalPlayer = localPlayer }
							else {}
					end,
				},
				Instance = { new = newGui },
				Vector2 = roblox.Vector2,
				UDim = roblox.UDim,
				UDim2 = roblox.UDim2,
				Color3 = roblox.Color3,
				Font = roblox.Font,
				Enum = roblox.Enum,
				task = { spawn = spawn },
			})
		end
		return uiModules[target]
	end
	loadUI({ path = "src/StarterPlayer/StarterPlayerScripts/CrewUI.client.luau" })
	assert(onOpen, "Crew UI registered its open callback")()
	local panel = playerGui.CrewUI.TextButton.CrewBoard
	local content = panel.CrewContent
	local defensePane = content.Defender
	local readiness
	for _, child in defensePane:GetChildren() do
		if child.Name == "Readiness" then
			readiness = child
		end
	end
	assert(readiness, "readiness label is mounted")
	local publish = defensePane["Publish Defender"]
	local function state(expected: string, enabled: boolean)
		assert(defensePane.Visible and publish.Visible)
		equal(readiness.Text, expected, "Crew UI readiness copy")
		equal(publish.Interactable, enabled, "publish enabled")
		assert(not readiness.Text:find("[^\x20-\x7E]"), "readiness copy must be ASCII")
		assert(readiness.TextWrapped and readiness.TextTruncate == roblox.Enum.TextTruncate.None)
		local labelSize = readiness.AbsoluteSize
		local textWidth = #readiness.Text * readiness.TextSize
		assert(math.ceil(textWidth / labelSize.X) * readiness.TextSize <= labelSize.Y, "readiness has room to wrap")
	end
	local summary = ready.defense
	local heroes = if summary.unitCount == 1 then "hero" else "heroes"
	state(`Defender ready: {summary.unitCount} {heroes}, week {summary.weekId}, preview power {summary.power}`, true)
	equal(publish.Text, "Publish Defender", "publish copy")
	assert(publish.AbsoluteSize.Y >= 44 and publish.AbsoluteSize.X >= 44, "minimum touch target")
	assert(readiness.Position.Y.Offset + readiness.AbsoluteSize.Y <= publish.Position.Y.Offset, "button below text")
	assert(publish.Position.Y.Offset + publish.AbsoluteSize.Y <= defensePane.AbsoluteSize.Y)
	assert(defensePane.Position.Y.Offset >= content.Details.AbsoluteSize.Y, "defender pane below membership details")
	assert(defensePane.AbsoluteSize.X <= content.AbsoluteSize.X, "defender pane fits within scroller")
	local rosterPane = content.Members
	if width == 390 then
		assert(content.AbsoluteSize.X < 644 and rosterPane.Position.X.Offset == 0)
		assert(rosterPane.Position.Y.Offset >= defensePane.Position.Y.Offset + defensePane.AbsoluteSize.Y)
	else
		assert(content.AbsoluteSize.X >= 644 and rosterPane.Position.Y.Offset == 0)
		assert(
			rosterPane.Position.X.Offset + rosterPane.Position.X.Scale * content.AbsoluteSize.X
				>= defensePane.AbsoluteSize.X
		)
	end
	for _, node in nodes do
		if node.Text then
			assert(not node.Text:find("[^\x20-\x7E]"), "Crew UI copy must be ASCII in controlled fixtures")
		end
	end

	reply.defense = { state = "unavailable", revision = 9 }
	panel.Refresh.Activated.fire()
	same(calls[#calls], table.pack("Sync"), "refresh resyncs")
	state("Defender info unavailable. Refresh to try again.", false)
	local previousCalls = #calls
	publish.Activated.fire()
	equal(#calls, previousCalls, "unavailable cannot publish")

	reply.defense = { state = "pending", revision = 0 }
	panel.Refresh.Activated.fire()
	state("Checking your defender...", false)

	reply.defense = { state = "needs-publish", revision = 10 }
	panel.Refresh.Activated.fire()
	state("No defender published for this week.", true)
	duringRequest = function()
		state("Checking your defender...", false)
		publish.Activated.fire()
	end
	publish.Activated.fire()
	same(
		calls[#calls],
		table.pack("PublishDefense", ready.snapshot.generation, 10),
		"publish sends exactly two revisions"
	)
	state("No defender published for this week.", true)

	reply = { ok = false, defense = { state = "unavailable", revision = 0 } }
	duringRequest = nil
	panel.Refresh.Activated.fire()
	assert(defensePane.Visible and not publish.Visible, "failed Crew read still shows defender status")
	equal(readiness.Text, "Defender info unavailable. Refresh to try again.", "failed read copy")
end

checkPanel(390, 844)
checkPanel(1280, 720)
print("crew defenders: phone and desktop readiness UI checks passed")
