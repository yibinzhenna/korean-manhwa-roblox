--!strict

-- Selene's Roblox standard library does not recognize Lune's string module paths.
-- selene: allow(incorrect_standard_library_use)
local fs = require("@lune/fs")
-- selene: allow(incorrect_standard_library_use)
local luau = require("@lune/luau")

-- Model literal and escape handling on remainingpanels.luau.
local function scanStrings(source: string, check: (string, number, string) -> ())
	local i = 1

	local function longBracket(): (number?, number?)
		local first, last, equals = source:find("^%[(=*)%[", i)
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
				check(source:sub(start, i - 1), start, delimiter)
				i += 1
				return
			elseif delimiter == "`" and char == "{" then
				check(source:sub(start, i - 1), start, delimiter)
				i += 1
				code(true)
				start = i
			elseif char == "\\" then
				-- A Unicode escape's braces are part of the literal.
				i = source:match("^u{%x+}()", i + 1) or i + 2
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
					check(source:sub(start, stop), start, "[")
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
	return (cp >= 0x1100 and cp <= 0x11FF)
		or (cp >= 0x2E80 and cp <= 0x33FF)
		or (cp >= 0x3400 and cp <= 0x9FFF)
		or (cp >= 0xA960 and cp <= 0xA97F)
		or (cp >= 0xAC00 and cp <= 0xD7FF)
		or (cp >= 0xF900 and cp <= 0xFAFF)
		or (cp >= 0xFF66 and cp <= 0xFF9F)
		or (cp >= 0x1B000 and cp <= 0x1B16F)
		or (cp >= 0x20000 and cp <= 0x323AF)
end

local escapes: { [string]: string } = {
	a = "\a",
	b = "\b",
	f = "\f",
	n = "\n",
	r = "\r",
	t = "\t",
	v = "\v",
	["\r"] = "\n",
}

local function decodeEscapes(literal: string): string
	local parts = {}
	local i = 1
	while i <= #literal do
		local slash = literal:find("\\", i, true)
		if not slash then
			table.insert(parts, literal:sub(i))
			break
		end
		table.insert(parts, literal:sub(i, slash - 1))
		local escape = literal:sub(slash + 1, slash + 1)
		local hex, afterUnicode = literal:match("^u{(%x+)}()", slash + 1)
		local byte, afterHex = literal:match("^x(%x%x)()", slash + 1)
		local decimal, afterDecimal = literal:match("^(%d%d?%d?)()", slash + 1)
		if hex then
			table.insert(parts, utf8.char(assert(tonumber(hex, 16))))
			i = afterUnicode
		elseif byte or decimal then
			table.insert(parts, string.char(assert(tonumber(byte or decimal, if byte then 16 else 10))))
			i = afterHex or afterDecimal
		elseif escape == "z" then
			i = literal:match("^%s*()", slash + 2)
		elseif escape == "\r" and literal:sub(slash + 2, slash + 2) == "\n" then
			table.insert(parts, "\n")
			i = slash + 3
		else
			table.insert(parts, escapes[escape] or escape)
			i = slash + 2
		end
	end
	return table.concat(parts)
end

local root = "src/ReplicatedStorage"
local configs = {
	"Shared/HeraldConfig",
	"Shared/FeatConfig",
	"BountyConfig",
	"Shared/RaidConfig",
	"Shared/TowerConfig",
	"Shared/BossRushConfig",
	"Shared/DuelConfig",
	"Shared/AllianceConfig",
	"Shared/SectTrialConfig",
	"Shared/RealmConfig",
	"Shared/LeaderboardConfig",
	"Shared/AgendaConfig",
	"Shared/RedeemConfig",
	"Shared/InfoContent",
	"BondConfig",
	"Shared/FestivalConfig",
	"Shared/BadgeConfig",
	"Shared/Economy",
	"HeroRoster",
}

-- Exact values of non-rendered glyph and hanzi fields.
local allowedCjk: { [string]: { [string]: boolean } } = {
	BountyConfig = { ["波"] = true, ["魁"] = true, ["召"] = true, ["寶"] = true },
	["Shared/SectTrialConfig"] = { ["華"] = true, ["武"] = true, ["唐"] = true, ["血"] = true },
	BondConfig = {
		["華"] = true,
		["武"] = true,
		["唐"] = true,
		["血"] = true,
		["義"] = true,
		["鐵"] = true,
		["追"] = true,
		["玄"] = true,
		["證"] = true,
		["拳"] = true,
		["影"] = true,
		["能"] = true,
		["書"] = true,
		["雷"] = true,
		["氣"] = true,
		["鬥"] = true,
	},
}

-- Match both the exact roster value and its metadata field.
local rosterHanziFields: { [string]: string } = {
	["華"] = "hanzi",
	["武"] = "hanzi",
	["唐"] = "hanzi",
	["血"] = "hanzi",
	["令"] = "hanzi",
	["疾"] = "hanzi",
	["盾"] = "hanzi",
	["玄"] = "hanzi",
	["兵"] = "hanzi",
	["衣"] = "hanzi",
	["符"] = "hanzi",
	["林梅"] = "chineseName",
	["雲長老"] = "chineseName",
	["白松"] = "chineseName",
	["華仙"] = "chineseName",
	["沈長老"] = "chineseName",
	["張清"] = "chineseName",
	["宋遠"] = "chineseName",
	["風羽"] = "chineseName",
	["鶴嵐"] = "chineseName",
	["唐蓮"] = "chineseName",
	["唐鋼"] = "chineseName",
	["唐瑤"] = "chineseName",
	["唐門主"] = "chineseName",
	["唐繡"] = "chineseName",
	["魏將軍"] = "chineseName",
	["血影"] = "chineseName",
	["魔骨"] = "chineseName",
	["血魔"] = "chineseName",
	["梅蘭"] = "chineseName",
	["阿語"] = "chineseName",
	["白無塵"] = "chineseName",
	["羅鏡"] = "chineseName",
	["喬仁"] = "chineseName",
	["二十四梅花"] = "techniqueHanzi",
	["雲海陣"] = "techniqueHanzi",
	["松根樁"] = "techniqueHanzi",
	["梅雨劍陣"] = "techniqueHanzi",
	["太極雲手"] = "techniqueHanzi",
	["山門掃"] = "techniqueHanzi",
	["北斗陣"] = "techniqueHanzi",
	["梯雲縱"] = "techniqueHanzi",
	["白鶴亮翅"] = "techniqueHanzi",
	["暴雨梨花"] = "techniqueHanzi",
	["縛鐵網"] = "techniqueHanzi",
	["百草霧"] = "techniqueHanzi",
	["封天武庫"] = "techniqueHanzi",
	["繡花針"] = "techniqueHanzi",
	["血旗衝鋒"] = "techniqueHanzi",
	["赤月斬"] = "techniqueHanzi",
	["白骨牢"] = "techniqueHanzi",
	["血海掌"] = "techniqueHanzi",
	["玉瓣護心"] = "techniqueHanzi",
	["據實"] = "techniqueHanzi",
	["還蓮掌"] = "techniqueHanzi",
	["八門解印"] = "techniqueHanzi",
	["橫江護陣"] = "techniqueHanzi",
}

local internalIds: { [string]: { [string]: boolean } } = {
	BountyConfig = { spoils = true, collect_spoils = true },
	["Shared/HeraldConfig"] = { JianghuHerald = true },
	["Shared/RedeemConfig"] = { MURIM = true },
	["Shared/Economy"] = { MurimCoins = true },
}

local retiredTerms = {
	"murim",
	"jianghu",
	"sects?",
	"cultivators?",
	"disciples?",
	"pavilion",
	"coins?",
	"silver",
	"edicts?",
	"spoils",
	"squad%s+level",
	"jade%s+emperor",
	"martial%s+world",
}

local problems: { string } = {}

local function audit(config: string)
	local path = `{root}/{config}.luau`
	local source = fs.readFile(path)
	local cjkExceptions = allowedCjk[config]
	local idExceptions = internalIds[config]
	if config == "Shared/InfoContent" then
		local shopHelp = source:match('define%("Shop".-\nend%)')
		local grantLine = "`{item.name}: {Economy.describeGrant(item.grant)} for {num(item.gemCost)} Gems.`"
		if not shopHelp or not shopHelp:find(grantLine, 1, true) or shopHelp:find("gsub", 1, true) then
			table.insert(problems, `{path}: Shop help must display the catalog grant description directly`)
		end
	end

	scanStrings(source, function(literal, position, delimiter)
		local value = if delimiter == "[" then literal else decodeEscapes(literal)
		local _, newlines = source:sub(1, position - 1):gsub("\n", "")
		local location = `{path}:{newlines + 1}`

		local allowedCjkValue = cjkExceptions and cjkExceptions[value]
		if config == "HeroRoster" and rosterHanziFields[value] and (delimiter == '"' or delimiter == "'") then
			local field = source:sub(1, position - 2):match("([%a_][%w_]*)%s*=%s*$")
			allowedCjkValue = field == rosterHanziFields[value]
		end

		if delimiter == "`" or not allowedCjkValue then
			-- Inspect valid UTF-8 sequences even if another byte in the literal is invalid.
			for sequence in value:gmatch("[\194-\244][\128-\191]*") do
				local lead = string.byte(sequence)
				local length = if lead < 224 then 2 elseif lead < 240 then 3 else 4
				local character = sequence:sub(1, length)
				if #character == length and utf8.len(character) then
					local cp = utf8.codepoint(character)
					if isCjk(cp) then
						table.insert(problems, `{location}: CJK character U+{string.format("%X", cp)}`)
					end
				end
			end
		end

		if delimiter ~= "`" and idExceptions and idExceptions[value] then
			return
		end
		local lower = value:lower()
		for _, term in retiredTerms do
			local matched = lower:match("%f[%w_]" .. term .. "%f[^%w_]")
			if matched then
				table.insert(problems, `{location}: retired copy {string.format("%q", matched)}`)
			end
		end
		if config == "HeroRoster" then
			local matched = lower:match("%f[%w_]clans?%f[^%w_]") or lower:match("%f[%w_]meridians?%f[^%w_]")
			if matched then
				table.insert(problems, `{location}: retired copy {string.format("%q", matched)}`)
			end
		end
	end)

	if config == "Shared/Economy" then
		local catalog = luau.load(source, {
			debugName = path,
			environment = {
				script = { Parent = { Summons = { SINGLE_COST = 50, MULTI_COST = 450 } } },
				require = function(module)
					return module
				end,
			},
		})()
		assert(catalog.describeGrant({ coins = 400 }) == "400 Won", "Coin grants must be displayed as Won")
		assert(catalog.describeGrant({ edicts = 1 }) == "1 Summon Ticket", "A single ticket needs a singular label")
		assert(table.find(catalog.CategoryOrder, "Won Packs"), "The shop must list Won Packs")
		assert(not table.find(catalog.CategoryOrder, "Coin Pouches"), "The shop still lists Coin Pouches")
		local pouch = catalog.getShopItem("coin_pouch_small")
		local chest = catalog.getShopItem("coin_pouch_large")
		assert(
			pouch and pouch.name == "Won Pouch" and pouch.category == "Won Packs",
			"The shop must list the Won Pouch"
		)
		assert(
			chest and chest.name == "Won Chest" and chest.category == "Won Packs",
			"The shop must list the Won Chest"
		)
	end
end

for _, config in configs do
	local ok, issue = pcall(audit, config)
	if not ok then
		table.insert(problems, `{config}: could not audit source ({issue})`)
	end
end

print(`shared copy: {#configs} configs checked, {#problems} failures`)
if #problems > 0 then
	error(table.concat(problems, "\n"), 0)
end
