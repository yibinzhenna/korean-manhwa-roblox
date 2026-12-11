--!strict
--[[
	SectHubConfig: the walkable 華山 Azure Peak Sect courtyard (data only).

	The courtyard is built once at server start by ServerScriptService/SectHub from this table: the plaza
	(+X east, -Z north, plaza floor at Y = 0) and one station per entry. A station is a building with a
	hanging hanzi plaque and a ProximityPrompt; triggering the prompt opens `panel` through PanelRouter on
	the client (StarterPlayerScripts/SectHubUI). Nothing here is saved and no remote is involved.

	The player is "in the hub" (walking, camera on the avatar, painted arena hidden) unless ATTRIBUTE on the
	local Player is false, which means the full-screen arena is showing. The Arena Gate and the Battle
	medallion switch between the two.

	To remove: delete this module, ServerScriptService/SectHub.server.luau, StarterPlayerScripts/
	SectHubUI.client.luau and the `SectHubConfig` uses in MurimArenaUI and CombatVFX, and restore
	ServerScriptService/DisableAvatar.server.luau.
]]

local SectHubConfig = {}

export type Station = {
	id: string,
	hanzi: string,
	english: string,
	-- PanelRouter id the prompt opens. "Battle" is PanelRouter.NONE: no panel, the arena itself.
	panel: string,
	-- Which building the builder raises for it.
	kind: "hall" | "pavilion" | "gate" | "stele",
	-- Centre of the building's footprint on the plaza and its footprint (X wide, Z deep, before facing).
	position: Vector3,
	size: Vector3,
	-- Degrees about Y; 0 opens toward +Z (south, the spawn).
	facing: number,
}

-- Local Player attribute, client only: false while the full-screen arena is showing, anything else = hub.
SectHubConfig.ATTRIBUTE = "InSectHub"
-- Attribute on each ProximityPrompt holding its station id.
SectHubConfig.STATION_ATTRIBUTE = "SectStation"
SectHubConfig.FOLDER = "SectHub"
-- Attribute on the built folder: how many BaseParts the courtyard has.
SectHubConfig.PART_COUNT_ATTRIBUTE = "PartCount"
-- Mobile budget for the whole courtyard, checked by the smoke test.
SectHubConfig.MAX_PARTS = 500

-- Plaza footprint (studs). The south edge is the cliff over the sea of clouds.
SectHubConfig.PLAZA = Vector3.new(170, 4, 150)
-- Upper terrace the main hall stands on: height and depth, along the north edge.
SectHubConfig.TERRACE_HEIGHT = 3
SectHubConfig.TERRACE_DEPTH = 52
-- Where a player appears, looking north at the main hall.
SectHubConfig.SPAWN = Vector3.new(0, 0, 46)
SectHubConfig.WALK_SPEED = 18
SectHubConfig.CAMERA_FOV = 70
SectHubConfig.PROMPT_DISTANCE = 14

-- Hanging plaque, in pixels (a BillboardGui keeps text at its pixel size at any distance).
SectHubConfig.PLAQUE_SIZE = Vector2.new(176, 96)
SectHubConfig.PLAQUE_HANZI_SIZE = 40
SectHubConfig.PLAQUE_ENGLISH_SIZE = 16
SectHubConfig.PLAQUE_MAX_DISTANCE = 170

SectHubConfig.Stations = {
	{
		id = "heroes",
		hanzi = "英雄堂",
		english = "Heroes Hall",
		panel = "Heroes",
		kind = "hall",
		position = Vector3.new(0, 0, -52),
		size = Vector3.new(64, 0, 30),
		facing = 0,
	},
	{
		id = "summoning",
		hanzi = "召喚殿",
		english = "Summoning Hall",
		panel = "SummoningHall",
		kind = "pavilion",
		position = Vector3.new(-62, 0, -2),
		size = Vector3.new(34, 0, 24),
		facing = 90,
	},
	{
		id = "alchemy",
		hanzi = "丹房",
		english = "Alchemy Pavilion",
		panel = "Alchemy",
		kind = "pavilion",
		position = Vector3.new(62, 0, -2),
		size = Vector3.new(34, 0, 24),
		facing = -90,
	},
	{
		id = "story",
		hanzi = "傳說碑",
		english = "Story Shrine",
		panel = "Story",
		kind = "stele",
		position = Vector3.new(30, 0, 40),
		size = Vector3.new(12, 0, 8),
		facing = -30,
	},
	{
		id = "arena",
		hanzi = "鬥武場",
		english = "Arena Gate",
		panel = "Battle",
		kind = "gate",
		position = Vector3.new(-34, 0, 44),
		size = Vector3.new(30, 0, 6),
		facing = 30,
	},
} :: { Station }

function SectHubConfig.get(id: unknown): Station?
	for _, station in SectHubConfig.Stations do
		if station.id == id then
			return station
		end
	end
	return nil
end

-- True unless the full-screen arena is showing.
function SectHubConfig.inHub(player: Player): boolean
	return player:GetAttribute(SectHubConfig.ATTRIBUTE) ~= false
end

return SectHubConfig
