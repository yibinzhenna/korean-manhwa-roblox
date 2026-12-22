-- Run with: lune run tools/verify/rostertowerhub.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local source = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")

local start = assert(string.find(source, "local function route(", 1, true))
local finish = assert(string.find(source, "local agendaDot", start, true))
local children = {}
local function register(parent, control)
	children[control.Name or control.name] = control
	control.Parent = parent
	return control
end

local hub = { Name = "Scroll" }
local opened = {}
local attributes = {}
local campaignIntent = "StorylineCampaignIntent"
local playerGui = {
	SetAttribute = function(_, name, value)
		attributes[name] = value
	end,
	GetAttribute = function(_, name)
		return attributes[name]
	end,
}
local firstFightIntent = "boxer_first_fight"
local openStoryline
local colors = { muted = "muted" }
luau.load(string.sub(source, start, finish - 1), {
	debugName = "Tower hub actions",
	environment = {
		hub = hub,
		GUTTER = 12,
		SURFACE = "slate",
		BORDER = "border",
		ICE = "ice",
		DIM = colors.muted,
		Faces = { Heading = "heading" },
		Viewport = { GAP_MIN = 8 },
		UDim2 = roblox.UDim2,
		TowerCampaignConfig = { WORLD_COUNT = 7 },
		PANEL_NAME = "Tower",
		STORYLINE_CAMPAIGN_INTENT = campaignIntent,
		playerGui = playerGui,
		AgendaConfig = { PANEL_NAME = "Agenda" },
		page = function(name, title, _, contentHeight)
			assert(name == "Hub" and title == "Tower Hub")
			hub.CanvasHeight = contentHeight
			return {}, {}, hub, {}
		end,
		button = function(parent, name, text, position, size, surface)
			local control = { Name = name, Text = text, Position = position, Size = size, Surface = surface }
			control.Activated = {
				Connect = function(_, callback)
					control.activate = callback
				end,
			}
			return register(parent, control)
		end,
		label = function(parent, text, properties)
			properties.Text = text
			return register(parent, properties)
		end,
		WebtoonPanel = {
			frame = function(parent, properties)
				properties.Position, properties.Size = properties.position, properties.size
				return register(parent, properties)
			end,
		},
		PanelRouter = {
			open = function(routeName)
				table.insert(opened, routeName)
				assert(attributes[campaignIntent] == "tower", "the hub must set the intent before opening Storyline")
				if openStoryline then
					openStoryline(true)
				end
			end,
			opener = function(control, routeName)
				control.activate = function()
					table.insert(opened, routeName)
				end
			end,
		},
	},
})()

local story = children.Storyline
assert(story.Text == "Manhwa Worlds", "the campaign entry should name Manhwa Worlds")
assert(story.Parent == children.Campaign and story.Surface == "system", "the campaign is the primary action")
assert(children.CampaignDescription.Text == "Challenge bosses across 7 worlds.")
assert(children.Campaign.Position.Y.Offset < children.Challenges.Position.Y.Offset)
assert(children.Challenges.Position.Y.Offset < children.Roster.Position.Y.Offset)
assert(children.Roster.Position.Y.Offset < children.SideModes.Position.Y.Offset)
assert(children.WeeklyClimb.Position.Y.Offset == children.Raid.Position.Y.Offset, "weekly and Raid are grouped")

local routes = {
	Storyline = "Storyline",
	WeeklyClimb = "Tower",
	Raid = "Raid",
	SummoningHall = "SummoningHall",
	Heroes = "Heroes",
	Rankings = "Rankings",
	BossRush = "BossRush",
	Duels = "Duels",
	Feats = "Feats",
	Realm = "Realm",
	Alliance = "Alliance",
	SectTrials = "SectTrials",
	Agenda = "Agenda",
}

for name, routeName in routes do
	local control = assert(children[name], "missing hub action " .. name)
	control.activate()
	assert(opened[#opened] == routeName, name .. " must use its original route")
	assert(control.Size.Y.Offset >= 44, name .. " has a short touch target")
	for _, available in { 284, 512 } do
		local parentWidth = if control.Parent == hub then available else available + control.Parent.Size.X.Offset
		local w = control.Size.X.Scale * parentWidth + control.Size.X.Offset
		local x = control.Position.X.Scale * parentWidth + control.Position.X.Offset
		assert(w >= 44 and x >= 0 and x + w <= parentWidth, name .. " does not fit")
	end
	local y = control.Position.Y.Offset
	if control.Parent ~= hub then
		y += control.Parent.Position.Y.Offset
	end
	assert(y + control.Size.Y.Offset <= hub.CanvasHeight, name .. " is outside the scroll canvas")
end

local function storylineFixture()
	local file = fs.readFile("src/StarterPlayer/StarterPlayerScripts/StorylineUI.client.luau")
	local function section(first, last)
		local from = assert(string.find(file, first, 1, true))
		local to = assert(string.find(file, last, from, true))
		return string.sub(file, from, to - 1)
	end
	local sync
	local dispatches = 0
	local actList = { CanvasPosition = roblox.Vector2.new(0, 450) }
	local stages = {}
	for act = 1, 42 do
		stages[act] = { worldOrder = math.ceil(act / 6) }
	end
	local fixture = luau.load([[
			local selectedCampaign, userPickedCampaign = "legacy", false
			local selectedWorld, selectedAct = 1, 1
			local selectedDifficulty
			local needsTowerProgressFocus = true
			local isOpen, snapshot
		]] .. section("local function chooseDefaultCampaign", "-- Layout") .. section(
		"local function focusTowerProgress(",
		"-- Scene flow"
	) .. section("syncRemote.OnClientEvent:Connect", "resultRemote.OnClientEvent:Connect") .. [[
				return {
					open = setOpen,
					mode = function() return selectedCampaign end,
					difficulty = function() return selectedDifficulty or "normal" end,
					world = function() return selectedWorld end,
					pickReplay = function(difficulty, world)
						selectedDifficulty = difficulty
						selectedWorld = world
						needsTowerProgressFocus = false
					end,
					pickLegacy = function()
						selectedCampaign = "legacy"
						userPickedCampaign = true
					end,
				}
			]], {
		debugName = "Storyline campaign intent",
		environment = {
			playerGui = playerGui,
			STORYLINE_CAMPAIGN_INTENT = campaignIntent,
			StorylineRemotes = { BOXER_FIRST_FIGHT_INTENT = firstFightIntent },
			TowerCampaignConfig = {
				Stages = stages,
				TOTAL_ACTS = 42,
				totalCleared = function(progress)
					return progress.fixtureCleared
				end,
			},
			StorylineConfig = {
				STAGE_COUNT = 180,
				getActForStage = function()
					return { number = 1 }
				end,
			},
			render = function() end,
			rescale = function() end,
			towerList = actList,
			Vector2 = roblox.Vector2,
			Actions = { Sync = "Sync" },
			send = function(action)
				assert(action == "Sync")
				dispatches += 1
			end,
			shade = {},
			panel = {},
			TweenService = {
				Create = function()
					return { Play = function() end }
				end,
			},
			syncRemote = { OnClientEvent = {
				Connect = function(_, callback)
					sync = callback
				end,
			} },
		},
	})()
	fixture.sync = function(cleared: number?)
		sync({
			highestStage = 15,
			towerCampaign = { fixtureCleared = cleared or 0 },
			towerCampaignDifficultyStars = { hard = {}, nightmare = {} },
		})
	end
	fixture.scroll = function()
		return actList.CanvasPosition
	end
	fixture.dispatches = function()
		return dispatches
	end
	return fixture
end

local returning = storylineFixture()
attributes[campaignIntent] = nil
returning.sync(6)
returning.open(true)
returning.pickLegacy()
returning.pickReplay("nightmare", 1)
returning.open(false)
openStoryline = returning.open
story.activate()
assert(returning.mode() == "tower", "the Tower Hub overrides a returning player's last Legacy tab")
assert(returning.difficulty() == "normal" and returning.world() == 2, "progress opens the next Normal world")
assert(attributes[campaignIntent] == nil, "the intent must be consumed once")
returning.sync(6)
assert(returning.mode() == "tower", "a later sync must not restore the Legacy default")
returning.pickLegacy()
returning.open(false)
returning.open(true)
assert(returning.mode() == "legacy", "an unrelated Storyline entry respects the remembered tab")
returning.open(false)
story.activate()
assert(returning.mode() == "tower", "the Tower Hub selects Manhwa Worlds again")
assert(returning.dispatches() == 4, "Storyline still requests only a sync on each open")

local beforeSync = storylineFixture()
openStoryline = beforeSync.open
story.activate()
beforeSync.sync(12)
assert(beforeSync.mode() == "tower", "the campaign intent works before the first snapshot")
assert(beforeSync.difficulty() == "normal" and beforeSync.world() == 3, "late saved progress selects its Normal world")
beforeSync.pickReplay("hard", 1)
beforeSync.open(false)
beforeSync.sync(12)
beforeSync.open(true)
assert(beforeSync.difficulty() == "hard" and beforeSync.world() == 1, "returning from a replay keeps tier and world")
beforeSync.sync(42)
assert(beforeSync.difficulty() == "hard" and beforeSync.world() == 1, "ordinary sync keeps replay selection")
beforeSync.open(false)
story.activate()
assert(
	beforeSync.difficulty() == "normal" and beforeSync.world() == 7,
	"completed progress opens the last Normal world"
)

local recruit = storylineFixture()
recruit.pickReplay("nightmare", 7)
attributes[campaignIntent] = firstFightIntent
recruit.open(true)
assert(recruit.mode() == "tower" and recruit.world() == 1 and recruit.difficulty() == "normal")
assert(recruit.scroll() == roblox.Vector2.zero, "the recruit entry scrolls to Act 1")
assert(attributes[campaignIntent] == nil and recruit.dispatches() == 1, "recruit entry syncs without starting a fight")
recruit.sync(12)
assert(recruit.world() == 1, "a late progress snapshot never redirects the recruit away from the Boxer")
recruit.open(false)
openStoryline = recruit.open
story.activate()
assert(recruit.world() == 3, "regular Tower entry still follows saved progress")

print("rostertowerhub: all 13 routes, touch layout, normal progress, replay selection and Boxer recruit entry OK")
