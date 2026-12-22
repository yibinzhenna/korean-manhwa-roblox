--!strict

local CharacterDialogue = {}

-- A dark rounded card in front of the speaker's artwork.
function CharacterDialogue.style(card: GuiObject)
	card.BackgroundColor3 = Color3.fromRGB(9, 12, 20)
	card.BackgroundTransparency = 0.06
	card.BorderSizePixel = 0
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 20)
	corner.Parent = card
end

return CharacterDialogue
