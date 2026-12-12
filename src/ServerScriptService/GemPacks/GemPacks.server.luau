--!strict

-- 寶匣 Gem packs: the server side (profile key `purchases`).
--
-- Roblox calls ProcessReceipt after a developer product is paid for, and again later for any receipt this
-- game has not answered PurchaseGranted to. The client is never asked anything: the pack is looked up by
-- the receipt's ProductId in GemPackConfig, the Gems are that pack's, and a PurchaseId already in the
-- player's save is acknowledged without paying again. PurchaseGranted is returned only after the Gems are
-- in the wallet and the receipt is remembered; every other path answers NotProcessedYet so Roblox retries.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local GemPackConfig = require(ReplicatedStorage.Shared.GemPackConfig)
local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)

local SECTION_NAME = "purchases"

local states: { [Player]: GemPackConfig.SaveData } = {}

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

local function process(receipt: any): Enum.ProductPurchaseDecision
	local pack = GemPackConfig.byProductId(receipt.ProductId)
	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	local save = if player then states[player] else nil
	if not pack or not player or not save then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if GemPackConfig.isPaid(save, receipt.PurchaseId) then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	-- Remember first: nothing below yields before the grant, and if the grant is refused the receipt is
	-- forgotten again, so a retry pays it.
	if not GemPackConfig.markPaid(save, receipt.PurchaseId) then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if not grantGems(player, pack.gems) then
		table.remove(save.receipts, table.find(save.receipts, receipt.PurchaseId))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	AnalyticsHook.record(player, "GemPack", pack.gems)
	-- Ask for a save now rather than at the next autosave, so the Gems and the receipt reach the store together.
	PlayerData.flush(player)
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

local function onReceipt(receipt: any): Enum.ProductPurchaseDecision
	local ok, decision = pcall(process, receipt)
	if not ok then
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
end

PlayerData.registerSection(SECTION_NAME, writeProfile)
MarketplaceService.ProcessReceipt = onReceipt
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
