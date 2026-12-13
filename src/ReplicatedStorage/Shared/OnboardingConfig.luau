--!strict

-- Elder Shen's first-ten-minutes guide: the step list, remote names and the pure progress rules shared by
-- OnboardingService (server, authoritative) and OnboardingUI (client, presentation only).
--
-- Progress is one integer, saved as the optional profile key `onboardingStep` and mirrored to the Player
-- attribute `OnboardingStep`: 0..#Steps-1 = index of the current step (0-based), DONE = finished or skipped.
-- A profile without the key belongs to a new player (0) unless they already cleared Stage 1 (DONE).

local OnboardingConfig = {}

-- How a step is completed.
--   ack            the player presses the scroll's button (client report, never rewarded)
--   battleVictory  an arena battle ends in victory (client report)
--   goldGained     the arena purse rises above what it held when the step began (client report)
--   panelOpened    one of `panels` opens through PanelRouter (client report)
--   realm          the cultivation realm reaches `realm` (client report)
--   heroLevel      any hero reaches Lv `level` (server-checked through HeroLineupBridge.GetHeroLevels)
--   stageCleared   BattleHighestStage reaches `stage` (server-checked)
export type Kind = "ack" | "battleVictory" | "goldGained" | "panelOpened" | "realm" | "heroLevel" | "stageCleared"

export type Step = {
	id: string,
	kind: Kind,
	title: string,
	body: string,
	-- Short line shown while a panel is open and the scroll is folded.
	hint: string,
	-- Ordered highlight targets; the first one on screen gets the cinnabar ring. Keys are resolved by
	-- OnboardingUI: "nav:<medallion>", "button:<text prefix>", "wallet:gold", "path:<Gui/Child/...>",
	-- "self:primary" (the scroll's own button).
	targets: { string },
	button: string?,
	panels: { string }?,
	realm: number?,
	level: number?,
	stage: number?,
	-- Coins granted by the server when it completes the step; only allowed on server-checked kinds.
	rewardCoins: number?,
}

export type Facts = {
	highestStage: number,
	maxHeroLevel: number,
}

OnboardingConfig.ATTRIBUTE = "OnboardingStep"
OnboardingConfig.PROFILE_KEY = "onboardingStep"
OnboardingConfig.DONE = 999
OnboardingConfig.FOLDER_NAME = "OnboardingRemotes"
OnboardingConfig.ACTION = "OnboardingAction"

OnboardingConfig.Actions = {
	Complete = "Complete", -- (stepId)
	Skip = "Skip",
}

OnboardingConfig.GUIDE = {
	name = "Elder Shen",
	title = "Wudang Grandmaster",
	spriteKey = "elder_shen",
	image = "rbxassetid://128223295948391",
}

OnboardingConfig.SERVER_KINDS = {
	heroLevel = true,
	stageCleared = true,
} :: { [string]: boolean }

OnboardingConfig.Steps = {
	{
		id = "welcome",
		kind = "ack",
		title = "Welcome to the Jianghu",
		body = "So, the mountain gate opens for you at last. I am Elder Shen. Walk with me a while and I will show you how a sect grows strong.",
		hint = "Elder Shen awaits you.",
		targets = { "self:primary" },
		button = "I am ready",
	},
	{
		id = "watch_battle",
		kind = "battleVictory",
		title = "Watch Your Disciples Fight",
		body = "Your disciples fight on their own, wave after wave. Rest your hands and watch the courtyard until this wave falls.",
		hint = "Watch the wave fall.",
		targets = { "path:MurimArena/Root/StagePanel" },
	},
	{
		id = "collect_gold",
		kind = "goldGained",
		title = "Coins Flow to the Victor",
		body = "Every wave you clear adds Coins to the sect purse, shown here. Coins pay for hero levels and most upgrades, and the idle chest gathers more while you are away.",
		hint = "Clear a wave to fill the purse.",
		targets = { "wallet:gold" },
	},
	{
		id = "upgrade_hero",
		kind = "heroLevel",
		level = 2,
		title = "Train a Hero",
		body = "Coins are for training. Open Heroes and press Level +1 on any hero. A stronger disciple carries the whole squad.",
		hint = "Heroes, then Level +1.",
		targets = { "button:Level +1", "nav:Heroes" },
	},
	{
		id = "clear_stage_1",
		kind = "stageCleared",
		stage = 1,
		rewardCoins = 100,
		title = "Face the Stage Boss",
		body = "Each stage ends with a boss. Press Challenge Boss and win to open the road ahead. I will add 100 Coins to the purse when you do.",
		hint = "Challenge the Stage 1 boss.",
		targets = { "button:Challenge Boss" },
	},
	{
		id = "open_story",
		kind = "panelOpened",
		panels = { "Story", "Storyline" },
		title = "The Story Scroll",
		body = "Our sect has a tale, and bosses you have beaten live on this scroll. Open Story to see every stage, and the chapters of your own.",
		hint = "Open Story.",
		targets = { "nav:Story" },
	},
	{
		id = "first_breakthrough",
		kind = "realm",
		realm = 2,
		title = "Cultivate Your Qi",
		body = "Even now your Qi gathers, breath by breath. When the vessel is full, break through to the next realm and every gain grows greater.",
		hint = "Break through when your Qi is full.",
		targets = { "self:primary" },
		button = "Break Through",
	},
	-- New profiles start with SummoningConfig.STARTER_EDICTS, enough for ten summons. Added before the
	-- last step so the earlier steps keep their index (saved progress and the analytics funnel).
	{
		id = "first_summon",
		kind = "panelOpened",
		panels = { "SummoningHall" },
		title = "Call Heroes to Your Banner",
		body = "A sect is its people. You carry Recruitment Edicts: open Summon and call ten heroes at once. Then put the strongest in your team under Heroes.",
		hint = "Open Summon.",
		targets = { "path:MurimArena/Root/Summon" },
	},
	{
		id = "path_is_yours",
		kind = "ack",
		title = "The Path Is Yours",
		body = "You know the way now. As you rise, the Sect hall and the Alchemy furnace open on the board below. The rest of the jianghu you must find yourself.",
		hint = "Walk your own path.",
		targets = { "path:MurimDock/Board", "self:primary" },
		button = "Walk the path",
	},
} :: { Step }

function OnboardingConfig.getStep(index: number): Step?
	return OnboardingConfig.Steps[index + 1]
end

function OnboardingConfig.isDone(index: number): boolean
	return index < 0 or index >= #OnboardingConfig.Steps
end

-- Saved value -> current index. A missing key auto-skips players who are already past Stage 1.
function OnboardingConfig.sanitize(raw: unknown, highestStage: number): number
	if type(raw) ~= "number" or raw ~= raw then
		return if highestStage >= 1 then OnboardingConfig.DONE else 0
	end
	local index = math.floor(raw)
	if index < 0 or index >= #OnboardingConfig.Steps then
		return OnboardingConfig.DONE
	end
	return index
end

-- Server-checked steps: true when the facts already satisfy the step.
function OnboardingConfig.isSatisfied(step: Step, facts: Facts): boolean
	if step.kind == "stageCleared" then
		return facts.highestStage >= (step.stage or 1)
	elseif step.kind == "heroLevel" then
		return facts.maxHeroLevel >= (step.level or 2)
	end
	return false
end

-- A client report may finish `stepId` only when it is the current step and the step is not server-checked.
function OnboardingConfig.acceptsReport(index: number, stepId: unknown): boolean
	local step = OnboardingConfig.getStep(index)
	return step ~= nil and step.id == stepId and not OnboardingConfig.SERVER_KINDS[step.kind]
end

-- Next index after finishing `index`.
function OnboardingConfig.advance(index: number): number
	local nextIndex = index + 1
	return if OnboardingConfig.isDone(nextIndex) then OnboardingConfig.DONE else nextIndex
end

-- Rewards only ever ride on server-checked steps, so a client can never earn them by reporting.
for _, step in OnboardingConfig.Steps do
	assert(
		step.rewardCoins == nil or OnboardingConfig.SERVER_KINDS[step.kind],
		`onboarding step {step.id}: rewards need a server-checked kind`
	)
end

return OnboardingConfig
