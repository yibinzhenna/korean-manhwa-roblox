--!strict

-- Gear set verifier (`lune run tools/verify/gearsets.luau`).
--
-- Loads GearConfig and checks the 套裝 Matched set: no bonus until every slot holds an item, the bonus follows
-- the lowest tier, it never lowers a stat, a better item never lowers the total, saved gear needs no new
-- field, and the panel shows the rule from GearConfig.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local ROOT = "src/ReplicatedStorage"

local loaded: { [string]: any } = {}
local function node(path: string): any
	return setmetatable({ __path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return node((string.gsub(path, "/[^/]+$", "")))
			end
			return node(`{path}/{key}`)
		end,
	})
end
local function load(path: string): any
	if loaded[path] == nil then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				game = {
					GetService = function(_, name: string): any
						return node(`src/{name}`)
					end,
				},
				Color3 = {
					fromRGB = function(r: number, g: number, b: number): any
						return { R = r / 255, G = g / 255, B = b / 255 }
					end,
				},
				require = function(target: any): any
					return load(target.__path)
				end,
			},
		})()
	end
	return loaded[path]
end

local GearConfig = load(`{ROOT}/GearConfig`)

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end

local SLOTS: { string } = GearConfig.SLOT_IDS
local TIERS = #GearConfig.TIER_NAMES
local STATS = { "ATK", "HP", "DEF", "SPD" }

-- Rules ------------------------------------------------------------------------------------------------

check(#GearConfig.SET_BONUS == TIERS, "SET_BONUS needs one share per item tier")
local previous = 0
for tier, share in GearConfig.SET_BONUS do
	check(share > previous, `SET_BONUS[{tier}] must be above the tier before it`)
	check(share <= 0.25, `SET_BONUS[{tier}] is over 25%: a set must not outweigh a tier of items`)
	check(GearConfig.getSetBonus(tier) == share, `getSetBonus({tier}) must be SET_BONUS[{tier}]`)
	previous = share
end
for _, junk in { 0, -1, TIERS + 1, 1.5, 0 / 0, math.huge } do
	check(GearConfig.getSetBonus(junk) == 0, `getSetBonus({junk}) must be 0`)
end
check(GearConfig.getSetTier(nil) == 0, "no gear is no set")
check(GearConfig.getSetTier({}) == 0, "empty gear is no set")

-- One item per slot and tier, so every combination can be built.
local itemAt: { [string]: { [number]: string } } = {}
for _, item in GearConfig.Items do
	itemAt[item.slot] = itemAt[item.slot] or {}
	itemAt[item.slot][item.tier] = item.id
end
for _, slotId in SLOTS do
	for tier = 1, TIERS do
		check(itemAt[slotId] and itemAt[slotId][tier] ~= nil, `slot {slotId} has no tier {tier} item`)
	end
end

-- Stats without the set, summed the way getHeroBonus did before sets.
local function plain(heroGear: any): { [string]: number }
	local total = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
	for _, slotId in SLOTS do
		local slot = heroGear[slotId]
		if slot and slot.item ~= "" then
			for stat, value in GearConfig.getItemStats(slot.item, slot.refine) do
				total[stat] += value
			end
		end
	end
	return total
end

-- Every combination of empty (0) or tier 1..TIERS per slot, at three refine levels.
local function build(tiers: { number }, refine: number): any
	local heroGear = {}
	for index, slotId in SLOTS do
		heroGear[slotId] = { item = if tiers[index] == 0 then "" else itemAt[slotId][tiers[index]], refine = refine }
	end
	return heroGear
end
local function total(bonus: { [string]: number }): number
	local sum = 0
	for _, stat in STATS do
		sum += bonus[stat]
	end
	return sum
end

assert(#SLOTS == 3, "the combination walk below assumes three slots")
for _, refine in { 0, 4, GearConfig.MAX_REFINE } do
	for a = 0, TIERS do
		for b = 0, TIERS do
			for c = 0, TIERS do
				local tiers = { a, b, c }
				local heroGear = build(tiers, refine)
				local lowest = math.min(a, b, c)
				local name = `tiers {a}/{b}/{c} +{refine}`
				check(GearConfig.getSetTier(heroGear) == lowest, `{name}: set tier must be {lowest}`)
				local base = plain(heroGear)
				local bonus = GearConfig.getHeroBonus(heroGear)
				local share = GearConfig.getSetBonus(lowest)
				for _, stat in STATS do
					local want = base[stat] + math.floor(base[stat] * share)
					check(bonus[stat] == want, `{name}: {stat} is {bonus[stat]}, expected {want}`)
					check(bonus[stat] >= base[stat], `{name}: the set lowered {stat}`)
					check(bonus[stat] == math.floor(bonus[stat]), `{name}: {stat} is not a whole number`)
				end
				if lowest == 0 then
					check(total(bonus) == total(base), `{name}: an unfilled slot must give no set bonus`)
				end
				-- Raising any one slot by a tier never lowers a stat.
				for index = 1, #SLOTS do
					if tiers[index] < TIERS then
						local better = table.clone(tiers)
						better[index] += 1
						local after = GearConfig.getHeroBonus(build(better, refine))
						check(total(after) >= total(bonus), `{name}: a better item in slot {index} lowered the total`)
					end
				end
			end
		end
	end
end

-- A partly stored hero (a missing slot table) is no set, and a set survives sanitize with no new field.
check(GearConfig.getSetTier({ weapon = { item = itemAt.weapon[4], refine = 0 } }) == 0, "one slot is no set")
do
	local stored = { spiritIron = 5, inventory = {}, heroes = { lin_mei = build({ 2, 3, 4 }, 2) } }
	local armory = GearConfig.sanitize(stored)
	local heroId = next(armory.heroes)
	check(heroId ~= nil, "sanitize dropped a geared hero")
	if heroId then
		check(GearConfig.getSetTier(armory.heroes[heroId]) == 2, "a saved set must keep its tier after sanitize")
		for key in armory.heroes[heroId] do
			check(table.find(SLOTS, key) ~= nil, `sanitize kept an unknown hero gear key {key}`)
		end
	end
	for key in armory do
		check(key == "spiritIron" or key == "inventory" or key == "heroes", `the set added a save field {key}`)
	end
end

-- Wiring -----------------------------------------------------------------------------------------------

local service = fs.readFile("src/ServerScriptService/Gear/GearService.luau")
check(
	string.find(service, "GearConfig.getHeroBonus(armory.heroes[heroId])", 1, true) ~= nil,
	"GearService must take a hero's gear stats, set included, from GearConfig.getHeroBonus"
)
local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/GearPanel.luau")
check(string.find(panel, "GearConfig.getSetTier(", 1, true) ~= nil, "GearPanel must read the set tier from GearConfig")
check(string.find(panel, "GearConfig.getSetBonus(", 1, true) ~= nil, "GearPanel must read set shares from GearConfig")
check(string.find(panel, "GearPanel.describeSet(heroId)", 1, true) ~= nil, "GearPanel must show the set line")

-- 齊煉 Refine all ----------------------------------------------------------------------------------------

local function refineCost(tier: number, from: number, to: number): number
	local sum = 0
	for level = from, to - 1 do
		sum += GearConfig.getRefineCost(level, tier)
	end
	return sum
end
do
	local plan = GearConfig.planRefineAll(nil, 1e9)
	check(plan.levels == 0 and plan.cost == 0, "no gear plans nothing")
	plan = GearConfig.planRefineAll(build({ 0, 0, 0 }, 0), 1e9)
	check(plan.levels == 0 and plan.cost == 0 and next(plan.refine) == nil, "empty slots plan nothing")
	plan = GearConfig.planRefineAll(build({ 1, 2, 3 }, GearConfig.MAX_REFINE), 1e9)
	check(plan.levels == 0, "fully refined gear plans nothing")
	for _, junk in { 0, -5, 0 / 0, -math.huge } do
		check(GearConfig.planRefineAll(build({ 1, 1, 1 }, 0), junk).levels == 0, `{junk} Spirit Iron buys nothing`)
	end

	-- With enough Spirit Iron every equipped slot reaches the cap, for exactly the sum of the single prices.
	local gear = build({ 1, 0, 4 }, 3)
	plan = GearConfig.planRefineAll(gear, math.huge)
	local full = refineCost(1, 3, GearConfig.MAX_REFINE) + refineCost(4, 3, GearConfig.MAX_REFINE)
	check(plan.levels == 2 * (GearConfig.MAX_REFINE - 3), "enough Spirit Iron must max every equipped slot")
	check(plan.cost == full, `maxing costs {plan.cost}, single refines cost {full}`)
	check(plan.refine[SLOTS[1]] == GearConfig.MAX_REFINE and plan.refine[SLOTS[3]] == GearConfig.MAX_REFINE, "max")
	check(plan.refine[SLOTS[2]] == nil, "an empty slot must not be refined")
	check(gear[SLOTS[1]].refine == 3, "planning must not change the gear")

	-- One short of a price buys nothing; the exact price buys one level in the cheapest slot.
	local first = GearConfig.getRefineCost(0, 1)
	check(GearConfig.planRefineAll(build({ 1, 2, 3 }, 0), first - 1).levels == 0, "one short buys nothing")
	plan = GearConfig.planRefineAll(build({ 3, 2, 1 }, 0), first)
	check(plan.levels == 1 and plan.cost == first and plan.refine[SLOTS[3]] == 1, "the cheapest slot goes first")
	plan = GearConfig.planRefineAll(build({ 2, 2, 2 }, 0), GearConfig.getRefineCost(0, 2) * 2)
	check(
		plan.refine[SLOTS[1]] == 1 and plan.refine[SLOTS[2]] == 1 and plan.refine[SLOTS[3]] == nil,
		"ties in slot order"
	)

	-- Every budget: never overspends, every bought level is paid at the single price, nothing affordable is
	-- left, and no other way of spending the same Spirit Iron buys more levels (cheapest-first is optimal
	-- because each slot's price only rises).
	for _, tiers in { { 1, 1, 1 }, { 1, 2, 4 }, { 4, 0, 2 }, { 3, 3, 0 } } do
		for _, start in { 0, 5, GearConfig.MAX_REFINE - 1 } do
			local heroGear = build(tiers, start)
			local prices = {}
			for index in SLOTS do
				if tiers[index] > 0 then
					for level = start, GearConfig.MAX_REFINE - 1 do
						table.insert(prices, GearConfig.getRefineCost(level, tiers[index]))
					end
				end
			end
			table.sort(prices)
			local budget = 0
			for count = 0, #prices do
				budget += prices[count] or 0
				for _, extra in { 0, 1 } do
					local iron = budget + extra
					local name = `tiers {table.concat(tiers, "/")} +{start} with {iron}`
					plan = GearConfig.planRefineAll(heroGear, iron)
					check(plan.cost <= iron, `{name}: spends {plan.cost}`)
					local paid, levels = 0, 0
					for index, slotId in SLOTS do
						local to = plan.refine[slotId]
						if to then
							check(tiers[index] > 0 and to > start and to <= GearConfig.MAX_REFINE, `{name}: bad level`)
							paid += refineCost(tiers[index], start, to)
							levels += to - start
						end
					end
					check(paid == plan.cost and levels == plan.levels, `{name}: cost or levels do not add up`)
					local most = count
					if extra == 1 and prices[count + 1] == 1 then
						most += 1
					end
					check(plan.levels == most, `{name}: bought {plan.levels} levels, {most} are affordable`)
				end
			end
		end
	end
end

local remotes = fs.readFile("src/ReplicatedStorage/GearRemotes.luau")
local has = function(text: string, needle: string): boolean
	return string.find(text, needle, 1, true) ~= nil
end
check(has(remotes, 'UpgradeAll = "UpgradeAll"'), "GearRemotes has no UpgradeAll action")
check(has(service, "[Actions.UpgradeAll] = upgradeAll"), "GearService does not handle UpgradeAll")
check(
	has(service, "GearConfig.planRefineAll(heroGear, armory.spiritIron)"),
	"the server must plan from its own balance"
)
check(has(service, "armory.spiritIron -= plan.cost"), "Refine all must charge the planned cost")
check(
	has(service, 'BountyProgress.record(player, "forge", plan.levels)'),
	"Refine all must count toward the forge bounty"
)
check(has(service, 'AnalyticsHook.record(player, "GearRefineAll", plan.levels)'), "Refine all is not recorded")
check(
	has(fs.readFile("src/ReplicatedStorage/Shared/AnalyticsFunnel.luau"), 'GearRefineAll = "GearRefineAll"'),
	"GearRefineAll is not a named analytics event"
)
check(has(panel, "send(Actions.UpgradeAll, heroId)"), "GearPanel has no Refine all button")
do
	local body = string.match(service, "local function upgradeAll%(.-\nend\n") or ""
	check(has(body, "isHeroOwned(player, heroId)"), "Refine all must check the hero is owned")
	check(not has(body, "slotId: unknown"), "Refine all takes no slot from the client")
end

-- Exercise the production layout and action callbacks as opened from the Gear tab.
do
	local function gui(parent: any?, props: { [string]: any }): any
		local object: any = table.clone(props)
		object.children = {}
		object.Activated = {
			Connect = function(_, callback)
				object.activate = callback
			end,
		}
		object.GetChildren = function()
			return table.clone(object.children)
		end
		object.Destroy = function()
			local host = object.Parent
			table.remove(host.children, assert(table.find(host.children, object)))
		end
		setmetatable(object, {
			__newindex = function(_, key, value)
				if key == "Parent" and value then
					table.insert(value.children, object)
				end
				rawset(object, key, value)
			end,
		})
		object.Parent = parent
		return object
	end
	local armory = gui(nil, {})
	local header = gui(armory, { Position = roblox.UDim2.new() })
	local body = gui(armory, {})
	local title = gui(header, { Position = roblox.UDim2.fromOffset(16, 0) })
	local wallet = gui(header, {})
	local heroId, slotId = "char_0001", SLOTS[1]
	local oldItem, ownedItem = itemAt[slotId][1], itemAt[slotId][2]
	local emitted, refreshes = {}, 0
	local scroll = { CanvasPosition = roblox.Vector2.new(0, 260) }
	local themeEnvironment = { Color3 = roblox.Color3, Enum = roblox.Enum, Font = roblox.Font }
	local theme = luau.load(fs.readFile(`{ROOT}/Shared/UITheme.luau`), { environment = themeEnvironment })()
	local palette = assert(panel:match("(local Theme =.-)local PANEL_SIZE"))
	local colors, faces = luau.load(palette .. "return C, Faces", {
		environment = { UITheme = theme, Color3 = roblox.Color3 },
	})()
	local viewport = { safeWidth = 320, phone = true }
	armory.FindFirstAncestorWhichIsA = function()
		return if viewport.phone then scroll else nil
	end
	local env: any = {
		new = function(className, props, parent)
			props.className = className
			return gui(parent, props)
		end,
		sheet = {
			refresh = function()
				refreshes += 1
			end,
		},
		panel = armory,
		titleLabel = title,
		walletLabel = wallet,
		header = header,
		body = body,
		screenGui = { Enabled = false },
		PANEL_SIZE = roblox.Vector2.new(500, 422),
		ROW_HEIGHT = 56,
		Viewport = {
			isPhone = function()
				return viewport.phone
			end,
			TOUCH_MIN = 44,
		},
		PhoneSheet = {
			room = function()
				return roblox.Vector2.new(viewport.safeWidth - 16, 680)
			end,
		},
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Vector2 = roblox.Vector2,
		Enum = roblox.Enum,
		C = colors,
		Faces = faces,
		WebtoonPanel = {
			dress = function(target, options)
				target.surface = options.surface
				target.borderColor = options.borderColor
			end,
			button = function(target, options)
				target.surface = options.surface
				target.TextSize = options.textSize
				target.TextColor3 = theme.webtoonTextOn(options.surface)
				target.AutoButtonColor = true
				if options.surface == "impact" then
					target.BackgroundColor3 = theme.Webtoon.Colors.Impact
				end
			end,
		},
		slotName = function()
			return "Weapon"
		end,
		formatStats = function()
			return "ATK +12"
		end,
		GearPanel = {
			describeSlot = function()
				return "Equipped item stats"
			end,
			describeSet = function()
				return "Set bonus"
			end,
		},
		HeroRoster = {
			getHero = function(id)
				return if id == heroId then { name = "Gun Park" } else nil
			end,
		},
		EconomyConfig = { CURRENCY_HANZI = "靈鐵", CURRENCY_NAME = "Spirit Iron" },
		GearConfig = GearConfig,
		Actions = {
			Upgrade = "Upgrade",
			Unequip = "Unequip",
			Forge = "Forge",
			Equip = "Equip",
			UpgradeAll = "UpgradeAll",
		},
		send = function(...)
			table.insert(emitted, { ... })
		end,
		snapshot = { spiritIron = 2000, inventory = { [ownedItem] = 1 }, heroes = { [heroId] = build({ 1, 0, 0 }, 0) } },
	}
	env.getSlotState = function(id, slot)
		return env.snapshot.heroes[id][slot] or { item = "", refine = 0 }
	end
	check(string.find(panel, "WebtoonPanel.dress(panel", 1, true) ~= nil, "Armory shell should use Webtoon chrome")
	check(string.find(panel, 'style = "webtoon"', 1, true) ~= nil, "Armory phone sheet should use Webtoon chrome")
	local builders = assert(panel:match("(local function dressTile%b().-)local function formatStats"))
	local layout = assert(panel:match("(local function render%b().-)local function updateScale"))
	local open, redraw = luau.load(builders .. layout .. "\nreturn GearPanel.open, render", {
		debugName = "Armory panel layout",
		environment = env,
	})()

	local buttons: { [string]: any } = {}
	local function readBounds(parent: any, width: number, height: number, verifyTouch: boolean)
		for _, child in parent.children do
			local x = width * child.Position.X.Scale + child.Position.X.Offset
			local y = height * child.Position.Y.Scale + child.Position.Y.Offset
			local w = width * child.Size.X.Scale + child.Size.X.Offset
			local h = height * child.Size.Y.Scale + child.Size.Y.Offset
			check(x >= 0 and x + w <= width + 0.001 and y >= 0 and y + h <= height, "Armory child exceeds its row")
			if child.className == "TextButton" then
				check(not verifyTouch or (w >= 44 and h >= 44), `{child.Text}: the phone tap area is too small`)
				buttons[child.Text] = child
			end
			readBounds(child, w, h, verifyTouch)
		end
	end
	local function verifyRequest(text: string, expected: { any })
		local button = assert(buttons[text], `missing Armory action {text}`)
		button.activate()
		local args = emitted[#emitted]
		check(#args == #expected and table.concat(args, ":") == table.concat(expected, ":"), `{text}: request changed`)
	end

	local function luminance(color: Color3): number
		local function linear(channel: number): number
			return if channel <= 0.04045 then channel / 12.92 else ((channel + 0.055) / 1.055) ^ 2.4
		end
		return 0.2126 * linear(color.R) + 0.7152 * linear(color.G) + 0.0722 * linear(color.B)
	end

	local function verifyUnequipContrast(button: any)
		local light = luminance(button.TextColor3)
		local dark = luminance(button.BackgroundColor3)
		check((light + 0.05) / (dark + 0.05) >= 4.5, "Unequip text contrast must be at least 4.5:1")
		check(not button.AutoButtonColor, "Unequip must keep the warning fill during interaction")
	end

	-- At 320px the previous centered panel exposed only 28px of Equip and 18px of Refine all.
	local oldPanelLeft = (320 - 500) / 2
	check(320 - (oldPanelLeft + 12 + 370) == 28, "old Equip clip was not reproduced")
	check(320 - (oldPanelLeft + 392) == 18, "old Refine all clip was not reproduced")
	for _, safeWidth in { 320, 366, 390, 844, 1024 } do
		viewport.safeWidth = safeWidth
		viewport.phone = safeWidth < 1024
		open(heroId, slotId)
		table.clear(buttons)
		local size = armory.Size
		check(
			size.X.Offset == math.min(500, if viewport.phone then safeWidth - 16 else safeWidth),
			"Armory fits safe width"
		)
		readBounds(armory, size.X.Offset, size.Y.Offset, viewport.phone)
		check(wallet.Text == "2000 Spirit Iron", "Armory balance should use English currency text")
		check(
			body.children[1].surface == "dark" and body.children[1].BackgroundColor3 == colors.Equipped,
			"equipped card theme"
		)
		check(
			body.children[2].surface == "dark" and body.children[2].BackgroundColor3 == colors.Item,
			"inventory row theme"
		)
		check(buttons.Unequip.surface == "impact" and buttons.Equip.surface == "system", "Armory action styling")
		verifyUnequipContrast(buttons.Unequip)
		verifyRequest("Unequip", { "Unequip", heroId, slotId })
		verifyUnequipContrast(buttons.Unequip)
		if viewport.phone then
			check(scroll.CanvasPosition == roblox.Vector2.zero, "opening another gear slot resets scroll")
			scroll.CanvasPosition = roblox.Vector2.new(0, 200)
			redraw()
			check(scroll.CanvasPosition.Y == 200, "sync preserves the current Armory scroll")
			table.clear(buttons)
			readBounds(armory, size.X.Offset, size.Y.Offset, true)
			verifyUnequipContrast(buttons.Unequip)
		end
		verifyRequest(`Refine {GearConfig.getRefineCost(0, 1)}`, { "Upgrade", heroId, slotId })
		verifyRequest(`Forge {GearConfig.getItem(oldItem).forgeCost}`, { "Forge", oldItem })
		verifyRequest("Equip", { "Equip", heroId, ownedItem })
		verifyRequest("Refine all", { "UpgradeAll", heroId })
		if not viewport.phone then
			check(size == roblox.UDim2.fromOffset(500, 422), "desktop Armory uses its original panel")
			check(buttons.Equip.Position == roblox.UDim2.fromOffset(370, 8), "desktop Equip placement changed")
		end
	end
	table.clear(env.snapshot.heroes[heroId])
	table.clear(env.snapshot.inventory)
	viewport.phone = true
	viewport.safeWidth = 320
	open(heroId, slotId)
	table.clear(buttons)
	readBounds(armory, armory.Size.X.Offset, armory.Size.Y.Offset, true)
	check(
		not buttons.Equip and not buttons.Unequip and not buttons["Refine all"],
		"empty Armory adds equipment actions"
	)
	check(refreshes == 10, "Armory resizes its phone sheet after each rebuild")
end

local shares = {}
for tier, share in GearConfig.SET_BONUS do
	table.insert(shares, `{GearConfig.TIER_NAMES[tier]} +{math.floor(share * 100 + 0.5)}%`)
end
print(`gearsets: {table.concat(shares, ", ")} gear stats, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`gearsets: {#failures} problem(s)`)
	process.exit(1)
end
print("gearsets: OK")
