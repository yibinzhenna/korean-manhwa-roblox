--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AudioConfig = require(ReplicatedStorage.AudioConfig)

export type BoolKey = "ScreenShake" | "DamageNumbers" | "AbilityEffects" | "FlashingLights"
export type SettingKey = BoolKey | "BattleSpeed" | "BgmEnabled" | "SfxEnabled"
export type Snapshot = {
	BattleSpeed: number,
	ScreenShake: boolean,
	DamageNumbers: boolean,
	AbilityEffects: boolean,
	FlashingLights: boolean,
	BgmEnabled: boolean,
	SfxEnabled: boolean,
}

local ClientSettings = {}

ClientSettings.ATTRIBUTES = table.freeze({
	BattleSpeed = "BattleSpeed",
	ScreenShake = "ScreenShake",
	DamageNumbers = "DamageNumbers",
	AbilityEffects = "AbilityEffects",
	FlashingLights = "FlashingLights",
	BgmMuted = AudioConfig.BGM_MUTED_ATTRIBUTE,
	SfxMuted = AudioConfig.SFX_MUTED_ATTRIBUTE,
})

ClientSettings.DEFAULTS = table.freeze({
	BattleSpeed = 1,
	ScreenShake = true,
	DamageNumbers = true,
	AbilityEffects = true,
	FlashingLights = true,
	BgmEnabled = true,
	SfxEnabled = true,
})

local attributes = ClientSettings.ATTRIBUTES
local defaults = ClientSettings.DEFAULTS

local function attributeStore(target: any?): any
	return target or Players.LocalPlayer
end

function ClientSettings.getBattleSpeed(target: any?): number
	return if attributeStore(target):GetAttribute(attributes.BattleSpeed) == 2 then 2 else defaults.BattleSpeed
end

function ClientSettings.setBattleSpeed(speed: number, target: any?): number
	local normalized = if speed >= 2 then 2 else 1
	attributeStore(target):SetAttribute(attributes.BattleSpeed, normalized)
	return normalized
end

function ClientSettings.toggleBattleSpeed(target: any?): number
	return ClientSettings.setBattleSpeed(3 - ClientSettings.getBattleSpeed(target), target)
end

function ClientSettings.isFastBattleSpeed(target: any?): boolean
	return ClientSettings.getBattleSpeed(target) == 2
end

function ClientSettings.getBool(key: BoolKey, target: any?): boolean
	local value = attributeStore(target):GetAttribute(attributes[key])
	return if type(value) == "boolean" then value else defaults[key]
end

function ClientSettings.setBool(key: BoolKey, enabled: boolean, target: any?): boolean
	attributeStore(target):SetAttribute(attributes[key], enabled)
	return enabled
end

function ClientSettings.toggleBool(key: BoolKey, target: any?): boolean
	return ClientSettings.setBool(key, not ClientSettings.getBool(key, target), target)
end

function ClientSettings.isBgmEnabled(target: any?): boolean
	return attributeStore(target):GetAttribute(attributes.BgmMuted) ~= true
end

function ClientSettings.setBgmEnabled(enabled: boolean, target: any?): boolean
	attributeStore(target):SetAttribute(attributes.BgmMuted, not enabled)
	return enabled
end

function ClientSettings.toggleBgm(target: any?): boolean
	return ClientSettings.setBgmEnabled(not ClientSettings.isBgmEnabled(target), target)
end

function ClientSettings.isSfxEnabled(target: any?): boolean
	return attributeStore(target):GetAttribute(attributes.SfxMuted) ~= true
end

function ClientSettings.setSfxEnabled(enabled: boolean, target: any?): boolean
	attributeStore(target):SetAttribute(attributes.SfxMuted, not enabled)
	return enabled
end

function ClientSettings.toggleSfx(target: any?): boolean
	return ClientSettings.setSfxEnabled(not ClientSettings.isSfxEnabled(target), target)
end

function ClientSettings.getAll(target: any?): Snapshot
	return {
		BattleSpeed = ClientSettings.getBattleSpeed(target),
		ScreenShake = ClientSettings.getBool("ScreenShake", target),
		DamageNumbers = ClientSettings.getBool("DamageNumbers", target),
		AbilityEffects = ClientSettings.getBool("AbilityEffects", target),
		FlashingLights = ClientSettings.getBool("FlashingLights", target),
		BgmEnabled = ClientSettings.isBgmEnabled(target),
		SfxEnabled = ClientSettings.isSfxEnabled(target),
	}
end

function ClientSettings.onChanged(key: SettingKey, callback: () -> (), target: any?): RBXScriptConnection?
	local store = attributeStore(target)
	if not store then
		return nil
	end
	if key == "BgmEnabled" then
		return store:GetAttributeChangedSignal(attributes.BgmMuted):Connect(callback)
	elseif key == "SfxEnabled" then
		return store:GetAttributeChangedSignal(attributes.SfxMuted):Connect(callback)
	end
	return store:GetAttributeChangedSignal(attributes[key]):Connect(callback)
end

return ClientSettings
