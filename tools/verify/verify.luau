--[[
	Static + headless verification for the whole project (run with Lune from the repo root):

	  lune run tools/verify/verify.luau [--strict] [--static-only]

	1. UITheme keys   every `UITheme.<Group>.<Key>` (and aliased `Colors.<Key>`) reference in src/ must exist
	                  in the table UITheme.luau actually returns, so a nil font/colour can never kill a script.
	2. Requires       every `require(...)` must resolve, through the Rojo sourcemap of default.project.json,
	                  to a ModuleScript; no require cycles; client scripts must WaitForChild a sibling module
	                  before requiring it (PlayerScripts children are not guaranteed to exist yet).
	3. Toolchain      rojo build, stylua --check, selene, luau-lsp analyze: zero errors.
	4. Arena entry    tools/verify/prologue.luau: direct arena entry and the campaign hold control.
	   Audio          tools/verify/audio.luau: intro gate, arena cues, hit variants, asset library.
	   Info tips      tools/verify/infotip.luau: InfoContent entries, seal placements, text and tap sizes.
	   Combat feel    tools/verify/combatfeel.luau: damage tiers, hit-stop window, ReduceMotion, pool caps.
	   Techniques     tools/verify/techniques.luau: every hero has a signature technique, resolver + sim checks.
	   Breakthrough   tools/verify/breakthroughcinematic.luau: the 天劫 cinematic's timeline spec.
	   Alchemy        tools/verify/alchemycinematic.luau: the 丹成 pill refining cinematic's timeline spec.
	5. Boot smoke     tools/verify/smoke.luau against the built place (also plays the prologue cinematic,
	                  the Skip plaque and an Act I dialogue scene), then again at 844x390 (phone) and
	                  1024x768 (tablet) with the layout checks on.
	Also static: every ScreenGui sets ScreenInsets; full-bleed ones carry a comment saying why.

	--strict fails when a tool is not installed instead of skipping it (CI uses this).
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

local STRICT = table.find(process.args, "--strict") ~= nil
local STATIC_ONLY = table.find(process.args, "--static-only") ~= nil

local SRC = "src"
local THEME_PATH = "src/ReplicatedStorage/Shared/UITheme.luau"
local BUILD_PATH = "build-verify.rbxl"
local SOURCEMAP_PATH = "sourcemap-verify.json"
local DEFINITIONS = process.env.LUAU_LSP_DEFINITIONS or "globalTypes.d.luau"

-- Roots a require path may start from, besides `script`.
local SERVICES = { "ReplicatedStorage", "ServerScriptService", "ServerStorage", "StarterPlayer", "ReplicatedFirst" }

-- Requires whose argument is a runtime value; each must be guarded by IsA("ModuleScript") at the call site.
local DYNAMIC_REQUIRES: { [string]: { [string]: boolean } } = {
	["src/ServerScriptService/AutoBattleService.server.luau"] = { module = true },
}

local problems: { string } = {}
local function problem(file: string, line: number, message: string)
	table.insert(problems, `{file}:{line}: {message}`)
end

local function run(program: string, args: { string }): (boolean, string, boolean)
	local ok, result = pcall(process.exec, program, args)
	if not ok then
		return false, tostring(result), false
	end
	return result.ok, result.stdout .. result.stderr, true
end

-- Source loading --------------------------------------------------------------------------------------

local function listSources(dir: string, out: { string })
	for _, name in fs.readDir(dir) do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			listSources(path, out)
		elseif string.match(name, "%.luau$") or string.match(name, "%.lua$") then
			table.insert(out, path)
		end
	end
end

-- Blanks out comments (keeping newlines) so commented-out code is never checked.
local function stripComments(source: string): string
	local lines = string.split(source, "\n")
	for i, line in lines do
		local quote: string? = nil
		local j = 1
		while j <= #line do
			local c = string.sub(line, j, j)
			if quote then
				if c == "\\" then
					j += 1
				elseif c == quote then
					quote = nil
				end
			elseif c == '"' or c == "'" or c == "`" then
				quote = c
			elseif c == "-" and string.sub(line, j + 1, j + 1) == "-" then
				lines[i] = string.sub(line, 1, j - 1)
				break
			end
			j += 1
		end
	end
	return table.concat(lines, "\n")
end

local files: { string } = {}
listSources(SRC, files)
table.sort(files)

local sources: { [string]: { string } } = {}
for _, file in files do
	local raw = fs.readFile(file)
	-- Block comments are removed line-preservingly: replace them with the same number of newlines.
	raw = string.gsub(raw, "%-%-%[(=*)%[(.-)%]%1%]", function(_, body: string)
		return string.rep("\n", #string.split(body, "\n") - 1)
	end) :: string
	sources[file] = string.split(stripComments(raw), "\n")
end

-- 1. UITheme keys -------------------------------------------------------------------------------------

local function loadTheme(): { [string]: any }
	local env = {
		Color3 = roblox.Color3,
		Enum = roblox.Enum,
		Font = roblox.Font,
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Vector2 = roblox.Vector2,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		Instance = roblox.Instance,
	}
	local chunk = luau.load(fs.readFile(THEME_PATH), { debugName = "UITheme", environment = env })
	return chunk()
end

local theme = loadTheme()
local themeRefs = 0

-- Groups whose keys are looked up by data (theme.RarityMarks[rarity]) rather than by literal name.
local function isGroup(value: any): boolean
	return type(value) == "table"
end

for _, file in files do
	if file == THEME_PATH then
		continue
	end
	local lines = sources[file]
	local themeNames: { [string]: boolean } = {}
	local aliases: { [string]: string } = {}
	for _, line in lines do
		local name = string.match(line, "local%s+([%w_]+)%s*=%s*require%([^%)]*UITheme[^%)]*%)")
		if name then
			themeNames[name] = true
		end
	end
	for _, line in lines do
		local alias, owner, group = string.match(line, "local%s+([%w_]+)%s*=%s*([%w_]+)%.([%w_]+)%s*$")
		if alias and themeNames[owner] and isGroup(theme[group]) then
			aliases[alias] = group
		end
	end
	for lineNumber, line in lines do
		for owner, rest in string.gmatch(line, "([%w_]+)(%.[%w_%.]+)") do
			local before = string.match(line, "([%w_%.:%]%)])%s*" .. owner .. string.gsub(rest, "%.", "%%."))
			local parts = string.split(string.sub(rest, 2), ".")
			if themeNames[owner] then
				themeRefs += 1
				local group = parts[1]
				if theme[group] == nil then
					problem(file, lineNumber, `UITheme.{group} does not exist`)
				elseif parts[2] and isGroup(theme[group]) and theme[group][parts[2]] == nil then
					problem(file, lineNumber, `UITheme.{group}.{parts[2]} does not exist`)
				end
			elseif aliases[owner] and not (before and string.match(before, "[%.:]")) then
				themeRefs += 1
				if theme[aliases[owner]][parts[1]] == nil then
					problem(file, lineNumber, `UITheme.{aliases[owner]}.{parts[1]} does not exist (via {owner})`)
				end
			end
		end
	end
end

-- 2. Requires -----------------------------------------------------------------------------------------

local sourcemapOk, sourcemapOutput, rojoFound = run("rojo", { "sourcemap", "-o", SOURCEMAP_PATH })
local requireCount = 0
local toolRows: { { string } } = {}
local missingTools: { string } = {}

type Node = { name: string, className: string, filePaths: { string }?, children: { Node }?, parent: Node? }

if not rojoFound then
	table.insert(missingTools, "rojo")
	table.insert(toolRows, { "requires", "SKIPPED (rojo not installed)" })
elseif not sourcemapOk then
	table.insert(problems, "rojo sourcemap failed:\n" .. sourcemapOutput)
else
	local root: Node = serde.decode("json", fs.readFile(SOURCEMAP_PATH))
	fs.removeFile(SOURCEMAP_PATH)

	local nodeOfFile: { [string]: Node } = {}
	local function index(node: Node, parent: Node?)
		node.parent = parent
		for _, path in node.filePaths or {} do
			nodeOfFile[string.gsub(path, "\\", "/")] = node
		end
		for _, child in node.children or {} do
			index(child, node)
		end
	end
	index(root, nil)

	local function child(node: Node, name: string): Node?
		for _, candidate in node.children or {} do
			if candidate.name == name then
				return candidate
			end
		end
		return nil
	end

	-- Every source file must be placed by default.project.json, as the class its filename asks for.
	for _, file in files do
		local node = nodeOfFile[file]
		local expected = if string.match(file, "%.server%.luau?$")
			then "Script"
			elseif string.match(file, "%.client%.luau?$") then "LocalScript"
			else "ModuleScript"
		if not node then
			problem(file, 1, "not mapped by default.project.json (it will not exist in the built place)")
		elseif node.className ~= expected then
			problem(file, 1, `built as {node.className}, expected {expected}`)
		end
	end

	local edges: { [string]: { { target: string, line: number } } } = {}

	for _, file in files do
		local node = nodeOfFile[file]
		if not node then
			continue
		end
		local isClient = string.find(file, "/StarterPlayer/", 1, true) ~= nil
		local lines = sources[file]
		local waited: { [string]: boolean } = {}
		edges[file] = {}
		for lineNumber, line in lines do
			for name in string.gmatch(line, 'script%.Parent:WaitForChild%("([%w_]+)"') do
				waited[name] = true
			end
			for argument in string.gmatch(line, "require(%b())") do
				requireCount += 1
				local expr = string.sub(argument, 2, -2)
				expr = string.gsub(expr, "%s*::%s*[%w_]+%s*$", "")
				expr = string.gsub(expr, "%s", "")

				local rootName = string.match(expr, "^([%w_]+)")
				local at: Node? = nil
				if rootName == "script" then
					at = node
				elseif rootName and table.find(SERVICES, rootName) then
					at = child(root, rootName)
				end
				if not at then
					local allowed = DYNAMIC_REQUIRES[file]
					if not (allowed and allowed[expr]) then
						problem(file, lineNumber, `require({expr}) is not a static instance path`)
					end
					continue
				end

				local rest = string.sub(expr, #(rootName :: string) + 1)
				local resolved = true
				local firstSibling: string? = nil
				local waitedInline = false
				while rest ~= "" do
					local name, consumed
					local dotted = string.match(rest, "^%.([%w_]+)")
					local called, callName = string.match(rest, '^:(%w+)%("([^"]+)"%)')
					if dotted then
						name, consumed = dotted, #dotted + 1
					elseif called == "WaitForChild" or called == "FindFirstChild" then
						name, consumed = callName, #called + #callName + 5
						waitedInline = waitedInline or called == "WaitForChild"
					else
						problem(file, lineNumber, `require({expr}): cannot parse "{rest}"`)
						resolved = false
						break
					end
					rest = string.sub(rest, consumed + 1)
					if name == "Parent" and dotted then
						at = (at :: Node).parent
					else
						if rootName == "script" and not firstSibling then
							firstSibling = name
						end
						at = child(at :: Node, name)
					end
					if not at then
						problem(file, lineNumber, `require({expr}): "{name}" does not exist in the built place`)
						resolved = false
						break
					end
				end
				if not resolved or not at then
					continue
				end
				if at.className ~= "ModuleScript" then
					problem(file, lineNumber, `require({expr}) targets a {at.className}, not a ModuleScript`)
					continue
				end
				if
					isClient
					and rootName == "script"
					and firstSibling
					and not waitedInline
					and not waited[firstSibling]
				then
					problem(
						file,
						lineNumber,
						`client require({expr}) needs script.Parent:WaitForChild("{firstSibling}") first: `
							.. "PlayerScripts siblings may not be cloned yet when this script starts"
					)
				end
				for _, path in at.filePaths or {} do
					table.insert(edges[file], { target = string.gsub(path, "\\", "/"), line = lineNumber })
				end
			end
		end
	end

	-- Require cycles (a cycle makes Roblox throw "Requested module was required recursively").
	local state: { [string]: number } = {}
	local stack: { string } = {}
	local function visit(file: string)
		state[file] = 1
		table.insert(stack, file)
		for _, edge in edges[file] or {} do
			if state[edge.target] == 1 then
				local from = table.find(stack, edge.target) :: number
				local cycle = table.concat(stack, " -> ", from) .. " -> " .. edge.target
				problem(file, edge.line, "require cycle: " .. cycle)
			elseif state[edge.target] == nil then
				visit(edge.target)
			end
		end
		table.remove(stack)
		state[file] = 2
	end
	for _, file in files do
		if state[file] == nil then
			visit(file)
		end
	end

	table.insert(toolRows, { "requires", `{requireCount} resolved to ModuleScripts, no cycles` })
end

-- 2b. Legibility + panel routing ------------------------------------------------------------------------

local MIN_TEXT_SIZE = 15
local ROUTER_PATH = "src/ReplicatedStorage/Shared/PanelRouter.luau"
local textSizeChecks, routedPanels = 0, 0
local inkTextFiles, inkTextChecks = 0, 0
local INK_TEXT_FILES: { [string]: boolean } = {
	["src/ReplicatedStorage/Shared/InfoTip.luau"] = true,
	["src/StarterPlayer/StarterPlayerScripts/AlchemyFurnaceFX.luau"] = true,
	["src/StarterPlayer/StarterPlayerScripts/AlchemyUI.client.luau"] = true,
	["src/StarterPlayer/StarterPlayerScripts/BreakthroughCinematicFX.luau"] = true,
	["src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau"] = true,
	["src/StarterPlayer/StarterPlayerScripts/OnboardingUI.client.luau"] = true,
	["src/StarterPlayer/StarterPlayerScripts/SkipPlaque.luau"] = true,
	["src/StarterPlayer/StarterPlayerScripts/StorylineDialogue.luau"] = true,
}

local function isClientUi(file: string): boolean
	return string.find(file, "src/StarterPlayer/", 1, true) ~= nil
		or string.find(file, "src/ReplicatedStorage/Shared/", 1, true) ~= nil
end

for _, file in files do
	if not isClientUi(file) then
		continue
	end
	local lines = sources[file]

	-- Every literal text size: `TextSize = 12`, `.TextSize = 12`, and the positional `label(..., 12, C.Ink, ...)`.
	for lineNumber, line in lines do
		local found: { string } = {}
		for size in string.gmatch(line, "[Tt]extSize%s*=%s*(%d+%.?%d*)") do
			table.insert(found, size)
		end
		if string.find(line, "[Ll]abel%(") or string.find(line, "text%(") then
			for size in string.gmatch(line, ",%s*(%d+),%s*[%a_]*C[%a_]*%.") do
				table.insert(found, size)
			end
		end
		-- The same positional argument after StyLua wrapped the call: a bare number above a colour.
		local alone = string.match(line, "^%s*(%d+),%s*$")
		local following = lines[lineNumber + 1] or ""
		if alone and (string.find(following, "^%s*C%.") or string.find(following, "^%s*Colors%.")) then
			table.insert(found, alone)
		end
		for _, size in found do
			textSizeChecks += 1
			if (tonumber(size) or MIN_TEXT_SIZE) < MIN_TEXT_SIZE then
				problem(
					file,
					lineNumber,
					`TextSize {size} is under the {MIN_TEXT_SIZE}px minimum (use UITheme.TextSize)`
				)
			end
		end
		if string.find(line, "TextSize%s*=[^,]*[Tt]ext%w*%s*%-%s*%d") then
			problem(file, lineNumber, "TextSize is derived by subtracting from a theme size")
		end
	end

	-- Ink text is only legible on parchment: in the restyled panels every ink colour goes through
	-- UITheme.textOn("parchment", ...), so a raw ink/black TextColor3 means dark text on a dark surface.
	if INK_TEXT_FILES[file] then
		for lineNumber, line in lines do
			local value = string.match(line, "TextColor3%s*=%s*(.*)$")
				or string.match(line, "PlaceholderColor3%s*=%s*(.*)$")
			if value and not string.find(value, 'textOn%(%s*"parchment"') then
				local lowered = string.lower(value)
				if
					string.find(lowered, "ink")
					or string.find(value, "Color3%.new%(%s*0[%.0]*%s*,%s*0[%.0]*%s*,%s*0[%.0]*%s*%)")
					or string.find(value, "BLACK")
				then
					inkTextChecks += 1
					problem(file, lineNumber, 'ink/black TextColor3 outside UITheme.textOn("parchment")')
				end
			end
		end
		inkTextFiles += 1
	end

	if file == ROUTER_PATH then
		continue
	end

	-- Only PanelRouter may write ActivePanel or show/hide a registered panel root.
	local roots: { [string]: boolean } = {}
	for lineNumber, line in lines do
		if
			string.find(line, 'SetAttribute%(%s*"ActivePanel"') or string.find(line, "SetAttribute%(%s*ACTIVE_PANEL")
		then
			problem(file, lineNumber, "ActivePanel is written outside PanelRouter")
		end
		local list = string.match(line, "roots%s*=%s*{([^}]*)}")
		if list then
			routedPanels += 1
			for name in string.gmatch(list, "[%a_][%w_]*") do
				roots[name] = true
			end
		end
	end
	for lineNumber, line in lines do
		local owner, property = string.match(line, "([%a_][%w_]*)%.(%a+)%s*=[^=]")
		if owner and roots[owner] and (property == "Visible" or property == "Enabled") then
			problem(file, lineNumber, `{owner}.{property} is toggled outside PanelRouter`)
		end
	end
	local joined = table.concat(lines, "\n")
	if
		string.find(joined, "[^%a]MurimFrame%.dockButton%(")
		and not string.find(joined, "function MurimFrame%.dockButton")
		and not string.find(joined, "PanelRouter%.register%(")
	then
		problem(file, 1, "has a dock button but never registers its panel with PanelRouter")
	end
end

-- Every ScreenGui states its ScreenInsets: DeviceSafeInsets / CoreUISafeInsets keep it clear of the notch, the
-- home bar and Roblox's own buttons. Full bleed (None, or the legacy IgnoreGuiInset) needs a comment on the
-- line above saying why.
local screenGuiCount = 0
for _, file in files do
	if not isClientUi(file) then
		continue
	end
	local lines = sources[file]
	local rawLines = string.split(fs.readFile(file), "\n")
	for lineNumber, line in lines do
		local constructed = string.find(line, 'Instance%.new%(%s*"ScreenGui"%s*%)')
			or string.find(line, '[%a_]+%(%s*"ScreenGui"%s*,')
		if not constructed then
			continue
		end
		screenGuiCount += 1
		local found: string? = nil
		local foundLine = lineNumber
		for offset = 0, 12 do
			local candidate = lines[lineNumber + offset]
			if not candidate then
				break
			end
			local value = string.match(candidate, "ScreenInsets%s*=%s*Enum%.ScreenInsets%.(%a+)")
			if value then
				found = value
				foundLine = lineNumber + offset
				break
			elseif string.find(candidate, "IgnoreGuiInset%s*=%s*true") then
				found = "IgnoreGuiInset"
				foundLine = lineNumber + offset
				break
			end
		end
		if not found then
			problem(file, lineNumber, "ScreenGui does not set ScreenInsets (use Enum.ScreenInsets.DeviceSafeInsets)")
		elseif found == "None" or found == "IgnoreGuiInset" then
			local above = rawLines[foundLine - 1] or ""
			if not string.find(above, "^%s*%-%-") then
				problem(file, foundLine, `full-bleed ScreenGui ({found}) needs a comment on the line above saying why`)
			end
		end
	end
end
table.insert(toolRows, { "safe insets", `{screenGuiCount} ScreenGuis, all set ScreenInsets` })

table.insert(toolRows, { "text sizes", `{textSizeChecks} literals, none under {MIN_TEXT_SIZE}px` })
table.insert(toolRows, { "ink text", `{inkTextFiles} panel(s) checked, {inkTextChecks} ink-on-dark colours` })
table.insert(toolRows, { "panel routing", `{routedPanels} panels registered, roots owned by PanelRouter` })

-- 3. Toolchain + 4. smoke -------------------------------------------------------------------------------

local function tool(label: string, program: string, args: { string }, summarize: ((string) -> string)?)
	local ok, output, found = run(program, args)
	if not found then
		table.insert(missingTools, program)
		table.insert(toolRows, { label, "SKIPPED (not installed)" })
		return
	end
	if ok then
		table.insert(toolRows, { label, if summarize then summarize(output) else "ok" })
	else
		table.insert(toolRows, { label, "FAILED" })
		table.insert(problems, `{label} failed:\n{output}`)
	end
end

local function lastLines(count: number): (string) -> string
	return function(output: string): string
		local lines = string.split((string.gsub(output, "%s+$", "")), "\n")
		local from = math.max(1, #lines - count + 1)
		return table.concat(lines, ", ", from)
	end
end

-- Play begins in the arena. The campaign skip hold still works independently.
tool("direct arena entry", "lune", { "run", "tools/verify/prologue.luau" }, lastLines(1))

-- Heavenly Tribulation Ladder rules (rung states, Qi/sec, ETA text) against Shared/Realms, headless.
tool("realm ladder", "lune", { "run", "tools/verify/ladder.luau" }, lastLines(2))

-- Sect Rebirth: seal yield, 破境 record, compounding bonus, save defaults / clamping / legacy migration.
tool("sect rebirth", "lune", { "run", "tools/verify/rebirth.luau" }, lastLines(2))

-- 悟道 Dao Tree: tree data, purchase / respec validation, Rebirth Head Start, saved keys dao / runStart.
tool("dao tree", "lune", { "run", "tools/verify/daotree.luau" }, lastLines(2))
tool("tower", "lune", { "run", "tools/verify/tower.luau" }, lastLines(2))

-- Analytics funnel: step numbering, new-player / skip / milestone rules, and the server script against fakes.
tool("analytics funnel", "lune", { "run", "tools/verify/analytics.luau" }, lastLines(2))
-- Rankings: board config, score / write-throttle / snapshot rules against a fake OrderedDataStore.
tool("leaderboards", "lune", { "run", "tools/verify/leaderboards.luau" }, lastLines(2))
-- Gift codes: the code list, once-per-player redemption, expiry and save sanitising.
tool("redeem", "lune", { "run", "tools/verify/redeem.luau" }, lastLines(2))
tool("boss rush", "lune", { "run", "tools/verify/bossrush.luau" }, lastLines(2))
tool("hard mode", "lune", { "run", "tools/verify/hardmode.luau" }, lastLines(2))
tool("tower campaign", "lune", { "run", "tools/verify/towercampaign.luau" }, lastLines(2))
tool("world series perk", "lune", { "run", "tools/verify/worldseriesperk.luau" }, lastLines(2))
tool("duels", "lune", { "run", "tools/verify/duels.luau" }, lastLines(2))
tool("feats", "lune", { "run", "tools/verify/feats.luau" }, lastLines(2))
tool("festivals", "lune", { "run", "tools/verify/festivals.luau" }, lastLines(2))
tool("raid", "lune", { "run", "tools/verify/raid.luau" }, lastLines(2))
tool("profile", "lune", { "run", "tools/verify/profile.luau" }, lastLines(2))
tool("studio stores", "lune", { "run", "tools/verify/studiostores.luau" }, lastLines(2))
tool("return gift", "lune", { "run", "tools/verify/returngift.luau" }, lastLines(2))
tool("agenda", "lune", { "run", "tools/verify/agenda.luau" }, lastLines(2))
tool("seasonal arc", "lune", { "run", "tools/verify/seasonalarc.luau" }, lastLines(2))
tool("de-murim UI", "lune", { "run", "tools/verify/demurimui.luau" }, lastLines(1))
tool("arena HUD revamp", "lune", { "run", "tools/verify/arenahudrevamp.luau" }, lastLines(1))
tool("play hub settings", "lune", { "run", "tools/verify/playhubsettings.luau" }, lastLines(1))
tool("client settings FX", "lune", { "run", "tools/verify/clientsettingsfx.luau" }, lastLines(1))
tool("client settings persistence", "lune", { "run", "tools/verify/clientsettingspersistence.luau" }, lastLines(1))
tool("mode modals chrome", "lune", { "run", "tools/verify/modemodalschrome.luau" }, lastLines(1))
tool("core modals chrome", "lune", { "run", "tools/verify/coremodalschrome.luau" }, lastLines(1))
tool("final modals chrome", "lune", { "run", "tools/verify/finalmodalschrome.luau" }, lastLines(1))
tool("heroes split pane", "lune", { "run", "tools/verify/heroessplitpane.luau" }, lastLines(1))
tool("legacy panels", "lune", { "run", "tools/verify/legacypanels.luau" }, lastLines(1))
tool("core panels", "lune", { "run", "tools/verify/corepanels.luau" }, lastLines(1))
tool("remaining panels", "lune", { "run", "tools/verify/remainingpanels.luau" }, lastLines(1))
tool("shared copy", "lune", { "run", "tools/verify/sharedcopy.luau" }, lastLines(1))
tool("webtoon juice", "lune", { "run", "tools/verify/webtoonjuice.luau" }, lastLines(1))
tool("gear sets", "lune", { "run", "tools/verify/gearsets.luau" }, lastLines(2))
tool("herald", "lune", { "run", "tools/verify/herald.luau" }, lastLines(2))
tool("collection", "lune", { "run", "tools/verify/collection.luau" }, lastLines(2))
tool("meridians", "lune", { "run", "tools/verify/meridians.luau" }, lastLines(2))
tool("formations", "lune", { "run", "tools/verify/formations.luau" }, lastLines(2))
tool("lineup change preview", "lune", { "run", "tools/verify/lineuppreview.luau" }, lastLines(1))
tool("reward states", "lune", { "run", "tools/verify/rewardstates.luau" }, lastLines(1))
tool("goal tracker", "lune", { "run", "tools/verify/goaltracker.luau" }, lastLines(1))
tool("awakening sources", "lune", { "run", "tools/verify/awakeningsources.luau" }, lastLines(1))
tool("awakening feedback", "lune", { "run", "tools/verify/awakeningfeedback.luau" }, lastLines(1))
tool("summon feedback", "lune", { "run", "tools/verify/summonfeedback.luau" }, lastLines(1))
tool("campaign replay", "lune", { "run", "tools/verify/campaignreplay.luau" }, lastLines(1))
tool("boss clear feedback", "lune", { "run", "tools/verify/bossclearfeedback.luau" }, lastLines(1))
tool("heroes storyline portrait", "lune", { "run", "tools/verify/heroesstoryportrait.luau" }, lastLines(1))
tool("onboarding portrait", "lune", { "run", "tools/verify/onboardingportrait.luau" }, lastLines(1))
tool("beasts", "lune", { "run", "tools/verify/beasts.luau" }, lastLines(2))
tool("counters", "lune", { "run", "tools/verify/counters.luau" }, lastLines(2))
tool("mastery", "lune", { "run", "tools/verify/mastery.luau" }, lastLines(2))
tool("realm", "lune", { "run", "tools/verify/realm.luau" }, lastLines(2))
tool("secttrials", "lune", { "run", "tools/verify/secttrials.luau" }, lastLines(2))
-- 同盟 Alliance: records, seats, points rounds and milestones across two servers on one fake store.
tool("alliance", "lune", { "run", "tools/verify/alliance.luau" }, lastLines(2))
tool("crew", "lune", { "run", "tools/verify/crew.luau" }, lastLines(2))
tool("crew defenders", "lune", { "run", "tools/verify/crewdefenders.luau" }, lastLines(2))
tool("crew battles", "lune", { "run", "tools/verify/crewbattles.luau" }, lastLines(2))
tool("playtime", "lune", { "run", "tools/verify/playtime.luau" }, lastLines(2))
tool("signin", "lune", { "run", "tools/verify/signin.luau" }, lastLines(2))
tool("swift", "lune", { "run", "tools/verify/swift.luau" }, lastLines(2))
-- Arena wallet: it shows the balances upgrades spend; the arena keeps no currency of its own.
tool("wallet", "lune", { "run", "tools/verify/wallet.luau" }, lastLines(2))
tool("expedition", "lune", { "run", "tools/verify/expedition.luau" }, lastLines(2))
tool("bounties", "lune", { "run", "tools/verify/bounties.luau" }, lastLines(2))
tool("shop deal", "lune", { "run", "tools/verify/shopdeal.luau" }, lastLines(2))
tool("shop stones", "lune", { "run", "tools/verify/shopstones.luau" }, lastLines(2))
tool("companions", "lune", { "run", "tools/verify/companions.luau" }, lastLines(2))
tool("badges", "lune", { "run", "tools/verify/badges.luau" }, lastLines(2))

-- 輪迴 rebirth ceremony timeline (3-6s, skip from 1s, ReduceMotion, flash rate <= 3 Hz) and the panel preview.
tool("rebirth ceremony", "lune", { "run", "tools/verify/rebirthcinematic.luau" }, lastLines(2))

-- Hero roster: every hero has a technique, a sprite and bond traits; summon tiers still sum to 100.
tool("hero roster", "lune", { "run", "tools/verify/heroes.luau" }, lastLines(1))
tool("hero passives", "lune", { "run", "tools/verify/passives.luau" }, lastLines(1))

-- Intro audio gate, arena cue flags, hit variants and the verified asset library, headless.
tool("audio gate", "lune", { "run", "tools/verify/audio.luau" }, lastLines(2))

-- Info seals: every InfoContent entry is complete, every placed seal has content, text and tap sizes hold.
tool("info tips", "lune", { "run", "tools/verify/infotip.luau" }, lastLines(2))

-- Combat feel rules: damage tiers, hit-stop / knockback / shake, ReduceMotion, intro gate, pool caps.
tool("combat feel", "lune", { "run", "tools/verify/combatfeel.luau" }, lastLines(2))
tool("techniques", "lune", { "run", "tools/verify/techniques.luau" }, lastLines(2))

-- BreakthroughCinematic: timeline spec (beat order, 4-6s, ReduceMotion, flash rate <= 3 Hz, seal from config).
tool("breakthrough cinematic", "lune", { "run", "tools/verify/breakthroughcinematic.luau" }, lastLines(2))

-- AlchemyCinematic: pill refining timeline (beat order, 3-7s, ReduceMotion, flash rate <= 3 Hz, grade flourish).
tool("alchemy cinematic", "lune", { "run", "tools/verify/alchemycinematic.luau" }, lastLines(2))

if not STATIC_ONLY then
	tool("rojo build", "rojo", { "build", "-o", BUILD_PATH })
	tool("stylua --check src/", "stylua", { "--check", "src/" })
	tool("selene src/", "selene", { "src/" }, lastLines(3))

	if fs.isFile(DEFINITIONS) then
		local mapOk = run("rojo", { "sourcemap", "-o", SOURCEMAP_PATH })
		if mapOk then
			tool("luau-lsp analyze", "luau-lsp", {
				"analyze",
				"--definitions=@roblox=" .. DEFINITIONS,
				"--sourcemap=" .. SOURCEMAP_PATH,
				"src",
			}, function(): string
				return "0 errors"
			end)
			fs.removeFile(SOURCEMAP_PATH)
		end
	else
		table.insert(missingTools, "luau-lsp definitions (" .. DEFINITIONS .. ")")
		table.insert(toolRows, { "luau-lsp analyze", "SKIPPED (set LUAU_LSP_DEFINITIONS to globalTypes.d.luau)" })
	end

	if fs.isFile(BUILD_PATH) then
		tool("boot smoke", "lune", { "run", "tools/verify/smoke.luau", BUILD_PATH }, lastLines(2))
		-- Same run with the hero server never booting: every panel must still open.
		tool("smoke, hero server down", "lune", {
			"run",
			"tools/verify/smoke.luau",
			BUILD_PATH,
			"--skip-server=HeroLineupService",
		}, lastLines(2))
		-- Phone and tablet: nothing registered as a panel may leave the viewport, and on the phone every
		-- button on screen is at least 44x44.
		tool("smoke, phone 844x390", "lune", {
			"run",
			"tools/verify/smoke.luau",
			BUILD_PATH,
			"--viewport=844x390",
		}, lastLines(3))
		tool("smoke, tablet 1024x768", "lune", {
			"run",
			"tools/verify/smoke.luau",
			BUILD_PATH,
			"--viewport=1024x768",
		}, lastLines(3))
		fs.removeFile(BUILD_PATH)
	end
end

-- Report ----------------------------------------------------------------------------------------------

print(`verify: {#files} source files, {themeRefs} UITheme references, {requireCount} require() calls`)
for _, row in toolRows do
	print(string.format("  %-22s %s", row[1], row[2]))
end

if STRICT and #missingTools > 0 then
	table.insert(problems, "--strict: missing " .. table.concat(missingTools, ", "))
end

if #problems > 0 then
	print(`verify: {#problems} problem(s)`)
	for _, text in problems do
		print("  " .. text)
	end
	process.exit(1)
end
print("verify: OK")
