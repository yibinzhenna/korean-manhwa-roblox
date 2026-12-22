--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")

local HoldToConfirm = luau.load(fs.readFile("src/ReplicatedStorage/Shared/HoldToConfirm.luau"))()
local checks = 0
local function check(condition: boolean, message: string)
	checks += 1
	assert(condition, message)
end

local hold = HoldToConfirm.newHold()
check(not HoldToConfirm.stepHold(hold, 5), "an unpressed plaque must never fire")
HoldToConfirm.press(hold)
check(not HoldToConfirm.stepHold(hold, 0.4) and math.abs(hold.progress - 0.4) < 1e-6, "0.4s hold should be 40%")
check(not HoldToConfirm.stepHold(hold, 0.5), "0.9s hold must not fire")
HoldToConfirm.release(hold)
check(hold.progress == 0 and not hold.held, "releasing empties the ring")
check(not HoldToConfirm.stepHold(hold, 2), "a released plaque must not fire")
HoldToConfirm.press(hold)
local fired = 0
for _ = 1, 90 do
	if HoldToConfirm.stepHold(hold, 1 / 60) then
		fired += 1
	end
end
check(fired == 1 and hold.fired and hold.progress == 1, "a 1s hold fires exactly once")
HoldToConfirm.press(hold)
check(not HoldToConfirm.stepHold(hold, 5), "a fired plaque cannot fire again until reset")
HoldToConfirm.resetHold(hold)
HoldToConfirm.press(hold)
check(
	not HoldToConfirm.stepHold(hold, 0.99) and HoldToConfirm.stepHold(hold, 0.02),
	"reset plaque needs a fresh full hold"
)

for _, removed in
	{
		"src/StarterPlayer/StarterPlayerScripts/PrologueCinematic.luau",
		"src/StarterPlayer/StarterPlayerScripts/DialogueUI.client.luau",
		"src/ReplicatedStorage/Shared/PrologueArt.luau",
	}
do
	check(not fs.isFile(removed), removed .. " still loads at arena entry")
end

print(`arena entry and the story skip hold: {checks} checks passed`)
