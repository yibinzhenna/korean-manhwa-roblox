--!strict

-- Play-time gift verifier (`lune run tools/verify/playtime.luau`).
--
-- Loads Shared/PlaytimeConfig and checks the 駐足 Play-time gifts: rising marks and a small daily total,
-- save sanitising, time counted across a UTC midnight, each gift paid once and only when reached, and that
-- the server counts the time on its own clock and reads nothing from the client but the action name.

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

local Config = load(`{ROOT}/Shared/PlaytimeConfig`)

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
local Tiers = Config.Tiers
local NOW = 20000 * DAY + 3600 -- 01:00 UTC on day 20000
local TODAY = Config.getDayId(NOW)

-- Tiers ------------------------------------------------------------------------------------------------

check(#Tiers >= 3, "fewer than 3 gifts")
local total = 0
for index, tier in Tiers do
	check(tier.minutes > 0 and tier.minutes == math.floor(tier.minutes), `tier {index} minutes`)
	check(tier.gems > 0 and tier.gems == math.floor(tier.gems), `tier {index} gems`)
	if index > 1 then
		check(tier.minutes > Tiers[index - 1].minutes, `tier {index} is not later than tier {index - 1}`)
		check(tier.gems >= Tiers[index - 1].gems, `tier {index} pays less than tier {index - 1}`)
	end
	total += tier.gems
end
check(Tiers[1].minutes <= 5, "the first gift should come within 5 minutes")
check(Tiers[#Tiers].minutes <= 120, "the last gift is over two hours away")
check(total <= 60, `{total} Gems a day is more than a day of Duels pays`)

equal(Config.getDayId(NOW), 20000, "getDayId")
equal(Config.getResetTime(NOW), 20001 * DAY, "getResetTime")
equal(Config.getDayId(-5), 0, "getDayId before the epoch")

-- reached / claimable ----------------------------------------------------------------------------------

for _, junk in { -1, 0 / 0, math.huge, "600", true, {} } :: { any } do
	equal(Config.reached(junk), 0, `reached({tostring(junk)})`)
end
equal(Config.reached(nil), 0, "reached(nil)")
for index, tier in Tiers do
	equal(Config.reached(tier.minutes * 60 - 1), index - 1, `reached just before tier {index}`)
	equal(Config.reached(tier.minutes * 60), index, `reached at tier {index}`)
	for claimed = 0, #Tiers + 1 do
		equal(
			Config.claimable(tier.minutes * 60, claimed),
			math.max(index - claimed, 0),
			`claimable at tier {index} with {claimed} paid`
		)
	end
end
equal(Config.reached(DAY), #Tiers, "reached after a whole day")
equal(Config.claimable(DAY, 0 / 0), #Tiers, "claimable with a junk paid count")
equal(Config.claimable(DAY, -4), #Tiers, "claimable with a negative paid count")

-- Save -------------------------------------------------------------------------------------------------

local default = Config.defaultSave()
equal(default.dayId, 0, "default dayId")
equal(default.seconds, 0, "default seconds")
equal(default.claimed, 0, "default claimed")
local function isDefault(save: any): boolean
	return save.dayId == 0 and save.seconds == 0 and save.claimed == 0
end
for name, junk in
	{
		string = "x",
		number = 5,
		empty = {},
		noSeconds = { dayId = TODAY, claimed = 0 },
		nanSeconds = { dayId = TODAY, seconds = 0 / 0, claimed = 0 },
		infClaimed = { dayId = TODAY, seconds = 5, claimed = math.huge },
		textDay = { dayId = "1", seconds = 5, claimed = 0 },
		fractionDay = { dayId = TODAY - 0.5, seconds = 5, claimed = 0 },
		zeroDay = { dayId = 0, seconds = 5, claimed = 0 },
		hugeDay = { dayId = Config.MAX_DAY_ID + 1, seconds = 5, claimed = 0 },
		futureDay = { dayId = TODAY + 1, seconds = 5, claimed = 0 },
	} :: { [string]: any }
do
	check(isDefault(Config.sanitize(junk, NOW)), `sanitize({name}) must give the defaults`)
end
check(isDefault(Config.sanitize(nil, NOW)), "sanitize(nil) must give the defaults")
do
	local raw = { dayId = TODAY, seconds = Tiers[2].minutes * 60 + 0.7, claimed = 1, extra = true }
	local save = Config.sanitize(raw, NOW)
	equal(save.dayId, TODAY, "sanitize keeps the day")
	equal(save.seconds, Tiers[2].minutes * 60, "sanitize floors the seconds")
	equal(save.claimed, 1, "sanitize keeps the paid count")
	check((save :: any).extra == nil and save ~= raw, "sanitize must build a fresh table")
	-- A paid count beyond what the seconds reach is cut back; it can never go negative.
	equal(Config.sanitize({ dayId = TODAY, seconds = 10, claimed = 3 }, NOW).claimed, 0, "paid beyond reached")
	equal(Config.sanitize({ dayId = TODAY, seconds = DAY * 9, claimed = 99 }, NOW).claimed, #Tiers, "paid cap")
	equal(Config.sanitize({ dayId = TODAY, seconds = DAY * 9, claimed = 0 }, NOW).seconds, DAY, "seconds cap")
	equal(Config.sanitize({ dayId = TODAY, seconds = -9, claimed = -2 }, NOW).seconds, 0, "negative seconds")
	equal(Config.sanitize({ dayId = TODAY, seconds = -9, claimed = -2 }, NOW).claimed, 0, "negative paid")
	-- Round trip.
	local again = Config.sanitize(Config.sanitize(raw, NOW), NOW)
	check(again.seconds == save.seconds and again.claimed == save.claimed, "sanitize must round-trip")
end

-- accrue -----------------------------------------------------------------------------------------------

do
	local save = Config.defaultSave()
	Config.accrue(save, 0, NOW)
	equal(save.dayId, TODAY, "first accrue stamps today")
	equal(save.seconds, 0, "first accrue starts at 0")
	Config.accrue(save, 90.5, NOW + 91)
	equal(save.seconds, 90.5, "accrue adds the elapsed time")
	for _, junk in { -30, 0 / 0, math.huge, -math.huge } do
		Config.accrue(save, junk, NOW + 100)
		equal(save.seconds, 90.5, `accrue({tostring(junk)}) must add nothing`)
	end
	Config.accrue(save, DAY * 3, NOW + 200)
	equal(save.seconds, DAY, "accrue caps at one day")

	-- Midnight: a new day starts the count and the gifts over; only the time since midnight carries.
	local late = { dayId = TODAY, seconds = 3000, claimed = 3 }
	Config.accrue(late, 600, (TODAY + 1) * DAY + 120)
	equal(late.dayId, TODAY + 1, "accrue rolls the day")
	equal(late.seconds, 120, "only the seconds since midnight carry over")
	equal(late.claimed, 0, "the gifts start over")
	local short = { dayId = TODAY, seconds = 3000, claimed = 3 }
	Config.accrue(short, 30, (TODAY + 1) * DAY + 120)
	equal(short.seconds, 30, "a short stretch after midnight counts in full")
	local away = { dayId = TODAY - 4, seconds = 3599, claimed = 2 }
	Config.accrue(away, 0, NOW)
	check(away.dayId == TODAY and away.seconds == 0 and away.claimed == 0, "a save from days ago starts over")
end

-- claim ------------------------------------------------------------------------------------------------

do
	local save = { dayId = TODAY, seconds = 0, claimed = 0 }
	equal(Config.claim(save), 0, "claim before any mark")
	equal(save.claimed, 0, "claim before any mark pays nothing")
	local paid = 0
	for index, tier in Tiers do
		save.seconds = tier.minutes * 60 - 1
		equal(Config.claim(save), 0, `claim just before tier {index}`)
		save.seconds = tier.minutes * 60
		local gems = Config.claim(save)
		equal(gems, tier.gems, `claim at tier {index}`)
		equal(save.claimed, index, `paid count after tier {index}`)
		equal(Config.claim(save), 0, `second claim at tier {index}`)
		paid += gems
	end
	equal(paid, total, "claiming one by one pays the day's total")
	save.seconds = DAY
	equal(Config.claim(save), 0, "claim after every gift")

	-- Several at once, from every starting point.
	for from = 0, #Tiers do
		for to = from, #Tiers do
			local batch = { dayId = TODAY, seconds = if to == 0 then 0 else Tiers[to].minutes * 60, claimed = from }
			local want = 0
			for index = from + 1, to do
				want += Tiers[index].gems
			end
			equal(Config.claim(batch), want, `claim tiers {from + 1}..{to}`)
			equal(batch.claimed, to, `paid count after tiers {from + 1}..{to}`)
		end
	end
	-- A paid count ahead of the seconds is never lowered and pays nothing.
	local ahead = { dayId = TODAY, seconds = 0, claimed = 2 }
	equal(Config.claim(ahead), 0, "claim with the paid count ahead")
	equal(ahead.claimed, 2, "claim never lowers the paid count")
	-- A whole day never pays more than the total.
	local day = Config.defaultSave()
	local earned = 0
	for second = 0, DAY, 37 do
		Config.accrue(day, 37, NOW - 3600 + math.min(second, DAY - 1))
		earned += Config.claim(day)
	end
	equal(earned, total, "a whole day of play pays exactly the total")
end

-- describe ---------------------------------------------------------------------------------------------

for claimed = 0, #Tiers do
	for seconds = 0, Tiers[#Tiers].minutes * 60 + 60, 7 do
		if claimed <= Config.reached(seconds) then
			local text = Config.describe(seconds, claimed)
			check(#text > 0 and #text <= 44, `describe({seconds}, {claimed}) is {#text} characters: "{text}"`)
			local waiting = Config.claimable(seconds, claimed)
			check(
				(string.find(text, "to claim", 1, true) ~= nil) == (waiting > 0),
				`describe({seconds}, {claimed}) reads "{text}" with {waiting} waiting`
			)
			check(string.find(text, " in 0 min", 1, true) == nil, `describe({seconds}, {claimed}) counts down to 0`)
		end
	end
end
equal(
	Config.describe(0, 0),
	`{Tiers[1].gems} Gems in {Tiers[1].minutes} min ({Tiers[1].minutes} min played)`,
	"describe at 0"
)
equal(Config.describe(DAY, #Tiers), "Every gift claimed today", "describe when done")
equal(
	Config.describe(Tiers[2].minutes * 60, 0),
	`{Tiers[1].gems + Tiers[2].gems} Gems to claim`,
	"describe two waiting"
)

-- Wiring -----------------------------------------------------------------------------------------------

local function has(source: string, text: string): boolean
	return string.find(source, text, 1, true) ~= nil
end
local server = fs.readFile("src/ServerScriptService/Playtime/Playtime.server.luau")
check(has(server, "local function onAction(player: Player, action: unknown)"), "the server must read only the action")
check(
	has(server, "os.clock()")
		and has(server, "PlaytimeConfig.accrue(save, now - (countedAt[player] or now), os.time())"),
	"the server must count the time on its own clock"
)
local claimAt = string.find(server, "PlaytimeConfig.claim(save)", 1, true)
local grantAt = string.find(server, "grantGems(player, gems)", 1, true)
check(
	claimAt ~= nil and grantAt ~= nil and claimAt < grantAt,
	"a claim must be marked paid before the Gems are granted"
)
check(has(server, "ACTION_COOLDOWN"), "the server must rate-limit requests")
check(
	has(server, "PlayerData.registerSection(SECTION_NAME, writeProfile)")
		and has(server, 'local SECTION_NAME = "playtime"'),
	"the server must save under `playtime`"
)
check(has(server, "PlayerData.releaseSection(player, SECTION_NAME)"), "the server must release its section on leave")
local _, serverEvents = string.gsub(server, "OnServerEvent", "")
equal(serverEvents, 1, "server remote handlers")

local schema = fs.readFile("src/ServerScriptService/Persistence/ProfileSchema.luau")
check(has(schema, "playtime = PlaytimeConfig.defaultSave()"), "ProfileSchema default")
check(has(schema, "playtime = PlaytimeConfig.sanitize(data.playtime, os.time())"), "ProfileSchema sanitize")

local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AgendaUI.client.luau")
check(has(ui, "PlaytimeRemotes.Actions.Claim"), "the Today board must offer the claim")
check(has(ui, "PlaytimeConfig.describe(seconds, snapshot.claimed)"), "the Today board must show the count")
check(
	has(ui, "requestSnapshot(PlaytimeRemotes.FOLDER_NAME, PlaytimeRemotes.ACTION, PlaytimeRemotes.Actions.Refresh)"),
	"the Today board must ask for the count with only the refresh action"
)
local _, claimFires = string.gsub(
	ui,
	"PlaytimeRemotes%.getRemote%(PlaytimeRemotes%.ACTION%):FireServer%(PlaytimeRemotes%.Actions%.Claim%)",
	""
)
local _, allFires = string.gsub(ui, "PlaytimeRemotes%.getRemote%(PlaytimeRemotes%.ACTION%):FireServer", "")
check(claimFires == 1 and allFires == 1, "the client must send nothing but the claim action")

print(`playtime: {#Tiers} gifts by {Tiers[#Tiers].minutes} min, {total} Gems a day, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`playtime: {#failures} problem(s)`)
	process.exit(1)
end
print("playtime: OK")
