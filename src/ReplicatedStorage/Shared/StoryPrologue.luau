--!strict

export type Speaker = {
	name: string,
	channel: string,
	accentColor: Color3,
}

export type Beat = {
	speakerId: string,
	text: string,
}

local StoryPrologue = {
	CHAPTER_TITLE = "Manhwa Rift Tower",
	CHAPTER_SUBTITLE = "First Signal",
	TUTORIAL_ACTION_TEXT = "Activate Recruitment",
}

local speakers: { [string]: Speaker } = {
	gun = {
		name = "Gun Park",
		channel = "RIFT COMMS",
		accentColor = Color3.fromRGB(115, 220, 255),
	},
	terminal = {
		name = "Tower Terminal",
		channel = "SYSTEM",
		accentColor = Color3.fromRGB(176, 164, 255),
	},
}

StoryPrologue.Prologue = {
	{
		speakerId = "gun",
		text = "You made it out of the subway. Stay close and watch that first gate.",
	},
	{
		speakerId = "terminal",
		text = "Seven worlds connected. The first gate opens onto a boxing ring.",
	},
	{
		speakerId = "gun",
		text = "The bell's already ringing. Get a squad together before you cross.",
	},
} :: { Beat }

StoryPrologue.TutorialPrompt = {
	speakerId = "terminal",
	text = "Activate recruitment to open your fighter and squad options.",
} :: Beat

StoryPrologue.PostSummon = {
	{
		speakerId = "terminal",
		text = "Recruitment online. Use Edicts in Summon to recruit more fighters.",
	},
	{
		speakerId = "gun",
		text = "Pick a starter. When you're ready, open More, then Tower and Storyline.",
	},
} :: { Beat }

function StoryPrologue.getSpeaker(speakerId: string): Speaker
	return speakers[speakerId] or speakers.terminal
end

return StoryPrologue
