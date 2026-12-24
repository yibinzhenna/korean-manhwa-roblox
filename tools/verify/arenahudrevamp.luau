--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local shared = "src/ReplicatedStorage/Shared/"
local client = "src/StarterPlayer/StarterPlayerScripts/"
local sources = {
	theme = fs.readFile(shared .. "UITheme.luau"),
	panel = fs.readFile(shared .. "WebtoonPanel.luau"),
	arena = fs.readFile(client .. "MurimArenaUI.client.luau"),
	idle = fs.readFile(client .. "IdleSpoilsUI.client.luau"),
	retired = fs.readFile(client .. "CultivationHUD.client.luau"),
}

local function requireText(source: string, fragment: string)
	assert(source:find(fragment, 1, true), "missing " .. fragment)
end

local function slice(source: string, start: string, stop: string): string
	local first = assert(source:find(start, 1, true), start)
	local last = assert(source:find(stop, first + #start, true), stop)
	return source:sub(first, last - 1)
end

local function checkCopy(source: string)
	-- Route names and instance IDs are intentionally stable. Check player-readable terms as whole words.
	source = source:gsub("%-%-[^\n]*", "")
	for _, delimiter in { '"', "`" } do
		for literal in source:gmatch(delimiter .. "([^" .. delimiter .. "\n]*)" .. delimiter) do
			for _, term in { "murim", "hanzi", "edict", "spoils", "coins", "squad level" } do
				assert(not literal:lower():find("%f[%a]" .. term .. "s?%f[%A]"), "retired copy " .. literal)
			end
		end
	end
	assert(utf8.len(source), "invalid UTF-8")
	for _, point in utf8.codes(source) do
		assert(
			not (
					(point >= 0x3400 and point <= 0x9FFF)
					or (point >= 0xF900 and point <= 0xFAFF)
					or (point >= 0x20000 and point <= 0x323AF)
				),
			"unexpected CJK copy"
		)
	end
	for value in source:gmatch("TextSize%s*=%s*(%d+)") do
		assert(tonumber(value) >= 15, "TextSize below 15")
	end
end

local function checkSources(input: typeof(sources))
	assert(luau.load(input.arena, { debugName = "Arena HUD" }))
	assert(luau.load(input.retired, { debugName = "Retired HUD" }))
	for _, fragment in { 'nav.Name = "BottomNav"', 'primaryButton(root, "More"' } do
		assert(not input.arena:find(fragment, 1, true), "legacy Arena opener: " .. fragment)
	end
	for _, fragment in
		{
			'PanelRouter.open("PlayHub")',
			'navTile(leftRail, "Play", "PLAY",',
			'navTile(leftRail, "Heroes", "HEROES",',
			'navTile(leftRail, "Gear", "GEAR",',
			'navTile(leftRail, "Crew", "CREW",',
			'navTile(leftRail, "Shop", "SHOP",',
			'navTile(leftRail, "More", "MORE",',
			'PanelRouter.opener(heroesRail.button, "Heroes")',
			'PanelRouter.opener(gearNav.button, "Heroes")',
			'PanelRouter.opener(crewNav.button, "Crews")',
			'PanelRouter.opener(shopRail.button, "Shop")',
			"PanelRouter.open(StorylineRemotes.PANEL_NAME)",
			'{ "Tower", "TowerHub" }',
			'{ "Index", "ManhwaIndex" }',
			'{ "Bounties", "Bounties" }',
			'{ "Feats", "Feats" }',
			'{ "Redeem", "Redeem" }',
			'{ "Prestige", "Rebirth" }',
			'{ "Today", "Agenda" }',
			'{ "Farm Stages", "Story" }',
			'PanelRouter.register("Story",',
			'Name = "PlayerBadge"',
			'nameLabel.Name = "DisplayName"',
			'combatPower.Name = "CombatPower"',
			'avatarRing.Name = "AvatarRing"',
			'xpTrack.Name = "PlayerXP"',
			"LV {payload.level}",
			'topButton("Ranks", "RANKS", "Rankings")',
			"STAGE {payload.currentStage} · WAVE {wave}",
			'"BEST 0"',
			'"BOSS IN 5"',
			'"BOSS READY!"',
			"TEAM PWR {formatNumber(payload.teamPower)}",
			"pulseBoss(",
			'topButton("Rewards", "REWARDS", "IdleSpoils")',
			'currencyPill("₩ Won"',
			'currencyPill("Gems"',
			"[Economy.COINS_ATTRIBUTE] = goldValue",
			"[Economy.GEMS_ATTRIBUTE] = gemValue",
			'PanelRouter.open("Settings")',
			'leftRail.Name = "LeftRail"',
			'drawer.Name = "MoreDrawer"',
			'Name = "Settings"',
			"MurimFrame.setDockOpen(false)",
			'controlButton(controls, "Pause", "PAUSE"',
			'"RESUME"',
			"arenaHud.setPaused(not playback.paused)",
			'controlButton(controls, "Speed", ">> 1x"',
			"BattleRemotes.SetSpeed",
			'controlButton(controls, "Auto", "AUTO"',
			'controlButton(dialogue, "Skip", "Skip"',
			"Chrome.Emerald",
			'Name = "SquadDock"',
			"HeroSpriteAssets.CreateHeroFigure",
			'portrait.Name = "Portrait"',
			'name.Name = "FighterName"',
			"name.TextTruncate = Enum.TextTruncate.AtEnd",
			"HeroRoster.Rarities[hero.rarity]",
			'string.rep("★"',
			'level.Name = "FighterLevel"',
			"payload.allies",
			'hp.Name = "SquadHP"',
			"hpText.Text = `{formatNumber(hp)} / {formatNumber(maxHp)}`",
			'energy.Name = "SquadEnergy"',
			"view.energyShare",
			"arenaHud.setSquadRoster(state.heroes)",
			"arenaHud.refreshSquad()",
			"arenaHud.startSquad()",
			'"LIMITED!"',
			'primaryButton(root, "Summon", "Summon"',
			'PanelRouter.opener(summonButton, "SummoningHall")',
			"Viewport.topbar()",
			"WebtoonPanel.TOPBAR_BUTTONS",
			"Viewport.TOUCH_MIN",
			"WebtoonPanel.chunkyFrame(modal",
			"WebtoonPanel.titlePlaque(modal",
			"WebtoonPanel.chunkyCloseButton(modal",
		}
	do
		requireText(input.arena, fragment)
	end
	for _, route in { "PlayHub", "Settings" } do
		assert(not input.arena:find('PanelRouter.register("' .. route .. '"', 1, true), route .. " has its own UI")
		assert(not input.arena:find('"' .. route .. 'Shade"', 1, true), "unexpected " .. route .. " shade")
	end

	for _, key in { "gold", "gems", "scrolls" } do
		assert(not input.arena:find("payload%." .. key .. "%f[%W]"), "wallet must read player attributes")
	end
	for _, source in { input.arena, input.retired } do
		checkCopy(source)
		assert(not source:find("rbxassetid://", 1, true), "use the existing art registry")
	end
	requireText(input.retired, 'screenGui.Name = "CultivationHUD"')
	requireText(input.retired, "gui.Enabled = false")
	assert(not input.retired:find("gui%.Enabled%s*=%s*true"), "retired HUD was enabled")
	requireText(input.retired, "WebtoonPanel.chunkyFrame(mainFrame")
	requireText(input.retired, "WebtoonPanel.chunkyButton(")
end

local function signal(): any
	local callbacks = {}
	return {
		Connect = function(_, callback)
			table.insert(callbacks, callback)
		end,
		fire = function()
			for _, callback in callbacks do
				callback()
			end
		end,
	}
end

local function fakeInstance(class: string): any
	local props: any = {
		Name = class,
		Size = roblox.UDim2.new(),
		Position = roblox.UDim2.new(),
		AnchorPoint = roblox.Vector2.zero,
		ZIndex = 2,
		Visible = true,
		children = {},
		attributes = {},
		Activated = signal(),
		Destroying = signal(),
	}

	function props:IsA(name: string)
		return name == class
	end
	function props:GetChildren()
		return table.clone(self.children)
	end
	function props:FindFirstChild(name: string)
		for _, child in self.children do
			if child.Name == name then
				return child
			end
		end
		return nil
	end
	function props:FindFirstChildOfClass(name: string)
		for _, child in self.children do
			if child:IsA(name) then
				return child
			end
		end
		return nil
	end
	function props:SetAttribute(name: string, value: any)
		self.attributes[name] = value
	end
	function props:GetAttribute(name: string)
		return self.attributes[name]
	end
	function props:GetPropertyChangedSignal(_: string)
		return signal()
	end
	function props:Clone()
		local clone = fakeInstance(class)
		clone.CornerRadius = self.CornerRadius
		return clone
	end

	return setmetatable({}, {
		__index = props,
		__newindex = function(self, key, value)
			if key == "Parent" and props.Parent ~= value then
				if props.Parent then
					table.remove(props.Parent.children, assert(table.find(props.Parent.children, self)))
				end
				if value then
					table.insert(value.children, self)
				end
			end
			props[key] = value
		end,
	})
end

local function expectColors(actual: any, expected: { [string]: string })
	for name, hex in expected do
		assert(actual[name] == roblox.Color3.fromHex(hex), "unexpected theme color " .. name)
	end
end

local function checkChrome(input: typeof(sources))
	local theme = luau.load(
		input.theme,
		{ environment = {
			Color3 = roblox.Color3,
			Enum = roblox.Enum,
			Font = roblox.Font,
		} }
	)()
	expectColors(theme.Colors, {
		Parchment = "EFE3C8",
		ParchmentDeep = "E4D4B0",
		ParchmentShade = "D2C098",
		ParchmentDim = "AA9676",
		Lacquer = "2A1412",
		LacquerLight = "3E1B16",
		LacquerHover = "54261E",
		GoldMuted = "B8924A",
		Gold = "D4AF5A",
		GoldPale = "ECD6A0",
		Cinnabar = "9E2F26",
		CinnabarBright = "B63B30",
		Ink = "261812",
		InkStroke = "1D0E0B",
		InkLight = "3E1B16",
		InkSoft = "684E3A",
		Text = "F5EAD4",
		TextDim = "C8B696",
		Jade = "4B7A63",
		JadeDark = "345A48",
		JadePale = "96B6A0",
		StoneLight = "C4B496",
		StoneDark = "B4A486",
		StoneGrout = "968468",
		HanziCream = "F5E6C4",
		HanziInk = "1E120D",
		TextGold = "E8C36A",
	})
	expectColors(theme.Webtoon.Colors, {
		Page = "0E0F14",
		Gutter = "181A22",
		PanelPaper = "F8F9FC",
		PanelPaperShade = "E8ECF3",
		PanelDark = "14161E",
		PanelDarkElevated = "1F232E",
		Border = "0A0B0F",
		BorderLight = "F2F4F8",
		Ink = "0E0F14",
		InkMuted = "484E5E",
		TextLight = "F8FAFF",
		TextLightMuted = "BAC2D4",
		CaptionBg = "101219",
		CaptionAccent = "F6C844",
		Impact = "E63946",
		ImpactBright = "FC525E",
		SystemCyan = "38BDF8",
		SystemCyanDeep = "126C9E",
		DialogueBg = "FCFDFF",
		DialogueBorder = "0C0D12",
		SpeakerBg = "101219",
		Shadow = "06070A",
	})
	local chrome = theme.Webtoon.Chrome
	expectColors(chrome, {
		NavyDeep = "111622",
		NavyPanel = "14161E",
		NavyElevated = "1B2336",
		InkOuter = "080A10",
		IceBevel = "60CFFF",
		GoldBevel = "F6C844",
		RibbonFill = "E8B93C",
		RibbonShadow = "704812",
		Gold = "F6C844",
		Ice = "196696",
		Crimson = "91273D",
		Emerald = "1D744E",
		Navy = "1B2336",
		CloseRed = "AB2737",
		CloseRedHighlight = "FF8087",
	})
	assert(chrome.OuterOutline == 3 and chrome.InnerBevel == 1.5)
	assert(chrome.RibbonHeight == 40 and chrome.CloseSize == 44)

	local plays = 0
	local services = {
		Players = { LocalPlayer = fakeInstance("Player") },
		GuiService = { ReducedMotionEnabled = false },
		TweenService = {
			Create = function()
				return {
					Play = function()
						plays += 1
					end,
					Cancel = function() end,
					Destroy = function() end,
				}
			end,
		},
	}
	local panel = luau.load(input.panel, {
		environment = {
			game = {
				GetService = function(_, name)
					return (services :: any)[name]
				end,
			},
			script = { Parent = { UITheme = theme, Viewport = {} } },
			require = function(module)
				return module
			end,
			Instance = { new = fakeInstance },
			Enum = roblox.Enum,
			UDim = roblox.UDim,
			UDim2 = roblox.UDim2,
			Vector2 = roblox.Vector2,
			TweenInfo = {
				new = function()
					return {}
				end,
			},
		},
	})()

	for _, method in
		{
			"gutterWidth",
			"paddingSize",
			"safePadding",
			"applySafeArea",
			"isReducedMotion",
			"motionDuration",
			"tweenInfo",
			"reveal",
			"gutterLayout",
			"gutterDivider",
			"dress",
			"frame",
			"button",
			"bindPress",
			"shadow",
			"bindPop",
			"bindInteractiveJuice",
			"bindNavFeedback",
			"bindReadyPulse",
			"comicImpact",
			"caption",
			"dialogue",
			"chunkyFrame",
			"titlePlaque",
			"chunkyCloseButton",
			"chunkyButton",
		}
	do
		assert(type(panel[method]) == "function", "missing WebtoonPanel." .. method)
	end
	assert(panel.Contract.Routes == panel.Routes and panel.Contract.LaunchIds == panel.LaunchIds)
	assert(table.isfrozen(panel.Contract) and table.isfrozen(panel.Routes) and table.isfrozen(panel.LaunchIds))
	assert(panel.Contract.ReduceMotionAttribute == "ReduceMotion" and panel.TOPBAR_BUTTONS == 168)
	for key, route in
		{
			Battle = "Battle",
			Tower = "Tower",
			Storyline = "Storyline",
			SummoningHall = "SummoningHall",
			Heroes = "Heroes",
			ArenaStages = "Story",
		}
	do
		assert(panel.Routes[key] == route)
	end
	assert(panel.LaunchIds.CampaignKey == "towerCampaign" and panel.LaunchIds.CampaignChapter == "tower_ch1")
	assert(panel.LaunchIds.CampaignStagePrefix == "tower_ch1_" and panel.LaunchIds.HubAudioRoute == "Tower")
	assert(panel.LaunchIds.HubBgmCue == "tower_hub_bgm" and panel.LaunchIds.PanelOpenCue == "webtoon_panel_open")
	for key, id in
		{
			StanceAdapter = "tower_stance_adapter",
			BreachScout = "tower_breach_scout",
			FieldDisruptor = "tower_field_disruptor",
			RingFighterA = "tower_ring_fighter_a",
			RingFighterB = "tower_ring_fighter_b",
			ChronicleReader = "tower_chronicle_reader",
			VelocityAwakener = "tower_velocity_awakener",
			RebornSpellblade = "tower_reborn_spellblade",
		}
	do
		assert(panel.LaunchIds.Archetypes[key] == id)
	end

	local function checkRim(target: any, bevel: Color3)
		local ink = assert(target:FindFirstChildOfClass("UIStroke"), "missing outline")
		assert(ink.Color == chrome.InkOuter and ink.Thickness == 3, "outline must be dark ink")
		local inset = assert(target:FindFirstChild("ChunkyInnerBevel"), "missing bevel")
		local line = assert(inset:FindFirstChildOfClass("UIStroke"))
		assert(line.Color == bevel and line.Thickness == 1.5, "wrong inset bevel")
		assert(inset:FindFirstChild("ChunkyHighlight").BackgroundColor3 == bevel)
		assert(target:FindFirstChildOfClass("UICorner").CornerRadius.Offset > 0)
		return inset
	end

	local host = fakeInstance("Frame")
	local shell = fakeInstance("Frame")
	shell.Parent = host
	panel.chunkyFrame(shell, { fill = chrome.NavyPanel, shadow = true })
	local inset = checkRim(shell, chrome.IceBevel)
	local count = #shell:GetChildren()
	panel.chunkyFrame(shell, { bevel = chrome.GoldBevel, shadow = true })
	assert(checkRim(shell, chrome.GoldBevel) == inset and #shell:GetChildren() == count)
	local shadow = assert(host:FindFirstChild(shell.Name .. "Shadow"))
	assert(#host:GetChildren() == 2 and shadow.Position == shell.Position + roblox.UDim2.fromOffset(4, 4))

	local closed = 0
	local ribbon = panel.titlePlaque(shell, "Farm Stages", {
		onClose = function()
			closed += 1
		end,
	})
	assert(ribbon.plaque.AnchorPoint == roblox.Vector2.new(0.5, 0.5))
	assert(ribbon.plaque.Position == roblox.UDim2.fromScale(0.5, 0))
	assert(ribbon.plaque.BackgroundColor3 == chrome.RibbonFill and ribbon.plaque.Size.Y.Offset == 40)
	assert(ribbon.titleLabel.Text == "Farm Stages" and ribbon.titleLabel.TextSize >= 18)
	assert(ribbon.titleLabel.FontFace == theme.Webtoon.Faces.Heading)
	checkRim(ribbon.plaque, chrome.GoldBevel)
	local close = assert(ribbon.closeButton)
	assert(close.Name == "ChunkyCloseButton" and close.Size.X.Offset >= 44 and close.Size.Y.Offset >= 44)
	assert(close.BackgroundColor3 == chrome.CloseRed and close.Text == "X" and close.TextSize >= 18)
	assert(close.TextColor3 == theme.Webtoon.Colors.TextLight)
	checkRim(close, chrome.CloseRedHighlight)
	close.Activated.fire()
	assert(closed == 1)

	local button = fakeInstance("TextButton")
	button.Size = roblox.UDim2.fromOffset(28, 32)
	panel.chunkyButton(button, { tone = "Gold", text = "SUMMON", textSize = 8 })
	assert(button.TextSize == 15 and button.FontFace == theme.Webtoon.Faces.Action)
	assert(button.BackgroundColor3 == chrome.RibbonFill and button.TextColor3 == chrome.InkOuter)
	assert(button.Size == roblox.UDim2.fromOffset(44, 44))
	checkRim(button, chrome.GoldBevel)
	panel.chunkyButton(button)
	local before = plays
	button.Activated.fire()
	assert(plays == before + 1, "press binding must be idempotent")
	local small = fakeInstance("TextButton")
	small.Size = roblox.UDim2.fromOffset(36, 36)
	panel.chunkyButton(small, { minTouch = false, press = false })
	assert(small.Size == roblox.UDim2.fromOffset(36, 36) and not small:FindFirstChild("WebtoonPress"))
end

local function checkGuidance(input: typeof(sources))
	local panel = "Battle"
	local pin: any = nil
	local env: any = {
		PanelRouter = {
			current = function()
				return panel
			end,
			NONE = "Battle",
		},
		MurimFrame = {
			isDockOpen = function()
				return false
			end,
		},
		drawer = { Visible = false },
		dialogue = { Visible = false },
		bossReady = function()
			return false
		end,
		pulseBoss = function() end,
		pulseGoal = function() end,
		goalTracker = {},
		goalCaption = {},
		summonBadge = {},
		summonReady = true,
		GoalTracker = {
			getPin = function()
				return pin
			end,
			evaluate = function()
				return pin
			end,
		},
	}
	local pulsing = false
	env.pulseSummon = function(active: boolean)
		pulsing = active
	end
	local refresh = luau.load(
		slice(input.arena, "local function refresh()\n\t\tlocal atHome", "local function refreshPrestige")
			.. "\nreturn refresh",
		{ environment = env }
	)()
	refresh()
	assert(env.summonBadge.Visible and pulsing and not env.goalTracker.Visible, "Ready summon belongs on its button")
	pin = { panel = "SummoningHall", status = "progress", summary = "Pinned fighter" }
	refresh()
	assert(
		env.goalTracker.Visible and env.goalCaption.Text == pin.summary and not env.summonBadge.Visible and not pulsing,
		"Pinned guidance must keep its routed card even when it leads to Summon"
	)
	pin = nil
	panel = "PlayHub"
	refresh()
	assert(not env.summonBadge.Visible and not pulsing and not env.goalTracker.Visible, "Hide guidance over PLAY")
	local badge = slice(input.arena, "local summonBadge = frame(", "local prestige:")
	for _, fragment in
		{
			"summonNav.button",
			"summonBadge.Interactable = false",
			"bindReadyPulse(summonBadge, Chrome.GoldBevel)",
		}
	do
		requireText(badge, fragment)
	end
	requireText(input.arena, "chunkyFrame(goalTracker, { fill = Chrome.NavyPanel, bevel = Chrome.GoldBevel })")
	requireText(
		slice(input.panel, "function WebtoonPanel.bindReadyPulse", "-- A single peripheral impact"),
		"local animate = shown and not WebtoonPanel.isReducedMotion()"
	)
end

local function checkLayout(input: typeof(sources))
	local first = assert(input.arena:find("local function layoutChrome()", 1, true))
	local last = assert(input.arena:find("function arenaHud.refreshChallenge", first, true))
	local source = input.arena:sub(first, last - 1) .. "return layoutChrome"
	local pivot = assert(tonumber(input.arena:match("local FIELD_PIVOT_Y = ([%d.]+)")))
	requireText(input.arena, "frame(root, UDim2.fromScale(1, 1), UDim2.fromScale(0, FIELD_PIVOT_Y))")
	for _, size in { { 844, 390 }, { 390, 844 }, { 360, 780 }, { 320, 568 }, { 1024, 768 } } do
		local w, h = size[1], size[2]
		local scale = math.min(w / 1280, math.max(0.6, h / 720))
		local inset = { left = if h == 390 then 47 else 0, right = if h == 390 then 47 else 0, top = 0, bottom = 12 }
		local env: any = {
			UDim2 = roblox.UDim2,
			Vector2 = roblox.Vector2,
			Viewport = {
				size = function()
					return roblox.Vector2.new(w, h)
				end,
				insets = function()
					return inset
				end,
				topbar = function()
					return roblox.Rect.new(168, 0, w, 44)
				end,
				GAP_MIN = 8,
				TOUCH_MIN = 44,
			},
			WebtoonPanel = { TOPBAR_BUTTONS = 168 },
			rootScale = { Scale = scale },
			FIELD_PIVOT_Y = pivot,
			fighterArea = { left = 0, right = 1, top = 0, bottom = 1 },
			views = {},
			chromeScales = { { Scale = 1 } },
			make = function()
				return {}
			end,
			arenaHud = { layoutSquad = function() end },
		}
		for _, name in
			{
				"root",
				"topHUD",
				"stagePanel",
				"challengeButton",
				"roundPill",
				"farmWorldLabel",
				"stageTitle",
				"squadName",
				"squadFill",
				"bossName",
				"bossFill",
				"controls",
				"pauseButton",
				"speedButton",
				"autoButton",
				"leftRail",
				"drawer",
				"squadDock",
				"field",
				"dialogue",
				"dialogueScale",
				"spriteHolder",
				"skipButton",
			}
		do
			env[name] = fakeInstance("Frame")
		end
		env.field.Position = roblox.UDim2.fromScale(0, pivot)
		local audio = fakeInstance("Frame")
		audio.Name = "AudioToggle"
		audio.Parent = env.root
		env.squadFill.Parent = fakeInstance("Frame")
		env.bossFill.Parent = fakeInstance("Frame")
		env.challengeButton.Position = roblox.UDim2.fromOffset(8, 80)
		env.tutorialStagesNav = { button = fakeInstance("TextButton") }
		env.topParts = {}
		for _, name in { "PlayerBadge", "Ranks", "Rewards", "Wallet", "Settings" } do
			env.topParts[name] = fakeInstance("Frame")
		end
		local function tile()
			return {
				button = fakeInstance("TextButton"),
				icon = fakeInstance("Frame"),
				caption = fakeInstance("TextLabel"),
			}
		end
		env.railTiles = { tile(), tile(), tile(), tile(), tile(), tile() }
		env.summonNav = tile()
		local goal = fakeInstance("TextButton")
		env.arenaHud.layoutGoal = function(rootScale, x, y, width)
			goal.Size = roblox.UDim2.fromOffset(math.min(220, width), 44)
			goal.Position = roblox.UDim2.fromOffset(x / rootScale, y / rootScale)
		end

		env.drawerButtons = {}
		for index = 1, 9 do
			env.drawerButtons[index] = fakeInstance("TextButton")
		end

		local function box(node: any, x: number, y: number, parentW: number, parentH: number, offsets: number)
			local s, p = node.Size, node.Position
			return {
				x = x + p.X.Scale * parentW + p.X.Offset * offsets,
				y = y + p.Y.Scale * parentH + p.Y.Offset * offsets,
				w = s.X.Offset + s.X.Scale * parentW,
				h = s.Y.Offset + s.Y.Scale * parentH,
			}
		end
		local function check(rect: any, touch: boolean?)
			assert(
				rect.x >= inset.left
					and rect.y >= 0
					and rect.x + rect.w <= w - inset.right + 0.9
					and rect.y + rect.h <= h - inset.bottom + 0.9,
				`HUD bounds at {w}x{h}`
			)
			if touch then
				assert(rect.w >= 44 and rect.h >= 44, `under 44px at {w}x{h}`)
			end
		end
		local function outside(a: any, b: any)
			return a.x + a.w <= b.x + 0.9 or b.x + b.w <= a.x + 0.9 or a.y + a.h <= b.y + 0.9 or b.y + b.h <= a.y + 0.9
		end
		local function child(node: any, owner: any)
			return box(node, owner.x, owner.y, owner.w, owner.h, 1)
		end
		local function top(node: any)
			return box(node, 0, 0, w, h, scale)
		end

		local idleEnv: any = {
			Viewport = env.Viewport,
			WebtoonPanel = env.WebtoonPanel,
			UDim2 = roblox.UDim2,
			chestButton = fakeInstance("TextButton"),
			chestScale = { Scale = 1 },
			PanelRouter = { NONE = "Battle" },
			MurimFrame = {
				isDockOpen = function()
					return false
				end,
			},
			sceneShowing = function()
				return false
			end,
		}
		idleEnv.Viewport.isPhone = function()
			return math.min(w, h) <= 500
		end
		local panel = "Battle"
		idleEnv.PanelRouter.current = function()
			return panel
		end
		local placeChest = luau.load(
			slice(input.idle, "function placeChest(", "-- Panel ") .. "\nreturn placeChest",
			{ environment = idleEnv }
		)()
		local showChest = luau.load(
			slice(input.idle, "local function showChest()", "local function watchScene") .. "\nreturn showChest",
			{ environment = idleEnv }
		)()
		for _, route in { "Battle", "PlayHub", "Shop", "IdleSpoils" } do
			panel = route
			showChest()
			assert(idleEnv.chestButton.Visible == (panel == "Battle"), `Idle status leaked over {panel} at {w}x{h}`)
		end
		placeChest(scale)
		local idle = box(idleEnv.chestButton, inset.left, inset.top, w - inset.left - inset.right, h, scale)
		idle.x -= idle.w
		check(idle, true)
		local slotPosition = luau.load(
			slice(input.arena, "local ALLY_SLOTS", "local function stopEnergyTween"):gsub(
				"local fighterArea = {[^\n]+}",
				""
			) .. "\nreturn slotPosition",
			{ environment = env }
		)()

		local layout = luau.load(source, { environment = env })()
		for _, mode in { "idle", "ready", "tutorial", "story" } do
			env.challengeButton.Visible = mode == "ready" or mode == "tutorial"
			env.tutorialStagesNav.button.Visible = mode == "tutorial"
			env.current = if mode == "story" then { mode = "story" } else nil
			layout()
			assert(math.abs(env.chromeScales[1].Scale * scale - 1) < 0.001, "chrome must render in screen pixels")
			local stage, controls, drawer, header =
				top(env.stagePanel), top(env.controls), top(env.drawer), top(env.topHUD)
			local summon, dock, audioBounds = top(env.summonNav.button), top(env.squadDock), top(audio)
			assert(stage.y >= 44 or stage.x >= 168, "stage overlaps Roblox top bar")
			assert(header.y >= 44 or header.x >= 168, "player bar overlaps Roblox top bar")
			assert(controls.y >= stage.y + stage.h + 7, "combat controls must sit below wave header")
			check(stage)
			check(summon, true)
			check(dock)
			check(drawer)
			check(audioBounds, true)
			assert(outside(dock, summon), "summon overlaps squad dock")
			assert(outside(audioBounds, summon) and outside(audioBounds, dock), "audio overlaps bottom chrome")
			assert(
				env.field.Position.X.Offset == 0 and env.field.Size.X.Scale == 1,
				"combat callouts require a centered field"
			)
			assert(env.field.Size.Y.Offset * scale >= 147, "combat callouts require two readable rows")
			local badge, wallet = top(env.topParts.PlayerBadge), top(env.topParts.Wallet)
			check(badge)
			check(wallet)
			assert(outside(badge, audioBounds) and outside(wallet, stage), "top plaques overlap")
			for _, part in { env.topParts.Ranks, env.topParts.Settings, env.topParts.Rewards } do
				local bounds = child(part, header)
				check(bounds, true)
				assert(outside(bounds, stage) and outside(bounds, audioBounds), "top controls overlap")
			end
			for _, part in { env.topParts.Settings, env.topParts.Ranks, env.topParts.Rewards } do
				assert(outside(idle, child(part, header)), "Idle status overlaps the currency row")
			end
			for _, obstacle in { wallet, audioBounds, stage, controls, top(goal), top(env.leftRail) } do
				assert(outside(idle, obstacle), `Idle status overlaps arena chrome at {w}x{h}`)
			end
			assert(
				env.field.Position == roblox.UDim2.fromScale(0, pivot),
				"Layout must preserve the combat shake rest point"
			)
			local fieldHeight = env.field.Size.Y.Offset * scale
			local fieldY = h * pivot - env.field.AnchorPoint.Y * fieldHeight
			for _, side in { "ally", "enemy" } do
				local front = slotPosition(side, 3)
				local lowest = slotPosition(side, 5)
				assert(lowest.Y > front.Y, "Formation lost depth")
				local feet = fieldY + lowest.Y * fieldHeight
				assert(feet + 8 + 36 * scale <= dock.y, `Fighter art can overlap the dock at {w}x{h}`)
			end

			for _, button in { env.pauseButton, env.speedButton, env.autoButton } do
				check(child(button, controls), true)
			end
			local rail, goalBounds = top(env.leftRail), top(goal)
			local ribbon = { x = summon.x, y = summon.y - 27, w = summon.w, h = 22 }
			local safeBottom = h - inset.bottom - 9
			assert(math.abs(dock.y + dock.h - safeBottom) < 0.9, "squad dock must reach the safe bottom")
			assert(math.abs(summon.y + summon.h - safeBottom) < 0.9, "summon must reach the safe bottom")
			check(rail)
			check(ribbon)
			check(goalBounds, true)
			for _, obstacle in { stage, controls, dock, badge, goalBounds, summon, ribbon, drawer } do
				assert(outside(rail, obstacle), `left rail overlaps HUD at {w}x{h}`)
			end
			for _, obstacle in { stage, controls, wallet, audioBounds, summon, dock, ribbon, drawer } do
				assert(outside(goalBounds, obstacle), `goal overlaps HUD at {w}x{h} in {mode}`)
			end
			for _, obstacle in { stage, controls, header, drawer } do
				assert(
					outside(dock, obstacle) and outside(summon, obstacle) and outside(ribbon, obstacle),
					`bottom chrome overlaps HUD at {w}x{h} in {mode}`
				)
			end
			local position = env.dialogue.Position
			local dialogue = {
				x = position.X.Offset * scale - env.dialogue.Size.X.Offset / 2,
				y = position.Y.Offset * scale - env.dialogue.Size.Y.Offset,
				w = env.dialogue.Size.X.Offset,
				h = env.dialogue.Size.Y.Offset,
			}
			for _, obstacle in { rail, dock, summon, ribbon } do
				assert(outside(dialogue, obstacle), `dialogue overlaps HUD at {w}x{h}`)
			end
			for _, entry in env.railTiles do
				check(child(entry.button, rail), true)
			end

			for _, button in env.drawerButtons do
				check(child(button, drawer), true)
			end
			if env.challengeButton.Visible then
				check(child(env.challengeButton, stage), true)
			end
		end
	end
end

local function checkSquad(source: string)
	local build = slice(source, "local function buildCard(unit:", "function arenaHud.layoutSquad()")
	local width, height = build:match("portrait%.Size = UDim2%.fromOffset%((%d+), (%d+)%)")
	assert(tonumber(width) >= 46 and tonumber(height) >= 54, "SquadDock portraits must grow")
	for _, fragment in
		{
			"RosterPortraits.create(hero.id",
			"portrait.Position = UDim2.fromOffset(6, -5)",
			"local accent = if shades then shades.color else Chrome.IceBevel",
			"stroke(card, accent, 2.5)",
			'Name = "EnergyGradient"',
			'energyGlow.Name = "EnergyGlow"',
			"WebtoonPanel.bindInteractiveJuice(card)",
		}
	do
		requireText(build, fragment)
	end
	local body = slice(source, "function arenaHud.refreshSquad()", "\nend\n\n-- Responsive chrome")
	assert(
		not body:find("TweenService", 1, true) and not body:find("Instance.new", 1, true),
		"Keep allocations out of SquadDock refresh"
	)
	local card: any = {
		hp = {},
		hpText = {},
		energy = {},
		energyGradient = {},
		energyGlow = {},
		lastHp = -1,
		lastMaxHp = -1,
		lastShare = -1,
	}
	local view = { alive = true, energyShare = 0.54, hp = 72, snapshot = { maxHp = 96 } }
	local chrome = { IceBevel = roblox.Color3.fromRGB(155, 226, 255), GoldBevel = roblox.Color3.fromRGB(255, 207, 72) }
	local cool = roblox.ColorSequence.new(chrome.IceBevel)
	local full = roblox.ColorSequence.new(chrome.GoldBevel)
	local hud: any = {}
	local formats = 0
	local initialize = luau.load(body, {
		environment = {
			arenaHud = hud,
			cards = { a1 = card },
			views = { a1 = view },
			UDim2 = roblox.UDim2,
			Chrome = chrome,
			energyFull = full,
			energyCool = cool,
			formatNumber = function(value)
				formats += 1
				return tostring(value)
			end,
		},
	})
	initialize()
	hud.refreshSquad()
	assert(card.hpText.Text == "72 / 96" and card.hp.Size.X.Scale == 0.75, "HP stays readable as energy fills")
	assert(math.abs(card.energy.Size.X.Scale - 0.54) < 0.001, "Squad energy shows its actual charge")
	hud.refreshSquad()
	assert(formats == 2, "Unchanged HP must reuse its formatted text")
	view.energyShare = 1
	hud.refreshSquad()
	assert(
		card.energyGlow.Color == chrome.GoldBevel
			and card.energyGlow.Transparency <= 0.2
			and card.energyGradient.Color == full,
		"Full energy should glow gold"
	)
	view.energyShare = 0
	hud.refreshSquad()
	assert(
		card.energyGlow.Color == chrome.IceBevel and card.energyGradient.Color == cool and card.energy.Size.X.Scale == 0,
		"An ultimate spends the charge and restores the cool energy track"
	)
end

local function check(input: typeof(sources))
	checkSources(input)
	checkSquad(input.arena)
	checkChrome(input)
	checkGuidance(input)
	checkLayout(input)
end

check(sources)

local mutations = {
	{
		key = "idle",
		before = "chestButton.Visible = PanelRouter.current() == PanelRouter.NONE",
		after = "chestButton.Visible = (not Viewport.isPhone() or PanelRouter.current() == PanelRouter.NONE)",
	},
	{ key = "idle", before = "2 * gap + touch", after = "0" },
	{ key = "arena", before = "(fighterArea.bottom - fighterArea.top)", after = "(1 - fighterArea.top)" },
	{
		key = "arena",
		before = "field.AnchorPoint = Vector2.new(0, (viewport.Y * FIELD_PIVOT_Y - fieldTop) / fieldHeight)",
		after = "field.Position = UDim2.fromOffset(0, fieldTop * unit)",
	},
	{
		key = "arena",
		before = "goalTracker.Visible = showGuidance and not badgeReady",
		after = "goalTracker.Visible = showGuidance",
	},
	{ key = "arena", before = "summonBadge.Interactable = false", after = "summonBadge.Interactable = true" },

	{
		key = "arena",
		before = 'leftRail.Name = "LeftRail"',
		after = 'leftRail.Name = "LeftRail"\nlocal nav = frame(root, UDim2.new(), UDim2.new(), nil, 45)\nnav.Name = "BottomNav"',
	},
	{
		key = "arena",
		before = 'summonNav = primaryButton(root, "Summon"',
		after = 'primaryButton(root, "More", "More", moreAccent)\nsummonNav = primaryButton(root, "Summon"',
	},
	{
		key = "arena",
		before = "local dockTop = dockBottom - 92",
		after = "local dockTop = dockBottom - 100",
	},
	{
		key = "arena",
		before = 'PanelRouter.open("PlayHub")',
		after = 'PanelRouter.open("Story")',
	},
	{ key = "arena", before = 'PanelRouter.open("Settings")', after = 'PanelRouter.open("Shop")' },
	{ key = "arena", before = '"Pause", "PAUSE"', after = '"Pause", "STOP"' },
	{ key = "arena", before = '"Auto", "AUTO"', after = '"Auto", "REPEAT"' },
	{ key = "arena", before = '"LIMITED!"', after = '"SUMMON!"' },
	{ key = "arena", before = '"LIMITED!"', after = '"LIMITED!" .. " Coins"' },
	{
		key = "arena",
		before = "portrait.Size = UDim2.fromOffset(48, 56)",
		after = "portrait.Size = UDim2.fromOffset(38, 43)",
	},
	{
		key = "arena",
		before = "local accent = if shades then shades.color else Chrome.IceBevel",
		after = "local accent = Chrome.IceBevel",
	},
	{ key = "arena", before = "stroke(card, accent, 2.5)", after = "stroke(card, accent, 1)" },
	{ key = "arena", before = 'Name = "EnergyGradient"', after = 'Name = "Removed"' },
	{ key = "arena", before = "if ready then Chrome.GoldBevel else Chrome.IceBevel", after = "Chrome.IceBevel" },
	{ key = "arena", before = "if hp ~= card.lastHp or maxHp ~= card.lastMaxHp then", after = "if true then" },
	{ key = "arena", before = 'hp.Name = "SquadHP"', after = 'hp.Name = "Removed"' },
	{
		key = "arena",
		before = 'xpTrack.Name = "PlayerXP"',
		after = 'xpTrack.Name = "PlayerXP"\nlocal bad = { TextSize = 14 }',
	},
	{
		key = "arena",
		before = "local railWidth = if portrait then 58",
		after = "local railWidth = if portrait then 43",
	},
	{ key = "panel", before = "function WebtoonPanel.chunkyFrame(", after = "function WebtoonPanel.otherFrame(" },
	{ key = "panel", before = "function WebtoonPanel.titlePlaque(", after = "function WebtoonPanel.otherPlaque(" },
	{
		key = "panel",
		before = "ensureBorderStroke(target, Chrome.InkOuter, Chrome.OuterOutline)",
		after = "ensureBorderStroke(target, bevel, Chrome.OuterOutline)",
	},
	{ key = "theme", before = "CloseSize = 44", after = "CloseSize = 32" },
	{ key = "retired", before = "gui.Enabled = false", after = "gui.Enabled = true" },
}
for _, mutation in mutations do
	local input = table.clone(sources)
	local key = mutation.key :: "arena" | "idle" | "panel" | "theme" | "retired"
	local from, through = assert(input[key]:find(mutation.before, 1, true))
	input[key] = input[key]:sub(1, from - 1) .. mutation.after .. input[key]:sub(through + 1)
	local passed = pcall(check, input)
	assert(not passed, "verifier accepted mutation: " .. mutation.before)
end

print(`arenahudrevamp: chrome, live HUD wiring, five viewport layouts and {#mutations} rejected mutations`)
