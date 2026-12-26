--!strict
--!optimize 2

-- A/B bench: upstream 0.3.1 (test/upstream) vs src, medians. From the repo root after
-- `wally install`: `lune run test/benches/review_bench [case filter]`; BASE=<dir> compares
-- against another copy of src. Remotes are stubs that do nothing, so this times only the
-- wrapper. Real FireClient/FireServer cost comes on top.
-- COMPARE_CODEGEN=1 compares src against itself with Lune codegen off/on for loaded
-- modules. Use the "register" filter to isolate addClientAccess from remote calls.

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

local function load(dir: string, name: string)
	local packages = H.tree("Packages", name, H.services.ReplicatedStorage)
	return H.require(H.tree(dir, "networker", packages))
end
local compareCodegen = process.env.COMPARE_CODEGEN == "1"
local base = load(if compareCodegen then "src" else process.env.BASE or "test/upstream", "base")
H.options.codegenEnabled = compareCodegen
local now = load("src", "now")

local N = 20000
local tag = 0
type Pair = { server: any, client: any, fn: ((...any) -> ())?, list: { any }? }
local function pair(Networker: any, clientModule: {}?): Pair
	tag += 1
	local server = Networker.server.new(`t{tag}`, {}, {})
	return { server = server, client = Networker.client.new(`t{tag}`, clientModule or {}) }
end
local function object(methods: number, keys: number)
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
local function register(count: number)
	return function(Networker: any, state: { module: {}, list: { () -> number } })
		for _ = 1, count do
			local server = setmetatable({ _accessLookup = {} }, Networker.server)
			server:addClientAccess(state.module, state.list)
		end
	end
end

H.bench(base, now, {
	{
		name = "client receives a call",
		setup = function(Networker)
			local state = pair(Networker, { ping = function() end })
			state.fn = state.server.event.OnClientEvent.list[1].fn
			return state
		end,
		run = function(_, state)
			for i = 1, N do
				state.fn("ping", i)
			end
		end,
	},
	{
		name = "client receives a set",
		setup = function(Networker)
			local state = pair(Networker)
			state.client:getServerChangedSignal("x")
			state.fn = state.server.event.OnClientEvent.list[1].fn
			return state
		end,
		run = function(_, state)
			for i = 1, N do
				state.fn("__set", "x", i)
			end
		end,
	},
	{
		name = "client fires",
		setup = pair,
		run = function(_, state)
			for i = 1, N do
				state.client:fire("ping", i)
			end
		end,
	},
	{
		name = "server set, one player",
		setup = pair,
		run = function(_, state)
			for i = 1, N do
				state.server:set(players[1], "x", i)
			end
		end,
	},
	{
		name = "server fireAllExcept 1 of 40",
		setup = pair,
		run = function(_, state)
			for i = 1, N / 20 do
				state.server:fireAllExcept(players[1], "ping", i)
			end
		end,
	},
	{
		name = "server fireAllExcept 20 of 40",
		setup = function(Networker)
			local state = pair(Networker)
			state.list = table.move(players, 1, 20, 1, {})
			return state
		end,
		run = function(_, state)
			for i = 1, N / 20 do
				state.server:fireAllExcept(state.list, "ping", i)
			end
		end,
	},
	{
		name = "server fireRecipients 40",
		setup = function(Networker)
			local state = pair(Networker)
			for _, player in players do
				state.server:addRecipient(player)
			end
			return state
		end,
		run = function(_, state)
			for i = 1, N / 20 do
				state.server:fireRecipients("ping", i)
			end
		end,
	},
	{ name = "register 0 of 15 methods", setup = object(0, 15), run = register(2000) },
	{ name = "register 1 of 15 methods", setup = object(1, 15), run = register(2000) },
	{ name = "register 5 of 15 methods", setup = object(5, 15), run = register(1000) },
	{ name = "register 50 of 200 methods", setup = object(50, 200), run = register(100) },
}, 21)
