--!strict

-- 經脈 Meridians: a permanent track of acupoints, opened one after another with Coins. Each acupoint adds a
-- share of one stat to the whole deployed team; the twelve meridians open as the Storyline is cleared.
-- Saved as one number (acupoints opened) in the `heroes` section. HeroLineupService (server) opens
-- acupoints and applies the bonus; the Hero Archive only displays it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BondConfig = require(ReplicatedStorage.BondConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)

export type Bonus = { ATK: number, HP: number, DEF: number }

local MeridianConfig = {
	-- The twelve regular meridians, in the order Qi travels them.
	NAMES = {
		"Lung",
		"Large Intestine",
		"Stomach",
		"Spleen",
		"Heart",
		"Small Intestine",
		"Bladder",
		"Kidney",
		"Pericardium",
		"Triple Burner",
		"Gallbladder",
		"Liver",
	},
	POINTS_PER_MERIDIAN = 6,
	-- Acupoints cycle through these stats, one each.
	STATS = { "ATK", "HP", "DEF" },
	BONUS_PER_POINT = 0.01,
	-- Meridian m needs Storyline stage (m - 1) * STAGES_PER_MERIDIAN cleared.
	STAGES_PER_MERIDIAN = 10,
}

MeridianConfig.MAX_POINTS = #MeridianConfig.NAMES * MeridianConfig.POINTS_PER_MERIDIAN

-- Acupoints opened, from a saved or reported value; junk counts as none.
function MeridianConfig.sanitize(opened: unknown): number
	if type(opened) ~= "number" or opened ~= opened or opened <= 0 then
		return 0
	end
	return math.min(math.floor(opened), MeridianConfig.MAX_POINTS)
end

-- Coins to open acupoint number `point` (1..MAX_POINTS); nil past the last.
function MeridianConfig.cost(point: number): number?
	if point < 1 or point > MeridianConfig.MAX_POINTS or point % 1 ~= 0 then
		return nil
	end
	return 200 + 60 * point + 4 * point * point
end

-- The meridian (1..12) acupoint number `point` lies on.
function MeridianConfig.meridianOf(point: number): number
	return (point - 1) // MeridianConfig.POINTS_PER_MERIDIAN + 1
end

-- Storyline stage that must be cleared before acupoint `point` can be opened (0 = none).
function MeridianConfig.stageNeeded(point: number): number
	return (MeridianConfig.meridianOf(point) - 1) * MeridianConfig.STAGES_PER_MERIDIAN
end

-- Share added to each stat with `opened` acupoints open.
function MeridianConfig.bonus(opened: unknown): Bonus
	local count = MeridianConfig.sanitize(opened)
	local stats = #MeridianConfig.STATS
	local bonus: { [string]: number } = {}
	for index, stat in MeridianConfig.STATS do
		-- Acupoints index, index + stats, index + 2 * stats, ... belong to this stat.
		bonus[stat] = ((count - index) // stats + 1) * MeridianConfig.BONUS_PER_POINT
	end
	return bonus :: any
end

-- Scales each deployed hero's STATS in place and recomputes the team totals and CP.
function MeridianConfig.applyToTeam(result: BondConfig.TeamResult, opened: unknown)
	if MeridianConfig.sanitize(opened) <= 0 then
		return
	end
	local bonus = MeridianConfig.bonus(opened) :: any
	local cp = 0
	local teamStats = result.stats :: any
	for _, stats in result.heroStats do
		local heroStats = stats :: any
		for _, stat in MeridianConfig.STATS do
			local before: number = heroStats[stat]
			local after = before + math.floor(before * bonus[stat])
			heroStats[stat] = after
			teamStats[stat] += after - before
		end
		cp += HeroRoster.computeCP(stats)
	end
	result.cp = cp
end

local function percent(share: number): string
	return tostring(math.floor(share * 1000 + 0.5) / 10)
end

-- "Meridians 7 / 72 · +3% ATK, +2% HP, +2% DEF"
function MeridianConfig.describe(opened: unknown): string
	local count = MeridianConfig.sanitize(opened)
	local bonus = MeridianConfig.bonus(count) :: any
	local parts = {}
	for _, stat in MeridianConfig.STATS do
		table.insert(parts, `+{percent(bonus[stat])}% {stat}`)
	end
	return `Meridians {count} / {MeridianConfig.MAX_POINTS} · {table.concat(parts, ", ")}`
end

-- What the next acupoint is and gives: "Stomach Meridian, acupoint 2: +1% HP"; nil when all are open.
function MeridianConfig.describeNext(opened: unknown): string?
	local point = MeridianConfig.sanitize(opened) + 1
	if point > MeridianConfig.MAX_POINTS then
		return nil
	end
	local meridian = MeridianConfig.meridianOf(point)
	local within = (point - 1) % MeridianConfig.POINTS_PER_MERIDIAN + 1
	local stat = MeridianConfig.STATS[(point - 1) % #MeridianConfig.STATS + 1]
	return `{MeridianConfig.NAMES[meridian]} Meridian, acupoint {within}: +{percent(MeridianConfig.BONUS_PER_POINT)}% {stat}`
end

return MeridianConfig
