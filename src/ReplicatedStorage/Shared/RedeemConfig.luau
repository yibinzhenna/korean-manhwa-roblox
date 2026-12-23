--!strict

-- 禮券 Gift codes: the list of codes, what each pays, and the saved record of which codes a player has used
-- (profile key `redeem`). Pure: no services, no clock of its own.
--
-- A code is public (posted with an update), so the only rules are: it must be in `Codes`, not past its
-- `expiresAt`, and used at most once per player. To add a code, append an entry; to retire one, give it an
-- `expiresAt` in the past rather than deleting it, so tools/verify/redeem.luau keeps checking it.

-- Live codes: codes can also be added without a code release. The server reads the key LIVE_KEY of the data
-- store LIVE_STORE at start and every LIVE_REFRESH_SECONDS, as `{ [CODE] = { coins, gems, edicts, expiresAt } }`.
-- To post one, run in the Studio command bar of the published place (replaces the whole live list):
--   game:GetService("DataStoreService"):GetDataStore("LiveConfigV1"):SetAsync("giftCodes", {
--       SPRING = { gems = 100, edicts = 1, expiresAt = os.time() + 14 * 86400 },
--   })
-- Whatever is stored goes through `sanitizeLive`: rewards are capped at MAX_REWARD, a bad entry is dropped,
-- and a code in `Codes` below always wins over a live one of the same name.

export type Reward = {
	coins: number,
	gems: number,
	edicts: number,
}

export type Code = {
	-- Upper-case letters and digits only; this is what players type (case and spaces are ignored).
	code: string,
	reward: Reward,
	-- Unix time after which the code no longer works. Nil = never expires.
	expiresAt: number?,
}

-- Which codes the player has used. Codes that were later retired stay in the record.
export type SaveData = {
	used: { [string]: boolean },
}

-- "ok", "unknown", "expired", "used" or "full" (the save already records MAX_USED codes).
export type Outcome = string

local RedeemConfig = {}

RedeemConfig.MAX_CODE_LENGTH = 24
-- Longest text the server will even look at.
RedeemConfig.MAX_INPUT_LENGTH = 64
-- Most codes one save keeps on record.
RedeemConfig.MAX_USED = 200
-- Largest single payout per currency; tools/verify/redeem.luau holds every code to it.
RedeemConfig.MAX_REWARD = { coins = 20000, gems = 300, edicts = 10 } :: Reward

RedeemConfig.LIVE_STORE = "LiveConfigV1"
RedeemConfig.LIVE_KEY = "giftCodes"
RedeemConfig.LIVE_REFRESH_SECONDS = 300
-- Most live codes read from the store; the rest are ignored.
RedeemConfig.MAX_LIVE_CODES = 50

RedeemConfig.Codes = {
	{ code = "WELCOME", reward = { coins = 1000, gems = 100, edicts = 2 } },
	{ code = "MURIM", reward = { coins = 3000, gems = 50, edicts = 0 } },
} :: { Code }

local byCode: { [string]: Code } = {}
for _, entry in RedeemConfig.Codes do
	byCode[entry.code] = entry
end

-- What the player typed, as a code: upper case with spaces removed. Nil when it cannot be a code.
function RedeemConfig.normalize(input: unknown): string?
	if typeof(input) ~= "string" or #input > RedeemConfig.MAX_INPUT_LENGTH then
		return nil
	end
	local code = string.upper((string.gsub(input, "%s+", "")))
	if #code == 0 or #code > RedeemConfig.MAX_CODE_LENGTH or string.find(code, "[^A-Z0-9]") then
		return nil
	end
	return code
end

function RedeemConfig.get(code: string): Code?
	return byCode[code]
end

local function liveAmount(value: unknown, cap: number): number
	if type(value) ~= "number" or value ~= value or value <= 0 then
		return 0
	end
	return math.min(math.floor(value), cap)
end

-- The live code list as read from the data store, made safe: { [CODE]: Code }. Entries that are not a
-- well-formed code, pay nothing, have a bad `expiresAt`, or share a name with a code in `Codes` are dropped;
-- each currency is capped at MAX_REWARD. Codes are taken in alphabetical order up to MAX_LIVE_CODES.
function RedeemConfig.sanitizeLive(data: unknown): { [string]: Code }
	local live: { [string]: Code } = {}
	if type(data) ~= "table" then
		return live
	end
	local names: { string } = {}
	for key in data :: { [unknown]: unknown } do
		if type(key) == "string" and RedeemConfig.normalize(key) == key and not byCode[key] then
			table.insert(names, key)
		end
	end
	table.sort(names)
	local kept = 0
	for _, name in names do
		if kept >= RedeemConfig.MAX_LIVE_CODES then
			break
		end
		local raw = (data :: any)[name]
		if type(raw) ~= "table" then
			continue
		end
		local expiresAt = raw.expiresAt
		if expiresAt ~= nil and (type(expiresAt) ~= "number" or expiresAt ~= expiresAt) then
			continue
		end
		local reward: Reward = {
			coins = liveAmount(raw.coins, RedeemConfig.MAX_REWARD.coins),
			gems = liveAmount(raw.gems, RedeemConfig.MAX_REWARD.gems),
			edicts = liveAmount(raw.edicts, RedeemConfig.MAX_REWARD.edicts),
		}
		if reward.coins + reward.gems + reward.edicts <= 0 then
			continue
		end
		live[name] = { code = name, reward = reward, expiresAt = expiresAt }
		kept += 1
	end
	return live
end

function RedeemConfig.createDefault(): SaveData
	return { used = {} }
end

function RedeemConfig.sanitize(data: unknown): SaveData
	local save = RedeemConfig.createDefault()
	if typeof(data) ~= "table" or typeof((data :: any).used) ~= "table" then
		return save
	end
	local kept = 0
	for key, value in (data :: any).used do
		if kept >= RedeemConfig.MAX_USED then
			break
		end
		if value == true and typeof(key) == "string" and RedeemConfig.normalize(key) == key then
			save.used[key] = true
			kept += 1
		end
	end
	return save
end

-- Checks the typed text against the list (and the live list, when given) and the save. Changes nothing.
function RedeemConfig.check(save: SaveData, input: unknown, now: number, live: { [string]: Code }?): (Outcome, Code?)
	local code = RedeemConfig.normalize(input)
	local entry = if code then byCode[code] or (if live then live[code] else nil) else nil
	if not entry then
		return "unknown", nil
	end
	if save.used[entry.code] then
		return "used", entry
	end
	if entry.expiresAt and now >= entry.expiresAt then
		return "expired", entry
	end
	-- The record holds MAX_USED codes; one more would be dropped on save and could then be used twice.
	local count = 0
	for _ in save.used do
		count += 1
	end
	if count >= RedeemConfig.MAX_USED then
		return "full", entry
	end
	return "ok", entry
end

-- Marks the code used when `check` allows it and returns the entry to pay out.
function RedeemConfig.redeem(save: SaveData, input: unknown, now: number, live: { [string]: Code }?): (Outcome, Code?)
	local outcome, entry = RedeemConfig.check(save, input, now, live)
	if outcome == "ok" and entry then
		save.used[entry.code] = true
	end
	return outcome, entry
end

-- "1000 Coins · 100 Gems · 2 Tickets"
function RedeemConfig.formatReward(reward: Reward): string
	local parts = {}
	if reward.coins > 0 then
		table.insert(parts, `{reward.coins} Coins`)
	end
	if reward.gems > 0 then
		table.insert(parts, `{reward.gems} Gems`)
	end
	if reward.edicts > 0 then
		table.insert(parts, `{reward.edicts} {if reward.edicts == 1 then "Ticket" else "Tickets"}`)
	end
	return table.concat(parts, " · ")
end

function RedeemConfig.message(outcome: Outcome, entry: Code?): string
	if outcome == "ok" and entry then
		return `Gift received: {RedeemConfig.formatReward(entry.reward)}.`
	elseif outcome == "used" then
		return "You have already used this code."
	elseif outcome == "expired" then
		return "This code has expired."
	elseif outcome == "full" then
		return "You cannot use any more gift codes."
	end
	return "No gift answers to that code."
end

return RedeemConfig
