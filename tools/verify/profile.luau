--!strict

-- Profile schema verifier (`lune run tools/verify/profile.luau`).
--
-- Loads the real ProfileSchema and checks how `migrate` treats top-level keys:
--   * every key of `Profile` is produced by createDefault and by migrate (or is listed as nil by default);
--   * a key this build does not know is carried through a load and a clone unchanged, as a copy, so an
--     older server does not erase a newer build's save key;
--   * known keys are never carried raw: junk in them is still sanitized, including the nil-by-default ones;
--   * the carry is bounded and stable, and the version rule is unchanged.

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

ReplicatedStorage.FindFirstChild = function(self: any, name: string): any
	return rawget(self, name)
end
ReplicatedStorage.WaitForChild = ReplicatedStorage.FindFirstChild

local ServerStorage = Instance.new("ServerStorage")
local Players = { PlayerAdded = signal(), PlayerRemoving = signal() }
function Players.GetPlayers(): { any }
	return {}
end

-- The currency services and the arena, as the bridges the real ones publish.
local granted = { coins = 0, gems = 0, edicts = 0, spiritIron = 0 }
local fights: { { player: any, stage: any, name: any, enemies: any } } = {}
local nextOutcome: any = "defeat"
local nextDamage: any = 0
local duringFight: (() -> ())? = nil
do
	local arena = child("Folder", "ArenaBattleBridge", ServerStorage)
	local run = child("BindableFunction", "RunStoryline", arena)
	run.OnInvoke = function(player: any, stage: any, name: any, enemies: any): (any, number, any)
		table.insert(fights, { player = player, stage = stage, name = name, enemies = enemies })
		if duringFight then
			duringFight()
		end
		return nextOutcome, 7, nextDamage
	end
	local economy = child("Folder", "StoryEconomyBridge", ServerStorage)
	child("BindableFunction", "GrantCoins", economy).OnInvoke = function(_, amount: number): boolean
		granted.coins += amount
		return true
	end
	child("BindableFunction", "GrantGems", economy).OnInvoke = function(_, amount: number): boolean
		granted.gems += amount
		return true
	end
	local summoning = child("Folder", "SummoningBridge", ServerStorage)
	child("BindableEvent", "GrantEdicts", summoning).Event:Connect(function(_, amount: number)
		granted.edicts += amount
	end)
end

local services = { ReplicatedStorage = ReplicatedStorage, ServerStorage = ServerStorage, Players = Players }
local game = {
	GetService = function(_, name: string): any
		return services[name] or {}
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

-- Stand-ins for the server modules the Raid script calls into; everything else is the real source.
local reports: { { player: any, board: string, score: number } } = {}
local profiles: { [any]: any } = {}
local sectionWriters: { [string]: (any, any) -> () } = {}
local released: { string } = {}
local overrides: { [string]: any } = {
	["src/ServerScriptService/Gear/GearService.luau"] = {
		grantSpiritIron = function(_, amount: number): boolean
			granted.spiritIron += amount
			return true
		end,
	},
	["src/ServerScriptService/Leaderboards/LeaderboardScores.luau"] = {
		report = function(player: any, boardId: string, score: number)
			table.insert(reports, { player = player, board = boardId, score = score })
		end,
	},
	["src/ServerScriptService/Persistence/PlayerData.luau"] = {
		registerSection = function(name: string, writer: (any, any) -> ())
			sectionWriters[name] = writer
		end,
		waitForProfile = function(player: any): any
			return profiles[player]
		end,
		releaseSection = function(_, name: string)
			table.insert(released, name)
		end,
	},
}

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
						callback(...)
					end,
				},
				warn = function(...: any)
					table.insert(failures, "warn: " .. table.concat({ ... }, " "))
				end,
			},
		})()
	end
	return loaded[path]
end

local Schema = load(ServerScriptService.Persistence.ProfileSchema)

local defaults = Schema.createDefault()

-- The type, the defaults and the migrated profile agree on the key set.
do
	local source = fs.readFile("src/ServerScriptService/Persistence/ProfileSchema.luau")
	local body = string.match(source, "export type Profile = {\n(.-)\n}")
	check(body ~= nil, "the Profile type was not found")
	local typed: { [string]: boolean } = {}
	local optional: { [string]: boolean } = {}
	for line in string.gmatch(body or "", "[^\n]+") do
		local key, kind = string.match(line, "^\t(%a%w*): (.+),$")
		if key then
			typed[key] = true
			if string.sub(kind, -1) == "?" then
				optional[key] = true
			end
		end
	end
	local migrated = Schema.migrate({})
	local count = 0
	for key in typed do
		count += 1
		if optional[key] then
			check((defaults :: any)[key] == nil, `optional key {key} has a default`)
			local listed = string.match(source, "local NIL_BY_DEFAULT[^\n]*") or ""
			check(
				string.find(listed, `{key} = true`, 1, true) ~= nil,
				`optional key {key} is not listed in NIL_BY_DEFAULT (it would be carried raw)`
			)
		else
			check((defaults :: any)[key] ~= nil, `createDefault has no {key}`)
			check((migrated :: any)[key] ~= nil, `migrate has no {key}`)
		end
	end
	check(count >= 30, `only {count} Profile keys were read`)
	for key in defaults :: any do
		check(typed[key], `createDefault key {key} is not in the Profile type`)
	end
	for key in migrated :: any do
		check(typed[key], `migrate of an empty save has the extra key {key}`)
	end
end

-- An unknown key survives a load, a clone and a second load.
do
	local stored = Schema.createDefault() :: any
	stored.coins = 777
	stored.futureMode = { weekId = 12, damage = 5000, nested = { list = { 1, 2, 3 }, flag = true } }
	stored.futureFlag = true
	stored.futureCount = 42
	stored.futureText = "kept"
	local profile, writable = Schema.migrate(stored)
	equal(writable, true, "a same-version save with unknown keys is writable")
	equal(profile.coins, 777, "known data beside unknown keys")
	equal(profile.futureFlag, true, "an unknown boolean")
	equal(profile.futureCount, 42, "an unknown number")
	equal(profile.futureText, "kept", "an unknown string")
	check(type(profile.futureMode) == "table", "an unknown table was dropped")
	check(profile.futureMode ~= stored.futureMode, "an unknown table is shared with the stored value")
	check(profile.futureMode.nested ~= stored.futureMode.nested, "an unknown nested table is shared")
	equal(profile.futureMode.damage, 5000, "an unknown table's field")
	equal(profile.futureMode.nested.list[3], 3, "an unknown nested list")
	equal(profile.futureMode.nested.flag, true, "an unknown nested flag")
	local copy = Schema.clone(profile)
	equal(copy.futureMode.damage, 5000, "clone drops an unknown key")
	check(copy.futureMode ~= profile.futureMode, "clone shares an unknown table")
	local again = Schema.migrate(copy)
	equal(again.futureMode.nested.list[2], 2, "an unknown key after a second load")
	equal(again.futureText, "kept", "an unknown string after a second load")
	equal(again.version, Schema.VERSION, "the version after carrying keys")
end

-- Known keys are sanitized, never carried raw.
do
	local junk: any = { futureMode = { a = 1 } }
	for key in defaults :: any do
		junk[key] = "junk"
	end
	junk.heroes = "junk"
	local profile = Schema.migrate(junk) :: any
	for key in defaults :: any do
		check(profile[key] ~= "junk", `known key {key} was carried raw`)
	end
	equal(profile.heroes, nil, "a junk `heroes` was carried raw")
	equal(profile.futureMode.a, 1, "an unknown key beside junk")
	local numbered = Schema.migrate({ [1] = "x", [2] = "y", coins = 5 }) :: any
	equal(numbered[1], nil, "a numeric key was carried")
	equal(numbered.coins, 5, "coins beside numeric keys")
	for _, bad in { false, 7, "save" } :: { any } do
		local fresh = Schema.migrate(bad)
		equal(fresh.coins, defaults.coins, "a non-table save is not the defaults")
	end
	equal(Schema.migrate(nil).coins, defaults.coins, "a missing save is not the defaults")
end

-- The carry is bounded and keeps the same keys every time.
do
	local MAX = Schema.MAX_CARRIED_KEYS
	check(MAX >= 8 and MAX <= 64, "MAX_CARRIED_KEYS")
	local many: any = {}
	for index = 1, MAX + 20 do
		many[string.format("zz%03d", index)] = index
	end
	local function carried(profile: any): { string }
		local keys = {}
		for key in profile do
			if string.sub(key, 1, 2) == "zz" then
				table.insert(keys, key)
			end
		end
		table.sort(keys)
		return keys
	end
	local first = carried(Schema.migrate(many))
	equal(#first, MAX, "carried keys at the cap")
	equal(first[1], "zz001", "the first carried key")
	equal(first[MAX], string.format("zz%03d", MAX), "the last carried key")
	local second = carried(Schema.migrate(Schema.migrate(many)))
	equal(table.concat(second, ","), table.concat(first, ","), "the carried keys changed on a second load")
end

-- The version rule is unchanged: a newer version loads read-only, and still carries its keys.
do
	local newer = Schema.createDefault() :: any
	newer.version = Schema.VERSION + 1
	newer.futureMode = { a = 1 }
	local profile, writable = Schema.migrate(newer)
	equal(writable, false, "a newer version is writable")
	equal((profile :: any).futureMode.a, 1, "a newer version's unknown key")
	local _, same = Schema.migrate(Schema.createDefault())
	equal(same, true, "the current version is not writable")
	local store = fs.readFile("src/ServerScriptService/Persistence/ProfileStore.luau")
	check(
		string.find(store, "stored.version > ProfileSchema.VERSION", 1, true) ~= nil,
		"the store's version guard is gone"
	)
end

-- Shop Spirit Stones (which nothing can spend) are repaid as Edicts, once.
do
	local base = Schema.migrate({}).summoning.edicts
	local function edictsAfter(purchased: any, refunded: any): (number, any)
		local profile = Schema.migrate({ spiritStonesPurchased = purchased, spiritStonesRefunded = refunded })
		return profile.summoning.edicts - base, profile
	end
	local cases = {
		{ 0, nil, 0 },
		{ 50, nil, 1 },
		{ 450, nil, 10 },
		{ 500, nil, 11 },
		{ 950, nil, 21 },
		{ 49, nil, 0 },
		{ 500, 500, 0 },
		{ 500, 450, 1 },
		{ 500, 9999, 0 },
		{ 500, "x", 11 },
		{ "x", nil, 0 },
		{ -50, nil, 0 },
	}
	for _, case in cases :: { any } do
		local gained, profile = edictsAfter(case[1], case[2])
		local what = `stones {tostring(case[1])} refunded {tostring(case[2])}`
		equal(gained, case[3], `{what}: Edicts repaid`)
		equal(profile.spiritStonesRefunded, profile.spiritStonesPurchased, `{what}: marked repaid`)
		-- Loading the saved result again repays nothing more.
		local again = Schema.migrate(Schema.clone(profile))
		equal(again.summoning.edicts, profile.summoning.edicts, `{what}: a second load repays nothing`)
	end
	-- Edicts earned while away are settled before the repayment lifts the stack past the accrual cap.
	do
		local before = clock
		clock = 1800000000
		local away = { edicts = 0, accrualAt = clock - 6000 }
		local repaid = Schema.migrate({ summoning = away, spiritStonesPurchased = 45000 })
		clock = before
		equal(repaid.summoning.edicts, 10 + 1000, "away Edicts are kept with the repayment")
	end
	local _, rich = edictsAfter(1e15, nil)
	check(rich.summoning.edicts <= 1e6, "repaid Edicts stay under the Edict ceiling")
end

-- Starter Recruit Draft: brand-new saves are pending, existing players are skipped, rejoin preserves choices.
do
	local fresh = Schema.migrate({})
	equal(fresh.starterDraft.status, "pending", "new profile gets pending starterDraft")
	equal(fresh.starterDraft.rerollsUsed, 0, "new profile starts with 0 rerollsUsed")

	-- Old players (cleared Stage 1, finished onboarding, or already summoned) are not forced into it.
	equal(
		Schema.migrate({ stages = { highestCleared = 1 } }).starterDraft.status,
		"skipped",
		"old stage-1 player skipped"
	)
	equal(Schema.migrate({ onboardingStep = 999 }).starterDraft.status, "skipped", "old onboarding-done player skipped")
	equal(Schema.migrate({ summoning = { totalPulls = 1 } }).starterDraft.status, "skipped", "old summoner skipped")

	-- Rejoin preserves pending candidate, banked alternate and reroll count.
	local inProgress = Schema.createDefault()
	inProgress.starterDraft = {
		status = "pending",
		current = "song_yuan",
		banked = "mei_lan",
		rerollsUsed = 3,
		claimedHeroId = "",
	}
	local rejoined = Schema.migrate(Schema.clone(inProgress))
	equal(rejoined.starterDraft.status, "pending", "rejoin preserves pending status")
	equal(rejoined.starterDraft.current, "song_yuan", "rejoin preserves current candidate")
	equal(rejoined.starterDraft.banked, "mei_lan", "rejoin preserves banked alternate")
	equal(rejoined.starterDraft.rerollsUsed, 3, "rejoin preserves rerollsUsed")

	-- Claimed state is terminal and clears candidate slots.
	local claimed = Schema.migrate({
		starterDraft = {
			status = "claimed",
			current = "song_yuan",
			banked = "mei_lan",
			rerollsUsed = 2,
			claimedHeroId = "mei_lan",
		},
	})
	equal(claimed.starterDraft.status, "claimed", "claimed status preserved")
	equal(claimed.starterDraft.claimedHeroId, "mei_lan", "claimedHeroId preserved")
	equal(claimed.starterDraft.current, "", "claimed clears current")
	equal(claimed.starterDraft.banked, "", "claimed clears banked")

	-- Tampered candidate ids (starter hero / mythic / unknown) and out-of-range rerolls are sanitized.
	local tampered = Schema.migrate({
		starterDraft = {
			status = "pending",
			current = "lin_mei", -- starter hero, ineligible
			banked = "hua_xian", -- mythic, ineligible
			rerollsUsed = -99,
			claimedHeroId = "mei_lan",
		},
	})
	equal(tampered.starterDraft.current, "", "starter hero cleared from current")
	equal(tampered.starterDraft.banked, "", "ineligible mythic cleared from banked")
	equal(tampered.starterDraft.rerollsUsed, 0, "negative rerollsUsed clamped to 0")
	equal(tampered.starterDraft.claimedHeroId, "", "pending clears claimedHeroId")

	-- Returning player who saved during the prologue (before clearing stage 1) before starterDraft existed
	-- is still treated as an existing player and skipped.
	local prologueSave = Schema.migrate({
		version = 1,
		lastSeen = 1700000000,
		stages = { highestCleared = 0 },
		onboardingStep = 0,
	})
	equal(prologueSave.starterDraft.status, "skipped", "pre-draft prologue save skips starter draft")
end

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`profile: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`profile: unknown save keys are carried (up to {Schema.MAX_CARRIED_KEYS}), {checks} checks`)
print("profile: OK")
