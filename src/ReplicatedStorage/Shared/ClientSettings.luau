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

ClientSettings.HYDRATED_ATTRIBUTE = "ClientSettingsHydrated"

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

function ClientSettings.isValidValue(key: string, value: unknown): boolean
	if key == "BattleSpeed" then
		return value == 1 or value == 2
	end
	return typeof(value) == "boolean" and rawget(defaults, key) ~= nil
end

local function readBool(data: { [string]: unknown }, key: BoolKey | "BgmEnabled" | "SfxEnabled"): boolean
	local value = rawget(data, key)
	return if typeof(value) == "boolean" then value else defaults[key]
end

function ClientSettings.sanitize(raw: unknown): Snapshot
	local data = if typeof(raw) == "table" then raw :: { [string]: unknown } else {}
	return {
		BattleSpeed = if rawget(data, "BattleSpeed") == 2 then 2 else defaults.BattleSpeed,
		ScreenShake = readBool(data, "ScreenShake"),
		DamageNumbers = readBool(data, "DamageNumbers"),
		AbilityEffects = readBool(data, "AbilityEffects"),
		FlashingLights = readBool(data, "FlashingLights"),
		BgmEnabled = readBool(data, "BgmEnabled"),
		SfxEnabled = readBool(data, "SfxEnabled"),
	}
end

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

function ClientSettings.applySnapshot(snapshot: unknown, target: any?): Snapshot
	local settings = ClientSettings.sanitize(snapshot)
	ClientSettings.setBattleSpeed(settings.BattleSpeed, target)
	ClientSettings.setBool("ScreenShake", settings.ScreenShake, target)
	ClientSettings.setBool("DamageNumbers", settings.DamageNumbers, target)
	ClientSettings.setBool("AbilityEffects", settings.AbilityEffects, target)
	ClientSettings.setBool("FlashingLights", settings.FlashingLights, target)
	ClientSettings.setBgmEnabled(settings.BgmEnabled, target)
	ClientSettings.setSfxEnabled(settings.SfxEnabled, target)
	return settings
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
