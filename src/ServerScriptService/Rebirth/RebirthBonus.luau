--!strict

-- Live Dao Seal multiplier and Dao Tree effects per player, set only by RebirthService. StageService scales
-- idle spoils with `getSpoils` and the idle cap with `getEffect`, CultivationService scales Qi with `getQi`,
-- HeroLineupService scales team stats with `applyToTeam`, and they re-publish through `onChanged`.
-- Kept free of service requires so StageService can read it without a cycle through RebirthService.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BondConfig = require(ReplicatedStorage.BondConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local DaoTreeConfig = require(ReplicatedStorage.DaoTreeConfig)
local RebirthConfig = require(ReplicatedStorage.RebirthConfig)

local RebirthBonus = {}

local multipliers: { [Player]: number } = {}
local effects: { [Player]: DaoTreeConfig.Effects } = {}
local listeners: { (Player) -> () } = {}
local settleListeners: { (Player) -> () } = {}

-- Both saved inputs are present, including the default multiplier and an empty tree.
function RebirthBonus.isLoaded(player: Player): boolean
	return multipliers[player] ~= nil and effects[player] ~= nil
end

function RebirthBonus.get(player: Player): number
	return multipliers[player] or 1
end

function RebirthBonus.set(player: Player, multiplier: number)
	local value = if multiplier == multiplier and multiplier >= 1 and multiplier < math.huge then multiplier else 1
	if (multipliers[player] or 1) == value then
		multipliers[player] = value
		return
	end
	multipliers[player] = value
	for _, listener in listeners do
		task.spawn(listener, player)
	end
end

-- A Dao Tree effect total (see DaoTreeConfig.effects); 0 when the player has none.
function RebirthBonus.getEffect(player: Player, kind: DaoTreeConfig.EffectKind): number
	local owned = effects[player]
	local value: number? = if owned then (owned :: { [string]: number })[kind] else nil
	return if value and value == value and value > 0 and value < math.huge then value else 0
end

-- Idle spoils multiplier: Dao Seals times the tree's idle spoils nodes.
function RebirthBonus.getSpoils(player: Player): number
	return RebirthBonus.get(player) * (1 + RebirthBonus.getEffect(player, "idleSpoils"))
end

-- Qi multiplier from the tree's Qi nodes.
function RebirthBonus.getQi(player: Player): number
	return 1 + RebirthBonus.getEffect(player, "qiRate")
end

-- `listener(player)` runs, without yielding, just before a purchase or respec changes the tree's effects, so
-- what was earned so far is banked at the old rates (StageService settles the idle chest here).
function RebirthBonus.onBeforeTreeChange(listener: (Player) -> ())
	table.insert(settleListeners, listener)
end

-- `settle` = this is a purchase or respec during play, not the tree being loaded: time already passed keeps
-- the old rates. On load it is false, so time spent away earns at the saved tree's rates.
function RebirthBonus.setTree(player: Player, ranks: DaoTreeConfig.Ranks, settle: boolean?)
	if settle then
		for _, listener in settleListeners do
			listener(player)
		end
	end
	local before = effects[player] :: { [string]: number }?
	local after = DaoTreeConfig.effects(ranks)
	effects[player] = after
	for kind, value in after :: { [string]: number } do
		if value ~= (if before then before[kind] else 0) then
			for _, listener in listeners do
				task.spawn(listener, player)
			end
			return
		end
	end
end

function RebirthBonus.clear(player: Player)
	multipliers[player] = nil
	effects[player] = nil
end

function RebirthBonus.onChanged(listener: (Player) -> ())
	table.insert(listeners, listener)
end

-- Scales each hero's ATK/HP/DEF (Dao Seals) and SPD (Dao Tree) in place and recomputes the team totals and CP.
function RebirthBonus.applyToTeam(player: Player, result: BondConfig.TeamResult)
	local multiplier = RebirthBonus.get(player)
	local spd = 1 + RebirthBonus.getEffect(player, "spd")
	if multiplier == 1 and spd == 1 then
		return
	end
	local cp = 0
	local teamStats = result.stats :: any
	for _, stats in result.heroStats do
		local heroStats = stats :: any
		for _, stat in RebirthConfig.SCALED_STATS do
			local before: number = heroStats[stat]
			local after = math.min(math.floor(before * multiplier + 0.5), RebirthConfig.MAX_SCALED_STAT)
			heroStats[stat] = after
			teamStats[stat] += after - before
		end
		local speedBefore: number = heroStats.SPD
		local speedAfter = math.floor(speedBefore * spd + 0.5)
		heroStats.SPD = speedAfter
		teamStats.SPD += speedAfter - speedBefore
		cp += HeroRoster.computeCP(stats)
	end
	result.cp = cp
end

return RebirthBonus
