--!strict

-- Gift codes verifier (`lune run tools/verify/redeem.luau`).
--
-- Loads Shared/RedeemConfig and checks the code list (well-formed, unique, bounded rewards), text
-- normalisation, once-per-player redemption, expiry, save sanitising, and that the server script pays
-- only after RedeemConfig.redeem accepts the code.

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

local Config = luau.load(fs.readFile("src/ReplicatedStorage/Shared/RedeemConfig.luau"), {
	debugName = "RedeemConfig",
})()

local NOW = 1800000000

-- The list ---------------------------------------------------------------------------------------------

local seen: { [string]: boolean } = {}
check(#Config.Codes > 0, "there must be at least one code")
for _, entry in Config.Codes do
	local code = entry.code
	check(not seen[code], `code {code} repeats`)
	seen[code] = true
	equal(Config.normalize(code), code, `code {code} must be upper-case letters and digits`)
	equal(Config.get(code), entry, `get {code}`)
	local total = 0
	for currency, cap in Config.MAX_REWARD do
		local amount = entry.reward[currency]
		check(
			typeof(amount) == "number" and amount >= 0 and amount == math.floor(amount) and amount <= cap,
			`{code} {currency} must be a whole number in 0..{cap}`
		)
		total += if typeof(amount) == "number" then amount else 0
	end
	for currency in entry.reward do
		check(Config.MAX_REWARD[currency] ~= nil, `{code} pays unknown currency {currency}`)
	end
	check(total > 0, `{code} pays nothing`)
	check(#Config.formatReward(entry.reward) > 0, `{code} reward has no text`)
	check(entry.expiresAt == nil or typeof(entry.expiresAt) == "number", `{code} expiresAt must be a number`)
end

-- Text -------------------------------------------------------------------------------------------------

equal(Config.normalize(" wel come "), "WELCOME", "case and spaces are ignored")
equal(Config.normalize(""), nil, "empty text")
equal(Config.normalize("   "), nil, "blank text")
equal(Config.normalize("WEL-COME"), nil, "punctuation")
equal(Config.normalize(42), nil, "number input")
equal(Config.normalize(nil), nil, "nil input")
equal(Config.normalize({ "WELCOME" }), nil, "table input")
equal(
	Config.normalize(string.rep("A", Config.MAX_CODE_LENGTH)),
	string.rep("A", Config.MAX_CODE_LENGTH),
	"longest code"
)
equal(Config.normalize(string.rep("A", Config.MAX_CODE_LENGTH + 1)), nil, "too long a code")
equal(Config.normalize(string.rep(" ", Config.MAX_INPUT_LENGTH + 1)), nil, "too long an input")

-- Redeeming --------------------------------------------------------------------------------------------

local first = Config.Codes[1]
do
	local save = Config.createDefault()
	local outcome, entry = Config.check(save, first.code, NOW)
	equal(outcome, "ok", "check of a fresh code")
	equal(entry, first, "check returns the entry")
	equal(next(save.used), nil, "check changes nothing")

	outcome, entry = Config.redeem(save, string.lower(first.code), NOW)
	equal(outcome, "ok", "first redeem")
	equal(entry, first, "redeem returns the entry")
	equal(save.used[first.code], true, "redeem marks the code used")
	equal(Config.redeem(save, first.code, NOW), "used", "second redeem is refused")
	equal(Config.redeem(save, ` {first.code} `, NOW + 1), "used", "second redeem with spaces is refused")

	equal(Config.redeem(save, "NOSUCHCODE", NOW), "unknown", "unknown code")
	equal(Config.redeem(save, 7, NOW), "unknown", "non-text code")
	equal(save.used.NOSUCHCODE, nil, "an unknown code is not recorded")

	-- Every code can be used once by one player.
	for index = 2, #Config.Codes do
		local other = Config.Codes[index]
		local expected = if other.expiresAt and NOW >= other.expiresAt then "expired" else "ok"
		equal(Config.redeem(save, other.code, NOW), expected, `{other.code} after {first.code}`)
	end

	local copy = Config.sanitize(save)
	check(copy ~= save and copy.used ~= save.used, "sanitize returns a copy")
	equal(Config.redeem(copy, first.code, NOW), "used", "a used code stays used after a save round trip")
end

do
	-- Expiry, on a copy of the first code.
	local save = Config.createDefault()
	local saved = first.expiresAt
	first.expiresAt = NOW
	equal(Config.redeem(save, first.code, NOW - 1), "ok", "one second before expiry")
	save = Config.createDefault()
	equal(Config.redeem(save, first.code, NOW), "expired", "at expiry")
	equal(save.used[first.code], nil, "an expired code is not recorded")
	first.expiresAt = saved
end

for _, outcome in { "ok", "used", "expired", "unknown" } do
	check(#Config.message(outcome, first) >= 10, `message for {outcome}`)
end
check(string.find(Config.message("ok", first), Config.formatReward(first.reward), 1, true), "ok message names the gift")

-- Live codes -------------------------------------------------------------------------------------------

do
	local cap = Config.MAX_REWARD
	local builtIn = Config.Codes[1].code
	local live = Config.sanitizeLive({
		SPRING = { gems = 100, edicts = 1, expiresAt = NOW + 100 },
		BIG = { coins = 1e9, gems = 1e9, edicts = 1e9 },
		FRACTION = { gems = 10.9 },
		OLD = { gems = 5, expiresAt = NOW - 1 },
		[builtIn] = { gems = cap.gems },
		lower = { gems = 5 },
		["BAD CODE"] = { gems = 5 },
		EMPTY = {},
		NEGATIVE = { gems = -5, coins = 0 / 0 },
		NOTTABLE = 5,
		BADEXPIRY = { gems = 5, expiresAt = "soon" },
		NANEXPIRY = { gems = 5, expiresAt = 0 / 0 },
		[7] = { gems = 5 },
	})
	local count = 0
	for name, entry in live do
		count += 1
		equal(entry.code, name, `live {name} code`)
		for currency, limit in cap do
			local amount = entry.reward[currency]
			check(amount >= 0 and amount <= limit and amount == math.floor(amount), `live {name} {currency} in bounds`)
		end
	end
	equal(count, 4, "only well-formed live codes are kept")
	check(live.SPRING and live.SPRING.reward.gems == 100 and live.SPRING.reward.edicts == 1, "live reward is read")
	equal(live.SPRING.reward.coins, 0, "a missing currency is 0")
	equal(live.SPRING.expiresAt, NOW + 100, "live expiry is read")
	check(
		live.BIG.reward.coins == cap.coins and live.BIG.reward.gems == cap.gems and live.BIG.reward.edicts == cap.edicts,
		"a live reward is capped at MAX_REWARD"
	)
	equal(live.FRACTION.reward.gems, 10, "a live amount is floored")
	equal(live[builtIn], nil, "a live code cannot replace a built-in one")
	for _, bad in { false, 5, "x", {} } :: { any } do
		equal(next(Config.sanitizeLive(bad)), nil, "a bad live list is empty")
	end
	equal(next(Config.sanitizeLive(nil)), nil, "a missing live list is empty")

	local many = {}
	for index = 1, Config.MAX_LIVE_CODES + 20 do
		many[string.format("C%03d", index)] = { gems = 1 }
	end
	local kept = 0
	for _ in Config.sanitizeLive(many) do
		kept += 1
	end
	equal(kept, Config.MAX_LIVE_CODES, "live codes are capped at MAX_LIVE_CODES")
	check(Config.sanitizeLive(many).C001 ~= nil, "the cap keeps the first codes in order")

	-- Redeeming a live code
	local save = Config.createDefault()
	equal((Config.check(save, "spring", NOW)), "unknown", "a live code is unknown without the live list")
	equal((Config.check(save, "spring", NOW, live)), "ok", "a live code is found in the live list")
	equal((Config.check(save, "old", NOW, live)), "expired", "an expired live code")
	local outcome, entry = Config.redeem(save, " Spring ", NOW, live)
	check(outcome == "ok" and entry == live.SPRING, "a live code redeems")
	equal((Config.redeem(save, "SPRING", NOW, live)), "used", "a live code redeems once")
	equal((Config.redeem(save, "SPRING", NOW, {})), "unknown", "a withdrawn live code is unknown")
	equal(Config.sanitize(save).used.SPRING, true, "a used live code is saved")
	local builtOutcome, builtEntry = Config.check(Config.createDefault(), builtIn, NOW, { [builtIn] = live.BIG })
	check(builtOutcome == "ok" and builtEntry == Config.Codes[1], "the built-in code wins at lookup too")
	-- A full record refuses new codes instead of paying one it cannot remember.
	local full = Config.createDefault()
	for index = 1, Config.MAX_USED - 1 do
		full.used[string.format("U%03d", index)] = true
	end
	equal((Config.redeem(full, "SPRING", NOW, live)), "ok", "the last free slot can be used")
	local fullOutcome = Config.redeem(full, "BIG", NOW, live)
	equal(fullOutcome, "full", "a full record refuses a new code")
	equal(full.used.BIG, nil, "a refused code is not marked used")
	equal((Config.redeem(full, "SPRING", NOW, live)), "used", "a full record still knows its codes")
	check(#Config.message("full", live.BIG) >= 10, "message for full")
	local fullCount = 0
	for _ in Config.sanitize(full).used do
		fullCount += 1
	end
	equal(fullCount, Config.MAX_USED, "a full record survives a save whole")
	check(Config.LIVE_REFRESH_SECONDS >= 60, "live codes must not be read more than once a minute")
end

-- Saves ------------------------------------------------------------------------------------------------

equal(next(Config.sanitize(nil).used), nil, "missing save")
equal(next(Config.sanitize("x").used), nil, "text save")
equal(next(Config.sanitize({ used = 3 }).used), nil, "bad used table")
do
	local save = Config.sanitize({
		used = { [first.code] = true, RETIRED1 = true, lower = true, ["BAD CODE"] = true, FALSE = false, [5] = true },
	})
	equal(save.used[first.code], true, "known code kept")
	equal(save.used.RETIRED1, true, "retired code kept")
	equal(save.used.lower, nil, "lower-case key dropped")
	equal(save.used["BAD CODE"], nil, "spaced key dropped")
	equal(save.used.FALSE, nil, "false value dropped")
	equal(save.used[5], nil, "number key dropped")

	local many = {}
	for index = 1, Config.MAX_USED + 50 do
		many[`C{index}`] = true
	end
	local count = 0
	for _ in Config.sanitize({ used = many }).used do
		count += 1
	end
	equal(count, Config.MAX_USED, "used record is capped")
end

-- Wiring -----------------------------------------------------------------------------------------------

local server = fs.readFile("src/ServerScriptService/Redeem/Redeem.server.luau")
local schema = fs.readFile("src/ServerScriptService/Persistence/ProfileSchema.luau")
local client = fs.readFile("src/StarterPlayer/StarterPlayerScripts/RedeemUI.client.luau")
local function has(source: string, text: string): boolean
	return string.find(source, text, 1, true) ~= nil
end
local redeemAt = string.find(server, "RedeemConfig.redeem(save, text, os.time(), liveCodes)", 1, true)
local grantAt = string.find(server, "grantReward(player, entry.reward)", 1, true)
check(redeemAt ~= nil and grantAt ~= nil and redeemAt < grantAt, "server must mark the code used before paying")
check(has(server, 'if outcome == "ok" and entry then'), "server pays only on an ok outcome")
check(has(server, "REQUEST_COOLDOWN"), "server rate-limits requests")
check(has(server, "liveCodes = RedeemConfig.sanitizeLive(result)"), "live codes must go through sanitizeLive")
check(has(server, "RedeemConfig.redeem(save, text, os.time(), liveCodes)"), "server must look in the live list")
check(
	has(server, "GetDataStore(RedeemConfig.LIVE_STORE):GetAsync(RedeemConfig.LIVE_KEY)"),
	"server reads live codes from the configured store"
)
check(not has(server, "SetAsync") and not has(server, "UpdateAsync"), "the server must never write the live list")
check(has(server, "PlayerData.registerSection(SECTION_NAME, writeProfile)"), "server registers its section")
check(has(server, "PlayerData.releaseSection(player, SECTION_NAME)"), "server releases its section")
check(has(schema, "redeem = RedeemConfig.sanitize(data.redeem)"), "ProfileSchema sanitizes the redeem key")
check(has(schema, "redeem = RedeemConfig.createDefault()"), "ProfileSchema has a default redeem key")
check(has(client, "requestRemote:FireServer(input.Text)"), "client sends only the typed text")
check(not has(client, "reward"), "client must not handle rewards")

print(`redeem: {#Config.Codes} codes, {checks} checks`)
if #failures > 0 then
	for _, failure in failures do
		print("  FAIL " .. failure)
	end
	process.exit(1)
end
print("redeem: OK")
