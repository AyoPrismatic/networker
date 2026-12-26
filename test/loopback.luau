--!strict
--!optimize 2

-- REngine loopback harness for place.project.json. Require both completion markers.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TAG = "NetworkerLoopback"

return {
	Server = function()
		local Networker = require(ReplicatedStorage.Packages.networker)
		local server: Networker.Server
		local service = {}

		function service:echo(player: Player, value: number)
			assert(player.Parent == Players and value == 41, "wrong fetch caller or argument")
			server:set(player, "score", value + 1)
			return player.UserId, value
		end

		function service:confirm(player: Player, score: number)
			assert(player.Parent == Players and score == 42, "wrong event caller or score")
			print("Networker server confirmed")
		end

		server = Networker.server.new(TAG, service, { service.echo, service.confirm })
	end,
	Client = function()
		local Networker = require(ReplicatedStorage.Packages.networker)
		local state = { score = 0 }
		local client = Networker.client.new(TAG, state)
		local changed = client:getServerChangedSignal("score")
		local observed = 0
		changed:Connect(function(score)
			assert(type(score) == "number" and state.score == score, "signal did not match client state")
			observed = score
		end)
		local id, value = client:fetch("echo", 41)
		assert(id == Players.LocalPlayer.UserId and value == 41, "wrong fetch results")
		for _ = 1, 60 do
			if observed == 42 then
				break
			end
			task.wait()
		end
		assert(observed == 42, "server update did not reach the client")
		client:fire("confirm", observed)
		client:destroy()
		assert(#changed:GetConnections() == 0, "changed signal still connected after destroy")
		print("Networker client confirmed")
	end,
}
