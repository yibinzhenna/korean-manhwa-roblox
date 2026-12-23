--!strict

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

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
type RarityFX = {
	accent: Color3,
	glow: Color3,
	flashIntensity: number,
	speedLineCount: number,
	burstScale: number,
	shakeAmplitude: number,
	callout: string,
	shimmer: boolean,
}

type Card = {
	holder: Frame,
	face: CanvasGroup,
	scale: UIScale,
	shadow: Frame,
	highlight: UIStroke?,
	shimmer: UIGradient?,
	tier: RarityFX,
	isNew: boolean,
}

local WColors = UITheme.Webtoon.Colors
local WFaces = UITheme.Webtoon.Faces
local WSizes = UITheme.Webtoon.Sizes
local WText = UITheme.Webtoon.TextSize

local GAP = 10
local CARD_HEIGHT = 195
local SOLO_HEIGHT = 354
local EDGE = 12
local CENTER = Vector2.new(0.5, 0.5)
local CARD_REST = UDim2.fromScale(0.5, 0.5)

local RARITY_FX: { [string]: RarityFX } = {
	Rare = {
		accent = Color3.fromRGB(121, 160, 205),
		glow = Color3.fromRGB(184, 215, 245),
		flashIntensity = 0.12,
		speedLineCount = 6,
		burstScale = 1,
		shakeAmplitude = 0,
		callout = "RARE!",
		shimmer = false,
	},
	Epic = {
		accent = Color3.fromRGB(156, 104, 244),
		glow = Color3.fromRGB(218, 183, 255),
		flashIntensity = 0.18,
		speedLineCount = 9,
		burstScale = 1.16,
		shakeAmplitude = 0,
		callout = "EPIC!",
		shimmer = false,
	},
	Legendary = {
		accent = WColors.CaptionAccent,
		glow = Color3.fromRGB(255, 234, 159),
		flashIntensity = 0.25,
		speedLineCount = 12,
		burstScale = 1.36,
		shakeAmplitude = 3,
		callout = "LEGENDARY!",
		shimmer = true,
	},
	Mythic = {
		accent = WColors.Impact,
		glow = WColors.ImpactBright,
		flashIntensity = 0.33,
		speedLineCount = 16,
		burstScale = 1.6,
		shakeAmplitude = 5,
		callout = "MYTHIC!!",
		shimmer = true,
	},
}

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

local function rim(parent: Instance, color: Color3, radius: number, thickness: number?): UIStroke
	make("UICorner", parent, { CornerRadius = UDim.new(0, radius) })
	return make("UIStroke", parent, {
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
		textSize = WText.Button,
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

local function strongestPullIndex(pulls: { Pull }): number?
	local bestIndex: number? = nil
	local bestOrder = -1
	for index, pull in pulls do
		local rarity = HeroRoster.Rarities[pull.rarity]
		local order = if rarity then rarity.order else 0
		if order > bestOrder then
			bestIndex, bestOrder = index, order
		end
	end
	return bestIndex
end

local function buildCard(parent: Instance, pull: Pull, index: number, solo: boolean, strongest: boolean): Card
	local hero = HeroRoster.getHero(pull.heroId)
	local rarity = HeroRoster.Rarities[pull.rarity]
	local tier = RARITY_FX[pull.rarity] or RARITY_FX.Rare
	local mythic = pull.rarity == "Mythic"
	local high = tier.shimmer
	local tint = if rarity then rarity.color else WColors.SystemCyanDeep
	local accent = tier.glow
	local surface: WebtoonPanel.Surface = "dark"

	local holder = panel(parent, nil, { Name = `Card{index}`, LayoutOrder = index })
	local shadowOffset = WSizes.ShadowOffset or 4
	local shadow = panel(holder, WColors.Shadow, {
		Position = UDim2.fromOffset(shadowOffset, shadowOffset),
		Size = UDim2.fromScale(1, 1),
	})
	make("UICorner", shadow, { CornerRadius = UDim.new(0, WSizes.CornerRadius) })
	local face: CanvasGroup = make("CanvasGroup", holder, {
		Name = "PortraitCard",
		AnchorPoint = CENTER,
		Position = CARD_REST,
		Size = UDim2.fromScale(1, 1),
		BorderSizePixel = 0,
		BackgroundColor3 = WColors.PanelDark,
		ZIndex = 2,
	})
	face:SetAttribute("WebtoonPanel", true)
	local border = if high then tier.accent else if strongest then WColors.SystemCyan else WColors.BorderLight
	local stroke = rim(face, border, WSizes.CornerRadius, if strongest then 3 else if high then 2.5 else 2)
	local scale: UIScale = make("UIScale", face, {})
	local shimmer: UIGradient? = nil
	if high then
		stroke.Color = Color3.new(1, 1, 1)
		shimmer = make("UIGradient", stroke, {
			Name = "RarityShimmer",
			Rotation = 35,
			Color = ColorSequence.new(border, tier.glow:Lerp(WColors.TextLight, 0.65)),
		})
	end
	local highlight: UIStroke? = nil
	if strongest then
		local spotlight = panel(face, nil, {
			Name = "PeakOutline",
			Position = UDim2.fromOffset(4, 4),
			Size = UDim2.new(1, -8, 1, -8),
			ZIndex = 5,
		})
		local outline = rim(spotlight, tier.glow, WSizes.CornerRadius, WSizes.BorderHeavy)
		outline.Transparency = 1
		highlight = outline
	end

	local sheet = panel(face, WColors.PanelDark, {
		Position = UDim2.fromOffset(3, 3),
		Size = UDim2.new(1, -6, 1, -6),
	})
	make("UICorner", sheet, { CornerRadius = UDim.new(0, WSizes.CornerRadius) })

	local band = panel(sheet, if high then WColors.CaptionBg else tint:Lerp(WColors.PanelDark, 0.7), {
		Size = UDim2.new(1, 0, 0, 22),
	})
	label(band, if rarity then string.upper(rarity.label) else string.upper(pull.rarity), {
		Size = UDim2.fromScale(1, 1),
		FontFace = WFaces.Action,
		TextSize = WText.Caption,
		TextColor3 = if high then accent else WColors.TextLight,
		TextXAlignment = Enum.TextXAlignment.Center,
	})

	local footerHeight = if solo then 98 else 76
	local window = panel(sheet, Color3.new(1, 1, 1), {
		Position = UDim2.fromOffset(3, 24),
		Size = UDim2.new(1, -6, 1, -(24 + footerHeight + 2)),
		ClipsDescendants = true,
	})
	rim(window, if high then accent else WColors.Border, WSizes.CornerRadius, 1.5)

	make("UIGradient", window, {
		Rotation = 33,
		Color = ColorSequence.new(tint:Lerp(WColors.PanelDark, 0.48), WColors.PanelDark),
	})

	local iconSize = if solo then 188 else 94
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
		local options: HeroSpriteAssets.SpriteOptions = {
			name = "SummonArtwork",
			exact = true,
			anchorPoint = Vector2.new(0.5, 0.5),
			position = UDim2.fromScale(0.5, 0.54),
			size = UDim2.fromOffset(iconSize, iconSize),
			zIndex = 2,
			parent = window,
		}
		-- Uploaded roster sprites load directly, without flashing the lower-resolution battle fallback.
		if not HeroSpriteAssets.CreateSpriteLabel(hero.id, nil, options) then
			HeroSpriteAssets.CreateHeroFigure(hero.id, nil, options)
		end
	end

	if strongest then
		local topBadge = panel(window, WColors.CaptionBg, {
			Name = "TopPull",
			Position = UDim2.fromOffset(4, 4),
			Size = UDim2.fromOffset(72, 21),
			ZIndex = 3,
		})
		rim(topBadge, WColors.SystemCyan, WSizes.CornerRadius, 1.5)
		label(topBadge, "Top pull", {
			Size = UDim2.fromScale(1, 1),
			FontFace = WFaces.Action,
			TextSize = WText.Caption,
			TextColor3 = WColors.SystemCyan,
			ZIndex = 4,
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

	local nameHeight = if solo then 28 else 20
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
	label(sheet, if pull.isNew then "New recruit" else "Duplicate", {
		Name = "PullOutcome",
		Position = UDim2.new(0, 4, 1, -footerHeight + nameHeight + 2),
		Size = UDim2.new(1, -8, 0, 17),
		FontFace = WFaces.Action,
		TextSize = WText.Caption,
		TextColor3 = if pull.isNew
			then (if high then accent else WColors.SystemCyan)
			else UITheme.webtoonTextOn(surface),
		TextXAlignment = Enum.TextXAlignment.Center,
	})

	if pull.isNew then
		label(sheet, if hero then hero.title else "", {
			Position = UDim2.new(0, 4, 1, -35),
			Size = UDim2.new(1, -8, 0, 24),
			TextSize = WText.Caption,
			TextColor3 = UITheme.webtoonTextOn(surface, "soft"),
			TextXAlignment = Enum.TextXAlignment.Center,
			TextTruncate = Enum.TextTruncate.AtEnd,
		})
	else
		local unit = if pull.shardsGained == 1 then "shard" else "shards"
		label(sheet, `+{pull.shardsGained} {unit}`, {
			Name = "ShardConversion",
			Position = UDim2.new(0, 4, 1, -37),
			Size = UDim2.new(1, -8, 0, 18),
			FontFace = WFaces.Action,
			TextSize = WText.Caption,
			TextColor3 = UITheme.webtoonTextOn(surface),
			TextXAlignment = Enum.TextXAlignment.Center,
		})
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

	return {
		holder = holder,
		face = face,
		scale = scale,
		shadow = shadow,
		highlight = highlight,
		shimmer = shimmer,
		tier = tier,
		isNew = pull.isNew,
	}
end

local function impactText(parent: Instance, text: string, color: Color3, position: UDim2, textSize: number)
	local textLabel = label(parent, text, {
		Name = "ImpactText",
		AnchorPoint = CENTER,
		Position = position,
		Size = UDim2.new(1, -8, 0, textSize + 8),
		FontFace = WFaces.Action,
		TextSize = textSize,
		TextColor3 = color,
		Rotation = -7,
		ZIndex = 6,
	})
	textLabel.TextWrapped = false
	local outline: UIStroke = make("UIStroke", textLabel, {
		Color = WColors.Border,
		Thickness = if textSize > 22 then 3 else 2,
	})
	local scale: UIScale = make("UIScale", textLabel, {})
	return textLabel,
		function(progress: number)
			textLabel.Visible = progress >= 0 and progress < 1
			if textLabel.Visible then
				local fade = math.clamp((progress - 0.55) / 0.45, 0, 1)
				scale.Scale = 0.75
					+ 0.25 * math.min(1, progress * 5)
					+ 0.19 * math.sin(math.pi * math.min(1, progress * 2))
				textLabel.TextTransparency = fade
				outline.Transparency = fade
			end
		end
end

local function buildRift(parent: Frame, tier: RarityFX)
	local layer = panel(parent, nil, { Name = "RiftBurst", Size = UDim2.fromScale(1, 1) })
	local flash = panel(layer, tier.glow, { Size = UDim2.fromScale(1, 1) })
	local seam = panel(layer, nil, { Size = UDim2.fromScale(1, 1), ZIndex = 3 })
	local edges: { Frame } = {}
	for _, direction in { -1, 1 } do
		local edge = panel(seam, tier.accent, {
			AnchorPoint = CENTER,
			Rotation = direction * 7,
		})
		panel(edge, tier.glow:Lerp(WColors.TextLight, 0.7), {
			Position = UDim2.new(0.5, -1, 0.08, 0),
			Size = UDim2.new(0, 2, 0.84, 0),
		})
		table.insert(edges, edge)
	end
	local ring = panel(layer, nil, { AnchorPoint = CENTER, Position = CARD_REST })
	local ringStroke = rim(ring, tier.glow, 1000, 3)
	local burst = panel(layer, nil, { AnchorPoint = CENTER, Position = CARD_REST, Rotation = 45 })
	local burstStroke = rim(burst, tier.accent, 2, 2)
	local lines: { Frame } = {}
	for index = 1, tier.speedLineCount do
		table.insert(
			lines,
			panel(layer, if index % 3 == 0 then tier.glow else tier.accent, {
				AnchorPoint = CENTER,
				ZIndex = 2,
			})
		)
	end
	return layer,
		function(elapsed: number, flashTime: number, radius: number)
			local charge = math.clamp(elapsed / flashTime, 0, 1)
			local burstProgress = math.clamp((elapsed - flashTime) / 0.21, 0, 1)
			local travel = 1 - (1 - burstProgress) ^ 2
			seam.Visible = burstProgress < 0.48
			for index, edge in edges do
				local direction = if index == 1 then -1 else 1
				edge.Position = UDim2.new(0.5, direction * (2 + 42 * travel), 0.5, 0)
				edge.Size = UDim2.new(0, 4 + 3 * charge, 0.16 + 0.58 * charge, 0)
				edge.BackgroundTransparency = 0.25 + burstProgress
			end
			flash.BackgroundTransparency = 1
				- (if elapsed >= flashTime then tier.flashIntensity * (1 - burstProgress) ^ 5 else 0)
			ring.Visible = elapsed >= flashTime and burstProgress < 1
			burst.Visible = ring.Visible
			local diameter = (20 + travel * radius) * tier.burstScale
			ring.Size = UDim2.fromOffset(diameter, diameter)
			burst.Size = UDim2.fromOffset(diameter * 0.65, diameter * 0.65)
			ringStroke.Transparency = 0.2 + 0.8 * burstProgress
			burstStroke.Transparency = 0.32 + 0.68 * burstProgress
			for index, line in lines do
				local angle = 2 * math.pi * (index - 1) / #lines + 0.13 * (index % 3)
				local distance = (14 + 92 * travel) * tier.burstScale
				local length = (28 + 58 * travel) * (1 - 0.12 * (index % 4))
				-- GuiObject rotation pivots at its center, so center the stroke on its radial path.
				local centerDistance = distance + length / 2
				line.Visible = ring.Visible
				line.Rotation = math.deg(angle)
				line.Position = CARD_REST
					+ UDim2.fromOffset(math.cos(angle) * centerDistance, math.sin(angle) * centerDistance)
				line.Size = UDim2.fromOffset(length, if index % 3 == 0 then 3 else 2)
				line.BackgroundTransparency = 0.25 + 0.75 * burstProgress
			end
		end
end

local function drawCard(card: Card, progress: number)
	local travel = 1 - (1 - progress) ^ 3
	local squash = math.sin(progress * 2 * math.pi) * (1 - progress)
	card.face.GroupTransparency = (1 - progress) ^ 6
	card.face.Position = CARD_REST + UDim2.fromOffset(0, -31 * (1 - travel) + 9 * squash)
	card.scale.Scale = 1 + 0.24 * squash
	card.shadow.BackgroundTransparency = 1 - travel
end

local SummonReveal = {}

function SummonReveal.mount(
	parent: Instance,
	onPlaying: (boolean) -> (),
	onSummonAgain: () -> (),
	onTryRecruit: ((string) -> ())?
)
	local view = panel(parent, WColors.Page, {
		Name = "Results",
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 30,
	})
	view:SetAttribute("WebtoonPanel", true)
	local tap: TextButton = make("TextButton", view, {
		Name = "TapToSkip",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Selectable = false,
		Visible = false,
		Text = "",
	})

	local title = label(view, "Recruitment results", {
		Name = "ResultTitle",
		Position = UDim2.fromOffset(EDGE, 6),
		Size = UDim2.new(1, -2 * EDGE, 0, 30),
		FontFace = WFaces.Heading,
		TextColor3 = WColors.TextLight,
		TextSize = WText.Heading,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 2,
	})
	title.TextWrapped = false
	title.TextTruncate = Enum.TextTruncate.AtEnd
	local caption = label(view, "", {
		Name = "Summary",
		Position = UDim2.fromOffset(EDGE, 36),
		Size = UDim2.new(1, -2 * EDGE, 0, 20),
		FontFace = WFaces.Action,
		TextColor3 = WColors.CaptionAccent,
		TextSize = WText.Caption,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 2,
	})
	local receiptLabel = label(view, "", {
		Name = "Receipt",
		Position = UDim2.fromOffset(EDGE, 57),
		Size = UDim2.new(1, -2 * EDGE, 0, 20),
		FontFace = WFaces.Caption,
		TextColor3 = WColors.TextLightMuted,
		TextSize = WText.Caption,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 2,
	})

	local controls = panel(view, nil, { Position = UDim2.fromOffset(EDGE, 82), ZIndex = 4 })
	local show = makeButton(controls, "Skip Reveal", "impact")
	show.Name = "RevealControl"
	local back = makeButton(controls, "Return to Hall", "dark")
	back.Name = "ReturnToHall"
	local again = makeButton(controls, "", "system")
	again.Name = "SummonAgain"
	local try = makeButton(controls, "Try in battle", "impact")
	try.Name = "TryInBattle"
	try.Visible = false

	local grid = panel(view, nil, { Name = "Grid", ZIndex = 2 })
	local layout: UIGridLayout = make("UIGridLayout", grid, {
		CellPadding = UDim2.fromOffset(GAP, GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
	})

	local stamp = panel(view, nil, {
		Name = "InkSeal",
		Size = UDim2.new(1, 0, 0, CARD_HEIGHT),
		ClipsDescendants = true,
		Visible = false,
		ZIndex = 3,
	})

	local cards: { Card } = {}
	local transient: { Instance } = {}
	local shimmerTweens: { Tween } = {}
	local motionConnections: { RBXScriptConnection } = {}
	local gridPosition = UDim2.new()
	local effectRadius = 140
	local peakIndex: number? = nil
	local summary = ""
	local resultTitle = "Recruitment results"
	local receiptText = ""
	local eligibleHeroId: string? = nil
	local clock: RBXScriptConnection? = nil
	local playing = false
	local canReturn = false
	local canSummon = false

	local function updateControls()
		show.Text = if playing then "Skip Reveal" else "Replay Reveal"
		setEnabled(show, not reducedMotion() and (playing or canReturn))
		setEnabled(back, canReturn)
		setEnabled(again, canSummon and not playing)
		try.Visible = eligibleHeroId ~= nil
		setEnabled(try, eligibleHeroId ~= nil and canReturn and not playing)
	end

	local function stopShimmer()
		for _, tween in shimmerTweens do
			tween:Cancel()
			tween:Destroy()
		end
		table.clear(shimmerTweens)
		for _, card in cards do
			if card.shimmer then
				card.shimmer.Offset = Vector2.zero
			end
		end
	end

	local function stop()
		if clock then
			clock:Disconnect()
			clock = nil
		end
		for _, connection in motionConnections do
			connection:Disconnect()
		end
		table.clear(motionConnections)
		stopShimmer()
		for _, effect in transient do
			effect:Destroy()
		end
		table.clear(transient)
		stamp.Visible = false
		tap.Visible = false
	end

	local function updateShimmer()
		stopShimmer()
		if playing or not view.Visible or reducedMotion() or not TweenService or not TweenInfo then
			return
		end
		for _, card in cards do
			local gradient = card.shimmer
			if gradient then
				gradient.Offset = Vector2.new(-0.35, 0)
				local tween = TweenService:Create(
					gradient,
					TweenInfo.new(1.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
					{ Offset = Vector2.new(0.35, 0) }
				)
				table.insert(shimmerTweens, tween)
				tween:Play()
			end
		end
	end

	local function refreshSettledMotion()
		updateControls()
		updateShimmer()
	end

	local function finish()
		stop()
		grid.Position = gridPosition
		for _, card in cards do
			drawCard(card, 1)
			card.holder.ZIndex = 1
			if card.highlight then
				card.highlight.Transparency = 1
			end
		end
		title.Text = resultTitle
		caption.Text = summary
		receiptLabel.Text = receiptText
		playing = false
		local player = Players and Players.LocalPlayer
		local preference = player
			and player.GetAttributeChangedSignal
			and player:GetAttributeChangedSignal("ReduceMotion")
		if preference and preference.Connect then
			table.insert(motionConnections, preference:Connect(refreshSettledMotion))
		end
		local setting = GuiService
			and GuiService.GetPropertyChangedSignal
			and GuiService:GetPropertyChangedSignal("ReducedMotionEnabled")
		if setting and setting.Connect then
			table.insert(motionConnections, setting:Connect(refreshSettledMotion))
		end
		refreshSettledMotion()
		onPlaying(false)
	end

	local function play(skip: boolean)
		local plan = Timeline.plan(#cards, skip or reducedMotion())
		if plan.duration == 0 then
			finish()
			return
		end
		stop()
		local peak = if peakIndex then cards[peakIndex] else nil
		local tier = if peak then peak.tier else RARITY_FX.Rare
		local layer, drawRift = buildRift(stamp, tier)
		table.insert(transient, layer)
		local summoned, drawSummoned = impactText(stamp, "SUMMONED!", WColors.TextLight, UDim2.fromScale(0.5, 0.36), 34)
		table.insert(transient, summoned)
		local rarity, drawRarity = impactText(stamp, tier.callout, tier.glow, UDim2.fromScale(0.5, 0.59), 28)
		table.insert(transient, rarity)
		local newCallouts: { [number]: (number) -> () } = {}
		for index, card in cards do
			if card.isNew then
				local badge, drawBadge = impactText(card.face, "NEW!", card.tier.glow, UDim2.fromScale(0.64, 0.29), 18)
				table.insert(transient, badge)
				newCallouts[index] = drawBadge
			end
		end

		playing = true
		tap.Visible = true
		stamp.Visible = true
		title.Text = "Recruitment results"
		caption.Text = ""
		receiptLabel.Text = receiptText
		local elapsed = 0
		local sealSoundPlayed = false
		local summaryShown = false
		local function draw()
			layer.Visible = elapsed < plan.flashTime + 0.21
			if layer.Visible then
				drawRift(elapsed, plan.flashTime, effectRadius)
			end
			local impactTime = elapsed - plan.sealTime
			drawSummoned(impactTime / 0.23)
			local shakeFade = 1 - math.clamp(impactTime / 0.15, 0, 1)
			local shake = if impactTime > 0 then tier.shakeAmplitude * shakeFade ^ 2 else 0
			grid.Position = gridPosition
				+ UDim2.fromOffset(math.sin(impactTime * 105) * shake, math.sin(impactTime * 79) * shake * 0.55)
			for index, card in cards do
				drawCard(card, Timeline.cardProgress(plan, index, elapsed))
				local drawBadge = newCallouts[index]
				if drawBadge then
					drawBadge((elapsed - plan.starts[index] - 0.03) / 0.17)
				end
			end
			if peak and peak.highlight then
				local focus = (elapsed - plan.peakTime) / (plan.summaryTime - plan.peakTime)
				local pulse = math.sin(math.pi * math.clamp(focus, 0, 1))
				peak.holder.ZIndex = if focus >= 0 and focus < 1 then 2 else 1
				peak.highlight.Transparency = 1 - 0.88 * pulse
				if focus >= 0 then
					peak.scale.Scale = 1 + 0.075 * pulse
				end
				drawRarity(focus)
			else
				drawRarity((impactTime - 0.055) / 0.2)
			end
			if elapsed >= plan.summaryTime and not summaryShown then
				summaryShown = true
				title.Text = resultTitle
				caption.Text = summary
			end
		end
		draw()
		clock = RunService.Heartbeat:Connect(function(delta: number)
			elapsed += delta
			if reducedMotion() then
				finish()
				return
			end
			if not sealSoundPlayed and elapsed >= plan.flashTime then
				sealSoundPlayed = true
				AudioConfig.cue(if AudioConfig.Cues.seal_stamp then "seal_stamp" else "summon_reveal")
			end
			if elapsed >= plan.duration then
				finish()
			else
				draw()
			end
		end)
		updateControls()
		onPlaying(true)
	end

	local function clear()
		stop()
		for _, child in grid:GetChildren() do
			if child ~= layout then
				child:Destroy()
			end
		end
		table.clear(cards)
	end

	local function dismiss()
		if not view.Visible then
			return
		end
		eligibleHeroId = nil
		clear()
		playing = false
		updateControls()
		view.Visible = false
		onPlaying(false)
	end

	local function skipReveal()
		if playing then
			AudioConfig.cue("ui_confirm")
			finish()
		end
	end
	tap.Activated:Connect(skipReveal)
	show.Activated:Connect(function()
		if playing then
			skipReveal()
		elseif view.Visible and canReturn and not reducedMotion() then
			AudioConfig.cue("ui_confirm")
			play(false)
		end
	end)
	back.Activated:Connect(function()
		if canReturn then
			dismiss()
		end
	end)
	again.Activated:Connect(function()
		if view.Visible and canSummon and not playing then
			onSummonAgain()
		end
	end)
	try.Activated:Connect(function()
		local heroId = eligibleHeroId
		if view.Visible and canReturn and not playing and heroId and onTryRecruit then
			dismiss()
			onTryRecruit(heroId)
		end
	end)
	view.Destroying:Connect(stop)

	return {
		view = view,
		present = function(result: Result, skip: boolean, tryHeroId: string?)
			clear()
			eligibleHeroId = nil
			resultTitle = "Recruitment results"
			local solo = #result.pulls == 1
			peakIndex = strongestPullIndex(result.pulls)
			for index, pull in result.pulls do
				local strongest = not solo and index == peakIndex
				if strongest then
					local hero = HeroRoster.getHero(pull.heroId)
					resultTitle = `Top pull · {if hero then hero.name else pull.heroId}`
				end
				if onTryRecruit and tryHeroId == pull.heroId and pull.isNew then
					eligibleHeroId = pull.heroId
				end
				cards[index] = buildCard(grid, pull, index, solo, strongest)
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
		dismiss = dismiss,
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
			again.Text = if cost > 0
				then `Recruit Again · {cost} {if cost == 1 then "Ticket" else "Tickets"}`
				else "Recruit Again"
			updateControls()
		end,
		layout = function(width: number, phone: boolean): number
			local available = width - EDGE * 2
			local compact = available < 460
			local receiptHeight = if available < 340 then 54 else if compact then 38 else 20
			local controlsY = 57 + receiptHeight + 5
			local controlsHeight = if compact then 94 else 44
			local hasTry = eligibleHeroId ~= nil
			local actionCount = if hasTry then 4 else 3
			title.TextSize = if available < 340 then WText.Button else WText.Heading
			receiptLabel.Size = UDim2.new(1, -2 * EDGE, 0, receiptHeight)
			controls.Position = UDim2.fromOffset(EDGE, controlsY)
			controls.Size = UDim2.fromOffset(available, controlsHeight)
			local actionWidth = math.min(200, math.floor((available - (actionCount - 1) * GAP) / actionCount))
			local halfWidth = math.floor((available - GAP) / 2)
			show.Size = UDim2.fromOffset(if compact then halfWidth else actionWidth, 44)
			back.Size, try.Size = show.Size, show.Size
			again.Size =
				UDim2.fromOffset(if compact then (if hasTry then halfWidth else available) else actionWidth, 44)
			local step = actionWidth + GAP
			local start = if compact then 0 else math.floor((available - actionCount * step + GAP) / 2)
			show.Position = UDim2.fromOffset(start, 0)
			back.Position = UDim2.fromOffset(if compact then halfWidth + GAP else start + (actionCount - 1) * step, 0)
			again.Position = if compact then UDim2.fromOffset(0, 50) else UDim2.fromOffset(start + step, 0)
			try.Position = if compact
				then UDim2.fromOffset(halfWidth + GAP, 50)
				else UDim2.fromOffset(start + 2 * step, 0)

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
			local gridY = controlsY + controlsHeight + 8
			gridPosition = UDim2.fromOffset(EDGE, gridY)
			grid.Position = gridPosition
			grid.Size = UDim2.fromOffset(available, gridHeight)
			layout.FillDirectionMaxCells = columns
			layout.CellSize = UDim2.fromOffset(cardWidth, cardHeight)
			effectRadius = math.min(available, cardHeight)
			stamp.Position = UDim2.fromOffset(0, gridY)
			stamp.Size = UDim2.new(1, 0, 0, cardHeight)
			return gridY + gridHeight + EDGE
		end,
	}
end

return SummonReveal
