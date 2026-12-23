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
						assert(name == "ReplicatedStorage" or name == "RunService", name)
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

local helperPath = `{ROOT}/Shared/SummonFeedback`
local feedback = load(helperPath)
local roster = load(`{ROOT}/HeroRoster`)
local audio = load(`{ROOT}/AudioConfig`)
local pick = feedback.pickMilestone

local rare = { heroId = "lin_mei", rarity = "Rare" }
local epic = { heroId = "bai_song", rarity = "Epic" }
local legendary = { heroId = "elder_yun", rarity = "Legendary", isNew = true }
local mythic = { heroId = "hua_xian", rarity = "Mythic", isNew = false }
local otherMythic = { heroId = "feng_yu", rarity = "Mythic", isNew = true }
local unknown = { heroId = "unknown", rarity = "Mythic", isNew = true }

assert(pick(false, { mythic }) == nil, "Require confirmation")
assert(pick(true, nil) == nil and pick(true, {}) == nil, "Missing or empty pulls")
assert(pick(true, "invalid") == nil, "Malformed pulls")
assert(pick(true, { rare, epic }) == nil, "Rare and Epic pulls must stay quiet")
assert(pick(true, { unknown, false, { rarity = "Mythic" } }) == nil, "Ignore unknown or malformed pulls")
assert(pick(true, { unknown, legendary }).heroId == legendary.heroId, "Ignore unknown heroes when ranking")

local legendBanner = assert(pick(true, { legendary }))
assert(legendBanner.tag == "LEGENDARY PULL" and legendBanner.rarity == "Legendary", "Legendary copy")
local mythicBanner = assert(pick(true, { legendary, mythic }))
assert(mythicBanner.tag == "MYTHIC PULL" and mythicBanner.rarity == "Mythic", "Mythic beats a new Legendary")
assert(pick(true, { mythic, legendary }).heroId == mythic.heroId, "Rarity takes priority in either order")
assert(pick(true, { mythic, otherMythic }).heroId == otherMythic.heroId, "Prefer a new pull at equal rarity")
assert(pick(true, { otherMythic, mythic }).heroId == otherMythic.heroId, "A duplicate cannot displace a new pull")
local otherDuplicate = { heroId = otherMythic.heroId, rarity = "Mythic", isNew = false }
assert(pick(true, { mythic, otherDuplicate }).heroId == mythic.heroId, "Equal rank keeps the earliest pull")
assert(pick(true, { otherDuplicate, mythic }).heroId == otherDuplicate.heroId, "Earliest pull follows array order")

for _, banner in { legendBanner, mythicBanner } do
	assert(banner.name == roster.getHero(banner.heroId).name, "Use the roster display name")
	assert(banner.accent == roster.Rarities[banner.rarity].color, "Use the roster rarity color")
	assert(audio.Cues[banner.cue], "The metadata must reference an existing cue")
end

for _, group in { roster.Heroes, roster.LaunchHeroes } do
	for _, hero in group do
		local banner = pick(true, { { heroId = hero.id, rarity = "Mythic" } })
		for _, copy in { banner.name, banner.tag } do
			for _, codepoint in utf8.codes(copy) do
				assert(codepoint <= 0x7F, `Unexpected non-ASCII character in {copy}`)
			end
			for _, word in { "sect", "jianghu", "qi", "cultivation", "edict", "spoils", "coins" } do
				assert(not copy:lower():find(`%f[%a]{word}%f[%A]`), `Unexpected word in {copy}: {word}`)
			end
		end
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
	assert(source:find(fragment, 1, true), `Missing summon feedback contract: {fragment}`)
end

local function between(source: string, opening: string, closing: string): string
	local _, start = source:find(opening, 1, true)
	assert(start, `Missing {opening}`)
	local stop = assert(source:find(closing, start + 1, true), `Missing {closing}`)
	return source:sub(start + 1, stop - 1)
end

local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/SummoningHallUI.client.luau")
assert(luau.load(ui, { debugName = "SummoningHallUI" }), "SummoningHallUI must compile")
includes(ui, "require(ReplicatedStorage.Shared.SummonFeedback)")
local resultHandler = between(ui, "resultRemote.OnClientEvent:Connect", "\ntask.spawn")
local matched = between(resultHandler, "if request and matches then", "elseif isOpen and not request")
local presenting = between(matched, "if isOpen and request.showReceipt then", "\n\t\tend")
includes(presenting, "showResult(result, result.requestId ~= nil)")
includes(presenting, "if result.revision == request.revision + 1 then")
includes(presenting, "SummonFeedback.pickMilestone(result.requestId ~= nil, result.pulls)")
includes(presenting, "if milestone then\n\t\t\t\t\tMilestone.show(milestone)")
local _, pickCalls = ui:gsub("SummonFeedback%.pickMilestone%s*%(", "")
local _, showCalls = ui:gsub("Milestone%.show%s*%(", "")
assert(pickCalls == 1 and showCalls == 2, "Only the matched, visible receipt may pick or show a milestone")
local legacy = between(resultHandler, "elseif isOpen and not request", "\n\trender()")
includes(legacy, "showResult(result, false)")
assert(not legacy:find("Milestone", 1, true), "Legacy results cannot show a milestone")

local visual = between(ui, 'Name = "SummonMilestone"', "local showToken")
local _, inactive = visual:gsub("Active = false", "")
assert(inactive == 4 and not visual:find("Active = true", 1, true), "All four callout elements pass input through")
includes(visual, "Visible = false")
includes(visual, "}, reveal.view)")
includes(visual, "Size = UDim2.new(1, -16, 0, 50)")
includes(visual, "TextScaled = true")
includes(visual, '"UITextSizeConstraint"')

local teardown = between(ui, "function Milestone.teardown()", "function Milestone.show(")
includes(teardown, "showToken += 1")
includes(teardown, "tween:Cancel()\n\t\t\ttween:Destroy()")
includes(teardown, "table.clear(tweens)")
includes(teardown, "banner.Visible = false")
includes(teardown, "banner.GroupTransparency = 0")

includes(ui, "function Milestone.show(content: SummonFeedback.Milestone)\n\t\tMilestone.teardown()")
local show = between(ui, "function Milestone.show(", "-- Listen to the controls")
includes(show, "SummonFeedback.motionSpec(WebtoonPanel.isReducedMotion())")
includes(show, "banner.GroupTransparency = if motion.animated then 1 else 0")
includes(show, "if motion.animated then\n\t\t\tfade(motion.enterSeconds, 0)")
includes(
	show,
	"if not motion.animated then\n\t\t\t\tMilestone.teardown()\n\t\t\t\treturn\n\t\t\tend\n\t\t\tfade(motion.exitSeconds, 1)"
)
local _, fadeCalls = show:gsub("fade%(", "")
local _, guards = show:gsub("if token ~= showToken then", "")
assert(fadeCalls == 2 and not show:find("TweenService:Create", 1, true), "Still mode must create zero tweens")
assert(guards == 2, "Both delayed callbacks must guard against a stale generation")

local revealControls = between(ui, 'for _, buttonName in { "TapToSkip", "RevealControl" }', "standardTab.Activated")
includes(revealControls, "button.Activated:Connect(Milestone.teardown)")
assert(
	not between(ui, "SummonReveal.mount(body, function(playing)", "end, function()"):find("Milestone", 1, true),
	"Normal reveal completion must preserve the milestone"
)
includes(
	between(ui, "skipRow.Activated:Connect", "local camera"),
	"if skipAnimation then\n\t\tMilestone.teardown()\n\t\treveal.finish()"
)
includes(
	between(ui, 'reveal.view:GetPropertyChangedSignal("Visible"):Connect', "send(Actions.Sync)"),
	"if not reveal.view.Visible then\n\t\tMilestone.teardown()"
)
includes(between(ui, "local function setOpen(", "skipRow.Activated"), "else\n\t\tMilestone.teardown()")
includes(between(ui, "standardTab.Activated", "limitedTab.Activated"), "if showLimited then\n\t\tMilestone.teardown()")
includes(
	between(ui, "limitedTab.Activated", "local function showResult"),
	"if not showLimited then\n\t\tMilestone.teardown()"
)
includes(between(ui, "requestSummon = function", "requestStarter = function"), "Milestone.teardown()\n\trequestToken =")
includes(ui, "local function showResult(result: Result, correlated: boolean)\n\tMilestone.teardown()")
assert(
	not between(ui, "\nrender = function", "wishButton.Activated"):find("Milestone", 1, true),
	"Routine renders must preserve the milestone"
)
assert(not ui:find("AudioConfig%s*%.%s*cue%s*%("), "SummonReveal owns the cue dispatch")
for _, source in { ui, fs.readFile(`{helperPath}.luau`) } do
	assert(not source:find("rbxassetid", 1, true), "No new Roblox audio asset IDs")
end

print("summonfeedback: confirmed pull ranking, still and animated callouts, cue metadata, and teardown verified")
