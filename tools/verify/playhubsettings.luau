--!strict

-- selene: allow(incorrect_standard_library_use)
local fs = require("@lune/fs")
-- selene: allow(incorrect_standard_library_use)
local luau = require("@lune/luau")

-- selene: allow(incorrect_standard_library_use)
local roblox = require("@lune/roblox")

local root = "src/ReplicatedStorage"
local shared = root .. "/Shared"
local clients = "src/StarterPlayer/StarterPlayerScripts"
local settingsPath = shared .. "/ClientSettings.luau"
local sceneryPath = clients .. "/ArenaScenery.luau"
local playPath = clients .. "/PlayHubUI.client.luau"
local uiPath = clients .. "/SettingsUI.client.luau"

local function read(path: string): string
	return fs.readFile(path)
end

local function expect(actual: any, wanted: any, context: string)
	assert(actual == wanted, `{context}: expected {tostring(wanted)}, got {tostring(actual)}`)
end

local function attributeStore(): any
	local attributes: { [string]: any } = {}
	local listeners: { [string]: { [() -> ()]: boolean } } = {}
	local store = {}

	function store:GetAttribute(key: string): any
		return attributes[key]
	end

	function store:SetAttribute(key: string, value: any, silent: boolean?)
		if attributes[key] ~= value then
			attributes[key] = value
			for callback in (if silent then {} else listeners[key] or {}) do
				callback()
			end
		end
	end

	function store:GetAttributeChangedSignal(key: string): any
		local callbacks = listeners[key] or {}
		listeners[key] = callbacks
		return {
			Connect = function(_, callback: () -> ())
				callbacks[callback] = true
				return {
					Disconnect = function()
						callbacks[callback] = nil
					end,
				}
			end,
		}
	end

	return store
end

local source = read(settingsPath)
local localPlayer = attributeStore()
local audioSource = read(root .. "/AudioConfig.luau")
local audio = {}
for _, constant in { "BGM_MUTED_ATTRIBUTE", "SFX_MUTED_ATTRIBUTE" } do
	audio[constant] = assert(audioSource:match("AudioConfig%." .. constant .. '%s*=%s*"([^"]+)"'), constant)
end
local audioModule = {}
local replicatedStorage = { AudioConfig = audioModule }
local services: { [string]: any } = {
	ReplicatedStorage = replicatedStorage,
	Players = { LocalPlayer = localPlayer },
}
local settings = luau.load(source, {
	debugName = settingsPath,
	environment = {
		game = {
			GetService = function(_, name: string): any
				return assert(services[name], `Unexpected service {name}`)
			end,
		},
		require = function(module: any): any
			expect(module, audioModule, "ClientSettings AudioConfig require")
			return audio
		end,
	},
})()

local target = attributeStore()
local boolKeys = { "ScreenShake", "DamageNumbers", "AbilityEffects", "FlashingLights" }
local defaults = {
	BattleSpeed = 1,
	ScreenShake = true,
	DamageNumbers = true,
	AbilityEffects = true,
	FlashingLights = true,
	BgmEnabled = true,
	SfxEnabled = true,
}
local initial = settings.getAll(target)
for key, value in defaults do
	expect(settings.DEFAULTS[key], value, `Default constant {key}`)
	expect(initial[key], value, `Default getter {key}`)
end
assert(table.isfrozen(settings.DEFAULTS) and table.isfrozen(settings.ATTRIBUTES), "Settings constants must be frozen")
expect(settings.ATTRIBUTES.BattleSpeed, "BattleSpeed", "BattleSpeed attribute constant")
expect(settings.ATTRIBUTES.BgmMuted, audio.BGM_MUTED_ATTRIBUTE, "BGM attribute constant")
expect(settings.ATTRIBUTES.SfxMuted, audio.SFX_MUTED_ATTRIBUTE, "SFX attribute constant")

expect(settings.getBattleSpeed(target), 1, "Unset BattleSpeed")
target:SetAttribute("BattleSpeed", 3)
expect(settings.getBattleSpeed(target), 1, "Unrecognized BattleSpeed attribute")
for _, pair in { { -1, 1 }, { 1.9, 1 }, { 2, 2 }, { 8, 2 } } do
	local speed, normalized = pair[1], pair[2]
	expect(settings.setBattleSpeed(speed, target), normalized, `Normalize battle speed {speed}`)
	expect(target:GetAttribute("BattleSpeed"), normalized, `Write battle speed {speed}`)
end
expect(settings.isFastBattleSpeed(target), true, "Fast battle speed")
expect(settings.toggleBattleSpeed(target), 1, "Toggle fast to standard")
expect(settings.isFastBattleSpeed(target), false, "Standard battle speed")
expect(settings.toggleBattleSpeed(target), 2, "Toggle standard to fast")
expect(settings.getBattleSpeed(), 1, "Injected target leaves LocalPlayer unchanged")
expect(settings.setBattleSpeed(2), 2, "Use LocalPlayer without a target")
expect(localPlayer:GetAttribute("BattleSpeed"), 2, "Default write uses LocalPlayer")

for _, key in boolKeys do
	expect(settings.ATTRIBUTES[key], key, `{key} attribute constant`)
	expect(settings.getBool(key, target), true, `{key} default`)
	expect(settings.setBool(key, false, target), false, `Set {key} off`)
	expect(target:GetAttribute(key), false, `Write {key} off`)
	expect(settings.getBool(key, target), false, `Read {key} off`)
	expect(settings.toggleBool(key, target), true, `Toggle {key} on`)
	expect(settings.getBool(key, target), true, `Read {key} on`)
	expect(settings.toggleBool(key, target), false, `Toggle {key} off`)
end

for _, channel in { "Bgm", "Sfx" } do
	local attribute = audio[channel:upper() .. "_MUTED_ATTRIBUTE"]
	local enabled = settings["is" .. channel .. "Enabled"]
	local setEnabled = settings["set" .. channel .. "Enabled"]
	local toggle = settings["toggle" .. channel]
	expect(enabled(target), true, `{channel} defaults to enabled`)
	expect(setEnabled(false, target), false, `Disable {channel}`)
	expect(target:GetAttribute(attribute), true, `{channel} mute polarity`)
	expect(enabled(target), false, `Read muted {channel}`)
	expect(setEnabled(true, target), true, `Enable {channel}`)
	expect(target:GetAttribute(attribute), false, `{channel} unmute polarity`)
	expect(enabled(target), true, `Read unmuted {channel}`)
	expect(toggle(target), false, `Toggle {channel} off`)
	expect(toggle(target), true, `Toggle {channel} on`)
end

local snapshot = settings.getAll(target)
expect(snapshot.BattleSpeed, 2, "Snapshot battle speed")
for _, key in boolKeys do
	expect(snapshot[key], false, `Snapshot {key}`)
end
expect(snapshot.BgmEnabled, true, "Snapshot BGM")
expect(snapshot.SfxEnabled, true, "Snapshot SFX")

for key, default in defaults do
	local watched = attributeStore()
	local attribute = if key == "BgmEnabled"
		then audio.BGM_MUTED_ATTRIBUTE
		elseif key == "SfxEnabled" then audio.SFX_MUTED_ATTRIBUTE
		else key
	local value = if key == "BattleSpeed" then 2 elseif attribute == key then false else true
	local calls = 0
	local subscription = assert(
		settings.onChanged(key, function()
			calls += 1
			expect(settings.getAll(watched)[key], if key == "BattleSpeed" then 2 else false, `Read {key} from callback`)
		end, watched),
		`Subscribe {key}`
	)
	expect(settings.getAll(watched)[key], default, `Value before {key} change`)
	watched:SetAttribute("Unrelated", true)
	expect(calls, 0, `Ignore unrelated change for {key}`)
	watched:SetAttribute(attribute, value)
	expect(calls, 1, `Notify external change to {key}`)
	subscription:Disconnect()
	watched:SetAttribute(attribute, nil)
	expect(calls, 1, `Disconnect {key}`)
end

local function includes(file: string, content: string, fragment: string)
	assert(content:find(fragment, 1, true), `{file}: missing {fragment}`)
end

for _, path in { settingsPath, playPath, uiPath, sceneryPath } do
	local content = read(path)
	assert(luau.load(content, { debugName = path }), `{path}: could not compile`)
	for _, forbidden in
		{ "datastoreservice", "marketplaceservice", "robux", "rbxassetid://", "murim", "jianghu", "wuxia", "cultivat" }
	do
		assert(not content:lower():find(forbidden, 1, true), `{path}: forbidden token {forbidden}`)
	end
	for _, forbidden in { "qi", "sect" } do
		assert(not content:lower():find(`%f[%a]{forbidden}%f[%A]`), `{path}: forbidden word {forbidden}`)
	end
	for _, codepoint in utf8.codes(content) do
		local cjk = (codepoint >= 0x2E80 and codepoint <= 0x9FFF)
			or (codepoint >= 0xAC00 and codepoint <= 0xD7FF)
			or (codepoint >= 0xF900 and codepoint <= 0xFAFF)
			or (codepoint >= 0x20000 and codepoint <= 0x323AF)
		assert(not cjk, string.format("%s: unexpected CJK character U+%04X", path, codepoint))
	end
end

local play = read(playPath)
local ui = read(uiPath)
for _, panel in
	{
		{ path = playPath, name = "PlayHub", content = play },
		{ path = uiPath, name = "Settings", content = ui },
	}
do
	for _, fragment in
		{
			`gui.Name = "{panel.name}Gui"`,
			'Instance.new("ScreenGui")\nPanelRouter.hide(gui)',
			"Enum.ScreenInsets.DeviceSafeInsets",
			"gui.ResetOnSpawn = false",
			"Enum.ZIndexBehavior.Sibling",
			`PanelRouter.register("{panel.name}",`,
			"roots = { gui }",
			"close = { backdrop, closeButton }",
			"onOpen = refresh",
			"PanelRouter.backdrop(gui",
			"Viewport.onChanged(layout)",
			"Viewport.TOUCH_MIN",
			"if not WebtoonPanel.isReducedMotion() then",
		}
	do
		includes(panel.path, panel.content, fragment)
	end
	assert(not panel.content:find("gui%.Enabled%s*="), `{panel.path}: PanelRouter owns gui.Enabled`)
end

local compactPlay = play:gsub("%s+", " ")
local compactUi = ui:gsub("%s+", " ")
for _, fragment in
	{
		'button(status, "RETURN TO BATTLE"',
		"returnButton.Activated:Connect(function() PanelRouter.open(PanelRouter.NONE)",
		'label(hero, "CONTINUE STORY"',
		'SetAttribute(StorylineRemotes.CAMPAIGN_INTENT_ATTRIBUTE, "tower") PanelRouter.open(StorylineRemotes.PANEL_NAME)',
		'GetAttribute("BattleHighestStage")',
		"TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE",
		"if portrait then 2 else 4",
		"grid.FillDirectionMaxCells = columns",
		"action.Activated:Connect(function() if modeUnlocked(mode, readLegacyProgress(), readCampaignProgress()) then PanelRouter.open(route)",
		"action.Interactable = false",
	}
do
	includes(playPath, compactPlay, fragment)
end

for _, mode in
	{
		{ "RIFT TOWER", "CLIMB TOWER", '"Tower"' },
		{ "RAIDS", "VIEW RAIDS", "RaidRemotes.PANEL_NAME", "Raid" },
		{ "BOSS RUSH", "START RUSH", "BossRushRemotes.PANEL_NAME", "BossRush" },
		{ "ARENA / DUELS", "ENTER ARENA", "DuelRemotes.PANEL_NAME", "Duels" },
		{ "SECRET REALM", "EXPLORE", "RealmRemotes.PANEL_NAME", "Realm" },
		{ "FACTION TRIALS", "VIEW TRIALS", "SectTrialRemotes.PANEL_NAME", "SectTrials" },
		{ "DAILY BOUNTIES", "VIEW BOUNTIES", '"Bounties"' },
		{ "MORE MODES", "COMING SOON" },
	}
do
	local name, action, route, destination = table.unpack(mode)
	local card = assert(compactPlay:match('title = "' .. name .. '"[^}]*'), `{playPath}: missing {name} card`)
	includes(playPath, card, `action = "{action}"`)
	if route then
		includes(playPath, card, "route = " .. route)
	else
		assert(not card:find("route =", 1, true), `{playPath}: {name} must have no route`)
	end
	if destination then
		local moduleName = assert(route:match("^(%w+)%.PANEL_NAME$"))
		local modulePath = `{shared}/{moduleName}.luau`
		includes(modulePath, read(modulePath), `PANEL_NAME = "{destination}"`)
	end
end

for _, fragment in
	{
		'{ "GAME", "AUDIO", "HELP" }',
		"tab.button.Activated:Connect(function() selectTab(key)",
		"pages[key].Visible = active",
		"local settings = ClientSettings.getAll()",
		"ClientSettings.onChanged(row.key, updateToggles)",
		"toggle.button.Activated:Connect(spec.toggle)",
		'key = "BattleSpeed"',
		"ClientSettings.toggleBattleSpeed()",
		"ClientSettings.toggleBool(key)",
		'key = "BgmEnabled"',
		"ClientSettings.toggleBgm()",
		'key = "SfxEnabled"',
		"ClientSettings.toggleSfx()",
		"MANHWA RIFT TOWER QUICK-START",
		"BUILD A 5-FIGHTER SQUAD",
	}
do
	includes(uiPath, compactUi, fragment)
end
for _, key in boolKeys do
	includes(uiPath, ui, `key = "{key}"`)
	includes(uiPath, ui, `toggle = boolToggle("{key}")`)
end

-- Run the real client callbacks, shared rules and panel styling with headless UI and signal stand-ins.
local function signal(): any
	local listeners = {}
	return {
		Connect = function(_, callback)
			table.insert(listeners, callback)
		end,
		fire = function(...: any)
			for _, callback in listeners do
				callback(...)
			end
		end,
	}
end

local function harness(): any
	local instances = {}
	local instance = {}
	function instance.new(class: string): any
		local item = attributeStore()
		item.ClassName = class
		item.Name = class
		item.Visible = true
		item.Interactable = true
		item.ZIndex = 1
		item.Scale = 1
		item.BackgroundTransparency = 0
		for _, event in
			{
				"Activated",
				"MouseEnter",
				"MouseLeave",
				"SelectionGained",
				"SelectionLost",
				"InputBegan",
				"InputEnded",
				"Destroying",
			}
		do
			item[event] = signal()
		end
		local properties = {}
		function item:GetPropertyChangedSignal(key: string)
			properties[key] = properties[key] or signal()
			return properties[key]
		end
		function item:GetChildren()
			local children = {}
			for _, child in instances do
				if child.Parent == self then
					table.insert(children, child)
				end
			end
			return children
		end
		function item:IsA(name: string)
			return self.ClassName == name
		end
		function item:FindFirstChildOfClass(name: string)
			for _, child in self:GetChildren() do
				if child:IsA(name) then
					return child
				end
			end
			return nil
		end
		function item:WaitForChild(name: string)
			for _, child in self:GetChildren() do
				if child.Name == name then
					return child
				end
			end
			error(`Missing {self.Name}/{name}`)
		end
		table.insert(instances, item)
		return item
	end

	local player = attributeStore()
	local playerGui = instance.new("PlayerGui")
	function player:WaitForChild(name)
		expect(name, "PlayerGui", "Player child")
		return playerGui
	end

	local routes = {}
	local router = { NONE = "Battle" }
	function router.hide(gui)
		gui.Enabled = false
	end
	function router.open(route)
		table.insert(routes, route)
	end
	function router.backdrop(gui)
		local backdrop = instance.new("TextButton")
		backdrop.Parent = gui
		return backdrop
	end
	function router.register(name, options)
		expect(name, "PlayHub", "Panel registration")
		router.onOpen = options.onOpen
	end

	local viewport = { TOUCH_MIN = 44, GAP_MIN = 8, size = roblox.Vector2.new(390, 844) }
	function viewport.safeSize()
		return viewport.size
	end
	function viewport.topbar()
		return { Height = 36 }
	end
	function viewport.isPhone()
		return math.min(viewport.size.X, viewport.size.Y) <= 500
	end
	function viewport.onChanged(callback)
		viewport.layout = callback
	end

	local modules = { [shared .. "/PanelRouter.luau"] = router, [shared .. "/Viewport.luau"] = viewport }
	local function directory(path: string, parent: any): any
		return setmetatable({ Parent = parent }, {
			__index = function(self, key: string)
				local file = `{path}/{key}`
				local child = if key == "Shared"
					then directory(file, self)
					else { path = file .. ".luau", Parent = self }
				rawset(self, key, child)
				return child
			end,
		})
	end

	local storage = directory(root, nil)
	local tweens = {}
	local timers: { [thread]: boolean } = {}
	local clientServices = {
		ReplicatedStorage = storage,
		Players = { LocalPlayer = player },
		GuiService = instance.new("GuiService"),
		TweenService = {
			Create = function(_, object, _, goals)
				local tween = { cancelled = false, destroyed = false }
				function tween:Play()
					for key, value in goals do
						object[key] = value
					end
				end
				function tween:Cancel()
					self.cancelled = true
				end
				function tween:Destroy()
					self.destroyed = true
				end
				table.insert(tweens, tween)
				return tween
			end,
		},
	}
	local function load(path: string, content: string, parent: any): any
		return luau.load(content, {
			debugName = path,
			environment = {
				game = {
					GetService = function(_, name)
						return clientServices[name] or {}
					end,
				},
				script = { Parent = parent },
				require = function(module)
					if modules[module.path] == nil then
						modules[module.path] = load(module.path, read(module.path), module.Parent)
					end
					return modules[module.path]
				end,
				Instance = instance,
				Enum = roblox.Enum,
				UDim = roblox.UDim,
				UDim2 = roblox.UDim2,
				Vector2 = roblox.Vector2,
				Font = roblox.Font,
				Color3 = roblox.Color3,
				ColorSequence = roblox.ColorSequence,
				NumberSequence = roblox.NumberSequence,
				NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
				task = {
					delay = function(_, callback)
						local timer = coroutine.create(callback)
						timers[timer] = true
						return timer
					end,
					cancel = function(timer)
						assert(timers[timer], "Cancel an active scenery timer")
						timers[timer] = nil
					end,
				},
				TweenInfo = {
					new = function(...)
						return { ... }
					end,
				},
			},
		})()
	end
	return {
		load = load,
		storage = storage,
		player = player,
		playerGui = playerGui,
		instance = instance,
		router = router,
		routes = routes,
		viewport = viewport,
		instances = instances,
		tweens = tweens,
		timers = timers,
		modules = modules,
	}
end

local function verifyGates(content: string)
	local env = harness()
	env.load(playPath, content, nil)
	local gui = env.playerGui:WaitForChild("PlayHubGui")
	local modal = gui:WaitForChild("PlayHub")
	local bevel = modal:WaitForChild("InnerBevel")
	local scroll = bevel:WaitForChild("Modes")
	local story = scroll:WaitForChild("ContinueStory"):WaitForChild("CONTINUE")
	local gridFrame = scroll:WaitForChild("ModeGrid")
	local player = env.player
	local legacy = env.modules[shared .. "/StorylineConfig.luau"].STAGE_ATTRIBUTE
	local campaignConfig = env.modules[shared .. "/TowerCampaignConfig.luau"]
	local campaign = campaignConfig.CLEARED_THROUGH_ATTRIBUTE
	local cases = {
		{ "RAIDS", "VIEW RAIDS", "Raid", "Clear Eleceed Act 2\nor Story Stage 20", 20, 20 },
		{ "BOSS RUSH", "START RUSH", "BossRush", "Clear Lookism Act 6\nor Story Stage 10", 10, 12 },
		{ "ARENA / DUELS", "ENTER ARENA", "Duels", "Clear Story Stage 10", 10 },
		{ "SECRET REALM", "EXPLORE", "Realm", "Clear Story Stage 15", 15 },
		{ "FACTION TRIALS", "VIEW TRIALS", "SectTrials", "Clear Story Stage 25", 25 },
	}
	local function cardFor(title: string): any
		return gridFrame:WaitForChild(title):WaitForChild("Card")
	end

	for _, case in cases do
		local title, buttonName, route, requirement, legacyThreshold, actThreshold = table.unpack(case)
		local card = cardFor(title)
		local action = card:WaitForChild(buttonName)
		local pill = card:WaitForChild("LockRequirement")
		expect(pill.Text, requirement, title .. " requirement copy")
		assert(pill.TextSize >= 15, title .. " requirement text size")
		local function checkLock(locked: boolean)
			expect(pill.Visible, locked, title .. " pill visibility")
			expect(action.Text, if locked then "LOCKED" else buttonName, title .. " action text")
			assert(action.Size.Y.Offset * 0.975 >= env.viewport.TOUCH_MIN, title .. " touch height")
			table.clear(env.routes)
			action.Activated.fire()
			expect(env.routes[1], if locked then nil else route, title .. " activation")
			expect(#env.routes, if locked then 0 else 1, title .. " route count")
		end

		player:SetAttribute(campaign, 0)
		player:SetAttribute(legacy, legacyThreshold - 1)
		checkLock(true)
		player:SetAttribute(legacy, legacyThreshold)
		checkLock(false)
		-- The server's legacy rules accept this value through their existing readers.
		player:SetAttribute(legacy, legacyThreshold + 0.5)
		checkLock(false)
		player:SetAttribute(legacy, "999", true)
		table.clear(env.routes)
		action.Activated.fire()
		expect(#env.routes, 0, title .. " click rechecks progress before replication callbacks")
		env.router.onOpen()
		checkLock(true)

		for _, bad in { false, "999", -1, 0 / 0, 0.5 } do
			player:SetAttribute(legacy, bad)
			player:SetAttribute(campaign, bad)
			checkLock(true)
		end
		player:SetAttribute(legacy, nil)
		player:SetAttribute(campaign, nil)
		checkLock(true)
		player:SetAttribute(campaign, if actThreshold then actThreshold - 1 else campaignConfig.TOTAL_ACTS)
		checkLock(true)
		if actThreshold then
			player:SetAttribute(campaign, actThreshold)
			checkLock(false)
			player:SetAttribute(campaign, actThreshold + 0.5)
			checkLock(true)
			player:SetAttribute(campaign, campaignConfig.TOTAL_ACTS + 1)
			checkLock(true)
		end
	end

	for _, progress in { 0, campaignConfig.TOTAL_ACTS } do
		player:SetAttribute(legacy, progress)
		player:SetAttribute(campaign, progress)
		for _, case in
			{
				{ "RIFT TOWER", "CLIMB TOWER", "Tower" },
				{ "DAILY BOUNTIES", "VIEW BOUNTIES", "Bounties" },
				{ "MORE MODES", "COMING SOON" },
			}
		do
			local action = cardFor(case[1]):WaitForChild(case[2])
			expect(action.Text, case[2], case[1] .. " action text")
			expect(action.Interactable, case[3] ~= nil, case[1] .. " interaction")
			table.clear(env.routes)
			action.Activated.fire()
			expect(env.routes[1], case[3], case[1] .. " route")
		end
		table.clear(env.routes)
		story.Activated.fire()
		expect(story.Text, "CONTINUE", "Storyline is always unlocked")
		expect(env.routes[1], "Storyline", "Storyline route")
		local remotes = env.modules[shared .. "/StorylineRemotes.luau"]
		expect(env.playerGui:GetAttribute(remotes.CAMPAIGN_INTENT_ATTRIBUTE), "tower", "Storyline intent")
	end

	local grid = gridFrame:FindFirstChildOfClass("UIGridLayout")
	local function widthOf(size, parentWidth: number): number
		return size.X.Scale * parentWidth + size.X.Offset
	end
	player:SetAttribute(legacy, 0)
	player:SetAttribute(campaign, 0)
	for _, size in { { 390, 844, 2 }, { 360, 780, 2 }, { 320, 568, 2 }, { 844, 390, 4 }, { 1024, 768, 4 } } do
		env.viewport.size = roblox.Vector2.new(size[1], size[2])
		env.viewport.layout()
		expect(grid.FillDirectionMaxCells, size[3], "Mode grid columns")
		expect(
			scroll.CanvasSize.Y.Offset - gridFrame.Position.Y.Offset - gridFrame.Size.Y.Offset,
			4,
			"Grid bottom inset"
		)
		local cardHeight = grid.CellSize.Y.Offset
		local scrollWidth = widthOf(scroll.Size, widthOf(bevel.Size, modal.Size.X.Offset))
		local cardWidth = widthOf(grid.CellSize, widthOf(gridFrame.Size, scrollWidth))
		for _, case in cases do
			local title, buttonName = table.unpack(case)
			local card = cardFor(title)
			local action = card:WaitForChild(buttonName)
			local pill = card:WaitForChild("LockRequirement")
			local context = `{title} at {size[1]}x{size[2]}`
			-- Oswald Semibold at 15px needs up to 124px for the widest line and 46px for two line boxes.
			assert(widthOf(pill.Size, cardWidth) >= 124 * pill.TextSize / 15, context .. " pill width")
			assert(pill.Size.Y.Offset >= 46 * pill.TextSize / 15, context .. " pill height")
			assert(
				pill.Position.Y.Offset + pill.Size.Y.Offset < cardHeight + action.Position.Y.Offset,
				context .. " pill fits above action"
			)
			for _, child in card:GetChildren() do
				if child:IsA("TextLabel") and child ~= pill then
					assert(
						child.Position.Y.Offset + child.Size.Y.Offset <= pill.Position.Y.Offset,
						context .. " text fits above pill"
					)
				end
			end
			expect(-(action.Position.Y.Offset + action.Size.Y.Offset), 6, context .. " card bottom inset")
		end
	end

	local card = cardFor("RAIDS")
	local scale = card:FindFirstChildOfClass("UIScale")
	local sheen = card:WaitForChild("HoverSheen")
	local action = card:WaitForChild("VIEW RAIDS")
	card.MouseEnter.fire()
	assert(scale.Scale > 1 and sheen.Visible, "Hover shows motion and sheen")
	local hoverTween = env.tweens[#env.tweens]
	local input = { UserInputType = roblox.Enum.UserInputType.Touch }
	action.InputBegan.fire(input)
	assert(scale.Scale < 1, "Press squashes card")
	action.InputEnded.fire(input)
	assert(scale.Scale > 1, "Release restores hover scale")
	card.MouseLeave.fire()
	assert(hoverTween.cancelled and hoverTween.destroyed, "Leaving cleans up the sweep")
	for _, disabled in { "FlashingLights", "AbilityEffects" } do
		player:SetAttribute(disabled, false)
		card.MouseEnter.fire()
		assert(scale.Scale > 1 and not sheen.Visible, disabled .. " suppresses sheen")
		player:SetAttribute(disabled, true)
	end
	player:SetAttribute("ReduceMotion", true)
	local before = #env.tweens
	card.MouseEnter.fire()
	action.InputBegan.fire(input)
	expect(scale.Scale, 1, "Reduced motion scale")
	expect(sheen.Visible, false, "Reduced motion sheen")
	expect(#env.tweens, before, "Reduced motion creates no tweens")
end

local function verifyScenery(content: string)
	local env = harness()
	local still = false
	local combat = {
		isReducedMotion = function()
			return still
		end,
	}
	local parent = { CombatVFX = { path = "CombatVFX" }, WaitForChild = function() end }
	env.modules.CombatVFX = combat
	local scenery = env.load(sceneryPath, content, parent)
	expect(scenery.PARTICLE_CAP, 40, "Particle cap")
	expect(scenery.worldIdForBattle("story", true, 12, "W2 Act 6"), "world_lookism", "Campaign world")
	expect(scenery.worldIdForBattle("story", true, 12, "W1 Act 6"), nil, "Mismatched campaign world")
	expect(scenery.worldIdForBattle("idle", false, 1, "", "world_eleceed"), "world_eleceed", "Farm world")
	local stage = env.instance.new("Frame")
	local api = scenery.build(stage, 0.58)
	local sky = stage:WaitForChild("PalaceWall"):WaitForChild("BreachSky")
	local floor = stage:WaitForChild("Floor")
	local air = stage:WaitForChild("AtmosphericVignette")
	local horizon = sky:WaitForChild("HorizonLight")
	local separation = floor:WaitForChild("GroundSeparation")
	local boss = stage:WaitForChild("BossVignette")
	local sparkles = stage:WaitForChild("Sparkles")
	expect(sparkles.ZIndex, 44, "Sparkle layer")
	assert(#sparkles:GetChildren() <= scenery.PARTICLE_CAP and type(api.sparkle) == "function", "Pooled sparkle API")
	for _, layer in { air, horizon, separation, sky:WaitForChild("SkyWash"), floor:WaitForChild("FloorLight") } do
		assert(layer.Visible and layer.ZIndex < 5 and layer:FindFirstChildOfClass("UIGradient"), layer.Name)
	end
	api.setBossWave(true)
	expect(boss:GetChildren()[1].BackgroundTransparency, 0.35, "Boss fade")
	api.setBossWave(false)
	expect(boss:GetChildren()[1].BackgroundTransparency, 1, "Boss reset")
	assert(env.tweens[1].cancelled and env.tweens[1].destroyed, "Boss transition replaces its previous tween")

	local skyGradient = sky:FindFirstChildOfClass("UIGradient")
	local floorGradient = floor:FindFirstChildOfClass("UIGradient")
	local baseSky, baseFloor, baseRim = skyGradient.Color, floorGradient.Color, separation.BackgroundColor3
	local count = #env.instances
	local lastSky = baseSky
	for _, world in { "boxer", "lookism", "unordinary", "eleceed", "tbate", "orv", "sololeveling" } do
		api.setWorld("world_" .. world)
		assert(skyGradient.Color ~= lastSky, world .. " sky identity")
		lastSky = skyGradient.Color
		assert(air.Visible and horizon.Visible and separation.Visible, world .. " stage layers stay visible")
		expect(horizon.BackgroundColor3, separation.BackgroundColor3, world .. " consistent horizon tint")
		expect(#env.instances, count, world .. " reuses every stage instance")
	end
	api.setWorld("missing_world")
	expect(skyGradient.Color, baseSky, "Reset sky")
	expect(floorGradient.Color, baseFloor, "Reset floor")
	expect(separation.BackgroundColor3, baseRim, "Reset horizon")

	local motes = sparkles:GetChildren()
	api.sparkle(roblox.UDim2.fromScale(0.5, 0.5))
	local firstTimer = assert(next(env.timers), "Sparkle hides after its burst")
	local lastMoteTween = env.tweens[#env.tweens]
	expect(motes[#motes].Visible, true, "Full sparkle burst")
	still = true
	api.sparkle(roblox.UDim2.fromScale(0.25, 0.5))
	expect(env.timers[firstTimer], nil, "New sparkle burst cancels the previous timer")
	assert(lastMoteTween.cancelled and lastMoteTween.destroyed, "New burst clears previous mote tweens")
	expect(motes[1].Visible, true, "One sparkle in reduced motion")
	expect(motes[2].Visible, false, "Reduced motion hides extra motes")
	expect(#env.instances, count, "Sparkle reuses the pool")
	local event = assert(next(env.timers))
	assert(coroutine.resume(event))
	expect(motes[1].Visible, false, "Sparkle hides when its burst ends")
end

local function verifyProcedural(hub: string, scenery: string)
	for _, content in { hub, scenery } do
		for _, forbidden in { "RunService", "Heartbeat", "RenderStepped", "PreRender" } do
			assert(not content:find(forbidden, 1, true), "Per-frame scenery or hub work")
		end
	end
	for _, forbidden in { "drawMode", "skyline", "ScenicArt", "local function shape" } do
		assert(not hub:find(forbidden, 1, true), "Prohibited hub art " .. forbidden)
	end
	local lowerHub = hub:lower()
	for _, pattern in { "player[%s_]*level", "squad[%s_]*level", "getattribute[^)\n]*level" } do
		assert(not lowerHub:find(pattern), "Prohibited level gate " .. pattern)
	end
	for _, forbidden in
		{
			"buildSkyline",
			"buildTheme",
			"local block",
			"local window",
			"originalProps",
			"themeContainers",
			"Facade",
			"Rooftop",
			"ShadowSoldier",
			"ManaCrystals",
			"ConstellationPath",
		}
	do
		assert(not scenery:find(forbidden, 1, true), "Prohibited arena prop " .. forbidden)
	end
	-- Every static arena layer is built before setWorld, which only updates its palette.
	local setWorld = assert(scenery:match("setWorld = function(.-)setBossWave = function"))
	assert(
		not setWorld:find("frame(", 1, true) and not setWorld:find("Instance.new", 1, true),
		"Stage rebuild on world change"
	)
end

local scenery = read(sceneryPath)
verifyProcedural(play, scenery)
verifyGates(play)
verifyScenery(scenery)

local function rejectMutation(content: string, needle: string, replacement: string, verify: (string) -> ())
	local first, last = content:find(needle, 1, true)
	assert(first and last, "Missing mutation anchor " .. needle)
	local mutated = content:sub(1, first - 1) .. replacement .. content:sub(last + 1)
	assert(luau.load(mutated), "Mutation must compile")
	local ok = pcall(verify, mutated)
	assert(not ok, "Undetected mutation " .. needle)
end

for _, mutation in
	{
		{ "RaidConfig.rotationHighest(legacy, cleared)", "RaidConfig.rotationHighest(legacy, 0)" },
		{ "BossRushConfig.rotationHighest(legacy, cleared)", "BossRushConfig.rotationHighest(0, cleared)" },
		{ "isUnlocked = DuelConfig.isUnlocked", "isUnlocked = RealmConfig.isUnlocked" },
		{ "isUnlocked = RealmConfig.isUnlocked", "isUnlocked = DuelConfig.isUnlocked" },
		{ "isUnlocked = SectTrialConfig.isUnlocked", "isUnlocked = RaidConfig.isUnlocked" },
		{ "if modeUnlocked(mode, readLegacyProgress(), readCampaignProgress()) then", "if true then" },
		{ 'then "LOCKED" else mode.action', 'then "PLAY" else mode.action' },
		{ "pill.Visible = locked", "pill.Visible = true" },
		{ "Clear Story Stage ", "Requires Story Stage " },
		{
			"GetAttributeChangedSignal(StorylineConfig.STAGE_ATTRIBUTE):Connect(updateLocks)",
			"GetAttributeChangedSignal(StorylineConfig.STAGE_ATTRIBUTE):Connect(updateProgress)",
		},
		{ "updateProgress()\n\tupdateLocks()\nend)", "updateProgress()\nend)" },
		{ "updateProgress()\n\tupdateLocks()\n\tlayout()", "updateProgress()\n\tlayout()" },
		{ "PanelRouter.open(StorylineRemotes.PANEL_NAME)", 'PanelRouter.open("Tower")' },
	}
do
	rejectMutation(play, mutation[1], mutation[2], verifyGates)
end
for _, mutation in
	{
		{ '"AtmosphericVignette"', '"SkyEdges"' },
		{ '"HorizonLight"', '"Horizon"' },
		{ '"GroundSeparation"', '"FloorRim"' },
		{ "PARTICLE_CAP = 40", "PARTICLE_CAP = 41" },
		{ "rim.BackgroundColor3 = theme.accent", "rim.Visible = false" },
	}
do
	rejectMutation(scenery, mutation[1], mutation[2], verifyScenery)
end
for _, addition in { 'player:GetAttribute("SquadLevel")', "local function drawMode() end" } do
	rejectMutation(play, "--!strict", "--!strict\n" .. addition, function(mutated)
		verifyProcedural(mutated, scenery)
	end)
end
for _, addition in { 'game:GetService("RunService")', "local function buildSkyline() end" } do
	rejectMutation(scenery, "--!strict", "--!strict\n" .. addition, function(mutated)
		verifyProcedural(play, mutated)
	end)
end

print("playhubsettings: settings, server-aligned mode gates, five layouts, layered scenery, and 22 mutations verified")
