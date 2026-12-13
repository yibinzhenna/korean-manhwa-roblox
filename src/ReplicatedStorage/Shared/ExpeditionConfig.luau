--!strict

-- 遠征 Expedition: the heroes outside the deployed team (the bench) go on an 8-hour errand and come back
-- with Coins and Gems; more bench heroes bring more (profile key `expedition`). The timer runs on the wall
-- clock, online or not. Pure rules; the Expedition service (server) reads its own clock, counts the heroes
-- and pays. The client only asks to send or to claim.
--
-- The reward is fixed when the expedition leaves (bench size and farm stage are saved), so nothing done
-- while it is away changes it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HeroRoster = require(ReplicatedStorage.HeroRoster)
local StageConfig = require(ReplicatedStorage.StageConfig)

export type Reward = { coins: number, gems: number }

export type SaveData = {
	startedAt: number, -- os.time() the expedition left; 0 = none is away
	heroes: number, -- bench heroes sent
	stage: number, -- farm stage when it left
}

local ExpeditionConfig = {
	DURATION_SECONDS = 8 * 3600,
	-- Bench heroes past this many add nothing.
	MAX_HEROES = 10,
	-- Each hero brings this many minutes of the farm stage's idle Coins.
	COIN_MINUTES_PER_HERO = 20,
	-- One Gem for every this many heroes.
	HEROES_PER_GEM = 2,
	MAX_STAGE = 1e6,
}

local function isFiniteNumber(value: unknown): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Heroes free to go: everyone owned beyond a full team, up to MAX_HEROES. Junk counts as none.
function ExpeditionConfig.bench(owned: unknown): number
	if not isFiniteNumber(owned) then
		return 0
	end
	return math.clamp(math.floor(owned :: number) - HeroRoster.TEAM_SIZE, 0, ExpeditionConfig.MAX_HEROES)
end

function ExpeditionConfig.defaultSave(): SaveData
	return { startedAt = 0, heroes = 0, stage = 1 }
end

-- Reads a stored `expedition` value. A missing or malformed value, or one with no heroes, is no
-- expedition. A start later than this server's clock is read as leaving now, so a wrong clock can never
-- shorten the wait.
function ExpeditionConfig.sanitize(data: unknown, now: number): SaveData
	local save = ExpeditionConfig.defaultSave()
	if typeof(data) ~= "table" then
		return save
	end
	local raw = data :: any
	local startedAt, heroes, stage = raw.startedAt, raw.heroes, raw.stage
	if not isFiniteNumber(startedAt) or not isFiniteNumber(heroes) or not isFiniteNumber(stage) then
		return save
	end
	heroes = math.clamp(math.floor(heroes), 0, ExpeditionConfig.MAX_HEROES)
	if startedAt < 1 or heroes < 1 then
		return save
	end
	save.startedAt = math.min(math.floor(startedAt), math.floor(now))
	save.heroes = heroes
	save.stage = math.clamp(math.floor(stage), 1, ExpeditionConfig.MAX_STAGE)
	return save
end

function ExpeditionConfig.isAway(save: SaveData): boolean
	return save.startedAt > 0
end

-- os.time() the expedition returns; nil when none is away.
function ExpeditionConfig.returnsAt(save: SaveData): number?
	if not ExpeditionConfig.isAway(save) then
		return nil
	end
	return save.startedAt + ExpeditionConfig.DURATION_SECONDS
end

function ExpeditionConfig.canClaim(save: SaveData, now: number): boolean
	local returnsAt = ExpeditionConfig.returnsAt(save)
	return returnsAt ~= nil and now >= returnsAt
end

-- What `heroes` bench heroes bring back from farm stage `stage`.
function ExpeditionConfig.reward(heroes: number, stage: number): Reward
	local cycles = ExpeditionConfig.COIN_MINUTES_PER_HERO * 60 / StageConfig.CYCLE_SECONDS
	return {
		coins = math.floor(heroes * cycles * StageConfig.coinsPerCycle(stage)),
		gems = math.floor(heroes / ExpeditionConfig.HEROES_PER_GEM),
	}
end

-- Sends `bench` heroes from farm stage `stage`, in place. False when one is already away or nobody is free.
function ExpeditionConfig.send(save: SaveData, bench: number, stage: number, now: number): boolean
	if ExpeditionConfig.isAway(save) or bench < 1 then
		return false
	end
	save.startedAt = math.floor(now)
	save.heroes = math.min(math.floor(bench), ExpeditionConfig.MAX_HEROES)
	save.stage = math.clamp(math.floor(stage), 1, ExpeditionConfig.MAX_STAGE)
	return true
end

-- Brings a returned expedition home, in place, and returns its reward; nil when none has returned.
function ExpeditionConfig.claim(save: SaveData, now: number): Reward?
	if not ExpeditionConfig.canClaim(save, now) then
		return nil
	end
	local reward = ExpeditionConfig.reward(save.heroes, save.stage)
	save.startedAt = 0
	save.heroes = 0
	return reward
end

local function group(value: number): string
	local text = string.format("%d", value)
	local grouped = string.gsub(string.reverse(text), "(%d%d%d)", "%1,")
	return (string.gsub(string.reverse(grouped), "^,", ""))
end

function ExpeditionConfig.formatReward(reward: Reward): string
	if reward.gems > 0 then
		return `{group(reward.coins)} Coins, {reward.gems} Gems`
	end
	return `{group(reward.coins)} Coins`
end

-- "7h 12m" / "12m" / "under 1m".
function ExpeditionConfig.formatWait(seconds: number): string
	local minutes = math.floor(math.max(seconds, 0) / 60)
	if minutes < 1 then
		return "under 1m"
	end
	if minutes < 60 then
		return `{minutes}m`
	end
	return `{minutes // 60}h {minutes % 60}m`
end

export type View = {
	-- os.time() the expedition returns; 0 when none is away.
	returnsAt: number,
	-- The reward of the expedition that is away, or of one sent now.
	reward: Reward,
	-- Bench heroes that are away, or that would go now.
	heroes: number,
}

-- One line for the Today board. `now` is the server clock.
function ExpeditionConfig.describe(view: View, now: number): string
	local reward = ExpeditionConfig.formatReward(view.reward)
	if view.returnsAt > 0 then
		if now >= view.returnsAt then
			return `Returned: {reward} to claim`
		end
		return `Back in {ExpeditionConfig.formatWait(view.returnsAt - now)} with {reward}`
	end
	if view.heroes < 1 then
		return `Own more than {HeroRoster.TEAM_SIZE} heroes to send the rest out`
	end
	local hours = ExpeditionConfig.DURATION_SECONDS // 3600
	return `{view.heroes} bench {if view.heroes == 1 then "hero" else "heroes"}, {hours}h: {reward}`
end

return ExpeditionConfig
