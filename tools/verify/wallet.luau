--!strict

-- Arena wallet verifier (`lune run tools/verify/wallet.luau`).
--
-- The wallet at the top right of the arena must show the balances upgrades really spend. It used to show a
-- "gold" and "jade" count kept by AutoBattleService alone, which nothing could spend, while hero levels spent
-- the StoryEconomyService purse and gear spent Spirit Iron. This checks that the arena keeps no currency of
-- its own, pays its Coins into the purse, that the wallet reads the purse and Spirit Iron attributes, and
-- that the Archive reserve is moved into the purse.

local fs = require("@lune/fs")
local process = require("@lune/process")

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function has(source: string, text: string, message: string)
	check(string.find(source, text, 1, true) ~= nil, message)
end
local function lacks(source: string, text: string, message: string)
	check(string.find(source, text, 1, true) == nil, message)
end

local SCRIPTS = "src/StarterPlayer/StarterPlayerScripts/"
local arena = fs.readFile("src/ServerScriptService/AutoBattleService.server.luau")
local purse = fs.readFile("src/ServerScriptService/StoryEconomyService.server.luau")
local lineup = fs.readFile("src/ServerScriptService/HeroLineupService.server.luau")
local gear = fs.readFile("src/ServerScriptService/Gear/GearService.luau")
local config = fs.readFile("src/ReplicatedStorage/BattleConfig.luau")
local remotes = fs.readFile("src/ReplicatedStorage/BattleRemotes.luau")
local economy = fs.readFile("src/ReplicatedStorage/Shared/Economy.luau")
local storyEconomyNet = fs.readFile("src/ReplicatedStorage/Shared/StoryEconomyNet.luau")
local ui = fs.readFile(SCRIPTS .. "MurimArenaUI.client.luau")
local guide = fs.readFile(SCRIPTS .. "OnboardingUI.client.luau")
local heroes = fs.readFile(SCRIPTS .. "HeroesLineupUI.client.luau")

-- The arena keeps no currency of its own ---------------------------------------------------------------

for _, field in { "gold", "gems", "scrolls" } do
	lacks(arena, `state.{field}`, `AutoBattleService still keeps its own {field}`)
	lacks(ui, `payload.{field}`, `the arena UI still reads {field} from the battle sync`)
	lacks(guide, `payload.{field}`, `the guide still reads {field} from the battle sync`)
end
local syncType = string.match(remotes, "export type SyncPayload = {.-\n}") or ""
check(syncType ~= "", "BattleRemotes.SyncPayload not found")
for _, field in { "gold:", "gems:", "scrolls:" } do
	lacks(syncType, field, `SyncPayload still carries {field}`)
end
local rewardsType = string.match(config, "export type Rewards = {.-\n}") or ""
has(rewardsType, "gold: number", "Rewards has no gold")
lacks(rewardsType, "gems", "battle Rewards still promise gems nothing pays")
lacks(rewardsType, "scrolls", "battle Rewards still promise scrolls nothing can spend")

-- Battle Coins go into the purse -----------------------------------------------------------------------

local pay = string.match(arena, "local function payCoins%(.-\nend\n") or ""
has(pay, 'bridge:FindFirstChild("GrantCoins")', "payCoins does not use StoryEconomyBridge.GrantCoins")
has(pay, "return 0", "payCoins reports Coins as paid when the purse refused them")
has(pay, "local amount = earned + state.coinsOwed", "Coins the purse refused are not paid later")
check(
	(string.find(pay, "state.coinsOwed = amount", 1, true) or math.huge)
		< (string.find(pay, "bridge:FindFirstChild", 1, true) or 0),
	"Coins are not marked owed before the purse is asked"
)
has(pay, "state.coinsOwed = 0\n\treturn amount", "owed Coins are not cleared once paid")
local idle = string.match(arena, "local function applyIdleRewards%(.-\nend\n") or ""
has(idle, "rewards.gold = payCoins(player,", "idle waves do not pay into the purse")
local story = string.match(arena, "local function applyStoryRewards%(.-\nend\n") or ""
has(story, "rewards.gold = payCoins(player, state, rewards.gold)", "stage clears do not pay into the purse")

-- The purse and Spirit Iron publish their balances ------------------------------------------------------

has(storyEconomyNet, 'ClearEpisode = "ClearEpisode"', "the legacy remote name changed")
local storyRemoteNames = string.match(storyEconomyNet, "StoryEconomyNet%.RemoteNames = {.-\n}") or ""
has(storyRemoteNames, "StoryEconomyNet.ClearEpisode,", "the legacy remote is no longer provisioned")
local _, legacyReferences = string.gsub(purse, "ClearEpisode", "")
check(legacyReferences == 1, "the legacy remote must only be referenced by its discard handler")
has(
	purse,
	"remotes[StoryEconomyNet.ClearEpisode].OnServerEvent:Connect(function()\n\t\treturn\n\tend)",
	"the legacy request must be ignored without touching the wallet or progress"
)

has(economy, 'COINS_ATTRIBUTE = "MurimCoins"', "Economy.COINS_ATTRIBUTE")
has(economy, 'GEMS_ATTRIBUTE = "MurimGems"', "Economy.GEMS_ATTRIBUTE")
local sync = string.match(purse, "local function sync%(player: Player%).-\nend\n") or ""
has(sync, "player:SetAttribute(Economy.COINS_ATTRIBUTE, state.coins)", "the purse does not publish Coins")
has(sync, "player:SetAttribute(Economy.GEMS_ATTRIBUTE, state.gems)", "the purse does not publish Gems")
has(gear, "player:SetAttribute(EconomyConfig.BALANCE_ATTRIBUTE, armory.spiritIron)", "Spirit Iron is not published")

-- Every change to the purse is followed by a sync before the function ends.
for body in string.gmatch(purse, "\nlocal function [%w_]+%(.-\nend\n") do
	local name = string.match(body, "local function ([%w_]+)") or "?"
	if
		name ~= "applyProfile"
		and (string.find(body, "state%.coins [-+]?= ") or string.find(body, "state%.gems [-+]?= "))
	then
		has(body, "sync(player)", `{name} changes the purse without publishing it`)
	end
end

-- The wallet shows those balances ----------------------------------------------------------------------

has(ui, "[Economy.COINS_ATTRIBUTE] = goldValue", "the wallet's coin pill is not the purse's Coins")
has(ui, "[Economy.GEMS_ATTRIBUTE] = gemValue", "the wallet's jade pill is not the purse's Gems")
has(ui, "[EconomyConfig.BALANCE_ATTRIBUTE] = ironValue", "the wallet has no Spirit Iron pill")
has(ui, "player:GetAttributeChangedSignal(attribute):Connect(show)", "the wallet does not follow its balances")
lacks(ui, "scrollValue", "the wallet still shows scrolls nothing can spend")
has(guide, "player:GetAttributeChangedSignal(Economy.COINS_ATTRIBUTE)", "the guide does not watch the purse")

-- The Archive reserve is moved into the purse ----------------------------------------------------------

local drain = string.match(lineup, "local function drainReserve%(.-\nend\n") or ""
has(drain, 'invokePurse(player, "GrantCoins", amount)', "reserve Coins are not moved into the purse")
has(drain, 'invokePurse(player, "GrantGems", amount)', "reserve Gems are not moved into the purse")
local _, subtractions = string.gsub(drain, "if invokePurse%(.-then\n%s+state%.reserve%a+ %-= amount", "")
check(subtractions == 2, "the reserve is emptied without the purse having taken it")
local claim = string.match(lineup, "local function claimArchive%(.-\nend\n") or ""
has(claim, "drainReserve(player, state)", "an Archive chest is not paid into the purse")
local join = string.match(lineup, "local function onPlayerAdded%(.-\nend\n") or ""
has(join, "drainReserve(player, state)", "an old reserve is not moved into the purse on join")
has(heroes, "(storyGems or 0) +", "the Heroes panel does not show the purse's Gems")

if #failures > 0 then
	for _, message in failures do
		print(`  FAIL {message}`)
	end
	print(`wallet: {#failures} problem(s)`)
	process.exit(1)
end
print(`wallet: {checks} checks`)
print("wallet: OK")
