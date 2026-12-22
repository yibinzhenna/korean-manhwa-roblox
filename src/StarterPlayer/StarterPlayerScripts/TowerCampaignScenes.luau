--!strict

-- Client presentation for Manhwa Worlds. Only StorylineResult can confirm a clear.
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local StorylineRemotes = require(ReplicatedStorage.Shared.StorylineRemotes)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Stage = TowerCampaignConfig.Stage
type Result = StorylineRemotes.Result
type Panel =
	{ kind: "caption", title: string, text: string }
	| { kind: "entrance", name: string, title: string }
	| { kind: "dialogue", speaker: string, text: string }

type WorldScenes = {
	openings: { string },
	closingSpeaker: string,
	closingLine: string,
}

local SCENE_TIMEOUT = 24

local worlds: { [string]: WorldScenes } = {
	world_boxer = {
		openings = {
			"Rain hits the gym roof. Inside, a rookie has the only dry corner of the ring.",
			"The qualifier crowd presses against the ropes. Ryu keeps his eyes on your lead hand.",
			"Jean-Pierre's first jab barely moves the air. Your corner tells you to watch his feet.",
			"Takeda takes center ring before the bell. The canvas around him is already scuffed.",
			"Aaron ducks under the top rope. Your corner stool suddenly feels very small.",
			"The champion steps into the light. Even the gamblers stop counting their money.",
		},
		closingSpeaker = "Ringside Coach",
		closingLine = "Take the wraps off slowly. Your hands are shaking because the bell finally stopped.",
	},
	world_lookism = {
		openings = {
			"The last students cut through J-High's courtyard. Logan leaves one exit open for you.",
			"At Burn Knuckles turf, Vasco steps between your squad and the kids watching from the curb.",
			"Johan studies a fight on a cracked phone. You recognize your own footwork in the replay.",
			"A Hostel backstreet empties in seconds. Eli is still there when the shutters come down.",
			"The elevator opens on the First Affiliate. Goo picks a broken umbrella from the lost and found.",
			"Big Deal's storefronts go dark one by one. Gun is waiting beneath the last lit sign.",
		},
		closingSpeaker = "Street Vendor",
		closingLine = "You can help me lift the shutter. The kids will be here for breakfast soon.",
	},
	world_unordinary = {
		openings = {
			"Wellston's bell rings. The hallway empties faster than usual when Zeke leans against the lockers.",
			"An office printer spits out a blank front page. Isen has already read the draft in your hand.",
			"Blyke's first shot lights the rooftop railing. Everyone on the ground looks up at the same time.",
			"Remi calls for the roof to clear. The metal door starts sparking before anyone reaches it.",
			"Arlo seals the rooftop stairwell. The light from his barrier reflects in every window below.",
			"The rooftop door swings open. John watches your squad's aura flare before taking a step.",
		},
		closingSpeaker = "Wellston Student",
		closingLine = "The stairwell is open. Can we walk back down together?",
	},
	world_eleceed = {
		openings = {
			"Loose change rises from the alley drain. Wooin drops his shopping bag and turns around.",
			"Subin's ice spreads across the practice floor. The buzzer is still counting down.",
			"The wind tears a training mat loose. Jisuk grins as it sails past your squad.",
			"The World Academy seats fill for a friendly spar. Sucheon asks the referee to step farther back.",
			"Jiwoo checks that the track is clear. On the starter's signal, a row of cones jumps into the air.",
			"The city loses power block by block. Kayden walks into the clearing as the lamps go out.",
		},
		closingSpeaker = "Academy Trainee",
		closingLine = "The lights are back. Someone should tell the cats they can come out now.",
	},
	world_tbate = {
		openings = {
			"Jasmine marks the Xyrus gate with chalk. A second set of marks leads your squad inside.",
			"The canopy path tightens around your boots. Tessia asks everyone to stop moving.",
			"The escort's torch goes out. Uto's shadow reaches the road before your eyes adjust.",
			"The watch at Dicathen's wall changes shifts. Black fire crawls up the empty ladder.",
			"The Victoriad crowd falls silent. Cadell leaves blackened footprints across the arena floor.",
			"The last Relictombs wall opens into a still chamber. Arthur waits on the far side.",
		},
		closingSpeaker = "Relictombs Guide",
		closingLine = "Hold that lantern steady. I want to mark the way back while the walls are still here.",
	},
	world_orv = {
		openings = {
			"The subway doors refuse to open. A new scenario flashes on the route map above them.",
			"People shelter behind Chungmuro's gates. Heewon counts the injured before she counts the fighters.",
			"Every sign points toward the throne. Three versions of Sooyoung are already taking different roads.",
			"The flood reaches the second floor. Yoosung waits with her beasts on the last dry landing.",
			"Joonghyuk turns at the ruined arch. The broken stones he steps over are warm to the touch.",
			"The Dark Castle's scenario window goes blank. Dokja closes the door behind your squad.",
		},
		closingSpeaker = "Subway Survivor",
		closingLine = "The map says the scenario is over. I still want to count everyone on the platform.",
	},
	world_sololeveling = {
		openings = {
			"The raiders find a second door inside the dungeon. Something on the other side moves the latch.",
			"The Red Gate shuts behind your squad. Baruka's footprints cross the snow ahead of you.",
			"The throne room is empty except for a red knight. He waits for your whole squad to enter.",
			"The raid radio cuts out. Cha Hae-In raises a hand for everyone to listen.",
			"The Jeju nest goes quiet. A pair of wings scrapes against the rock overhead.",
			"The gate opens onto a floor crowded with shadows. Only Jinwoo's shadow moves forward.",
		},
		closingSpeaker = "Raid Dispatcher",
		closingLine = "I have all your signals again. Leave the channel open until you're through the gate.",
	},
}

local TowerCampaignScenes = {}

function TowerCampaignScenes.matches(stage: Stage, result: Result): boolean
	return result.campaign == "tower"
		and result.worldId == stage.worldId
		and result.stageId == stage.id
		and result.stage == stage.globalOrder
		and not result.hard
end

function TowerCampaignScenes.getOpening(stage: Stage): { Panel }
	local scene = worlds[stage.worldId]
	local text = scene and scene.openings[stage.actNumber]
	if not text then
		return {}
	end
	local panels: { Panel } = { { kind = "caption", title = stage.name, text = text } }
	if stage.isWorldBoss then
		table.insert(panels, { kind = "entrance", name = stage.boss.name, title = stage.boss.title })
	end
	return panels
end

function TowerCampaignScenes.getVictory(stage: Stage, result: Result): { Panel }
	local scene = worlds[stage.worldId]
	if not scene or not stage.isWorldBoss or result.outcome ~= "victory" or not result.firstClear then
		return {}
	end
	if not TowerCampaignScenes.matches(stage, result) then
		return {}
	end
	return { { kind = "dialogue", speaker = scene.closingSpeaker, text = scene.closingLine } }
end

local function renderPanel(sheet: Frame, panel: Panel, accent: Color3): Frame
	if panel.kind == "dialogue" then
		return WebtoonPanel.dialogue(sheet, {
			name = "VictoryDialogue",
			speaker = panel.speaker,
			body = panel.text,
			accentColor = accent,
			size = UDim2.new(1, 0, 0, 132),
			layoutOrder = 1,
		}).root
	end
	if panel.kind == "entrance" then
		return WebtoonPanel.caption(sheet, {
			name = "BossEntrance",
			tag = "WORLD BOSS",
			text = `{panel.name}\n{panel.title}`,
			surface = "impact",
			textSize = 28,
			layoutOrder = 1,
		}).root
	end
	return WebtoonPanel.caption(sheet, {
		name = "OpeningCaption",
		tag = string.upper(panel.title),
		text = panel.text,
		accentColor = accent,
		textSize = 19,
		layoutOrder = 1,
	}).root
end

local function makeButton(parent: Frame, name: string, text: string, surface: WebtoonPanel.Surface): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.Size = UDim2.new(0.5, -4, 1, 0)
	button.Parent = parent
	WebtoonPanel.button(button, { surface = surface, text = text, minTouch = false })
	return button
end

function TowerCampaignScenes.play(playerGui: Instance, panels: { Panel }, accent: Color3, finishText: string)
	if #panels == 0 then
		return
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "TowerCampaignScene"
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.DisplayOrder = 20
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local input: RBXScriptConnection? = nil

	local ok, message = pcall(function()
		local shade = Instance.new("Frame")
		shade.Name = "Shade"
		shade.Size = UDim2.fromScale(1, 1)
		shade.BackgroundColor3 = Color3.fromRGB(13, 15, 24)
		shade.BackgroundTransparency = 0.18
		shade.Active = true
		shade.Parent = gui

		local sheet = Instance.new("Frame")
		sheet.Name = "Panels"
		sheet.AnchorPoint = Vector2.new(0.5, 0.5)
		sheet.Position = UDim2.fromScale(0.5, 0.5)
		sheet.Size = UDim2.new(1, -32, 0, 0)
		sheet.AutomaticSize = Enum.AutomaticSize.Y
		sheet.BackgroundTransparency = 1
		sheet.Parent = shade

		local constraint = Instance.new("UISizeConstraint")
		constraint.MaxSize = Vector2.new(560, 10000)
		constraint.Parent = sheet

		local layout = Instance.new("UIListLayout")
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Padding = UDim.new(0, 10)
		layout.Parent = sheet

		local controls = Instance.new("Frame")
		controls.Name = "Controls"
		controls.Size = UDim2.new(1, 0, 0, 44)
		controls.BackgroundTransparency = 1
		controls.LayoutOrder = 2
		controls.Parent = sheet

		local skip = makeButton(controls, "Skip", "Skip scene", "dark")
		local advance = makeButton(controls, "Advance", finishText, "system")
		advance.AnchorPoint = Vector2.new(1, 0)
		advance.Position = UDim2.fromScale(1, 0)
		advance.SelectionOrder = 1
		skip.SelectionOrder = 2

		local index = 1
		local shown = 0
		local card: Frame? = nil
		advance.Activated:Connect(function()
			if index == shown then
				index += 1
			end
		end)
		local function dismiss()
			index = #panels + 1
		end
		skip.Activated:Connect(dismiss)
		input = UserInputService.InputBegan:Connect(function(event, processed)
			if not processed and (event.KeyCode == Enum.KeyCode.Escape or event.KeyCode == Enum.KeyCode.ButtonB) then
				dismiss()
			end
		end)

		gui.Parent = playerGui
		if UserInputService.GamepadEnabled then
			GuiService.SelectedObject = advance
		end
		WebtoonPanel.reveal(sheet)
		local deadline = os.clock() + SCENE_TIMEOUT
		while index <= #panels and gui.Parent and os.clock() < deadline do
			if index ~= shown then
				if card then
					card:Destroy()
				end
				card = renderPanel(sheet, panels[index], accent)
				advance.Text = if index == #panels then finishText else "Next panel"
				shown = index
			end
			task.wait()
		end
	end)
	if input then
		input:Disconnect()
	end
	gui:Destroy()
	if not ok then
		warn(`[TowerCampaignScenes] Scene unavailable: {message}`)
	end
end

return TowerCampaignScenes
