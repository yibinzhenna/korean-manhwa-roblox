--!strict

local HoldToConfirm = {}
HoldToConfirm.HOLD_SECONDS = 1

export type Hold = {
	seconds: number,
	held: boolean,
	progress: number,
	fired: boolean,
}

function HoldToConfirm.newHold(seconds: number?): Hold
	return { seconds = seconds or HoldToConfirm.HOLD_SECONDS, held = false, progress = 0, fired = false }
end

function HoldToConfirm.press(hold: Hold)
	if not hold.fired then
		hold.held = true
	end
end

function HoldToConfirm.release(hold: Hold)
	hold.held = false
	if not hold.fired then
		hold.progress = 0
	end
end

-- Lets the plaque be used again (the next scene).
function HoldToConfirm.resetHold(hold: Hold)
	hold.held = false
	hold.progress = 0
	hold.fired = false
end

-- Returns true on the one step that completes the hold.
function HoldToConfirm.stepHold(hold: Hold, dt: number): boolean
	if hold.fired or not hold.held then
		return false
	end
	hold.progress = math.min(1, hold.progress + math.max(dt, 0) / hold.seconds)
	if hold.progress >= 1 then
		hold.fired = true
		hold.held = false
		return true
	end
	return false
end

return HoldToConfirm
