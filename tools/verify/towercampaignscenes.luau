--!strict

-- Run with: lune run tools/verify/towercampaignscenes.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local SHARED = "src/ReplicatedStorage/Shared"
local CLIENT = "src/StarterPlayer/StarterPlayerScripts"
local checks = 0

local function check(condition: boolean, context: string)
	checks += 1
	assert(condition, context)
end

local function loadModule(path: string, environment: { [string]: any }): any
	return luau.load(fs.readFile(path), { debugName = path, environment = environment })()
end

local function passthrough(value: any): any
	return value
end

local campaign = loadModule(`{SHARED}/TowerCampaignConfig.luau`, {
	script = { Parent = { Parent = { BattleConfig = {
		unitPower = function()
			return 100
		end,
	} } } },
	require = passthrough,
	Color3 = roblox.Color3,
})

-- Run the presentation against deterministic fake buttons and a clock so it can also verify cleanup.
local active = false
local elapsed = 0
local report: { [string]: any } = {}
local buttons: { [string]: any } = {}
local visiblePanels: { [string]: string } = {}
local onWait: () -> () = function() end
local function signal(onDisconnect: (() -> ())?): any
	local entry: any = {}
	function entry:Connect(callback: (...any) -> ())
		self.fire = callback
		return {
			Disconnect = function()
				self.fire = nil
				if onDisconnect then
					onDisconnect()
				end
			end,
		}
	end
	return entry
end

local input = signal(function()
	report.inputDisconnected = true
end)
local function newInstance(className: string): any
	local instance: any = { Activated = signal(nil) }
	if className == "ScreenGui" then
		report.gui = instance
		active = true
	end
	function instance:Destroy()
		self.Parent = nil
		if className == "ScreenGui" then
			active = false
		end
	end
	return instance
end

local function makePanel(_: any, options: any): any
	visiblePanels[options.name] = options.body or options.text
	return { root = newInstance("Frame") }
end

local services: { [string]: any } = {
	GuiService = {},
	UserInputService = { InputBegan = input, GamepadEnabled = true },
	ReplicatedStorage = {
		Shared = {
			StorylineRemotes = {},
			TowerCampaignConfig = campaign,
			WebtoonPanel = {
				caption = makePanel,
				dialogue = makePanel,
				button = function(button: any, options: any)
					button.Text = options.text
					buttons[button.Name] = button
				end,
				reveal = function(_: any) end,
			},
		},
	},
}

local scenes = loadModule(`{CLIENT}/TowerCampaignScenes.luau`, {
	game = {
		GetService = function(_, name: string)
			return services[name]
		end,
	},
	require = passthrough,
	Color3 = roblox.Color3,
	Enum = roblox.Enum,
	Instance = { new = newInstance },
	UDim = roblox.UDim,
	UDim2 = roblox.UDim2,
	Vector2 = roblox.Vector2,
	os = {
		clock = function()
			return elapsed
		end,
	},
	task = {
		wait = function()
			elapsed += 1
			onWait()
		end,
	},
	warn = function(message: string)
		report.warning = message
	end,
})

local function resultFor(stage: any): { [string]: any }
	return {
		stage = stage.globalOrder,
		hard = false,
		campaign = "tower",
		worldId = stage.worldId,
		stageId = stage.id,
		outcome = "victory",
		firstClear = true,
		rounds = 8,
	}
end

local seenOpenings: { [string]: boolean } = {}
local seenClosings: { [string]: boolean } = {}
for _, stage in campaign.Stages do
	local opening = scenes.getOpening(stage)
	check(#opening == (if stage.isWorldBoss then 2 else 1), `{stage.id} opening panel count`)
	check(opening[1].kind == "caption" and opening[1].title == stage.name, `{stage.id} opening caption title`)
	check(#opening[1].text > 12 and not seenOpenings[opening[1].text], `{stage.id} unique opening caption`)
	seenOpenings[opening[1].text] = true
	local result = resultFor(stage)
	local victory = scenes.getVictory(stage, result)
	check(#victory == (if stage.isWorldBoss then 1 else 0), `{stage.id} victory panel count`)
	if stage.isWorldBoss then
		check(
			opening[2].kind == "entrance"
				and opening[2].name == stage.boss.name
				and opening[2].title == stage.boss.title,
			`{stage.id} shows its Act 6 boss and title`
		)
		local line = victory[1]
		check(line.kind == "dialogue" and #line.speaker > 0 and #line.text > 12, `{stage.id} closing dialogue`)
		check(not seenClosings[line.text], `{stage.id} unique closing dialogue`)
		seenClosings[line.text] = true
		for field, badValue in
			{
				campaign = "legacy",
				stage = 0,
				stageId = "different_act",
				worldId = "different_world",
				hard = true,
				outcome = "defeat",
				firstClear = false,
			}
		do
			local invalid = table.clone(result)
			invalid[field] = badValue
			check(#scenes.getVictory(stage, invalid) == 0, `{stage.id} rejects invalid result field {field}`)
		end
		result.outcome = "timeout"
		check(#scenes.getVictory(stage, result) == 0, `{stage.id} timeout has no victory panel`)
	end
end
check(#campaign.Stages == 42 and #campaign.Worlds == 7, "verifier exercised all 42 acts and 7 worlds")

local world = campaign.Worlds[1]
local finale = world.stages[6]
local opening = scenes.getOpening(finale)

local function playAndCheck(panels: any, step: () -> (), context: string)
	buttons = {}
	visiblePanels = {}
	report = {}
	elapsed = 0
	onWait = step
	scenes.play({}, panels, world.accent, "Finish")
	check(not active and report.gui.Parent == nil, `{context}: scene releases its overlay`)
	check(report.inputDisconnected == true, `{context}: scene disconnects shortcut input`)
	check(report.warning == nil, `{context}: scene did not fail from an internal error`)
end

playAndCheck(opening, function()
	check(services.GuiService.SelectedObject == buttons.Advance, "gamepad focuses the advance control")
	if elapsed == 1 then
		check(visiblePanels.OpeningCaption ~= nil and buttons.Advance.Text == "Next panel", "opening is first")
	else
		check(visiblePanels.BossEntrance ~= nil and buttons.Advance.Text == "Finish", "entrance follows the opening")
	end
	buttons.Advance.Activated.fire()
end, "advance")
check(elapsed == 2, "both panels were actionable")

playAndCheck(opening, function()
	buttons.Skip.Activated.fire()
end, "skip button")
check(elapsed == 1 and not visiblePanels.BossEntrance, "skip dismisses the whole scene")

playAndCheck(scenes.getVictory(finale, resultFor(finale)), function()
	check(visiblePanels.VictoryDialogue ~= nil, "post-boss scene renders with WebtoonPanel.dialogue")
	input.fire({ KeyCode = roblox.Enum.KeyCode.ButtonB }, false)
end, "gamepad dismiss")
check(elapsed == 1, "dismiss does not wait for timeout")

playAndCheck(opening, function()
	report.gui:Destroy()
end, "external removal")
check(elapsed == 1, "external removal does not wait for timeout")

playAndCheck(opening, function() end, "timeout")
check(elapsed == 24, "the overlay cannot indefinitely block the challenge")

-- Replay display reads the synced best separately from the result of the matching attempt.
local ui = fs.readFile(`{CLIENT}/StorylineUI.client.luau`)
local function section(start: string, finish: string): string
	local from = assert(string.find(ui, start, 1, true))
	local to = assert(string.find(ui, finish, from, true))
	return string.sub(ui, from, to - 1)
end

local formatNotice = luau.load(
	section("local function towerVictoryNotice", "onChallengeTower = function") .. "return towerVictoryNotice",
	{ debugName = "Tower replay notice" }
)()
check(formatNotice({}, "Victory!") == "Victory!", "an older result keeps its notice")
check(
	formatNotice({ towerAttemptStars = 2 }, "Replay!") == "2/3 stars · Replay!",
	"notice shows the server attempt score"
)
check(
	formatNotice({ towerAttemptStars = 3 }, "Lookism is open.") == "3/3 stars · Lookism is open.",
	"a first boss clear shows both the attempt score and the world unlock"
)

local receive, currentResult = luau.load([[
		local latestResult = nil
		local pendingTowerRequestId = 2
		local resultRemote = { OnClientEvent = { Connect = function(self, callback)
			self.handler = callback
		end } }
	]] .. section("resultRemote.OnClientEvent:Connect", "BattleRemotes.get(BattleRemotes.BattleStart)") .. [[
		return function(requestId, payload)
			pendingTowerRequestId = requestId
			resultRemote.OnClientEvent.handler(payload)
		end, function()
			return latestResult
		end
	]], { debugName = "Tower result correlation" })()
local staleAttempt = resultFor(finale)
staleAttempt.towerRequestId = 1
staleAttempt.towerAttemptStars = 3
local retry = resultFor(finale)
retry.towerRequestId = 2
retry.towerAttemptStars = 1
receive(2, staleAttempt)
check(currentResult() == nil, "a delayed same-act result cannot satisfy a retry")
receive(2, resultFor(finale))
check(currentResult() == nil, "a correlated retry ignores a result with no request ID")
receive(2, retry)
check(currentResult() == retry, "a retry receives its own attempt score")
receive(2, staleAttempt)
check(currentResult() == retry, "a stale result cannot overwrite a matched retry")
local oldResult = resultFor(finale)
receive(nil, oldResult)
check(currentResult() == oldResult, "old-server results still reach the stage matcher")

local renderTower = section("local function renderTower", "render = function()")
local actCard = section("local card = WebtoonPanel.frame(towerList", "towerRows[stage.id] = {")
local width = 390
for _, phone in { true, false } do
	local new = function(_: string, props: any): any
		props.Activated = { Connect = function() end }
		return props
	end
	local style: any = setmetatable({}, {
		__index = function()
			return true
		end,
	})
	local card, challenge, best = luau.load(actCard .. "return card, button, best", {
		debugName = "Tower replay card",
		environment = {
			UDim2 = roblox.UDim2,
			Vector2 = roblox.Vector2,
			Enum = roblox.Enum,
			new = new,
			text = function(_: any, props: any): any
				return props
			end,
			corner = function() end,
			stroke = function() end,
			WebtoonPanel = {
				frame = function(_: any, props: any): any
					return props
				end,
			},
			WT = { Colors = style, Faces = style, Sizes = style },
			UITheme = {
				webtoonTextOn = function()
					return true
				end,
			},
			stage = campaign.Stages[1],
			world = campaign.Worlds[1],
			TowerCampaignConfig = {
				recommendedPower = function()
					return 100
				end,
			},
			formatNumber = tostring,
			Viewport = {
				isPhone = function()
					return phone
				end,
				TOUCH_MIN = 44,
			},
		},
	})()
	check(best.Name == "BestStars", "the Act card has a dedicated best-score label")
	check(not phone or challenge.Size.Y.Offset >= 44, "phone challenge still has a 44px touch target")
	local objectives = {} :: any
	local rows = {}
	for _, stage in world.stages do
		rows[stage.id] = {
			frame = {},
			button = if stage.actNumber == 1 then challenge else {},
			best = if stage.actNumber == 1 then best else {},
			power = {},
			status = {},
			stage = stage,
		}
	end
	local render = luau.load(renderTower .. "return renderTower", {
		debugName = "Tower replay visibility",
		environment = {
			UDim2 = roblox.UDim2,
			UITheme = { Webtoon = { Colors = style } },
			TowerCampaignConfig = campaign,
			towerStarObjectives = objectives,
			selectedWorld = 1,
			sealGlyph = {},
			actTitle = {},
			progressLabel = {},
			worldHeader = { text = {}, accent = {} },
			worldTabs = {},
			towerRows = rows,
			formatNumber = tostring,
			towerRewardText = function()
				return "Rewards"
			end,
		},
	})()
	local historicalClear = campaign.sanitize({ clearedStages = { world_boxer_1 = true } })
	local snapshot = { towerCampaign = historicalClear, teamPower = 100 }
	render(snapshot)
	check(not objectives.Visible and not best.Visible, "old sync hides star objectives and labels")
	check(challenge.Position.Y.Scale == 0.5, "old sync centers the replay button")
	snapshot.towerCampaignBestStars = {}
	render(snapshot)
	check(objectives.Visible and best.Visible and best.Text == "Best 1/3 stars", "empty score map shows historic clear")
	local nextAct = rows[world.stages[2].id]
	check(nextAct.best.Visible and nextAct.best.Text == "Best 0/3 stars", "unlocked act shows zero stars")
	check(not rows[world.stages[3].id].best.Visible, "locked act hides best stars")
	snapshot.towerCampaignBestStars.world_boxer_1 = 3
	render(snapshot)
	check(best.Text == "Best 3/3 stars", "Act cards show what the server syncs")
	local bottom = challenge.Position.Y.Offset + challenge.Size.Y.Offset * (1 - challenge.AnchorPoint.Y)
	check(bottom < best.Position.Y.Offset, "best score sits below the challenge touch target")
	check(best.Position.Y.Offset + best.Size.Y.Offset <= card.size.Y.Offset, "best score stays inside the Act card")
	local left = width * best.Position.X.Scale + best.Position.X.Offset
	check(left >= 0 and left + best.Size.X.Offset <= width, "best score stays inside the Act card width")
end

print(`towercampaignscenes: {checks} checks across the 42 openings, 7 entrances, 7 endings, and player controls`)
print("towercampaignscenes: OK")
