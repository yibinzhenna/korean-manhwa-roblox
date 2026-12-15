--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StoryEconomyNet = {
	FOLDER_NAME = "StoryEconomyRemotes",
	ClearEpisode = "ClearEpisode", -- Compatibility only; the server ignores requests.
	UpgradeGear = "UpgradeGear",
	BuyShopItem = "BuyShopItem",
	StoryEconomySync = "StoryEconomySync",
	StoryEconomyNotice = "StoryEconomyNotice",
}

StoryEconomyNet.RemoteNames = {
	StoryEconomyNet.ClearEpisode,
	StoryEconomyNet.UpgradeGear,
	StoryEconomyNet.BuyShopItem,
	StoryEconomyNet.StoryEconomySync,
	StoryEconomyNet.StoryEconomyNotice,
}

export type Notice = {
	kind: string, -- "victory" | "defeat" | "success" | "error"
	title: string,
	text: string,
}

export type Snapshot = {
	coins: number,
	gems: number,
	spiritStonesPurchased: number,
	refinementScrolls: number,
	-- The UTC day (Economy.dayId) the player last bought a Daily Deal; 0 = never.
	shopDealDay: number,
	clearedEpisodes: { [string]: number },
	clearedActs: { [string]: boolean },
	gearLevels: { [string]: { [string]: number } },
	powerRating: number,
}

function StoryEconomyNet.getRemote(remoteName: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(StoryEconomyNet.FOLDER_NAME)
	return folder:WaitForChild(remoteName) :: RemoteEvent
end

return StoryEconomyNet
