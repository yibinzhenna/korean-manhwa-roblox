--!strict

local TowerCampaignConfig = require(script.Parent.TowerCampaignConfig)

type Tier = "normal" | TowerCampaignConfig.ReplayDifficulty

export type Milestone = {
	badgeText: string,
	subtitle: string,
	tier: Tier,
	accent: Color3,
	strokeThickness: number,
	audioCue: string,
	animate: boolean,
}

-- Only interpret the server's result for the attempted stage. Progress and rewards stay server-owned.
local function evaluate(result: any, stage: any, reducedMotion: boolean): Milestone?
	if type(result) ~= "table" or result.campaign ~= "tower" or result.outcome ~= "victory" then
		return nil
	end
	local bossAct = TowerCampaignConfig.ACTS_PER_WORLD
	if
		type(stage) ~= "table"
		or type(stage.id) ~= "string"
		or type(stage.worldId) ~= "string"
		or stage.actNumber ~= bossAct
		or stage.isWorldBoss ~= true
		or result.stageId ~= stage.id
		or (result.worldId ~= nil and result.worldId ~= stage.worldId)
	then
		return nil
	end
	local world = TowerCampaignConfig.getWorld(stage.worldId)
	local boss = if world then world.stages[bossAct] else nil
	if not world or not boss or boss.id ~= stage.id then
		return nil
	end

	local difficulty = result.towerDifficulty
	local tier: Tier
	local tierName: string
	if difficulty == nil and result.firstClear == true and result.towerTierFirstClear == nil then
		tier = "normal"
		tierName = "Normal"
	elseif
		(difficulty == "hard" or difficulty == "nightmare")
		and result.firstClear == false
		and result.towerTierFirstClear == true
	then
		tier = difficulty
		tierName = TowerCampaignConfig.ReplayDifficultyNames[difficulty]
	else
		return nil
	end

	return {
		badgeText = "BOSS CLEARED · FIRST CLEAR",
		subtitle = `{boss.name} · {tierName}`,
		tier = tier,
		accent = world.accent,
		strokeThickness = 2,
		audioCue = "boss_clear",
		animate = not reducedMotion,
	}
end

return { evaluate = evaluate }
