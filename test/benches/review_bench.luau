--!nocheck
-- A/B bench: upstream 0.3.1 (test/upstream) vs src, medians. From the repo root after
-- `wally install`: `lune run test/benches/review_bench [case filter]`; BASE=<dir> compares
-- against another copy of src. Remotes are stubs that do nothing, so this times only the
-- wrapper. Real FireClient/FireServer cost comes on top.

local process = require("@lune/process")
local H = require("../harness")
H.env.server, H.env.client = true, true
H.localPlayer = H.player("Me")
for i = 1, 39 do
	H.player(`P{i}`)
end
local players = H.services.Players:GetPlayers()
function H.methods:FireClient() end
function H.methods:FireAllClients() end
function H.methods:FireServer() end

local function load(dir, name)
	local packages = H.tree("Packages", name, H.services.ReplicatedStorage)
	return H.require(H.tree(dir, "networker", packages))
end
local base = load(process.env.BASE or "test/upstream", "base")
local now = load("src", "now")

local N = 20000
local tag = 0
local function pair(Networker, clientModule)
	tag += 1
	local server = Networker.server.new(`t{tag}`, {}, {})
	return { server = server, client = Networker.client.new(`t{tag}`, clientModule or {}) }
end
local function object(methods, keys)
	return function()
		local module, list = {}, {}
		for i = 1, keys do
			local function fn()
				return i -- an upvalue, or Luau would share one closure
			end
			module[`key{i}`] = fn
			if i <= methods then
				list[i] = fn
			end
		end
		return { module = module, list = list }
	end
end
local function register(count)
	return function(Networker, state)
		for _ = 1, count do
			local server = setmetatable({ _accessLookup = {} }, Networker.server)
			server:addClientAccess(state.module, state.list)
		end
	end
end

H.bench(base, now, {
	{
		"client receives a call",
		function(Networker)
			local state = pair(Networker, { ping = function() end })
			state.fn = state.server.event.OnClientEvent.list[1].fn
			return state
		end,
		function(_, state)
			for i = 1, N do
				state.fn("ping", i)
			end
		end,
	},
	{
		"client receives a set",
		function(Networker)
			local state = pair(Networker)
			state.client:getServerChangedSignal("x")
			state.fn = state.server.event.OnClientEvent.list[1].fn
			return state
		end,
		function(_, state)
			for i = 1, N do
				state.fn("__set", "x", i)
			end
		end,
	},
	{
		"client fires",
		pair,
		function(_, state)
			for i = 1, N do
				state.client:fire("ping", i)
			end
		end,
	},
	{
		"server set, one player",
		pair,
		function(_, state)
			for i = 1, N do
				state.server:set(players[1], "x", i)
			end
		end,
	},
	{
		"server fireAllExcept 1 of 40",
		pair,
		function(_, state)
			for i = 1, N / 20 do
				state.server:fireAllExcept(players[1], "ping", i)
			end
		end,
	},
	{
		"server fireAllExcept 20 of 40",
		function(Networker)
			local state = pair(Networker)
			state.list = table.move(players, 1, 20, 1, {})
			return state
		end,
		function(_, state)
			for i = 1, N / 20 do
				state.server:fireAllExcept(state.list, "ping", i)
			end
		end,
	},
	{
		"server fireRecipients 40",
		function(Networker)
			local state = pair(Networker)
			for _, player in players do
				state.server:addRecipient(player)
			end
			return state
		end,
		function(_, state)
			for i = 1, N / 20 do
				state.server:fireRecipients("ping", i)
			end
		end,
	},
	{ "register 0 of 15 methods", object(0, 15), register(2000) },
	{ "register 1 of 15 methods", object(1, 15), register(2000) },
	{ "register 5 of 15 methods", object(5, 15), register(1000) },
	{ "register 50 of 200 methods", object(50, 200), register(100) },
}, 21)
