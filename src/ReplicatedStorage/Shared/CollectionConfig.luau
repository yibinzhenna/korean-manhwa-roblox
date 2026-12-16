--!strict

-- 英雄譜 Collection bonus: every hero owned, deployed or not, adds a small share of ATK, HP and DEF to the
-- whole team, so each new hero strengthens the squad a little. Derived from the owned roster: nothing is
-- saved. HeroLineupService (server) applies it; the Hero Archive only displays it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BondConfig = require(ReplicatedStorage.BondConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)

local CollectionConfig = {
	BONUS_PER_HERO = 0.001,
	MAX_HEROES = #HeroRoster.Heroes + #HeroRoster.LaunchHeroes,
	STATS = { "ATK", "HP", "DEF" },
}

-- Share added for `owned` heroes; junk counts as none, and the roster size is the ceiling.
function CollectionConfig.bonus(owned: unknown): number
	if type(owned) ~= "number" or owned ~= owned or owned <= 0 then
		return 0
	end
	return math.min(math.floor(owned), CollectionConfig.MAX_HEROES) * CollectionConfig.BONUS_PER_HERO
end

-- Scales each deployed hero's STATS in place and recomputes the team totals and CP.
function CollectionConfig.applyToTeam(result: BondConfig.TeamResult, owned: unknown)
	local bonus = CollectionConfig.bonus(owned)
	if bonus <= 0 then
		return
	end
	local cp = 0
	local teamStats = result.stats :: any
	for _, stats in result.heroStats do
		local heroStats = stats :: any
		for _, stat in CollectionConfig.STATS do
			local before: number = heroStats[stat]
			local after = before + math.floor(before * bonus)
			heroStats[stat] = after
			teamStats[stat] += after - before
		end
		cp += HeroRoster.computeCP(stats)
	end
	result.cp = cp
end

-- "+3.5% ATK/HP/DEF from 7 heroes."
function CollectionConfig.describe(owned: number): string
	local percent = math.floor(CollectionConfig.bonus(owned) * 1000 + 0.5) / 10
	return `+{percent}% {table.concat(CollectionConfig.STATS, "/")} from {owned} {if owned == 1
		then "hero"
		else "heroes"}.`
end

return CollectionConfig
