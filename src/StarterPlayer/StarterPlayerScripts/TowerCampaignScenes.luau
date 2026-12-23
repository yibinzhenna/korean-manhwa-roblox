--!strict

-- Client presentation for Manhwa Worlds. Only StorylineResult can confirm a clear.
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local audioLoaded, AudioConfig = pcall(function()
	return require(ReplicatedStorage.AudioConfig)
end)
local CharacterDialogue = require(ReplicatedStorage.Shared.CharacterDialogue)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local StorylineRemotes = require(ReplicatedStorage.Shared.StorylineRemotes)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

local WT = UITheme.Webtoon

type Stage = TowerCampaignConfig.Stage
type Result = StorylineRemotes.Result
type SignMark = { position: Vector2, size: Vector2, rotation: number }
type Splash = { motif: string, line: string, marks: { SignMark } }
type Panel =
	{ kind: "caption", title: string, text: string }
	| { kind: "entrance", name: string, title: string, splash: Splash }
	| { kind: "dialogue", speaker: string, text: string }

type WorldScenes = {
	openings: { string },
	splash: Splash,
	beforeBoss: string,
	bossReply: string,
	closingSpeaker: string,
	closingLine: string,
}

local SCENE_TIMEOUT = 24

-- Compact, static spot illustrations in a 192 × 88 inset. Keep the marks away from the text.
local function mark(x: number, y: number, width: number, height: number, rotation: number?): SignMark
	return { position = Vector2.new(x, y), size = Vector2.new(width, height), rotation = rotation or 0 }
end

local worlds: { [string]: WorldScenes } = {
	world_boxer = {
		openings = {
			"Rain drums on the roof. The rookie waits under the ring lights.",
			"The qualifier crowd presses against the ropes. Ryu keeps his eyes on your lead hand.",
			"Jean-Pierre's first jab barely moves the air. Your corner tells you to watch his feet.",
			"Takeda takes center ring before the bell. The canvas around him is already scuffed.",
			"Aaron ducks under the top rope. Your corner stool suddenly feels very small.",
			"The champion steps into the light. Even the gamblers stop counting their money.",
		},
		splash = {
			motif = "RingRopes",
			line = "The bell rings before Yu raises his gloves.",
			marks = {
				mark(96, 30, 132, 3, -5),
				mark(96, 44, 132, 3, -5),
				mark(96, 58, 132, 3, -5),
				mark(32, 49, 8, 52),
				mark(160, 39, 8, 52),
			},
		},
		beforeBoss = "Let him spend the first rush. Step in when he has to breathe.",
		bossReply = "The bell is for both of us. Show me what you heard.",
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
			"Big Deal's storefronts go dark one by one. Gun is waiting beneath the last lit sign."
				.. "\n\nCrew Tag-In: Clear Gun's escorts before he falls.",
		},
		splash = {
			motif = "StorefrontSign",
			line = "One shop keeps its sign lit for Gun.",
			marks = {
				mark(96, 28, 110, 22),
				mark(49, 58, 4, 37),
				mark(143, 58, 4, 37),
				mark(96, 49, 84, 3),
				mark(96, 59, 84, 3),
				mark(96, 69, 84, 3),
			},
		},
		beforeBoss = "I told the kids they could come back in the morning. Keep the crew away from these doors.",
		bossReply = "My crew is watching. They won't walk off just because I go down.",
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
			"The rooftop door swings open. John watches your squad's aura flare before taking a step."
				.. "\n\nStun John during his windup to weaken Amped Quartet.",
		},
		splash = {
			motif = "RooftopDoor",
			line = "A second aura rises in the glass.",
			marks = {
				mark(96, 15, 57, 4),
				mark(69, 46, 4, 63),
				mark(123, 46, 4, 63),
				mark(96, 76, 57, 4),
				mark(86, 38, 23, 4, -54),
				mark(102, 48, 32, 4, -54),
				mark(114, 58, 7, 3),
			},
		},
		beforeBoss = "I cleared the stairs. If his aura spikes, keep your formation.",
		bossReply = "They always run when the balance changes. Are you going to stay?",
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
			"The city loses power block by block. Kayden walks into the clearing as the lamps go out."
				.. "\n\nLightning Step: A fast ally can act ahead of Kayden in rounds 1 and 3.",
		},
		splash = {
			motif = "LightningStrike",
			line = "For an instant, every window is white.",
			marks = {
				mark(100, 29, 41, 8, -55),
				mark(95, 45, 27, 7),
				mark(96, 58, 38, 6, -53),
				mark(62, 25, 18, 3, 32),
				mark(132, 56, 20, 3, 32),
				mark(63, 65, 13, 3, -34),
			},
		},
		beforeBoss = "The evacuation is done. You can open up without anyone in the way.",
		bossReply = "Good. Pick your footing while you can still see the floor.",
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
		splash = {
			motif = "RelictombsSeal",
			line = "The chamber rearranges around Arthur.",
			marks = {
				mark(82, 29, 40, 3, -45),
				mark(110, 29, 40, 3, 45),
				mark(82, 57, 40, 3, 45),
				mark(110, 57, 40, 3, -45),
				mark(96, 43, 15, 15, 45),
				mark(47, 43, 9, 9, 45),
				mark(145, 43, 9, 9, 45),
			},
		},
		beforeBoss = "The way back was here a moment ago. Keep your eyes on the lantern.",
		bossReply = "Stay close to your squad. These walls have learned to separate people.",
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
		splash = {
			motif = "ScenarioWindow",
			line = "The window leaves one line for your answer.",
			marks = {
				mark(96, 17, 126, 3),
				mark(34, 43, 3, 52),
				mark(158, 43, 3, 52),
				mark(96, 69, 126, 3),
				mark(96, 29, 122, 2),
				mark(60, 44, 28, 3),
				mark(92, 57, 92, 3),
			},
		},
		beforeBoss = "The last scenario has no map. It just lists the names of people still inside.",
		bossReply = "Then give it an ending that gets every one of them out.",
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
		splash = {
			motif = "ShadowGate",
			line = "Every shadow turns before Jinwoo does.",
			marks = {
				mark(96, 14, 48, 4),
				mark(72, 43, 4, 61),
				mark(120, 43, 4, 61),
				mark(96, 48, 16, 58),
				mark(57, 57, 5, 34, -23),
				mark(135, 57, 5, 34, 23),
				mark(96, 76, 114, 3),
			},
		},
		beforeBoss = "I've lost the corridor cameras. I can still hear two waves of footsteps.",
		bossReply = "Stay behind your front line. The shadows won't wait for you to recover.",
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
	if not scene then
		return {}
	end
	local text = scene.openings[stage.actNumber]
	if not text then
		return {}
	end
	local panels: { Panel } = { { kind = "caption", title = stage.name, text = text } }
	if stage.id == "world_boxer_1" then
		table.insert(panels, {
			kind = "dialogue",
			speaker = scene.closingSpeaker,
			text = "Watch for Body Hook. A stun during the windup weakens the punch. Keep Warren in the lineup for Heart Strike.",
		})
	elseif stage.id == "world_lookism_1" then
		table.insert(panels, {
			kind = "caption",
			title = "Crew Tag-In",
			text = "When the boss falls, surviving escorts deal 15% more damage in the next round."
				.. " Clear escorts first or shield your squad for that round.",
		})
	elseif stage.id == "world_unordinary_1" then
		table.insert(panels, {
			kind = "caption",
			title = "Ability Surge",
			text = "If Zeke survives the hit that first drops him to 75% health or less, he gains up to 25 Energy."
				.. " Land a stun during his windup to weaken the strike.",
		})
	elseif stage.id == "world_eleceed_1" then
		table.insert(panels, {
			kind = "caption",
			title = "Lightning Step",
			text = "Wooin gets +20 Speed when turn order is set in rounds 1 and 3."
				.. " A fast ally can still act ahead of him. A durable frontline helps absorb early basic attacks.",
		})
	elseif stage.id == "world_tbate_1" then
		table.insert(panels, {
			kind = "caption",
			title = "Aether Lattice",
			text = "In rounds 2 and 4, the first direct hit on the boss deals 15% less damage."
				.. " The lattice resets at the start of each of those rounds.",
		})
	elseif stage.id == "world_orv_1" then
		table.insert(panels, {
			kind = "caption",
			title = "Scenario Directive",
			text = "In round 1, the boss aims basic attacks at the ally with the lowest current HP."
				.. " Keep your weakest hero shielded or healed.",
		})
	elseif stage.id == "world_sololeveling_1" then
		table.insert(panels, {
			kind = "caption",
			title = "Shadow Wave",
			text = "In Act 6, Jinwoo's living escorts deal 10% more direct attack damage in rounds 3 and 6 while Jinwoo stands."
				.. " Clear the escorts early or protect your front line.",
		})
	elseif stage.isWorldBoss and stage.actNumber == TowerCampaignConfig.ACTS_PER_WORLD then
		table.insert(panels, { kind = "dialogue", speaker = scene.closingSpeaker, text = scene.beforeBoss })
		table.insert(panels, { kind = "dialogue", speaker = stage.boss.name, text = scene.bossReply })
		table.insert(panels, {
			kind = "entrance",
			name = stage.boss.name,
			title = stage.boss.title,
			splash = scene.splash,
		})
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

local function splashText(
	parent: Frame,
	name: string,
	text: string,
	font: Font,
	size: number,
	color: Color3,
	order: number
): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.LayoutOrder = order
	label.Size = UDim2.new(1, 0, 0, 0)
	label.AutomaticSize = Enum.AutomaticSize.Y
	label.BackgroundTransparency = 1
	label.FontFace = font
	label.TextSize = size
	label.TextColor3 = color
	label.TextWrapped = true
	label.Text = text
	label.Parent = parent
	return label
end

local function renderEntrance(
	sheet: Frame,
	panel: { kind: "entrance", name: string, title: string, splash: Splash },
	accent: Color3
): Frame
	local root = WebtoonPanel.frame(sheet, {
		name = "BossEntrance",
		surface = "dark" :: WebtoonPanel.Surface,
		borderColor = accent,
		size = UDim2.fromScale(1, 0),
		automaticSize = Enum.AutomaticSize.Y,
		layoutOrder = 1,
		padding = 10,
	})
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 4)
	layout.Parent = root

	local ink = WT.Colors.Page
	local highlight = accent:Lerp(WT.Colors.TextLight, 0.34)
	local art = Instance.new("Frame")
	art.Name = panel.splash.motif
	art.LayoutOrder = 1
	art.Size = UDim2.new(1, 0, 0, 88)
	art.BackgroundColor3 = ink:Lerp(accent, 0.27)
	art.BorderSizePixel = 0
	art.ClipsDescendants = true
	art.Parent = root

	local sign = Instance.new("Frame")
	sign.Name = "Illustration"
	sign.AnchorPoint = Vector2.new(0.5, 0)
	sign.Position = UDim2.fromScale(0.5, 0)
	sign.Size = UDim2.fromOffset(192, 88)
	sign.BackgroundTransparency = 1
	sign.Parent = art
	for _, shape in panel.splash.marks do
		local stroke = Instance.new("Frame")
		stroke.AnchorPoint = Vector2.new(0.5, 0.5)
		stroke.Position = UDim2.fromOffset(shape.position.X, shape.position.Y)
		stroke.Size = UDim2.fromOffset(shape.size.X, shape.size.Y)
		stroke.Rotation = shape.rotation
		stroke.BackgroundColor3 = highlight
		stroke.BorderSizePixel = 0
		stroke.Parent = sign
	end

	splashText(root, "Act", "ACT 6 · WORLD BOSS", WT.Faces.Caption, WT.TextSize.Tag, highlight, 2)
	splashText(root, "BossName", panel.name, WT.Faces.Heading, WT.TextSize.Impact, WT.Colors.TextLight, 3)
	splashText(root, "BossTitle", panel.title, WT.Faces.Caption, WT.TextSize.Dialogue, WT.Colors.TextLight, 4)
	splashText(
		root,
		"SceneLine",
		panel.splash.line,
		WT.Faces.Dialogue,
		WT.TextSize.Dialogue,
		WT.Colors.TextLightMuted,
		5
	)
	return root
end

local function renderPanel(sheet: Frame, panel: Panel, accent: Color3): Frame
	if panel.kind == "dialogue" then
		local image = HeroSpriteAssets.GetExactSprite(panel.speaker)
		local root = Instance.new("Frame")
		root.Name = "StoryDialogue"
		root.BackgroundTransparency = 1
		root.Size = UDim2.new(1, 0, 0, if image then 214 else 122)
		root.LayoutOrder = 1
		root.Parent = sheet
		if image then
			local portrait = Instance.new("ImageLabel")
			portrait.Name = "SpeakerPortrait"
			portrait.Size = UDim2.fromOffset(130, 130)
			portrait.Image = image
			portrait.BackgroundTransparency = 1
			portrait.ScaleType = Enum.ScaleType.Fit
			portrait.ResampleMode = Enum.ResamplerMode.Pixelated
			portrait.Parent = root
		end

		local box = Instance.new("Frame")
		box.Name = "Panel"
		box.AnchorPoint = Vector2.new(0, 1)
		box.Position = UDim2.fromScale(0, 1)
		box.Size = UDim2.new(1, 0, 0, 122)
		box.ZIndex = 2
		CharacterDialogue.style(box)
		box.Parent = root

		local speaker = splashText(box, "Speaker", panel.speaker, WT.Faces.Heading, 20, WT.Colors.TextLight, 1)
		speaker.Position = UDim2.fromOffset(16, 8)
		speaker.Size = UDim2.new(1, -32, 0, 26)
		speaker.TextXAlignment = Enum.TextXAlignment.Left
		local body = splashText(box, "Body", panel.text, WT.Faces.Dialogue, 16, WT.Colors.TextLight, 2)
		body.Position = UDim2.fromOffset(16, 39)
		body.Size = UDim2.new(1, -32, 1, -51)
		body.TextXAlignment = Enum.TextXAlignment.Left
		body.TextYAlignment = Enum.TextYAlignment.Top
		return root
	end
	if panel.kind == "entrance" then
		return renderEntrance(sheet, panel, accent)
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
				local panel = panels[index]
				card = renderPanel(sheet, panel, accent)
				if audioLoaded and type(AudioConfig) == "table" then
					advance:SetAttribute(AudioConfig.BUTTON_CUE_ATTRIBUTE, if index < #panels then "none" else nil)
					pcall(
						AudioConfig.cue,
						if panel.kind == "entrance" then "campaign_comic_impact" else "campaign_panel_flip"
					)
				end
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
