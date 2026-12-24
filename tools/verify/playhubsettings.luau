--!strict

-- selene: allow(incorrect_standard_library_use)
local fs = require("@lune/fs")
-- selene: allow(incorrect_standard_library_use)
local luau = require("@lune/luau")

local root = "src/ReplicatedStorage"
local shared = root .. "/Shared"
local clients = "src/StarterPlayer/StarterPlayerScripts"
local settingsPath = shared .. "/ClientSettings.luau"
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

	function store:SetAttribute(key: string, value: any)
		if attributes[key] ~= value then
			attributes[key] = value
			for callback in listeners[key] or {} do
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

for _, path in { settingsPath, playPath, uiPath } do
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
		"action.Activated:Connect(function() PanelRouter.open(route)",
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

print(
	"playhubsettings: settings defaults, toggles, audio polarity, subscriptions, panel routes, and UI contracts verified"
)
