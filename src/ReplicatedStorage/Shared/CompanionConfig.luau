--!strict

-- 結義 Sworn Companions: arena waves pay more Coins while Roblox friends are in the same server.
-- The server counts the friends (Companions.server) and publishes the count as a Player attribute; the
-- arena reads it when a wave pays (AutoBattleService). Nothing is saved and the client decides nothing.

local CompanionConfig = {
	-- Set by the server on each Player: how many of their Roblox friends are in this server.
	COUNT_ATTRIBUTE = "CompanionCount",
	-- Friends past this many add nothing.
	MAX_COMPANIONS = 3,
	-- Share of a wave's Coins added per friend.
	BONUS_PER_COMPANION = 0.1,
}

-- A whole number of counted friends from 0 to MAX_COMPANIONS, whatever is passed in.
function CompanionConfig.readCount(value: unknown): number
	if type(value) ~= "number" or value ~= value then
		return 0
	end
	return math.clamp(math.floor(value), 0, CompanionConfig.MAX_COMPANIONS)
end

-- 0 with no friend here, up to MAX_COMPANIONS * BONUS_PER_COMPANION.
function CompanionConfig.bonus(count: unknown): number
	return CompanionConfig.readCount(count) * CompanionConfig.BONUS_PER_COMPANION
end

-- A wave's Coins with the bonus, rounded down. Never less than `coins`.
function CompanionConfig.scaleCoins(coins: number, count: unknown): number
	local counted = CompanionConfig.readCount(count)
	if counted == 0 or type(coins) ~= "number" or coins ~= coins or coins <= 0 then
		return coins
	end
	-- Whole-number math: 0.1 has no exact float, and 10 * 1.1 must be 11.
	local percent = math.floor(CompanionConfig.BONUS_PER_COMPANION * 100 + 0.5) * counted
	return coins + math.floor(coins * percent / 100)
end

-- "2 friends here · +20% arena Coins"
function CompanionConfig.describe(count: unknown): string
	local counted = CompanionConfig.readCount(count)
	local percent = math.floor(CompanionConfig.bonus(counted) * 100 + 0.5)
	if counted == 0 then
		local each = math.floor(CompanionConfig.BONUS_PER_COMPANION * 100 + 0.5)
		return `No friends here · each adds +{each}% arena Coins`
	end
	return `{counted} {if counted == 1 then "friend" else "friends"} here · +{percent}% arena Coins`
end

return CompanionConfig
