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
has("if compact then step.hint else step.title")
has("primary.Visible = step.button ~= nil and not compact")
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
has("RosterPortraits.resolve(guide.heroId)")
has("HeroSpriteAssets.CreateHeroFigure(guide.heroId, nil")
has("exact = true")
has("Image = guidePortrait.image")
has('portrait:GetPropertyChangedSignal("IsLoaded"):Connect(refreshPortrait)')
has("rosterFigure.Visible = not portrait.IsLoaded")
has("if phone then PHONE_PORTRAIT else PORTRAIT")
has("portraitFrame.Visible = not (phone and compact)")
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
shared.RosterImageIds = loadModule("src/ReplicatedStorage/Shared/RosterImageIds.luau", shared)
root.HeroRoster = loadModule("src/ReplicatedStorage/HeroRoster.luau", root)
local authoredPath = "src/ReplicatedStorage/Shared/AuthoredHeroSpriteData.luau"
if fs.isFile(authoredPath) then
	shared.AuthoredHeroSpriteData = loadModule(authoredPath, shared)
end
shared.HeroPixelSprites = loadModule("src/ReplicatedStorage/Shared/HeroPixelSprites.luau", shared)
local sprites = loadModule("src/ReplicatedStorage/HeroSpriteAssets.luau", root)
local guide = assert(root.HeroRoster.getHero(config.GUIDE.heroId))
assert(guide.id == "char_0001" and guide.name == "Gun Park", "the guide is not Gun Park from the roster")
local label = assert(sprites.CreateSpriteLabel(guide.id, nil, { exact = true }), "the guide needs its uploaded image")
assert(label.Image == shared.RosterImageIds[guide.artKey], "the guide displayed a different uploaded sprite")
assert(shared.HeroPixelSprites.has(guide.id), "the guide needs a local fallback figure")
label:Destroy()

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
assert(
	string.find(config.Steps[4].body, "select a hero you own, then press Level +1", 1, true),
	"training skips the hero card"
)
assert(
	string.find(config.Steps[9].body, "choose Tower, then select Manhwa Worlds", 1, true),
	"guide skips the campaign choice"
)
has("status.Text = `Progress {qi} / {state.nextRealmQiRequired}`")

-- Resolve actual Arena layout math to rendered boxes instead of estimating where the buttons sit.
local arena = fs.readFile("src/StarterPlayer/StarterPlayerScripts/MurimArenaUI.client.luau")
local function excerpt(text: string, first: string, last: string): string
	local start = assert(string.find(text, first, 1, true), first)
	return string.sub(text, start, assert(string.find(text, last, start + #first, true), last) - 1)
end
local arenaLayout = [[
local viewport = Viewport.size()
]] .. excerpt(arena, "local scale = math.clamp(viewport.Y", "\nend\n") .. "\n" .. excerpt(
	arena,
	"local scale = rootScale.Scale",
	"local badgeWidth ="
) .. excerpt(arena, "local rowTwo =", "if compact then") .. excerpt(
	arena,
	"local portraitWidth = if compact",
	"local versusWidth ="
) .. excerpt(arena, "tutorialStagesNav.button.Position = if compact", "local separation") .. "\nreturn scale, k"

local function arenaTargets(width: number, height: number, side: number, top: number, bottom: number): { [string]: any }
	local stage, challenge, stageButton = {}, {}, {}
	local track: any = { Scale = 1 }
	local scale, chrome = luau.load(arenaLayout, {
		environment = {
			Viewport = {
				size = function()
					return roblox.Vector2.new(width, height)
				end,
				isPhone = function()
					return math.min(width, height) <= 500
				end,
				class = function()
					return if math.min(width, height) <= 500 then "phone" else "desktop"
				end,
				insets = function()
					return { left = side, right = side, top = top, bottom = bottom }
				end,
				topbar = function()
					return { Height = 36 }
				end,
				TOUCH_MIN = 44,
				SHEET_HEADER = 48,
				GAP_MIN = 8,
			},
			UDim2 = roblox.UDim2,
			REF_HEIGHT = tonumber(assert(string.match(arena, "local REF_HEIGHT = (%d+)"))),
			MIN_WIDTH = tonumber(assert(string.match(arena, "local MIN_WIDTH = (%d+)"))),
			rootScale = track,
			root = {},
			chromeScales = {},
			stagePanel = stage,
			challengeButton = challenge,
			tutorialStagesNav = { button = stageButton },
			waveBar = {},
			TextSize = { Button = 18 },
		},
	})()
	local scaleChrome = scale * chrome
	local stageWidth = stage.Size.X.Offset * scaleChrome
	local stageX = width * stage.Position.X.Scale + stage.Position.X.Offset * scale - stageWidth / 2
	local stageY = stage.Position.Y.Offset * scale
	local function target(button: any, size: any): any
		return {
			AbsolutePosition = roblox.Vector2.new(
				stageX + stageWidth * button.Position.X.Scale + button.Position.X.Offset * scaleChrome,
				stageY + button.Position.Y.Offset * scaleChrome
			),
			AbsoluteSize = roblox.Vector2.new(size.X.Offset * scaleChrome, size.Y.Offset * scaleChrome),
			TextSize = button.TextSize,
			IsA = function(_, class: string)
				return class == "GuiButton"
			end,
			IsDescendantOf = function()
				return false
			end,
		}
	end
	return {
		["button:Challenge Boss"] = target(challenge, challenge.Size),
		["path:MurimArena/Root/StagePanel/TutorialStages"] = target(stageButton, roblox.UDim2.fromOffset(76, 44)),
	}
end

for _, viewport in { { 320, 568, 0 }, { 320, 568, 12 }, { 390, 720, 12 }, { 844, 390, 0 } } do
	local targets = arenaTargets(viewport[1], viewport[2], viewport[3], 0, 0)
	local boss = targets["button:Challenge Boss"]
	local stages = targets["path:MurimArena/Root/StagePanel/TutorialStages"]
	assert(boss.AbsoluteSize.X >= 44 and stages.AbsoluteSize.X >= 44, "both tutorial targets must remain tappable")
	-- Bundled Oswald Bold measures 118px at 18px and 105px at 16px for 'Challenge Boss!'.
	local captionWidth = if boss.TextSize == 16 then 105 else 118
	assert(boss.AbsoluteSize.X >= captionWidth + 12, "the ready label needs room inside its target")
	assert(
		stages.AbsolutePosition.X - (boss.AbsolutePosition.X + boss.AbsoluteSize.X) >= 7,
		`Challenge Boss and Stages overlap or lose their gutter at {viewport[1]}px`
	)
end

local function guideLayout(
	step: any,
	width: number,
	height: number,
	side: number,
	top: number,
	bottom: number,
	resolveLater: boolean?
): (any, any, (boolean?) -> (), any)
	local safe = roblox.Vector2.new(width - 2 * side, height - top - bottom)
	local phone = math.min(width, height) <= 500
	local targets = arenaTargets(width, height, side, top, bottom)
	local panel = {}
	local presentation = { title = {}, body = {}, primary = {}, skip = { Visible = true } }
	local function noop() end
	targets["self:primary"] = {
		AbsolutePosition = roblox.Vector2.new(width / 2, top + 280),
		AbsoluteSize = roblox.Vector2.new(66, 44),
		IsA = function(_, class: string)
			return class == "GuiButton"
		end,
		IsDescendantOf = function()
			return true
		end,
	}
	local layout, refresh = luau.load(
		excerpt(source, "local PANEL_WIDTH", "local function make")
			.. excerpt(source, "local function setPadding", "-- The summon reveal")
			.. "\nreturn layoutGuide, refreshTarget",
		{
			environment = {
				Viewport = {
					isPhone = function()
						return phone
					end,
					safeSize = function()
						return safe
					end,
					TOUCH_MIN = 44,
					PHONE_BAR = 64,
					GAP_MIN = 8,
				},
				currentStep = function()
					return step
				end,
				resolve = function(key: string)
					return if resolveLater then nil else targets[key]
				end,
				focus = { setTarget = noop },
				folded = false,
				portraitCompact = false,
				gui = { AbsolutePosition = roblox.Vector2.new(side, top) },
				Enum = roblox.Enum,
				Vector2 = roblox.Vector2,
				UDim = roblox.UDim,
				UDim2 = roblox.UDim2,
				TextSize = { Heading = 22, Dialogue = 17 },
				panel = panel,
				portraitFrame = {},
				contentPadding = {},
				speaker = {},
				counter = {},
				title = presentation.title,
				body = presentation.body,
				status = {},
				primary = presentation.primary,
				skipButton = presentation.skip,
			},
		}
	)()
	layout(step, phone, safe, false)
	refresh()
	return panel,
		targets[step.targets[1]],
		function(visible: boolean?)
			resolveLater = visible == false
			refresh()
		end,
		presentation
end

for _, index in { 4, 5 } do
	local step = config.getStep(index)
	local panel, target = guideLayout(step, 320, 568, 0, 0, 0)
	assert(target.AbsoluteSize.Y >= 44, `{step.id}: Arena touch height`)
	assert(
		panel.Position.Y.Offset >= target.AbsolutePosition.Y + target.AbsoluteSize.Y + 8,
		`{step.id}: guide y={panel.Position.Y.Offset} covers target at y={target.AbsolutePosition.Y}`
	)
	assert(panel.Position.Y.Offset + panel.Size.Y.Offset <= 568, `{step.id}: portrait guide leaves the viewport`)
	local insetPanel, insetTarget = guideLayout(step, 390, 720, 0, 38, 22)
	assert(
		insetPanel.Position.Y.Offset + 38 + 0.01 >= insetTarget.AbsolutePosition.Y + insetTarget.AbsoluteSize.Y + 8,
		`{step.id}: guide y={insetPanel.Position.Y.Offset + 38} must leave target y={insetTarget.AbsolutePosition.Y} clear`
	)
	local shortPanel, shortTarget, shortRefresh, shortGuide = guideLayout(step, 320, 480, 0, 24, 21)
	local shortTop = shortPanel.Position.Y.Offset + 24
	assert(
		shortTop >= shortTarget.AbsolutePosition.Y + shortTarget.AbsoluteSize.Y + 8
			or shortTop + shortPanel.Size.Y.Offset <= shortTarget.AbsolutePosition.Y - 8,
		`{step.id}: short portrait guide y={shortTop} covers target y={shortTarget.AbsolutePosition.Y}`
	)
	assert(shortTop >= 24 and shortTop + shortPanel.Size.Y.Offset <= 459, "compact guide stays inside the safe area")
	assert(shortGuide.title.Text == step.hint and not shortGuide.body.Visible, "compact guide shows the existing hint")
	assert(shortGuide.skip.Visible and shortGuide.skip.Size.X.Offset >= 44 and shortGuide.skip.Size.Y.Offset == 44)
	shortRefresh(false)
	assert(shortPanel.Size.Y.Offset == 212 and shortGuide.body.Visible, "full copy returns when the target hides")
	local landscape = guideLayout(step, 844, 390, 47, 0, 21)
	assert(landscape.Position.Y.Offset == 136 and landscape.Size.Y.Offset == 169, "landscape guide layout changed")
end
local latePanel, lateTarget, refresh = guideLayout(config.getStep(5), 320, 568, 0, 0, 0, true)
assert(latePanel.Position.Y.Offset == 136, "guide starts at its default while Stages is hidden")
refresh()
assert(
	latePanel.Position.Y.Offset >= lateTarget.AbsolutePosition.Y + lateTarget.AbsoluteSize.Y + 8,
	"the next target scan clears Stages when the Arena shows it"
)
local ownAction, _, _, ownGuide = guideLayout(config.getStep(0), 320, 480, 0, 24, 21)
assert(ownAction.Position.Y.Offset == 136 and ownGuide.primary.Visible, "owned guide action keeps its full card")
print(
	`onboarding UI: Gun Park portrait, webtoon chrome, reveal gate, portrait targets and {#steps} step contracts verified`
)
