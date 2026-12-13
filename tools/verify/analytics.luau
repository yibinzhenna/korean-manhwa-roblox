--[[
	Headless test of the analytics funnel (run with Lune from the repo root):

	  lune run tools/verify/analytics.luau

	Loads Shared/OnboardingConfig and Shared/AnalyticsFunnel from source and runs the real
	src/ServerScriptService/Analytics/Analytics.server.luau against fake services. Checks:

	  * both funnels are numbered 1..N without gaps, names are unique, Joined is onboarding step 1;
	  * stage milestones go to the separate story funnel, so a guide skip never looks like a finished guide;
	  * a new profile logs Joined once; a returning profile logs nothing on join;
	  * finishing guide steps and clearing stage milestones logs exactly the steps crossed, once each;
	  * skipping the guide logs TutorialSkipped and no guide steps; a stage drop (rebirth) logs nothing;
	  * Summon / Rebirth hooks become custom events, and a failing AnalyticsService never throws.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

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

local SHARED = "src/ReplicatedStorage/Shared/"
local SERVER = "src/ServerScriptService/"

local OnboardingConfig = luau.load(fs.readFile(SHARED .. "OnboardingConfig.luau"), { debugName = "OnboardingConfig" })()
local function loadFunnel(): any
	return luau.load(fs.readFile(SHARED .. "AnalyticsFunnel.luau"), {
		debugName = "AnalyticsFunnel",
		environment = {
			script = { Parent = { OnboardingConfig = "OnboardingConfig" } },
			require = function(_module: any): any
				return OnboardingConfig
			end,
		},
	})()
end
local Funnel = loadFunnel()

-- Pure rules ----------------------------------------------------------------------------------------------

local guideCount = #OnboardingConfig.Steps
local DONE = OnboardingConfig.DONE
equal(#Funnel.Onboarding, 1 + guideCount, "onboarding funnel length")
equal(#Funnel.Story, #Funnel.STAGE_MILESTONES, "story funnel length")
equal(Funnel.Onboarding[1].name, "Joined", "first step")

-- The guide sends a new player to the Summoning Hall, by the panel name and the button the game really has,
-- and only as the step before the last so earlier steps keep their saved index and funnel number.
do
	local summon = OnboardingConfig.Steps[guideCount - 1]
	equal(summon.id, "first_summon", "the summon step is the one before the last")
	equal(summon.kind, "panelOpened", "the summon step kind")
	local remotes = fs.readFile(SHARED .. "SummoningRemotes.luau")
	local arena = fs.readFile("src/StarterPlayer/StarterPlayerScripts/MurimArenaUI.client.luau")
	for _, panel in summon.panels do
		check(string.find(remotes, `PANEL_NAME = "{panel}"`, 1, true) ~= nil, `no panel is named {panel}`)
		check(
			string.find(arena, `PanelRouter.opener(summonButton, "{panel}")`, 1, true) ~= nil,
			`the Summon button does not open {panel}`
		)
	end
	equal(summon.targets[1], "path:MurimArena/Root/Summon", "the summon step target")
	check(string.find(arena, 'Name = "Summon",', 1, true) ~= nil, "the arena has no Summon button")
	local ids = {}
	for _, step in OnboardingConfig.Steps do
		table.insert(ids, step.id)
	end
	equal(
		table.concat(ids, " "),
		"welcome watch_battle collect_gold upgrade_hero clear_stage_1 open_story first_breakthrough first_summon path_is_yours",
		"guide step order"
	)
end
local names: { [string]: boolean } = {}
for funnel, list in { onboarding = Funnel.Onboarding, story = Funnel.Story } do
	for index, step in list do
		equal(step.funnel, funnel, `funnel of {step.name}`)
		equal(step.step, index, `step number of {step.name}`)
		check(not names[step.name], `step name {step.name} repeats`)
		names[step.name] = true
		check(#step.name > 0 and #step.name <= 50, `step name {step.name} must be 1..50 characters`)
	end
end
for index = 2, #Funnel.STAGE_MILESTONES do
	check(Funnel.STAGE_MILESTONES[index] > Funnel.STAGE_MILESTONES[index - 1], "stage milestones must rise")
end

local function crossedNames(before: any, after: any): (string, boolean)
	local crossed, skipped = Funnel.diff(before, after)
	local list = {}
	for _, step in crossed do
		table.insert(list, step.name)
	end
	return table.concat(list, "|"), skipped
end
local function facts(step: number, stage: number): any
	return { onboardingStep = step, highestStage = stage }
end

check(Funnel.isNewPlayer(facts(0, 0)), "0/0 is a new player")
check(not Funnel.isNewPlayer(facts(1, 0)), "guide step 1 is not a new player")
check(not Funnel.isNewPlayer(facts(DONE, 3)), "a finished guide is not a new player")

equal((crossedNames(facts(0, 0), facts(0, 0))), "", "no change")
equal((crossedNames(facts(0, 0), facts(1, 0))), `Guide: {OnboardingConfig.Steps[1].id}`, "first guide step")
equal(
	(crossedNames(facts(1, 0), facts(3, 0))),
	`Guide: {OnboardingConfig.Steps[2].id}|Guide: {OnboardingConfig.Steps[3].id}`,
	"two guide steps at once"
)
do
	local list, skipped = crossedNames(facts(guideCount - 1, 1), facts(DONE, 1))
	equal(list, `Guide: {OnboardingConfig.Steps[guideCount].id}`, "last guide step")
	equal(skipped, false, "finishing is not skipping")
	list, skipped = crossedNames(facts(2, 0), facts(DONE, 0))
	equal(list, "", "skip finishes no guide step")
	equal(skipped, true, "skip is reported")
	list, skipped = crossedNames(facts(DONE, 9), facts(DONE, 9))
	equal(list, "", "done stays done")
	equal(skipped, false, "done is not a skip")
end
equal((crossedNames(facts(DONE, 4), facts(DONE, 5))), "Stage 5 cleared", "stage 5")
equal((crossedNames(facts(DONE, 5), facts(DONE, 6))), "", "between milestones")
equal((crossedNames(facts(DONE, 8), facts(DONE, 21))), "Stage 10 cleared|Stage 20 cleared", "jump over two")
equal((crossedNames(facts(DONE, 60), facts(DONE, 11))), "", "stage drop after a rebirth")
equal((crossedNames(facts(DONE, 124), facts(DONE, 125))), "Stage 125 cleared", "last stage")

-- The real server script against fake services --------------------------------------------------------------

type FakePlayer = {
	Parent: any,
	UserId: number,
	attributes: { [string]: any },
	listeners: { [string]: { () -> () } },
	GetAttribute: (FakePlayer, string) -> any,
	SetAttribute: (FakePlayer, string, any) -> (),
	GetAttributeChangedSignal: (FakePlayer, string) -> any,
}

local function runServer(failing: boolean)
	local log: { string } = {}
	local playersService: any = { list = {} }
	local added: { (any) -> () } = {}
	local removing: { (any) -> () } = {}
	playersService.PlayerAdded = {
		Connect = function(_self: any, callback: (any) -> ())
			table.insert(added, callback)
		end,
	}
	playersService.PlayerRemoving = {
		Connect = function(_self: any, callback: (any) -> ())
			table.insert(removing, callback)
		end,
	}
	function playersService.GetPlayers(_self: any): { any }
		return playersService.list
	end

	local analytics = {}
	function analytics.LogOnboardingFunnelStepEvent(_self: any, player: any, step: number, name: string)
		if failing then
			error("throttled")
		end
		table.insert(log, `{player.UserId}:funnel:{step}:{name}`)
	end
	function analytics.LogFunnelStepEvent(
		_self: any,
		player: any,
		funnel: string,
		session: string,
		step: number,
		name: string
	)
		if failing then
			error("throttled")
		end
		table.insert(log, `{player.UserId}:{funnel}@{session}:{step}:{name}`)
	end
	function analytics.LogCustomEvent(_self: any, player: any, name: string, value: number)
		if failing then
			error("throttled")
		end
		table.insert(log, `{player.UserId}:custom:{name}:{value}`)
	end

	local profiles: { [any]: any } = {}
	local PlayerData = {
		waitForProfile = function(player: any): any
			return profiles[player]
		end,
	}
	local hookSource = fs.readFile(SERVER .. "Analytics/AnalyticsHook.luau")
	local Hook = luau.load(hookSource, {
		debugName = "AnalyticsHook",
		environment = {
			task = {
				spawn = function(callback: (...any) -> (), ...: any)
					callback(...)
				end,
			},
		},
	})()

	local replicated = { Shared = { AnalyticsFunnel = "AnalyticsFunnel", OnboardingConfig = "OnboardingConfig" } }
	local analyticsFolder =
		{ AnalyticsHook = "AnalyticsHook", Parent = { Persistence = { PlayerData = "PlayerData" } } }
	local modules =
		{ AnalyticsFunnel = Funnel, OnboardingConfig = OnboardingConfig, PlayerData = PlayerData, AnalyticsHook = Hook }
	local services = { AnalyticsService = analytics, Players = playersService, ReplicatedStorage = replicated }
	local warnings = 0
	luau.load(fs.readFile(SERVER .. "Analytics/Analytics.server.luau"), {
		debugName = "Analytics.server",
		environment = {
			game = {
				GetService = function(_self: any, name: string): any
					return services[name]
				end,
			},
			script = { Parent = analyticsFolder },
			require = function(name: string): any
				return modules[name]
			end,
			task = {
				spawn = function(callback: (...any) -> (), ...: any)
					callback(...)
				end,
			},
			warn = function()
				warnings += 1
			end,
		},
	})()

	local function join(userId: number, onboardingStep: number?, highestCleared: number): any
		local player = { Parent = playersService, UserId = userId, attributes = {}, listeners = {} } :: FakePlayer
		function player.GetAttribute(self: FakePlayer, name: string): any
			return self.attributes[name]
		end
		function player.SetAttribute(self: FakePlayer, name: string, value: any)
			if self.attributes[name] == value then
				return
			end
			self.attributes[name] = value
			for _, callback in self.listeners[name] or {} do
				callback()
			end
		end
		function player.GetAttributeChangedSignal(self: FakePlayer, name: string): any
			return {
				Connect = function(_signal: any, callback: () -> ())
					self.listeners[name] = self.listeners[name] or {}
					table.insert(self.listeners[name], callback)
				end,
			}
		end
		profiles[player] = { onboardingStep = onboardingStep, stages = { highestCleared = highestCleared } }
		table.insert(playersService.list, player)
		for _, callback in added do
			callback(player)
		end
		return player
	end
	local function leave(player: any)
		for _, callback in removing do
			callback(player)
		end
		player.Parent = nil
	end
	return log, join, leave, Hook, function(): number
		return warnings
	end
end

do
	local log, join, leave, Hook = runServer(false)
	local STEP, STAGE = OnboardingConfig.ATTRIBUTE, "BattleHighestStage"

	local fresh = join(1, 0, 0)
	equal(table.concat(log, ","), "1:funnel:1:Joined", "new player logs Joined")
	fresh:SetAttribute(STEP, 0)
	fresh:SetAttribute(STAGE, 0)
	equal(#log, 1, "first attribute publish logs nothing new")
	fresh:SetAttribute(STEP, 1)
	equal(log[2], `1:funnel:2:Guide: {OnboardingConfig.Steps[1].id}`, "guide step 1 logged")
	fresh:SetAttribute(STEP, DONE)
	equal(log[3], "1:custom:TutorialSkipped:1", "skip logged as a custom event")
	equal(#log, 3, "skip logs no guide steps")
	fresh:SetAttribute(STAGE, 5)
	equal(log[4], "1:StoryProgress@1:1:Stage 5 cleared", "stage 5 goes to the story funnel, not onboarding")
	fresh:SetAttribute(STAGE, 0)
	fresh:SetAttribute(STAGE, 5)
	equal(#log, 4, "a milestone is logged once per session, even after a rebirth")
	Hook.record(fresh, "Summon", 10)
	equal(log[5], "1:custom:Summon:10", "summon hook")
	Hook.record(fresh, "Rebirth", 2)
	equal(log[6], "1:custom:Rebirth:2", "rebirth hook")

	local veteran = join(2, nil, 57)
	veteran:SetAttribute(STEP, DONE)
	veteran:SetAttribute(STAGE, 57)
	equal(#log, 6, "a returning player logs nothing on join")
	veteran:SetAttribute(STAGE, 60)
	equal(log[7], "2:StoryProgress@2:6:Stage 60 cleared", "veteran reaches stage 60")

	leave(fresh)
	fresh.attributes[STAGE] = 30
	for _, callback in fresh.listeners[STAGE] do
		callback()
	end
	Hook.record(fresh, "Summon", 1)
	equal(#log, 7, "nothing is logged for a player who left")
end

do
	local log, join, _, Hook, warnings = runServer(true)
	local ok = pcall(function()
		local player = join(3, 0, 0)
		player:SetAttribute("BattleHighestStage", 10)
		Hook.record(player, "Rebirth", 1)
	end)
	check(ok, "a failing AnalyticsService must not throw into gameplay")
	equal(#log, 0, "failing service logs nothing")
	check(warnings() >= 3, "failures are warned")
end

-- Every hook call in the server names an event in AnalyticsFunnel.Events, and every event is sent somewhere.
local eventCount = 0
do
	local sent: { [string]: number } = {}
	local function scan(dir: string)
		for _, entry in fs.readDir(dir) do
			local path = `{dir}/{entry}`
			if fs.isDir(path) then
				scan(path)
			elseif string.match(entry, "%.luau$") and entry ~= "AnalyticsHook.luau" then
				local source = fs.readFile(path)
				for call in string.gmatch(source, "AnalyticsHook%.record(%b())") do
					local found = false
					for name in string.gmatch(call, '"(%w+)"') do
						found = true
						check(Funnel.Events[name] == name, `{path} records {name}, which is not in Events`)
						sent[name] = (sent[name] or 0) + 1
					end
					check(found, `{path} records an event without a literal name: {call}`)
					check(string.find(call, "^%(player,") ~= nil, `{path} must record for the server's player`)
				end
			end
		end
	end
	scan("src/ServerScriptService")
	local serverSource = fs.readFile(SERVER .. "Analytics/Analytics.server.luau")
	for key, name in Funnel.Events do
		eventCount += 1
		equal(key, name, `event key {key}`)
		check(#name <= 50 and string.match(name, "^%a+$") ~= nil, `event {name} must be 1..50 letters`)
		if name == "TutorialSkipped" then
			check(string.find(serverSource, "Events.TutorialSkipped", 1, true) ~= nil, "TutorialSkipped is not sent")
		else
			check((sent[name] or 0) >= 1, `event {name} is never recorded`)
		end
	end
	-- Hooks sit in server code only: no client can name an event.
	local function scanClient(dir: string)
		for _, entry in fs.readDir(dir) do
			local path = `{dir}/{entry}`
			if fs.isDir(path) then
				scanClient(path)
			elseif string.match(entry, "%.luau$") then
				check(string.find(fs.readFile(path), "AnalyticsHook", 1, true) == nil, `{path} uses AnalyticsHook`)
			end
		end
	end
	scanClient("src/StarterPlayer")
	scanClient("src/ReplicatedStorage")
end

print(
	`analytics: {#Funnel.Onboarding} onboarding steps, {#Funnel.Story} story steps, {eventCount} custom events, {checks} checks`
)
if #failures > 0 then
	print(`analytics: {#failures} failure(s)`)
	for _, message in failures do
		print("  " .. message)
	end
	process.exit(1)
end
print("analytics: OK")
