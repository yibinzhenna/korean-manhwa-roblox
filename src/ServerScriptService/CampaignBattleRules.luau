--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local BattleConfig = require(ReplicatedStorage.BattleConfig)

export type RuleId = "boxer_ring_tempo"

local CampaignBattleRules = {}
local BOXER_PRESSURE_DAMAGE_MULTIPLIER = 1.15
local BOXER_RECOVERY_DAMAGE_MULTIPLIER = 1.15

function CampaignBattleRules.attach(battle: BattleConfig.Battle, ruleId: RuleId?)
	if ruleId ~= "boxer_ring_tempo" then
		return
	end

	-- Campaign enemy construction puts the act boss in slot one, including Acts 1–5.
	local boss = battle.byUid.e1
	if not boss or boss.side ~= "enemy" or not boss.isBoss then
		return
	end

	local hooks: BattleConfig.CombatHooks = battle.hooks or {}
	local modifyDamage = hooks.modifyDamage
	hooks.modifyDamage = function(actor, target, amount, isSkill)
		if battle.round > 0 then
			if battle.round % 2 == 1 and actor == boss and target.side == "ally" then
				amount *= BOXER_PRESSURE_DAMAGE_MULTIPLIER
			elseif battle.round % 2 == 0 and target == boss and actor.side == "ally" then
				amount *= BOXER_RECOVERY_DAMAGE_MULTIPLIER
			end
		end
		-- Scale before the passive hook, which can split damage with a backline guard.
		return if modifyDamage then modifyDamage(actor, target, amount, isSkill) else amount
	end
	battle.hooks = hooks
end

return CampaignBattleRules
