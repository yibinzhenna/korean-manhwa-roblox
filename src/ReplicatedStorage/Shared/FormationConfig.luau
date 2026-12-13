--!strict

-- 陣法 Battle formations: the team fights in one formation at a time, and each strengthens part of it.
-- Slots 1-2 of a team are its front line, slots 3-5 its back line (BattleConfig). A formation opens with
-- Storyline progress, costs nothing and can be changed at any time; the choice is saved as the optional
-- field `heroes.formation` (0 = none) and holds for every team.
--
-- The server applies the bonus to the published team (HeroLineupService.publishTeam), after the Meridians
-- and before Rebirth. SPD decides turn order and is never touched.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BondConfig = require(ReplicatedStorage.BondConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)

export type Line = "all" | "front" | "back"

export type Formation = {
	name: string,
	hanzi: string,
	-- Storyline stage that must be cleared.
	stage: number,
	line: Line,
	-- Share added to each stat of the heroes on `line`.
	bonus: { [string]: number },
}

local FormationConfig = {
	-- The last slot of the front line.
	FRONT_SLOTS = 2,
	STATS = { "ATK", "HP", "DEF" },
}

FormationConfig.Formations = {
	{ name = "Long Snake", hanzi = "長蛇陣", stage = 5, line = "all", bonus = { ATK = 0.04, HP = 0.04 } },
	{ name = "Black Tortoise", hanzi = "玄武陣", stage = 15, line = "front", bonus = { HP = 0.2, DEF = 0.2 } },
	{ name = "Crane Wing", hanzi = "鶴翼陣", stage = 30, line = "back", bonus = { ATK = 0.12 } },
	{
		name = "Seven Stars",
		hanzi = "七星陣",
		stage = 50,
		line = "all",
		bonus = { ATK = 0.06, HP = 0.06, DEF = 0.06 },
	},
} :: { Formation }

local LINE_TEXT = { all = "All heroes", front = "Front line", back = "Back line" }

-- A formation's index, or 0 for none, whatever is passed in.
function FormationConfig.sanitize(value: unknown): number
	if type(value) ~= "number" or value ~= value or value < 1 or value > #FormationConfig.Formations then
		return 0
	end
	return math.floor(value)
end

function FormationConfig.get(index: unknown): Formation?
	return FormationConfig.Formations[FormationConfig.sanitize(index)]
end

-- True when Storyline progress `cleared` has opened the formation.
function FormationConfig.isUnlocked(index: unknown, cleared: unknown): boolean
	local formation = FormationConfig.get(index)
	return formation ~= nil and type(cleared) == "number" and cleared >= formation.stage
end

-- True when the formation strengthens the hero who fights in place `slot`. Empty team slots close up in
-- battle (LineupBattleSquad.build), so a place is counted over the deployed heroes only.
function FormationConfig.covers(formation: Formation, slot: number): boolean
	if formation.line == "front" then
		return slot <= FormationConfig.FRONT_SLOTS
	elseif formation.line == "back" then
		return slot > FormationConfig.FRONT_SLOTS
	end
	return true
end

-- "Front line +20% HP, +20% DEF"
function FormationConfig.describe(index: unknown): string
	local formation = FormationConfig.get(index)
	if not formation then
		return "No formation"
	end
	local parts = {}
	for _, stat in FormationConfig.STATS do
		local share = formation.bonus[stat]
		if share then
			table.insert(parts, `+{math.floor(share * 100 + 0.5)}% {stat}`)
		end
	end
	return `{LINE_TEXT[formation.line]} {table.concat(parts, ", ")}`
end

-- Scales the heroes of `team` (hero ids by slot; "" = empty) that the formation covers, in place, and
-- keeps the team totals and CP consistent. Whole numbers, rounded down.
function FormationConfig.applyToTeam(result: BondConfig.TeamResult, index: unknown, team: { string })
	local formation = FormationConfig.get(index)
	if not formation then
		return
	end
	local teamStats = result.stats :: any
	local place = 0
	for _, heroId in team do
		local heroStats = result.heroStats[heroId] :: any
		if heroStats then
			place += 1
		end
		if heroStats and FormationConfig.covers(formation, place) then
			for _, stat in FormationConfig.STATS do
				local share = formation.bonus[stat]
				if share then
					local before: number = heroStats[stat]
					local after = before + math.floor(before * share)
					heroStats[stat] = after
					teamStats[stat] += after - before
				end
			end
		end
	end
	local cp = 0
	for _, stats in result.heroStats do
		cp += HeroRoster.computeCP(stats)
	end
	result.cp = cp
end

return FormationConfig
