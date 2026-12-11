--!strict

-- 每日登入印 Daily Login Seals: a 7-day escalating login reward cycle.
-- The LoginSeals service (server) owns the saved state, UTC day math, claim validation and every grant;
-- clients only read these definitions to render the panel.
--
-- The day is `getDay(now) = math.floor(now / 86400)` from the server's os.time() (UTC day index).
-- Claiming pays `Rewards[streakIndex + 1]`, sets `lastClaimDay = today`, and advances
-- `streakIndex = (streakIndex + 1) % 7`. A missed day does not reset the cycle: it pauses and
-- continues from where the player left off on their next login.

export type Reward = {
	coins: number,
	gems: number,
	edicts: number,
	spiritIron: number,
}

export type DaySeal = {
	day: number, -- 1..7
	hanzi: string, -- placeholder seal glyph (一..七)
	title: string,
	reward: Reward,
}

-- Saved as the optional profile key `loginSeals`.
export type SaveData = {
	lastClaimDay: number, -- 0 = never claimed; otherwise floor(os.time() / 86400)
	streakIndex: number, -- 0..6: next reward is Rewards[streakIndex + 1]
}

export type ClaimRejection = "already_claimed"

export type ClaimPlan = {
	ok: boolean,
	reason: ClaimRejection?,
	day: number,
	sealIndex: number?, -- 1..7 when ok
	reward: Reward?, -- non-nil when ok
	nextSave: SaveData,
}

local LoginSealsConfig = {
	SECONDS_PER_DAY = 86400,
	CYCLE_DAYS = 7,
	MAX_DAY = 1e6,
}

-- 7-day escalating reward table sized modestly against Daily Bounties (1,000 Coins / 70 Gems / 120 Spirit Iron
-- for a full day) and Tower of Ten Thousand Swords (Floor 1: 600 Coins / 15 Gems / 45 Spirit Iron; every 5th
-- floor adds 1 Edict). Day 7 is strictly larger than Days 1-6 in every currency.
LoginSealsConfig.Rewards = {
	{
		day = 1,
		hanzi = "一",
		title = "Day 1",
		reward = { coins = 200, gems = 10, edicts = 0, spiritIron = 0 },
	},
	{
		day = 2,
		hanzi = "二",
		title = "Day 2",
		reward = { coins = 300, gems = 0, edicts = 0, spiritIron = 20 },
	},
	{
		day = 3,
		hanzi = "三",
		title = "Day 3",
		reward = { coins = 400, gems = 15, edicts = 0, spiritIron = 0 },
	},
	{
		day = 4,
		hanzi = "四",
		title = "Day 4",
		reward = { coins = 500, gems = 0, edicts = 0, spiritIron = 35 },
	},
	{
		day = 5,
		hanzi = "五",
		title = "Day 5",
		reward = { coins = 600, gems = 25, edicts = 0, spiritIron = 0 },
	},
	{
		day = 6,
		hanzi = "六",
		title = "Day 6",
		reward = { coins = 750, gems = 0, edicts = 0, spiritIron = 50 },
	},
	{
		day = 7,
		hanzi = "七",
		title = "Day 7",
		reward = { coins = 1200, gems = 60, edicts = 2, spiritIron = 80 },
	},
} :: { DaySeal }

local function isFiniteNumber(value: unknown): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Whole UTC days since Unix epoch: floor(now / 86400). Clamped at 0 for negative timestamps.
function LoginSealsConfig.getDay(now: number): number
	if not isFiniteNumber(now) then
		return 0
	end
	return math.max(0, math.floor(now / LoginSealsConfig.SECONDS_PER_DAY))
end

-- os.time() of the next UTC midnight.
function LoginSealsConfig.getResetTime(now: number): number
	return (LoginSealsConfig.getDay(now) + 1) * LoginSealsConfig.SECONDS_PER_DAY
end

-- Whole seconds remaining until the next UTC midnight.
function LoginSealsConfig.secondsUntilReset(now: number): number
	if not isFiniteNumber(now) then
		return LoginSealsConfig.SECONDS_PER_DAY
	end
	return math.max(0, math.floor(LoginSealsConfig.getResetTime(now) - now))
end

function LoginSealsConfig.defaultSave(): SaveData
	return { lastClaimDay = 0, streakIndex = 0 }
end

-- Validates a stored `loginSeals` value. Missing or malformed values (or future-dated `lastClaimDay` when
-- `now` is supplied) fall back to `{ lastClaimDay = 0, streakIndex = 0 }`.
function LoginSealsConfig.sanitize(data: unknown, now: number?): SaveData
	local save = LoginSealsConfig.defaultSave()
	if typeof(data) ~= "table" then
		return save
	end
	local raw = data :: any
	local lastClaimDay, streakIndex = raw.lastClaimDay, raw.streakIndex
	if not isFiniteNumber(lastClaimDay) or not isFiniteNumber(streakIndex) then
		return save
	end
	if lastClaimDay ~= math.floor(lastClaimDay) or lastClaimDay < 0 or lastClaimDay > LoginSealsConfig.MAX_DAY then
		return save
	end
	if streakIndex ~= math.floor(streakIndex) or streakIndex < 0 or streakIndex >= LoginSealsConfig.CYCLE_DAYS then
		return save
	end
	if now ~= nil and isFiniteNumber(now) and lastClaimDay > LoginSealsConfig.getDay(now) then
		return save
	end
	if lastClaimDay == 0 and streakIndex ~= 0 then
		return save
	end
	save.lastClaimDay = lastClaimDay
	save.streakIndex = streakIndex
	return save
end

function LoginSealsConfig.getSeal(dayNumber: number): DaySeal
	local index = if isFiniteNumber(dayNumber)
		then math.clamp(math.floor(dayNumber), 1, LoginSealsConfig.CYCLE_DAYS)
		else 1
	return LoginSealsConfig.Rewards[index]
end

function LoginSealsConfig.getNextSeal(save: SaveData): DaySeal
	local index = (math.floor(save.streakIndex) % LoginSealsConfig.CYCLE_DAYS) + 1
	return LoginSealsConfig.Rewards[index]
end

function LoginSealsConfig.canClaim(save: SaveData, now: number): boolean
	local today = LoginSealsConfig.getDay(now)
	return save.lastClaimDay ~= today and save.lastClaimDay < today
end

-- Pure claim planner: returns whether a claim at `now` is allowed, the reward to pay, and the resulting save.
-- Never mutates `save`. A missed day does not reset `streakIndex`; Day 7 wraps `streakIndex` back to 0.
function LoginSealsConfig.planClaim(save: SaveData, now: number): ClaimPlan
	local today = LoginSealsConfig.getDay(now)
	if save.lastClaimDay == today or save.lastClaimDay > today then
		return {
			ok = false,
			reason = "already_claimed",
			day = today,
			sealIndex = nil,
			reward = nil,
			nextSave = {
				lastClaimDay = save.lastClaimDay,
				streakIndex = save.streakIndex,
			},
		}
	end
	local sealIndex = (save.streakIndex % LoginSealsConfig.CYCLE_DAYS) + 1
	local seal = LoginSealsConfig.Rewards[sealIndex]
	local reward: Reward = {
		coins = seal.reward.coins,
		gems = seal.reward.gems,
		edicts = seal.reward.edicts,
		spiritIron = seal.reward.spiritIron,
	}
	return {
		ok = true,
		reason = nil,
		day = today,
		sealIndex = sealIndex,
		reward = reward,
		nextSave = {
			lastClaimDay = today,
			streakIndex = (save.streakIndex + 1) % LoginSealsConfig.CYCLE_DAYS,
		},
	}
end

-- "200 Coins · 10 Gems · 2 Edicts · 80 Spirit Iron"
function LoginSealsConfig.formatReward(reward: Reward): string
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
	if reward.spiritIron > 0 then
		table.insert(parts, `{reward.spiritIron} Spirit Iron`)
	end
	return table.concat(parts, " · ")
end

return LoginSealsConfig
