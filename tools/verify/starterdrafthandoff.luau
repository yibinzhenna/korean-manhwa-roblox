-- Headless checks for the draft's offer, dismissal, recovery, and Tower handoff.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local scriptRoot = "src/StarterPlayer/StarterPlayerScripts"
local draftSource = fs.readFile(`{scriptRoot}/StarterDraftUI.client.luau`)
local arenaSource = fs.readFile(`{scriptRoot}/MurimArenaUI.client.luau`)
local draft = assert(string.match(draftSource, "%-%- Panel registration & auto%-open handoff.-\n(.+)"))
local tower = assert(string.match(arenaSource, "(local openedInitialTower = false.-)\nPanelRouter%.onChanged"))

local function fixture()
	local active = "Battle"
	local changed = {}
	local panels = {}
	local signals = {}
	local attributes = { OnboardingStep = 0, StarterDraftStatus = "pending" }
	local function listen(name, callback)
		signals[name] = callback
	end
	local function emit(name, ...)
		if signals[name] then
			signals[name](...)
		end
	end
	local router = {
		NONE = "Battle",
		current = function()
			return active
		end,
		isOpen = function(name)
			return active == name
		end,
		register = function(name, panel)
			panels[name] = panel
		end,
		onChanged = function(listener)
			table.insert(changed, listener)
		end,
	}
	router.open = function(name)
		if active == name then
			return
		end
		active = name
		if panels[name] then
			panels[name].onOpen()
		end
		for _, listener in changed do
			listener(name)
		end
	end
	router.close = function(name)
		if active == name then
			router.open(router.NONE)
		end
	end
	local function setAttribute(name, value)
		attributes[name] = value
		emit(name)
	end
	local player = {
		GetAttribute = function(_, name)
			return attributes[name]
		end,
		GetAttributeChangedSignal = function(_, name)
			return {
				Connect = function(_, callback)
					listen(name, callback)
				end,
			}
		end,
	}
	local keyEscape = {}
	local screenGui, closeButton, backdrop = {}, {}, {}
	local button
	local viewportClass, safeWidth, safeLeft, topbarEdge = "desktop", 1280, 0, 1280
	local requests = {}
	local remotes = {
		Action = {
			FireServer = function(_, action)
				table.insert(requests, action)
			end,
		},
		Sync = {
			OnClientEvent = {
				Connect = function(_, callback)
					listen("sync", callback)
				end,
			},
		},
	}
	local function noop() end
	local common = {
		IntroGate = {
			ATTRIBUTE = "IntroFinished",
			FIRST_PLAY_STEP = 1,
			isOpen = function()
				return attributes.IntroFinished == true
			end,
		},
		PanelRouter = router,
		player = player,
	}
	local draftEnv = table.clone(common)
	draftEnv.PANEL_NAME = "StarterDraft"
	draftEnv.Actions = { Sync = "Sync" }
	draftEnv.StarterDraftRemotes = {
		ACTION = "Action",
		SYNC = "Sync",
		getRemote = function(name)
			return remotes[name]
		end,
	}
	draftEnv.UserInputService = {
		InputBegan = {
			Connect = function(_, callback)
				listen("key", callback)
			end,
		},
	}
	draftEnv.Enum = { KeyCode = { Escape = keyEscape } }
	draftEnv.task = {
		spawn = function(callback)
			callback()
		end,
	}
	draftEnv.Vector2 = roblox.Vector2
	draftEnv.UDim2 = roblox.UDim2
	draftEnv.Viewport = {
		TOUCH_MIN = 44,
		GAP_MIN = 8,
		class = function()
			return viewportClass
		end,
		safeSize = function()
			return roblox.Vector2.new(safeWidth, 390)
		end,
		insets = function()
			return { left = safeLeft }
		end,
		topbar = function()
			return { Max = { X = topbarEdge } }
		end,
		onChanged = function(callback)
			listen("resize", callback)
		end,
	}
	draftEnv.screenGui = screenGui
	draftEnv.closeButton = closeButton
	draftEnv.backdrop = backdrop
	draftEnv.makeButton = function(parent, text, _, click)
		assert(parent == screenGui and text == "Starter Draft", "recovery stays outside the scaled phone/desktop panel")
		button = { click = click }
		return button
	end
	draftEnv.updateScale = noop
	draftEnv.render = noop
	luau.load("local offered = false\n" .. draft, { environment = draftEnv })()

	local towerEnv = table.clone(common)
	towerEnv.OnboardingConfig = { ATTRIBUTE = "OnboardingStep" }
	towerEnv.StarterDraftConfig = { ATTRIBUTE = "StarterDraftStatus" }
	towerEnv.TOWER_HUB_PANEL = "TowerHub"
	local function watchTower(name, callback)
		local previous = signals[name]
		listen(name, function()
			if previous then
				previous()
			end
			callback()
		end)
	end
	towerEnv.watchTower = watchTower
	luau.load(tower .. [[

PanelRouter.onChanged(tryOpenInitialTower)
for _, name in { IntroGate.ATTRIBUTE, OnboardingConfig.ATTRIBUTE, StarterDraftConfig.ATTRIBUTE } do
	watchTower(name, tryOpenInitialTower)
end
]], { environment = towerEnv })()
	return {
		active = router.current,
		route = router.open,
		status = attributes,
		button = button,
		requests = requests,
		set = setAttribute,
		sync = function(status, autoOpen)
			emit("sync", { status = status, autoOpen = autoOpen })
		end,
		dismiss = function(how)
			if how == "Escape" then
				emit("key", { KeyCode = keyEscape }, false)
			else
				local closer = if how == "backdrop" then backdrop else closeButton
				assert(table.find(panels.StarterDraft.close, closer), `{how} closes through PanelRouter`)
				router.close("StarterDraft")
			end
		end,
		resize = function(class, width, left, edge)
			viewportClass, safeWidth, safeLeft, topbarEdge = class, width, left, edge
			emit("resize")
		end,
	}
end

for _, how in { "Escape", "backdrop", "close button" } do
	local run = fixture()
	run.route("Heroes")
	run.sync("pending")
	run.set("OnboardingStep", 1)
	run.set("IntroFinished", true)
	assert(run.active() == "Heroes" and not run.button.Visible, "the draft must not interrupt another panel")
	run.route("Battle")
	assert(run.active() == "StarterDraft" and not run.button.Visible, "the first offer retries when the panel closes")
	run.dismiss(how)
	assert(
		run.active() == "Battle" and run.button.Visible,
		"dismissal exposes a way back without automatically reopening"
	)
	assert(#run.requests == 1 and run.status.StarterDraftStatus == "pending", "dismissal only changes the local panel")
	run.sync("pending", true)
	assert(run.active() == "Battle", "a repeated offer must respect the player's dismissal")
	run.route("Heroes")
	assert(not run.button.Visible, "the recovery shortcut hides behind other panels")
	run.route("Battle")
	assert(run.button.Visible and run.active() == "Battle", "returning to the arena keeps the shortcut")
	run.button.click()
	assert(run.active() == "StarterDraft" and not run.button.Visible, "the shortcut reopens the saved draft")
	local result = if how == "Escape" then "claimed" else "skipped"
	run.set("StarterDraftStatus", result)
	run.sync(result)
	if result == "claimed" then
		assert(run.active() == "StarterDraft", "Tower must wait while the claim receipt is visible")
		run.dismiss(how)
	end
	assert(run.active() == "TowerHub" and not run.button.Visible, "claim and skip both hand off to Tower")
	run.route("Battle")
	assert(run.active() == "Battle" and not run.button.Visible, "Tower opens once and resolution removes the shortcut")
	assert(run.requests[1] == "Sync" and #run.requests == 1, "recovery sends no claim, reroll, or skip")
end

local rejoin = fixture()
rejoin.set("OnboardingStep", 3)
rejoin.set("IntroFinished", true)
assert(rejoin.active() == "Battle", "the intro gate waits for the authoritative draft status")
rejoin.sync("pending")
assert(rejoin.active() == "StarterDraft", "a pending draft is offered when its snapshot arrives on rejoin")

local layout = fixture()
for _, screen in
	{
		{ "desktop", 1280, 0, 1280 },
		{ "phone", 844, 0, 844 },
		{ "phone", 736, 52, 780 },
		{ "phone", 390, 0, 390 },
	}
do
	local class, width, left, edge = screen[1], screen[2], screen[3], screen[4]
	layout.resize(class, width, left, edge)
	local size, position = layout.button.Size, layout.button.Position
	local right = position.X.Scale * width + position.X.Offset
	assert(size.Y.Offset >= 44 and size.X.Offset >= 44, "shortcut meets rendered touch minimum")
	assert(right <= width - 8 and right - size.X.Offset >= 8, "shortcut stays inside the safe area")
	if class == "phone" then
		assert(position.Y.Offset + size.Y.Offset <= 56, "phone shortcut stays above the compact wallet")
	end
end

print("starter draft: deferred offer, dismiss/reopen, claim/skip-to-Tower, and native touch bounds verified")
