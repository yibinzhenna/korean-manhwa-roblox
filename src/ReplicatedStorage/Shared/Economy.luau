--!strict

export type ShopGrant = {
	coins: number?,
	spiritStones: number?,
	refinementScrolls: number?,
}

export type ShopItem = {
	id: string,
	category: string,
	name: string,
	description: string,
	gemCost: number,
	grant: ShopGrant,
}

local Summons = require(script.Parent.Summons)

-- Bundles map exactly onto one 1x / 10x Martial Summon.
local SINGLE_SUMMON_STONES = Summons.SINGLE_COST
local MULTI_SUMMON_STONES = Summons.MULTI_COST

local Economy = {
	STARTING_COINS = 200,
	STARTING_GEMS = 60,
	SINGLE_SUMMON_STONES = SINGLE_SUMMON_STONES,
	MULTI_SUMMON_STONES = MULTI_SUMMON_STONES,
	-- 每日特惠 Daily Deal: one shop item a day (UTC) costs this much less, once per player per day.
	DEAL_DISCOUNT = 0.3,
	SECONDS_PER_DAY = 86400,
}

Economy.CategoryOrder = { "Coin Pouches", "Spirit Stones", "Refinement" }

Economy.ShopItems = {
	{
		id = "coin_pouch_small",
		category = "Coin Pouches",
		name = "Silk Coin Pouch",
		description = "A merchant's pouch of copper and silver.",
		gemCost = 20,
		grant = { coins = 400 },
	},
	{
		id = "coin_pouch_large",
		category = "Coin Pouches",
		name = "Imperial Coin Chest",
		description = "Lacquered chest stamped with the treasury seal.",
		gemCost = 90,
		grant = { coins = 2200 },
	},
	{
		id = "spirit_stones_single",
		category = "Spirit Stones",
		name = "Spirit Stone Pouch",
		description = "Enough stones for one Martial Summon (1x).",
		gemCost = 40,
		grant = { spiritStones = SINGLE_SUMMON_STONES },
	},
	{
		id = "spirit_stones_multi",
		category = "Spirit Stones",
		name = "Spirit Stone Coffer",
		description = "Enough stones for a ten-fold Martial Summon (10x).",
		gemCost = 360,
		grant = { spiritStones = MULTI_SUMMON_STONES },
	},
	{
		id = "refinement_scroll",
		category = "Refinement",
		name = "Refinement Scroll",
		description = "Halves the Coin cost of one gear upgrade.",
		gemCost = 15,
		grant = { refinementScrolls = 1 },
	},
	{
		id = "refinement_bundle",
		category = "Refinement",
		name = "Refinement Scroll Bundle",
		description = "Five scrolls bound with gold thread.",
		gemCost = 60,
		grant = { refinementScrolls = 5 },
	},
} :: { ShopItem }

local itemById: { [string]: ShopItem } = {}
for _, item in Economy.ShopItems do
	itemById[item.id] = item
end

function Economy.getShopItem(itemId: string): ShopItem?
	return itemById[itemId]
end

-- Daily Deal ------------------------------------------------------------------------------------------

-- Whole UTC days since the Unix epoch. 0 for anything that is not a real clock value.
function Economy.dayId(now: unknown): number
	if type(now) ~= "number" or now ~= now or now <= 0 or now == math.huge then
		return 0
	end
	return math.floor(now / Economy.SECONDS_PER_DAY)
end

-- The item on offer that day: the shop list in order, one a day, then round again.
function Economy.dailyDeal(dayId: number): ShopItem
	local index = math.max(math.floor(dayId), 0) % #Economy.ShopItems + 1
	return Economy.ShopItems[index]
end

-- What the day's deal costs, to the nearest Gem and never below 1.
function Economy.dealCost(item: ShopItem): number
	return math.max(1, math.round(item.gemCost * (1 - Economy.DEAL_DISCOUNT)))
end

-- True while `dayId`'s deal is still unbought. `dealDay` is the last day the player bought one (0 = never);
-- a stamp from a later day than today also counts as bought.
function Economy.dealOpen(dayId: number, dealDay: number): boolean
	return dayId > 0 and dealDay < dayId
end

-- The Gem price of `item` right now, and whether that is the deal price.
function Economy.priceOf(item: ShopItem, dayId: number, dealDay: number): (number, boolean)
	if Economy.dealOpen(dayId, dealDay) and Economy.dailyDeal(dayId).id == item.id then
		return Economy.dealCost(item), true
	end
	return item.gemCost, false
end

function Economy.describeGrant(grant: ShopGrant): string
	local parts = {}
	if grant.coins then
		table.insert(parts, `{grant.coins} Coins`)
	end
	if grant.spiritStones then
		table.insert(parts, `{grant.spiritStones} Spirit Stones`)
	end
	if grant.refinementScrolls then
		local plural = if grant.refinementScrolls == 1 then "" else "s"
		table.insert(parts, `{grant.refinementScrolls} Refinement Scroll{plural}`)
	end
	return table.concat(parts, " + ")
end

return Economy
