--[[
	Headless test of the 悟道 Dao Tree rules (run with Lune from the repo root):

	  lune run tools/verify/daotree.luau

	DaoTreeConfig and RebirthConfig are pure Luau, so both are loaded straight from source. Checks the tree data
	(8-12 nodes, every effect kind, parents before children, costs, labels that fit a node), purchase
	validation (`canBuy`), the respec rule, Insight accounting, the Rebirth Head Start rules (restart stage,
	no seals for skipped stages) and the saved keys `rebirth.dao` / `rebirth.runStart` (defaults, clamping,
	orphaned and overspent trees). The live remotes and the scroll are covered by smoke.luau.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local Tree = luau.load(fs.readFile("src/ReplicatedStorage/DaoTreeConfig.luau"), { debugName = "DaoTreeConfig" })()
local Rebirth = luau.load(fs.readFile("src/ReplicatedStorage/RebirthConfig.luau"), {
	debugName = "RebirthConfig",
	environment = {
		script = { Parent = { DaoTreeConfig = "DaoTreeConfig" } },
		require = function(): any
			return Tree
		end,
	},
})()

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
local function count(t: { [any]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

-- Data --------------------------------------------------------------------------------------------
local NODES = Tree.NODES
check(#NODES >= 8 and #NODES <= 12, `the tree has {#NODES} nodes, expected 8-12`)
local seen: { [string]: number } = {}
local kinds: { [string]: boolean } = {}
local roots = 0
for index, node in NODES do
	local id = node.id
	check(
		type(id) == "string" and string.match(id, "^[a-z_]+$") ~= nil and not seen[id],
		`node {index} id is bad or repeated`
	)
	seen[id] = index
	check(
		type(node.name) == "string" and #node.name >= 3 and #node.name <= 18,
		`{id}: name does not fit a node (3-18 chars)`
	)
	check(
		type(node.hanzi) == "string" and #node.hanzi == 6 and string.find(node.hanzi, "^[\228-\233]") ~= nil,
		`{id}: hanzi must be two characters`
	)
	check(table.find(Tree.EFFECT_KINDS, node.effect) ~= nil, `{id}: unknown effect {tostring(node.effect)}`)
	kinds[node.effect] = true
	check(type(node.perRank) == "number" and node.perRank > 0, `{id}: perRank must be positive`)
	check(type(node.costs) == "table" and #node.costs >= 1 and #node.costs <= 5, `{id}: needs 1-5 ranks`)
	local previous = 0
	for rank, cost in node.costs do
		check(
			type(cost) == "number" and cost == math.floor(cost) and cost >= 1,
			`{id}: rank {rank} cost {tostring(cost)}`
		)
		check(cost >= previous, `{id}: rank {rank} is cheaper than the rank before it`)
		previous = cost
	end
	check(node.x >= 0 and node.x <= 1 and node.y >= 0 and node.y <= 1, `{id}: position is off the scroll`)
	if node.requires == nil then
		roots += 1
	else
		local parent = seen[node.requires]
		check(
			parent ~= nil and parent < index,
			`{id}: requires {tostring(node.requires)}, which is not listed before it`
		)
		local parentNode = Tree.get(node.requires)
		check(parentNode ~= nil and parentNode.y < node.y, `{id}: sits above the node it requires`)
	end
	equal(Tree.get(id), node, `get({id})`)
	equal(Tree.maxRank(node), #node.costs, `maxRank({id})`)
	for rank = 1, #node.costs do
		local text = Tree.describe(node, rank)
		check(
			type(text) == "string" and #text >= 5 and #text <= 44,
			`{id}: describe rank {rank} reads "{tostring(text)}"`
		)
		check(
			string.find(text, "nan", 1, true) == nil and string.find(text, "inf", 1, true) == nil,
			`{id}: describe prints {text}`
		)
	end
	-- No two nodes may sit on top of each other (node boxes are 148x64 on a 568x336 field).
	for other = 1, index - 1 do
		local a = NODES[other]
		local dx = math.abs(a.x - node.x) * (568 - 148)
		local dy = math.abs(a.y - node.y) * (336 - 64)
		check(dx >= 148 + 8 or dy >= 64 + 8, `{id} overlaps {a.id} on the scroll`)
	end
end
equal(roots, 1, "root nodes")
for _, kind in Tree.EFFECT_KINDS do
	check(kinds[kind], `no node gives {kind}`)
end
for _, bad in { nil, 7, {}, false, "", "nope", "dao_heart " } do
	equal(Tree.get(bad), nil, `get({tostring(bad)})`)
end
local headStartNode = Tree.get("past_life")
check(
	headStartNode ~= nil and headStartNode.effect == "headStart",
	"the Rebirth Head Start node (past_life) is missing"
)
check(
	headStartNode and string.find(headStartNode.name, "Head Start", 1, true),
	"past_life is not named Rebirth Head Start"
)

-- The whole tree is affordable under the seal cap, but not from one rebirth.
local totalCost = Tree.totalCost()
check(
	totalCost <= Rebirth.MAX_DAO_SEALS,
	`the tree costs {totalCost} Insight, over the {Rebirth.MAX_DAO_SEALS} seal cap`
)
check(totalCost > Rebirth.sealsForRebirth(90, 0).total, "one rebirth from stage 90 buys the whole tree")

-- Effects stay inside what the game can take.
local full: { [string]: number } = {}
for _, node in NODES do
	full[node.id] = #node.costs
end
local fullEffects = Tree.effects(full)
local empty = Tree.effects({})
for _, kind in Tree.EFFECT_KINDS do
	equal(empty[kind], 0, `effect {kind} with no ranks`)
	check(fullEffects[kind] > 0 and fullEffects[kind] < math.huge, `effect {kind} with the full tree`)
end
check(fullEffects.headStart <= 0.9, "the full tree restarts above 90% of the record")
check(fullEffects.spd <= 0.25, "the full tree gives more than +25% SPD")
check(fullEffects.qiRate <= 5 and fullEffects.idleSpoils <= 5, "the full tree multiplies Qi or spoils by more than 6")
do
	local stageSource = fs.readFile("src/ReplicatedStorage/StageConfig.luau")
	local base = 8 * 60 * 60
	check(
		string.find(stageSource, "IDLE_CAP_SECONDS = 8 * 60 * 60", 1, true) ~= nil,
		"StageConfig.IDLE_CAP_SECONDS moved"
	)
	check(
		string.find(stageSource, "MAX_IDLE_CAP_SECONDS = 24 * 60 * 60", 1, true) ~= nil
			and base + fullEffects.offlineCap <= 24 * 60 * 60,
		"the full tree raises the idle cap past StageConfig.MAX_IDLE_CAP_SECONDS"
	)
	local offline = fs.readFile("src/ServerScriptService/Persistence/OfflineGains.luau")
	check(
		string.find(offline, "MAX_EXTRA_SECONDS = 16 * 60 * 60", 1, true) ~= nil
			and fullEffects.offlineCap <= 16 * 60 * 60,
		"the full tree raises the offline cap past OfflineGains.MAX_EXTRA_SECONDS"
	)
	-- Idle Coins with the full tree and the seal cap stay under the chest limit at stage 100.
	local coins = (base + fullEffects.offlineCap)
		/ 60
		* (2 + 100)
		* Rebirth.getMultiplier(Rebirth.MAX_DAO_SEALS)
		* (1 + fullEffects.idleSpoils)
	check(coins <= 1e12 * 4, `a full chest at stage 100 would hold {coins} Coins, far past the 1e12 chest limit`)
end
-- Ranks past the top, unknown ids and junk add nothing.
equal(Tree.effects({ dao_heart = 99 }).qiRate, Tree.effects({ dao_heart = 3 }).qiRate, "effects of a rank past the top")
equal(Tree.effects({ nope = 5 } :: any).qiRate, 0, "effects of an unknown node")
equal(Tree.spent({ dao_heart = 99 }), 6, "spent on a rank past the top")
equal(Tree.spent({}), 0, "spent on nothing")
equal(Tree.spent(full), totalCost, "spent on the full tree")
equal(Tree.insight(10, { dao_heart = 2 }), 7, "insight after two ranks")
equal(Tree.insight(2, { dao_heart = 3 }), 0, "insight never goes negative")
equal(Tree.insight(10.9, {}), 10, "insight floors the seals")

-- Purchase validation ---------------------------------------------------------------------------
local function buy(ranks: { [string]: number }, seals: number, id: any): (number?, string?)
	return Tree.canBuy(ranks, seals, id)
end
do
	local cost, reason = buy({}, 5, "dao_heart")
	equal(cost, 1, "first rank of the root costs")
	equal(reason, nil, "first rank of the root reason")
	for _, bad in { nil, 7, {}, true, "", "nope", "DAO_HEART" } do
		local c, r = buy({}, 999, bad)
		check(c == nil and type(r) == "string", `canBuy accepts node id {tostring(bad)}`)
	end
	-- Not enough Insight: exactly one short, and everything already spent.
	check(buy({}, 0, "dao_heart") == nil, "bought the root with no seals")
	check(buy({ dao_heart = 1 }, 2, "dao_heart") == nil, "bought rank 2 (cost 2) with 1 Insight left")
	equal(buy({ dao_heart = 1 }, 3, "dao_heart"), 2, "rank 2 with exactly enough Insight")
	-- Top rank.
	check(buy({ dao_heart = 3 }, 999, "dao_heart") == nil, "bought past the top rank")
	check(buy({ dao_heart = 99 }, 999, "dao_heart") == nil, "bought past a corrupt rank")
	-- Parent needed.
	for _, node in NODES do
		if node.requires then
			local c, r = buy({}, 999, node.id)
			check(
				c == nil and r ~= nil and string.find(r, "first", 1, true),
				`{node.id} can be bought without {node.requires}`
			)
			local path: { [string]: number } = {}
			local at = node
			while at.requires do
				path[at.requires] = 1
				at = Tree.get(at.requires)
			end
			equal(buy(path, 999, node.id), node.costs[1], `{node.id} with its path owned`)
		end
	end
	-- Buying everything, cheapest legal step first, spends exactly the tree's cost.
	local ranks: { [string]: number } = {}
	local seals = totalCost
	local steps = 0
	local progressed = true
	while progressed do
		progressed = false
		for _, node in NODES do
			local c = buy(ranks, seals, node.id)
			if c then
				ranks[node.id] = (ranks[node.id] or 0) + 1
				steps += 1
				progressed = true
				check(Tree.insight(seals, ranks) >= 0, "Insight went negative while buying")
			end
		end
	end
	equal(Tree.spent(ranks), totalCost, "Insight spent buying the whole tree")
	equal(Tree.insight(seals, ranks), 0, "Insight left after buying the whole tree")
	for _, node in NODES do
		equal(ranks[node.id], #node.costs, `final rank of {node.id}`)
		check(buy(ranks, 1e9, node.id) == nil, `{node.id} can be bought past the top`)
	end
	check(steps > #NODES, "the tree has no multi-rank nodes")
end

-- Respec: once per rebirth, never with nothing to refund.
do
	local ok, reason = Tree.canRespec({ ranks = {}, respecAt = -1 }, 5)
	check(not ok and type(reason) == "string", "respec of an empty tree is allowed")
	check(Tree.canRespec({ ranks = { dao_heart = 1 }, respecAt = -1 }, 1), "first respec is refused")
	check(Tree.canRespec({ ranks = { dao_heart = 1 }, respecAt = 2 }, 3), "respec after a new rebirth is refused")
	check(
		not Tree.canRespec({ ranks = { dao_heart = 1 }, respecAt = 3 }, 3),
		"second respec in the same life is allowed"
	)
	check(
		not Tree.canRespec({ ranks = { dao_heart = 1 }, respecAt = 9 }, 3),
		"respec with a marker from the future is allowed"
	)
end

-- Rebirth Head Start ----------------------------------------------------------------------------
equal(Tree.headStartStage({}, 90), 0, "restart stage with no ranks")
equal(Tree.headStartStage({ dao_heart = 3 }, 90), 0, "restart stage without the head start node")
equal(Tree.headStartStage({ dao_heart = 1, past_life = 1 }, 90), 9, "restart stage at rank 1 of a record of 90")
equal(Tree.headStartStage({ dao_heart = 1, past_life = 5 }, 90), 45, "restart stage at rank 5 of a record of 90")
equal(Tree.headStartStage({ dao_heart = 1, past_life = 5 }, 0), 0, "restart stage with no record")
equal(Tree.headStartStage({ dao_heart = 1, past_life = 5 }, 1), 0, "restart stage of a record of 1")
for _, bad in { 0 / 0, math.huge, -math.huge, -40 } do
	equal(Tree.headStartStage({ past_life = 5 }, bad), 0, `restart stage of a record of {tostring(bad)}`)
end
for best = 0, 300 do
	for rank = 0, 5 do
		local start = Tree.headStartStage({ dao_heart = 1, past_life = rank }, best)
		check(
			start == math.floor(start) and start >= 0 and start <= math.max(0, best - 1),
			`restart {start} of record {best}`
		)
	end
end
-- A rebirth from below the head start share restarts where the player was, not above it: record 100 with the
-- full node (50%) and a rebirth from stage 20 restarts at 20, so the next rebirth needs stage 30, not 60.
do
	local fullHead = { dao_heart = 1, past_life = 5 }
	equal(Rebirth.restartStage(fullHead, 100, 20), 20, "restart stage of a rebirth from 20 under a record of 100")
	equal(Rebirth.rebirthStage(Rebirth.restartStage(fullHead, 100, 20)), 30, "next rebirth stage after that")
	equal(Rebirth.restartStage(fullHead, 100, 80), 50, "restart stage of a rebirth from 80 under a record of 100")
	equal(Rebirth.restartStage(fullHead, 100, 50), 50, "restart stage of a rebirth from exactly the share")
	equal(Rebirth.restartStage(fullHead, 100, 120), 60, "restart stage of a rebirth that sets a record of 120")
	equal(Rebirth.restartStage(fullHead, 0, 10), 5, "restart stage of a first rebirth from 10")
	equal(Rebirth.restartStage({}, 100, 80), 0, "restart stage without the node")
	for _, bad in { 0 / 0, math.huge, -3, "20" } do
		local ok, stage = pcall(Rebirth.restartStage, fullHead, 100, bad)
		check(ok and stage == 0, `restartStage from {tostring(bad)} is not 0`)
	end
	for best = 0, 200, 7 do
		for from = 10, 220, 3 do
			for rank = 0, 5 do
				local ranks = { dao_heart = 1, past_life = rank }
				local start = Rebirth.restartStage(ranks, best, from)
				check(
					start >= 0 and start <= from,
					`record {best}, from {from}, rank {rank}: restarts at {start}, above the run`
				)
				check(
					start <= Tree.headStartStage(ranks, math.max(best, from)),
					`record {best}, from {from}: restarts above the share`
				)
				-- The save keeps exactly this value: sanitize must not move it.
				local saved = Rebirth.sanitize({
					count = 1,
					daoSeals = 300,
					bestStage = math.max(best, from),
					curve = Rebirth.CURVE_VERSION,
					dao = { ranks = ranks },
					runStart = start,
				})
				check(
					saved.runStart == math.min(start, math.max(0, math.max(best, from) - 1)),
					`record {best}, from {from}: runStart {start} loads as {saved.runStart}`
				)
			end
		end
	end
	local service = fs.readFile("src/ServerScriptService/Rebirth/RebirthService.luau")
	check(
		string.find(
			service,
			"local restart = RebirthConfig.restartStage(save.dao.ranks, save.bestStage, fromStage)",
			1,
			true
		) ~= nil,
		"RebirthService does not clamp the head start to the stage the rebirth was made from"
	)
end

-- Skipped stages pay nothing, the next rebirth needs REQUIRED_STAGE stages past the head start, and a head
-- start never pays more than a run from the bottom.
local REQUIRED = Rebirth.REQUIRED_STAGE
equal(Rebirth.rebirthStage(0), REQUIRED, "first rebirth stage of a run from the bottom")
equal(Rebirth.rebirthStage(45), 45 + REQUIRED, "first rebirth stage of a run with a head start at 45")
equal(Rebirth.rebirthStage(nil), REQUIRED, "first rebirth stage with no run start")
for _, start in { 0, 9, 18, 27, 45, 60, 100 } do
	for cleared = 0, 160 do
		local plain = Rebirth.sealsForRebirth(cleared, 200, 0)
		local headed = Rebirth.sealsForRebirth(cleared, 200, start)
		check(headed.total <= plain.total, `head start {start}, stage {cleared}: pays more than a run from the bottom`)
		if cleared < start + REQUIRED then
			equal(headed.total, 0, `head start {start}, stage {cleared}: seals before {REQUIRED} stages of the run`)
		elseif start > 0 then
			equal(
				headed.stage,
				Rebirth.stageSeals(cleared) - Rebirth.stageSeals(start),
				`head start {start}, stage {cleared}: stage seals`
			)
			check(headed.stage >= 1, `head start {start}, stage {cleared}: an allowed rebirth pays nothing`)
		end
	end
end
do
	-- Rebirthing again a stage or two past a head start is refused, however often it is tried.
	local best, start, total = 90, 45, 0
	for _ = 1, 50 do
		total += Rebirth.sealsForRebirth(start + 1, best, start).total + Rebirth.sealsForRebirth(
			start + REQUIRED - 1,
			best,
			start
		).total
	end
	equal(total, 0, "seals from 100 rebirths under 10 stages past a head start at 45")
	-- Looping the shortest allowed run never pays more per stage than the climb it repeats.
	local loop = Rebirth.sealsForRebirth(start + REQUIRED, best, start).total
	equal(
		loop,
		Rebirth.stageSeals(start + REQUIRED) - Rebirth.stageSeals(start),
		"seals of the shortest run after a head start"
	)
	equal(
		Rebirth.sealsForRebirth(90, 90, 45).total,
		Rebirth.stageSeals(90) - Rebirth.stageSeals(45),
		"seals for climbing 45 -> 90 after a head start"
	)
	equal(Rebirth.sealsForRebirth(95, 90, 45).record, 5, "record seals are unchanged by a head start")
	for _, bad in { 0 / 0, math.huge, -5, "9" } do
		local ok, yield = pcall(Rebirth.sealsForRebirth, 60, 60, bad)
		check(
			ok and yield.total >= 0 and yield.total <= Rebirth.stageSeals(60),
			`sealsForRebirth with runStart {tostring(bad)}`
		)
	end
end

-- Saved keys ------------------------------------------------------------------------------------
local function dao(raw: any, seals: number): any
	return Tree.sanitize(raw, seals)
end
do
	local default = Tree.createDefault()
	equal(count(default.ranks), 0, "default ranks")
	equal(default.respecAt, -1, "default respec marker")
	for _, raw in { false, 7, "tree", {}, { ranks = 7 }, { ranks = "x", respecAt = "y" }, { 1, 2 } } do
		local save = dao(raw, 100)
		check(count(save.ranks) == 0 and save.respecAt == -1, `malformed dao ({typeof(raw)}) is not the default`)
	end
	equal(count(dao(nil, 100).ranks), 0, "missing dao")
	-- Valid tree kept as it is.
	local kept = dao({ ranks = { dao_heart = 2, full_granary = 3 }, respecAt = 4 }, 100)
	equal(kept.ranks.dao_heart, 2, "kept rank of dao_heart")
	equal(kept.ranks.full_granary, 3, "kept rank of full_granary")
	equal(kept.respecAt, 4, "kept respec marker")
	equal(count(kept.ranks), 2, "kept node count")
	-- Unknown nodes and junk ranks dropped; ranks clamped and floored.
	local junk = dao({
		ranks = {
			dao_heart = 99,
			nope = 3,
			[7] = 1,
			full_granary = 2.9,
			deep_breath = -1,
			swift_step = 0 / 0,
			past_life = "3",
		},
	}, 300)
	equal(junk.ranks.dao_heart, 3, "rank past the top is clamped")
	equal(junk.ranks.full_granary, 2, "fractional rank is floored")
	equal(count(junk.ranks), 2, "unknown / negative / NaN / string ranks are dropped")
	equal(dao({ ranks = { dao_heart = math.huge } }, 300).ranks.dao_heart, nil, "infinite rank is dropped")
	equal(dao({ ranks = { dao_heart = 0.5 } }, 300).ranks.dao_heart, nil, "rank below 1 is dropped")
	-- A node whose parent is missing is dropped, with everything below it.
	local orphan = dao({ ranks = { deep_breath = 2, long_seclusion = 1, heaven_and_earth = 1 } }, 300)
	equal(count(orphan.ranks), 0, "orphaned branch")
	local broken = dao({ ranks = { dao_heart = 1, long_seclusion = 2, heaven_and_earth = 1, full_granary = 1 } }, 300)
	equal(broken.ranks.long_seclusion, nil, "node without its parent")
	equal(broken.ranks.heaven_and_earth, nil, "node below a dropped node")
	equal(broken.ranks.full_granary, 1, "sibling branch survives")
	-- A tree that costs more than the seals earned is cleared whole.
	equal(count(dao({ ranks = { dao_heart = 3, full_granary = 5 } }, 25).ranks), 0, "tree costing 26 with 25 seals")
	equal(count(dao({ ranks = { dao_heart = 3, full_granary = 5 } }, 26).ranks), 2, "tree costing 26 with 26 seals")
	equal(count(dao({ ranks = full }, totalCost - 1).ranks), 0, "full tree one seal short")
	equal(count(dao({ ranks = full }, totalCost).ranks), #NODES, "full tree with exactly enough seals")
	equal(count(dao({ ranks = { dao_heart = 1 } }, 0 / 0).ranks), 0, "tree against NaN seals")
	-- Respec marker.
	for _, case in
		{ { -5, -1 }, { 2.9, 2 }, { 1e12, Tree.MAX_REBIRTH_COUNT }, { 0 / 0, -1 }, { math.huge, -1 }, { "3", -1 } }
	do
		equal(dao({ respecAt = case[1] }, 0).respecAt, case[2], `respec marker {tostring(case[1])}`)
	end
	-- Sanitizing twice changes nothing.
	local once = dao({ ranks = { dao_heart = 3, past_life = 2, nope = 1 }, respecAt = 3 }, 200)
	local twice = dao(once, 200)
	check(
		count(twice.ranks) == count(once.ranks) and twice.ranks.past_life == 2 and twice.respecAt == 3,
		"dao sanitize is not stable"
	)
end
do
	-- Through RebirthConfig.sanitize: the tree is checked against the seals the save really has.
	local CURVE = Rebirth.CURVE_VERSION
	local save = Rebirth.sanitize({
		count = 3,
		daoSeals = 60,
		bestStage = 80,
		curve = CURVE,
		dao = { ranks = { dao_heart = 3, past_life = 3 }, respecAt = 2 },
		runStart = 24,
	})
	equal(save.dao.ranks.past_life, 3, "saved tree rank")
	equal(save.dao.respecAt, 2, "saved respec marker")
	equal(save.runStart, 24, "saved run start")
	local again = Rebirth.sanitize(save)
	check(
		again.dao.ranks.past_life == 3 and again.runStart == 24 and again.daoSeals == 60,
		"a second load changes the tree"
	)
	-- Missing keys: safe defaults.
	local bare = Rebirth.sanitize({ count = 3, daoSeals = 60, bestStage = 80, curve = CURVE })
	check(
		count(bare.dao.ranks) == 0 and bare.dao.respecAt == -1 and bare.runStart == 0,
		"missing dao / runStart defaults"
	)
	-- A legacy save converts its seals first; a tree it could not afford afterwards is refunded.
	local legacy = Rebirth.sanitize({ count = 10, daoSeals = 200, dao = { ranks = { dao_heart = 3, past_life = 5 } } })
	equal(legacy.daoSeals, 50, "legacy seals under a tree")
	equal(count(legacy.dao.ranks), 0, "tree costing 67 against 50 converted seals")
	-- respecAt can not be ahead of the rebirth count; runStart is below the record.
	equal(
		Rebirth.sanitize({ count = 2, daoSeals = 9, curve = CURVE, dao = { respecAt = 50 } }).dao.respecAt,
		2,
		"respec marker past the count"
	)
	for _, case in
		{
			{ 79, 79 },
			{ 80, 79 },
			{ 1e12, 79 },
			{ -4, 0 },
			{ 0 / 0, 0 },
			{ math.huge, 0 },
			{ "30", 0 },
			{ 12.9, 12 },
		}
	do
		local got = Rebirth.sanitize({ count = 3, daoSeals = 60, bestStage = 80, curve = CURVE, runStart = case[1] })
		equal(got.runStart, case[2], `runStart {tostring(case[1])} under a record of 80`)
	end
	equal(
		Rebirth.sanitize({ count = 0, daoSeals = 0, curve = CURVE, runStart = 30 }).runStart,
		0,
		"runStart without a rebirth"
	)
	local default = Rebirth.createDefault()
	check(count(default.dao.ranks) == 0 and default.runStart == 0, "createDefault has a tree or a head start")
end

-- The server validates purchases with these rules and nothing from the client but the node id.
do
	local service = fs.readFile("src/ServerScriptService/Rebirth/RebirthService.luau")
	check(
		string.find(service, "DaoTreeConfig.canBuy(save.dao.ranks, save.daoSeals, nodeId)", 1, true) ~= nil,
		"RebirthService does not validate BuyNode with DaoTreeConfig.canBuy on its own save"
	)
	check(
		string.find(service, "DaoTreeConfig.canRespec(save.dao, save.count)", 1, true) ~= nil,
		"RebirthService does not validate Respec with DaoTreeConfig.canRespec on its own save"
	)
	check(
		string.find(service, "save.runStart = restart", 1, true) ~= nil,
		"RebirthService does not save the head start it grants"
	)
end

-- A purchase or respec must not re-rate idle spoils already earned: the chest is banked at the old rate and
-- cap first, and lowering the cap never takes banked spoils away.
do
	local bonus = fs.readFile("src/ServerScriptService/Rebirth/RebirthBonus.luau")
	local service = fs.readFile("src/ServerScriptService/Rebirth/RebirthService.luau")
	local stages = fs.readFile("src/ServerScriptService/Stages/StageService.luau")
	local settle = string.find(bonus, "for _, listener in settleListeners do", 1, true)
	local swap = string.find(bonus, "effects[player] = after", 1, true)
	check(settle ~= nil and swap ~= nil and settle < swap, "RebirthBonus.setTree changes the effects before settling")
	local _, settled = string.gsub(service, "RebirthBonus%.setTree%(player, save%.dao%.ranks, true%)", "")
	equal(settled, 2, "RebirthService purchases / respecs that settle first")
	check(
		string.find(service, "RebirthBonus.setTree(player, save.dao.ranks)\n", 1, true) ~= nil,
		"RebirthService no longer loads the tree without settling (offline time would earn at the base rate)"
	)
	check(
		string.find(stages, "RebirthBonus.onBeforeTreeChange(function(player: Player)", 1, true) ~= nil
			and string.find(stages, "settleBank(player, save, os.time())", 1, true) ~= nil,
		"StageService does not bank the idle chest before the tree changes"
	)
	-- StageConfig.extendPot with a lower cap than the pot already holds adds nothing and removes nothing.
	local source = fs.readFile("src/ReplicatedStorage/StageConfig.luau")
	check(
		string.find(source, "math.max(0, StageConfig.capSeconds(extraCapSeconds) - pot.seconds)", 1, true) ~= nil,
		"StageConfig.extendPot no longer keeps a pot that is over a lowered cap"
	)
end

-- Measure the production tree and actions against narrow phone rooms without shrinking touch targets.
do
	local roblox = require("@lune/roblox")
	local source = fs.readFile("src/StarterPlayer/StarterPlayerScripts/DaoTreeUI.client.luau")
	local centre = assert(string.match(source, "(local function centre.-\nend)"))
	local measureSource = assert(string.match(source, "(local function measure.-\nend)"))
	local views, links = {}, {}
	for _, node in NODES do
		table.insert(views, { node = node, button = {} })
		if node.requires then
			table.insert(links, { node = node, parent = Tree.get(node.requires), line = {} })
		end
	end
	local target: any = {
		Vector2 = roblox.Vector2,
		UDim2 = roblox.UDim2,
		Viewport = {
			TOUCH_MIN = 44,
			isPhone = function()
				return true
			end,
		},
		SCROLL_SIZE = roblox.Vector2.new(620, 600),
		TREE_HEIGHT = tonumber(string.match(source, "local TREE_HEIGHT = (%d+)")),
		NODE_HEIGHT = tonumber(string.match(source, "local NODE_HEIGHT = (%d+)")),
		NODE_MAX_WIDTH = tonumber(string.match(source, "local NODE_MAX_WIDTH = (%d+)")),
		views = views,
		links = links,
		title = {},
		insightLabel = {},
		rule = {},
		tree = {},
		detail = {},
		detailNow = {},
		detailNext = {},
		buyButton = {},
		respecButton = {},
		backButton = {},
		scroll = {},
	}
	local measure = luau.load(centre .. "\n" .. measureSource .. "\nreturn measure", { environment = target })()
	for _, available in { 304, 350, 374, 620 } do
		local size = measure(roblox.Vector2.new(available, 640))
		check(size.X <= available, `Prestige Tree fits {available}px`)
		check(not target.title.Visible, "phone sheet supplies the Prestige Tree title")
		for _, view in views do
			local node: any = view.button
			check(
				node.Size.X.Offset >= 44
					and node.Size.Y.Offset >= 44
					and node.Position.X.Offset - node.Size.X.Offset / 2 >= 0
					and node.Position.X.Offset + node.Size.X.Offset / 2 <= size.X - 44,
				`{view.node.id} stays on the panel at {available}px`
			)
		end
		for _, action in { target.buyButton, target.respecButton, target.backButton } do
			check(
				action.Size.X.Offset >= 44
					and action.Size.Y.Offset >= 44
					and action.Position.X.Offset + action.Size.X.Offset <= size.X - 20
					and action.Position.Y.Offset + action.Size.Y.Offset <= size.Y - 20,
				`Prestige Tree actions remain reachable at {available}px`
			)
		end
	end
end

if #failures > 0 then
	for _, message in failures do
		print(`FAIL  {message}`)
	end
	print(`dao tree: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`dao tree: {#NODES} nodes, {totalCost} Insight for the whole tree, {checks} checks passed`)
