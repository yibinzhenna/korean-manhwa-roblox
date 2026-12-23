--!strict

-- Swift Hunt verifier (`lune run tools/verify/swift.luau`).
--
-- Loads StageConfig and the real StageService against fakes and checks the 速戰 Swift Hunt: two hours of
-- spoils at the farm stage go into the chest once a UTC day, over the chest's limit, at the Dao Seal rate;
-- the server reads its own clock and nothing from the client but the action name.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function equal(actual: any, expected: any, what: string)
	check(actual == expected, `{what}: got {tostring(actual)}, expected {tostring(expected)}`)
end
local function near(actual: number, expected: number, what: string)
	check(math.abs(actual - expected) < 1e-6, `{what}: got {tostring(actual)}, expected {tostring(expected)}`)
end

local now = 20000 * 86400 + 3600
local clock = 100
local multiplier = 1
local events: { string } = {}
local sent: { any } = {}
local profile: any = { stages = nil }
local writeStages: (any, any) -> () = nil :: any
local action: (any, any) -> () = nil :: any
local added: (any) -> () = nil :: any
local Players: any = {}
local player: any = {
	Parent = Players,
	GetAttribute = function(): any
		return 0
	end,
}

local stubs: { [string]: any } = {
	["src/ServerScriptService/Analytics/AnalyticsHook"] = {
		record = function(_: any, name: string, value: number)
			table.insert(events, `{name}:{value}`)
		end,
	},
	["src/ServerScriptService/Bounties/BountyProgress"] = { record = function() end },
	["src/ServerScriptService/Gear/GearService"] = { grantIdleCaches = function() end },
	["src/ServerScriptService/Persistence/PlayerData"] = {
		waitForProfile = function(): any
			return profile
		end,
		registerSection = function(_: string, write: (any, any) -> ())
			writeStages = write
		end,
		releaseSection = function() end,
	},
	["src/ServerScriptService/Rebirth/RebirthBonus"] = {
		getSpoils = function(): number
			return multiplier
		end,
		getEffect = function(): number
			return 0
		end,
		onChanged = function() end,
		onBeforeTreeChange = function() end,
	},
}

local function signal(connect: (any) -> ()): any
	return {
		Connect = function(_: any, callback: any)
			connect(callback)
		end,
	}
end
Players.GetPlayers = function(): { any }
	return {}
end
Players.PlayerAdded = signal(function(callback)
	added = callback
end)
Players.PlayerRemoving = signal(function() end)

local function remote(): any
	return {
		IsA = function(): boolean
			return true
		end,
		OnServerEvent = signal(function(callback)
			action = callback
		end),
		FireClient = function(_: any, _: any, snapshot: any, notice: any, summary: any)
			table.insert(sent, { snapshot = snapshot, notice = notice, summary = summary })
		end,
	}
end
local remotes: { [string]: any } = { StageAction = remote(), StageSync = remote() }
local folder = {
	FindFirstChild = function(_: any, name: string): any
		return remotes[name]
	end,
}

-- The wallet the chest pays into (奇遇 chance encounter checks).
local wallet = { coins = 0, gems = 0, refuseGems = false }
local function grantFunction(pay: (number) -> boolean): any
	return {
		IsA = function(): boolean
			return true
		end,
		Invoke = function(_: any, _: any, amount: number): boolean
			return pay(amount)
		end,
	}
end
local grants: { [string]: any } = {
	GrantCoins = grantFunction(function(amount: number): boolean
		wallet.coins += amount
		return true
	end),
	GrantGems = grantFunction(function(amount: number): boolean
		if wallet.refuseGems then
			return false
		end
		wallet.gems += amount
		return true
	end),
}
local bridge = {
	FindFirstChild = function(_: any, name: string): any
		return grants[name]
	end,
}

local loaded: { [string]: any } = {}
local function node(path: string): any
	return setmetatable({ __path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return node((string.gsub(path, "/[^/]+$", "")))
			end
			if key == "FindFirstChild" then
				return function(_: any, name: string): any
					return if name == "StageRemotes" then folder elseif name == "StoryEconomyBridge" then bridge else nil
				end
			end
			if key == "GetAttribute" then
				return function(): any
					return nil
				end
			end
			return node(`{path}/{key}`)
		end,
	})
end
local function load(path: string): any
	if stubs[path] then
		return stubs[path]
	end
	if loaded[path] == nil then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				game = {
					GetService = function(_: any, name: string): any
						if name == "Players" then
							return Players
						elseif name == "RunService" then
							return {
								IsStudio = function(): boolean
									return false
								end,
							}
						end
						return node(`src/{name}`)
					end,
				},
				os = {
					time = function(): number
						return now
					end,
					clock = function(): number
						return clock
					end,
				},
				Color3 = roblox.Color3,
				task = {
					spawn = function(callback: any, ...: any)
						callback(...)
					end,
					wait = function() end,
				},
				pcall = pcall,
				require = function(target: any): any
					return load(target.__path)
				end,
			},
		})()
	end
	return loaded[path]
end

local Config = load("src/ReplicatedStorage/StageConfig")
local Remotes = load("src/ReplicatedStorage/StageRemotes")
local Service = load("src/ServerScriptService/Stages/StageService")
local ProfileSchema = load("src/ServerScriptService/Persistence/ProfileSchema")
local DAY = Config.SECONDS_PER_DAY
local TODAY = Config.dayId(now)

-- Config -----------------------------------------------------------------------------------------------

do
	local saved = {
		highestCleared = 17,
		squadLevel = 42,
		squadXp = 999,
		idleMark = now - 900,
		bank = { seconds = 512, coins = 300.5, xp = 49.25, ironCaches = 2 },
		swiftDay = TODAY - 1,
		fateDay = TODAY - 2,
	}
	local raw = table.clone(saved) :: any
	raw.encounterDay = TODAY - 2
	raw.returnGiftClaimed = true
	local migrated, writable = ProfileSchema.migrate({ version = ProfileSchema.VERSION, stages = raw })
	equal(writable, true, "the legacy profile is writable")
	for path, stages in { sanitize = Config.sanitize(raw), migrate = migrated.stages } do
		for key, value in saved do
			if key == "bank" then
				for field, amount in saved.bank do
					equal(stages.bank[field], amount, `{path} preserves bank.{field}`)
				end
			else
				equal(stages[key], value, `{path} preserves {key}`)
			end
		end
		for key in stages do
			check((saved :: any)[key] ~= nil, `{path} adds an unexpected stage field {key}`)
		end
	end
end

equal(TODAY, 20000, "dayId")
for _, junk in { -1, 0 / 0, math.huge, "5", false } :: { any } do
	equal(Config.dayId(junk), 0, `dayId of junk {tostring(junk)}`)
end
check(Config.SWIFT_SECONDS >= 3600 and Config.SWIFT_SECONDS <= Config.IDLE_CAP_SECONDS / 2, "the hunt's length")
equal(Config.createDefault().swiftDay, 0, "a new save has made no hunt")
equal(Config.sanitize({}).swiftDay, 0, "an old save has made no hunt")
equal(Config.sanitize({ swiftDay = TODAY + 0.7 }).swiftDay, TODAY, "sanitize floors the day")
for _, junk in { -3, 0 / 0, math.huge, "5", {} } :: { any } do
	equal(Config.sanitize({ swiftDay = junk }).swiftDay, 0, `sanitize of junk day {tostring(junk)}`)
end
do
	local save = Config.createDefault()
	equal(Config.swiftReady(save, now), true, "a new save can hunt")
	save.swiftDay = TODAY
	equal(Config.swiftReady(save, now), false, "one hunt a day")
	equal(Config.swiftReady(save, (TODAY + 1) * DAY - 1), false, "not before midnight")
	equal(Config.swiftReady(save, (TODAY + 1) * DAY), true, "again at midnight")
	save.swiftDay = TODAY + 1
	equal(Config.swiftReady(save, now), false, "a hunt made past another server's midnight")
	equal(Config.swiftReady(save, (TODAY + 1) * DAY + 5), false, "that hunt is not made twice")
	equal(Config.swiftReady(Config.createDefault(), -5), false, "no hunt without a clock")

	local cycles = Config.SWIFT_SECONDS / Config.CYCLE_SECONDS
	for _, stage in { 1, 20, 300 } do
		local full = { seconds = Config.IDLE_CAP_SECONDS, coins = 10, xp = 20, ironCaches = 3 }
		local pot = Config.swiftPot(full, stage, 1)
		equal(pot.seconds, Config.IDLE_CAP_SECONDS, `stage {stage}: the chest's time`)
		near(pot.coins, 10 + cycles * Config.coinsPerCycle(stage), `stage {stage}: Coins over the limit`)
		near(pot.xp, 20 + cycles * Config.xpPerCycle(stage), `stage {stage}: XP`)
		near(pot.ironCaches, 3, `stage {stage}: historical caches remain frozen`)
		equal(full.coins, 10, "swiftPot must not change its argument")
		-- The same as two hours of filling an empty chest.
		local filled = Config.extendPot(Config.emptyPot(), stage, Config.SWIFT_SECONDS, 3)
		local swift = Config.swiftPot(Config.emptyPot(), stage, 3)
		near(swift.coins, filled.coins, `stage {stage}: Coins at the Dao Seal rate`)
		near(swift.xp, filled.xp, `stage {stage}: XP at the Dao Seal rate`)
		equal(swift.seconds, Config.MIN_COLLECT_SECONDS, `stage {stage}: an empty chest can be collected`)
	end
	equal(
		Config.swiftPot({ seconds = 0, coins = Config.MAX_POT_COINS, xp = 0, ironCaches = 0 }, 9, 1).coins,
		Config.MAX_POT_COINS,
		"the chest's Coin limit holds"
	)
	check(
		Config.swiftPot({ seconds = 0, coins = 0, xp = Config.MAX_AMOUNT * 4, ironCaches = 0 }, 9, 1).xp
			>= Config.MAX_AMOUNT * 4,
		"the hunt takes XP out of the chest"
	)
	near(Config.swiftPot(Config.emptyPot(), 4, 0 / 0).coins, cycles * Config.coinsPerCycle(4), "a junk rate reads as 1")
end

-- Service ----------------------------------------------------------------------------------------------

Service.start()
multiplier = 2
profile.stages = { highestCleared = 11, squadLevel = 42, squadXp = 999, idleMark = now - 600 }
added(player)
local function last(): any
	return sent[#sent]
end
local function act(name: any, ...: any)
	clock += 1
	action(player, name, ...)
end
equal(last().snapshot.swiftReady, true, "the first sync offers the hunt")
equal(last().snapshot.stage, 12, "the farm stage")
equal(Service.waitForProgress(player).highestCleared, 11, "legacy profile starts from its saved stage")
equal(Service.getProgress(player).level, 1, "legacy squad level is inactive")
equal(Service.getProgress(player).xp, 0, "legacy squad XP is inactive")
local before = last().snapshot.pot
act(Remotes.Actions.Swift, 999, { stage = 500 })
local cycles = Config.SWIFT_SECONDS / Config.CYCLE_SECONDS * 2
local after = last().snapshot.pot
equal(last().notice.ok, true, "the hunt is made")
equal(last().snapshot.swiftReady, false, "the hunt is used")
equal(after.seconds, before.seconds, "the chest's time does not move")
near(after.coins - before.coins, cycles * Config.coinsPerCycle(12), "Coins of the farm stage at the Dao Seal rate")
near(after.xp - before.xp, cycles * Config.xpPerCycle(12), "XP of the farm stage")
near(after.ironCaches - before.ironCaches, 0, "Swift Hunt does not create retired caches")
equal(events[#events], "SwiftHunt:12", "the hunt is recorded")
equal(#events, 1, "one record")

act(Remotes.Actions.Swift)
equal(last().notice.ok, false, "a second hunt is refused")
near(last().snapshot.pot.coins, after.coins, "a refused hunt adds nothing")
equal(#events, 1, "a refused hunt is not recorded")

-- Too soon after the last action: dropped.
local count = #sent
action(player, Remotes.Actions.Swift)
equal(#sent, count, "an action inside the cooldown is dropped")
for _, junk in { 5, {}, "Hunt", false } :: { any } do
	act(junk)
end
equal(#sent, count, "junk actions are dropped")

now = (TODAY + 1) * DAY - 1
act(Remotes.Actions.Swift)
equal(last().notice.ok, false, "no hunt before midnight")
now = (TODAY + 1) * DAY
act(Remotes.Actions.Sync)
equal(last().snapshot.swiftReady, true, "midnight offers the hunt again")
-- A full chest still takes the hunt.
now += Config.IDLE_CAP_SECONDS * 3
act(Remotes.Actions.Sync)
local full = last().snapshot.pot
equal(full.seconds, Config.IDLE_CAP_SECONDS, "the chest is full")
act(Remotes.Actions.Swift)
equal(last().notice.ok, true, "a full chest takes the hunt")
near(last().snapshot.pot.coins - full.coins, cycles * Config.coinsPerCycle(12), "the hunt goes over the limit")
equal(last().snapshot.pot.seconds, Config.IDLE_CAP_SECONDS, "the full chest's time")

-- A junk day far ahead costs at most one day.
do
	local other: any = { Parent = Players, GetAttribute = player.GetAttribute }
	profile.stages = { highestCleared = 2, idleMark = now, swiftDay = Config.dayId(now) + 400 }
	added(other)
	equal(last().snapshot.swiftReady, false, "a day ahead is used")
	now += 2 * DAY
	clock += 1
	action(other, Remotes.Actions.Swift)
	equal(last().notice.ok, true, "a far future day locks the hunt")
end

do
	local resetStage: number? = nil
	Service.bindBattle({
		grantXp = function(): (boolean, number?)
			return true, 50 -- Even an old hook's level-up result should never reach the client.
		end,
		resetProgress = function(_: any, startCleared: number): boolean
			resetStage = startCleared
			return true
		end,
	})
	Service.recordProgress(player, 12)
	equal(Service.getProgress(player).highestCleared, 12, "the legacy profile can advance")
	act(Remotes.Actions.Collect)
	check(last().summary ~= nil, "the legacy profile can collect")
	equal(last().summary.levelUp, nil, "collection has no squad level-up")
	equal(Service.resetForRebirth(player, 3), true, "the legacy profile can Prestige")
	equal(resetStage, 3, "Prestige resets the live arena to the chosen stage record")
	equal(Service.getProgress(player).highestCleared, 3, "Prestige resets saved stage progress")
	local exported = {}
	writeStages(player, exported)
	equal(exported.stages.squadLevel, 42, "stage writes preserve the archived squad level")
	equal(exported.stages.squadXp, 999, "stage writes preserve the archived squad XP")
	equal(exported.stages.bank.coins, 0, "Prestige resets the idle bank")
end

-- Source -----------------------------------------------------------------------------------------------

local function has(source: string, text: string): boolean
	return string.find(source, text, 1, true) ~= nil
end
local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/IdleSpoilsUI.client.luau")
for _, file in { "MurimArenaUI", "IdleSpoilsUI", "RebirthUI" } do
	local source = fs.readFile(`src/StarterPlayer/StarterPlayerScripts/{file}.client.luau`)
	for _, retired in { "Squad Lv", "Squad reached Lv", "Squad level & XP", "Idle Spoils" } do
		check(not has(source, retired), `{file} still shows "{retired}"`)
	end
end
check(has(panel, 'label(titlePlate, "Idle Rewards"'), "the panel uses the Idle Rewards title")
check(has(panel, 'title = "Idle Rewards"'), "the phone sheet uses the Idle Rewards title")
check(has(panel, 'label(chestPlate, "Rewards"') and has(panel, 'chestTimer.Text = "Rewards"'), "the chest uses Rewards")
check(has(panel, "Collected {away} of rewards"), "the receipt uses rewards")
check(has(panel, 'InfoTip.attachBeside(closeButton, "IdleSpoils")'), "the help topic key is preserved")

check(has(panel, "actionRemote:FireServer(StageRemotes.Actions.Swift)"), "panel: no Swift Hunt button")
check(not has(panel, "Actions.Swift,"), "panel: sends arguments with the hunt")
check(has(panel, "s.swiftReady"), "panel: does not read swiftReady")
check(has(panel, "measure = measurePanel"), "Idle Rewards fits through the actual phone sheet")

do
	local fixture = {
		stage = 8,
		pot = { seconds = 0, coins = 43, xp = 20, ironCaches = 2 },
		minCollectSeconds = Config.MIN_COLLECT_SECONDS,
		capSeconds = Config.IDLE_CAP_SECONDS,
		swiftReady = false,
		multiplier = 1,
	}
	local function row()
		return { frame = {}, title = {}, amount = {}, rate = {} }
	end
	local function button(): any
		local instance: any = {}
		instance.Activated = {
			Connect = function(_, listener)
				instance.activate = listener
			end,
		}
		return instance
	end
	local phone, elapsed = true, 0
	local spoilsPanel: any = {}
	local collect, swift = button(), button()
	local rewardRows = { row(), row() }
	local emitted: { { any } } = {}
	local env = {
		UDim2 = roblox.UDim2,
		Vector2 = roblox.Vector2,
		PANEL_SIZE = roblox.Vector2.new(440, 360),
		Viewport = {
			isPhone = function()
				return phone
			end,
			TOUCH_MIN = 44,
		},
		StageConfig = Config,
		StageRemotes = Remotes,
		SWIFT_HOURS = Config.SWIFT_SECONDS / 3600,
		actionRemote = {
			FireServer = function(_, ...)
				table.insert(emitted, { ... })
			end,
		},
		os = {
			clock = function()
				return elapsed
			end,
		},
		receivedAt = 0,
		snapshot = fixture,
		isOpen = true,
		panel = spoilsPanel,
		titlePlate = {},
		stageLine = {},
		barBack = { Size = roblox.UDim2.new(1, -40, 0, 20) },
		barFill = {},
		barText = {},
		chestTimer = {},
		readyDot = {},
		noticeText = {},
		collectButton = collect,
		swiftButton = swift,
		rewardRows = rewardRows,
		coinRow = rewardRows[1],
		xpRow = rewardRows[2],
		formatNumber = tostring,
		OfflineGainsConfig = { formatDuration = tostring },
		C = { Collect = "collect", Swift = "swift", LightText = "light", Disabled = "disabled", MutedText = "muted" },
	}
	local measureSource = assert(panel:match("(local function measurePanel%b().-)-- State & rendering"))
	local renderSource = assert(panel:match("(local function currentPot%b().-)local function showSummary"))
	local actions = assert(panel:match("(collectButton.Activated:Connect%b().-)local elapsed = 0"))
	local measure, render = luau.load(
		measureSource .. renderSource .. actions .. "\nreturn measurePanel, render",
		{ environment = env, debugName = "Idle Rewards view" }
	)()
	local function bounds(widget: any, room: any): (number, number, number, number)
		local x = widget.Position.X.Scale * room.X + widget.Position.X.Offset
		local y = widget.Position.Y.Scale * room.Y + widget.Position.Y.Offset
		local w = widget.Size.X.Scale * room.X + widget.Size.X.Offset
		local h = widget.Size.Y.Scale * room.Y + widget.Size.Y.Offset
		check(x >= 0 and y >= 0 and x + w <= room.X and y + h <= room.Y, "Idle Rewards control exceeds its container")
		return x, y, w, h
	end
	local left = (320 - 440) / 2 + 6 + (440 - 12) / 2 - 200
	check(left == -40 and left + 210 + 190 == 360, "old phone layout clips both actions by 40px")
	for _, width in { 320, 366, 390, 844, 1024 } do
		phone = width < 1024
		local size = measure(roblox.Vector2.new(width - 16, 480))
		equal(size.X, if phone then math.min(width - 16, 440) else 440, "panel fits safe width")
		equal(
			spoilsPanel.Size,
			roblox.UDim2.fromOffset(size.X, size.Y),
			"the measured phone sheet hosts the full panel"
		)
		local body = size - roblox.Vector2.new(12, 12)
		local _, _, _, stageHeight = bounds(env.stageLine, body)
		check(stageHeight >= if width < 440 then 32 else 20, "stage text needs space")
		bounds(env.barBack, body)
		local _, noticeY, _, noticeHeight = bounds(env.noticeText, body)
		local collectX, collectY, collectW, collectH = bounds(collect, body)
		local swiftX, swiftY, swiftW, swiftH = bounds(swift, body)
		check(
			not phone or (collectW >= 44 and swiftW >= 44 and collectH >= 44 and swiftH >= 44),
			"phone actions are touch sized"
		)
		check(noticeY + noticeHeight < collectY, "collection notice overlaps Collect")
		check(collectX + collectW < swiftX or collectY + collectH < swiftY, "Collect overlaps Swift Hunt")
		for _, reward in rewardRows do
			local _, y, w, h = bounds(reward.frame, body)
			local room = roblox.Vector2.new(w, h)
			local titleX, _, titleWidth = bounds(reward.title, room)
			local amountX, amountY, _, amountHeight = bounds(reward.amount, room)
			local rateX, rateY, rateWidth = bounds(reward.rate, room)
			check(y + h <= noticeY, "rewards overlap the collection notice")
			check(titleX + titleWidth <= math.min(amountX, rateX), "reward title overlaps its numbers")
			check(rateX + rateWidth <= amountX or amountY + amountHeight <= rateY, "reward rate and amount overlap")
		end
	end

	render()
	check(not collect.Active and not swift.Active, "an empty pot and unavailable hunt show disabled actions")
	collect.activate()
	swift.activate()
	equal(#emitted, 0, "disabled actions do not send")
	elapsed = fixture.minCollectSeconds
	fixture.swiftReady = true
	render()
	local pot = Config.extendPot(fixture.pot, fixture.stage, elapsed, fixture.multiplier)
	local rewards = Config.toRewards(pot, fixture.stage)
	check(collect.Active and swift.Active, "the timer and sync make the actions ready")
	equal(env.coinRow.amount.Text, `+{rewards.coins}`, "Coins preserve the original preview")
	equal(env.xpRow.amount.Text, `+{rewards.xp}`, "Hero XP preserves the original preview")
	collect.activate()
	swift.activate()
	equal(#emitted, 2, "ready actions each send once")
	equal(#emitted[1], 1, "Collect sends only the action")
	equal(emitted[1][1], Remotes.Actions.Collect, "Collect keeps its action")
	equal(#emitted[2], 1, "Swift Hunt sends only the action")
	equal(emitted[2][1], Remotes.Actions.Swift, "Swift Hunt keeps its action")
end

local funnel = fs.readFile("src/ReplicatedStorage/Shared/AnalyticsFunnel.luau")
check(has(funnel, 'SwiftHunt = "SwiftHunt"'), "SwiftHunt is not an analytics event")
local info = fs.readFile("src/ReplicatedStorage/Shared/InfoContent.luau")
check(has(info, "StageConfig.SWIFT_SECONDS"), "help: the hunt is not explained")

-- 奇遇 Chance encounter ------------------------------------------------------------------------------------

do
	local list = Config.ENCOUNTERS
	check(#list >= 4, "at least four encounters")
	local names: { [string]: boolean } = {}
	for index, encounter in list do
		check(encounter.name ~= "" and #encounter.name <= 24 and not names[encounter.name], `encounter {index}: name`)
		names[encounter.name] = true
		check(
			encounter.minutes >= 30 and encounter.minutes <= 480 and encounter.minutes % 1 == 0,
			`encounter {index}: minutes`
		)
		check(encounter.gems >= 0 and encounter.gems <= 10 and encounter.gems % 1 == 0, `encounter {index}: Gems`)
		equal(
			Config.encounterCoins(encounter, 12),
			encounter.minutes * 60 / Config.CYCLE_SECONDS * Config.coinsPerCycle(12),
			`encounter {index}: Coins`
		)
	end
	equal(Config.createDefault().fateDay, 0, "a new save has met no encounter")
	equal(Config.sanitize({}).fateDay, 0, "an old save has met no encounter")
	equal(Config.sanitize({ fateDay = -4 }).fateDay, 0, "a junk fate day")
	local seen: { [string]: boolean } = {}
	for day = 0, #list - 1 do
		local encounter = Config.encounterFor(77, now + day * DAY)
		equal(encounter, Config.encounterFor(77, now + day * DAY + 5), "one encounter a day")
		check(encounter ~= Config.encounterFor(78, now + day * DAY), "two players meet the same encounter")
		seen[encounter.name] = true
	end
	for _, encounter in list do
		check(seen[encounter.name], `{encounter.name} is never met`)
	end
	for _, junk in { 0 / 0, math.huge, "7", false, -3.5 } :: { any } do
		check(Config.encounterFor(junk, now) ~= nil, `encounterFor user {tostring(junk)}`)
	end
	local fresh = Config.createDefault()
	check(Config.encounterReady(fresh, Config.ENCOUNTER_MIN_SECONDS, now), "ready with enough time")
	check(not Config.encounterReady(fresh, Config.ENCOUNTER_MIN_SECONDS - 1, now), "ready with too little time")
	fresh.fateDay = Config.dayId(now)
	check(not Config.encounterReady(fresh, 1e6, now), "ready twice a day")
	check(Config.encounterReady(fresh, 1e6, now + DAY), "not ready the next day")
	check(Config.MIN_COLLECT_SECONDS < Config.ENCOUNTER_MIN_SECONDS, "a Swift Hunt alone meets the encounter")

	Service.bindBattle({
		grantXp = function(): (boolean, number?)
			return true, nil
		end,
	} :: any)
	local wanderer: any = { Parent = Players, GetAttribute = player.GetAttribute, UserId = 4 }
	profile.stages = { highestCleared = 11, idleMark = now - Config.ENCOUNTER_MIN_SECONDS + 60 }
	multiplier = 1
	added(wanderer)
	local function collectAs()
		clock += 1
		action(wanderer, Remotes.Actions.Collect)
	end
	-- Too little time in the chest: spoils only, and the day's encounter stays.
	local recorded = #events
	collectAs()
	check(last().summary ~= nil, "a short chest is not collected")
	equal(last().summary.encounter, nil, "a short chest met the encounter")
	equal(#events, recorded, "a short chest recorded an encounter")
	now += Config.ENCOUNTER_MIN_SECONDS
	local expected = Config.encounterFor(4, now)
	local coins, gems = wallet.coins, wallet.gems
	collectAs()
	local summary = last().summary
	check(summary and summary.encounter, "the day's first long chest met no encounter")
	equal(summary.encounter.name, expected.name, "the encounter's name")
	equal(summary.encounter.coins, Config.encounterCoins(expected, 12), "the encounter's Coins")
	equal(summary.encounter.gems, expected.gems, "the encounter's Gems")
	equal(wallet.coins - coins, summary.coins + summary.encounter.coins, "Coins paid with the encounter")
	equal(wallet.gems - gems, expected.gems, "Gems paid with the encounter")
	equal(events[#events], "ChanceEncounter:12", "the encounter is recorded")
	now += Config.ENCOUNTER_MIN_SECONDS * 2
	coins = wallet.coins
	collectAs()
	equal(last().summary.encounter, nil, "a second encounter in a day")
	equal(wallet.coins - coins, last().summary.coins, "a second chest paid more than its spoils")
	-- A later day, with the Gems refused: the Coins are paid and no Gems are claimed.
	wallet.refuseGems = true
	repeat
		now += DAY
	until Config.encounterFor(4, now).gems > 0
	gems = wallet.gems
	collectAs()
	check(last().summary.encounter ~= nil, "no encounter on a later day")
	equal(last().summary.encounter.gems, 0, "refused Gems are reported")
	equal(wallet.gems, gems, "refused Gems were paid")
	wallet.refuseGems = false
	check(has(panel, "summary.encounter"), "panel: does not show the encounter")
	check(has(funnel, 'ChanceEncounter = "ChanceEncounter"'), "ChanceEncounter is not an analytics event")
	check(has(info, "StageConfig.ENCOUNTER_MIN_SECONDS"), "help: the encounter is not explained")
end

if #failures > 0 then
	for _, message in failures do
		print(`FAIL {message}`)
	end
	print(`swift: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`swift: {Config.SWIFT_SECONDS / 3600} hours a day, {checks} checks`)
print("swift: OK")
