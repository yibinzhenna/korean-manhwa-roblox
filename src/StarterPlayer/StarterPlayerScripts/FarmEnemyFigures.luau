--!strict

local FarmEnemyFigures = {}
local hex = Color3.fromHex
local ink = hex("111624")
local skin = hex("E2AC84")
local pale = hex("EEF4FF")

type PixelRun = { number }
type Style = {
	clothes: Color3,
	shadow: Color3,
	accent: Color3,
	face: Color3?,
	-- Colored rectangular runs with shared pixel coordinates, mirrored toward the ally line.
	details: { PixelRun },
}

local styles: { [string]: Style } = {
	-- Gloves, exposed torso, waistband and trunks.
	world_boxer = {
		clothes = hex("B76246"),
		shadow = hex("593044"),
		accent = hex("F97954"),
		details = { { 6, 9, 6, 3, 3 }, { 6, 12, 6, 1, 2 }, { 13, 8, 3, 3 }, { 3, 10, 3, 3 } },
	},
	-- Street jacket, open collar and contrasting shoes.
	world_lookism = {
		clothes = hex("8D569D"),
		shadow = hex("3F305C"),
		accent = hex("FC8FC7"),
		details = { { 8, 8, 3, 6, 2 }, { 7, 9, 1, 5 }, { 5, 18, 3, 1, 2 }, { 10, 18, 3, 1, 2 } },
	},
	-- Academy uniform, tie and angular aura beside the lead hand.
	world_unordinary = {
		clothes = hex("527190"),
		shadow = hex("252D4E"),
		accent = hex("FFD760"),
		details = { { 8, 8, 3, 2, 2 }, { 9, 9, 1, 4 }, { 15, 4, 1, 3 }, { 16, 6, 2, 1 }, { 17, 7, 1, 3 } },
	},
	-- Sparring tracksuit, piping and short lightning arc.
	world_eleceed = {
		clothes = hex("2675B3"),
		shadow = hex("214174"),
		accent = hex("86F5FF"),
		details = { { 7, 9, 1, 5 }, { 12, 9, 1, 3, 2 }, { 14, 8, 2, 1 }, { 15, 6, 2, 2 }, { 16, 5, 2, 1 } },
	},
	-- Mana channeler's long coat, shoulder trim and floating crystal.
	world_tbate = {
		clothes = hex("558877"),
		shadow = hex("27485C"),
		accent = hex("95F6D5"),
		details = { { 5, 11, 8, 5, 4 }, { 6, 10, 1, 6 }, { 11, 9, 1, 5 }, { 15, 4, 1, 4 }, { 14, 5, 3, 2, 2 } },
	},
	-- Survivor coat, pale lapel and constellation points.
	world_orv = {
		clothes = hex("9BADC6"),
		shadow = hex("405370"),
		accent = hex("B8D4FA"),
		details = { { 5, 10, 3, 6, 4 }, { 5, 9, 2, 5, 2 }, { 11, 9, 1, 4, 2 }, { 15, 5, 1, 2 }, { 17, 2, 1, 1, 2 } },
	},
	-- Gate creature: violet hide, pointed helm and glowing eyes.
	world_sololeveling = {
		clothes = hex("665AA8"),
		shadow = hex("322650"),
		accent = hex("C99DFF"),
		face = hex("8178A5"),
		details = { { 6, 3, 1, 3, 4 }, { 11, 3, 1, 3, 4 }, { 7, 4, 4, 2, 4 }, { 9, 6, 3, 1 }, { 6, 9, 7, 2, 4 } },
	},
}

function FarmEnemyFigures.build(parent: Instance, worldId: string, variant: number, size: Vector2): CanvasGroup?
	local style = styles[worldId]
	if not style then
		return nil
	end
	local figure = Instance.new("CanvasGroup")
	figure.Name = "FarmEnemyFigure"
	figure.Size = UDim2.fromOffset(size.X, size.Y)
	figure.AnchorPoint = Vector2.new(0.5, 1)
	figure.Position = UDim2.fromScale(0.5, 1)
	figure.BackgroundTransparency = 1
	figure.BorderSizePixel = 0

	local boss = variant == 6
	local wide = if variant == 3 or boss then 1 else 0
	local lean = if variant == 2 or variant == 5 then 1 else 0
	local palette = { style.accent, pale, style.face or skin, style.shadow }
	local zIndex = 1
	local function pixels(x: number, y: number, width: number, height: number, color: Color3, alpha: number?): Frame
		zIndex += 1
		local part = Instance.new("Frame")
		part.Position = UDim2.fromScale((18 - x - width) / 18, y / 20)
		part.Size = UDim2.fromScale(width / 18, height / 20)
		part.BorderSizePixel = 0
		part.BackgroundColor3 = color
		part.BackgroundTransparency = alpha or 0
		part.ZIndex = zIndex
		part.Parent = figure
		return part
	end

	pixels(3, 18, 12, 1, ink, 0.65).Name = "GroundShadow"
	pixels(5 - lean, 12, 3 + wide, 6, style.shadow)
	pixels(10, 12, 3 + wide, 6, ink)
	pixels(4 - lean, 17, 4 + wide, 1, ink)
	pixels(10, 17, 4 + wide, 1, style.shadow)
	pixels(4 - wide, 9, 3 + wide, 4, style.shadow)
	pixels(11, 8 + lean, 4 + wide, 3, style.shadow)
	pixels(6 - wide, 8, 6 + 2 * wide, 6, style.clothes)
	pixels(6 + lean, 4, 6, 4, style.face or skin)
	pixels(6 + lean, 3, 5, 2, ink)
	pixels(10 + lean, 5, 1, 1, ink)
	for _, detail in style.details do
		pixels(detail[1], detail[2], detail[3], detail[4], palette[detail[5] or 1])
	end
	if boss then
		pixels(4, 8, 3, 1, style.accent)
		pixels(12, 8, 3, 1, style.accent)
		pixels(6, 3, 6, 1, pale)
	elseif variant == 4 then
		pixels(14, 10, 2, 2, style.accent)
	elseif variant == 5 then
		pixels(5, 12, 2, 1, style.accent)
	end

	figure.Parent = parent
	return figure
end

return FarmEnemyFigures
