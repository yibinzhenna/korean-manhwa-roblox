--[[
	Headless test of the Sect Rebirth rules (run with Lune from the repo root):

	  lune run tools/verify/rebirth.luau

	RebirthConfig is pure Luau, so it is loaded straight from source. Checks the seal yield (eligibility,
	growth with the stage, the 破境 record bonus, caps), the compounding multiplier against the enemy growth,
	and `sanitize`: safe defaults, clamping of every saved key, and the migration of saves written before
	`bestStage` existed. The live remotes and ProfileSchema.migrate are covered by smoke.luau.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local DaoTree = luau.load(fs.readFile("src/ReplicatedStorage/DaoTreeConfig.luau"), { debugName = "DaoTreeConfig" })()
local Config = luau.load(fs.readFile("src/ReplicatedStorage/RebirthConfig.luau"), {
	debugName = "RebirthConfig",
	environment = {
		script = { Parent = { DaoTreeConfig = "DaoTreeConfig" } },
		require = function(): any
			return DaoTree
		end,
	},
})()
-- BattleConfig needs the Roblox tree to load; the one number used here is read from its source.
local battleSource = fs.readFile("src/ReplicatedStorage/BattleConfig.luau")
local STAGE_ENEMY_GROWTH = tonumber(string.match(battleSource, "STAGE_ENEMY_GROWTH = ([%d%.]+)"))

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function equal(actual: any, expected: any, what: string)
	check(actual == expected, `{what}: got {tostring(actual)}, expected {tostring(expected)}`)
end
local function finite(value: any): boolean
	return type(value) == "number" and value == value and math.abs(value) ~= math.huge
end

-- Yield: nothing below the gate, never shrinking, faster than the old linear rule, capped.
local REQUIRED = Config.REQUIRED_STAGE
equal(Config.stageSeals(REQUIRED - 1), 0, "stage seals below the required stage")
equal(Config.stageSeals(REQUIRED), Config.BASE_SEALS, "stage seals at the required stage")
local previous, previousStep = 0, 0
for stage = REQUIRED, 400 do
	local seals = Config.stageSeals(stage)
	check(seals >= previous, `stage seals drop at stage {stage}`)
	check(seals == math.floor(seals) and seals <= Config.MAX_SEALS_PER_REBIRTH, `stage seals at stage {stage}: {seals}`)
	check(seals >= math.min(1 + (stage - REQUIRED) // 5, 20), `stage {stage} pays less than the old linear rule`)
	previous = seals
end
for _, stage in { 30, 60, 90, 120 } do
	local step = Config.stageSeals(stage) - Config.stageSeals(stage - 30)
	check(step > previousStep, `30 stages up to {stage} add {step} seals, not more than the 30 before`)
	previousStep = step
end
check(Config.stageSeals(90) > 20, "stage 90 pays no more than the old 20-seal cap")
equal(Config.stageSeals(1e9), Config.MAX_SEALS_PER_REBIRTH, "stage seals at an absurd stage")
for _, bad in { 0 / 0, math.huge, -math.huge, -5, "30", {}, false } do
	local ok, seals = pcall(Config.stageSeals, bad)
	check(ok and (seals == 0 or seals == Config.MAX_SEALS_PER_REBIRTH), `stageSeals({tostring(bad)}) is not safe`)
	local okYield, yield = pcall(Config.sealsForRebirth, bad, bad)
	check(okYield and finite(yield.total) and yield.total >= 0, `sealsForRebirth({tostring(bad)}) is not safe`)
end

-- 破境 record: paid once per stage beyond the record, never for ground already covered.
equal(Config.recordSeals(REQUIRED, 0), 0, "record seals at the required stage on a first rebirth")
equal(Config.recordSeals(40, 0), (40 - REQUIRED) * Config.RECORD_SEALS_PER_STAGE, "record seals, first rebirth at 40")
equal(Config.recordSeals(40, 40), 0, "record seals at the record")
equal(Config.recordSeals(39, 40), 0, "record seals below the record")
equal(Config.recordSeals(45, 40), 5 * Config.RECORD_SEALS_PER_STAGE, "record seals 5 stages past the record")
equal(Config.recordSeals(REQUIRED - 1, 0), 0, "record seals below the required stage")
do
	-- Splitting a climb into several rebirths never pays more record seals than one rebirth at the top.
	local oneGo = Config.recordSeals(90, 0)
	local split = Config.recordSeals(30, 0) + Config.recordSeals(60, 30) + Config.recordSeals(90, 60)
	equal(split, oneGo, "record seals of 10 -> 30 -> 60 -> 90 against 10 -> 90")
	local yield = Config.sealsForRebirth(60, 40)
	equal(yield.total, yield.stage + yield.record, "yield total")
	equal(yield.stage, Config.stageSeals(60), "yield stage share")
	equal(Config.sealsForRebirth(REQUIRED - 1, 0).total, 0, "yield below the required stage")
	equal(Config.sealsForRebirth(1e9, 0).total, Config.MAX_SEALS_PER_REBIRTH, "yield cap")
end

-- At the seal cap a rebirth grants nothing, so it must not be offered (it would only reset the run).
equal(Config.sealsGranted(0, 25), 25, "seals granted with room")
equal(Config.sealsGranted(Config.MAX_DAO_SEALS - 4, 25), 4, "seals granted near the cap")
equal(Config.sealsGranted(Config.MAX_DAO_SEALS, 25), 0, "seals granted at the cap")
equal(Config.sealsGranted(1e12, 25), 0, "seals granted past the cap")
equal(Config.sealsGranted(0 / 0, 25), 25, "seals granted for NaN seals")
equal(Config.sealsGranted(10, -3), 0, "seals granted for a negative gain")
do
	local service = fs.readFile("src/ServerScriptService/Rebirth/RebirthService.luau")
	local refuse = string.find(service, "seals = RebirthConfig.sealsGranted(save.daoSeals, seals)", 1, true)
	local reset = string.find(service, "StageService.resetForRebirth(player", 1, true)
	check(
		refuse ~= nil and reset ~= nil and refuse < reset,
		"RebirthService resets the run before checking the seal cap"
	)
end

-- Next milestone: the first later stage that pays more.
for _, stage in { 0, 5, REQUIRED, 33, 60, 89 } do
	local nextStage = Config.nextSealStage(stage)
	check(
		nextStage ~= nil and nextStage > stage and Config.stageSeals(nextStage) > Config.stageSeals(stage),
		`nextSealStage({stage}) = {tostring(nextStage)} does not pay more`
	)
	if nextStage then
		check(
			nextStage - 1 <= stage
				or Config.stageSeals(nextStage - 1) == Config.stageSeals(math.max(stage, REQUIRED - 1)),
			`nextSealStage({stage}) skips an earlier milestone`
		)
	end
end
equal(Config.nextSealStage(1e9), nil, "next milestone at the cap")

-- Multiplier: compounding, never below the old flat rule, finite at the cap, and keeping pace with enemies.
equal(Config.getMultiplier(0), 1, "multiplier with no seals")
for seals = 0, Config.LEGACY.MAX_DAO_SEALS do
	check(
		Config.getMultiplier(seals) >= 1 + seals * 0.05 - 1e-9,
		`{seals} seals are weaker than under the flat +5% rule`
	)
end
check(finite(Config.getMultiplier(Config.MAX_DAO_SEALS)), "multiplier at the seal cap is not finite")
do
	-- The battle readers (AutoBattleService, StorylineService) drop a hero whose stat reaches
	-- BattleConfig.MAX_TEMPLATE_STAT, so scaled stats must be clamped below it, and both readers must use it.
	local limit = tonumber(string.match(battleSource, "MAX_TEMPLATE_STAT = ([%d%.e]+)"))
	check(limit ~= nil and Config.MAX_SCALED_STAT < (limit :: number), "MAX_SCALED_STAT is not below MAX_TEMPLATE_STAT")
	check(Config.getMultiplier(Config.MAX_DAO_SEALS) <= 1e7, "the multiplier at the seal cap is over 1e7")
	-- The strongest hero stat before seals that still fits at the seal cap.
	check(
		Config.MAX_SCALED_STAT / Config.getMultiplier(Config.MAX_DAO_SEALS) >= 1e7,
		"a 1e7 hero stat no longer fits under MAX_SCALED_STAT at the seal cap"
	)
	local techniqueLimit = tonumber(
		string.match(fs.readFile("src/ReplicatedStorage/Shared/Techniques.luau"), "Techniques.MAX_AMOUNT = ([%d%.e]+)")
	)
	check(
		techniqueLimit ~= nil and techniqueLimit >= (limit or math.huge),
		"Techniques.MAX_AMOUNT caps technique damage below what basic attacks can reach"
	)
	for _, path in
		{
			"src/ServerScriptService/AutoBattleService.server.luau",
			"src/ServerScriptService/Storyline/StorylineService.server.luau",
		}
	do
		local source = fs.readFile(path)
		check(
			string.find(source, "value < BattleConfig.MAX_TEMPLATE_STAT", 1, true) ~= nil,
			`{path} does not read lineup stats up to BattleConfig.MAX_TEMPLATE_STAT`
		)
	end
	check(
		string.find(
			fs.readFile("src/ServerScriptService/Rebirth/RebirthBonus.luau"),
			"RebirthConfig.MAX_SCALED_STAT",
			1,
			true
		) ~= nil,
		"RebirthBonus.applyToTeam does not clamp scaled stats"
	)
end
equal(Config.getMultiplier(1e12), Config.getMultiplier(Config.MAX_DAO_SEALS), "multiplier past the seal cap")
equal(Config.getMultiplier(0 / 0), 1, "multiplier of NaN seals")
equal(Config.getMultiplier(-4), 1, "multiplier of negative seals")
do
	local growth = STAGE_ENEMY_GROWTH :: number
	check(type(growth) == "number" and growth > 1, "BattleConfig.STAGE_ENEMY_GROWTH is missing")
	-- A first rebirth from stage 90 must be worth at least 20 stages of enemy growth, not the +535% of old.
	local stages = math.log(Config.getMultiplier(Config.sealsForRebirth(90, 0).total)) / math.log(growth)
	check(stages >= 20, `a first rebirth from stage 90 offsets only {string.format("%.1f", stages)} stages`)
	-- ...and no single rebirth may trivialise the climb that earned it.
	for _, stage in { 30, 60, 90, 150 } do
		local worth = math.log(Config.getMultiplier(Config.sealsForRebirth(stage, 0).total)) / math.log(growth)
		check(worth < stage, `a first rebirth from stage {stage} offsets {string.format("%.1f", worth)} stages`)
	end
end
for _, seals in { 0, 1, 3, 14, 15, 60, 95, 200, 300, Config.MAX_DAO_SEALS } do
	check(Config.MAX_DAO_SEALS >= Config.LEGACY.MAX_DAO_SEALS, "the seal cap is below what legacy saves may hold")
	local text = Config.formatBonus(seals)
	check(
		string.match(text, "^%+%d+%%$") or string.match(text, "^x%d+%.?%d*$") or string.match(text, "^x%d%.%de%d+$"),
		`formatBonus({seals}) reads "{text}"`
	)
	check(#text <= 9, `formatBonus({seals}) is too long for its label: "{text}"`)
end

-- Idle spoils at the seal cap: the chest must stay collectable (the Coin ledger refuses grants over 1e12 and
-- a refused grant leaves the whole chest), and its Spirit Iron must be granted in one call, not one per cache.
do
	local stageSource = fs.readFile("src/ReplicatedStorage/StageConfig.luau")
	local economySource = fs.readFile("src/ServerScriptService/StoryEconomyService.server.luau")
	local potCoins = tonumber(string.match(stageSource, "MAX_POT_COINS = ([%d%.e]+)"))
	local grantLimit = tonumber(string.match(economySource, "local function onGrantCoins.-amount > ([%d%.e]+) then"))
	check(potCoins ~= nil and grantLimit ~= nil, "MAX_POT_COINS or the GrantCoins limit could not be read")
	check((potCoins or 1) <= (grantLimit or 0), "a full idle chest holds more Coins than GrantCoins accepts")
	check(
		string.find(stageSource, "StageConfig.coinsPerCycle(stage), StageConfig.MAX_POT_COINS)", 1, true) ~= nil,
		"StageConfig.extendPot does not stop the chest at MAX_POT_COINS"
	)
	-- Spirit Iron caches must keep filling for the whole cap at the largest multiplier.
	local potCaches = tonumber(string.match(stageSource, "MAX_POT_IRON_CACHES = ([%d%.e]+)"))
	local capSeconds = 8 * 60 * 60
	local cyclesPerCache = tonumber(string.match(stageSource, "IRON_CYCLES_PER_CACHE = (%d+)"))
	local cycleSeconds = tonumber(string.match(stageSource, "CYCLE_SECONDS = (%d+)"))
	check(potCaches and cyclesPerCache and cycleSeconds, "StageConfig cache constants could not be read")
	if potCaches and cyclesPerCache and cycleSeconds then
		local most = capSeconds / cycleSeconds / cyclesPerCache * Config.getMultiplier(Config.MAX_DAO_SEALS)
		check(
			most * 10 <= potCaches,
			`a full chest at the seal cap holds {most} caches, too close to the {potCaches} limit`
		)
		-- Coins: stage 100 for the whole cap must fit under the chest limit.
		local coins = capSeconds / cycleSeconds * (2 + 100) * Config.getMultiplier(Config.MAX_DAO_SEALS)
		check(coins <= (potCoins or 0), `8h at stage 100 at the seal cap earns {coins} Coins, over the chest limit`)
	end
	local service = fs.readFile("src/ServerScriptService/Stages/StageService.luau")
	check(
		string.find(service, "GearService.grantIdleCaches", 1, true) == nil
			and string.find(service, "for _ = 1, rewards.ironCaches", 1, true) == nil,
		"StageService.collect still grants the retired gear material"
	)
	check(
		string.find(stageSource, "readNumber(data.coins, 0, 0, StageConfig.MAX_POT_COINS)", 1, true) ~= nil,
		"StageConfig.sanitizePot does not clamp stored Coins to MAX_POT_COINS"
	)
end

-- Save data: defaults, clamping, and the legacy migration.
local function sanitized(raw: any, count: number, seals: number, best: number, what: string)
	local save = Config.sanitize(raw)
	equal(save.count, count, `{what}: count`)
	equal(save.daoSeals, seals, `{what}: daoSeals`)
	equal(save.bestStage, best, `{what}: bestStage`)
	equal(save.curve, Config.CURVE_VERSION, `{what}: curve`)
	local keys = 0
	for _ in save do
		keys += 1
	end
	equal(keys, 6, `{what}: saved key count`)
	check(type(save.dao) == "table" and type(save.dao.ranks) == "table", `{what}: dao tree missing`)
	check(next(save.dao.ranks) == nil or raw.dao ~= nil, `{what}: dao ranks appeared from nowhere`)
	check(save.runStart >= 0 and save.runStart <= math.max(0, save.bestStage - 1), `{what}: runStart {save.runStart}`)
	-- A second load (and a third) must change nothing: the conversion runs once.
	local again = Config.sanitize(Config.sanitize(save))
	check(
		again.count == save.count
			and again.daoSeals == save.daoSeals
			and again.bestStage == save.bestStage
			and again.curve == save.curve,
		`{what}: a second load changes the save ({save.daoSeals} -> {again.daoSeals} seals)`
	)
end
local CURVE = Config.CURVE_VERSION
do
	local default = Config.createDefault()
	sanitized(default, 0, 0, 0, "default save")
end
for _, raw in { false, 7, "save", {}, { count = "3" }, { 1, 2, 3 } } do
	sanitized(raw, 0, 0, 0, `missing or malformed save ({typeof(raw)})`)
end
sanitized(nil, 0, 0, 0, "nil save")

-- Legacy seals ({ count, daoSeals }, no `curve`) are converted once to the fewest seals that keep the power.
for _, case in { { 0, 0 }, { 1, 1 }, { 20, 15 }, { 200, 50 } } do
	local legacy, expected = case[1], case[2]
	equal(Config.convertLegacySeals(legacy), expected, `{legacy} legacy seals convert to`)
	local first = Config.sanitize({ count = 20, daoSeals = legacy })
	equal(first.daoSeals, expected, `first load of {legacy} legacy seals`)
	local second = Config.sanitize(first)
	equal(second.daoSeals, expected, `second load of {legacy} legacy seals`)
	equal(second.curve, CURVE, `second load of {legacy} legacy seals: curve`)
end
for legacy = 0, Config.LEGACY.MAX_DAO_SEALS do
	local seals = Config.convertLegacySeals(legacy)
	local old = 1 + legacy * Config.LEGACY.BONUS_PER_SEAL
	check(Config.getMultiplier(seals) >= old - 1e-9, `{legacy} legacy seals lose power as {seals} seals`)
	check(
		seals == 0 or Config.getMultiplier(seals - 1) < old - 1e-9,
		`{legacy} legacy seals: {seals} is not the fewest seals that keep the power`
	)
	check(Config.getMultiplier(seals) < old * 1.05 + 1e-9, `{legacy} legacy seals gain more than one seal of power`)
	check(seals <= legacy, `{legacy} legacy seals convert to more seals ({seals})`)
	check(legacy == 0 or seals >= Config.convertLegacySeals(legacy - 1), `conversion is not monotonic at {legacy}`)
end
for _, bad in { 0 / 0, math.huge, -math.huge, -7, "20", {}, false } do
	local ok, seals = pcall(Config.convertLegacySeals, bad)
	check(ok and seals == 0, `convertLegacySeals({tostring(bad)}) is not safe`)
end
equal(Config.convertLegacySeals(1e12), Config.convertLegacySeals(200), "legacy seals past the old cap")
equal(Config.convertLegacySeals(20.9), 15, "fractional legacy seals")

-- Legacy saves: record estimated from the average payout under the old rules (before conversion).
sanitized({ count = 1, daoSeals = 1 }, 1, 1, REQUIRED, "legacy, one rebirth at the gate")
sanitized({ count = 4, daoSeals = 12 }, 4, 10, 20, "legacy, 3 seals a rebirth")
sanitized({ count = 10, daoSeals = 200 }, 10, 50, 105, "legacy, at both old caps")
sanitized({ count = 1000, daoSeals = 200 }, 1000, 50, REQUIRED, "legacy, capped seals over many rebirths")
sanitized({ count = 0, daoSeals = 9 }, 0, 8, 0, "legacy, seals without a rebirth")
sanitized({ count = 3, daoSeals = 0 }, 3, 0, REQUIRED, "legacy, rebirths without seals")
sanitized({ count = 2, daoSeals = 1e12 }, 2, 50, 105, "legacy, seals over the old cap")
sanitized({ count = 2, daoSeals = 20, bestStage = 44 }, 2, 15, 44, "legacy seals with a record already stored")
do
	-- The estimate never credits a record the old rules could not have paid for.
	for count = 1, 12 do
		for seals = count, count * 20 do
			local best = Config.sanitize({ count = count, daoSeals = seals }).bestStage
			check(
				1 + (best - REQUIRED) // 5 <= math.max(1, seals / count),
				`legacy {count} rebirths / {seals} seals: record {best} pays more than the average rebirth did`
			)
		end
	end
end
-- The `curve` marker: only CURVE_VERSION (or later) skips the conversion.
for _, marker in { 0, 1, 1.9, -2, 0 / 0, math.huge, "2", true, {} } do
	local save = Config.sanitize({ count = 5, daoSeals = 200, bestStage = 70, curve = marker })
	equal(save.daoSeals, 50, `curve = {tostring(marker)}: seals are converted`)
	equal(save.curve, CURVE, `curve = {tostring(marker)}: marker after the load`)
end
for _, marker in { CURVE, CURVE + 0.5, CURVE + 3, 1e9 } do
	local save = Config.sanitize({ count = 5, daoSeals = 200, bestStage = 70, curve = marker })
	equal(save.daoSeals, 200, `curve = {marker}: seals are kept`)
	equal(save.curve, CURVE, `curve = {marker}: marker after the load`)
end
-- Current saves and hostile values.
sanitized({ count = 3, daoSeals = 90, bestStage = 61, curve = CURVE }, 3, 90, 61, "current save")
sanitized({ count = 3, daoSeals = 90, bestStage = 0, curve = CURVE }, 3, 90, REQUIRED, "reborn with a zero record")
sanitized({ count = 0, daoSeals = 0, bestStage = 80, curve = CURVE }, 0, 0, 0, "record without a rebirth")
sanitized({ count = 2.9, daoSeals = 7.9, bestStage = 33.9, curve = CURVE }, 2, 7, 33, "fractional values")
sanitized({ count = -1, daoSeals = -1, bestStage = -1, curve = CURVE }, 0, 0, 0, "negative values")
sanitized(
	{ count = 1e12, daoSeals = 1e12, bestStage = 1e12, curve = CURVE },
	Config.MAX_COUNT,
	Config.MAX_DAO_SEALS,
	Config.MAX_STAGE,
	"oversized values"
)
sanitized({ count = 2, daoSeals = math.huge, bestStage = math.huge, curve = CURVE }, 2, 0, REQUIRED, "infinite values")
sanitized({ count = 2, daoSeals = 0 / 0, bestStage = 0 / 0, curve = CURVE }, 2, 0, REQUIRED, "NaN values")
sanitized({ count = 2, daoSeals = 30, bestStage = "55", curve = CURVE }, 2, 30, REQUIRED, "bestStage of the wrong type")
sanitized({ count = 2, daoSeals = 5, bestStage = 40, curve = CURVE, cheat = 1e9 }, 2, 5, 40, "unknown extra key")

if #failures > 0 then
	for _, message in failures do
		print(`FAIL  {message}`)
	end
	print(`sect rebirth: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`sect rebirth: {checks} checks passed`)
