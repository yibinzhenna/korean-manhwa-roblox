--!strict

-- 簽到 Daily sign-in: one gift each UTC day the player signs in, walking a 7-day cycle that pays more each
-- day and then starts over (profile key `signIn`). A missed day does not set the cycle back. Pure rules;
-- the SignIn service (server) reads its own clock and pays. The client only asks to claim.

export type Reward = { gems: number, edicts: number }

export type SaveData = {
	dayId: number, -- the UTC day of the last sign-in; 0 = never
	count: number, -- sign-ins ever made
}

local SignInConfig = {
	SECONDS_PER_DAY = 86400,
	MAX_COUNT = 1e6,
	Rewards = {
		{ gems = 10, edicts = 0 },
		{ gems = 15, edicts = 0 },
		{ gems = 20, edicts = 0 },
		{ gems = 25, edicts = 0 },
		{ gems = 30, edicts = 0 },
		{ gems = 40, edicts = 0 },
		{ gems = 60, edicts = 1 },
	} :: { Reward },
}

local function isFiniteNumber(value: unknown): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

function SignInConfig.getDayId(now: number): number
	return math.max(0, math.floor(math.floor(now) / SignInConfig.SECONDS_PER_DAY))
end

-- os.time() of the next 00:00 UTC.
function SignInConfig.getResetTime(now: number): number
	return (SignInConfig.getDayId(now) + 1) * SignInConfig.SECONDS_PER_DAY
end

function SignInConfig.defaultSave(): SaveData
	return { dayId = 0, count = 0 }
end

-- Reads a stored `signIn` value. A missing or malformed value becomes the defaults. A day one ahead of this
-- server's clock is kept (another server's clock was past midnight), so that day is never paid twice; a
-- day further ahead is junk and is read as that one day ahead.
function SignInConfig.sanitize(data: unknown, now: number): SaveData
	local save = SignInConfig.defaultSave()
	if typeof(data) ~= "table" then
		return save
	end
	local raw = data :: any
	local dayId, count = raw.dayId, raw.count
	if not isFiniteNumber(dayId) or not isFiniteNumber(count) then
		return save
	end
	save.dayId = math.clamp(math.floor(dayId), 0, SignInConfig.getDayId(now) + 1)
	save.count = math.clamp(math.floor(count), 0, SignInConfig.MAX_COUNT)
	return save
end

-- The cycle day (1..#Rewards) that sign-in number `count` lands on.
function SignInConfig.cycleDay(count: number): number
	return (math.max(count, 1) - 1) % #SignInConfig.Rewards + 1
end

-- True when today's gift has not been taken.
function SignInConfig.canClaim(save: SaveData, now: number): boolean
	return save.dayId < SignInConfig.getDayId(now)
end

-- Signs in for today, in place, and returns the gift; nil when today's was already taken.
function SignInConfig.claim(save: SaveData, now: number): Reward?
	if not SignInConfig.canClaim(save, now) then
		return nil
	end
	save.dayId = SignInConfig.getDayId(now)
	save.count = math.min(save.count + 1, SignInConfig.MAX_COUNT)
	return SignInConfig.Rewards[SignInConfig.cycleDay(save.count)]
end

function SignInConfig.formatReward(reward: Reward): string
	if reward.edicts > 0 then
		return `{reward.gems} Gems, {reward.edicts} Edict`
	end
	return `{reward.gems} Gems`
end

-- One line for the Today board. `claimable` is canClaim as the server last reported it.
function SignInConfig.describe(count: number, claimable: boolean): string
	local total = #SignInConfig.Rewards
	local day = SignInConfig.cycleDay(count + 1)
	local reward = SignInConfig.formatReward(SignInConfig.Rewards[day])
	if claimable then
		return `Day {day} of {total}: {reward} to claim`
	end
	return `Signed in. Tomorrow, day {day} of {total}: {reward}`
end

return SignInConfig
