--!strict

export type Style = {
	motif: "plum" | "taiji" | "pear",
	kind: "strike" | "heal" | "sweep",
	ink: string,
	light: string,
	windup: number,
	travel: number,
}

local SignatureCastStyles = {}

local BY_HERO: { [string]: Style } = {
	lin_mei = { motif = "plum", kind = "strike", ink = "#CF5481", light = "#FFE1E9", windup = 0.11, travel = 0.09 },
	elder_shen = { motif = "taiji", kind = "heal", ink = "#317B68", light = "#B9FFE0", windup = 0.16, travel = 0.09 },
	tang_lian = { motif = "pear", kind = "sweep", ink = "#8672D2", light = "#E4F4FF", windup = 0.12, travel = 0.12 },
}

function SignatureCastStyles.resolve(heroId: string?, techniqueId: string?, kind: string?, isBoss: boolean): Style?
	if isBoss or not heroId or heroId ~= techniqueId then
		return nil
	end
	local style = BY_HERO[heroId]
	return if style and style.kind == kind then style else nil
end

function SignatureCastStyles.timing(style: Style, speed: number, reduceMotion: boolean)
	local rate = math.clamp(speed, 1, 3)
	local anticipation = math.max(style.windup / rate, 0.045)
	local release = math.max(style.travel / rate, 0.045)
	return {
		anticipation = anticipation,
		release = release,
		impact = math.max(0.25 / rate, if reduceMotion then 0.16 else 0.12),
		move = not reduceMotion,
	}
end

return SignatureCastStyles
