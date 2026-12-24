--!strict

-- One Murim scroll language for every client UI: rice-paper parchment panels framed in redwood lacquer,
-- antique bronze/gold trim, cinnabar seal accents, sumi ink text and a muted imperial jade.
local rgb = Color3.fromRGB

local MERRIWEATHER = "rbxasset://fonts/families/Merriweather.json"
local FONDAMENTO = "rbxasset://fonts/families/Fondamento.json"
local OSWALD = "rbxasset://fonts/families/Oswald.json"

local UITheme = {
	Colors = {
		-- Rice-paper parchment surfaces.
		Parchment = rgb(239, 227, 200), -- #EFE3C8
		ParchmentDeep = rgb(228, 212, 176), -- #E4D4B0
		ParchmentShade = rgb(210, 192, 152),
		ParchmentDim = rgb(170, 150, 118),

		-- Redwood / rosewood lacquer frames.
		Lacquer = rgb(42, 20, 18), -- #2A1412
		LacquerLight = rgb(62, 27, 22), -- #3E1B16
		LacquerHover = rgb(84, 38, 30),

		-- Antique bronze and gold trim.
		GoldMuted = rgb(184, 146, 74), -- #B8924A
		Gold = rgb(212, 175, 90), -- #D4AF5A
		GoldPale = rgb(236, 214, 160),

		-- Cinnabar wax-seal crimson.
		Cinnabar = rgb(158, 47, 38), -- #9E2F26
		CinnabarBright = rgb(182, 59, 48), -- #B63B30

		-- Sumi ink text on parchment, paper-white text on lacquer.
		Ink = rgb(38, 24, 18), -- #261812
		InkStroke = rgb(29, 14, 11), -- #1D0E0B, outline for text on coloured/dark plaques
		InkLight = rgb(62, 27, 22),
		InkSoft = rgb(104, 78, 58),
		Text = rgb(245, 234, 212), -- #F5EAD4
		TextDim = rgb(200, 182, 150),

		-- Muted imperial jade (celadon), never neon.
		Jade = rgb(75, 122, 99), -- #4B7A63
		JadeDark = rgb(52, 90, 72),
		JadePale = rgb(150, 182, 160),

		-- Temple courtyard stone for the arena floor.
		StoneLight = rgb(196, 180, 150),
		StoneDark = rgb(180, 164, 134),
		StoneGrout = rgb(150, 132, 104),
	},

	-- Legacy Enum.Font values, kept so `label.Font = UITheme.Fonts.X` can never assign nil. New code uses
	-- UITheme.Faces with `label.FontFace`, which is the only way to get the bold weights.
	Fonts = {
		Title = Enum.Font.Merriweather,
		Display = Enum.Font.Fondamento,
		Button = Enum.Font.Oswald,
		Body = Enum.Font.Merriweather,
		Serif = Enum.Font.Merriweather,
		Numbers = Enum.Font.Oswald,
		Mono = Enum.Font.Oswald,
	},

	-- Bold, high-contrast faces. Assign with `label.FontFace = UITheme.Faces.X`.
	Faces = {
		Title = Font.new(MERRIWEATHER, Enum.FontWeight.ExtraBold), -- headers, banners, stage names
		Display = Font.new(FONDAMENTO, Enum.FontWeight.Bold), -- large (26px+) scroll titles only
		Button = Font.new(OSWALD, Enum.FontWeight.Bold), -- buttons, Skip, 1x, close "X"
		Body = Font.new(MERRIWEATHER, Enum.FontWeight.SemiBold), -- dialogue, descriptions
		Serif = Font.new(MERRIWEATHER, Enum.FontWeight.SemiBold), -- prose and quotes
		Numbers = Font.new(OSWALD, Enum.FontWeight.Bold), -- CP, stage, wave, prices, rates
		Mono = Font.new(OSWALD, Enum.FontWeight.Bold), -- old alias of Numbers
		-- Chinese glyphs come from the engine's CJK fallback; a bold weight fuses their strokes.
		Hanzi = Font.new(MERRIWEATHER, Enum.FontWeight.Regular),
	},

	-- Plain ASCII so no modal ever shows a missing-glyph box.
	Glyphs = {
		Close = "X",
	},

	-- Single-glyph seals for each rarity tier, stamped on summon reveals and manual cards.
	RarityMarks = {
		common = "凡",
		rare = "珍",
		epic = "玄",
		legendary = "皇",
		heavenly = "天",
	} :: { [string]: string },

	Sizes = {
		TitleText = 24,
		BodyText = 16,
		SmallText = 15,
		MinText = 15, -- nothing on screen is smaller than this
		StrokeThickness = 1.5,
		Padding = 12,
		CornerRadius = 6,
		CornerRadiusSmall = 4,
	},

	-- The type scale. Every TextSize in client UI comes from here (the verifier rejects literals under Min).
	TextSize = {
		Min = 15,
		Caption = 15,
		Small = 16,
		Body = 17,
		Button = 18,
		Heading = 22,
		Title = 26,
		ModalTitle = 30,
		-- HUD
		Currency = 22,
		PlayerName = 20,
		CP = 22,
		LevelLine = 16,
		NavLabel = 18,
		Bar = 16,
		StageTitle = 26,
		-- Story stages
		StoryTitle = 22,
		StoryBoss = 17,
		StoryReward = 16,
		-- Damage numbers
		Damage = 26,
		-- Chinese seal glyphs: never smaller than HanziMin
		HanziMin = 26,
		Hanzi = 28,
		HanziSeal = 40,
		-- Heroes / Generals hall
		HeroName = 18,
		CardLine = 15,
		Tab = 17,
		Filter = 16,
		Badge = 15,
	},
}

UITheme.Colors.HanziCream = Color3.fromRGB(245, 230, 196) -- #F5E6C4, on crimson / lacquer
UITheme.Colors.HanziInk = Color3.fromRGB(30, 18, 13) -- #1E120D, on parchment
UITheme.Colors.TextGold = Color3.fromRGB(232, 195, 106) -- #E8C36A, accent text on lacquer / wood

-- Opt-in high-contrast Korean manhwa / webtoon panel tokens (additive; existing Murim scroll tokens
-- above remain unchanged for panels that do not opt into WebtoonPanel).
UITheme.Webtoon = {
	Chrome = {
		NavyDeep = rgb(17, 22, 34),
		NavyPanel = rgb(20, 22, 30),
		NavyElevated = rgb(27, 35, 54),
		InkOuter = rgb(8, 10, 16),
		IceBevel = rgb(96, 207, 255),
		GoldBevel = rgb(246, 200, 68),
		IceText = rgb(216, 241, 255),
		RibbonFill = rgb(232, 185, 60),
		RibbonShadow = rgb(112, 72, 18),
		Gold = rgb(246, 200, 68),
		Ice = rgb(25, 102, 150),
		Crimson = rgb(145, 39, 61),
		Emerald = rgb(29, 116, 78),
		Navy = rgb(27, 35, 54),
		CloseRed = rgb(171, 39, 55),
		CloseRedHighlight = rgb(255, 128, 135),
		OuterOutline = 3,
		InnerBevel = 1.5,
		CornerRadius = 5,
		RibbonHeight = 40,
		CloseSize = 44,
	},
	Colors = {
		Page = rgb(14, 15, 20), -- #0E0F14 deep slate-black page backdrop
		Gutter = rgb(24, 26, 34), -- #181A22 panel gutter / separation
		PanelPaper = rgb(248, 249, 252), -- #F8F9FC crisp white webtoon panel surface
		PanelPaperShade = rgb(232, 236, 243), -- #E8ECF3 recessed light panel surface
		PanelDark = rgb(20, 22, 30), -- #14161E dark dramatic panel surface
		PanelDarkElevated = rgb(31, 35, 46), -- #1F232E elevated card inside dark panels
		Border = rgb(10, 11, 15), -- #0A0B0F crisp ink panel border
		BorderLight = rgb(242, 244, 248), -- #F2F4F8 light border for dark dramatic frames
		Ink = rgb(14, 15, 20), -- #0E0F14 primary ink on light panels
		InkMuted = rgb(72, 78, 94), -- #484E5E secondary ink on light panels
		TextLight = rgb(248, 250, 255), -- #F8FAFF primary text on dark panels
		TextLightMuted = rgb(186, 194, 212), -- #BAC2D4 secondary text on dark panels
		CaptionBg = rgb(16, 18, 25), -- #101219 narration / scene caption box
		CaptionAccent = rgb(246, 200, 68), -- #F6C844 chapter / callout gold accent
		Impact = rgb(230, 57, 70), -- #E63946 high-contrast crimson CTA / emphasis
		ImpactBright = rgb(252, 82, 94), -- #FC525E active / hover impact crimson
		SystemCyan = rgb(56, 189, 248), -- #38BDF8 tower / system window accent
		SystemCyanDeep = rgb(18, 108, 158), -- #126C9E accessible cyan backing for light text
		DialogueBg = rgb(252, 253, 255), -- #FCFDFF crisp speech panel surface
		DialogueBorder = rgb(12, 13, 18), -- #0C0D12 heavy ink speech border
		SpeakerBg = rgb(16, 18, 25), -- #101219 speaker nameplate backing
		Shadow = rgb(6, 7, 10), -- #06070A hard-offset comic drop shadow
	},
	Faces = {
		Heading = Font.new(OSWALD, Enum.FontWeight.Bold), -- sharp condensed titles & impact headers
		Caption = Font.new(OSWALD, Enum.FontWeight.SemiBold), -- narration tags, floor & chapter labels
		Dialogue = Font.new(MERRIWEATHER, Enum.FontWeight.SemiBold), -- high-contrast speech prose
		Action = Font.new(OSWALD, Enum.FontWeight.Bold), -- buttons, badges, numbers
	},
	Sizes = {
		Border = 2.5,
		BorderHeavy = 3,
		GutterDesktop = 12,
		GutterPhone = 8,
		PaddingDesktop = 14,
		PaddingPhone = 10,
		CornerRadius = 12,
		CaptionRadius = 9,
		ShadowOffset = 4,
		TouchMin = 44,
	},
	TextSize = {
		Min = 15,
		Caption = 15,
		Tag = 15,
		Dialogue = 17,
		Speaker = 18,
		Button = 18,
		Heading = 22,
		ChapterTitle = 28,
		Impact = 32,
	},
	Motion = {
		FadeDuration = 0.22,
		SlideDuration = 0.24,
		SnapDuration = 0.14,
		ReducedFadeDuration = 0.08,
		SlideDistance = 14,
		MaxFlashHz = 3,
	},
}

-- What a piece of text sits on. Ink is only ever legible on light parchment; everything darker (lacquer,
-- rosewood, stone, sect-coloured plaques) takes cream or gold text with an ink outline.
export type TextSurface = "parchment" | "dark"
export type WebtoonSurface = "paper" | "dark" | "caption" | "impact" | "system"
export type TextTone = "base" | "accent" | "soft"

-- High-contrast text colour rule for opt-in webtoon panels.
function UITheme.webtoonTextOn(surface: WebtoonSurface, tone: TextTone?): Color3
	local colors = UITheme.Webtoon.Colors
	if surface == "paper" then
		if tone == "accent" then
			return colors.Impact
		elseif tone == "soft" then
			return colors.InkMuted
		end
		return colors.Ink
	elseif surface == "impact" or surface == "system" then
		if tone == "accent" then
			return colors.CaptionAccent
		end
		return colors.TextLight
	end
	if tone == "accent" then
		return colors.CaptionAccent
	elseif tone == "soft" then
		return colors.TextLightMuted
	end
	return colors.TextLight
end

-- The one text colour rule: `UITheme.textOn("dark", "accent")` -> gold, `textOn("parchment")` -> ink.
function UITheme.textOn(surface: TextSurface, tone: TextTone?): Color3
	local colors = UITheme.Colors
	if surface == "parchment" then
		if tone == "accent" then
			return colors.Cinnabar
		elseif tone == "soft" then
			return colors.InkSoft
		end
		return colors.HanziInk
	end
	if tone == "accent" then
		return colors.TextGold
	elseif tone == "soft" then
		return colors.TextDim
	end
	return colors.HanziCream
end

-- True when the text holds any non-ASCII (in this game: Chinese) character.
function UITheme.isHanzi(text: string): boolean
	return string.find(text, "[\128-\255]") ~= nil
end

-- Styles a label that shows Chinese seal glyphs so the strokes stay apart: regular weight, at least 26px,
-- no text outline, cream on dark (or ink on parchment with `onParchment`).
function UITheme.applyHanzi(label: TextLabel, size: number?, onParchment: boolean?)
	label.FontFace = UITheme.Faces.Hanzi
	label.TextSize = math.max(size or UITheme.TextSize.Hanzi, UITheme.TextSize.HanziMin)
	label.TextScaled = false
	label.TextWrapped = false
	label.TextStrokeTransparency = 1
	label.TextColor3 = if onParchment then UITheme.Colors.HanziInk else UITheme.Colors.HanziCream
	for _, child in label:GetChildren() do
		if child:IsA("UIStroke") and child.ApplyStrokeMode == Enum.ApplyStrokeMode.Contextual then
			child:Destroy()
		end
	end
end

return UITheme
