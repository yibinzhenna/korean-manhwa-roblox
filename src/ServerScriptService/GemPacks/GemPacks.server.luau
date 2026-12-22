--!strict

-- 寶匣 Gem packs: the server side (profile key `purchases`).
--
-- Roblox calls ProcessReceipt after a developer product is paid for, and again later for any receipt this
-- game has not answered PurchaseGranted to. The client is never asked anything: the pack is looked up by
-- the receipt's ProductId in GemPackConfig, the Gems are that pack's, and a PurchaseId already in the
-- player's save is acknowledged without paying again. PurchaseGranted is returned only after the Gems and
-- the receipt are written to the store (PlayerData.saveNow); every other path answers NotProcessedYet, so
-- Roblox retries and the remembered receipt keeps the retry from paying twice.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local GemPackConfig = require(ReplicatedStorage.Shared.GemPackConfig)
local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)

local SECTION_NAME = "purchases"

-- How long a receipt waits for the player's save and wallet to load before it is left for Roblox to retry.
local LOAD_WAIT_SECONDS = 20
local LOAD_POLL_SECONDS = 0.5

local states: { [Player]: GemPackConfig.SaveData } = {}
local unsaved: { [Player]: { [string]: boolean } } = {}
-- PurchaseIds being processed now; a second delivery of one meanwhile is left for Roblox to retry.
local busy: { [string]: boolean } = {}

-- True only when the wallet took the Gems.
local function grantGems(player: Player, amount: number): boolean
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild("GrantGems") else nil
	if not (grant and grant:IsA("BindableFunction")) then
		return false
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	return ok and granted == true
end

-- Paid in this server but not yet confirmed written to the store.
local function isUnsaved(player: Player, purchaseId: string): boolean
	local list = unsaved[player]
	return list ~= nil and list[purchaseId] == true
end

-- A receipt Roblox delivers as the player joins waits here for the save and the wallet to load.
local function waitUntil(player: Player, ready: () -> boolean): boolean
	local deadline = os.clock() + LOAD_WAIT_SECONDS
	while not ready() do
		if player.Parent ~= Players or os.clock() >= deadline then
			return false
		end
		task.wait(LOAD_POLL_SECONDS)
	end
	return true
end

-- The Gems and the receipt are written to the store before Roblox is told the purchase is granted.
local function confirm(player: Player, purchaseId: string): Enum.ProductPurchaseDecision
	if not PlayerData.saveNow(player) then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local list = unsaved[player]
	if list then
		list[purchaseId] = nil
	end
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

local function process(receipt: any): Enum.ProductPurchaseDecision
	local pack = GemPackConfig.byProductId(receipt.ProductId)
	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	local purchaseId = receipt.PurchaseId
	if not pack or not player or type(purchaseId) ~= "string" or busy[purchaseId] then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	busy[purchaseId] = true
	local decision = Enum.ProductPurchaseDecision.NotProcessedYet
	local loaded = waitUntil(player, function(): boolean
		return states[player] ~= nil
	end)
	local save = states[player]
	if loaded and save then
		if GemPackConfig.isPaid(save, purchaseId) then
			-- Paid before. Only a receipt the store already holds is acknowledged without a write.
			decision = if isUnsaved(player, purchaseId)
				then confirm(player, purchaseId)
				else Enum.ProductPurchaseDecision.PurchaseGranted
		else
			-- Nothing yields between a successful grant and remembering the receipt.
			local paid = waitUntil(player, function(): boolean
				local current = states[player]
				if current ~= save or not GemPackConfig.markPaid(save, purchaseId) then
					return true
				end
				if grantGems(player, pack.gems) then
					return true
				end
				table.remove(save.receipts, table.find(save.receipts, purchaseId))
				return false
			end)
			if paid and states[player] == save and GemPackConfig.isPaid(save, purchaseId) then
				local list = unsaved[player] or {}
				unsaved[player] = list
				list[purchaseId] = true
				AnalyticsHook.record(player, "GemPack", pack.gems)
				decision = confirm(player, purchaseId)
			end
		end
	end
	busy[purchaseId] = nil
	return decision
end

local function onReceipt(receipt: any): Enum.ProductPurchaseDecision
	local ok, decision = pcall(process, receipt)
	if not ok then
		if type(receipt) == "table" and type(receipt.PurchaseId) == "string" then
			busy[receipt.PurchaseId] = nil
		end
		warn(`[GemPacks] receipt failed: {decision}`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	return decision
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.purchases = GemPackConfig.sanitize(save)
	end
end

local function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent ~= Players or states[player] then
		return
	end
	states[player] = GemPackConfig.sanitize(profile.purchases)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	unsaved[player] = nil
end

PlayerData.registerSection(SECTION_NAME, writeProfile)
MarketplaceService.ProcessReceipt = onReceipt
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
