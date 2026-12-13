--!strict

-- Sworn Companions verifier (`lune run tools/verify/companions.luau`).
--
-- Loads Shared/CompanionConfig and checks the count, the bonus and the Coin math; runs the real
-- Companions.server against fake Players (joins, leaves, a failing and a slow friendship lookup) and checks
-- the published attribute; and checks the arena scales only idle-wave Coins from that server attribute.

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

local CONFIG_PATH = "src/ReplicatedStorage/Shared/CompanionConfig.luau"
local SERVER_PATH = "src/ServerScriptService/Companions.server.luau"
local Config = luau.load(fs.readFile(CONFIG_PATH), { debugName = "CompanionConfig" })()

-- Rules ------------------------------------------------------------------------------------------------

check(Config.MAX_COMPANIONS >= 1 and Config.MAX_COMPANIONS % 1 == 0, "MAX_COMPANIONS is not a whole number >= 1")
check(Config.BONUS_PER_COMPANION > 0, "a friend adds nothing")
check(Config.bonus(Config.MAX_COMPANIONS) <= 0.5 + 1e-9, "the full bonus is more than +50% Coins")

equal(Config.readCount(0), 0, "readCount(0)")
equal(Config.readCount(2), 2, "readCount(2)")
equal(Config.readCount(2.9), 2, "readCount(2.9)")
equal(Config.readCount(99), Config.MAX_COMPANIONS, "readCount past the cap")
for _, junk in { -1, -math.huge, 0 / 0, "3", true, {} } :: { any } do
	equal(Config.readCount(junk), 0, `readCount({tostring(junk)})`)
	equal(Config.bonus(junk), 0, `bonus({tostring(junk)})`)
	equal(Config.scaleCoins(100, junk), 100, `scaleCoins(100, {tostring(junk)})`)
end
equal(Config.readCount(nil), 0, "readCount(nil)")
equal(Config.readCount(math.huge), Config.MAX_COMPANIONS, "readCount(inf)")

for count = 0, Config.MAX_COMPANIONS + 2 do
	local counted = math.min(count, Config.MAX_COMPANIONS)
	check(
		math.abs(Config.bonus(count) - counted * Config.BONUS_PER_COMPANION) < 1e-9,
		`bonus({count}) is not {counted} friends' worth`
	)
	for _, coins in { 0, 1, 7, 10, 99, 100, 12345, 1e9 } do
		local scaled = Config.scaleCoins(coins, count)
		check(scaled % 1 == 0, `scaleCoins({coins}, {count}) is not whole`)
		check(scaled >= coins, `scaleCoins({coins}, {count}) pays less`)
		check(
			scaled <= coins * (1 + counted * Config.BONUS_PER_COMPANION) + 1e-6,
			`scaleCoins({coins}, {count}) pays more than the bonus`
		)
		check(
			scaled > coins * (1 + counted * Config.BONUS_PER_COMPANION) - 1,
			`scaleCoins({coins}, {count}) loses more than rounding`
		)
		if count > 0 then
			check(scaled >= Config.scaleCoins(coins, count - 1), `scaleCoins({coins}) falls with friend {count}`)
		end
	end
end
equal(Config.scaleCoins(10, 1), 11, "10 Coins with one friend")
equal(Config.scaleCoins(100, Config.MAX_COMPANIONS), 100 + 10 * Config.MAX_COMPANIONS, "100 Coins at the cap")
equal(Config.scaleCoins(-5, 2), -5, "negative Coins are left alone")

check(string.find(Config.describe(0), "No friends here", 1, true) ~= nil, "describe(0) does not say no friends")
check(string.find(Config.describe(1), "1 friend here", 1, true) ~= nil, "describe(1) is not singular")
check(string.find(Config.describe(2), "2 friends here · +20%", 1, true) ~= nil, `describe(2): {Config.describe(2)}`)
equal(Config.describe(99), Config.describe(Config.MAX_COMPANIONS), "describe past the cap")

-- The server script against fake Players --------------------------------------------------------------

type FakePlayer = { UserId: number, attributes: { [string]: any }, [string]: any }

local function signal(): any
	local handlers: { (...any) -> () } = {}
	return {
		Connect = function(_self: any, handler: (...any) -> ())
			table.insert(handlers, handler)
		end,
		fire = function(...: any)
			for _, handler in handlers do
				handler(...)
			end
		end,
	}
end

-- `friendships["a:b"]` with a < b; `failing` user ids make IsFriendsWith throw; spawned lookups are queued
-- when `deferred` so a test can make a player leave before Roblox answers.
local function boot(friendships: { [string]: boolean }, failing: { [number]: boolean }, deferred: boolean): any
	local present: { FakePlayer } = {}
	local queue: { () -> () } = {}
	local added, removing = signal(), signal()
	local lookups = 0
	local world: any = {}
	local function newPlayer(userId: number): FakePlayer
		local player: FakePlayer = { UserId = userId, attributes = {} }
		player.SetAttribute = function(self: FakePlayer, name: string, value: any)
			self.attributes[name] = value
		end
		player.IsFriendsWith = function(self: FakePlayer, other: number): boolean
			lookups += 1
			if failing[self.UserId] or failing[other] then
				error("HTTP 500")
			end
			local a, b = math.min(self.UserId, other), math.max(self.UserId, other)
			return friendships[`{a}:{b}`] == true
		end
		return player
	end
	local env = {
		game = {
			GetService = function(_self: any, name: string): any
				if name == "Players" then
					return {
						PlayerAdded = added,
						PlayerRemoving = removing,
						GetPlayers = function(): { FakePlayer }
							return table.clone(present)
						end,
					}
				end
				return { Shared = { CompanionConfig = "CompanionConfig" } }
			end,
		},
		require = function(target: any): any
			assert(target == "CompanionConfig", "Companions.server requires something else")
			return Config
		end,
		task = {
			spawn = function(fn: () -> ())
				if deferred then
					table.insert(queue, fn)
				else
					fn()
				end
			end,
		},
		pcall = pcall,
		pairs = pairs,
		math = math,
	}
	function world.start(initial: { number })
		for _, userId in initial do
			table.insert(present, newPlayer(userId))
		end
		luau.load(fs.readFile(SERVER_PATH), { debugName = "Companions.server", environment = env })()
	end
	function world.join(userId: number): FakePlayer
		local player = newPlayer(userId)
		table.insert(present, player)
		added.fire(player)
		return player
	end
	function world.leave(player: FakePlayer)
		removing.fire(player)
		table.remove(present, table.find(present, player) :: number)
	end
	function world.flush()
		local pending = queue
		queue = {}
		for _, fn in pending do
			fn()
		end
	end
	function world.count(player: FakePlayer): any
		return player.attributes[Config.COUNT_ATTRIBUTE]
	end
	function world.lookups(): number
		return lookups
	end
	function world.players(): { FakePlayer }
		return present
	end
	return world
end

do
	-- 1-2, 1-3, 1-4, 1-5 are friends; 2-3 are friends; 6 knows nobody.
	local world = boot({ ["1:2"] = true, ["1:3"] = true, ["1:4"] = true, ["1:5"] = true, ["2:3"] = true }, {}, false)
	world.start({})
	local p1 = world.join(1)
	equal(world.count(p1), 0, "alone in the server")
	local p2 = world.join(2)
	equal(world.count(p1), 1, "p1 after p2 joins")
	equal(world.count(p2), 1, "p2 after joining p1")
	equal(world.lookups(), 1, "one lookup for one pair")
	local p6 = world.join(6)
	equal(world.count(p6), 0, "a stranger")
	equal(world.count(p1), 1, "p1 after a stranger joins")
	local p3 = world.join(3)
	equal(world.count(p3), 2, "p3 knows p1 and p2")
	equal(world.count(p2), 2, "p2 knows p1 and p3")
	local p4 = world.join(4)
	local p5 = world.join(5)
	equal(world.count(p1), Config.MAX_COMPANIONS, "p1 has 4 friends here, capped")
	equal(world.count(p5), 1, "p5 knows only p1")
	-- Six players: 15 pairs, each asked once.
	equal(world.lookups(), 15, "lookups for 6 players")
	world.leave(p2)
	equal(world.count(p1), 3, "p1 still has 3 friends after p2 leaves")
	equal(world.count(p3), 1, "p3 after p2 leaves")
	world.leave(p3)
	world.leave(p4)
	equal(world.count(p1), 1, "p1 after three friends leave")
	world.leave(p1)
	equal(world.count(p5), 0, "p5 after p1 leaves")
	equal(world.count(p6), 0, "the stranger never changes")
	-- A rejoin is a new Player: asked again, counted again.
	local again = world.join(1)
	equal(world.count(again), 1, "p1 rejoins next to p5")
	equal(world.count(p5), 1, "p5 after p1 rejoins")
end

do
	-- Players already in the server when the script starts are counted.
	local world = boot({ ["1:2"] = true }, {}, false)
	world.start({ 1, 2, 3 })
	local present = world.players()
	equal(world.count(present[1]), 1, "p1 present at start")
	equal(world.count(present[2]), 1, "p2 present at start")
	equal(world.count(present[3]), 0, "p3 present at start")
end

do
	-- A failing lookup counts as not friends and breaks nothing else.
	local world = boot({ ["1:2"] = true, ["1:3"] = true }, { [2] = true }, false)
	world.start({})
	local p1 = world.join(1)
	local p2 = world.join(2)
	local p3 = world.join(3)
	equal(world.count(p2), 0, "a failed lookup is not a friend")
	equal(world.count(p1), 1, "p1 still counts p3 after p2's lookup failed")
	equal(world.count(p3), 1, "p3 counts p1")
end

do
	-- Roblox answers after one of the two has left: nobody is counted, and the leaver is not kept.
	local world = boot({ ["1:2"] = true, ["2:3"] = true }, {}, true)
	world.start({})
	local p1 = world.join(1)
	local p2 = world.join(2)
	world.leave(p1)
	world.flush()
	equal(world.count(p2), 0, "p2 after p1 left before the answer")
	local p3 = world.join(3)
	world.flush()
	equal(world.count(p2), 1, "p2 after p3's answer arrives")
	equal(world.count(p3), 1, "p3 after the answer arrives")
	world.leave(p2)
	equal(world.count(p3), 0, "p3 after p2 leaves")
end

-- Wiring -----------------------------------------------------------------------------------------------

do
	local arena = fs.readFile("src/ServerScriptService/AutoBattleService.server.luau")
	local _, uses = string.gsub(arena, "CompanionConfig%.scaleCoins", "")
	equal(uses, 1, "the arena scales Coins in more than one place")
	local body = string.match(arena, "local function applyIdleRewards%(.-\nend\n") or ""
	check(
		string.find(body, "CompanionConfig.scaleCoins(rewards.gold * 100, companions) + state.coinCarry", 1, true)
			~= nil,
		"idle-wave Coins are not scaled"
	)
	local scaleAt = string.find(body, "CompanionConfig.scaleCoins", 1, true) or 0
	local grantAt = string.find(body, "rewards.gold = payCoins(player, state, hundredths // 100)", 1, true) or 0
	check(
		string.find(body, "state.coinCarry = hundredths % 100", 1, true) ~= nil,
		"the part of a Coin the bonus earned is not carried to the next wave"
	)
	check(scaleAt > 0 and scaleAt < grantAt, "Coins are granted before they are scaled")
	check(
		string.find(
			arena,
			"applyIdleRewards(player, state, stage, wave, player:GetAttribute(CompanionConfig.COUNT_ATTRIBUTE))",
			1,
			true
		) ~= nil,
		"the arena does not read the server's companion count"
	)
	local story = string.match(arena, "local function applyStoryRewards%(.-\nend\n") or ""
	check(story ~= "" and string.find(story, "Companion", 1, true) == nil, "story rewards must not be scaled")

	local server = fs.readFile(SERVER_PATH)
	check(string.find(server, "RemoteEvent", 1, true) == nil, "Companions.server must not add a remote")
	check(string.find(server, "DataStore", 1, true) == nil, "Companions.server must not save anything")
	check(string.find(server, "OnServerEvent", 1, true) == nil, "Companions.server must not take client input")

	-- Only the server may set the count.
	for _, name in fs.readDir("src/StarterPlayer/StarterPlayerScripts") do
		local source = fs.readFile(`src/StarterPlayer/StarterPlayerScripts/{name}`)
		check(
			string.find(source, "SetAttribute%(CompanionConfig%.COUNT_ATTRIBUTE") == nil
				and string.find(source, 'SetAttribute("CompanionCount"', 1, true) == nil,
			`{name} sets the companion count`
		)
	end

	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AgendaUI.client.luau")
	check(
		string.find(ui, "player:GetAttributeChangedSignal(CompanionConfig.COUNT_ATTRIBUTE)", 1, true) ~= nil,
		"the Today board does not follow the companion count"
	)
	check(
		string.find(ui, "SocialService:CanSendGameInviteAsync(player)", 1, true) ~= nil
			and string.find(ui, "SocialService:PromptGameInvite(player)", 1, true) ~= nil,
		"Invite does not open Roblox's invite prompt"
	)
	local info = fs.readFile("src/ReplicatedStorage/Shared/InfoContent.luau")
	local percent = math.floor(Config.BONUS_PER_COMPANION * 100 + 0.5)
	check(
		string.find(info, `adds {percent}% Coins to arena waves, up to {Config.MAX_COMPANIONS} friends`, 1, true) ~= nil,
		"the Today help text does not match the companion bonus"
	)
end

if #failures > 0 then
	for _, failure in failures do
		print(`companions: {failure}`)
	end
	print(`companions: {#failures} problem(s) in {checks} checks`)
	process.exit(1)
end
print(
	`companions: up to {Config.MAX_COMPANIONS} friends, +{math.floor(Config.bonus(Config.MAX_COMPANIONS) * 100 + 0.5)}% Coins, {checks} checks`
)
print("companions: OK")
