--!strict

local HeroLineupRemotes = require(script.Parent.Parent.HeroLineupRemotes)
local HeroRoster = require(script.Parent.Parent.HeroRoster)
local HeroUpgradeConfig = require(script.Parent.Parent.HeroUpgradeConfig)
local TowerCampaignConfig = require(script.Parent.TowerCampaignConfig)

export type Kind = "level" | "star" | "ascend" | "awaken"
export type Pin = { heroId: string, kind: Kind }
export type Need = { resource: string, label: string, current: number, required: number }
export type Goal = {
	heroId: string,
	kind: Kind,
	heroName: string,
	title: string,
	status: "progress" | "ready" | "blocked" | "complete" | "unowned",
	needs: { Need },
	missing: Need?,
	panel: string,
	summary: string,
}

type Snapshot = HeroLineupRemotes.Snapshot

local titles: { [Kind]: string } = {
	level = "Level Up",
	star = "Star Up",
	ascend = "Ascend",
	awaken = "Awaken",
}
local kinds: { Kind } = { "level", "star", "ascend", "awaken" }
local GoalTracker = { KINDS = table.freeze(kinds) }

local function validKind(kind: unknown): boolean
	return kind == "level" or kind == "star" or kind == "ascend" or kind == "awaken"
end

local function amount(value: unknown): number
	return if type(value) == "number" and value >= 0 and value < math.huge then value else 0
end

function GoalTracker.availableKinds(_snapshot: Snapshot?, heroId: string): { Kind }
	if not HeroRoster.isHero(heroId) then
		return {}
	end
	local available = { "level", "star", "ascend" } :: { Kind }
	if HeroRoster.getAwakening(heroId) then
		table.insert(available, "awaken")
	end
	return available
end

function GoalTracker.evaluate(snapshot: Snapshot?, won: number?, pin: Pin): Goal?
	if type(pin) ~= "table" or not HeroRoster.isHero(pin.heroId) or not validKind(pin.kind) then
		return nil
	end

	local hero = assert(HeroRoster.getHero(pin.heroId))
	local kind: Kind = pin.kind
	local title = titles[kind]
	local prefix = `{hero.name} · {title}: `
	local goal: Goal = {
		heroId = pin.heroId,
		kind = kind,
		heroName = hero.name,
		title = title,
		status = "ready",
		needs = {},
		panel = "Heroes",
		summary = prefix .. "ready",
	}
	-- Add gates first, then shards, material and Won. The first unmet need owns the jump.
	local function addNeed(resource: string, label: string, current: number, required: number, panel: string)
		local need: Need = { resource = resource, label = label, current = current, required = required }
		table.insert(goal.needs, need)
		if current < required and not goal.missing then
			goal.missing = need
			goal.panel = panel
			goal.status = if panel == "Heroes" then "blocked" else "progress"
			goal.summary = prefix .. `{label} {current}/{required}`
		end
	end

	local state = if snapshot and snapshot.heroes then snapshot.heroes[hero.id] else nil
	local shardValue = if snapshot and snapshot.shards then snapshot.shards[hero.id] else nil
	local shards = amount(shardValue)
	if not state then
		if shardValue ~= nil then
			addNeed("shards", "Shards", shards, HeroRoster.Rarities[hero.rarity].unlockShards, "SummoningHall")
		end
		goal.status = "unowned"
		goal.panel = "SummoningHall"
		goal.summary = prefix .. "fighter locked"
		return goal
	end

	local level = amount(state.level)
	local stars = amount(state.stars)
	local ascension = HeroUpgradeConfig.clampAscension(amount(state.ascension))
	local cap = HeroRoster.getLevelCap(stars, ascension)
	if kind == "level" then
		if level < cap then
			addNeed("won", "Won", amount(won), HeroRoster.getLevelCost(level), "IdleSpoils")
			return goal
		elseif stars < HeroRoster.MAX_STARS or ascension < HeroUpgradeConfig.MAX_ASCENSION then
			addNeed("level cap", "Level cap", cap, level + 1, "Heroes")
			local upgrade = if ascension == HeroUpgradeConfig.MAX_ASCENSION
				then "Star Up"
				elseif stars == HeroRoster.MAX_STARS then "Ascend"
				else "Ascend or Star Up"
			goal.summary = prefix .. `Lv {cap} cap · {upgrade}`
			return goal
		end
	elseif kind == "star" then
		local shardCost, wonCost = HeroRoster.getStarUpCost(math.clamp(math.floor(stars), 1, HeroRoster.MAX_STARS))
		if shardCost and wonCost then
			addNeed("shards", "Shards", shards, shardCost, "SummoningHall")
			addNeed("won", "Won", amount(won), wonCost, "IdleSpoils")
			return goal
		end
	elseif kind == "ascend" then
		local cost = HeroUpgradeConfig.getAscendCost(ascension)
		if cost then
			addNeed("level", "Level", level, cap, "Heroes")
			addNeed("stars", "Stars", stars, HeroUpgradeConfig.getRequiredStars(ascension), "Heroes")
			addNeed("won", "Won", amount(won), cost, "IdleSpoils")
			return goal
		end
	else
		local path = HeroRoster.getAwakening(hero.id)
		if path and not (snapshot and snapshot.awakened and snapshot.awakened[hero.id]) then
			if (path.evolved.stars or 0) > HeroRoster.MAX_STARS then
				addNeed("stars", "Stars", stars, HeroRoster.MAX_STARS, "Heroes")
			end
			if path.requirement then
				local cleared = HeroRoster.canAwaken(hero.id, if snapshot then snapshot.awakeningRequirements else nil)
				addNeed(path.requirement, "Lookism Act 6", if cleared then 1 else 0, 1, "Storyline")
			end
			addNeed("shards", "Shards", shards, path.shardCost, "SummoningHall")
			local materials = if snapshot then snapshot.awakeningMaterials else nil
			local material = TowerCampaignConfig.getMaterial(path.materialId)
			addNeed(
				path.materialId,
				if material then material.name else "Material",
				amount(if materials then materials[path.materialId] else nil),
				path.materialCost,
				"Storyline"
			)
			return goal
		end
	end

	goal.status = "complete"
	goal.summary = prefix .. "complete"
	return goal
end

type Listener = (Pin?) -> ()
local current: Pin? = nil
local listeners: { [() -> ()]: Listener } = {}

local function setPin(pin: Pin?)
	current = if pin then table.freeze(pin) else nil
	for disconnect, listener in table.clone(listeners) do
		if listeners[disconnect] then
			listener(current)
		end
	end
end

function GoalTracker.pin(heroId: string, kind: Kind): boolean
	if not HeroRoster.isHero(heroId) or not validKind(kind) then
		return false
	end
	if not current or current.heroId ~= heroId or current.kind ~= kind then
		setPin({ heroId = heroId, kind = kind })
	end
	return true
end

function GoalTracker.unpin()
	if current then
		setPin(nil)
	end
end

function GoalTracker.getPin(): Pin?
	return current
end

function GoalTracker.onChanged(listener: Listener): () -> ()
	local function disconnect()
		listeners[disconnect] = nil
	end
	listeners[disconnect] = listener
	return disconnect
end

return GoalTracker
