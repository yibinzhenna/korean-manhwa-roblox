--!strict

-- 簽到 Daily sign-in: one gift each UTC day the player signs in, walking a 7-day cycle that pays more each
-- day and then starts over (profile key `signIn`). A missed day does not set the cycle back. Pure rules;
-- the SignIn service (server) reads its own clock and pays. The client only asks to claim.
--
-- 重出江湖 Return gift: a sign-in made RETURN_DAYS or more days after the last one also pays RETURN, added to
-- that day's gift. It reads the saved `dayId` only, so nothing new is saved; a first sign-in is not a return.

export type Reward = { gems: number, edicts: number }

export type SaveData = {
	dayId: number, -- the UTC day of the last sign-in; 0 = never
	count: number, -- sign-ins ever made
}

local SignInConfig = {
	SECONDS_PER_DAY = 86400,
	MAX_COUNT = 1e6,
	-- A whole cycle of sign-ins is skipped for it, and that cycle pays more in Gems and no less in Tickets,
	-- so staying away on purpose never pays (tools/verify/signin.luau).
	RETURN_DAYS = 7,
	RETURN = { gems = 100, edicts = 1 } :: Reward,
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

-- 重出江湖 True when a sign-in at `now` would be a return: the last one was RETURN_DAYS or more days ago.
function SignInConfig.returning(save: SaveData, now: number): boolean
	return save.dayId > 0 and SignInConfig.getDayId(now) - save.dayId >= SignInConfig.RETURN_DAYS
end

-- The gift of cycle day `day`, with the return gift added when `returning`.
function SignInConfig.gift(day: number, returning: boolean): Reward
	local reward = SignInConfig.Rewards[day]
	if not returning then
		return reward
	end
	local extra = SignInConfig.RETURN
	return { gems = reward.gems + extra.gems, edicts = reward.edicts + extra.edicts }
end

-- Signs in for today, in place, and returns the gift; nil when today's was already taken.
function SignInConfig.claim(save: SaveData, now: number): Reward?
	if not SignInConfig.canClaim(save, now) then
		return nil
	end
	local returning = SignInConfig.returning(save, now)
	save.dayId = SignInConfig.getDayId(now)
	save.count = math.min(save.count + 1, SignInConfig.MAX_COUNT)
	return SignInConfig.gift(SignInConfig.cycleDay(save.count), returning)
end

function SignInConfig.formatReward(reward: Reward): string
	if reward.edicts > 0 then
		return `{reward.gems} Gems, {reward.edicts} {if reward.edicts == 1 then "Ticket" else "Tickets"}`
	end
	return `{reward.gems} Gems`
end

-- One line for the Today board. `claimable` is canClaim and `returning` is `returning`, as the server last
-- reported them.
function SignInConfig.describe(count: number, claimable: boolean, returning: boolean?): string
	local total = #SignInConfig.Rewards
	local day = SignInConfig.cycleDay(count + 1)
	if claimable and returning == true then
		return `Welcome back! Day {day} of {total}: {SignInConfig.formatReward(SignInConfig.gift(day, true))}`
	end
	local reward = SignInConfig.formatReward(SignInConfig.Rewards[day])
	if claimable then
		return `Day {day} of {total}: {reward} to claim`
	end
	return `Signed in. Tomorrow, day {day} of {total}: {reward}`
end

return SignInConfig
