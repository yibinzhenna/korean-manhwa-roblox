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
assert(gun.name == "Gun Park" and gun.series == "Lookism" and gun.image == "rbxassetid://107658834231435")
assert(jinwoo.name == "Sung Jinwoo" and jinwoo.series == "Solo Leveling" and jinwoo.image == ids.char_0100)
assert(portraits.resolve("fake_hero") == nil, "unknown hero resolved")

local color = roblox.Color3.new(1, 1, 1)
local holder = portraits.create("char_0001", color, 10)
local artwork = instances[2]
assert(holder.HeroId == "char_0001" and artwork.Parent == holder)
assert(artwork.Image == gun.image and #instances == 2, "portrait must show only the uploaded artwork")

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
		'icon.Name = "NavIcon"',
		'caption.Name = "NavLabel"',
		'stageCard.Name = "StageCard"',
		"UITheme.Webtoon.Faces.Action",
		"{ control = campaignNav, panel = StorylineRemotes.PANEL_NAME }",
		'local STORYLINE_CAMPAIGN_INTENT = "StorylineCampaignIntent"',
		"campaignNav.button.Activated:Connect(function()",
		'playerGui:SetAttribute(STORYLINE_CAMPAIGN_INTENT, "tower")\n\tPanelRouter.open(StorylineRemotes.PANEL_NAME)',
		'local storyNav = MurimFrame.dockButton(gui, playerGui, "Stages", "", "Stages")',
		'PanelRouter.register("Story", {\n\troots = { modalShade },\n\tbutton = storyNav,',
		'PanelRouter.opener(shopNav.button, "Shop")',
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
local idleHeader = { Visible = true, GroupTransparency = 0 }
local vsHeader = { Visible = false, GroupTransparency = 1 }
local challengeButton = { Visible = true }
local xpFill, progressFill, waveFill = fill(0), fill(0), fill(1)
local squadFill, bossFill = fill(1), fill(1)
local current = { mode = "idle", bossUid = "e1" }
local boss = { hp = 90, alive = true, snapshot = { maxHp = 100, isBoss = true, side = "enemy" } }
local surgeCues: { string } = {}
local enemyHp = 100
local waveText: { Text: string? } = {}
local waveHp: { Text: string? } = {}
local roundText: { Text: string? } = {}
local roundPill: { Size: UDim2? } = {}
local stageTitle: { Size: UDim2? } = {}
local farmWorldLabel: { Position: UDim2, Text: string? } = { Position = roblox.UDim2.fromOffset(112, 0) }
local hud = luau.load(
	section("local arenaHud =", "local function lunge")
		.. section("local function onSync", "-- Gold gain floats")
		.. "return { header = arenaHud.setHeader, round = arenaHud.setRound, refreshRound = arenaHud.renderRound,"
		.. "surge = arenaHud.showAbilitySurge, sync = onSync }",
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
			stageTitle = stageTitle,
			farmWorldLabel = farmWorldLabel,
			roundText = roundText,
			roundPill = roundPill,
			challengeStroke = {},
			waveText = waveText,
			waveHp = waveHp,
			squadHp = {},
			bossHp = {},
			current = current,
			views = { e1 = boss },
			HUD = {},
			CombatVFX = { setSpeed = function() end },
			CombatFeelFX = {
				setSpeed = function() end,
				skill = function(kind: string, text: string, facing: number)
					assert(kind == "boss" and facing == -1)
					table.insert(surgeCues, text)
				end,
			},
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
		},
	}
)()

current.mode = "story"
hud.surge(current, { targetUid = "e1", energyGained = 12 })
hud.surge(current, { targetUid = "e1", energyGained = 0 })
boss.alive = false
hud.surge(current, { targetUid = "e1", energyGained = 25 })
boss.alive = true
current.mode = "idle"
hud.surge(current, { targetUid = "e1", energyGained = 25 })
assert(
	table.concat(surgeCues, "|") == "Ability Surge · +12 Energy|Ability Surge · Energy full",
	"Ability Surge displays the real gain only for a living story boss"
)

local taggedBattle = { round = 2, roundCap = 15, ended = false }
hud.round(taggedBattle, 3, "pending", true)
assert(roundText.Text == "Round 3 · Crew Tag-In next" and roundPill.Size == roblox.UDim2.fromOffset(248, 26))
hud.round(taggedBattle, 3, nil)
assert(roundText.Text == "Round 3 · Crew Tag-In next", "a delayed round cannot erase the knockout warning")
hud.round(taggedBattle, 4, "active")
assert(roundText.Text == "Round 4 · Crew +15% damage")
hud.round(taggedBattle, 3, nil)
assert(roundText.Text == "Round 4 · Crew +15% damage", "an older round must not clear the active tell")
hud.round(taggedBattle, 4, nil, true)
hud.round(taggedBattle, 4, "active")
assert(roundText.Text == "Round 4/15", "a delayed round cannot restore an expired warning")
hud.round(taggedBattle, 5, nil)
assert(roundText.Text == "Round 5/15" and roundPill.Size == roblox.UDim2.fromOffset(136, 26))
taggedBattle.ended = true
hud.round(taggedBattle, 6, "active")
assert(roundText.Text == "Round 6/15", "an ended fight cannot reactivate Tag-In")

local eleceed = { round = 1, roundCap = 15, bossUid = "e1", ended = false }
local lightning = { targetUid = "e1", speedBonus = 20 }
hud.round(eleceed, 1, nil)
assert(roundText.Text == "Round 1/15", "pre-combat resync has no Lightning Step")
hud.round(eleceed, 1, nil, true)
hud.round(eleceed, 1, nil, false, lightning)
assert(roundText.Text == "Round 1 · Lightning Step +20 SPD" and roundPill.Size == roblox.UDim2.fromOffset(248, 26))
hud.round(eleceed, 1, nil, true)
assert(roundText.Text == "Round 1 · Lightning Step +20 SPD", "an action does not own the turn-order cue")
hud.round(eleceed, 2, nil, true)
hud.round(eleceed, 1, nil, false, lightning)
assert(roundText.Text == "Round 2/15", "the cue clears with the round and ignores delayed packets")
hud.round(eleceed, 3, nil, false, { targetUid = "e2", speedBonus = 20 })
assert(roundText.Text == "Round 3/15", "only the active boss owns the cue")
hud.round(eleceed, 3, nil, false, lightning)
assert(roundText.Text == "Round 3 · Lightning Step +20 SPD")
boss.alive = false
hud.refreshRound(eleceed)
hud.round(eleceed, 3, nil, false, lightning)
assert(roundText.Text == "Round 3/15", "a defeated boss cannot retain the cue")
boss.alive = true
eleceed.ended = true
hud.round(eleceed, 3, nil, false, lightning)
assert(roundText.Text == "Round 3/15", "an ended fight cannot restore the cue")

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
hud.header("idle", "Solo Leveling")
assert(farmWorldLabel.Text == "Solo Leveling" and stageTitle.Size == roblox.UDim2.new(0, 112, 1, 0))
hud.header("idle", "Eleceed")
assert(farmWorldLabel.Text == "Eleceed" and #animations == 0, "a farm world change keeps the idle header mounted")
hud.header("idle")
assert(farmWorldLabel.Text == "" and stageTitle.Size == roblox.UDim2.fromScale(1, 1))

sync.xp, sync.wavesCleared, enemyHp = 50, 2, 40
hud.sync(sync)
for _ = 1, 100 do
	hud.sync(sync)
end
assert(#animations == 3 and cancels == 0, "three distinct HUD ratios tween once, even while they are in flight")
assert(
	waveText.Text == "Wave 3/5" and waveHp.Text == "40 HP",
	"wave progress and current enemy health render separately"
)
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
assert(#animations == 7 and cancels == 2 and not challengeButton.Visible)
local obsoleteFade = animations[7].callback
idleHeader.GroupTransparency, vsHeader.GroupTransparency = 0.4, 0.6
hud.header("idle")
assert(#animations == 9 and cancels == 4, "reversing the header cancels each old fade before creating new fades")
animations[8]:finish()
animations[9]:finish()
obsoleteFade(playback.Completed)
assert(idleHeader.Visible and idleHeader.GroupTransparency == 0 and not vsHeader.Visible and challengeButton.Visible)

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
hud.sync(table.clone(sync))
assert(#animations == 15 and cancels == 8, "a boss HP change replaces only the boss fill")
animations[13]:finish()
animations[15]:finish()
assert(squadFill.Size == fill(0.75).Size and bossFill.Size == fill(0.7).Size)

sync.wavesCleared = sync.wavesPerStage
local countBeforeReady = #animations
hud.sync(table.clone(sync))
local countAfterReady = #animations
assert(
	challengeButton.Text == "Challenge Boss!" and countAfterReady == countBeforeReady + 2,
	"readiness gets text and one pulse"
)
hud.sync(table.clone(sync))
assert(#animations == countAfterReady, "repeated ready packets do not replay the pulse")
reducedMotion = true
sync.currentStage += 1
hud.sync(table.clone(sync))
assert(#animations == countAfterReady, "reduced motion keeps the ready text without a pulse")

do
	-- Exercise the actual battle-start handoff with mock instances that destroy their descendants.
	local function instance(class: string, props: { [string]: any }, parent: any?): any
		local children: { [any]: boolean } = {}
		local state: any = { Visible = true, GroupTransparency = 0, destroyed = false, children = children }
		for key, value in props do
			state[key] = value
		end
		function state:IsA(target)
			return target == class or (target == "GuiObject" and class ~= "UIScale")
		end
		function state:GetChildren()
			local list = {}
			for child in children do
				table.insert(list, child)
			end
			return list
		end
		function state:FindFirstChild(name)
			for child in children do
				if child.Name == name then
					return child
				end
			end
			return nil
		end
		function state:Destroy()
			for _, child in self:GetChildren() do
				child:Destroy()
			end
			self.Parent = nil
			self.destroyed = true
		end
		local object = setmetatable({}, {
			__index = state,
			__newindex = function(self, key, value)
				if key == "Parent" then
					local old = state.Parent
					if old then
						old.children[self] = nil
					end
					if value then
						assert(not state.destroyed, "destroyed art cannot enter the new battle")
						value.children[self] = true
					end
				end
				state[key] = value
			end,
		})
		object.Parent = parent
		return object
	end

	local field = instance("Frame", {})
	local artKeys: { [string]: string } = {}
	local created: { [string]: number } = {}
	local idleArtCount = 0
	local staleDissolve: (() -> ())? = nil
	local function noop() end
	local start, kill, views = luau.load(
		"local current, battleGeneration = nil, 0\n"
			.. section("type FigureSpec", "-- Unit views")
			.. section("type UnitView", "-- Top HUD")
			.. section("local function killUnit", "-- Returns true when")
			.. section("local function onStart", "local function onRound")
			.. "return onStart, killUnit, views",
		{
			debugName = "Arena roster sprite retention",
			environment = {
				Color3 = roblox.Color3,
				UDim2 = roblox.UDim2,
				Vector2 = roblox.Vector2,
				FIG_W = 110,
				FIG_H = 150,
				C = {},
				HUD = {},
				field = field,
				make = instance,
				frame = function(parent, size, position)
					return instance("Frame", { Size = size, Position = position }, parent)
				end,
				round = noop,
				stroke = noop,
				roundText = {},
				rewardText = {},
				vsStageText = {},
				arenaHud = { setHeader = noop, renderRound = noop },
				CombatVFX = { clear = noop },
				CombatFeelFX = {
					clear = noop,
					dissolve = function(_, _, _, callback)
						staleDissolve = callback
					end,
				},
				ArenaScenery = { worldIdForBattle = noop },
				scenery = { setBossWave = noop, setWorld = noop },
				formatNumber = tostring,
				refreshBars = noop,
				HeroSpriteAssets = {
					GetArtKey = function(name)
						return artKeys[name:lower()]
					end,
					CreateSpriteLabel = function(name, _, options)
						assert(options.exact and artKeys[name], "ally must use its exact uploaded sprite")
						created[name] = (created[name] or 0) + 1
						idleArtCount += 1
						return instance("ImageLabel", { Name = "HeroSprite" })
					end,
					CreateHeroFigure = function(name)
						assert(not artKeys[name], "ally fell back to a procedural figure")
						created[name] = (created[name] or 0) + 1
						return instance("ImageLabel", { Name = "HeroSprite" })
					end,
				},
			},
		}
	)()
	local function unit(name: string, slot: number, side: string): any
		return {
			uid = (if side == "ally" then "a" else "e") .. slot,
			name = name,
			slot = slot,
			side = side,
			faction = "jade",
			weapon = "fists",
			hp = 100,
			maxHp = 100,
			isBoss = false,
		}
	end
	local allies = {}
	for index, id in { "char_0001", "char_0002", "char_0003", "char_0100", "char_0400" } do
		local hero = assert(roster.getHero(id))
		artKeys[hero.name:lower()] = hero.artKey
		allies[index] = unit(hero.name, index, "ally")
	end
	local enemy = unit("Enemy", 1, "enemy")
	local function battle(id: number, mode: string?, storyline: boolean?)
		start({
			id = id,
			mode = mode or "idle",
			stage = 1,
			stageName = "Stage 1",
			storyline = storyline,
			roundCap = 10,
			allies = table.clone(allies),
			enemies = { enemy },
			reward = { gold = 1 },
		})
	end
	local function art(uid: string)
		return views[uid].figure:FindFirstChild("HeroSprite")
	end

	battle(1)
	local firstArt = art("a1")
	firstArt.IsLoaded = true
	local lastFigure = views.a1.figure
	for id = 2, 100 do
		battle(id)
		assert(lastFigure.destroyed and views.a1.figure ~= lastFigure, "combat group must belong to the new battle")
		assert(art("a1") == firstArt and firstArt.IsLoaded, "loaded ally art should survive compatible idle starts")
		assert(#field:GetChildren() == 6, "only the new units remain on the arena field")
		lastFigure = views.a1.figure
	end
	assert(
		idleArtCount == 5 and created.enemy == 100,
		"100 idle starts should build five roster sprites and all enemy sprites"
	)

	local function changeSlot(key: string, value: any)
		local nextUnit = table.clone(allies[1])
		nextUnit[key] = value
		allies[1] = nextUnit
	end
	changeSlot("hp", 65)
	battle(100)
	assert(firstArt.destroyed and views.a1.hp == 65, "same-battle resend still rebuilds from its current snapshot")
	assert(views.a1.hpFill.Size == fill(0.65).Size, "the resynced HP bar reflects the payload")
	local oldArt = art("a1")
	local oldGroup = views.a1.figure
	oldGroup.Position = roblox.UDim2.fromOffset(5, 9)
	oldGroup.GroupColor3 = roblox.Color3.new(0.2, 0.3, 0.4)
	changeSlot("hp", 100)
	battle(101)
	assert(art("a1") == oldArt and oldGroup.destroyed and views.a1.hp == 100)
	assert(views.a1.hpFill.Size == fill(1).Size, "retained artwork does not retain last wave's HP bar")
	oldGroup.GroupColor3 = roblox.Color3.new(1, 0, 0)
	oldGroup.Position = roblox.UDim2.fromOffset(30, 40)
	assert(views.a1.figure.Position == roblox.UDim2.fromScale(0.5, 1) and views.a1.figure.GroupColor3 == nil)

	oldArt = art("a1")
	kill(views.a1)
	battle(102)
	local newArt = art("a1")
	assert(oldArt.destroyed and newArt ~= oldArt, "a unit dissolving from KO cannot transfer its sprite")
	local finishDissolve = assert(staleDissolve)
	finishDissolve()
	assert(not newArt.destroyed and views.a1.alive, "an earlier dissolve cannot remove the new unit")
	changeSlot("hp", 0)
	battle(103)
	assert(newArt.destroyed and not views.a1.alive and art("a1") == nil, "already-fallen snapshots stay invisible")
	changeSlot("hp", 100)
	battle(104)
	assert(art("a1") and views.a1.alive, "a later live ally is rendered")

	local nextId = 105
	local evolved = assert(roster.getHero("char_0002_awakened"))
	artKeys[evolved.name:lower()] = evolved.artKey
	for _, change in { { "name", evolved.name }, { "weapon", "sword" }, { "faction", "blood" } } do
		oldArt = art("a1")
		changeSlot(change[1], change[2])
		battle(nextId)
		assert(oldArt.destroyed and art("a1") ~= oldArt, "changing renderer identity replaces the old sprite")
		nextId += 1
	end
	oldArt = art("a1")
	views.a1.container.Visible = false
	battle(nextId)
	assert(oldArt.destroyed and art("a1") ~= oldArt, "invisible units cannot transfer a sprite")
	oldArt = art("a1")
	changeSlot("backupAlly", true)
	battle(nextId + 1)
	assert(oldArt.destroyed and views.a1.figure.Name == "BackupFigure", "backup figures keep their own path")
	local backup = views.a1.figure
	battle(nextId + 2)
	assert(backup.destroyed and views.a1.figure ~= backup, "backup figures are rebuilt on repeated idle waves")
	changeSlot("backupAlly", nil)
	battle(nextId + 3)
	oldArt = art("a1")
	battle(nextId + 4, "story", true)
	assert(oldArt.destroyed and art("a1") ~= oldArt, "Manhwa story battles rebuild the roster")
	oldArt = art("a1")
	battle(nextId + 5, "story")
	assert(oldArt.destroyed and art("a1") ~= oldArt, "legacy story battles rebuild the roster")
	oldArt = art("a1")
	battle(nextId + 6)
	assert(oldArt.destroyed and art("a1") ~= oldArt, "returning to idle after story starts fresh")
	changeSlot("name", "Legacy ally")
	battle(nextId + 7)
	oldArt = art("a1")
	battle(nextId + 8)
	assert(oldArt.destroyed and art("a1") ~= oldArt, "unregistered legacy ally figures are not retained")
end

print("rosterarenaui: portraits, routes, HUD targets and bounded idle roster artwork retention OK")
