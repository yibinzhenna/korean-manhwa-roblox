--!strict

-- Remote names and payload types for 論劍 Duels.
-- Client -> server: DuelAction:FireServer(action, slot?). The slot only names one of the rivals the server
-- offered; the rival's team, the points and the Gems are the server's.
-- Server -> client: DuelSync:FireClient(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

export type Rival = {
	name: string,
	power: number,
	-- 1 weaker, 2 even, 3 stronger (DuelConfig.tier).
	tier: number,
	beaten: boolean,
}

-- 戰書 One line of the challenge log as the board shows it.
export type LogLine = {
	name: string,
	-- True when the challenger won.
	won: boolean,
	at: number,
	-- 雪恥 True when the player can duel this challenger back.
	canAvenge: boolean,
}

export type Snapshot = {
	unlocked: boolean,
	attemptsLeft: number,
	points: number,
	-- 段位 The rank the week's points have reached (DuelConfig.RANKS index).
	rank: number,
	power: number,
	rivals: { Rival },
	-- os.time() values; 0 when there is nothing to wait for.
	cooldownEndsAt: number,
	rerollEndsAt: number,
	resetsAt: number,
	fighting: boolean,
	-- 戰書 The newest challenges to this player's saved team (at most DuelConfig.LOG_SHOWN), newest first.
	log: { LogLine },
	-- 守擂 Held challenges that can be claimed now, each for DuelConfig.HOLD_GEMS.
	holds: number,
	-- 心魔 True when the Inner Demon can still be beaten today.
	demonReady: boolean,
}

export type Notice = {
	ok: boolean,
	message: string,
}

local DuelRemotes = {
	FOLDER_NAME = "DuelRemotes",
	ACTION = "DuelAction",
	SYNC = "DuelSync",
	PANEL_NAME = "Duels",

	Actions = {
		Refresh = "refresh",
		Reroll = "reroll",
		Attempt = "attempt", -- (slot: number)
		-- 雪恥 Duel back the challenger on line 1..LOG_SHOWN of the challenge log; `at` is that line's time as
		-- the board showed it, so a log that moved since is not fought by mistake.
		Avenge = "avenge", -- (line: number, at: number)
		-- 守擂 Claim the Gems for the challenges the saved team held. No arguments: the server counts them.
		ClaimHolds = "claimHolds",
		-- 心魔 Fight the player's own team, once a day. No arguments.
		Demon = "demon",
	},
}

function DuelRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(DuelRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return DuelRemotes
