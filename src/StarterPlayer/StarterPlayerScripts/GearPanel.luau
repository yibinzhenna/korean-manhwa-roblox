--!strict

-- Armory panel for one hero gear slot, opened from the Gear tab of the hero detail screen (HeroesLineupUI).
-- Display only: every Forge / Equip / Unequip / Upgrade (refine) goes through GearRemotes to GearService.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)
local EconomyConfig = require(ReplicatedStorage.EconomyConfig)
local GearConfig = require(ReplicatedStorage.GearConfig)
local GearRemotes = require(ReplicatedStorage.GearRemotes)
local HeroRoster = require(ReplicatedStorage.HeroRoster)

type Snapshot = GearRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
-- Fetched in the background: HeroesLineupUI requires this module and must not wait on the server.
local actionRemote: RemoteEvent? = nil
local Actions = GearRemotes.Actions

local Theme = UITheme.Webtoon
local C = {
	Backdrop = Theme.Colors.Page,
	Shell = Color3.fromRGB(13, 30, 51),
	Header = Color3.fromRGB(22, 51, 77),
	Equipped = Color3.fromRGB(24, 52, 80),
	Item = Color3.fromRGB(18, 43, 67),
	Border = Color3.fromRGB(77, 124, 157),
	Warning = Color3.fromRGB(147, 37, 62),
	Accent = Theme.Colors.SystemCyan,
	Text = Theme.Colors.TextLight,
	Muted = Theme.Colors.TextLightMuted,
}
local Faces = Theme.Faces
local PANEL_SIZE = Vector2.new(500, 422)
local ROW_HEIGHT = 56

local GearPanel = {}

local snapshot: Snapshot? = nil
local openHeroId: string? = nil
local openSlotId: string? = nil
local noticeText = ""
local listeners: { () -> () } = {}

local function new(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className)
	for key, value in props do
		(instance :: any)[key] = value
	end
	instance.Parent = parent
	return instance
end

local function dressTile(target: GuiObject, color: Color3)
	WebtoonPanel.dress(target, { surface = "dark", borderColor = C.Border, radius = 4 })
	target.BackgroundColor3 = color
end

local function label(parent: Instance, text: string, props: { [string]: any }): TextLabel
	local l = new("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		FontFace = Faces.Dialogue,
		TextSize = 15,
		TextColor3 = C.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = true,
	}, nil)
	for key, value in props do
		(l :: any)[key] = value
	end
	l.Parent = parent
	return l
end

local function button(
	parent: Instance,
	text: string,
	surface: WebtoonPanel.Surface,
	size: UDim2,
	position: UDim2,
	onClick: () -> ()
)
	local b = new("TextButton", {
		Text = text,
		Size = size,
		Position = position,
	}, parent)
	WebtoonPanel.button(b, {
		surface = surface,
		minTouch = false,
		textSize = 15,
		radius = 4,
		borderThickness = 1,
	})
	if surface == "impact" then
		b.BackgroundColor3 = C.Warning
		b.AutoButtonColor = false
	end
	b.Activated:Connect(onClick)
end

local function formatStats(stats: { [string]: number }): string
	local parts = {}
	for _, stat in HeroRoster.STAT_ORDER do
		local value = stats[stat] or 0
		if value > 0 then
			table.insert(parts, `{stat} +{value}`)
		end
	end
	return if #parts > 0 then table.concat(parts, "  ") else "No bonus"
end

local function slotName(slotId: string): string
	for _, slot in HeroRoster.GearSlots do
		if slot.id == slotId then
			return slot.name
		end
	end
	return slotId
end

local function getSlotState(heroId: string, slotId: string): GearConfig.SlotState
	local heroGear = if snapshot then snapshot.heroes[heroId] else nil
	local slot = if heroGear then heroGear[slotId] else nil
	return slot or { item = "", refine = 0 }
end

-- Short name of the item on a hero slot, for the Gear tab.
function GearPanel.getEquippedName(heroId: string, slotId: string): string
	local slot = getSlotState(heroId, slotId)
	local item = GearConfig.getItem(slot.item)
	return if item then `{item.name} +{slot.refine}` else "No item equipped"
end

function GearPanel.describeSlot(heroId: string, slotId: string): string
	local slot = getSlotState(heroId, slotId)
	local item = GearConfig.getItem(slot.item)
	if not item then
		return if slot.refine > 0 then `No item · refine +{slot.refine} kept` else "No item equipped"
	end
	return `{item.name} +{slot.refine} · {formatStats(GearConfig.getItemStats(item.id, slot.refine))}`
end

-- 套裝 Matched set line for a hero: the bonus in force and what would raise it.
function GearPanel.describeSet(heroId: string): string
	local heroGear = if snapshot then snapshot.heroes[heroId] else nil
	local tier = GearConfig.getSetTier(heroGear)
	local percent = function(share: number): number
		return math.floor(share * 100 + 0.5)
	end
	if tier == 0 then
		return `Set: fill all {#GearConfig.SLOT_IDS} slots for +{percent(GearConfig.getSetBonus(1))}% gear stats`
	end
	local text = `{GearConfig.TIER_NAMES[tier]} set: +{percent(GearConfig.getSetBonus(tier))}% gear stats`
	local nextBonus = GearConfig.getSetBonus(tier + 1)
	return if nextBonus > 0 then `{text} · all {GearConfig.TIER_NAMES[tier + 1]} +{percent(nextBonus)}%` else text
end

function GearPanel.onChanged(callback: () -> ())
	table.insert(listeners, callback)
end

local function send(action: string, ...: any)
	if actionRemote then
		actionRemote:FireServer(action, ...)
	end
end

local screenGui = new("ScreenGui", {
	Name = "GearPanel",
	ResetOnSpawn = false,
	ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
	DisplayOrder = 7,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Enabled = false,
}, playerGui)

local shade = new("TextButton", {
	Text = "",
	AutoButtonColor = false,
	BackgroundColor3 = C.Backdrop,
	BackgroundTransparency = 0.55,
	BorderSizePixel = 0,
	Size = UDim2.fromScale(1, 1),
}, screenGui)

local panel = new("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(PANEL_SIZE.X, PANEL_SIZE.Y),
	BorderSizePixel = 0,
}, screenGui)
WebtoonPanel.dress(panel, { surface = "dark", borderColor = C.Border, borderThickness = 2, radius = 6 })
panel.BackgroundColor3 = C.Shell
local panelScale = new("UIScale", {}, panel)

local header = new("Frame", {
	Size = UDim2.new(1, 0, 0, 44),
	BackgroundColor3 = C.Header,
	BorderSizePixel = 0,
}, panel)
new("Frame", {
	Position = UDim2.new(0, 0, 1, -2),
	Size = UDim2.new(1, 0, 0, 2),
	BackgroundColor3 = C.Accent,
	BorderSizePixel = 0,
}, header)
local titleLabel = label(header, "", {
	Position = UDim2.fromOffset(16, 0),
	Size = UDim2.fromOffset(270, 44),
	TextTruncate = Enum.TextTruncate.AtEnd,
	FontFace = Faces.Heading,
	TextSize = 20,
	TextColor3 = C.Text,
})
local walletLabel = label(header, "", {
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.new(1, -56, 1, 0),
	Name = "CurrencyBalance",
	TextXAlignment = Enum.TextXAlignment.Right,
	TextColor3 = C.Muted,
})

local body = new("Frame", {
	Position = UDim2.fromOffset(0, 44),
	Size = UDim2.new(1, 0, 1, -44),
	BackgroundTransparency = 1,
}, panel)

function GearPanel.close()
	openHeroId = nil
	openSlotId = nil
	screenGui.Enabled = false
end

local closeButton = new("TextButton", {
	Name = "Close",
	Text = UITheme.Glyphs.Close,
	Size = UDim2.fromOffset(30, 30),
	Position = UDim2.new(1, -38, 0, 7),
}, header)
WebtoonPanel.button(closeButton, { surface = "dark", radius = 4, minTouch = false })
closeButton.Activated:Connect(GearPanel.close)
shade.Activated:Connect(GearPanel.close)

local sheet: PhoneSheet.Sheet

local function render()
	for _, child in body:GetChildren() do
		child:Destroy()
	end
	local heroId, slotId = openHeroId, openSlotId
	local hero = if heroId then HeroRoster.getHero(heroId) else nil
	if not heroId or not slotId or not hero then
		return
	end
	local balance = if snapshot then snapshot.spiritIron else 0
	titleLabel.Text = `{hero.name} · {slotName(slotId)}`
	walletLabel.Text = `{balance} {EconomyConfig.CURRENCY_NAME}`

	local phone = Viewport.isPhone()
	local width = if phone then math.min(PANEL_SIZE.X, math.floor(PhoneSheet.room().X)) else PANEL_SIZE.X
	local compact = width < PANEL_SIZE.X
	local slot = getSlotState(heroId, slotId)
	local equipped = GearConfig.getItem(slot.item)
	local items = GearConfig.getSlotItems(slotId)
	local heroGear = if snapshot then snapshot.heroes[heroId] else nil
	local refineAll = GearConfig.planRefineAll(heroGear, math.huge).levels > 0
	local headerHeight = if compact then 68 else 44
	local cardHeight = if compact then (if equipped then 170 else 118) else 84
	local rowHeight = if compact then 128 else ROW_HEIGHT
	local itemsTop = 20 + cardHeight
	local footerTop = itemsTop + #items * rowHeight + 4
	local panelHeight = if compact then headerHeight + footerTop + (if refineAll then 100 else 52) else PANEL_SIZE.Y
	panel.Size = UDim2.fromOffset(width, panelHeight)
	header.Size = UDim2.new(1, 0, 0, headerHeight)
	titleLabel.Size = if compact then UDim2.new(1, -32, 0, 34) else UDim2.fromOffset(270, 44)
	walletLabel.Position = if compact then UDim2.fromOffset(16, 34) else UDim2.new()
	walletLabel.Size = if compact then UDim2.new(1, -32, 0, 28) else UDim2.new(1, -56, 1, 0)
	walletLabel.TextXAlignment = if compact then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right
	body.Position = UDim2.fromOffset(0, headerHeight)
	body.Size = UDim2.new(1, 0, 1, -headerHeight)

	local actionHeight = if phone then Viewport.TOUCH_MIN else 34
	local actionSize = if compact then UDim2.new(0.5, -16, 0, actionHeight) else UDim2.fromOffset(96, actionHeight)
	local firstActionX = if compact then UDim.new(0, 12) else UDim.new(0, 268)
	local secondActionX = if compact then UDim.new(0.5, 4) else UDim.new(0, 370)

	-- Equipped item and refinement.
	local card = new("Frame", {
		Position = UDim2.fromOffset(12, 10),
		Size = UDim2.new(1, -24, 0, cardHeight),
	}, body)
	dressTile(card, C.Equipped)
	label(card, `Equipped: {if equipped then `{equipped.name} +{slot.refine}` else "none"}`, {
		Position = UDim2.fromOffset(12, 6),
		Size = if compact then UDim2.new(1, -24, 0, 34) else UDim2.fromOffset(250, 24),
		FontFace = Faces.Action,
		TextSize = 15,
		TextColor3 = C.Text,
	})
	label(card, GearPanel.describeSlot(heroId, slotId), {
		Position = UDim2.fromOffset(12, if compact then 40 else 30),
		Size = if compact then UDim2.new(1, -24, 0, 36) else UDim2.fromOffset(250, 26),
		TextSize = 15,
		TextColor3 = C.Muted,
	})
	label(card, GearPanel.describeSet(heroId), {
		Position = UDim2.fromOffset(12, if compact then 76 else 56),
		Size = UDim2.new(1, -24, 0, if compact then 38 else 22),
		TextSize = 15,
		TextColor3 = C.Text,
		TextWrapped = compact,
		TextTruncate = if compact then Enum.TextTruncate.None else Enum.TextTruncate.AtEnd,
	})
	if equipped then
		local cost = GearConfig.getRefineCost(slot.refine, equipped.tier)
		local y = UDim.new(0, if compact then 118 elseif phone then 9 else 14)
		button(
			card,
			if cost then `Refine {cost}` else "Max Refine",
			if cost then "system" else "dark",
			actionSize,
			UDim2.new(firstActionX, y),
			function()
				send(Actions.Upgrade, heroId, slotId)
			end
		)
		button(card, "Unequip", "impact", actionSize, UDim2.new(secondActionX, y), function()
			send(Actions.Unequip, heroId, slotId)
		end)
	end

	-- Forgeable items for this slot, lowest tier first.
	for index, item in items do
		local y = itemsTop + (index - 1) * rowHeight
		local owned = if snapshot then snapshot.inventory[item.id] or 0 else 0
		local row = new("Frame", {
			Position = UDim2.fromOffset(12, y),
			Size = UDim2.new(1, -24, 0, rowHeight - 6),
		}, body)
		dressTile(row, C.Item)
		new("Frame", {
			Position = UDim2.fromOffset(8, 8),
			Size = UDim2.fromOffset(6, rowHeight - 22),
			BackgroundColor3 = GearConfig.TIER_COLORS[item.tier],
			BorderSizePixel = 0,
		}, row)
		label(row, `{item.name}  ·  {GearConfig.TIER_NAMES[item.tier]}`, {
			Position = UDim2.fromOffset(22, 4),
			Size = if compact then UDim2.new(1, -34, 0, 36) else UDim2.fromOffset(240, 22),
			FontFace = Faces.Action,
		})
		label(row, `{formatStats(GearConfig.getItemStats(item.id, 0))}   ·   Owned {owned}`, {
			Position = UDim2.fromOffset(22, if compact then 40 else 24),
			Size = if compact then UDim2.new(1, -34, 0, 30) else UDim2.fromOffset(240, 20),
			TextSize = 15,
			TextColor3 = C.Muted,
		})
		local actionY = UDim.new(0, if compact then 74 elseif phone then 3 else 8)
		button(row, `Forge {item.forgeCost}`, "dark", actionSize, UDim2.new(firstActionX, actionY), function()
			send(Actions.Forge, item.id)
		end)
		if owned > 0 and slot.item ~= item.id then
			button(row, "Equip", "system", actionSize, UDim2.new(secondActionX, actionY), function()
				send(Actions.Equip, heroId, item.id)
			end)
		end
	end

	-- Refine all is shown while any equipped slot of this hero can still be refined.
	if refineAll then
		local affordable = GearConfig.planRefineAll(heroGear, balance).levels > 0
		button(
			body,
			"Refine all",
			if affordable then "system" else "dark",
			if compact then UDim2.new(1, -24, 0, actionHeight) else UDim2.fromOffset(96, actionHeight),
			if compact then UDim2.fromOffset(12, footerTop) else UDim2.new(1, -108, 1, -actionHeight - 6),
			function()
				send(Actions.UpgradeAll, heroId)
			end
		)
	end

	label(body, noticeText, {
		Position = if compact
			then UDim2.fromOffset(14, footerTop + (if refineAll then 52 else 0))
			else UDim2.new(0, 14, 1, -34),
		Size = if compact then UDim2.new(1, -28, 0, 40) else UDim2.new(1, if refineAll then -132 else -28, 0, 28),
		TextSize = 15,
		TextColor3 = C.Muted,
	})
	sheet.refresh()
end

function GearPanel.open(heroId: string, slotId: string)
	if not GearConfig.isSlot(slotId) or not HeroRoster.getHero(heroId) then
		return
	end
	openHeroId = heroId
	openSlotId = slotId
	noticeText = `Win arena waves and stage clears to earn {EconomyConfig.CURRENCY_NAME}.`
	screenGui.Enabled = true
	render()
	local window = panel:FindFirstAncestorWhichIsA("ScrollingFrame")
	if window then
		window.CanvasPosition = Vector2.zero
	end
end

local function updateScale()
	local camera = Workspace.CurrentCamera
	if Viewport.isPhone() then
		panelScale.Scale = 1
	elseif camera then
		local viewport = camera.ViewportSize
		panelScale.Scale = math.min(1, (viewport.X - 24) / PANEL_SIZE.X, (viewport.Y - 24) / PANEL_SIZE.Y)
	end
end
sheet = PhoneSheet.attach({
	panel = panel,
	designSize = PANEL_SIZE,
	measure = function(): Vector2
		return Vector2.new(panel.Size.X.Offset, panel.Size.Y.Offset)
	end,
	scale = panelScale,
	title = "Armory",
	style = "webtoon",
	hide = closeButton,
	onClose = GearPanel.close,
})
updateScale()
Viewport.onChanged(function()
	updateScale()
	if screenGui.Enabled then
		render()
	end
end)

local function onSync(nextSnapshot: Snapshot, notice: GearRemotes.Notice?)
	snapshot = nextSnapshot
	if notice then
		noticeText = notice.text
	end
	if screenGui.Enabled then
		render()
	end
	for _, callback in listeners do
		task.spawn(callback)
	end
end

PanelRouter.onChanged(function(active: string)
	if active ~= "Heroes" then
		GearPanel.close()
	end
end)

task.spawn(function()
	GearRemotes.getRemote(GearRemotes.SYNC).OnClientEvent:Connect(onSync)
	actionRemote = GearRemotes.getRemote(GearRemotes.ACTION)
	send(Actions.Sync)
end)

return GearPanel
