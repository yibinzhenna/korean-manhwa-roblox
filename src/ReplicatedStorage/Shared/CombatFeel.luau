--!strict

--[[
	Combat feel rules for the 5v5 arena: how hard a blow reads on screen. Pure Luau (no Roblox APIs), so
	tools/verify/combatfeel.luau runs it headless; StarterPlayerScripts/CombatFeelFX draws what it decides.

	Display only. Every input is something the server already sent (BattleAction hits, unit snapshots);
	nothing here feeds back into combat, rewards or saved data.

	  tier(blow)             damage tier 1-4 from the share of max HP removed, lifted by crit / skill / kill
	  impact(blow, context)  hit-stop, knockback, shake and flash for that tier (all still under ReduceMotion,
	                         all silent before the intro gate opens)
	  numberStyle / textScale / stackOffset   floating damage numerals
	  bannerKind / bannerSeconds              skill banner variants
	  flourishAllowed / meterHeight           technique flourish pacing, Inner Energy meter size
	  newPool(capacity)                       fixed-size slot pool behind every pooled effect
]]

local CombatFeel = {}

export type Blow = {
	kind: "hit" | "heal" | "skill",
	amount: number,
	maxHp: number,
	crit: boolean,
	-- The blow was struck by a boss.
	boss: boolean,
	-- The blow felled its target; `final` when that ended the fight (a boss, or the last of a side).
	kill: boolean,
	final: boolean,
}

export type Context = {
	reduceMotion: boolean,
	-- False until Shared/IntroGate opens: nothing plays over the prologue or Elder Shen's welcome.
	gateOpen: boolean,
	speed: number,
}

export type Flash = "none" | "tint" | "crimson" | "white"

export type Impact = {
	tier: number,
	hitStop: number,
	knockback: number,
	shake: number,
	flash: Flash,
}

export type NumberKind = "normal" | "crit" | "heal"

export type NumberStyle = {
	kind: NumberKind,
	color: "cream" | "gold" | "jade" | "ember",
	-- Design pixels; CombatFeelFX multiplies by textScale so the size on screen never drops below it.
	size: number,
	-- Scale the numeral starts at before it settles to 1 (1 = no punch).
	punch: number,
	prefix: string,
	-- "!" on a hit that landed on the sect the attacker counters (相剋), else "".
	suffix: string,
}

export type BannerKind = "hero" | "boss"

-- Share of the target's max HP that lifts a blow to tier 2, 3 and 4.
CombatFeel.TIER_SHARES = { 0.08, 0.2, 0.45 }
CombatFeel.MAX_TIER = 4

-- Per tier: knockback and shake in arena pixels. Tier 1 (a graze) moves nothing.
CombatFeel.KNOCKBACK_PIXELS = { 0, 6, 10, 14 }
CombatFeel.SHAKE_PIXELS = { 0, 2, 4, 7 }
CombatFeel.SHAKE_FINAL_PIXELS = 9
-- Hit-stop: only crits, skill hits and boss blows freeze the fighters, always inside this window.
CombatFeel.HIT_STOP_MIN = 0.04
CombatFeel.HIT_STOP_MAX = 0.08
CombatFeel.HIT_STOP_CRIT = 0.05
CombatFeel.HIT_STOP_BOSS = 0.06
CombatFeel.HIT_STOP_SKILL = 0.08
CombatFeel.KNOCKBACK_RETURN_SECONDS = 0.16
CombatFeel.FLASH_SECONDS = 0.22

-- Pool sizes: every effect is built once at mount and reused, so a fight creates no Instances.
CombatFeel.MAX_NUMBERS = 24
CombatFeel.MAX_SPARKS = 8
CombatFeel.MAX_WASHES = 12
CombatFeel.WASHES_PER_KILL = 3

CombatFeel.MIN_TEXT_PIXELS = 15
-- Follows the numeral of a hit on the sect the attacker counters. Plain ASCII: the numeral font has no hanzi.
CombatFeel.COUNTER_MARK = "!"
CombatFeel.NUMBER_SIZE = { normal = 24, crit = 34, heal = 24 }
CombatFeel.PHONE_NUMBER_BOOST = 1.15
CombatFeel.CRIT_PUNCH = 1.6
CombatFeel.MAX_TEXT_SCALE = 4
CombatFeel.NUMBER_SECONDS = 0.75
CombatFeel.NUMBER_RISE_PIXELS = 38
-- Numbers on one target fan out over these columns and climb a row each lap, so bursts stay readable.
CombatFeel.STACK_COLUMNS = { 0, -30, 30, -15, 15 }
CombatFeel.STACK_ROW_PIXELS = 20
CombatFeel.STACK_SLOTS = 10

CombatFeel.BANNER_SECONDS = 1
CombatFeel.BANNER_MIN_SECONDS = 0.7
CombatFeel.BANNER_HANZI_SIZE = 40
CombatFeel.STAMP_SECONDS = 1.1
CombatFeel.DISSOLVE_SECONDS = 0.42

-- Signature technique flourishes: pooled marks over the targets, one flourish per cast and never more
-- than three a second (photosensitivity), however fast the battle runs.
CombatFeel.MAX_FLOURISHES = 6
CombatFeel.FLOURISH_SECONDS = 0.6
CombatFeel.FLOURISH_MIN_GAP = 0.34
-- Inner Energy meter under a hero's HP bar: thin, but never under this many pixels on screen.
CombatFeel.METER_PIXELS = 5
CombatFeel.METER_MIN_SCREEN_PIXELS = 4

CombatFeel.STAMPS = {
	wave = { hanzi = "波", text = "Wave Cleared" },
	stage = { hanzi = "勝", text = "Victory" },
	-- A stun staggered a boss that was gathering force: its technique will land weakened.
	broken = { hanzi = "破", text = "Staggered!" },
	-- A stun met a steadfast unit and did not take.
	resisted = { hanzi = "抗", text = "Resisted" },
}

-- Boss telegraph: the warning plaque while a boss gathers force, and the one-time second-form banner.
CombatFeel.TELEGRAPH = { hanzi = "蓄勢", text = "Gathering Force" }
CombatFeel.SECOND_FORM = { hanzi = "二重", text = "Second Form" }
-- One swell of the crimson pulse (meter and vignette); a full cycle is two swells, well under 3 Hz.
CombatFeel.TELEGRAPH_PULSE_SECONDS = 0.8

local function finite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Damage tier 1 (graze) to 4 (devastating). Heals are always tier 1: they never shake or freeze.
function CombatFeel.tier(blow: Blow): number
	if blow.kind == "heal" then
		return 1
	end
	local share = 0
	if finite(blow.amount) and finite(blow.maxHp) and blow.maxHp > 0 then
		share = math.max(0, blow.amount) / blow.maxHp
	end
	local tier = 1
	for index, threshold in CombatFeel.TIER_SHARES do
		if share >= threshold then
			tier = index + 1
		end
	end
	if blow.crit then
		tier += 1
	end
	if blow.kind == "skill" then
		tier = math.max(tier, 3)
	end
	if blow.final then
		tier = CombatFeel.MAX_TIER
	elseif blow.kill then
		tier = math.max(tier, 2)
	end
	return math.clamp(tier, 1, CombatFeel.MAX_TIER)
end

local function speedOf(context: Context): number
	return if finite(context.speed) then math.max(1, context.speed) else 1
end

local STILL: Impact = { tier = 1, hitStop = 0, knockback = 0, shake = 0, flash = "none" }

-- What one blow does to the screen. Before the intro gate opens nothing plays; under ReduceMotion there is
-- no freeze, no knockback, no shake and no white flash, only a soft tint on the unit that was struck.
function CombatFeel.impact(blow: Blow, context: Context): Impact
	if not context.gateOpen or blow.kind == "heal" then
		return STILL
	end
	local tier = CombatFeel.tier(blow)
	if context.reduceMotion then
		return { tier = tier, hitStop = 0, knockback = 0, shake = 0, flash = "tint" }
	end
	local hitStop = 0
	if blow.kind == "skill" then
		hitStop = CombatFeel.HIT_STOP_SKILL
	elseif blow.boss then
		hitStop = CombatFeel.HIT_STOP_BOSS
	elseif blow.crit then
		hitStop = CombatFeel.HIT_STOP_CRIT
	end
	if hitStop > 0 then
		-- Shorter at 2x / 3x, never outside the 40-80ms window.
		hitStop = math.clamp(hitStop / speedOf(context) ^ 0.5, CombatFeel.HIT_STOP_MIN, CombatFeel.HIT_STOP_MAX)
	end
	local flash: Flash = "tint"
	if blow.crit or blow.kind == "skill" then
		flash = "white"
	elseif tier >= 2 then
		flash = "crimson"
	end
	return {
		tier = tier,
		hitStop = hitStop,
		knockback = CombatFeel.KNOCKBACK_PIXELS[tier],
		shake = if blow.final then CombatFeel.SHAKE_FINAL_PIXELS else CombatFeel.SHAKE_PIXELS[tier],
		flash = flash,
	}
end

function CombatFeel.numberStyle(
	kind: "hit" | "heal" | "skill",
	crit: boolean,
	reduceMotion: boolean,
	counter: boolean?
): NumberStyle
	local suffix = if counter == true then CombatFeel.COUNTER_MARK else ""
	if kind == "heal" then
		return {
			kind = "heal",
			color = "jade",
			size = CombatFeel.NUMBER_SIZE.heal,
			punch = 1,
			prefix = "+",
			suffix = "",
		}
	elseif crit then
		return {
			kind = "crit",
			color = "gold",
			size = CombatFeel.NUMBER_SIZE.crit,
			punch = if reduceMotion then 1 else CombatFeel.CRIT_PUNCH,
			prefix = "",
			suffix = suffix,
		}
	end
	return {
		kind = "normal",
		color = if counter == true then "ember" else "cream",
		size = CombatFeel.NUMBER_SIZE.normal,
		punch = 1,
		prefix = "",
		suffix = suffix,
	}
end

-- UIScale for text drawn inside the arena, which is itself scaled by `arenaScale` (under 1 on a phone).
-- Cancels a shrinking arena so a numeral of design size S is at least S pixels on screen, and adds a
-- little more on phones.
function CombatFeel.textScale(arenaScale: number, phone: boolean): number
	local arena = if finite(arenaScale) and arenaScale > 0 then arenaScale else 1
	local scale = math.max(1, 1 / arena)
	if phone then
		scale *= CombatFeel.PHONE_NUMBER_BOOST
	end
	return math.min(scale, CombatFeel.MAX_TEXT_SCALE)
end

-- Pixels on screen of a `size` numeral after both scales.
function CombatFeel.screenPixels(size: number, arenaScale: number, phone: boolean): number
	local arena = if finite(arenaScale) and arenaScale > 0 then arenaScale else 1
	return size * arena * CombatFeel.textScale(arena, phone)
end

-- Offset (in number-holder pixels) of the `index`-th live number on one target, counted from 0.
function CombatFeel.stackOffset(index: number): (number, number)
	local columns = CombatFeel.STACK_COLUMNS
	local slot = if finite(index) then math.floor(math.max(0, index)) % CombatFeel.STACK_SLOTS else 0
	local row = slot // #columns
	return columns[slot % #columns + 1], -row * CombatFeel.STACK_ROW_PIXELS
end

-- "12,345" for a damage numeral; anything that is not a finite number reads as 0.
function CombatFeel.formatAmount(amount: number): string
	local whole = if finite(amount) then math.floor(math.max(0, amount)) else 0
	local formatted = string.reverse((string.gsub(string.reverse(tostring(whole)), "(%d%d%d)", "%1,")))
	return (string.gsub(formatted, "^,", ""))
end

-- Boss skills get the darker blood-lotus banner; hero techniques the crimson-lacquer one.
function CombatFeel.bannerKind(side: string, isBoss: boolean): BannerKind
	if isBoss or side == "enemy" then
		return "boss"
	end
	return "hero"
end

-- About a second at 1x; a little shorter at 2x / 3x but always long enough to read.
function CombatFeel.bannerSeconds(speed: number): number
	local s = if finite(speed) then math.max(1, speed) else 1
	return math.max(CombatFeel.BANNER_MIN_SECONDS, CombatFeel.BANNER_SECONDS * (1 - 0.15 * (s - 1)))
end

-- True when a flourish may start `now`, given when the last one started (both in seconds).
function CombatFeel.flourishAllowed(now: number, last: number): boolean
	if not finite(now) then
		return false
	end
	return last ~= last or now - last >= CombatFeel.FLOURISH_MIN_GAP
end

-- Height in arena pixels of the Inner Energy meter, so it stays visible when the arena shrinks on a phone.
function CombatFeel.meterHeight(arenaScale: number): number
	local arena = if finite(arenaScale) and arenaScale > 0 then arenaScale else 1
	local height = math.max(CombatFeel.METER_PIXELS, math.ceil(CombatFeel.METER_MIN_SCREEN_PIXELS / arena))
	return math.min(height, CombatFeel.METER_PIXELS * CombatFeel.MAX_TEXT_SCALE)
end

-- Slot pool ---------------------------------------------------------------------------------------------

export type Pool = {
	capacity: number,
	inUse: number,
	-- Returns a slot and its claim token, or nil when the pool is full and `steal` is not set. With
	-- `steal` the oldest live slot is handed over (`stolen` true) so the newest effect always shows.
	acquire: (steal: boolean?) -> (number?, number, boolean),
	-- Frees `slot` if `token` is still its current claim; a stale release (the slot was stolen) is ignored.
	release: (slot: number, token: number) -> boolean,
	holds: (slot: number, token: number) -> boolean,
	reset: () -> (),
}

function CombatFeel.newPool(capacity: number): Pool
	local size = math.max(0, math.floor(capacity))
	local free: { number } = {}
	local order: { number } = {} -- live slots, oldest first
	local tokens: { number } = table.create(size, 0)
	local pool = { capacity = size, inUse = 0 } :: Pool

	local function fill()
		table.clear(free)
		table.clear(order)
		for slot = size, 1, -1 do
			table.insert(free, slot)
		end
		pool.inUse = 0
	end
	fill()

	function pool.acquire(steal: boolean?): (number?, number, boolean)
		local slot = table.remove(free)
		local stolen = false
		if not slot then
			if not steal or #order == 0 then
				return nil, 0, false
			end
			slot = table.remove(order, 1)
			stolen = true
		end
		local claimed = slot :: number
		tokens[claimed] += 1
		table.insert(order, claimed)
		pool.inUse = #order
		return claimed, tokens[claimed], stolen
	end

	function pool.holds(slot: number, token: number): boolean
		return tokens[slot] == token and table.find(order, slot) ~= nil
	end

	function pool.release(slot: number, token: number): boolean
		if tokens[slot] ~= token then
			return false
		end
		local index = table.find(order, slot)
		if not index then
			return false
		end
		table.remove(order, index)
		table.insert(free, slot)
		pool.inUse = #order
		return true
	end

	function pool.reset()
		for slot = 1, size do
			tokens[slot] += 1
		end
		fill()
	end

	return pool
end

return CombatFeel
