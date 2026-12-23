--!strict

-- Summoning Hall tuning and pure roll math, shared by SummoningService (authoritative) and
-- SummoningHallUI (display only). Hero pool and rarities come from ReplicatedStorage.HeroRoster.
--
-- Currency: Recruitment Edicts (令). New profiles start with STARTER_EDICTS; one Edict accrues every
-- EDICT_INTERVAL seconds (online or offline) until the stack reaches ACCRUAL_CAP.
-- STARTER_EDICTS must stay at the historical grant. A save with no `summoning` key is filled from
-- createDefault() (see ProfileSchema.migrate), so raising it would pay that many Edicts to old profiles.
-- Extra early Edicts are TUTORIAL_EDICT_GRANT, paid once by SummoningService when the prologue tutorial
-- summon is claimed and only while totalPulls is still 0 and the stack is still at or under the starter grant.
-- Pity: every summon below PITY_MIN_RARITY advances the counter; at PITY_THRESHOLD the summon is
-- guaranteed PITY_MIN_RARITY or higher, and any such hero resets it. A 10x summon also guarantees
-- at least one MULTI_FLOOR_RARITY or higher hero. The first 10x on a profile that has never summoned
-- (totalPulls == 0) also returns ten different heroes and at least one PITY_MIN_RARITY or higher.
-- 貴客 Favoured hero: each week one hero of a FEATURED_RARITIES tier is favoured. A summon that lands on
-- that hero's tier is that hero FEATURED_SHARE of the time and one of the tier's other heroes otherwise.
-- The tier rates, pity and the first-10x spread are unchanged. Nothing is saved.
--
-- 命定 Destined hero: the player may name one PITY_MIN_RARITY hero (`wish`). When the pity counter forces a
-- summon and that summon lands on PITY_MIN_RARITY, it is the destined hero instead of a random one of the
-- tier. The tier rates and the counter are unchanged; a forced summon that rolls a higher tier is untouched.

local HeroRoster = require(script.Parent.Parent.HeroRoster)
local TowerConfig = require(script.Parent.TowerConfig)

export type Summoning = {
	edicts: number,
	pity: number,
	totalPulls: number,
	accrualAt: number,
	-- 命定: the destined hero's id; "" = none.
	wish: string,
}

export type Roll = {
	heroId: string,
	rarity: string,
	pity: boolean,
}

export type LimitedSave = { pity: number, totalPulls: number }
type Pool = { [string]: { string } }
export type LimitedBanner = { id: string, startsAt: number, endsAt: number, featuredHeroId: string? }
export type Odds = {
	base: { [string]: number },
	multiFloor: { [string]: number },
	pity: { [string]: number },
	featuredShare: number,
	featuredTierSize: number?,
}

local SummoningConfig = {
	SINGLE_COUNT = 1,
	MULTI_COUNT = 10,
	EDICT_COST = 1,
	STARTER_EDICTS = 20,
	-- One-time Edicts added on the prologue tutorial claim. Not a save field.
	TUTORIAL_EDICT_GRANT = 20,
	EDICT_INTERVAL = 600,
	ACCRUAL_CAP = 10,
	MAX_EDICTS = 1e6,
	MAX_TOTAL_PULLS = 1e9,
	PITY_THRESHOLD = 30,
	PITY_MIN_RARITY = "Legendary",
	MULTI_FLOOR_RARITY = "Epic",
	-- Distinct heroes plus a Legendary-or-better on the first 10x. Uses totalPulls; no new save key.
	FIRST_MULTI_SPREAD = true,
	-- Share of the favoured hero's own tier that the favoured hero takes.
	FEATURED_SHARE = 0.5,
	-- Tiers a favoured hero is drawn from, in the order the weeks walk through them.
	FEATURED_RARITIES = { "Legendary", "Mythic" },
	LIMITED_ENABLED = true,
	LIMITED_FEATURED_SHARE = 0.75,
	-- nil uses the standard pool. An explicit list restricts the limited base pool by HeroRoster id.
	LIMITED_HERO_IDS = nil :: { string }?,
	-- Limited-only HeroRoster ids featured in the weekly rotation.
	LIMITED_EXCLUSIVE_HERO_IDS = { "char_0001", "char_0400" },
}

-- Percent chance per summon, keyed by HeroRoster rarity id. Must sum to 100.
SummoningConfig.Rates = {
	Rare = 70,
	Epic = 22,
	Legendary = 6.5,
	Mythic = 1.5,
} :: { [string]: number }

-- Shards granted when a summoned hero is already owned; they feed Star Up and Unlock.
SummoningConfig.DuplicateShards = {
	Rare = 5,
	Epic = 8,
	Legendary = 12,
	Mythic = 20,
} :: { [string]: number }

local heroesByRarity: Pool = {}
local limitedPool: Pool = {}
local limitedFeaturedHeroes: { string } = {}
for _, id in SummoningConfig.LIMITED_EXCLUSIVE_HERO_IDS do
	if HeroRoster.isLimitedExclusive(id) then
		table.insert(limitedFeaturedHeroes, id)
	end
end

local function addToPool(pool: Pool, rarity: string, heroId: string)
	local list = pool[rarity]
	if not list then
		list = {}
		pool[rarity] = list
	end
	table.insert(list, heroId)
end

for _, hero in HeroRoster.LaunchHeroes do
	local exclusive = HeroRoster.isLimitedExclusive(hero.id)
	local limitedIds = SummoningConfig.LIMITED_HERO_IDS
	if exclusive or not limitedIds or table.find(limitedIds, hero.id) then
		addToPool(limitedPool, hero.rarity, hero.id)
	end
	if not exclusive then
		addToPool(heroesByRarity, hero.rarity, hero.id)
	end
end

for _, hero in HeroRoster.Heroes do
	if HeroRoster.isLimitedExclusive(hero.id) then
		addToPool(limitedPool, hero.rarity, hero.id)
	end
end

function SummoningConfig.isStandardHero(heroId: string): boolean
	local hero = HeroRoster.getHero(heroId)
	return hero ~= nil and (hero.availability == nil or hero.availability == "standard")
end

local featuredHeroes: { string } = {}
for _, rarityId in SummoningConfig.FEATURED_RARITIES do
	local pool = heroesByRarity[rarityId]
	if pool then
		for _, heroId in ipairs(pool) do
			table.insert(featuredHeroes, heroId)
		end
	end
end

-- The favoured hero of week `weekId` (TowerConfig.getWeekId), or nil for anything that is not a week.
function SummoningConfig.featuredFor(weekId: unknown): string?
	if type(weekId) ~= "number" or weekId ~= weekId or math.abs(weekId) == math.huge or #featuredHeroes == 0 then
		return nil
	end
	return featuredHeroes[math.floor(math.abs(weekId)) % #featuredHeroes + 1]
end

-- IDs identify the exact UTC rotation quoted to the player. Pity carries across these rotations only.
function SummoningConfig.limitedBanner(now: number): LimitedBanner?
	if not SummoningConfig.LIMITED_ENABLED then
		return nil
	end
	local pityTier = HeroRoster.Rarities[SummoningConfig.PITY_MIN_RARITY]
	local hasPityTier = false
	for rarity in limitedPool do
		if HeroRoster.Rarities[rarity].order >= pityTier.order and (SummoningConfig.Rates[rarity] or 0) > 0 then
			hasPityTier = true
			break
		end
	end
	if not hasPityTier then
		return nil
	end
	local weekId = TowerConfig.getWeekId(now)
	local endsAt = TowerConfig.getResetTime(now)
	local startsAt = endsAt - TowerConfig.SECONDS_PER_WEEK
	if now < startsAt or now >= endsAt then
		return nil
	end
	local featured = if #limitedFeaturedHeroes > 0
		then limitedFeaturedHeroes[weekId % #limitedFeaturedHeroes + 1]
		else SummoningConfig.featuredFor(weekId)
	local hero = if featured then HeroRoster.getHero(featured) else nil
	local tier = if hero then limitedPool[hero.rarity] else nil
	if featured and (not tier or not table.find(tier, featured)) then
		featured = nil
	end
	return { id = `limited:{weekId}`, startsAt = startsAt, endsAt = endsAt, featuredHeroId = featured }
end

function SummoningConfig.resolveBanner(id: unknown, now: number): (boolean, LimitedBanner?)
	if id == nil then
		return true, nil
	end
	local limited = SummoningConfig.limitedBanner(now)
	if limited and id == limited.id then
		return true, limited
	end
	return false, nil
end

-- The heroes a player may name as destined: standard PITY_MIN_RARITY heroes, in roster order.
function SummoningConfig.wishPool(): { string }
	return table.clone(heroesByRarity[SummoningConfig.PITY_MIN_RARITY] or {})
end

function SummoningConfig.isValidWish(heroId: unknown): boolean
	local pool = heroesByRarity[SummoningConfig.PITY_MIN_RARITY]
	return type(heroId) == "string" and pool ~= nil and table.find(pool, heroId) ~= nil
end

-- The choice after `current` when stepping through the pool: first hero, ..., last hero, then "" (none).
function SummoningConfig.nextWish(current: unknown): string
	local pool = heroesByRarity[SummoningConfig.PITY_MIN_RARITY] or {}
	local index = if type(current) == "string" then table.find(pool, current) else nil
	return pool[(index or 0) + 1] or ""
end

local function rarityOrder(rarityId: string): number
	local rarity = HeroRoster.Rarities[rarityId]
	return if rarity then rarity.order else 0
end

function SummoningConfig.isPityRarity(rarityId: string): boolean
	return rarityOrder(rarityId) >= rarityOrder(SummoningConfig.PITY_MIN_RARITY)
end

function SummoningConfig.isValidCount(count: unknown): boolean
	return count == SummoningConfig.SINGLE_COUNT or count == SummoningConfig.MULTI_COUNT
end

function SummoningConfig.getCost(count: number): number
	return count * SummoningConfig.EDICT_COST
end

function SummoningConfig.getDuplicateShards(rarityId: string): number
	return SummoningConfig.DuplicateShards[rarityId] or 0
end

function SummoningConfig.createDefault(): Summoning
	return {
		edicts = SummoningConfig.STARTER_EDICTS,
		pity = 0,
		totalPulls = 0,
		accrualAt = 0,
		wish = "",
	}
end

local function readInteger(value: unknown, fallback: number, minValue: number, maxValue: number): number
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return fallback
	end
	return math.floor(math.clamp(value, minValue, maxValue))
end

-- Profile key `summoning`: missing or invalid fields fall back to defaults.
function SummoningConfig.sanitize(raw: unknown, now: number): Summoning
	local summoning = SummoningConfig.createDefault()
	if typeof(raw) ~= "table" then
		return summoning
	end
	local data = raw :: any
	summoning.edicts = readInteger(data.edicts, summoning.edicts, 0, SummoningConfig.MAX_EDICTS)
	summoning.pity = readInteger(data.pity, 0, 0, SummoningConfig.PITY_THRESHOLD - 1)
	summoning.totalPulls = readInteger(data.totalPulls, 0, 0, SummoningConfig.MAX_TOTAL_PULLS)
	summoning.accrualAt = readInteger(data.accrualAt, 0, 0, now)
	summoning.wish = if SummoningConfig.isValidWish(data.wish) then data.wish else ""
	return summoning
end

function SummoningConfig.sanitizeLimited(raw: unknown): LimitedSave?
	if typeof(raw) ~= "table" then
		return nil
	end
	local data = raw :: any
	return {
		pity = readInteger(data.pity, 0, 0, SummoningConfig.PITY_THRESHOLD - 1),
		totalPulls = readInteger(data.totalPulls, 0, 0, SummoningConfig.MAX_TOTAL_PULLS),
	}
end

-- Adds Edicts earned since `accrualAt`. Time spent at or above the cap is not banked.
function SummoningConfig.accrue(summoning: Summoning, now: number)
	if summoning.accrualAt <= 0 or summoning.accrualAt > now then
		summoning.accrualAt = now
		return
	end
	if summoning.edicts >= SummoningConfig.ACCRUAL_CAP then
		summoning.accrualAt = now
		return
	end
	local ticks = math.floor((now - summoning.accrualAt) / SummoningConfig.EDICT_INTERVAL)
	if ticks <= 0 then
		return
	end
	summoning.edicts += math.min(ticks, SummoningConfig.ACCRUAL_CAP - summoning.edicts)
	summoning.accrualAt = if summoning.edicts >= SummoningConfig.ACCRUAL_CAP
		then now
		else summoning.accrualAt + ticks * SummoningConfig.EDICT_INTERVAL
end

-- Seconds until the next Edict, or nil while accrual is paused at the cap.
function SummoningConfig.secondsUntilNext(summoning: Summoning, now: number): number?
	if summoning.edicts >= SummoningConfig.ACCRUAL_CAP then
		return nil
	end
	local elapsed = math.max(0, now - summoning.accrualAt)
	return math.max(0, SummoningConfig.EDICT_INTERVAL - elapsed % SummoningConfig.EDICT_INTERVAL)
end

-- Picks a rarity whose order is at least `minOrder`, using Rates renormalized over that subset.
local function rate(pool: Pool, rarityId: string, minOrder: number): number
	return if rarityOrder(rarityId) >= minOrder and pool[rarityId] then SummoningConfig.Rates[rarityId] or 0 else 0
end

local function totalRate(pool: Pool, minOrder: number): number
	local total = 0
	for _, rarityId in HeroRoster.RarityOrder do
		total += rate(pool, rarityId, minOrder)
	end
	return total
end

local function rollRarity(random: () -> number, minOrder: number, pool: Pool): string
	local roll = random() * totalRate(pool, minOrder)
	local chosen = HeroRoster.RarityOrder[1]
	for _, rarityId in HeroRoster.RarityOrder do
		local weight = rate(pool, rarityId, minOrder)
		if weight > 0 then
			chosen = rarityId
			roll -= weight
			if roll < 0 then
				break
			end
		end
	end
	return chosen
end

local function pickHero(random: () -> number, pool: { string }, featured: string?, share: number): string
	local featuredIndex = if featured then table.find(pool, featured) else nil
	if featured and featuredIndex and #pool > 1 then
		if random() < share then
			return featured
		end
		-- One of the others, each as likely as the next.
		local index = math.clamp(math.floor(random() * (#pool - 1)) + 1, 1, #pool - 1)
		if index >= featuredIndex then
			index += 1
		end
		return pool[index]
	end
	local index = math.clamp(math.floor(random() * #pool) + 1, 1, #pool)
	return pool[index]
end

local function unusedIn(rarityId: string, used: { [string]: boolean }): { string }
	local available = {}
	local pool = heroesByRarity[rarityId]
	if pool then
		for _, heroId in pool do
			if not used[heroId] then
				table.insert(available, heroId)
			end
		end
	end
	return available
end

local function pickFrom(random: () -> number, available: { string }): string
	local index = math.clamp(math.floor(random() * #available) + 1, 1, #available)
	return available[index]
end

-- A hero not already chosen in this batch. Prefers `rarityId`. When that pool is used up, steps to the
-- nearest rarity that still has someone, one tier up at a time (Rare, then Epic, then Legendary, then
-- Mythic). Steps down only when nothing above is left, and only below `minOrder` after every hero at or
-- above that floor is taken. The returned rarity is the hero's own, so pity and shard grants stay honest.
local function pickDistinct(
	random: () -> number,
	rarityId: string,
	minOrder: number,
	used: { [string]: boolean }
): (string, string)
	local preferred = unusedIn(rarityId, used)
	if #preferred > 0 then
		return pickFrom(random, preferred), rarityId
	end
	local order = HeroRoster.RarityOrder
	local start = table.find(order, rarityId) or 1
	local function take(index: number, respectFloor: boolean): string?
		local id = order[index]
		if not id then
			return nil
		end
		if respectFloor and rarityOrder(id) < minOrder then
			return nil
		end
		if #unusedIn(id, used) == 0 then
			return nil
		end
		return id
	end
	local chosen: string? = nil
	for index = start + 1, #order do
		chosen = take(index, true)
		if chosen then
			break
		end
	end
	if not chosen then
		for index = start - 1, 1, -1 do
			chosen = take(index, true)
			if chosen then
				break
			end
		end
	end
	if not chosen then
		for index = start - 1, 1, -1 do
			chosen = take(index, false)
			if chosen then
				break
			end
		end
	end
	if not chosen then
		return pickFrom(random, heroesByRarity[rarityId]), rarityId
	end
	return pickFrom(random, unusedIn(chosen, used)), chosen
end

-- Rolls `count` summons from `pity`. `random` returns a number in [0, 1).
-- Returns the rolls in order and the pity counter afterwards.
-- Pass `totalPulls` from the saved counter. When it is 0 and `count` is a 10x, the batch is the
-- first-multi spread (ten different heroes, and a Legendary or better if none rolled). Omit it, or pass
-- any count other than 0, for an ordinary batch — the rate and pity checks depend on that.
-- `featured` is the week's favoured hero id (featuredFor); omit it for plain equal shares. The first-multi
-- spread ignores it.
-- `wish` is the player's destined hero (Summoning.wish); a pity-forced PITY_MIN_RARITY summon is that hero.
local function rollBatch(
	random: () -> number,
	pity: number,
	count: number,
	totalPulls: number?,
	featured: string?,
	wish: string?,
	pool: Pool,
	featuredShare: number
): ({ Roll }, number)
	local rolls: { Roll } = {}
	local pityOrder = rarityOrder(SummoningConfig.PITY_MIN_RARITY)
	local floorOrder = rarityOrder(SummoningConfig.MULTI_FLOOR_RARITY)
	local hasFloor = false
	local hasLegendary = false
	local used: { [string]: boolean } = {}
	local isFirstMulti = SummoningConfig.FIRST_MULTI_SPREAD and totalPulls == 0 and count >= SummoningConfig.MULTI_COUNT
	for index = 1, count do
		local minOrder = 0
		local forcedByPity = pity + 1 >= SummoningConfig.PITY_THRESHOLD
		if forcedByPity then
			minOrder = pityOrder
		elseif count >= SummoningConfig.MULTI_COUNT and index == count and not hasFloor then
			minOrder = floorOrder
		end
		if isFirstMulti and index == count and not hasLegendary then
			minOrder = pityOrder
		end
		local rarityId = rollRarity(random, minOrder, pool)
		local heroId: string
		if isFirstMulti then
			heroId, rarityId = pickDistinct(random, rarityId, minOrder, used)
			used[heroId] = true
		elseif forcedByPity and rarityId == SummoningConfig.PITY_MIN_RARITY and SummoningConfig.isValidWish(wish) then
			heroId = wish :: string
		else
			heroId = pickHero(random, pool[rarityId], featured, featuredShare)
		end
		local order = rarityOrder(rarityId)
		if order >= floorOrder then
			hasFloor = true
		end
		if order >= pityOrder then
			hasLegendary = true
			pity = 0
		else
			pity += 1
		end
		table.insert(rolls, { heroId = heroId, rarity = rarityId, pity = forcedByPity })
	end
	return rolls, pity
end

function SummoningConfig.rollBatch(
	random: () -> number,
	pity: number,
	count: number,
	totalPulls: number?,
	featured: string?,
	wish: string?
): ({ Roll }, number)
	return rollBatch(random, pity, count, totalPulls, featured, wish, heroesByRarity, SummoningConfig.FEATURED_SHARE)
end

function SummoningConfig.rollLimited(
	random: () -> number,
	pity: number,
	count: number,
	banner: LimitedBanner
): ({ Roll }, number)
	return rollBatch(
		random,
		pity,
		count,
		nil,
		banner.featuredHeroId,
		nil,
		limitedPool,
		SummoningConfig.LIMITED_FEATURED_SHARE
	)
end

function SummoningConfig.getOdds(featuredHeroId: string?, limited: boolean, firstMulti: boolean?): Odds
	local pool = if limited then limitedPool else heroesByRarity
	local function percentages(minOrder: number): { [string]: number }
		local total = totalRate(pool, minOrder)
		local result = {}
		for _, rarityId in HeroRoster.RarityOrder do
			result[rarityId] = rate(pool, rarityId, minOrder) / total * 100
		end
		return result
	end
	local hero = if featuredHeroId then HeroRoster.getHero(featuredHeroId) else nil
	local tier = if hero then pool[hero.rarity] else nil
	if tier and featuredHeroId and not table.find(tier, featuredHeroId) then
		tier = nil
	end
	local share = if limited then SummoningConfig.LIMITED_FEATURED_SHARE else SummoningConfig.FEATURED_SHARE
	return {
		base = percentages(0),
		multiFloor = percentages(
			rarityOrder(if firstMulti then SummoningConfig.PITY_MIN_RARITY else SummoningConfig.MULTI_FLOOR_RARITY)
		),
		pity = percentages(rarityOrder(SummoningConfig.PITY_MIN_RARITY)),
		featuredShare = if tier and #tier == 1 then 1 else share,
		featuredTierSize = if tier then #tier else nil,
	}
end

return SummoningConfig
