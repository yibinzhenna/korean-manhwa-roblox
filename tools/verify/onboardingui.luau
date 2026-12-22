--!strict

-- Run with: lune run tools/verify/onboardingui.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local configPath = "src/ReplicatedStorage/Shared/OnboardingConfig.luau"
local uiPath = "src/StarterPlayer/StarterPlayerScripts/OnboardingUI.client.luau"
local configSource = fs.readFile(configPath)
local config = luau.load(configSource, { debugName = configPath })()
local source = fs.readFile(uiPath)

local function has(text: string)
	assert(string.find(source, text, 1, true), `onboarding UI is missing {text}`)
end

luau.load(source, { debugName = uiPath })
has("WebtoonPanel.frame(gui")
has("WebtoonPanel.button(skipButton")
has("WebtoonPanel.button(primary")
has("active = false")
has("Viewport.TOUCH_MIN")
has("if folded then step.hint else step.title")
has("primary.Visible = step.button ~= nil and not folded")
has("state.prologueCompleted == true and state.tutorialSummonClaimed == true")
has('local REVEAL_GUI = "SummonReveal"')
has("playerGui:FindFirstChild(REVEAL_GUI)")
has("playerGui.ChildRemoved:Connect(onRevealChanged)")
has("PanelRouter.onChanged")
has("GetAttributeChangedSignal(OnboardingConfig.ATTRIBUTE)")
has("focus.setTarget(found")
has("actionRemote:FireServer(OnboardingConfig.Actions.Complete, step.id)")
has("actionRemote:FireServer(OnboardingConfig.Actions.Skip)")
has("Remotes.GetRemote(Remotes.RequestBreakthrough):FireServer()")
has("HeroRoster.getHero(guide.heroId)")
has("HeroSpriteAssets.CreateHeroFigure(guideHero.id, nil")
has("exact = true")
has("Image = guide.portraitAsset")
has('portrait:GetPropertyChangedSignal("IsLoaded"):Connect(refreshPortrait)')
has("rosterFigure.Visible = not portrait.IsLoaded")
has("if phone then PHONE_PORTRAIT else PORTRAIT")
has("portraitFrame.Visible = not (phone and folded)")
assert(not string.find(source, "MurimFrame", 1, true), "the arena guide still uses scroll chrome")
assert(not string.find(source, ":SetAttribute(", 1, true), "the arena guide writes player or panel state")
assert(not string.find(string.lower(configSource .. source), "shen", 1, true), "the former guide is still referenced")
assert(not string.find(configSource .. source, "128223295948391", 1, true), "the former portrait still ships")

local root: { [string]: any } = {}
local shared: { [string]: any } = { Parent = root }
root.Shared = shared
local function loadModule(path: string, parent: { [string]: any }): any
	return luau.load(fs.readFile(path), {
		debugName = path,
		environment = {
			script = { Parent = parent },
			require = function(module: any)
				return module
			end,
			Color3 = roblox.Color3,
			ColorSequence = roblox.ColorSequence,
			ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
			NumberSequence = roblox.NumberSequence,
			NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
			Enum = roblox.Enum,
			Instance = roblox.Instance,
			UDim = roblox.UDim,
			UDim2 = roblox.UDim2,
			Vector2 = roblox.Vector2,
		},
	})()
end
root.HeroUpgradeConfig = loadModule("src/ReplicatedStorage/HeroUpgradeConfig.luau", root)
shared.Techniques = loadModule("src/ReplicatedStorage/Shared/Techniques.luau", shared)
root.HeroRoster = loadModule("src/ReplicatedStorage/HeroRoster.luau", root)
local authoredPath = "src/ReplicatedStorage/Shared/AuthoredHeroSpriteData.luau"
if fs.isFile(authoredPath) then
	shared.AuthoredHeroSpriteData = loadModule(authoredPath, shared)
end
shared.HeroPixelSprites = loadModule("src/ReplicatedStorage/Shared/HeroPixelSprites.luau", shared)
local sprites = loadModule("src/ReplicatedStorage/HeroSpriteAssets.luau", root)
local guide = assert(root.HeroRoster.getHero(config.GUIDE.heroId))
assert(guide.id == "char_0001" and guide.name == "Gun Park", "the guide is not Gun Park from the roster")
assert(config.GUIDE.portraitAsset == nil or string.match(config.GUIDE.portraitAsset, "^rbxassetid://%d+$"))
local figure = assert(sprites.CreateHeroFigure(guide.id, nil, { exact = true }), "the guide needs a fallback figure")
local sprite = sprites.GetExactSprite(guide.id)
if sprite then
	assert(figure.Image == sprite, "the guide displayed a different uploaded sprite")
else
	assert(
		figure:GetAttribute("SpriteKey") == guide.id and #figure:GetDescendants() > 1,
		"the guide needs its roster pixels"
	)
end
figure:Destroy()

local steps = {
	{ id = "welcome", kind = "ack", targets = { "self:primary" }, primary = true },
	{ id = "watch_battle", kind = "battleVictory", targets = { "path:MurimArena/Root/StagePanel" } },
	{ id = "collect_gold", kind = "goldGained", targets = { "wallet:gold" } },
	{ id = "upgrade_hero", kind = "heroLevel", targets = { "button:Level +1", "nav:Heroines" }, level = 2 },
	{
		id = "clear_stage_1",
		kind = "stageCleared",
		targets = { "button:Challenge Boss" },
		stage = 1,
		rewardCoins = 100,
	},
	{
		id = "open_story",
		kind = "panelOpened",
		targets = { "path:MurimArena/Root/StagePanel/TutorialStages" },
		panels = { "Story", "Storyline" },
	},
	{ id = "first_breakthrough", kind = "realm", targets = { "self:primary" }, realm = 2, primary = true },
	{
		id = "first_summon",
		kind = "panelOpened",
		targets = { "path:MurimArena/Root/Summon" },
		panels = { "SummoningHall" },
	},
	{ id = "path_is_yours", kind = "ack", targets = { "path:MurimDock/Board", "self:primary" }, primary = true },
}

assert(config.ATTRIBUTE == "OnboardingStep" and config.PROFILE_KEY == "onboardingStep", "saved step schema changed")
assert(config.FOLDER_NAME == "OnboardingRemotes" and config.ACTION == "OnboardingAction", "remote endpoints changed")
assert(config.Actions.Complete == "Complete" and config.Actions.Skip == "Skip", "remote actions changed")
assert(config.DONE == 999 and #config.Steps == #steps, "saved step indexing changed")
for index, expected in steps do
	local step = config.getStep(index - 1)
	assert(step.id == expected.id and step.kind == expected.kind, `step {index} changed`)
	assert(table.concat(step.targets, "|") == table.concat(expected.targets, "|"), `{step.id} focus targets changed`)
	assert(table.concat(step.panels or {}, "|") == table.concat(expected.panels or {}, "|"), `{step.id} panels changed`)
	assert(
		step.level == expected.level and step.stage == expected.stage and step.realm == expected.realm,
		`{step.id} gate changed`
	)
	assert(step.rewardCoins == expected.rewardCoins, `{step.id} reward changed`)
	assert((step.button ~= nil) == (expected.primary == true), `{step.id} primary action changed`)

	local serverChecked = step.kind == "heroLevel" or step.kind == "stageCleared"
	assert(config.acceptsReport(index - 1, step.id) == not serverChecked, `{step.id} authority changed`)
	assert(not config.acceptsReport(index - 1, "other_step"), `{step.id} accepts an out-of-order report`)
	for _, copy in { step.title, step.body, step.hint } do
		assert(#copy > 0, `{step.id} is missing guide copy`)
		for _, codepoint in utf8.codes(copy) do
			assert(codepoint < 0x4E00 or codepoint > 0x9FFF, `{step.id} still uses hanzi copy`)
		end
	end
end

assert(config.sanitize(nil, 0) == 0 and config.sanitize(nil, 1) == config.DONE, "legacy player detection changed")
assert(config.advance(#steps - 1) == config.DONE, "the last step no longer finishes the guide")
print(`onboarding UI: Gun Park portrait, webtoon chrome, reveal gate and {#steps} step contracts verified`)
