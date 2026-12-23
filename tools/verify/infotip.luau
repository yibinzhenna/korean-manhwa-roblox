--[[
	Headless check of the info seals (run with Lune from the repo root):

	  lune run tools/verify/infotip.luau [-v]

	Loads Shared/InfoContent straight from source, together with the real config modules it reads its numbers
	from, and checks that
	  * every entry has a title, a "what it is" line, 2-4 "how it works" bullets and a tip, with no unfilled
	    value in the text and nothing too long to scan;
	  * every seal placed in src/ (`InfoTip.attach` / `InfoTip.attachBeside`) names an entry and every entry is
	    placed exactly once;
	  * every panel (the `panels` list of smoke-expect.json, which the boot smoke checks against PanelRouter)
	    has one seal of its own name in the file that registers it, so each panel opened from the dock explains
	    itself in its header;
	  * no seal sits on a HUD dock plaque, and InfoTip has no dock code;
	  * the card's text sizes, the seal's size and its tap target follow the house rules.
	-v prints every entry as the player reads it.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

local VERBOSE = table.find(process.args, "-v") ~= nil

local ROOT = "src/ReplicatedStorage"
local SHARED = ROOT .. "/Shared"
local MIN_TEXT = 15
local MIN_BODY_TEXT = 17 -- phones; the card uses one size on every screen
local SEAL_MIN, SEAL_MAX = 22, 26
-- Panels that may go without a seal, each with the reason.
local NO_SEAL: { [string]: string } = {
	Story = "the Story Stages modal is built in MurimArenaUI; the Storyline panel it leads to has the seal",
}
local MAX_LINE = { title = 28, what = 120, bullet = 180, tip = 120 }

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end

-- ReplicatedStorage as a tree of stand-in instances -----------------------------------------------------

type Node = { name: string, parent: Node?, children: { [string]: Node }, path: string?, proxy: any }

local nodeOf: { [any]: Node } = {}

local function newNode(name: string, parent: Node?): Node
	local node: Node = { name = name, parent = parent, children = {}, proxy = nil }
	node.proxy = setmetatable({}, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return if node.parent then node.parent.proxy else nil
			elseif key == "Name" then
				return node.name
			end
			local child = node.children[key]
			return if child then child.proxy else nil
		end,
	})
	nodeOf[node.proxy] = node
	return node
end

local function scan(dir: string, node: Node)
	for _, name in fs.readDir(dir) do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			local child = newNode(name, node)
			node.children[name] = child
			scan(path, child)
		else
			local moduleName = string.match(name, "^([%w_]+)%.luau$")
			if moduleName then
				local child = newNode(moduleName, node)
				child.path = path
				node.children[moduleName] = child
			end
		end
	end
end

local replicatedStorage = newNode("ReplicatedStorage", nil)
scan(ROOT, replicatedStorage)

local warnings: { string } = {}
local loaded: { [Node]: any } = {}

-- Any other service or global the config modules touch while loading: an object that accepts everything.
local function inert(): any
	local stub = {}
	return setmetatable(stub, {
		__index = function(): any
			return function(): any
				return inert()
			end
		end,
	})
end

local function requireNode(proxy: any): any
	local node = nodeOf[proxy]
	assert(node and node.path, "require of something that is not a ReplicatedStorage module")
	if loaded[node] == nil then
		local environment = {
			script = proxy,
			game = {
				GetService = function(_, name: string): any
					return if name == "ReplicatedStorage" then replicatedStorage.proxy else inert()
				end,
			},
			require = requireNode,
			warn = function(...: any)
				local parts = {}
				for _, part in { ... } do
					table.insert(parts, tostring(part))
				end
				table.insert(warnings, table.concat(parts, " "))
			end,
			typeof = function(value: any): string
				return type(value)
			end,
			Color3 = roblox.Color3,
			ColorSequence = roblox.ColorSequence,
			ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
			Enum = roblox.Enum,
			Font = roblox.Font,
			TweenInfo = inert(),
			UDim = roblox.UDim,
			UDim2 = roblox.UDim2,
			Vector2 = roblox.Vector2,
		}
		loaded[node] = luau.load(fs.readFile(node.path), { debugName = node.path, environment = environment })()
	end
	return loaded[node]
end

local shared = replicatedStorage.children.Shared
local InfoContent = requireNode(shared.children.InfoContent.proxy)
local UITheme = requireNode(shared.children.UITheme.proxy)

for _, message in warnings do
	check(false, "warning while loading InfoContent: " .. message)
end

-- 1. Entries --------------------------------------------------------------------------------------------

local ids: { string } = {}
for id in InfoContent.Entries do
	table.insert(ids, id)
end
table.sort(ids)
check(#ids > 0, "InfoContent has no entries")

local function checkText(id: string, field: string, text: any, limit: number)
	local where = `{id}.{field}`
	if type(text) ~= "string" or string.match(text, "^%s*$") then
		check(false, `{where} is empty`)
		return
	end
	check(#text <= limit, `{where} is {#text} characters, over the {limit} limit: keep it short`)
	check(text == string.match(text, "^%s*(.-)%s*$"), `{where} has stray spaces at an end`)
	for _, bad in { "nil", "nan", "inf", "table:", "function:", "{", "}", "  " } do
		local padded = " " .. string.lower(text) .. " "
		local found = if #bad > 3 or not string.match(bad, "^%a+$")
			then string.find(padded, bad, 1, true)
			else string.find(padded, "%f[%a]" .. bad .. "%f[%A]")
		check(not found, `{where} contains "{bad}": a value did not fill in ("{text}")`)
	end
end

for _, id in ids do
	local entry = InfoContent.Entries[id]
	checkText(id, "title", entry.title, MAX_LINE.title)
	checkText(id, "what", entry.what, MAX_LINE.what)
	checkText(id, "tip", entry.tip, MAX_LINE.tip)
	local how = if type(entry.how) == "table" then entry.how else {}
	check(
		#how >= InfoContent.MIN_BULLETS and #how <= InfoContent.MAX_BULLETS,
		`{id}.how has {#how} bullets, expected {InfoContent.MIN_BULLETS}-{InfoContent.MAX_BULLETS}`
	)
	for index, bullet in how do
		checkText(id, `how[{index}]`, bullet, MAX_LINE.bullet)
	end
	check(InfoContent.get(id) == entry, `InfoContent.get("{id}") does not return the entry`)
	if VERBOSE then
		print(`[{id}] {entry.title}`)
		print(`  What it is: {entry.what}`)
		for _, bullet in how do
			print(`  - {bullet}`)
		end
		print(`  Tip: {entry.tip}`)
	end
end

-- 2. Placements -----------------------------------------------------------------------------------------

local function listSources(dir: string, out: { string })
	for _, name in fs.readDir(dir) do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			listSources(path, out)
		elseif string.match(name, "%.luau$") then
			table.insert(out, path)
		end
	end
end

local sources: { string } = {}
listSources("src", sources)
table.sort(sources)

local placed: { [string]: number } = {}
local placedIn: { [string]: string } = {}
local placements = 0
for _, file in sources do
	if file == SHARED .. "/InfoTip.luau" then
		continue
	end
	-- Variables holding a dock plaque: a seal may never be attached to one.
	local dockVariables: { [string]: boolean } = {}
	local lines = string.split(fs.readFile(file), "\n")
	for _, line in lines do
		local name = string.match(line, "local%s+([%w_]+)%s*=%s*MurimFrame%.dockButton%(")
		if name then
			dockVariables[name] = true
		end
		-- `tabButtons[page] = tab`: a table of plaques counts too.
		local holder, held = string.match(line, "^%s*([%w_]+)%[[^%]]+%]%s*=%s*([%w_]+)%s*$")
		if holder and held and dockVariables[held] then
			dockVariables[holder] = true
		end
	end
	for lineNumber, line in lines do
		local code = string.gsub(line, "%-%-.*$", "")
		for method, args in string.gmatch(code, "InfoTip%.(attach%a*)(%b())") do
			placements += 1
			local target, id = string.match(args, '^%(([%w_%.]+),%s*"([%w_]+)"')
			if not (target and id) then
				check(false, `{file}:{lineNumber}: InfoTip.{method} takes a plain variable, then a literal section id`)
				continue
			end
			check(method == "attach" or method == "attachBeside", `{file}:{lineNumber}: unknown InfoTip.{method}`)
			check(
				not dockVariables[string.match(target, "^[%w_]+") or ""],
				`{file}:{lineNumber}: seal "{id}" is attached to a HUD dock plaque; seals live in panel headers`
			)
			check(InfoContent.Entries[id] ~= nil, `{file}:{lineNumber}: seal "{id}" has no InfoContent entry`)
			placed[id] = (placed[id] or 0) + 1
			placedIn[id] = file
		end
	end
end

for _, id in ids do
	check(placed[id] ~= nil, `InfoContent entry "{id}" is not placed anywhere`)
	check((placed[id] or 0) <= 1, `seal "{id}" is placed {placed[id]} times: one seal per panel`)
end

-- Every panel has its own seal, placed in the file that registers the panel with PanelRouter.
local expect = serde.decode("json", fs.readFile("tools/verify/smoke-expect.json"))
local panels: { string } = expect.panels
local sealed = 0
check(#panels > 0, "smoke-expect.json lists no panels")
for _, panel in panels do
	local reason = NO_SEAL[panel]
	if reason then
		check(placed[panel] == nil, `panel {panel} has a seal now; remove it from NO_SEAL ({reason})`)
		continue
	end
	sealed += 1
	check(InfoContent.Entries[panel] ~= nil, `panel {panel} has no InfoContent entry`)
	local file = placedIn[panel]
	check(file ~= nil, `panel {panel} has no info seal in its header`)
	if file then
		local source = fs.readFile(file)
		check(
			string.find(source, "PanelRouter.register(", 1, true) ~= nil,
			`{file}: seal "{panel}" is not in the file that registers the panel`
		)
	end
end
for _, id in ids do
	check(table.find(panels, id) ~= nil, `InfoContent entry "{id}" is not the name of a panel in smoke-expect.json`)
end

-- The dock carries no seals: InfoTip has no dock code left.
local tipSource = fs.readFile(SHARED .. "/InfoTip.luau")
for _, word in { "attachDock", "MurimDock", "DOCK_" } do
	check(string.find(tipSource, word, 1, true) == nil, `InfoTip.luau still mentions {word}: HUD buttons carry no seal`)
end

-- 3. Sizes ----------------------------------------------------------------------------------------------

local viewportSource = fs.readFile(SHARED .. "/Viewport.luau")

-- A number literal or a `UITheme.TextSize.<Key>` reference.
local function resolve(expression: string): number?
	local key = string.match(expression, "^UITheme%.TextSize%.([%w_]+)$")
	if key then
		return UITheme.TextSize[key]
	end
	return tonumber(expression)
end

local constants: { [string]: number } = {}
for name, expression in string.gmatch(tipSource, "\nInfoTip%.([%u_]+)%s*=%s*([^\n]+)") do
	local value = resolve(expression)
	if value then
		constants[name] = value
	end
end
local function numberOf(source: string, pattern: string): number
	return tonumber(string.match(source, pattern) or "") or 0
end

for _, name in { "TITLE_TEXT_SIZE", "LABEL_TEXT_SIZE", "BODY_TEXT_SIZE", "GLYPH_TEXT_SIZE" } do
	local size = constants[name]
	check(size ~= nil, `InfoTip.{name} is not a number or a UITheme.TextSize key`)
	check((size or MIN_TEXT) >= MIN_TEXT, `InfoTip.{name} is {size}px, under the {MIN_TEXT}px minimum`)
end
for _, name in { "LABEL_TEXT_SIZE", "BODY_TEXT_SIZE" } do
	check(
		(constants[name] or 0) >= MIN_BODY_TEXT,
		`InfoTip.{name} is {constants[name]}px: card text is at least {MIN_BODY_TEXT}px on phones`
	)
end
-- Every TextSize the module assigns goes through those constants or the theme scale.
for lineNumber, line in string.split(tipSource, "\n") do
	local expression = string.match(line, "TextSize%s*=%s*(.-),?%s*$")
	if expression and not string.match(line, "^InfoTip%.") then
		local sized = false
		for name in string.gmatch(expression, "InfoTip%.([%u_]+)") do
			sized = sized or constants[name] ~= nil
		end
		local themed = resolve(expression)
		check(
			sized or (themed ~= nil and themed >= MIN_TEXT),
			`InfoTip.luau:{lineNumber}: TextSize "{expression}" is not an InfoTip text-size constant or a UITheme.TextSize of {MIN_TEXT}px+`
		)
	end
end

local seal, hit = constants.SEAL_SIZE or 0, constants.HIT_SIZE or 0
local touchMin = numberOf(viewportSource, "Viewport%.TOUCH_MIN%s*=%s*(%d+)")
local gapMin = numberOf(viewportSource, "Viewport%.GAP_MIN%s*=%s*(%d+)")
local closeGap = numberOf(tipSource, "\nlocal CLOSE_GAP%s*=%s*(%d+)")
check(seal >= SEAL_MIN and seal <= SEAL_MAX, `InfoTip.SEAL_SIZE is {seal}px, expected {SEAL_MIN}-{SEAL_MAX}px`)
check(hit >= seal, `InfoTip.HIT_SIZE ({hit}px) is smaller than the seal ({seal}px)`)
check(touchMin >= 44, `Viewport.TOUCH_MIN is {touchMin}px, under 44px`)
check(
	string.find(tipSource, "if phone then Viewport.TOUCH_MIN else InfoTip.HIT_SIZE", 1, true) ~= nil,
	"InfoTip no longer sizes a phone seal's tap target with Viewport.TOUCH_MIN"
)
-- A header seal keeps a clear gap from the close seal beside it.
check(closeGap >= 4, `CLOSE_GAP is {closeGap}px: a header seal must stand clearly apart from the close seal`)
check(gapMin >= 8, `Viewport.GAP_MIN is {gapMin}px, under the 8px gap between touch targets`)
check(
	string.find(tipSource, "local gap = if phone then Viewport.GAP_MIN else CLOSE_GAP", 1, true) ~= nil,
	"InfoTip no longer keeps Viewport.GAP_MIN between a phone seal and the close seal"
)

-- 4. Recruit entries (PR 5: English webtoon copy, earnable pulls, separate pity, starter rerolls) ------
do
	local function entryText(entry: any): string
		local parts = { entry.title, entry.what, entry.tip }
		for _, bullet in entry.how do
			table.insert(parts, bullet)
		end
		return table.concat(parts, "\n")
	end

	local hall = InfoContent.Entries.SummoningHall
	check(hall ~= nil, "SummoningHall InfoContent entry missing")
	if hall then
		local text = string.lower(entryText(hall))
		check(not UITheme.isHanzi(entryText(hall)), "SummoningHall info entry must stay in English")
		check(string.find(text, "summon tickets", 1, true) ~= nil, "SummoningHall info names Summon Tickets")
		check(string.find(text, "first standard 10x", 1, true) ~= nil, "SummoningHall info must explain first 10x")
		check(
			string.find(text, "limited pity is separate", 1, true) ~= nil,
			"SummoningHall info must state separate limited pity"
		)
		check(string.find(text, "rotation", 1, true) ~= nil, "SummoningHall info must mention rotation expiry")
	end

	local draft = InfoContent.Entries.StarterDraft
	check(draft ~= nil, "StarterDraft InfoContent entry missing")
	if draft then
		local text = string.lower(entryText(draft))
		check(not UITheme.isHanzi(entryText(draft)), "StarterDraft info entry must stay in English")
		check(string.find(text, "sect", 1, true) == nil, "StarterDraft info entry should not use legacy murim copy")
		check(string.find(text, "bank alternate", 1, true) ~= nil, "StarterDraft info must explain Bank Alternate")
		check(string.find(text, "free rerolls", 1, true) ~= nil, "StarterDraft info must explain free rerolls")
		check(string.find(text, "claim", 1, true) ~= nil, "StarterDraft info must explain explicit claim")
	end
end

-- The Prestige panel retains its route and currency while the help explains the Arena reset.
do
	local prestige = InfoContent.Entries.Rebirth
	check(prestige ~= nil and prestige.title == "Prestige", "the Rebirth help route must use the Prestige title")
	if prestige then
		local body = prestige.what .. " " .. table.concat(prestige.how, " ") .. " " .. prestige.tip
		check(not UITheme.isHanzi(body), "Prestige help uses English copy")
		check(string.find(body, "Prestige Seals", 1, true) ~= nil, "Prestige help must name the earned currency")
		check(
			string.find(body, "squad level", 1, true) == nil and string.find(body, "idle spoils", 1, true) == nil,
			"Prestige help must use updated reset copy"
		)
		check(string.find(body, "heroes and Gems", 1, true) ~= nil, "Prestige help must explain retained progress")
	end
end

check(InfoContent.Entries.IdleSpoils.title == "Idle Rewards", "Idle Rewards help must use the current title")
check(
	string.find(table.concat(InfoContent.Entries.IdleSpoils.how, " "), "Prestige Seals", 1, true) ~= nil,
	"Idle Rewards help must use the current currency"
)
check(
	string.find(InfoContent.Entries.Feats.tip, "Prestige Seals", 1, true) ~= nil,
	"Feats help must use the current currency"
)

-- Report ------------------------------------------------------------------------------------------------

if #failures > 0 then
	print(`infotip: {#failures} problem(s)`)
	for _, message in failures do
		print("  " .. message)
	end
	process.exit(1)
end
print(
	`infotip: {#ids} entries, {placements} seals placed, {sealed} of {#panels} panels sealed, 0 on the dock, {checks} checks`
)
print(`infotip: card text {constants.BODY_TEXT_SIZE}px, seal {seal}px, tap {hit}px / {touchMin}px on phones`)
print("infotip: OK")
