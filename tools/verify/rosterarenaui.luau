--!strict

-- Run with lune run tools/verify/rosterarenaui.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local root = "src/ReplicatedStorage"
local instances: { any } = {}
local function new(class: string): any
	local callbacks: { [string]: () -> () } = {}
	local instance = { ClassName = class, IsLoaded = false, callbacks = callbacks }
	function instance:GetPropertyChangedSignal(property: string)
		return {
			Connect = function(_, callback)
				callbacks[property] = callback
			end,
		}
	end
	function instance:SetAttribute(key: string, value: string)
		(self :: any)[key] = value
	end
	table.insert(instances, instance)
	return instance
end

local function node(path: string): any
	return setmetatable({ path = path }, {
		__index = function(_, key: string)
			return if key == "Parent" then node((path:gsub("/[^/]+$", ""))) else node(`{path}/{key}`)
		end,
	})
end
local modules: { [string]: any } = {
	[`{root}/Shared/UITheme`] = {
		Webtoon = {
			Faces = { Heading = roblox.Font.fromEnum(roblox.Enum.Font.Oswald) },
			TextSize = { Min = 15 },
		},
	},
}
local function load(target: any): any
	local path = target.path
	if modules[path] == nil then
		modules[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				require = load,
				Instance = { new = new },
				Color3 = roblox.Color3,
				UDim2 = roblox.UDim2,
				Enum = roblox.Enum,
			},
		})()
	end
	return modules[path]
end

local portraits = load(node(`{root}/Shared/RosterPortraits`))
local ids = load(node(`{root}/Shared/RosterImageIds`))
local roster = load(node(`{root}/HeroRoster`))
assert(portraits.Images == ids, "portrait registry does not use the shared uploaded art")
local seen = {}
for _, hero in roster.LaunchHeroes do
	local image = assert(ids[hero.artKey], hero.id)
	assert(image:match("^rbxassetid://[1-9]%d+$") and not seen[image], hero.id)
	assert(portraits.resolve(hero.id).image == image, hero.id)
	seen[image] = true
end
for key, image in ids do
	assert(seen[image] and assert(roster.getHero(key)).artKey == key, key)
end
local gun = assert(portraits.resolve("char_0001"))
local jinwoo = assert(portraits.resolve("char_0100"))
assert(
	gun.name == "Gun Park"
		and gun.series == "Lookism"
		and gun.initials == "GP"
		and gun.image == "rbxassetid://107658834231435"
)
assert(
	jinwoo.name == "Sung Jinwoo"
		and jinwoo.series == "Solo Leveling"
		and jinwoo.initials == "SJ"
		and jinwoo.image == ids.char_0100
)
assert(portraits.resolve("fake_hero") == nil, "unknown hero resolved")

local color = roblox.Color3.new(1, 1, 1)
local holder = portraits.create("char_0001", color, color, 10)
local artwork, placeholder = instances[2], instances[3]
assert(holder.HeroId == "char_0001" and artwork.Parent == holder and placeholder.Parent == holder)
assert(artwork.Image == gun.image and placeholder.Text == "GP" and placeholder.Visible)
artwork.Image = jinwoo.image
artwork.callbacks.Image()
assert(placeholder.Visible, "placeholder disappeared before artwork loaded")
artwork.IsLoaded = true
artwork.callbacks.IsLoaded()
assert(not placeholder.Visible, "placeholder still showing over loaded artwork")
artwork.Image = ""
artwork.callbacks.Image()
assert(placeholder.Visible, "empty artwork did not restore the placeholder")

assert(
	portraits.resolve("char_0600_awakened").image == ids.char_0600,
	"base artwork did not carry to the awakened hero"
)
ids.char_0600_evolved = ""
assert(portraits.resolve("char_0600_awakened").image == nil, "empty awakening override did not restore placeholder")
ids.char_0600_evolved = nil

-- Full routing and actual viewport geometry are exercised by smoke.luau.
local arena = fs.readFile("src/StarterPlayer/StarterPlayerScripts/MurimArenaUI.client.luau")
luau.load(arena, { debugName = "MurimArenaUI.client" })
for _, contract in
	{
		'spotlight("char_0001",',
		'spotlight("char_0100",',
		"spotlightUI.setVisible(not showVs)",
		"PanelRouter.opener(towerButton, TOWER_HUB_PANEL)",
		'PanelRouter.opener(heroinesNav.button, "Heroes")',
		'PanelRouter.opener(prestigeNav.button, "Rebirth")',
		'PanelRouter.opener(summonButton, "SummoningHall")',
		'PanelRouter.opener(tutorialStagesNav.button, "Story")',
	}
do
	assert(string.find(arena, contract, 1, true), `missing Arena contract {contract}`)
end
local function section(first: string, last: string): string
	local from = assert(string.find(arena, first, 1, true))
	local to = assert(string.find(arena, last, from, true))
	return string.sub(arena, from, to - 1)
end

local playback = roblox.Enum.PlaybackState
local animations: { any } = {}
local latestByTarget: { [any]: any } = {}
local cancels = 0
local function tween(target: any, _seconds: number, goals: { [string]: any }): any
	local previous = latestByTarget[target]
	assert(not previous or previous.PlaybackState ~= playback.Playing, "a HUD tween must be stopped before replacement")
	local animation: any = { PlaybackState = playback.Playing, callback = nil, destroyed = false }
	latestByTarget[target] = animation
	animation.Completed = {
		Once = function(_, callback)
			animation.callback = callback
		end,
	}
	function animation:Cancel()
		assert(self.PlaybackState == playback.Playing, "only an in-flight tween needs cancelling")
		self.PlaybackState = playback.Cancelled
		cancels += 1
		if self.callback then
			self.callback(playback.Cancelled)
		end
	end
	function animation:Destroy()
		self.destroyed = true
	end
	function animation:finish()
		assert(not self.destroyed, "an obsolete tween should never apply its target")
		self.PlaybackState = playback.Completed
		for property, value in goals do
			target[property] = value
		end
		if self.callback then
			self.callback(playback.Completed)
		end
	end
	table.insert(animations, animation)
	return animation
end

local function fill(ratio: number)
	return { Size = roblox.UDim2.fromScale(ratio, 1) }
end
local reducedMotion = false
local spotlight = true
local idleHeader = { Visible = true, GroupTransparency = 0 }
local vsHeader = { Visible = false, GroupTransparency = 1 }
local challengeButton = { Visible = true }
local xpFill, progressFill, waveFill = fill(0), fill(0), fill(1)
local squadFill, bossFill = fill(1), fill(1)
local current = { mode = "idle", bossUid = "e1" }
local boss = { hp = 90, snapshot = { maxHp = 100 } }
local enemyHp = 100
local hud = luau.load(
	section("local arenaHud =", "local function lunge")
		.. section("local function onSync", "-- Gold gain floats")
		.. "return { header = arenaHud.setHeader, sync = onSync }",
	{
		debugName = "Arena HUD animation targets",
		environment = {
			Enum = roblox.Enum,
			UDim2 = roblox.UDim2,
			tween = tween,
			idleHeader = idleHeader,
			vsHeader = vsHeader,
			challengeButton = challengeButton,
			xpFill = xpFill,
			progressFill = progressFill,
			waveFill = waveFill,
			squadFill = squadFill,
			bossFill = bossFill,
			speedButton = {},
			cpValue = {},
			ribbonText = {},
			stageTitle = {},
			stageFrom = {},
			stageTo = {},
			challengeStroke = {},
			waveText = {},
			squadHp = {},
			bossHp = {},
			current = current,
			views = { e1 = boss },
			HUD = {},
			CombatVFX = { setSpeed = function() end },
			CombatFeelFX = { setSpeed = function() end },
			BattleConfig = { WAVES_PER_STAGE = 5 },
			PanelRouter = {
				isOpen = function()
					return false
				end,
			},
			formatNumber = tostring,
			sideTotals = function(side: string)
				return if side == "enemy" then enemyHp else 75, 100
			end,
			WebtoonPanel = {
				isReducedMotion = function()
					return reducedMotion
				end,
			},
			spotlightUI = {
				setVisible = function(visible: boolean)
					spotlight = visible
				end,
			},
		},
	}
)()

local sync = {
	speed = 1,
	teamPower = 100,
	level = 2,
	xp = 0,
	xpNext = 100,
	currentStage = 1,
	wavesCleared = 0,
	wavesPerStage = 5,
}
for _ = 1, 100 do
	hud.header("idle")
	hud.sync(sync)
end
assert(#animations == 0 and idleHeader.Visible and not vsHeader.Visible, "unchanged first display queues no animations")

sync.xp, sync.wavesCleared, enemyHp = 50, 2, 40
hud.sync(sync)
for _ = 1, 100 do
	hud.sync(sync)
end
assert(#animations == 3 and cancels == 0, "three distinct HUD ratios tween once, even while they are in flight")
sync.xp, enemyHp = 60, 35
hud.sync(sync)
assert(#animations == 5 and cancels == 2, "only the XP and HP animations are replaced")
assert(animations[1].destroyed and animations[3].destroyed and not animations[2].destroyed)
for _, index in { 2, 4, 5 } do
	animations[index]:finish()
end
assert(xpFill.Size == fill(0.6).Size and progressFill.Size == fill(0.4).Size and waveFill.Size == fill(0.35).Size)

hud.header("story")
for _ = 1, 100 do
	hud.header("story")
end
assert(#animations == 7 and cancels == 2 and not spotlight and not challengeButton.Visible)
local obsoleteFade = animations[7].callback
idleHeader.GroupTransparency, vsHeader.GroupTransparency = 0.4, 0.6
hud.header("idle")
assert(#animations == 9 and cancels == 4, "reversing the header cancels each old fade before creating new fades")
animations[8]:finish()
animations[9]:finish()
obsoleteFade(playback.Completed)
assert(
	idleHeader.Visible
		and idleHeader.GroupTransparency == 0
		and not vsHeader.Visible
		and spotlight
		and challengeButton.Visible
)

hud.header("story")
sync.xp = 80
hud.sync(sync)
assert(#animations == 12 and cancels == 4)
reducedMotion = true
hud.header("story")
hud.sync(sync)
assert(#animations == 12 and cancels == 7, "reduced motion settles the in-flight mode and ratio without new tweens")
assert(
	vsHeader.Visible and vsHeader.GroupTransparency == 0 and not idleHeader.Visible and xpFill.Size == fill(0.8).Size
)

reducedMotion = false
current.mode = "story"
for _ = 1, 100 do
	hud.sync(sync)
end
assert(#animations == 14 and cancels == 7, "the VS header animates each changed ratio once")
boss.hp = 70
hud.sync(sync)
assert(#animations == 15 and cancels == 8, "a boss HP change replaces only the boss fill")
animations[13]:finish()
animations[15]:finish()
assert(squadFill.Size == fill(0.75).Size and bossFill.Size == fill(0.7).Size)

print("rosterarenaui: portrait fallback, Arena destinations and HUD tween target allocations OK")
