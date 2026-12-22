--!strict

local HeroRoster = require(script.Parent.Parent.HeroRoster)
local RosterImageIds = require(script.Parent.RosterImageIds)

local RosterPortraits = {}

RosterPortraits.Images = RosterImageIds

export type Portrait = {
	name: string,
	series: string?,
	image: string?,
}

function RosterPortraits.resolve(heroId: string): Portrait?
	local hero = HeroRoster.getHero(heroId)
	if not hero then
		return nil
	end
	local base = if hero.awakensFrom then HeroRoster.getHero(hero.awakensFrom) else nil
	local image = RosterImageIds[hero.artKey or hero.id] or (base and RosterImageIds[base.artKey or base.id])
	return {
		name = hero.name,
		series = hero.series,
		image = if image and image ~= "" then image else nil,
	}
end

-- The caller owns positioning and text. Leave the portrait surface clear when the art is unavailable.
function RosterPortraits.create(heroId: string, surface: Color3, zIndex: number): Frame
	local portrait = RosterPortraits.resolve(heroId)
	local holder = Instance.new("Frame")
	holder.Name = "PortraitArt"
	holder.BackgroundColor3 = surface
	holder.BorderSizePixel = 0
	holder.ClipsDescendants = true
	holder.ZIndex = zIndex
	holder:SetAttribute("HeroId", heroId)

	local artwork = Instance.new("ImageLabel")
	artwork.Name = "Artwork"
	artwork.BackgroundTransparency = 1
	artwork.Size = UDim2.fromScale(1, 1)
	artwork.Image = if portrait and portrait.image then portrait.image else ""
	artwork.ScaleType = Enum.ScaleType.Fit
	artwork.ResampleMode = Enum.ResamplerMode.Pixelated
	artwork.ZIndex = zIndex + 1
	artwork.Parent = holder

	return holder
end

return RosterPortraits
