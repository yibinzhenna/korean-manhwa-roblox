--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HeroRoster = require(ReplicatedStorage.HeroRoster)

local SummonFeedback = {}

export type Milestone = {
	heroId: string,
	name: string,
	rarity: string,
	tag: string,
	accent: Color3,
	cue: string,
}

export type MotionSpec = {
	animated: boolean,
	enterSeconds: number,
	exitSeconds: number,
	holdSeconds: number,
}

function SummonFeedback.pickMilestone(confirmed: boolean, pulls: { any }?): Milestone?
	if confirmed ~= true or type(pulls) ~= "table" then
		return nil
	end

	local bestHero: HeroRoster.Hero? = nil
	local bestRarity: HeroRoster.Rarity? = nil
	local bestIsNew = false
	for _, pull in ipairs(pulls) do
		if type(pull) ~= "table" or type(pull.heroId) ~= "string" then
			continue
		end
		if pull.rarity ~= "Legendary" and pull.rarity ~= "Mythic" then
			continue
		end
		local hero = HeroRoster.getHero(pull.heroId)
		local rarity = HeroRoster.Rarities[pull.rarity]
		local isNew = pull.isNew == true
		if
			hero
			and (
				not bestRarity
				or rarity.order > bestRarity.order
				or (rarity.order == bestRarity.order and isNew and not bestIsNew)
			)
		then
			bestHero = hero
			bestRarity = rarity
			bestIsNew = isNew
		end
	end

	if not bestHero or not bestRarity then
		return nil
	end
	return {
		heroId = bestHero.id,
		name = bestHero.name,
		rarity = bestRarity.id,
		tag = string.upper(bestRarity.label) .. " PULL",
		accent = bestRarity.color,
		cue = "summon_reveal",
	}
end

function SummonFeedback.motionSpec(reducedMotion: boolean): MotionSpec
	return {
		animated = not reducedMotion,
		enterSeconds = if reducedMotion then 0 else 0.18,
		exitSeconds = if reducedMotion then 0 else 0.2,
		holdSeconds = 2.6,
	}
end

return SummonFeedback
