--!strict

-- Herald verifier (`lune run tools/verify/herald.luau`).
--
-- Loads Shared/HeraldConfig and checks the 江湖傳聞 Jianghu Herald: only well-formed, newsworthy items pass
-- sanitize (Mythic heroes, every tenth Tower floor, whole Rebirth counts, clean names), every item formats to
-- one short line, and the server is the only source of news (no client -> server remote, nothing saved).

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local ROOT = "src/ReplicatedStorage"

local loaded: { [string]: any } = {}
local function node(path: string): any
	return setmetatable({ __path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return node((string.gsub(path, "/[^/]+$", "")))
			end
			return node(`{path}/{key}`)
		end,
	})
end
local function load(path: string): any
	if loaded[path] == nil then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				game = {
					GetService = function(_, name: string): any
						return node(`src/{name}`)
					end,
				},
				Color3 = {
					fromRGB = function(r: number, g: number, b: number): any
						return { R = r / 255, G = g / 255, B = b / 255 }
					end,
				},
				require = function(target: any): any
					return load(target.__path)
				end,
			},
		})()
	end
	return loaded[path]
end

local Config = load(`{ROOT}/Shared/HeraldConfig`)
local HeroRoster = load(`{ROOT}/HeroRoster`)

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end

local Kinds = Config.Kinds
local function pass(kind: any, name: any, detail: any): any
	return Config.sanitize({ kind = kind, name = name, detail = detail })
end

-- Rules ------------------------------------------------------------------------------------------------

check(Config.TOWER_STEP >= 5 and Config.TOWER_STEP == math.floor(Config.TOWER_STEP), "TOWER_STEP must be 5 or more")
check(Config.PUBLISH_GAP >= 1, "PUBLISH_GAP under a second risks the MessagingService send limit")
check(Config.SHOW_SECONDS >= 3 and Config.SHOW_SECONDS <= 10, "SHOW_SECONDS must be readable and brief")
check(Config.MAX_QUEUE >= 1 and Config.MAX_QUEUE <= 5, "MAX_QUEUE must stay small")
check(#Config.TOPIC > 0 and #Config.TOPIC <= 80, "TOPIC must fit the MessagingService topic limit")

for _, junk in { 1, "x", true, false, 0 / 0 } :: { any } do
	check(Config.sanitize(junk) == nil, `sanitize({tostring(junk)}) must be nil`)
end
check(Config.sanitize(nil) == nil, "sanitize(nil) must be nil")
check(Config.sanitize({}) == nil, "sanitize({}) must be nil")

-- Names.
local longName = string.rep("a", Config.MAX_NAME_LENGTH)
for _, name in { "Lin", "林梅", "a b", longName } do
	check(pass(Kinds.Rebirth, name, 1) ~= nil, `name "{name}" must be accepted`)
end
for _, name in { "", longName .. "a", "a\nb", "a\0b", "\255\254", 5, true, {} } :: { any } do
	check(pass(Kinds.Rebirth, name, 1) == nil, `name {tostring(name)} must be refused`)
end
check(pass(Kinds.Rebirth, nil, 1) == nil, "a missing name must be refused")

-- Mythic: only a Mythic hero id is news.
local mythics = 0
for _, hero in HeroRoster.Heroes do
	local news = pass(Kinds.Mythic, "Lin", hero.id)
	if hero.rarity == Config.MYTHIC_RARITY then
		mythics += 1
		check(news ~= nil and news.detail == hero.id, `a {hero.id} summon must be news`)
		if news then
			local line = Config.format(news)
			check(string.find(line, hero.name, 1, true) ~= nil, `the {hero.id} line must name the hero`)
			check(string.find(line, "Lin", 1, true) == 1, `the {hero.id} line must start with the player`)
		end
	else
		check(news == nil, `a {hero.rarity} summon ({hero.id}) must not be news`)
	end
end
check(mythics > 0, "the roster has no Mythic hero to announce")
check(Config.MYTHIC_RARITY == HeroRoster.RarityOrder[#HeroRoster.RarityOrder], "MYTHIC_RARITY must be the top rarity")
for _, junk in { "nobody", "", 7, true, {} } :: { any } do
	check(pass(Kinds.Mythic, "Lin", junk) == nil, `Mythic detail {tostring(junk)} must be refused`)
end

-- Tower: every TOWER_STEP floors; Rebirth: any whole count.
for floor = -5, 250 do
	local news = pass(Kinds.Tower, "Lin", floor)
	local want = floor >= 1 and floor % Config.TOWER_STEP == 0
	check((news ~= nil) == want, `Tower floor {floor} news must be {want}`)
	if news then
		check(string.find(Config.format(news), `Floor {floor} `, 1, true) ~= nil, `the floor {floor} line must name it`)
	end
	news = pass(Kinds.Rebirth, "Lin", floor)
	check((news ~= nil) == (floor >= 1), `Rebirth {floor} news must be {floor >= 1}`)
	if news then
		check(
			string.find(Config.format(news), `Rebirth {floor}!`, 1, true) ~= nil,
			`the Rebirth {floor} line must name it`
		)
	end
end
for _, kind in { Kinds.Tower, Kinds.Rebirth } do
	for _, junk in { 0, -10, 10.5, 0 / 0, math.huge, Config.MAX_NUMBER + 10, "10", true, {} } :: { any } do
		check(pass(kind, "Lin", junk) == nil, `{kind} detail {tostring(junk)} must be refused`)
	end
end
for _, kind in { "", "mythic", "Summon", 1, true } :: { any } do
	check(pass(kind, "Lin", 10) == nil, `kind {tostring(kind)} must be refused`)
end

-- sanitize returns a fresh table holding only the three fields, and the longest line stays short.
do
	local raw = { kind = Kinds.Tower, name = longName, detail = Config.MAX_NUMBER, job = "x", extra = {} }
	local news = Config.sanitize(raw)
	check(news ~= nil and news ~= raw, "sanitize must return a new table")
	if news then
		local keys = 0
		for _ in news do
			keys += 1
		end
		check(keys == 3, "sanitize must keep only kind, name and detail")
		check(#Config.format(news) <= 90, "the longest Tower line is over 90 characters")
	end
end

-- Wiring -----------------------------------------------------------------------------------------------

local SERVER = "src/ServerScriptService"
local server = fs.readFile(`{SERVER}/Herald/Herald.server.luau`)
check(string.find(server, "OnServerEvent", 1, true) == nil, "Herald must not listen to clients")
check(string.find(server, "PlayerData", 1, true) == nil, "Herald must not touch saved data")
check(string.find(server, "player.DisplayName", 1, true) ~= nil, "the server must take the name from the Player")
check(
	string.find(server, "local news = HeraldConfig.sanitize(data)", 1, true) ~= nil,
	"news from other servers must pass sanitize"
)
check(string.find(server, "data.job == jobId", 1, true) ~= nil, "a server must skip its own relayed news")
local _, pcalls = string.gsub(server, "pcall%(", "")
check(pcalls >= 2, "both MessagingService calls must be wrapped in pcall")

local callers = {
	[`{SERVER}/Summoning/SummoningService.server.luau`] = 'HeraldHook.announce(player, "Mythic", best.heroId)',
	[`{SERVER}/Tower.server.luau`] = 'HeraldHook.announce(player, "Tower", floor)',
	[`{SERVER}/Rebirth/RebirthService.luau`] = 'HeraldHook.announce(player, "Rebirth", save.count)',
}
for path, call in callers do
	check(string.find(fs.readFile(path), call, 1, true) ~= nil, `{path} must call {call}`)
end
for name in Kinds do
	local used = false
	for _, call in callers do
		used = used or string.find(call, `"{name}"`, 1, true) ~= nil
	end
	check(used, `kind {name} has no caller`)
end

local client = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeraldUI.client.luau")
check(string.find(client, "FireServer", 1, true) == nil, "HeraldUI must send nothing")
check(string.find(client, "HeraldConfig.sanitize(payload)", 1, true) ~= nil, "HeraldUI must sanitize what it receives")
check(string.find(client, "HeraldConfig.MAX_QUEUE", 1, true) ~= nil, "HeraldUI must cap its queue")
check(string.find(client, "banner.Active = false", 1, true) ~= nil, "the banner must not take input")

print(`herald: {mythics} Mythic heroes, every {Config.TOWER_STEP}th Tower floor, every Rebirth, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`herald: {#failures} problem(s)`)
	process.exit(1)
end
print("herald: OK")
