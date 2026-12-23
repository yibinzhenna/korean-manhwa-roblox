--!strict

-- Daily sign-in verifier (`lune run tools/verify/signin.luau`).
--
-- Loads Shared/SignInConfig and checks the 簽到 Daily sign-in: a rising 7-day cycle, save sanitising, one
-- gift per UTC day whatever the clock or the save says, a missed day costing nothing, and that the server
-- reads its own clock, takes a failed payment back and reads nothing from the client but the action name.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local ROOT = "src/ReplicatedStorage"

local loaded: { [string]: any } = {}
local function node(path: string): any
	return setmetatable({ __path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return node((string.gsub(path, "/[^/]+$", "")))
			end
			return node(`{path}/{key}`)
		end,
	})
end
local function load(path: string): any
	if loaded[path] == nil then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				game = {
					GetService = function(_, name: string): any
						return node(`src/{name}`)
					end,
				},
				Color3 = {
					fromRGB = function(r: number, g: number, b: number): any
						return { R = r / 255, G = g / 255, B = b / 255 }
					end,
				},
				require = function(target: any): any
					return load(target.__path)
				end,
			},
		})()
	end
	return loaded[path]
end

local Config = load(`{ROOT}/Shared/SignInConfig`)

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

local DAY = Config.SECONDS_PER_DAY
local Rewards = Config.Rewards
local NOW = 20000 * DAY + 3600 -- 01:00 UTC on day 20000
local TODAY = Config.getDayId(NOW)

-- Rewards ----------------------------------------------------------------------------------------------

equal(#Rewards, 7, "days in the cycle")
local totalGems, totalEdicts = 0, 0
for index, reward in Rewards do
	check(reward.gems > 0 and reward.gems == math.floor(reward.gems), `day {index} gems`)
	check(reward.edicts >= 0 and reward.edicts == math.floor(reward.edicts), `day {index} edicts`)
	if index > 1 then
		check(reward.gems > Rewards[index - 1].gems, `day {index} does not pay more than day {index - 1}`)
		check(reward.edicts >= Rewards[index - 1].edicts, `day {index} pays fewer Edicts than day {index - 1}`)
	end
	totalGems += reward.gems
	totalEdicts += reward.edicts
end
check(Rewards[#Rewards].edicts >= 1, "the last day pays no Edict")
check(totalGems <= 7 * 40, `{totalGems} Gems a cycle is more than 40 a day`)
check(totalEdicts <= 2, `{totalEdicts} Edicts a cycle`)

equal(Config.getDayId(NOW), 20000, "getDayId")
equal(Config.getResetTime(NOW), 20001 * DAY, "getResetTime")
equal(Config.getDayId(-5), 0, "getDayId before the epoch")

for count = 1, 30 do
	equal(Config.cycleDay(count), (count - 1) % 7 + 1, `cycleDay({count})`)
end
equal(Config.cycleDay(0), 1, "cycleDay(0)")
equal(Config.cycleDay(-3), 1, "cycleDay(-3)")

-- Save -------------------------------------------------------------------------------------------------

local default = Config.defaultSave()
equal(default.dayId, 0, "default dayId")
equal(default.count, 0, "default count")
local function isDefault(save: any): boolean
	return save.dayId == 0 and save.count == 0
end
for name, junk in
	{
		string = "x",
		number = 5,
		empty = {},
		noCount = { dayId = TODAY },
		nanCount = { dayId = TODAY, count = 0 / 0 },
		infDay = { dayId = math.huge, count = 3 },
		textDay = { dayId = "1", count = 3 },
	} :: { [string]: any }
do
	check(isDefault(Config.sanitize(junk, NOW)), `sanitize({name}) must give the defaults`)
end
check(isDefault(Config.sanitize(nil, NOW)), "sanitize(nil) must give the defaults")
do
	local raw = { dayId = TODAY - 2, count = 9.7, extra = true }
	local save = Config.sanitize(raw, NOW)
	equal(save.dayId, TODAY - 2, "sanitize keeps the day")
	equal(save.count, 9, "sanitize floors the count")
	check((save :: any).extra == nil and save ~= raw, "sanitize must build a fresh table")
	-- A sign-in made on a server already past midnight is kept by a server still on yesterday, which
	-- must not pay that day again when its own midnight comes.
	local late = (TODAY + 1) * DAY - 5
	local ahead = Config.sanitize({ dayId = TODAY + 1, count = 4 }, late)
	equal(ahead.dayId, TODAY + 1, "a day one ahead is kept")
	equal(ahead.count, 4, "a day one ahead keeps the count")
	equal(Config.canClaim(ahead, late), false, "a day one ahead cannot be claimed before midnight")
	equal(Config.canClaim(ahead, late + 10), false, "a day one ahead cannot be claimed again after midnight")
	equal(Config.claim(ahead, late + 10), nil, "a day one ahead is not paid twice")
	equal(Config.canClaim(ahead, late + 10 + DAY), true, "the day after can be claimed")
	-- Further ahead is junk: it costs at most one day.
	local junk = Config.sanitize({ dayId = TODAY + 300, count = 4 }, NOW)
	equal(junk.dayId, TODAY + 1, "a far future day reads as one day ahead")
	equal(junk.count, 4, "a far future day keeps the count")
	equal(Config.sanitize({ dayId = -4, count = -9 }, NOW).dayId, 0, "negative day")
	equal(Config.sanitize({ dayId = -4, count = -9 }, NOW).count, 0, "negative count")
	equal(Config.sanitize({ dayId = TODAY, count = 1e12 }, NOW).count, Config.MAX_COUNT, "count cap")
	local again = Config.sanitize(Config.sanitize(raw, NOW), NOW)
	check(again.dayId == save.dayId and again.count == save.count, "sanitize must round-trip")
end

-- claim ------------------------------------------------------------------------------------------------

do
	local save = Config.defaultSave()
	equal(Config.canClaim(save, NOW), true, "a new player can sign in")
	local gems, edicts = 0, 0
	-- Three cycles, one sign-in a day: each day pays once, in order.
	for day = 0, 20 do
		local now = NOW + day * DAY
		equal(Config.canClaim(save, now), true, `day {day}: can claim`)
		local reward = Config.claim(save, now)
		equal(reward, Rewards[day % 7 + 1], `day {day}: the gift`)
		equal(save.count, day + 1, `day {day}: count`)
		equal(save.dayId, TODAY + day, `day {day}: stamp`)
		equal(Config.canClaim(save, now), false, `day {day}: cannot claim twice`)
		equal(Config.claim(save, now), nil, `day {day}: second claim`)
		equal(Config.claim(save, (TODAY + day + 1) * DAY - 1), nil, `day {day}: claim at 23:59:59`)
		equal(save.count, day + 1, `day {day}: count after refused claims`)
		gems += (reward :: any).gems
		edicts += (reward :: any).edicts
	end
	equal(gems, totalGems * 3, "three cycles pay three totals")
	equal(edicts, totalEdicts * 3, "three cycles pay three Edict totals")

	-- A missed week does not set the cycle back, and pays one gift, not seven.
	local away = { dayId = TODAY - 9, count = 3 }
	local returned: any = Config.claim(away, NOW)
	equal(returned and returned.gems, Rewards[4].gems + Config.RETURN.gems, "back after 9 days: Gems")
	equal(returned and returned.edicts, Rewards[4].edicts + Config.RETURN.edicts, "back after 9 days: Edicts")
	equal(Config.claim(away, NOW), nil, "back after 9 days: one gift only")
	equal(away.count, 4, "back after 9 days: count")

	-- A clock that runs back never pays the same day again.
	local back = { dayId = TODAY, count = 2 }
	equal(Config.claim(back, NOW - 3 * DAY), nil, "claim on an earlier day")
	equal(back.dayId, TODAY, "an earlier clock does not move the stamp")

	local full = { dayId = TODAY - 1, count = Config.MAX_COUNT }
	check(Config.claim(full, NOW) ~= nil, "claim at the count cap")
	equal(full.count, Config.MAX_COUNT, "the count stops at its cap")
end

-- 重出江湖 Return gift -------------------------------------------------------------------------------------

do
	check(Config.RETURN_DAYS >= 2 and Config.RETURN_DAYS % 1 == 0, "RETURN_DAYS")
	check(Config.RETURN.gems > 0 and Config.RETURN.gems <= 100 and Config.RETURN.gems % 1 == 0, "RETURN Gems")
	check(Config.RETURN.edicts >= 0 and Config.RETURN.edicts <= 2 and Config.RETURN.edicts % 1 == 0, "RETURN Edicts")
	-- Coming back every RETURN_DAYS days skips at least a whole cycle less one sign-in, which must pay more
	-- Gems and no fewer Edicts than the return gift.
	check(Config.RETURN_DAYS - 1 >= #Rewards - 1, "the return gift needs less than a cycle away")
	check(Config.RETURN.gems < totalGems - Rewards[#Rewards].gems, "the return gift pays more Gems than a cycle")
	check(Config.RETURN.edicts <= totalEdicts, "the return gift pays more Edicts than a cycle")
	check(not Config.returning(Config.defaultSave(), NOW), "a first sign-in is a return")
	for gap = 0, 12 do
		local save = { dayId = TODAY - gap, count = 2 }
		equal(Config.returning(save, NOW), gap >= Config.RETURN_DAYS, `returning after {gap} days`)
		local reward: any = Config.claim(save, NOW)
		if gap == 0 then
			equal(reward, nil, "no second gift today")
		elseif gap < Config.RETURN_DAYS then
			equal(reward, Rewards[3], `gift after {gap} days`)
		else
			equal(reward.gems, Rewards[3].gems + Config.RETURN.gems, `Gems after {gap} days`)
			equal(reward.edicts, Rewards[3].edicts + Config.RETURN.edicts, `Edicts after {gap} days`)
		end
		check(not Config.returning(save, NOW), `still returning after the claim ({gap} days)`)
	end
	-- The table rows are never changed by a return.
	local before = Rewards[7].gems
	local gift = Config.gift(7, true)
	equal(Rewards[7].gems, before, "gift must not change the table")
	equal(Config.gift(7, false), Rewards[7], "gift without a return")
	for count = 0, 15 do
		local text = Config.describe(count, true, true)
		check(#text <= 52, `returning describe({count}) is {#text} characters: "{text}"`)
		check(string.find(text, "Welcome back", 1, true) ~= nil, `returning describe({count}): "{text}"`)
		check(
			string.find(text, Config.formatReward(Config.gift(count % 7 + 1, true)), 1, true) ~= nil,
			`returning describe({count}) names the gift: "{text}"`
		)
		equal(Config.describe(count, false, true), Config.describe(count, false), "a taken gift is not a return")
	end
	equal(Config.formatReward(gift), `{gift.gems} Gems, {gift.edicts} Tickets`, "formatReward with two Edicts")
end

-- describe ---------------------------------------------------------------------------------------------

for count = 0, 15 do
	for _, claimable in { true, false } do
		local text = Config.describe(count, claimable)
		check(#text > 0 and #text <= 52, `describe({count}, {tostring(claimable)}) is {#text} characters: "{text}"`)
		check(
			(string.find(text, "to claim", 1, true) ~= nil) == claimable,
			`describe({count}, {tostring(claimable)}) reads "{text}"`
		)
		local day = count % 7 + 1
		check(string.find(text, `ay {day} of 7`, 1, true) ~= nil, `describe({count}) names day {day}: "{text}"`)
		check(
			string.find(text, Config.formatReward(Rewards[day]), 1, true) ~= nil,
			`describe({count}) names the gift: "{text}"`
		)
	end
end
equal(Config.describe(0, true), `Day 1 of 7: {Rewards[1].gems} Gems to claim`, "describe for a new player")
equal(Config.formatReward(Rewards[7]), `{Rewards[7].gems} Gems, {Rewards[7].edicts} Ticket`, "formatReward day 7")

-- Wiring -----------------------------------------------------------------------------------------------

local function has(source: string, text: string): boolean
	return string.find(source, text, 1, true) ~= nil
end
local server = fs.readFile("src/ServerScriptService/SignIn/SignIn.server.luau")
check(has(server, "local function onAction(player: Player, action: unknown)"), "the server must read only the action")
check(has(server, "SignInConfig.claim(save, os.time())"), "the server must read the day from its own clock")
local claimAt = string.find(server, "SignInConfig.claim(save, os.time())", 1, true)
local grantAt = string.find(server, "local paid = grantGems(player, reward.gems)", 1, true)
check(claimAt ~= nil and grantAt ~= nil and claimAt < grantAt, "a claim must be marked before the Gems are granted")
check(has(server, "save.dayId, save.count = dayId, count"), "a failed payment must be taken back")
check(has(server, "if claiming[player] then"), "two claims must not overlap")
check(has(server, "ACTION_COOLDOWN"), "the server must rate-limit requests")
check(
	has(server, "PlayerData.registerSection(SECTION_NAME, writeProfile)")
		and has(server, 'local SECTION_NAME = "signIn"'),
	"the server must save under `signIn`"
)
check(has(server, "PlayerData.releaseSection(player, SECTION_NAME)"), "the server must release its section on leave")
check(has(server, 'AnalyticsHook.record(player, "SignIn"'), "a sign-in is not recorded")
local _, serverEvents = string.gsub(server, "OnServerEvent", "")
equal(serverEvents, 1, "server remote handlers")

local schema = fs.readFile("src/ServerScriptService/Persistence/ProfileSchema.luau")
check(has(schema, "signIn: SignInConfig.SaveData,"), "ProfileSchema type")
check(has(schema, "signIn = SignInConfig.defaultSave()"), "ProfileSchema default")
check(has(schema, "signIn = SignInConfig.sanitize(data.signIn, os.time())"), "ProfileSchema sanitize")

local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AgendaUI.client.luau")
check(has(ui, "SignInRemotes.Actions.Claim"), "the Today board must offer the claim")
check(
	has(ui, "SignInConfig.describe(snapshot.count, snapshot.claimable, snapshot.returning)"),
	"the Today board must show the day"
)
check(
	has(server, "returning = SignInConfig.canClaim(save, now) and SignInConfig.returning(save, now)"),
	"the server must report a waiting return gift"
)
local returnAt = string.find(server, "local returning = SignInConfig.returning(save, os.time())", 1, true)
check(returnAt ~= nil and claimAt ~= nil and returnAt < claimAt, "the return must be read before the claim")
check(has(server, 'AnalyticsHook.record(player, "SignInReturn", 1)'), "a return gift is not recorded")
check(
	has(fs.readFile("src/ReplicatedStorage/Shared/AnalyticsFunnel.luau"), 'SignInReturn = "SignInReturn"'),
	"SignInReturn is not an analytics event"
)
check(
	has(ui, "requestSnapshot(SignInRemotes.FOLDER_NAME, SignInRemotes.ACTION, SignInRemotes.Actions.Refresh)"),
	"the Today board must ask for the day with only the refresh action"
)
check(has(ui, "(if signInWaiting then 1 else 0)"), "a waiting gift must light the dot")
local _, claimFires =
	string.gsub(ui, "SignInRemotes%.getRemote%(SignInRemotes%.ACTION%):FireServer%(SignInRemotes%.Actions%.Claim%)", "")
local _, allFires = string.gsub(ui, "SignInRemotes%.getRemote%(SignInRemotes%.ACTION%):FireServer", "")
check(claimFires == 1 and allFires == 1, "the client must send nothing but the claim action")

print(`signin: {#Rewards} days, {totalGems} Gems and {totalEdicts} Edict a cycle, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`signin: {#failures} problem(s)`)
	process.exit(1)
end
print("signin: OK")
