--!strict

local fs = require("@lune/fs")
local process = require("@lune/process")

local client = "src/StarterPlayer/StarterPlayerScripts"
local shared = "src/ReplicatedStorage/Shared"
local tools = "tools/verify"

local function includes(source: string, expected: string)
	assert(source:find(expected, 1, true), `missing Webtoon contract: {expected}`)
end

local function between(source: string, first: string, last: string): string
	local _, start = source:find(first, 1, true)
	assert(start, `missing {first}`)
	local stop = assert(source:find(last, start + 1, true), `missing {last}`)
	return source:sub(start + 1, stop - 1)
end

local panel = fs.readFile(`{shared}/WebtoonPanel.luau`)
local pop = between(panel, "function WebtoonPanel.bindPop(", "function WebtoonPanel.bindNavFeedback(")
includes(pop, "if WebtoonPanel.isReducedMotion() then")
includes(pop, "settle()")
includes(pop, "hide()")
includes(pop, "scale.Scale = fitScale()")
local spring = between(panel, "function WebtoonPanel.bindNavFeedback(", "function WebtoonPanel.bindReadyPulse(")
includes(spring, "rim.Color = if bright then accent else neutral")
includes(spring, "if WebtoonPanel.isReducedMotion() then")
includes(spring, "scale.Scale = 1")
includes(spring, "Enum.UserInputType.Touch")
includes(spring, "Enum.EasingStyle.Back")
local pulse = between(panel, "function WebtoonPanel.bindReadyPulse(", "function WebtoonPanel.comicImpact(")
includes(pulse, "shown and not WebtoonPanel.isReducedMotion()")
includes(pulse, "pulse:Cancel()")
includes(pulse, "pulse:Destroy()")
includes(pulse, "accent.BackgroundTransparency = 0.18")
includes(pulse, 'GetPropertyChangedSignal("Visible")')
includes(pulse, 'GetPropertyChangedSignal("Enabled")')
local impact = between(panel, "function WebtoonPanel.comicImpact(", "-- Captions")
includes(impact, "local still = WebtoonPanel.isReducedMotion()")
includes(impact, "if still then")
assert(
	(assert(impact:find("if still then\n", 1, true)) < assert(impact:find("fade:Play()", 1, true))),
	"the still impact must precede the animated cuts"
)
includes(impact, "impact:Destroy()")
includes(panel, "target.Position + UDim2.fromOffset(4 * factor, 4 * factor)")
includes(panel, "ink.ZIndex = target.ZIndex - 1")

local dock = fs.readFile(`{shared}/MurimFrame.luau`)
for _, expected in
	{
		"WebtoonPanel.bindPop(board, scale",
		"WebtoonPanel.shadow(board, scale)",
		"WebtoonPanel.bindNavFeedback(button, button",
		"rim(active)",
		"pop(true)",
		"pop(false,",
	}
do
	includes(dock, expected)
end

for name, surface in { HeroesLineupUI = "panel", StorylineUI = "panel", RebirthUI = "scroll" } do
	local source = fs.readFile(`{client}/{name}.client.luau`)
	includes(source, "WebtoonPanel.bindPop(" .. surface)
	includes(source, "popPanel(true)")
	includes(source, "popPanel(false,")
	includes(source, "closeDelay = WebtoonPanel.PopCloseTime")
	includes(source, "WebtoonPanel.shadow(")
end
includes(fs.readFile(`{client}/RebirthUI.client.luau`), "WebtoonPanel.comicImpact(ceremony, ICE")
includes(fs.readFile(`{client}/RebirthUI.client.luau`), "WebtoonPanel.bindReadyPulse(rebirthButton, ICE)")
includes(fs.readFile(`{client}/HeroesLineupUI.client.luau`), "WebtoonPanel.bindReadyPulse(trainButton, C.Brass)")
local breakthrough = fs.readFile(`{client}/BreakthroughFX.client.luau`)
includes(breakthrough, "WebtoonPanel.comicImpact(content, accent")
includes(breakthrough, "local still = reducedMotion()")
includes(breakthrough, "if still then\n\t\t\ttitle.GroupTransparency = 0")
local cinematic = fs.readFile(`{client}/BreakthroughCinematicFX.luau`)
includes(cinematic, "WebtoonPanel.comicImpact(view.content, GOLD_LIGHT")
includes(cinematic, "if params.slam and not reducedMotion() then")
local combat = fs.readFile(`{client}/CombatFeelFX.luau`)
includes(combat, "CombatVFX.mount(field, figHeight, field)")
includes(combat, "CombatVFX.shake(result.shake)")

local arena = fs.readFile(`{client}/MurimArenaUI.client.luau`)
for _, expected in
	{
		'Name = "GoalTracker"',
		"WebtoonPanel.shadow(goalTracker, goalScale)",
		"WebtoonPanel.bindReadyPulse(goalTracker, HUD.Action)",
		"WebtoonPanel.bindReadyPulse(challengeButton, HUD.Active)",
		"WebtoonPanel.bindNavFeedback(button, icon, accent, HUD.Border)",
		"entry.control.selectRim(selected)",
		"moreNav.selectRim(dockOpen)",
		"goalScale.Scale = unit",
		"local goalLayout = { width = 220, height = Viewport.TOUCH_MIN",
		'playerGui:SetAttribute(STORYLINE_CAMPAIGN_INTENT, "tower")',
		"PanelRouter.open(StorylineRemotes.PANEL_NAME)",
	}
do
	includes(arena, expected)
end
assert(arena:find('Name = "GoalTracker",.-}, root%)'), "GoalTracker must remain a Root child")
local goal = between(arena, 'Name = "GoalTracker"', "arenaHud.refreshGoal = refresh")
local activate = between(goal, "goalTracker.Activated:Connect", "local function watchOverlay")
includes(activate, "MurimFrame.setDockOpen(false)")
includes(activate, "openCampaign()")
includes(activate, "PanelRouter.open(route)")
assert(not goal:find("FireServer", 1, true), "GoalTracker must only listen and navigate")
for _, sync in
	{
		"RebirthRemotes.SYNC",
		"SummoningRemotes.SYNC",
		"HeroLineupRemotes.SYNC",
		"StorylineRemotes.SYNC",
		"StoryEconomyNet.StoryEconomySync",
	}
do
	includes(goal, sync)
end

local labels = {}
local function checkLabel(label: string)
	for _, cp in utf8.codes(label) do
		assert(
			not (
					(cp >= 0x3400 and cp <= 0x9FFF)
					or (cp >= 0xF900 and cp <= 0xFAFF)
					or (cp >= 0x20000 and cp <= 0x323AF)
				),
			`Hanzi in goal label: {label}`
		)
	end
	for _, term in { "qi", "sect", "cultivation", "cultivator", "meridian", "murim", "dao" } do
		assert(not label:lower():find("%f[%a]" .. term .. "s?%f[%A]"), `retired term in goal label: {label}`)
	end
	labels[label] = true
end
checkLabel(assert(goal:match('goalTracker,%s*"([^"]+)"')))
for line in goal:gmatch("[^\n]+") do
	if line:find("goalCaption.Text, route", 1, true) then
		local label, fallback = line:match('route = if ready then "([^"]+)" else "([^"]+)"')
		checkLabel(label or assert(line:match('route = "([^"]+)"')))
		if fallback then
			checkLabel(fallback)
		end
	end
end
for _, label in
	{
		"NEXT",
		"Prestige ready",
		"Summon ready",
		"Train a fighter",
		"Next Campaign act",
		"Challenge the Boss",
		"Keep fighting",
	}
do
	assert(labels[label], `missing goal label: {label}`)
end
local priority = 1
for _, caption in { "Prestige ready", "Summon ready", "Train a fighter", "Next Campaign act", "Challenge the Boss" } do
	local at = assert(goal:find(caption, priority, true), `unexpected goal priority at {caption}`)
	priority = at + #caption
end
local nav = {}
for caption in arena:gmatch('primaryButton%(%a+, "%a+", "(%a+)",') do
	assert(not nav[caption], `duplicate primary nav caption: {caption}`)
	nav[caption] = true
end
for _, caption in { "Campaign", "Summon", "Roster", "Prestige", "Shop", "More" } do
	assert(nav[caption], `missing nav caption: {caption}`)
	nav[caption] = nil
end
assert(next(nav) == nil, "unexpected seventh primary route")

local files = {
	`{shared}/WebtoonPanel.luau`,
	`{shared}/MurimFrame.luau`,
	`{client}/MurimArenaUI.client.luau`,
	`{client}/HeroesLineupUI.client.luau`,
	`{client}/StorylineUI.client.luau`,
	`{client}/RebirthUI.client.luau`,
	`{client}/BreakthroughFX.client.luau`,
	`{client}/BreakthroughCinematicFX.luau`,
	`{client}/CombatFeelFX.luau`,
	`{tools}/webtoonjuice.luau`,
	`{tools}/verify.luau`,
	`{tools}/demurimui.luau`,
	`{tools}/rosterarenaui.luau`,
	`{tools}/rostermoremenu.luau`,
	`{tools}/smoke.luau`,
}
local asset = "rbxassetid" .. "://([%w_]*)"
for _, path in files do
	local before = process.exec("git", { "show", `1977afc:{path}` })
	local assets: { [string]: number } = {}
	for id in before.stdout:gmatch(asset) do
		assets[id] = (assets[id] or 0) + 1
	end
	for id in fs.readFile(path):gmatch(asset) do
		assert((assets[id] or 0) > 0, `new Roblox asset {id} in {path}`)
		assets[id] -= 1
	end
end

print("webtoonjuice: panel pops, still states, ready accents, six nav controls, goal routes and asset baseline pass")
