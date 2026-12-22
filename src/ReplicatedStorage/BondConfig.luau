--!strict

-- Synergy Bonds: legacy faction and sworn bonds, fighting styles, series and cross-series lineups.
-- Only the highest reached tier of each bond applies; bonuses add together per stat and multiply
-- the summed team stats.

local HeroRoster = require(script.Parent.HeroRoster)

type Stats = HeroRoster.Stats

export type BondTier = {
	count: number,
	bonus: { [string]: number },
}

export type BondKind = "Faction" | "Trait" | "Sworn" | "Series" | "Alliance"

export type Bond = {
	id: string,
	name: string,
	hanzi: string,
	kind: BondKind,
	key: string, -- faction id, style id, series name, or the bond's own id
	-- Sworn bonds only: the heroes it counts.
	heroes: { string }?,
	color: Color3,
	tiers: { BondTier },
}

export type ActiveBond = {
	id: string,
	name: string,
	hanzi: string,
	kind: BondKind,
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
		name = "Field Command",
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
		-- Solo parties keep the health and attack budget formerly inherited from the Blood faction.
		tiers = {
			{ count = 2, bonus = { ATK = 0.05, HP = 0.15 } },
			{ count = 4, bonus = { ATK = 0.28, HP = 0.20, DEF = 0.05 } },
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

BondConfig.RiftAlliance = {
	id = "rift_alliance",
	name = "Rift Alliance",
	hanzi = "",
	kind = "Alliance",
	key = "rift_alliance",
	color = rgb(113, 174, 211),
	tiers = {
		{ count = 3, bonus = { DEF = 0.10 } },
		{ count = 5, bonus = { ATK = 0.12, DEF = 0.10 } },
	},
} :: Bond

local function countLineup(heroIds: { string })
	local counts = {
		factions = {} :: { [string]: number },
		styles = {} :: { [string]: number },
		series = {} :: { [string]: number },
		legacy = {} :: { [string]: boolean },
		distinctSeries = 0,
	}
	local seen: { [string]: boolean } = {}
	for _, heroId in heroIds do
		local hero = HeroRoster.getHero(heroId)
		if not hero then
			continue
		end
		local memberId = hero.awakensFrom or heroId
		if seen[memberId] then
			continue
		end
		seen[memberId] = true
		counts.styles[hero.style] = (counts.styles[hero.style] or 0) + 1
		local series = hero.series
		if series then
			local members = counts.series[series] or 0
			counts.series[series] = members + 1
			counts.distinctSeries += if members == 0 then 1 else 0
		else
			counts.factions[hero.faction] = (counts.factions[hero.faction] or 0) + 1
			counts.legacy[memberId] = true
		end
	end
	return counts
end

-- Every bond with the lineup's current count, active or not (for the Bonds popup).
function BondConfig.getProgress(heroIds: { string }): { BondProgress }
	local counts = countLineup(heroIds)
	local progress: { BondProgress } = {}
	local bonds = table.clone(BondConfig.Bonds)
	table.move(BondConfig.SeriesBonds, 1, #BondConfig.SeriesBonds, #bonds + 1, bonds)
	table.insert(bonds, BondConfig.RiftAlliance)
	for _, bond in bonds do
		local count = 0
		if bond.kind == "Faction" then
			count = counts.factions[bond.key] or 0
		elseif bond.kind == "Trait" then
			count = counts.styles[bond.key] or 0
		elseif bond.kind == "Series" then
			count = counts.series[bond.key] or 0
		elseif bond.kind == "Alliance" then
			count = counts.distinctSeries
		else
			local sworn: { string } = bond.heroes or {}
			for _, heroId in sworn do
				if counts.legacy[heroId] then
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
