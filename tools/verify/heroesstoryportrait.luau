--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")

local scripts = "src/StarterPlayer/StarterPlayerScripts/"
local shared = "src/ReplicatedStorage/Shared/"
local heroes = fs.readFile(scripts .. "HeroesLineupUI.client.luau")
local story = fs.readFile(scripts .. "StorylineUI.client.luau")
local viewport = fs.readFile(shared .. "Viewport.luau")
local sheet = fs.readFile(shared .. "PhoneSheet.luau")
local theme = fs.readFile(shared .. "UITheme.luau")

local function expect(source: string, fragment: string)
	assert(source:find(fragment, 1, true), "Missing layout source: " .. fragment)
end

local function section(source: string, pattern: string): string
	local found = source:match(pattern)
	assert(found, "Missing source section: " .. pattern)
	return found
end

local function number(source: string, pattern: string): number
	return assert(tonumber(section(source, pattern)))
end

local touchMin = number(viewport, "Viewport%.TOUCH_MIN = (%d+)")
local gap = number(viewport, "Viewport%.GAP_MIN = (%d+)")
local phoneShortSide = number(viewport, "Viewport%.PHONE_MAX_SHORT_SIDE = (%d+)")
expect(sheet, "PhoneSheet.MARGIN = Viewport.GAP_MIN")
expect(sheet, "safe.X - PhoneSheet.MARGIN * 2")
assert(touchMin == 44 and gap == 8, "Phone layout constants changed")

expect(section(heroes, 'local panel = new%("Frame", %b{}'), "Active = true,")
expect(section(story, 'local panel: CanvasGroup = new%("CanvasGroup", %b{}'), "Active = true,")
expect(heroes, "math.floor(PhoneSheet.room().X)")
expect(heroes, "if width < PHONE_WIDTH then\n\t\t\treturn width")
expect(heroes, "local width = Narrow.room() or 0")
expect(heroes, "Narrow.width = width\n\tGoalUI.refreshStrip()")
expect(heroes, "return Narrow.layout(Narrow.width)")
expect(heroes, "body.Position.Y.Offset + height")
expect(heroes, "if Viewport.isPhone() then math.max(height, Viewport.TOUCH_MIN) else height")
expect(story, "local width = if phone then math.min(room.X, PANEL_SIZE.X) else PANEL_SIZE.X")
expect(story, "local narrow = phone and width < PANEL_SIZE.X")
expect(story, "panel.Size = UDim2.fromOffset(width, height)")
expect(story, "local tabHeight = if phone then Viewport.TOUCH_MIN else 32")
expect(story, "local buttonHeight = if phone then Viewport.TOUCH_MIN elseif tower then 38 else 36")
expect(story, "row.button.Position = UDim2.new(1, -120, 0, NARROW_ACTION_Y)")
expect(story, "row.rule.Position = UDim2.fromOffset(12, base)")
expect(story, "then NARROW_CARD_HEIGHT else 78")
expect(story, "then NARROW_CARD_HEIGHT else 72")
local actionCenter = number(story, "local NARROW_ACTION_Y = (%d+)")
local cardHeight = number(story, "local NARROW_CARD_HEIGHT = (%d+)")
expect(story, "AnchorPoint = Vector2.new(0, 0.5)")
assert(actionCenter + touchMin / 2 < cardHeight, "Portrait Challenge clears the card and rule preview")

expect(heroes, 'Name = "LineupChangePreview"')
local farm = section(heroes, 'local farmHeight = .-farmLink%.Name = "AwakeningFarmLink"')
expect(farm, "local farmHeight = Viewport.TOUCH_MIN")
expect(farm, "UDim2.fromOffset(130, farmHeight)")

local pinned =
	section(heroes, '(local stripInset = %d+.-Name = "PinnedGoalStrip".-function GoalUI%.refreshStrip%(%).-\nend)')
local stripInset = number(pinned, "local stripInset = (%d+)")
local jumpInset = number(pinned, "local jumpInset = (%d+)")
expect(pinned, "UDim2.new(1, -jumpInset, 1, 0)")
expect(pinned, "UDim2.new(0, 76, 1, 0)")
expect(pinned, "jump.TextSize = TS.Caption")
expect(pinned, 'jump.Text = if goal then `{goal.summary}\\nOpen {GoalUI.targets[goal.panel]}` else ""')
expect(pinned, "local height = touch(44)")
expect(pinned, "if goal and Narrow.width > 0 then")
expect(pinned, "local jumpWidth = Narrow.width - stripInset - jumpInset")
expect(pinned, "height = math.max(height, GoalUI.captionHeight(jump.Text, jumpWidth, jump.TextSize))")
expect(pinned, "GoalUI.buttonHeight = height")
expect(pinned, "strip.Size = UDim2.new(1, -stripInset, 0, height)")
expect(pinned, "HEADER_HEIGHT + GoalUI.stripHeight()")
expect(heroes, "return if GoalUI.current then GoalUI.buttonHeight + 8 else 0")
local captionHeight = luau.load(
	"local GoalUI = {}\n"
		.. section(heroes, "(function GoalUI%.captionHeight.-\nend)")
		.. "\nreturn GoalUI.captionHeight"
)()

local result = section(story, "(local function resultButton.-retryButton%.Activated)")
expect(result, "Size = UDim2.new(1 / 3, -16, 0, Viewport.TOUCH_MIN)")
expect(result, 'resultButton("Retry", 1)')
expect(result, 'resultButton("Edit Lineup", 2)')
expect(result, 'resultButton("Continue", 3)')
expect(story, "body.Size = UDim2.new(1, -24, 1, -24)")
expect(story, "resultCard.Size = UDim2.new(1, -36, 0, height)")
expect(story, "for _, button in { retryButton, editLineupButton, dismissResult } do")
expect(story, "local size = if narrowStoryline then buttonTextSize.Caption else buttonTextSize.Button")
expect(story, "button.TextSize = size")
expect(story, "button.TextWrapped = narrowStoryline")
expect(story, "tab.TextSize = size")
expect(story, "local buttonTextSize = UITheme.Webtoon.TextSize")
expect(story, "local size = measureStoryline(room)\n\t\tlayoutCaptions()")
expect(story, 'Name = "StarObjectives"')
expect(story, "local scrollInset = if narrow then 12 else 18")
expect(story, "scroll.Size = UDim2.new(1, -2 * scrollInset, 1, -listTop - listBottom)")
expect(story, "PaddingRight = UDim.new(0, 8)")
local objectivesHeight = number(story, "towerStarObjectives%.Size = UDim2%.new%(1, 0, 0, if narrow then (%d+)")
local objectivesFont = number(story, "local function text%(.-TextSize = (%d+)")

-- Include the long level-cap instruction, a five-digit Ascend cost, and the Act 6 gate.
local goalCaptions = {
	"Blood Demon Xue Mo · Level Up: Lv 200 cap · Ascend or Star Up\nOpen Heroes",
	"Blood Demon Xue Mo · Ascend: Won 89999/90000\nOpen Idle Rewards",
	"Blood Demon Xue Mo · Awaken: Lookism Act 6 0/1\nOpen Campaign",
}

local function wrappedLines(text: string, width: number, font: number): number
	local budget = math.floor(width / (font * 0.5))
	local lines = 0
	for paragraph in text:gmatch("[^\n]+") do
		local line = ""
		for word in paragraph:gmatch("%S+") do
			assert((utf8.len(word) or #word) <= budget, "Fixture contains an oversized word: " .. word)
			local nextLine = if line == "" then word else line .. " " .. word
			if (utf8.len(nextLine) or #nextLine) > budget then
				lines += 1
				line = word
			else
				line = nextLine
			end
		end
		lines += 1
	end
	return lines
end

local baseTheme = section(theme, "TextSize = (%b{})")
local webtoonTheme = section(theme, "Tag = 15,.-Button = %d+")
local goalFont = number(baseTheme, "Caption = (%d+)")
local resultCaption = number(theme, "Caption = (%d+),%s+Tag = 15")
local resultDefault = number(webtoonTheme, "Button = (%d+)")
local heroDesign = number(heroes, "local PANEL_SIZE = Vector2%.new%((%d+)")
local heroPhone = number(heroes, "local PHONE_WIDTH = (%d+)")
local storyDesign = number(story, "local PANEL_SIZE = Vector2%.new%((%d+)")
local titleStyle = section(heroes, "Narrow%.set%(titleLabel, (%b{})")
local titleFont = number(titleStyle, "TextSize = (%d+)")
local titleInset = number(titleStyle, "Size = UDim2%.new%(1, %-(%d+)")

local objectives = fs.readFile(shared .. "CampaignObjectives.luau")
local labels = {}
for label in objectives:gmatch('label = "([^"]+)"') do
	table.insert(labels, label)
end
local rounds = number(fs.readFile(shared .. "TowerCampaignConfig.luau"), "QUICK_CLEAR_ROUNDS = (%d+)")
local stars = `Normal → Hard → Nightmare\n{labels[1]} · {labels[2]} (≤{rounds} rounds) · {labels[3]}`

for _, size in { { 390, 844 }, { 360, 780 }, { 320, 568 }, { 844, 390 }, { 1024, 768 } } do
	local width, height = size[1], size[2]
	local name = `{width}x{height}`
	local phone = math.min(width, height) <= phoneShortSide
	local room = width - 2 * gap
	local heroWidth = if phone then math.min(room, heroPhone) else heroDesign
	local storyWidth = if phone then math.min(room, storyDesign) else storyDesign
	local portrait = phone and width < height
	assert((phone and room < heroPhone) == portrait, name .. " Heroes narrow branch")
	assert((phone and storyWidth < storyDesign) == portrait, name .. " Storyline narrow branch")
	if portrait then
		assert(heroWidth == width - 16 and storyWidth == width - 16, name .. " board width")
		assert(#"Hero Detail" * titleFont * 0.5 <= heroWidth - titleInset, name .. " detail title")
	else
		assert(heroWidth == (if phone then 648 else heroDesign) and storyWidth == storyDesign, name .. " wide boards")
	end

	local jumpWidth = heroWidth - stripInset - jumpInset
	for _, caption in goalCaptions do
		local stripHeight = if portrait
			then math.max(touchMin, captionHeight(caption, jumpWidth, goalFont))
			else touchMin
		assert(stripHeight >= touchMin, name .. " goal tap target")
		assert(wrappedLines(caption, jumpWidth, goalFont) * (goalFont + 5) <= stripHeight, name .. " goal caption")
		assert(portrait or stripHeight == 44, name .. " wide strip height")
	end

	-- The result card sits inside the 24px-inset body and takes off another 36px.
	local buttonWidth = (storyWidth - 24 - 36) / 3 - 16
	local font = if portrait then resultCaption else resultDefault
	assert(font >= 15 and touchMin >= 44, name .. " result controls")
	for _, caption in { "Retry", "Edit Lineup", "Continue", "Close" } do
		local lines = if portrait then wrappedLines(caption, buttonWidth, font) else 1
		assert(portrait or #caption * font * 0.5 <= buttonWidth, name .. " wide " .. caption .. " button")
		assert(lines * (font + 5) <= touchMin, name .. " result caption " .. caption)
	end
	if portrait then
		local listWidth = storyWidth - 24 - 24 - 8 -- body, scroll insets, right padding
		assert(
			wrappedLines(stars, listWidth, objectivesFont) * (objectivesFont + 3) <= objectivesHeight,
			name .. " stars"
		)
		local difficultyWidth = listWidth / 3 - math.ceil(2 * gap / 3)
		assert(#"Nightmare" * font * 0.5 <= difficultyWidth, name .. " difficulty tab")
	end
end

local function checkCopy(value: string)
	for _, point in utf8.codes(value) do
		local cjk = (point >= 0x2E80 and point <= 0x2FFF)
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
end

-- Scan comments and strings in source order, including literals inside interpolations.
local function checkLiterals(source: string)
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
				checkCopy(table.concat(parts, " "))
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
					checkCopy(literal)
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

for _, source in { heroes, story } do
	expect(source, "UITheme.Webtoon")
	checkLiterals(source)
end

print("Heroes and Storyline portrait checks passed across five viewports")
