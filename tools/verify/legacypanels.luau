--!strict

local fs = require("@lune/fs")

local function scanStrings(source: string, check: (string, number) -> ())
	local i = 1

	local function longBracket(): (number?, number?)
		local first, last, equals = source:find("%[(=*)%[", i)
		if first ~= i or not last then
			return nil, nil
		end
		local stop, after = source:find("]" .. equals .. "]", last + 1, true)
		assert(stop and after, "unterminated long bracket")
		i = after + 1
		return last + 1, stop - 1
	end

	-- A backtick expression is Luau code again. Scan its strings and skip its comments as usual.
	local code: (boolean) -> ()
	local function quoted(delimiter: string)
		local start = i
		while i <= #source do
			local char = source:sub(i, i)
			if char == delimiter then
				check(source:sub(start, i - 1), start)
				i += 1
				return
			elseif delimiter == "`" and char == "{" then
				check(source:sub(start, i - 1), start)
				i += 1
				code(true)
				start = i
			elseif char == "\\" then
				i += 2
			else
				i += 1
			end
		end
		error("unterminated quoted string")
	end

	code = function(interpolated: boolean)
		local braces = 0
		while i <= #source do
			local char = source:sub(i, i)
			if source:sub(i, i + 1) == "--" then
				i += 2
				if not longBracket() then
					i = (source:find("\n", i, true) or #source) + 1
				end
			elseif char == '"' or char == "'" or char == "`" then
				i += 1
				quoted(char)
			elseif char == "[" then
				local start, stop = longBracket()
				if start and stop then
					check(source:sub(start, stop), start)
				else
					i += 1
				end
			elseif interpolated and char == "}" and braces == 0 then
				i += 1
				return
			else
				if char == "{" then
					braces += 1
				elseif char == "}" then
					braces -= 1
				end
				i += 1
			end
		end
	end
	code(false)
end

local function isCjk(cp: number): boolean
	return (cp >= 0x3400 and cp <= 0x9FFF) or (cp >= 0xF900 and cp <= 0xFAFF) or (cp >= 0x20000 and cp <= 0x323AF)
end

local actions = {
	Alliance = { "claimButton", "join", "firstButton", "lastButton", "rankButton", "tributeButton", "mainButton" },
	BossRush = { "attemptButton" },
	Duel = { "button", "rerollButton", "demonButton", "avengeButton" },
	Feat = { "tab", "button" },
	Rankings = { "tab", "prizeNotice" },
	Realm = { "button", "attemptButton" },
	Redeem = { "redeemButton", "input" },
	SectTrial = { "button" },
}
local retiredTerms = {
	"murim",
	"sect",
	"dao",
	"qi",
	"jianghu",
	"cultivat%a*",
	"spoils",
	"edicts?",
	"squad%s+level",
	"unrolling%s+the%s+scroll",
	"checking%s+the%s+seal",
}
local searchKeys = { BossRush = "Murim Chronicles", SectTrial = "Sect Trials" }
local problems: { string } = {}

for _, panel in { "Alliance", "BossRush", "Duel", "Feat", "Rankings", "Realm", "Redeem", "SectTrial" } do
	local source = fs.readFile(`src/StarterPlayer/StarterPlayerScripts/{panel}UI.client.luau`)
	local function check(condition: any, message: string)
		if not condition then
			table.insert(problems, `{panel}: {message}`)
		end
	end
	local function has(fragment: string): boolean
		return source:find(fragment, 1, true) ~= nil
	end
	if panel == "Feat" or panel == "Redeem" then
		check(has("board.Active = true"), "the board must consume desktop input over its dismissible shade")
	end
	local attach = source:match("PhoneSheet%.attach%((%b{})%)") or ""
	local measure = attach:match("\n%s*measure%s*=%s*(%w+),")
	local body = if measure
		then source:match("local function " .. measure .. "%(room: Vector2%): Vector2(.-)\nend")
		else nil
	check(
		body
			and body:find(
				"if Viewport.isPhone() then Vector2.new(math.min(BOARD_SIZE.X, room.X), BOARD_SIZE.Y) else BOARD_SIZE",
				1,
				true
			)
			and body:find("board.Size = UDim2.fromOffset(size.X, size.Y)", 1, true)
			and body:find("return size", 1, true),
		"PhoneSheet must measure the room width and restore the full design size off phones"
	)
	local _, scales = source:gsub('Instance%.new%("UIScale"%)', "")
	local _, scaleWrites = source:gsub("boardScale%.Scale%s*=", "")
	check(
		scales == 1
			and scaleWrites == 3
			and has("local function fitScale(): number\n\tif Viewport.isPhone() then")
			and source:match("if Viewport%.isPhone%(%) then[^\n]*\n%s*%-%-[^\n]*\n%s*return 1%s+end")
			and source:match(
				"if still or Viewport%.isPhone%(%) then%s+boardScale%.Scale = fitScale%(%)%s+else%s+boardScale%.Scale = fitScale%(%) %* 0%.96"
			)
			and attach:find("scale = boardScale", 1, true),
		"phones must keep the board scale at 1"
	)

	for _, action in actions[panel] do
		local size = source:match("\n%s*" .. action .. "%.Size = ([^\n]+)") or ""
		local touchAlias = size:match("([A-Z_]+)%)$")
		local usesTouchMin = size:find("Viewport.TOUCH_MIN", 1, true)
			or (touchAlias and has("local " .. touchAlias .. " = Viewport.TOUCH_MIN"))
		local inheritsTouchHeight = action == "lastButton" and size == "firstButton.Size"
		local largePrize = panel == "Rankings" and action == "prizeNotice" and size == "UDim2.new(1, -16, 0, 64)"
		check(usesTouchMin or inheritsTouchHeight or largePrize, `{action} is missing its minimum touch height`)
	end
	if panel == "Alliance" then
		check(
			has("local third = (width - 32 - 2 * ROW_GAP) / 3")
				and has("local half = (width - 32 - ROW_GAP) / 2")
				and has("layoutFoot(board.Size.X.Offset, member)")
				and body
				and body:find("layoutFoot(size.X,", 1, true),
			"footer widths must follow the measured board width"
		)
	elseif panel == "Rankings" then
		check(
			has("prizeNotice.Size = UDim2.new(1, -16, 0, 64)")
				and has('local prizeSize = Instance.new("UISizeConstraint")')
				and has("prizeSize.MaxSize = Vector2.new(340, 64)")
				and has("prizeSize.Parent = prizeNotice"),
			"prize notice must fit the screen and keep its 340px cap"
		)
	end

	check(has("UITheme.Webtoon.Colors") and has("UITheme.Webtoon.Faces"), "missing Webtoon styling")
	for _, legacy in
		{
			"Colors.Lacquer",
			"Colors.GoldMuted",
			"Colors.Cinnabar",
			"Colors.Parchment",
			"Colors.JadePale",
			"Faces.Serif",
			"UITheme.Colors",
			"UITheme.Faces",
		}
	do
		check(not has(legacy), `legacy styling reference {legacy}`)
	end
	check(not source:lower():find("rbxassetid", 1, true), "asset ID found")

	scanStrings(source, function(literal, position)
		local _, newlines = source:sub(1, position - 1):gsub("\n", "")
		local function checkCodepoint(cp: number)
			check(not isCjk(cp), `line {newlines + 1}: CJK character U+{string.format("%X", cp)}`)
		end
		for _, cp in utf8.codes(literal) do
			checkCodepoint(cp)
		end
		local decoded = literal:gsub("\\u{(%x+)}", function(hex)
			local cp = assert(tonumber(hex, 16))
			checkCodepoint(cp)
			return utf8.char(cp)
		end)
		local quote = source:sub(position - 1, position - 1)
		local prefix = source:sub(1, position - 2)
		local suffix = source:sub(position + #literal)
		if
			literal == searchKeys[panel]
			and (quote == '"' or quote == "'")
			and prefix:match(":gsub%s*%(%s*$")
			and suffix:match("^" .. quote .. "%s*,")
		then
			return
		end
		for _, term in retiredTerms do
			check(
				not decoded:lower():find("%f[%a]" .. term .. "%f[%A]"),
				`line {newlines + 1}: retired copy in {literal}`
			)
		end
	end)
end

print(`Legacy panels: eight panels checked, {#problems} failures`)
if #problems > 0 then
	error(table.concat(problems, "\n"), 0)
end
