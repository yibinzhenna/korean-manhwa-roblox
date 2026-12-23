--!strict

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local HeroLineupRemotes = require(ReplicatedStorage.HeroLineupRemotes)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local StorylineRemotes = require(ReplicatedStorage.Shared.StorylineRemotes)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local remote =
	ReplicatedStorage:WaitForChild(OnboardingConfig.FOLDER_NAME):WaitForChild(OnboardingConfig.ACTION) :: RemoteEvent
local BUBBLE_WIDTH = 252
local HEADER_HEIGHT = Viewport.TOUCH_MIN
local COPY_BOTTOM_GAP = 4
local STEP_COPY_HEIGHT, RECRUIT_COPY_HEIGHT = 43, 62
local GAP, MARGIN = 28, 8
local BLUE = Color3.fromRGB(177, 231, 255)
local PAPER = Color3.fromRGB(240, 249, 255)

local function create(className: string, parent: Instance, props: { [string]: any }): any
	local node = Instance.new(className) :: any
	for key, value in props do
		node[key] = value
	end
	node.Parent = parent
	return node
end

local gui: ScreenGui = create("ScreenGui", playerGui, {
	Name = "Onboarding",
	ResetOnSpawn = false,
	ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
	DisplayOrder = 25,
	Enabled = false,
})
local bubble: Frame = create("Frame", gui, {
	Name = "GuideBubble",
	BackgroundColor3 = PAPER,
	BorderSizePixel = 0,
})
create("UICorner", bubble, { CornerRadius = UDim.new(0, 16) })
create("UIStroke", bubble, {
	Color = Color3.fromRGB(125, 189, 222),
	Thickness = 1,
	LineJoinMode = Enum.LineJoinMode.Round,
})
local heading: TextLabel = create("TextLabel", bubble, {
	Name = "Heading",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, (HEADER_HEIGHT - 22) / 2),
	Size = UDim2.new(1, -61, 0, 22),
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = UITheme.webtoonTextOn("paper"),
	TextSize = 17,
	Font = Enum.Font.GothamBold,
})
local copy: TextLabel = create("TextLabel", bubble, {
	Name = "Hint",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(12, HEADER_HEIGHT),
	Size = UDim2.new(1, -24, 0, STEP_COPY_HEIGHT),
	TextWrapped = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Top,
	TextColor3 = UITheme.webtoonTextOn("paper"),
	TextSize = 15,
	Font = Enum.Font.Gotham,
})
local dismiss: TextButton = create("TextButton", bubble, {
	Name = "SkipGuide",
	Text = "Skip",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -4, 0, 0),
	Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN),
	BackgroundTransparency = 1,
	TextColor3 = Color3.fromRGB(47, 94, 126),
	TextSize = 15,
	Font = Enum.Font.GothamBold,
	ZIndex = 2,
})
local firstFight: TextButton = create("TextButton", bubble, {
	Name = "RecruitFirstFight",
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -8),
	Size = UDim2.new(1, -24, 0, Viewport.TOUCH_MIN),
	BackgroundColor3 = BLUE,
	TextColor3 = UITheme.webtoonTextOn("paper"),
	TextSize = 15,
	Font = Enum.Font.GothamBold,
	Visible = false,
})
create("UICorner", firstFight, { CornerRadius = UDim.new(0, 10) })
local arrow: Frame = create("Frame", gui, {
	Name = "BubbleArrow",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Size = UDim2.fromOffset(24, 24),
	BackgroundColor3 = BLUE,
	BorderSizePixel = 0,
})
create("UICorner", arrow, { CornerRadius = UDim.new(0.5, 0) })
create("UIStroke", arrow, {
	Color = Color3.fromRGB(107, 175, 222),
	Thickness = 1,
	LineJoinMode = Enum.LineJoinMode.Round,
})
local arrowGlyph: TextLabel = create("TextLabel", arrow, {
	Name = "Direction",
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	Text = "›",
	TextColor3 = UITheme.webtoonTextOn("paper"),
	TextSize = 22,
	Font = Enum.Font.GothamBlack,
})

local closed = false
local lastReportAt = -math.huge
local lastStep: number? = nil
local tickConnection: RBXScriptConnection? = nil
local recruitHero: HeroRoster.Hero? = nil
local recruitCue = false
local lastLineupJSON: unknown = nil
local lineup: { any }? = nil

local function boxerAvailable(): boolean
	return OnboardingConfig.canOfferFirstFight(player:GetAttribute(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE))
end

local function recruitLineupState(heroId: string): (boolean, boolean, boolean)
	local raw = player:GetAttribute(HeroLineupRemotes.Attributes.LineupJSON)
	if raw ~= lastLineupJSON then
		lastLineupJSON = raw
		lineup = nil
		if type(raw) == "string" then
			local ok, decoded = pcall(function()
				return HttpService:JSONDecode(raw)
			end)
			if ok and type(decoded) == "table" then
				lineup = decoded
			end
		end
	end
	local current = lineup
	if not current then
		return false, false, false
	end
	for _, entry in ipairs(current) do
		if type(entry) == "table" and type(entry.heroId) == "string" then
			local hero = HeroRoster.getHero(entry.heroId)
			if entry.heroId == heroId or (hero and hero.awakensFrom == heroId) then
				return true, #current >= HeroRoster.TEAM_SIZE, true
			end
		end
	end
	return false, #current >= HeroRoster.TEAM_SIZE, true
end

local function recruitmentResultVisible(): boolean
	local hall = playerGui:FindFirstChild("SummoningHallUI")
	local results = if hall then hall:FindFirstChild("Results", true) else nil
	return results ~= nil and results:IsA("GuiObject") and results.Visible
end

local function revealVisible(panel: string): boolean
	return PanelRouter.isOpen("StarterDraft")
		or playerGui:FindFirstChild("SummonReveal") ~= nil
		or (panel == "SummoningHall" and recruitmentResultVisible())
end

local function focusRecruit(heroId: string)
	playerGui:SetAttribute(OnboardingConfig.RECRUIT_FOCUS_ATTRIBUTE, heroId)
	PanelRouter.open(HeroLineupRemotes.PANEL_NAME)
end

local function shown(node: Instance?): boolean
	if not node or not node:IsA("GuiObject") or node.AbsoluteSize.X <= 0 or node.AbsoluteSize.Y <= 0 then
		return false
	end
	local minimum = node.AbsolutePosition
	local maximum = minimum + node.AbsoluteSize
	local current: Instance? = node
	while current and current ~= playerGui do
		if current:IsA("GuiObject") then
			if not current.Visible then
				return false
			end
			if current.ClipsDescendants then
				local start = current.AbsolutePosition
				local finish = start + current.AbsoluteSize
				if maximum.X <= start.X or maximum.Y <= start.Y or minimum.X >= finish.X or minimum.Y >= finish.Y then
					return false
				end
			end
		elseif current:IsA("ScreenGui") and not current.Enabled then
			return false
		end
		current = current.Parent
	end
	return current == playerGui
end

local function find(root: Instance?, name: string): GuiObject?
	local node = if root then root:FindFirstChild(name, true) else nil
	if node and node:IsA("GuiObject") and shown(node) then
		return node
	end
	return nil
end

local function firstOwnedCard(heroes: Instance): GuiObject?
	local candidate: GuiObject? = nil
	for _, key in { "Roster", "RosterFlow" } do
		local list = find(heroes, key)
		if list then
			for _, card in list:GetChildren() do
				local portrait = card:FindFirstChild("Portrait")
				if
					card:IsA("TextButton")
					and portrait
					and (portrait:FindFirstChild("InTeam") or portrait:FindFirstChild("Owned"))
					and shown(card)
					and (not candidate or card.LayoutOrder < candidate.LayoutOrder)
				then
					candidate = card
				end
			end
		end
	end
	return candidate
end

local function findUpgrade(heroes: Instance): GuiObject?
	for _, node in heroes:GetDescendants() do
		if node:IsA("TextButton") and node.Text:sub(1, 8) == "Level +1" and shown(node) then
			return node
		end
	end
	return nil
end

local function recruitDeployTarget(heroId: string): (GuiObject?, boolean)
	local detail = find(playerGui:FindFirstChild("HeroesLineupUI"), "Detail")
	if not detail or detail:GetAttribute("HeroId") ~= heroId then
		return nil, false
	end
	for _, node in detail:GetDescendants() do
		if node:IsA("TextButton") and node.Name == "Deploy" and shown(node) then
			return node, true
		end
	end
	return nil, true
end

local function chooseTarget(step: OnboardingConfig.Step, panel: string): (GuiObject?, string, string)
	local arena = playerGui:FindFirstChild("MurimArena")
	local hall = playerGui:FindFirstChild("SummoningHallUI")
	local heroes = playerGui:FindFirstChild("HeroesLineupUI")
	if step.id == "make_recruit" then
		if panel == "SummoningHall" then
			local recruit = find(hall, "SingleSummon")
			return recruit, step.title, if recruit then step.hint else "Scroll to Starter Pack or Summon ×1."
		end
	elseif step.id == "upgrade_hero" and panel == "Heroes" and heroes then
		local upgrade = findUpgrade(heroes)
		if upgrade then
			return upgrade, "Tap Level +1", "Use Won earned in the arena to train this fighter."
		end
		return firstOwnedCard(heroes), "Pick a fighter", "Open any fighter you own to see their upgrades."
	end
	if panel == "SummoningHall" then
		local close = find(hall, "SheetClose") or find(hall, "Close")
		return close, "Back to the arena", "Close Summon to find the next control."
	elseif panel == "Heroes" then
		local close = find(heroes, "SheetClose") or find(heroes, "Close")
		return close, "Back to the arena", "Close Heroines to return to the fight."
	elseif panel ~= PanelRouter.NONE then
		return nil, "Back to the arena", "Close this menu to continue the guide."
	end
	if step.id == "first_summon" or step.id == "make_recruit" then
		return find(arena, "Summon"), "Open Summon", step.hint
	elseif step.id == "open_heroines" or step.id == "upgrade_hero" then
		return find(arena, "Heroines"), "Open Heroines", step.hint
	end
	if step.id == "open_story" then
		return find(arena, "TutorialStages"), step.title, step.hint
	end
	local challenge = find(arena, "ChallengeBoss")
	return challenge, step.title, if challenge then step.hint else "Clear the arena waves to unlock Challenge Boss."
end

local function place(target: GuiObject?, height: number)
	local safe = Viewport.safeSize()
	local width = math.max(1, math.min(BUBBLE_WIDTH, safe.X - 2 * MARGIN))
	bubble.Size = UDim2.fromOffset(width, height)
	if not target then
		arrow.Visible = false
		bubble.Position = UDim2.fromOffset((safe.X - width) / 2, MARGIN)
		return
	end

	local minimum = target.AbsolutePosition - gui.AbsolutePosition
	local extent = target.AbsoluteSize
	local middleX = minimum.X + extent.X / 2
	local above = minimum.Y >= height + GAP + MARGIN
	local naturalY = if above then minimum.Y - height - GAP else minimum.Y + extent.Y + GAP
	local bottom = math.max(MARGIN, safe.Y - height - MARGIN)
	local y = math.clamp(naturalY, MARGIN, bottom)
	local x = math.clamp(middleX - width / 2, MARGIN, math.max(MARGIN, safe.X - width - MARGIN))
	bubble.Position = UDim2.fromOffset(x, y)
	arrow.Visible = y == naturalY and middleX >= 12 and middleX <= safe.X - 12
	if arrow.Visible then
		arrow.Position =
			UDim2.fromOffset(middleX, if above then minimum.Y - GAP / 2 else minimum.Y + extent.Y + GAP / 2)
		arrowGlyph.Rotation = if above then 90 else -90
	end
end

local function refresh()
	local index = player:GetAttribute(OnboardingConfig.ATTRIBUTE)
	local step = if not closed and type(index) == "number" then OnboardingConfig.getStep(index) else nil
	local panel = PanelRouter.current()
	local clearedThrough = player:GetAttribute(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE)
	if type(clearedThrough) == "number" and clearedThrough > 0 then
		recruitHero = nil
	end
	local recruit = if OnboardingConfig.canOfferFirstFight(clearedThrough)
			and (panel == PanelRouter.NONE or panel == HeroLineupRemotes.PANEL_NAME)
		then recruitHero
		else nil
	if not step and not recruit then
		gui.Enabled = false
		local connection = tickConnection
		if connection then
			connection:Disconnect()
			tickConnection = nil
		end
		return
	end
	if lastStep ~= index then
		lastStep = index
		lastReportAt = -math.huge
	end
	if revealVisible(panel) then
		gui.Enabled = false
		return
	end
	gui.Enabled = true
	if step and step.kind == "panelOpened" and step.panels and table.find(step.panels, panel) then
		local now = os.clock()
		if now - lastReportAt >= 0.55 then
			lastReportAt = now
			remote:FireServer(OnboardingConfig.Actions.Complete, step.id)
		end
	end
	local target, title, hint
	if step then
		target, title, hint = chooseTarget(step, panel)
	end
	local actionText: string? = nil
	recruitCue = false
	if recruit then
		local deployed, full, loaded = recruitLineupState(recruit.id)
		if deployed then
			actionText = "Open Back-Alley Gym"
		elseif panel == PanelRouter.NONE then
			actionText = "Find recruit"
		end
		if not step or (panel == HeroLineupRemotes.PANEL_NAME and not deployed) then
			recruitCue = true
			target = nil
			if deployed then
				title, hint = "Fighter deployed", `Take {recruit.name} into The Boxer.`
			elseif not loaded then
				title, hint = "Field your recruit", "Loading your active lineup…"
			elseif panel == PanelRouter.NONE then
				title, hint = "Field your recruit", `Open Heroines to deploy {recruit.name}.`
			elseif full then
				target = find(playerGui:FindFirstChild("HeroesLineupUI"), "DetailBack")
				title = "Make room"
				hint = if target
					then `Tap Back, remove a fighter, then deploy {recruit.name}.`
					else `Remove a fighter from the lineup, then deploy {recruit.name}.`
			else
				local deploy, focused = recruitDeployTarget(recruit.id)
				target = deploy
				title = "Field your recruit"
				hint = if focused and not deploy
					then `Scroll to Deploy to field {recruit.name}.`
					else `Deploy {recruit.name} to an open slot.`
				if not focused then
					actionText = "Find recruit"
				end
			end
		end
	end
	dismiss.Text = if recruitCue then "Close" else "Skip"
	firstFight.Visible = actionText ~= nil
	firstFight.Text = actionText or ""
	heading.Text = title or ""
	copy.Text = hint or ""
	local copyHeight = if recruitCue then RECRUIT_COPY_HEIGHT else STEP_COPY_HEIGHT
	copy.Size = UDim2.new(1, -24, 0, copyHeight)
	place(target, HEADER_HEIGHT + copyHeight + COPY_BOTTOM_GAP + (if actionText then Viewport.TOUCH_MIN + 8 else 0))
end

local function wake()
	refresh()
	if gui.Enabled and not tickConnection then
		local elapsed = 0
		tickConnection = RunService.Heartbeat:Connect(function(dt)
			elapsed += dt
			if elapsed >= 0.12 then
				elapsed = 0
				refresh()
			end
		end)
	end
end

dismiss.Activated:Connect(function()
	if recruitCue then
		recruitHero = nil
		wake()
		return
	end
	closed = true
	refresh()
	remote:FireServer(OnboardingConfig.Actions.Skip)
end)
firstFight.Activated:Connect(function()
	local hero = recruitHero
	local panel = PanelRouter.current()
	if
		not hero
		or not boxerAvailable()
		or not firstFight.Visible
		or (panel ~= PanelRouter.NONE and panel ~= HeroLineupRemotes.PANEL_NAME)
		or revealVisible(panel)
	then
		return
	end
	local deployed = recruitLineupState(hero.id)
	if deployed then
		playerGui:SetAttribute(StorylineRemotes.CAMPAIGN_INTENT_ATTRIBUTE, StorylineRemotes.BOXER_FIRST_FIGHT_INTENT)
		PanelRouter.open(StorylineRemotes.PANEL_NAME)
	else
		focusRecruit(hero.id)
	end
end)

local function receiveRecruit()
	local requested = playerGui:GetAttribute(OnboardingConfig.FIRST_RECRUIT_HERO_INTENT)
	if type(requested) ~= "string" then
		return
	end
	playerGui:SetAttribute(OnboardingConfig.FIRST_RECRUIT_HERO_INTENT, nil)
	local hero = HeroRoster.getHero(requested)
	if
		hero
		and boxerAvailable()
		and PanelRouter.current() == PanelRouter.NONE
		and not recruitmentResultVisible()
		and not revealVisible(PanelRouter.NONE)
	then
		recruitHero = hero
		focusRecruit(hero.id)
		wake()
	end
end

player:GetAttributeChangedSignal(OnboardingConfig.ATTRIBUTE):Connect(wake)
player:GetAttributeChangedSignal(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE):Connect(wake)
player:GetAttributeChangedSignal(HeroLineupRemotes.Attributes.LineupJSON):Connect(wake)
playerGui:GetAttributeChangedSignal(OnboardingConfig.FIRST_RECRUIT_HERO_INTENT):Connect(receiveRecruit)
PanelRouter.onChanged(wake)
playerGui.ChildRemoved:Connect(function(child)
	if child.Name == "SummonReveal" then
		wake()
	end
end)
Viewport.onChanged(wake)
receiveRecruit()
wake()
