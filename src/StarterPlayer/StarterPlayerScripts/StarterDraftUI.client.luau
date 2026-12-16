--!strict

-- One-time Starter Recruit Draft panel: parchment-and-lacquer comparison of the player's current
-- candidate and optional banked alternate, with bounded free rerolls.
-- Display only: every action goes to StarterDraftAction; StarterDraftSync is the truth.
-- Opens via PanelRouter ("StarterDraft") after Elder Shen's welcome scroll or on rejoin while pending.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local HeroRoster = require(ReplicatedStorage.HeroRoster)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local IntroGate = require(ReplicatedStorage.Shared.IntroGate)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local StarterDraftConfig = require(ReplicatedStorage.Shared.StarterDraftConfig)
local StarterDraftRemotes = require(ReplicatedStorage.Shared.StarterDraftRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Snapshot = StarterDraftRemotes.Snapshot
type Notice = StarterDraftRemotes.Notice

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

local Actions = StarterDraftRemotes.Actions
local PANEL_NAME = StarterDraftRemotes.PANEL_NAME

local C = {
	Parchment = UITheme.Colors.Parchment,
	ParchmentDeep = UITheme.Colors.ParchmentDeep,
	ParchmentShade = UITheme.Colors.ParchmentShade,
	Lacquer = UITheme.Colors.LacquerLight,
	LacquerDeep = UITheme.Colors.Lacquer,
	Gold = UITheme.Colors.Gold,
	GoldPale = UITheme.Colors.GoldPale,
	Ink = UITheme.Colors.Ink,
	InkSoft = UITheme.Colors.InkSoft,
	Seal = UITheme.Colors.Cinnabar,
	Cream = UITheme.Colors.Text,
	Error = Color3.fromRGB(168, 44, 34),
}

local SERIF_BOLD = UITheme.Faces.Title
local SANS = UITheme.Faces.Body
local SANS_BOLD = UITheme.Faces.Button
local NUMBERS = UITheme.Faces.Numbers

local PANEL_SIZE = Vector2.new(860, 560)
local HEADER_HEIGHT = 54
local FOOTER_HEIGHT = 68
local CARD_GAP = 16
local MARGIN = 20

local actionRemote: RemoteEvent? = nil
local snapshot: Snapshot? = nil
local pending = false
local autoOpened = false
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

local function corner(parent: Instance, radius: number)
	new("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

local function border(parent: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	return new("UIStroke", {
		Color = color,
		Thickness = thickness,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, parent)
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
		FontFace = SANS,
		TextSize = 15,
		TextColor3 = C.Ink,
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

local function makeButton(parent: Instance, text: string, color: Color3, onClick: () -> ()): TextButton
	local button: TextButton = new("TextButton", {
		Text = text,
		FontFace = SANS_BOLD,
		TextSize = 15,
		TextColor3 = C.Cream,
		BackgroundColor3 = color,
		AutoButtonColor = true,
		Selectable = true,
		BorderSizePixel = 0,
	}, parent)
	MurimFrame.button(button)
	button.Activated:Connect(onClick)
	return button
end

local function setButtonEnabled(button: TextButton, enabled: boolean, activeColor: Color3)
	button.Active = enabled
	button.Selectable = enabled
	button.AutoButtonColor = enabled
	button.BackgroundColor3 = if enabled then activeColor else C.ParchmentShade
	button.TextColor3 = if enabled then C.Cream else C.InkSoft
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
	BackgroundColor3 = C.Parchment,
	Active = true,
	ZIndex = 2,
})
corner(panel, 4)
border(panel, C.Lacquer, 3)
MurimFrame.dress(panel, { rollers = false })
local panelScale: UIScale = new("UIScale", {}, panel)

local header = frame(panel, {
	Name = "Header",
	Size = UDim2.new(1, 0, 0, HEADER_HEIGHT),
	BackgroundColor3 = C.Lacquer,
	ZIndex = 5,
})
MurimFrame.plaque(header)
frame(header, {
	Position = UDim2.new(0, 0, 1, -2),
	Size = UDim2.new(1, 0, 0, 2),
	BackgroundColor3 = C.Gold,
	ZIndex = 6,
})
local titleLabel = label(header, "選才帖   STARTER RECRUIT DRAFT", {
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = SERIF_BOLD,
	TextSize = 22,
	TextColor3 = C.GoldPale,
	ZIndex = 6,
})
new("UIStroke", {
	Color = C.LacquerDeep,
	Thickness = 1.5,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
}, titleLabel)

local closeButton: TextButton = new("TextButton", {
	Name = "Close",
	Text = UITheme.Glyphs.Close,
	FontFace = SANS_BOLD,
	TextSize = 18,
	TextColor3 = C.GoldPale,
	BackgroundColor3 = C.LacquerDeep,
	AutoButtonColor = true,
	Selectable = true,
	Size = UDim2.fromOffset(36, 36),
	Position = UDim2.new(1, -46, 0, 9),
	ZIndex = 7,
}, header)
MurimFrame.closeSeal(closeButton)
InfoTip.attachBeside(closeButton, "StarterDraft")

local body = frame(panel, {
	Name = "Body",
	Position = UDim2.fromOffset(0, HEADER_HEIGHT),
	Size = UDim2.new(1, 0, 1, -HEADER_HEIGHT),
	BackgroundTransparency = 1,
	ZIndex = 3,
})

local introLabel = label(
	body,
	"Choose one standard hero to join your sect. Bank a favorite before using your free rerolls — no Edicts or pity spent.",
	{
		Name = "Subtitle",
		Position = UDim2.fromOffset(MARGIN, 10),
		Size = UDim2.new(1, -MARGIN * 2, 0, 34),
		TextSize = 15,
		TextColor3 = C.InkSoft,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 4,
	}
)

-- Hero comparison cards ---------------------------------------------------------------------------

type CardRefs = {
	root: Frame,
	accent: UIStroke,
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

local function buildCard(name: string, tagText: string, includeBank: boolean, slot: StarterDraftConfig.Slot): CardRefs
	local root = frame(body, {
		Name = name,
		BackgroundColor3 = C.ParchmentDeep,
		ZIndex = 4,
	})
	corner(root, 6)
	local accent = border(root, C.Gold, 2, 0.2)

	local slotTag = label(root, tagText, {
		Name = "SlotTag",
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.new(0.55, 0, 0, 22),
		FontFace = SANS_BOLD,
		TextSize = 15,
		TextColor3 = C.InkSoft,
		ZIndex = 5,
	})

	local rarityTag = label(root, "", {
		Name = "Rarity",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 10),
		Size = UDim2.fromOffset(110, 22),
		FontFace = SANS_BOLD,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 5,
	})

	local portraitBox = frame(root, {
		Name = "Portrait",
		Position = UDim2.fromOffset(14, 40),
		Size = UDim2.fromOffset(116, 132),
		BackgroundColor3 = C.Parchment,
		ClipsDescendants = true,
		ZIndex = 5,
	})
	corner(portraitBox, 6)
	border(portraitBox, C.Gold, 1.5, 0.35)

	local nameLabel = label(root, "", {
		Name = "HeroName",
		Position = UDim2.fromOffset(142, 40),
		Size = UDim2.new(1, -156, 0, 28),
		FontFace = SERIF_BOLD,
		TextSize = 20,
		TextColor3 = C.Ink,
		ZIndex = 5,
	})

	local metaLabel = label(root, "", {
		Name = "Meta",
		Position = UDim2.fromOffset(142, 70),
		Size = UDim2.new(1, -156, 0, 24),
		TextSize = 15,
		TextColor3 = C.InkSoft,
		ZIndex = 5,
	})

	local statsLabel = label(root, "", {
		Name = "Stats",
		Position = UDim2.fromOffset(142, 98),
		Size = UDim2.new(1, -156, 0, 44),
		FontFace = NUMBERS,
		TextSize = 15,
		TextColor3 = C.Ink,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 5,
	})

	local skillLabel = label(root, "", {
		Name = "Skill",
		Position = UDim2.fromOffset(14, 182),
		Size = UDim2.new(1, -28, 0, 86),
		TextSize = 15,
		TextColor3 = C.Ink,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 5,
	})

	local emptyLabel = label(
		root,
		"No alternate saved yet.\n\nPress Bank Alternate on the left to save a strong recruit here as your backup before rerolling.",
		{
			Name = "EmptyHint",
			Position = UDim2.fromOffset(20, 56),
			Size = UDim2.new(1, -40, 1, -124),
			TextSize = 15,
			TextColor3 = C.InkSoft,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Center,
			Visible = false,
			ZIndex = 5,
		}
	)

	local bankButton: TextButton? = nil
	if includeBank then
		local btn = makeButton(root, "Bank Alternate", C.Lacquer, function()
			send(Actions.Bank)
		end)
		btn.Name = "BankButton"
		btn.ZIndex = 6
		bankButton = btn
	end

	local claimLabel = if slot == "current" then "Recruit Hero" else "Recruit Saved"
	local claimButton = makeButton(root, claimLabel, C.Seal, function()
		send(Actions.Claim, slot)
	end)
	claimButton.Name = if slot == "current" then "ClaimCurrent" else "ClaimBanked"
	claimButton.ZIndex = 6

	return {
		root = root,
		accent = accent,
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

local currentCard = buildCard("CurrentCard", "CURRENT CANDIDATE", true, "current")
local bankedCard = buildCard("BankedCard", "SAVED ALTERNATE", false, "banked")

-- Footer controls ---------------------------------------------------------------------------------

local footer = frame(body, {
	Name = "Footer",
	BackgroundTransparency = 1,
	ZIndex = 4,
})

local rerollsLabel =
	label(footer, `Free Rerolls Left: {StarterDraftConfig.MAX_REROLLS} / {StarterDraftConfig.MAX_REROLLS}`, {
		Name = "RerollsLeft",
		FontFace = NUMBERS,
		TextSize = 15,
		TextColor3 = C.Ink,
		ZIndex = 5,
	})

local noticeLabel = label(footer, "", {
	Name = "Notice",
	TextSize = 15,
	TextColor3 = C.InkSoft,
	ZIndex = 5,
})

local rerollButton = makeButton(footer, "Free Reroll", C.Lacquer, function()
	send(Actions.Reroll)
end)
rerollButton.Name = "RerollButton"
rerollButton.ZIndex = 6

local skipButton = makeButton(footer, "Skip Draft", C.LacquerDeep, function()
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
		local accentColor = if rarity then rarity.color else C.Gold
		card.accent.Color = accentColor
		card.rarityTag.Text = if rarity then string.upper(rarity.label) else hero.rarity
		card.rarityTag.TextColor3 = accentColor
		card.nameLabel.Text = `{hero.name}  {hero.chineseName}`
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
		card.accent.Color = C.Gold
	end

	if card.bankButton then
		setButtonEnabled(card.bankButton, canBank and not pending, C.Lacquer)
		card.bankButton.Text = if snapshot
				and snapshot.current ~= ""
				and snapshot.current == snapshot.banked
			then "Saved"
			else "Bank Alternate"
	end
	setButtonEnabled(card.claimButton, hasHero and canClaim and not pending, C.Seal)
end

local function layoutCardButtons(card: CardRefs, buttonHeight: number)
	local pad = 14
	local y = -pad
	if card.bankButton then
		card.bankButton.AnchorPoint = Vector2.new(0, 1)
		card.bankButton.Position = UDim2.new(0, pad, 1, y)
		card.bankButton.Size = UDim2.new(0.46, -pad, 0, buttonHeight)
		card.claimButton.AnchorPoint = Vector2.new(1, 1)
		card.claimButton.Position = UDim2.new(1, -pad, 1, y)
		card.claimButton.Size = UDim2.new(0.50, -pad, 0, buttonHeight)
	else
		card.claimButton.AnchorPoint = Vector2.new(0.5, 1)
		card.claimButton.Position = UDim2.new(0.5, 0, 1, y)
		card.claimButton.Size = UDim2.new(1, -pad * 2, 0, buttonHeight)
	end
end

local function render()
	local state = snapshot
	if not state then
		populateCard(currentCard, "", false, false)
		populateCard(bankedCard, "", false, false)
		rerollsLabel.Text = `Free Rerolls Left: {StarterDraftConfig.MAX_REROLLS} / {StarterDraftConfig.MAX_REROLLS}`
		setButtonEnabled(rerollButton, false, C.Lacquer)
		setButtonEnabled(skipButton, false, C.LacquerDeep)
		noticeLabel.Text = "Loading starter recruit draft..."
		noticeLabel.TextColor3 = C.InkSoft
		return
	end

	local isPending = state.status == "pending"
	local canBank = isPending and state.current ~= "" and state.current ~= state.banked
	local canReroll = isPending and state.current ~= "" and state.rerollsLeft > 0
	populateCard(currentCard, state.current, isPending, canBank)
	populateCard(bankedCard, state.banked, isPending and state.banked ~= "", false)

	rerollsLabel.Text = `Free Rerolls Left: {state.rerollsLeft} / {state.maxRerolls}`
	setButtonEnabled(rerollButton, canReroll and not pending, C.Lacquer)
	setButtonEnabled(skipButton, isPending and not pending, C.LacquerDeep)

	if state.status == "claimed" then
		local hero = HeroRoster.getHero(state.claimedHeroId)
		noticeLabel.Text = `{if hero then hero.name else state.claimedHeroId} has joined your sect.`
		noticeLabel.TextColor3 = C.Ink
	elseif state.status == "skipped" then
		noticeLabel.Text = "Starter Recruit Draft dismissed."
		noticeLabel.TextColor3 = C.InkSoft
	else
		noticeLabel.Text = noticeText
		noticeLabel.TextColor3 = if noticeOk then C.InkSoft else C.Error
	end
end

-- Responsive layout (desktop / tablet / PhoneSheet) -----------------------------------------------

local function layoutDesktop()
	panel.Size = UDim2.fromOffset(PANEL_SIZE.X, PANEL_SIZE.Y)
	header.Visible = true
	body.Position = UDim2.fromOffset(0, HEADER_HEIGHT)
	body.Size = UDim2.new(1, 0, 1, -HEADER_HEIGHT)

	introLabel.Position = UDim2.fromOffset(MARGIN, 10)
	introLabel.Size = UDim2.new(1, -MARGIN * 2, 0, 32)

	local cardTop = 50
	local cardHeight = PANEL_SIZE.Y - HEADER_HEIGHT - cardTop - FOOTER_HEIGHT - 12
	local cardWidth = (PANEL_SIZE.X - MARGIN * 2 - CARD_GAP) // 2

	currentCard.root.Position = UDim2.fromOffset(MARGIN, cardTop)
	currentCard.root.Size = UDim2.fromOffset(cardWidth, cardHeight)
	bankedCard.root.Position = UDim2.fromOffset(MARGIN + cardWidth + CARD_GAP, cardTop)
	bankedCard.root.Size = UDim2.fromOffset(cardWidth, cardHeight)

	layoutCardButtons(currentCard, 38)
	layoutCardButtons(bankedCard, 38)

	footer.Position = UDim2.new(0, MARGIN, 1, -FOOTER_HEIGHT)
	footer.Size = UDim2.new(1, -MARGIN * 2, 0, FOOTER_HEIGHT)
	rerollsLabel.Position = UDim2.fromOffset(0, 6)
	rerollsLabel.Size = UDim2.fromOffset(240, 24)
	noticeLabel.Position = UDim2.fromOffset(0, 32)
	noticeLabel.Size = UDim2.new(1, -320, 0, 26)
	rerollButton.AnchorPoint = Vector2.new(1, 0.5)
	rerollButton.Position = UDim2.new(1, -132, 0.5, 0)
	rerollButton.Size = UDim2.fromOffset(156, 40)
	skipButton.AnchorPoint = Vector2.new(1, 0.5)
	skipButton.Position = UDim2.fromScale(1, 0.5)
	skipButton.Size = UDim2.fromOffset(118, 40)
end

local function layoutPhone(room: Vector2): Vector2
	local touch = Viewport.TOUCH_MIN
	local pad = 12
	local width = room.X
	local innerW = width - pad * 2
	local cardHeight = 328

	header.Visible = true
	body.Position = UDim2.fromOffset(0, HEADER_HEIGHT)
	body.Size = UDim2.new(1, 0, 1, -HEADER_HEIGHT)

	introLabel.Position = UDim2.fromOffset(pad, 8)
	introLabel.Size = UDim2.fromOffset(innerW, 40)

	local y = 54
	currentCard.root.Position = UDim2.fromOffset(pad, y)
	currentCard.root.Size = UDim2.fromOffset(innerW, cardHeight)
	y += cardHeight + 12

	bankedCard.root.Position = UDim2.fromOffset(pad, y)
	bankedCard.root.Size = UDim2.fromOffset(innerW, cardHeight)
	y += cardHeight + 12

	layoutCardButtons(currentCard, touch)
	layoutCardButtons(bankedCard, touch)

	local footerH = 104
	footer.Position = UDim2.fromOffset(pad, y)
	footer.Size = UDim2.fromOffset(innerW, footerH)
	rerollsLabel.Position = UDim2.fromOffset(0, 0)
	rerollsLabel.Size = UDim2.fromOffset(innerW, 22)
	noticeLabel.Position = UDim2.fromOffset(0, 24)
	noticeLabel.Size = UDim2.fromOffset(innerW, 24)

	local halfW = (innerW - 10) // 2
	rerollButton.AnchorPoint = Vector2.new(0, 1)
	rerollButton.Position = UDim2.fromScale(0, 1)
	rerollButton.Size = UDim2.fromOffset(halfW, touch)
	skipButton.AnchorPoint = Vector2.new(1, 1)
	skipButton.Position = UDim2.fromScale(1, 1)
	skipButton.Size = UDim2.fromOffset(halfW, touch)

	local totalH = HEADER_HEIGHT + y + footerH + 12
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
	title = "選才帖   STARTER DRAFT",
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

local function tryAutoOpen(force: boolean?)
	if autoOpened and not force then
		return
	end
	local state = snapshot
	if not state or state.status ~= "pending" then
		return
	end
	if not IntroGate.isOpen(player) then
		return
	end
	if PanelRouter.current() ~= PanelRouter.NONE then
		return
	end
	autoOpened = true
	PanelRouter.open(PANEL_NAME)
end

PanelRouter.register(PANEL_NAME, {
	roots = { panel, backdrop },
	close = { closeButton, backdrop },
	onOpen = function()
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

player:GetAttributeChangedSignal(IntroGate.ATTRIBUTE):Connect(function()
	tryAutoOpen(false)
end)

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
		if nextSnapshot.status == "claimed" or nextSnapshot.status == "skipped" then
			if PanelRouter.isOpen(PANEL_NAME) then
				PanelRouter.close(PANEL_NAME)
			end
		elseif nextSnapshot.autoOpen then
			tryAutoOpen(true)
		else
			tryAutoOpen(false)
		end
	end)

	action:FireServer(Actions.Sync)
end)
