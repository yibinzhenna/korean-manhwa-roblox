--!strict

-- 禮券 Gift codes: the list of codes, what each pays, and the saved record of which codes a player has used
-- (profile key `redeem`). Pure: no services, no clock of its own.
--
-- A code is public (posted with an update), so the only rules are: it must be in `Codes`, not past its
-- `expiresAt`, and used at most once per player. To add a code, append an entry; to retire one, give it an
-- `expiresAt` in the past rather than deleting it, so tools/verify/redeem.luau keeps checking it.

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

-- "ok", "unknown", "expired" or "used".
export type Outcome = string

local RedeemConfig = {}

RedeemConfig.MAX_CODE_LENGTH = 24
-- Longest text the server will even look at.
RedeemConfig.MAX_INPUT_LENGTH = 64
-- Most codes one save keeps on record.
RedeemConfig.MAX_USED = 200
-- Largest single payout per currency; tools/verify/redeem.luau holds every code to it.
RedeemConfig.MAX_REWARD = { coins = 20000, gems = 300, edicts = 10 } :: Reward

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

-- Checks the typed text against the list and the save. Changes nothing.
function RedeemConfig.check(save: SaveData, input: unknown, now: number): (Outcome, Code?)
	local code = RedeemConfig.normalize(input)
	local entry = if code then byCode[code] else nil
	if not entry then
		return "unknown", nil
	end
	if save.used[entry.code] then
		return "used", entry
	end
	if entry.expiresAt and now >= entry.expiresAt then
		return "expired", entry
	end
	return "ok", entry
end

-- Marks the code used when `check` allows it and returns the entry to pay out.
function RedeemConfig.redeem(save: SaveData, input: unknown, now: number): (Outcome, Code?)
	local outcome, entry = RedeemConfig.check(save, input, now)
	if outcome == "ok" and entry then
		save.used[entry.code] = true
	end
	return outcome, entry
end

-- "1000 Coins · 100 Gems · 2 Edicts"
function RedeemConfig.formatReward(reward: Reward): string
	local parts = {}
	if reward.coins > 0 then
		table.insert(parts, `{reward.coins} Coins`)
	end
	if reward.gems > 0 then
		table.insert(parts, `{reward.gems} Gems`)
	end
	if reward.edicts > 0 then
		table.insert(parts, `{reward.edicts} {if reward.edicts == 1 then "Edict" else "Edicts"}`)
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
	end
	return "No gift answers to that code."
end

return RedeemConfig
