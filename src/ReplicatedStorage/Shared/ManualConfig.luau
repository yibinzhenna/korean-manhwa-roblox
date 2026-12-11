--!strict

--[[
	武學秘笈 Martial arts manuals (v1). Pure data and rules (no Roblox APIs), so tools/verify/cultivation.luau
	runs it headless. One manual per roster hero's signature technique (HeroRoster + Techniques.ByHero, both
	read only); the manual id is the hero id. A manual starts unread (tier 0) and is raised one tier at a
	time for Coins, Common up to Heavenly. Each tier adds a small stat bonus to that hero alone; the stat
	follows the technique's kind.

	Saved as the optional profile key `manualTiers = { [manualId] = tier }` (the profile key `manuals`
	already holds the Qi manuals from Martial Summons, see Shared/Summons).
	The server (Cultivation.server.luau) is the only writer; it calls `planRaise` and spends the Coins.
]]

local HeroRoster = require(script.Parent.Parent.HeroRoster)
local Techniques = require(script.Parent.Techniques)

export type Stat = "atk" | "hp" | "def" | "spd"
-- Fractions: 0.01 is +1%.
export type StatBonus = { atk: number, hp: number, def: number, spd: number }

export type Tier = {
	id: string,
	name: string,
	-- Coins to raise a manual to this tier from the one below.
	cost: number,
	-- Bonus this tier adds on top of the tiers below it.
	pct: number,
}

export type Manual = {
	id: string,
	heroId: string,
	heroName: string,
	hanzi: string,
	name: string,
	stat: Stat,
}

-- [manualId] = tier (1..MAX_TIER). A manual that was never raised has no entry.
export type SaveData = { [string]: number }

export type Refusal = "bad_request" | "unknown_manual" | "hero_not_owned" | "max_tier"

local ManualConfig = {
	-- The existing saved currency manuals spend (profile key `coins`).
	CURRENCY = "coins",
	CURRENCY_NAME = "Coins",
}

ManualConfig.Tiers = {
	{ id = "common", name = "Common", cost = 300, pct = 0.0025 },
	{ id = "uncommon", name = "Uncommon", cost = 800, pct = 0.0025 },
	{ id = "rare", name = "Rare", cost = 2000, pct = 0.0025 },
	{ id = "epic", name = "Epic", cost = 5000, pct = 0.0025 },
	{ id = "legendary", name = "Legendary", cost = 12000, pct = 0.0025 },
	{ id = "heavenly", name = "Heavenly", cost = 30000, pct = 0.0025 },
} :: { Tier }
ManualConfig.MAX_TIER = #ManualConfig.Tiers

-- The stat a manual trains, by the kind of the technique it records.
ManualConfig.StatByKind = {
	strike = "atk",
	sweep = "atk",
	heal = "hp",
	stun = "hp",
	shield = "def",
} :: { [string]: Stat }

local manuals: { Manual } = {}
local manualsById: { [string]: Manual } = {}
for _, hero in HeroRoster.Heroes do
	local technique = Techniques.get(hero.id, false)
	local stat: Stat? = if technique then ManualConfig.StatByKind[technique.kind] else nil
	if technique and stat then
		local manual: Manual = {
			id = hero.id,
			heroId = hero.id,
			heroName = hero.name,
			hanzi = technique.hanzi,
			name = technique.english,
			stat = stat,
		}
		table.insert(manuals, manual)
		manualsById[manual.id] = manual
	end
end
-- In roster order.
ManualConfig.Manuals = manuals

function ManualConfig.get(manualId: string): Manual?
	return manualsById[manualId]
end

function ManualConfig.createDefault(): SaveData
	return {}
end

-- Missing or malformed data loads as no manuals. Unknown ids and tiers below 1 are dropped; a tier past
-- the top is clamped to it.
function ManualConfig.sanitize(data: unknown): SaveData
	local save = ManualConfig.createDefault()
	if typeof(data) ~= "table" then
		return save
	end
	for id, tier in data :: { [any]: any } do
		if typeof(id) == "string" and manualsById[id] and typeof(tier) == "number" and tier == tier and tier >= 1 then
			save[id] = math.min(math.floor(tier), ManualConfig.MAX_TIER)
		end
	end
	return save
end

-- The tier `manualId` would be raised to if it can be raised now, else nil and why not. `ownedHeroes` is
-- keyed by hero id (any truthy value). Never changes `save`.
function ManualConfig.planRaise(
	save: SaveData,
	manualId: unknown,
	ownedHeroes: { [string]: any }
): (Tier?, number?, Refusal?)
	if typeof(manualId) ~= "string" then
		return nil, nil, "bad_request"
	end
	local manual = manualsById[manualId]
	if not manual then
		return nil, nil, "unknown_manual"
	end
	if not ownedHeroes[manual.heroId] then
		return nil, nil, "hero_not_owned"
	end
	local nextTier = (save[manual.id] or 0) + 1
	local tier = ManualConfig.Tiers[nextTier]
	if not tier then
		return nil, nil, "max_tier"
	end
	return tier, nextTier, nil
end

-- The total bonus of a manual at `tier` (0 = unread).
function ManualConfig.tierBonus(tier: number): number
	local total = 0
	for index = 1, math.min(tier, ManualConfig.MAX_TIER) do
		total += ManualConfig.Tiers[index].pct
	end
	return total
end

-- Each hero's bonus from their own manual, keyed by hero id.
function ManualConfig.bonuses(save: SaveData): { [string]: StatBonus }
	local byHero: { [string]: StatBonus } = {}
	for _, manual in manuals do
		local tier = save[manual.id]
		if tier and tier >= 1 then
			local bonus: StatBonus = { atk = 0, hp = 0, def = 0, spd = 0 }
			bonus[manual.stat] = ManualConfig.tierBonus(tier)
			byHero[manual.heroId] = bonus
		end
	end
	return byHero
end

function ManualConfig.allMaxed(): SaveData
	local save = ManualConfig.createDefault()
	for _, manual in manuals do
		save[manual.id] = ManualConfig.MAX_TIER
	end
	return save
end

return ManualConfig
