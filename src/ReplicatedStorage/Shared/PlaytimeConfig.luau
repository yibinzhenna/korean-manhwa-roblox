--!strict

-- 駐足 Play-time gifts: staying in the game pays a small Gem gift at a few marks each UTC day (profile key
-- `playtime`). Pure rules; the Playtime service (server) counts the seconds on its own clock and pays. The
-- client only asks to claim and shows the count.

export type Tier = { minutes: number, gems: number }

export type SaveData = {
	dayId: number, -- 0 = never played
	-- Seconds played on `dayId`, and how many Tiers were paid.
	seconds: number,
	claimed: number,
}

local PlaytimeConfig = {
	SECONDS_PER_DAY = 86400,
	MAX_DAY_ID = 1e7,
	Tiers = {
		{ minutes = 5, gems = 5 },
		{ minutes = 15, gems = 10 },
		{ minutes = 30, gems = 15 },
		{ minutes = 60, gems = 20 },
	} :: { Tier },
}

local function isFiniteNumber(value: unknown): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

function PlaytimeConfig.getDayId(now: number): number
	return math.max(0, math.floor(math.floor(now) / PlaytimeConfig.SECONDS_PER_DAY))
end

-- os.time() of the next 00:00 UTC.
function PlaytimeConfig.getResetTime(now: number): number
	return (PlaytimeConfig.getDayId(now) + 1) * PlaytimeConfig.SECONDS_PER_DAY
end

function PlaytimeConfig.defaultSave(): SaveData
	return { dayId = 0, seconds = 0, claimed = 0 }
end

-- Reads a stored `playtime` value. A missing or malformed value, or one stamped with a day that has not
-- begun on this server's clock, becomes the defaults.
function PlaytimeConfig.sanitize(data: unknown, now: number): SaveData
	local save = PlaytimeConfig.defaultSave()
	if typeof(data) ~= "table" then
		return save
	end
	local raw = data :: any
	local dayId, seconds, claimed = raw.dayId, raw.seconds, raw.claimed
	if not isFiniteNumber(dayId) or not isFiniteNumber(seconds) or not isFiniteNumber(claimed) then
		return save
	end
	if dayId ~= math.floor(dayId) or dayId < 1 or dayId > PlaytimeConfig.MAX_DAY_ID then
		return save
	end
	if dayId > PlaytimeConfig.getDayId(now) then
		return save
	end
	save.dayId = dayId
	save.seconds = math.clamp(math.floor(seconds), 0, PlaytimeConfig.SECONDS_PER_DAY)
	-- A tier is only ever paid once its mark is reached.
	save.claimed = math.clamp(math.floor(claimed), 0, PlaytimeConfig.reached(save.seconds))
	return save
end

-- How many Tiers `seconds` of play have reached.
function PlaytimeConfig.reached(seconds: unknown): number
	if not isFiniteNumber(seconds) then
		return 0
	end
	local count = 0
	for index, tier in PlaytimeConfig.Tiers do
		if (seconds :: number) >= tier.minutes * 60 then
			count = index
		end
	end
	return count
end

-- Adds `elapsed` seconds that ended at `now`, in place. A new UTC day starts the count and the gifts over,
-- and only the seconds played since midnight carry into it.
function PlaytimeConfig.accrue(save: SaveData, elapsed: number, now: number)
	local played = if isFiniteNumber(elapsed) then math.max(elapsed, 0) else 0
	local today = PlaytimeConfig.getDayId(now)
	if save.dayId ~= today then
		save.dayId = today
		save.seconds = 0
		save.claimed = 0
		played = math.min(played, math.max(now - today * PlaytimeConfig.SECONDS_PER_DAY, 0))
	end
	save.seconds = math.min(save.seconds + played, PlaytimeConfig.SECONDS_PER_DAY)
end

-- Gifts reached and not yet paid.
function PlaytimeConfig.claimable(seconds: unknown, claimed: unknown): number
	local paid = if isFiniteNumber(claimed) then math.max(math.floor(claimed :: number), 0) else 0
	return math.max(PlaytimeConfig.reached(seconds) - paid, 0)
end

-- Marks every reached gift paid, in place, and returns the Gems to grant (0 when nothing was waiting).
function PlaytimeConfig.claim(save: SaveData): number
	local reached = PlaytimeConfig.reached(save.seconds)
	local gems = 0
	for index = save.claimed + 1, reached do
		gems += PlaytimeConfig.Tiers[index].gems
	end
	save.claimed = math.max(save.claimed, reached)
	return gems
end

-- One line for the Today board.
function PlaytimeConfig.describe(seconds: number, claimed: number): string
	local waiting = PlaytimeConfig.claimable(seconds, claimed)
	if waiting > 0 then
		local gems = 0
		for index = claimed + 1, claimed + waiting do
			gems += PlaytimeConfig.Tiers[index].gems
		end
		return `{gems} Gems to claim`
	end
	local nextTier = PlaytimeConfig.Tiers[claimed + 1]
	if not nextTier then
		return "Every gift claimed today"
	end
	local left = math.max(math.ceil((nextTier.minutes * 60 - seconds) / 60), 1)
	return `{nextTier.gems} Gems in {left} min ({nextTier.minutes} min played)`
end

return PlaytimeConfig
