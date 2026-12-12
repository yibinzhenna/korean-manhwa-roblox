--!strict

-- Return gift verifier (`lune run tools/verify/returngift.luau`).
--
-- Loads Shared/OfflineGainsConfig and Persistence/OfflineGains (its other requires stubbed) and checks the
-- 歸來 Return gift: nothing under RETURN_MIN_DAYS, Gems per whole day up to RETURN_MAX_DAYS, junk times pay
-- nothing, a never-saved profile gets nothing, the welcome-back summary carries the gift, and PlayerData
-- pays it on load from the server's own clock.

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

local Config = luau.load(fs.readFile("src/ReplicatedStorage/Shared/OfflineGainsConfig.luau"), {
	debugName = "OfflineGainsConfig",
})()

local DAY = 86400
local MIN, MAX, PER = Config.RETURN_MIN_DAYS, Config.RETURN_MAX_DAYS, Config.RETURN_GEMS_PER_DAY

-- Rules ------------------------------------------------------------------------------------------------

check(MIN >= 1 and MIN == math.floor(MIN), "RETURN_MIN_DAYS must be a whole day or more")
check(MAX >= MIN and MAX == math.floor(MAX), "RETURN_MAX_DAYS must be at least RETURN_MIN_DAYS")
check(PER > 0 and PER == math.floor(PER), "RETURN_GEMS_PER_DAY must be a positive whole number")
-- Staying away must not beat playing: a day of Duels alone pays up to 60 Gems.
check(PER < 60, "a day away pays as much as a day of Duels")
check(MAX * PER <= 500, "the largest return gift is over 500 Gems")

local function gift(seconds: any): (number, number)
	return Config.returnGift(seconds)
end
for _, junk in { -1, -DAY * 10, 0 / 0, -math.huge, "3", true, {}, false } :: { any } do
	local gems, days = gift(junk)
	check(gems == 0 and days == 0, `returnGift({tostring(junk)}) must pay nothing`)
end
do
	local gems, days = gift(nil)
	check(gems == 0 and days == 0, "returnGift(nil) must pay nothing")
	gems, days = gift(math.huge)
	check(gems == MAX * PER and days == MAX, "returnGift(inf) pays the cap")
end
local last = 0
for hoursAway = 0, (MAX + 3) * 24 do
	local seconds = hoursAway * 3600
	local gems, days = gift(seconds)
	local whole = math.floor(hoursAway / 24)
	if whole < MIN then
		check(gems == 0 and days == 0, `{hoursAway}h away must pay nothing`)
	else
		equal(days, math.min(whole, MAX), `{hoursAway}h away days`)
		equal(gems, math.min(whole, MAX) * PER, `{hoursAway}h away Gems`)
	end
	check(gems >= last, `the gift shrinks at {hoursAway}h`)
	last = gems
end
equal((gift(MIN * DAY - 1)), 0, "one second short of the first gift")
equal((gift(MIN * DAY)), MIN * PER, "the first gift")
equal((gift(MAX * DAY * 100)), MAX * PER, "a very long absence")

-- OfflineGains ------------------------------------------------------------------------------------------

local stub = setmetatable({}, {
	__index = function(_, key: string): any
		return { __name = key }
	end,
})
local Shared = setmetatable({ OfflineGainsConfig = "OfflineGainsConfig" }, { __index = stub })
local fakeGame = {
	GetService = function(_: any, _name: string): any
		return setmetatable({ Shared = Shared }, { __index = stub })
	end,
}
local OfflineGains = luau.load(fs.readFile("src/ServerScriptService/Persistence/OfflineGains.luau"), {
	debugName = "OfflineGains",
	environment = {
		game = fakeGame,
		script = { Parent = stub },
		require = function(target: any): any
			return if target == "OfflineGainsConfig" then Config else {}
		end,
	},
})()

local NOW = 1800000000
local function profile(lastSeen: number): any
	return { lastSeen = lastSeen }
end
do
	local gems, days = OfflineGains.returnGift(profile(0), NOW)
	check(gems == 0 and days == 0, "a never-saved profile must get no gift")
	gems, days = OfflineGains.returnGift(profile(NOW + DAY * 30), NOW)
	check(gems == 0 and days == 0, "a lastSeen in the future must get no gift")
	gems, days = OfflineGains.returnGift(profile(NOW - 3 * DAY - 5), NOW)
	check(gems == 3 * PER and days == 3, "three days away")
	gems = OfflineGains.returnGift(profile(NOW - 60), NOW)
	equal(gems, 0, "a minute away")
end

local CAP = OfflineGains.MAX_SECONDS
check(OfflineGains.buildSummary(0, CAP, CAP) == nil, "no Qi and no gift must show no panel")
check(OfflineGains.buildSummary(0, CAP, CAP, 0, 0) == nil, "no Qi and a zero gift must show no panel")
do
	local plain = OfflineGains.buildSummary(500, 3600, CAP)
	check(plain ~= nil, "a Qi-only summary is missing")
	if plain then
		equal(plain.giftGems, 0, "Qi-only giftGems")
		equal(plain.giftDays, 0, "Qi-only giftDays")
		equal(plain.title, "You cultivated in seclusion", "Qi-only title")
		check(string.find(plain.text, "Gems", 1, true) == nil, "a Qi-only summary mentions Gems")
	end
	for _, qi in { 0, 12345 } do
		local summary = OfflineGains.buildSummary(qi, CAP, CAP, 3 * PER, 3)
		check(summary ~= nil, `a gift with {qi} Qi must show the panel`)
		if summary then
			equal(summary.giftGems, 3 * PER, "giftGems")
			equal(summary.giftDays, 3, "giftDays")
			equal(summary.qiGained, qi, "qiGained")
			check(string.find(summary.text, `after 3 days with {3 * PER} Gems`, 1, true) ~= nil, "gift text")
			check(#summary.text <= 240 and #summary.title <= 80, "the summary is longer than the client shows")
		end
	end
	local longest = OfflineGains.buildSummary(1e15, CAP * 3, CAP * 3, MAX * PER, MAX)
	check(longest ~= nil and #longest.text <= 240, "the longest summary is over the client's 240 characters")
end

-- Wiring ------------------------------------------------------------------------------------------------

local function squash(text: string): string
	return (string.gsub(text, "%s+", " "))
end
local playerData = squash(fs.readFile("src/ServerScriptService/Persistence/PlayerData.luau"))
check(
	string.find(playerData, "local giftGems, giftDays = OfflineGains.returnGift(profile, now)", 1, true) ~= nil,
	"PlayerData no longer asks OfflineGains for the return gift on load"
)
check(string.find(playerData, "profile.gems += giftGems", 1, true) ~= nil, "PlayerData no longer pays the return gift")
check(
	string.find(
		playerData,
		"summary = OfflineGains.buildSummary(qiGained, elapsed, capSeconds, giftGems, giftDays)",
		1,
		true
	) ~= nil,
	"PlayerData no longer puts the gift in the summary"
)
do
	local _, count = string.gsub(playerData, "returnGift", "")
	equal(count, 1, "PlayerData must pay the gift in one place")
	local loadAt = string.find(playerData, "local function loadSession", 1, true)
	local giftAt = string.find(playerData, "OfflineGains.returnGift", 1, true)
	local firedAt = string.find(playerData, "session.loadedEvent:Fire()", 1, true)
	check(
		loadAt and giftAt and firedAt and loadAt < giftAt and giftAt < firedAt,
		"the gift must be paid in loadSession before services read the profile"
	)
	check(
		string.find(playerData, "snapshot.lastSeen = os.time()", 1, true) ~= nil,
		"saves no longer move lastSeen, so the gift would repeat"
	)
end
-- The gift is decided on the server only.
for _, name in fs.readDir("src/StarterPlayer/StarterPlayerScripts") do
	local source = fs.readFile(`src/StarterPlayer/StarterPlayerScripts/{name}`)
	check(string.find(source, "returnGift", 1, true) == nil, `{name} computes the return gift`)
end
local ui = squash(fs.readFile("src/StarterPlayer/StarterPlayerScripts/WelcomeBackUI.client.luau"))
check(string.find(ui, "giftGems = math.floor(number(data.giftGems))", 1, true) ~= nil, "UI must read giftGems")
check(string.find(ui, "if summary.giftGems > 0 then statRow(", 1, true) ~= nil, "UI must show the gift row")
local info = fs.readFile("src/ReplicatedStorage/Shared/InfoContent.luau")
check(string.find(info, "OfflineGainsConfig.RETURN_GEMS_PER_DAY", 1, true) ~= nil, "help text must use the config")

print(`returngift: {PER} Gems a day from day {MIN} to day {MAX} (up to {MAX * PER}), {checks} checks`)
if #failures > 0 then
	for _, failure in failures do
		print(`  FAIL {failure}`)
	end
	process.exit(1)
end
print("returngift: OK")
