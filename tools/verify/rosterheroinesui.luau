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

local archiveRender =
	assert(source:match("(local function renderArchive%b().-)archiveSearchBox:GetPropertyChangedSignal"))
assert(archiveRender:match("archiveResultCount = 0"), "Archive rebuild must reset the visible card count")
assert(archiveRender:match("if visible then%s+archiveResultCount %+= 1"), "only rendered cards occupy Archive rows")
local archiveSearch =
	assert(source:match('(archiveSearchBox:GetPropertyChangedSignal%("Text"%).-)-- Rendering and open/close'))
assert(archiveSearch:match("renderArchive%b()%s+if Viewport.isPhone%b() then%s+resizePanel%b()"))

local archiveConstants = assert(source:match("(local ARCHIVE_COLUMNS =.-)local archiveFrame"))
local archiveHeight = assert(source:match("(local function archiveGridHeight%b().-)local function layoutPanel"))
local archiveLayout = assert(source:match("(%-%- Archive: on a phone.-)\n\tif stacked then\n\t\tlocal height"))
local function guiNodes(names: { string }): { [string]: any }
	local result = {}
	for _, name in names do
		result[name] = {}
	end
	return result
end
local archiveNodes = guiNodes({
	"archiveFrame",
	"archiveGrid",
	"archiveTrack",
	"chestButton",
	"meridianRow",
	"beastRow",
	"archiveFooter",
})
local archiveEnv = table.clone(archiveNodes)
archiveEnv.PHONE_WIDTH = 648
archiveEnv.UDim2 = roblox.UDim2
archiveEnv.Vector2 = roblox.Vector2
archiveEnv.Viewport = { TOUCH_MIN = 44 }
local measureArchive = luau.load(archiveConstants .. archiveHeight .. [[
	return function(resultCount, stacked)
		archiveResultCount = resultCount
]] .. archiveLayout .. "\nend", {
	debugName = "Heroines Archive layout",
	environment = archiveEnv,
})()

for _, fixture in { { count = 0, height = 0 }, { count = 1, height = 184 }, { count = 6, height = 378 } } do
	measureArchive(fixture.count, true)
	local frameHeight = archiveNodes.archiveFrame.Size.Y.Offset
	local previousBottom = archiveNodes.archiveGrid.Position.Y.Offset + archiveNodes.archiveGrid.Size.Y.Offset
	assert(archiveNodes.archiveGrid.Size.Y.Offset == fixture.height, "phone Archive height must follow visible results")
	for _, name in { "beastRow", "meridianRow", "archiveFooter" } do
		local item = archiveNodes[name]
		local top = item.Position.Y.Scale * frameHeight + item.Position.Y.Offset
		assert(
			top >= previousBottom and top + item.Size.Y.Offset <= frameHeight,
			name .. " overlaps the phone Archive layout"
		)
		previousBottom = top + item.Size.Y.Offset
	end
end
measureArchive(0, false)
local desktopHeight = archiveNodes.archiveGrid.Size.Y.Offset
measureArchive(6, false)
assert(
	desktopHeight == 268 and archiveNodes.archiveGrid.Size.Y.Offset == desktopHeight,
	"desktop Archive height is fixed"
)
assert(archiveNodes.archiveGrid.ScrollingEnabled and archiveNodes.archiveGrid.ScrollBarThickness == 6)

local viewRender = assert(source:match("(local renderedView = view.-)\nsetOpen = function"))
local viewEnv: any = guiNodes({ "titleLabel", "backButton", "lineupView", "detailView", "archiveView", "walletLabel" })
local phoneCanvas = { CanvasPosition = roblox.Vector2.new(0, 620) }
local desktopCanvas = { CanvasPosition = roblox.Vector2.new(0, 90) }
local hosted = true
viewEnv.Vector2 = roblox.Vector2
viewEnv.TITLES = { lineup = "Heroines", archive = "Archive", detail = "Hero Detail" }
viewEnv.walletText = function()
	return ""
end
viewEnv.renderLineup = function() end
viewEnv.renderArchive = function() end
viewEnv.renderDetail = function() end
viewEnv.renderBondsPopup = function() end
viewEnv.resizePanel = function() end
viewEnv.bondsOverlay = { Visible = false }
viewEnv.sheet = {
	hosted = function()
		return hosted
	end,
}
viewEnv.panel = {
	FindFirstAncestorWhichIsA = function(_, className: string)
		assert(className == "ScrollingFrame")
		return if hosted then phoneCanvas else desktopCanvas
	end,
}
local renderView = luau.load("local view, isOpen, render = 'lineup', true, nil\n" .. viewRender .. [[
	return function(nextView, open)
		view, isOpen = nextView, open
		render()
	end
]], { debugName = "Heroines view scroll", environment = viewEnv })()

renderView("archive", true)
assert(phoneCanvas.CanvasPosition == roblox.Vector2.zero, "entering Archive lands at its header")
phoneCanvas.CanvasPosition = roblox.Vector2.new(0, 185)
renderView("archive", true)
assert(phoneCanvas.CanvasPosition.Y == 185, "an Archive snapshot preserves scroll")
viewEnv.bondsOverlay.Visible = true
renderView("archive", true)
assert(phoneCanvas.CanvasPosition.Y == 185, "the Bonds overlay does not change the underlying view")
renderView("detail", true)
assert(phoneCanvas.CanvasPosition == roblox.Vector2.zero, "entering detail lands at the top")
phoneCanvas.CanvasPosition = roblox.Vector2.new(0, 81)
renderView("lineup", false)
assert(phoneCanvas.CanvasPosition.Y == 81, "a closed panel does not move the phone sheet")
renderView("lineup", true)
assert(phoneCanvas.CanvasPosition == roblox.Vector2.zero, "returning to the lineup lands at the top")
hosted = false
renderView("archive", true)
assert(desktopCanvas.CanvasPosition.Y == 90, "desktop view changes leave scroll unchanged")

local campaign = luau.load(fs.readFile("src/ReplicatedStorage/Shared/TowerCampaignConfig.luau"), {
	debugName = "Manhwa Worlds materials",
	environment = {
		script = { Parent = { Parent = { BattleConfig = {} } } },
		require = function()
			return {}
		end,
		Color3 = roblox.Color3,
	},
})()
local starSource = assert(source:match("(local function renderStarTab%b().-)local function renderAscendTab"))
local materialId = ""
local hasTrial = true
local isAwakened = false
local awakeningAction
local renderStarTab = luau.load(starSource .. "\nreturn renderStarTab", {
	debugName = "Heroines awakening source",
	environment = {
		UDim2 = roblox.UDim2,
		AwakenUI = {
			campaign = campaign,
			displayHero = function(target)
				return target
			end,
			isAwakened = function()
				return isAwakened
			end,
		},
		HeroRoster = {
			MAX_STARS = 5,
			getAwakening = function()
				return {
					evolved = { name = "Evolved hero", stars = 6, tier = "S+", active = { name = "Ability" } },
					materialId = materialId,
					materialCost = 3,
					shardCost = 30,
				}
			end,
			getStarUpCost = function()
				return nil, nil
			end,
			canAwaken = function()
				return hasTrial
			end,
			computeStats = function()
				return {}
			end,
		},
		fightLevel = function()
			return 1
		end,
		frame = node,
		label = function(parent, text, properties)
			properties.Text = text
			return node(parent, properties)
		end,
		button = function(parent, text, color, size, position, click)
			return node(parent, { Name = text, Color = color, Size = size, Position = position, click = click })
		end,
		C = { JadeDeep = dark, Crimson = light, LacquerSoft = lockedSurface },
		TS = { Caption = 15 },
		snapshot = { shards = { [hero.id] = 30 }, awakeningMaterials = {} },
		UITheme = {
			webtoonTextOn = function()
				return dark
			end,
		},
		send = function(action, heroId)
			awakeningAction = { action, heroId }
		end,
		Actions = { Awaken = "Awaken" },
	},
})()

for _, world in campaign.Worlds do
	materialId = world.awakeningMaterial.id
	local content = node(nil, {})
	renderStarTab(content, hero, { stars = 5 })
	local origin = find(content, "AwakeningMaterialSource")
	local awaken = find(content, "AWAKEN")
	assert(origin.Text == `Source · {world.name} Act 6`, "world Act 6 is the displayed material source")
	assert(
		origin.Position.Y.Offset > awaken.Position.Y.Offset + awaken.Size.Y.Offset,
		"source overlaps the Awakening control"
	)
	assert(origin.Position.Y.Offset + origin.Size.Y.Offset <= 172, "source exceeds the Star Up content")
end
local lockedContent = node(nil, {})
hasTrial = false
renderStarTab(lockedContent, hero, { stars = 5 })
find(lockedContent, "AwakeningMaterialSource")
assert(find(lockedContent, "AWAKEN").Color == lockedSurface, "source does not change the trial requirement")
find(lockedContent, "AWAKEN").click()
assert(awakeningAction[1] == "Awaken" and awakeningAction[2] == hero.id, "the Awakening request is unchanged")

local function containsText(content: any, expected: string): boolean
	for _, child in content.children do
		if child.Text == expected then
			return true
		end
	end
	return false
end

assert(containsText(lockedContent, "Requires Lookism Act 6 (Legend Trial) clear"), "trial copy is preserved")
local awaitingStars = node(nil, {})
hasTrial = true
renderStarTab(awaitingStars, hero, { stars = 4 })
assert(containsText(awaitingStars, "Requires 5★ before 6★ Awakening"), "star requirement remains visible")
find(awaitingStars, "AwakeningMaterialSource")

materialId = "legacy_material"
local genericContent = node(nil, {})
renderStarTab(genericContent, hero, { stars = 5 })
assert(not pcall(find, genericContent, "AwakeningMaterialSource"), "unmapped materials have no invented source")
assert(containsText(genericContent, "legacy_material: 0/3  ·  Shards: 30/30"), "legacy material quantity is preserved")

materialId = campaign.Worlds[1].awakeningMaterial.id
isAwakened = true
local awakenedContent = node(nil, {})
renderStarTab(awakenedContent, hero, { stars = 5 })
assert(not pcall(find, awakenedContent, "AwakeningMaterialSource"), "completed Awakenings do not need a source label")

print("rosterheroinesui: series filters, portraits, team actions, Archive sizing, view scroll and Awakening sources OK")
