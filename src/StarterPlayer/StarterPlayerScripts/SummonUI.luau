--!strict

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local CharacterArt = require(ReplicatedStorage.Shared.CharacterArt)
local Characters = require(ReplicatedStorage.Shared.Characters)
local MurimVFX = require(ReplicatedStorage.Shared.MurimVFX)
local RemotesModule = require(ReplicatedStorage.Shared.Remotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Summons = require(ReplicatedStorage.Shared.Summons)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

type DisplayEntry = {
	id: string,
	isCharacter: boolean,
	name: string,
	subtitle: string?,
	rarity: string,
	bonusText: string,
	shortBonusText: string,
	lore: string,
}

local Colors = UITheme.Colors

local OVERLAY_FADE_TIME = 0.35
local OVERLAY_TRANSPARENCY = 0.16
local CARD_FADE_TIME = 0.45
local CARD_STAGGER = 0.08
local CARD_RISE = 12
local SEAL_HOLD_TIME = 1.0
-- MurimVFX.PlaySealReveal: 0.3s pause, 0.42s press, 0.12s settle before the hold begins.
local SEAL_SETTLE_TIME = 0.84
local EPIC_RANK = Summons.getRarityRank("epic")
local LEGENDARY_RANK = Summons.getRarityRank("legendary")

local summonGui: ScreenGui? = nil
local isAnimating = false
local tutorialReveal: ScreenGui? = nil
local tutorialPresented = false
local animationClosedEvent = Instance.new("BindableEvent")

local SummonUI = {}

-- Fires with `isTutorial: boolean` when recruitment is confirmed or a regular summon reveal is dismissed.
SummonUI.AnimationClosed = animationClosedEvent.Event

local function getRarityTier(rarityId: string): Summons.RarityTier
	return Summons.getRarityTier(rarityId) or Summons.RarityTiers[1]
end

local function tween(instance: Instance, time: number, props: { [string]: any }): Tween
	local t =
		TweenService:Create(instance, TweenInfo.new(time, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), props)
	t:Play()
	return t
end

local function addCorner(parent: GuiObject, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local function addStroke(parent: GuiObject, color: Color3, transparency: number, thickness: number): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color
	stroke.Transparency = transparency
	stroke.Thickness = thickness
	stroke.Parent = parent
	return stroke
end

local function createLabel(name: string, parent: Instance, text: string, font: Font, size: number, color: Color3)
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Text = text
	label.FontFace = font
	label.TextSize = size
	label.TextColor3 = color
	label.TextWrapped = true
	label.Parent = parent
	return label
end

local function createSummonPanel(): ScreenGui
	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "SummonPanel"
	screenGui.ResetOnSpawn = false
	screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.Enabled = false

	local overlay = Instance.new("Frame")
	overlay.Name = "Overlay"
	overlay.Size = UDim2.new(1, 0, 1, 0)
	overlay.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	overlay.BackgroundTransparency = 0.5
	overlay.BorderSizePixel = 0
	overlay.Parent = screenGui

	local panelFrame = Instance.new("Frame")
	panelFrame.Name = "PanelFrame"
	panelFrame.Size = UDim2.new(0, 500, 0, 350)
	panelFrame.Position = UDim2.new(0.5, 0, 0.5, 0)
	panelFrame.AnchorPoint = Vector2.new(0.5, 0.5)
	panelFrame.BackgroundColor3 = UITheme.Colors.Ink
	panelFrame.BorderSizePixel = 0
	panelFrame.Parent = screenGui

	local panelCorner = Instance.new("UICorner")
	panelCorner.CornerRadius = UDim.new(0, UITheme.Sizes.CornerRadius)
	panelCorner.Parent = panelFrame

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, UITheme.Sizes.Padding * 2)
	padding.PaddingBottom = UDim.new(0, UITheme.Sizes.Padding * 2)
	padding.PaddingLeft = UDim.new(0, UITheme.Sizes.Padding * 2)
	padding.PaddingRight = UDim.new(0, UITheme.Sizes.Padding * 2)
	padding.Parent = panelFrame

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "TitleLabel"
	titleLabel.Size = UDim2.new(1, 0, 0, 40)
	titleLabel.Position = UDim2.new(0, 0, 0, 0)
	titleLabel.BackgroundTransparency = 1
	titleLabel.Text = "Recruitment"
	titleLabel.TextColor3 = UITheme.Colors.Gold
	titleLabel.FontFace = UITheme.Faces.Title
	titleLabel.TextSize = UITheme.Sizes.TitleText
	titleLabel.Parent = panelFrame

	local infoLabel = Instance.new("TextLabel")
	infoLabel.Name = "InfoLabel"
	infoLabel.Size = UDim2.new(1, 0, 0, 80)
	infoLabel.Position = UDim2.new(0, 0, 0, 50)
	infoLabel.BackgroundTransparency = 1
	infoLabel.Text = "Spend Tickets to recruit companions and unlock power bonuses."
	infoLabel.TextColor3 = UITheme.Colors.Text
	infoLabel.FontFace = UITheme.Faces.Body
	infoLabel.TextSize = UITheme.Sizes.SmallText
	infoLabel.TextWrapped = true
	infoLabel.TextYAlignment = Enum.TextYAlignment.Top
	infoLabel.Parent = panelFrame

	local singleButton = Instance.new("TextButton")
	singleButton.Name = "SingleButton"
	singleButton.Size = UDim2.new(1, 0, 0, 60)
	singleButton.Position = UDim2.new(0, 0, 0, 150)
	singleButton.BackgroundColor3 = UITheme.Colors.Jade
	singleButton.Text = `Summon 1x\n{Summons.SINGLE_COST} {if Summons.SINGLE_COST == 1 then "Ticket" else "Tickets"}`
	singleButton.TextColor3 = UITheme.Colors.Ink
	singleButton.FontFace = UITheme.Faces.Body
	singleButton.TextSize = UITheme.Sizes.BodyText
	singleButton.BorderSizePixel = 0
	singleButton.Parent = panelFrame

	local singleCorner = Instance.new("UICorner")
	singleCorner.CornerRadius = UDim.new(0, UITheme.Sizes.CornerRadius)
	singleCorner.Parent = singleButton

	local multiButton = Instance.new("TextButton")
	multiButton.Name = "MultiButton"
	multiButton.Size = UDim2.new(1, 0, 0, 60)
	multiButton.Position = UDim2.new(0, 0, 0, 220)
	multiButton.BackgroundColor3 = UITheme.Colors.Gold
	multiButton.Text = `Summon 10x\n{Summons.MULTI_COST} {if Summons.MULTI_COST == 1 then "Ticket" else "Tickets"}`
	multiButton.TextColor3 = UITheme.Colors.Ink
	multiButton.FontFace = UITheme.Faces.Body
	multiButton.TextSize = UITheme.Sizes.BodyText
	multiButton.BorderSizePixel = 0
	multiButton.Parent = panelFrame

	local multiCorner = Instance.new("UICorner")
	multiCorner.CornerRadius = UDim.new(0, UITheme.Sizes.CornerRadius)
	multiCorner.Parent = multiButton

	local closeButton = Instance.new("TextButton")
	closeButton.Name = "CloseButton"
	closeButton.Size = UDim2.new(0, 40, 0, 40)
	closeButton.Position = UDim2.new(1, -40, 0, 0)
	closeButton.BackgroundColor3 = UITheme.Colors.InkLight
	closeButton.Text = UITheme.Glyphs.Close
	closeButton.TextColor3 = UITheme.Colors.Text
	closeButton.FontFace = UITheme.Faces.Button
	closeButton.TextSize = 22
	closeButton.BorderSizePixel = 0
	closeButton.Parent = panelFrame

	local closeCorner = Instance.new("UICorner")
	closeCorner.CornerRadius = UDim.new(0, UITheme.Sizes.CornerRadius)
	closeCorner.Parent = closeButton

	return screenGui
end

local function resolvePull(pull: Summons.SummonPull): DisplayEntry?
	if pull.kind == "character" then
		local character = Characters.get(pull.id)
		if not character then
			return nil
		end
		local bonusPercent = math.floor(character.qiBonus * 100 + 0.5)
		return {
			id = character.id,
			isCharacter = true,
			name = character.name,
			subtitle = `{character.title} · {character.faction}`,
			rarity = character.rarity,
			bonusText = string.format("Companion · Power +%d%%", bonusPercent),
			shortBonusText = string.format("Power +%d%%", bonusPercent),
			lore = character.lore,
		}
	end

	local manual = Summons.getManual(pull.id)
	if not manual then
		return nil
	end
	local rarity = getRarityTier(manual.rarity)
	return {
		id = manual.id,
		isCharacter = false,
		name = rarity.titlePrefix .. manual.name,
		subtitle = nil,
		rarity = manual.rarity,
		bonusText = string.format("Power ×%.2f", manual.qiMultiplier),
		shortBonusText = string.format("×%.2f", manual.qiMultiplier),
		lore = manual.lore,
	}
end

local function createAnimationGui(): (ScreenGui, Frame, Frame)
	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "SummonReveal"
	screenGui.ResetOnSpawn = false
	screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	screenGui.DisplayOrder = 30
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local overlay = Instance.new("Frame")
	overlay.Name = "AnimationOverlay"
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.BackgroundColor3 = Color3.new(1, 1, 1)
	overlay.BackgroundTransparency = 1
	overlay.BorderSizePixel = 0
	overlay.ZIndex = 10
	overlay.Parent = screenGui

	local wash = Instance.new("UIGradient")
	wash.Rotation = 90
	wash.Color = ColorSequence.new(Colors.LacquerLight, Colors.Ink)
	wash.Parent = overlay

	local centerFrame = Instance.new("Frame")
	centerFrame.Name = "CenterFrame"
	centerFrame.Size = UDim2.fromOffset(400, 400)
	centerFrame.Position = UDim2.fromScale(0.5, 0.5)
	centerFrame.AnchorPoint = Vector2.new(0.5, 0.5)
	centerFrame.BackgroundTransparency = 1
	centerFrame.ZIndex = 1
	centerFrame.Parent = overlay

	return screenGui, overlay, centerFrame
end

local function getCellLayout(index: number, total: number): (UDim2, UDim2)
	if total == 1 then
		return UDim2.fromOffset(350, 450), UDim2.fromScale(0.5, 0.5)
	end

	local columns = 5
	local rows = math.ceil(total / columns)
	local cellWidth = 140
	local cellHeight = 180
	local spacing = 10

	local col = (index - 1) % columns
	local row = math.floor((index - 1) / columns)
	local totalWidth = columns * cellWidth + (columns - 1) * spacing
	local totalHeight = rows * cellHeight + (rows - 1) * spacing
	local x = -totalWidth / 2 + cellWidth / 2 + col * (cellWidth + spacing)
	local y = -totalHeight / 2 + cellHeight / 2 + row * (cellHeight + spacing)

	return UDim2.fromOffset(cellWidth, cellHeight), UDim2.new(0.5, x, 0.5, y)
end

local function buildCharacterContent(cell: CanvasGroup, entry: DisplayEntry, isSingle: boolean): boolean
	if not CharacterArt.GetProfile(entry.id) then
		return false
	end

	-- Inset so the card's hover lift and shadow stay inside the CanvasGroup's clip.
	local cardSize = if isSingle then UDim2.fromOffset(256, 384) else UDim2.fromOffset(100, 150)
	local card = CharacterArt.BuildPortraitCard(entry.id, cardSize)
	card.AnchorPoint = Vector2.new(0.5, 0)
	card.Position = UDim2.new(0.5, 0, 0, if isSingle then 10 else 6)
	card.Parent = cell

	local bonus = createLabel(
		"BonusLabel",
		cell,
		if isSingle then entry.bonusText else entry.shortBonusText,
		if isSingle then UITheme.Faces.Serif else UITheme.Faces.Body,
		if isSingle then 20 else 12,
		Colors.Jade:Lerp(Colors.Parchment, 0.35)
	)
	bonus.AnchorPoint = Vector2.new(0.5, 1)
	bonus.Position = UDim2.new(0.5, 0, 1, if isSingle then -14 else -2)
	bonus.Size = UDim2.new(1, 0, 0, if isSingle then 26 else 16)
	return true
end

local function buildManualContent(cell: CanvasGroup, entry: DisplayEntry, isSingle: boolean)
	local tier = getRarityTier(entry.rarity)
	local style = CharacterArt.GetRarityStyle(entry.rarity)
	local inset = if isSingle then 18 else 8

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.AnchorPoint = Vector2.new(0.5, 0.5)
	body.Position = UDim2.fromScale(0.5, 0.5)
	body.Size = UDim2.new(1, -8, 1, -8)
	body.BackgroundColor3 = Color3.new(1, 1, 1)
	body.BorderSizePixel = 0
	body.Parent = cell
	addCorner(body, 6)
	addStroke(body, style.frame, 0.2, 1.5)

	local wash = Instance.new("UIGradient")
	wash.Rotation = 90
	wash.Color = ColorSequence.new(Colors.LacquerLight, Colors.Lacquer)
	wash.Parent = body

	local innerBorder = Instance.new("Frame")
	innerBorder.Name = "InnerBorder"
	innerBorder.AnchorPoint = Vector2.new(0.5, 0.5)
	innerBorder.Position = UDim2.fromScale(0.5, 0.5)
	innerBorder.Size = UDim2.new(1, -10, 1, -10)
	innerBorder.BackgroundTransparency = 1
	innerBorder.Parent = body
	addCorner(innerBorder, 4)
	addStroke(innerBorder, style.frame, 0.7, 1)

	local sealSize = if isSingle then 64 else 34
	local seal = CharacterArt.BuildSealStamp(UITheme.RarityMarks[entry.rarity] or UITheme.RarityMarks.common)
	seal.AnchorPoint = Vector2.new(0.5, 0)
	seal.Position = UDim2.new(0.5, 0, 0, inset)
	seal.Size = UDim2.fromOffset(sealSize, sealSize)
	seal.Rotation = -3
	seal.Parent = body

	local top = inset + sealSize + (if isSingle then 14 else 6)
	local nameHeight = if isSingle then 52 else 34
	local nameLabel =
		createLabel("NameLabel", body, entry.name, UITheme.Faces.Serif, if isSingle then 26 else 15, Colors.Parchment)
	nameLabel.Position = UDim2.fromOffset(inset, top)
	nameLabel.Size = UDim2.new(1, -inset * 2, 0, nameHeight)
	nameLabel.TextYAlignment = Enum.TextYAlignment.Top

	local rarityLabel = createLabel(
		"RarityLabel",
		body,
		string.upper(tier.name),
		UITheme.Faces.Body,
		if isSingle then 13 else 10,
		style.glow
	)
	rarityLabel.Position = UDim2.fromOffset(inset, top + nameHeight)
	rarityLabel.Size = UDim2.new(1, -inset * 2, 0, if isSingle then 18 else 14)

	if isSingle then
		local divider = Instance.new("Frame")
		divider.Name = "Divider"
		divider.AnchorPoint = Vector2.new(0.5, 0)
		divider.Position = UDim2.new(0.5, 0, 0, top + nameHeight + 30)
		divider.Size = UDim2.new(0.6, 0, 0, 1)
		divider.BackgroundColor3 = style.frame
		divider.BorderSizePixel = 0
		divider.Parent = body

		local dividerFade = Instance.new("UIGradient")
		dividerFade.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, 0.2),
			NumberSequenceKeypoint.new(1, 1),
		})
		dividerFade.Parent = divider

		if entry.isCharacter then
			local loreLabel = createLabel("LoreLabel", body, entry.lore, UITheme.Faces.Body, 15, Colors.ParchmentDim)
			loreLabel.Position = UDim2.fromOffset(inset, top + nameHeight + 44)
			loreLabel.Size = UDim2.new(1, -inset * 2, 0, 110)
			loreLabel.TextYAlignment = Enum.TextYAlignment.Top
			loreLabel.LineHeight = 1.15
		end
	end

	local bonusLabel = createLabel(
		"BonusLabel",
		body,
		if isSingle then entry.bonusText else entry.shortBonusText,
		if isSingle then UITheme.Faces.Serif else UITheme.Faces.Body,
		if isSingle then 20 else 12,
		Colors.Jade:Lerp(Colors.Parchment, 0.35)
	)
	bonusLabel.AnchorPoint = Vector2.new(0.5, 1)
	bonusLabel.Position = UDim2.new(0.5, 0, 1, -inset)
	bonusLabel.Size = UDim2.new(1, -inset * 2, 0, if isSingle then 26 else 16)
end

local function createCard(entry: DisplayEntry, index: number, total: number): CanvasGroup
	local isSingle = total == 1
	local size, position = getCellLayout(index, total)

	local cell = Instance.new("CanvasGroup")
	cell.Name = "Card_" .. entry.id
	cell.AnchorPoint = Vector2.new(0.5, 0.5)
	cell.Size = size
	cell.Position = position
	cell.BackgroundTransparency = 1
	cell.BorderSizePixel = 0
	cell.ZIndex = 11

	if not (entry.isCharacter and buildCharacterContent(cell, entry, isSingle)) then
		buildManualContent(cell, entry, isSingle)
	end

	return cell
end

local function getRevealMark(highestRarity: string, entries: { DisplayEntry }): string
	for _, entry in entries do
		if entry.isCharacter and entry.rarity == highestRarity then
			local profile = CharacterArt.GetProfile(entry.id)
			if profile then
				return profile.calligraphyMark
			end
		end
	end
	return UITheme.RarityMarks[highestRarity] or UITheme.RarityMarks.common
end

-- Same switch as CombatVFX: the ReduceMotion attribute, or Roblox's own reduced-motion setting.
local function reducedMotion(): boolean
	if player:GetAttribute("ReduceMotion") == true then
		return true
	end
	local ok, enabled = pcall(function(): boolean
		return GuiService.ReducedMotionEnabled
	end)
	return ok and enabled == true
end

-- Plays a reveal that deepens with rarity and returns how long to wait before showing cards.
-- Petals (and, for a legendary pull, gold light) play with the seal. Under ReduceMotion the new
-- shapes stay put and fade, and the drifting mist is left out.
local function playRarityReveal(
	overlay: Frame,
	centerFrame: Frame,
	highestRarity: string,
	entries: { DisplayEntry }
): number
	local tint = CharacterArt.GetRarityStyle(highestRarity).glow
	local rank = Summons.getRarityRank(highestRarity)
	local still = reducedMotion()
	local petals = if rank >= LEGENDARY_RANK then 16 elseif rank >= EPIC_RANK then 12 else 8
	local petalColor = if rank >= LEGENDARY_RANK then MurimVFX.Colors.Gold else tint

	if rank >= LEGENDARY_RANK then
		if not still then
			MurimVFX.PlayJadeMistDrift(overlay, tint, 14).ZIndex = 0
		end
		MurimVFX.PlayGoldenRays(centerFrame, 14, 1.4, still)
		MurimVFX.PlayPetalScatter(centerFrame, petals, petalColor, 1.6, still)
		MurimVFX.PlaySealReveal(centerFrame, getRevealMark(highestRarity, entries), tint, SEAL_HOLD_TIME)
		return SEAL_SETTLE_TIME + SEAL_HOLD_TIME
	elseif rank >= EPIC_RANK then
		if not still then
			MurimVFX.PlayJadeMistDrift(overlay, tint, 8).ZIndex = 0
		end
		MurimVFX.PlayPetalScatter(centerFrame, petals, petalColor, 1.4, still)
		MurimVFX.PlayInkRipple(centerFrame, tint, 1.4)
		return 0.9
	end

	MurimVFX.PlayPetalScatter(centerFrame, petals, petalColor, 1.2, still)
	MurimVFX.PlayInkRipple(centerFrame, tint, 1.2)
	return 0.7
end

-- Height kept free at the bottom of the reveal for the Close button.
local REVEAL_BUTTON_BAND = 64

local function createRevealButton(name: string, parent: Instance, text: string, isPrimary: boolean): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.AnchorPoint = Vector2.new(0.5, 0.5)
	button.Size = UDim2.fromOffset(180, 44)
	button.BackgroundColor3 = if isPrimary then Colors.GoldMuted else Colors.Lacquer
	button.BackgroundTransparency = if isPrimary then 0 else 0.2
	button.Text = text
	button.TextColor3 = if isPrimary then Colors.Lacquer else Colors.ParchmentDim
	button.FontFace = UITheme.Faces.Serif
	button.TextSize = 20
	button.AutoButtonColor = false
	button.BorderSizePixel = 0
	button.ZIndex = 15
	button.Parent = parent
	addCorner(button, 3)
	addStroke(button, if isPrimary then Colors.Parchment else Colors.ParchmentDim, 0.6, 1)

	local restColor = button.BackgroundColor3
	local hoverColor = if isPrimary then Colors.Gold:Lerp(Colors.GoldMuted, 0.4) else Colors.LacquerLight
	button.MouseEnter:Connect(function()
		tween(button, 0.2, { BackgroundColor3 = hoverColor })
	end)
	button.MouseLeave:Connect(function()
		tween(button, 0.2, { BackgroundColor3 = restColor })
	end)
	return button
end

local function playRecruitmentConfirmation()
	if tutorialPresented then
		return
	end
	tutorialPresented = true

	local theme = UITheme.Webtoon
	local screenGui = Instance.new("ScreenGui")
	-- The onboarding guide waits for this screen to leave PlayerGui.
	screenGui.Name = "SummonReveal"
	screenGui.ResetOnSpawn = false
	screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	screenGui.DisplayOrder = 31
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local overlay = Instance.new("Frame")
	overlay.Name = "RecruitmentOverlay"
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.BackgroundColor3 = Color3.fromRGB(8, 17, 33)
	overlay.BorderSizePixel = 0
	overlay.Active = true
	overlay.Parent = screenGui

	local panel = Instance.new("CanvasGroup")
	panel.Name = "RecruitmentConfirmation"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.new(1, -32, 0, 208)
	panel.BackgroundColor3 = Color3.fromRGB(16, 36, 63)
	panel.BorderSizePixel = 0
	panel.Parent = overlay
	addCorner(panel, 12)
	addStroke(panel, theme.Colors.SystemCyan, 0.55, 1)

	local size = Instance.new("UISizeConstraint")
	size.MaxSize = Vector2.new(440, 208)
	size.Parent = panel

	local title = createLabel("Title", panel, "Starter pack claimed", theme.Faces.Heading, 30, theme.Colors.TextLight)
	title.Position = UDim2.fromOffset(20, 20)
	title.Size = UDim2.new(1, -40, 0, 42)

	local body = createLabel(
		"NextStep",
		panel,
		"Next, open Heroines to view and train your lineup.",
		UITheme.Faces.Body,
		17,
		theme.Colors.TextLightMuted
	)
	body.Position = UDim2.fromOffset(20, 65)
	body.Size = UDim2.new(1, -40, 0, 55)

	local continueButton = Instance.new("TextButton")
	continueButton.Name = "ContinueButton"
	continueButton.Position = UDim2.new(0, 20, 1, -68)
	continueButton.Size = UDim2.new(1, -40, 0, 48)
	continueButton.BackgroundColor3 = theme.Colors.SystemCyan
	continueButton.Text = "Continue"
	continueButton.TextColor3 = Color3.fromRGB(10, 24, 43)
	continueButton.FontFace = theme.Faces.Action
	continueButton.TextSize = 20
	continueButton.BorderSizePixel = 0
	continueButton.Parent = panel
	addCorner(continueButton, 6)
	continueButton.Activated:Connect(function()
		if tutorialReveal ~= screenGui then
			return
		end
		tutorialReveal = nil
		screenGui:Destroy()
		animationClosedEvent:Fire(true)
	end)

	local animate = not reducedMotion()
	panel.GroupTransparency = if animate then 1 else 0
	tutorialReveal = screenGui
	screenGui.Parent = playerGui
	if animate then
		tween(panel, 0.18, { GroupTransparency = 0 })
	end
end

local function playSummonAnimation(highestRarity: string, entries: { DisplayEntry })
	if isAnimating then
		return
	end
	isAnimating = true

	local animGui, overlay, centerFrame = createAnimationGui()
	animGui.Parent = playerGui

	local function closeAnimation()
		if not isAnimating then
			return
		end
		animGui:Destroy()
		isAnimating = false
		animationClosedEvent:Fire(false)
	end

	-- The cards are laid out for a tall screen. On a short one (a phone in landscape) they are scaled to
	-- fit above the band the Close button takes, so the button never covers the bottom row.
	local total = #entries
	local grid = if total == 1
		then Vector2.new(350, 450)
		else Vector2.new(5 * 140 + 4 * 10, math.ceil(total / 5) * 190 - 10)
	local function fitCards()
		local screen = overlay.AbsoluteSize
		local room = Vector2.new(screen.X - 16, screen.Y - REVEAL_BUTTON_BAND - 16)
		if room.X <= 0 or room.Y <= 0 then
			return
		end
		local scale = math.min(1, room.X / grid.X, room.Y / grid.Y)
		local fit = centerFrame:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
		fit.Scale = scale
		fit.Parent = centerFrame
		-- Centred in the room above the band once the cards would otherwise reach into it.
		local reach = screen.Y / 2 + grid.Y * scale / 2
		local lift = math.max(0, reach - (screen.Y - REVEAL_BUTTON_BAND))
		centerFrame.Position = UDim2.new(0.5, 0, 0.5, -lift)
	end
	overlay:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitCards)
	fitCards()

	tween(overlay, OVERLAY_FADE_TIME, { BackgroundTransparency = OVERLAY_TRANSPARENCY })
	task.wait(OVERLAY_FADE_TIME)

	task.wait(playRarityReveal(overlay, centerFrame, highestRarity, entries))

	for i, entry in entries do
		local card = createCard(entry, i, #entries)
		local restPosition = card.Position
		card.GroupTransparency = 1
		card.Position = restPosition + UDim2.fromOffset(0, CARD_RISE)
		card.Parent = centerFrame
		tween(card, CARD_FADE_TIME, { GroupTransparency = 0, Position = restPosition })

		if #entries > 1 then
			task.wait(CARD_STAGGER)
		end
	end

	-- One button: by now every card is shown, so there is nothing left to skip.
	local closeButton = createRevealButton("CloseButton", overlay, "Close", true)
	closeButton.Position = UDim2.new(0.5, 0, 1, -REVEAL_BUTTON_BAND / 2)
	closeButton.Activated:Connect(closeAnimation)
end

local function onSummonResult(result: Summons.SummonResult)
	if result.isTutorial == true then
		playRecruitmentConfirmation()
		return
	end
	if tutorialReveal then
		return
	end

	local entries = {}
	for _, pull in result.pulls do
		local entry = resolvePull(pull)
		if entry then
			table.insert(entries, entry)
		end
	end

	if #entries > 0 then
		playSummonAnimation(result.highestRarity, entries)
	end
end

local function requestSummon(summonType: string)
	if isAnimating or tutorialReveal then
		return
	end
	RemotesModule.GetRemote(RemotesModule.RequestSummon):FireServer(summonType)
end

local function getSummonGui(): ScreenGui
	local existing = summonGui
	if existing then
		return existing
	end

	local created = createSummonPanel()
	created.Parent = playerGui
	summonGui = created

	local panelFrame = created:FindFirstChild("PanelFrame") :: Frame
	local closeButton = panelFrame:FindFirstChild("CloseButton") :: TextButton
	local singleButton = panelFrame:FindFirstChild("SingleButton") :: TextButton
	local multiButton = panelFrame:FindFirstChild("MultiButton") :: TextButton

	closeButton.Activated:Connect(function()
		SummonUI.ToggleSummonUI()
	end)

	singleButton.Activated:Connect(function()
		requestSummon("single")
	end)

	multiButton.Activated:Connect(function()
		requestSummon("multi")
	end)

	return created
end

function SummonUI.ToggleSummonUI()
	local gui = getSummonGui()
	gui.Enabled = not gui.Enabled
end

RemotesModule.GetRemote(RemotesModule.SummonResult).OnClientEvent:Connect(onSummonResult)

return SummonUI
