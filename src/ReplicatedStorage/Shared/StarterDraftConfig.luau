--!strict

-- One-time starter recruit draft with bounded free rerolls and one bankable alternate.
-- Pure config, pool resolution, save sanitization and state transitions shared by
-- StarterDraftService (server, authoritative) and StarterDraftUI (client, display only).
--
-- Candidates are drawn strictly from standard non-starter heroes in HeroRoster (never from
-- SummoningConfig's limited exclusive list). This flow never spends Recruitment Edicts, never
-- touches the Summoning Hall's pity counter, and leaves the prologue companion/manual gift intact.

local HeroRoster = require(script.Parent.Parent.HeroRoster)
local SummoningConfig = require(script.Parent.SummoningConfig)

export type Status = "pending" | "claimed" | "skipped"
export type Slot = "current" | "banked"

export type SaveData = {
	status: Status,
	current: string,
	banked: string,
	rerollsUsed: number,
	claimedHeroId: string,
}

local StarterDraftConfig = {
	ATTRIBUTE = "StarterDraftStatus",
	PROFILE_KEY = "starterDraft",
	MAX_REROLLS = 5,
}

-- Weighted rarity chances for the one-time starter draft (must sum to 100).
StarterDraftConfig.Rates = {
	Epic = 65,
	Legendary = 35,
} :: { [string]: number }

local starterSet: { [string]: boolean } = {}
for _, heroId in HeroRoster.STARTERS do
	starterSet[heroId] = true
end

local function listContains(list: unknown, value: string): boolean
	if typeof(list) ~= "table" then
		return false
	end
	local tbl = list :: any
	if tbl[value] == true then
		return true
	end
	for _, entry in ipairs(tbl) do
		if entry == value then
			return true
		end
	end
	return false
end

-- Respects SummoningConfig's exclusive-hero contract (when present) as well as any explicit
-- exclusion set passed by callers/tests.
function StarterDraftConfig.isExclusiveHero(heroId: string, excluded: { [string]: boolean }?): boolean
	if excluded and excluded[heroId] then
		return true
	end
	if listContains((HeroRoster :: any).EXCLUSIVE_IDS, heroId) then
		return true
	end
	local summoning = SummoningConfig :: any
	if typeof(summoning.isStandardHero) == "function" and summoning.isStandardHero(heroId) == false then
		return true
	end
	if typeof(summoning.isExclusive) == "function" and summoning.isExclusive(heroId) == true then
		return true
	end
	if listContains(summoning.ExclusiveHeroes, heroId) or listContains(summoning.EXCLUSIVE_HERO_IDS, heroId) then
		return true
	end
	return false
end

-- Ordered list of hero ids eligible for the starter draft: launch non-starter heroes whose
-- rarity has a positive weight in StarterDraftConfig.Rates, excluding any limited exclusives.
function StarterDraftConfig.eligiblePool(excluded: { [string]: boolean }?): { string }
	local pool: { string } = {}
	for _, hero in HeroRoster.LaunchHeroes do
		local rate = StarterDraftConfig.Rates[hero.rarity]
		if
			rate
			and rate > 0
			and not starterSet[hero.id]
			and not StarterDraftConfig.isExclusiveHero(hero.id, excluded)
		then
			table.insert(pool, hero.id)
		end
	end
	return pool
end

function StarterDraftConfig.isEligibleHero(heroId: unknown, excluded: { [string]: boolean }?): boolean
	if typeof(heroId) ~= "string" or heroId == "" then
		return false
	end
	local hero = HeroRoster.getHero(heroId)
	if not hero or hero.awakensFrom ~= nil then
		return false
	end
	local rate = StarterDraftConfig.Rates[hero.rarity]
	return rate ~= nil
		and rate > 0
		and not starterSet[hero.id]
		and not StarterDraftConfig.isExclusiveHero(hero.id, excluded)
end

function StarterDraftConfig.createDefault(): SaveData
	return {
		status = "pending",
		current = "",
		banked = "",
		rerollsUsed = 0,
		claimedHeroId = "",
	}
end

function StarterDraftConfig.createSkipped(): SaveData
	return {
		status = "skipped",
		current = "",
		banked = "",
		rerollsUsed = 0,
		claimedHeroId = "",
	}
end

local function readInteger(value: unknown, fallback: number, minValue: number, maxValue: number): number
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return fallback
	end
	return math.floor(math.clamp(value, minValue, maxValue))
end

-- Profile key `starterDraft`: missing data starts pending for brand-new saves, or skipped for
-- existing saves so returning players are never forced into the starter draft.
function StarterDraftConfig.sanitize(raw: unknown, existingPlayer: boolean?, excluded: { [string]: boolean }?): SaveData
	if typeof(raw) ~= "table" then
		return if existingPlayer then StarterDraftConfig.createSkipped() else StarterDraftConfig.createDefault()
	end
	local data = raw :: any
	local status = data.status
	local rerollsUsed = readInteger(data.rerollsUsed, 0, 0, StarterDraftConfig.MAX_REROLLS)
	if status == "claimed" then
		local claimed = if typeof(data.claimedHeroId) == "string" and HeroRoster.isHero(data.claimedHeroId)
			then data.claimedHeroId
			else ""
		return {
			status = "claimed",
			current = "",
			banked = "",
			rerollsUsed = rerollsUsed,
			claimedHeroId = claimed,
		}
	elseif status == "skipped" then
		return StarterDraftConfig.createSkipped()
	end
	local current = if StarterDraftConfig.isEligibleHero(data.current, excluded) then data.current else ""
	local banked = if StarterDraftConfig.isEligibleHero(data.banked, excluded) then data.banked else ""
	return {
		status = "pending",
		current = current,
		banked = banked,
		rerollsUsed = rerollsUsed,
		claimedHeroId = "",
	}
end

function StarterDraftConfig.rerollsLeft(state: SaveData): number
	return math.max(0, StarterDraftConfig.MAX_REROLLS - state.rerollsUsed)
end

function StarterDraftConfig.canReroll(state: SaveData): boolean
	return state.status == "pending" and state.current ~= "" and state.rerollsUsed < StarterDraftConfig.MAX_REROLLS
end

function StarterDraftConfig.canBank(state: SaveData): boolean
	return state.status == "pending" and state.current ~= "" and state.current ~= state.banked
end

function StarterDraftConfig.isValidSlot(slot: unknown): boolean
	return slot == "current" or slot == "banked"
end

function StarterDraftConfig.heroForSlot(state: SaveData, slot: unknown): string?
	if state.status ~= "pending" then
		return nil
	end
	if slot == "current" and state.current ~= "" then
		return state.current
	elseif slot == "banked" and state.banked ~= "" then
		return state.banked
	end
	return nil
end

function StarterDraftConfig.canClaim(state: SaveData, slot: unknown): boolean
	return StarterDraftConfig.heroForSlot(state, slot) ~= nil
end

local function pickFrom(random: () -> number, list: { string }): string
	local index = math.clamp(math.floor(random() * #list) + 1, 1, #list)
	return list[index]
end

-- Rolls one eligible hero weighted by StarterDraftConfig.Rates. Avoids ids in `avoid` when any
-- other eligible hero is available, so a reroll never repeats the current or banked candidate.
function StarterDraftConfig.rollCandidate(
	random: () -> number,
	avoid: { [string]: boolean }?,
	excluded: { [string]: boolean }?
): string
	local pool = StarterDraftConfig.eligiblePool(excluded)
	assert(#pool > 0, "StarterDraftConfig: eligible pool is empty")

	local byRarity: { [string]: { string } } = {}
	local availableCount = 0
	for _, heroId in pool do
		if not (avoid and avoid[heroId]) then
			local hero = HeroRoster.getHero(heroId)
			if hero then
				local bucket = byRarity[hero.rarity]
				if not bucket then
					bucket = {}
					byRarity[hero.rarity] = bucket
				end
				table.insert(bucket, heroId)
				availableCount += 1
			end
		end
	end

	if availableCount == 0 then
		return pickFrom(random, pool)
	end

	local totalWeight = 0
	for _, rarityId in HeroRoster.RarityOrder do
		local bucket = byRarity[rarityId]
		if bucket and #bucket > 0 then
			totalWeight += StarterDraftConfig.Rates[rarityId] or 0
		end
	end

	local roll = random() * totalWeight
	local chosenBucket: { string }? = nil
	for _, rarityId in HeroRoster.RarityOrder do
		local bucket = byRarity[rarityId]
		local weight = StarterDraftConfig.Rates[rarityId] or 0
		if bucket and #bucket > 0 and weight > 0 then
			chosenBucket = bucket
			roll -= weight
			if roll < 0 then
				break
			end
		end
	end

	return pickFrom(random, chosenBucket or pool)
end

-- Ensures a pending draft has an initial candidate rolled. Preserves any existing candidate on rejoin.
function StarterDraftConfig.ensureInitial(
	state: SaveData,
	random: () -> number,
	excluded: { [string]: boolean }?
): boolean
	if state.status ~= "pending" or state.current ~= "" then
		return false
	end
	local avoid: { [string]: boolean }? = if state.banked ~= "" then { [state.banked] = true } else nil
	state.current = StarterDraftConfig.rollCandidate(random, avoid, excluded)
	return true
end

-- Banks the current candidate into the alternate slot (replacing any prior banked hero).
function StarterDraftConfig.applyBank(state: SaveData): boolean
	if not StarterDraftConfig.canBank(state) then
		return false
	end
	state.banked = state.current
	return true
end

-- Consumes one free reroll and rolls a fresh current candidate distinct from current and banked.
function StarterDraftConfig.applyReroll(
	state: SaveData,
	random: () -> number,
	excluded: { [string]: boolean }?
): (boolean, string?)
	if not StarterDraftConfig.canReroll(state) then
		return false, nil
	end
	local avoid: { [string]: boolean } = { [state.current] = true }
	if state.banked ~= "" then
		avoid[state.banked] = true
	end
	local nextHero = StarterDraftConfig.rollCandidate(random, avoid, excluded)
	state.current = nextHero
	state.rerollsUsed += 1
	return true, nextHero
end

return StarterDraftConfig
