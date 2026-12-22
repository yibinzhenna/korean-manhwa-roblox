--!strict

-- Headless renderer test with a counted instance factory and a deterministic tween/timer clock.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local function load(path: string, environment: { [string]: any }): any
	return luau.load(fs.readFile(path), { debugName = path, environment = environment })()
end

local function resolve(module: any): any
	return module
end

local Config = load("src/ReplicatedStorage/CombatVFXConfig.luau", {
	Color3 = roblox.Color3,
	script = { Parent = { HeroRoster = {} } },
	require = resolve,
})

local now = 0
local timers: { { when: number, run: () -> () } } = {}
local function delay(seconds: number, run: (...any) -> (), ...: any)
	local args = table.pack(...)
	table.insert(timers, {
		when = now + seconds,
		run = function()
			run(table.unpack(args, 1, args.n))
		end,
	})
end

local function advance(seconds: number)
	local untilTime = now + seconds
	while true do
		local index = nil
		local nextTime = untilTime
		for slot, timer in timers do
			if timer.when <= nextTime then
				index, nextTime = slot, timer.when
			end
		end
		if not index then
			break
		end
		now = nextTime
		local timer = table.remove(timers, index)
		timer.run()
	end
	now = untilTime
end

local allocated = 0
local audioCues = 0
local reducedMotion = false
local lastTween: any = nil
local services: { [string]: any } = {
	GuiService = { ReducedMotionEnabled = false },
	Players = { LocalPlayer = {
		GetAttribute = function()
			return reducedMotion
		end,
	} },
	ReplicatedStorage = {
		Shared = {
			UITheme = {
				Webtoon = { Faces = { Heading = roblox.Font.fromEnum(roblox.Enum.Font.GothamBold) } },
				Colors = { HanziInk = Config.Palette.Ink },
			},
			IntroGate = {
				isOpen = function()
					return true
				end,
			},
		},
		AudioConfig = {
			cue = function()
				audioCues += 1
			end,
		},
		CombatVFXConfig = Config,
	},
	TweenService = {
		Create = function(_, instance: any, duration: number, goals: { [string]: any })
			local animation: any = { duration = duration, goals = goals, cancelled = false, destroyed = false }
			function animation:Play()
				delay(duration, function()
					if not self.cancelled then
						for key, value in goals do
							instance[key] = value
						end
					end
				end)
			end
			function animation:Cancel()
				self.cancelled = true
			end
			function animation:Destroy()
				self.destroyed = true
			end
			lastTween = animation
			return animation
		end,
	},
}

local VFX = load("src/StarterPlayer/StarterPlayerScripts/CombatVFX.luau", {
	UDim = roblox.UDim,
	UDim2 = roblox.UDim2,
	Vector2 = roblox.Vector2,
	Color3 = roblox.Color3,
	ColorSequence = roblox.ColorSequence,
	Enum = roblox.Enum,
	TweenInfo = {
		new = function(duration: number)
			return duration
		end,
	},
	Instance = {
		new = function(className: string)
			allocated += 1
			return roblox.Instance.new(className)
		end,
	},
	os = {
		clock = function()
			return now
		end,
	},
	task = { delay = delay },
	game = {
		GetService = function(_, name: string)
			return services[name]
		end,
	},
	script = { Parent = { WaitForChild = function() end, SignatureCastStyles = {} } },
	require = resolve,
})

local field = roblox.Instance.new("Frame")
VFX.mount(field, 150)
local function layer(): any
	return assert(field:FindFirstChild("CombatVFX"))
end

local function groups(name: string): { any }
	local matches = {}
	for _, group in layer():GetChildren() do
		if group.Name == name then
			table.insert(matches, group)
		end
	end
	return matches
end

local from = roblox.UDim2.fromScale(0.2, 0.35)
local position = roblox.UDim2.fromScale(0.6, 0.65)
local function strike(style: any, count: number, facing: number?, critical: boolean?, signature: boolean?)
	local hits = table.create(count)
	for index = 1, count do
		hits[index] = { at = position + roblox.UDim2.fromOffset(index, 0), amount = index, crit = critical == true }
	end
	VFX.strike({
		style = style,
		from = from,
		facing = facing or 1,
		hits = hits,
		crit = false,
		ultimate = false,
		signature = signature,
	})
end

local styles: { [string]: any } = {}
for _, style in Config.Styles do
	styles[style.shape] = style
end
local palm = assert(styles.palm)

reducedMotion = true
local beforeFirst = allocated
strike(palm, 1)
local first = assert(groups("ImpactCuts")[1])
assert(allocated - beforeFirst == 4, "reduced motion lazily builds just one group and one cut")
advance(1)
assert(
	first.Parent == nil and lastTween.cancelled and lastTween.destroyed,
	"completed lease detaches and releases its tween"
)

reducedMotion = false
strike(palm, 1)
assert(
	groups("ImpactCuts")[1] == first and allocated - beforeFirst == 11,
	"full motion extends the existing group lazily"
)
advance(1)
local warm = allocated

for _, style in styles do
	for _, facing in { -1, 1 } do
		for _, critical in { false, true } do
			for _, still in { false, true } do
				reducedMotion = still
				strike(style, 1, facing, critical)
				local holder = assert(groups("ImpactCuts")[1])
				local center = position + roblox.UDim2.fromOffset(1, -67)
				assert(
					holder == first and holder.Position == center and holder.GroupTransparency == 0,
					"reuse resets position and fade"
				)
				local cuts = Config.impactCuts(style.shape, still)
				local visibleInk, visibleEdge, visiblePoint = 0, 0, 0
				for _, child in holder:GetChildren() do
					if child.Visible then
						if child.ZIndex == 6 then
							visiblePoint += 1
							assert(child.BackgroundColor3 == (if critical then Config.Palette.Signal else style.flash))
							assert(child.Rotation == 45 and child.Size == roblox.UDim2.fromOffset(12, 12))
						else
							local isInk = child.ZIndex == 4
							local index = if isInk then visibleInk + 1 else visibleEdge + 1
							if isInk then
								visibleInk += 1
							else
								visibleEdge += 1
							end
							local cut = cuts[index]
							local width = math.max(2, style.thickness + (if critical then 2 else 0) - index + 1)
							local length = style.size * cut.length * (if critical then 1.18 else 1)
							local size = roblox.UDim2.fromOffset(
								length + (if isInk then 8 else 0),
								width + (if isInk then 4 else 0)
							)
							assert(child.Size == size and child.Position == roblox.UDim2.new(0.5, 0, 0.5, cut.offset))
							assert(
								child.Rotation == cut.angle * facing,
								"reused cut retains its profile angle and facing"
							)
							if not isInk then
								local gradient = assert(child:FindFirstChildOfClass("UIGradient"))
								assert(gradient.Rotation == (if facing > 0 then 0 else 180))
								assert(
									gradient.Color
										== roblox.ColorSequence.new(
											if critical then Config.Callouts.crit.color else style.arc,
											style.edge
										)
								)
							end
						end
					end
				end
				assert(visibleInk == #cuts and visibleEdge == #cuts and visiblePoint == (if still then 0 else 1))
				assert(
					lastTween.goals.Position
						== (if still then nil else center + roblox.UDim2.fromOffset(20 * facing, 0))
				)
				advance(1)
			end
		end
	end
end
assert(allocated == warm, "reusing mixed profiles allocates no new instances after warming")

reducedMotion = false
strike(palm, 1)
local oldTween = lastTween
advance(0.10)
VFX.clear()
assert(oldTween.cancelled and oldTween.destroyed, "clear cancels the leased tween")
VFX.setSpeed(3)
strike(palm, 1, -1)
local newLifetime = Config.duration(Config.Timing.SLASH_SECONDS, 3) + 0.05
assert(math.abs(lastTween.duration - (newLifetime - 0.05)) < 1e-6, "reuse adopts current battle speed")
advance(newLifetime - 0.01)
assert(first.Parent == layer(), "reuse stays attached for its full scaled lifetime")
advance(0.02)
assert(first.Parent == nil, "scaled lifetime releases the holder")

VFX.setSpeed(1)
strike(palm, 1)
advance(0.10)
VFX.clear()
strike(palm, 1)
advance(0.18)
assert(
	first.Parent == layer() and first.GroupTransparency == 0,
	"the old lease's timer and tween cannot touch the new lease"
)
advance(0.11)

local beforeAudio = audioCues
strike(palm, 1, 1, false, true)
assert(
	#groups("ImpactCuts") == 0 and audioCues == beforeAudio + 1,
	"signature strikes leave cuts suppressed and still play audio"
)
strike(palm, 7)
local capped = groups("ImpactCuts")
assert(#capped == Config.MAX_ARCS_PER_ACTION, "per-action cap is unchanged")
for index, holder in capped do
	assert(holder.Position == position + roblox.UDim2.fromOffset(index, -67), "each distinct group follows its target")
end
VFX.clear()
VFX.qiGathering(position, palm)
for _ = 1, 5 do
	strike(palm, 5)
end
assert(
	#groups("ImpactCuts") == Config.MAX_ACTIVE_EFFECTS - 1,
	"impact cuts share the cap with active nonpooled effects"
)
advance(1)
for _ = 1, 5 do
	strike(palm, 5)
end
assert(#groups("ImpactCuts") == Config.MAX_ACTIVE_EFFECTS, "the pool warms only through demand up to the global cap")
advance(1)
local saturated = allocated
for _ = 1, 100 do
	for _ = 1, 5 do
		strike(palm, 5)
	end
	advance(1)
end
assert(
	allocated == saturated and #groups("ImpactCuts") == 0,
	"1,800 warmed impacts allocate no new instances and release all holders"
)
assert(
	saturated - warm == (Config.MAX_ACTIVE_EFFECTS - 1) * 11 + 3,
	"only demanded impact groups and one nonpooled gathering were allocated"
)

strike(palm, 1)
local oldHolder = assert(groups("ImpactCuts")[1])
advance(0.10)
VFX.mount(field, 150)
strike(palm, 1)
local remountedHolder = assert(groups("ImpactCuts")[1])
assert(remountedHolder ~= oldHolder, "a new mount owns a fresh pool")
advance(0.18)
assert(remountedHolder.Parent == layer(), "a callback from an old mount cannot release a fresh impact")
advance(0.11)
assert(#groups("ImpactCuts") == 0 and #timers == 0, "remounted effects and all timers drain")

print(`impactpool: warmed {Config.MAX_ACTIVE_EFFECTS} slots; 1,800 repeated impacts allocated 0 new instances`)
