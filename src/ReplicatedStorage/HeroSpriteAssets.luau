--!strict

-- Uploaded 512x512 transparent pixel-art hero sprites, plus helpers to resolve and display them.
-- Lookups normalise ids and display names alike ("lin_mei" == "Lin Mei" == "linmei").

local HeroPixelSprites = require(script.Parent.Shared.HeroPixelSprites)
local HeroRoster = require(script.Parent.HeroRoster)
local RosterImageIds = require(script.Parent.Shared.RosterImageIds)

local HeroSpriteAssets = {}

export type SpriteOptions = {
	locked: boolean?,
	flipX: boolean?,
	exact: boolean?,
	name: string?,
	size: UDim2?,
	position: UDim2?,
	anchorPoint: Vector2?,
	zIndex: number?,
	imageTransparency: number?,
	parent: Instance?,
}

HeroSpriteAssets.SPRITE_SIZE = 512
HeroSpriteAssets.LOCKED_TINT = Color3.fromRGB(22, 18, 22)

HeroSpriteAssets.Sprites = {
	lin_mei = "rbxassetid://122473459825992",
	elder_shen = "rbxassetid://128223295948391",
	tang_yu = "rbxassetid://85734087788959",
	general_wei = "rbxassetid://78862409490642",
	sovereign_xuan = "rbxassetid://140679767634572",
} :: { [string]: string }
for key, image in RosterImageIds do
	if image ~= "" then
		HeroSpriteAssets.Sprites[key] = image
	end
end

-- Sprites are drawn facing right (toward the enemy line); set true for any that face left instead.
HeroSpriteAssets.FacesLeft = {
	lin_mei = false,
	elder_shen = false,
	tang_yu = false,
	general_wei = false,
	sovereign_xuan = false,
} :: { [string]: boolean }

-- Heroes, bosses and story characters that are the same person as an uploaded sprite.
local ALIASES: { [string]: string } = {
	lin_mei = "lin_mei",
	mount_hua_swordswoman = "lin_mei",
	elder_shen = "elder_shen",
	wudang_grandmaster = "elder_shen",
	tang_yu = "tang_yu",
	tang_clan_assassin = "tang_yu",
	general_wei = "general_wei",
	iron_vanguard = "general_wei",
	sovereign_xuan = "sovereign_xuan",
	blood_sect_warlord = "sovereign_xuan",
	xue_mo = "sovereign_xuan",
	blood_demon_xue_mo = "sovereign_xuan",
	demon_sovereign = "sovereign_xuan",
	demon_sect_sovereign = "sovereign_xuan",
	heavenly_demon_sovereign = "sovereign_xuan",
	iron_blood_warlord = "sovereign_xuan",
}

-- Faction / sect fallbacks for heroes without their own sprite yet. Covers HeroRoster factions,
-- BattleConfig arena factions and CharacterArt sect names.
local FACTION_FALLBACKS: { [string]: string } = {
	mount_hua = "lin_mei",
	mounthua = "lin_mei",
	azure = "lin_mei",
	wudang = "elder_shen",
	jade = "elder_shen",
	tang = "tang_yu",
	tang_clan = "tang_yu",
	ink = "tang_yu",
	violet = "tang_yu",
	blood = "sovereign_xuan",
	blood_sect = "sovereign_xuan",
	vanguard = "general_wei",
	general = "general_wei",
	crimson = "general_wei",
	gold = "general_wei",
	bandit = "general_wei",
}

local function normalize(value: string): string
	return (string.gsub(string.lower(value), "[^%w]", ""))
end

local aliasLookup: { [string]: string } = {}
for key, spriteId in ALIASES do
	aliasLookup[normalize(key)] = spriteId
end

local factionLookup: { [string]: string } = {}
for key, spriteId in FACTION_FALLBACKS do
	factionLookup[normalize(key)] = spriteId
end

-- Roster heroes always fall back by their HeroRoster faction, even when a caller passes an arena palette.
local rosterFactions: { [string]: string } = {}
for _, hero in HeroRoster.Heroes do
	rosterFactions[normalize(hero.id)] = hero.faction
	rosterFactions[normalize(hero.name)] = hero.faction
end

local artKeys: { [string]: string } = {}
local artPaths: { [string]: string } = {}
local artHeroIds: { [string]: string } = {}
local function addArtKey(hero: HeroRoster.Hero)
	local key = hero.artKey
	if key then
		artKeys[normalize(hero.id)] = key
		artKeys[normalize(hero.name)] = key
		artHeroIds[key] = hero.id
		local baseId = hero.awakensFrom
		artPaths[key] = if baseId then `art/characters/{baseId}/evolved.png` else `art/characters/{hero.id}/idle.png`
	end
end
for _, hero in HeroRoster.LaunchHeroes do
	addArtKey(hero)
end
for _, path in HeroRoster.Awakenings do
	addArtKey(path.evolved)
end

function HeroSpriteAssets.GetArtKey(heroIdOrName: string?): string?
	return if heroIdOrName then artKeys[normalize(heroIdOrName)] else nil
end

function HeroSpriteAssets.GetArtPath(heroIdOrName: string?): string?
	local key = HeroSpriteAssets.GetArtKey(heroIdOrName)
	return if key then artPaths[key] else nil
end

-- Sprite key ("lin_mei", ...) for a hero that has its own uploaded sprite, else nil.
function HeroSpriteAssets.GetExactKey(heroIdOrName: string?): string?
	if heroIdOrName == nil or heroIdOrName == "" then
		return nil
	end
	local key = HeroSpriteAssets.GetArtKey(heroIdOrName)
	return if key and HeroSpriteAssets.Sprites[key] then key else aliasLookup[normalize(heroIdOrName)]
end

-- Sprite key for the hero, falling back to the faction's representative sprite, else nil.
function HeroSpriteAssets.GetSpriteKey(heroIdOrName: string?, faction: string?): string?
	local exact = HeroSpriteAssets.GetExactKey(heroIdOrName)
	if exact then
		return exact
	end
	if HeroSpriteAssets.GetArtKey(heroIdOrName) then
		return nil
	end
	local resolved = if heroIdOrName then rosterFactions[normalize(heroIdOrName)] or faction else faction
	if resolved == nil or resolved == "" then
		return nil
	end
	return factionLookup[normalize(resolved)]
end

function HeroSpriteAssets.GetExactSprite(heroIdOrName: string?): string?
	local key = HeroSpriteAssets.GetExactKey(heroIdOrName)
	return if key then HeroSpriteAssets.Sprites[key] else nil
end

function HeroSpriteAssets.GetSprite(heroIdOrName: string?, faction: string?): string?
	local key = HeroSpriteAssets.GetSpriteKey(heroIdOrName, faction)
	return if key then HeroSpriteAssets.Sprites[key] else nil
end

function HeroSpriteAssets.HasSprite(heroIdOrName: string?, faction: string?): boolean
	return HeroSpriteAssets.GetSpriteKey(heroIdOrName, faction) ~= nil
end

local function spriteLabel(key: string, options: SpriteOptions): ImageLabel
	local sprite = Instance.new("ImageLabel")
	sprite.Name = options.name or "HeroSprite"
	sprite.Image = HeroSpriteAssets.Sprites[key]
	sprite.BackgroundTransparency = 1
	sprite.BorderSizePixel = 0
	sprite.ScaleType = Enum.ScaleType.Fit
	sprite.ResampleMode = Enum.ResamplerMode.Pixelated
	sprite.AnchorPoint = options.anchorPoint or Vector2.new(0.5, 1)
	sprite.Position = options.position or UDim2.fromScale(0.5, 1)
	sprite.Size = options.size or UDim2.fromScale(1, 1)
	sprite.ImageTransparency = options.imageTransparency or 0
	if options.zIndex then
		sprite.ZIndex = options.zIndex
	end
	if options.locked then
		sprite.ImageColor3 = HeroSpriteAssets.LOCKED_TINT
	end

	-- A negative ImageRectSize mirrors the image horizontally.
	local mirror = (options.flipX == true) ~= (HeroSpriteAssets.FacesLeft[key] == true)
	if mirror then
		local size = HeroSpriteAssets.SPRITE_SIZE
		sprite.ImageRectOffset = Vector2.new(size, 0)
		sprite.ImageRectSize = Vector2.new(-size, size)
	end

	sprite:SetAttribute("SpriteKey", key)
	if options.parent then
		sprite.Parent = options.parent
	end
	return sprite
end

-- `exact` skips the faction fallback. Prefer CreateHeroFigure when local art is available.
function HeroSpriteAssets.CreateSpriteLabel(heroIdOrName: string?, faction: string?, opts: SpriteOptions?): ImageLabel?
	local options: SpriteOptions = opts or {}
	local key = if options.exact
		then HeroSpriteAssets.GetExactKey(heroIdOrName)
		else HeroSpriteAssets.GetSpriteKey(heroIdOrName, faction)
	return if key then spriteLabel(key, options) else nil
end

local function renderLocal(heroId: string, artKey: string?, parent: Frame, options: SpriteOptions)
	local renderOptions = {
		flipX = options.flipX,
		zIndex = options.zIndex,
		tint = if options.locked then HeroSpriteAssets.LOCKED_TINT else nil,
		transparency = options.imageTransparency,
	}
	if not artKey or not HeroPixelSprites.renderAuthored(artKey, parent, renderOptions) then
		HeroPixelSprites.render(heroId, parent, renderOptions)
	end
end

-- Keep authored or procedural figures available until an exact upload loads on this client.
function HeroSpriteAssets.CreateHeroFigure(heroId: string?, faction: string?, opts: SpriteOptions?): GuiObject?
	local options: SpriteOptions = opts or {}
	if heroId == nil then
		return HeroSpriteAssets.CreateSpriteLabel(heroId, faction, options)
	end
	local artKey = HeroSpriteAssets.GetArtKey(heroId)
	local exactKey = HeroSpriteAssets.GetExactKey(heroId)
	if exactKey and exactKey ~= artKey then
		return spriteLabel(exactKey, options)
	end
	local renderId = if artKey then artHeroIds[artKey] else heroId
	if not HeroPixelSprites.has(renderId) then
		return HeroSpriteAssets.CreateSpriteLabel(heroId, faction, options)
	end

	local holder = Instance.new("Frame")
	holder.Name = options.name or "HeroSprite"
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.AnchorPoint = options.anchorPoint or Vector2.new(0.5, 1)
	holder.Position = options.position or UDim2.fromScale(0.5, 1)
	holder.Size = options.size or UDim2.fromScale(1, 1)
	if options.zIndex then
		holder.ZIndex = options.zIndex
	end
	if exactKey then
		local image = spriteLabel(exactKey, {
			name = "UploadedHeroSprite",
			flipX = options.flipX,
			locked = options.locked,
			imageTransparency = options.imageTransparency,
			zIndex = options.zIndex,
			parent = holder,
		})
		local fallback: Frame? = nil
		local function refresh()
			if image.Parent ~= holder then
				return
			end
			local previous = fallback
			if image.IsLoaded then
				if previous then
					previous:Destroy()
					fallback = nil
				end
			elseif not previous then
				local localArt = Instance.new("Frame")
				localArt.Name = "FallbackHeroSprite"
				localArt.Size = UDim2.fromScale(1, 1)
				localArt.BackgroundTransparency = 1
				localArt.ZIndex = holder.ZIndex
				renderLocal(renderId, artKey, localArt, options)
				localArt.Parent = holder
				fallback = localArt
			end
		end
		image:GetPropertyChangedSignal("IsLoaded"):Connect(refresh)
		refresh()
	else
		renderLocal(renderId, artKey, holder, options)
	end
	holder:SetAttribute("SpriteKey", renderId)
	if options.parent then
		holder.Parent = options.parent
	end
	return holder
end

return HeroSpriteAssets
