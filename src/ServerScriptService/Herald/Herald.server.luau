--!strict

-- 江湖傳聞 Jianghu Herald (server). Turns HeraldHook calls into news lines for every client in this server
-- and, in a published place, relays them to every other server over MessagingService.
-- All news comes from server systems; there is no client -> server remote and nothing is saved.

local MessagingService = game:GetService("MessagingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HeraldConfig = require(ReplicatedStorage.Shared.HeraldConfig)
local HeraldHook = require(script.Parent.HeraldHook)

local folder = ReplicatedStorage:FindFirstChild(HeraldConfig.FOLDER_NAME)
if not folder then
	local created = Instance.new("Folder")
	created.Name = HeraldConfig.FOLDER_NAME
	created.Parent = ReplicatedStorage
	folder = created
end
assert(folder, "HeraldRemotes folder missing")
local newsRemote = Instance.new("RemoteEvent")
newsRemote.Name = HeraldConfig.REMOTE
newsRemote.Parent = folder

-- Studio and unpublished places have no JobId and no MessagingService.
local jobId = game.JobId
local lastPublish = -math.huge
local warned = false

local function warnOnce(message: string)
	if not warned then
		warned = true
		warn(`[Herald] {message}`)
	end
end

local function publish(news: HeraldConfig.News)
	local now = os.clock()
	if jobId == "" or now - lastPublish < HeraldConfig.PUBLISH_GAP then
		return
	end
	lastPublish = now
	local ok, err = pcall(function()
		MessagingService:PublishAsync(
			HeraldConfig.TOPIC,
			{ job = jobId, kind = news.kind, name = news.name, detail = news.detail }
		)
	end)
	if not ok then
		warnOnce(`could not send news to other servers: {err}`)
	end
end

HeraldHook.bind(function(player: Player, kind: string, detail: string | number)
	local news = HeraldConfig.sanitize({ kind = kind, name = player.DisplayName, detail = detail })
	if not news then
		return
	end
	newsRemote:FireAllClients(news)
	publish(news)
end)

if jobId ~= "" then
	task.spawn(function()
		local ok, err = pcall(function()
			MessagingService:SubscribeAsync(HeraldConfig.TOPIC, function(message: any)
				local data = message.Data
				if type(data) ~= "table" or data.job == jobId then
					return
				end
				local news = HeraldConfig.sanitize(data)
				if news then
					newsRemote:FireAllClients(news)
				end
			end)
		end)
		if not ok then
			warnOnce(`could not listen for news from other servers: {err}`)
		end
	end)
end
