--!strict

-- selene: allow(incorrect_standard_library_use)
local fs = require("@lune/fs")
-- selene: allow(incorrect_standard_library_use)
local luau = require("@lune/luau")
-- selene: allow(incorrect_standard_library_use)
local roblox = require("@lune/roblox")

local ROOT = "src/ReplicatedStorage"
local loaded: { [string]: any } = {}

local function node(path: string): any
	return setmetatable({ path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return node((path:gsub("/[^/]+$", "")))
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
				Color3 = roblox.Color3,
				Enum = roblox.Enum,
				Font = roblox.Font,
				require = function(target: any): any
					return load(target.path)
				end,
			},
		})()
	end
	return loaded[path]
end

local feedback = load(`{ROOT}/Shared/AwakeningFeedback`)
local roster = load(`{ROOT}/HeroRoster`)
local detect = feedback.detectNewAwakening
local first, second = "char_0003", "char_0005"
local nextAwakened = { [first] = true, [second] = true }
assert(detect({}, nextAwakened, false, first) == nil, "Login snapshot")
assert(detect(nil, nextAwakened, true, first) == nil, "Unknown baseline")
assert(detect({}, nil, true, first) == nil, "Missing next map")
assert(detect({}, { [first] = false }, true, first) == nil, "No awakening")
assert(detect(nextAwakened, nextAwakened, true, first) == nil, "Repeated snapshot")
assert(detect({ [first] = true }, {}, true, first) == nil, "Removed flag")
assert(detect({ [first] = false }, { [first] = true }, true) == first, "False-to-true transition")
assert(detect({}, { [first] = true }, true) == first, "Absent-to-true transition")
assert(detect({}, nextAwakened, true, second) == second, "Preferred new hero")
assert(detect({}, nextAwakened, true, "unknown") == first, "Deterministic fallback")
assert(detect({ [second] = true }, nextAwakened, true, second) == first, "Already-awakened preferred hero")

local evolved = assert(roster.getAwakening(first), "Expected a real Awakening path").evolved
local banner = assert(feedback.buildBanner(first), "Expected a banner for the real path")
assert(
	banner.heroId == first and banner.name == evolved.name and banner.accent == evolved.visual.aura,
	"Expected the evolved fighter's name and aura"
)
assert(
	banner.tag == `{evolved.stars}★ AWAKENED` and banner.title == "AWAKENED" and banner.cue == "hero_awakening",
	"Unexpected banner copy or audio cue"
)
assert(feedback.buildBanner("unknown") == nil, "An unknown hero must have no banner")
for _, copy in { banner.name, banner.tag, banner.title } do
	for _, codepoint in utf8.codes(copy) do
		assert(
			not (
					(codepoint >= 0x2E80 and codepoint <= 0x9FFF)
					or (codepoint >= 0xF900 and codepoint <= 0xFAFF)
					or (codepoint >= 0x20000 and codepoint <= 0x323AF)
				),
			`Unexpected CJK character in {copy}`
		)
	end
end

local still = feedback.motionSpec(true)
local motion = feedback.motionSpec(false)
assert(not still.animated and still.enterSeconds == 0 and still.exitSeconds == 0, "Reduced motion must be still")
assert(motion.animated and motion.enterSeconds > 0 and motion.enterSeconds <= 0.3, "Keep the entrance brief")
assert(motion.exitSeconds > 0 and motion.exitSeconds <= 0.3, "Keep the exit brief")
assert(
	motion.holdSeconds >= 2.4 and motion.holdSeconds <= 2.8 and still.holdSeconds == motion.holdSeconds,
	"Both motion settings must provide the same reading time"
)

local function includes(source: string, fragment: string)
	assert(source:find(fragment, 1, true), `Missing Awakening feedback contract: {fragment}`)
end

local function between(source: string, opening: string, closing: string): string
	local _, start = source:find(opening, 1, true)
	assert(start, `Missing {opening}`)
	local stop = assert(source:find(closing, start + 1, true), `Missing {closing}`)
	return source:sub(start + 1, stop - 1)
end

local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
assert(luau.load(ui, { debugName = "HeroesLineupUI" }), "HeroesLineupUI must compile")
includes(ui, "require(ReplicatedStorage.Shared.AwakeningFeedback)")
local audioSlice = between(ui, "syncRemote.OnClientEvent:Connect", "\n\t\tif selectedHeroId")
assert(not audioSlice:find("AwakeningFeedback", 1, true), "The headless audio handler must stay self-contained")
includes(audioSlice, 'AudioConfig.cue("hero_awakening")')
local _, awakeningCues = ui:gsub('AudioConfig%.cue%("hero_awakening"%)', "")
assert(awakeningCues == 1, "Expected exactly one literal Awakening cue")
local sync = between(ui, "\n\t\tif selectedHeroId", "actionRemote = HeroLineupRemotes.getRemote")
local confirmation = between(sync, "if isOpen and (not notice or notice.ok) then", "if not focusApplied then")
includes(confirmation, "AwakeningFeedback.detectNewAwakening(\n\t\t\t\tprevious and previous.awakened,")
assert(not ui:find("(previous and previous.awakened) or", 1, true), "Preserve the unknown Awakening baseline")
local detection = between(confirmation, "AwakeningFeedback.detectNewAwakening(", "local banner")
includes(detection, "previous and previous.awakened")
includes(detection, "nextSnapshot and nextSnapshot.awakened")
includes(detection, "previous ~= nil")
includes(detection, "selectedHeroId")
includes(confirmation, "if awakenedHeroId then AwakeningFeedback.buildBanner(awakenedHeroId) else nil")
includes(
	confirmation,
	"if banner then\n\t\t\t\thideNotice()\n\t\t\t\tMilestone.show(banner)\n\t\t\t\tshownBanner = banner"
)
includes(sync, "shownBanner and notice.ok and notice.text:find")
local _, cueCalls = ui:gsub("AudioConfig%.cue%(", "")
assert(cueCalls == 1, "Only the server confirmation may play the Awakening cue")
local _, showCalls = ui:gsub("Milestone%.show%(", "")
assert(showCalls == 2, "The banner must be shown only by server confirmation")
local click = between(ui, '"AWAKEN",', ").TextSize")
includes(click, "send(Actions.Awaken, hero.id)")
assert(not click:find("Milestone", 1, true), "The Awaken button must only send the request")

local visual = between(ui, 'Name = "AwakeningBanner"', "local showToken")
local _, nonInteractive = visual:gsub("Active = false", "")
assert(nonInteractive == 4, "Banner, accent and both labels must pass input through")
includes(visual, "Visible = false")
includes(visual, "Size = UDim2.new(1, -16, 0, 58)")
includes(visual, "TextScaled = true")
local teardown = between(ui, "function Milestone.teardown()", "function Milestone.show(")
includes(teardown, "showToken += 1")
includes(teardown, "tween:Cancel()")
includes(teardown, "table.clear(tweens)")
includes(teardown, "banner.Visible = false")
includes(ui, "function Milestone.show(content: AwakeningFeedback.Banner)\n\t\tMilestone.teardown()")
local show = between(ui, "function Milestone.show(", "local render: () -> ()")
includes(show, "Milestone.teardown()")
includes(show, "WebtoonPanel.isReducedMotion()")
includes(show, "if token ~= showToken then")
includes(show, "if token == showToken then")
includes(show, "if motion.animated then\n\t\t\tfade(motion.enterSeconds, 0)")
local static = between(show, "if not motion.animated then", "fade(motion.exitSeconds, 1)")
includes(static, "Milestone.teardown()")
includes(static, "return")
assert(
	not static:find("fade(", 1, true) and not show:find("TweenService:Create", 1, true),
	"The still banner must not create any tweens"
)
includes(
	between(ui, "setOpen = function", "playerGui:GetAttributeChangedSignal(RecruitFocus.attribute)"),
	"else\n\t\tMilestone.teardown()"
)
includes(between(ui, "local function setView(", "local backButton"), "if view ~= name then\n\t\tMilestone.teardown()")
includes(
	between(ui, "function GoalUI.openDetail(", "\n\tsetView("),
	"if selectedHeroId ~= heroId or detailTab ~= nextTab then\n\t\tMilestone.teardown()"
)
includes(
	between(ui, "local tab = plaqueTab(tabs, tabName", "detailTab = tabName"),
	"if detailTab ~= tabName then\n\t\t\t\t\tMilestone.teardown()"
)
includes(between(ui, "local bondsButton = button", "renderBondsPopup()"), "Milestone.teardown()")
includes(between(ui, "local bondsClose = button", "bondsOverlay.Visible = false"), "Milestone.teardown()")
assert(
	not between(ui, "\nrender = function()", "\nGoalTracker.onChanged("):find("Milestone.teardown", 1, true),
	"Routine renders must preserve the milestone"
)
assert(not ui:find("rbxassetid" .. "://", 1, true), "Unexpected Roblox asset")

print("awakeningfeedback: confirmed transitions, banner copy, reduced motion, cue and teardown verified")
