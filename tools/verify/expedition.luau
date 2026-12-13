--!strict

-- Expedition verifier (`lune run tools/verify/expedition.luau`).
--
-- Loads Shared/ExpeditionConfig and checks the 遠征 Expedition: the bench count, a reward that grows with
-- heroes and stage inside its daily budget, save sanitising, one reward per 8 hours whatever the clock or
-- the save says, and that the server reads its own clock, hero count and stage, takes a failed payment
-- back and reads nothing from the client but the action name.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local ROOT = "src/ReplicatedStorage"

local loaded: { [string]: any } = {}
local function node(path: string): any
	return setmetatable({ __path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return node((string.gsub(path, "/[^/]+$", "")))
			end
			return node(`{path}/{key}`)
		end,
	})
end
local function load(path: string): any
	if loaded[path] == nil then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				game = {
					GetService = function(_, name: string): any
						return node(`src/{name}`)
					end,
				},
				Color3 = {
					fromRGB = function(r: number, g: number, b: number): any
						return { R = r / 255, G = g / 255, B = b / 255 }
					end,
				},
				require = function(target: any): any
					return load(target.__path)
				end,
			},
		})()
	end
	return loaded[path]
end

local Config = load(`{ROOT}/Shared/ExpeditionConfig`)
local HeroRoster = load(`{ROOT}/HeroRoster`)
local StageConfig = load(`{ROOT}/StageConfig`)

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

local NOW = 1_700_000_000
local DURATION = Config.DURATION_SECONDS
local TEAM = HeroRoster.TEAM_SIZE
local MAX = Config.MAX_HEROES

-- Bench ------------------------------------------------------------------------------------------------

for owned = 0, #HeroRoster.Heroes + 3 do
	equal(Config.bench(owned), math.clamp(owned - TEAM, 0, MAX), `bench({owned})`)
end
for name, junk in { nan = 0 / 0, inf = math.huge, text = "9", negative = -4 } :: { [string]: any } do
	equal(Config.bench(junk), 0, `bench({name})`)
end
equal(Config.bench(nil), 0, "bench(nil)")
equal(Config.bench(TEAM + 2.9), 2, "bench floors")
check(MAX >= 1 and MAX <= #HeroRoster.Heroes - TEAM, "MAX_HEROES must be reachable with the roster")

-- Reward -----------------------------------------------------------------------------------------------

check(DURATION >= 3600 and DURATION <= 86400, "an expedition lasts between an hour and a day")
local perDay = 86400 / DURATION
for _, stage in { 1, 2, 10, 50, 126, 1000 } do
	local previous = Config.reward(0, stage)
	equal(previous.coins, 0, `stage {stage}: nobody brings no Coins`)
	equal(previous.gems, 0, `stage {stage}: nobody brings no Gems`)
	for heroes = 1, MAX do
		local reward = Config.reward(heroes, stage)
		check(reward.coins > previous.coins, `stage {stage}, {heroes} heroes: Coins do not rise`)
		check(reward.gems >= previous.gems, `stage {stage}, {heroes} heroes: Gems fall`)
		check(reward.coins == math.floor(reward.coins) and reward.gems == math.floor(reward.gems), "whole amounts")
		equal(
			reward.coins,
			heroes * Config.COIN_MINUTES_PER_HERO * 60 / StageConfig.CYCLE_SECONDS * StageConfig.coinsPerCycle(stage),
			`stage {stage}, {heroes} heroes: Coins`
		)
		previous = reward
	end
	-- A full bench adds at most half of what idling at that stage pays in the same time.
	local idle = DURATION / StageConfig.CYCLE_SECONDS * StageConfig.coinsPerCycle(stage)
	check(previous.coins <= idle / 2, `stage {stage}: a full bench brings {previous.coins} of {idle} idle Coins`)
end
check(Config.reward(MAX, 5).coins > Config.reward(MAX, 4).coins, "a higher stage pays more Coins")
equal(Config.reward(MAX, 5).gems, Config.reward(MAX, 500).gems, "Gems do not depend on the stage")
check(Config.reward(MAX, 1).gems >= 1, "a full bench brings a Gem")
check(Config.reward(MAX, 1).gems * perDay <= 20, "expeditions pay more than 20 Gems a day")
equal(Config.formatReward({ coins = 1234567, gems = 0 }), "1,234,567 Coins", "formatReward without Gems")
equal(Config.formatReward({ coins = 900, gems = 3 }), "900 Coins, 3 Gems", "formatReward with Gems")

-- Save -------------------------------------------------------------------------------------------------

local function isDefault(save: any): boolean
	return save.startedAt == 0 and save.heroes == 0 and save.stage == 1
end
check(isDefault(Config.defaultSave()), "defaultSave")
equal(Config.isAway(Config.defaultSave()), false, "nothing is away by default")
equal(Config.returnsAt(Config.defaultSave()), nil, "returnsAt with none away")
for name, junk in
	{
		string = "x",
		number = 5,
		empty = {},
		noHeroes = { startedAt = NOW, stage = 3 },
		nanHeroes = { startedAt = NOW, heroes = 0 / 0, stage = 3 },
		infStart = { startedAt = math.huge, heroes = 3, stage = 3 },
		textStage = { startedAt = NOW, heroes = 3, stage = "3" },
		zeroHeroes = { startedAt = NOW, heroes = 0, stage = 3 },
		negativeHeroes = { startedAt = NOW, heroes = -2, stage = 3 },
		zeroStart = { startedAt = 0, heroes = 4, stage = 3 },
		negativeStart = { startedAt = -50, heroes = 4, stage = 3 },
	} :: { [string]: any }
do
	check(isDefault(Config.sanitize(junk, NOW)), `sanitize({name}) must give the defaults`)
end
check(isDefault(Config.sanitize(nil, NOW)), "sanitize(nil) must give the defaults")
do
	local raw = { startedAt = NOW - 100.5, heroes = 3.9, stage = 12.2, extra = true }
	local save = Config.sanitize(raw, NOW)
	equal(save.startedAt, NOW - 101, "sanitize floors the start")
	equal(save.heroes, 3, "sanitize floors the heroes")
	equal(save.stage, 12, "sanitize floors the stage")
	check((save :: any).extra == nil and save ~= raw, "sanitize must build a fresh table")
	local again = Config.sanitize(save, NOW)
	check(
		again.startedAt == save.startedAt and again.heroes == save.heroes and again.stage == save.stage,
		"sanitize must round-trip"
	)
	equal(Config.sanitize({ startedAt = NOW, heroes = 99, stage = 1 }, NOW).heroes, MAX, "heroes cap")
	equal(Config.sanitize({ startedAt = NOW, heroes = 2, stage = 1e12 }, NOW).stage, Config.MAX_STAGE, "stage cap")
	equal(Config.sanitize({ startedAt = NOW, heroes = 2, stage = -7 }, NOW).stage, 1, "stage floor")
	-- A start in the future (another server's clock, or junk) never shortens the wait.
	local future = Config.sanitize({ startedAt = NOW + 9 * DURATION, heroes = 2, stage = 4 }, NOW)
	equal(future.startedAt, NOW, "a future start is read as leaving now")
	equal(Config.canClaim(future, NOW), false, "a future start cannot be claimed at once")
	equal(Config.canClaim(future, NOW + DURATION - 1), false, "a future start waits the whole time")
	equal(Config.canClaim(future, NOW + DURATION), true, "a future start returns after the whole time")
end

-- send and claim ---------------------------------------------------------------------------------------

do
	local save = Config.defaultSave()
	equal(Config.claim(save, NOW), nil, "nothing to claim before sending")
	equal(Config.send(save, 0, 9, NOW), false, "nobody free: not sent")
	equal(Config.send(save, -3, 9, NOW), false, "a negative bench: not sent")
	check(isDefault(save), "a refused send changes nothing")

	equal(Config.send(save, 4, 9, NOW), true, "send")
	equal(save.startedAt, NOW, "send stamps the clock")
	equal(save.heroes, 4, "send saves the heroes")
	equal(save.stage, 9, "send saves the stage")
	equal(Config.isAway(save), true, "away after send")
	equal(Config.returnsAt(save), NOW + DURATION, "returnsAt")
	equal(Config.send(save, 10, 99, NOW + 5), false, "a second send while away")
	equal(save.heroes, 4, "a refused second send keeps the heroes")
	equal(save.stage, 9, "a refused second send keeps the stage")
	equal(save.startedAt, NOW, "a refused second send keeps the start")

	for _, early in { NOW - 5000, NOW, NOW + 1, NOW + DURATION - 1 } do
		equal(Config.canClaim(save, early), false, `canClaim at {early - NOW}s`)
		equal(Config.claim(save, early), nil, `claim at {early - NOW}s`)
	end
	equal(save.startedAt, NOW, "refused claims change nothing")
	equal(Config.canClaim(save, NOW + DURATION), true, "canClaim on return")
	local reward = Config.claim(save, NOW + DURATION)
	local expected = Config.reward(4, 9)
	check(
		reward ~= nil and reward.coins == expected.coins and reward.gems == expected.gems,
		"the reward is the saved one"
	)
	equal(Config.isAway(save), false, "home after the claim")
	equal(Config.claim(save, NOW + DURATION), nil, "a second claim")
	equal(Config.claim(save, NOW + 50 * DURATION), nil, "a second claim much later")

	-- However long it is left, one expedition pays once; a day of prompt play pays 86400 / DURATION.
	local count, clock = 0, NOW + DURATION
	local day = Config.defaultSave()
	while clock < NOW + DURATION + 86400 do
		if Config.send(day, MAX, 3, clock) then
			clock += DURATION
			check(Config.claim(day, clock) ~= nil, "a prompt claim")
			count += 1
		end
	end
	equal(count, perDay, "expeditions in a day")
	equal(Config.send(save, 99, 2, NOW), true, "send with more than the cap")
	equal(save.heroes, MAX, "send caps the heroes")
	equal(Config.send(Config.defaultSave(), 2, -4, NOW), true, "send from a junk stage")
end

-- describe ---------------------------------------------------------------------------------------------

do
	local reward = Config.reward(MAX, 126)
	local away = { returnsAt = NOW + DURATION, reward = reward, heroes = MAX }
	local texts = {
		Config.describe(away, NOW),
		Config.describe(away, NOW + DURATION - 30),
		Config.describe(away, NOW + DURATION),
		Config.describe({ returnsAt = 0, reward = reward, heroes = MAX }, NOW),
		Config.describe({ returnsAt = 0, reward = Config.reward(1, 1), heroes = 1 }, NOW),
		Config.describe({ returnsAt = 0, reward = Config.reward(0, 1), heroes = 0 }, NOW),
	}
	for index, text in texts do
		check(#text > 0 and #text <= 52, `describe {index} is {#text} characters: "{text}"`)
	end
	equal(texts[1], `Back in 8h 0m with {Config.formatReward(reward)}`, "describe away")
	equal(texts[2], `Back in under 1m with {Config.formatReward(reward)}`, "describe nearly back")
	equal(texts[3], `Returned: {Config.formatReward(reward)} to claim`, "describe returned")
	equal(texts[4], `{MAX} bench heroes, 8h: {Config.formatReward(reward)}`, "describe ready")
	equal(texts[5], `1 bench hero, 8h: {Config.formatReward(Config.reward(1, 1))}`, "describe one hero")
	equal(texts[6], `Own more than {TEAM} heroes to send the rest out`, "describe nobody free")
	equal(Config.formatWait(59), "under 1m", "formatWait 59s")
	equal(Config.formatWait(60), "1m", "formatWait 60s")
	equal(Config.formatWait(3599), "59m", "formatWait 3599s")
	equal(Config.formatWait(3600), "1h 0m", "formatWait 1h")
	equal(Config.formatWait(-9), "under 1m", "formatWait negative")
end

-- Wiring -----------------------------------------------------------------------------------------------

local function has(source: string, text: string): boolean
	return string.find(source, text, 1, true) ~= nil
end
local server = fs.readFile("src/ServerScriptService/Expedition/Expedition.server.luau")
check(has(server, "local function onAction(player: Player, action: unknown)"), "the server must read only the action")
check(has(server, "ExpeditionConfig.claim(save, os.time())"), "the server must read the return from its own clock")
check(
	has(server, "ExpeditionConfig.send(save, benchOf(player), farmStageOf(player), os.time())"),
	"the server must count the heroes and read the stage and the clock itself"
)
check(has(server, 'bridge:FindFirstChild("GetHeroLevels")'), "the bench must come from the hero service")
check(has(server, 'local STAGE_ATTRIBUTE = "BattleHighestStage"'), "the stage must come from the server-set attribute")
local claimAt = string.find(server, "ExpeditionConfig.claim(save, os.time())", 1, true)
local grantAt = string.find(server, 'local paid = invokeEconomy(player, "GrantCoins", reward.coins)', 1, true)
check(claimAt ~= nil and grantAt ~= nil and claimAt < grantAt, "a claim must be marked before the Coins are granted")
check(has(server, "save.startedAt, save.heroes = startedAt, heroes"), "a failed payment must be taken back")
check(has(server, "if claiming[player] then"), "two claims must not overlap")
check(has(server, "if not save or claiming[player] then"), "nothing may be sent while a claim is being paid")
check(has(server, "ACTION_COOLDOWN"), "the server must rate-limit requests")
check(
	has(server, "PlayerData.registerSection(SECTION_NAME, writeProfile)")
		and has(server, 'local SECTION_NAME = "expedition"'),
	"the server must save under `expedition`"
)
check(has(server, "PlayerData.releaseSection(player, SECTION_NAME)"), "the server must release its section on leave")
check(has(server, 'AnalyticsHook.record(player, "ExpeditionClaim"'), "a claim is not recorded")
check(
	has(fs.readFile(`{ROOT}/Shared/AnalyticsFunnel.luau`), 'ExpeditionClaim = "ExpeditionClaim"'),
	"the analytics event is not declared"
)
local _, serverEvents = string.gsub(server, "OnServerEvent", "")
equal(serverEvents, 1, "server remote handlers")

local schema = fs.readFile("src/ServerScriptService/Persistence/ProfileSchema.luau")
check(has(schema, "expedition: ExpeditionConfig.SaveData,"), "ProfileSchema type")
check(has(schema, "expedition = ExpeditionConfig.defaultSave()"), "ProfileSchema default")
check(has(schema, "expedition = ExpeditionConfig.sanitize(data.expedition, os.time())"), "ProfileSchema sanitize")

local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AgendaUI.client.luau")
check(has(ui, "ExpeditionConfig.describe(view, now)"), "the Today board must show the expedition")
check(has(ui, "ExpeditionRemotes.Actions.Refresh"), "the Today board must ask for the expedition")
check(has(ui, "(if expeditionWaiting then 1 else 0)"), "a returned expedition must light the dot")
check(
	has(ui, "then ExpeditionRemotes.Actions.Claim") and has(ui, "then ExpeditionRemotes.Actions.Send"),
	"the button must send only the two action names"
)
local _, assigned = string.gsub(ui, "expeditionAction = ", "")
equal(assigned, 1, "the button's action is set in one place")
local _, allFires = string.gsub(ui, "ExpeditionRemotes%.getRemote%(ExpeditionRemotes%.ACTION%):FireServer", "")
local _, plainFires =
	string.gsub(ui, "ExpeditionRemotes%.getRemote%(ExpeditionRemotes%.ACTION%):FireServer%(action%)", "")
local _, refreshFires = string.gsub(
	ui,
	"ExpeditionRemotes%.getRemote%(ExpeditionRemotes%.ACTION%):FireServer%(ExpeditionRemotes%.Actions%.Refresh%)",
	""
)
check(allFires == 2 and plainFires == 1 and refreshFires == 1, "the client must send nothing but the action name")

print(`expedition: {DURATION // 3600}h, up to {MAX} heroes, {Config.reward(MAX, 1).gems} Gems each, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`expedition: {#failures} problem(s)`)
	process.exit(1)
end
print("expedition: OK")
