--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local ROOT = "src/ReplicatedStorage"
local loaded: { [string]: any } = {}

local function node(path: string): any
	return setmetatable({ path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return node((string.gsub(path, "/[^/]+$", "")))
			end
			return node(`{path}/{key}`)
		end,
	})
end

local function load(path: string): any
	if not loaded[path] then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				game = {
					GetService = function(_, name: string): any
						assert(name == "ReplicatedStorage", name)
						return node(ROOT)
					end,
				},
				Color3 = {
					fromRGB = function(r: number, g: number, b: number): any
						return { R = r / 255, G = g / 255, B = b / 255 }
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

local campaign = load(`{ROOT}/Shared/TowerCampaignConfig`)
local objectives = load(`{ROOT}/Shared/CampaignObjectives`)
local specs = objectives.OBJECTIVES

assert(#specs == 3)
assert(specs[1].key == "win" and specs[1].label == "Win")
assert(specs[2].key == "quick" and specs[2].label == "Quick Clear")
assert(specs[2].detail == `Win in {campaign.QUICK_CLEAR_ROUNDS} rounds or fewer`)
assert(specs[3].key == "survival" and specs[3].label == "Full Squad Survival")
assert(specs[3].detail == "All allies alive")

for rounds = 1, 15 do
	for _, alive in { true, false, "missing" } do
		local allAlliesAlive = if alive == "missing" then nil else alive
		local stars = campaign.starsForVictory(rounds, allAlliesAlive)
		local result = { outcome = "victory", rounds = rounds, towerAttemptStars = stars }
		local met = objectives.evaluateAttempt(result)
		assert(met.win and met.quick == (rounds <= campaign.QUICK_CLEAR_ROUNDS))
		assert(met.survival == (allAlliesAlive == true))
		assert(1 + (if met.quick then 1 else 0) + (if met.survival then 1 else 0) == stars)
		local actions = objectives.resultsActions(result)
		assert(actions.retry == (stars < 3) and actions.editLineup == (stars < 3))
		assert(actions.continue and not actions.close)
	end
end

for _, outcome in { "defeat", "timeout" } do
	local result = { outcome = outcome, rounds = 1 }
	local met = objectives.evaluateAttempt(result)
	assert(met.win == false and met.quick == false and met.survival == false)
	local actions = objectives.resultsActions(result)
	assert(actions.retry and actions.editLineup and actions.close and not actions.continue)
end

for _, result in
	{
		{ outcome = "victory", rounds = 1 },
		{ outcome = "victory", rounds = 1, towerAttemptStars = 1 },
		{ outcome = "victory", rounds = 1, towerAttemptStars = 2.5 },
		{ outcome = "victory", rounds = 1, towerAttemptStars = 4 },
	}
do
	local met = objectives.evaluateAttempt(result)
	assert(met.win and met.quick == nil and met.survival == nil)
	local actions = objectives.resultsActions(result)
	assert(actions.retry and actions.editLineup and actions.continue and not actions.close)
end
local inconsistent = { outcome = "victory", rounds = campaign.QUICK_CLEAR_ROUNDS + 1, towerAttemptStars = 3 }
local inconsistentMet = objectives.evaluateAttempt(inconsistent)
assert(inconsistentMet.win and inconsistentMet.quick == nil and inconsistentMet.survival == nil)
local fullClearActions = objectives.resultsActions(inconsistent)
assert(fullClearActions.continue and not fullClearActions.retry and not fullClearActions.editLineup)
for _, rounds in { -1, 0, 1.5, math.huge, 0 / 0 } do
	local stars = campaign.starsForVictory(rounds, true)
	local met = objectives.evaluateAttempt({ outcome = "victory", rounds = rounds, towerAttemptStars = stars })
	assert(met.win and met.quick == false and met.survival == true)
end

local order = objectives.DIFFICULTY_ORDER
assert(#order == 3 and order[1] == "normal" and order[2] == "hard" and order[3] == "nightmare")

local world = campaign.Worlds[1]
local progress = campaign.createDefault()
local difficulties = { hard = {}, nightmare = {} }
local function sequence()
	local steps = objectives.difficultySequence(
		campaign.isWorldUnlocked(progress, world.id),
		campaign.isDifficultyOpen(progress, difficulties, world, "hard"),
		campaign.isDifficultyOpen(progress, difficulties, world, "nightmare")
	)
	assert(steps[1].name == "Normal")
	assert(steps[2].name == campaign.ReplayDifficultyNames.hard)
	assert(steps[3].name == campaign.ReplayDifficultyNames.nightmare)
	for index, key in order do
		assert(steps[index].key == key)
	end
	return steps[1].state, steps[2].state, steps[3].state
end

local normal, hard, nightmare = sequence()
assert(normal == "current" and hard == "locked" and nightmare == "locked")
for _, stage in world.stages do
	progress.clearedStages[stage.id] = true
end
normal, hard, nightmare = sequence()
assert(normal == "done" and hard == "current" and nightmare == "locked")
difficulties.hard[world.id] = campaign.ACTS_PER_WORLD - 1
local _, _, beforeFinalHardAct = sequence()
assert(beforeFinalHardAct == "locked")
difficulties.hard[world.id] += 1
normal, hard, nightmare = sequence()
assert(normal == "done" and hard == "done" and nightmare == "current")

local source = fs.readFile("src/StarterPlayer/StarterPlayerScripts/StorylineUI.client.luau")
assert(luau.load(source, { debugName = "StorylineUI" }))

local function has(section: string, fragment: string)
	assert(section:find(fragment, 1, true), `Missing {fragment}`)
end

local retry = assert(source:match("retryButton%.Activated:Connect%(function%(%)%s*(.-)\nend%)"))
has(retry, "busy or pendingTowerRequestId ~= nil")
has(retry, "onChallengeTower(attempt.stage.worldId, attempt.stage.id, attempt.difficulty)")
local challenge = assert(source:match("onChallengeTower = function(.-)\nonChallenge = function"))
has(challenge:gsub("%s+", " "), "if busy or pendingTowerRequestId ~= nil")
has(challenge, "busy = true\n\trender()")
has(source, "retryButton.Interactable = canRetry")
has(source, "local canRetry = not busy and pendingTowerRequestId == nil")
has(source, "towerStarObjectives.Visible = bestStars ~= nil")
has(source, "row.best.Text = `Best {best}/3 stars`")
has(source, "for index, key in CampaignObjectives.DIFFICULTY_ORDER")
has(source, "CampaignObjectives.difficultySequence(")
has(source, "≤{TowerCampaignConfig.QUICK_CLEAR_ROUNDS} rounds")
has(challenge, "pcall(send, Actions.ChallengeTower, world.id, stage.id, pendingTowerRequestId)")
has(challenge, "pcall(send, Actions.ChallengeTowerDifficulty, world.id, stage.id, pendingTowerRequestId, difficulty)")
has(challenge, "waitForTowerResult(stage, difficulty)")
has(challenge, "pendingTowerRequestId = nil")
local editLineup = assert(source:match("editLineupButton%.Activated:Connect%(function%(%)%s*(.-)\nend%)"))
has(editLineup, 'PanelRouter.open("Heroes")')
has(source, 'name = "TowerResultsCard"')
has(source, "resultCard.Visible = showingResult")
local buttons = assert(source:match("local function resultButton(.-)\nretryButton%.Activated"))
has(buttons, "Size = UDim2.new(1 / 3, -16, 0, Viewport.TOUCH_MIN)")
has(buttons, 'resultButton("Retry", 1)')
has(buttons, 'resultButton("Edit Lineup", 2)')
has(buttons, 'resultButton("Continue", 3)')

local function section(first: string, last: string): string
	local start = assert(source:find(first, 1, true))
	local finish = assert(source:find(last, start, true))
	return source:sub(start, finish - 1)
end

local touchMin = 44
local resultCard = {}
local makeLayout = luau.load(
	section("local resultCard = ", 'new("UIListLayout"')
		.. section("local function resultButton", "retryButton.Activated")
		.. section("local function layoutResults", "local function focusTowerProgress")
		.. "return layoutResults, resultCard, resultDetails, { retryButton, editLineupButton, dismissResult }",
	{
		environment = {
			C = {},
			Viewport = { TOUCH_MIN = touchMin },
			UDim2 = roblox.UDim2,
			Enum = roblox.Enum,
			new = function(_, props)
				return props
			end,
			WebtoonPanel = {
				frame = function(_, options)
					resultCard.Position = options.position
					resultCard.Size = options.size
					return resultCard
				end,
				button = function() end,
			},
		},
	}
)
local layout, card, details, controls = makeLayout()
local function rect(props, width, height)
	local pos, size = props.Position, props.Size
	local x, y = pos.X.Scale * width + pos.X.Offset, pos.Y.Scale * height + pos.Y.Offset
	return x, y, x + size.X.Scale * width + size.X.Offset, y + size.Y.Scale * height + size.Y.Offset
end
-- 844x390 landscape has a separate 56px Close band. Include a narrower phone sheet and desktop.
for _, fixture in
	{
		{ room = roblox.Vector2.new(780, 281), phone = true, panelHeight = 640 },
		{ room = roblox.Vector2.new(350, 281), phone = true, panelHeight = 412 },
		{ room = roblox.Vector2.new(1280, 720), phone = false, panelHeight = 640 },
	}
do
	layout(fixture.room, fixture.phone)
	local bodyWidth = math.min(600, fixture.room.X) - 24
	local bodyHeight = fixture.panelHeight - 24
	local left, top, right, bottom = rect(card, bodyWidth, bodyHeight)
	assert(left >= 0 and right <= bodyWidth and top >= 0 and bottom <= bodyHeight)
	if fixture.phone then
		assert(12 + bottom <= fixture.room.Y, "result controls fit in the visible sheet")
	else
		assert(top > 24 + 34, "result card clears the desktop Close button")
	end
	local width, height = right - left, bottom - top
	local _, _, _, detailsBottom = rect(details, width, height)
	local previousRight = 0
	for _, button in controls do
		local x1, y1, x2, y2 = rect(button, width, height)
		assert(y2 - y1 >= touchMin and x2 - x1 >= touchMin)
		assert(x1 > previousRight and y1 > detailsBottom and x2 <= width and y2 <= height)
		previousRight = x2
	end
end

for _, scenario in { "busy", "pending", "locked", "send error", "no result", "finished" } do
	local requests, waits, notices = 0, 0, 0
	local stage = world.stages[1]
	local outcome = { outcome = "defeat" }
	local attempt = luau.load([[
			local busy, pendingTowerRequestId = initialBusy, initialPending
			local towerResult, latestResult, fightStarted
			local lastTowerRequestId = 0
			local onChallengeTower
		]] .. section("onChallengeTower = function", "onChallenge = function") .. [[
				onChallengeTower(worldId, stageId, "hard")
				return busy, pendingTowerRequestId, towerResult
			]], {
		environment = {
			initialBusy = scenario == "busy",
			initialPending = if scenario == "pending" then 9 else nil,
			worldId = world.id,
			stageId = stage.id,
			snapshot = {
				towerCampaign = if scenario == "locked" then campaign.createDefault() else progress,
				towerCampaignDifficulties = difficulties,
				towerSupportsRequestId = true,
			},
			TowerCampaignConfig = campaign,
			StorylineRemotes = { MAX_TOWER_REQUEST_ID = 100 },
			Actions = { ChallengeTowerDifficulty = "difficulty" },
			send = function(action, sentWorld, sentStage, requestId, difficulty)
				requests += 1
				assert(action == "difficulty" and sentWorld == world.id and sentStage == stage.id)
				assert(requestId == 1 and difficulty == "hard")
				if scenario == "send error" then
					error("send failed")
				end
			end,
			waitForTowerResult = function(sentStage, difficulty)
				waits += 1
				assert(sentStage == stage and difficulty == "hard")
				return if scenario == "finished" then outcome else nil
			end,
			showNotice = function()
				notices += 1
			end,
			PanelRouter = {
				close = function() end,
				current = function()
					return "Storyline"
				end,
				NONE = "",
			},
			task = { wait = function() end },
			render = function() end,
			isOpen = true,
			panel = {
				FindFirstAncestorWhichIsA = function()
					return nil
				end,
			},
			resultDetails = {},
			Vector2 = roblox.Vector2,
		},
	})
	local busy, pending, result = attempt()
	local sent = scenario == "send error" or scenario == "no result" or scenario == "finished"
	assert(requests == (if sent then 1 else 0))
	assert(waits == (if scenario == "no result" or scenario == "finished" then 1 else 0))
	assert(notices == (if scenario == "send error" or scenario == "no result" then 1 else 0))
	assert(busy == (scenario == "busy"))
	assert(pending == (if scenario == "pending" then 9 else nil))
	if scenario == "finished" then
		assert(result.result == outcome and result.stage == stage and result.difficulty == "hard")
	else
		assert(result == nil)
	end
end

-- Check template copy separately from the expressions that supply its values.
local function checkCopy(literal: string)
	local lower = literal:lower()
	for _, banned in { "murim", "edict", "spoils", "squad level", "coins", "gold" } do
		assert(not lower:find(banned, 1, true), literal)
	end
	lower = lower:gsub("summon tickets?", "")
	assert(not lower:find("%f[%a]tickets?%f[%A]"), literal)
end

local copy = source:gsub("%-%-[^\n]*", "")
local nightmareStatus = ')} {if difficulty == "nightmare" then "Coins" else "Won"}'
local exceptionStart, exceptionEnd = copy:find(nightmareStatus, 1, true)
assert(exceptionStart and exceptionEnd)
copy = copy:sub(1, exceptionStart - 1) .. ")} Won" .. copy:sub(exceptionEnd + 1)
for template in copy:gmatch("`([^`]*)`") do
	checkCopy(template:gsub("%b{}", ""))
end
for literal in copy:gmatch('"([^"\n]*)"') do
	checkCopy(literal)
end
for literal in copy:gmatch("'([^'\n]*)'") do
	checkCopy(literal)
end
for _, point in utf8.codes(source) do
	assert(
		not (
				point >= 0x3040 and point <= 0x30FF
				or point >= 0x3400 and point <= 0x9FFF
				or point >= 0xAC00 and point <= 0xD7AF
				or point >= 0xF900 and point <= 0xFAFF
				or point >= 0x20000 and point <= 0x323AF
			),
		"Unexpected CJK characters"
	)
end

print("Campaign objectives, replay actions, difficulty unlocks, and Storyline UI wiring verified")
