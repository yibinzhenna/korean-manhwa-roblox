--!strict

-- 節慶 Live festival: the client side. Copies the server's live festival (a ReplicatedStorage attribute set
-- by Festival.server.luau) into this client's FestivalConfig, so the Tower, Duels and Boss Rush panels show
-- the festival and amounts the server pays. Display only: the server scales every grant itself.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local FestivalConfig = require(ReplicatedStorage.Shared.FestivalConfig)

local function apply()
	FestivalConfig.setLive(FestivalConfig.decodeLive(ReplicatedStorage:GetAttribute(FestivalConfig.LIVE_ATTRIBUTE)))
end

ReplicatedStorage:GetAttributeChangedSignal(FestivalConfig.LIVE_ATTRIBUTE):Connect(apply)
apply()
