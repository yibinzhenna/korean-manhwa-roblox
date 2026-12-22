--!strict

-- What the Rebirth scroll shows before the player commits: the seals a rebirth pays now, the record share,
-- the next stage that would pay more, where the next life starts, and whether now is a good time.
-- Pure Luau and display only: RebirthService computes the real grant from its own records.

local DaoTreeConfig = require(script.Parent.DaoTreeConfig)
local RebirthConfig = require(script.Parent.RebirthConfig)

export type Input = {
	daoSeals: number,
	bestStage: number,
	runStart: number,
	ranks: DaoTreeConfig.Ranks,
	-- Highest stage cleared this run.
	cleared: number,
}

export type Cue = "locked" | "complete" | "good" | "wait"

export type Row = { id: string, label: string, value: string }

export type Preview = {
	eligible: boolean,
	-- Seals a rebirth now would add (0 = not eligible, or the seals are complete).
	sealsNow: number,
	recordSeals: number,
	-- The stage this run must clear before it may rebirth.
	requiredStage: number,
	-- The first later stage at which a rebirth pays more, and what it pays; nil once nothing more can be paid.
	nextStage: number?,
	nextSeals: number?,
	-- `highestCleared` the next life starts with (Rebirth Head Start); the arena opens on the stage after it.
	restartStage: number,
	-- How many times stronger the seal bonus would be after a rebirth now.
	bonusFactor: number,
	cue: Cue,
	cueText: string,
	rows: { Row },
}

local RebirthPreview = {
	-- "A good time": a rebirth now multiplies the seal bonus by at least this.
	GOOD_BONUS_FACTOR = 1.5,
	-- How far ahead the next milestone is searched for.
	SCAN_STAGES = 60,
	ROW_ORDER = { "now", "record", "next", "restart" },
}

local function finite(value: unknown): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function whole(value: unknown, maxValue: number): number
	if not finite(value) then
		return 0
	end
	return math.floor(math.clamp(value :: number, 0, maxValue))
end

local function plural(count: number): string
	return if count == 1 then "Prestige Seal" else "Prestige Seals"
end

function RebirthPreview.build(input: Input): Preview
	local seals = whole(input.daoSeals, RebirthConfig.MAX_DAO_SEALS)
	local best = whole(input.bestStage, RebirthConfig.MAX_STAGE)
	local runStart = whole(input.runStart, RebirthConfig.MAX_STAGE)
	local cleared = whole(input.cleared, RebirthConfig.MAX_STAGE)
	local ranks: DaoTreeConfig.Ranks = if typeof(input.ranks) == "table" then input.ranks else {}

	local function granted(stage: number): (number, number)
		local yield = RebirthConfig.sealsForRebirth(stage, best, runStart)
		local total = RebirthConfig.sealsGranted(seals, yield.total)
		return total, math.min(yield.record, total)
	end

	local complete = seals >= RebirthConfig.MAX_DAO_SEALS
	local requiredStage = RebirthConfig.rebirthStage(runStart)
	local sealsNow, recordSeals = granted(cleared)
	local eligible = sealsNow > 0

	local nextStage: number? = nil
	local nextSeals: number? = nil
	if not complete then
		local from = math.max(cleared + 1, requiredStage)
		for stage = from, math.min(from + RebirthPreview.SCAN_STAGES, RebirthConfig.MAX_STAGE) do
			local total = granted(stage)
			if total > sealsNow then
				nextStage, nextSeals = stage, total
				break
			end
		end
	end

	local restartStage = RebirthConfig.restartStage(ranks, best, cleared)
	local bonusFactor = RebirthConfig.getMultiplier(seals + sealsNow) / RebirthConfig.getMultiplier(seals)

	local cue: Cue
	local cueText: string
	if complete then
		cue, cueText = "complete", "You have reached the Prestige Seal cap."
	elseif not eligible then
		cue, cueText = "locked", `Clear Stage {requiredStage} to unlock Prestige.`
	elseif bonusFactor >= RebirthPreview.GOOD_BONUS_FACTOR then
		cue, cueText = "good", `A good time to Prestige: your bonus grows x{string.format("%.1f", bonusFactor)}.`
	elseif nextStage then
		cue, cueText = "wait", `Climb on: Stage {nextStage} pays {nextSeals} {plural(nextSeals :: number)}.`
	else
		-- No later stage pays more (this rebirth fills the last seals), so there is nothing to wait for.
		cue, cueText = "good", "A good time to Prestige: no later stage pays more."
	end

	local rows: { Row } = {
		{
			id = "now",
			label = "Reward now",
			value = if eligible
				then `+{sealsNow} {plural(sealsNow)}  ->  {RebirthConfig.formatBonus(seals + sealsNow)}`
				elseif complete then "Seal cap reached"
				else `From Stage {requiredStage}`,
		},
		{
			id = "record",
			label = "Record bonus",
			value = if recordSeals > 0
				then `+{recordSeals} (new best: Stage {cleared})`
				elseif best > 0 then `None (best: Stage {best})`
				else "None yet",
		},
		{
			id = "next",
			label = "Next milestone",
			value = if nextStage then `Stage {nextStage}: +{nextSeals} {plural(nextSeals :: number)}` else "None",
		},
		{
			id = "restart",
			label = "Restart stage",
			value = `Stage {restartStage + 1}`,
		},
	}

	return {
		eligible = eligible,
		sealsNow = sealsNow,
		recordSeals = recordSeals,
		requiredStage = requiredStage,
		nextStage = nextStage,
		nextSeals = nextSeals,
		restartStage = restartStage,
		bonusFactor = bonusFactor,
		cue = cue,
		cueText = cueText,
		rows = rows,
	}
end

return RebirthPreview
