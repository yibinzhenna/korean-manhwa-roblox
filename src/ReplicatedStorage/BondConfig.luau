--!strict

-- Synergy Bonds: faction, fighting style, sworn and manhwa series bonds, plus team totals.
-- Only the highest reached tier of each bond applies; bonuses add together per stat and multiply
-- the summed team stats.

local HeroRoster = require(script.Parent.HeroRoster)

type Stats = HeroRoster.Stats

export type BondTier = {
	count: number,
	bonus: { [string]: number },
}

export type Bond = {
	id: string,
	name: string,
	hanzi: string,
	kind: "Faction" | "Trait" | "Sworn" | "Series",
	key: string, -- faction id, style id, series name, or the bond's own id for a sworn bond
	-- Sworn bonds only: the heroes it counts.
	heroes: { string }?,
	color: Color3,
	tiers: { BondTier },
}

export type ActiveBond = {
	id: string,
	name: string,
	hanzi: string,
	kind: "Faction" | "Trait" | "Sworn" | "Series",
	color: Color3,
	count: number,
	tierCount: number,
	nextCount: number?,
	bonus: { [string]: number },
}

export type BondProgress = {
	bond: Bond,
	count: number,
	activeTier: BondTier?,
}

export type LineupEntry = {
	heroId: string,
	level: number,
	stars: number,
	gear: HeroRoster.GearLevels?,
	ascension: number?,
}

export type TeamResult = {
	stats: Stats,
	baseStats: Stats,
	cp: number,
	heroStats: { [string]: Stats },
	activeBonds: { ActiveBond },
	multipliers: { [string]: number },
}

local rgb = Color3.fromRGB
local Factions = HeroRoster.Factions

local BondConfig = {}

BondConfig.CAMPAIGN_STARTING_ENERGY = 15

BondConfig.Bonds = {
	{
		id = "mount_hua_sword_pact",
		name = "Mount Hua Sword Pact",
		hanzi = "華",
		kind = "Faction",
		key = "MountHua",
		color = Factions.MountHua.color,
		tiers = {
			{ count = 2, bonus = { ATK = 0.12 } },
			{ count = 4, bonus = { ATK = 0.25, SPD = 0.08 } },
		},
	},
	{
		id = "wudang_harmony",
		name = "Wudang Harmony",
		hanzi = "武",
		kind = "Faction",
		key = "Wudang",
		color = Factions.Wudang.color,
		tiers = {
			{ count = 2, bonus = { DEF = 0.15 } },
			{ count = 4, bonus = { HP = 0.18, DEF = 0.2 } },
		},
	},
	{
		id = "tang_shadow_web",
		name = "Tang Shadow Web",
		hanzi = "唐",
		kind = "Faction",
		key = "Tang",
		color = Factions.Tang.color,
		tiers = {
			{ count = 2, bonus = { SPD = 0.1 } },
			{ count = 4, bonus = { ATK = 0.15, SPD = 0.15 } },
		},
	},
	{
		id = "blood_sect_dominion",
		name = "Blood Sect Dominion",
		hanzi = "血",
		kind = "Faction",
		key = "Blood",
		color = Factions.Blood.color,
		tiers = {
			{ count = 2, bonus = { HP = 0.15 } },
			{ count = 4, bonus = { ATK = 0.2, HP = 0.2 } },
		},
	},
	{
		id = "sworn_brotherhood",
		name = "Sworn Brotherhood",
		hanzi = "義",
		kind = "Trait",
		key = "Command",
		color = rgb(184, 140, 60),
		tiers = {
			{ count = 2, bonus = { ATK = 0.08, HP = 0.08 } },
			{ count = 3, bonus = { ATK = 0.12, HP = 0.12, DEF = 0.05 } },
		},
	},
	{
		id = "iron_vanguard",
		name = "Iron Vanguard",
		hanzi = "鐵",
		kind = "Trait",
		key = "Bastion",
		color = rgb(112, 112, 120),
		tiers = {
			{ count = 2, bonus = { DEF = 0.12 } },
			{ count = 3, bonus = { HP = 0.15, DEF = 0.18 } },
		},
	},
	{
		id = "swift_pursuit",
		name = "Swift Pursuit",
		hanzi = "追",
		kind = "Trait",
		key = "Swift",
		color = rgb(196, 138, 48),
		tiers = {
			{ count = 2, bonus = { SPD = 0.1 } },
			{ count = 3, bonus = { ATK = 0.08, SPD = 0.16 } },
		},
	},
	{
		id = "celestial_arts",
		name = "Celestial Arts",
		hanzi = "玄",
		kind = "Trait",
		key = "Arcane",
		color = rgb(96, 120, 170),
		tiers = {
			{ count = 2, bonus = { ATK = 0.1 } },
			{ count = 3, bonus = { ATK = 0.18, SPD = 0.06 } },
		},
	},
	-- The log of the Guard, the one who reads it, and the sister it was kept for.
	{
		id = "witness_and_keeper",
		name = "Witness and Keeper",
		hanzi = "證",
		kind = "Sworn",
		key = "witness_and_keeper",
		heroes = { "mei_lan", "ah_yu", "lin_mei" },
		color = rgb(120, 176, 150),
		tiers = {
			{ count = 2, bonus = { DEF = 0.08 } },
			{ count = 3, bonus = { HP = 0.1, DEF = 0.12 } },
		},
	},
} :: { Bond }

-- The legacy catalog still supplies the Heroes guide's faction, trait and sworn examples.
BondConfig.SeriesBonds = {
	{
		id = "series_lookism",
		name = "Lookism",
		hanzi = "拳",
		kind = "Series",
		key = "Lookism",
		color = rgb(118, 148, 187),
		tiers = {
			{ count = 2, bonus = { ATK = 0.05 } },
			{ count = 4, bonus = { ATK = 0.08, HP = 0.05 } },
		},
	},
	{
		id = "series_solo_leveling",
		name = "Solo Leveling",
		hanzi = "影",
		kind = "Series",
		key = "Solo Leveling",
		color = rgb(146, 112, 191),
		tiers = {
			{ count = 2, bonus = { ATK = 0.05 } },
			{ count = 4, bonus = { ATK = 0.08, DEF = 0.05 } },
		},
	},
	{
		id = "series_unordinary",
		name = "unOrdinary",
		hanzi = "能",
		kind = "Series",
		key = "unOrdinary",
		color = rgb(179, 119, 152),
		tiers = {
			{ count = 2, bonus = { DEF = 0.05 } },
			{ count = 4, bonus = { HP = 0.05, DEF = 0.08 } },
		},
	},
	{
		id = "series_orv",
		name = "Omniscient Reader's Viewpoint",
		hanzi = "書",
		kind = "Series",
		key = "Omniscient Reader's Viewpoint",
		color = rgb(103, 150, 159),
		tiers = {
			{ count = 2, bonus = { HP = 0.05 } },
			{ count = 4, bonus = { HP = 0.08, DEF = 0.05 } },
		},
	},
	{
		id = "series_eleceed",
		name = "Eleceed",
		hanzi = "雷",
		kind = "Series",
		key = "Eleceed",
		color = rgb(191, 151, 73),
		tiers = {
			{ count = 2, bonus = { SPD = 0.03 } },
			{ count = 4, bonus = { ATK = 0.05, SPD = 0.05 } },
		},
	},
	{
		id = "series_tbate",
		name = "The Beginning After the End",
		hanzi = "氣",
		kind = "Series",
		key = "The Beginning After the End",
		color = rgb(115, 158, 131),
		tiers = {
			{ count = 2, bonus = { HP = 0.05 } },
			{ count = 4, bonus = { ATK = 0.05, HP = 0.08 } },
		},
	},
	{
		id = "series_the_boxer",
		name = "The Boxer",
		hanzi = "鬥",
		kind = "Series",
		key = "The Boxer",
		color = rgb(178, 133, 112),
		tiers = {
			{ count = 2, bonus = { ATK = 0.05 } },
		},
	},
} :: { Bond }

local function countKeys(heroIds: { string }): ({ [string]: number }, { [string]: number }, { [string]: number })
	local factionCounts: { [string]: number } = {}
	local styleCounts: { [string]: number } = {}
	local seriesCounts: { [string]: number } = {}
	local seen: { [string]: boolean } = {}
	local seriesMembers: { [string]: boolean } = {}
	for _, heroId in heroIds do
		local hero = HeroRoster.getHero(heroId)
		if hero and not seen[heroId] then
			seen[heroId] = true
			factionCounts[hero.faction] = (factionCounts[hero.faction] or 0) + 1
			styleCounts[hero.style] = (styleCounts[hero.style] or 0) + 1
			local series = hero.series
			local memberId = hero.awakensFrom or heroId
			if series and not seriesMembers[memberId] then
				seriesMembers[memberId] = true
				seriesCounts[series] = (seriesCounts[series] or 0) + 1
			end
		end
	end
	return factionCounts, styleCounts, seriesCounts
end

-- Every bond with the lineup's current count, active or not (for the Bonds popup).
function BondConfig.getProgress(heroIds: { string }): { BondProgress }
	local factionCounts, styleCounts, seriesCounts = countKeys(heroIds)
	local fielded: { [string]: boolean } = {}
	for _, heroId in heroIds do
		fielded[heroId] = true
	end
	local progress: { BondProgress } = {}
	local bonds = table.clone(BondConfig.Bonds)
	table.move(BondConfig.SeriesBonds, 1, #BondConfig.SeriesBonds, #bonds + 1, bonds)
	for _, bond in bonds do
		local count = 0
		if bond.kind == "Faction" then
			count = factionCounts[bond.key] or 0
		elseif bond.kind == "Trait" then
			count = styleCounts[bond.key] or 0
		elseif bond.kind == "Series" then
			count = seriesCounts[bond.key] or 0
		else
			local sworn: { string } = bond.heroes or {}
			for _, heroId in sworn do
				if fielded[heroId] then
					count += 1
				end
			end
		end
		local activeTier: BondTier? = nil
		for _, tier in bond.tiers do
			if count >= tier.count then
				activeTier = tier
			end
		end
		table.insert(progress, { bond = bond, count = count, activeTier = activeTier })
	end
	return progress
end

function BondConfig.evaluate(heroIds: { string }): { ActiveBond }
	local active: { ActiveBond } = {}
	for _, entry in BondConfig.getProgress(heroIds) do
		local tier = entry.activeTier
		if tier then
			local nextCount: number? = nil
			for _, candidate in entry.bond.tiers do
				if candidate.count > tier.count then
					nextCount = candidate.count
					break
				end
			end
			table.insert(active, {
				id = entry.bond.id,
				name = entry.bond.name,
				hanzi = entry.bond.hanzi,
				kind = entry.bond.kind,
				color = entry.bond.color,
				count = entry.count,
				tierCount = tier.count,
				nextCount = nextCount,
				bonus = tier.bonus,
			})
		end
	end
	return active
end

local STAT_LABELS = { ATK = "ATK", HP = "HP", DEF = "DEF", SPD = "SPD" }

function BondConfig.describeBonus(bonus: { [string]: number }): string
	local parts = {}
	for _, stat in HeroRoster.STAT_ORDER do
		local value = bonus[stat]
		if value then
			table.insert(parts, `+{math.floor(value * 100 + 0.5)}% {STAT_LABELS[stat]}`)
		end
	end
	return table.concat(parts, ", ")
end

-- Sums the lineup's stats, applies active bond multipliers, and returns team CP.
function BondConfig.computeTeam(entries: { LineupEntry }): TeamResult
	local heroIds: { string } = {}
	local baseStats: Stats = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
	local heroStats: { [string]: Stats } = {}
	for _, entry in entries do
		if HeroRoster.getHero(entry.heroId) and not heroStats[entry.heroId] then
			table.insert(heroIds, entry.heroId)
			local stats = HeroRoster.computeStats(entry.heroId, entry.level, entry.stars, entry.gear, entry.ascension)
			heroStats[entry.heroId] = stats
			for _, stat in HeroRoster.STAT_ORDER do
				baseStats[stat] += stats[stat]
			end
		end
	end

	local activeBonds = BondConfig.evaluate(heroIds)
	local multipliers: { [string]: number } = { ATK = 1, HP = 1, DEF = 1, SPD = 1 }
	for _, bond in activeBonds do
		for stat, value in bond.bonus do
			multipliers[stat] += value
		end
	end

	local stats: Stats = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
	local cp = 0
	for heroId, heroBase in heroStats do
		local boosted: Stats = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
		for _, stat in HeroRoster.STAT_ORDER do
			boosted[stat] = math.floor(heroBase[stat] * multipliers[stat])
			stats[stat] += boosted[stat]
		end
		heroStats[heroId] = boosted
		cp += HeroRoster.computeCP(boosted)
	end

	return {
		stats = stats,
		baseStats = baseStats,
		cp = cp,
		heroStats = heroStats,
		activeBonds = activeBonds,
		multipliers = multipliers,
	}
end

return BondConfig
