--!strict

-- 節慶 Weekend Festivals: every Saturday and Sunday (UTC) one mode pays more. Pure data and rules; nothing is
-- saved. The festival is chosen by the week id alone (the Tower's week, Monday 00:00 UTC), so every player
-- sees the same one, and the services that pay (Tower, Duels, Boss Rush) scale their own rewards with
-- `scale` at the moment of the grant, from the server's os.time(). Clients read the same rules only to show
-- the festival and the scaled amounts.

local TowerConfig = require(script.Parent.TowerConfig)

export type Festival = {
	id: string,
	name: string,
	-- The mode whose rewards it scales: "tower", "duel" or "rush".
	mode: string,
	text: string,
	-- Multiplier per reward field; fields not listed are untouched.
	bonus: { [string]: number },
}

local FestivalConfig = {
	-- The festival runs for the last LENGTH seconds of the week: Saturday 00:00 UTC to Monday 00:00 UTC.
	LENGTH = 2 * 86400,
}

-- The rotation, in order. Only append: the order decides which week gets which festival.
local festivals: { Festival } = {
	{
		id = "tower",
		name = "Sword Tower Festival",
		mode = "tower",
		text = "Tower floors pay double Coins and Spirit Iron.",
		bonus = { coins = 2, spiritIron = 2 },
	},
	{
		id = "duel",
		name = "Sword Debate Festival",
		mode = "duel",
		text = "Duel wins pay double Gems.",
		bonus = { gems = 2 },
	},
	{
		id = "rush",
		name = "Giant Slayer Festival",
		mode = "rush",
		text = "Boss Rush wins pay double Coins and Spirit Iron.",
		bonus = { coins = 2, spiritIron = 2 },
	},
}

FestivalConfig.Festivals = festivals

local function isFiniteNumber(value: unknown): boolean
	return type(value) == "number" and value == value and math.abs(value) ~= math.huge
end

-- The festival of the week that contains `now`, whether or not it has begun.
function FestivalConfig.ofWeek(now: number): Festival
	local weekId = if isFiniteNumber(now) then TowerConfig.getWeekId(now) else 0
	return festivals[weekId % #festivals + 1]
end

-- os.time() at which this week's festival begins and ends.
function FestivalConfig.startTime(now: number): number
	return TowerConfig.getResetTime(now) - FestivalConfig.LENGTH
end

function FestivalConfig.endTime(now: number): number
	return TowerConfig.getResetTime(now)
end

-- The festival running at `now`, or nil on a weekday.
function FestivalConfig.active(now: number): Festival?
	if not isFiniteNumber(now) or now < FestivalConfig.startTime(now) then
		return nil
	end
	return FestivalConfig.ofWeek(now)
end

-- A copy of the mode's reward as it pays at `now`: the running festival's fields multiplied, the rest as given.
function FestivalConfig.scale<T>(now: number, mode: string, reward: T): T
	local scaled: any = table.clone(reward :: any)
	local festival = FestivalConfig.active(now)
	if festival and festival.mode == mode then
		for field, multiplier in festival.bonus do
			if type(scaled[field]) == "number" then
				scaled[field] = math.floor(scaled[field] * multiplier)
			end
		end
	end
	return scaled
end

return FestivalConfig
