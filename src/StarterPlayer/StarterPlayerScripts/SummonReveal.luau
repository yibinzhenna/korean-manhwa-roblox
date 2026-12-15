--!strict

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local AudioConfig = require(ReplicatedStorage.AudioConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local SummoningRemotes = require(ReplicatedStorage.Shared.SummoningRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
script.Parent:WaitForChild("SummonRevealTimeline")
local Timeline = require(script.Parent.SummonRevealTimeline)

type Pull = SummoningRemotes.Pull
type Result = SummoningRemotes.Result
type Card = { face: CanvasGroup, scale: UIScale }

local Colors = UITheme.Colors
local Faces = UITheme.Faces
local TextSize = UITheme.TextSize
local GAP = 10
local CARD_HEIGHT = 204
local SOLO_HEIGHT = 336
local EDGE = 12
local SEAL_HOLD = 0.22

local function make(class: string, parent: Instance, properties: { [string]: any }): any
	local object = Instance.new(class) :: any
	for key, value in properties do
		object[key] = value
	end
	object.Parent = parent
	return object
end

local function panel(parent: Instance, color: Color3?, properties: { [string]: any }): Frame
	properties.BorderSizePixel = 0
	properties.BackgroundTransparency = if color then 0 else 1
	properties.BackgroundColor3 = color or Colors.Parchment
	return make("Frame", parent, properties)
end

local function rim(parent: Instance, color: Color3, radius: number, thickness: number?)
	make("UICorner", parent, { CornerRadius = UDim.new(0, radius) })
	make(
		"UIStroke",
		parent,
		{ ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = color, Thickness = thickness or 1 }
	)
end

local function wash(parent: Instance, light: Color3, dark: Color3)
	make("UIGradient", parent, { Color = ColorSequence.new(light, dark), Rotation = 90 })
end

local function label(parent: Instance, text: string, properties: { [string]: any }): TextLabel
	properties.BackgroundTransparency = 1
	properties.Text = text
	properties.FontFace = properties.FontFace or Faces.Body
	properties.TextColor3 = properties.TextColor3 or Colors.Ink
	properties.TextWrapped = true
	return make("TextLabel", parent, properties)
end

local function button(parent: Instance, text: string, color: Color3): TextButton
	local control: TextButton = make("TextButton", parent, {
		Text = text,
		FontFace = Faces.Button,
		TextSize = TextSize.Caption,
		TextColor3 = Colors.GoldPale,
		TextWrapped = true,
		BackgroundColor3 = color,
	})
	MurimFrame.button(control)
	return control
end

local function setEnabled(control: TextButton, enabled: boolean)
	control.Interactable = enabled
	control.AutoButtonColor = enabled
	control.TextTransparency = if enabled then 0 else 0.38
end

local function reducedMotion(): boolean
	if Players.LocalPlayer:GetAttribute("ReduceMotion") == true then
		return true
	end
	local ok, enabled = pcall(function(): boolean
		return GuiService.ReducedMotionEnabled
	end)
	return ok and enabled == true
end

local function buildCard(parent: Instance, pull: Pull, index: number, solo: boolean): Card
	local hero = HeroRoster.getHero(pull.heroId)
	local rarity = HeroRoster.Rarities[pull.rarity]
	local mythic = pull.rarity == "Mythic"
	local high = mythic or pull.rarity == "Legendary"
	local tint = if rarity then rarity.color else Colors.LacquerLight
	local foil = if mythic then Color3.fromRGB(246, 176, 137) else Colors.GoldPale
	local holder = panel(parent, nil, { Name = `Card{index}`, LayoutOrder = index })
	local face: CanvasGroup = make("CanvasGroup", holder, {
		Name = "PortraitCard",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BorderSizePixel = 0,
		BackgroundColor3 = Colors.Lacquer,
	})
	rim(face, if high then foil else Colors.Gold, 6)
	local scale: UIScale = make("UIScale", face, {})
	local sheet = panel(face, Colors.Parchment, {
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.new(1, -8, 1, -8),
	})
	wash(sheet, Colors.Parchment, Colors.ParchmentDeep)

	local band = panel(sheet, if high then Colors.Lacquer else tint:Lerp(Colors.Ink, 0.46), {
		Size = UDim2.new(1, 0, 0, 22),
	})
	label(band, if rarity then string.upper(rarity.label) else pull.rarity, {
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromScale(1, 1),
		FontFace = Faces.Button,
		TextSize = TextSize.Caption,
		TextColor3 = if high then foil else Colors.Text,
	})

	local window = panel(sheet, if high then tint:Lerp(Colors.Ink, 0.40) else Colors.ParchmentDeep, {
		Position = UDim2.fromOffset(3, 25),
		Size = UDim2.new(1, -6, 1, if solo then -138 else -123),
		ClipsDescendants = true,
	})
	if high then
		wash(window, tint:Lerp(Colors.Ink, 0.66), tint:Lerp(Colors.Ink, 0.14))
		rim(window, foil, 4)
	end

	local iconSize = if solo then (if high then 158 else 134) else (if high then 69 else 58)
	local moonSize = iconSize + (if solo then 24 else 5)
	if high then
		local moon = panel(window, tint:Lerp(foil, 0.34), {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.52),
			Size = UDim2.fromOffset(moonSize, moonSize),
			BackgroundTransparency = if mythic then 0.49 else 0.64,
		})
		rim(moon, foil, moonSize)
		if mythic then
			local crest = panel(window, nil, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.52),
				Size = UDim2.fromOffset(moonSize * 0.78, moonSize * 0.78),
				Rotation = 45,
			})
			rim(crest, foil, 3)
		end
	end
	local faction = hero and HeroRoster.Factions[hero.faction]
	if faction then
		local mark = label(window, faction.hanzi, {
			Position = UDim2.fromOffset(2, 1),
			Size = UDim2.fromOffset(if solo then 68 else 40, if solo then 68 else 40),
			TextTransparency = 0.22,
		})
		UITheme.applyHanzi(mark, if solo then 48 else 26, not high)
	end
	if hero then
		HeroSpriteAssets.CreateHeroFigure(hero.id, hero.faction, {
			anchorPoint = Vector2.new(0.5, 0.5),
			position = UDim2.fromScale(0.5, 0.53),
			size = UDim2.fromOffset(iconSize, iconSize),
			zIndex = 2,
			parent = window :: Instance,
		})
	end
	if pull.pity then
		local fate = panel(window, Colors.Lacquer, {
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.new(1, -4, 1, -4),
			Size = UDim2.fromOffset(42, 19),
			ZIndex = 3,
		})
		rim(fate, Colors.Gold, 3)
		label(fate, "FATE", {
			Size = UDim2.fromScale(1, 1),
			FontFace = Faces.Button,
			TextSize = TextSize.Caption,
			TextColor3 = Colors.GoldPale,
			ZIndex = 4,
		})
	end

	local footer = if solo then 110 else 95
	label(sheet, if hero then hero.name else pull.heroId, {
		Name = "HeroName",
		Position = UDim2.new(0, 3, 1, -footer),
		Size = UDim2.new(1, -6, 0, if solo then 30 else 22),
		FontFace = Faces.Title,
		TextSize = if solo then TextSize.Heading else TextSize.Small,
	})
	label(sheet, if hero then hero.title else "", {
		Position = UDim2.new(0, 4, 1, -footer + (if solo then 30 else 22)),
		Size = UDim2.new(1, -8, 0, if solo then 26 else 32),
		FontFace = Faces.Serif,
		TextSize = TextSize.Caption,
		TextColor3 = Colors.InkSoft,
	})
	panel(sheet, tint, { Position = UDim2.new(0.08, 0, 1, -37), Size = UDim2.new(0.84, 0, 0, 1) })
	label(sheet, if pull.isNew then "New recruit" else `+{pull.shardsGained} shards`, {
		Position = UDim2.new(0, 3, 1, -36),
		Size = UDim2.new(1, -6, 0, if pull.isNew then 36 else 18),
		FontFace = Faces.Button,
		TextSize = TextSize.Caption,
		TextColor3 = if pull.isNew then Colors.Cinnabar else Colors.Ink,
	})
	if not pull.isNew then
		local cost = HeroRoster.getStarUpCost(pull.stars)
		label(
			sheet,
			if cost then `{pull.shardsOwned}/{cost} to {pull.stars + 1}★` else `{HeroRoster.MAX_STARS}★ max`,
			{
				Name = "ShardProgress",
				Position = UDim2.new(0, 3, 1, -18),
				Size = UDim2.new(1, -6, 0, 18),
				TextColor3 = Colors.InkSoft,
				TextSize = TextSize.Caption,
			}
		)
	end
	return { face = face, scale = scale }
end

local function sealHalf(parent: Instance, direction: number): CanvasGroup
	local half: CanvasGroup = make("CanvasGroup", parent, {
		Size = UDim2.fromOffset(56, 112),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	})
	local stamp = panel(half, Colors.Cinnabar, {
		Position = UDim2.fromOffset(if direction < 0 then 4 else -52, 4),
		Size = UDim2.fromOffset(104, 104),
	})
	rim(stamp, Colors.Lacquer, 7, 3)
	wash(stamp, Colors.Ink, Colors.Cinnabar)
	local inset = panel(stamp, nil, { Position = UDim2.fromOffset(8, 8), Size = UDim2.new(1, -16, 1, -16) })
	rim(inset, Colors.GoldPale, 3)
	local glyph = label(stamp, "召", { Size = UDim2.fromScale(1, 1), TextColor3 = Colors.GoldPale })
	UITheme.applyHanzi(glyph, 52)
	return half
end

local SummonReveal = {}

function SummonReveal.mount(parent: Instance, onPlaying: (boolean) -> (), onSummonAgain: () -> ())
	local view = panel(parent, Colors.Parchment, {
		Name = "Results",
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 30,
	})
	wash(view, Colors.Parchment, Colors.ParchmentDeep)
	local title = label(view, "The Edict Is Answered", {
		Position = UDim2.fromOffset(EDGE, 4),
		Size = UDim2.new(1, -2 * EDGE, 0, 34),
		FontFace = Faces.Title,
		TextColor3 = Colors.Lacquer,
		TextSize = TextSize.Title,
	})
	local caption = label(view, "", {
		Name = "Summary",
		Position = UDim2.fromOffset(EDGE, 38),
		Size = UDim2.new(1, -2 * EDGE, 0, 22),
		TextColor3 = Colors.InkSoft,
		TextSize = TextSize.Caption,
	})
	local controls = panel(view, nil, { Position = UDim2.fromOffset(EDGE, 64) })
	local show = button(controls, "Skip Reveal", Colors.Cinnabar)
	show.Name = "RevealControl"
	local back = button(controls, "Return to Hall", Colors.LacquerLight)
	local again = button(controls, "", Colors.LacquerLight)
	local grid = panel(view, nil, { Name = "Grid" })
	local layout: UIGridLayout = make("UIGridLayout", grid, {
		CellPadding = UDim2.fromOffset(GAP, GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
	})
	local stamp = panel(view, nil, {
		Name = "InkSeal",
		Size = UDim2.new(1, 0, 0, 112),
		Visible = false,
		ZIndex = 2,
	})
	local left = sealHalf(stamp, -1)
	local right = sealHalf(stamp, 1)

	local cards: { Card } = {}
	local summary = ""
	local clock: RBXScriptConnection? = nil
	local playing = false
	local canReturn = false
	local canSummon = false

	local function updateControls()
		show.Text = if playing then "Skip Reveal" else "Replay Reveal"
		setEnabled(show, playing or (canReturn and not reducedMotion()))
		setEnabled(back, canReturn)
		setEnabled(again, canSummon and not playing)
	end

	local function stop()
		if clock then
			clock:Disconnect()
			clock = nil
		end
	end

	local function finish()
		stop()
		for _, card in cards do
			card.face.GroupTransparency = 0
			card.scale.Scale = 1
		end
		stamp.Visible = false
		title.Text = "The Edict Is Answered"
		caption.Text = summary
		playing = false
		updateControls()
		onPlaying(false)
	end

	local function play(skip: boolean)
		stop()
		local plan = Timeline.plan(#cards, skip or reducedMotion())
		if plan.duration == 0 then
			finish()
			return
		end
		playing = true
		title.Text = "Breaking the Ink Seal"
		caption.Text = "The recruitment scroll is opening"
		updateControls()
		onPlaying(true)
		local elapsed = 0
		local sealSoundPlayed = false
		local function draw()
			local progress = math.clamp((elapsed / plan.sealTime - SEAL_HOLD) / (1 - SEAL_HOLD), 0, 1)
			stamp.Visible = progress < 1
			left.Position = UDim2.new(0.5, -56 - 31 * progress, 0, 0)
			right.Position = UDim2.new(0.5, 31 * progress, 0, 0)
			left.GroupTransparency, right.GroupTransparency = progress * progress, progress * progress
			if not stamp.Visible then
				title.Text = "The Edict Is Answered"
				caption.Text = "Revealing recruits in pull order"
			end
			for index, card in cards do
				local amount = Timeline.cardProgress(plan, index, elapsed)
				local eased = 1 - (1 - amount) ^ 3
				card.face.GroupTransparency = 1 - eased
				card.scale.Scale = 0.94 + 0.06 * eased
			end
		end
		draw()
		clock = RunService.Heartbeat:Connect(function(delta: number)
			elapsed += delta
			if reducedMotion() then
				finish()
				return
			end
			if not sealSoundPlayed and elapsed >= plan.sealTime * SEAL_HOLD then
				sealSoundPlayed = true
				AudioConfig.cue(if AudioConfig.Cues.seal_stamp then "seal_stamp" else "summon_reveal")
			end
			if elapsed >= plan.duration then
				finish()
			else
				draw()
			end
		end)
	end

	local function clear()
		for _, child in grid:GetChildren() do
			if child ~= layout then
				child:Destroy()
			end
		end
		table.clear(cards)
	end

	show.Activated:Connect(function()
		if playing then
			AudioConfig.cue("ui_confirm")
			finish()
		elseif view.Visible and canReturn and not reducedMotion() then
			AudioConfig.cue("ui_confirm")
			play(false)
		end
	end)
	back.Activated:Connect(function()
		if canReturn then
			view.Visible = false
			clear()
			finish()
		end
	end)
	again.Activated:Connect(function()
		if canSummon and not playing then
			onSummonAgain()
		end
	end)
	view.Destroying:Connect(stop)

	return {
		view = view,
		present = function(result: Result, skip: boolean)
			stop()
			clear()
			for index, pull in result.pulls do
				cards[index] = buildCard(grid, pull, index, #result.pulls == 1)
			end
			summary = Timeline.summary(result.pulls, function(pull: Pull)
				return pull.isNew, pull.shardsGained
			end)
			view.Visible = true
			if skip or reducedMotion() then
				AudioConfig.cue("summon_reveal")
			end
			play(skip)
		end,
		finish = function()
			if playing then
				finish()
			end
		end,
		setActions = function(returnEnabled: boolean, summonEnabled: boolean, cost: number)
			canReturn, canSummon = returnEnabled, summonEnabled
			again.Text = `Summon Again · {cost} {if cost == 1 then "Edict" else "Edicts"}`
			updateControls()
		end,
		layout = function(width: number, phone: boolean): number
			local available = width - EDGE * 2
			local compact = available < 460
			controls.Size = UDim2.fromOffset(available, if compact then 94 else 44)
			local actionWidth = math.min(200, math.floor((available - 2 * GAP) / 3))
			local halfWidth = math.floor((available - GAP) / 2)
			show.Size = UDim2.fromOffset(if compact then halfWidth else actionWidth, 44)
			back.Size = show.Size
			again.Size = UDim2.fromOffset(if compact then available else actionWidth, 44)
			local start = if compact then 0 else math.floor((available - 3 * actionWidth - 2 * GAP) / 2)
			show.Position = UDim2.fromOffset(start, 0)
			back.Position = UDim2.fromOffset(if compact then halfWidth + GAP else start + 2 * (actionWidth + GAP), 0)
			again.Position = if compact then UDim2.fromOffset(0, 50) else UDim2.fromOffset(start + actionWidth + GAP, 0)

			local solo = #cards == 1
			local columns = if solo
				then 1
				elseif not phone then 5
				else math.clamp((available + GAP) // (140 + GAP), 1, 3)
			local minWidth = (available - GAP * (columns - 1)) // columns
			local cardWidth = math.min(minWidth, if solo then 284 else 170)
			local cardHeight = if solo then SOLO_HEIGHT else CARD_HEIGHT
			local rows = math.max(1, math.ceil(#cards / columns))
			local gridHeight = rows * cardHeight + (rows - 1) * GAP
			local gridY = if compact then 168 else 120
			grid.Position = UDim2.fromOffset(EDGE, gridY)
			grid.Size = UDim2.fromOffset(available, gridHeight)
			layout.FillDirectionMaxCells = columns
			layout.CellSize = UDim2.fromOffset(cardWidth, cardHeight)
			stamp.Position = UDim2.fromOffset(0, gridY + (cardHeight - 112) / 2)
			return gridY + gridHeight + EDGE
		end,
	}
end

return SummonReveal
