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

local tracker = load(`{ROOT}/Shared/GoalTracker`)
local roster = load(`{ROOT}/HeroRoster`)
local upgrades = load(`{ROOT}/HeroUpgradeConfig`)
local campaign = load(`{ROOT}/Shared/TowerCampaignConfig`)

local panels = { Heroes = true, SummoningHall = true, IdleSpoils = true, Storyline = true } :: { [string]: boolean }
local function evaluate(snapshot: any, won: any, heroId: string, kind: string): any
	local goal = assert(tracker.evaluate(snapshot, won, { heroId = heroId, kind = kind }))
	assert(panels[goal.panel], goal.panel)
	assert(goal.heroName == roster.getHero(heroId).name)
	return goal
end

local function expect(goal: any, status: string, panel: string, missing: string?)
	assert(goal.status == status and goal.panel == panel, goal.summary)
	assert((if goal.missing then goal.missing.resource else nil) == missing, goal.summary)
end

local function need(goal: any, index: number, resource: string, current: number, required: number)
	local item = assert(goal.needs[index], goal.summary)
	assert(item.resource == resource and item.current == current and item.required == required, goal.summary)
end

for tier, heroId in { "char_0001", "char_0002", "char_0201", "char_0600" } do
	local level, stars, ascension = tier * 18, tier, tier - 1
	local hero = { level = level, stars = stars, ascension = ascension }
	local state = { heroes = { [heroId] = hero }, shards = { [heroId] = 0 } }
	local levelCost = roster.getLevelCost(level)
	local goal = evaluate(state, levelCost - 1, heroId, "level")
	need(goal, 1, "won", levelCost - 1, levelCost)
	expect(goal, "progress", "IdleSpoils", "won")
	expect(evaluate(state, levelCost, heroId, "level"), "ready", "Heroes")

	local shards, won = roster.getStarUpCost(stars)
	state.shards[heroId] = shards - 1
	goal = evaluate(state, won - 1, heroId, "star")
	need(goal, 1, "shards", shards - 1, shards)
	need(goal, 2, "won", won - 1, won)
	expect(goal, "progress", "SummoningHall", "shards")
	state.shards[heroId] = shards
	expect(evaluate(state, won - 1, heroId, "star"), "progress", "IdleSpoils", "won")
	expect(evaluate(state, won, heroId, "star"), "ready", "Heroes")

	local cap = roster.getLevelCap(stars, ascension)
	local requiredStars = upgrades.getRequiredStars(ascension)
	local ascendCost = upgrades.getAscendCost(ascension)
	goal = evaluate(state, ascendCost - 1, heroId, "ascend")
	need(goal, 1, "level", level, cap)
	need(goal, 2, "stars", stars, requiredStars)
	need(goal, 3, "won", ascendCost - 1, ascendCost)
	expect(goal, "blocked", "Heroes", "level")
	hero.level = cap
	expect(evaluate(state, ascendCost - 1, heroId, "ascend"), "progress", "IdleSpoils", "won")
	expect(evaluate(state, ascendCost, heroId, "ascend"), "ready", "Heroes")
	goal = evaluate(state, ascendCost, heroId, "level")
	need(goal, 1, "level cap", cap, cap + 1)
	expect(goal, "blocked", "Heroes", "level cap")

	hero.ascension = tier
	hero.level = roster.getLevelCap(stars, tier)
	goal = evaluate(state, 0, heroId, "ascend")
	need(goal, 2, "stars", stars, upgrades.getRequiredStars(tier))
	expect(goal, "blocked", "Heroes", "stars")
end

for _, heroId in { "char_0005", "char_0009", "char_0201" } do
	local path = assert(roster.getAwakening(heroId))
	local hero = { level = 1, stars = roster.MAX_STARS - 1 }
	local state = {
		heroes = { [heroId] = hero },
		shards = { [heroId] = path.shardCost - 1 },
		awakeningMaterials = { [path.materialId] = path.materialCost - 1 },
		awakeningRequirements = { legendTrialCleared = false },
		awakened = { [heroId] = false },
	}
	local resourceIndex = 1
	if path.evolved.stars > roster.MAX_STARS then
		local goal = evaluate(state, 0, heroId, "awaken")
		need(goal, 1, "stars", hero.stars, roster.MAX_STARS)
		expect(goal, "blocked", "Heroes", "stars")
		hero.stars = roster.MAX_STARS
		resourceIndex += 1
	end
	if path.requirement then
		local goal = evaluate(state, 0, heroId, "awaken")
		need(goal, resourceIndex, "legendTrialCleared", 0, 1)
		expect(goal, "progress", "Storyline", "legendTrialCleared")
		state.awakeningRequirements.legendTrialCleared = true
		resourceIndex += 1
	end
	local goal = evaluate(state, nil, heroId, "awaken")
	need(goal, resourceIndex, "shards", path.shardCost - 1, path.shardCost)
	need(goal, resourceIndex + 1, path.materialId, path.materialCost - 1, path.materialCost)
	assert(goal.needs[resourceIndex + 1].label == campaign.getMaterial(path.materialId).name)
	assert(#goal.needs == resourceIndex + 1)
	expect(goal, "progress", "SummoningHall", "shards")
	state.shards[heroId] = path.shardCost
	expect(evaluate(state, nil, heroId, "awaken"), "progress", "Storyline", path.materialId)
	state.awakeningMaterials[path.materialId] = path.materialCost
	expect(evaluate(state, nil, heroId, "awaken"), "ready", "Heroes")
	state.awakened[heroId] = true
	expect(evaluate(state, nil, heroId, "awaken"), "complete", "Heroes")
	assert(table.find(tracker.availableKinds(state, heroId), "awaken"))
end

local id = "char_0001"
local stars, ascension = roster.MAX_STARS, upgrades.MAX_ASCENSION
local maxed =
	{ heroes = { [id] = { level = roster.getLevelCap(stars, ascension), stars = stars, ascension = ascension } } }
for _, kind in { "level", "star", "ascend" } do
	expect(evaluate(maxed, 0, id, kind), "complete", "Heroes")
end
local noPath = assert(roster.LaunchHeroes[1]).id
for _, hero in roster.LaunchHeroes do
	if not roster.getAwakening(hero.id) then
		noPath = hero.id
		break
	end
end
assert(not table.find(tracker.availableKinds(nil, noPath), "awaken"))
expect(evaluate({ heroes = { [noPath] = { level = 1, stars = 1 } } }, nil, noPath, "awaken"), "complete", "Heroes")
assert(#tracker.availableKinds(nil, "unknown") == 0)

local unowned = evaluate(nil, nil, id, "level")
expect(unowned, "unowned", "SummoningHall")
assert(#unowned.needs == 0)
unowned = evaluate({ heroes = {}, shards = { [id] = 3 } }, 0, id, "level")
expect(unowned, "unowned", "SummoningHall", if unowned.needs[1].required > 3 then "shards" else nil)
need(unowned, 1, "shards", 3, roster.Rarities[roster.getHero(id).rarity].unlockShards)
local dirty = { heroes = { [id] = { level = 0 / 0, stars = -2, ascension = "bad" } }, shards = { [id] = -4 } }
need(evaluate(dirty, 0 / 0, id, "level"), 1, "won", 0, roster.getLevelCost(0))
local shardCost, wonCost = roster.getStarUpCost(1)
local dirtyStar = evaluate(dirty, -7, id, "star")
need(dirtyStar, 1, "shards", 0, shardCost)
need(dirtyStar, 2, "won", 0, wonCost)
local dirtyAscend = evaluate(dirty, "bad", id, "ascend")
need(dirtyAscend, 1, "level", 0, roster.getLevelCap(0, 0))
need(dirtyAscend, 2, "stars", 0, upgrades.getRequiredStars(0))
need(dirtyAscend, 3, "won", 0, upgrades.getAscendCost(0))

assert(tracker.evaluate(nil, nil, nil) == nil)
assert(tracker.evaluate(nil, nil, { heroId = id }) == nil)
assert(tracker.evaluate(nil, nil, { heroId = "unknown", kind = "level" }) == nil)
assert(tracker.getPin() == nil)
local notifications = {}
local disconnect = tracker.onChanged(function(pin: any)
	table.insert(notifications, if pin then `{pin.heroId}:{pin.kind}` else "cleared")
end)
assert(not tracker.pin("unknown", "level"))
assert(not tracker.pin(id, "bogus"))
assert(tracker.pin(id, "level"))
assert(tracker.pin(id, "level"))
assert(tracker.pin(id, "ascend"))
assert(tracker.pin("char_0005", "awaken"))
assert(tracker.getPin().heroId == "char_0005" and tracker.getPin().kind == "awaken")
tracker.unpin()
tracker.unpin()
assert(tracker.getPin() == nil)
assert(table.concat(notifications, ",") == `{id}:level,{id}:ascend,char_0005:awaken,cleared`)
disconnect()
assert(tracker.pin(id, "star"))
tracker.unpin()
assert(#notifications == 4)

local function ui(name: string): string
	return fs.readFile(`src/StarterPlayer/StarterPlayerScripts/{name}.client.luau`)
end

local function has(source: string, fragment: string)
	assert(source:find(fragment, 1, true), `Missing {fragment}`)
end

for panel, file in
	{
		Heroes = "HeroesLineupUI",
		SummoningHall = "SummoningHallUI",
		IdleSpoils = "IdleSpoilsUI",
		Storyline = "StorylineUI",
	}
do
	local source = ui(file)
	has(source, "PanelRouter.register(PANEL_NAME,")
	local literal = source:match('local PANEL_NAME = "([^"]+)"')
	if not literal then
		local config = assert(source:match("local PANEL_NAME = (%w+)%.PANEL_NAME"))
		local path = assert(source:match(`local {config} = require%(ReplicatedStorage%.([%w.]+)%)`))
		local configSource = fs.readFile(`{ROOT}/{path:gsub("%.", "/")}.luau`)
		literal = configSource:match('PANEL_NAME = "([^"]+)"')
	end
	assert(literal == panel, file)
end

local module = fs.readFile(`{ROOT}/Shared/GoalTracker.luau`)
local heroes = ui("HeroesLineupUI")
local arena = ui("MurimArenaUI")
-- Build and static analysis can pass even when a large LocalScript exceeds Luau's register limit.
assert(luau.load(heroes, { debugName = "HeroesLineupUI" }))
assert(luau.load(arena, { debugName = "MurimArenaUI" }))
for _, source in { heroes, arena } do
	has(source, "require(ReplicatedStorage.Shared.GoalTracker)")
	has(source, "GoalTracker.onChanged(")
end
local strip = assert(heroes:match('Name = "PinnedGoalStrip".-GoalUI%.refreshStrip%(%)%s*.-\nend'))
local controls = assert(heroes:match("local kind: GoalTracker%.Kind%?.-contentY %+= GoalUI%.controlsHeight"))
local pill = assert(arena:match("local pin = GoalTracker%.getPin%(%)%s*.-pulseGoal%(route"))
for _, fragment in { '"Pin goal"', '"Pin Awaken"', '"Unpin"', "GoalTracker.pin(", "touch(30)" } do
	has(controls, fragment)
end
for _, fragment in { "touch(44)", "GoalTracker.unpin", "goal.summary", "PanelRouter.open(goal.panel)" } do
	has(strip, fragment)
end
has(heroes, "math.max(height, Viewport.TOUCH_MIN)")
has(heroes, "body.Position.Y.Offset + height")
has(heroes, "PANEL_SIZE + Vector2.new(0, GoalUI.extraHeight())")
has(arena, "height = Viewport.TOUCH_MIN")
for _, caption in { "Prestige ready", "Summon ready", "Train a fighter", "Next Campaign act", "Keep fighting" } do
	has(pill, caption)
end

local function noCjk(source: string)
	for _, point in utf8.codes(source) do
		assert(
			not (
					point >= 0x3400 and point <= 0x9FFF
					or point >= 0xF900 and point <= 0xFAFF
					or point >= 0x20000 and point <= 0x323AF
				),
			"Unexpected CJK characters"
		)
	end
end

local routes = assert(heroes:match("local GoalUI = {.-\n}"))
for _, source in { module, strip, controls, pill, routes } do
	noCjk(source)
	for _, digits in { 1000, 3000, 8000, 20000, 2500, 6000, 15000, 36000, 90000 } do
		assert(not source:find(`%f[%d]{digits}%f[%D]`), `Duplicated upgrade cost {digits}`)
	end
	assert(not source:find("STAR_UP_") and not source:find("ASCEND_COINS"))
	local copy = source:gsub('"IdleSpoils"', ""):gsub("{[^{}]*}", function(piece)
		-- Ignore interpolation expressions, retaining quoted labels in table literals.
		return if piece:find('"', 1, true) then piece else ""
	end)
	for literal in copy:gmatch('["`]([^"`\n]*)["`]') do
		for _, banned in { "edict", "spoils", "squad level", "coins", "gold", "murim" } do
			assert(not literal:lower():find(banned, 1, true), literal)
		end
	end
end
noCjk(fs.readFile("tools/verify/goaltracker.luau"))

print("Goal requirements, session pins, registered sources and UI wiring verified")
