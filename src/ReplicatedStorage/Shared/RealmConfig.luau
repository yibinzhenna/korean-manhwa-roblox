--!strict

-- 秘境 Secret Realm: a run of FLOOR_COUNT fights that starts over every PERIOD_DAYS days. After each floor
-- but the last the player picks one of OFFER_COUNT relics; every relic held strengthens the team for the
-- rest of the run, inside the realm only. The Secret Realm service (server) owns the saved state, the
-- cooldown, the fights, the relic offers and every grant; clients only read these definitions to render the
-- panel.
--
-- The period: `getPeriodId(now)` is the whole number of PERIOD_DAYS-day periods since the Unix epoch, from
-- the server's os.time(). There is no reset job: `rollover` is applied lazily, on load and on every request.
--
-- The floors: floor f fights the squad of the f-th of the last FLOOR_COUNT story stages the player has
-- cleared (StorylineConfig.buildEnemyTemplates), with HP and ATK x floorScale(f). The last floor is the
-- player's newest clear at FLOOR_SCALE_BASE + (FLOOR_COUNT - 1) x FLOOR_SCALE_STEP, which is meant to need
-- relics.
--
-- The relics: `offers` is a pure function of the period, the floor just cleared and the player's user id, so
-- the three relics shown cannot be rerolled by rejoining and need no save field. Bonuses add up per stat
-- (`boost`), and the arena applies them to the allies of a realm fight (BattleConfig.boostSquad).
--
-- The reward: REWARD_SHARE of that stage's first-clear Coins and Spirit Iron per floor, plus the Gems and
-- Edicts of FLOOR_GEMS and FLOOR_EDICTS. tools/verify/realm.luau holds a whole run under one first clear of
-- the player's highest stage in Coins and Spirit Iron.

local BattleConfig = require(script.Parent.Parent.BattleConfig)
local StorylineConfig = require(script.Parent.StorylineConfig)

export type Reward = {
	coins: number,
	gems: number,
	edicts: number,
	spiritIron: number,
}

export type Relic = {
	id: string,
	name: string,
	-- Fractions added to the team's stats, e.g. 0.1 = +10%.
	atk: number,
	hp: number,
	def: number,
}

export type Floor = {
	floor: number,
	-- The Storyline stage whose boss and squad are fought.
	stage: number,
	bossName: string,
	-- 相剋 "Weak: Mount Hua": the sect that counters the boss (BattleConfig.counterHint); nil when none does.
	weakness: string?,
	-- Sum of BattleConfig.unitPower over `templates`.
	power: number,
	templates: { BattleConfig.UnitTemplate },
	reward: Reward,
}

-- Saved as the optional profile key `secretRealm`.
export type SaveData = {
	periodId: number, -- 0 = never entered
	cleared: number, -- floors won this period, 0..FLOOR_COUNT
	relics: { string }, -- relic ids picked this period, in order; at most one per cleared floor but the last
}

local RealmConfig = {
	SECONDS_PER_DAY = 86400,
	PERIOD_DAYS = 2,
	FLOOR_COUNT = 9,
	-- Story stages the player must have cleared before the realm opens.
	UNLOCK_STAGE = 15,
	FLOOR_SCALE_BASE = 1,
	FLOOR_SCALE_STEP = 0.075,
	REWARD_SHARE = 0.1,
	FLOOR_GEMS = { 0, 0, 10, 0, 0, 15, 0, 0, 25 },
	FLOOR_EDICTS = { 0, 0, 0, 0, 0, 0, 0, 0, 1 },
	OFFER_COUNT = 3,
	-- Seconds between two attempts, on the server clock.
	ATTEMPT_COOLDOWN_SECONDS = 20,
	MAX_PERIOD_ID = 1e7,
}

RealmConfig.RELICS = {
	{ id = "tigerWine", name = "Tiger Bone Wine", atk = 0.1, hp = 0, def = 0 },
	{ id = "dragonPill", name = "Dragon Marrow Pill", atk = 0.16, hp = 0, def = 0 },
	{ id = "ginseng", name = "Thousand-Year Ginseng", atk = 0, hp = 0.12, def = 0 },
	{ id = "snowLotus", name = "Heavenly Snow Lotus", atk = 0, hp = 0.2, def = 0 },
	{ id = "bellTalisman", name = "Golden Bell Talisman", atk = 0, hp = 0, def = 0.12 },
	{ id = "ironShirt", name = "Iron Shirt Manual", atk = 0, hp = 0, def = 0.2 },
	{ id = "bloodJade", name = "Blood Jade Pendant", atk = 0.08, hp = 0.08, def = 0 },
	{ id = "tortoiseShell", name = "Black Tortoise Shell", atk = 0, hp = 0.1, def = 0.1 },
	{ id = "nineSuns", name = "Nine Suns Scripture", atk = 0.06, hp = 0.06, def = 0.06 },
} :: { Relic }

local relicById: { [string]: Relic } = {}
for _, relic in RealmConfig.RELICS do
	relicById[relic.id] = relic
end

local function isFiniteNumber(value: unknown): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Period ------------------------------------------------------------------------------------------------

local function periodSeconds(): number
	return RealmConfig.PERIOD_DAYS * RealmConfig.SECONDS_PER_DAY
end

function RealmConfig.getPeriodId(now: number): number
	return math.max(0, math.floor(math.floor(now) / periodSeconds()))
end

-- os.time() of the next reset (00:00 UTC every PERIOD_DAYS days).
function RealmConfig.getResetTime(now: number): number
	return (RealmConfig.getPeriodId(now) + 1) * periodSeconds()
end

-- Floors ------------------------------------------------------------------------------------------------

-- A stored or replicated highest-cleared stage as a whole number in 0..STAGE_COUNT.
function RealmConfig.readHighest(highest: unknown): number
	if not isFiniteNumber(highest) then
		return 0
	end
	return math.clamp(math.floor(highest :: number), 0, StorylineConfig.STAGE_COUNT)
end

function RealmConfig.isUnlocked(highest: unknown): boolean
	return RealmConfig.readHighest(highest) >= RealmConfig.UNLOCK_STAGE
end

local function readFloor(floor: unknown): number
	if not isFiniteNumber(floor) then
		return 1
	end
	return math.clamp(math.floor(floor :: number), 1, RealmConfig.FLOOR_COUNT)
end

function RealmConfig.floorScale(floor: number): number
	return RealmConfig.FLOOR_SCALE_BASE + (readFloor(floor) - 1) * RealmConfig.FLOOR_SCALE_STEP
end

-- The story stage fought on the floor by a player whose highest cleared stage is `highest`. Always a stage
-- the player has cleared; the last floor is the highest one.
function RealmConfig.floorStage(floor: number, highest: unknown): number
	local top = math.max(RealmConfig.UNLOCK_STAGE, RealmConfig.readHighest(highest))
	return top - RealmConfig.FLOOR_COUNT + readFloor(floor)
end

-- Everything about one floor: the stage, its squad (already scaled), its power and what a win pays.
function RealmConfig.getFloor(floor: number, highest: unknown): Floor
	local index = readFloor(floor)
	local stage = RealmConfig.floorStage(index, highest)
	local scale = RealmConfig.floorScale(index)
	local templates = StorylineConfig.buildEnemyTemplates(stage)
	local power = 0
	for _, template in templates do
		template.hp = math.floor(template.hp * scale)
		template.atk = math.floor(template.atk * scale)
		power += BattleConfig.unitPower(template)
	end
	local story = StorylineConfig.getStage(stage)
	local rewards = if story then story.rewards else nil
	return {
		floor = index,
		stage = stage,
		bossName = if story then story.boss.name else "Guardian",
		weakness = if story then BattleConfig.counterHint(story.boss.faction) else nil,
		power = power,
		templates = templates,
		reward = {
			coins = math.floor((rewards and rewards.coins or 0) * RealmConfig.REWARD_SHARE),
			gems = RealmConfig.FLOOR_GEMS[index],
			edicts = RealmConfig.FLOOR_EDICTS[index],
			spiritIron = math.floor((rewards and rewards.spiritIron or 0) * RealmConfig.REWARD_SHARE),
		},
	}
end

-- "600 Coins · 15 Gems · 1 Edict · 45 Spirit Iron"
function RealmConfig.formatReward(reward: Reward): string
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

-- Relics ------------------------------------------------------------------------------------------------

function RealmConfig.getRelic(id: unknown): Relic?
	return if typeof(id) == "string" then relicById[id] else nil
end

local function percent(fraction: number): number
	return math.floor(fraction * 100 + 0.5)
end

-- "ATK +8% · HP +8%"
function RealmConfig.describeRelic(relic: Relic): string
	local parts = {}
	if relic.atk > 0 then
		table.insert(parts, `ATK +{percent(relic.atk)}%`)
	end
	if relic.hp > 0 then
		table.insert(parts, `HP +{percent(relic.hp)}%`)
	end
	if relic.def > 0 then
		table.insert(parts, `DEF +{percent(relic.def)}%`)
	end
	return table.concat(parts, " · ")
end

-- The stat multipliers of the relics held; unknown ids add nothing.
function RealmConfig.boost(relics: { string }): BattleConfig.Boost
	local total = { atk = 1, hp = 1, def = 1 }
	for _, id in relics do
		local relic = relicById[id]
		if relic then
			total.atk += relic.atk
			total.hp += relic.hp
			total.def += relic.def
		end
	end
	return total
end

-- "ATK +18% · HP +20% · DEF +6%", or "No relics yet".
function RealmConfig.describeBoost(relics: { string }): string
	local total = RealmConfig.boost(relics)
	local text = RealmConfig.describeRelic({
		id = "",
		name = "",
		atk = total.atk - 1,
		hp = total.hp - 1,
		def = total.def - 1,
	})
	return if text == "" then "No relics yet" else text
end

-- The OFFER_COUNT different relics offered after `floor` is cleared. The same period, floor and player
-- always get the same relics.
function RealmConfig.offers(periodId: number, floor: number, userId: number): { Relic }
	local period = if isFiniteNumber(periodId) then math.floor(math.abs(periodId)) else 0
	local user = if isFiniteNumber(userId) then math.floor(math.abs(userId)) % 1000003 else 0
	local seed = (period * 7919 + readFloor(floor) * 104729 + user * 31 + 17) % 2147483647
	local pool = table.clone(RealmConfig.RELICS)
	local picked = {}
	for index = 1, RealmConfig.OFFER_COUNT do
		-- Lehmer generator; every product stays under 2^53.
		seed = (seed * 48271 + 11) % 2147483647
		local at = index + (seed // 7) % (#pool - index + 1)
		pool[index], pool[at] = pool[at], pool[index]
		picked[index] = pool[index]
	end
	return picked
end

-- Save --------------------------------------------------------------------------------------------------

function RealmConfig.defaultSave(): SaveData
	return { periodId = 0, cleared = 0, relics = {} }
end

-- Relic choices a save can hold: one per cleared floor, none after the last floor.
function RealmConfig.maxRelics(cleared: number): number
	return math.clamp(cleared, 0, RealmConfig.FLOOR_COUNT - 1)
end

-- Reads a stored `secretRealm` value. A missing or malformed value, or one stamped with a period that has not
-- begun on this server's clock, becomes the defaults. Does not roll the period over; see `rollover`.
function RealmConfig.sanitize(data: unknown, now: number): SaveData
	local save = RealmConfig.defaultSave()
	if typeof(data) ~= "table" then
		return save
	end
	local raw = data :: any
	local periodId, cleared = raw.periodId, raw.cleared
	if not isFiniteNumber(periodId) or not isFiniteNumber(cleared) then
		return save
	end
	if periodId ~= math.floor(periodId) or periodId < 1 or periodId > RealmConfig.MAX_PERIOD_ID then
		return save
	end
	if periodId > RealmConfig.getPeriodId(now) then
		return save
	end
	save.periodId = periodId
	save.cleared = math.clamp(math.floor(cleared), 0, RealmConfig.FLOOR_COUNT)
	if typeof(raw.relics) == "table" then
		local limit = RealmConfig.maxRelics(save.cleared)
		for index = 1, limit do
			local id = raw.relics[index]
			if not RealmConfig.getRelic(id) then
				break
			end
			table.insert(save.relics, id)
		end
	end
	return save
end

-- Lazy reset: when the save belongs to another period, stamps it with the current one and empties the run,
-- in place. Returns true when it reset.
function RealmConfig.rollover(save: SaveData, now: number): boolean
	local current = RealmConfig.getPeriodId(now)
	if save.periodId == current then
		return false
	end
	save.periodId = current
	save.cleared = 0
	save.relics = {}
	return true
end

-- Run ---------------------------------------------------------------------------------------------------

-- The floor whose relics are waiting to be picked, if any. A relic must be picked before the next fight.
function RealmConfig.pendingChoice(save: SaveData): number?
	if #save.relics < RealmConfig.maxRelics(save.cleared) then
		return #save.relics + 1
	end
	return nil
end

-- The only floor that can be fought: one after the last won this period. Nil when the run is done.
function RealmConfig.nextFloor(save: SaveData): number?
	if save.cleared >= RealmConfig.FLOOR_COUNT then
		return nil
	end
	return save.cleared + 1
end

-- Seconds until another attempt is allowed; `lastAttemptAt` is the os.time() of the last one, if any.
function RealmConfig.cooldownRemaining(lastAttemptAt: number?, now: number): number
	if not lastAttemptAt then
		return 0
	end
	return math.clamp(
		lastAttemptAt + RealmConfig.ATTEMPT_COOLDOWN_SECONDS - now,
		0,
		RealmConfig.ATTEMPT_COOLDOWN_SECONDS
	)
end

export type AttemptRefusal = "locked" | "done" | "choose" | "cooldown"

-- Decides an attempt on a save that has already been rolled over. The floor fought is always
-- `cleared + 1`; nothing the client sends is read.
function RealmConfig.planAttempt(
	save: SaveData,
	highest: unknown,
	lastAttemptAt: number?,
	now: number
): (number?, AttemptRefusal?)
	if not RealmConfig.isUnlocked(highest) then
		return nil, "locked"
	end
	local floor = RealmConfig.nextFloor(save)
	if not floor then
		return nil, "done"
	end
	if RealmConfig.pendingChoice(save) then
		return nil, "choose"
	end
	if RealmConfig.cooldownRemaining(lastAttemptAt, now) > 0 then
		return nil, "cooldown"
	end
	return floor, nil
end

-- Takes the relic at `index` of the waiting offer, in place. Returns it, or nil when nothing is waiting or
-- the index is not one of the offers.
function RealmConfig.choose(save: SaveData, index: unknown, userId: number): Relic?
	local floor = RealmConfig.pendingChoice(save)
	if not floor or not isFiniteNumber(index) then
		return nil
	end
	local relic = RealmConfig.offers(save.periodId, floor, userId)[index :: number]
	if not relic then
		return nil
	end
	table.insert(save.relics, relic.id)
	return relic
end

return RealmConfig
