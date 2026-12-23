--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")

local ROOT = "src/ReplicatedStorage"
local loaded: { [string]: any } = {}

local function node(path: string): any
	return setmetatable({ path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return node((string.gsub(path, "/[^/]+$", "")))
			end
			return node(`{path}/{key}`)
		end,
	})
end

local function load(path: string): any
	if not loaded[path] then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				game = {
					GetService = function(_, name: string): any
						assert(name == "ReplicatedStorage", name)
						return node(ROOT)
					end,
				},
				Color3 = {
					fromRGB = function(r: number, g: number, b: number): any
						return { R = r / 255, G = g / 255, B = b / 255 }
					end,
				},
				require = function(target: any): any
					return load(target.path)
				end,
			},
		})()
	end
	return loaded[path]
end

local rewards = load(`{ROOT}/Shared/RewardFollowUp`)
local roster = load(`{ROOT}/HeroRoster`)
local summoning = load(`{ROOT}/Shared/SummoningConfig`)

local function assertCredits(receipt: any, expected: { string })
	local lines = rewards.creditLines(receipt)
	assert(#lines == #expected, table.concat(lines, " / "))
	for index, line in lines do
		assert(line == expected[index], line)
		assert(not line:lower():find("ticket", 1, true), line)
	end
end

assertCredits(nil, {})
assertCredits({}, {})
assertCredits({ coins = 0, xp = 0, encounter = { coins = 0, gems = 0 } }, {})
assertCredits({ coins = 0 / 0, xp = -4, encounter = { coins = -2, gems = 0 / 0 } }, {})
assertCredits({ coins = math.huge, encounter = { gems = -1 } }, {})
assertCredits({ spiritIron = 20, edicts = 99, gems = 9 }, {})
assertCredits({ coins = 301, xp = 15 }, { "+301 to your Won balance", "+15 to Hero XP" })
assertCredits(
	{ coins = 900, xp = 12, encounter = { name = "Visitor", coins = 102, gems = 3 } },
	{ "+1,002 to your Won balance", "+12 to Hero XP", "+3 to your Gems balance" }
)
assertCredits({ coins = -9, xp = 0 / 0, encounter = { coins = 7, gems = 0 } }, { "+7 to your Won balance" })
assertCredits({ encounter = { gems = 1 } }, { "+1 to your Gems balance" })

local cost = summoning.EDICT_COST
local hero = { level = 1, stars = 1 }
local levelCost = roster.getLevelCost(hero.level)
assert(not rewards.canTrain(hero, nil))
assert(not rewards.canTrain(nil, levelCost))
assert(not rewards.canTrain(hero, levelCost - 1))
assert(not rewards.canTrain({ level = roster.getLevelCap(1, nil), stars = 1 }, levelCost * 1000))
assert(rewards.canTrain(hero, levelCost))

local function assertAction(tickets: number?, canTrain: boolean, label: string, panel: string)
	local action = rewards.nextAction(tickets, canTrain)
	assert(action.label == label and action.panel == panel, action.label)
end

assertAction(cost, true, "Summon", "SummoningHall")
assertAction(cost, false, "Summon", "SummoningHall")
assertAction(cost - 1, true, "Train", "Heroes")
assertAction(nil, true, "Train", "Heroes")
assertAction(nil, rewards.canTrain(hero, nil), "Campaign", "Story")
assertAction(0 / 0, false, "Campaign", "Story")
assertAction(cost - 1, false, "Campaign", "Story")

local function has(source: string, fragment: string)
	assert(source:find(fragment, 1, true), `Missing {fragment}`)
end

local function cleanCopy(copy: string)
	for _, banned in { "spoils", "edict", "squad level", "squad lv", "murim" } do
		assert(not copy:lower():find(banned, 1, true), copy)
	end
	for _, point in utf8.codes(copy) do
		assert(not (point >= 0x3400 and point <= 0x9FFF or point >= 0x20000 and point <= 0x323AF), copy)
	end
end

local function copyExists(source: string, fragment: string)
	local start = assert(source:find(fragment, 1, true), `Missing copy: {fragment}`)
	local line = source:sub(1, start):match("[^\n]*$") .. source:sub(start + 1):match("^[^\n]*")
	-- Inspect the displayed replacement, leaving legacy server text used as a match key alone.
	local replacement = line:match('gsub%(".-", (".-")%)')
	local displayed = replacement or line:match("`([^`]+)") or line
	cleanCopy((displayed:gsub("{[^}]*}", "")))
end

local function ui(name: string): string
	return fs.readFile(`src/StarterPlayer/StarterPlayerScripts/{name}.client.luau`)
end

local idle = ui("IdleSpoilsUI")
local heroes = ui("HeroesLineupUI")
local hall = ui("SummoningHallUI")
local info = fs.readFile(`{ROOT}/Shared/InfoContent.luau`)
local dao = fs.readFile(`{ROOT}/DaoTreeConfig.luau`)

has(idle, "RewardFollowUp.creditLines(summary)")
has(idle, "RewardFollowUp.nextAction(summonTickets, canTrain)")
has(idle, "PanelRouter.open(followAction.panel)")
has(idle, "if summary and (not notice or notice.ok) then")
has(idle, "elseif notice and not notice.ok then")
has(idle, "followButton.Visible = false")
has(heroes, "RewardFollowUp.canTrain(")
has(heroes, "PanelRouter.register(PANEL_NAME")
has(hall, "RewardFollowUp.summonFailure(text)")
has(hall, "PanelRouter.register(PANEL_NAME")
has(heroes, "local PANEL_NAME = HeroLineupRemotes.PANEL_NAME")
has(hall, "local PANEL_NAME = SummoningRemotes.PANEL_NAME")
has(fs.readFile(`{ROOT}/HeroLineupRemotes.luau`), 'PANEL_NAME = "Heroes"')
has(fs.readFile(`{ROOT}/Shared/SummoningRemotes.luau`), 'PANEL_NAME = "SummoningHall"')
has(ui("MurimArenaUI"), 'PanelRouter.register("Story",')

for _, fragment in
	{
		'rewardRow(1, "Won")',
		"Collected {away} of rewards",
		"then tap Collect",
		"Come back after midnight UTC",
		"Try Collect again shortly",
		'of rewards")))',
	}
do
	copyExists(idle, fragment)
end
for _, fragment in
	{
		"Empty\\nTap + on a fighter",
		"Clear Stage {formation.stage}",
		"Bring out a beast first",
		"Claim Idle Rewards for more Won",
		"Train to\\nLv {skill.unlock}",
	}
do
	copyExists(heroes, fragment)
end
for _, fragment in { "Limited closed\\nPick Standard", "Pick Standard to summon", "Wait for {cost - edicts} more" } do
	copyExists(hall, fragment)
end
for _, case in
	{
		{ "This limited banner is no longer available. No Tickets were spent.", "Pick Standard." },
		{ "Summoning 10x needs 10 Summon Tickets (you have 3).", "Wait for more Tickets." },
		{ "The summon failed. No Tickets were spent.", "Try again in a moment." },
	}
do
	local copy = rewards.summonFailure(case[1])
	has(copy, case[2])
	cleanCopy(copy)
end

copyExists(info, "Idle Rewards cap at")
copyExists(info, "of rewards at once")
local doubleRewards = assert(dao:match('name = "Double Rewards".-effect = "[^"]+"'))
has(doubleRewards, 'effect = "idleSpoils"')
cleanCopy(assert(doubleRewards:match('name = "([^"]+)"')))

print("Reward receipts, follow-up routes and actionable state copy verified")
