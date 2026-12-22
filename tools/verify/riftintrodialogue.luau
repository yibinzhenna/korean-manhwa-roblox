--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local story = luau.load(fs.readFile("src/ReplicatedStorage/Shared/StoryPrologue.luau"), {
	environment = { Color3 = roblox.Color3 },
})()
assert(story.getSpeaker(story.Prologue[1].speakerId).name == "Gun Park", "Gun Park introduces the Tower")
assert(story.getSpeaker(story.PostSummon[2].speakerId).name == "Gun Park", "Gun Park gives the player their next step")
assert(
	string.find(story.PostSummon[2].text, "I see potential", 1, true),
	"Gun Park acknowledges the player's potential"
)

local source = fs.readFile("src/StarterPlayer/StarterPlayerScripts/DialogueUI.client.luau")
local first = assert(string.find(source, "local function onSummonResult", 1, true))
local last = assert(string.find(source, "local function abandonIntro", first, true))
local hidden = 0
local refs = {
	skip = {
		setVisible = function(visible: boolean)
			assert(not visible, "the reveal should hide the skip control")
			hidden += 1
		end,
	},
	dialogue = { GroupTransparency = 0 },
	scene = { GroupTransparency = 0 },
	screenGui = { Enabled = true },
}
local onSummonResult, currentPhase = luau.load(
	'local phase = "awaitingSummon"\n'
		.. source:sub(first, last - 1)
		.. "return onSummonResult, function() return phase end",
	{
		environment = {
			refs = refs,
			task = {
				spawn = function()
					error("a deferred hide can close the post-recruitment dialogue")
				end,
			},
		},
	}
)()
onSummonResult({ isTutorial = false })
assert(refs.screenGui.Enabled and hidden == 0, "normal rewards must leave the opening flow alone")
onSummonResult({ isTutorial = true })
assert(currentPhase() == "revealing" and hidden == 1, "the tutorial result begins one reveal")
assert(not refs.screenGui.Enabled, "the tutorial dialogue must be hidden before Continue can be clicked")
assert(refs.dialogue.GroupTransparency == 1 and refs.scene.GroupTransparency == 1, "the closing scene can fade in")
refs.screenGui.Enabled = true
onSummonResult({ isTutorial = true })
assert(refs.screenGui.Enabled and hidden == 1, "duplicate tutorial results cannot hide the next phase")
print("riftintrodialogue: Gun Park copy and synchronous recruitment handoff OK")
