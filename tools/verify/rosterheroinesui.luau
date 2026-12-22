--!strict

-- Run with lune run tools/verify/rosterheroinesui.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local source = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
luau.load(source, { debugName = "HeroesLineupUI.client" })

-- Run the actual card builder with a lightweight hierarchy and stubbed remote dispatch.
local cardSource = assert(source:match("(local function buildHeroCard%b().-)local function sortedHeroes"))
local trainSource = assert(source:match("(local function canTrain%b().-)local function starRow"))
local function node(parent: any?, props: { [string]: any }): any
	local instance: any = table.clone(props)
	instance.children = {}
	instance.Visible = props.Visible ~= false
	instance.GetChildren = function()
		return instance.children
	end
	instance.IsA = function(_, className)
		return instance.ClassName == className or className == "GuiObject"
	end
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
local owned, equipped = false, false
local sent, selected, portraitId
local level, won = 2, 19
local hero = { id = "char_0001", name = "Gun Park", series = "Lookism", rarity = "Mythic", faction = "Wudang" }
local build = luau.load(trainSource .. cardSource .. "\nreturn buildHeroCard", {
	debugName = "Heroines roster card",
	environment = {
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Vector2 = roblox.Vector2,
		Enum = roblox.Enum,
		CARD_SIZE = roblox.Vector2.new(148, 214),
		Narrow = { width = 0 },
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
		HeroRoster = {
			Rarities = { Mythic = { label = "Mythic", color = light, unlockShards = 50 } },
			getLevelCap = function()
				return 3
			end,
			getLevelCost = function(currentLevel)
				return currentLevel * 10
			end,
		},
		totalGold = function()
			return won
		end,
		SeriesUI = seriesUI,
		RosterPortraits = {
			create = function(id, surface, ink)
				portraitId = id
				return node(nil, { BackgroundColor3 = surface, ZIndex = ink })
			end,
		},
		getHeroState = function()
			return if owned then { stars = 2, level = level, ascension = 0 } else nil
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
assert(portraitId == hero.id and portrait.BackgroundColor3 == lockedSurface and portrait.ZIndex == 2)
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
assert(not find(find(ownedCard, "Portrait"), "TrainReady").Visible, "one Won short")
find(ownedCard, "DeployToTeam").click()
assert(sent[1] == "Deploy" and sent[2] == hero.id)
equipped = true
won = 20
build(root, hero, 3)
local activeCard = root.children[3]
assert(portraitId == "char_0001_awakened" and find(find(activeCard, "Portrait"), "InTeam").Text == "In team")
assert(find(find(activeCard, "Portrait"), "TrainReady").Visible, "exact cost at the real level")
find(activeCard, "RemoveFromTeam").click()
level, won = 3, 1000
build(root, hero, 4)
assert(not find(find(root.children[4], "Portrait"), "TrainReady").Visible, "at the cap")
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
local archiveHeight = assert(source:match("(local function archiveGridHeight%b().-)-- Keep the wide layout"))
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
archiveEnv.Narrow = { width = 0 }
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

local viewRender = assert(source:match("(local renderedView = view.-)\nfunction RecruitFocus.apply"))
local viewEnv: any = guiNodes({ "titleLabel", "backButton", "lineupView", "detailView", "archiveView", "walletLabel" })
local phoneCanvas = { CanvasPosition = roblox.Vector2.new(0, 620) }
local desktopCanvas = { CanvasPosition = roblox.Vector2.new(0, 90) }
local hosted = true
viewEnv.Vector2 = roblox.Vector2
viewEnv.Narrow = {
	width = 0,
	room = function()
		return nil
	end,
}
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

do
	local first = assert(string.find(source, "function RecruitFocus.apply()", 1, true))
	local last = assert(string.find(source, "setOpen = function", first, true))
	local focus = { attribute = "OnboardingRecruitFocus", pending = nil }
	local attributes = { OnboardingRecruitFocus = "char_0010" }
	local owned, detailId = false, nil
	local env = {
		RecruitFocus = focus,
		isOpen = true,
		playerGui = {
			GetAttribute = function(_, name)
				return attributes[name]
			end,
			SetAttribute = function(_, name, value)
				attributes[name] = value
			end,
		},
		getHeroState = function()
			return owned
		end,
		HeroRoster = {
			getHero = function(heroId)
				return heroId == "char_0010"
			end,
		},
		openDetail = function(heroId)
			focus.pending = nil
			detailId = heroId
		end,
	}
	luau.load(string.sub(source, first, last - 1), { environment = env })()
	assert(not focus.read() and detailId == nil, "result does not outrun the server-owned roster")
	assert(attributes.OnboardingRecruitFocus == nil and focus.pending == "char_0010")
	owned = true
	assert(focus.apply() and detailId == "char_0010" and focus.pending == nil)
	attributes.OnboardingRecruitFocus = "unknown"
	assert(not focus.read() and focus.pending == nil, "unknown hero focus is ignored")
end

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
			properties.ClassName = "TextLabel"
			return node(parent, properties)
		end,
		button = function(parent, text, color, size, position, click)
			return node(parent, {
				Name = text,
				Text = text,
				ClassName = "TextButton",
				Color = color,
				Size = size,
				Position = position,
				click = click,
			})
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

-- Exercise the production Detail builder and panel measurement together at the
-- widths that previously exposed 0, 30, and 18 pixels of its Deploy button.
local narrowSource = assert(source:match("(local PHONE_WIDTH =.-)local FADE"))
local narrowLayout = assert(source:match("(function Narrow.layout%b().-)local function layoutPanel"))
local archiveFooterSource =
	assert(source:match("(function Narrow.archiveRewardBounds%b().-)local function renderArchive"))
local compactDetailSource = assert(source:match("(function Narrow.stackDetail%b().-)-- View 3: Archive"))
local activeBondsSource = assert(source:match("(local function renderActiveBonds%b().-)local AwakenUI"))
local popupBondsSource = assert(source:match("(local function renderBondsPopup%b().-)local bondsButton"))
local controls = guiNodes({
	"panel",
	"walletLabel",
	"backButton",
	"titleLabel",
	"toast",
	"leftPanel",
	"teamTabs",
	"map",
	"cpRow",
	"cpBox",
	"bondsBox",
	"bondPills",
	"rightPanel",
	"searchStrip",
	"ownedPill",
	"archiveButton",
	"recruitButton",
	"seriesGrid",
	"seriesFilters",
	"rosterFlow",
	"archiveCounter",
	"archiveSearchBox",
	"beastLabel",
	"beastSwapButton",
	"beastFeedButton",
	"meridianLabel",
	"meridianButton",
	"bondsModal",
	"bondsClose",
})
for name, value in archiveNodes do
	controls[name] = value
end
local detail = node(nil, {})
detail.FindFirstChild = find
detail.SetAttribute = function(self, name, value)
	self[name] = value
end
controls.detailView = detail
controls.bondsList = node(nil, {})
controls.bondPills = node(nil, {})
controls.archiveFooter = node(nil, {})
local setup = table.clone(controls) :: any
setup.UDim2, setup.Vector2, setup.Enum = roblox.UDim2, roblox.Vector2, roblox.Enum
setup.Viewport = {
	TOUCH_MIN = 44,
	isPhone = function()
		return true
	end,
}
setup.PhoneSheet = {
	room = function()
		return roblox.Vector2.new(setup.safeWidth - 16, 500)
	end,
}
setup.SECTION_GAP, setup.PHONE_TAB_LIFT, setup.HEADER_HEIGHT = 12, 10, 52
setup.MAP_SIZE, setup.CARD_SIZE, setup.CARD_GAP =
	roblox.Vector2.new(476, 290), roblox.Vector2.new(148, 214), roblox.Vector2.new(6, 8)
setup.BondConfig = { SeriesBonds = table.create(7) }
for i = 1, 7 do
	setup.BondConfig.SeriesBonds[i] = { key = "Series " .. tostring(i), color = dark }
end
local bondFixture = {
	{ id = "series_solo_leveling", name = "Solo Leveling", kind = "Series", tierCount = 2, bonus = {}, color = dark },
	{ id = "series_the_boxer", name = "The Boxer", kind = "Series", tierCount = 2, bonus = {}, color = dark },
	{ id = "rift_alliance", name = "Rift Alliance", kind = "Alliance", tierCount = 3, bonus = {}, color = dark },
	{ id = "swift_pursuit", name = "Swift Pursuit", kind = "Trait", tierCount = 3, bonus = {}, color = dark },
}
local allianceTiers = { { count = 3, bonus = { DEF = 0.10 } }, { count = 5, bonus = { ATK = 0.12, DEF = 0.10 } } }
setup.BondConfig.evaluate = function()
	return bondFixture
end
setup.BondConfig.getProgress = function()
	local progress = {}
	for _, bond in bondFixture do
		local tiers = if bond.kind == "Alliance" then allianceTiers else { { count = 2, bonus = {} } }
		table.insert(progress, {
			bond = { id = bond.id, name = bond.name, color = bond.color, kind = bond.kind, tiers = tiers },
			count = bond.tierCount,
			activeTier = tiers[1],
		})
	end
	return progress
end
setup.BondConfig.describeBonus = function(bonus)
	return if bonus.ATK then "+12% ATK, +10% DEF" elseif bonus.DEF then "+10% DEF" else "+5% ATK"
end
setup.BondConfig.CAMPAIGN_STARTING_ENERGY = 15
setup.getActiveTeam = function()
	return { "char_0100", "char_0101", "char_0600", "char_0601", "char_0201" }
end
setup.FormationConfig = { Formations = {} }
setup.renderFormations, setup.inkRule = function() end, function() end
setup.SeriesUI = seriesUI
setup.CollectionConfig = {
	describe = function()
		return "+1.5% ATK/HP/DEF from 15 heroes."
	end,
}
setup.slotHolders = table.create(0)
for i = 1, 5 do
	setup.slotHolders[i] = { Size = roblox.UDim2.fromOffset(112, 124) }
end
setup.C = { Lacquer = dark, LacquerSoft = dark, JadeButton = dark, Crimson = dark, Tan = light, TanDeep = dark }
setup.TS = { Body = 16 }
setup.clear = function(parent)
	table.clear(parent.children)
end
setup.frame = node
setup.label = function(parent, caption, props)
	props.Text, props.ClassName = caption, "TextLabel"
	return node(parent, props)
end
setup.button = function(parent, caption, _, size, position, click)
	return node(parent, {
		Name = caption,
		Text = caption,
		ClassName = "TextButton",
		TextSize = 16,
		Size = size,
		Position = position,
		click = click,
	})
end
setup.pill = function(parent)
	return node(parent, {})
end
setup.plaqueTab = function(parent, name, _, size, click)
	return setup.button(parent, name, dark, size, nil, click)
end
setup.corner, setup.stroke = function() end, function() end
setup.render = function() end
setup.touch = function()
	return 44
end
setup.HeroRoster = {
	Rarities = { Mythic = { label = "Mythic", color = light } },
	Styles = { Boxer = { name = "Boxer" } },
	STAT_ORDER = { "ATK", "DEF", "HP", "SPD" },
	getHero = function()
		return hero
	end,
	getLevelCap = function()
		return 100
	end,
	computeStats = function()
		return { ATK = 10, DEF = 10, HP = 10, SPD = 10 }
	end,
	computeCP = function()
		return 90
	end,
}
setup.AwakenUI = {
	displayHero = function()
		return {
			id = hero.id,
			series = "Lookism",
			name = "Gun Park (Awakened)",
			rarity = "Mythic",
			roles = "Fighter / Bruiser",
			style = "Boxer",
		}
	end,
	isAwakened = function()
		return false
	end,
}
setup.getHeroState = function()
	return { stars = 5 }
end
setup.isInTeam = function()
	return false
end
setup.getActiveTeam = function()
	return {}
end
setup.fightLevel = function()
	return 50
end
setup.formatNumber = tostring
setup.Actions = { Deploy = "Deploy" }
setup.send = function(action, value)
	sent = { action, value }
end
setup.selectedHeroId = hero.id
setup.detailTab = "Star Up"
setup.DETAIL_TABS = { "Upgrade", "Gear", "Star Up", "Ascend", "Arts" }
setup.renderStarTab = renderStarTab
setup.buildStage = function(parent, _, _, _, width)
	node(parent, { Name = "Stage", Size = roblox.UDim2.fromOffset(width or 330, 396) })
end
setup.statBox = function() end
setup.skillMedallions = function()
	return 676
end
setup.renderAscendPanel = function() end
setup.rosterFlowHeight = function()
	return 214
end
local measureNarrow = luau.load(
	narrowSource
		.. archiveConstants
		.. archiveHeight
		.. narrowLayout
		.. compactDetailSource
		.. archiveFooterSource
		.. activeBondsSource
		.. popupBondsSource
		.. [[
	for _, name in { "bondTitle", "bondRule", "bondGrid", "rosterGrid", "archiveTitle", "bondsHeading" } do
		Narrow[name] = {}
	end
	for i = 1, 3 do
		Narrow.controls[i] = {}
	end
	return function(nextView, results)
		view = nextView
		Narrow.width = Narrow.room() or 0
		if view == "archive" then
			clear(archiveFooter)
			Narrow.renderArchiveFooter(15, {}, { owned = 16, gold = 25000, gems = 500, shards = 50 })
		end
		if Narrow.width == 0 then
			Narrow.restore()
			return nil
		end
		Narrow.bonds = view == "bonds"
		archiveResultCount = results
		if view == "detail" then
			renderDetail()
		elseif view == "lineup" then
			renderActiveBonds()
		elseif view == "bonds" then
			renderBondsPopup()
		end
		return Narrow.layout(Narrow.width), Narrow
	end
]],
	{ debugName = "Heroines narrow layout", environment = setup }
)()

local function insideX(item: any, width: number, touch: boolean?): number
	local x = item.Position.X.Scale * width + item.Position.X.Offset
	local w = item.Size.X.Scale * width + item.Size.X.Offset
	assert(x >= 0 and x + w <= width + 0.01, `item exceeds row width {width}: {x}..{x + w}`)
	if touch then
		assert(w >= 44 and item.Size.Y.Offset >= 44, "control is below the touch minimum")
	end
	return w
end

isAwakened = false
for _, fixture in { { 320, 0 }, { 390, 30 }, { 366, 18 } } do
	local safeWidth, oldExposed = fixture[1], fixture[2]
	local oldLeft = (safeWidth - 648) / 2 + (648 - 630) / 2 + 480
	assert(math.clamp(safeWidth - oldLeft, 0, 150) == oldExposed)
	setup.safeWidth = safeWidth
	local size, narrow = measureNarrow("lineup", 0)
	assert(size.X == safeWidth - 16)
	local formationWidth = insideX(controls.leftPanel, size.X)
	local rosterWidth = insideX(controls.rightPanel, size.X)
	local allianceBadge = find(controls.bondPills, "rift_alliance")
	assert(#controls.bondPills.children == 3 and allianceBadge.LayoutOrder == 3)
	local bondGrid, bondPills = narrow.bondGrid, controls.bondPills
	local bondHeight = bondGrid.CellSize.Y.Offset * 3 + 2 * 6
	assert(bondHeight <= bondPills.Size.Y.Offset, "all three active series/alliance badges fit")
	assert(bondPills.Position.Y.Offset + bondHeight <= controls.bondsBox.Size.Y.Offset)
	assert(
		controls.leftPanel.Position.Y.Offset + controls.leftPanel.Size.Y.Offset < controls.rightPanel.Position.Y.Offset
	)
	assert(narrow.rosterGrid.CellSize.X.Offset * 2 + setup.CARD_GAP.X <= rosterWidth - 16)
	for _, item in narrow.controls do
		insideX(item, formationWidth, true)
	end
	for _, name in { "searchStrip", "ownedPill", "archiveButton", "recruitButton" } do
		insideX(controls[name], rosterWidth, true)
	end

	size = measureNarrow("detail", 0)
	assert(detail.HeroId == hero.id, "the guide can identify the selected recruit")
	local info = find(detail, "Info")
	local infoWidth = insideX(info, size.X)
	local deploy = find(info, "Deploy")
	assert(insideX(deploy, infoWidth, true) == infoWidth)
	deploy.click()
	assert(sent[1] == "Deploy" and sent[2] == hero.id)
	local starContent
	for _, child in info.children do
		if pcall(find, child, "AWAKEN") then
			starContent = child
			break
		end
	end
	assert(starContent)
	local awaken = find(starContent, "AWAKEN")
	insideX(awaken, insideX(starContent, infoWidth), true)
	awaken.click()
	assert(awakeningAction[1] == "Awaken" and awakeningAction[2] == hero.id)
	local origin = find(starContent, "AwakeningMaterialSource")
	insideX(origin, starContent.Size.X.Offset)
	assert(origin.Position.Y.Offset > awaken.Position.Y.Offset + awaken.Size.Y.Offset)
	assert(info.Position.Y.Offset + info.Size.Y.Offset < size.Y - setup.HEADER_HEIGHT)

	size = measureNarrow("archive", 6)
	local archiveWidth = insideX(controls.archiveFrame, size.X) - 16
	local gridWidth = insideX(controls.archiveGrid, archiveWidth)
	local expectedCols = math.floor((gridWidth + 7) / 115)
	assert(controls.archiveGrid.Size.Y.Offset == math.ceil(6 / expectedCols) * 194 - 10)
	assert(not controls.archiveGrid.Active and not controls.archiveGrid.ScrollingEnabled)
	insideX(controls.archiveSearchBox, archiveWidth, true)
	insideX(controls.chestButton, archiveWidth, true)
	local beastWidth = insideX(controls.beastRow, archiveWidth)
	insideX(controls.beastSwapButton, beastWidth, true)
	insideX(controls.beastFeedButton, beastWidth, true)
	insideX(controls.meridianButton, insideX(controls.meridianRow, archiveWidth), true)
	local footer = controls.archiveFooter
	local footerWidth = insideX(footer, archiveWidth)
	assert(
		footer.Position.Y.Offset + footer.Size.Y.Offset <= controls.archiveFrame.Size.Y.Offset - 16,
		"compact footer exceeds the scrollable Archive"
	)
	local reward = find(footer, "ArchiveRewardSummary")
	local chips = 0
	for _, chip in footer.children do
		if chip ~= reward then
			chips += 1
			insideX(chip, footerWidth)
			assert(
				chip.Position.Y.Offset + chip.Size.Y.Offset < reward.Position.Y.Offset,
				"reward overlaps a series chip"
			)
		end
	end
	assert(chips == 8 and reward.TextWrapped)
	assert(string.find(reward.Text, "Next chest at 16", 1, true))
	assert(insideX(reward, footerWidth) == footerWidth)
	assert(reward.Size.Y.Offset >= 80, "compact reward needs room for the wrapped summary")
	assert(reward.Position.Y.Offset + reward.Size.Y.Offset <= footer.Size.Y.Offset, "footer clips its reward")

	size = measureNarrow("bonds", 0)
	insideX(controls.bondsClose, insideX(controls.bondsModal, size.X), true)
	assert(not controls.bondsList.ScrollingEnabled)
	local allianceRow = find(controls.bondsList, "rift_alliance")
	assert(not pcall(find, controls.bondsList, "swift_pursuit"), "Bonds popup stays focused on series")
	local copy = {}
	for _, child in allianceRow.children do
		if child.Text then
			copy[child.Text] = true
		end
	end
	assert(copy["3 / 5 different series"] and copy["(3) +10% DEF"] and copy["(5) +12% ATK, +10% DEF"])
	assert(find(controls.bondsList, "CampaignSeriesPerk").Text:find("+15 Energy", 1, true))
end
setup.safeWidth = 750
assert(measureNarrow("archive", 0) == nil, "844-wide landscape keeps the original 648px panel")
local wideFooter = controls.archiveFooter
local wideReward = find(wideFooter, "ArchiveRewardSummary")
assert(wideReward.Position == roblox.UDim2.fromOffset(0, 96) and wideReward.Size == roblox.UDim2.new(1, 0, 0, 46))
assert(wideFooter.children[8].Position == roblox.UDim2.fromOffset(435, 49))
assert(wideFooter.children[8].Size == roblox.UDim2.fromOffset(138, 36))
setup.Viewport.isPhone = function()
	return false
end
measureNarrow("archive", 0)
local desktopReward = find(wideFooter, "ArchiveRewardSummary")
assert(desktopReward.Position == roblox.UDim2.fromOffset(594, 4))
assert(desktopReward.Size == roblox.UDim2.new(1, -594, 1, -8))

print(
	"rosterheroinesui: series filters, portraits, team actions, narrow panel bounds, Archive sizing, view scroll and Awakening OK"
)
