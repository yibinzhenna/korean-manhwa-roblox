--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local UITheme = require(ReplicatedStorage.Shared.UITheme)

local AwakeningFeedback = {}

export type Banner = {
	heroId: string,
	name: string,
	tag: string,
	title: string,
	accent: Color3,
	cue: string,
}

export type MotionSpec = {
	animated: boolean,
	enterSeconds: number,
	exitSeconds: number,
	holdSeconds: number,
}

function AwakeningFeedback.detectNewAwakening(
	previousAwakened: { [string]: boolean }?,
	nextAwakened: { [string]: boolean }?,
	hadPreviousSnapshot: boolean,
	preferredHeroId: string?
): string?
	if not hadPreviousSnapshot or not previousAwakened or not nextAwakened then
		return nil
	end

	local first: string? = nil
	for heroId, awakened in nextAwakened do
		if awakened == true and previousAwakened[heroId] ~= true then
			if heroId == preferredHeroId then
				return heroId
			end
			if not first or heroId < first then
				first = heroId
			end
		end
	end
	return first
end

function AwakeningFeedback.buildBanner(heroId: string): Banner?
	local path = HeroRoster.getAwakening(heroId)
	if not path then
		return nil
	end

	local evolved = path.evolved
	local title = "AWAKENED"
	return {
		heroId = heroId,
		name = evolved.name,
		tag = if evolved.stars then `{evolved.stars}★ {title}` else title,
		title = title,
		accent = evolved.visual.aura or UITheme.Webtoon.Colors.CaptionAccent,
		cue = "hero_awakening",
	}
end

function AwakeningFeedback.motionSpec(reducedMotion: boolean): MotionSpec
	return {
		animated = not reducedMotion,
		enterSeconds = if reducedMotion then 0 else 0.18,
		exitSeconds = if reducedMotion then 0 else 0.2,
		holdSeconds = 2.6,
	}
end

return AwakeningFeedback
