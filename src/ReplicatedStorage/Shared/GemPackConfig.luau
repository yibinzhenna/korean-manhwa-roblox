--!strict

-- 寶匣 Gem packs: Gems sold for Robux as developer products. Pure data and rules.
--
-- A pack is on sale only once its `productId` is set to the id of a developer product created in the
-- Creator Dashboard (Monetization > Developer Products); with 0 it is not listed and cannot be bought. The
-- Robux price is the product's own, set in the Dashboard. The GemPacks service grants `gems` when Roblox
-- reports the purchase (MarketplaceService.ProcessReceipt) and remembers the receipt in the profile key
-- `purchases`, so a receipt Roblox delivers again is never paid twice.

export type Pack = {
	id: string,
	name: string,
	gems: number,
	productId: number,
}

export type SaveData = {
	-- PurchaseIds already paid, oldest first.
	receipts: { string },
}

local GemPackConfig = {
	PANEL_NAME = "GemPacks",
	-- Receipts remembered per player; the oldest are dropped first.
	MAX_RECEIPTS = 100,
	MAX_RECEIPT_LENGTH = 100,
}

GemPackConfig.Packs = {
	{ id = "pouch", name = "Pouch of Gems", gems = 100, productId = 0 },
	{ id = "chest", name = "Chest of Gems", gems = 550, productId = 0 },
	{ id = "hoard", name = "Hoard of Gems", gems = 1200, productId = 0 },
} :: { Pack }

local function onSale(pack: Pack): boolean
	return pack.productId > 0 and pack.productId == math.floor(pack.productId)
end

-- The packs that can be bought, in list order.
function GemPackConfig.enabled(): { Pack }
	local list = {}
	for _, pack in GemPackConfig.Packs do
		if onSale(pack) then
			table.insert(list, pack)
		end
	end
	return list
end

-- The pack sold as developer product `productId`, or nil.
function GemPackConfig.byProductId(productId: unknown): Pack?
	if type(productId) ~= "number" or productId <= 0 then
		return nil
	end
	for _, pack in GemPackConfig.Packs do
		if onSale(pack) and pack.productId == productId then
			return pack
		end
	end
	return nil
end

function GemPackConfig.createDefault(): SaveData
	return { receipts = {} }
end

local function isReceipt(value: unknown): boolean
	return type(value) == "string" and #value > 0 and #value <= GemPackConfig.MAX_RECEIPT_LENGTH
end

-- Profile key `purchases`: keeps well-formed receipt ids, without repeats, the newest MAX_RECEIPTS of them.
function GemPackConfig.sanitize(data: unknown): SaveData
	local save = GemPackConfig.createDefault()
	if type(data) ~= "table" or type((data :: any).receipts) ~= "table" then
		return save
	end
	local seen: { [string]: boolean } = {}
	for _, value in ipairs((data :: any).receipts) do
		if isReceipt(value) and not seen[value] then
			seen[value] = true
			table.insert(save.receipts, value)
		end
	end
	while #save.receipts > GemPackConfig.MAX_RECEIPTS do
		table.remove(save.receipts, 1)
	end
	return save
end

function GemPackConfig.isPaid(save: SaveData, purchaseId: unknown): boolean
	return isReceipt(purchaseId) and table.find(save.receipts, purchaseId :: string) ~= nil
end

-- Remembers a paid receipt. False when the id is malformed or already remembered.
function GemPackConfig.markPaid(save: SaveData, purchaseId: unknown): boolean
	if not isReceipt(purchaseId) or GemPackConfig.isPaid(save, purchaseId) then
		return false
	end
	table.insert(save.receipts, purchaseId :: string)
	while #save.receipts > GemPackConfig.MAX_RECEIPTS do
		table.remove(save.receipts, 1)
	end
	return true
end

return GemPackConfig
