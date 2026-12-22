--!strict

-- One-time Starter Recruit Draft panel: high-contrast Korean webtoon comparison of the player's
-- current roll and optional banked alternate, with bounded free rerolls, explicit claim, and
-- post-claim receipt retention.
-- Display only: every action goes to StarterDraftAction; StarterDraftSync is the truth.
-- Offers the draft after the intro and leaves an arena shortcut while it is pending.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local HeroRoster = require(ReplicatedStorage.HeroRoster)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local IntroGate = require(ReplicatedStorage.Shared.IntroGate)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local StarterDraftConfig = require(ReplicatedStorage.Shared.StarterDraftConfig)
local StarterDraftRemotes = require(ReplicatedStorage.Shared.StarterDraftRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Snapshot = StarterDraftRemotes.Snapshot
type Notice = StarterDraftRemotes.Notice

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

local Actions = StarterDraftRemotes.Actions
local PANEL_NAME = StarterDraftRemotes.PANEL_NAME

local WColors = UITheme.Webtoon.Colors
local WFaces = UITheme.Webtoon.Faces
local WSizes = UITheme.Webtoon.Sizes
local WText = UITheme.Webtoon.TextSize

local PANEL_SIZE = Vector2.new(860, 560)
local HEADER_HEIGHT = 54
local FOOTER_HEIGHT = 70
local CARD_GAP = 14
local MARGIN = 18

local actionRemote: RemoteEvent? = nil
local snapshot: Snapshot? = nil
local pending = false
local offered = false
local noticeText = ""
local noticeOk = true

-- Helpers -----------------------------------------------------------------------------------------

local function new(className: string, props: { [string]: any }?, parent: Instance?): any
	local instance = Instance.new(className) :: any
	if props then
		for key, value in props do
			instance[key] = value
		end
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function frame(parent: Instance, props: { [string]: any }): Frame
	local f: Frame = new("Frame", { BorderSizePixel = 0 }, nil)
	for key, value in props do
		(f :: any)[key] = value
	end
	f.Parent = parent
	return f
end

local function label(parent: Instance, text: string, props: { [string]: any }?): TextLabel
	local l: TextLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		FontFace = WFaces.Dialogue,
		TextSize = WText.Caption,
		TextColor3 = WColors.Ink,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		TextWrapped = true,
		Size = UDim2.fromScale(1, 1),
	}, nil)
	if props then
		for key, value in props do
			(l :: any)[key] = value
		end
	end
	l.Parent = parent
	return l
end

local function makeButton(parent: Instance, text: string, surface: WebtoonPanel.Surface, onClick: () -> ()): TextButton
	local button: TextButton = new("TextButton", {
		Text = text,
		Selectable = true,
		TextWrapped = true,
	}, parent)
	WebtoonPanel.button(button, {
		surface = surface,
		text = text,
		textSize = WText.Caption,
		minTouch = false,
	})
	button.Activated:Connect(onClick)
	return button
end

local function setButtonEnabled(button: TextButton, enabled: boolean, activeSurface: WebtoonPanel.Surface)
	button.Active = enabled
	button.Selectable = enabled
	button.AutoButtonColor = enabled
	if enabled then
		WebtoonPanel.dress(button, {
			surface = activeSurface,
			borderThickness = WSizes.Border,
			borderColor = if activeSurface == "dark" then WColors.BorderLight else WColors.Border,
		})
		button.TextColor3 = UITheme.webtoonTextOn(activeSurface)
		button.BackgroundTransparency = 0
	else
		WebtoonPanel.dress(button, {
			surface = "dark",
			borderThickness = 2,
			borderColor = WColors.InkMuted,
		})
		button.TextColor3 = WColors.TextLightMuted
		button.BackgroundTransparency = 0.38
	end
end

local function send(action: string, ...: any)
	if not actionRemote or pending then
		return
	end
	pending = true
	actionRemote:FireServer(action, ...)
end

-- Root layout -------------------------------------------------------------------------------------

local screenGui: ScreenGui = new("ScreenGui", {
	Name = "StarterDraftUI",
	ResetOnSpawn = false,
	ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
	DisplayOrder = 9,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, playerGui)

local backdrop = PanelRouter.backdrop(screenGui)

local panel = frame(screenGui, {
	Name = "Panel",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(PANEL_SIZE.X, PANEL_SIZE.Y),
	Active = true,
	ZIndex = 2,
})
WebtoonPanel.dress(panel, {
	surface = "dark",
	borderThickness = WSizes.BorderHeavy,
	borderColor = WColors.BorderLight,
	radius = WSizes.CornerRadius,
})
panel.BackgroundColor3 = WColors.Page
local panelScale: UIScale = new("UIScale", {}, panel)

local header = frame(panel, {
	Name = "Header",
	Size = UDim2.new(1, 0, 0, HEADER_HEIGHT),
	BackgroundColor3 = WColors.CaptionBg,
	ZIndex = 5,
})
frame(header, {
	Name = "ImpactStripe",
	Size = UDim2.new(0, 6, 1, 0),
	BackgroundColor3 = WColors.Impact,
	ZIndex = 6,
})
frame(header, {
	Position = UDim2.new(0, 0, 1, -3),
	Size = UDim2.new(1, 0, 0, 3),
	BackgroundColor3 = WColors.CaptionAccent,
	ZIndex = 6,
})
label(header, "STARTER RECRUIT DRAFT", {
	Name = "Title",
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = WFaces.Heading,
	TextSize = 22,
	TextColor3 = WColors.TextLight,
	ZIndex = 6,
})

local closeButton: TextButton = new("TextButton", {
	Name = "Close",
	Text = UITheme.Glyphs.Close,
	Selectable = true,
	Size = UDim2.fromOffset(36, 36),
	Position = UDim2.new(1, -46, 0, 9),
	ZIndex = 7,
}, header)
WebtoonPanel.button(closeButton, {
	surface = "dark",
	text = UITheme.Glyphs.Close,
	textSize = WText.Button,
	minTouch = false,
})
InfoTip.attachBeside(closeButton, "StarterDraft")

local body = frame(panel, {
	Name = "Body",
	Position = UDim2.fromOffset(0, HEADER_HEIGHT),
	Size = UDim2.new(1, 0, 1, -HEADER_HEIGHT),
	BackgroundTransparency = 1,
	ZIndex = 3,
})

local EPIC_RATE = StarterDraftConfig.Rates.Epic or 0
local LEGENDARY_RATE = StarterDraftConfig.Rates.Legendary or 0
local DEFAULT_RULES_TEXT =
	`One-time free draft ({EPIC_RATE}% Epic / {LEGENDARY_RATE}% Legendary). Bank a backup before rerolling — 0 Edicts spent, Hall pity untouched.`

local rulesBox = WebtoonPanel.caption(body, {
	name = "DraftRules",
	tag = "ONE-TIME FREE RECRUIT DRAFT",
	text = DEFAULT_RULES_TEXT,
	surface = "caption",
	accentColor = WColors.CaptionAccent,
	position = UDim2.fromOffset(MARGIN, 10),
	size = UDim2.new(1, -MARGIN * 2, 0, 62),
	zIndex = 4,
	textSize = WText.Caption,
})

-- Hero comparison cards ---------------------------------------------------------------------------

type CardRefs = {
	root: Frame,
	accent: UIStroke,
	strip: Frame,
	slotTag: TextLabel,
	portraitBox: Frame,
	rarityTag: TextLabel,
	nameLabel: TextLabel,
	metaLabel: TextLabel,
	skillLabel: TextLabel,
	statsLabel: TextLabel,
	emptyLabel: TextLabel,
	bankButton: TextButton?,
	claimButton: TextButton,
	figure: GuiObject?,
}

local function buildCard(
	name: string,
	tagText: string,
	stripColor: Color3,
	includeBank: boolean,
	slot: StarterDraftConfig.Slot
): CardRefs
	local root = WebtoonPanel.frame(body, {
		name = name,
		surface = "paper" :: WebtoonPanel.Surface,
		borderThickness = WSizes.BorderHeavy,
		zIndex = 4,
	})
	local accent = WebtoonPanel.dress(root, {
		surface = "paper",
		borderThickness = WSizes.BorderHeavy,
	})

	local strip = frame(root, {
		Name = "Strip",
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = stripColor,
		ZIndex = 5,
	})

	local slotTag = label(strip, tagText, {
		Name = "SlotTag",
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(0.62, -12, 1, 0),
		FontFace = WFaces.Caption,
		TextSize = WText.Tag,
		TextColor3 = WColors.TextLight,
		ZIndex = 6,
	})

	local rarityTag = label(strip, "", {
		Name = "Rarity",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 0),
		Size = UDim2.fromOffset(118, 30),
		FontFace = WFaces.Action,
		TextSize = WText.Tag,
		TextColor3 = WColors.CaptionAccent,
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 6,
	})

	local portraitBox = frame(root, {
		Name = "Portrait",
		Position = UDim2.fromOffset(14, 42),
		Size = UDim2.fromOffset(114, 126),
		BackgroundColor3 = WColors.PanelPaperShade,
		ClipsDescendants = true,
		ZIndex = 5,
	})
	new("UIStroke", {
		Color = WColors.Border,
		Thickness = 2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		LineJoinMode = Enum.LineJoinMode.Miter,
	}, portraitBox)

	local nameLabel = label(root, "", {
		Name = "HeroName",
		Position = UDim2.fromOffset(140, 42),
		Size = UDim2.new(1, -154, 0, 28),
		FontFace = WFaces.Heading,
		TextSize = 20,
		TextColor3 = WColors.Ink,
		ZIndex = 5,
	})

	local metaLabel = label(root, "", {
		Name = "Meta",
		Position = UDim2.fromOffset(140, 72),
		Size = UDim2.new(1, -154, 0, 24),
		FontFace = WFaces.Caption,
		TextSize = WText.Caption,
		TextColor3 = WColors.InkMuted,
		ZIndex = 5,
	})

	local statsLabel = label(root, "", {
		Name = "Stats",
		Position = UDim2.fromOffset(140, 100),
		Size = UDim2.new(1, -154, 0, 44),
		FontFace = WFaces.Action,
		TextSize = WText.Caption,
		TextColor3 = WColors.Ink,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 5,
	})

	local skillLabel = label(root, "", {
		Name = "Skill",
		Position = UDim2.fromOffset(14, 178),
		Size = UDim2.new(1, -28, 0, 88),
		FontFace = WFaces.Dialogue,
		TextSize = WText.Caption,
		TextColor3 = WColors.Ink,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 5,
	})

	local emptyLabel =
		label(root, "NO BACKUP BANKED\n\nTap Bank Alternate on the left to save a strong roll here before rerolling.", {
			Name = "EmptyHint",
			Position = UDim2.fromOffset(20, 56),
			Size = UDim2.new(1, -40, 1, -124),
			FontFace = WFaces.Dialogue,
			TextSize = WText.Caption,
			TextColor3 = WColors.InkMuted,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Center,
			Visible = false,
			ZIndex = 5,
		})

	local bankButton: TextButton? = nil
	if includeBank then
		local btn = makeButton(root, "Bank Alternate", "system", function()
			send(Actions.Bank)
		end)
		btn.Name = "BankButton"
		btn.ZIndex = 6
		bankButton = btn
	end

	local claimLabel = if slot == "current" then "Claim Current" else "Claim Banked"
	local claimButton = makeButton(root, claimLabel, "impact", function()
		send(Actions.Claim, slot)
	end)
	claimButton.Name = if slot == "current" then "ClaimCurrent" else "ClaimBanked"
	claimButton.ZIndex = 6

	return {
		root = root,
		accent = accent,
		strip = strip,
		slotTag = slotTag,
		portraitBox = portraitBox,
		rarityTag = rarityTag,
		nameLabel = nameLabel,
		metaLabel = metaLabel,
		skillLabel = skillLabel,
		statsLabel = statsLabel,
		emptyLabel = emptyLabel,
		bankButton = bankButton,
		claimButton = claimButton,
		figure = nil,
	}
end

local currentCard = buildCard("CurrentCard", "CURRENT ROLL", WColors.CaptionBg, true, "current")
local bankedCard = buildCard("BankedCard", "BANKED ALTERNATE", WColors.SystemCyanDeep, false, "banked")

-- Footer controls ---------------------------------------------------------------------------------

local footer = WebtoonPanel.frame(body, {
	name = "Footer",
	surface = "caption" :: WebtoonPanel.Surface,
	borderThickness = 2,
	borderColor = WColors.BorderLight,
	zIndex = 4,
})

local rerollsLabel =
	label(footer, `Free Rerolls Left: {StarterDraftConfig.MAX_REROLLS} / {StarterDraftConfig.MAX_REROLLS}`, {
		Name = "RerollsLeft",
		FontFace = WFaces.Action,
		TextSize = WText.Caption,
		TextColor3 = WColors.CaptionAccent,
		ZIndex = 5,
	})

local noticeLabel = label(footer, "", {
	Name = "Notice",
	FontFace = WFaces.Caption,
	TextSize = WText.Caption,
	TextColor3 = WColors.TextLightMuted,
	ZIndex = 5,
})

local rerollButton = makeButton(footer, "Free Reroll", "system", function()
	send(Actions.Reroll)
end)
rerollButton.Name = "RerollButton"
rerollButton.ZIndex = 6

local skipButton = makeButton(footer, "Skip Draft", "dark", function()
	local state = snapshot
	if state and state.status ~= "pending" then
		PanelRouter.close(PANEL_NAME)
		return
	end
	send(Actions.Skip)
end)
skipButton.Name = "SkipDraft"
skipButton.ZIndex = 6

-- Card rendering ----------------------------------------------------------------------------------

local function populateCard(card: CardRefs, heroId: string, canClaim: boolean, canBank: boolean)
	if card.figure then
		card.figure:Destroy()
		card.figure = nil
	end
	local hero = if heroId ~= "" then HeroRoster.getHero(heroId) else nil
	local hasHero = hero ~= nil
	card.portraitBox.Visible = hasHero
	card.rarityTag.Visible = hasHero
	card.nameLabel.Visible = hasHero
	card.metaLabel.Visible = hasHero
	card.skillLabel.Visible = hasHero
	card.statsLabel.Visible = hasHero
	card.emptyLabel.Visible = not hasHero

	if hero then
		local rarity = HeroRoster.Rarities[hero.rarity]
		local faction = HeroRoster.Factions[hero.faction]
		local accentColor = if rarity then rarity.color else WColors.CaptionAccent
		card.accent.Color = accentColor
		card.rarityTag.Text = if rarity then string.upper(rarity.label) else string.upper(hero.rarity)
		card.rarityTag.TextColor3 = WColors.CaptionAccent
		card.nameLabel.Text = hero.name
		card.metaLabel.Text = `{if faction then faction.name else hero.faction}  ·  {hero.roles}`
		local stats = HeroRoster.computeStats(hero.id, 1, 1)
		card.statsLabel.Text = `ATK {stats.ATK}   HP {stats.HP}\nDEF {stats.DEF}   SPD {stats.SPD}`
		card.skillLabel.Text = `{hero.active.name}: {hero.active.description}`
		card.figure = HeroSpriteAssets.CreateHeroFigure(hero.id, hero.faction, {
			size = UDim2.fromScale(0.92, 0.92),
			position = UDim2.fromScale(0.5, 0.96),
			anchorPoint = Vector2.new(0.5, 1),
			zIndex = 6,
			parent = card.portraitBox :: Instance,
		})
	else
		card.accent.Color = WColors.Border
	end

	if card.bankButton then
		setButtonEnabled(card.bankButton, canBank and not pending, "system")
		card.bankButton.Text = if snapshot
				and snapshot.status == "pending"
				and snapshot.current ~= ""
				and snapshot.current == snapshot.banked
			then "Banked"
			else "Bank Alternate"
	end
	setButtonEnabled(card.claimButton, hasHero and canClaim and not pending, "impact")
end

local function layoutCardButtons(card: CardRefs, buttonHeight: number)
	local pad = 12
	local y = -pad
	if card.bankButton then
		card.bankButton.AnchorPoint = Vector2.new(0, 1)
		card.bankButton.Position = UDim2.new(0, pad, 1, y)
		card.bankButton.Size = UDim2.new(0.47, -pad, 0, buttonHeight)
		card.claimButton.AnchorPoint = Vector2.new(1, 1)
		card.claimButton.Position = UDim2.new(1, -pad, 1, y)
		card.claimButton.Size = UDim2.new(0.49, -pad, 0, buttonHeight)
	else
		card.claimButton.AnchorPoint = Vector2.new(0.5, 1)
		card.claimButton.Position = UDim2.new(0.5, 0, 1, y)
		card.claimButton.Size = UDim2.new(1, -pad * 2, 0, buttonHeight)
	end
end

local function render()
	local state = snapshot
	if not state then
		currentCard.slotTag.Text = "CURRENT ROLL"
		bankedCard.slotTag.Text = "BANKED ALTERNATE"
		populateCard(currentCard, "", false, false)
		populateCard(bankedCard, "", false, false)
		rerollsLabel.Text = `Free Rerolls Left: {StarterDraftConfig.MAX_REROLLS} / {StarterDraftConfig.MAX_REROLLS}`
		rerollButton.Text = `Free Reroll ({StarterDraftConfig.MAX_REROLLS})`
		skipButton.Text = "Skip Draft"
		setButtonEnabled(rerollButton, false, "system")
		setButtonEnabled(skipButton, false, "dark")
		noticeLabel.Text = "Loading starter recruit draft..."
		noticeLabel.TextColor3 = WColors.TextLightMuted
		return
	end

	local isPending = state.status == "pending"
	local canBank = isPending and state.current ~= "" and state.current ~= state.banked
	local canReroll = isPending and state.current ~= "" and state.rerollsLeft > 0

	if state.status == "claimed" then
		local claimedHero = HeroRoster.getHero(state.claimedHeroId)
		local heroName = if claimedHero then claimedHero.name else state.claimedHeroId
		local outcome = if state.claimed and not state.claimed.isNew
			then `+{state.claimed.shardsGained} shards`
			else "New recruit"
		if rulesBox.tag then
			rulesBox.tag.Text = "DRAFT COMPLETE · RECEIPT"
			rulesBox.tag.TextColor3 = WColors.CaptionAccent
			rulesBox.accent.BackgroundColor3 = WColors.CaptionAccent
		end
		rulesBox.text.Text =
			`Claimed {heroName} ({outcome}) · Rerolls used: {state.rerollsUsed} / {state.maxRerolls} · 0 Edicts spent.`
		currentCard.slotTag.Text = "CLAIMED RECRUIT"
		bankedCard.slotTag.Text = "BANKED ALTERNATE"
		populateCard(currentCard, state.claimedHeroId, false, false)
		populateCard(bankedCard, "", false, false)
		bankedCard.emptyLabel.Text = `DRAFT CLAIMED\n\n{heroName} is now on your roster.\nTap Done below to return.`
		currentCard.claimButton.Text = "Claimed"
		rerollsLabel.Text = `Draft Claimed · Rerolls Used: {state.rerollsUsed} / {state.maxRerolls}`
		rerollButton.Text = "Draft Complete"
		skipButton.Text = "Done"
		setButtonEnabled(rerollButton, false, "system")
		setButtonEnabled(skipButton, true, "impact")
		noticeLabel.Text = `{heroName} ({outcome}) added to your roster.`
		noticeLabel.TextColor3 = WColors.TextLight
		return
	elseif state.status == "skipped" then
		if rulesBox.tag then
			rulesBox.tag.Text = "STARTER DRAFT SKIPPED"
			rulesBox.tag.TextColor3 = WColors.TextLightMuted
			rulesBox.accent.BackgroundColor3 = WColors.TextLightMuted
		end
		rulesBox.text.Text =
			`Starter Draft dismissed · Free rerolls used: {state.rerollsUsed} / {state.maxRerolls} · 0 Edicts spent.`
		currentCard.slotTag.Text = "CURRENT ROLL"
		bankedCard.slotTag.Text = "BANKED ALTERNATE"
		populateCard(currentCard, "", false, false)
		populateCard(bankedCard, "", false, false)
		rerollsLabel.Text = `Draft Skipped · Rerolls Used: {state.rerollsUsed} / {state.maxRerolls}`
		rerollButton.Text = "Draft Closed"
		skipButton.Text = "Close"
		setButtonEnabled(rerollButton, false, "system")
		setButtonEnabled(skipButton, true, "dark")
		noticeLabel.Text = "Starter Recruit Draft dismissed."
		noticeLabel.TextColor3 = WColors.TextLightMuted
		return
	end

	if rulesBox.tag then
		rulesBox.tag.Text = "ONE-TIME FREE RECRUIT DRAFT"
		rulesBox.tag.TextColor3 = WColors.CaptionAccent
		rulesBox.accent.BackgroundColor3 = WColors.CaptionAccent
	end
	rulesBox.text.Text = DEFAULT_RULES_TEXT
	currentCard.slotTag.Text = "CURRENT ROLL"
	bankedCard.slotTag.Text = "BANKED ALTERNATE"
	currentCard.claimButton.Text = "Claim Current"
	bankedCard.claimButton.Text = "Claim Banked"
	bankedCard.emptyLabel.Text =
		"NO BACKUP BANKED\n\nTap Bank Alternate on the left to save a strong roll here before rerolling."

	populateCard(currentCard, state.current, isPending, canBank)
	populateCard(bankedCard, state.banked, isPending and state.banked ~= "", false)

	rerollsLabel.Text = if state.rerollsLeft > 0
		then `Free Rerolls Left: {state.rerollsLeft} / {state.maxRerolls}`
		else `0 / {state.maxRerolls} Free Rerolls Left — Claim Current or Banked`
	rerollButton.Text = if state.rerollsLeft > 0 then `Free Reroll ({state.rerollsLeft})` else "No Rerolls Left"
	skipButton.Text = "Skip Draft"
	setButtonEnabled(rerollButton, canReroll and not pending, "system")
	setButtonEnabled(skipButton, isPending and not pending, "dark")

	if noticeText ~= "" then
		noticeLabel.Text = noticeText
		noticeLabel.TextColor3 = if noticeOk then WColors.TextLight else WColors.ImpactBright
	elseif state.banked ~= "" then
		local bankedHero = HeroRoster.getHero(state.banked)
		noticeLabel.Text = `Banked backup ready: {if bankedHero then bankedHero.name else state.banked}`
		noticeLabel.TextColor3 = WColors.SystemCyan
	else
		noticeLabel.Text = "Tap Bank Alternate to lock a backup before rerolling."
		noticeLabel.TextColor3 = WColors.TextLightMuted
	end
end

-- Responsive layout (desktop / tablet / PhoneSheet) -----------------------------------------------

local function layoutDesktop()
	panel.Size = UDim2.fromOffset(PANEL_SIZE.X, PANEL_SIZE.Y)
	header.Visible = true
	body.Position = UDim2.fromOffset(0, HEADER_HEIGHT)
	body.Size = UDim2.new(1, 0, 1, -HEADER_HEIGHT)

	rulesBox.root.Position = UDim2.fromOffset(MARGIN, 10)
	rulesBox.root.Size = UDim2.new(1, -MARGIN * 2, 0, 62)

	local cardTop = 80
	local cardHeight = PANEL_SIZE.Y - HEADER_HEIGHT - cardTop - FOOTER_HEIGHT - 16
	local cardWidth = (PANEL_SIZE.X - MARGIN * 2 - CARD_GAP) // 2

	currentCard.root.Position = UDim2.fromOffset(MARGIN, cardTop)
	currentCard.root.Size = UDim2.fromOffset(cardWidth, cardHeight)
	bankedCard.root.Position = UDim2.fromOffset(MARGIN + cardWidth + CARD_GAP, cardTop)
	bankedCard.root.Size = UDim2.fromOffset(cardWidth, cardHeight)

	layoutCardButtons(currentCard, 40)
	layoutCardButtons(bankedCard, 40)

	footer.Position = UDim2.new(0, MARGIN, 1, -(FOOTER_HEIGHT + 8))
	footer.Size = UDim2.new(1, -MARGIN * 2, 0, FOOTER_HEIGHT)
	rerollsLabel.Position = UDim2.fromOffset(12, 8)
	rerollsLabel.Size = UDim2.new(1, -340, 0, 24)
	noticeLabel.Position = UDim2.fromOffset(12, 36)
	noticeLabel.Size = UDim2.new(1, -340, 0, 24)
	rerollButton.AnchorPoint = Vector2.new(1, 0.5)
	rerollButton.Position = UDim2.new(1, -142, 0.5, 0)
	rerollButton.Size = UDim2.fromOffset(172, 44)
	skipButton.AnchorPoint = Vector2.new(1, 0.5)
	skipButton.Position = UDim2.new(1, -12, 0.5, 0)
	skipButton.Size = UDim2.fromOffset(120, 44)
end

local function layoutPhone(room: Vector2): Vector2
	local touch = Viewport.TOUCH_MIN
	local pad = 12
	local width = room.X
	local innerW = width - pad * 2
	local cardHeight = 336

	header.Visible = true
	body.Position = UDim2.fromOffset(0, HEADER_HEIGHT)
	body.Size = UDim2.new(1, 0, 1, -HEADER_HEIGHT)

	rulesBox.root.Position = UDim2.fromOffset(pad, 8)
	rulesBox.root.Size = UDim2.fromOffset(innerW, 82)

	local y = 98
	currentCard.root.Position = UDim2.fromOffset(pad, y)
	currentCard.root.Size = UDim2.fromOffset(innerW, cardHeight)
	y += cardHeight + 12

	bankedCard.root.Position = UDim2.fromOffset(pad, y)
	bankedCard.root.Size = UDim2.fromOffset(innerW, cardHeight)
	y += cardHeight + 12

	layoutCardButtons(currentCard, touch)
	layoutCardButtons(bankedCard, touch)

	local footerH = 118
	footer.Position = UDim2.fromOffset(pad, y)
	footer.Size = UDim2.fromOffset(innerW, footerH)
	rerollsLabel.Position = UDim2.fromOffset(10, 8)
	rerollsLabel.Size = UDim2.fromOffset(innerW - 20, 24)
	noticeLabel.Position = UDim2.fromOffset(10, 34)
	noticeLabel.Size = UDim2.fromOffset(innerW - 20, 24)

	local halfW = (innerW - 30) // 2
	rerollButton.AnchorPoint = Vector2.new(0, 1)
	rerollButton.Position = UDim2.new(0, 10, 1, -10)
	rerollButton.Size = UDim2.fromOffset(halfW, touch)
	skipButton.AnchorPoint = Vector2.new(1, 1)
	skipButton.Position = UDim2.new(1, -10, 1, -10)
	skipButton.Size = UDim2.fromOffset(halfW, touch)

	local totalH = HEADER_HEIGHT + y + footerH + 14
	panel.Size = UDim2.fromOffset(width, totalH)
	return Vector2.new(width, totalH)
end

local sheet: PhoneSheet.Sheet
local function updateScale()
	if sheet and sheet.hosted() then
		panelScale.Scale = 1
		return
	end
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local viewport = camera.ViewportSize
	panelScale.Scale = math.min(1, (viewport.X - 24) / PANEL_SIZE.X, (viewport.Y - 24) / PANEL_SIZE.Y)
end

sheet = PhoneSheet.attach({
	panel = panel,
	designSize = PANEL_SIZE,
	scale = panelScale,
	title = "STARTER RECRUIT DRAFT",
	hide = closeButton,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
	measure = function(room: Vector2): Vector2
		if Viewport.isPhone() then
			return layoutPhone(room)
		end
		layoutDesktop()
		updateScale()
		return PANEL_SIZE
	end,
})

if not sheet.hosted() then
	layoutDesktop()
	updateScale()
end
Viewport.onChanged(function()
	if not sheet.hosted() then
		layoutDesktop()
		updateScale()
	end
end)

-- Panel registration & auto-open handoff ----------------------------------------------------------

local function canOpenDraft(): boolean
	local state = snapshot
	return state ~= nil
		and state.status == "pending"
		and IntroGate.isOpen(player)
		and PanelRouter.current() == PanelRouter.NONE
end

local RESUME_LABEL = "Starter Draft"
local RESUME_WIDTH = 128
local resumeButton = makeButton(screenGui, RESUME_LABEL, "system", function()
	if canOpenDraft() then
		PanelRouter.open(PANEL_NAME)
	end
end)
resumeButton.Name = "ResumeStarterDraft"
resumeButton.AnchorPoint = Vector2.new(1, 0)
resumeButton.Visible = false

local function positionResumeButton()
	local width = RESUME_WIDTH
	if Viewport.class() == "desktop" then
		-- Beside the idle chest, below the wallet.
		resumeButton.Position = UDim2.new(1, -114, 0, 64)
	else
		local gap = Viewport.GAP_MIN
		local inset = Viewport.insets()
		local safe = Viewport.safeSize()
		local topbar = Viewport.topbar()
		local left = math.max(topbar.Min.X - inset.left, 0) + gap
		local right = math.min(topbar.Max.X - inset.left, safe.X) - gap
		if right - left >= RESUME_WIDTH then
			resumeButton.Position = UDim2.fromOffset(right, 4)
		elseif safe.X >= 600 and safe.X > safe.Y then
			-- The middle of the compact HUD row is between the name plaque and wallet.
			local nameRight = 188
			local walletLeft = safe.X - 342
			local rowRight = walletLeft - gap
			width = math.min(RESUME_WIDTH, rowRight - nameRight - gap)
			resumeButton.Position = UDim2.fromOffset(rowRight, math.max(Viewport.SHEET_HEADER, topbar.Height) + gap)
		else
			-- Portrait layouts have room above the stacked bottom controls.
			local aboveControls = Viewport.PHONE_BAR + 2 * Viewport.TOUCH_MIN + gap
			resumeButton.Position = UDim2.new(1, -gap, 1, -aboveControls)
		end
	end
	resumeButton.Size = UDim2.fromOffset(width, Viewport.TOUCH_MIN)
	resumeButton.Text = if width < 110 then "Draft" else RESUME_LABEL
end
Viewport.onChanged(positionResumeButton)
positionResumeButton()

local function refreshHandoff()
	local canOpen = canOpenDraft()
	resumeButton.Visible = canOpen and offered
	if canOpen and not offered then
		offered = true
		PanelRouter.open(PANEL_NAME)
	end
end

PanelRouter.register(PANEL_NAME, {
	roots = { panel, backdrop },
	close = { closeButton, backdrop },
	onOpen = function()
		offered = true
		resumeButton.Visible = false
		updateScale()
		render()
		if actionRemote and not snapshot then
			actionRemote:FireServer(Actions.Sync)
		end
	end,
})

UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.Escape and PanelRouter.isOpen(PANEL_NAME) then
		PanelRouter.close(PANEL_NAME)
	end
end)

player:GetAttributeChangedSignal(IntroGate.ATTRIBUTE):Connect(refreshHandoff)
PanelRouter.onChanged(refreshHandoff)

-- Remote binding (non-blocking so the panel still registers when the server is absent) ------------

task.spawn(function()
	local action = StarterDraftRemotes.getRemote(StarterDraftRemotes.ACTION)
	local sync = StarterDraftRemotes.getRemote(StarterDraftRemotes.SYNC)
	actionRemote = action

	sync.OnClientEvent:Connect(function(nextSnapshot: Snapshot, notice: Notice?)
		pending = false
		snapshot = nextSnapshot
		if notice then
			noticeText = notice.text
			noticeOk = notice.ok
		elseif nextSnapshot.status == "pending" then
			noticeText = ""
			noticeOk = true
		end
		render()
		if nextSnapshot.status == "skipped" then
			PanelRouter.close(PANEL_NAME)
		end
		refreshHandoff()
	end)

	action:FireServer(Actions.Sync)
end)
