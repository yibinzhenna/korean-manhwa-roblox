--!strict

--[[
	經脈 Meridian chart (v1). Pure data and rules (no Roblox APIs), so tools/verify/cultivation.luau runs it
	headless. Twelve nodes, the twelve regular meridians in their traditional order of flow. Opening a node
	costs Coins and adds a small permanent stat bonus to every hero in the squad. A node can be opened once
	every node in its `prerequisites` is open.

	Saved as the optional profile key `meridians = { opened = { [nodeId] = true } }`.
	The server (Cultivation.server.luau) is the only writer; it calls `planOpen` and spends the Coins.
]]

export type Stat = "atk" | "hp" | "def" | "spd"
-- Fractions: 0.01 is +1%.
export type StatBonus = { atk: number, hp: number, def: number, spd: number }

export type Node = {
	id: string,
	hanzi: string,
	name: string,
	prerequisites: { string },
	cost: number,
	stat: Stat,
	pct: number,
	-- Where the panel draws it: column 1..3 (2 is the centre line), row 1..7 from the top.
	column: number,
	row: number,
}

export type SaveData = {
	opened: { [string]: boolean },
}

export type Refusal = "bad_request" | "unknown_node" | "already_open" | "missing_prerequisite"

local MeridianConfig = {
	-- The existing saved currency the chart spends (profile key `coins`).
	CURRENCY = "coins",
	CURRENCY_NAME = "Coins",
	Stats = { "atk", "hp", "def", "spd" } :: { Stat },
}

local function node(
	id: string,
	hanzi: string,
	name: string,
	prerequisites: { string },
	cost: number,
	stat: Stat,
	pct: number,
	column: number,
	row: number
): Node
	return {
		id = id,
		hanzi = hanzi,
		name = name,
		prerequisites = prerequisites,
		cost = cost,
		stat = stat,
		pct = pct,
		column = column,
		row = row,
	}
end

-- Listed so that every node comes after its prerequisites (checked by `validate`).
MeridianConfig.Nodes = {
	node("lung", "肺", "Lung", {}, 500, "hp", 0.0025, 2, 1),
	node("large_intestine", "大腸", "Large Intestine", { "lung" }, 1200, "atk", 0.0025, 1, 2),
	node("stomach", "胃", "Stomach", { "lung" }, 1200, "def", 0.0025, 3, 2),
	node("heart", "心", "Heart", { "large_intestine" }, 2500, "atk", 0.0025, 1, 3),
	node("spleen", "脾", "Spleen", { "stomach" }, 2500, "hp", 0.0025, 3, 3),
	node("small_intestine", "小腸", "Small Intestine", { "heart" }, 5000, "spd", 0.0025, 1, 4),
	node("bladder", "膀胱", "Bladder", { "spleen" }, 5000, "def", 0.0025, 3, 4),
	node("pericardium", "心包", "Pericardium", { "small_intestine" }, 9000, "def", 0.0025, 1, 5),
	node("kidney", "腎", "Kidney", { "bladder" }, 9000, "hp", 0.0025, 3, 5),
	node("triple_burner", "三焦", "Triple Burner", { "pericardium" }, 15000, "spd", 0.0025, 1, 6),
	node("gallbladder", "膽", "Gallbladder", { "kidney" }, 15000, "atk", 0.0025, 3, 6),
	node("liver", "肝", "Liver", { "triple_burner", "gallbladder" }, 30000, "spd", 0.0025, 2, 7),
} :: { Node }

local nodesById: { [string]: Node } = {}
for _, entry in MeridianConfig.Nodes do
	nodesById[entry.id] = entry
end

function MeridianConfig.get(nodeId: string): Node?
	return nodesById[nodeId]
end

function MeridianConfig.createDefault(): SaveData
	return { opened = {} }
end

-- Missing or malformed data loads as an empty chart. Unknown ids are dropped, and so is a node whose
-- prerequisites are not all open.
function MeridianConfig.sanitize(data: unknown): SaveData
	local save = MeridianConfig.createDefault()
	if typeof(data) ~= "table" then
		return save
	end
	local raw = (data :: any).opened
	if typeof(raw) ~= "table" then
		return save
	end
	for _, entry in MeridianConfig.Nodes do
		if raw[entry.id] == true then
			local reachable = true
			for _, prerequisite in entry.prerequisites do
				reachable = reachable and save.opened[prerequisite] == true
			end
			if reachable then
				save.opened[entry.id] = true
			end
		end
	end
	return save
end

-- The node `nodeId` names if it can be opened now, else nil and why not. Never changes `save`.
function MeridianConfig.planOpen(save: SaveData, nodeId: unknown): (Node?, Refusal?)
	if typeof(nodeId) ~= "string" then
		return nil, "bad_request"
	end
	local entry = nodesById[nodeId]
	if not entry then
		return nil, "unknown_node"
	end
	if save.opened[entry.id] then
		return nil, "already_open"
	end
	for _, prerequisite in entry.prerequisites do
		if not save.opened[prerequisite] then
			return nil, "missing_prerequisite"
		end
	end
	return entry, nil
end

-- The squad-wide bonus of every open node.
function MeridianConfig.totalBonus(save: SaveData): StatBonus
	local bonus: StatBonus = { atk = 0, hp = 0, def = 0, spd = 0 }
	for _, entry in MeridianConfig.Nodes do
		if save.opened[entry.id] then
			bonus[entry.stat] += entry.pct
		end
	end
	return bonus
end

MeridianConfig.StatNames = { atk = "ATK", hp = "HP", def = "DEF", spd = "SPD" } :: { [string]: string }

-- 0.0025 -> "+0.25%", 0.015 -> "+1.5%", 0 -> "+0%".
function MeridianConfig.formatPct(pct: number): string
	local text = string.format("%.2f", pct * 100)
	text = string.gsub(text, "0+$", "")
	text = string.gsub(text, "%.$", "")
	return `+{text}%`
end

function MeridianConfig.fullChart(): SaveData
	local save = MeridianConfig.createDefault()
	for _, entry in MeridianConfig.Nodes do
		save.opened[entry.id] = true
	end
	return save
end

-- Problems with the data above; empty when it is sound (run by the verifier).
function MeridianConfig.validate(): { string }
	local problems: { string } = {}
	local seen: { [string]: boolean } = {}
	local cells: { [string]: string } = {}
	for index, entry in MeridianConfig.Nodes do
		if seen[entry.id] then
			table.insert(problems, `duplicate node id {entry.id}`)
		end
		if not (entry.cost > 0 and entry.cost == math.floor(entry.cost)) then
			table.insert(problems, `{entry.id}: cost must be a positive whole number`)
		end
		if not (entry.pct > 0) then
			table.insert(problems, `{entry.id}: bonus must be positive`)
		end
		if not table.find(MeridianConfig.Stats, entry.stat) then
			table.insert(problems, `{entry.id}: unknown stat {entry.stat}`)
		end
		if #entry.prerequisites == 0 and index ~= 1 then
			table.insert(problems, `{entry.id}: only the first node may have no prerequisites`)
		end
		-- Every prerequisite is listed earlier, so the chart has no cycle.
		for _, prerequisite in entry.prerequisites do
			if not seen[prerequisite] then
				table.insert(problems, `{entry.id}: prerequisite {prerequisite} is not an earlier node`)
			end
		end
		local cell = `{entry.column},{entry.row}`
		if cells[cell] then
			table.insert(problems, `{entry.id} is drawn on top of {cells[cell]}`)
		end
		cells[cell] = entry.id
		seen[entry.id] = true
	end
	return problems
end

return MeridianConfig
