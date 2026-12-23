--!strict
--[[
	Daily Deal (每日特惠) checks. Run from the repo root: lune run tools/verify/shopdeal.luau

	Loads Shared/Economy from source and checks the pure deal rules: the day id, the rotation over the
	shop list, the deal price, and that a deal is priced once per UTC day. Then reads the server, schema
	and shop UI sources for the wiring: the server prices every purchase itself and stamps the day before
	granting, the client sends only the item id, and the stamp is saved.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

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

local SHARED = "src/ReplicatedStorage/Shared/"
local modules: { [string]: any } = {}
local function load(name: string): any
	if modules[name] == nil then
		modules[name] = luau.load(fs.readFile(SHARED .. name .. ".luau"), {
			debugName = name,
			environment = {
				script = {
					Parent = setmetatable({}, {
						__index = function(_, key: string): any
							return key
						end,
					}),
				},
				require = load,
				Color3 = {
					fromRGB = function(r: number, g: number, b: number): any
						return { R = r, G = g, B = b }
					end,
				},
			},
		})()
	end
	return modules[name]
end
local Economy = load("Economy")

local DAY = Economy.SECONDS_PER_DAY
local NOW = 1797033600 -- 2026-12-12 00:00:00 UTC
local TODAY = Economy.dayId(NOW)
local items = Economy.ShopItems

-- Config -------------------------------------------------------------------------------------------------
equal(DAY, 86400, "SECONDS_PER_DAY")
check(Economy.DEAL_DISCOUNT > 0 and Economy.DEAL_DISCOUNT <= 0.5, "DEAL_DISCOUNT is not within (0, 0.5]")
check(#items >= 2, "the shop has fewer than two items to rotate")

-- Day id -------------------------------------------------------------------------------------------------
equal(TODAY, NOW / DAY, "dayId at midnight")
equal(Economy.dayId(NOW + DAY - 1), TODAY, "dayId one second before midnight")
equal(Economy.dayId(NOW + DAY), TODAY + 1, "dayId at the next midnight")
equal(Economy.dayId(NOW + 0.5), TODAY, "dayId of a fractional clock")
for _, bad in { 0, -5, 0 / 0, math.huge, -math.huge, "now", {}, true } :: { any } do
	equal(Economy.dayId(bad), 0, `dayId of {tostring(bad)}`)
end
equal(Economy.dayId(nil), 0, "dayId of nil")

-- Rotation: every item gets a day, in shop order, one per day -------------------------------------------
do
	local seen: { [string]: number } = {}
	for offset = 0, #items * 3 - 1 do
		local deal = Economy.dailyDeal(TODAY + offset)
		check(Economy.getShopItem(deal.id) == deal, `day +{offset}: the deal is not a shop item`)
		seen[deal.id] = (seen[deal.id] or 0) + 1
		equal(Economy.dailyDeal(TODAY + offset + #items), deal, `day +{offset}: the rotation repeats`)
		check(Economy.dailyDeal(TODAY + offset + 1) ~= deal, `day +{offset}: the same deal two days running`)
	end
	for _, item in items do
		equal(seen[item.id], 3, `{item.id}: days on offer in three rounds`)
	end
	for _, odd in { -3, 0, 0.7, TODAY + 0.9 } do
		check(Economy.getShopItem(Economy.dailyDeal(odd).id) ~= nil, `dailyDeal({odd}) is not a shop item`)
	end
end

-- Price --------------------------------------------------------------------------------------------------
for _, item in items do
	local cost = Economy.dealCost(item)
	check(cost == math.floor(cost) and cost >= 1, `{item.id}: deal cost {cost} is not a whole Gem amount`)
	check(cost < item.gemCost, `{item.id}: the deal ({cost}) is not cheaper than {item.gemCost}`)
	check(
		cost >= item.gemCost * (1 - Economy.DEAL_DISCOUNT) - 1,
		`{item.id}: the deal ({cost}) cuts more than the discount`
	)
end
equal(Economy.dealCost({ gemCost = 1 } :: any), 1, "a 1-Gem item never becomes free")

-- priceOf: only the day's item, only once a day ---------------------------------------------------------
for offset = 0, #items - 1 do
	local day = TODAY + offset
	local deal = Economy.dailyDeal(day)
	for _, item in items do
		for _, stamp in { 0, day - 400, day - 1 } do
			local cost, isDeal = Economy.priceOf(item, day, stamp)
			if item == deal then
				equal(cost, Economy.dealCost(item), `{item.id} on its day, stamp {stamp - day}: cost`)
				equal(isDeal, true, `{item.id} on its day, stamp {stamp - day}: isDeal`)
			else
				equal(cost, item.gemCost, `{item.id} off its day: cost`)
				equal(isDeal, false, `{item.id} off its day: isDeal`)
			end
		end
		-- Bought today, or a stamp from a later day: full price.
		for _, stamp in { day, day + 1, day + 9999 } do
			local cost, isDeal = Economy.priceOf(item, day, stamp)
			equal(cost, item.gemCost, `{item.id} after the deal was bought (stamp +{stamp - day}): cost`)
			equal(isDeal, false, `{item.id} after the deal was bought (stamp +{stamp - day}): isDeal`)
		end
		-- No real clock: no deal.
		local cost, isDeal = Economy.priceOf(item, 0, 0)
		check(cost == item.gemCost and isDeal == false, `{item.id}: a deal without a clock`)
	end
end
equal(Economy.dealOpen(TODAY, 0), true, "dealOpen for a player who never bought")
equal(Economy.dealOpen(TODAY, TODAY), false, "dealOpen after buying today")
equal(Economy.dealOpen(TODAY + 1, TODAY), true, "dealOpen the day after")
equal(Economy.dealOpen(0, 0), false, "dealOpen without a clock")

-- Wiring -------------------------------------------------------------------------------------------------
local function has(source: string, text: string): boolean
	return string.find(source, text, 1, true) ~= nil
end
do
	local server = fs.readFile("src/ServerScriptService/StoryEconomyService.server.luau")
	local from = string.find(server, "local function onBuyShopItem", 1, true)
	local to = string.find(server, "local function onSyncRequest", 1, true)
	check(from ~= nil and to ~= nil, "StoryEconomyService has no onBuyShopItem")
	local body = string.sub(server, from or 1, to or 1)
	check(has(body, "Economy.priceOf(item, today, state.shopDealDay)"), "the server does not price with priceOf")
	check(has(body, "Economy.dayId(os.time())"), "the server does not take the day from os.time()")
	check(not has(body, "item.gemCost"), "the server still charges the list price somewhere")
	local charged = string.find(body, "state.gems -= cost", 1, true)
	local stamped = string.find(body, "state.shopDealDay = today", 1, true)
	local granted = string.find(body, "if grant.coins then", 1, true)
	check(
		charged ~= nil and stamped ~= nil and granted ~= nil and charged < stamped and stamped < granted,
		"the server does not charge, then stamp the day, then grant"
	)
	check(has(server, "profile.shopDealDay = state.shopDealDay"), "the deal day is not written to the profile")
	check(has(server, "profile.shopDealDay > Economy.dayId(os.time())"), "a future deal stamp is not dropped on load")
	check(has(server, "shopDealDay = state.shopDealDay,"), "the snapshot does not carry shopDealDay")
	for _, banned in { "MarketplaceService", "GamePass", "DeveloperProduct", "ProcessReceipt", "Robux" } do
		check(not has(body, banned), `onBuyShopItem mentions {banned}`)
	end

	local schema = fs.readFile("src/ServerScriptService/Persistence/ProfileSchema.luau")
	check(has(schema, "shopDealDay: number,"), "ProfileSchema.Profile has no shopDealDay")
	check(has(schema, "shopDealDay = 0,"), "the default profile has no shopDealDay")
	check(
		has(schema, "shopDealDay = readInteger(data.shopDealDay, 0, 0, MAX_COUNT),"),
		"migrate does not read shopDealDay"
	)

	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/StoryEconomyUI.client.luau")
	check(has(ui, "Economy.priceOf(item, today, state.shopDealDay)"), "the shop does not show the deal price")
	check(has(ui, "Economy.dayId(Workspace:GetServerTimeNow())"), "the shop does not use the server clock")
	check(has(ui, "fire(StoryEconomyNet.BuyShopItem, item.id)"), "the shop sends more than the item id")
	check(
		has(ui, "task.wait(Economy.SECONDS_PER_DAY - now % Economy.SECONDS_PER_DAY + 1)"),
		"an open shop is not redrawn at UTC midnight"
	)
	check(has(body, "for {cost} Gems."), "the purchase toast does not state the Gems charged")
	local _, sends = string.gsub(ui, "StoryEconomyNet%.BuyShopItem", "")
	equal(sends, 1, "BuyShopItem sends in the shop UI")
end

-- Render the actual Shop page against a server snapshot, then activate the rendered controls.
do
	local source = fs.readFile("src/StarterPlayer/StarterPlayerScripts/StoryEconomyUI.client.luau")
	local shop = assert(string.match(source, "%-%- Shop page.-\n(.-)\n%-%- Page switching"))
	local snapshot = { gems = 60, coins = 750, shopDealDay = 0 }
	local sends: { { any } } = {}
	local now = NOW
	local opened: string? = nil
	local function control(): any
		local node: any = {}
		node.Activated = {
			Connect = function(_, callback)
				node.press = callback
			end,
		}
		return node
	end
	local function noop() end
	local run = luau.load(
		shop .. "\nreturn renderShop, layoutShop, shopSections, shopBalance, shopDeal, giftButton, shopOffers",
		{
			environment = {
				Economy = Economy,
				snapshot = snapshot,
				Workspace = {
					GetServerTimeNow = function()
						return now
					end,
				},
				Instance = { new = control },
				Color3 = roblox.Color3,
				UDim = roblox.UDim,
				UDim2 = roblox.UDim2,
				Vector2 = roblox.Vector2,
				Enum = roblox.Enum,
				frame = function(_, size)
					return { Size = size }
				end,
				label = function(parent, value)
					local text = { Text = value }
					parent.lastLabel = text
					return text
				end,
				corner = noop,
				formatNumber = tostring,
				screenGui = {},
				PANEL_POSITION = roblox.UDim2.fromScale(0.5, 0.5),
				UITheme = { Glyphs = { Close = "×" }, Webtoon = { Colors = {}, Faces = {}, TextSize = {} } },
				WebtoonPanel = {
					button = function(button, options)
						button.Text = options.text
					end,
					frame = function(_, options)
						return { Name = options.name, Size = options.size }
					end,
					dress = function()
						return {}
					end,
				},
				Viewport = {
					TOUCH_MIN = 44,
					isPhone = function()
						return false
					end,
					safeSize = function()
						return roblox.Vector2.new(1280, 720)
					end,
					onChanged = noop,
				},
				MurimFrame = { PAPER_BOTTOM = roblox.Color3.fromRGB(13, 21, 38) },
				InfoTip = { attach = noop },
				PanelRouter = {
					backdrop = control,
					opener = function(button, route)
						button.Activated:Connect(function()
							opened = route
						end)
					end,
				},
				PhoneSheet = { attach = noop },
				StoryEconomyNet = { BuyShopItem = "BuyShopItem" },
				fire = function(...)
					table.insert(sends, { ... })
				end,
			},
		}
	)
	local render, layout, sections, balance, deal, gift, list = run()
	local byId = {}
	for _, section in sections do
		for _, offer in section.offers do
			check(byId[offer.item.id] == nil, "each item appears only once")
			byId[offer.item.id] = offer
			offer.buy.press()
		end
	end
	equal(#sends, 0, "loading purchases emit no requests")
	render()
	equal(balance.Text, "60 Gems   ·   750 Coins", "Shop uses the server balance")
	local today = Economy.dailyDeal(TODAY)
	for _, item in items do
		local offer = byId[item.id]
		check(offer ~= nil, `Shop is missing {item.id}`)
		local cost, isDeal = Economy.priceOf(item, TODAY, snapshot.shopDealDay)
		local affordable = snapshot.gems >= cost
		equal(offer.buy.Text, if affordable then `Buy · {cost} Gems` else `{cost} Gems`, `{item.id}: visible price`)
		equal(offer.buy.Active, affordable, `{item.id}: affordability`)
		equal(
			string.find(offer.detail.Text, "Was ", 1, true) ~= nil,
			isDeal,
			`{item.id}: base price is shown for today's deal`
		)
		local sent = #sends
		offer.buy.press()
		equal(#sends, sent + (if affordable then 1 else 0), `{item.id}: button sends only when affordable`)
		if affordable then
			equal(#sends[#sends], 2, `{item.id}: no supplied price or reward`)
			equal(sends[#sends][1], "BuyShopItem", `{item.id}: purchase intent`)
			equal(sends[#sends][2], item.id, `{item.id}: canonical ID`)
		end
	end

	snapshot.shopDealDay = TODAY
	render()
	check(string.find(deal.Text, "Next Daily Deal", 1, true), "used deal status is visible")
	check(not string.find(byId[today.id].detail.Text, "Was ", 1, true), "used deal no longer shows a discount")
	now += DAY
	render()
	local tomorrow = Economy.dailyDeal(TODAY + 1)
	check(string.find(byId[tomorrow.id].detail.Text, "Was ", 1, true), "the new UTC day changes the discounted offer")
	gift.press()
	equal(opened, "Redeem", "Gift Code opens its existing panel")
	for _, width in { 750, 320 } do
		local size = layout(roblox.Vector2.new(width, 290), true)
		check(size.X <= width and size.Y > 290, "phone sheet contains the full offer list")
		check(not list.ScrollingEnabled, "phone uses the outer vertical scrollbar")
		check(gift.Size.Y.Offset >= 44, "Gift Code touch target")
		for _, section in sections do
			for _, offer in section.offers do
				check(offer.buy.Size.Y.Offset >= 44, "purchase touch target")
			end
		end
	end
	local size = layout(roblox.Vector2.new(640, 500), false)
	check(size.Y <= 500 and list.ScrollingEnabled, "desktop keeps the offer list within the panel")
	for _, section in sections do
		local inset = section.root.Position.X.Offset
		equal(inset * 2, -section.root.Size.X.Offset, "offer grids have equal side margins")
		local left, right = section.offers[1].card, section.offers[2].card
		equal(left.Position.Y, right.Position.Y, "desktop offers share one row per category")
		equal(left.Size.X, right.Size.X, "desktop offer cards have equal widths")
	end

	local toastCode =
		assert(string.match(source, "(local function layoutToast%(%): number.-)\nlocal function showNotice"))
	for _, screen in
		{
			{ page = "Shop", phone = true, width = 320 },
			{ page = "Shop", phone = false, width = 1280 },
			{ page = "Gear", phone = true, width = 320 },
			{ page = "Redeem", phone = false, width = 1280 },
		}
	do
		local toast, toastText = {}, {}
		local top = luau.load(toastCode .. "\nreturn layoutToast()", {
			environment = {
				activePage = screen.page,
				toast = toast,
				toastText = toastText,
				UDim2 = roblox.UDim2,
				PhoneSheet = { HEADER = 56 },
				Viewport = {
					GAP_MIN = 8,
					isPhone = function()
						return screen.phone
					end,
					safeSize = function()
						return roblox.Vector2.new(screen.width, 390)
					end,
				},
			},
		})()
		if screen.page == "Shop" then
			check(toast.ZIndex > 4, "purchase notices paint above the Shop and its phone sheet header")
			check(toast.Size.X.Offset <= screen.width - 24, "purchase notices fit inside the safe width")
			check(not screen.phone or top - 10 >= 56, "purchase notices animate clear of the sheet header")
		else
			equal(toast.ZIndex, 1, `{screen.page}: original notice layer`)
			equal(toast.Size, roblox.UDim2.fromOffset(420, 64), `{screen.page}: original notice size`)
			equal(top, 24, `{screen.page}: original notice position`)
		end
	end
end

if #failures > 0 then
	for _, failure in failures do
		print("FAIL " .. failure)
	end
	print(`shopdeal: {#failures} of {checks} checks failed`)
	process.exit(1)
end
local deal = Economy.dailyDeal(TODAY)
print(
	`shopdeal: {#items} items in rotation, {Economy.DEAL_DISCOUNT * 100}% off, e.g. {deal.name} {deal.gemCost} -> {Economy.dealCost(
		deal
	)} Gems, {checks} checks`
)
print("shopdeal: OK")
