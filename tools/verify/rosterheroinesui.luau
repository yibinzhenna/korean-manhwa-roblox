--!strict

-- Run with lune run tools/verify/rosterheroinesui.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local source = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
luau.load(source, { debugName = "HeroesLineupUI.client" })

-- Run the actual card builder with a lightweight hierarchy and stubbed remote dispatch.
local cardSource = assert(source:match("(local function buildHeroCard%b().-)local function sortedHeroes"))
local function node(parent: any?, props: { [string]: any }): any
	local instance: any = table.clone(props)
	instance.children = {}
	instance.Activated = {
		Connect = function(_, listener)
			instance.click = listener
		end,
	}
	setmetatable(instance, {
		__newindex = function(_, key, value)
			if key == "Parent" and value then
				table.insert(value.children, instance)
			end
			rawset(instance, key, value)
		end,
	})
	instance.Parent = parent
	return instance
end
local function find(parent: any, name: string): any
	for _, instance in parent.children do
		if instance.Name == name then
			return instance
		end
	end
	error(`Missing {name}`)
end

local dark = roblox.Color3.fromRGB(17, 42, 65)
local lockedSurface = roblox.Color3.fromRGB(217, 232, 244)
local light = roblox.Color3.fromRGB(244, 251, 255)
local seriesSource = assert(source:match("(local SeriesUI = {.-)local PANEL_SIZE"))
local seriesUI = luau.load(seriesSource .. "\nreturn SeriesUI", {
	debugName = "Heroines series filters",
	environment = {
		C = { RosterBorder = dark },
		BondConfig = { SeriesBonds = { { key = "Lookism", color = light } } },
	},
})()

local lookism, solo, legacy = { series = "Lookism" }, { series = "Solo Leveling" }, {}
assert(source:find("local seriesFilter = SeriesUI.all", 1, true))
assert(seriesUI.matches(lookism, seriesUI.all) and seriesUI.matches(solo, seriesUI.all))
assert(not seriesUI.matches(legacy, seriesUI.all) and seriesUI.matches(legacy, seriesUI.legacy))
assert(not seriesUI.matches(lookism, seriesUI.legacy) and not seriesUI.matches(solo, "Lookism"))
assert(seriesUI.matches(lookism, "Lookism") and seriesUI.color("Lookism") == light and seriesUI.color(nil) == dark)
assert(source:find('"FrontLane" else "BackLane"', 1, true))
assert(not source:find('"Lantern"', 1, true) and not source:find('"Eave"', 1, true))
assert(source:find('bond.kind == "Series"', 1, true) and source:find('bond.kind ~= "Series"', 1, true))
local owned, equipped = false, false
local sent, selected, portraitId
local hero = { id = "char_0001", name = "Gun Park", series = "Lookism", rarity = "Mythic", faction = "Wudang" }
local build = luau.load(cardSource .. "\nreturn buildHeroCard", {
	debugName = "Heroines roster card",
	environment = {
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Vector2 = roblox.Vector2,
		Enum = roblox.Enum,
		CARD_SIZE = roblox.Vector2.new(148, 214),
		PORTRAIT_HEIGHT = 104,
		C = {
			RosterDark = dark,
			RosterPaper = light,
			PortraitLocked = lockedSurface,
			RosterBorder = dark,
			JadeButton = dark,
			Cinnabar = dark,
			Brass = dark,
		},
		TS = { HeroName = 16, Badge = 12, CardLine = 12, Small = 14, Heading = 22 },
		UITheme = { Webtoon = { Sizes = { Border = 1 } } },
		AwakenUI = {
			displayHero = function()
				return if equipped
					then {
						id = "char_0001_awakened",
						name = "Gun Park (Awakened)",
						series = "Lookism",
						faction = "Wudang",
						rarity = "Mythic",
					}
					else hero
			end,
		},
		HeroRoster = { Rarities = { Mythic = { label = "Mythic", color = light, unlockShards = 50 } } },
		SeriesUI = seriesUI,
		RosterPortraits = {
			create = function(id, surface, ink)
				portraitId = id
				return node(nil, { BackgroundColor3 = surface, TextColor3 = ink })
			end,
		},
		getHeroState = function()
			return if owned then { stars = 2 } else nil
		end,
		isInTeam = function()
			return equipped
		end,
		getActiveTeam = function()
			return { "other", hero.id }
		end,
		new = function(_, props, parent)
			return node(parent, props)
		end,
		frame = node,
		label = function(parent, content, props)
			props.Text = content
			return node(parent, props)
		end,
		pill = function(parent, content)
			return node(parent, { Text = content })
		end,
		starRow = function(parent)
			return node(parent, {})
		end,
		button = function(parent, content, _, _, _, click)
			return node(parent, { Text = content, Name = "TeamAction", click = click })
		end,
		fightLevel = function()
			return 3
		end,
		weaponOf = function()
			return "Fists"
		end,
		corner = function() end,
		stroke = function() end,
		rim = function() end,
		touch = function()
			return 44
		end,
		openDetail = function(id)
			selected = id
		end,
		send = function(action, value)
			sent = { action, value }
		end,
		Actions = { Deploy = "Deploy", RemoveSlot = "RemoveSlot" },
		snapshot = { shards = { char_0001 = 17 } },
	},
})()

local root = node(nil, {})
build(root, hero, 1)
local card = root.children[1]
local portrait = find(card, "Portrait")
assert(portraitId == hero.id and portrait.BackgroundColor3 == lockedSurface and portrait.TextColor3 == dark)
assert(find(portrait, "Locked").Text == "Locked · 17/50 shards")
assert(find(find(card, "NamePlate"), "HeroName").Text == "Gun Park")
assert(find(find(card, "NamePlate"), "Series").Text == "Lookism")
assert(#card.children == 2, "locked hero has a deploy button")
card.click()
assert(selected == hero.id)

owned = true
build(root, hero, 2)
local ownedCard = root.children[2]
assert(find(find(ownedCard, "Portrait"), "Owned").Text == "Owned")
find(ownedCard, "TeamAction").click()
assert(sent[1] == "Deploy" and sent[2] == hero.id)
equipped = true
build(root, hero, 3)
local activeCard = root.children[3]
assert(portraitId == "char_0001_awakened" and find(find(activeCard, "Portrait"), "InTeam").Text == "In team")
find(activeCard, "TeamAction").click()
assert(sent[1] == "RemoveSlot" and sent[2] == 2)
assert(source:match("render = function%b()%s+if not isOpen then%s+return"), "closed roster still rebuilds")

print("rosterheroinesui: series and Legacy filters, formation lanes, portraits and team actions OK")
