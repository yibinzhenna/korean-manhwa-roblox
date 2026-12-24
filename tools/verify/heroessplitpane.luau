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

local function between(start: string, stop: string): string
	local first = assert(ui:find(start, 1, true), start)
	local last = assert(ui:find(stop, first + #start, true), stop)
	return ui:sub(first, last - 1)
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
	'"EQUIPPED TEAM"',
	'"TEAM POWER  ·  CP 0"',
	'Name = "FormationMap"',
	'"Front line", "Back line"',
	'PlaceholderText = "SEARCH FIGHTER..."',
	'Name = "SeriesFilters"',
	'Name = "RosterFlow"',
	'Name = "TeamInspector"',
	"local teamInspector = frame(lineupView, {",
	"selectedHeroId = heroId",
	"TeamUI.scrollTo(body.Position.Y.Offset + teamInspector.Position.Y.Offset)",
})
includes(between("local function renderSlots", "local function sortedHeroes"), {
	'if slot <= 2 then "FRONT" else "BACK"',
	"Rarities[hero.rarity].color",
	'SetAttribute("Selected", selected)',
	"selectedHeroId == heroId",
	"Lv.{state.level}",
	"RosterPortraits.create",
	"TeamUI.inspect(heroId)",
	'Name = "DeployedCheck"',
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
	'"RarityStars"',
	'"REMOVE" else "DEPLOY"',
	"PreviewUI.commitHero(hero.id)",
	'GoalUI.openDetail(hero.id, "Upgrade")',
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
local env: any = {
	UDim2 = roblox.UDim2,
	PHONE_WIDTH = 648,
	PANEL_SIZE = roblox.Vector2.new(1000, 730),
	SLOT_HEIGHT = 148,
	CARD_SIZE = roblox.Vector2.new(148, 200),
	CARD_GAP = roblox.Vector2.new(6, 8),
	BondConfig = { SeriesBonds = table.create(7, true) },
	Viewport = { TOUCH_MIN = 44 },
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
	},
	slotHolders = { node(), node(), node(), node(), node() },
}
for _, name in
	{
		"leftPanel",
		"rightPanel",
		"teamInspector",
		"teamTabs",
		"bondsButtonHolder",
		"map",
		"searchStrip",
		"seriesGrid",
		"seriesFilters",
		"ownedLabel",
		"recruitButton",
		"rosterFlow",
	}
do
	env[name] = node()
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
			env.TeamUI.equipBest,
			env.TeamUI.train,
			env.TeamUI.removeAll,
		}
	do
		contained(tool, rosterPane.Size.X.Offset, rosterPane.Size.Y.Offset, phone)
	end
	contained(env.bondsButtonHolder, board.Size.X.Offset, board.Size.Y.Offset, phone)
	if phone then
		assert(env.teamTabs.Size.X.Offset / 4 - 5 >= 44, "Team presets need 44px tap targets")
	end
	for slot, item in env.slotHolders do
		local lane = env.TeamUI.lanes[if slot <= 2 then 1 else 2]
		contained(item, lane.Size.X.Offset, lane.Size.Y.Offset, phone)
	end
	assert(env.seriesGrid.CellSize.Y.Offset >= (if phone then 44 else 34), "Series filters do not meet the row height")
end

print("Heroes split pane: framing, inspector, remote dispatch, selection, and five responsive layouts verified")
