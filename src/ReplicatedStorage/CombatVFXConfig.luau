--!strict

--[[
	Visual language for arena combat effects (rendered by StarterPlayerScripts/CombatVFX).
	Faction accents, monochrome ink, and bounded timing for webtoon impact panels.
]]

local HeroRoster = require(script.Parent.HeroRoster)

export type Shape = "arc" | "palm" | "burst" | "cleave" | "slash"

export type Style = {
	id: string,
	school: string,
	technique: string,
	techniqueHanzi: string,
	glyph: string,
	shape: Shape,
	-- Main stroke colour, its softer trailing edge, and the hit-flash ring colour.
	arc: Color3,
	edge: Color3,
	flash: Color3,
	-- Stroke thickness and arc diameter in field pixels (before speed scaling).
	thickness: number,
	size: number,
	-- Degrees the arc sweeps through while fading.
	sweep: number,
}

export type Callout = {
	text: string,
	color: Color3,
	stroke: Color3,
}

local rgb = Color3.fromRGB

local CombatVFXConfig = {}

CombatVFXConfig.Palette = {
	Ink = rgb(15, 19, 31),
	Paper = rgb(240, 248, 255),
	Cyan = rgb(115, 229, 255),
	Signal = rgb(255, 130, 144),
}

CombatVFXConfig.Styles = {
	mountHua = {
		id = "mountHua",
		school = "Mount Hua",
		technique = "Plum Blossom Sword",
		techniqueHanzi = "梅花劍",
		glyph = "華",
		shape = "arc",
		arc = rgb(85, 215, 177),
		edge = rgb(219, 255, 237),
		flash = rgb(124, 252, 209),
		thickness = 3,
		size = 96,
		sweep = 70,
	},
	wudang = {
		id = "wudang",
		school = "Wudang",
		technique = "Taiji Azure Palm",
		techniqueHanzi = "太極掌",
		glyph = "武",
		shape = "palm",
		arc = rgb(90, 175, 252),
		edge = rgb(218, 245, 255),
		flash = rgb(123, 222, 255),
		thickness = 3,
		size = 84,
		sweep = 0,
	},
	tang = {
		id = "tang",
		school = "Tang Clan",
		technique = "Ink Needle Rain",
		techniqueHanzi = "墨針雨",
		glyph = "唐",
		shape = "burst",
		arc = rgb(155, 113, 239),
		edge = rgb(238, 218, 255),
		flash = rgb(193, 155, 253),
		thickness = 2,
		size = 64,
		sweep = 0,
	},
	generalWei = {
		id = "generalWei",
		school = "General Wei",
		technique = "Crimson Halberd Cleave",
		techniqueHanzi = "赤戟斬",
		glyph = "衛",
		shape = "cleave",
		arc = rgb(250, 114, 73),
		edge = rgb(255, 222, 185),
		flash = rgb(255, 183, 98),
		thickness = 5,
		size = 120,
		sweep = 90,
	},
	bloodSect = {
		id = "bloodSect",
		school = "Blood Sect",
		technique = "Crimson Shadow Slash",
		techniqueHanzi = "血影斬",
		glyph = "血",
		shape = "slash",
		arc = rgb(220, 65, 108),
		edge = rgb(255, 200, 220),
		flash = rgb(255, 117, 156),
		thickness = 4,
		size = 104,
		sweep = 0,
	},
	wanderer = {
		id = "wanderer",
		school = "Wandering Blade",
		technique = "Rough Saber Cut",
		techniqueHanzi = "亂刀斬",
		glyph = "刀",
		shape = "arc",
		arc = rgb(135, 169, 208),
		edge = rgb(227, 242, 255),
		flash = rgb(178, 224, 255),
		thickness = 3,
		size = 88,
		sweep = 50,
	},
} :: { [string]: Style }

CombatVFXConfig.Callouts = {
	crit = {
		text = "CRITICAL!",
		color = CombatVFXConfig.Palette.Signal,
		stroke = CombatVFXConfig.Palette.Ink,
	},
	ultimate = {
		text = "FINISHER!",
		color = CombatVFXConfig.Palette.Cyan,
		stroke = CombatVFXConfig.Palette.Ink,
	},
} :: { [string]: Callout }

CombatVFXConfig.SkillCaptions = {
	boss = "BOSS",
	hero = "SKILL",
}

CombatVFXConfig.Timing = {
	SLASH_SECONDS = 0.22,
	TECHNIQUE_TAG_SECONDS = 0.9,
	-- Real seconds between crit technique tags so 3x speed never stacks them.
	TECHNIQUE_TAG_COOLDOWN = 2.5,
	-- Effects never shrink below this fraction of their 1x duration, so 3x stays readable.
	MIN_DURATION_SCALE = 0.45,
	SHAKE_SECONDS = 0.24,
	SHAKE_BOSS_PIXELS = 5,
	DISSOLVE_SECONDS = 0.32,
}

-- Local player attribute that turns off screen shake, banner slides and white flashes. Roblox's own
-- GuiService.ReducedMotionEnabled setting is honoured as well.
CombatVFXConfig.REDUCE_MOTION_ATTRIBUTE = "ReduceMotion"
-- Ink blots shared by every dissolve puff; a puff that finds the pool empty is skipped.
CombatVFXConfig.PUFF_POOL_SIZE = 16
CombatVFXConfig.PUFF_BLOTS = 4

-- Hard caps that keep multi-hit skills and 3x speed from flooding the field.
CombatVFXConfig.MAX_ACTIVE_EFFECTS = 18
CombatVFXConfig.MAX_ARCS_PER_ACTION = 5

type Cut = { angle: number, offset: number, length: number }
local CUTS: { [Shape]: { Cut } } = {
	arc = { { angle = -30, offset = 0, length = 1 }, { angle = -44, offset = -14, length = 0.62 } },
	palm = {
		{ angle = 0, offset = 0, length = 0.72 },
		{ angle = 42, offset = 12, length = 0.55 },
		{ angle = -42, offset = -12, length = 0.55 },
	},
	burst = {
		{ angle = -13, offset = -13, length = 0.62 },
		{ angle = 0, offset = 0, length = 1 },
		{ angle = 13, offset = 13, length = 0.68 },
	},
	cleave = { { angle = -42, offset = 0, length = 1 }, { angle = -42, offset = 18, length = 0.8 } },
	slash = { { angle = -32, offset = 0, length = 1 }, { angle = 31, offset = -3, length = 0.75 } },
}

function CombatVFXConfig.impactCuts(shape: Shape, still: boolean): { Cut }
	local cuts = CUTS[shape]
	return if still then { cuts[1] } else cuts
end

-- Arena palette faction (BattleConfig / LineupBattleSquad) -> style.
CombatVFXConfig.FACTION_STYLE = {
	jade = "mountHua",
	azure = "wudang",
	ink = "tang",
	violet = "tang",
	crimson = "generalWei",
	gold = "generalWei",
	blood = "bloodSect",
	bandit = "wanderer",
} :: { [string]: string }

-- HeroRoster faction -> style; roster heroes resolve here before the palette fallback.
CombatVFXConfig.ROSTER_STYLE = {
	MountHua = "mountHua",
	Wudang = "wudang",
	Tang = "tang",
	Blood = "bloodSect",
} :: { [string]: string }

-- Named units whose palette colour would otherwise pick the wrong school.
CombatVFXConfig.NAME_STYLE = {
	["General Wei"] = "generalWei",
} :: { [string]: string }

function CombatVFXConfig.resolveStyle(faction: string?, heroId: string?, name: string?): Style
	local styles = CombatVFXConfig.Styles
	if name and CombatVFXConfig.NAME_STYLE[name] then
		return styles[CombatVFXConfig.NAME_STYLE[name]]
	end
	local hero = if heroId then HeroRoster.getHero(heroId) else nil
	if hero and CombatVFXConfig.ROSTER_STYLE[hero.faction] then
		return styles[CombatVFXConfig.ROSTER_STYLE[hero.faction]]
	end
	local styleId = if faction then CombatVFXConfig.FACTION_STYLE[faction] else nil
	return styles[styleId or "wanderer"] or styles.wanderer
end

-- Seconds an effect lasts at the given battle speed, floored so fast battles stay legible.
function CombatVFXConfig.duration(seconds: number, speed: number): number
	local scale = math.max(1 / math.max(speed, 1), CombatVFXConfig.Timing.MIN_DURATION_SCALE)
	return seconds * scale
end

return CombatVFXConfig
