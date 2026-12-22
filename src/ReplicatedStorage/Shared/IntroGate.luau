--!strict

--[[
	One gate for "the player is actually in the game": the prologue film and Elder Shen's opening scene are
	over (played, skipped, or never shown to a returning player) and his welcome scroll has been answered.
	The idle arena fights from the moment the player joins, so anything that should wait for the intro
	(combat SFX, background music) reads this gate instead of checking the intro screens itself.

	Inputs:  STORY_DONE_ATTRIBUTE  set once by DialogueUI when its opening scene has nothing left to show.
	         OnboardingConfig.ATTRIBUTE  server-owned step; 0 is the welcome scroll, anything later is play.
	         ABORTED_ATTRIBUTE  set by DialogueUI when the intro broke and was cleared away; opens the gate
	         by itself, so a failed intro never leaves the player in silence.
	Output:  ATTRIBUTE on the local Player, kept current by IntroGate.watch (AudioManager starts it).
]]

local OnboardingConfig = require(script.Parent.OnboardingConfig)

local IntroGate = {}

IntroGate.ATTRIBUTE = "MurimIntroFinished"
IntroGate.STORY_DONE_ATTRIBUTE = "MurimStoryIntroDone"
IntroGate.ABORTED_ATTRIBUTE = "MurimIntroAborted"
-- The arena is playable as soon as the guide step is known.
IntroGate.FIRST_PLAY_STEP = 0

function IntroGate.isFinished(storyDone: unknown, onboardingStep: unknown): boolean
	return storyDone == true and type(onboardingStep) == "number" and onboardingStep >= IntroGate.FIRST_PLAY_STEP
end

function IntroGate.isOpen(player: Player): boolean
	return player:GetAttribute(IntroGate.ATTRIBUTE) == true
end

-- Client only. Publishes ATTRIBUTE now and whenever an input changes.
function IntroGate.watch(player: Player)
	local function update()
		local finished = player:GetAttribute(IntroGate.ABORTED_ATTRIBUTE) == true
			or IntroGate.isFinished(
				player:GetAttribute(IntroGate.STORY_DONE_ATTRIBUTE),
				player:GetAttribute(OnboardingConfig.ATTRIBUTE)
			)
		if IntroGate.isOpen(player) ~= finished then
			player:SetAttribute(IntroGate.ATTRIBUTE, finished)
		end
	end
	player:GetAttributeChangedSignal(IntroGate.STORY_DONE_ATTRIBUTE):Connect(update)
	player:GetAttributeChangedSignal(IntroGate.ABORTED_ATTRIBUTE):Connect(update)
	player:GetAttributeChangedSignal(OnboardingConfig.ATTRIBUTE):Connect(update)
	update()
end

return IntroGate
