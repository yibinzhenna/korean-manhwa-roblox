--!strict

-- 節慶 Weekend Festivals: every Saturday and Sunday (UTC) one mode pays more. Pure data and rules; nothing is
-- saved. The festival is chosen by the week id alone (the Tower's week, Monday 00:00 UTC), so every player
-- sees the same one, and the services that pay (Tower, Duels, Boss Rush) scale their own rewards with
-- `scale` at the moment of the grant, from the server's os.time(). Clients read the same rules only to show
-- the festival and the scaled amounts.
--
-- Live festival: one of the festivals can also be run on any dates without a code release. The server
-- (Festival.server.luau) reads the key LIVE_KEY of the data store LIVE_STORE at start and every
-- LIVE_REFRESH_SECONDS, and shares it with clients through the ReplicatedStorage attribute LIVE_ATTRIBUTE.
-- While it runs it replaces the weekend festival. To start one, run in the Studio command bar of the
-- published place (`id` is "tower", "duel" or "rush"; times are os.time() seconds; at most MAX_LIVE_LENGTH):
--   game:GetService("DataStoreService"):GetDataStore("LiveConfigV1"):SetAsync("festival", {
--       id = "duel", startsAt = os.time(), endsAt = os.time() + 3 * 86400,
--   })
-- To end it early, SetAsync("festival", false).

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

export type Live = {
	id: string,
	startsAt: number,
	endsAt: number,
}

local FestivalConfig = {
	-- The festival runs for the last LENGTH seconds of the week: Saturday 00:00 UTC to Monday 00:00 UTC.
	LENGTH = 2 * 86400,
	LIVE_STORE = "LiveConfigV1",
	LIVE_KEY = "festival",
	LIVE_REFRESH_SECONDS = 300,
	LIVE_ATTRIBUTE = "LiveFestival",
	-- A live festival longer than this is cut to this length.
	MAX_LIVE_LENGTH = 14 * 86400,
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

local function byId(id: unknown): Festival?
	for _, festival in festivals do
		if festival.id == id then
			return festival
		end
	end
	return nil
end

-- The live festival as read from the data store, made safe, or nil when it is not a well-formed one.
function FestivalConfig.sanitizeLive(raw: unknown): Live?
	if type(raw) ~= "table" then
		return nil
	end
	local data = raw :: any
	if not byId(data.id) or not isFiniteNumber(data.startsAt) or not isFiniteNumber(data.endsAt) then
		return nil
	end
	local startsAt = math.floor(data.startsAt)
	local endsAt = math.min(math.floor(data.endsAt), startsAt + FestivalConfig.MAX_LIVE_LENGTH)
	if startsAt < 0 or endsAt <= startsAt then
		return nil
	end
	return { id = data.id, startsAt = startsAt, endsAt = endsAt }
end

-- The attribute text for a live festival ("" for none), and back. `decodeLive` sanitizes what it reads.
function FestivalConfig.encodeLive(live: Live?): string
	return if live then `{live.id}|{live.startsAt}|{live.endsAt}` else ""
end

function FestivalConfig.decodeLive(text: unknown): Live?
	if type(text) ~= "string" then
		return nil
	end
	local id, startsAt, endsAt = string.match(text, "^(%a+)|(%d+)|(%d+)$")
	if not id then
		return nil
	end
	return FestivalConfig.sanitizeLive({ id = id, startsAt = tonumber(startsAt), endsAt = tonumber(endsAt) })
end

local live: Live? = nil

-- Sets (or with nil clears) the live festival for this machine: the server from the data store, a client
-- from the server's attribute. Anything malformed clears it.
function FestivalConfig.setLive(raw: unknown)
	live = FestivalConfig.sanitizeLive(raw)
end

function FestivalConfig.getLive(): Live?
	return if live then table.clone(live) else nil
end

local function liveAt(now: number): Live?
	local current = live
	if current and isFiniteNumber(now) and now >= current.startsAt and now < current.endsAt then
		return current
	end
	return nil
end

-- The festival of the week that contains `now`, whether or not it has begun.
function FestivalConfig.ofWeek(now: number): Festival
	local weekId = if isFiniteNumber(now) then TowerConfig.getWeekId(now) else 0
	return festivals[weekId % #festivals + 1]
end

-- os.time() at which this week's weekend festival begins, and at which the running festival (live or
-- weekend) ends.
function FestivalConfig.startTime(now: number): number
	return TowerConfig.getResetTime(now) - FestivalConfig.LENGTH
end

function FestivalConfig.endTime(now: number): number
	local current = liveAt(now)
	if current then
		return current.endsAt
	end
	return TowerConfig.getResetTime(now)
end

-- The festival running at `now`: the live one while it runs, else the weekend's, or nil on a weekday.
function FestivalConfig.active(now: number): Festival?
	local current = liveAt(now)
	if current then
		return byId(current.id)
	end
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
