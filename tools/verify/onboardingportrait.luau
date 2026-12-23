--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local scripts = "src/StarterPlayer/StarterPlayerScripts/"
local replicated = "src/ReplicatedStorage/"
local shared = replicated .. "Shared/"
local ui = fs.readFile(scripts .. "OnboardingUI.client.luau")
local story = fs.readFile(scripts .. "StorylineUI.client.luau")
local config = luau.load(fs.readFile(shared .. "OnboardingConfig.luau"))()
local viewport = fs.readFile(shared .. "Viewport.luau")
local touchMin = assert(tonumber(viewport:match("Viewport%.TOUCH_MIN = (%d+)")))

local roster = luau.load(fs.readFile(replicated .. "HeroRoster.luau"), {
	environment = {
		Color3 = roblox.Color3,
		script = {
			Parent = {
				HeroUpgradeConfig = luau.load(fs.readFile(replicated .. "HeroUpgradeConfig.luau"))(),
				Shared = { Techniques = luau.load(fs.readFile(shared .. "Techniques.luau"))() },
			},
		},
		require = function(module: any)
			return module
		end,
	},
})()
local longest = { id = "", name = "" }
for _, list in { roster.Heroes, roster.LaunchHeroes } do
	for _, hero in list do
		if #hero.name > #longest.name or (#hero.name == #longest.name and hero.name == "Blood Demon Xue Mo") then
			longest = hero
		end
	end
end
assert(#longest.name >= #"Blood Demon Xue Mo", "Missing long recruit names")

local function section(pattern: string): string
	return assert(ui:match(pattern), "Missing onboarding source section: " .. pattern)
end

-- Run the actual constructors, target selection, and refresh against synthetic controls.
local guide = section("(local BUBBLE_WIDTH.-)local function create")
	.. section("(local gui: ScreenGui.-)local closed")
	.. section("(local function chooseTarget.-)local function wake")
	.. [[
return function(recruit)
	recruitHero = recruit
	refresh()
	return bubble, heading, copy, dismiss, firstFight
end
]]

type Box = { x: number, y: number, w: number, h: number }
local function box(node: any, width: number, height: number): Box
	local size, position = node.Size, node.Position
	local anchor = node.AnchorPoint or roblox.Vector2.zero
	local w, h = size.X.Scale * width + size.X.Offset, size.Y.Scale * height + size.Y.Offset
	return {
		x = position.X.Scale * width + position.X.Offset - anchor.X * w,
		y = position.Y.Scale * height + position.Y.Offset - anchor.Y * h,
		w = w,
		h = h,
	}
end

local function wrappedLines(value: string, budget: number): { number }
	local lines = {}
	for paragraph in (value .. "\n"):gmatch("(.-)\n") do
		local length = 0
		for word in paragraph:gmatch("%S+") do
			local chars = assert(utf8.len(word))
			assert(chars <= budget, "Word exceeds hint width: " .. word)
			if length + 1 + chars > budget and length > 0 then
				table.insert(lines, length)
				length = 0
			end
			length += if length == 0 then chars else 1 + chars
		end
		table.insert(lines, length)
	end
	return lines
end

local function checkText(
	label: string,
	title: string,
	hint: string,
	heading: any,
	copy: any,
	titleBox: Box,
	hintBox: Box,
	skipBox: Box
)
	local titleWidth = assert(utf8.len(title)) * heading.TextSize * 0.5
	assert(titleWidth <= titleBox.w, label .. " heading overflows: " .. title)
	if titleBox.y < skipBox.y + skipBox.h and titleBox.y + titleBox.h > skipBox.y then
		assert(titleBox.x + titleWidth <= skipBox.x, label .. " heading overlaps Skip: " .. title)
	end

	local charWidth = copy.TextSize * 0.5
	local lineHeight = copy.TextSize + 4
	assert(copy.TextWrapped and copy.TextYAlignment == roblox.Enum.TextYAlignment.Top, label .. " hint wrapping")
	local lines = wrappedLines(hint, math.floor(hintBox.w / charWidth))
	assert(#lines * lineHeight <= hintBox.h, label .. " hint clips: " .. hint)
	for index, length in lines do
		local y = hintBox.y + (index - 1) * lineHeight
		if y < skipBox.y + skipBox.h and y + lineHeight > skipBox.y then
			assert(hintBox.x + length * charWidth <= skipBox.x, label .. " hint overlaps Skip: " .. hint)
		end
	end
end

for _, dimensions in { { 844, 390 }, { 390, 844 }, { 360, 780 }, { 320, 568 }, { 1024, 768 } } do
	local width, height = dimensions[1], dimensions[2]
	local label = `{width}x{height}`
	-- Match smoke's device-safe insets for the notched landscape phone.
	local safe = if width == 844 then roblox.Vector2.new(width - 94, height - 21) else roblox.Vector2.new(width, height)
	local target = {
		AbsolutePosition = roblox.Vector2.new(12, safe.Y - 56),
		AbsoluteSize = roblox.Vector2.new(64, 44),
	}
	local stepIndex, panel, hidden = 0, "Battle", ""
	local deployed, full, loaded, focused = false, false, true, false
	local lastTarget: any = nil
	local function control(name: string)
		lastTarget = if name ~= hidden then target else nil
		return lastTarget
	end
	local render = luau.load(guide, {
		environment = {
			UDim = roblox.UDim,
			UDim2 = roblox.UDim2,
			Vector2 = roblox.Vector2,
			Color3 = roblox.Color3,
			Enum = roblox.Enum,
			Viewport = {
				TOUCH_MIN = touchMin,
				safeSize = function()
					return safe
				end,
			},
			UITheme = {
				webtoonTextOn = function()
					return roblox.Color3.new()
				end,
			},
			create = function(className: string, _parent: any, props: any)
				if className == "ScreenGui" then
					props.AbsolutePosition = roblox.Vector2.zero
				end
				return props
			end,
			playerGui = {
				FindFirstChild = function(_, name: string)
					return name
				end,
			},
			player = {
				GetAttribute = function(_, attribute: string)
					return if attribute == config.ATTRIBUTE then stepIndex else 0
				end,
			},
			PanelRouter = {
				NONE = "Battle",
				current = function()
					return panel
				end,
			},
			HeroLineupRemotes = { PANEL_NAME = "Heroes" },
			OnboardingConfig = config,
			TowerCampaignConfig = { CLEARED_THROUGH_ATTRIBUTE = "ClearedThrough" },
			remote = { FireServer = function() end },
			revealVisible = function()
				return false
			end,
			find = function(_, name: string)
				return control(name)
			end,
			findUpgrade = function()
				return control("Level +1")
			end,
			firstOwnedCard = function()
				return control("Owned")
			end,
			recruitLineupState = function()
				return deployed, full, loaded
			end,
			recruitDeployTarget = function()
				return if focused then control("Deploy") else nil, focused
			end,
		},
	})()
	local function check(recruit: any?, rawStep: any?)
		lastTarget = nil
		local bubble, heading, copy, skip, fight = render(recruit)
		local outer = box(bubble, safe.X, safe.Y)
		assert(outer.x >= 8 and outer.x + outer.w <= safe.X - 8, label .. " bubble side margins")
		assert(outer.y >= 8 and outer.y + outer.h <= safe.Y - 8, label .. " bubble vertical margins")
		if lastTarget then
			local y = lastTarget.AbsolutePosition.Y
			assert(outer.y + outer.h <= y or outer.y >= y + lastTarget.AbsoluteSize.Y, label .. " bubble covers target")
		end
		local titleBox = box(heading, outer.w, outer.h)
		local hintBox = box(copy, outer.w, outer.h)
		local skipBox = box(skip, outer.w, outer.h)
		local fightBox = box(fight, outer.w, outer.h)
		for _, child in { titleBox, hintBox, skipBox, fightBox } do
			assert(child.x >= 0 and child.x + child.w <= outer.w, label .. " child box overflow")
		end
		for _, touch in { skipBox, fightBox } do
			assert(touch.w >= 44 and touch.h >= 44, label .. " guide touch target")
		end
		assert(hintBox.y + hintBox.h <= (if fight.Visible then fightBox.y else outer.h), label .. " hint box overflow")
		assert(not fight.Visible or fightBox.y + fightBox.h <= outer.h, label .. " action box overflow")
		checkText(label, heading.Text, copy.Text, heading, copy, titleBox, hintBox, skipBox)
		if rawStep then
			checkText(label, rawStep.title, rawStep.hint, heading, copy, titleBox, hintBox, skipBox)
		end
	end

	for index, step in config.Steps do
		stepIndex = index - 1
		check(nil, step)
	end
	-- Run alternate step copy and exercise the below-target placement near the top edge.
	target.AbsolutePosition = roblox.Vector2.new(safe.X - 76, 12)
	stepIndex, panel = 1, "SummoningHall"
	check(nil)
	hidden = "SingleSummon"
	check(nil)
	stepIndex = 3
	check(nil)
	panel = "Heroes"
	check(nil)
	hidden = "Level +1"
	check(nil)
	stepIndex = 0
	check(nil)
	panel = "Other"
	check(nil)
	stepIndex, panel, hidden = 4, "Battle", "ChallengeBoss"
	check(nil)
	stepIndex, hidden = 0, ""
	check(longest)

	-- Recruit-only copy includes the longest roster name and both visible and hidden actions.
	stepIndex, hidden = -1, ""
	check(longest)
	loaded = false
	check(longest)
	loaded, deployed = true, true
	check(longest)
	deployed, panel, full = false, "Heroes", true
	check(longest)
	hidden = "DetailBack"
	check(longest)
	full = false
	check(longest)
	focused, hidden = true, "Deploy"
	check(longest)
	hidden = ""
	check(longest)
end

local function checkCopy(value: string, guideCopy: boolean)
	for _, point in utf8.codes(value) do
		local cjk = (point >= 0x1100 and point <= 0x11FF)
			or (point >= 0x2E80 and point <= 0x2FFF)
			or (point >= 0x3040 and point <= 0x30FF)
			or (point >= 0x3100 and point <= 0x31FF)
			or (point >= 0x3400 and point <= 0x9FFF)
			or (point >= 0xAC00 and point <= 0xD7AF)
			or (point >= 0xF900 and point <= 0xFAFF)
			or (point >= 0x20000 and point <= 0x323AF)
		assert(not cjk, "CJK in UI literal: " .. value)
	end
	-- Compound identifiers such as IdleSpoils contain no standalone retired word.
	local copy = value:lower():gsub("%s+", " ")
	for _, retired in { "murim", "spoils", "edicts?", "squad level" } do
		assert(not copy:find("%f[%w_]" .. retired .. "%f[^%w_]"), "Retired UI copy: " .. value)
	end
	assert(not guideCopy or not copy:find("%f[%w_]coins%f[^%w_]"), "Retired guide currency: " .. value)
end

-- Scan comments and strings in source order, including literals inside interpolations.
local function checkLiterals(source: string, guideCopy: boolean)
	local pos = 1
	local function readLong(): string?
		local equals = source:match("^%[(=*)%[", pos)
		if equals then
			local start = pos + #equals + 2
			local first, last = source:find("]" .. equals .. "]", start, true)
			assert(first and last, "Unclosed long string or comment")
			pos = last + 1
			return source:sub(start, first - 1)
		end
		return nil
	end

	local scanCode: (boolean) -> ()
	local function readQuoted(quote: string)
		pos += 1
		local start = pos
		local parts = {}
		while pos <= #source do
			local char = source:sub(pos, pos)
			if char == "\\" then
				pos += 2
			elseif char == quote then
				table.insert(parts, source:sub(start, pos - 1))
				pos += 1
				checkCopy(table.concat(parts, " "), guideCopy)
				return
			elseif quote == "`" and char == "{" then
				table.insert(parts, source:sub(start, pos - 1))
				pos += 1
				scanCode(true)
				start = pos
			else
				pos += 1
			end
		end
		error("Unclosed string")
	end

	scanCode = function(interpolation: boolean)
		local depth = 0
		while pos <= #source do
			local char = source:sub(pos, pos)
			if source:sub(pos, pos + 1) == "--" then
				pos += 2
				if not readLong() then
					pos = (source:find("\n", pos, true) or #source) + 1
				end
			elseif char == '"' or char == "'" or char == "`" then
				readQuoted(char)
			elseif char == "[" then
				local literal = readLong()
				if literal then
					checkCopy(literal, guideCopy)
				else
					pos += 1
				end
			else
				pos += 1
				if interpolation and char == "}" and depth == 0 then
					return
				elseif char == "{" then
					depth += 1
				elseif char == "}" then
					depth -= 1
				end
			end
		end
		assert(not interpolation, "Unclosed interpolation")
	end

	scanCode(false)
end

checkLiterals(ui, true)
checkLiterals(story, false)
for _, step in config.Steps do
	checkCopy(step.title, true)
	checkCopy(step.hint, true)
end

local status = assert(story:match("elseif difficulty then `(First clear: [^`]+)`"), "Missing tier first-clear status")
assert(
	status:match(
		"^First clear: {formatNumber%(%s*TowerCampaignConfig%.difficultyFirstClearCoins%(stage, difficulty%)%s*%)} Won$"
	),
	"Every tier's first-clear status must show Won"
)

print("Onboarding portrait and Storyline Won checks passed across five viewports")
