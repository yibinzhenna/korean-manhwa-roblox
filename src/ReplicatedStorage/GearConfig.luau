--!strict

-- Equippable hero gear: one item per slot (weapon / robe / talisman, matching HeroRoster.GearSlots ids).
-- Items are forged with Spirit Iron into the account armory, equipped onto a hero, and refined per hero slot.
-- Refinement stays on the hero's slot when items are swapped. Item stats are flat adds on top of the hero's
-- bond-adjusted stats, so they count toward Team Power (MurimTeamCP) and the arena squad.
-- Shared by GearService (authoritative) and GearPanel (display only).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HeroRoster = require(ReplicatedStorage.HeroRoster)

export type StatBonus = { ATK: number?, HP: number?, DEF: number?, SPD: number? }

export type Item = {
	id: string,
	slot: string,
	tier: number,
	name: string,
	stats: StatBonus,
	forgeCost: number, -- Spirit Iron
}

export type SlotState = { item: string, refine: number } -- item "" = empty slot
export type HeroGear = { [string]: SlotState }

-- Saved as the optional profile key `heroGear`.
export type Armory = {
	spiritIron: number,
	inventory: { [string]: number }, -- unequipped copies per item id
	heroes: { [string]: HeroGear },
}

local GearConfig = {
	SLOT_IDS = { "weapon", "robe", "talisman" },
	MAX_REFINE = 10,
	-- Each refine level adds this share of the equipped item's base stats.
	REFINE_STAT_BONUS = 0.1,
	STARTING_SPIRIT_IRON = 40,
	MAX_SPIRIT_IRON = 1e12,
	MAX_ITEM_COUNT = 999,
	-- 套裝 Matched set: with an item in every slot, the hero's gear stats grow by the share for the lowest
	-- tier among them (index = tier).
	SET_BONUS = { 0.05, 0.1, 0.15, 0.2 },
	TIER_NAMES = { "Bronze", "Cold Iron", "Spirit Steel", "Heaven-Forged" },
	TIER_COLORS = {
		Color3.fromRGB(150, 110, 70),
		Color3.fromRGB(96, 112, 124),
		Color3.fromRGB(64, 142, 92),
		Color3.fromRGB(217, 169, 78),
	},
}

GearConfig.Items = {
	{ id = "bronze_jian", slot = "weapon", tier = 1, name = "Bronze Jian", stats = { ATK = 40 }, forgeCost = 40 },
	{
		id = "cold_iron_jian",
		slot = "weapon",
		tier = 2,
		name = "Cold Iron Jian",
		stats = { ATK = 100 },
		forgeCost = 160,
	},
	{
		id = "spirit_steel_jian",
		slot = "weapon",
		tier = 3,
		name = "Spirit Steel Jian",
		stats = { ATK = 240 },
		forgeCost = 520,
	},
	{
		id = "heaven_forged_jian",
		slot = "weapon",
		tier = 4,
		name = "Heaven-Forged Jian",
		stats = { ATK = 520 },
		forgeCost = 1600,
	},
	{ id = "hemp_robe", slot = "robe", tier = 1, name = "Hemp Robe", stats = { HP = 300, DEF = 15 }, forgeCost = 40 },
	{
		id = "sutra_silk_robe",
		slot = "robe",
		tier = 2,
		name = "Sutra Silk Robe",
		stats = { HP = 750, DEF = 36 },
		forgeCost = 160,
	},
	{
		id = "jade_thread_robe",
		slot = "robe",
		tier = 3,
		name = "Jade-Thread Robe",
		stats = { HP = 1700, DEF = 80 },
		forgeCost = 520,
	},
	{
		id = "celestial_robe",
		slot = "robe",
		tier = 4,
		name = "Celestial Crane Robe",
		stats = { HP = 3600, DEF = 170 },
		forgeCost = 1600,
	},
	{
		id = "paper_ward",
		slot = "talisman",
		tier = 1,
		name = "Paper Ward",
		stats = { SPD = 4, DEF = 10 },
		forgeCost = 40,
	},
	{
		id = "cinnabar_talisman",
		slot = "talisman",
		tier = 2,
		name = "Cinnabar Talisman",
		stats = { SPD = 8, DEF = 24 },
		forgeCost = 160,
	},
	{
		id = "thunder_seal",
		slot = "talisman",
		tier = 3,
		name = "Thunder Seal",
		stats = { SPD = 14, DEF = 55 },
		forgeCost = 520,
	},
	{
		id = "heaven_seal",
		slot = "talisman",
		tier = 4,
		name = "Heaven's Mandate Seal",
		stats = { SPD = 22, DEF = 120 },
		forgeCost = 1600,
	},
} :: { Item }

local itemsById: { [string]: Item } = {}
for _, item in GearConfig.Items do
	itemsById[item.id] = item
end

function GearConfig.getItem(itemId: unknown): Item?
	if typeof(itemId) ~= "string" then
		return nil
	end
	return itemsById[itemId]
end

function GearConfig.isSlot(slotId: unknown): boolean
	return typeof(slotId) == "string" and table.find(GearConfig.SLOT_IDS, slotId) ~= nil
end

function GearConfig.getSlotItems(slotId: string): { Item }
	local items = {}
	for _, item in GearConfig.Items do
		if item.slot == slotId then
			table.insert(items, item)
		end
	end
	return items
end

-- Spirit Iron to refine a slot from `refine` to `refine + 1`, or nil at max.
function GearConfig.getRefineCost(refine: number, tier: number): number?
	if refine >= GearConfig.MAX_REFINE then
		return nil
	end
	return math.floor(25 * (refine + 1) * tier ^ 1.3)
end

export type RefinePlan = { levels: number, cost: number, refine: { [string]: number } }

-- 齊煉 Refine all: what `spiritIron` buys across a hero's equipped slots, one level at a time at the normal
-- prices, always the cheapest next level (slot order breaks ties), so it buys the most levels the Spirit
-- Iron allows. `refine` holds the new level of every slot that gained one. Does not change `heroGear`.
function GearConfig.planRefineAll(heroGear: HeroGear?, spiritIron: number): RefinePlan
	local plan: RefinePlan = { levels = 0, cost = 0, refine = {} }
	if not heroGear or spiritIron ~= spiritIron then
		return plan
	end
	local left = spiritIron
	while true do
		local bestSlot: string? = nil
		local bestCost = math.huge
		for _, slotId in GearConfig.SLOT_IDS do
			local slot = heroGear[slotId]
			local item = if slot then itemsById[slot.item] else nil
			if slot and item then
				local cost = GearConfig.getRefineCost(plan.refine[slotId] or slot.refine, item.tier)
				if cost and cost < bestCost then
					bestSlot, bestCost = slotId, cost
				end
			end
		end
		if not bestSlot or bestCost > left then
			return plan
		end
		left -= bestCost
		plan.cost += bestCost
		plan.levels += 1
		plan.refine[bestSlot] = (plan.refine[bestSlot] or heroGear[bestSlot].refine) + 1
	end
end

-- Flat stats an equipped item gives at a refine level.
function GearConfig.getItemStats(itemId: string, refine: number): { [string]: number }
	local result: { [string]: number } = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
	local item = itemsById[itemId]
	if not item then
		return result
	end
	local mult = 1 + GearConfig.REFINE_STAT_BONUS * math.clamp(refine, 0, GearConfig.MAX_REFINE)
	for stat, value in item.stats :: { [string]: number } do
		result[stat] = math.floor(value * mult)
	end
	return result
end

-- Lowest item tier across a hero's slots, or 0 while any slot is empty.
function GearConfig.getSetTier(heroGear: HeroGear?): number
	if not heroGear then
		return 0
	end
	local lowest = math.huge
	for _, slotId in GearConfig.SLOT_IDS do
		local slot = heroGear[slotId]
		local item = if slot then itemsById[slot.item] else nil
		if not item then
			return 0
		end
		lowest = math.min(lowest, item.tier)
	end
	return if lowest == math.huge then 0 else lowest
end

-- Share of gear stats a matched set of this tier adds; 0 for no set.
function GearConfig.getSetBonus(tier: number): number
	return GearConfig.SET_BONUS[tier] or 0
end

function GearConfig.getHeroBonus(heroGear: HeroGear?): { [string]: number }
	local total: { [string]: number } = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
	if not heroGear then
		return total
	end
	local setBonus = GearConfig.getSetBonus(GearConfig.getSetTier(heroGear))
	for _, slotId in GearConfig.SLOT_IDS do
		local slot = heroGear[slotId]
		if slot and slot.item ~= "" then
			for stat, value in GearConfig.getItemStats(slot.item, slot.refine) do
				total[stat] += value
			end
		end
	end
	if setBonus > 0 then
		for stat, value in total do
			total[stat] = value + math.floor(value * setBonus)
		end
	end
	return total
end

function GearConfig.createDefault(): Armory
	return { spiritIron = GearConfig.STARTING_SPIRIT_IRON, inventory = {}, heroes = {} }
end

local function readInteger(value: unknown, fallback: number, minValue: number, maxValue: number): number
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return fallback
	end
	return math.floor(math.clamp(value :: number, minValue, maxValue))
end

-- Sanitizes saved data. Missing or invalid data starts a fresh armory; unknown items and heroes are dropped.
function GearConfig.sanitize(raw: unknown): Armory
	local armory = GearConfig.createDefault()
	if typeof(raw) ~= "table" then
		return armory
	end
	local data = raw :: any
	armory.spiritIron = readInteger(data.spiritIron, GearConfig.STARTING_SPIRIT_IRON, 0, GearConfig.MAX_SPIRIT_IRON)
	if typeof(data.inventory) == "table" then
		for itemId, count in data.inventory do
			local amount = readInteger(count, 0, 0, GearConfig.MAX_ITEM_COUNT)
			if itemsById[itemId] and amount > 0 then
				armory.inventory[itemId] = amount
			end
		end
	end
	if typeof(data.heroes) == "table" then
		for heroId, storedGear in data.heroes do
			if HeroRoster.isHero(heroId) and typeof(storedGear) == "table" then
				local heroGear: HeroGear = {}
				local any = false
				for _, slotId in GearConfig.SLOT_IDS do
					local stored = storedGear[slotId]
					if typeof(stored) == "table" then
						local item = itemsById[stored.item]
						heroGear[slotId] = {
							item = if item and item.slot == slotId then item.id else "",
							refine = readInteger(stored.refine, 0, 0, GearConfig.MAX_REFINE),
						}
						any = true
					end
				end
				if any then
					armory.heroes[heroId] = heroGear
				end
			end
		end
	end
	return armory
end

return GearConfig
