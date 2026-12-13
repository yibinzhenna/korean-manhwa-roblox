--!strict

-- 靈獸 Spirit beasts: one of the Four Symbols walks with the team. The player keeps one bond level, raised
-- by feeding Coins, and chooses which beast is out; each beast turns that level into a different stat.
-- A beast opens with Storyline progress and changing beast is free. Saved as two optional fields of the
-- `heroes` section: `beast` (index, 0 = none) and `beastLevel`.
--
-- The server applies the bonus to the published team (HeroLineupService.publishTeam), after the formation
-- and before Rebirth. SPD decides turn order and is never touched.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BondConfig = require(ReplicatedStorage.BondConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)

export type Beast = {
	name: string,
	hanzi: string,
	-- Storyline stage that must be cleared.
	stage: number,
	-- Share added to each stat of every deployed hero, per bond level.
	bonus: { [string]: number },
}

local BeastConfig = {
	MAX_LEVEL = 20,
	-- Bond level L needs Storyline stage (L - 1) * STAGES_PER_LEVEL cleared.
	STAGES_PER_LEVEL = 5,
	STATS = { "ATK", "HP", "DEF" },
}

BeastConfig.Beasts = {
	{ name = "Azure Dragon", hanzi = "青龍", stage = 10, bonus = { ATK = 0.01 } },
	{ name = "Vermilion Bird", hanzi = "朱雀", stage = 25, bonus = { HP = 0.015 } },
	{ name = "Black Tortoise", hanzi = "玄武", stage = 40, bonus = { DEF = 0.015 } },
	{ name = "White Tiger", hanzi = "白虎", stage = 60, bonus = { ATK = 0.006, HP = 0.006, DEF = 0.006 } },
} :: { Beast }

-- A beast's index, or 0 for none, whatever is passed in.
function BeastConfig.sanitize(value: unknown): number
	if type(value) ~= "number" or value ~= value or value < 1 or value > #BeastConfig.Beasts or value % 1 ~= 0 then
		return 0
	end
	return value
end

-- A bond level inside 0..MAX_LEVEL, whatever is passed in.
function BeastConfig.sanitizeLevel(value: unknown): number
	if type(value) ~= "number" or value ~= value or value < 1 then
		return 0
	end
	return math.min(math.floor(value), BeastConfig.MAX_LEVEL)
end

function BeastConfig.get(index: unknown): Beast?
	return BeastConfig.Beasts[BeastConfig.sanitize(index)]
end

-- True when Storyline progress `cleared` has opened the beast.
function BeastConfig.isUnlocked(index: unknown, cleared: unknown): boolean
	local beast = BeastConfig.get(index)
	return beast ~= nil and type(cleared) == "number" and cleared >= beast.stage
end

-- Coins to raise the bond to `level` (1..MAX_LEVEL); nil past the last.
function BeastConfig.cost(level: number): number?
	if level < 1 or level > BeastConfig.MAX_LEVEL or level % 1 ~= 0 then
		return nil
	end
	return 400 + 150 * level + 25 * level * level
end

-- Storyline stage that must be cleared before the bond can reach `level` (0 = none).
function BeastConfig.stageNeeded(level: number): number
	return (level - 1) * BeastConfig.STAGES_PER_LEVEL
end

-- The beast after `index` that `cleared` has opened, wrapping round; 0 when none is open.
function BeastConfig.nextUnlocked(index: unknown, cleared: unknown): number
	local count = #BeastConfig.Beasts
	local from = BeastConfig.sanitize(index)
	for step = 1, count do
		local candidate = (from + step - 1) % count + 1
		if BeastConfig.isUnlocked(candidate, cleared) then
			return candidate
		end
	end
	return 0
end

-- Thousandths of a stat the beast adds at bond level `bond`, as a whole number.
function BeastConfig.thousandths(share: number, bond: number): number
	return math.floor(share * 1000 + 0.5) * bond
end

local function percent(share: number): string
	return tostring(math.floor(share * 1000 + 0.5) / 10)
end

-- "+3% ATK" for the beast at the bond level; "" for no beast.
function BeastConfig.describeBonus(index: unknown, level: unknown): string
	local beast = BeastConfig.get(index)
	if not beast then
		return ""
	end
	local bond = BeastConfig.sanitizeLevel(level)
	local parts = {}
	for _, stat in BeastConfig.STATS do
		local share = beast.bonus[stat]
		if share then
			table.insert(parts, `+{percent(share * bond)}% {stat}`)
		end
	end
	return table.concat(parts, ", ")
end

-- "Azure Dragon, bond 3 / 20 · +3% ATK"
function BeastConfig.describe(index: unknown, level: unknown): string
	local beast = BeastConfig.get(index)
	if not beast then
		return "No spirit beast"
	end
	local bond = BeastConfig.sanitizeLevel(level)
	return `{beast.name}, bond {bond} / {BeastConfig.MAX_LEVEL} · {BeastConfig.describeBonus(index, bond)}`
end

-- Scales every deployed hero's stats in place and keeps the team totals and CP consistent. Whole numbers,
-- rounded down.
function BeastConfig.applyToTeam(result: BondConfig.TeamResult, index: unknown, level: unknown)
	local beast = BeastConfig.get(index)
	local bond = BeastConfig.sanitizeLevel(level)
	if not beast or bond <= 0 then
		return
	end
	local teamStats = result.stats :: any
	local cp = 0
	for _, stats in result.heroStats do
		local heroStats = stats :: any
		for _, stat in BeastConfig.STATS do
			local share = beast.bonus[stat]
			if share then
				local before: number = heroStats[stat]
				-- Thousandths, in whole numbers: 0.015 * 15 * 2040 must be 459, not 458.99.
				local after = before + before * BeastConfig.thousandths(share, bond) // 1000
				heroStats[stat] = after
				teamStats[stat] += after - before
			end
		end
		cp += HeroRoster.computeCP(stats)
	end
	result.cp = cp
end

return BeastConfig
