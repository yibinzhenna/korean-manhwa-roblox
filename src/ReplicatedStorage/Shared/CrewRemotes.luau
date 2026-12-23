--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CrewRemotes = {
	PANEL_NAME = "Crews",
	ACTION = "CrewAction",
}

-- Sync(), Create(wordA, wordB, generation), Join(code, generation), Leave(generation)
function CrewRemotes.create(handler: (Player, ...any) -> ...any): RemoteFunction
	local remote = Instance.new("RemoteFunction")
	remote.Name = CrewRemotes.ACTION
	remote.OnServerInvoke = handler
	remote.Parent = ReplicatedStorage.Remotes
	return remote
end

function CrewRemotes.getRemote(): RemoteFunction?
	local folder = ReplicatedStorage:WaitForChild("Remotes", 2)
	local remote = if folder then folder:WaitForChild(CrewRemotes.ACTION, 2) else nil
	return if remote and remote:IsA("RemoteFunction") then remote else nil
end

return table.freeze(CrewRemotes)
