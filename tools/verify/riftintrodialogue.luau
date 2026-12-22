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
local function section(first: string, last: string): string
	local from = assert(string.find(source, first, 1, true))
	local to = assert(string.find(source, last, from, true))
	return source:sub(from, to - 1)
end

local function fixture()
	local hidden, requests, postSummons = 0, 0, 0
	local enabled = true
	local timeouts: { () -> () } = {}
	local deferred: { () -> () } = {}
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
	local request, receipt, closed, phase = luau.load(
		[[
			local phase = "tutorial"
			local isTyping = false
			local latestPrologueCompleted = true
			local tutorialRequestIssued = false
		]]
			.. section("local function onTutorialSummonClicked", "local function abandonIntro")
			.. section("local function onSummonAnimationClosed", "local function guarded")
			.. "return onTutorialSummonClicked, onSummonResult, onSummonAnimationClosed, function() return phase end",
		{
			environment = {
				refs = refs,
				TUTORIAL_RESPONSE_TIMEOUT = 5,
				setActionButtonEnabled = function(_, value: boolean)
					enabled = value
				end,
				RemotesModule = {
					RequestTutorialSummon = "RequestTutorialSummon",
					GetRemote = function(name: string)
						assert(name == "RequestTutorialSummon", "already-completed prologue needs no other request")
						return {
							FireServer = function()
								requests += 1
							end,
						}
					end,
				},
				runPostSummon = function()
					postSummons += 1
				end,
				abandonIntro = error,
				task = {
					delay = function(seconds: number, callback: () -> ())
						assert(seconds == 5, "the retry timeout is five seconds")
						table.insert(timeouts, callback)
					end,
					spawn = function(callback: () -> ())
						table.insert(deferred, callback)
					end,
				},
			},
		}
	)()
	return {
		request = request,
		receipt = receipt,
		closed = closed,
		phase = phase,
		refs = refs,
		timeouts = timeouts,
		deferred = deferred,
		state = function()
			return hidden, enabled, requests, postSummons
		end,
	}
end

for _, delayed in { false, true } do
	local run = fixture()
	run.receipt({ isTutorial = true })
	assert(run.phase() == "tutorial" and run.refs.screenGui.Enabled, "unsolicited receipts must be ignored")
	run.request()
	assert(run.phase() == "awaitingSummon" and select(3, run.state()) == 1, "activation makes one request")
	run.receipt({ isTutorial = false })
	assert(run.phase() == "awaitingSummon" and run.refs.screenGui.Enabled, "a normal recruit leaves the tutorial alone")

	if delayed then
		run.timeouts[1]()
		assert(run.phase() == "tutorial" and select(2, run.state()), "the timeout restores the retry button")
	end
	run.receipt({ isTutorial = true })
	assert(run.phase() == "revealing" and run.state() == 1, "the authorized receipt begins one reveal")
	assert(#run.deferred == 0 and not run.refs.screenGui.Enabled, "the dialogue is hidden synchronously")
	assert(
		run.refs.dialogue.GroupTransparency == 1 and run.refs.scene.GroupTransparency == 1,
		"the next scene can fade in"
	)
	run.receipt({ isTutorial = true })
	run.closed(false)
	assert(run.state() == 1 and #run.deferred == 0, "duplicate receipt and regular close cannot advance the reveal")

	run.closed(true)
	run.closed(true)
	assert(run.phase() == "postSummon" and #run.deferred == 1, "only one continuation is queued")
	run.deferred[1]()
	assert(select(4, run.state()) == 1, "the continuation runs once")
	assert(select(3, run.state()) == 1, "the receipt never issues another recruitment request")
end

print("riftintrodialogue: Gun Park copy, timely and delayed recruitment, and one-time handoff OK")
