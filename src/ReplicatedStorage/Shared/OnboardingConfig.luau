--!strict

-- The arena guide: the step list, remote names and the pure progress rules shared by
-- OnboardingService (server, authoritative) and OnboardingUI (client, presentation only).
--
-- Progress is one integer, saved as the optional profile key `onboardingStep` and mirrored to the Player
-- attribute `OnboardingStep`: 0..#Steps-1 = index of the current step (0-based), DONE = finished or skipped.
-- A profile without the key belongs to a new player (0) unless they already cleared Stage 1 (DONE).

local OnboardingConfig = {}

-- How a step is completed.
--   ack            the player presses the guide's button (client report, never rewarded)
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
	-- Short line shown while a panel is open and the guide is folded.
	hint: string,
	-- Ordered highlight targets; the first one on screen gets the focus ring. Keys are resolved by
	-- OnboardingUI: "nav:<medallion>", "button:<text prefix>", "wallet:gold", "path:<Gui/Child/...>",
	-- "self:primary" (the guide's own button).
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
	heroId = "char_0001",
	title = "Arena Guide",
	-- Set to an rbxassetid:// URI if a dedicated guide portrait is uploaded.
	portraitAsset = nil,
} :: { heroId: string, title: string, portraitAsset: string? }

OnboardingConfig.SERVER_KINDS = {
	heroLevel = true,
	stageCleared = true,
} :: { [string]: boolean }

OnboardingConfig.Steps = {
	{
		id = "welcome",
		kind = "ack",
		title = "Your First Fight",
		body = "You're here to fight. Start by watching your lineup.",
		hint = "Meet your arena guide.",
		targets = { "self:primary" },
		button = "I'm Ready",
	},
	{
		id = "watch_battle",
		kind = "battleVictory",
		title = "Watch Your Heroes Fight",
		body = "Your heroes fight automatically. Watch the next wave. Pay attention to who goes down first.",
		hint = "Wait for a wave clear.",
		targets = { "path:MurimArena/Root/StagePanel" },
	},
	{
		id = "collect_gold",
		kind = "goldGained",
		title = "Earn Coins",
		body = "Clearing waves earns Coins for hero levels and upgrades. Your idle chest earns Coins while you're away.",
		hint = "Clear a wave to earn Coins.",
		targets = { "wallet:gold" },
	},
	{
		id = "upgrade_hero",
		kind = "heroLevel",
		level = 2,
		title = "Train a Hero",
		body = "Open Heroines and press Level +1 to train any hero.",
		hint = "Open Heroines and press Level +1.",
		targets = { "button:Level +1", "nav:Heroines" },
	},
	{
		id = "clear_stage_1",
		kind = "stageCleared",
		stage = 1,
		rewardCoins = 100,
		title = "Face the Stage Boss",
		body = "Press Challenge Boss and win to unlock the next stage and earn 100 bonus Coins.",
		hint = "Challenge the Stage 1 boss.",
		targets = { "button:Challenge Boss" },
	},
	{
		id = "open_story",
		kind = "panelOpened",
		panels = { "Story", "Storyline" },
		title = "Explore the Stages",
		body = "Open Stages to see which bosses you've beaten and what comes next.",
		hint = "Open Stages.",
		targets = { "path:MurimArena/Root/StagePanel/TutorialStages" },
	},
	{
		id = "first_breakthrough",
		kind = "realm",
		realm = 2,
		title = "First Breakthrough",
		body = "Qi builds over time. When the meter fills, press Break Through to boost your gains.",
		hint = "Press Break Through when Qi is full.",
		targets = { "self:primary" },
		button = "Break Through",
	},
	-- New profiles start with SummoningConfig.STARTER_EDICTS, enough for ten summons. Added before the
	-- last step so the earlier steps keep their index (saved progress and the analytics funnel).
	{
		id = "first_summon",
		kind = "panelOpened",
		panels = { "SummoningHall" },
		title = "Recruit More Heroes",
		body = "Open Summon to recruit with Recruitment Edicts. Then add your recruits to your lineup in Heroines.",
		hint = "Open Summon.",
		targets = { "path:MurimArena/Root/Summon" },
	},
	{
		id = "path_is_yours",
		kind = "ack",
		title = "The Next Chapter",
		body = "Your lineup is ready. Open More, then Tower, to battle through Manhwa Worlds.",
		hint = "Your next chapter is waiting.",
		targets = { "path:MurimDock/Board", "self:primary" },
		button = "Finish Tutorial",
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
