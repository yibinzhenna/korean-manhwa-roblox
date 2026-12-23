--!strict

local HeroRoster = require(script.Parent.Parent.HeroRoster)
local OfflineGainsConfig = require(script.Parent.OfflineGainsConfig)
local SummoningConfig = require(script.Parent.SummoningConfig)

export type Action = { label: string, panel: string }

local RewardFollowUp = {}

local function positive(value: unknown): number
	return if type(value) == "number" and value > 0 and value < math.huge then value else 0
end

function RewardFollowUp.creditLines(summary: unknown): { string }
	local lines: { string } = {}
	if type(summary) ~= "table" then
		return lines
	end

	local function credit(amount: number, destination: string)
		if amount > 0 then
			table.insert(lines, `+{OfflineGainsConfig.formatNumber(amount)} to {destination}`)
		end
	end

	local receipt = summary :: { [string]: unknown }
	local encounter = if type(receipt.encounter) == "table" then receipt.encounter :: { [string]: unknown } else nil
	credit(positive(receipt.coins) + positive(if encounter then encounter.coins else nil), "your Won balance")
	credit(positive(receipt.xp), "Hero XP")
	credit(positive(if encounter then encounter.gems else nil), "your Gems balance")
	return lines
end

function RewardFollowUp.canTrain(state: { level: number, stars: number, ascension: number? }?, won: number?): boolean
	return state ~= nil
		and state.level < HeroRoster.getLevelCap(state.stars, state.ascension)
		and positive(won) >= HeroRoster.getLevelCost(state.level)
end

function RewardFollowUp.nextAction(tickets: number?, canTrain: boolean): Action
	if positive(tickets) >= SummoningConfig.EDICT_COST then
		return { label = "Summon", panel = "SummoningHall" }
	elseif canTrain then
		return { label = "Train", panel = "Heroes" }
	end
	return { label = "Campaign", panel = "Story" }
end

function RewardFollowUp.summonFailure(text: string): string
	if text:find("no longer available", 1, true) then
		return "Limited ended. Pick Standard."
	elseif text:find("needs", 1, true) then
		return `{text} Wait for more Tickets.`
	elseif text:find("before summoning", 1, true) then
		return text
	end
	return `{text} Try again in a moment.`
end

return RewardFollowUp
