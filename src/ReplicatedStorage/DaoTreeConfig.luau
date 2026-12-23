--!strict

-- 悟道 Dao Tree: what Dao Seals buy. Pure data and rules, shared by RebirthService (which validates every
-- purchase) and the client (which only draws the tree and previews).
--
-- Insight is never stored: insight = lifetime Dao Seals - the cost of every rank owned, so spending can not
-- drift from what was earned. Seals keep their passive bonus whether or not their Insight is spent.
-- A node needs one rank in its `requires` node. Respec refunds every rank, once per rebirth.

export type EffectKind = "qiRate" | "idleSpoils" | "offlineCap" | "spd" | "headStart"

export type Node = {
	id: string,
	name: string,
	hanzi: string,
	effect: EffectKind,
	-- Added per rank: a share (0.1 = +10%) for every kind but offlineCap, which is seconds.
	perRank: number,
	-- Insight cost of each rank; #costs is the top rank.
	costs: { number },
	requires: string?,
	-- Place on the scroll, 0..1 across and down.
	x: number,
	y: number,
}

export type Ranks = { [string]: number }
export type Effects = {
	qiRate: number,
	idleSpoils: number,
	offlineCap: number,
	spd: number,
	headStart: number,
}

export type SaveData = {
	ranks: Ranks,
	-- The rebirth count at the last respec; -1 = never. A respec is allowed while count > respecAt.
	respecAt: number,
}

local HOUR = 60 * 60

local EFFECT_KINDS: { EffectKind } = { "qiRate", "idleSpoils", "offlineCap", "spd", "headStart" }

local DaoTreeConfig = {
	MAX_REBIRTH_COUNT = 1e6,
	EFFECT_KINDS = EFFECT_KINDS,
}

local NODES: { Node } = {
	{
		id = "dao_heart",
		name = "Quick Charge",
		hanzi = "道心",
		effect = "qiRate",
		perRank = 0.10,
		costs = { 1, 2, 3 },
		x = 0.5,
		y = 0,
	},
	{
		id = "deep_breath",
		name = "Rapid Progress",
		hanzi = "吐納",
		effect = "qiRate",
		perRank = 0.15,
		costs = { 3, 4, 5, 6, 7 },
		requires = "dao_heart",
		x = 0,
		y = 0.36,
	},
	{
		id = "long_seclusion",
		name = "Offline Reserve",
		hanzi = "閉關",
		effect = "offlineCap",
		perRank = 2 * HOUR,
		costs = { 4, 6, 8, 10 },
		requires = "deep_breath",
		x = 0,
		y = 0.68,
	},
	{
		id = "heaven_and_earth",
		name = "Power Surge",
		hanzi = "天地",
		effect = "qiRate",
		perRank = 0.50,
		costs = { 25 },
		requires = "long_seclusion",
		x = 0,
		y = 1,
	},
	{
		id = "past_life",
		name = "Run Head Start",
		hanzi = "前塵",
		effect = "headStart",
		perRank = 0.10,
		costs = { 5, 8, 12, 16, 20 },
		requires = "dao_heart",
		x = 0.5,
		y = 0.5,
	},
	{
		id = "full_granary",
		name = "Idle Earnings",
		hanzi = "豐倉",
		effect = "idleSpoils",
		perRank = 0.20,
		costs = { 2, 3, 4, 5, 6 },
		requires = "dao_heart",
		x = 1,
		y = 0.36,
	},
	{
		id = "swift_step",
		name = "Swift Step",
		hanzi = "輕功",
		effect = "spd",
		perRank = 0.02,
		costs = { 3, 5, 7, 9, 11 },
		requires = "full_granary",
		x = 1,
		y = 0.68,
	},
	{
		id = "myriad_treasures",
		name = "Double Rewards",
		hanzi = "萬寶",
		effect = "idleSpoils",
		perRank = 1.00,
		costs = { 25 },
		requires = "swift_step",
		x = 1,
		y = 1,
	},
}
DaoTreeConfig.NODES = NODES

local byId: { [string]: Node } = {}
for _, node in DaoTreeConfig.NODES do
	byId[node.id] = node
end

local function isFinite(value: unknown): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

function DaoTreeConfig.get(id: unknown): Node?
	return if typeof(id) == "string" then byId[id] else nil
end

function DaoTreeConfig.maxRank(node: Node): number
	return #node.costs
end

function DaoTreeConfig.rank(ranks: Ranks, id: string): number
	return ranks[id] or 0
end

-- Insight spent on `ranks`.
function DaoTreeConfig.spent(ranks: Ranks): number
	local total = 0
	for _, node in DaoTreeConfig.NODES do
		for rank = 1, math.min(ranks[node.id] or 0, #node.costs) do
			total += node.costs[rank]
		end
	end
	return total
end

-- Insight left to spend.
function DaoTreeConfig.insight(daoSeals: number, ranks: Ranks): number
	return math.max(0, math.floor(daoSeals) - DaoTreeConfig.spent(ranks))
end

-- The Insight the whole tree costs.
function DaoTreeConfig.totalCost(): number
	local full: Ranks = {}
	for _, node in DaoTreeConfig.NODES do
		full[node.id] = #node.costs
	end
	return DaoTreeConfig.spent(full)
end

-- Every effect kind, summed over the ranks owned (0 when nothing is owned).
function DaoTreeConfig.effects(ranks: Ranks): Effects
	local totals: Effects = { qiRate = 0, idleSpoils = 0, offlineCap = 0, spd = 0, headStart = 0 }
	local byKind = totals :: { [string]: number }
	for _, node in DaoTreeConfig.NODES do
		local rank = math.min(ranks[node.id] or 0, #node.costs)
		byKind[node.effect] += rank * node.perRank
	end
	return totals
end

-- The cost of the next rank of `id`, or why it can not be bought.
function DaoTreeConfig.canBuy(ranks: Ranks, daoSeals: number, id: unknown): (number?, string?)
	local node = DaoTreeConfig.get(id)
	if not node then
		return nil, "That upgrade could not be found."
	end
	local rank = ranks[node.id] or 0
	if rank >= #node.costs then
		return nil, `{node.name} is at maximum rank.`
	end
	local parent = if node.requires then byId[node.requires] else nil
	if parent and (ranks[parent.id] or 0) < 1 then
		return nil, `Upgrade {parent.name} first.`
	end
	local cost = node.costs[rank + 1]
	if DaoTreeConfig.insight(daoSeals, ranks) < cost then
		return nil, `Not enough Insight ({cost} needed).`
	end
	return cost, nil
end

function DaoTreeConfig.canRespec(save: SaveData, rebirthCount: number): (boolean, string?)
	if next(save.ranks) == nil then
		return false, "There are no ranks to refund."
	end
	if rebirthCount <= save.respecAt then
		return false, "You can refund ranks once per Prestige."
	end
	return true, nil
end

-- The stage a rebirth restarts from (as `highestCleared`): a share of the record, always below it.
function DaoTreeConfig.headStartStage(ranks: Ranks, bestStage: number): number
	local share = math.clamp(DaoTreeConfig.effects(ranks).headStart, 0, 0.9)
	if not isFinite(bestStage) or bestStage <= 0 then
		return 0
	end
	return math.max(0, math.min(math.floor(bestStage * share + 1e-6), math.floor(bestStage) - 1))
end

-- "+30% Qi", "+4h idle and offline cap", "Restart at 20% of your best stage".
function DaoTreeConfig.describe(node: Node, rank: number): string
	local value = node.perRank * rank
	local percent = math.floor(value * 100 + 0.5)
	if node.effect == "qiRate" then
		return `+{percent}% breakthrough gain`
	elseif node.effect == "idleSpoils" then
		return `+{percent}% idle rewards`
	elseif node.effect == "offlineCap" then
		return `+{math.floor(value / HOUR + 0.5)}h idle and offline cap`
	elseif node.effect == "spd" then
		return `+{percent}% hero SPD`
	end
	return `Restart at {percent}% of your best stage`
end

function DaoTreeConfig.createDefault(): SaveData
	return { ranks = {}, respecAt = -1 }
end

-- Reads any stored `dao` value against `daoSeals` (already sanitized). Unknown nodes are dropped, ranks are
-- clamped, a node whose `requires` node is missing is dropped, and a tree that costs more than the seals
-- earned is cleared whole (every rank refunded) rather than trimmed by guesswork.
function DaoTreeConfig.sanitize(raw: unknown, daoSeals: number): SaveData
	local data: { [string]: unknown } = if typeof(raw) == "table" then raw :: any else {}
	local stored: { [unknown]: unknown } = if typeof(data.ranks) == "table" then data.ranks :: any else {}
	local ranks: Ranks = {}
	-- NODES lists every node after the one it requires.
	for _, node in DaoTreeConfig.NODES do
		local value = stored[node.id]
		if isFinite(value) and (value :: number) >= 1 then
			if not node.requires or (ranks[node.requires] or 0) >= 1 then
				ranks[node.id] = math.floor(math.min(value :: number, #node.costs))
			end
		end
	end
	local seals = if isFinite(daoSeals) then math.floor(daoSeals) else 0
	if DaoTreeConfig.spent(ranks) > seals then
		ranks = {}
	end
	local respecAt = -1
	if isFinite(data.respecAt) then
		respecAt = math.floor(math.clamp(data.respecAt :: number, -1, DaoTreeConfig.MAX_REBIRTH_COUNT))
	end
	return { ranks = ranks, respecAt = respecAt }
end

return DaoTreeConfig
