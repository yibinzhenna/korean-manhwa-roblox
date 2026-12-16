--!strict

-- Webtoon-styled Summon Reveal overlay: split-panel impact seal, staggered pull-order cards,
-- high-contrast Legendary/Mythic dark panels, and persistent post-pull/skip receipt status.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local AudioConfig = require(ReplicatedStorage.AudioConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local SummoningRemotes = require(ReplicatedStorage.Shared.SummoningRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)
script.Parent:WaitForChild("SummonRevealTimeline")
local Timeline = require(script.Parent.SummonRevealTimeline)

type Pull = SummoningRemotes.Pull
type Result = SummoningRemotes.Result
type Card = { face: CanvasGroup, scale: UIScale }

local WColors = UITheme.Webtoon.Colors
local WFaces = UITheme.Webtoon.Faces
local WSizes = UITheme.Webtoon.Sizes
local WText = UITheme.Webtoon.TextSize

local GAP = 10
local CARD_HEIGHT = 192
local SOLO_HEIGHT = 336
local EDGE = 12
local SEAL_HOLD = 0.22
local MYTHIC_ACCENT = Color3.fromRGB(255, 132, 92)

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
	properties.BackgroundColor3 = color or WColors.PanelPaper
	return make("Frame", parent, properties)
end

local function rim(parent: Instance, color: Color3, radius: number, thickness: number?)
	make("UICorner", parent, { CornerRadius = UDim.new(0, radius) })
	make("UIStroke", parent, {
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Color = color,
		Thickness = thickness or WSizes.Border,
		LineJoinMode = Enum.LineJoinMode.Miter,
	})
end

local function label(parent: Instance, text: string, properties: { [string]: any }): TextLabel
	properties.BackgroundTransparency = 1
	properties.Text = text
	properties.FontFace = properties.FontFace or WFaces.Dialogue
	properties.TextColor3 = properties.TextColor3 or WColors.Ink
	properties.TextWrapped = true
	return make("TextLabel", parent, properties)
end

local function makeButton(parent: Instance, text: string, surface: WebtoonPanel.Surface): TextButton
	local control: TextButton = make("TextButton", parent, {
		Text = text,
		TextWrapped = true,
	})
	WebtoonPanel.button(control, {
		surface = surface,
		text = text,
		textSize = WText.Caption,
		minTouch = false,
	})
	return control
end

local function setEnabled(control: TextButton, enabled: boolean)
	control.Interactable = enabled
	control.AutoButtonColor = enabled
	control.TextTransparency = if enabled then 0 else 0.42
	control.BackgroundTransparency = if enabled then 0 else 0.35
end

local function reducedMotion(): boolean
	return WebtoonPanel.isReducedMotion()
end

local function buildCard(parent: Instance, pull: Pull, index: number, solo: boolean): Card
	local hero = HeroRoster.getHero(pull.heroId)
	local rarity = HeroRoster.Rarities[pull.rarity]
	local mythic = pull.rarity == "Mythic"
	local high = mythic or pull.rarity == "Legendary"
	local tint = if rarity then rarity.color else WColors.SystemCyanDeep
	local accent = if mythic then MYTHIC_ACCENT else WColors.CaptionAccent
	local surface: WebtoonPanel.Surface = if high then "dark" else "paper"

	local holder = panel(parent, nil, { Name = `Card{index}`, LayoutOrder = index })
	local face: CanvasGroup = make("CanvasGroup", holder, {
		Name = "PortraitCard",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BorderSizePixel = 0,
		BackgroundColor3 = if high then accent else WColors.Border,
	})
	face:SetAttribute("WebtoonPanel", true)
	rim(face, if high then accent else WColors.BorderLight, WSizes.CornerRadius, if high then 2.5 else 2)
	local scale: UIScale = make("UIScale", face, {})

	local sheet = panel(face, if high then WColors.PanelDark else WColors.PanelPaper, {
		Position = UDim2.fromOffset(3, 3),
		Size = UDim2.new(1, -6, 1, -6),
	})
	make("UICorner", sheet, { CornerRadius = UDim.new(0, WSizes.CornerRadius) })

	local band = panel(sheet, if high then WColors.CaptionBg else tint:Lerp(WColors.Border, 0.35), {
		Size = UDim2.new(1, 0, 0, 22),
	})
	label(band, if rarity then string.upper(rarity.label) else string.upper(pull.rarity), {
		Size = UDim2.fromScale(1, 1),
		FontFace = WFaces.Action,
		TextSize = WText.Caption,
		TextColor3 = if high then accent else WColors.TextLight,
		TextXAlignment = Enum.TextXAlignment.Center,
	})

	local footerHeight = if solo then 98 else 84
	local window = panel(sheet, if high then WColors.PanelDarkElevated else WColors.PanelPaperShade, {
		Position = UDim2.fromOffset(3, 24),
		Size = UDim2.new(1, -6, 1, -(24 + footerHeight + 2)),
		ClipsDescendants = true,
	})
	rim(window, if high then accent else WColors.Border, WSizes.CornerRadius, 1.5)

	local iconSize = if solo then (if high then 154 else 132) else (if high then 66 else 58)
	local ringSize = iconSize + (if solo then 24 else 8)
	if high then
		local halo = panel(window, tint:Lerp(accent, 0.35), {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.52),
			Size = UDim2.fromOffset(ringSize, ringSize),
			BackgroundTransparency = if mythic then 0.55 else 0.7,
		})
		rim(halo, accent, ringSize, 1.5)
		if mythic then
			local diamond = panel(window, nil, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.52),
				Size = UDim2.fromOffset(math.floor(ringSize * 0.78), math.floor(ringSize * 0.78)),
				Rotation = 45,
			})
			rim(diamond, accent, 2, 1.5)
		end
	end

	if hero then
		HeroSpriteAssets.CreateHeroFigure(hero.id, hero.faction, {
			anchorPoint = Vector2.new(0.5, 0.5),
			position = UDim2.fromScale(0.5, 0.52),
			size = UDim2.fromOffset(iconSize, iconSize),
			zIndex = 2,
			parent = window :: Instance,
		})
	end

	if pull.pity then
		local pityBadge = panel(window, WColors.CaptionBg, {
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.new(1, -4, 1, -4),
			Size = UDim2.fromOffset(44, 20),
			ZIndex = 3,
		})
		rim(pityBadge, WColors.CaptionAccent, WSizes.CornerRadius, 1.5)
		label(pityBadge, "PITY", {
			Size = UDim2.fromScale(1, 1),
			FontFace = WFaces.Action,
			TextSize = WText.Caption,
			TextColor3 = WColors.CaptionAccent,
			TextXAlignment = Enum.TextXAlignment.Center,
			ZIndex = 4,
		})
	end

	local nameHeight = if solo then 28 else 22
	local titleHeight = if solo then 24 else 20
	label(sheet, if hero then hero.name else pull.heroId, {
		Name = "HeroName",
		Position = UDim2.new(0, 4, 1, -footerHeight),
		Size = UDim2.new(1, -8, 0, nameHeight),
		FontFace = WFaces.Heading,
		TextSize = if solo then WText.Heading else 16,
		TextColor3 = UITheme.webtoonTextOn(surface),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
	label(sheet, if hero then hero.title else "", {
		Position = UDim2.new(0, 4, 1, -footerHeight + nameHeight),
		Size = UDim2.new(1, -8, 0, titleHeight),
		FontFace = WFaces.Dialogue,
		TextSize = WText.Caption,
		TextColor3 = UITheme.webtoonTextOn(surface, "soft"),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})

	panel(sheet, if high then accent else WColors.Border, {
		Position = UDim2.new(0.06, 0, 1, -39),
		Size = UDim2.new(0.88, 0, 0, 2),
	})

	label(sheet, if pull.isNew then "NEW RECRUIT" else `+{pull.shardsGained} shards`, {
		Position = UDim2.new(0, 4, 1, -36),
		Size = UDim2.new(1, -8, 0, if pull.isNew then 34 else 18),
		FontFace = WFaces.Action,
		TextSize = WText.Caption,
		TextColor3 = if pull.isNew then (if high then accent else WColors.Impact) else UITheme.webtoonTextOn(surface),
		TextXAlignment = Enum.TextXAlignment.Center,
	})

	if not pull.isNew then
		local cost = HeroRoster.getStarUpCost(pull.stars)
		label(
			sheet,
			if cost then `{pull.shardsOwned}/{cost} to {pull.stars + 1}★` else `{HeroRoster.MAX_STARS}★ max`,
			{
				Name = "ShardProgress",
				Position = UDim2.new(0, 4, 1, -18),
				Size = UDim2.new(1, -8, 0, 18),
				FontFace = WFaces.Caption,
				TextColor3 = UITheme.webtoonTextOn(surface, "soft"),
				TextSize = WText.Caption,
				TextXAlignment = Enum.TextXAlignment.Center,
			}
		)
	end

	return { face = face, scale = scale }
end

local function sealHalf(parent: Instance, direction: number): CanvasGroup
	local half: CanvasGroup = make("CanvasGroup", parent, {
		Size = UDim2.fromOffset(64, 112),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	})
	local stamp = panel(half, WColors.Impact, {
		Position = UDim2.fromOffset(if direction < 0 then 4 else -60, 4),
		Size = UDim2.fromOffset(120, 104),
	})
	rim(stamp, WColors.BorderLight, WSizes.CornerRadius, WSizes.BorderHeavy)
	local inset = panel(stamp, WColors.CaptionBg, {
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 1, -16),
	})
	rim(inset, WColors.CaptionAccent, WSizes.CornerRadius, 2)
	label(inset, "RECRUIT", {
		Size = UDim2.fromScale(1, 1),
		FontFace = WFaces.Heading,
		TextSize = WText.Heading,
		TextColor3 = WColors.CaptionAccent,
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	return half
end

local SummonReveal = {}

function SummonReveal.mount(parent: Instance, onPlaying: (boolean) -> (), onSummonAgain: () -> ())
	local view = panel(parent, WColors.Page, {
		Name = "Results",
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 30,
	})
	view:SetAttribute("WebtoonPanel", true)

	local title = label(view, "RECRUITMENT RESULTS", {
		Position = UDim2.fromOffset(EDGE, 6),
		Size = UDim2.new(1, -2 * EDGE, 0, 30),
		FontFace = WFaces.Heading,
		TextColor3 = WColors.TextLight,
		TextSize = WText.Heading,
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	local caption = label(view, "", {
		Name = "Summary",
		Position = UDim2.fromOffset(EDGE, 36),
		Size = UDim2.new(1, -2 * EDGE, 0, 20),
		FontFace = WFaces.Action,
		TextColor3 = WColors.CaptionAccent,
		TextSize = WText.Caption,
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	local receiptLabel = label(view, "", {
		Name = "Receipt",
		Position = UDim2.fromOffset(EDGE, 57),
		Size = UDim2.new(1, -2 * EDGE, 0, 20),
		FontFace = WFaces.Caption,
		TextColor3 = WColors.TextLightMuted,
		TextSize = WText.Caption,
		TextXAlignment = Enum.TextXAlignment.Center,
	})

	local controls = panel(view, nil, { Position = UDim2.fromOffset(EDGE, 82) })
	local show = makeButton(controls, "Skip Reveal", "impact")
	show.Name = "RevealControl"
	local back = makeButton(controls, "Return to Hall", "dark")
	back.Name = "ReturnToHall"
	local again = makeButton(controls, "", "system")
	again.Name = "SummonAgain"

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
	local receiptText = ""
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
		title.Text = "RECRUITMENT RESULTS"
		caption.Text = summary
		receiptLabel.Text = receiptText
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
		title.Text = "BREAKING PANEL SEAL"
		caption.Text = "Opening recruit dossier..."
		receiptLabel.Text = receiptText
		updateControls()
		onPlaying(true)
		local elapsed = 0
		local sealSoundPlayed = false
		local function draw()
			local progress = math.clamp((elapsed / plan.sealTime - SEAL_HOLD) / (1 - SEAL_HOLD), 0, 1)
			stamp.Visible = progress < 1
			left.Position = UDim2.new(0.5, -64 - 34 * progress, 0, 0)
			right.Position = UDim2.new(0.5, 34 * progress, 0, 0)
			left.GroupTransparency, right.GroupTransparency = progress * progress, progress * progress
			if not stamp.Visible then
				title.Text = "RECRUITMENT RESULTS"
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
		setReceipt = function(text: string)
			receiptText = text
			receiptLabel.Text = text
		end,
		finish = function()
			if playing then
				finish()
			end
		end,
		setActions = function(returnEnabled: boolean, summonEnabled: boolean, cost: number)
			canReturn, canSummon = returnEnabled, summonEnabled
			again.Text = `Recruit Again · {cost} {if cost == 1 then "Edict" else "Edicts"}`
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
			local gridY = if compact then 184 else 134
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
