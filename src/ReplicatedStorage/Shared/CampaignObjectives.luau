--!strict

local TowerCampaignConfig = require(script.Parent.TowerCampaignConfig)

local CampaignObjectives = {}
type Difficulty = "normal" | TowerCampaignConfig.ReplayDifficulty
type SequenceState = "done" | "current" | "locked"
type Attempt = {
	outcome: "victory" | "defeat" | "timeout",
	rounds: number,
	towerAttemptStars: number?,
}

local difficultyOrder: { Difficulty } = { "normal", "hard", "nightmare" }
CampaignObjectives.DIFFICULTY_ORDER = table.freeze(difficultyOrder)
CampaignObjectives.DIFFICULTY_NAMES = table.freeze({
	normal = "Normal",
	hard = TowerCampaignConfig.ReplayDifficultyNames.hard,
	nightmare = TowerCampaignConfig.ReplayDifficultyNames.nightmare,
})
CampaignObjectives.OBJECTIVES = table.freeze({
	{ key = "win", label = "Win" },
	{
		key = "quick",
		label = "Quick Clear",
		detail = `Win in {TowerCampaignConfig.QUICK_CLEAR_ROUNDS} rounds or fewer`,
	},
	{ key = "survival", label = "Full Squad Survival", detail = "All allies alive" },
})

function CampaignObjectives.evaluateAttempt(result: Attempt): { win: boolean, quick: boolean?, survival: boolean? }
	if result.outcome ~= "victory" then
		return { win = false, quick = false, survival = false }
	end

	local rounds, stars = result.rounds, result.towerAttemptStars
	if type(rounds) == "number" and type(stars) == "number" then
		local quick = TowerCampaignConfig.starsForVictory(rounds, false) == 2
		local survival = stars - 1 - (if quick then 1 else 0) == 1
		if TowerCampaignConfig.starsForVictory(rounds, survival) == stars then
			return { win = true, quick = quick, survival = survival }
		end
	end
	return { win = true, quick = nil, survival = nil }
end

function CampaignObjectives.resultsActions(result: Attempt)
	local won = result.outcome == "victory"
	local canImprove = not won or result.towerAttemptStars ~= 3
	return { retry = canImprove, editLineup = canImprove, continue = won, close = not won }
end

function CampaignObjectives.difficultySequence(normalOpen: boolean, hardOpen: boolean, nightmareOpen: boolean)
	local unlocked = { normalOpen, hardOpen, nightmareOpen }
	local steps: { { key: Difficulty, name: string, state: SequenceState } } = {}
	for index, key in difficultyOrder do
		table.insert(steps, {
			key = key :: Difficulty,
			name = CampaignObjectives.DIFFICULTY_NAMES[key],
			state = if not unlocked[index] then "locked" elseif unlocked[index + 1] then "done" else "current",
		})
	end
	return steps
end

return CampaignObjectives
