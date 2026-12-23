--!strict
--[[
	Shop Spirit Stone crediting checks. Run from the repo root: lune run tools/verify/shopstones.luau

	The Gem shop sells Spirit Stones: StoryEconomyService takes the Gems, adds to
	profile.spiritStonesPurchased and fires StoryEconomyBridge.SpiritStonesGranted. CultivationService owns
	the spendable balance. This checks the pure settling rules in Shared/Summons, then simulates the
	load / buy / save cycle with them, then reads the sources for the wiring.
]]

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

local Summons = luau.load(fs.readFile("src/ReplicatedStorage/Shared/Summons.luau"), {
	debugName = "Summons",
	environment = {
		Color3 = {
			fromRGB = function(r: number, g: number, b: number): any
				return { R = r, G = g, B = b }
			end,
		},
	},
})()

local NAN = 0 / 0

-- readGrant ----------------------------------------------------------------------------------------------
equal(Summons.readGrant(50), 50, "readGrant(50)")
equal(Summons.readGrant(450.9), 450, "readGrant(450.9)")
equal(Summons.readGrant(Summons.MAX_SPIRIT_STONES), Summons.MAX_SPIRIT_STONES, "readGrant(max)")
for _, bad in { 0, 0.5, -1, -50, NAN, math.huge, -math.huge, Summons.MAX_SPIRIT_STONES * 2, "50", {}, true } :: { any } do
	equal(Summons.readGrant(bad), nil, `readGrant({tostring(bad)})`)
end
equal(Summons.readGrant(nil), nil, "readGrant(nil)")

-- settlePurchased ----------------------------------------------------------------------------------------
local function settle(purchased: any, credited: any, wantCredited: number, wantOwed: number, what: string)
	local credit, owed = Summons.settlePurchased(purchased, credited)
	equal(credit, wantCredited, `{what}: credited`)
	equal(owed, wantOwed, `{what}: owed`)
end
settle(0, 0, 0, 0, "new save")
settle(500, 0, 500, 500, "bought before the fix, never credited")
settle(500, 500, 500, 0, "fully credited")
settle(500, 450, 500, 50, "one purchase missed")
settle(500, 9999, 500, 0, "credited above bought")
settle(500, nil, 500, 500, "credited missing (old save)")
settle(nil, nil, 0, 0, "both missing")
settle(500, -20, 500, 500, "negative credited")
settle(-500, 0, 0, 0, "negative bought")
settle(NAN, NAN, 0, 0, "NaN")
settle(math.huge, 0, 0, 0, "infinite bought")
settle(500, math.huge, 500, 500, "infinite credited")
settle("500", "0", 0, 0, "strings")
settle(500.7, 100.2, 500, 400, "fractions")
for bought = 0, 600, 50 do
	for paid = 0, 700, 50 do
		local credit, owed = Summons.settlePurchased(bought, paid)
		check(owed >= 0 and owed <= bought, `settle({bought},{paid}): owed {owed} out of range`)
		equal(credit, bought, `settle({bought},{paid}): credited`)
		local again, owedAgain = Summons.settlePurchased(bought, credit)
		check(again == bought and owedAgain == 0, `settle({bought},{paid}): settling twice pays twice`)
	end
end

-- Load / buy / save cycle, as the two services run it ---------------------------------------------------
do
	local profile = { spiritStones = 100, spiritStonesPurchased = 950, spiritStonesCredited = 0 }
	local function loadState()
		local credited, owed = Summons.settlePurchased(profile.spiritStonesPurchased, profile.spiritStonesCredited)
		return {
			spiritStones = math.min(profile.spiritStones + owed, Summons.MAX_SPIRIT_STONES),
			stonesCredited = credited,
		}
	end
	local function save(state: { spiritStones: number, stonesCredited: number })
		profile.spiritStones = state.spiritStones
		profile.spiritStonesCredited = state.stonesCredited
	end
	local function buy(state: { spiritStones: number, stonesCredited: number }?, amount: number)
		profile.spiritStonesPurchased += amount -- StoryEconomyService
		local stones = Summons.readGrant(amount)
		if state and stones then -- CultivationService.onSpiritStonesGranted
			state.spiritStones = math.min(state.spiritStones + stones, Summons.MAX_SPIRIT_STONES)
			state.stonesCredited += stones
		end
	end

	local state = loadState()
	equal(state.spiritStones, 1050, "first load after the fix pays back the 950 owed")
	save(state)
	equal(loadState().spiritStones, 1050, "a second load pays nothing more")

	buy(state, 50)
	equal(state.spiritStones, 1100, "a live purchase is credited at once")
	save(state)
	equal(profile.spiritStonesCredited, profile.spiritStonesPurchased, "saved totals match after a live purchase")
	equal(loadState().spiritStones, 1100, "a live purchase is not paid again on load")

	state.spiritStones -= 450 -- a 10x summon
	save(state)
	equal(loadState().spiritStones, 650, "spent stones do not come back")

	buy(nil, 450) -- bought while the cultivation state was not loaded
	equal(profile.spiritStonesPurchased - profile.spiritStonesCredited, 450, "an unheard purchase stays owed")
	state = loadState()
	equal(state.spiritStones, 1100, "an unheard purchase is paid on the next load")
	save(state)
	equal(loadState().spiritStones, 1100, "and only once")

	profile.spiritStones = Summons.MAX_SPIRIT_STONES
	profile.spiritStonesPurchased += 50
	equal(loadState().spiritStones, Summons.MAX_SPIRIT_STONES, "the balance never passes its ceiling")
end

-- Wiring -------------------------------------------------------------------------------------------------
local function has(source: string, text: string): boolean
	return string.find(source, text, 1, true) ~= nil
end
do
	local cultivation = fs.readFile("src/ServerScriptService/CultivationService.server.luau")
	check(
		has(cultivation, 'WaitForChild("SpiritStonesGranted"'),
		"CultivationService does not find SpiritStonesGranted"
	)
	check(
		has(cultivation, "granted.Event:Connect(onSpiritStonesGranted)"),
		"CultivationService does not listen for shop stones"
	)
	check(
		has(cultivation, "Summons.settlePurchased(profile.spiritStonesPurchased, profile.spiritStonesCredited)"),
		"applyProfile does not settle owed stones"
	)
	check(has(cultivation, "profile.spiritStonesCredited = state.stonesCredited"), "the credited total is not saved")
	check(has(cultivation, "Summons.readGrant(amount)"), "the granted amount is not validated")
	check(has(cultivation, "state.stonesCredited += stones"), "a live grant does not advance the credited total")
	local _, listeners = string.gsub(cultivation, "Event:Connect%(onSpiritStonesGranted%)", "")
	equal(listeners, 1, "SpiritStonesGranted listeners")

	local economy = fs.readFile("src/ServerScriptService/StoryEconomyService.server.luau")
	-- The shop sells Edicts now: no item grants Spirit Stones, which nothing can spend.
	local shop = fs.readFile("src/ReplicatedStorage/Shared/Economy.luau")
	check(not has(shop, "grant = { spiritStones"), "a shop item still grants Spirit Stones")
	check(has(shop, "grant = { edicts = 1 }") and has(shop, "grant = { edicts = 10 }"), "the shop sells no Edicts")
	local catalog = luau.load(shop, {
		environment = {
			script = { Parent = { Summons = Summons } },
			require = function(module)
				return module
			end,
		},
	})()
	check(table.find(catalog.CategoryOrder, "Summon Tickets"), "the Shop lists a Summon Tickets section")
	equal(catalog.describeGrant({ edicts = 1 }), "1 Summon Ticket", "single ticket display")
	equal(catalog.describeGrant({ edicts = 10 }), "10 Summon Tickets", "ticket case display")
	local found = string.find(economy, 'FindFirstChild("GrantEdicts")', 1, true)
	local charged = string.find(economy, "state.gems -= cost", 1, true)
	local fired = string.find(economy, "grantEdicts:Fire(player, grant.edicts)", 1, true)
	check(
		found ~= nil and charged ~= nil and fired ~= nil and found < charged and charged < fired,
		"the shop must find GrantEdicts, then charge, then grant the Edicts"
	)
	check(
		not has(economy, "spiritStonesCredited"),
		"StoryEconomyService writes the credited total (CultivationService owns it)"
	)

	local schema = fs.readFile("src/ServerScriptService/Persistence/ProfileSchema.luau")
	check(has(schema, "spiritStonesCredited: number,"), "ProfileSchema.Profile has no spiritStonesCredited")
	check(has(schema, "spiritStonesCredited = 0,"), "the default profile has no spiritStonesCredited")
	check(
		has(schema, "spiritStonesCredited = readInteger(data.spiritStonesCredited, 0, 0, MAX_AMOUNT),"),
		"migrate does not read spiritStonesCredited"
	)

	-- Nothing but the shop event may be a remote the client can reach.
	check(not has(cultivation, "SpiritStonesGranted).OnServerEvent"), "SpiritStonesGranted is exposed to clients")
end

if #failures > 0 then
	for _, failure in failures do
		print("FAIL " .. failure)
	end
	print(`shopstones: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`shopstones: purchased stones are credited once, live or on the next load, {checks} checks`)
print("shopstones: OK")
