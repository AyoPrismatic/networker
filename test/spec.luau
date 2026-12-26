--!strict
--!optimize 2

-- Networker spec. Run from the repo root after `wally install`: `lune run test/spec`
-- (optional arg: id filter). Server and client run in one process on fake remotes; there is
-- no upstream test suite. Results by id go to test/tests.json.

local fs = require("@lune/fs")
local H = require("./harness")
local test, eq, deepEq, throws = H.test, H.eq, H.deepEq, H.throws
local task, S = H.task, H.scheduler

H.env.server, H.env.client = true, true
local serverSource = fs.readFile("src/NetworkerServer.luau")
local packages = H.tree("Packages", "Packages", H.services.ReplicatedStorage)
local networker = H.tree("src", "networker", packages)
local Networker = H.require(networker)
local remotes = networker:WaitForChild("_remotes")

local me = H.player("Me")
local other = H.player("Other")
local third = H.player("Third")
H.localPlayer = me

local tag = 0
local function newTag()
	tag += 1
	return `tag{tag}`
end
-- A connected pair. serverModule's functions in `access` (list of names) are callable.
local function pair(serverModule: { [string]: any }?, access: { string }?, clientModule: {}?)
	serverModule = serverModule or {}
	local name = newTag()
	local methods = {}
	for _, key in access or {} do
		table.insert(methods, serverModule[key])
	end
	local server = Networker.server.new(name, serverModule, methods)
	local client = Networker.client.new(name, clientModule or {})
	table.clear(H.remoteLog)
	return server, client
end
local function firedTo()
	local out = {}
	for _, entry in H.remoteLog do
		table.insert(out, if entry.player then entry.player.Name else "*")
	end
	return out
end

-- Construction ----------------------------------------------------------------

test("module/surface", function()
	deepEq(
		{ type(Networker.server.new), type(Networker.client.new), type(Networker.server), type(Networker.client) },
		{ "function", "function", "table", "table" }
	)
end)

test("new/server-only-and-client-only", function()
	H.env.server = false
	throws(function()
		Networker.server.new(newTag())
	end, "NetworkerServer can only be created on the server")
	H.env.server = true
	H.env.client = false
	throws(function()
		Networker.client.new(newTag(), {})
	end, "NetworkerClient can only be created on the client")
	H.env.client = true
end)

test("new/remote-layout", function()
	local name = newTag()
	local server = Networker.server.new(name)
	local folder = remotes:FindFirstChild(name)
	eq(server.remotes, folder)
	eq(folder.ClassName, "Folder")
	eq(folder.RemoteEvent, server.event)
	eq(folder.RemoteFunction, server.func)
	eq(server.networkTag, name)
	eq(networker:FindFirstChild("_remotes"), remotes)
end)

test("new/duplicate-tag-errors", function()
	local name = newTag()
	Networker.server.new(name)
	throws(function()
		Networker.server.new(name)
	end, "NetworkerServer with the same name already exists")
end)

test("new/access-needs-module", function()
	throws(function()
		Networker.server.new(newTag(), nil, {})
	end, "Module must be provided if clientAccess is specified")
end)

test("new/client-waits-for-server", function()
	local name, client: { networkTag: string }? = newTag(), nil
	task.spawn(function()
		client = Networker.client.new(name, {})
	end)
	eq(client, nil)
	Networker.server.new(name)
	task.wait(0.1)
	assert(client, "client did not resume when remotes were published")
	eq(client.networkTag, name)
end)

test("new/instance-tag", function()
	local part = H.instance("Folder", "Part")
	local client: { networkTag: string }?
	task.spawn(function()
		client = Networker.client.new(part, {}) -- waits for the attribute
	end)
	eq(client, nil)
	local server = Networker.server.new(part)
	task.wait(0.1)
	local id = part:GetAttribute("__networkTag")
	eq(#id, 13)
	eq(server.networkTag, id)
	eq(server.instance, part)
	assert(client, "client did not resume when the instance tag was set")
	eq(client.networkTag, id)
	throws(function()
		Networker.server.new(part)
	end, "already has a networkTag attribute")
	eq(Networker.client.new(part, {}).networkTag, id)
	part:Destroy()
	eq(remotes:FindFirstChild(id), nil)
	eq(server.instance, nil)
end)

test("new/not-running", function()
	H.env.running = false
	local client = Networker.client.new("nothing", {})
	client:fire("x")
	eq(client:fetch("x"), nil)
	client:destroy()
	H.env.running = true
end)

-- Client to server -------------------------------------------------------------

test("client/fire-and-fetch", function()
	local module = { calls = {} }
	function module:add(player, a: number, b: number)
		table.insert(self.calls, { player, a, b })
		return a + b, "two", nil, 4
	end
	local _, client = pair(module, { "add" })
	eq(select("#", client:fire("add", 1, 2)), 0)
	eq(#module.calls, 1)
	eq(module.calls[1][1], me)
	deepEq({ module.calls[1][2], module.calls[1][3] }, { 1, 2 })
	local result = table.pack(client:fetch("add", 3, 4))
	eq(result.n, 4)
	deepEq({ result[1], result[2], result[4] }, { 7, "two", 4 })
end)

test("client/nil-arguments-keep-their-place", function()
	local module = {}
	function module:count(_, ...)
		return select("#", ...), (select(2, ...))
	end
	local _, client = pair(module, { "count" })
	local n, second = client:fetch("count", nil, 2, nil)
	eq(n, 3)
	eq(second, 2)
end)

test("client/restricted-methods", function()
	local called = false
	local module = {}
	function module:allowed() end
	function module:secret()
		called = true
	end
	local _, client = pair(module, { "allowed" })
	client:fire("secret")
	eq(client:fetch("secret"), nil)
	client:fire("_accessLookup")
	client:fire("missing")
	eq(called, false)
	eq(#S.warnings, 4)
	eq(string.find(S.warnings[1], "secret does not exist or is restricted for", 1, true), 1)
end)

test("client/metatable-methods", function()
	local class = {}
	class.__index = class
	function class:get()
		return self.value
	end
	local object = setmetatable({ value = 5 }, class)
	local _, client = pair(object, { "get" })
	eq(client:fetch("get"), 5)
end)

test("client/add-access-later", function()
	local server, client = pair({}, {})
	local extra = { value = "extra" }
	function extra:get()
		return self.value
	end
	server:addClientAccess(extra, { extra.get })
	eq(client:fetch("get"), "extra")
	throws(function()
		server:addClientAccess(extra, { extra.get })
	end, "Client access method already exists: get")
end)

test("client/access-entry-must-be-function", function()
	local module = { value = 5 }
	throws(function()
		Networker.server.new(newTag(), module, { module.value })
	end, "Client access method must be a function: value")
end)

test("client/one-function-two-names", function()
	local module = {}
	function module:a()
		return "x"
	end
	module.b = module.a
	local _, client = pair(module, { "a" })
	eq(client:fetch("a"), "x")
	eq(client:fetch("b"), "x")
end)

-- Server to client -------------------------------------------------------------

test("server/fire-targets", function()
	local log = {}
	local clientModule = {}
	function clientModule:ping(...)
		table.insert(log, { self == clientModule, ... })
	end
	local server = pair({}, {}, clientModule)
	server:fire(me, "ping", 1, 2)
	server:fire({ me, other }, "ping", 3)
	server:fireAll("ping", 4)
	server:fireAllExcept(me, "ping", 5)
	server:fireAllExcept({ me, other }, "ping", 6)
	server:fireAllExcept({}, "ping", 7)
	deepEq(log, { { true, 1, 2 }, { true, 3 }, { true, 4 }, { true, 7 } })
	deepEq(firedTo(), { "Me", "Me", "Other", "*", "Other", "Third", "Third", "Me", "Other", "Third" })
end)

test("server/missing-client-method-errors", function()
	local server = pair()
	server:fire(me, "nope")
	local errors = H.takeErrors()
	eq(#errors, 1)
	eq(string.find(errors[1], "Method nope does not exist on networkTag", 1, true) ~= nil, true)
end)

test("server/recipients", function()
	local server = pair({}, {}, { ping = function() end })
	server:fireRecipients("ping")
	eq(#S.warnings, 1)
	server:addRecipient(me)
	server:addRecipient(other)
	server:fireRecipients("ping")
	server:removeRecipient(me)
	server:removeRecipient(third)
	server:fireRecipients("ping")
	deepEq(firedTo(), { "Me", "Other", "Other" })
	server:clearRecipients()
	server:removeRecipient(me)
	server:fireRecipients("ping")
	eq(#S.warnings, 2)
end)

test("server/recipients-changed-while-firing", function()
	local server
	local clientModule = {}
	function clientModule:ping()
		server:removeRecipient(me)
	end
	server = pair({}, {}, clientModule)
	for _, player in { me, other, third } do
		server:addRecipient(player)
	end
	server:fireRecipients("ping")
	eq(#firedTo() >= 2, true)
end)

test("server/duplicate-recipients-remove-one-and-reuse-after-clear", function()
	local server = pair()
	server:addRecipient(other)
	server:addRecipient(third)
	server:addRecipient(other)
	server:fireRecipients("ping")
	server:removeRecipient(other)
	server:fireRecipients("ping")
	server:clearRecipients()
	server:addRecipient(third)
	server:fireRecipients("ping")
	deepEq(firedTo(), { "Other", "Third", "Other", "Third", "Other", "Third" })
end)

test("server/set", function()
	local clientModule: { coins: number?, other: boolean? } = { coins = 0 }
	local server, client = pair({}, {}, clientModule)
	local log = {}
	local signal = client:getServerChangedSignal("coins")
	eq(client:getServerChangedSignal("coins"), signal)
	signal:Connect(function(value)
		table.insert(log, value or "nil")
	end)
	server:set(me, "coins", 1)
	server:set({ me, other }, "coins", 2)
	server:setAll("coins", 3)
	server:setAllExcept(me, "coins", 4)
	server:addRecipient(me)
	server:setRecipients("coins", 5)
	server:setAll("other", true)
	server:setAll("coins", nil)
	deepEq(log, { 1, 2, 3, 5, "nil" })
	eq(clientModule.coins, nil)
	eq(clientModule.other, true)
end)

test("server/false-values", function()
	local clientModule: { flag: boolean? } = {}
	local server = pair({}, {}, clientModule)
	server:setAll("flag", false)
	eq(clientModule.flag, false)
end)

test("server/changed-signal-observes-the-stored-value", function()
	local state = setmetatable({}, {
		__newindex = function(t, key, value: number)
			rawset(t, key, math.min(value, 10))
		end,
	})
	local server, client = pair({}, {}, state)
	local observed = 0
	client:getServerChangedSignal("score"):Connect(function(value: number)
		observed = value
	end)
	server:set(me, "score", 42)
	eq(observed, 10)
end)

-- Destroy ----------------------------------------------------------------------

test("destroy/server-destroys-client-and-frees-the-tag", function()
	local server, client = pair()
	local signal = client:getServerChangedSignal("x")
	signal:Connect(function() end)
	server:addRecipient(me)
	server:destroy()
	eq(remotes:FindFirstChild(server.networkTag), nil)
	eq(server.recipients, nil)
	eq(#signal:GetConnections(), 0)
	Networker.server.new(server.networkTag)
end)

test("destroy/server-with-instance-clears-the-attribute", function()
	local part = H.instance("Folder", "Part")
	local server = Networker.server.new(part)
	server:destroy()
	eq(part:GetAttribute("__networkTag"), nil)
	eq(server.instance, nil)
	Networker.server.new(part)
end)

test("destroy/twice", function()
	local server, client = pair()
	client:destroy()
	client:destroy()
	server:destroy()
	server:destroy()
end)

-- Upstream 0.3.1 bugs ------------------------------------------------------------

test("bug/destroying-one-client-keeps-the-others", function()
	local count = 0
	local module = {}
	function module:ping()
		count += 1
	end
	local server, first = pair({}, {}, module)
	local second = Networker.client.new(server.networkTag, module)
	first:destroy()
	server:fireAll("ping")
	eq(count, 1)
	second:getServerChangedSignal("x")
	eq(remotes:FindFirstChild(server.networkTag) ~= nil, true)
	eq(Networker.client.new(server.networkTag, module).networkTag, server.networkTag)
end)

test("bug/failed-constructor-leaves-nothing", function()
	local part = H.instance("Folder", "Part")
	local before = #remotes:GetChildren()
	throws(function()
		Networker.server.new(part, { value = 5 }, { 5 })
	end, "must be a function")
	eq(part:GetAttribute("__networkTag"), nil)
	eq(#remotes:GetChildren(), before)
	Networker.server.new(part)
end)

test("bug/failed-access-registration-adds-nothing", function()
	local module = { bad = 5 }
	function module:good() end
	local server, client = pair()
	throws(function()
		server:addClientAccess(module, { module.good, module.bad })
	end, "must be a function")
	client:fire("good")
	eq(#S.warnings, 1)
	server:addClientAccess(module, { module.good })
end)

test("bug/odd-method-selectors-only-warn", function()
	local _, client = pair()
	for _, selector in { {}, true, H.instance("Folder", "x") } do
		client:fire(selector)
	end
	client:fire(nil)
	eq(#S.warnings, 4)
end)

test("bug/no-arguments-stay-no-arguments", function()
	local n
	local module = {}
	function module:ping(...)
		n = select("#", ...)
	end
	local server = pair({}, {}, module)
	server:fireAll("ping")
	eq(n, 0)
	server:fireAll("ping", nil, nil)
	eq(n, 2)
end)

test("bug/strict-index-metatable", function()
	local module = setmetatable({}, {
		__index = function(_, key)
			error(`{tostring(key)} is not a valid member`)
		end,
	})
	function module:get()
		return 1
	end
	local _, client = pair(module, { "get" })
	eq(client:fetch("get"), 1)
end)

-- The folder still exists on the server and does not replicate again, so a client must be
-- able to attach again. A remote without listeners queues events for the next client, so
-- one connection that drops them has to stay.
test("bug/recreate-client-after-destroy", function()
	local log = {}
	local module = {}
	function module:ping(value)
		table.insert(log, value)
	end
	local server, client = pair({}, {}, module)
	for i = 1, 3 do
		client:destroy()
		eq(#server.event.OnClientEvent.list, 1, "draining connection")
		server:fireAll("ping", "lost")
		task.spawn(function()
			client = Networker.client.new(server.networkTag, module)
		end)
		server:fireAll("ping", i)
	end
	deepEq(log, { 1, 2, 3 })
end)

test("destroy/client-fire-and-fetch-error-afterwards", function()
	local _, client = pair()
	client:destroy()
	throws(function()
		client:fire("x")
	end)
	throws(function()
		client:fetch("x")
	end)
end)

test("bug/inherited-access-methods", function()
	local base = {}
	base.__index = base
	function base:fromBase()
		return "base"
	end
	local class = setmetatable({}, base)
	class.__index = class
	function class:fromClass()
		return "class"
	end
	local object = setmetatable({}, class)
	local _, client = pair(object, { "fromBase", "fromClass" })
	eq(client:fetch("fromClass"), "class")
	eq(client:fetch("fromBase"), "base")
end)

test("bug/method-copied-from-the-class", function()
	local class = {}
	class.__index = class
	function class:get()
		return "x"
	end
	local _, client = pair(setmetatable({ get = class.get }, class), { "get" })
	eq(client:fetch("get"), "x")
	local selfIndexed = { get = class.get }
	selfIndexed.__index = selfIndexed
	setmetatable(selfIndexed, selfIndexed)
	_, client = pair(selfIndexed, { "get" })
	eq(client:fetch("get"), "x")
end)

test("client/access-walk-visits-each-table-in-a-cycle-once", function()
	local object, class = {}, {}
	local seen: { [{}]: boolean } = {}
	local function iterate(t)
		assert(not seen[t], "revisited a module")
		seen[t] = true
		return next, t
	end
	function class:get()
		return "inherited"
	end
	setmetatable(object, { __index = class, __iter = iterate })
	setmetatable(class, { __index = object, __iter = iterate })
	local _, client = pair(object, { "get" })
	eq(client:fetch("get"), "inherited")
	eq(seen[object], true)
	eq(seen[class], true)
end)

test("bug/protected-metatable", function()
	local module = setmetatable({}, { __metatable = true })
	function module:get()
		return 1
	end
	local _, client = pair(module, { "get" })
	eq(client:fetch("get"), 1)
end)

test("client/same-method-listed-twice-errors", function()
	local module = {}
	function module:a() end
	throws(function()
		Networker.server.new(newTag(), module, { module.a, module.a })
	end, "Client access method already exists: a")
end)

test("client/overridden-method-can-still-be-listed", function()
	local class = {}
	class.__index = class
	function class:get()
		return "class"
	end
	local object = setmetatable({}, class)
	function object:get()
		return "object"
	end
	local name = newTag()
	Networker.server.new(name, object, { class.get })
	eq(Networker.client.new(name, {}):fetch("get"), "class")
end)

test("bug/long-method-names-are-cut-in-warnings", function()
	local _, client = pair()
	client:fire(string.rep("x", 100000))
	eq(#S.warnings[1] < 300, true)
	client:fire(string.rep("y", 100))
	eq(string.find(S.warnings[2], string.rep("y", 100), 1, true), 1)
end)

test("bug/destroyed-server-drops-its-callback", function()
	local server = pair()
	local func = server.func
	server:destroy()
	eq(func.OnServerInvoke, nil)
end)

-- addClientAccess -----------------------------------------------------------------

test("client/empty-access-keeps-methods-private-until-listed", function()
	local module = {
		get = function()
			return 42
		end,
	}
	local server, client = pair(module, {})
	eq(client:fetch("get"), nil)
	eq(#S.warnings, 1)
	server:addClientAccess(module, { module.get })
	server:addClientAccess(module, {})
	eq(client:fetch("get"), 42)
end)

test("client/access-list-can-be-an-iterator", function()
	local module = {
		get = function()
			return 42
		end,
	}
	local server, client = pair()
	server:addClientAccess(module, function(_, previous: number?): (number?, (() -> number)?)
		if not previous then
			return 1, module.get
		end
		return nil, nil
	end)
	eq(client:fetch("get"), 42)
end)

test("client/alias-is-still-found-further-up-the-chain", function()
	local class = {}
	class.__index = class
	function class:get()
		return "x"
	end
	local _, client = pair(setmetatable({ alias = class.get }, class), { "alias" })
	eq(client:fetch("alias"), "x")
	eq(client:fetch("get"), "x")
end)

test("client/error-further-up-the-chain-adds-nothing", function()
	local class = {}
	class.__index = class
	function class:get() end
	local object = setmetatable({ good = function() end }, class)
	function object:get() end
	local server, client = pair()
	throws(function()
		server:addClientAccess(object, { object.good, object.get, class.get })
	end, "Client access method already exists: get")
	client:fire("good")
	client:fire("get")
	eq(#S.warnings, 2)
	server:addClientAccess(object, { object.good, object.get })
end)

test("client/module-is-read-by-generalized-iteration", function()
	local receiver
	local hidden = {
		get = function(self)
			receiver = self
		end,
	}
	local walks = 0
	local module = setmetatable({}, {
		__iter = function()
			walks += 1
			return next, hidden
		end,
	})
	local server, client = pair()
	server:addClientAccess(module, {})
	eq(walks, 1, "walks for an empty list")
	server:addClientAccess(module, { hidden.get })
	client:fire("get")
	eq(receiver, module)
end)

test("client/access-list-is-read-by-generalized-iteration", function()
	local module = {
		a = function()
			return "a"
		end,
		b = function()
			return "b"
		end,
		c = function()
			return "c"
		end,
	}
	local server, client = pair()
	server:addClientAccess(module, { [3] = module.a })
	server:addClientAccess(module, { key = module.b })
	server:addClientAccess(
		module,
		setmetatable({}, {
			__iter = function()
				return next, { module.c }
			end,
		})
	)
	server:addClientAccess(module, { print, print }) -- not in the module: ignored
	eq(client:fetch("a"), "a")
	eq(client:fetch("b"), "b")
	eq(client:fetch("c"), "c")
end)

test("client/module-as-its-own-access-list", function()
	local module = {
		a = function()
			return "a"
		end,
		b = function()
			return "b"
		end,
	}
	local name = newTag()
	Networker.server.new(name, module, module)
	local client = Networker.client.new(name, {})
	eq(client:fetch("a"), "a")
	eq(client:fetch("b"), "b")
end)

test("bug/second-module-copy-shares-the-remotes-folder", function()
	local again = H.module("NetworkerServerCopy", networker, serverSource)
	H.require(again)
	local folders = 0
	for _, child in networker:GetChildren() do
		if child.Name == "_remotes" then
			folders += 1
		end
	end
	eq(folders, 1)
end)

H.finish("test/tests.json")
