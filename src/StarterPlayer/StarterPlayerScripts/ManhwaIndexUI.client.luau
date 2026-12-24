--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HeroLineupRemotes = require(ReplicatedStorage.HeroLineupRemotes)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local RosterPortraits = require(ReplicatedStorage.Shared.RosterPortraits)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Hero = HeroRoster.Hero
type World = TowerCampaignConfig.World
type Snapshot = HeroLineupRemotes.Snapshot

local PANEL_NAME = "ManhwaIndex"
local MARGIN, GAP = 12, 8
local HEADER, TAB_HEIGHT = 64, 50
local RAIL_WIDTH, RAIL_BUTTON_HEIGHT, RAIL_GAP = 218, 58, 12
local MIN_CARD_WIDTH = 120
local theme = UITheme.Webtoon
local colors = theme.Colors
local Chrome = theme.Chrome
local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

local heroesBySeries: { [string]: { Hero } } = {}
for _, world in TowerCampaignConfig.Worlds do
	heroesBySeries[world.name] = {}
end
for _, hero in HeroRoster.LaunchHeroes do
	local series = hero.series
	local group = if series then heroesBySeries[series] else nil
	if group then
		table.insert(group, hero)
	end
end

local function make(className: string, parent: Instance, properties: { [string]: any }): any
	local object = Instance.new(className) :: any
	for key, value in properties do
		object[key] = value
	end
	object.Parent = parent
	return object
end

local function label(
	parent: Instance,
	name: string,
	text: string,
	textSize: number,
	font: Font,
	color: Color3,
	size: UDim2,
	position: UDim2
): TextLabel
	return make("TextLabel", parent, {
		Name = name,
		Text = text,
		TextSize = textSize,
		TextColor3 = color,
		FontFace = font,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		BackgroundTransparency = 1,
		Size = size,
		Position = position,
	})
end

local gui: ScreenGui = make("ScreenGui", playerGui, {
	Name = PANEL_NAME,
	Enabled = false,
	ResetOnSpawn = false,
	ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
	DisplayOrder = 12,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})
local opener = MurimFrame.dockButton(gui, playerGui, PANEL_NAME, "", "Index")
local backdrop = PanelRouter.backdrop(gui)
local panel: Frame = make("Frame", gui, {
	Name = "IndexPanel",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Active = true,
})
panel.ClipsDescendants = false
WebtoonPanel.chunkyFrame(panel, { fill = Chrome.NavyPanel, bevel = Chrome.GoldBevel })
local title = label(
	panel,
	"Title",
	"Manhwa Index",
	23,
	theme.Faces.Heading,
	Chrome.InkOuter,
	UDim2.fromOffset(260, Chrome.RibbonHeight),
	UDim2.fromOffset(MARGIN, 0)
)
title.TextXAlignment = Enum.TextXAlignment.Center
title.ZIndex = panel.ZIndex + 2
WebtoonPanel.chunkyFrame(title, { fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel })
local close: TextButton = make("TextButton", panel, {
	Name = "Close",
	Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN),
	Position = UDim2.new(1, -Viewport.TOUCH_MIN - MARGIN, 0, (HEADER - Viewport.TOUCH_MIN) / 2),
})
WebtoonPanel.chunkyButton(close, {
	tone = "Crimson",
	text = UITheme.Glyphs.Close,
	textSize = 22,
	bevel = Chrome.CloseRedHighlight,
	minTouch = false,
})
close.BackgroundColor3 = Chrome.CloseRed
InfoTip.attachBeside(close, "ManhwaIndex")

local function scroller(parent: Instance, name: string): ScrollingFrame
	return make("ScrollingFrame", parent, {
		Name = name,
		Active = true,
		CanvasSize = UDim2.new(),
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 5,
		ScrollBarImageColor3 = colors.SystemCyan,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	})
end

local seriesRail = scroller(panel, "Series")
local railLayout: UIListLayout = make("UIListLayout", seriesRail, {
	SortOrder = Enum.SortOrder.LayoutOrder,
	Padding = UDim.new(0, GAP),
})
local section: Frame = make("Frame", panel, {
	Name = "Collection",
	BackgroundTransparency = 1,
})
local accent: Frame = make("Frame", section, {
	Name = "SeriesAccent",
	Size = UDim2.fromOffset(3, 48),
	BorderSizePixel = 0,
})
local worldTitle = label(
	section,
	"SeriesTitle",
	"",
	22,
	theme.Faces.Heading,
	colors.TextLight,
	UDim2.new(1, -16, 0, 48),
	UDim2.fromOffset(MARGIN, 0)
)
local counter = label(
	section,
	"CollectionCount",
	"",
	15,
	theme.Faces.Caption,
	colors.TextLightMuted,
	UDim2.new(1, -16, 0, 22),
	UDim2.fromOffset(MARGIN, 48)
)
local cards = scroller(section, "Heroes")
cards.Position = UDim2.fromOffset(0, 76)
cards.Size = UDim2.new(1, 0, 1, -76)
local grid: UIGridLayout = make("UIGridLayout", cards, {
	SortOrder = Enum.SortOrder.LayoutOrder,
	CellPadding = UDim2.fromOffset(GAP, GAP),
})

local selected: World = TowerCampaignConfig.Worlds[1]
local snapshot: Snapshot? = nil
local actionRemote: RemoteEvent? = nil
local groups: { [string]: TextButton } = {}
local cardsById: { [string]: { label: TextLabel, portrait: Frame } } = {}
local columns, cardHeight = 1, 206

local function updateCanvas()
	local rows = math.ceil(#heroesBySeries[selected.name] / columns)
	cards.CanvasSize = UDim2.fromOffset(0, math.max(0, rows * (cardHeight + GAP) - GAP + 2))
end

local function updateCollection()
	local heroes = heroesBySeries[selected.name]
	local state = snapshot
	local ownedCount = 0
	for _, hero in heroes do
		local card = cardsById[hero.id]
		if card then
			local owned = if state then state.heroes[hero.id] else nil
			local shards = if state then state.shards[hero.id] or 0 else 0
			card.label.Visible = state ~= nil
			if owned then
				ownedCount += 1
				card.label.Text = `Owned · Lv. {owned.level}`
				card.label.TextColor3 = colors.SystemCyan
			elseif state and shards > 0 then
				card.label.Text = `{shards}/{HeroRoster.Rarities[hero.rarity].unlockShards} shards`
				card.label.TextColor3 = colors.TextLightMuted
			else
				card.label.Text = "Not owned"
				card.label.TextColor3 = colors.TextLightMuted
			end
		end
	end
	counter.Text = if state then `{ownedCount} of {#heroes} owned` else `{#heroes} fighters`
end

local function renderSeries(world: World)
	selected = world
	worldTitle.Text = world.name
	accent.BackgroundColor3 = world.accent
	panel:SetAttribute("SelectedSeries", world.name)
	for name, tab in groups do
		local active = name == world.name
		tab.BackgroundColor3 = if active then colors.SystemCyanDeep else colors.PanelDarkElevated
		tab:SetAttribute("Selected", active)
	end
	for _, entry in cardsById do
		local card = entry.portrait.Parent
		if card then
			card:Destroy()
		end
	end
	table.clear(cardsById)
	cards.CanvasPosition = Vector2.zero
	for index, hero in heroesBySeries[world.name] do
		local card: Frame = make("Frame", cards, { Name = hero.id, LayoutOrder = index })
		WebtoonPanel.dress(card, { surface = "system", borderColor = colors.Border, radius = 8 })
		local portrait = RosterPortraits.create(hero.id, colors.Page, card.ZIndex + 1)
		portrait.Position = UDim2.fromOffset(6, 6)
		portrait.Size = UDim2.new(1, -12, 1, -86)
		portrait.Parent = card
		label(
			card,
			"HeroName",
			hero.name,
			16,
			theme.Faces.Action,
			colors.TextLight,
			UDim2.new(1, -16, 0, 34),
			UDim2.new(0, 8, 1, -79)
		)
		label(
			card,
			"Rarity",
			hero.rarity,
			15,
			theme.Faces.Caption,
			HeroRoster.Rarities[hero.rarity].color,
			UDim2.new(1, -16, 0, 18),
			UDim2.new(0, 8, 1, -44)
		)
		local status = label(
			card,
			"CollectionStatus",
			"",
			15,
			theme.Faces.Caption,
			colors.TextLightMuted,
			UDim2.new(1, -16, 0, 18),
			UDim2.new(0, 8, 1, -24)
		)
		cardsById[hero.id] = { label = status, portrait = portrait }
	end
	updateCollection()
	updateCanvas()
end

for index, world in TowerCampaignConfig.Worlds do
	local tab: TextButton = make("TextButton", seriesRail, {
		Name = world.id,
		LayoutOrder = index,
		TextWrapped = true,
	})
	WebtoonPanel.chunkyButton(tab, { tone = "Navy", text = world.name, textSize = 15, minTouch = false })
	tab.Activated:Connect(function()
		if selected ~= world then
			renderSeries(world)
		end
	end)
	groups[world.name] = tab
end

local function layout()
	local safe = Viewport.safeSize()
	local top = math.max(0, Viewport.topbar().Height - Viewport.insets().top)
	local width = math.max(1, math.min(1080, safe.X - MARGIN * 2))
	local height = math.max(1, math.min(676, safe.Y - top - MARGIN * 2))
	panel.Size = UDim2.fromOffset(width, height)
	panel.Position = UDim2.fromOffset(safe.X / 2, top + (safe.Y - top) / 2)
	-- Lift the ribbon over the border only as far as the topbar clearance allows.
	local boardTop = panel.Position.Y.Offset - height / 2
	title.Position = UDim2.fromOffset(MARGIN, math.max(-12, top - boardTop + Chrome.OuterOutline))
	title.Size = UDim2.fromOffset(math.min(260, width - 128), Chrome.RibbonHeight)
	local wide = width >= 700 and not Viewport.isPhone()
	local contentWidth = if wide then width - RAIL_WIDTH - MARGIN * 3 else width - MARGIN * 2
	local sectionTop = if wide then HEADER else HEADER + TAB_HEIGHT + GAP
	section.Position = UDim2.fromOffset(if wide then RAIL_WIDTH + MARGIN * 2 else MARGIN, sectionTop)
	section.Size = UDim2.fromOffset(contentWidth, math.max(1, height - sectionTop - MARGIN))
	seriesRail.Position = UDim2.fromOffset(MARGIN, HEADER)
	seriesRail.Size = if wide
		then UDim2.fromOffset(RAIL_WIDTH, math.max(1, height - HEADER - MARGIN))
		else UDim2.fromOffset(width - MARGIN * 2, TAB_HEIGHT)
	seriesRail.ScrollingDirection = if wide then Enum.ScrollingDirection.Y else Enum.ScrollingDirection.X
	railLayout.FillDirection = if wide then Enum.FillDirection.Vertical else Enum.FillDirection.Horizontal
	local tabGap = if wide then RAIL_GAP else GAP
	railLayout.Padding = UDim.new(0, tabGap)
	local extent = #TowerCampaignConfig.Worlds * ((if wide then RAIL_BUTTON_HEIGHT else 176) + tabGap) - tabGap
	seriesRail.CanvasSize = if wide then UDim2.fromOffset(0, extent) else UDim2.fromOffset(extent, 0)
	for _, tab in groups do
		tab.Size = if wide then UDim2.fromOffset(RAIL_WIDTH - 6, RAIL_BUTTON_HEIGHT) else UDim2.fromOffset(176, 44)
		tab.TextSize = if wide then 19 else 16
	end
	local available = contentWidth - 6
	columns = math.clamp(math.floor((available + GAP) / (MIN_CARD_WIDTH + GAP)), 1, 4)
	cardHeight = if wide then 226 else 200
	grid.FillDirectionMaxCells = columns
	grid.CellSize = UDim2.fromOffset(math.max(1, math.floor((available - GAP * (columns - 1)) / columns)), cardHeight)
	updateCanvas()
end

layout()
renderSeries(selected)
Viewport.onChanged(layout)
PanelRouter.register(PANEL_NAME, {
	roots = { gui },
	button = opener,
	close = { close, backdrop },
	onOpen = function()
		local remote = actionRemote
		if remote then
			remote:FireServer(HeroLineupRemotes.Actions.Sync)
		end
	end,
})

-- Roster sync is optional to browsing, including before the hero server is available.
task.spawn(function()
	local folder = ReplicatedStorage:WaitForChild(HeroLineupRemotes.FOLDER_NAME, 10)
	if not folder then
		return
	end
	local sync = folder:WaitForChild(HeroLineupRemotes.SYNC, 5)
	local action = folder:WaitForChild(HeroLineupRemotes.ACTION, 5)
	if not (sync and sync:IsA("RemoteEvent") and action and action:IsA("RemoteEvent")) then
		return
	end
	sync.OnClientEvent:Connect(function(state: Snapshot)
		if type(state) == "table" and type(state.heroes) == "table" and type(state.shards) == "table" then
			snapshot = state
			updateCollection()
		end
	end)
	actionRemote = action
	if PanelRouter.isOpen(PANEL_NAME) then
		action:FireServer(HeroLineupRemotes.Actions.Sync)
	end
end)
