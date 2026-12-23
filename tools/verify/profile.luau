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

-- Limited pity remains independent of the standard save and survives migration and cloning.
do
	local old = Schema.migrate({ summoning = { edicts = 7, pity = 17, totalPulls = 24 } })
	equal(old.limitedSummoning, nil, "old saves have no limited progress")
	equal(old.summoning.edicts, 7, "old Edicts are unchanged")
	equal(old.summoning.pity, 17, "old standard pity is unchanged")
	equal(Schema.createDefault().limitedSummoning, nil, "new saves start without a limited ledger")
	local limited = Schema.migrate({
		summoning = old.summoning,
		limitedSummoning = { pity = 28, totalPulls = 59 },
	})
	local roundTrip = Schema.migrate(Schema.clone(limited))
	equal(roundTrip.limitedSummoning.pity, 28, "limited pity carries forward")
	equal(roundTrip.limitedSummoning.totalPulls, 59, "limited history survives save and load")
	equal(roundTrip.summoning.pity, 17, "limited pity does not overwrite standard pity")
	equal(roundTrip.summoning.totalPulls, 24, "limited pulls do not consume standard first-multi eligibility")
	local malformed = Schema.migrate({ limitedSummoning = { pity = 100, totalPulls = -1 } })
	equal(malformed.limitedSummoning.pity, 29, "limited pity stays below threshold")
	equal(malformed.limitedSummoning.totalPulls, 0, "negative limited history is clamped")
end

-- Manhwa Worlds campaign: optional sanitized key defaulting to unstarted, preserving legacy storyline.
do
	local legacySave = Schema.migrate({
		storyline = { highestStage = 12, hardStage = 3, seenEpisodes = { ep1 = true } },
	})
	equal(legacySave.storyline.highestStage, 12, "towerCampaign migration preserves legacy highestStage")
	equal(legacySave.storyline.hardStage, 3, "towerCampaign migration preserves legacy hardStage")
	equal(next(legacySave.towerCampaign.clearedStages), nil, "old save defaults towerCampaign clearedStages to empty")
	equal(
		next(legacySave.towerCampaign.awakeningMaterials),
		nil,
		"old save defaults towerCampaign awakeningMaterials to empty"
	)

	local progressed = Schema.migrate({
		storyline = { highestStage = 12, hardStage = 3, seenEpisodes = { ep1 = true } },
		towerCampaign = {
			clearedStages = {
				world_boxer_1 = true,
				world_boxer_2 = true,
				world_boxer_3 = true,
				world_boxer_4 = true,
				world_boxer_5 = true,
				world_boxer_6 = true,
				world_lookism_1 = true,
				unknown_stage = true,
			},
			awakeningMaterials = { boxer_tape = 4, fake_mat = 99, lookism_emblem = -3 },
		},
	})
	local roundTrip = Schema.migrate(Schema.clone(progressed))
	equal(roundTrip.towerCampaign.clearedStages.world_boxer_1, true, "towerCampaign W1 Act 1 survives round trip")
	equal(roundTrip.towerCampaign.clearedStages.world_boxer_6, true, "towerCampaign W1 Act 6 survives round trip")
	equal(roundTrip.towerCampaign.clearedStages.world_lookism_1, true, "towerCampaign W2 Act 1 survives round trip")
	equal(roundTrip.towerCampaign.clearedStages.unknown_stage, nil, "unknown towerCampaign stage is stripped")
	equal(roundTrip.towerCampaign.awakeningMaterials.boxer_tape, 4, "valid awakening material survives round trip")
	equal(roundTrip.towerCampaign.awakeningMaterials.fake_mat, nil, "unknown awakening material is stripped")
	equal(roundTrip.towerCampaign.awakeningMaterials.lookism_emblem, nil, "negative awakening material is stripped")
	equal(roundTrip.storyline.highestStage, 12, "towerCampaign progress does not touch legacy storyline")

	-- Non-sequential clears are sanitized away.
	local malformed = Schema.migrate({
		towerCampaign = {
			clearedStages = { world_boxer_1 = true, world_boxer_3 = true },
			awakeningMaterials = { boxer_tape = 9e9 },
		},
	})
	equal(malformed.towerCampaign.clearedStages.world_boxer_1, true, "sequential W1 Act 1 kept")
	equal(malformed.towerCampaign.clearedStages.world_boxer_3, nil, "skipped W1 Act 3 stripped")
	equal(malformed.towerCampaign.awakeningMaterials.boxer_tape, 1e6, "awakening material clamped to ceiling")

	local oldMaterials = {
		boxer_tape = 8,
		eleceed_spark = 3,
		tbate_aether_shard = 2.9,
		tbate_aether = 6,
		orv_fable_page = 5,
		orv_fable = 999998,
		solo_shadow_essence = 9,
		sololeveling_essence = -1,
		unordinary_crystal = 0 / 0,
		unknown_material = 40,
	}
	local migrated = Schema.migrate({ towerCampaign = { awakeningMaterials = oldMaterials } })
	local resaved = Schema.migrate(Schema.clone(migrated))
	local expected = {
		boxer_tape = 8,
		eleceed_core = 3,
		tbate_aether = 8,
		orv_fable = 1e6,
		sololeveling_essence = 9,
	}
	for id, count in expected do
		equal(migrated.towerCampaign.awakeningMaterials[id], count, `migrate material {id}`)
		equal(resaved.towerCampaign.awakeningMaterials[id], count, `save and reload material {id} once`)
	end
	for id, count in resaved.towerCampaign.awakeningMaterials do
		equal(count, expected[id], `save only expected canonical material {id}`)
	end
	equal(oldMaterials.eleceed_spark, 3, "material migration does not modify the input")
end

-- Campaign scores are an optional-on-disk top-level key, separate from clear flags and materials.
do
	local towerCampaign = {
		clearedStages = { world_boxer_1 = true, world_boxer_2 = true, world_boxer_4 = true },
		awakeningMaterials = { boxer_tape = 5 },
	}
	local legacy = Schema.migrate({ towerCampaign = towerCampaign })
	equal(next(legacy.towerCampaignBestStars), nil, "old campaign has no recorded attempt scores")
	equal(next(legacy.towerCampaignDifficultyStars.hard), nil, "old campaign has no Hard scores")
	equal(next(legacy.towerCampaignDifficultyStars.nightmare), nil, "old campaign has no Nightmare scores")
	equal(next(legacy.towerCampaignDifficulties.hard), nil, "old campaign defaults to no Hard clears")
	equal(next(legacy.towerCampaignDifficulties.nightmare), nil, "old campaign defaults to no Nightmare clears")
	equal(legacy.towerCampaign.clearedStages.world_boxer_1, true, "old campaign clear is kept")
	local stored = {
		towerCampaign = towerCampaign,
		towerCampaignBestStars = { world_boxer_1 = 3, world_boxer_2 = 2, world_boxer_4 = 3, unknown = 3 },
		towerCampaignDifficultyStars = {
			hard = { world_boxer_1 = 2, world_boxer_2 = "3", world_boxer_4 = 3, unknown = 3 },
			nightmare = { world_boxer_1 = 1, world_boxer_2 = 3, world_boxer_4 = 3, unknown = 3 },
			normal = { world_boxer_1 = 1 },
		},
	}
	local migrated = Schema.migrate(stored)
	local reloaded = Schema.migrate(Schema.clone(migrated))
	equal(reloaded.towerCampaignBestStars.world_boxer_1, 3, "best Act 1 score survives save and reload")
	equal(reloaded.towerCampaignBestStars.world_boxer_2, 2, "best Act 2 score survives save and reload")
	equal(reloaded.towerCampaignBestStars.world_boxer_4, nil, "an orphaned score cannot survive migration")
	equal(reloaded.towerCampaignBestStars.unknown, nil, "an unknown act cannot have a score")
	equal(reloaded.towerCampaign.awakeningMaterials.boxer_tape, 5, "materials are kept beside the scores")
	local difficultyStars = reloaded.towerCampaignDifficultyStars
	equal(difficultyStars.hard.world_boxer_1, 2, "valid Hard score survives save and reload")
	equal(difficultyStars.nightmare.world_boxer_1, 1, "valid Nightmare score survives save and reload")
	equal(next(reloaded.towerCampaignDifficulties.hard), nil, "old Hard scores do not migrate to progress")
	equal(next(reloaded.towerCampaignDifficulties.nightmare), nil, "old Nightmare scores do not migrate to progress")
	equal(difficultyStars.hard.world_boxer_2, nil, "string Hard score is rejected")
	equal(difficultyStars.nightmare.world_boxer_2, nil, "Nightmare cannot survive without valid Hard")
	equal(difficultyStars.hard.world_boxer_4, nil, "Hard cannot survive without an actual Normal clear")
	equal(difficultyStars.nightmare.world_boxer_4, nil, "Nightmare cannot skip earlier difficulties")
	equal(difficultyStars.hard.unknown, nil, "unrecognized stages are discarded")
	equal((difficultyStars :: any).normal, nil, "unknown difficulty buckets are discarded")
	for _, invalid in { false, "3", 0, 2.5, 4, 0 / 0, math.huge } do
		local clean = Schema.migrate({
			towerCampaign = towerCampaign,
			towerCampaignBestStars = { world_boxer_1 = invalid },
			towerCampaignDifficultyStars = {
				hard = { world_boxer_1 = invalid, world_boxer_2 = 2 },
				nightmare = { world_boxer_1 = 3, world_boxer_2 = invalid },
			},
		})
		equal(clean.towerCampaignBestStars.world_boxer_1, nil, `invalid score {tostring(invalid)} is dropped`)
		equal(clean.towerCampaignDifficultyStars.hard.world_boxer_1, nil, "invalid Hard scores are discarded")
		equal(clean.towerCampaignDifficultyStars.nightmare.world_boxer_2, nil, "invalid Nightmare scores are discarded")
	end
end

do
	local clears = {}
	local worlds = { "world_boxer", "world_lookism", "world_unordinary" }
	for _, worldId in worlds do
		for act = 1, 6 do
			clears[`{worldId}_{act}`] = true
		end
	end
	clears.world_eleceed_6 = true -- This orphaned Normal clear is discarded before validating tiers.
	local towerCampaign = { clearedStages = clears }
	local reloaded = Schema.migrate(Schema.clone(Schema.migrate({
		coins = 1234,
		towerCampaign = towerCampaign,
		towerCampaignDifficulties = {
			hard = { world_boxer = 6, world_lookism = 3, world_eleceed = 6, unknown = 6 },
			nightmare = { world_boxer = 4, world_lookism = 1, world_unordinary = 1, unknown = 1 },
		},
		towerCampaignDifficultyStars = { nightmare = { world_boxer_4 = 3 } },
	})))
	local progress = reloaded.towerCampaignDifficulties
	equal(progress.hard.world_boxer, 6, "full Hard playhead survives round-trip")
	equal(progress.hard.world_lookism, 3, "partial Hard playhead survives round-trip")
	equal(progress.nightmare.world_boxer, 4, "Nightmare playhead survives round-trip")
	equal(
		reloaded.towerCampaignDifficultyStars.nightmare.world_boxer_4,
		3,
		"a cleared Nightmare act retains its score when there is no corresponding Hard score"
	)
	equal(progress.hard.world_eleceed, nil, "Hard needs the sanitized Normal Act 6 clear")
	equal(progress.nightmare.world_lookism, nil, "Nightmare needs a complete Hard playhead")
	equal(progress.nightmare.world_unordinary, nil, "Nightmare needs a Hard playhead")
	equal(progress.hard.unknown, nil, "unknown Hard world is discarded")
	equal(progress.nightmare.unknown, nil, "unknown Nightmare world is discarded")
	equal(reloaded.coins, 1234, "tier migration grants no Coins")
	for _, invalid in { false, "6", 0, -1, 7, 4.5, math.huge, -math.huge, 0 / 0 } do
		local migrated = Schema.migrate({
			towerCampaign = towerCampaign,
			towerCampaignDifficulties = {
				hard = { world_boxer = invalid, world_lookism = 6 },
				nightmare = { world_boxer = 6, world_lookism = invalid },
			},
		})
		local tiers = migrated.towerCampaignDifficulties
		equal(tiers.hard.world_boxer, nil, `invalid Hard playhead {tostring(invalid)} is discarded`)
		equal(next(tiers.nightmare), nil, "invalid playheads cannot survive or unlock Nightmare")
	end
end

-- Retiring heroes from summon pools keeps old owned records and active lineup slots valid.
do
	local roster = load(ReplicatedStorage.HeroRoster)
	local saved = Schema.migrate({
		heroes = {
			heroes = {
				luo_jing = { level = 26, stars = 4, mastery = 2 },
				qiao_ren = { level = 30, stars = 4, mastery = 1 },
			},
			shards = { luo_jing = 7, qiao_ren = 12 },
			teams = { { "luo_jing", "qiao_ren" } },
		},
	})
	local lineup = assert(Schema.migrate(Schema.clone(saved)).heroes)
	for slot, id in { "luo_jing", "qiao_ren" } do
		local hero = assert(roster.getHero(id))
		equal(hero.availability, "legacy", `{id} resolves after loading an old save`)
		equal(lineup.heroes[id].level, if slot == 1 then 26 else 30, `{id} keeps level`)
		equal(lineup.heroes[id].mastery, if slot == 1 then 2 else 1, `{id} keeps technique mastery`)
		equal(lineup.shards[id], if slot == 1 then 7 else 12, `{id} keeps shards`)
		equal(lineup.teams[1][slot], id, `{id} keeps its lineup slot`)
	end
end

-- 6* S+ Awakening evolutions: optional sanitized key defaulting to empty, keeping only valid Awakening paths.
do
	local oldSave = Schema.migrate({ coins = 500 })
	equal(next(oldSave.awakenedHeroes), nil, "old save defaults awakenedHeroes to empty")
	local evolved = Schema.migrate({
		awakenedHeroes = {
			char_0003 = true,
			char_0100 = true,
			char_0300 = true,
			char_0400 = true,
			char_0500 = true,
			char_0600 = true,
			char_0001 = true,
			char_0002 = false,
			unknown_hero = true,
		},
	})
	local roundTrip = Schema.migrate(Schema.clone(evolved))
	equal(roundTrip.awakenedHeroes.char_0003, true, "valid awakened hero Goo Kim survives round trip")
	for _, id in { "char_0100", "char_0300", "char_0400", "char_0500" } do
		equal(roundTrip.awakenedHeroes[id], true, `new awakened hero {id} survives round trip`)
	end
	equal(roundTrip.awakenedHeroes.char_0600, true, "valid awakened hero Yu survives round trip")
	equal(roundTrip.awakenedHeroes.char_0001, nil, "hero without awakening path is stripped")
	equal(roundTrip.awakenedHeroes.char_0002, nil, "false awakening flag is stripped")
	equal(roundTrip.awakenedHeroes.unknown_hero, nil, "unknown hero id is stripped from awakenedHeroes")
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

local function fakeDatabase(initial: any): any
	local database: any = { value = initial, calls = 0, reads = 0 }
	function database:GetAsync(key: string)
		equal(key, "player_42", "archived profile key")
		self.reads += 1
		if self.beforeRead then
			self.beforeRead()
		end
		return Schema.clone(self.value)
	end
	function database:UpdateAsync(key: string, transform: (any) -> any)
		equal(key, "player_42", "profile key")
		self.calls += 1
		if self.beforeUpdate then
			self.beforeUpdate()
		end
		local result = transform(Schema.clone(self.value))
		if result ~= nil then
			self.value = Schema.clone(result)
			if self.afterCommit then
				self.afterCommit()
			end
		end
	end
	return database
end

local fakeJobs = 0
local function bootPersistence(database: any, studio: boolean?, archived: any?): any
	fakeJobs += 1
	local jobId = `fake-job-{fakeJobs}`
	local persistence = ServerScriptService.Persistence
	local modules: { [any]: any } = {}
	local players = { PlayerAdded = signal(), PlayerRemoving = signal(), GetPlayers = Players.GetPlayers }
	local close: () -> ()
	local elapsed = 0
	local pending: { [thread]: number } = {}
	local function resume(thread: thread, ...: any)
		local ok, delay = coroutine.resume(thread, ...)
		assert(ok, tostring(delay))
		if coroutine.status(thread) ~= "dead" then
			pending[thread] = elapsed + delay
		end
	end
	local function spawn(callback: (...any) -> (), ...: any)
		resume(coroutine.create(callback), ...)
	end
	local function waitFor(seconds: number?)
		coroutine.yield(seconds or 0.05)
	end
	local function advance(seconds: number)
		local deadline = elapsed + seconds
		while true do
			local nextThread: thread? = nil
			local nextTime = deadline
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
		elapsed = deadline
	end
	local services: { [string]: any } = {
		DataStoreService = {
			GetDataStore = function(_, name: string)
				if name == "MurimPlayerProfiles" then
					return archived or fakeDatabase(nil)
				end
				equal(name, "MurimPlayerProfiles_RiftV1", "active profile namespace")
				return database
			end,
		},
		ReplicatedStorage = ReplicatedStorage,
		Players = players,
		RunService = {
			IsStudio = function()
				return studio == true
			end,
		},
		ServerScriptService = {
			GetAttribute = function()
				return nil
			end,
		},
	}
	local warnings: { string } = {}
	local function requireModule(target: any): any
		if target.Parent ~= persistence then
			if target.Name == "AnalyticsHook" then
				return { record = function() end }
			end
			return load(target)
		end
		if target == persistence.ProfileSchema then
			return Schema
		end
		if modules[target] == nil then
			modules[target] = luau.load(fs.readFile(target.__path), {
				debugName = target.__path,
				environment = {
					script = target,
					require = requireModule,
					Instance = Instance,
					os = {
						time = fakeOs.time,
						clock = function()
							return elapsed
						end,
					},
					game = {
						JobId = jobId,
						GetService = function(_, name: string)
							return services[name]
						end,
						BindToClose = function(_, callback: () -> ())
							close = callback
						end,
					},
					task = {
						wait = waitFor,
						spawn = spawn,
						delay = function(seconds: number, callback: () -> ())
							spawn(function()
								waitFor(seconds)
								callback()
							end)
						end,
					},
					warn = function(message: string)
						table.insert(warnings, message)
					end,
				},
			})()
		end
		return modules[target]
	end
	return {
		store = requireModule(persistence.ProfileStore),
		memory = requireModule(persistence.PlayerDataMemoryStore),
		playerData = function()
			return requireModule(persistence.PlayerData)
		end,
		spawn = spawn,
		wait = waitFor,
		advance = advance,
		warnings = warnings,
		close = function(callback: () -> ())
			spawn(function()
				close()
				callback()
			end)
		end,
		join = function()
			local player = { UserId = 42, Parent = players }
			players.PlayerAdded.fire(player)
			return player
		end,
		leave = function(player: any)
			player.Parent = nil
			players.PlayerRemoving.fire(player)
		end,
	}
end

clock = 1800000000

do
	local db = fakeDatabase(nil)
	local archived = fakeDatabase(nil)
	local a = bootPersistence(db, false, archived).store
	local b = bootPersistence(db)
	local ok, raw, revision, readOnly = a.acquire(42, "a")
	check(ok and not readOnly, "a new profile acquires a write lock")
	equal(Schema.migrate(raw).starterDraft.status, "pending", "a new profile enters with its draft pending")
	equal(archived.reads, 1, "a first acquisition checks for archived purchase records")
	equal(archived.calls, 0, "a first acquisition does not write to the archive")
	equal(revision, 1, "first acquisition revision")
	equal(db.value.version, Schema.VERSION, "a new row has the current version")
	local blocked: boolean? = nil
	b.spawn(function()
		blocked = b.store.acquire(42, "b")
	end)
	b.advance(4)
	equal(blocked, false, "an active foreign lock blocks another server")
	equal(db.calls, 5, "one seed probe plus the normal acquisition and bounded foreign lock retries")
	equal(db.value._sessionLock.id, "a", "retries didn't steal the lock")

	local snapshot = Schema.createDefault()
	snapshot.coins = 123
	local saved, nextRevision = a.save(42, snapshot, "a", revision, true)
	check(saved, "server A saves and releases")
	equal(nextRevision, revision + 1, "final save bumps the revision")
	equal(db.value._sessionLock.id, nil, "final save clears the owner")
	local rejoined, newest, afterRelease = b.store.acquire(42, "b")
	check(rejoined, "rejoining server acquires the released profile")
	equal(newest.coins, 123, "rejoining server sees the final snapshot")
	equal(newest._sessionLock, nil, "the snapshot excludes lock metadata")
	equal(afterRelease, nextRevision + 1, "rejoin bumps the released revision")
end

do
	local db = fakeDatabase(nil)
	local old = {
		version = Schema.VERSION + 1,
		coins = 999,
		gems = 888,
		spiritStonesPurchased = 6000,
		spiritStonesCredited = 3500,
		spiritStonesRefunded = 4000,
		story = { prologueDone = true },
		tutorialDone = true,
		onboardingStep = 999,
		starterDraft = { status = "claimed", claimedHeroId = "mei_lan" },
		stages = { highestCleared = 42 },
		towerCampaign = { clearedStages = { world_boxer_1 = true } },
		towerCampaignBestStars = { world_boxer_1 = 3 },
		unknownProgress = { route = true },
	}
	local archived = fakeDatabase(old)
	local a = bootPersistence(db, false, archived).store
	local ok, raw, revision, readOnly = a.acquire(42, "first Rift session")
	check(ok and not readOnly, "an archived newer schema does not change active write eligibility")
	equal(raw.version, Schema.VERSION, "only the active schema version enters the new profile")
	equal(raw.coins, defaults.coins, "archived Coins do not transfer")
	equal(raw.gems, defaults.gems, "archived Gems do not transfer")
	equal(raw.stages.highestCleared, 0, "archived Arena progress does not transfer")
	equal(next(raw.towerCampaign.clearedStages), nil, "archived campaign progress does not transfer")
	equal(next(raw.towerCampaignBestStars), nil, "archived stars do not transfer")
	equal(raw.unknownProgress, nil, "unknown archive data does not transfer")
	equal(raw.spiritStonesPurchased, old.spiritStonesPurchased, "historic purchases transfer")
	equal(raw.spiritStonesCredited, old.spiritStonesCredited, "historic credits transfer")
	equal(raw.spiritStonesRefunded, old.spiritStonesRefunded, "historic refunds transfer")
	equal(raw.spiritStones, defaults.spiritStones, "the legacy currency balance does not transfer")
	local fresh = Schema.migrate(raw)
	equal(fresh.story.prologueDone, false, "the new prologue plays for a migrated player")
	equal(fresh.tutorialDone, false, "recruitment is available")
	equal(fresh.onboardingStep, 0, "onboarding begins at the first step")
	equal(fresh.starterDraft.status, "pending", "the Starter Draft is pending after migration")
	check(
		fresh.summoning.edicts > defaults.summoning.edicts,
		"the existing settlement repays only the owed purchase delta"
	)
	equal(fresh.spiritStonesRefunded, old.spiritStonesPurchased, "the settled profile marks the refund")
	check(a.releaseLock(42, "first Rift session", revision), "leaving before the first save releases the seed lock")

	local b = bootPersistence(db, false, archived).store
	local rejoined, stillFresh, nextRevision = b.acquire(42, "second Rift session")
	check(rejoined, "someone leaving during the new intro can rejoin")
	equal(Schema.migrate(stillFresh).starterDraft.status, "pending", "the stored seed is still fresh on rejoin")
	equal(archived.reads, 1, "existing active profiles bypass the archive")
	fresh.coins = fresh.coins + 42
	check(
		b.save(42, fresh, "second Rift session", nextRevision, true),
		"the settlement and active progress save together"
	)
	local loaded, saved = a.acquire(42, "third Rift session")
	check(loaded, "settled active profile loads normally")
	equal(saved.coins, fresh.coins, "Rift Coins survive rejoin")
	equal(Schema.migrate(saved).summoning.edicts, fresh.summoning.edicts, "the purchase delta is never carried twice")
	equal(archived.reads, 1, "settled profiles do not check the archive again")
	equal(archived.calls, 0, "archive remains read-only")
	equal(archived.value, old, "republishing the old build would see the original profile")
end

do
	local db = fakeDatabase(nil)
	local archived =
		fakeDatabase({ spiritStonesPurchased = 700, spiritStonesCredited = 700, spiritStonesRefunded = 700 })
	local a = bootPersistence(db, false, archived).store
	local b = bootPersistence(db, false, archived).store
	archived.beforeRead = function()
		archived.beforeRead = nil
		local acquired, raw, revision = b.acquire(42, "race winner")
		check(acquired, "a racing session can seed while another is reading the archive")
		local profile = Schema.migrate(raw)
		profile.coins = 765
		profile.story.prologueDone = true
		check(b.save(42, profile, "race winner", revision, true), "the racing session publishes active progress")
	end
	local acquired, raw = a.acquire(42, "race loser")
	check(acquired, "the other session may acquire after the winner releases")
	equal(raw.coins, 765, "a stale seed cannot overwrite the racing winner")
	equal(raw.story.prologueDone, true, "the racing winner's intro progress survives")
	equal(raw.spiritStonesPurchased, 700, "the racing seed cannot duplicate a purchase ledger")
	equal(archived.calls, 0, "neither racing session writes to the archive")
end

do
	local db = fakeDatabase(nil)
	local archived = fakeDatabase({ spiritStonesPurchased = 700 })
	archived.beforeRead = function()
		error("archive read temporarily failed")
	end
	local server = bootPersistence(db, false, archived)
	local acquired: boolean? = nil
	server.spawn(function()
		acquired = server.store.acquire(42, "no archive access")
	end)
	server.advance(4)
	equal(acquired, false, "an unreadable archive fails closed")
	equal(archived.reads, 3, "archive reads retry a bounded number of times")
	equal(db.value, nil, "archive failure leaves the active key untouched")
	archived.beforeRead = nil
	local retried, raw = server.store.acquire(42, "archive recovered")
	check(retried, "a later join can carry the restored purchase ledger")
	equal(raw.spiritStonesPurchased, 700, "recovery does not lose the purchase ledger")
end

do
	local active = fakeDatabase(nil)
	local archived = fakeDatabase({ spiritStonesPurchased = 700 })
	local server = bootPersistence(active, true, archived)
	local finished = false
	archived.beforeRead = function()
		server.wait(6)
	end
	server.spawn(function()
		local ok, raw, revision = server.store.acquire(42, "archive stalled in Studio")
		check(ok and raw == nil, "a stalled archive goes to Studio memory on the usual timeout")
		check(server.store.releaseLock(42, "archive stalled in Studio", revision), "the Studio fallback lock releases")
		finished = true
	end)
	server.advance(5.5)
	check(finished, "Studio does not wait indefinitely for the archive")
	server.advance(1)
	equal(active.value, nil, "a cancelled archival read cannot initialize a real profile")
	equal(archived.calls, 0, "timing out an archive read cannot modify the archive")
end

do
	local db = fakeDatabase({ coins = 91 })
	local a = bootPersistence(db)
	local data = a.playerData()
	local player = a.join()
	local originalLock = db.value._sessionLock
	equal(originalLock.expiresAt, clock + 180, "acquire starts a 180-second lease")
	data.waitForProfile(player).coins = 999
	clock += 180
	local b = bootPersistence(db).store
	local ok, raw, revision = b.acquire(42, "b")
	check(ok, "server B can take over on expiry")
	raw.coins = 222
	local saved = b.save(42, raw, "b", revision)
	check(saved, "server B saves after takeover")
	local stale, staleRevision, lostLock = a.store.save(42, raw, originalLock.id, originalLock.revision)
	check(not stale and lostLock, "server A's stale revision cannot save")
	equal(staleRevision, originalLock.revision, "fencing returns the expected revision")
	check(not a.store.releaseLock(42, originalLock.id, originalLock.revision), "stale release cannot clear B's lock")
	a.advance(60)
	check(string.find(a.warnings[1] or "", "lost profile lock", 1, true), "autosave warns on loss of ownership")
	local calls = db.calls
	a.leave(player)
	equal(db.calls, calls, "leaving after lock loss does not retry a save")
	equal(db.value.coins, 222, "server B retains its snapshot")
	equal(db.value._sessionLock.id, "b", "B retains ownership")
end

do
	local db = fakeDatabase({ coins = 67 })
	local server = bootPersistence(db)
	local data = server.playerData()
	db.beforeUpdate = function()
		error("DataStore request budget exhausted")
	end
	local player = server.join()
	server.advance(4)
	equal(data.waitForProfile(player).coins, defaults.coins, "load failure falls back to session defaults")
	local calls = db.calls
	db.beforeUpdate = nil
	server.leave(player)
	equal(db.calls, calls, "a failed load never attempts to save defaults")
	equal(db.value.coins, 67, "load failure retains stored data")
	equal(db.value._sessionLock, nil, "load failure did not acquire a lock")

	local retry = bootPersistence(db)
	local retryData = retry.playerData()
	local rejoined = retry.join()
	retryData.waitForProfile(rejoined).coins = 99
	local lock = db.value._sessionLock
	db.beforeUpdate = function()
		error("transient DataStore error")
	end
	retry.advance(64)
	equal(db.value._sessionLock.revision, lock.revision, "failed autosave leaves the revision unchanged")
	equal(db.value._sessionLock.id, lock.id, "failed autosave keeps ownership")
	db.beforeUpdate = nil
	retry.advance(60)
	equal(db.value.coins, 99, "later autosave retries cleanly")
	equal(db.value._sessionLock.revision, lock.revision + 1, "successful autosave advances the revision")
end

do
	local db = fakeDatabase({ coins = 65 })
	local server = bootPersistence(db)
	local data = server.playerData()
	local player = server.join()
	local profile = data.waitForProfile(player)
	local lock = db.value._sessionLock
	local calls = db.calls
	local committed: any
	db.afterCommit = function()
		db.afterCommit = nil
		committed = db.value
		error("DataStore response timed out after committing")
	end
	local save = server.store.save
	local ok, revision, lostLock
	server.store.save = function(...: any)
		ok, revision, lostLock = save(...)
		return ok, revision, lostLock
	end
	profile.coins = 85
	server.advance(62)
	equal(db.calls, calls + 2, "the unacknowledged autosave retries once")
	equal(db.value, committed, "the retry acknowledges the committed snapshot without rewriting it")
	equal(ok, true, "the retry reports success")
	equal(revision, lock.revision + 1, "the retry reports the committed revision")
	equal(lostLock, false, "the retry does not report lock loss")

	local stale, _, lost = save(42, profile, lock.id, lock.revision)
	check(not stale and lost, "a separate stale save cannot claim the committed revision")
	profile.coins = 95
	server.advance(60)
	equal(db.value.coins, 95, "PlayerData keeps saving after the late acknowledgment")
	equal(db.value._sessionLock.revision, lock.revision + 2, "the next autosave advances the committed revision")
end

do
	local db = fakeDatabase({ coins = 75, lastSeen = clock - 60, futureFlag = true })
	local server = bootPersistence(db)
	local data = server.playerData()
	db.beforeUpdate = function()
		db.beforeUpdate = nil
		server.wait(2)
	end
	local player = server.join()
	server.leave(player)
	server.advance(3)
	equal(data.waitForProfile(player), nil, "a player who left mid-load gets no profile")
	equal(db.value.coins, 75, "mid-load release does not save defaults")
	equal(db.value.lastSeen, clock - 60, "mid-load release does not reset lastSeen")
	equal(db.value.futureFlag, true, "mid-load release preserves unknown data")
	equal(db.value._sessionLock.id, nil, "mid-load release clears the acquired lock")
	equal(db.value._sessionLock.expiresAt, 0, "mid-load release clears the expiry")
	equal(db.value._sessionLock.revision, 2, "mid-load release advances the revision")
end

do
	local db = fakeDatabase({ coins = 11 })
	local server = bootPersistence(db)
	local data = server.playerData()
	local liveCoins = 122
	data.registerSection("coins", function(_, profile: any)
		profile.coins = liveCoins
	end)
	server.join()
	db.beforeUpdate = function()
		db.beforeUpdate = nil
		server.wait(2)
	end
	server.advance(60)
	liveCoins = 345
	local closed = false
	server.close(function()
		closed = true
	end)
	check(not closed, "shutdown waits for the autosave in flight and its queued final save")
	server.advance(3)
	check(closed, "shutdown completes after writing")
	equal(db.value.coins, 345, "shutdown saves the latest section, not the in-flight autosave")
	equal(db.value._sessionLock.id, nil, "shutdown releases the lock")
	equal(db.value._sessionLock.revision, 3, "shutdown serializes two saves")
end

do
	local db = fakeDatabase({ coins = 12 })
	local server = bootPersistence(db)
	local ok, raw, revision = server.store.acquire(42, "a")
	check(ok, "a legacy save with no lock can be acquired")
	equal(Schema.migrate(raw).coins, 12, "legacy data still migrates")
	local olderWrite = Schema.clone(Schema.migrate(db.value))
	equal(olderWrite._sessionLock.id, "a", "older schema carries the lock owner unchanged")
	equal(olderWrite._sessionLock.revision, revision, "older schema carries the revision unchanged")
	olderWrite.coins = 13
	db.value = olderWrite
	check(server.store.releaseLock(42, "a", revision), "a carried lock can still be released")
	equal(db.value.coins, 13, "release preserves the older server's write")

	db.value.version = Schema.VERSION + 1
	local before = db.value
	local read, newer, readRevision, readOnly = server.store.acquire(42, "b")
	check(read and readOnly, "a newer save loads read-only")
	equal(readRevision, 0, "a read-only load has no revision")
	equal(newer.coins, 13, "a read-only load retains the newer data")
	equal(newer._sessionLock, nil, "a read-only load strips the lock")
	local data = server.playerData()
	local player = server.join()
	equal(data.waitForProfile(player).coins, 13, "PlayerData exposes read-only saves")
	data.waitForProfile(player).coins = 90
	server.leave(player)
	db.value._sessionLock = { id = "a", revision = revision, expiresAt = clock + 180 }
	local saved, _, lost = server.store.save(42, Schema.createDefault(), "a", revision)
	check(not saved and lost, "even a matching lock cannot overwrite a newer version")
	equal(db.value, before, "newer data never gets written")
end

do
	local db = fakeDatabase({ coins = 20 })
	db.beforeUpdate = function()
		error("Studio access to APIs is not allowed")
	end
	local server = bootPersistence(db, true)
	local ok, raw, revision = server.store.acquire(42, "memory")
	check(ok and raw == nil, "Studio fallback acquires a new memory profile")
	local snapshot = Schema.createDefault()
	snapshot.coins = 80
	local saved, savedRevision = server.store.save(42, snapshot, "memory", revision)
	check(saved, "Studio fallback saves to memory")
	check(server.store.releaseLock(42, "memory", savedRevision), "Studio fallback releases the memory lock")
	local rejoined, newest = server.store.acquire(42, "memory2")
	check(rejoined, "Studio memory can be reacquired")
	equal(newest.coins, 80, "Studio memory preserves the latest save")
	equal(db.value.coins, 20, "Studio fallback does not change real data")
	equal(db.calls, 1, "Studio fallback stops requesting the unavailable store")

	local value = { nested = { count = 1 } }
	server.memory.set("copy", value)
	local copied = server.memory.update("copy", function(current: any)
		current.nested.count = 2
		return nil
	end)
	equal(copied.nested.count, 1, "cancelled memory update cannot mutate stored tables")
	local result = server.memory.update("copy", function()
		return value
	end)
	value.nested.count = 3
	result.nested.count = 4
	equal(server.memory.get("copy").nested.count, 1, "memory update copies the result in and out")
end

do
	local db = fakeDatabase({ coins = 22 })
	local server = bootPersistence(db, true)
	local finished = false
	db.afterCommit = function()
		db.afterCommit = nil
		server.wait(6)
	end
	server.spawn(function()
		local ok, raw, revision = server.store.acquire(42, "late")
		check(ok and raw == nil, "Studio timeout selects the memory store")
		local saved = server.store.save(42, Schema.createDefault(), "late", revision, true)
		check(saved, "timed-out Studio session saves only to memory")
		local stale = server.store.save(42, Schema.createDefault(), "late", revision)
		check(not stale, "a released memory session cannot use the pending real lock")
		finished = true
	end)
	server.advance(5.5)
	check(finished, "Studio fallback does not wait on a stalled DataStore")
	server.advance(1)
	equal(db.value._sessionLock.id, nil, "a late Studio acquisition is released")
	equal(db.value.coins, 22, "cleaning up a late Studio acquisition preserves real data")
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
