--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local client = "src/StarterPlayer/StarterPlayerScripts/"
local replicated = "src/ReplicatedStorage/"
local sources = {
	vfx = fs.readFile(client .. "CombatVFX.luau"),
	feel = fs.readFile(client .. "CombatFeelFX.luau"),
	arena = fs.readFile(client .. "MurimArenaUI.client.luau"),
}

local function load(source: string, name: string, environment: { [string]: any }): any
	return luau.load(source, { debugName = name, environment = environment })()
end

local function module(path: string, environment: { [string]: any }?): any
	return load(fs.readFile(path), path, environment or {})
end

local function resolve(value: any): any
	return value
end

local shared = {
	UITheme = module(replicated .. "Shared/UITheme.luau", {
		Color3 = roblox.Color3,
		Font = roblox.Font,
		Enum = roblox.Enum,
	}),
	CombatFeel = module(replicated .. "Shared/CombatFeel.luau"),
	IntroGate = {
		isOpen = function()
			return true
		end,
	},
	Viewport = {
		onChanged = function() end,
		isPhone = function()
			return false
		end,
		insets = function()
			return { left = 0, right = 0 }
		end,
		size = function()
			return roblox.Vector2.new(844, 390)
		end,
	},
}
local config = module(replicated .. "CombatVFXConfig.luau", {
	Color3 = roblox.Color3,
	script = { Parent = { HeroRoster = {} } },
	require = resolve,
})
local signatureStyles = module(client .. "SignatureCastStyles.luau")
local settingsSource = fs.readFile(replicated .. "Shared/ClientSettings.luau")

local function fixture(code: typeof(sources))
	local now = 0
	local timers: { { at: number, run: () -> () } } = {}
	local function delay(seconds: number, run: (...any) -> (), ...: any)
		local args = table.pack(...)
		table.insert(timers, {
			at = now + seconds,
			run = function()
				run(table.unpack(args, 1, args.n))
			end,
		})
	end
	local function advance(seconds: number)
		local finish = now + seconds
		while true do
			local index, earliest = nil, math.huge
			for i, timer in timers do
				if timer.at <= finish and timer.at < earliest then
					index, earliest = i, timer.at
				end
			end
			if not index then
				break
			end
			now = earliest
			table.remove(timers, index).run()
		end
		now = finish
	end

	local attributes: { [string]: any } = {}
	local listeners: { [string]: () -> () } = {}
	local writes: { string } = {}
	local player = {}
	function player:GetAttribute(key: string): any
		return attributes[key]
	end
	function player:SetAttribute(key: string, value: any)
		table.insert(writes, key)
		if attributes[key] ~= value then
			attributes[key] = value
			local listener = listeners[key]
			if listener then
				listener()
			end
		end
	end
	function player:GetAttributeChangedSignal(key: string)
		return {
			Connect = function(_, callback: () -> ())
				listeners[key] = callback
			end,
		}
	end

	local audio: { string } = {}
	local tweenLog: { { target: any, goals: any } } = {}
	local services = {
		Players = { LocalPlayer = player },
		GuiService = { ReducedMotionEnabled = false },
		ReplicatedStorage = {
			Shared = table.clone(shared) :: any,
			AudioConfig = {
				BGM_MUTED_ATTRIBUTE = "BgmMuted",
				SFX_MUTED_ATTRIBUTE = "SfxMuted",
				cue = function(cue: string)
					table.insert(audio, cue)
				end,
			},
			CombatVFXConfig = config,
		},
		TweenService = {
			Create = function(_, target: any, duration: number, goals: { [string]: any })
				local completed: (() -> ())? = nil
				local token = 0
				return {
					Completed = {
						Once = function(_, callback: () -> ())
							completed = callback
						end,
					},
					Play = function()
						token += 1
						local playing = token
						table.insert(tweenLog, { target = target, goals = goals })
						delay(duration, function()
							if playing == token then
								for key, value in goals do
									target[key] = value
								end
								if completed then
									completed()
								end
							end
						end)
					end,
					Cancel = function()
						token += 1
					end,
					Pause = function()
						token += 1
					end,
					Destroy = function() end,
				}
			end,
		},
	}
	local parent: { [string]: any } = {
		WaitForChild = function() end,
		SignatureCastStyles = signatureStyles,
	}
	local allocated = 0
	local environment = {
		game = {
			GetService = function(_, name: string)
				return (services :: any)[name]
			end,
		},
		require = resolve,
		script = { Parent = parent },
		Instance = {
			new = function(class: string)
				allocated += 1
				return roblox.Instance.new(class)
			end,
		},
		TweenInfo = {
			new = function(duration: number)
				return duration
			end,
		},
		os = {
			clock = function()
				return now
			end,
		},
		task = {
			delay = delay,
			spawn = function(run: () -> ())
				local thread = coroutine.create(run)
				local function resume()
					local success, seconds = coroutine.resume(thread)
					assert(success, seconds)
					if coroutine.status(thread) ~= "dead" then
						delay(seconds, resume)
					end
				end
				resume()
			end,
			wait = coroutine.yield,
		},
	}
	for _, key in
		{ "UDim", "UDim2", "Vector2", "Color3", "ColorSequence", "NumberSequence", "NumberSequenceKeypoint", "Enum" }
	do
		(environment :: any)[key] = (roblox :: any)[key]
	end

	local settings = load(settingsSource, "ClientSettings", environment)
	services.ReplicatedStorage.Shared.ClientSettings = settings
	local vfx = load(code.vfx, "CombatVFX", environment)
	parent.CombatVFX = vfx
	local feel = load(code.feel, "CombatFeelFX", environment)
	local screen = roblox.Instance.new("Frame")
	local field = roblox.Instance.new("Frame")
	field.Parent = screen
	feel.mount(field, 150)
	local figure = roblox.Instance.new("CanvasGroup")
	figure.Parent = field
	figure.Position = roblox.UDim2.fromScale(0.25, 0.65)
	figure.GroupColor3 = roblox.Color3.new(1, 1, 1)
	return {
		vfx = vfx,
		feel = feel,
		screen = screen,
		field = field,
		figure = figure,
		vfxLayer = assert(field:FindFirstChild("CombatVFX")),
		feelLayer = assert(field:FindFirstChild("CombatFeel")),
		advance = advance,
		now = function()
			return now
		end,
		allocated = function()
			return allocated
		end,
		tweenLog = tweenLog,
		audio = audio,
		player = player,
		settings = settings,
		environment = environment,
		writes = writes,
		guiService = services.GuiService,
	}
end

local style = config.Styles.wudang
local at = roblox.UDim2.fromScale(0.65, 0.65)
local blow = { kind = "skill", amount = 50, maxHp = 100, crit = true, boss = false, kill = false, final = false }
type Fixture = typeof(fixture(sources))

local function visible(parent: any, name: string): number
	local count = 0
	for _, child in parent:GetChildren() do
		if child.Name == name and child.Visible then
			count += 1
		end
	end
	return count
end

local function strike(f: Fixture)
	f.vfx.strike({
		style = style,
		from = f.figure.Position,
		facing = 1,
		hits = { { at = at, amount = 50, crit = true } },
		crit = true,
		ultimate = false,
	})
end

local function point(f: Fixture): boolean
	local cuts = assert(f.vfxLayer:FindFirstChild("ImpactCuts"))
	for _, child in cuts:GetChildren() do
		if child.ZIndex == 6 and child.Visible then
			return true
		end
	end
	return false
end

local function checkShake(f: Fixture)
	local rest = f.field.Position
	f.settings.setBool("ScreenShake", false)
	f.vfx.shake(12)
	f.advance(config.Timing.SHAKE_SECONDS / 4)
	assert(f.field.Position == rest and #f.tweenLog == 0, "shake disabled")
	f.player:SetAttribute("ScreenShake", nil)
	f.vfx.shake(12)
	f.advance(config.Timing.SHAKE_SECONDS / 4)
	assert(f.field.Position ~= rest, "default shake moves the field")
	f.advance(1)
	assert(f.field.Position == rest, "shake returns to rest")
	f.guiService.ReducedMotionEnabled = true
	local before = #f.tweenLog
	f.vfx.shake(12)
	assert(#f.tweenLog == before, "reduced motion still suppresses shake")
end

local function checkNumbers(f: Fixture)
	f.settings.setBool("DamageNumbers", false)
	local allocation = f.allocated()
	for _ = 1, shared.CombatFeel.MAX_NUMBERS + 1 do
		f.feel.number("foe", at, "hit", 50, true)
	end
	assert(
		visible(f.feelLayer, "DamageNumber") == 0 and f.allocated() == allocation and #f.tweenLog == 0,
		"numbers disabled"
	)
	f.player:SetAttribute("DamageNumbers", nil)
	f.feel.number("foe", at, "hit", 50, true)
	assert(visible(f.feelLayer, "DamageNumber") == 1 and f.allocated() == allocation, "numbers reuse the pool")
	f.advance(1)
	assert(visible(f.feelLayer, "DamageNumber") == 0, "numbers return to the pool")
end

local function checkAbility(f: Fixture, enabled: boolean)
	if not enabled then
		f.settings.setBool("AbilityEffects", false)
	end
	local function draws(exists: boolean, label: string)
		assert(exists == enabled, label)
	end
	strike(f)
	draws(f.vfxLayer:FindFirstChild("ImpactCuts") ~= nil, "ability cuts")
	assert(f.audio[1] == "crit_hit" and f.audio[2] == "crit_impact", "ability settings leave crit audio")
	f.vfx.qiGathering(at, style)
	draws(f.vfxLayer:FindFirstChild("QiGathering") ~= nil, "ability gathering")
	f.feel.flourish("sweep", { at }, 1)
	draws(visible(f.feelLayer, "InkArc") == 1, "ability flourish")
	f.feel.skill("hero", "Signature", 1)
	draws(visible(f.feelLayer, "InkStreak") == 1, "ability streak")
	assert(visible(f.feelLayer, "SkillBanner") == 1, "ability settings leave the skill banner readable")

	local signature = assert(signatureStyles.resolve("lin_mei", "lin_mei", "strike", false))
	local timing = signatureStyles.timing(signature, 1, false)
	local home = f.figure.Position
	local landed = {}
	f.vfx.playSignature(signature, f.figure, home, 1, { at }, function()
		table.insert(landed, f.now())
	end)
	draws(f.vfxLayer:FindFirstChild("plum_anticipation") ~= nil, "ability anticipation")
	f.advance(timing.anticipation)
	draws(f.vfxLayer:FindFirstChild("plum_release") ~= nil, "ability release")
	assert(#landed == 0, "signature impact waits for release")
	f.advance(timing.release)
	draws(f.vfxLayer:FindFirstChild("plum_impact") ~= nil, "ability impact")
	assert(#landed == 1 and landed[1] == timing.anticipation + timing.release, "signature impact timing")
	assert(f.figure.Position == home:Lerp(at, 0.2), "signature lunge retained")
	f.advance(1)
	assert(f.figure.Position == home and #landed == 1, "signature recovery retained")
end

local function checkFlashes(f: Fixture)
	local neutral = f.figure.GroupColor3
	local home = f.figure.Position
	local target = { figure = f.figure, home = home }
	local hold = f.feel.impact(target, blow, 1)
	assert(hold > 0 and f.figure.Position ~= home, "default hit-stop and knockback")
	assert(f.figure.GroupColor3 ~= neutral and visible(f.feelLayer, "HitSpark") == 1, "default figure tint and spark")
	strike(f)
	assert(point(f), "default impact point")
	local meter = roblox.Instance.new("Frame")
	meter.Parent = f.field
	f.feel.telegraph({ english = "Charge" }, meter)
	assert(visible(f.screen, "ChargeVignette") == 1, "default charge vignette")
	f.advance(1)

	f.settings.onChanged("FlashingLights", f.feel.refreshChargeFlash)
	f.settings.setBool("FlashingLights", false)
	assert(visible(f.screen, "ChargeVignette") == 0, "charge vignette disabled")
	assert(
		f.feel.impact(target, blow, 1) == hold and f.figure.Position ~= home,
		"flash settings leave hit-stop and knockback"
	)
	assert(f.figure.GroupColor3 == neutral and visible(f.feelLayer, "HitSpark") == 0, "figure flash disabled")
	strike(f)
	assert(not point(f), "impact point disabled on a reused pool entry")
	f.feel.telegraph({ english = "Charge" }, meter)
	assert(visible(f.screen, "ChargeVignette") == 0, "charge vignette disabled")
	assert(visible(f.feelLayer, "ChargePlaque") == 1, "charge warning remains readable")
	f.advance(1)
	assert(meter.BackgroundTransparency == 0, "charge pulse disabled")

	f.settings.setBool("FlashingLights", true)
	f.guiService.ReducedMotionEnabled = true
	strike(f)
	assert(not point(f), "reduced motion still suppresses impact point")
end

local function section(source: string, first: string, nextSection: string): string
	local start = assert(source:find(first, 1, true), first)
	local finish = assert(source:find(nextSection, start + #first, true), nextSection)
	return source:sub(start, finish - 1)
end

local function checkSpeed(f: Fixture, source: string)
	local requests = {}
	local activated: (() -> ())? = nil
	local speedButton = {
		Text = ">> 1x",
		Activated = {
			Connect = function(_, callback: () -> ())
				activated = callback
			end,
		},
	}
	local vfxSpeed, feelSpeed = 1, 1
	local environment = table.clone(f.environment) :: { [string]: any }
	local function noop() end
	environment.arenaHud = { setFill = noop }
	environment.BattleRemotes = {
		SPEEDS = { 1, 2, 3 },
		SetSpeed = "SetSpeed",
		get = function(key: string)
			assert(key == "SetSpeed", "speed changes use the existing remote")
			return {
				FireServer = function(_, value: number)
					table.insert(requests, value)
				end,
			}
		end,
	}
	environment.ReplicatedStorage = environment.game:GetService("ReplicatedStorage")
	environment.CombatVFX = {
		setSpeed = function(value: number)
			vfxSpeed = value
		end,
	}
	environment.CombatFeelFX = {
		refreshChargeFlash = noop,
		setSpeed = function(value: number)
			feelSpeed = value
		end,
	}
	environment.speedButton = speedButton
	environment.cpValue = {}
	environment.formatNumber = tostring
	environment.stageTitle = {}
	environment.progressFill = {}
	environment.challengeButton = {}
	environment.PanelRouter = {
		isOpen = function()
			return false
		end,
	}
	environment.refreshBars = noop
	f.settings.setBattleSpeed(2)
	local sync = load(
		"local speed, syncState = 1, nil\n"
			.. section(
				source,
				"do\n\tlocal ClientSettings = require(ReplicatedStorage.Shared.ClientSettings)",
				"-- Gold gain floats"
			)
			.. section(source, "speedButton.Activated:Connect", "challengeButton.Activated:Connect")
			.. "return onSync",
		"Arena speed and sync",
		environment
	)
	assert(#requests == 0 and f.settings.getBattleSpeed() == 2, "startup leaves server speed alone")
	f.settings.setBattleSpeed(1)
	f.settings.setBattleSpeed(2)
	assert(#requests == 0, "settings changes before sync leave server speed alone")

	local function echo(speed: number)
		sync({ speed = speed, currentStage = 1, wavesCleared = 0, wavesPerStage = 3, teamPower = 100 })
		assert(
			speedButton.Text == `>> {speed}x` and vfxSpeed == speed and feelSpeed == speed,
			"server speed drives HUD and FX"
		)
	end
	echo(1)
	assert(f.settings.getBattleSpeed() == 1 and #requests == 0, "initial echo mirrors without requesting")
	f.settings.setBattleSpeed(2)
	assert(#requests == 1 and requests[1] == 2, "settings 1 to 2 requests speed 2")
	assert(speedButton.Text == ">> 1x" and vfxSpeed == 1, "request waits for the server echo")
	echo(2)
	assert(#requests == 1, "2x echo does not repeat the request")

	assert(activated)()
	assert(#requests == 2 and requests[2] == 3, "HUD cycles from 2x to 3x")
	echo(3)
	assert(f.settings.getBattleSpeed() == 2 and #requests == 2, "3x echo preserves 3x with a fast setting")
	assert(activated)()
	assert(#requests == 3 and requests[3] == 1, "HUD cycles from 3x to 1x")
	echo(1)
	assert(activated)()
	assert(#requests == 4 and requests[4] == 2, "HUD cycles from 1x to 2x")

	echo(3)
	assert(f.settings.getBattleSpeed() == 2 and #requests == 4, "server 3x mirrors to setting 2 without requesting")
	local writes = #f.writes
	echo(3)
	echo(3)
	assert(#f.writes == writes and #requests == 4, "repeated echoes are idempotent")
	f.player:SetAttribute("BattleSpeed", nil)
	assert(#requests == 5 and requests[5] == 1, "settings 3 to 1 requests speed 1")
	f.settings.setBattleSpeed(2)
	assert(#requests == 5, "fast setting keeps the current server speed of 3")
	f.settings.setBattleSpeed(1)
	assert(#requests == 6 and requests[6] == 1, "changing the setting back to 1 requests speed 1")
	echo(1)
	echo(1)
	assert(#requests == 6, "server confirmation does not feed back")
end

checkShake(fixture(sources))
checkNumbers(fixture(sources))
checkAbility(fixture(sources), true)
checkAbility(fixture(sources), false)
checkFlashes(fixture(sources))
checkSpeed(fixture(sources), sources.arena)

local function rejects(
	file: "vfx" | "feel" | "arena",
	original: string,
	replacement: string,
	message: string,
	check: (Fixture, string) -> ()
)
	local mutated = table.clone(sources)
	local source = mutated[file]
	local first, last = source:find(original, 1, true)
	assert(first and last and not source:find(original, last + 1, true), `mutation anchor must be unique: {original}`)
	mutated[file] = source:sub(1, first - 1) .. replacement .. source:sub(last + 1)
	local f = fixture(mutated)
	local ok, failure = pcall(check, f, mutated.arena)
	assert(not ok and tostring(failure):find(message, 1, true), `expected mutation to fail at {message}, got {failure}`)
end

local function checkDisabledAbility(f: Fixture)
	checkAbility(f, false)
end

rejects("vfx", ' or not CombatVFX.isEffectEnabled("ScreenShake")', "", "shake disabled", checkShake)
rejects("feel", ' or not CombatVFX.isEffectEnabled("DamageNumbers")', "", "numbers disabled", checkNumbers)
rejects(
	"vfx",
	'info.signature or not CombatVFX.isEffectEnabled("AbilityEffects")',
	"info.signature",
	"ability cuts",
	checkDisabledAbility
)
for _, gate in
	{
		{ file = "vfx", anchor = "local function drawSignature", failure = "ability anticipation" },
		{ file = "vfx", anchor = "function CombatVFX.qiGathering", failure = "ability gathering" },
		{ file = "feel", anchor = "function CombatFeelFX.flourish", failure = "ability flourish" },
	}
do
	local source = (sources :: any)[gate.file]
	local start = assert(source:find(gate.anchor, 1, true))
	local condition = '\n\t\tor not CombatVFX.isEffectEnabled("AbilityEffects")'
	local _, finish = source:find(condition, start, true)
	local original = source:sub(start, assert(finish))
	rejects(gate.file :: any, original, original:sub(1, #original - #condition), gate.failure, checkDisabledAbility)
end
rejects(
	"feel",
	'streak.Visible = CombatVFX.isEffectEnabled("AbilityEffects")',
	"streak.Visible = true",
	"ability streak",
	checkDisabledAbility
)
rejects(
	"feel",
	'if CombatVFX.isEffectEnabled("FlashingLights") then',
	"if true then",
	"figure flash disabled",
	checkFlashes
)
rejects(
	"vfx",
	'not still and CombatVFX.isEffectEnabled("FlashingLights")',
	"not still",
	"impact point disabled",
	checkFlashes
)
rejects(
	"feel",
	"parts.vignette.Visible = parts.card.plate.Visible and flashing",
	"parts.vignette.Visible = parts.card.plate.Visible",
	"charge vignette disabled",
	checkFlashes
)
rejects(
	"feel",
	"if not parts.vignette.Visible then",
	"if not parts.card.plate.Visible then",
	"charge pulse disabled",
	checkFlashes
)
rejects(
	"arena",
	"if desired ~= currentSetting then",
	"if desired == currentSetting then",
	"initial echo mirrors without requesting",
	checkSpeed
)
rejects(
	"arena",
	"if desired ~= currentSetting then",
	"if true then",
	"initial echo mirrors without requesting",
	checkSpeed
)
rejects(
	"arena",
	"if ClientSettings.getBattleSpeed() ~= setting then",
	"if true then",
	"repeated echoes are idempotent",
	checkSpeed
)

print("client settings FX: live toggles, server speed sync and 14 rejected mutations")
