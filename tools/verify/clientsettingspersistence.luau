--!strict

-- selene: allow(incorrect_standard_library_use)
local fs = require("@lune/fs")
-- selene: allow(incorrect_standard_library_use)
local luau = require("@lune/luau")
-- selene: allow(incorrect_standard_library_use)
local roblox = require("@lune/roblox")

local paths = {
	settings = "src/ReplicatedStorage/Shared/ClientSettings.luau",
	schema = "src/ServerScriptService/Persistence/ProfileSchema.luau",
	service = "src/ServerScriptService/ClientSettingsService.server.luau",
	ui = "src/StarterPlayer/StarterPlayerScripts/SettingsUI.client.luau",
}
local sources: { [string]: string } = {}
for key, path in paths do
	sources[key] = fs.readFile(path)
end

local DEFAULTS = table.freeze({
	BattleSpeed = 1,
	ScreenShake = true,
	DamageNumbers = true,
	AbilityEffects = true,
	FlashingLights = true,
	BgmEnabled = true,
	SfxEnabled = true,
})
local NAN = 0 / 0
local checks = 0

local function check(condition: any, label: string)
	checks += 1
	assert(condition, "[settings] " .. label)
end

local function snapshotMatches(actual: any, patch: { [string]: any }?): boolean
	if typeof(actual) ~= "table" then
		return false
	end
	local expected: { [string]: any } = table.clone(DEFAULTS) :: any
	for key, value in patch or {} do
		expected[key] = value
	end
	for key, value in expected do
		if actual[key] ~= value then
			return false
		end
	end
	for key in actual do
		if expected[key] == nil then
			return false
		end
	end
	return true
end

local function signal(): any
	local listeners: { (...any) -> () } = {}
	return {
		Connect = function(_, callback: (...any) -> ())
			table.insert(listeners, callback)
		end,
		listenerCount = function()
			return #listeners
		end,
		fire = function(...: any)
			for _, callback in listeners do
				callback(...)
			end
		end,
	}
end

local function node(name: string, parent: any, path: string?): any
	local instance: any = setmetatable({
		Name = name,
		path = path,
		FindFirstChild = function(self: any, child: string): any
			return rawget(self, child)
		end,
		WaitForChild = function(self: any, child: string, timeout: number): any
			assert(timeout > 0, "client remote waits must have a timeout")
			return rawget(self, child)
		end,
	}, {
		__newindex = function(self: any, key: string, value: any)
			if key == "Parent" and value then
				value[self.Name] = self
			end
			rawset(self, key, value)
		end,
	})
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function mount(dir: string, parent: any)
	for _, entry in fs.readDir(dir) do
		local path = `{dir}/{entry}`
		if fs.isDir(path) then
			mount(path, node(entry, parent))
		else
			local name = string.match(entry, "^([^%.]+)%.luau$")
			if name then
				node(name, parent, path)
			end
		end
	end
end

local function makePlayer(players: any): any
	local attributes: { [string]: any } = {}
	local signals: { [string]: any } = {}
	return {
		Parent = players,
		GetAttribute = function(_, key: string): any
			return attributes[key]
		end,
		SetAttribute = function(_, key: string, value: any)
			if attributes[key] ~= value then
				attributes[key] = value
				if signals[key] then
					signals[key].fire()
				end
			end
		end,
		GetAttributeChangedSignal = function(_, key: string): any
			signals[key] = signals[key] or signal()
			return signals[key]
		end,
	}
end

local function makeWorld(overrides: { [string]: string })
	local now = 10
	local pending: { { deadline: number, timer: thread } } = {}
	local remoteWaits: { [string]: number } = {}
	local tasks = {
		spawn = function(callback: (...any) -> (), ...: any)
			coroutine.wrap(callback)(...)
		end,
		delay = function(seconds: number, callback: () -> ()): thread
			local timer = coroutine.create(callback)
			table.insert(pending, { deadline = now + seconds, timer = timer })
			return timer
		end,
		cancel = function(timer: thread)
			coroutine.close(timer)
		end,
	}
	local function advance(seconds: number)
		local untilTime = now + seconds
		while true do
			local nextIndex: number? = nil
			local nextTime = untilTime
			for index, job in pending do
				if job.deadline <= nextTime then
					nextIndex, nextTime = index, job.deadline
				end
			end
			if not nextIndex then
				break
			end
			now = nextTime
			local job = table.remove(pending, nextIndex)
			if coroutine.status(job.timer) ~= "dead" then
				local ok, err = coroutine.resume(job.timer)
				assert(ok, err)
			end
		end
		now = untilTime
	end

	local storage = node("ReplicatedStorage", nil)
	local server = node("ServerScriptService", nil)
	mount("src/ReplicatedStorage", storage)
	mount("src/ServerScriptService", server)
	local players: any = { PlayerAdded = signal(), PlayerRemoving = signal() }
	local present: { any } = {}
	players.GetPlayers = function()
		return present
	end
	local profiles: { [any]: any } = {}
	local instance = {
		new = function(className: string): any
			local remote = node(className, nil)
			remote.IsA = function(_, name: string)
				return className == name
			end
			if className == "RemoteEvent" then
				remote.OnServerEvent = signal()
				remote.OnClientEvent = signal()
				remote.sent = {}
				remote.updates = {}
				remote.FireClient = function(_, player: any, snapshot: any)
					table.insert(remote.sent, { player = player, snapshot = snapshot })
					if player == players.LocalPlayer then
						remote.OnClientEvent.fire(snapshot)
					end
				end
				remote.FireServer = function(_, snapshot: any)
					table.insert(remote.updates, snapshot)
					remote.OnServerEvent.fire(players.LocalPlayer, snapshot)
				end
			elseif className == "Folder" then
				local waitForChild = remote.WaitForChild
				remote.WaitForChild = function(self: any, name: string, timeout: number): any
					local delay = remoteWaits[name]
					if delay then
						local waiting = coroutine.running()
						tasks.delay(delay, function()
							local ok, err = coroutine.resume(waiting)
							assert(ok, err)
						end)
						coroutine.yield()
					end
					return waitForChild(self, name, timeout)
				end
			end
			return remote
		end,
	}
	local services: { [string]: any } = { Players = players, ReplicatedStorage = storage }
	local loaded: { [string]: any } = {}
	local function run(source: string, name: string, scriptNode: any, extra: { [string]: any }?): any
		local environment = {
			game = {
				GetService = function(_, key: string)
					return services[key]
				end,
			},
			script = scriptNode,
			require = function(target: any)
				if target == server.Persistence.PlayerData then
					return {
						waitForProfile = function(player: any)
							return profiles[player]
						end,
					}
				end
				assert(target and target.path, "expected a module")
				if not loaded[target.path] then
					loaded[target.path] =
						run(overrides[target.path] or fs.readFile(target.path), target.path, target, nil)
				end
				return loaded[target.path]
			end,
			Instance = instance,
			task = tasks,
			os = setmetatable({
				clock = function()
					return now
				end,
			}, { __index = os }),
			Color3 = roblox.Color3,
		}
		for key, value in extra or {} do
			(environment :: any)[key] = value
		end
		return luau.load(source, { debugName = name, environment = environment })()
	end

	local settings =
		run(overrides[paths.settings] or sources.settings, paths.settings, storage.Shared.ClientSettings, nil)
	loaded[paths.settings] = settings
	local schema = run(overrides[paths.schema] or sources.schema, paths.schema, server.Persistence.ProfileSchema, nil)

	return {
		settings = settings,
		schema = schema,
		players = players,
		present = present,
		profiles = profiles,
		storage = storage,
		advance = advance,
		delay = tasks.delay,
		remoteWaits = remoteWaits,
		boot = function()
			run(overrides[paths.service] or sources.service, paths.service, { Parent = server }, nil)
		end,
		startClient = function()
			-- Run the actual persistence setup and toggle callbacks without mounting the panel.
			local source = overrides[paths.ui] or sources.ui
			local persistence = assert(string.match(source, "(local SAVE_DELAY.-)local playerGui"))
			local controls = assert(string.match(source, "(type RowSpec.-)local function bar"))
			local setup = assert(string.match(source, "task%.spawn%(connectSettingsPersistence%)"))
			return run(persistence .. controls .. setup .. "\nreturn { gameSettings, audioSettings }", paths.ui, nil, {
				ClientSettings = settings,
				Players = players,
				ReplicatedStorage = storage,
			})
		end,
	}
end

local function verifySettings(world: any)
	local settings = world.settings
	check(snapshotMatches(settings.sanitize(nil)), "missing settings default")
	for _, raw in { 3, "settings", true, false } do
		check(snapshotMatches(settings.sanitize(raw)), "non-table settings default")
	end
	local raw = table.freeze({ BattleSpeed = 2, ScreenShake = false, extra = true })
	local clean = settings.sanitize(raw)
	check(snapshotMatches(clean, { BattleSpeed = 2, ScreenShake = false }), "partial settings fill defaults")
	check(clean ~= raw and clean ~= settings.DEFAULTS and raw.extra, "sanitizer returns a fresh table")
	check(snapshotMatches(settings.DEFAULTS), "defaults stay intact")
	for _, speed in { 0, 3, 1.5, "2", true, NAN, math.huge, -math.huge } do
		check(snapshotMatches(settings.sanitize({ BattleSpeed = speed })), "invalid speed defaults")
	end
	check(
		snapshotMatches(settings.sanitize({
			ScreenShake = 1,
			DamageNumbers = "false",
			AbilityEffects = {},
			FlashingLights = NAN,
			BgmEnabled = 0,
			SfxEnabled = "true",
			[1] = "extra",
		})),
		"corrupt fields and extra keys are dropped"
	)

	local target = makePlayer(world.players)
	local patch = {
		BattleSpeed = 2,
		ScreenShake = false,
		DamageNumbers = false,
		AbilityEffects = false,
		FlashingLights = false,
		BgmEnabled = false,
		SfxEnabled = true,
	}
	check(snapshotMatches(settings.applySnapshot(patch, target), patch), "applying returns sanitized settings")
	check(snapshotMatches(settings.getAll(target), patch), "attribute snapshot round trip")
	for _, key in { "BattleSpeed", "ScreenShake", "DamageNumbers", "AbilityEffects", "FlashingLights" } do
		check(target:GetAttribute(key) == patch[key], "game attribute " .. key)
	end
	check(target:GetAttribute("MurimAudioBGMMuted") == true, "BGM mute attribute polarity")
	check(target:GetAttribute("MurimAudioSFXMuted") == false, "SFX mute attribute polarity")
	world.players.LocalPlayer = target
	check(
		snapshotMatches(settings.applySnapshot({ SfxEnabled = false, BattleSpeed = 3 }), { SfxEnabled = false }),
		"invalid apply falls back"
	)
	check(target:GetAttribute("MurimAudioBGMMuted") == false, "BGM re-enables through LocalPlayer")
	check(target:GetAttribute("MurimAudioSFXMuted") == true, "SFX mutes through LocalPlayer")
end

local function verifySchema(world: any)
	local schema = world.schema
	check(schema.VERSION == 1, "schema stays at version 1")
	local defaults = schema.createDefault()
	check(snapshotMatches(defaults.clientSettings), "new profile defaults")
	check(defaults.clientSettings ~= schema.createDefault().clientSettings, "profile defaults are independent")
	check(snapshotMatches(schema.migrate({}).clientSettings), "empty profile migration defaults")

	local legacy, writable = schema.migrate({ version = 1, coins = 81, spiritStonesPurchased = 12, futureKey = { 37 } })
	check(snapshotMatches(legacy.clientSettings), "legacy profile migration defaults")
	check(writable and legacy.coins == 81 and legacy.spiritStonesPurchased == 12, "legacy balances and writability")
	check(legacy.futureKey[1] == 37, "other top-level keys still carry through")
	check(snapshotMatches(schema.migrate({ clientSettings = "bad" }).clientSettings), "corrupt persisted settings")
	local migrated = schema.migrate({
		clientSettings = { BattleSpeed = 2, BgmEnabled = false, SfxEnabled = 0, extra = true, [3] = false },
	})
	local want = { BattleSpeed = 2, BgmEnabled = false }
	check(snapshotMatches(migrated.clientSettings, want), "partial persisted settings sanitized")
	local copy = schema.clone(migrated)
	check(snapshotMatches(copy.clientSettings, want), "clone preserves settings")
	check(copy.clientSettings ~= migrated.clientSettings, "clone copies settings")
end

local function verifyService(world: any)
	local profile = world.schema.migrate({ clientSettings = { BattleSpeed = 2, BgmEnabled = false } })
	local player = makePlayer(world.players)
	world.profiles[player] = profile
	table.insert(world.present, player)
	local folder = node("Remotes", world.storage)
	world.boot()
	local sync, update = folder.ClientSettingsSync, folder.ClientSettingsUpdate
	check(#sync.sent == 1 and sync.sent[1].player == player, "already present player receives sync")
	check(sync.sent[1].snapshot ~= profile.clientSettings, "sync sends a copy")
	check(snapshotMatches(sync.sent[1].snapshot, { BattleSpeed = 2, BgmEnabled = false }), "sync sends saved settings")
	check(player:GetAttribute("MurimAudioBGMMuted") == true, "server hydrates AudioManager mute")
	check(
		snapshotMatches(world.settings.getAll(player), { BattleSpeed = 2, BgmEnabled = false }),
		"server hydrates attributes"
	)

	local missing = makePlayer(world.players)
	world.players.PlayerAdded.fire(missing)
	update.OnServerEvent.fire(missing, { ScreenShake = false })
	check(#sync.sent == 1 and missing:GetAttribute("ScreenShake") == nil, "unloaded player ignored")

	local function reject(payload: any, label: string)
		local before = profile.clientSettings
		-- Rejections must leave both the stored settings and the attributes untouched.
		player:SetAttribute("AbilityEffects", false)
		local ok = pcall(update.OnServerEvent.fire, player, payload)
		check(ok and profile.clientSettings == before and player:GetAttribute("AbilityEffects") == false, label)
		player:SetAttribute("AbilityEffects", true)
	end

	reject(nil, "reject non-table payload")
	reject("settings", "reject non-table payload")
	reject(2, "reject non-table payload")
	reject({}, "reject empty payload")
	reject({ [1] = true, ScreenShake = false }, "reject non-string key")
	reject({ Unknown = true, ScreenShake = false }, "reject unknown key atomically")
	reject({ ScreenShake = false, BgmEnabled = "false" }, "reject wrong boolean type atomically")
	reject({ BattleSpeed = "2", ScreenShake = false }, "reject wrong speed type")
	reject({ BattleSpeed = 3, ScreenShake = false }, "reject invalid speed")
	reject({ BattleSpeed = NAN, ScreenShake = false }, "reject NaN speed")
	reject({ BattleSpeed = math.huge, ScreenShake = false }, "reject infinite speed")

	local beforeUpdate = profile.clientSettings
	update.OnServerEvent.fire(player, { ScreenShake = false, SfxEnabled = false })
	local merged = { BattleSpeed = 2, BgmEnabled = false, ScreenShake = false, SfxEnabled = false }
	check(
		profile.clientSettings ~= beforeUpdate and snapshotMatches(profile.clientSettings, merged),
		"valid patch merges"
	)
	check(snapshotMatches(world.settings.getAll(player), merged), "valid patch reflects attributes")
	check(#sync.sent == 1, "updates do not echo sync")

	update.OnServerEvent.fire(player, { DamageNumbers = false })
	check(profile.clientSettings.DamageNumbers == true, "rate limit per player")

	local other = makePlayer(world.players)
	local otherProfile = world.schema.createDefault()
	world.profiles[other] = otherProfile
	world.players.PlayerAdded.fire(other)
	check(#sync.sent == 2 and sync.sent[2].player == other, "PlayerAdded hydrates")
	update.OnServerEvent.fire(other, { DamageNumbers = false })
	check(otherProfile.clientSettings.DamageNumbers == false, "independent rate limit per player")

	world.advance(0.25)
	player:SetAttribute("AbilityEffects", false)
	beforeUpdate = profile.clientSettings
	update.OnServerEvent.fire(player, { BattleSpeed = 2 })
	check(profile.clientSettings == beforeUpdate, "identical patch leaves profile table intact")
	check(player:GetAttribute("AbilityEffects") == true, "identical patch reflects stored attributes")

	world.advance(0.25)
	world.players.PlayerRemoving.fire(player)
	update.OnServerEvent.fire(player, { ScreenShake = true })
	check(profile.clientSettings.ScreenShake == false, "PlayerRemoving clears profile reference")

	-- Reuse the same mock Player to observe stale rate state independently of its profile reference.
	update.OnServerEvent.fire(other, { ScreenShake = false })
	world.players.PlayerRemoving.fire(other)
	world.players.PlayerAdded.fire(other)
	update.OnServerEvent.fire(other, { ScreenShake = true })
	check(otherProfile.clientSettings.ScreenShake == true, "PlayerRemoving clears rate limit")
end

local function verifyUI(source: string)
	for _, name in { "ClientSettingsSync", "ClientSettingsUpdate" } do
		check(string.find(source, `WaitForChild("{name}", 5)`, 1, true), "bounded wait for " .. name)
	end
	local _, sendCount = string.gsub(source, ":FireServer%(", "")
	check(sendCount == 1, "one remote send site")
	check(string.find(source, "task.delay(SAVE_DELAY, function()", 1, true), "remote sends are debounced")
	check(string.find(source, "toggle.button.Activated:Connect(spec.toggle)", 1, true), "toggle callbacks connected")
	check(
		string.find(source, "ClientSettings.onChanged(row.key, updateToggles)", 1, true),
		"attributes refresh controls"
	)
end

local function makeSyncFirstPlayer(world: any): any
	local player = makePlayer(world.players)
	local setAttribute = player.SetAttribute
	function player:SetAttribute(key: string, value: any)
		if key == world.settings.HYDRATED_ATTRIBUTE then
			world.delay(1, function()
				setAttribute(self, key, value)
			end)
		else
			setAttribute(self, key, value)
		end
	end
	return player
end

local function verifyRoundTrip(world: any)
	world.boot()
	local sync, update = world.storage.Remotes.ClientSettingsSync, world.storage.Remotes.ClientSettingsUpdate
	local player = makeSyncFirstPlayer(world)
	world.players.LocalPlayer = player
	-- The UI starts with the attributes it can read before the load completes.
	player:SetAttribute("DamageNumbers", false)
	local controls = world.startClient()
	local profile = world.schema.migrate({
		clientSettings = { BattleSpeed = 2, ScreenShake = false, BgmEnabled = false },
	})
	world.profiles[player] = profile
	world.players.PlayerAdded.fire(player)
	check(
		snapshotMatches(world.settings.getAll(), { BattleSpeed = 2, ScreenShake = false, BgmEnabled = false }),
		"client hydrates"
	)
	world.advance(0.6)
	check(#update.updates == 0, "hydration sends no update")

	controls[1][2].toggle()
	world.advance(0.2)
	controls[1][2].toggle()
	world.advance(0.6)
	check(#update.updates == 0, "net zero clicks send no update")

	controls[1][1].toggle() -- BattleSpeed
	controls[1][2].toggle() -- ScreenShake
	world.advance(0.3)
	controls[2][1].toggle() -- BGM
	controls[2][2].toggle() -- SFX
	check(#update.updates == 0, "no synchronous remote calls on click")
	world.advance(0.45)
	check(#update.updates == 0, "rapid clicks extend debounce")
	world.advance(0.06)
	check(#update.updates == 1, "rapid clicks send exactly one batch")
	local saved = { SfxEnabled = false }
	check(snapshotMatches(update.updates[1], saved), "batch sends full snapshot")
	check(snapshotMatches(profile.clientSettings, saved), "batch updates live profile")

	world.players.PlayerRemoving.fire(player)
	local reloaded = world.schema.migrate(world.schema.clone(profile))
	local nextPlayer = makePlayer(world.players)
	world.profiles[nextPlayer] = reloaded
	world.players.LocalPlayer = nil
	world.players.PlayerAdded.fire(nextPlayer)
	world.players.LocalPlayer = nextPlayer
	local reloadedControls = world.startClient() -- The new client can start after the Sync event has already fired.
	check(snapshotMatches(sync.sent[2].snapshot, saved), "reload sync matches saved snapshot")
	check(snapshotMatches(world.settings.getAll(), saved), "reload attributes match saved snapshot")
	check(nextPlayer:GetAttribute("MurimAudioBGMMuted") == false, "reload restores BGM enabled")
	check(nextPlayer:GetAttribute("MurimAudioSFXMuted") == true, "reload restores SFX muted")
	world.advance(0.6)
	check(#update.updates == 1, "already hydrated attributes send no update")
	reloadedControls[1][1].toggle()
	world.advance(0.6)
	check(#update.updates == 2 and reloaded.clientSettings.BattleSpeed == 2, "already hydrated attributes enable saves")
end

local function verifyPendingEdit(world: any)
	world.boot()
	local player = makeSyncFirstPlayer(world)
	world.players.LocalPlayer = player
	local controls = world.startClient()
	controls[1][3].toggle() -- DamageNumbers
	world.advance(0.6)
	check(#world.storage.Remotes.ClientSettingsUpdate.updates == 0, "edits wait for profile hydration")
	local profile = world.schema.migrate({ clientSettings = { BgmEnabled = false } })
	world.profiles[player] = profile
	world.players.PlayerAdded.fire(player)
	world.advance(0.6)
	check(
		snapshotMatches(profile.clientSettings, { BgmEnabled = false, DamageNumbers = false }),
		"late hydration keeps pending edits"
	)
end

local function verifyMissedSync(world: any, editBeforeHydration: boolean?)
	world.boot()
	world.remoteWaits.ClientSettingsSync = 2
	world.remoteWaits.ClientSettingsUpdate = 1
	local remotes = world.storage.Remotes
	local sync, update = remotes.ClientSettingsSync, remotes.ClientSettingsUpdate
	local player = makePlayer(world.players)
	world.players.LocalPlayer = player
	local controls = world.startClient()
	local saved = { BattleSpeed = 1, ScreenShake = false, BgmEnabled = false }
	local profile = world.schema.migrate({ clientSettings = saved })

	if editBeforeHydration then
		controls[1][1].toggle() -- The client writes BattleSpeed while the profile is still loading.
		check(
			player:GetAttribute(world.settings.HYDRATED_ATTRIBUTE) == nil,
			"local battle speed edit does not mark hydration"
		)
	end
	world.advance(0.75)
	check(#update.updates == 0, "pending edits wait for readiness")
	world.profiles[player] = profile
	world.players.PlayerAdded.fire(player)
	check(#sync.sent == 1 and sync.OnClientEvent.listenerCount() == 0, "server sync precedes client listener")

	if editBeforeHydration then
		saved.BattleSpeed = 2
		check(snapshotMatches(world.settings.getAll(), saved), "attribute hydration keeps pending edits in UI")
	end
	world.advance(2.25)
	check(sync.OnClientEvent.listenerCount() == 1, "client connects after missed sync")
	if not editBeforeHydration then
		world.advance(0.6)
		check(#update.updates == 0, "attribute hydration sends no update")
		controls[1][1].toggle()
		saved.BattleSpeed = 2
	end

	world.advance(0.49)
	check(#update.updates == 0, "missed sync save still waits for debounce")
	world.advance(0.02)
	check(#update.updates == 1, "missed sync sends exactly one update")
	check(snapshotMatches(update.updates[1], saved), "missed sync update merges hydrated values")
	check(snapshotMatches(profile.clientSettings, saved), "missed sync update reaches profile")
	world.advance(0.6)
	check(#update.updates == 1, "missed sync does not repeat save")
end

local function verifyMissedSyncWithPendingEdit(world: any)
	verifyMissedSync(world, true)
end

verifySettings(makeWorld({}))
verifySchema(makeWorld({}))
verifyService(makeWorld({}))
verifyUI(sources.ui)
verifyRoundTrip(makeWorld({}))
verifyPendingEdit(makeWorld({}))
verifyMissedSync(makeWorld({}))
verifyMissedSyncWithPendingEdit(makeWorld({}))
local positiveChecks = checks

local function replace(source: string, before: string, after: string): string
	local first, last = string.find(source, before, 1, true)
	assert(first and last, "mutation target missing: " .. before)
	return string.sub(source, 1, first - 1) .. after .. string.sub(source, last + 1)
end

local mutations = 0
local function detects(file: string, before: string, after: string, verify: (any) -> (), expectedFailure: string)
	local mutated = replace(sources[file], before, after)
	local ok, err = pcall(function()
		verify(makeWorld({ [paths[file]] = mutated }))
	end)
	assert(
		not ok and string.find(tostring(err), "[settings] " .. expectedFailure, 1, true),
		`mutation must fail on "{expectedFailure}", got {tostring(err)}`
	)
	mutations += 1
end

detects("schema", "VERSION = 1", "VERSION = 2", verifySchema, "schema stays at version 1")
detects("schema", "clientSettings = table.clone(ClientSettings.DEFAULTS),", "", verifySchema, "new profile defaults")
detects(
	"schema",
	"clientSettings = ClientSettings.sanitize(data.clientSettings),",
	"",
	verifySchema,
	"empty profile migration defaults"
)
detects(
	"schema",
	"ClientSettings.sanitize(data.clientSettings)",
	"data.clientSettings or table.clone(ClientSettings.DEFAULTS)",
	verifySchema,
	"corrupt persisted settings"
)
detects("settings", "then value else defaults[key]", "then value else nil", verifySettings, "missing settings default")
detects(
	"settings",
	"attributes.BgmMuted, not enabled",
	"attributes.BgmMuted, enabled",
	verifySettings,
	"attribute snapshot round trip"
)
detects(
	"settings",
	"value == 1 or value == 2",
	"value == 1 or value == 2 or value == 3",
	verifyService,
	"reject invalid speed"
)
detects("settings", " and rawget(defaults, key) ~= nil", "", verifyService, "reject unknown key atomically")
detects("service", ' or typeof(payload) ~= "table"', "", verifyService, "reject non-table payload")
detects("service", "if next(patch) == nil then\n\t\treturn\n\tend", "", verifyService, "reject empty payload")
detects("service", "local UPDATE_INTERVAL = 0.25", "local UPDATE_INTERVAL = 0", verifyService, "rate limit per player")
detects("service", "profiles[player] = nil", "", verifyService, "PlayerRemoving clears profile reference")
detects("service", "lastUpdate[player] = nil", "", verifyService, "PlayerRemoving clears rate limit")
detects("ui", "local SAVE_DELAY = 0.5", "local SAVE_DELAY = 0.35", verifyRoundTrip, "rapid clicks extend debounce")
detects("ui", "if lastSettings[key] ~= value then", "if true then", verifyRoundTrip, "net zero clicks send no update")
detects(
	"ui",
	"ClientSettings.applySnapshot(lastSettings)",
	'ClientSettings.applySnapshot(lastSettings)\nlastSettings = ClientSettings.sanitize(nil)\nqueueSettingsSave("BattleSpeed")',
	verifyRoundTrip,
	"hydration sends no update"
)
detects(
	"ui",
	"hydrateSettings(ClientSettings.getAll(), false)",
	"",
	verifyMissedSync,
	"missed sync sends exactly one update"
)
detects(
	"ui",
	"hydrateSettings(ClientSettings.getAll(), false)",
	"table.clear(pendingEdits)\nhydrateSettings(ClientSettings.getAll(), false)",
	verifyMissedSyncWithPendingEdit,
	"attribute hydration keeps pending edits in UI"
)
detects(
	"ui",
	"hydrateSettings(ClientSettings.getAll(), false)",
	'hydrateSettings(ClientSettings.getAll(), false)\nlastSettings = ClientSettings.sanitize(nil)\nqueueSettingsSave("BgmEnabled")',
	verifyMissedSync,
	"attribute hydration sends no update"
)

print(`clientsettingspersistence: {positiveChecks} checks passed, {mutations} negative mutations detected`)
