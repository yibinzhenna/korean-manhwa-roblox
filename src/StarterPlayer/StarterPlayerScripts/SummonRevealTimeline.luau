--!strict

local Timeline = {}

local SEAL_TIME = 0.42
local CARD_TIME = 0.20
local STAGGER = 0.075

export type Plan = {
	sealTime: number,
	duration: number,
	starts: { number },
}

function Timeline.plan(count: number, instant: boolean): Plan
	local starts: { number } = {}
	for index = 1, count do
		starts[index] = if instant then 0 else SEAL_TIME + (index - 1) * STAGGER
	end
	return {
		sealTime = if instant then 0 else SEAL_TIME,
		duration = if instant or count == 0 then 0 else starts[count] + CARD_TIME,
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
	local unit = if cost == 1 then "Edict" else "Edicts"
	return `{bannerName} · {cost} {unit} spent · {edictsLeft} left · {pityScope} Pity {pity}/{pityThreshold}`
end

return Timeline
