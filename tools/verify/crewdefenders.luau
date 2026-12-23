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
