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
local redeemAt = string.find(server, "RedeemConfig.redeem(save, text, os.time())", 1, true)
local grantAt = string.find(server, "grantReward(player, entry.reward)", 1, true)
check(redeemAt ~= nil and grantAt ~= nil and redeemAt < grantAt, "server must mark the code used before paying")
check(has(server, 'if outcome == "ok" and entry then'), "server pays only on an ok outcome")
check(has(server, "REQUEST_COOLDOWN"), "server rate-limits requests")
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
