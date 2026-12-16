--!strict

-- The prologue's four painted panels: which beat shows each one, the red seal and the vertical verse
-- inscribed on it, and an optional illustrated backdrop.
--
-- `image` is empty until a rights-cleared image this experience may use is uploaded. Paste its asset id
-- (digits only, e.g. "1234567890") and PrologueCinematic lays it over the panel's code-drawn ink painting,
-- under the actors (prince, guard, cup, jade light), which are always drawn in code. Backdrops should be
-- 16:9 (1280x720 or larger) scenery with no characters in them. Anything else (empty, "0", a URL) keeps
-- the built-in painting, so the film never depends on an asset loading. Pure data: tested headless by
-- tools/verify/prologue.luau.

local PrologueArt = {}

export type Panel = {
	-- CanvasGroup name in the cinematic.
	layer: string,
	-- Beat (PrologueTimeline id) that drifts this panel.
	beat: string,
	-- Two-character seal stamped in the corner.
	seal: string,
	-- Short vertical inscription down the edge.
	verse: string,
	image: string,
}

PrologueArt.Panels = {
	{ layer = "Palace", beat = "ink", seal = "龍宮", verse = "九百燈火", image = "" },
	{ layer = "ThroneRoom", beat = "betrayal", seal = "鴆酒", verse = "一杯家宴", image = "" },
	{ layer = "CrimsonSky", beat = "tear", seal = "裂畫", verse = "龍死天紅", image = "" },
	{ layer = "Rebirth", beat = "rebirth", seal = "重生", verse = "死門未閉", image = "" },
} :: { Panel }

-- Restrained parallax: how far (stage pixels) each plane drifts left over its panel's beat. The far
-- plane barely moves; nothing drifts under reduced motion.
PrologueArt.DRIFT = { far = 8, mid = 18, near = 34 }

function PrologueArt.panel(layer: string): Panel?
	for _, panel in PrologueArt.Panels do
		if panel.layer == layer then
			return panel
		end
	end
	return nil
end

function PrologueArt.panelForBeat(beat: string): Panel?
	for _, panel in PrologueArt.Panels do
		if panel.beat == beat then
			return panel
		end
	end
	return nil
end

-- The backdrop content id for a panel, or nil to keep the code-drawn painting.
function PrologueArt.imageFor(panel: Panel?): string?
	local id = if panel then panel.image else nil
	if type(id) ~= "string" or not string.match(id, "^%d+$") or string.match(id, "^0+$") then
		return nil
	end
	return "rbxassetid://" .. id
end

return PrologueArt
