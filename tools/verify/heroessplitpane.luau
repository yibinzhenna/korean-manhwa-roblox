--!strict

-- selene: allow(incorrect_standard_library_use)
local fs = require("@lune/fs")
-- selene: allow(incorrect_standard_library_use)
local luau = require("@lune/luau")
-- selene: allow(incorrect_standard_library_use)
local roblox = require("@lune/roblox")

local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
assert(luau.load(ui, { debugName = "HeroesLineupUI.client" }), "Heroes client must compile")

local function includes(source: string, fragments: { string })
	for _, fragment in fragments do
		assert(source:find(fragment, 1, true), `Missing Heroes split-pane contract: {fragment}`)
	end
end

local function between(start: string, stop: string, source: string?): string
	local body = source or ui
	local first = assert(body:find(start, 1, true), start)
	local last = assert(body:find(stop, first + #start, true), stop)
	return body:sub(first, last - 1)
end

includes(between('local panel = new("Frame", {', "local walletLabel"), {
	"Active = true",
	"WebtoonPanel.dress(panel, {",
	"borderThickness = 4",
	"borderColor = C.Ink",
	'name = "InnerBevel"',
	'name = "RibbonFold"',
	'name = "TitleRibbon"',
	'label(ribbon, "HEROES"',
})
includes(ui, {
	"chunky(closeButton, rgb(200, 46, 64))",
	"local closeButton = button(",
	'"X",',
	'closeButton.Name = "Close"',
	'phoneSheet:FindFirstChild("SheetClose")',
	'{ "TEAM", "GEAR", "AWAKEN", "ARCHIVE" }',
	'if tabName == "GEAR" then "Gear" else "Star Up"',
	"chunky(control, C.NavyRaised, name == tab)",
	"Enum.ScreenInsets.DeviceSafeInsets",
	"Viewport.onChanged(function()",
	"PhoneSheet.attach({",
	"UITheme.Webtoon",
})
includes(between("local SLOT_HEIGHT", "local function matchesSearch"), {
	'local equippedHeading = label(leftPanel, "EQUIPPED TEAM"',
	'local cpValue = label(leftPanel, "TEAM POWER  ·  CP 0"',
	'local teamTabs = frame(leftPanel, { Name = "TeamPresets"',
	'local map = frame(leftPanel, { Name = "FormationMap"',
	'Name = "FormationMap"',
	'"Front line", "Back line"',
	'PlaceholderText = "SEARCH FIGHTER..."',
	'Name = "SeriesDropdownButton"',
	'Name = "RosterFlow"',
	'Name = "TeamInspector"',
	"local teamInspector = frame(lineupView, {",
	"selectedHeroId = heroId",
	"TeamUI.scrollTo(body.Position.Y.Offset + teamInspector.Position.Y.Offset)",
})
local presetList = between("local TEAM_TAB_GAP", "local map")
includes(presetList, {
	'new("UIListLayout"',
	"Enum.FillDirection.Horizontal",
	"Padding = UDim.new(0, TEAM_TAB_GAP)",
	"SortOrder = Enum.SortOrder.LayoutOrder",
	"}, teamTabs)",
})
includes(between("local function renderLineup", "-- Bonds popup"), { "renderTeamTabs()", "renderSlots()" })
includes(between("local bondsButton = button", "chunky(bondsButton"), {
	'button(bondsButtonHolder, "Bonds", C.JadeButton, UDim2.fromScale(1, 1), UDim2.new()',
})
includes(between("local function renderSlots", "local function sortedHeroes"), {
	'if slot <= 2 then "FRONT" else "BACK"',
	"Rarities[hero.rarity].color",
	'SetAttribute("Selected", selected)',
	"selectedHeroId == heroId",
	"Lv.{state.level}",
	"RosterPortraits.create",
	"TeamUI.inspect(heroId)",
	'"✓ In team"',
	'Name = "TrainReady"',
	"starRow(plate",
})
includes(between("local function renderGrid", "-- Bonds popup"), {
	"TeamUI.role",
	"SeriesUI.matches(hero, seriesFilter)",
	'"RoleFilter"',
	'"SortRoster"',
	'"EQUIP BEST"',
	"TEAM {deployed}/{HeroRoster.TEAM_SIZE}",
	"Owned {ownedCount()} / {#roster}",
	"buildHeroCard(rosterFlow, hero, order, TeamUI.inspect, PreviewUI.bind, PreviewUI.commitHero)",
	"send(Actions.Auto)",
	"send(Actions.TrainTeam)",
	"send(Actions.RemoveAll)",
})
includes(between("function TeamUI.renderInspector", "function TeamUI.paneWidths"), {
	'SetAttribute("HeroId", id)',
	'Name = "RoleBadge"',
	'sprite.Name = "FighterSprite"',
	"Lv.{level} / Cap {cap}",
	'{ key = "HP", value = stats.HP }',
	'{ key = "ATK", value = stats.ATK }',
	'{ key = "PWR", value = HeroRoster.computeCP(stats) }',
	'Name = "UpgradeStars"',
	'"REMOVE" else "DEPLOY"',
	"PreviewUI.commitHero(hero.id)",
	'GoalUI.openDetail(hero.id, "Arts")',
	"PASSIVE",
	"SPECIAL",
	"AWAKENING",
	"MaterialProgress",
	"ShardProgress",
	"StarProgress",
	"HP & ATK",
	"LEVEL CAP",
	"sources.route(hero.id, progress)",
	"sources.requestWorld(route.source.worldId)",
	'farm.Name = "InspectorFarmLink"',
	'"AWAKEN",',
	'GoalUI.openDetail(hero.id, "Star Up")',
	'"LEVEL UP"',
	"send(Actions.Level, hero.id, 1)",
})
includes(ui, {
	"AwakeningFeedback.detectNewAwakening",
	"AwakeningSources.route(hero.id, progress)",
	"GoalTracker.onChanged",
	'Name = "PinnedGoalStrip"',
	"WebtoonPanel.isReducedMotion()",
	"actionRemote:FireServer(action, ...)",
	"LineupPreview.reconcile(PreviewUI.pending, nextSnapshot",
})
includes(between("function PreviewUI.commitHero", "local function setView"), {
	"table.find(getActiveTeam(), heroId)",
	"Actions.RemoveSlot else Actions.Deploy",
})
assert(
	not between("function PreviewUI.commit(", "local function setView"):find("snapshot =", 1, true),
	"Only server sync may replace the snapshot"
)
local _, cues = ui:gsub("AudioConfig%.cue%(", "")
local _, banners = ui:gsub("Milestone%.show%(", "")
assert(cues == 1 and banners == 2, "Awakening audio and banners require server confirmation")
includes(between("syncRemote.OnClientEvent:Connect", "actionRemote = HeroLineupRemotes.getRemote"), {
	"snapshot = nextSnapshot",
	"AudioConfig.cue",
	"Milestone.show(banner)",
})
for _, forbidden in
	{ "squad level", "rbxassetid://", "datastore", "marketplaceservice", "robux", "murim", "hanzi", "wuxia" }
do
	assert(not ui:lower():find(forbidden, 1, true), `Unexpected Heroes UI source: {forbidden}`)
end
for _, point in utf8.codes(ui) do
	assert(
		not (
				(point >= 0x2E80 and point <= 0x9FFF)
				or (point >= 0xAC00 and point <= 0xD7FF)
				or (point >= 0xF900 and point <= 0xFAFF)
				or (point >= 0x20000 and point <= 0x323AF)
			),
		`Unexpected CJK code point {point} in Heroes UI`
	)
end
for size in ui:gmatch("TextSize%s*=%s*(%d+)") do
	assert(tonumber(size) :: number >= 15, "Heroes text falls below the readable minimum")
end

local theme = luau.load(fs.readFile("src/ReplicatedStorage/Shared/UITheme.luau"), {
	environment = { Color3 = roblox.Color3, Font = roblox.Font, Enum = roblox.Enum },
})()

local function luminance(color: any): number
	local function linear(channel: number): number
		return if channel <= 0.04045 then channel / 12.92 else ((channel + 0.055) / 1.055) ^ 2.4
	end
	return 0.2126 * linear(color.R) + 0.7152 * linear(color.G) + 0.0722 * linear(color.B)
end

local function checkTitle(source: string)
	local ribbon, title = luau.load(
		between("local ribbon = WebtoonPanel.frame", "local walletLabel", source) .. "\nreturn ribbon, titleLabel",
		{
			environment = {
				UDim2 = roblox.UDim2,
				Vector2 = roblox.Vector2,
				Enum = roblox.Enum,
				UITheme = theme,
				TS = { ModalTitle = 28 },
				C = { Ink = theme.Webtoon.Chrome.InkOuter },
				darkSurface = "dark",
				WebtoonPanel = {
					frame = function()
						return {}
					end,
					chunkyFrame = function(target, options)
						target.BackgroundColor3 = options.fill
					end,
				},
				label = function(_, value, _, surface)
					return { Text = value, TextColor3 = theme.webtoonTextOn(surface) }
				end,
			},
		}
	)()
	assert(
		title.Text == "HEROES"
			and (luminance(title.TextColor3) + 0.05) / (luminance(ribbon.BackgroundColor3) + 0.05) >= 7,
		"Heroes title must reach 7:1 light-on-navy contrast"
	)
end

local function checkStarsAndActions(source: string)
	local slots = between("local function renderSlots", "local function sortedHeroes", source)
	local cards = between("local function buildHeroCard", "local function renderGrid", source)
	local inspector = between("function TeamUI.renderInspector", "function TeamUI.paneWidths", source)
	includes(slots, { "starRow(card, upgradeStars(state)", 'Name = "UpgradeStars"' })
	includes(cards, { "starRow(plate, upgradeStars(state)", 'Name = "UpgradeStars"', '"Level ready"' })
	includes(inspector, { "starRow(teamInspector, upgradeStars(state)", 'Name = "UpgradeStars"' })
	includes(source, { 'tool("TrainTeam", "LEVEL UP TEAM", C.Blue', "send(Actions.TrainTeam)" })
	local _, levelLabels = inspector:gsub('"LEVEL UP"', "")
	local _, levelSends = inspector:gsub("send%(Actions%.Level,", "")
	assert(levelLabels == 1 and levelSends == 1, "Inspector must offer one single-fighter Level Up action")
	assert(
		not inspector:find('"UPGRADE"', 1, true) and not slots:find('string.rep("★"', 1, true),
		"Duplicate level CTA or rarity-star display"
	)
	local getStars =
		luau.load(between("local function upgradeStars", "local function starRow", source) .. "\nreturn upgradeStars")()
	assert(
		getStars({ stars = 1 }) == 1 and getStars({ stars = 4 }) == 4 and getStars(nil) == 0,
		"Use confirmed upgrade stars, with zero lit for unowned heroes"
	)
end

local function checkGlowUp(source: string)
	local slots = between("local function renderSlots", "local openDetail", source)
	local cards = between("local function buildHeroCard", "local function sortedHeroes", source)
	local inspector = between("function TeamUI.renderInspector", "function TeamUI.paneWidths", source)
	local dropdown = between("function SeriesUI.openMenu", "-- The deployed team", source)
	includes(slots, {
		"TeamUI.rarityBackdrop(card, edge,",
		"TeamUI.portraitGlow(sprite, edge)",
		"WebtoonPanel.bindInteractiveJuice(card)",
	})
	includes(cards, {
		"TeamUI.rarityBackdrop(card, accent,",
		"TeamUI.portraitGlow(portrait, accent)",
		"if inspect then TeamUI.portraitHeight else PORTRAIT_HEIGHT",
		"WebtoonPanel.bindInteractiveJuice(card)",
	})
	includes(source, { 'new("UIGradient", {', 'Name = "RarityGradient"', 'Name = "SeriesDropdownMenu"' })
	assert(tonumber(source:match("TeamUI%.portraitHeight = (%d+)")) >= 126, "Enlarge the roster portrait")
	assert(tonumber(slots:match("sprite%.Size = UDim2%.new%(1, %-8, 0, (%d+)%)")) >= 78, "Enlarge slot art")
	includes(inspector, {
		'Name = "PedestalGlow"',
		"TeamUI.portraitGlow(sprite, accent)",
		"WebtoonPanel.bindInteractiveJuice(train)",
		"TeamUI.inspectorHeight = y + 2",
	})
	includes(dropdown, {
		"SeriesUI.trigger.Activated:Connect(SeriesUI.openMenu)",
		"SeriesUI.dismiss.Activated:Connect(function()\n\t\tSeriesUI.dismiss.Visible = false",
		'option("AllSeriesFilter", SeriesUI.all, "All")',
		'option("LegacyFilter", SeriesUI.legacy, SeriesUI.legacy)',
		"option(bond.id, bond.key, SeriesUI.labels[bond.key] or bond.key)",
		"local gap, hit = Viewport.GAP_MIN, Viewport.TOUCH_MIN",
		"option.Size = UDim2.fromOffset(cell, hit)",
		"SeriesUI.dismiss.Visible = false\n\t\t	if seriesFilter ~= value then",
		"seriesFilter = value",
		"renderGrid()",
	})
	includes(between("local function renderGrid", "function SeriesUI.refresh", source), {
		"SeriesUI.matches(hero, seriesFilter)",
	})
end

checkTitle(ui)
checkStarsAndActions(ui)
checkGlowUp(ui)
for _, mutation in
	{
		{ checkTitle, '}, "dark")\nlocal walletLabel', '}, "paper")\nlocal walletLabel' },
		{ checkStarsAndActions, "starRow(card, upgradeStars(state)", "starRow(card, hero.stars" },
		{ checkStarsAndActions, "starRow(teamInspector, upgradeStars(state)", "starRow(teamInspector, shown.stars" },
		{ checkStarsAndActions, '"DETAILS",', '"UPGRADE",' },
		{ checkStarsAndActions, '"DETAILS",', '"LEVEL UP",' },
		{ checkGlowUp, "TeamUI.rarityBackdrop(card, edge,", "TeamUI.rarityBackdrop(card, C.Navy," },
		{ checkGlowUp, "TeamUI.rarityBackdrop(card, accent,", "TeamUI.rarityBackdrop(card, C.Navy," },
		{ checkGlowUp, "TeamUI.portraitHeight = 132", "TeamUI.portraitHeight = 104" },
		{ checkGlowUp, "UDim2.new(1, -8, 0, 81)", "UDim2.new(1, -8, 0, 61)" },
		{ checkGlowUp, 'Name = "PedestalGlow"', 'Name = "Removed"' },
		{ checkGlowUp, "TeamUI.inspectorHeight = y + 2", "TeamUI.inspectorHeight = y + 100" },
		{ checkGlowUp, "option.Size = UDim2.fromOffset(cell, hit)", "option.Size = UDim2.fromOffset(cell, 34)" },
		{ checkGlowUp, "SeriesUI.matches(hero, seriesFilter)", "SeriesUI.matches(hero, SeriesUI.all)" },
		{ checkGlowUp, "SeriesUI.dismiss.Activated:Connect(function()", "SeriesUI.menu.InputEnded:Connect(function()" },
	}
do
	local first, last = assert(ui:find(mutation[2], 1, true))
	local mutant = ui:sub(1, first - 1) .. mutation[3] .. ui:sub(last + 1)
	assert(not pcall(mutation[1], mutant), `Heroes regression accepted: {mutation[3]}`)
end

-- Execute the production selection policy against confirmed roster snapshots.
local owned = { owned = true, deployed = true }
local selection = luau.load(
	"local TeamUI = {}\n"
		.. between("function TeamUI.defaultHero", "local function renderLineup")
		.. "\nreturn TeamUI.defaultHero",
	{
		debugName = "Heroes default selection",
		environment = {
			HeroRoster = {
				getHero = function(id)
					return owned[id]
				end,
			},
			getHeroState = function(id)
				return owned[id]
			end,
		},
	}
)()
local roster = { { id = "locked" }, { id = "owned" }, { id = "deployed" } }
assert(selection({ "", "deployed", "owned" }, roster) == "deployed", "Prefer the first confirmed deployed fighter")
assert(selection({}, roster) == "owned", "Prefer an owned fighter when the team is empty")
table.clear(owned)
assert(selection({ "missing", "" }, roster) == "locked", "Fall back to the first roster fighter")
assert(selection({}, {}) == nil, "An empty roster has no default fighter")

-- Execute the actual responsive layout with measured containers at the five target viewports.
local function node(): any
	return { Position = roblox.UDim2.new(), Size = roblox.UDim2.new() }
end

-- Exercise the production preset renderer, button styling, and remote dispatch.
local presetEnv: any = {
	UDim2 = roblox.UDim2,
	HeroRoster = {
		TEAM_COUNT = assert(tonumber(fs.readFile("src/ReplicatedStorage/HeroRoster.luau"):match("TEAM_COUNT = (%d+)"))),
	},
	Actions = { SetActiveTeam = "SetActiveTeam" },
	C = {
		NavyRaised = roblox.Color3.fromRGB(29, 44, 72),
		Gold = roblox.Color3.fromRGB(246, 200, 68),
		GoldShade = roblox.Color3.fromRGB(178, 132, 32),
		Ink = roblox.Color3.fromRGB(12, 13, 18),
		White = roblox.Color3.new(1, 1, 1),
	},
	TS = { Caption = 15, Button = 18 },
	teamTabs = {},
}
presetEnv.UITheme = {
	textOn = function(surface)
		assert(surface == "parchment", "The active preset uses the dark text color for light surfaces")
		return presetEnv.C.Ink
	end,
}
local calls = {}
presetEnv.actionRemote = {
	FireServer = function(_, action, index)
		table.insert(calls, { action, index })
	end,
}
local previewEvents = {}
presetEnv.PreviewUI = {
	clear = function()
		table.insert(previewEvents, "clear")
	end,
	update = function()
		table.insert(previewEvents, presetEnv.PreviewUI.switchingTo)
	end,
}
presetEnv.clear = table.clear
presetEnv.button = function(parent, text, _, size, position, onClick)
	assert(parent == presetEnv.teamTabs, "Preset must be parented to the header switcher")
	local tab = {
		Text = text,
		Size = size,
		Position = position,
		activate = onClick,
		FindFirstChild = function()
			return nil
		end,
	}
	table.insert(parent, tab)
	return tab
end
presetEnv.rim = function(tab, color, thickness)
	tab.OutlineColor = color
	tab.OutlineThickness = thickness
end
presetEnv.corner = function() end
presetEnv.frame = function(tab, props)
	tab.Bevel = props
	return props
end
local renderPresets, setSnapshot, getSnapshot = luau.load(
	"local snapshot\n"
		.. presetList:sub(1, assert(presetList:find("\nnew", 1, true)) - 1)
		.. "\n"
		.. between("local function send(", "local function getHeroState")
		.. between("local function chunky", "local function plaqueTab")
		.. between("local function renderTeamTabs", "local AwakenUI")
		.. "\nreturn renderTeamTabs, function(value) snapshot = value end, function() return snapshot end",
	{ debugName = "Heroes preset renderer", environment = presetEnv }
)()
local function checkPresets(active: number?)
	renderPresets()
	assert(#presetEnv.teamTabs == 4, "The header must show four team presets")
	for index, tab in presetEnv.teamTabs do
		assert(
			tab.Name == tostring(index) and tab.Text == tab.Name and tab.LayoutOrder == index,
			"Preset names and order must be 1 through 4"
		)
		local selected = index == active
		assert(
			tab.BackgroundColor3 == (if selected then presetEnv.C.Gold else presetEnv.C.NavyRaised),
			"Preset gold must follow the confirmed active team"
		)
		assert(
			tab.TextColor3 == (if selected then presetEnv.C.Ink else presetEnv.C.White) and tab.TextSize >= 15,
			"Preset text must stay readable"
		)
		assert(
			tab.OutlineThickness >= 3 and tab.OutlineColor == presetEnv.C.Ink and tab.Bevel.Name == "BottomBevel",
			"Presets need the chunky outline and bevel"
		)
	end
end
checkPresets(nil)
presetEnv.teamTabs[1].activate()
assert(#calls == 0 and #previewEvents == 0, "Ignore presets until a snapshot arrives")
local initialTeam = { "owned" }
local emptyTeam = {}
local teams = { {}, {}, initialTeam, emptyTeam }
local heroes = { owned = true }
setSnapshot({ activeTeam = 3, teams = teams, heroes = heroes })
checkPresets(3)
presetEnv.teamTabs[3].activate()
assert(#calls == 0 and #previewEvents == 0, "Clicking the active preset must do nothing")
presetEnv.teamTabs[4].activate()
assert(
	#calls == 1 and calls[1][1] == "SetActiveTeam" and calls[1][2] == 4,
	"Switch via SetActiveTeam with the clicked index"
)
assert(
	#previewEvents == 2 and previewEvents[1] == "clear" and previewEvents[2] == 4,
	"Preset switching must update the lineup preview"
)
assert(
	getSnapshot().activeTeam == 3 and initialTeam[1] == "owned" and #emptyTeam == 0,
	"Switch requests must leave confirmed teams intact"
)
checkPresets(3)
setSnapshot({ activeTeam = 4, teams = teams, heroes = heroes })
presetEnv.PreviewUI.switchingTo = nil
checkPresets(4)

local env: any = {
	UDim2 = roblox.UDim2,
	PHONE_WIDTH = 648,
	PANEL_SIZE = roblox.Vector2.new(1000, 730),
	SLOT_HEIGHT = assert(tonumber(ui:match("local SLOT_HEIGHT = (%d+)"))),
	SeriesUI = { trigger = node() },
	CARD_GAP = roblox.Vector2.new(6, 8),
	Viewport = { TOUCH_MIN = 44 },
	HeroRoster = presetEnv.HeroRoster,
	TEAM_TAB_GAP = assert(tonumber(presetList:match("local TEAM_TAB_GAP = (%d+)"))),
	PreviewUI = { height = 58, space = 66, lineupStrip = node() },
	TeamUI = {
		lanes = { node(), node() },
		rosterGrid = node(),
		roleFilter = node(),
		sortButton = node(),
		equipBest = node(),
		train = node(),
		removeAll = node(),
		inspectButton = node(),
		inspectorHeight = 586,
		rosterCount = 13,
		cardHeight = assert(tonumber(ui:match("TeamUI%.cardHeight = (%d+)"))),
	},
	slotHolders = { node(), node(), node(), node(), node() },
}
for _, name in
	{
		"leftPanel",
		"rightPanel",
		"teamInspector",
		"teamTabs",
		"equippedHeading",
		"cpValue",
		"bondsButtonHolder",
		"map",
		"searchStrip",
		"ownedLabel",
		"recruitButton",
		"rosterFlow",
	}
do
	env[name] = node()
end

local function disjoint(first: any, second: any)
	local ax, ay = first.Position.X.Offset, first.Position.Y.Offset
	local bx, by = second.Position.X.Offset, second.Position.Y.Offset
	assert(
		ax + first.Size.X.Offset <= bx
			or bx + second.Size.X.Offset <= ax
			or ay + first.Size.Y.Offset <= by
			or by + second.Size.Y.Offset <= ay,
		"Heroes header controls overlap"
	)
end

local measure = luau.load(
	between("function TeamUI.paneWidths", "local function archiveGridHeight") .. "\nreturn TeamUI.layout",
	{ debugName = "Heroes team layout", environment = env }
)()

local function contained(child: any, width: number, height: number, touchTarget: boolean?)
	local x, y = child.Position.X.Offset, child.Position.Y.Offset
	local w, h = child.Size.X.Offset, child.Size.Y.Offset
	assert(x >= 0 and y >= 0 and x + w <= width and y + h <= height, "Heroes child leaves its pane")
	if touchTarget then
		assert(w >= 44 and h >= 44, "Heroes control is smaller than the phone touch minimum")
	end
end

for _, fixture in
	{
		{ 390, 844 },
		{ 360, 780 },
		{ 320, 568 },
		{ 844, 390 },
		{ 1024, 768 },
	}
do
	local phone = math.min(fixture[1], fixture[2]) <= 500
	local portrait = phone and fixture[1] < fixture[2]
	local width = if portrait then fixture[1] - 16 elseif phone then 648 else 1000
	local height = measure(width, phone)
	for _, pane in { env.leftPanel, env.rightPanel, env.teamInspector } do
		contained(pane, width, height)
	end
	local board, rosterPane, inspector = env.leftPanel, env.rightPanel, env.teamInspector
	local rosterBottom = rosterPane.Position.Y.Offset + rosterPane.Size.Y.Offset
	assert(board.Position.Y.Offset + board.Size.Y.Offset < rosterPane.Position.Y.Offset, "Formation and roster overlap")
	if portrait then
		assert(
			rosterBottom < inspector.Position.Y.Offset and inspector.Size.X == rosterPane.Size.X,
			"Portrait inspector belongs below the roster"
		)
		assert(not env.rosterFlow.ScrollingEnabled, "The portrait sheet owns scrolling")
		assert(
			env.rosterFlow.Size.Y.Offset == env.rosterFlow.CanvasSize.Y.Offset,
			"All portrait rows must fit in the outer sheet"
		)
	else
		assert(
			rosterPane.Position.X.Offset + rosterPane.Size.X.Offset < inspector.Position.X.Offset,
			"The inspector overlaps the roster"
		)
		assert(
			env.rosterFlow.ScrollingEnabled and env.rosterFlow.Size.Y.Offset < env.rosterFlow.CanvasSize.Y.Offset,
			"The roster must scroll on wide screens"
		)
	end
	for _, tool in
		{
			env.searchStrip,
			env.TeamUI.roleFilter,
			env.TeamUI.sortButton,
			env.recruitButton,
			env.SeriesUI.trigger,
			env.TeamUI.equipBest,
			env.TeamUI.train,
			env.TeamUI.removeAll,
		}
	do
		contained(tool, rosterPane.Size.X.Offset, rosterPane.Size.Y.Offset, phone)
	end
	contained(env.bondsButtonHolder, board.Size.X.Offset, board.Size.Y.Offset, phone)
	local header = { env.equippedHeading, env.cpValue, env.teamTabs, env.bondsButtonHolder, env.map }
	for index, item in header do
		contained(item, board.Size.X.Offset, board.Size.Y.Offset)
		for other = 1, index - 1 do
			disjoint(item, header[other])
		end
	end
	local tabs, heading = env.teamTabs, env.equippedHeading
	assert(
		env.map.Position.Y.Offset < 38 + (if phone then 44 else 34) + 8,
		"The formation map should reclaim header space"
	)
	if fixture[1] <= 360 then
		assert(
			tabs.Position.X == heading.Position.X
				and heading.Position.Y.Offset + heading.Size.Y.Offset <= tabs.Position.Y.Offset,
			"The narrow header should wrap its presets below the heading"
		)
	else
		assert(
			tabs.Position.X.Offset == heading.Position.X.Offset + heading.Size.X.Offset + 6,
			"Presets must sit immediately beside the heading"
		)
		assert(
			tabs.Position.Y.Offset < heading.Position.Y.Offset + heading.Size.Y.Offset
				and heading.Position.Y.Offset < tabs.Position.Y.Offset + tabs.Size.Y.Offset,
			"Presets and heading must share the header row"
		)
	end
	local x = 0
	for _, tab in presetEnv.teamTabs do
		local tabWidth = tabs.Size.X.Offset
		local tabHeight = tabs.Size.Y.Offset
		local size = roblox.UDim2.fromOffset(
			tab.Size.X.Scale * tabWidth + tab.Size.X.Offset,
			tab.Size.Y.Scale * tabHeight + tab.Size.Y.Offset
		)
		local position = roblox.UDim2.fromOffset(x, 0)
		contained({ Size = size, Position = position }, tabWidth, tabHeight, phone)
		local button = {
			Size = size,
			Position = roblox.UDim2.fromOffset(tabs.Position.X.Offset + x, tabs.Position.Y.Offset),
		}
		for _, control in { heading, env.cpValue, env.bondsButtonHolder, env.map } do
			disjoint(button, control)
		end
		x += size.X.Offset + env.TEAM_TAB_GAP
	end
	for slot, item in env.slotHolders do
		local lane = env.TeamUI.lanes[if slot <= 2 then 1 else 2]
		contained(item, lane.Size.X.Offset, lane.Size.Y.Offset, phone)
	end
	disjoint(env.SeriesUI.trigger, env.rosterFlow)
end

print("Heroes split pane: framing, inspector, preset switching, selection, and five responsive layouts verified")
