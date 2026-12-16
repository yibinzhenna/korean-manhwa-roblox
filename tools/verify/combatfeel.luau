--[[
	Headless test of the combat feel rules (run with Lune from the repo root):

	  lune run tools/verify/combatfeel.luau

	Shared/CombatFeel is pure Luau (no Roblox APIs), so it is loaded straight from source. Checks the
	damage tiers, what a blow does to the screen (hit-stop window, knockback, shake, flash), that
	ReduceMotion and a closed intro gate switch the right things off, the damage-number styles and their
	on-screen size, burst stacking, banner variants and the caps of the effect pools.
	Drawing (the banner's hanzi, the pooled labels on the field, the stamp) is covered by smoke.luau.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local Feel = luau.load(fs.readFile("src/ReplicatedStorage/Shared/CombatFeel.luau"), { debugName = "CombatFeel" })()
local Techniques =
	luau.load(fs.readFile("src/ReplicatedStorage/Shared/Techniques.luau"), { debugName = "Techniques" })()
local CastStyles = luau.load(fs.readFile("src/StarterPlayer/StarterPlayerScripts/SignatureCastStyles.luau"), {
	debugName = "SignatureCastStyles",
})()
local VFX = luau.load(fs.readFile("src/ReplicatedStorage/CombatVFXConfig.luau"), {
	debugName = "CombatVFXConfig",
	environment = {
		Color3 = roblox.Color3,
		script = { Parent = { HeroRoster = {} } },
		require = function(module: any)
			return module
		end,
	},
})()

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function equal(actual: any, expected: any, what: string)
	check(actual == expected, `{what}: got "{tostring(actual)}", expected "{tostring(expected)}"`)
end

local function blow(overrides: { [string]: any }?): any
	local value = { kind = "hit", amount = 10, maxHp = 1000, crit = false, boss = false, kill = false, final = false }
	for key, entry in overrides or {} do
		value[key] = entry
	end
	return value
end
local PLAY = { reduceMotion = false, gateOpen = true, speed = 1 }
local STILL = { reduceMotion = true, gateOpen = true, speed = 1 }
local GATED = { reduceMotion = false, gateOpen = false, speed = 1 }

-- Signature art is selected by the authoritative actor id, technique id and kind.
local signatures = {
	lin_mei = { motif = "plum", kind = "strike" },
	elder_shen = { motif = "taiji", kind = "heal" },
	tang_lian = { motif = "pear", kind = "sweep" },
}
for id, technique in Techniques.ByHero do
	local style = CastStyles.resolve(id, id, technique.kind, false)
	local expected = signatures[id]
	if expected then
		equal(style and style.motif, expected.motif, `{id} signature motif`)
		equal(style and style.kind, expected.kind, `{id} signature matches the server technique`)
		equal(CastStyles.resolve(id, "other", technique.kind, false), nil, `{id} with a different technique id`)
		equal(CastStyles.resolve(id, id, "stun", false), nil, `{id} with a different kind`)
		equal(CastStyles.resolve(id, id, technique.kind, true), nil, `{id} as a boss uses the fallback`)
		if style then
			local normal = CastStyles.timing(style, 1, false)
			local fast = CastStyles.timing(style, 3, false)
			for _, rate in { 1, 3 } do
				for _, reduceMotion in { false, true } do
					local timing = CastStyles.timing(style, rate, reduceMotion)
					check(timing.anticipation >= 0.045 and timing.release >= 0.045, `{id} tells last at {rate}x`)
					check(timing.anticipation + timing.release < 0.45 / rate, `{id} lands before the next action`)
					check(timing.impact >= 0.12, `{id} impact stays visible at {rate}x`)
					equal(timing.move, not reduceMotion, `{id} movement at {rate}x, ReduceMotion={reduceMotion}`)
					local moving = CastStyles.timing(style, rate, false)
					equal(
						timing.anticipation + timing.release,
						moving.anticipation + moving.release,
						`{id} impact beat`
					)
				end
			end
			check(fast.anticipation < normal.anticipation and fast.release < normal.release, `{id} speeds up at 3x`)
		end
	else
		equal(style, nil, `{id} keeps the generic cast`)
	end
end
for id in signatures do
	check(Techniques.ByHero[id] ~= nil, `{id} has an authoritative technique`)
end
equal(CastStyles.resolve(nil, "lin_mei", "strike", false), nil, "missing actor id keeps the generic cast")
equal(CastStyles.resolve("lin_mei", nil, "strike", false), nil, "missing technique id keeps the generic cast")

-- Tier selection: share of max HP, lifted by crit / skill / kill.
equal(Feel.tier(blow()), 1, "graze (1% of max HP)")
equal(Feel.tier(blow({ amount = 80 })), 2, "8% of max HP")
equal(Feel.tier(blow({ amount = 199 })), 2, "just under 20%")
equal(Feel.tier(blow({ amount = 200 })), 3, "20% of max HP")
equal(Feel.tier(blow({ amount = 450 })), 4, "45% of max HP")
equal(Feel.tier(blow({ amount = 99999 })), 4, "overkill stays at the top tier")
equal(Feel.tier(blow({ crit = true })), 2, "a crit lifts a graze one tier")
equal(Feel.tier(blow({ amount = 450, crit = true })), 4, "a crit never passes the top tier")
equal(Feel.tier(blow({ kind = "skill" })), 3, "a skill hit is at least tier 3")
equal(Feel.tier(blow({ kill = true })), 2, "a kill is at least tier 2")
equal(Feel.tier(blow({ kill = true, final = true })), 4, "the blow that ends the fight is the top tier")
equal(Feel.tier(blow({ kind = "heal", amount = 900, crit = true })), 1, "heals are always tier 1")
equal(Feel.tier(blow({ maxHp = 0 })), 1, "zero max HP")
equal(Feel.tier(blow({ amount = 0 / 0 })), 1, "nan damage")
equal(Feel.tier(blow({ amount = -50 })), 1, "negative damage")
equal(Feel.tier(blow({ amount = math.huge })), 1, "infinite damage")
check(#Feel.KNOCKBACK_PIXELS == Feel.MAX_TIER, "one knockback distance per tier")
check(#Feel.SHAKE_PIXELS == Feel.MAX_TIER, "one shake strength per tier")
for tier = 2, Feel.MAX_TIER do
	check(Feel.KNOCKBACK_PIXELS[tier] >= Feel.KNOCKBACK_PIXELS[tier - 1], `knockback grows with tier {tier}`)
	check(Feel.SHAKE_PIXELS[tier] >= Feel.SHAKE_PIXELS[tier - 1], `shake grows with tier {tier}`)
end
check(Feel.SHAKE_FINAL_PIXELS <= 12, "even the last blow is a small shake")

-- Impact: hit-stop only on crits / skills / boss blows, always 40-80ms.
local plain = Feel.impact(blow({ amount = 100 }), PLAY)
equal(plain.hitStop, 0, "a normal hit does not freeze")
equal(plain.flash, "crimson", "a solid normal hit flashes crimson")
equal(plain.knockback, Feel.KNOCKBACK_PIXELS[2], "tier 2 knockback")
equal(plain.shake, Feel.SHAKE_PIXELS[2], "tier 2 shake")
local graze = Feel.impact(blow(), PLAY)
equal(graze.flash, "tint", "a graze only tints")
equal(graze.knockback, 0, "a graze does not knock back")
equal(graze.shake, 0, "a graze does not shake")
for _, speed in { 1, 2, 3, 0, 0 / 0, 50 } do
	for name, case in
		{
			crit = blow({ crit = true }),
			skill = blow({ kind = "skill" }),
			boss = blow({ boss = true }),
			["skill crit kill"] = blow({ kind = "skill", crit = true, kill = true, final = true, amount = 900 }),
		}
	do
		local result = Feel.impact(case, { reduceMotion = false, gateOpen = true, speed = speed })
		check(
			result.hitStop >= 0.04 and result.hitStop <= 0.08,
			`{name} hit-stop at speed {speed} is {result.hitStop}s, outside 40-80ms`
		)
	end
end
equal(Feel.impact(blow({ crit = true }), PLAY).flash, "white", "a crit flashes white")
equal(Feel.impact(blow({ kind = "skill" }), PLAY).flash, "white", "a skill hit flashes white")
equal(
	Feel.impact(blow({ kill = true, final = true }), PLAY).shake,
	Feel.SHAKE_FINAL_PIXELS,
	"the last blow shakes hardest"
)
check(
	Feel.impact(blow({ kind = "skill" }), { reduceMotion = false, gateOpen = true, speed = 3 }).hitStop
		<= Feel.impact(blow({ kind = "skill" }), PLAY).hitStop,
	"hit-stop does not grow at 3x"
)
local heal = Feel.impact(blow({ kind = "heal", amount = 500 }), PLAY)
check(heal.hitStop == 0 and heal.shake == 0 and heal.knockback == 0 and heal.flash == "none", "heals have no impact")

-- ReduceMotion: no freeze, knockback, shake or white flash, for any blow; a soft tint remains.
-- Intro gate closed: nothing at all.
for _, kind in { "hit", "skill" } do
	for _, crit in { false, true } do
		for _, boss in { false, true } do
			for _, final in { false, true } do
				local case = blow({ kind = kind, crit = crit, boss = boss, kill = final, final = final, amount = 600 })
				local name = `{kind} crit={crit} boss={boss} final={final}`
				local still = Feel.impact(case, STILL)
				equal(still.hitStop, 0, `ReduceMotion hit-stop ({name})`)
				equal(still.knockback, 0, `ReduceMotion knockback ({name})`)
				equal(still.shake, 0, `ReduceMotion shake ({name})`)
				equal(still.flash, "tint", `ReduceMotion flash ({name})`)
				local gated = Feel.impact(case, GATED)
				equal(gated.hitStop, 0, `closed gate hit-stop ({name})`)
				equal(gated.knockback, 0, `closed gate knockback ({name})`)
				equal(gated.shake, 0, `closed gate shake ({name})`)
				equal(gated.flash, "none", `closed gate flash ({name})`)
			end
		end
	end
end
equal(
	Feel.impact(blow({ crit = true }), { reduceMotion = true, gateOpen = false, speed = 1 }).flash,
	"none",
	"gate wins"
)

-- Each strike reads as a small set of directional cuts, or one stationary mark in ReduceMotion.
for id, style in VFX.Styles do
	local cuts = VFX.impactCuts(style.shape, false)
	local still = VFX.impactCuts(style.shape, true)
	check(#cuts >= 2 and #cuts <= 3, `{id}: animated impacts need 2–3 cuts`)
	check(#still == 1 and still[1] == cuts[1], `{id}: reduced motion retains the lead cut only`)
	for _, cut in cuts do
		check(cut.length > 0 and cut.length <= 1 and math.abs(cut.angle) <= 45, `{id}: cut geometry is bounded`)
	end
end
check(VFX.MAX_ARCS_PER_ACTION <= 5 and VFX.MAX_ACTIVE_EFFECTS <= 18, "webtoon impacts retain the arena budgets")
check(VFX.duration(VFX.Timing.SLASH_SECONDS, 3) >= 0.09, "3x impacts are still readable")
equal(VFX.Callouts.crit.text, "CRITICAL!", "critical hit caption is English")
equal(VFX.Callouts.ultimate.text, "FINISHER!", "finisher caption is English")
equal(VFX.SkillCaptions.boss, "BOSS", "boss caption is English")
equal(VFX.SkillCaptions.hero, "SKILL", "hero skill caption is English")

-- Damage numbers.
local normal = Feel.numberStyle("hit", false, false)
local crit = Feel.numberStyle("hit", true, false)
local healed = Feel.numberStyle("heal", true, false)
equal(normal.color, "cream", "normal numbers are cream")
equal(crit.color, "gold", "crit numbers are gold")
equal(healed.color, "jade", "heal numbers are jade")
equal(healed.prefix, "+", "heals carry a plus")
check(crit.size > normal.size, "crit numbers are larger")
check(crit.punch > 1, "crit numbers punch in")
equal(normal.punch, 1, "normal numbers do not punch")
equal(Feel.numberStyle("hit", true, true).punch, 1, "no punch under ReduceMotion")
equal(Feel.numberStyle("skill", true, false).color, "gold", "skill crits are gold")
-- 相剋 countered hits carry a mark and, when not a crit, their own colour.
equal(Feel.COUNTER_MARK, "!", "the counter mark")
check(string.find(Feel.COUNTER_MARK, "^[\32-\126]+$") ~= nil, "the numeral font has no hanzi: the mark must be ASCII")
equal(normal.suffix, "", "a plain hit has no mark")
equal(crit.suffix, "", "a plain crit has no mark")
for _, kind in { "hit", "skill" } do
	local countered = Feel.numberStyle(kind, false, false, true)
	equal(countered.suffix, Feel.COUNTER_MARK, `countered {kind} carries the mark`)
	equal(countered.color, "ember", `countered {kind} is ember`)
	equal(countered.size, normal.size, `countered {kind} keeps the normal size`)
	local counteredCrit = Feel.numberStyle(kind, true, false, true)
	equal(counteredCrit.suffix, Feel.COUNTER_MARK, `countered {kind} crit carries the mark`)
	equal(counteredCrit.color, "gold", `countered {kind} crit stays gold`)
end
equal(Feel.numberStyle("heal", false, false, true).suffix, "", "a heal is never marked")
equal(Feel.numberStyle("hit", false, false, false).color, "cream", "counter = false is a plain hit")
do
	local fx = fs.readFile("src/StarterPlayer/StarterPlayerScripts/CombatFeelFX.luau")
	local arena = fs.readFile("src/StarterPlayer/StarterPlayerScripts/MurimArenaUI.client.luau")
	check(string.find(fx, "ember = rgb(", 1, true) ~= nil, "CombatFeelFX has no ember colour")
	check(string.find(fx, ".. style.suffix", 1, true) ~= nil, "CombatFeelFX must draw the mark")
	check(
		string.find(arena, "BattleConfig.counterMultiplier(actor.snapshot.faction, view.snapshot.faction) > 1", 1, true)
			~= nil,
		"the arena must mark hits by the same counter ring the server uses"
	)
	check(string.find(arena, "hit.amount, hit.crit, countered)", 1, true) ~= nil, "the arena must pass the mark on")
end
for kind, size in Feel.NUMBER_SIZE do
	check(size >= Feel.MIN_TEXT_PIXELS, `{kind} number is under {Feel.MIN_TEXT_PIXELS}px by design`)
	for _, arena in { 1, 0.75, 0.5, 0.3, 0.26 } do
		for _, phone in { false, true } do
			local pixels = Feel.screenPixels(size, arena, phone)
			check(pixels >= 15, `{kind} number is {pixels}px on screen at arena scale {arena}`)
		end
	end
	check(
		Feel.screenPixels(size, 0.5, true) > Feel.screenPixels(size, 1, false),
		`{kind} number is bigger on a phone than on desktop`
	)
end
equal(Feel.textScale(1, false), 1, "desktop text is not scaled")
equal(Feel.textScale(2, false), 1, "a large arena never shrinks text")
check(Feel.textScale(0, true) <= Feel.MAX_TEXT_SCALE, "zero arena scale")
check(Feel.textScale(0 / 0, false) == 1, "nan arena scale")
check(Feel.textScale(0.01, true) <= Feel.MAX_TEXT_SCALE, "text scale is bounded")
equal(Feel.formatAmount(1234567.9), "1,234,567", "millions")
equal(Feel.formatAmount(999), "999", "no separator under 1,000")
equal(Feel.formatAmount(100000), "100,000", "no leading separator")
equal(Feel.formatAmount(0 / 0), "0", "nan amount")
equal(Feel.formatAmount(-5), "0", "negative amount")

-- Stacking: a burst on one target never puts two numbers in one place.
local taken: { [string]: boolean } = {}
for index = 0, Feel.STACK_SLOTS - 1 do
	local x, y = Feel.stackOffset(index)
	local key = `{x},{y}`
	check(not taken[key], `stack slot {index} overlaps another at {key}`)
	taken[key] = true
	check(math.abs(x) <= 40 and y <= 0 and y >= -60, `stack slot {index} strays to {key}`)
end
do
	local x, y = Feel.stackOffset(0)
	check(x == 0 and y == 0, "the first number sits over the unit")
	local wrapX, wrapY = Feel.stackOffset(Feel.STACK_SLOTS)
	check(wrapX == 0 and wrapY == 0, "stack slots wrap")
	local badX, badY = Feel.stackOffset(0 / 0)
	check(badX == 0 and badY == 0, "nan stack index")
end

-- Banners.
equal(Feel.bannerKind("ally", false), "hero", "hero skill banner")
equal(Feel.bannerKind("enemy", true), "boss", "boss skill banner is blood lotus")
equal(Feel.bannerKind("enemy", false), "boss", "enemy skill banner is blood lotus")
equal(Feel.bannerSeconds(1), 1, "the banner lasts a second at 1x")
for _, speed in { 1, 2, 3, 0 / 0, 100 } do
	local shown = Feel.bannerSeconds(speed)
	check(shown >= 0.7 and shown <= 1.1, `banner lasts {shown}s at speed {speed}`)
end
check(Feel.BANNER_HANZI_SIZE >= 26, "banner hanzi is at least 26px")

-- Technique flourishes: at most three a second, from a small pool. The meter stays visible on a phone.
check(1 / Feel.FLOURISH_MIN_GAP <= 3, "flourishes can start more than three times a second")
check(Feel.MAX_FLOURISHES >= 5 and Feel.MAX_FLOURISHES <= 10, "flourish pool covers a squad and stays small")
equal(Feel.flourishAllowed(10, 0 / 0), true, "the first flourish plays")
equal(Feel.flourishAllowed(10.2, 10), false, "a flourish 0.2s after another is dropped")
equal(Feel.flourishAllowed(10.4, 10), true, "a flourish after the gap plays")
equal(Feel.flourishAllowed(0 / 0, 10), false, "nan clock")
for _, arena in { 2, 1, 0.75, 0.5, 0.42, 0.3 } do
	local pixels = Feel.meterHeight(arena) * arena
	check(pixels >= Feel.METER_MIN_SCREEN_PIXELS, `energy meter is {pixels}px on screen at arena scale {arena}`)
end
equal(Feel.meterHeight(1), Feel.METER_PIXELS, "desktop meter is thin")
-- Boss telegraph: a full crimson pulse (two swells) stays under 3 Hz; the copy is what the plaque shows.
check(1 / (Feel.TELEGRAPH_PULSE_SECONDS * 2) <= 3, "the telegraph pulses faster than 3 Hz")
equal(Feel.TELEGRAPH.hanzi, "蓄勢", "telegraph hanzi")
equal(Feel.SECOND_FORM.hanzi, "二重", "second form hanzi")
equal(Feel.STAMPS.broken.hanzi, "破", "interrupt stamp hanzi")
equal(Feel.STAMPS.broken.text, "Staggered!", "stagger stamp text")
equal(Feel.STAMPS.resisted.hanzi, "抗", "resisted stamp hanzi")
equal(Feel.STAMPS.resisted.text, "Resisted", "resisted stamp text")
check(Feel.meterHeight(0 / 0) == Feel.METER_PIXELS and Feel.meterHeight(0) == Feel.METER_PIXELS, "meter guards")
equal(Feel.STAMPS.wave.hanzi, "波", "wave stamp hanzi")
equal(Feel.STAMPS.wave.text, "Wave Cleared", "wave stamp text")

-- Pool caps: sized for ten units trading blows, and never past capacity.
check(Feel.MAX_NUMBERS >= 10 and Feel.MAX_NUMBERS <= 32, "number pool covers ten units and stays small")
check(Feel.MAX_SPARKS <= 12 and Feel.MAX_WASHES <= 16, "spark and wash pools stay small")
check(Feel.MAX_WASHES >= Feel.WASHES_PER_KILL * 2, "two units can dissolve at once")
do
	local pool = Feel.newPool(3)
	local held = {}
	for index = 1, 3 do
		local slot, token, stolen = pool.acquire(false)
		check(slot ~= nil and not stolen, `slot {index} of 3 is free`)
		held[index] = { slot = slot, token = token }
	end
	equal(pool.inUse, 3, "pool is full")
	check(
		held[1].slot ~= held[2].slot and held[2].slot ~= held[3].slot and held[1].slot ~= held[3].slot,
		"slots differ"
	)
	equal((pool.acquire(false)), nil, "a full pool hands out nothing")
	equal(pool.inUse, 3, "a refused claim changes nothing")

	-- Stealing reuses the oldest slot, and the old claim can no longer release it.
	local slot, token, stolen = pool.acquire(true)
	equal(slot, held[1].slot, "the oldest slot is stolen")
	equal(stolen, true, "steal is reported")
	equal(pool.inUse, 3, "stealing never passes capacity")
	equal(pool.holds(held[1].slot, held[1].token), false, "the stolen claim is void")
	equal(pool.release(held[1].slot, held[1].token), false, "a stale release is ignored")
	equal(pool.inUse, 3, "a stale release frees nothing")
	equal(pool.holds(slot, token), true, "the new claim holds")
	equal(pool.release(slot, token), true, "the new claim releases")
	equal(pool.release(slot, token), false, "a double release is ignored")
	equal(pool.inUse, 2, "one slot is free again")
	check((pool.acquire(false)) ~= nil, "the freed slot is handed out")

	pool.reset()
	equal(pool.inUse, 0, "reset empties the pool")
	equal(pool.release(held[2].slot, held[2].token), false, "claims from before a reset are void")
	equal(pool.inUse, 0, "a void release after reset changes nothing")

	-- A long fight: 5,000 claims against a pool of 3 never exceed it.
	local peak = 0
	for _ = 1, 5000 do
		pool.acquire(true)
		peak = math.max(peak, pool.inUse)
	end
	equal(peak, 3, "peak use over 5,000 claims")

	local empty = Feel.newPool(0)
	equal((empty.acquire(true)), nil, "an empty pool hands out nothing, even when stealing")
end

print(`combatfeel: {checks} checks`)
if #failures > 0 then
	print(`combatfeel: {#failures} failure(s)`)
	for _, message in failures do
		print("  " .. message)
	end
	process.exit(1)
end
print("combatfeel: OK")
