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
local instances: { any } = {}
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
	table.insert(instances, instance)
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
	if options.speaker then
		report.speaker = options.speaker
	end
	return { root = newInstance("Frame") }
end

local services: { [string]: any } = {
	GuiService = {},
	UserInputService = { InputBegan = input, GamepadEnabled = true },
	ReplicatedStorage = {
		HeroSpriteAssets = {
			GetExactSprite = function(speaker)
				return if speaker == "Yu" then "rbxassetid://1" else nil
			end,
		},
		Shared = {
			CharacterDialogue = {
				style = function(card)
					card.isCharacterCard = true
				end,
			},
			StorylineRemotes = {},
			TowerCampaignConfig = campaign,
			UITheme = {
				Webtoon = {
					Colors = {
						Page = roblox.Color3.fromRGB(14, 15, 20),
						TextLight = roblox.Color3.fromRGB(248, 250, 255),
						TextLightMuted = roblox.Color3.fromRGB(186, 194, 212),
					},
					Faces = { Caption = "Caption", Heading = "Heading", Dialogue = "Dialogue" },
					TextSize = { Tag = 15, Impact = 32, Dialogue = 17 },
				},
			},
			WebtoonPanel = {
				caption = makePanel,
				dialogue = makePanel,
				frame = function(parent: any, options: any)
					local frame = newInstance("Frame")
					frame.Name = options.name
					frame.Parent = parent
					return frame
				end,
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
local seenDialogue: { [string]: boolean } = {}
local seenClosings: { [string]: boolean } = {}
local seenMotifs: { [string]: boolean } = {}
local seenSplashLines: { [string]: boolean } = {}
for _, stage in campaign.Stages do
	local opening = scenes.getOpening(stage)
	local isFirstBoxerAct = stage.id == "world_boxer_1"
	local isFirstLookismAct = stage.id == "world_lookism_1"
	local isFirstUnordinaryAct = stage.id == "world_unordinary_1"
	local isFirstEleceedAct = stage.id == "world_eleceed_1"
	local isFirstTbateAct = stage.id == "world_tbate_1"
	local isFirstOrvAct = stage.id == "world_orv_1"
	local isFirstSoloLevelingAct = stage.id == "world_sololeveling_1"
	local hasBriefing = isFirstBoxerAct
		or isFirstLookismAct
		or isFirstUnordinaryAct
		or isFirstEleceedAct
		or isFirstTbateAct
		or isFirstOrvAct
		or isFirstSoloLevelingAct
	local expectedOpeningPanels = if stage.isWorldBoss then 4 elseif hasBriefing then 2 else 1
	check(#opening == expectedOpeningPanels, `{stage.id} opening panel count`)
	check(opening[1].kind == "caption" and opening[1].title == stage.name, `{stage.id} opening caption title`)
	check(#opening[1].text > 12 and not seenOpenings[opening[1].text], `{stage.id} unique opening caption`)
	seenOpenings[opening[1].text] = true
	if isFirstBoxerAct then
		local cue = opening[2]
		check(cue.kind == "dialogue" and cue.speaker == "Ringside Coach", "Boxer Act 1 adds a ringside cue")
		for _, phrase in { "Body Hook", "stun during the windup", "weakens the punch", "Heart Strike" } do
			check(string.find(cue.text, phrase, 1, true) ~= nil, "Boxer cue explains " .. phrase)
		end
	elseif isFirstLookismAct then
		local cue = opening[2]
		check(cue.kind == "caption" and cue.title == "Crew Tag-In", "Lookism Act 1 has a rule briefing")
		for _, phrase in
			{
				"When the boss falls",
				"surviving escorts deal 15% more damage in the next round",
				"Clear escorts first or shield your squad for that round",
			}
		do
			check(string.find(cue.text, phrase, 1, true) ~= nil, "Lookism briefing explains " .. phrase)
		end
	elseif isFirstUnordinaryAct then
		local cue = opening[2]
		check(cue.kind == "caption" and cue.title == "Ability Surge", "Hallway Ambush has a rule briefing")
		for _, phrase in
			{
				"survives the hit that first drops him to 75% health or less",
				"gains up to 25 Energy",
				"Land a stun during his windup to weaken the strike",
			}
		do
			check(string.find(cue.text, phrase, 1, true) ~= nil, "Ability Surge briefing explains " .. phrase)
		end
	elseif isFirstEleceedAct then
		local cue = opening[2]
		check(cue.kind == "caption" and cue.title == "Lightning Step", "Alleyway Awakening has a rule briefing")
		for _, phrase in
			{
				"+20 Speed when turn order is set in rounds 1 and 3",
				"A fast ally can still act ahead of him",
				"A durable frontline helps absorb early basic attacks",
			}
		do
			check(string.find(cue.text, phrase, 1, true) ~= nil, "Lightning Step briefing explains " .. phrase)
		end
	elseif isFirstTbateAct then
		local cue = opening[2]
		check(cue.kind == "caption" and cue.title == "Aether Lattice", "TBATE Act 1 has a rule briefing")
		for _, phrase in
			{ "rounds 2 and 4", "first direct hit on the boss", "15% less damage", "resets at the start of each" }
		do
			check(string.find(cue.text, phrase, 1, true) ~= nil, "Aether Lattice briefing explains " .. phrase)
		end
	elseif isFirstOrvAct then
		local cue = opening[2]
		check(cue.kind == "caption" and cue.title == "Scenario Directive", "ORV Act 1 has a rule briefing")
		for _, phrase in { "round 1", "basic attacks", "lowest current HP", "shielded or healed" } do
			check(string.find(cue.text, phrase, 1, true) ~= nil, "Scenario Directive briefing explains " .. phrase)
		end
	elseif isFirstSoloLevelingAct then
		local cue = opening[2]
		check(cue.kind == "caption" and cue.title == "Shadow Wave", "Solo Leveling Act 1 has a rule briefing")
		for _, phrase in
			{
				"Act 6",
				"rounds 3 and 6",
				"living escorts deal 10% more direct attack damage",
				"while Jinwoo stands",
				"Clear the escorts early or protect your front line",
			}
		do
			check(string.find(cue.text, phrase, 1, true) ~= nil, "Shadow Wave briefing explains " .. phrase)
		end
	elseif stage.id == "world_eleceed_6" then
		check(
			string.find(opening[1].text, "A fast ally can act ahead of Kayden in rounds 1 and 3.", 1, true) ~= nil,
			"Eleceed Act 6 reinforces Lightning Step without adding an entrance step"
		)
	elseif stage.id == "world_unordinary_6" then
		check(
			string.find(opening[1].text, "Stun John during his windup to weaken Amped Quartet.", 1, true) ~= nil,
			"unOrdinary Act 6 reinforces the windup response without adding an entrance step"
		)
	elseif stage.id == "world_lookism_6" then
		check(
			string.find(opening[1].text, "Crew Tag-In: Clear Gun's escorts before he falls.", 1, true) ~= nil,
			"Lookism Act 6 reminds players without adding an entrance step"
		)
	end
	local result = resultFor(stage)
	local victory = scenes.getVictory(stage, result)
	check(#victory == (if stage.isWorldBoss then 1 else 0), `{stage.id} victory panel count`)
	if stage.isWorldBoss then
		local warning, reply = opening[2], opening[3]
		check(
			warning.kind == "dialogue" and warning.speaker == victory[1].speaker and warning.speaker ~= stage.boss.name,
			`{stage.id} scene contact opens the exchange`
		)
		check(reply.kind == "dialogue" and reply.speaker == stage.boss.name, `{stage.id} boss answers by name`)
		for _, line in { warning.text, reply.text } do
			check(#line > 12 and not seenDialogue[line], `{stage.id} has original dialogue`)
			seenDialogue[line] = true
		end
		check(
			opening[4].kind == "entrance"
				and opening[4].name == stage.boss.name
				and opening[4].title == stage.boss.title,
			`{stage.id} shows its Act 6 boss and title`
		)
		local splash = opening[4].splash
		check(not seenMotifs[splash.motif], `{stage.id} has a distinct illustration`)
		check(#splash.line > 12 and not seenSplashLines[splash.line], `{stage.id} has its own entrance line`)
		seenMotifs[splash.motif] = true
		seenSplashLines[splash.line] = true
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

local function playAndCheck(panels: any, step: () -> (), context: string, accent: roblox.Color3?)
	buttons = {}
	visiblePanels = {}
	instances = {}
	report = {}
	elapsed = 0
	onWait = step
	scenes.play({}, panels, accent or world.accent, "Finish")
	check(not active and report.gui.Parent == nil, `{context}: scene releases its overlay`)
	check(report.inputDisconnected == true, `{context}: scene disconnects shortcut input`)
	check(report.warning == nil, `{context}: scene did not fail from an internal error`)
end

local function findInstance(name: string): any
	for index = #instances, 1, -1 do
		local instance = instances[index]
		if instance.Name == name then
			return instance
		end
	end
	return nil
end

local lookism = campaign.Worlds[2]
local lookismOpening = scenes.getOpening(lookism.stages[1])
playAndCheck(lookismOpening, function()
	local panel = lookismOpening[elapsed]
	check(visiblePanels.OpeningCaption == panel.text, "Lookism story and briefing appear in order")
	check(buttons.Advance.Text == (if elapsed == 1 then "Next panel" else "Finish"), "Lookism briefing is actionable")
	buttons.Advance.Activated.fire()
end, "Lookism Act 1 briefing", lookism.accent)
check(elapsed == 2, "Lookism briefing adds one tap")

local unordinary = campaign.Worlds[3]
local hallway = scenes.getOpening(unordinary.stages[1])
playAndCheck(hallway, function()
	check(visiblePanels.OpeningCaption == hallway[elapsed].text, "Hallway Ambush renders the story before the briefing")
	check(
		buttons.Advance.Text == (if elapsed == 1 then "Next panel" else "Finish"),
		"Ability Surge briefing is actionable"
	)
	buttons.Advance.Activated.fire()
end, "Hallway Ambush briefing", unordinary.accent)
check(elapsed == 2, "Ability Surge briefing adds one tap")

local eleceed = campaign.Worlds[4]
local alleyway = scenes.getOpening(eleceed.stages[1])
playAndCheck(alleyway, function()
	check(
		visiblePanels.OpeningCaption == alleyway[elapsed].text,
		"Alleyway Awakening renders the story before the briefing"
	)
	check(
		buttons.Advance.Text == (if elapsed == 1 then "Next panel" else "Finish"),
		"Lightning Step briefing is actionable"
	)
	buttons.Advance.Activated.fire()
end, "Alleyway Awakening briefing", eleceed.accent)
check(elapsed == 2, "Lightning Step briefing adds one tap")

for _, campaignWorld in campaign.Worlds do
	local stage = campaignWorld.stages[6]
	local panels = scenes.getOpening(stage)
	local splash = panels[4].splash
	playAndCheck(panels, function()
		check(services.GuiService.SelectedObject == buttons.Advance, "gamepad focuses the advance control")
		if elapsed == 1 then
			check(visiblePanels.OpeningCaption ~= nil and buttons.Advance.Text == "Next panel", "opening is first")
			check(findInstance("BossEntrance") == nil, "the splash is built only when shown")
		elseif elapsed <= 3 then
			check(findInstance("Body").Text == panels[elapsed].text, "the dialogue body is shown in order")
			check(findInstance("Speaker").Text == panels[elapsed].speaker, "the speaker label matches the dialogue")
			check(findInstance("Panel").isCharacterCard, "the approved character card is used")
			if panels[elapsed].speaker == "Yu" then
				check(
					findInstance("SpeakerPortrait").Image == "rbxassetid://1",
					"the matching uploaded portrait is used"
				)
			end
			check(buttons.Advance.Text == "Next panel", "dialogue advances without starting the fight")
		else
			local entrance = findInstance("BossEntrance")
			local art = findInstance(splash.motif)
			check(entrance ~= nil and buttons.Advance.Text == "Finish", "entrance follows the dialogue")
			check(art ~= nil and art.Parent == entrance and art.Size.Y.Offset == 88, "splash has a bounded art region")
			check(findInstance("BossName").Text == stage.boss.name, "rendered splash uses the authored boss name")
			check(findInstance("BossTitle").Text == stage.boss.title, "rendered splash uses the authored boss title")
			check(findInstance("SceneLine").Text == splash.line, "rendered splash includes the world's entrance line")
		end
		buttons.Advance.Activated.fire()
	end, stage.id, campaignWorld.accent)
	check(elapsed == 4, "all four panels were actionable")
end

playAndCheck(opening, function()
	buttons.Skip.Activated.fire()
end, "skip button")
check(elapsed == 1 and not findInstance("BossEntrance"), "skip dismisses the whole scene")

playAndCheck(opening, function()
	if elapsed < 4 then
		buttons.Advance.Activated.fire()
	else
		input.fire({ KeyCode = roblox.Enum.KeyCode.Escape }, false)
	end
end, "dismiss from splash")
check(elapsed == 4, "escape dismisses the splash without waiting")

playAndCheck(scenes.getVictory(finale, resultFor(finale)), function()
	check(
		findInstance("StoryDialogue") ~= nil and findInstance("Panel").isCharacterCard,
		"post-boss scene uses the layered dialogue card"
	)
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

local challengeTower = section("onChallengeTower = function", "onChallenge = function")
local clears = {}
for _, stage in world.stages do
	if stage.id ~= finale.id then
		clears[stage.id] = true
	end
end
for _, replay in { false, true } do
	local events: { string } = {}
	clears[finale.id] = replay
	local challenge = luau.load(challengeTower .. "return onChallengeTower", {
		debugName = "Act 6 challenge opening",
		environment = {
			snapshot = {
				towerCampaign = campaign.sanitize({ clearedStages = clears }),
				towerSupportsRequestId = true,
			},
			lastTowerRequestId = 0,
			StorylineRemotes = { MAX_TOWER_REQUEST_ID = 100 },
			TowerCampaignConfig = campaign,
			TowerCampaignScenes = {
				getOpening = scenes.getOpening,
				play = function(_: any, panels: any, accent: any, finishText: string)
					check(
						panels[2].kind == "dialogue" and panels[3].kind == "dialogue",
						"first Act 6 has a conversation"
					)
					check(panels[4].kind == "entrance", "first Act 6 challenge receives the splash")
					check(accent == world.accent and finishText == "Start fight", "challenge uses the current world")
					table.insert(events, "opening")
				end,
			},
			PanelRouter = {
				NONE = "none",
				close = function() end,
				current = function()
					return "none"
				end,
				open = function() end,
			},
			task = { wait = function() end },
			Actions = { ChallengeTower = "challenge" },
			send = function(action: string, worldId: string, stageId: string, requestId: number)
				check(action == "challenge" and worldId == world.id and stageId == finale.id, "challenge sends Act 6")
				check(requestId == 1, "challenge carries the correlated request ID")
				table.insert(events, "request")
			end,
			waitForTowerResult = function()
				return nil
			end,
			render = function() end,
			showNotice = function() end,
		},
	})()
	challenge(world.id, finale.id)
	local expected = if replay then "request" else "opening,request"
	check(table.concat(events, ",") == expected, "first clear waits for the opening while a replay sends directly")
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
	check(
		challenge.Position.Y.Scale == 0 and challenge.Position.Y.Offset == card.size.Y.Offset / 2,
		"old sync centers the replay button in the controls area above the rule preview"
	)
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
