--!strict

local Timeline = {}

local RIFT_FLASH = 0.11
local SEAL_TIME = 0.21
local CARD_TIME = 0.15
local STAGGER = 0.043

export type Plan = {
	sealTime: number,
	flashTime: number,
	peakTime: number,
	summaryTime: number,
	duration: number,
	starts: { number },
}

function Timeline.plan(count: number, instant: boolean): Plan
	local starts: { number } = {}
	local animated = not instant and count > 0
	for index = 1, count do
		starts[index] = if instant then 0 else SEAL_TIME + (index - 1) * STAGGER
	end
	local peakTime = if animated then starts[count] + CARD_TIME else 0
	local summaryTime = if not animated then 0 elseif count > 1 then peakTime + 0.12 else 0.49
	return {
		sealTime = if instant then 0 else SEAL_TIME,
		flashTime = if animated then RIFT_FLASH else 0,
		peakTime = peakTime,
		summaryTime = summaryTime,
		duration = if animated then summaryTime + 0.045 else 0,
		starts = starts,
	}
end

function Timeline.cardProgress(plan: Plan, index: number, elapsed: number): number
	if elapsed >= plan.duration then
		return 1
	end
	return math.clamp((elapsed - plan.starts[index]) / CARD_TIME, 0, 1)
end

function Timeline.summary<T>(pulls: { T }, reward: (T) -> (boolean, number)): string
	local newCount, duplicates, shards = 0, 0, 0
	for _, pull in pulls do
		local isNew, shardsGained = reward(pull)
		if isNew then
			newCount += 1
		else
			duplicates += 1
			shards += shardsGained
		end
	end
	return `{newCount} new · {duplicates} {if duplicates == 1 then "duplicate" else "duplicates"} · +{shards} {if shards
			== 1
		then "shard"
		else "shards"}`
end

function Timeline.receipt(
	bannerName: string,
	cost: number,
	edictsLeft: number,
	pity: number,
	pityThreshold: number,
	pityScope: string
): string
	local unit = if cost == 1 then "Ticket" else "Tickets"
	return `{bannerName} · {cost} {unit} spent · {edictsLeft} left · {pityScope} Pity {pity}/{pityThreshold}`
end

return Timeline
