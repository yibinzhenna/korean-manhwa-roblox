--!strict

local HeroRoster = require(script.Parent.Parent.HeroRoster)
local UITheme = require(script.Parent.UITheme)

local RosterPortraits = {}

-- Add uploaded Roblox image URIs by HeroRoster ID. Omitted awakened art inherits the base portrait.
-- An empty entry means to show the hero's initials explicitly.
-- Example keys for the Arena: char_0001 (Gun Park) and char_0100 (Sung Jinwoo).
RosterPortraits.Images = {} :: { [string]: string }

export type Portrait = {
	name: string,
	series: string?,
	initials: string,
	image: string?,
}

function RosterPortraits.resolve(heroId: string): Portrait?
	local hero = HeroRoster.getHero(heroId)
	if not hero then
		return nil
	end
	local initials = {}
	for word in string.gmatch(hero.name, "%a+") do
		table.insert(initials, string.upper(string.sub(word, 1, 1)))
		if #initials == 2 then
			break
		end
	end
	local image = RosterPortraits.Images[heroId] or (hero.awakensFrom and RosterPortraits.Images[hero.awakensFrom])
	return {
		name = hero.name,
		series = hero.series,
		initials = if #initials > 0 then table.concat(initials) else "?",
		image = if image and image ~= "" then image else nil,
	}
end

-- The caller owns positioning and the caption. Artwork and the same-size fallback share this frame.
function RosterPortraits.create(heroId: string, surface: Color3, ink: Color3, zIndex: number): Frame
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
	artwork.ZIndex = zIndex + 1
	artwork.Parent = holder

	local placeholder = Instance.new("TextLabel")
	placeholder.Name = "PortraitPlaceholder"
	placeholder.Size = UDim2.fromScale(1, 1)
	placeholder.BackgroundTransparency = 1
	placeholder.Text = if portrait then portrait.initials else "?"
	placeholder.TextColor3 = ink
	placeholder.FontFace = UITheme.Webtoon.Faces.Heading
	placeholder.TextScaled = true
	placeholder.ZIndex = zIndex + 2
	placeholder.Parent = holder
	local bounds = Instance.new("UITextSizeConstraint")
	bounds.MaxTextSize = 54
	bounds.MinTextSize = UITheme.Webtoon.TextSize.Min
	bounds.Parent = placeholder

	local function refresh()
		placeholder.Visible = artwork.Image == "" or not artwork.IsLoaded
	end
	artwork:GetPropertyChangedSignal("Image"):Connect(refresh)
	artwork:GetPropertyChangedSignal("IsLoaded"):Connect(refresh)
	refresh()
	return holder
end

return RosterPortraits
