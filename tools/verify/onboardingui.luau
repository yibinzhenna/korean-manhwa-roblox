--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")

local config = luau.load(fs.readFile("src/ReplicatedStorage/Shared/OnboardingConfig.luau"))()
local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/OnboardingUI.client.luau")
local ordered = { "first_summon", "make_recruit", "open_heroines", "upgrade_hero", "clear_stage_1", "open_story" }
for index, id in ordered do
	assert(config.Steps[index].id == id and #config.Steps[index].hint > 0)
end
assert(#config.Steps == #ordered)
assert(config.acceptsReport(0, "first_summon") and config.acceptsReport(2, "open_heroines"))
assert(config.acceptsReport(5, "open_story") and config.migrate(5, 1, nil) == 5)
assert(not config.acceptsReport(1, "make_recruit"))
assert(not config.acceptsReport(3, "upgrade_hero"))
assert(not config.acceptsReport(4, "clear_stage_1"))
assert(not config.isSatisfied(config.Steps[2], { highestStage = 0, maxHeroLevel = 1, recruited = false }))
assert(config.isSatisfied(config.Steps[2], { highestStage = 0, maxHeroLevel = 1, recruited = true }))
assert(config.migrate(3, 0, nil) == 3 and config.migrate(4, 0, nil) == 4)
assert(config.migrate(7, 1, nil) == config.DONE and config.migrate(999, 0, nil) == config.DONE)
assert(config.migrate(1, 0, config.VERSION) == 1)
assert(config.Steps[5].rewardCoins == 100)
assert(ui:find('Name = "BubbleArrow"', 1, true) and ui:find('find(arena, "Summon")', 1, true))
assert(ui:find('Name = "SkipGuide"', 1, true))
assert(ui:find('target = find(playerGui:FindFirstChild("HeroesLineupUI"), "DetailBack")', 1, true))
assert(ui:find("if focused and not deploy", 1, true) and ui:find("Scroll to Deploy", 1, true))
assert(not ui:find("GuidePanel", 1, true))

-- PhoneSheet hides each original Close and provides the visible SheetClose in the same ScreenGui.
local targetStart = assert(ui:find("local function chooseTarget", 1, true))
local targetEnd = assert(ui:find("local function place", targetStart, true))
local desktopClose = { Visible = true }
local sheetClose = { Visible = false }
local menus = {
	SummoningHallUI = { Close = desktopClose, SheetClose = sheetClose },
	HeroesLineupUI = { Close = desktopClose, SheetClose = sheetClose },
}
local chooseTarget = luau.load(ui:sub(targetStart, targetEnd - 1) .. "return chooseTarget", {
	environment = {
		playerGui = {
			FindFirstChild = function(_, name: string)
				return menus[name]
			end,
		},
		find = function(screen, name: string)
			local control = screen and screen[name]
			return if control and control.Visible then control else nil
		end,
	},
})()
for _, route in { "SummoningHall", "Heroes" } do
	desktopClose.Visible, sheetClose.Visible = true, false
	assert(chooseTarget(config.Steps[5], route) == desktopClose, route .. " uses the desktop close control")
	desktopClose.Visible, sheetClose.Visible = false, true
	assert(chooseTarget(config.Steps[5], route) == sheetClose, route .. " uses the visible handset close control")
end

local pulls = {
	{ heroId = "duplicate", isNew = false },
	{ heroId = "recruit", isNew = true },
	{ heroId = "later", isNew = true },
}
assert(config.getFirstFightRecruit(pulls, 0) == "recruit")
assert(config.getFirstFightRecruit(pulls, 1) == nil)
assert(config.getFirstFightRecruit(pulls, nil) == nil)
assert(config.getFirstFightRecruit(nil, 0) == nil)
assert(config.getFirstFightRecruit({ pulls[1] }, 0) == nil)
assert(config.getFirstFightRecruit({ { heroId = "manual" } }, 0) == nil)

local start = assert(ui:find("dismiss.Activated:Connect", 1, true))
local finish = assert(ui:find("player:GetAttributeChangedSignal(OnboardingConfig.ATTRIBUTE)", start, true))
local activate: () -> () = function() end
local dismiss: () -> () = function() end
local attributes: { [string]: string? } = {}
local opening: { string } = {}
local results = false
local deployed = false
local available = true
local panel = "Battle"
local focus: { string } = {}
local sent: { string } = {}
local storyline = {
	CAMPAIGN_INTENT_ATTRIBUTE = "StorylineCampaignIntent",
	BOXER_FIRST_FIGHT_INTENT = "boxer_first_fight",
	PANEL_NAME = "Storyline",
}
local env: { [string]: any } = {
	OnboardingConfig = config,
	HeroLineupRemotes = { PANEL_NAME = "Heroes" },
	StorylineRemotes = storyline,
	PanelRouter = {
		NONE = "Battle",
		current = function()
			return panel
		end,
		open = function(name: string)
			assert(attributes[storyline.CAMPAIGN_INTENT_ATTRIBUTE] == "boxer_first_fight")
			table.insert(opening, name)
			panel = name
		end,
	},
	HeroRoster = {
		getHero = function(id: string)
			return if id == "recruit" then { id = "recruit" } else nil
		end,
	},
	playerGui = {
		SetAttribute = function(_, name: string, value: string?)
			attributes[name] = value
		end,
		GetAttribute = function(_, name: string)
			return attributes[name]
		end,
	},
	firstFight = {
		Visible = true,
		Activated = {
			Connect = function(_, fn: () -> ())
				activate = fn
			end,
		},
	},
	dismiss = {
		Activated = {
			Connect = function(_, fn: () -> ())
				dismiss = fn
			end,
		},
	},
	remote = {
		FireServer = function(_, action: string)
			table.insert(sent, action)
		end,
	},
	boxerAvailable = function()
		return available
	end,
	recruitmentResultVisible = function()
		return results
	end,
	revealVisible = function()
		return results and panel == "SummoningHall"
	end,
	recruitLineupState = function(heroId: string)
		assert(heroId == "recruit")
		return deployed
	end,
	focusRecruit = function(heroId: string)
		table.insert(focus, heroId)
	end,
	refresh = function() end,
	wake = function() end,
}
local receive, setRecruitCue = luau.load(
	ui:sub(start, finish - 1) .. "\nreturn receiveRecruit, function(active) recruitCue = active end",
	{ environment = env }
)()
local function handoff()
	attributes[config.FIRST_RECRUIT_HERO_INTENT] = "recruit"
	receive()
	assert(attributes[config.FIRST_RECRUIT_HERO_INTENT] == nil, "receipt intent is consumed once")
end

results = true
handoff()
assert(#focus == 0, "fight shortcut waits for result closure even after the Hall closes")
results = false
panel = "SummoningHall"
handoff()
assert(#focus == 0, "fight shortcut waits for the Hall to close")
panel = "Battle"
handoff()
assert(#focus == 1 and focus[1] == "recruit", "closed receipt focuses the newly recruited fighter")
activate()
assert(#focus == 2 and #opening == 0, "the encounter remains unavailable before confirmed deployment")
deployed = true
available = false
activate()
assert(#opening == 0, "Boxer completion invalidates a stale shortcut")
available = true
activate()
assert(#opening == 1 and opening[1] == "Storyline", "explicit opt-in opens the validated campaign route")
activate()
assert(#opening == 1, "the shortcut cannot act from within the campaign panel")
panel = "Rebirth"
activate()
assert(#opening == 1, "the shortcut cannot interrupt unrelated panels")
panel = "Battle"
activate()
assert(#opening == 2, "closing the campaign preview preserves the opt-in")
panel = "Battle"
setRecruitCue(true)
dismiss()
activate()
assert(#opening == 2 and #sent == 0, "closing the contextual cue clears only the recruit shortcut")
setRecruitCue(false)
dismiss()
assert(#sent == 1 and sent[1] == config.Actions.Skip, "the original guide dismissal remains independent")

print("onboarding guide: save progress, Stage 1 reward, receipt closure, deployment, and Boxer opt-in passed")
