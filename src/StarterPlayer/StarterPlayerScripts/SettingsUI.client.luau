--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ClientSettings = require(ReplicatedStorage.Shared.ClientSettings)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

local SAVE_DELAY = 0.5
local player = Players.LocalPlayer :: Player
local hydrated = false
local lastSettings = ClientSettings.getAll()
local pendingEdits: { [ClientSettings.SettingKey]: boolean | number } = {}
local saveTask: thread? = nil
local updateRemote: RemoteEvent? = nil

local function scheduleSettingsSave()
	if saveTask then
		task.cancel(saveTask)
	end
	saveTask = task.delay(SAVE_DELAY, function()
		saveTask = nil
		local remote = updateRemote
		if not remote or not hydrated then
			return
		end
		local settings: { [string]: unknown } = table.clone(lastSettings) :: any
		local changed = false
		for key, value in pendingEdits do
			if lastSettings[key] ~= value then
				settings[key] = value
				changed = true
			end
		end
		table.clear(pendingEdits)
		if changed then
			lastSettings = ClientSettings.sanitize(settings)
			remote:FireServer(lastSettings)
		end
	end)
end

-- Only the toggle actions queue a save. Replicated attributes also refresh the UI.
local function queueSettingsSave(key: ClientSettings.SettingKey)
	pendingEdits[key] = ClientSettings.getAll()[key]
	scheduleSettingsSave()
end

local function hydrateSettings(snapshot: ClientSettings.Snapshot, fromSync: boolean)
	if hydrated then
		return
	end
	hydrated = true
	lastSettings = snapshot
	if not next(pendingEdits) then
		if fromSync then
			ClientSettings.applySnapshot(lastSettings)
		end
		return
	end

	local merged: { [string]: unknown } = table.clone(lastSettings) :: any
	for key, value in pendingEdits do
		merged[key] = value
	end
	local current = ClientSettings.getAll()
	for key, value in current do
		if merged[key :: string] ~= value then
			ClientSettings.applySnapshot(merged)
			break
		end
	end
	if not saveTask then
		scheduleSettingsSave()
	end
end

local function hydrateFromAttributes()
	if not hydrated and player:GetAttribute(ClientSettings.HYDRATED_ATTRIBUTE) == true then
		hydrateSettings(ClientSettings.getAll(), false)
	end
end

local function connectSettingsPersistence()
	player:GetAttributeChangedSignal(ClientSettings.HYDRATED_ATTRIBUTE):Connect(hydrateFromAttributes)
	hydrateFromAttributes()
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 5)
	if not remotes then
		return
	end
	local sync = remotes:WaitForChild("ClientSettingsSync", 5)
	if sync and sync:IsA("RemoteEvent") then
		sync.OnClientEvent:Connect(function(snapshot)
			hydrateSettings(ClientSettings.sanitize(snapshot), true)
		end)
	end
	hydrateFromAttributes()
	local update = remotes:WaitForChild("ClientSettingsUpdate", 5)
	if update and update:IsA("RemoteEvent") then
		updateRemote = update
		if next(pendingEdits) and not saveTask then
			scheduleSettingsSave()
		end
	end
end

local playerGui = player:WaitForChild("PlayerGui")
local Webtoon = UITheme.Webtoon
local darkSurface: WebtoonPanel.Surface = "dark"
local Type = Webtoon.TextSize
local rgb = Color3.fromRGB
local ink = Webtoon.Colors.Border
local navy = rgb(15, 20, 36)
local panelNavy = rgb(21, 28, 51)
local raisedNavy = rgb(29, 39, 69)
local cyan = Webtoon.Colors.SystemCyan
local gold = Webtoon.Colors.CaptionAccent
local goldShade = rgb(212, 175, 90)
local green = rgb(46, 184, 92)
local slate = rgb(76, 86, 112)
local white = Webtoon.Colors.TextLight
local muted = Webtoon.Colors.TextLightMuted
local touch = Viewport.TOUCH_MIN
local gap = Viewport.GAP_MIN
local toggleWidth = 88
local ribbonPosition = UDim2.new(0.5, 0, 0, -20)

local gui = Instance.new("ScreenGui")
PanelRouter.hide(gui)
gui.Name = "SettingsGui"
gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 12

local function gradient(target: GuiObject, light: Color3, dark: Color3)
	target.BackgroundColor3 = Color3.new(1, 1, 1)
	local fill = Instance.new("UIGradient")
	fill.Color = ColorSequence.new(light, dark)
	fill.Rotation = 90
	fill.Parent = target
end

local function label(parent: GuiObject, value: string, size: number, color: Color3): TextLabel
	local text = Instance.new("TextLabel")
	text.BackgroundTransparency = 1
	text.Text = value
	text.FontFace = Webtoon.Faces.Heading
	text.TextSize = size
	text.TextColor3 = color
	text.TextWrapped = true
	text.TextXAlignment = Enum.TextXAlignment.Left
	text.Parent = parent
	return text
end

type Control = { button: TextButton, edge: UIStroke, bevel: Frame }

local function control(parent: GuiObject, value: string): Control
	local button = Instance.new("TextButton")
	button.Name = value
	WebtoonPanel.button(button, { text = value, radius = 6, minTouch = false, textSize = Type.Button })

	local edge = button:FindFirstChildOfClass("UIStroke") :: UIStroke
	local bevel = Instance.new("Frame")
	bevel.Name = "BottomBevel"
	bevel.BorderSizePixel = 0
	bevel.Position = UDim2.new(0, 5, 1, -5)
	bevel.Size = UDim2.new(1, -10, 0, 3)
	bevel.Parent = button
	button.Parent = parent
	return { button = button, edge = edge, bevel = bevel }
end

local function paint(controlStyle: Control, face: Color3, edge: Color3, textColor: Color3)
	controlStyle.button.BackgroundColor3 = face
	controlStyle.button.TextColor3 = textColor
	controlStyle.edge.Color = edge
	controlStyle.bevel.BackgroundColor3 = face:Lerp(ink, 0.38)
end

local backdrop = PanelRouter.backdrop(gui, 0.28)
backdrop.BackgroundColor3 = ink

local modal = WebtoonPanel.frame(gui, {
	name = "Settings",
	surface = darkSurface,
	borderColor = ink,
	borderThickness = 4,
	radius = 10,
	active = true,
	anchorPoint = Vector2.new(0.5, 0),
})
modal.BackgroundColor3 = goldShade

local bevel = WebtoonPanel.frame(modal, {
	name = "InnerBevel",
	surface = darkSurface,
	borderColor = navy,
	borderThickness = 2,
	radius = 7,
	position = UDim2.fromOffset(4, 4),
	size = UDim2.new(1, -8, 1, -8),
})
gradient(bevel, raisedNavy, navy)

for _, side in { -1, 1 } do
	local fold = WebtoonPanel.frame(modal, {
		name = "RibbonFold",
		surface = darkSurface,
		borderColor = ink,
		radius = 3,
		anchorPoint = Vector2.new(0.5, 0),
		position = UDim2.new(0.5, side * 87, 0, -9),
		size = UDim2.fromOffset(23, 23),
		zIndex = 2,
	})
	fold.Rotation = side * 12
	gradient(fold, goldShade, rgb(138, 89, 38))
end

local ribbon = WebtoonPanel.frame(modal, {
	name = "TitleRibbon",
	surface = darkSurface,
	borderColor = ink,
	borderThickness = 3,
	radius = 6,
	anchorPoint = Vector2.new(0.5, 0),
	position = ribbonPosition,
	size = UDim2.fromOffset(172, 42),
	zIndex = 3,
})
gradient(ribbon, gold, goldShade)
local title = label(ribbon, "SETTINGS", Type.ChapterTitle, ink)
title.TextXAlignment = Enum.TextXAlignment.Center
title.Size = UDim2.fromScale(1, 1)

local close = control(modal, "X")
paint(close, rgb(217, 56, 72), ink, white)
local closeButton = close.button
closeButton.AnchorPoint = Vector2.new(1, 0)
closeButton.Position = UDim2.new(1, 3, 0, -20)
closeButton.Size = UDim2.fromOffset(touch + 4, touch + 4)
closeButton.TextSize = Type.Heading
closeButton.ZIndex = 4

local settingTabs = { "GAME", "AUDIO" }
local tabOrder = { "GAME", "AUDIO", "HELP" }
local tabs: { [string]: Control } = {}
local pages: { [string]: ScrollingFrame } = {}

local tabBar = Instance.new("Frame")
tabBar.Name = "Tabs"
tabBar.BackgroundTransparency = 1
tabBar.Size = UDim2.new(1, -20, 0, touch)
tabBar.Position = UDim2.fromOffset(10, 28)
tabBar.Parent = bevel

local function selectTab(tab: string)
	for _, key in tabOrder do
		local active = key == tab
		pages[key].Visible = active
		if active then
			paint(tabs[key], gold, goldShade, ink)
		else
			paint(tabs[key], raisedNavy, slate, white)
		end
	end
end

for index, key in tabOrder do
	local tab = control(tabBar, key)
	tab.button.Size = UDim2.new(1 / 3, -2 * gap / 3, 1, 0)
	tab.button.Position = UDim2.new((index - 1) / 3, (index - 1) * gap / 3, 0, 0)
	tabs[key] = tab

	local page = Instance.new("ScrollingFrame")
	page.Name = key .. "Page"
	page.BackgroundTransparency = 1
	page.BorderSizePixel = 0
	page.Position = UDim2.fromOffset(7, 28 + touch + gap)
	page.Size = UDim2.new(1, -14, 1, -(35 + touch + gap))
	page.ScrollBarThickness = 4
	page.ScrollBarImageColor3 = goldShade
	page.ScrollingDirection = Enum.ScrollingDirection.Y
	page.Parent = bevel
	pages[key] = page
	tab.button.Activated:Connect(function()
		selectTab(key)
	end)
end

type RowSpec = {
	key: ClientSettings.SettingKey,
	title: string,
	detail: string,
	icon: string,
	toggle: () -> (),
}

local function boolToggle(key: ClientSettings.BoolKey): () -> ()
	return function()
		ClientSettings.toggleBool(key)
		queueSettingsSave(key)
	end
end

local gameSettings: { RowSpec } = {
	{
		key = "BattleSpeed",
		title = "BATTLE SPEED",
		detail = "1X STANDARD OR 2X FAST COMBAT PACING",
		icon = ">>",
		toggle = function()
			ClientSettings.toggleBattleSpeed()
			queueSettingsSave("BattleSpeed")
		end,
	},
	{
		key = "ScreenShake",
		title = "SCREEN SHAKE",
		detail = "BIG HITS SHAKE THE SCREEN ON IMPACT",
		icon = "~",
		toggle = boolToggle("ScreenShake"),
	},
	{
		key = "DamageNumbers",
		title = "DAMAGE NUMBERS",
		detail = "NUMBERS POP OUT OF EVERY HIT",
		icon = "#",
		toggle = boolToggle("DamageNumbers"),
	},
	{
		key = "AbilityEffects",
		title = "ABILITY EFFECTS",
		detail = "OFF: MINIMAL ABILITY EFFECTS, JUST THE FIGHTING",
		icon = "*",
		toggle = boolToggle("AbilityEffects"),
	},
	{
		key = "FlashingLights",
		title = "FLASHING LIGHTS",
		detail = "OFF: NO SCREEN FLASHES ON SUMMONS OR SPECIALS",
		icon = "+",
		toggle = boolToggle("FlashingLights"),
	},
}

local audioSettings: { RowSpec } = {
	{
		key = "BgmEnabled",
		title = "MUSIC (BGM)",
		detail = "TOWER HUB SYNTH AND WORLD BATTLE TRACKS",
		icon = "",
		toggle = function()
			ClientSettings.toggleBgm()
			queueSettingsSave("BgmEnabled")
		end,
	},
	{
		key = "SfxEnabled",
		title = "SOUND EFFECTS (SFX)",
		detail = "COMBAT HITS, UI CLICKS, AND SUMMON CUES",
		icon = "",
		toggle = function()
			ClientSettings.toggleSfx()
			queueSettingsSave("SfxEnabled")
		end,
	},
}

local function bar(parent: Instance, x: number, y: number, width: number, height: number): Frame
	local piece = Instance.new("Frame")
	piece.BackgroundColor3 = cyan
	piece.BorderSizePixel = 0
	piece.Position = UDim2.fromOffset(x, y)
	piece.Size = UDim2.fromOffset(width, height)
	piece.Parent = parent
	return piece
end

type Row = {
	frame: Frame,
	title: TextLabel,
	detail: TextLabel,
	badge: Frame,
	toggle: Control,
	key: ClientSettings.SettingKey,
}
local rows: { [string]: { Row } } = { GAME = {}, AUDIO = {}, HELP = {} }

local function addRow(tab: string, spec: RowSpec)
	local frame = WebtoonPanel.frame(pages[tab], {
		name = spec.key :: string,
		surface = darkSurface,
		borderColor = slate,
		radius = 6,
	})
	gradient(frame, raisedNavy, panelNavy)
	local badge = WebtoonPanel.frame(frame, {
		name = "IconBadge",
		surface = darkSurface,
		borderColor = cyan,
		radius = 5,
		anchorPoint = Vector2.new(0, 0.5),
		size = UDim2.fromOffset(34, 34),
	})
	badge.BackgroundColor3 = navy
	if spec.key == "BgmEnabled" then
		bar(badge, 9, 22, 8, 5)
		bar(badge, 14, 8, 3, 17)
		bar(badge, 16, 8, 9, 4)
	elseif spec.key == "SfxEnabled" then
		bar(badge, 8, 14, 4, 6)
		bar(badge, 15, 10, 4, 14)
		bar(badge, 22, 6, 4, 22)
	else
		local mark = label(badge, spec.icon, Type.Heading, cyan)
		mark.TextXAlignment = Enum.TextXAlignment.Center
		mark.Size = UDim2.fromScale(1, 1)
	end

	local name = label(frame, spec.title, Type.Speaker, white)
	local detail = label(frame, spec.detail, Type.Caption, muted)
	local toggle = control(frame, spec.key .. "Toggle")
	toggle.button.AnchorPoint = Vector2.new(1, 0.5)
	toggle.button.Size = UDim2.fromOffset(toggleWidth, touch)
	toggle.button.Position = UDim2.new(1, -7, 0.5, 0)
	toggle.button.Activated:Connect(spec.toggle)
	table.insert(
		rows[tab],
		{ frame = frame, title = name, detail = detail, badge = badge, toggle = toggle, key = spec.key }
	)
end

for _, spec in gameSettings do
	addRow("GAME", spec)
end
for _, spec in audioSettings do
	addRow("AUDIO", spec)
end

local guide = {
	{
		title = "MANHWA RIFT TOWER QUICK-START",
		copy = "Fight through stages to grow your squad. Open Play to return to battle or pick a mode.",
	},
	{
		title = "CLIMB THE TOWER AND STORY ACTS",
		copy = "Climb Rift Tower for floor rewards. In Story, clear each world's Acts to unlock the next world.",
	},
	{
		title = "BUILD A 5-FIGHTER SQUAD",
		copy = "Recruit five Fighters and train them. Put sturdy Fighters up front and protect your damage dealers.",
	},
	{
		title = "DAILY MODES AND BOUNTIES",
		copy = "Use daily attempts in each mode and check Bounties for contracts you can finish along the way.",
	},
	{
		title = "PERFORMANCE AND ACCESSIBILITY",
		copy = "Use Game to adjust battle speed, shake, damage numbers, effects, and flashes. Audio controls music and sound separately.",
	},
}
local guideCards: { { frame: Frame, title: TextLabel, detail: TextLabel } } = {}
for index, entry in guide do
	local card = WebtoonPanel.frame(pages.HELP, {
		name = entry.title,
		surface = darkSurface,
		borderColor = if index == 1 then goldShade else slate,
		radius = 6,
	})
	gradient(card, raisedNavy, panelNavy)
	local heading = label(card, entry.title, Type.Speaker, if index == 1 then gold else white)
	local detail = label(card, entry.copy, UITheme.TextSize.Small, muted)
	detail.FontFace = Webtoon.Faces.Dialogue
	table.insert(guideCards, { frame = card, title = heading, detail = detail })
end

local function updateToggles()
	local settings = ClientSettings.getAll()
	for _, tab in settingTabs do
		for _, row in rows[tab] do
			local value = settings[row.key]
			local on = value == true or value == 2
			row.toggle.button.Text = if row.key == "BattleSpeed"
				then (if on then "2x" else "1x")
				else (if on then "ON" else "OFF")
			if on then
				paint(row.toggle, green, green:Lerp(white, 0.40), ink)
			else
				paint(row.toggle, slate, slate:Lerp(white, 0.24), white)
			end
		end
	end
end

local function layout()
	local safe = Viewport.safeSize()
	local padding = WebtoonPanel.safePadding({ avoidTopbar = true, margin = 10 })
	local top = padding.top + 22
	local width = math.min(672, safe.X - padding.left - padding.right)
	local height = math.min(534, safe.Y - top - padding.bottom)
	local narrow = width < 440
	modal.Size = UDim2.fromOffset(width, height)
	modal.Position = UDim2.new(0.5, 0, 0, top + math.max(0, (safe.Y - top - padding.bottom - height) / 2))

	local rowHeight = if width < 340 then 140 elseif narrow then 120 else 80
	local titleHeight = if narrow then 37 else 25
	for _, tab in settingTabs do
		for index, row in rows[tab] do
			row.frame.Position = UDim2.fromOffset(3, 3 + (index - 1) * (rowHeight + gap))
			row.frame.Size = UDim2.new(1, -12, 0, rowHeight)
			row.badge.Position = UDim2.new(0, 6, 0.5, 0)
			row.title.Position = UDim2.fromOffset(47, 6)
			row.title.Size = UDim2.new(1, -(47 + toggleWidth + 14), 0, titleHeight)
			row.title.TextSize = if narrow then Type.Caption else Type.Speaker
			row.detail.Position = UDim2.fromOffset(47, 7 + titleHeight)
			row.detail.Size = UDim2.new(1, -(47 + toggleWidth + 14), 0, rowHeight - titleHeight - 14)
			row.detail.TextYAlignment = Enum.TextYAlignment.Top
		end
		pages[tab].CanvasSize = UDim2.fromOffset(0, (rowHeight + gap) * #rows[tab] - gap + 6)
	end
	local cardHeight = if narrow then 152 else 94
	for index, card in guideCards do
		card.frame.Position = UDim2.fromOffset(3, 3 + (index - 1) * (cardHeight + gap))
		card.frame.Size = UDim2.new(1, -12, 0, cardHeight)
		card.title.Position = UDim2.fromOffset(10, 5)
		card.title.Size = UDim2.new(1, -20, 0, titleHeight)
		card.detail.Position = UDim2.fromOffset(10, titleHeight + 8)
		card.detail.Size = UDim2.new(1, -20, 0, cardHeight - titleHeight - 15)
		card.detail.TextYAlignment = Enum.TextYAlignment.Top
	end
	pages.HELP.CanvasSize = UDim2.fromOffset(0, (cardHeight + gap) * #guideCards - gap + 6)
end

local function refresh()
	updateToggles()
	layout()
	if not WebtoonPanel.isReducedMotion() then
		WebtoonPanel.reveal(ribbon, { finalPosition = ribbonPosition, slideOffset = 6 })
	else
		ribbon.Position = ribbonPosition
	end
end

selectTab("GAME")
layout()
updateToggles()
Viewport.onChanged(layout)
for _, tab in settingTabs do
	for _, row in rows[tab] do
		ClientSettings.onChanged(row.key, updateToggles)
	end
end

task.spawn(connectSettingsPersistence)
gui.Parent = playerGui
PanelRouter.register("Settings", { roots = { gui }, close = { backdrop, closeButton }, onOpen = refresh })
