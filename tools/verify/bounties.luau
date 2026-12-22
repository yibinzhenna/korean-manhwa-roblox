--!strict

-- Daily Bounties verifier (`lune run tools/verify/bounties.luau`).
--
-- Loads BountyConfig and checks Claim all: it takes exactly what single claims would take, in any state of the
-- board, can be taken back, and the server marks before paying and reads nothing from the client but the action.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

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

local Config = load(`{ROOT}/BountyConfig`)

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

local Bounties, Chests = Config.Bounties, Config.Chests
check(#Bounties >= 1 and #Chests >= 1, "no bounties or chests")

local function copy(save: any): any
	return {
		dayKey = save.dayKey,
		progress = table.clone(save.progress),
		claimed = table.clone(save.claimed),
		chests = table.clone(save.chests),
	}
end
local function same(a: any, b: any): boolean
	for _, key in { "progress", "claimed", "chests" } do
		for id, value in a[key] do
			if b[key][id] ~= value then
				return false
			end
		end
		for id, value in b[key] do
			if a[key][id] ~= value then
				return false
			end
		end
	end
	return true
end

-- What single claims would take: every finished bounty, then every chest those claims open.
local function bySingles(save: any): (number, number, number, number)
	local coins, gems, iron, count = 0, 0, 0, 0
	local function add(reward: any)
		coins += reward.coins or 0
		gems += reward.gems or 0
		iron += reward.spiritIron or 0
		count += 1
	end
	for _, bounty in Bounties do
		if Config.isBountyClaimable(save, bounty) then
			save.claimed[bounty.id] = true
			add(bounty.reward)
		end
	end
	for _, chest in Chests do
		if Config.isChestClaimable(save, chest) then
			save.chests[chest.id] = true
			add(chest.reward)
		end
	end
	return coins, gems, iron, count
end

-- Every board: each bounty unfinished, finished or claimed, with each set of chests already open.
local boards = 0
local function visit(save: any)
	boards += 1
	local before = copy(save)
	local expected = copy(save)
	local coins, gems, iron, count = bySingles(expected)
	local claim = Config.claimAll(save)
	if count == 0 then
		check(claim == nil, "claimAll with nothing ready must return nil")
		check(same(save, before), "claimAll with nothing ready must change nothing")
		equal(Config.hasClaimable(before), false, "hasClaimable with nothing ready")
		return
	end
	equal(Config.hasClaimable(before), true, "hasClaimable with something ready")
	check(claim ~= nil, "claimAll with something ready returned nil")
	if not claim then
		return
	end
	equal(#claim.bounties + #claim.chests, count, "claims in one Claim all")
	equal(claim.reward.coins, coins, "Claim all Coins")
	equal(claim.reward.gems, gems, "Claim all Gems")
	equal(claim.reward.spiritIron, iron, "Claim all Spirit Iron")
	check(same(save, expected), "Claim all must mark what single claims mark")
	equal(Config.hasClaimable(save), false, "nothing is left after Claim all")
	check(Config.claimAll(save) == nil, "a second Claim all must pay nothing")
	Config.undoClaimAll(save, claim)
	check(same(save, before), "undoClaimAll must restore the board")
end
local function build(index: number, save: any)
	if index > #Bounties then
		for mask = 0, 2 ^ #Chests - 1 do
			local board = copy(save)
			local valid = true
			for chestIndex, chest in Chests do
				if bit32.band(mask, bit32.lshift(1, chestIndex - 1)) ~= 0 then
					-- A chest can only be open if enough bounties are claimed.
					valid = valid and Config.countClaimed(board) >= chest.required
					board.chests[chest.id] = true
				end
			end
			if valid then
				visit(board)
			end
		end
		return
	end
	local bounty = Bounties[index]
	for state = 1, 3 do
		save.progress[bounty.id] = if state == 1 then 0 else bounty.target
		save.claimed[bounty.id] = if state == 3 then true else nil
		build(index + 1, save)
	end
	save.progress[bounty.id] = nil
	save.claimed[bounty.id] = nil
end
build(1, Config.createDefault())
check(boards >= 3 ^ #Bounties, "not every board was visited")

-- A full day in one tap pays the whole day.
do
	local save = Config.createDefault()
	local coins, gems, iron = 0, 0, 0
	for _, bounty in Bounties do
		save.progress[bounty.id] = bounty.target
		coins += bounty.reward.coins or 0
		gems += bounty.reward.gems or 0
		iron += bounty.reward.spiritIron or 0
	end
	for _, chest in Chests do
		coins += chest.reward.coins or 0
		gems += chest.reward.gems or 0
		iron += chest.reward.spiritIron or 0
	end
	local claim = Config.claimAll(save)
	equal(claim and #claim.bounties, #Bounties, "a full day: bounties")
	equal(claim and #claim.chests, #Chests, "a full day: chests")
	equal(claim and claim.reward.coins, coins, "a full day: Coins")
	equal(claim and claim.reward.gems, gems, "a full day: Gems")
	equal(claim and claim.reward.spiritIron, iron, "a full day: Spirit Iron")
end

-- Wiring -----------------------------------------------------------------------------------------------

local function has(source: string, text: string): boolean
	return string.find(source, text, 1, true) ~= nil
end
local server = fs.readFile("src/ServerScriptService/Bounties/BountyService.luau")
local from = string.find(server, "local function claimAll(player: Player, save: SaveData)", 1, true)
local to = string.find(server, "local handlers:", 1, true)
check(from ~= nil and to ~= nil and from < to, "the server has no claimAll that reads only the player's save")
local handler = if from and to then string.sub(server, from, to) else ""
check(has(handler, "if refreshDay(save) then"), "Claim all must apply the day rollover first")
local markAt = string.find(handler, "BountyConfig.claimAll(save)", 1, true)
local grantAt = string.find(handler, "grantReward(player, claim.reward)", 1, true)
check(markAt ~= nil and grantAt ~= nil and markAt < grantAt, "Claim all must mark before it pays")
local _, undos = string.gsub(handler, "BountyConfig%.undoClaimAll%(save, claim%)", "")
equal(undos, 2, "Claim all must take the marks back when the treasury is closed or refuses")
check(has(handler, "claiming[player] = true"), "Claim all must block other claims while it pays")
check(has(handler, "if states[player] ~= save then"), "Claim all must stop for a player who left")
check(has(handler, 'AnalyticsHook.record(player, "BountyClaimAll"'), "Claim all is not recorded")
check(has(server, "[Actions.ClaimAll] = claimAll,"), "the server does not handle ClaimAll")
check(
	has(fs.readFile("src/ReplicatedStorage/Shared/AnalyticsFunnel.luau"), 'BountyClaimAll = "BountyClaimAll"'),
	"event name"
)

local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/BountyUI.client.luau")
check(has(ui, "actionRemote:FireServer(Actions.ClaimAll)\n"), "the board must send Claim all with no arguments")
check(
	has(ui, 'styleClaim(claimAllButton, claimAllStroke, if anyReady then "ready" else "waiting", "Claim all")'),
	"button state"
)

-- Run the board's row constructors and the real size callback used by the phone sheet.
do
	local function section(first: string, last: string): string
		local start = assert(string.find(ui, first, 1, true))
		local stop = assert(string.find(ui, last, start, true))
		return string.sub(ui, start, stop - 1)
	end
	local function frame(parent: any, size, position)
		return { Parent = parent, Size = size, Position = position }
	end
	local phone = false
	local panel = {}
	local body = {}
	local fixture = luau.load(
		assert(string.match(ui, "local SCROLL_SIZE = [^\n]+"))
			.. "\n"
			.. section("local function measure(", "local function fitScale")
			.. section("local ROW_HEIGHT =", "-- Rendering")
			.. "return { measure = measure, bounties = rowViews, chests = chestViews }",
		{
			debugName = "Daily Bounties layout",
			environment = {
				UDim2 = roblox.UDim2,
				Vector2 = roblox.Vector2,
				Enum = roblox.Enum,
				BountyConfig = Config,
				scroll = panel,
				body = body,
				frame = frame,
				label = function(_, _, properties)
					return properties
				end,
				corner = function() end,
				stroke = function() end,
				claimButton = function(parent, size, position)
					local button = frame(parent, size, position)
					button.Activated = { Connect = function() end }
					return button, {}
				end,
				Colors = {},
				Faces = {},
				TextSize = {},
				Viewport = {
					TOUCH_MIN = 44,
					isPhone = function()
						return phone
					end,
				},
			},
		}
	)()
	for _, viewport in { { width = 768, phone = false }, { width = 820, phone = true }, { width = 304, phone = true } } do
		phone = viewport.phone
		local size = fixture.measure(roblox.Vector2.new(viewport.width, 296))
		equal(size.X, math.min(viewport.width, 480), "board width follows available phone room")
		equal(panel.Size.X.Offset, size.X, "phone sheet measures the displayed panel")
		local bottom = 0
		for _, group in { fixture.bounties, fixture.chests } do
			for _, entry in group do
				local button = entry.button
				local row = button.Parent
				local rowWidth = row.Size.X.Scale * size.X + row.Size.X.Offset
				local buttonLeft = button.Position.X.Scale * rowWidth + button.Position.X.Offset
				local buttonTop = row.Size.Y.Offset * button.Position.Y.Scale + button.Position.Y.Offset
				check(row.Position.Y.Offset >= bottom, "bounty or chest overlaps the preceding row")
				bottom = row.Position.Y.Offset + row.Size.Y.Offset
				check(bottom <= size.Y and row.Position.X.Offset + rowWidth <= size.X, "row fits inside the scroll")
				check(button.Size.X.Offset >= 44 and button.Size.Y.Offset >= 44, "claim fits the touch target floor")
				check(buttonLeft >= 0 and buttonLeft + button.Size.X.Offset <= rowWidth, "claim fits the row width")
				check(
					buttonTop >= 0 and buttonTop + button.Size.Y.Offset <= row.Size.Y.Offset,
					"claim fits the row height"
				)
			end
		end
	end
end

print(`bounties: {#Bounties} bounties, {#Chests} chests, {boards} boards, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`bounties: {#failures} problem(s)`)
	process.exit(1)
end
print("bounties: OK")
