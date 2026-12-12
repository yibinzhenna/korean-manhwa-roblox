--!strict

-- Gem packs verifier (`lune run tools/verify/gempacks.luau`).
--
-- Loads Shared/GemPackConfig and checks the pack list, that a pack without a product id cannot be bought,
-- and the receipt save. Then runs GemPacks.server.luau against fakes with two test product ids and checks
-- ProcessReceipt: Gems only for a known product and a loaded player, once per PurchaseId, and
-- NotProcessedYet on every path that did not pay.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function equal(actual: any, expected: any, what: string)
	check(actual == expected, `{what}: got {tostring(actual)}, expected {tostring(expected)}`)
end

local CONFIG_PATH = "src/ReplicatedStorage/Shared/GemPackConfig.luau"
local SERVER_PATH = "src/ServerScriptService/GemPacks/GemPacks.server.luau"
local function loadConfig(): any
	return luau.load(fs.readFile(CONFIG_PATH), { debugName = "GemPackConfig" })()
end

-- The list as shipped ----------------------------------------------------------------------------------
local Config = loadConfig()
do
	local ids, names = {}, {}
	check(#Config.Packs >= 1, "there must be at least one pack")
	local lastGems = 0
	for _, pack in Config.Packs do
		check(type(pack.id) == "string" and string.match(pack.id, "^%l+$") ~= nil, `pack id {tostring(pack.id)}`)
		check(not ids[pack.id] and not names[pack.name], `pack {pack.id} repeats`)
		ids[pack.id] = true
		names[pack.name] = true
		check(type(pack.name) == "string" and #pack.name > 0 and #pack.name <= 24, `{pack.id} name`)
		check(
			type(pack.gems) == "number" and pack.gems == math.floor(pack.gems) and pack.gems > lastGems,
			`{pack.id} gems must be whole and rise down the list`
		)
		check(pack.gems <= 1e5, `{pack.id} gems are bounded`)
		lastGems = pack.gems
		check(
			type(pack.productId) == "number" and pack.productId >= 0 and pack.productId == math.floor(pack.productId),
			`{pack.id} productId must be 0 or a product id`
		)
	end
	local products = {}
	for _, pack in Config.enabled() do
		check(not products[pack.productId], `product id {pack.productId} is used twice`)
		products[pack.productId] = true
		equal(Config.byProductId(pack.productId), pack, `byProductId {pack.id}`)
	end
	for _, junk in { 0, -1, 0.5, "1", true, {}, 0 / 0, math.huge } :: { any } do
		check(Config.byProductId(junk) == nil, `byProductId({tostring(junk)}) must be nil`)
	end
	check(Config.byProductId(nil) == nil, "byProductId(nil)")
end

-- The receipt save -------------------------------------------------------------------------------------
do
	local save = Config.createDefault()
	equal(#save.receipts, 0, "a new save has no receipts")
	check(Config.markPaid(save, "a"), "first receipt is remembered")
	check(not Config.markPaid(save, "a"), "a receipt is remembered once")
	check(Config.isPaid(save, "a") and not Config.isPaid(save, "b"), "isPaid")
	for _, junk in { "", 5, true, {}, string.rep("x", Config.MAX_RECEIPT_LENGTH + 1) } :: { any } do
		check(not Config.markPaid(save, junk), `receipt {tostring(junk)} must be refused`)
		check(not Config.isPaid(save, junk), `receipt {tostring(junk)} is never paid`)
	end
	check(not Config.markPaid(save, nil), "nil receipt")
	equal(#save.receipts, 1, "refused receipts are not stored")
	for index = 1, Config.MAX_RECEIPTS + 5 do
		Config.markPaid(save, `r{index}`)
	end
	equal(#save.receipts, Config.MAX_RECEIPTS, "the receipt list is bounded")
	check(not Config.isPaid(save, "a"), "the oldest receipt is dropped first")
	check(Config.isPaid(save, `r{Config.MAX_RECEIPTS + 5}`), "the newest receipt is kept")

	for _, junk in { false, 5, "x", {}, { receipts = 5 }, { receipts = "x" } } :: { any } do
		equal(#Config.sanitize(junk).receipts, 0, `sanitize({tostring(junk)})`)
	end
	equal(#Config.sanitize(nil).receipts, 0, "sanitize(nil)")
	local dirty = Config.sanitize({ receipts = { "a", 5, "a", "", "b", true, string.rep("x", 500) } })
	equal(table.concat(dirty.receipts, ","), "a,b", "sanitize keeps well-formed receipts once, in order")
	local many = {}
	for index = 1, Config.MAX_RECEIPTS * 2 do
		table.insert(many, `m{index}`)
	end
	local trimmed = Config.sanitize({ receipts = many })
	equal(#trimmed.receipts, Config.MAX_RECEIPTS, "sanitize bounds the list")
	equal(trimmed.receipts[#trimmed.receipts], `m{Config.MAX_RECEIPTS * 2}`, "sanitize keeps the newest")
	local source = { receipts = { "a" } }
	check(Config.sanitize(source).receipts ~= source.receipts, "sanitize copies")
end

-- The server script against fakes ----------------------------------------------------------------------
do
	local Test = loadConfig()
	Test.Packs[1].productId = 111
	Test.Packs[2].productId = 222
	equal(#Test.enabled(), 2, "two test packs on sale")
	local unsold = Test.Packs[3]

	local GRANTED, NOT_YET = "PurchaseGranted", "NotProcessedYet"
	local wallets: { [any]: number } = {}
	local walletLoaded = true
	local walletThrows = false
	local profiles: { [any]: any } = {}
	local saves = 0
	local saveWorks = true
	local clock = 0
	local onWait: (() -> ())? = nil
	local events: { string } = {}
	local writer: any = nil
	local added: { (any) -> () } = {}
	local removing: { (any) -> () } = {}
	local players: { [number]: any } = {}

	local playersService: any = nil
	local function parentOf(): any
		return playersService
	end
	local function newPlayer(userId: number, profile: any): any
		local player = { UserId = userId }
		profiles[player] = profile
		players[userId] = player
		player.Parent = parentOf()
		wallets[player] = 0
		return player
	end

	local grantGems = {
		IsA = function(_, class: string): boolean
			return class == "BindableFunction"
		end,
		Invoke = function(_, player: any, amount: number): boolean
			if walletThrows then
				error("boom")
			end
			if not walletLoaded then
				return false
			end
			wallets[player] += amount
			return true
		end,
	}
	local bridge: any = {
		FindFirstChild = function(_, name: string): any
			return if name == "GrantGems" then grantGems else nil
		end,
	}
	local Marketplace: any = {}
	local PlayersService: any = {
		GetPlayerByUserId = function(_, userId: number): any
			return players[userId]
		end,
		GetPlayers = function(): { any }
			return {}
		end,
		PlayerAdded = {
			Connect = function(_, callback: (any) -> ())
				table.insert(added, callback)
			end,
		},
		PlayerRemoving = {
			Connect = function(_, callback: (any) -> ())
				table.insert(removing, callback)
			end,
		},
	}
	playersService = PlayersService
	local services: { [string]: any } = {
		MarketplaceService = Marketplace,
		Players = PlayersService,
		ReplicatedStorage = { Shared = { GemPackConfig = "GemPackConfig" } },
		ServerStorage = {
			FindFirstChild = function(_, name: string): any
				return if name == "StoryEconomyBridge" then bridge else nil
			end,
		},
	}
	local modules: { [string]: any } = {
		GemPackConfig = Test,
		AnalyticsHook = {
			record = function(_player: any, name: string, value: number)
				table.insert(events, `{name}:{value}`)
			end,
		},
		PlayerData = {
			registerSection = function(name: string, callback: any)
				equal(name, "purchases", "section name")
				writer = callback
			end,
			waitForProfile = function(player: any): any
				return profiles[player]
			end,
			releaseSection = function() end,
			saveNow = function(): boolean
				saves += 1
				return saveWorks
			end,
		},
	}
	local warnings = 0
	luau.load(fs.readFile(SERVER_PATH), {
		debugName = "GemPacks",
		environment = {
			game = {
				GetService = function(_, name: string): any
					return services[name]
				end,
			},
			script = {
				Parent = {
					Parent = {
						Analytics = { AnalyticsHook = "AnalyticsHook" },
						Persistence = { PlayerData = "PlayerData" },
					},
				},
			},
			require = function(name: string): any
				return modules[name]
			end,
			Enum = { ProductPurchaseDecision = { PurchaseGranted = GRANTED, NotProcessedYet = NOT_YET } },
			task = {
				spawn = function(callback: (...any) -> (), ...: any)
					callback(...)
				end,
				wait = function(seconds: number?)
					clock += seconds or 0.03
					if onWait then
						onWait()
					end
				end,
			},
			os = {
				clock = function(): number
					return clock
				end,
			},
			warn = function()
				warnings += 1
			end,
		},
	})()

	check(type(Marketplace.ProcessReceipt) == "function", "ProcessReceipt must be set")
	check(writer ~= nil and #added == 1 and #removing == 1, "the service must register")
	for _, player in players do
		player.Parent = PlayersService
	end
	local function receipt(userId: number, productId: any, purchaseId: any): string
		return Marketplace.ProcessReceipt({ PlayerId = userId, ProductId = productId, PurchaseId = purchaseId })
	end

	local alice = newPlayer(1, { purchases = { receipts = { "old" } } })
	-- A save that never loads: the receipt waits, then is left for Roblox to retry, unpaid.
	equal(receipt(1, 111, "p0"), NOT_YET, "receipt whose save never loads")
	check(clock >= 20 and clock < 30, "the receipt waits about 20 seconds for the save")
	equal(wallets[alice], 0, "no Gems before the save is loaded")
	-- A receipt delivered while the save is loading is paid once it has loaded.
	onWait = function()
		onWait = nil
		added[1](alice)
	end
	equal(receipt(1, 111, "p0"), GRANTED, "receipt delivered during the load")
	equal(wallets[alice], Test.Packs[1].gems, "the receipt delivered during the load is paid")
	wallets[alice] = 0
	saves = 0

	equal(receipt(1, 111, "p1"), GRANTED, "a pack is granted")
	equal(wallets[alice], Test.Packs[1].gems, "the pack's Gems are paid")
	equal(saves, 1, "the purchase is written before it is granted")
	equal(events[#events], `GemPack:{Test.Packs[1].gems}`, "the purchase is recorded")
	-- Roblox delivering the same receipt again pays nothing more.
	equal(receipt(1, 111, "p1"), GRANTED, "a repeated receipt is acknowledged")
	equal(wallets[alice], Test.Packs[1].gems, "a repeated receipt pays nothing")
	equal(receipt(1, 111, "old"), GRANTED, "a receipt from the save is acknowledged")
	equal(wallets[alice], Test.Packs[1].gems, "a receipt from the save pays nothing")
	equal(saves, 1, "no write for a receipt the store already holds")
	-- A second purchase of the same pack, and another pack.
	equal(receipt(1, 111, "p2"), GRANTED, "the same pack again")
	equal(receipt(1, 222, "p3"), GRANTED, "another pack")
	equal(wallets[alice], Test.Packs[1].gems * 2 + Test.Packs[2].gems, "three purchases are paid")

	-- Paths that must not pay.
	local before = wallets[alice]
	equal(receipt(1, 999, "x1"), NOT_YET, "unknown product")
	equal(receipt(1, unsold.productId, "x2"), NOT_YET, "a pack without a product id")
	equal(receipt(1, "111", "x3"), NOT_YET, "a product id of the wrong type")
	equal(receipt(2, 111, "x4"), NOT_YET, "a player who is not in this server")
	equal(receipt(1, 111, ""), NOT_YET, "an empty purchase id")
	equal(receipt(1, 111, nil), NOT_YET, "a missing purchase id")
	equal(Marketplace.ProcessReceipt(nil), NOT_YET, "a missing receipt")
	check(warnings >= 1, "a failed receipt is warned")
	equal(wallets[alice], before, "refused receipts pay nothing")

	-- A wallet that refuses or throws: nothing is paid and the receipt is not remembered, so the retry pays.
	for _, mode in { "refuses", "throws" } do
		walletLoaded = mode ~= "refuses"
		walletThrows = mode == "throws"
		equal(receipt(1, 111, `w-{mode}`), NOT_YET, `wallet {mode}: not processed`)
		equal(wallets[alice], before, `wallet {mode}: nothing paid`)
		-- The wallet loads while the retried receipt waits.
		onWait = function()
			onWait = nil
			walletLoaded, walletThrows = true, false
		end
		equal(receipt(1, 111, `w-{mode}`), GRANTED, `wallet {mode}: the retry is granted`)
		before += Test.Packs[1].gems
		equal(wallets[alice], before, `wallet {mode}: the retry pays once`)
	end

	-- A write that fails: the Gems are paid once, Roblox is not told, and the retry writes again without paying.
	saveWorks = false
	equal(receipt(1, 111, "s1"), NOT_YET, "failed write: not acknowledged")
	before += Test.Packs[1].gems
	equal(wallets[alice], before, "failed write: Gems are in the wallet")
	equal(receipt(1, 111, "s1"), NOT_YET, "failed write again: still not acknowledged")
	equal(wallets[alice], before, "failed write again: nothing more paid")
	saveWorks = true
	local savesBefore = saves
	equal(receipt(1, 111, "s1"), GRANTED, "the write succeeds: acknowledged")
	equal(saves, savesBefore + 1, "the retry writes again")
	equal(wallets[alice], before, "the retry pays nothing more")
	equal(receipt(1, 111, "s1"), GRANTED, "once written, acknowledged without a write")
	equal(saves, savesBefore + 1, "no further write")

	-- The save holds every paid receipt and none of the refused ones.
	local profile: any = {}
	writer(alice, profile)
	local saved = table.concat(profile.purchases.receipts, ",")
	equal(saved, "old,p0,p1,p2,p3,w-refuses,w-throws,s1", "saved receipts")

	-- After leaving, a receipt waits for the next join; rejoining with the save does not pay it again.
	removing[1](alice)
	equal(receipt(1, 111, "p9"), NOT_YET, "receipt after leaving")
	local again = newPlayer(1, profile)
	added[1](again)
	equal(receipt(1, 111, "p1"), GRANTED, "an old receipt after rejoining is acknowledged")
	equal(wallets[again], 0, "an old receipt after rejoining pays nothing")
	equal(receipt(1, 111, "p9"), GRANTED, "the waiting receipt is paid after rejoining")
	equal(wallets[again], Test.Packs[1].gems, "the waiting receipt pays once")
end

-- Sources ----------------------------------------------------------------------------------------------
do
	local server = fs.readFile(SERVER_PATH)
	for _, banned in { "RemoteEvent", "RemoteFunction", "OnServerEvent", "PromptProductPurchase" } do
		check(string.find(server, banned, 1, true) == nil, `the server must not use {banned}`)
	end
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/GemPackUI.client.luau")
	check(string.find(server, "PlayerData.saveNow(player)", 1, true) ~= nil, "the server confirms the write")
	local playerData = fs.readFile("src/ServerScriptService/Persistence/PlayerData.luau")
	check(
		string.find(playerData, "return saved and not session.leaving and not session.finished", 1, true) ~= nil,
		"saveNow reports only a write made while the player is here"
	)
	check(string.find(ui, "FireServer", 1, true) == nil, "the panel sends nothing to the game server")
	check(
		string.find(ui, "MarketplaceService:PromptProductPurchase(player, pack.productId)", 1, true) ~= nil,
		"the panel opens Roblox's purchase window"
	)
	check(string.find(ui, "ArePaidRandomItemsRestricted == false", 1, true) ~= nil, "the panel checks the policy")
	check(string.find(ui, "allowed ~= true", 1, true) ~= nil, "no purchase window before the policy allows it")
	local shop = fs.readFile("src/StarterPlayer/StarterPlayerScripts/StoryEconomyUI.client.luau")
	check(string.find(shop, "#GemPackConfig.enabled() > 0", 1, true) ~= nil, "the Shop lists packs only when on sale")
	local schema = fs.readFile("src/ServerScriptService/Persistence/ProfileSchema.luau")
	check(
		string.find(schema, "purchases = GemPackConfig.sanitize(data.purchases)", 1, true) ~= nil,
		"the profile sanitizes purchases"
	)
	-- Only this service may set ProcessReceipt: a second handler would replace this one.
	local setters = 0
	local function scan(dir: string)
		for _, entry in fs.readDir(dir) do
			local path = `{dir}/{entry}`
			if fs.isDir(path) then
				scan(path)
			elseif string.find(fs.readFile(path), "ProcessReceipt%s*=") then
				setters += 1
			end
		end
	end
	scan("src")
	equal(setters, 1, "scripts that set ProcessReceipt")
end

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`gempacks: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`gempacks: {#Config.Packs} packs, {#Config.enabled()} on sale, {checks} checks`)
print("gempacks: OK")
