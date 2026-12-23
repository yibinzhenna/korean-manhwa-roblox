--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local ROOT = "src/ReplicatedStorage"
local SHARED = ROOT .. "/Shared"
local loaded: { [string]: any } = {}

local function node(path: string): any
	return setmetatable({ path = path }, {
		__index = function(_, key: string): any
			return node(if key == "Parent" then (path:gsub("/[^/]+$", "")) else `{path}/{key}`)
		end,
	})
end

local function load(path: string): any
	if not loaded[path] then
		loaded[path] = luau.load(fs.readFile(path .. ".luau"), {
			debugName = path,
			environment = {
				script = node(path),
				Color3 = roblox.Color3,
				Enum = roblox.Enum,
				Font = roblox.Font,
				game = {
					GetService = function(_, name: string): any
						assert(name == "ReplicatedStorage" or name == "RunService", name)
						return node(ROOT)
					end,
				},
				require = function(target: any): any
					return load(target.path)
				end,
			},
		})()
	end
	return loaded[path]
end

local campaign = load(SHARED .. "/TowerCampaignConfig")
local feedback = load(SHARED .. "/BossClearFeedback")
local audio = load(ROOT .. "/AudioConfig")
local theme = load(SHARED .. "/UITheme")
assert(#campaign.Worlds == 7 and campaign.ACTS_PER_WORLD == 6)
assert(audio.Cues.boss_clear, "Use the existing boss clear cue")

local function checkCopy(copy: string)
	for _, point in utf8.codes(copy) do
		local han = (point >= 0x3400 and point <= 0x9FFF)
			or (point >= 0xF900 and point <= 0xFAFF)
			or (point >= 0x20000 and point <= 0x323AF)
		assert(not han, copy)
	end
	for _, retired in { "murim", "coins", "edict", "spoils", "squad level" } do
		assert(not copy:lower():find(retired, 1, true), copy)
	end
end

local function firstClear(stage: any, tier: string): { [string]: any }
	return {
		campaign = "tower",
		outcome = "victory",
		stageId = stage.id,
		worldId = stage.worldId,
		firstClear = tier == "normal",
		towerDifficulty = if tier == "normal" then nil else tier,
		towerTierFirstClear = if tier == "normal" then nil else true,
	}
end

local function suppress(result: any, stage: any, label: string)
	assert(feedback.evaluate(result, stage, false) == nil, label)
end

local milestones = {}
for _, world in campaign.Worlds do
	local boss = world.stages[6]
	for tier, tierName in { normal = "Normal", hard = "Hard", nightmare = "Nightmare" } do
		local context = `{world.name} {tierName}`
		local result = firstClear(boss, tier)
		for _, reducedMotion in { false, true } do
			local milestone = assert(feedback.evaluate(result, boss, reducedMotion), context)
			assert(milestone.badgeText == "BOSS CLEARED · FIRST CLEAR", context)
			assert(milestone.subtitle == `{boss.name} · {tierName}`, context)
			assert(milestone.tier == tier and milestone.audioCue == "boss_clear", context)
			assert(milestone.accent == world.accent and milestone.strokeThickness == 2, context)
			assert(milestone.animate == not reducedMotion and not milestone.pulse and not milestone.shake, context)
			checkCopy(milestone.badgeText)
			checkCopy(milestone.subtitle)
			table.insert(milestones, milestone)
		end

		local function reject(field: string, value: any)
			local modified = table.clone(result)
			modified[field] = value
			suppress(modified, boss, context .. " " .. field .. ": " .. tostring(value))
		end

		reject("campaign", "legacy")
		reject("campaign", nil)
		reject("outcome", "defeat")
		reject("outcome", "timeout")
		reject("outcome", nil)
		reject("stageId", world.stages[5].id)
		reject("stageId", nil)
		reject("worldId", "wrong-world")
		reject("worldId", false)
		reject("towerDifficulty", "unknown")
		reject("towerDifficulty", false)
		reject("firstClear", nil)
		reject("firstClear", "true")
		if tier == "normal" then
			reject("firstClear", false)
			reject("towerTierFirstClear", true)
		else
			reject("towerTierFirstClear", false)
			reject("towerTierFirstClear", nil)
			reject("towerTierFirstClear", "true")
			reject("firstClear", true)
			reject("towerDifficulty", nil)
		end
		for act = 1, 5 do
			local stage = world.stages[act]
			suppress(firstClear(stage, tier), stage, `{context} Act {act}`)
		end
		suppress(nil, boss, context .. " nil result")
		suppress(false, boss, context .. " non-table result")
		suppress({}, boss, context .. " empty result")
		suppress(result, nil, context .. " nil stage")
		suppress(result, {}, context .. " malformed stage")
		local nonBoss = table.clone(boss)
		nonBoss.isWorldBoss = false
		suppress(result, nonBoss, context .. " missing boss marker")
		result.worldId = nil
		assert(feedback.evaluate(result, boss, false), context .. " optional world ID")
	end
end

local story = fs.readFile("src/StarterPlayer/StarterPlayerScripts/StorylineUI.client.luau")
local viewport = fs.readFile(SHARED .. "/Viewport.luau")
local sheet = fs.readFile(SHARED .. "/PhoneSheet.luau")
local chrome = fs.readFile(SHARED .. "/MurimFrame.luau")

local function section(source: string, pattern: string): string
	local found = source:match(pattern)
	assert(found, "Missing source section: " .. pattern)
	return found
end

local function expect(source: string, fragment: string)
	assert(source:find(fragment, 1, true), "Missing wiring: " .. fragment)
end

local function number(source: string, pattern: string): number
	return assert(tonumber(section(source, pattern)))
end

local render = section(story, "(local function renderBossClear.-\nend)")
local reset = section(story, "(local function resetBossClear.-\nend)")
local banner = section(story, "(local bossClearBanner = .-local bossClearState:)")
expect(story, "require(ReplicatedStorage.Shared.BossClearFeedback)")
expect(story, "require(ReplicatedStorage.AudioConfig)")
expect(section(story, "renderAttemptResult = function.-\nend"), "renderBossClear(result, stage)")
expect(render, "BossClearFeedback.evaluate(result, stage, WebtoonPanel.isReducedMotion())")
expect(render, "AudioConfig.cue(milestone.audioCue)")
assert(render:find("if bossClearState.result == result then", 1, true) < render:find("AudioConfig.cue", 1, true))
expect(render, "if milestone.animate then")
expect(render, "resetBossClear()\n\tbossClearState.result = result")
expect(render, "tween.Completed:Once")
expect(render, "tween:Destroy()")
local duration = number(render, "TweenInfo%.new%(([%d.]+), Enum%.EasingStyle%.Quad%)")
assert(duration > 0 and duration <= 0.3, "Keep the highlight short and non-repeating")
expect(section(story, "local function stopBossClearTween.-\nend"), "tween:Cancel()")
expect(reset, "stopBossClearTween()")
expect(reset, "bossClearBanner.Visible = false")
expect(reset, "resultBorder.Color = C.Border")
expect(reset, "resultBorder.Thickness = resultBorderThickness")
expect(section(story, "local function clearAttemptResult.-\nend"), "resetBossClear()")
expect(section(story, "onChallengeTower = function.-\nend"), "busy = true\n\trender()")
expect(render, "if busy then\n\t\tresetBossClear()")
expect(section(story, "retryButton%.Activated:Connect.-\nend%)"), "onChallengeTower(attempt.stage.worldId")
expect(section(story, "editLineupButton%.Activated:Connect.-\nend%)"), "resetBossClear()")
expect(section(story, "dismissResult%.Activated:Connect.-\nend%)"), "clearAttemptResult()")
expect(section(story, "PanelRouter.register%(PANEL_NAME, .+"), "clearAttemptResult()")
expect(section(story, 'local panel: CanvasGroup = new%("CanvasGroup", %b{}'), "Active = true")
expect(section(story, 'name = "TowerResultsCard".-\n%}%)'), "active = true")

local helper = fs.readFile(SHARED .. "/BossClearFeedback.luau")
assert(not helper:find("rbxassetid://", 1, true) and not story:find("rbxassetid://", 1, true))
for literal in banner:gmatch('"([^"]+)"') do
	checkCopy(literal)
end

local touch = number(viewport, "Viewport%.TOUCH_MIN = (%d+)")
local phoneLimit = number(viewport, "Viewport%.PHONE_MAX_SHORT_SIDE = (%d+)")
local gap = number(viewport, "Viewport%.GAP_MIN = (%d+)")
expect(sheet, "PhoneSheet.MARGIN = Viewport.GAP_MIN")
local phoneChrome = number(sheet, "PhoneSheet%.HEADER = (%d+)") + number(chrome, "MurimFrame%.ROLLER_HEIGHT = (%d+)")
local design = number(story, "local PANEL_SIZE = Vector2%.new%((%d+)")
expect(story, "local width = if phone then math.min(room.X, PANEL_SIZE.X) else PANEL_SIZE.X")
expect(story, "body.Size = UDim2.new(1, -24, 1, -24)")
local button = section(story, "local function resultButton.-\nend")
expect(button, "Position = UDim2.new((index - 1) / 3, 12, 1, -Viewport.TOUCH_MIN - 8)")
expect(button, "Size = UDim2.new(1 / 3, -16, 0, Viewport.TOUCH_MIN)")

local card: any = {}
local layout = luau.load(section(story, "(local function layoutResults.-\nend)") .. "\nreturn layoutResults", {
	environment = { resultCard = card, UDim2 = roblox.UDim2 },
})()

local bannerFrame = section(banner, 'new%("Frame", %b{}')
local bannerTop = number(bannerFrame, "Position = UDim2%.fromOffset%(12, (%d+)%)")
local bannerHeight = number(bannerFrame, "Size = UDim2%.new%(1, %-24, 0, (%d+)%)")
local badge = section(banner, "local bossClearBadge = text%(bossClearBanner, %b{}")
local badgeFont = theme.Webtoon.TextSize[section(badge, "TextSize = UITheme%.Webtoon%.TextSize%.(%w+)")]
local badgeHeight = number(badge, "Size = UDim2%.new%(1, 0, 0, (%d+)%)")
local subtitle = section(banner, "local bossClearSubtitle = text%(bossClearBanner, %b{}")
local subtitleFont = theme.Webtoon.TextSize[section(subtitle, "TextSize = UITheme%.Webtoon%.TextSize%.(%w+)")]
local subtitleTop = number(subtitle, "Position = UDim2%.fromOffset%(0, (%d+)%)")
local subtitleHeight = number(subtitle, "Size = UDim2%.new%(1, 0, 0, (%d+)%)")
expect(story, "local SANS_BOLD = UITheme.Webtoon.Faces.Action")
expect(badge, "FontFace = SANS_BOLD")
assert(badgeFont >= 15 and subtitleFont >= 15, "Boss clear banner text must be at least 15px")
assert(badgeHeight >= badgeFont + 4, "Boss clear badge needs room for one line")
assert(subtitleHeight >= 2 * (subtitleFont + 4), "Boss clear subtitle needs room for two lines")
expect(subtitle, "TextWrapped = true")
expect(render, "resultDetails.Position = UDim2.fromOffset(12, 8 + bannerSpace)")
expect(render, "resultDetails.Size = UDim2.new(1, -24, 1, -Viewport.TOUCH_MIN - 22 - bannerSpace)")
local bannerSpace = bannerHeight + number(render, "bossClearBanner%.Size%.Y%.Offset %+ (%d+)")

for _, viewportSize in { { 844, 390 }, { 390, 844 }, { 360, 780 }, { 320, 568 }, { 1024, 768 } } do
	local width, height = viewportSize[1], viewportSize[2]
	local label = `{width}x{height}`
	local phone = math.min(width, height) <= phoneLimit
	local room = roblox.Vector2.new(width - 2 * gap, height - phoneChrome - 2 * gap)
	layout(room, phone)
	local cardWidth = (if phone then math.min(room.X, design) else design) - 24 + card.Size.X.Offset
	local cardHeight = card.Size.Y.Offset
	local textWidth = cardWidth - 24
	local buttonTop = cardHeight - touch - 8
	local detailsTop = 8 + bannerSpace
	local detailsHeight = cardHeight - touch - 22 - bannerSpace
	assert(touch >= 44 and cardWidth / 3 - 16 >= 44, label .. " action target")
	assert(bannerTop + bannerHeight < detailsTop and detailsTop + detailsHeight < buttonTop, label .. " overlap")
	assert(detailsHeight >= 44 and buttonTop + touch < cardHeight, label .. " result card")
	assert(badgeHeight <= subtitleTop and subtitleTop + subtitleHeight <= bannerHeight, label .. " banner rows")
	for _, milestone in milestones do
		-- The Oswald Bold badge copy averages about 0.46 em per glyph. Budget 0.55 em.
		assert(utf8.len(milestone.badgeText) * badgeFont * 0.55 <= textWidth, label .. " badge width")
		-- Model word wrap with an average glyph width and two lines of vertical room.
		local budget = math.floor(textWidth / (subtitleFont * 0.65))
		local lines, used = 1, 0
		for word in milestone.subtitle:gmatch("%S+") do
			local length = utf8.len(word)
			assert(length <= budget, label .. " subtitle word")
			local space = if used > 0 then 1 else 0
			if used + space + length > budget then
				lines, used = lines + 1, 0
				space = 0
			end
			used += space + length
		end
		assert(lines <= 2, label .. " subtitle wraps beyond two lines: " .. milestone.subtitle)
	end
end

print("Boss clear feedback verified for 21 world tiers and five viewport layouts")
