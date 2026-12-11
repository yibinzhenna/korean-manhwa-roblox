--[[
	Headless test of 每日登入印 Daily Login Seals (run with Lune from the repo root):

	  lune run tools/verify/loginseals.luau

	Loads the real modules from source (LoginSealsConfig, LoginSealsRemotes, ProfileSchema and everything
	they require) and runs the real src/ServerScriptService/LoginSeals.server.luau against fake services,
	a fake clock and fake economy/summoning bridges. Checks:

	  * UTC day math: floor(os.time() / 86400), midnight boundaries, reset time and seconds-to-reset;
	  * 7-day reward table: escalating rewards, existing currencies only, Day 7 bigger than Days 1-6;
	  * one claim per day: first claim pays, second claim on the same UTC day is rejected;
	  * missed-day pause: skipping days continues the cycle without resetting;
	  * 7 -> 1 wrap: claiming Day 7 wraps streakIndex back to 0 so the next day pays Day 1 again;
	  * old saves: a profile missing `loginSeals` or with malformed values loads as { lastClaimDay = 0, streakIndex = 0 }
	    with ProfileSchema.VERSION unchanged;
	  * server authority: ignores client args, enforces 0.5s rate guard, blocks double-claim races during
	    yielding grants, pays via existing bridges only, and pushes display snapshots.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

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
		self.__sent = {}
		self.__methods.FireClient = function(_, player: any, ...: any)
			table.insert(self.__sent, { player = player, args = { ... } })
		end
	elseif className == "BindableFunction" then
		self.__methods.Invoke = function(_, ...: any): any
			return self.OnInvoke(...)
		end
	elseif className == "BindableEvent" then
		self.__fired = {}
		self.__methods.Fire = function(_, ...: any)
			table.insert(self.__fired, { ... })
		end
	end
	return setmetatable(self, instanceMeta)
end

ReplicatedStorage.FindFirstChild = function(_, name: string): any
	return ReplicatedStorage[name]
end
ReplicatedStorage.WaitForChild = function(_, name: string): any
	return ReplicatedStorage[name]
end

local ServerStorage = Instance.new("Folder")
ServerStorage.Name = "ServerStorage"

local playersList: { any } = {}
local Players = {
	PlayerAdded = signal(),
	PlayerRemoving = signal(),
	GetPlayers = function(): { any }
		return playersList
	end,
}

local services: { [string]: any } = {
	Players = Players,
	ReplicatedStorage = ReplicatedStorage,
	ServerStorage = ServerStorage,
}
local game = {
	GetService = function(_, name: string): any
		return services[name] or {}
	end,
}

-- Stand-ins for server modules called by LoginSeals.server.luau
local profiles: { [any]: any } = {}
local sectionWriters: { [string]: (any, any) -> () } = {}
local releasedSections: { string } = {}
local spiritIronGrants: { { player: any, amount: number } } = {}

local overrides: { [string]: any } = {
	["src/ServerScriptService/Persistence/PlayerData.luau"] = {
		registerSection = function(name: string, writer: (any, any) -> ())
			sectionWriters[name] = writer
		end,
		waitForProfile = function(player: any): any
			return profiles[player]
		end,
		releaseSection = function(_player: any, name: string)
			table.insert(releasedSections, name)
		end,
	},
	["src/ServerScriptService/Gear/GearService.luau"] = {
		grantSpiritIron = function(player: any, amount: number): boolean
			table.insert(spiritIronGrants, { player = player, amount = amount })
			return true
		end,
	},
}

local loaded: { [string]: any } = {}
local function load(moduleNode: any): any
	local path = assert(moduleNode.__path, `no path for {tostring(moduleNode.Name)}`)
	if overrides[path] ~= nil then
		return overrides[path]
	end
	if loaded[path] ~= nil then
		return loaded[path]
	end
	local env = setmetatable({
		script = moduleNode,
		game = game,
		Instance = Instance,
		Color3 = roblox.Color3,
		os = fakeOs,
		task = {
			spawn = function(fn: (...any) -> (), ...: any)
				fn(...)
			end,
		},
		warn = function() end,
		require = function(target: any): any
			return load(target)
		end,
	}, { __index = _G })
	local chunk = luau.load(fs.readFile(path), { debugName = path, environment = env })
	local result = chunk()
	loaded[path] = result
	return result
end

local Config = load(ReplicatedStorage.Shared.LoginSealsConfig)
local Remotes = load(ReplicatedStorage.Shared.LoginSealsRemotes)
local ProfileSchema = load(ServerScriptService.Persistence.ProfileSchema)

local DAY = 86400
local TODAY = 20794
local NOW = TODAY * DAY + 3600 -- 01:00:00 UTC
clock = NOW

-- 1. UTC day math -----------------------------------------------------------------------------------------
equal(Config.SECONDS_PER_DAY, DAY, "SECONDS_PER_DAY")
equal(Config.CYCLE_DAYS, 7, "CYCLE_DAYS")
equal(Config.getDay(0), 0, "getDay(0)")
equal(Config.getDay(DAY - 1), 0, "getDay(86399)")
equal(Config.getDay(DAY), 1, "getDay(86400)")
equal(Config.getDay(-500), 0, "getDay(-500) clamps to 0")
equal(Config.getDay(NOW), TODAY, "getDay(NOW)")
equal(Config.getDay(NOW + 0.99), TODAY, "getDay ignores fractional seconds")
equal(Config.getResetTime(NOW), (TODAY + 1) * DAY, "getResetTime(NOW)")
equal(Config.getDay(Config.getResetTime(NOW)), TODAY + 1, "getDay at reset time")
equal(Config.getDay(Config.getResetTime(NOW) - 1), TODAY, "getDay 1s before reset")
equal(Config.secondsUntilReset(TODAY * DAY), DAY, "secondsUntilReset at UTC midnight")
equal(Config.secondsUntilReset((TODAY + 1) * DAY - 1), 1, "secondsUntilReset 1s before midnight")

-- 2. 7-day reward table -----------------------------------------------------------------------------------
equal(#Config.Rewards, 7, "reward table length")
local allowedKeys = { coins = true, gems = true, edicts = true, spiritIron = true }
local prevCoins = 0
local day7 = Config.Rewards[7].reward
for i = 1, 7 do
	local seal = Config.Rewards[i]
	equal(seal.day, i, `seal {i} day index`)
	check(typeof(seal.hanzi) == "string" and #seal.hanzi > 0, `seal {i} has hanzi`)
	for key, amount in seal.reward do
		check(allowedKeys[key], `seal {i} uses unknown currency {tostring(key)}`)
		check(typeof(amount) == "number" and amount >= 0 and amount == math.floor(amount), `seal {i}.{key} integer`)
	end
	check(seal.reward.coins > prevCoins, `seal {i} coins ({seal.reward.coins}) > previous ({prevCoins})`)
	prevCoins = seal.reward.coins
	check(#Config.formatReward(seal.reward) > 0, `seal {i} formatReward non-empty`)
end
-- Day 7 strictly bigger than every day 1-6 in every currency
for i = 1, 6 do
	local r = Config.Rewards[i].reward
	check(day7.coins > r.coins, `day 7 coins ({day7.coins}) > day {i} ({r.coins})`)
	check(day7.gems > r.gems, `day 7 gems ({day7.gems}) > day {i} ({r.gems})`)
	check(day7.edicts > r.edicts, `day 7 edicts ({day7.edicts}) > day {i} ({r.edicts})`)
	check(day7.spiritIron > r.spiritIron, `day 7 spiritIron ({day7.spiritIron}) > day {i} ({r.spiritIron})`)
end

-- 3. Default save & sanitize & ProfileSchema --------------------------------------------------------------
local function isDefault(save: any): boolean
	return typeof(save) == "table" and save.lastClaimDay == 0 and save.streakIndex == 0
end
check(isDefault(Config.defaultSave()), "defaultSave is { lastClaimDay = 0, streakIndex = 0 }")
check(Config.defaultSave() ~= Config.defaultSave(), "defaultSave returns a fresh table")

local malformed: { any } = {
	nil,
	"bad",
	42,
	true,
	{},
	{ lastClaimDay = "20000", streakIndex = 1 },
	{ lastClaimDay = TODAY, streakIndex = "2" },
	{ lastClaimDay = -1, streakIndex = 0 },
	{ lastClaimDay = TODAY, streakIndex = -1 },
	{ lastClaimDay = TODAY, streakIndex = 7 },
	{ lastClaimDay = TODAY, streakIndex = 1.5 },
	{ lastClaimDay = TODAY + 0.5, streakIndex = 1 },
	{ lastClaimDay = 0 / 0, streakIndex = 0 },
	{ lastClaimDay = TODAY, streakIndex = math.huge },
	{ lastClaimDay = TODAY + 5, streakIndex = 1 }, -- future day
	{ lastClaimDay = 0, streakIndex = 3 }, -- never claimed yet non-zero streak
}
for idx, bad in malformed do
	check(isDefault(Config.sanitize(bad, NOW)), `sanitize malformed case #{idx} falls back to defaults`)
end

local validSanitized = Config.sanitize({ lastClaimDay = TODAY - 2, streakIndex = 4, extra = "ignored" }, NOW)
equal(validSanitized.lastClaimDay, TODAY - 2, "sanitize preserves valid lastClaimDay")
equal(validSanitized.streakIndex, 4, "sanitize preserves valid streakIndex")

-- ProfileSchema: missing key and malformed key load as defaults, VERSION stays 1
equal(ProfileSchema.VERSION, 1, "ProfileSchema.VERSION unchanged")
check(isDefault(ProfileSchema.createDefault().loginSeals), "ProfileSchema.createDefault().loginSeals")
local oldMigrated, writable1 = ProfileSchema.migrate({ version = 1, coins = 500 })
check(writable1, "old save without loginSeals is writable")
check(isDefault(oldMigrated.loginSeals), "old save without loginSeals loads defaults")
equal(oldMigrated.coins, 500, "old save other keys untouched")
local badMigrated, writable2 = ProfileSchema.migrate({ version = 1, loginSeals = { lastClaimDay = "oops", streakIndex = 99 } })
check(writable2, "malformed loginSeals save is writable")
check(isDefault(badMigrated.loginSeals), "malformed loginSeals loads defaults")

-- 4. Pure planClaim: one claim per day, missed-day pause, 7 -> 1 wrap ------------------------------------
do
	local save = Config.defaultSave()
	check(Config.canClaim(save, NOW), "fresh save canClaim")

	-- Day 1 claim
	local p1 = Config.planClaim(save, NOW)
	equal(p1.ok, true, "day 1 claim ok")
	equal(p1.sealIndex, 1, "day 1 sealIndex")
	equal(p1.reward.coins, Config.Rewards[1].reward.coins, "day 1 reward coins")
	equal(p1.nextSave.lastClaimDay, TODAY, "day 1 nextSave.lastClaimDay")
	equal(p1.nextSave.streakIndex, 1, "day 1 nextSave.streakIndex")
	-- Purity: original save not mutated
	equal(save.lastClaimDay, 0, "planClaim does not mutate input save.lastClaimDay")
	equal(save.streakIndex, 0, "planClaim does not mutate input save.streakIndex")

	-- Second claim same day rejected (including 1s before UTC midnight)
	save = p1.nextSave
	check(not Config.canClaim(save, NOW), "same day cannot claim again")
	local dup = Config.planClaim(save, NOW + 3600)
	equal(dup.ok, false, "second claim same day rejected")
	equal(dup.reason, "already_claimed", "second claim rejection reason")
	equal(dup.reward, nil, "rejected claim has nil reward")
	equal(dup.nextSave.streakIndex, 1, "rejected claim leaves streakIndex unchanged")

	local beforeMidnight = Config.planClaim(save, Config.getResetTime(NOW) - 1)
	equal(beforeMidnight.ok, false, "claim 1s before UTC midnight still rejected")

	-- Missed-day pause: skip 5 full days (login on TODAY + 6) -> continues at Day 2, does NOT reset
	local afterGap = (TODAY + 6) * DAY + 123
	check(Config.canClaim(save, afterGap), "canClaim after 5 missed days")
	local p2 = Config.planClaim(save, afterGap)
	equal(p2.ok, true, "claim after missed days ok")
	equal(p2.sealIndex, 2, "missed days continue at Day 2 (no reset)")
	equal(p2.reward.spiritIron, Config.Rewards[2].reward.spiritIron, "day 2 spiritIron")
	equal(p2.nextSave.lastClaimDay, TODAY + 6, "day 2 lastClaimDay")
	equal(p2.nextSave.streakIndex, 2, "day 2 streakIndex")
	save = p2.nextSave

	-- Advance through Days 3, 4, 5, 6, 7 (with another gap of 12 days before Day 7)
	local dayCursor = TODAY + 6
	for expectedDay = 3, 7 do
		dayCursor += if expectedDay == 7 then 13 else 1
		local p = Config.planClaim(save, dayCursor * DAY + 50)
		equal(p.ok, true, `day {expectedDay} claim ok`)
		equal(p.sealIndex, expectedDay, `day {expectedDay} sealIndex`)
		equal(p.reward.coins, Config.Rewards[expectedDay].reward.coins, `day {expectedDay} coins`)
		if expectedDay == 7 then
			equal(p.reward.edicts, Config.Rewards[7].reward.edicts, "day 7 edicts")
			equal(p.nextSave.streakIndex, 0, "day 7 wraps streakIndex to 0")
		else
			equal(p.nextSave.streakIndex, expectedDay, `day {expectedDay} streakIndex`)
		end
		save = p.nextSave
	end

	-- 7 -> 1 wrap: next UTC day pays Day 1 again
	dayCursor += 1
	local pWrap = Config.planClaim(save, dayCursor * DAY + 10)
	equal(pWrap.ok, true, "wrapped day 1 claim ok")
	equal(pWrap.sealIndex, 1, "wrapped sealIndex is 1")
	equal(pWrap.reward.coins, Config.Rewards[1].reward.coins, "wrapped reward is Day 1")
	equal(pWrap.nextSave.streakIndex, 1, "wrapped streakIndex advances to 1")
end

-- 5. Live server service (src/ServerScriptService/LoginSeals.server.luau) ---------------------------------
local coinGrants: { number } = {}
local gemGrants: { number } = {}
local onCoinsHook: (() -> ())? = nil

local economyBridge = Instance.new("Folder")
economyBridge.Name = "StoryEconomyBridge"
economyBridge.Parent = ServerStorage

local grantCoins = Instance.new("BindableFunction")
grantCoins.Name = "GrantCoins"
grantCoins.OnInvoke = function(_player: any, amount: number): boolean
	if onCoinsHook then
		local hook = onCoinsHook
		onCoinsHook = nil
		hook()
	end
	table.insert(coinGrants, amount)
	return true
end
grantCoins.Parent = economyBridge

local grantGems = Instance.new("BindableFunction")
grantGems.Name = "GrantGems"
grantGems.OnInvoke = function(_player: any, amount: number): boolean
	table.insert(gemGrants, amount)
	return true
end
grantGems.Parent = economyBridge

local summoningBridge = Instance.new("Folder")
summoningBridge.Name = "SummoningBridge"
summoningBridge.Parent = ServerStorage

local grantEdicts = Instance.new("BindableEvent")
grantEdicts.Name = "GrantEdicts"
grantEdicts.Parent = summoningBridge

-- Boot the real server script
local serverNode = node("LoginSeals", ServerScriptService, "src/ServerScriptService/LoginSeals.server.luau")
load(serverNode)

local remoteFolder = ReplicatedStorage:FindFirstChild(Remotes.FOLDER_NAME)
check(remoteFolder ~= nil, "server created LoginSealsRemotes folder")
local claimRemote = remoteFolder:FindFirstChild(Remotes.CLAIM)
local syncRemote = remoteFolder:FindFirstChild(Remotes.SYNC)
check(claimRemote ~= nil, "server created LoginSealsClaim remote")
check(syncRemote ~= nil, "server created LoginSealsSync remote")
check(sectionWriters.loginSeals ~= nil, "server registered loginSeals persistence section")

-- Join a player with an old profile (no loginSeals key)
clock = NOW
ticks = 10
local player = { UserId = 101, Name = "Tester", Parent = Players }
table.insert(playersList, player)
profiles[player] = { version = 1 }
Players.PlayerAdded.fire(player)

equal(#syncRemote.__sent, 1, "server pushed initial snapshot on PlayerAdded")
local initSnap = syncRemote.__sent[1].args[1]
equal(initSnap.lastClaimDay, 0, "initial snapshot lastClaimDay")
equal(initSnap.streakIndex, 0, "initial snapshot streakIndex")
equal(initSnap.canClaim, true, "initial snapshot canClaim")
equal(initSnap.nextDay, 1, "initial snapshot nextDay")
equal(initSnap.nextReward.coins, Config.Rewards[1].reward.coins, "initial snapshot nextReward.coins")
equal(initSnap.secondsToReset, Config.secondsUntilReset(NOW), "initial snapshot secondsToReset")
equal(initSnap.resetsAt, Config.getResetTime(NOW), "initial snapshot resetsAt")

-- Claim with bogus client args (must be ignored) AND simulate a double-claim race mid-grant
ticks = 12
onCoinsHook = function()
	-- Re-entrant second claim arriving while GrantCoins is in flight (even after cooldown)
	ticks = 15
	claimRemote.OnServerEvent.fire(player, 7, "hacked", { coins = 999999 })
end
claimRemote.OnServerEvent.fire(player, 7, "extraArg")

equal(#coinGrants, 1, "double-claim race blocked: GrantCoins called once")
equal(coinGrants[1], Config.Rewards[1].reward.coins, "bogus client args ignored: paid Day 1 coins")
equal(#gemGrants, 1, "paid Day 1 gems")
equal(gemGrants[1], Config.Rewards[1].reward.gems, "Day 1 gems amount")
local afterClaim = syncRemote.__sent[#syncRemote.__sent]
equal(afterClaim.args[1].canClaim, false, "snapshot after claim: canClaim = false")
equal(afterClaim.args[1].streakIndex, 1, "snapshot after claim: streakIndex = 1")
equal(afterClaim.args[1].lastClaimDay, TODAY, "snapshot after claim: lastClaimDay = TODAY")
equal(afterClaim.args[2].ok, true, "claim notice ok = true")

-- Rate guard: fire within 0.5s of lastClaimAction (ticks = 12) -> silently ignored (no new sync)
local sentBeforeRate = #syncRemote.__sent
ticks = 12.2
claimRemote.OnServerEvent.fire(player)
equal(#syncRemote.__sent, sentBeforeRate, "rate guard ignores claim within 0.5s")

-- Same day after cooldown -> rejected with ok = false, no extra grant
ticks = 17
claimRemote.OnServerEvent.fire(player)
equal(#coinGrants, 1, "second claim same day grants no coins")
local rejected = syncRemote.__sent[#syncRemote.__sent]
equal(rejected.args[2].ok, false, "second claim same day notice ok = false")

-- Skip 4 days (missed-day pause) -> Day 2 pays Coins + Spirit Iron
clock = (TODAY + 5) * DAY + 100
ticks = 20
claimRemote.OnServerEvent.fire(player)
equal(#coinGrants, 2, "Day 2 granted coins")
equal(coinGrants[2], Config.Rewards[2].reward.coins, "Day 2 coins amount")
equal(#spiritIronGrants, 1, "Day 2 granted spiritIron")
equal(spiritIronGrants[1].amount, Config.Rewards[2].reward.spiritIron, "Day 2 spiritIron amount")

-- Claim Days 3..7 -> Day 7 fires SummoningBridge.GrantEdicts and wraps streakIndex to 0
for d = 3, 7 do
	clock += DAY
	ticks += 2
	claimRemote.OnServerEvent.fire(player)
end
equal(#grantEdicts.__fired, 1, "Day 7 fired SummoningBridge.GrantEdicts once")
equal(grantEdicts.__fired[1][2], Config.Rewards[7].reward.edicts, "Day 7 edicts amount")
local afterDay7 = syncRemote.__sent[#syncRemote.__sent].args[1]
equal(afterDay7.streakIndex, 0, "server wrapped streakIndex to 0 after Day 7")
equal(afterDay7.canClaim, false, "cannot re-claim on Day 7")

-- Persistence writeProfile writes sanitized loginSeals
local savedProfile: any = {}
sectionWriters.loginSeals(player, savedProfile)
equal(savedProfile.loginSeals.streakIndex, 0, "writeProfile saved streakIndex")
equal(savedProfile.loginSeals.lastClaimDay, Config.getDay(clock), "writeProfile saved lastClaimDay")

-- PlayerRemoving releases section
Players.PlayerRemoving.fire(player)
equal(releasedSections[1], "loginSeals", "PlayerRemoving released loginSeals section")

if #failures > 0 then
	print(`loginseals: {#failures} failure(s) out of {checks} checks`)
	for _, msg in failures do
		print("  FAIL: " .. msg)
	end
	process.exit(1)
end
print(`loginseals: {checks} checks OK`)
