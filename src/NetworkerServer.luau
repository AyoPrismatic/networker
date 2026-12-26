--!strict
--!optimize 2

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local NetworkerUtils = require(script.Parent.NetworkerUtils)

local RemoteContainter: Folder
if RunService:IsRunning() and RunService:IsServer() then
	RemoteContainter = script.Parent:FindFirstChild("_remotes") :: Folder
	if not RemoteContainter then
		RemoteContainter = Instance.new("Folder")
		RemoteContainter.Name = "_remotes"
		RemoteContainter.Parent = script.Parent
	end
end

type NetworkTag = NetworkerUtils.NetworkTag
type ClientAccess = NetworkerUtils.ClientAccess
type RemotesContainer = NetworkerUtils.RemotesContainer

--[=[
	NetworkerServer facilitates the communication of server-sided networking and handles client networking requests  
	@class NetworkerServer  
]=]
local NetworkerServer = {}
NetworkerServer.__index = NetworkerServer

--[=[
	@within NetworkerServer  
	@type PlayerGroup Player | { Player }  
]=]
type PlayerGroup = Player | { Player }

export type NetworkerServer = typeof(setmetatable(
	{} :: {
		networkTag: NetworkTag,
		event: RemoteEvent,
		func: RemoteFunction,
		remotes: RemotesContainer,
		instance: Instance?,
		instanceConn: RBXScriptConnection?,
		recipients: { Player }?,
		_accessLookup: { [string]: { module: any, method: (...any?) -> ...any? } },
	},
	NetworkerServer
))

--[=[
	Constructs a new NetworkerServer  
	@param networkTag NetworkTag -- The unqiue tag of the networker  
	@param module table? -- The class or service the client will be communicating with  
	@param clientAccess ClientAccess? -- The methods that the client is allowed to call  
	@return NetworkerServer  
]=]
function NetworkerServer.new(networkTag: NetworkTag, module: {}?, clientAccess: ClientAccess?): NetworkerServer
	assert(RunService:IsServer(), "NetworkerServer can only be created on the server")

	local remotes = Instance.new("Folder")
	local event = Instance.new("RemoteEvent")
	local func = Instance.new("RemoteFunction")
	event.Parent = remotes
	func.Parent = remotes

	local self: NetworkerServer = setmetatable({
		networkTag = networkTag,
		_accessLookup = {},
		remotes = remotes :: RemotesContainer,
		event = event,
		func = func,
	}, NetworkerServer)

	if typeof(networkTag) == "Instance" then
		local instance = networkTag :: Instance
		assert(
			instance:GetAttribute(NetworkerUtils.INSTANCE_ATTRIBUTE) == nil,
			"NetworkerServer instance already has a networkTag attribute"
		)

		local newTag = HttpService:GenerateGUID(false):sub(1, 13)
		self.instance = instance
		self.networkTag = newTag
	end

	remotes.Name = self.networkTag :: string
	assert(RemoteContainter:FindFirstChild(remotes.Name) == nil, "NetworkerServer with the same name already exists")

	if clientAccess then
		assert(module, "Module must be provided if clientAccess is specified")
		self:addClientAccess(module, clientAccess)
	end

	local function callback(player: Player, method: string, ...: any?): ...any?
		local access = self._accessLookup[method]
		if not access then
			warn(string.sub(tostring(method), 1, 100) .. " does not exist or is restricted for ", networkTag)
			return
		end

		return access.method(access.module, player, ...)
	end

	event.OnServerEvent:Connect(callback)
	func.OnServerInvoke = callback

	-- Publish last, so nothing stays behind when the checks above fail.
	remotes.Parent = RemoteContainter

	local instance = self.instance
	if instance then
		instance:SetAttribute(NetworkerUtils.INSTANCE_ATTRIBUTE, self.networkTag)
		self.instanceConn = instance.Destroying:Once(function()
			self:destroy()
		end)
	end

	return self
end

--[=[
	Adds a client access method(s) to the NetworkerServer
	@param module any -- The class or service the client will be communicating with  
	@param methods ClientAccess -- The methods that the client is allowed to call
	@return ()  
]=]
@native
function NetworkerServer.addClientAccess(self: NetworkerServer, module: any, methods: { any }): ()
	local listed: { [any]: number } = {}
	local hasMethods = false
	for _, method in methods do
		hasMethods = true
		listed[method] = (listed[method] or 0) + 1
	end

	-- A module with a metatable may have an observable __iter even for an empty list.
	if not hasMethods and getmetatable(module) == nil then
		return
	end

	local found: { [string]: any } = {}
	-- Plain modules need no cycle tracking. Allocate it only when following __index.
	local visited: { [any]: boolean }?
	local accessModule = module
	while type(accessModule) == "table" do
		for funcName, func in accessModule do
			-- A method can show up again further up the chain.
			local count = listed[func]
			if not count or found[funcName] == func then
				continue
			end

			if self._accessLookup[funcName] or found[funcName] or count > 1 then
				error("Client access method already exists: " .. funcName, 0)
			elseif type(func) ~= "function" then
				error("Client access method must be a function: " .. funcName, 0)
			end

			found[funcName] = func
		end

		local metatable = getmetatable(accessModule)
		local parent = if type(metatable) == "table" then metatable.__index else nil
		if type(parent) ~= "table" then
			break
		end
		visited = visited or {}
		visited[accessModule] = true
		if visited[parent] then
			break
		end
		accessModule = parent
	end

	for funcName, method in found do
		self._accessLookup[funcName] = {
			module = module,
			method = method,
		}
	end
end

--[=[
	Adds a player to the list of recipients  
	@param player Player -- The player to add to the list of recipients  
	@return ()  
]=]
function NetworkerServer.addRecipient(self: NetworkerServer, player: Player): ()
	local recipients = self.recipients
	if recipients then
		table.insert(recipients, player)
	else
		self.recipients = { player }
	end
end

--[=[
	Removes a player from the list of recipients  
	@param player Player -- The player to remove from the list of recipients  
	@return ()  
]=]
function NetworkerServer.removeRecipient(self: NetworkerServer, player: Player): ()
	local recipients = self.recipients
	if not recipients then
		return
	end

	local index = table.find(recipients, player)
	if index then
		table.remove(recipients, index)
	end
end

--[=[
	Clears the list of recipients  
	@return ()  
]=]
function NetworkerServer.clearRecipients(self: NetworkerServer): ()
	self.recipients = nil
end

--[=[
	Fires a method to the given players  
	@param players PlayerGroup -- The players to fire the method to  
	@param method string -- The name of the method to fire  
	@param ... any? -- The arguments to pass to the method  
	@return ()  
]=]
function NetworkerServer.fire(self: NetworkerServer, players: PlayerGroup, method: string, ...: any?): ()
	if typeof(players) == "Instance" then
		self.event:FireClient(players :: Player, method, ...)
		return
	end

	for _, player in players :: { Player } do
		self.event:FireClient(player, method, ...)
	end
end

--[=[
	Fires a method to all players  
	@param method string -- The name of the method to fire  
	@param ... any? -- The arguments to pass to the method  
	@return ()  
]=]
function NetworkerServer.fireAll(self: NetworkerServer, method: string, ...: any?): ()
	self.event:FireAllClients(method, ...)
end

--[=[
	Fires a method to all players except the given players  
	@param players PlayerGroup -- The players to exclude from the firing  
	@param method string -- The name of the method to fire  
	@param ... any? -- The arguments to pass to the method  
	@return ()  
]=]
function NetworkerServer.fireAllExcept(self: NetworkerServer, players: PlayerGroup, method: string, ...: any?): ()
	local event = self.event
	if typeof(players) == "Instance" then
		for _, player in Players:GetPlayers() do
			if player ~= players then
				event:FireClient(player, method, ...)
			end
		end
		return
	end

	local excluded = {}
	for _, player in players :: { Player } do
		excluded[player] = true
	end

	for _, player in Players:GetPlayers() do
		if not excluded[player] then
			event:FireClient(player, method, ...)
		end
	end
end

--[=[
	Fires a method to the list of recipients  
	@param method string -- The name of the method to fire  
	@param ... any? -- The arguments to pass to the method  
	@return ()  
]=]
function NetworkerServer.fireRecipients(self: NetworkerServer, method: string, ...: any?): ()
	if not self.recipients then
		warn("No recipients set for service ", self.networkTag)
		return
	end

	self:fire(self.recipients, method, ...)
end

--[=[
	Sets a value to the given players  
	@param players PlayerGroup -- The players to set the value to  
	@param index string -- The name of the value being set  
	@param value any? -- The value being set  
	@return ()  
]=]
function NetworkerServer.set(self: NetworkerServer, players: PlayerGroup, index: string, value: any?)
	self:fire(players, NetworkerUtils.SET_TAG, index, value)
end

--[=[
	Sets a value to all players  
	@param index string -- The name of the value being set  
	@param value any? -- The value being set  
	@return ()  
]=]
function NetworkerServer.setAll(self: NetworkerServer, index: string, value: any?)
	self:fireAll(NetworkerUtils.SET_TAG, index, value)
end

--[=[
	Sets a value to all players except the given players  
	@param players PlayerGroup -- The players to exclude from the setting  
	@param index string -- The name of the value being set  
	@param value any? -- The value being set  
	@return ()  
]=]
function NetworkerServer.setAllExcept(self: NetworkerServer, players: PlayerGroup, index: string, value: any?)
	self:fireAllExcept(players, NetworkerUtils.SET_TAG, index, value)
end

--[=[
	Sets a value to the list of recipients  
	@param index string -- The name of the value being set  
	@param value any? -- The value being set  
	@return ()  
]=]
function NetworkerServer.setRecipients(self: NetworkerServer, index: string, value: any?): ()
	self:fireRecipients(NetworkerUtils.SET_TAG, index, value)
end

--[=[
	Destroys the NetworkerServer  
	@return ()  
]=]
function NetworkerServer.destroy(self: NetworkerServer): ()
	self.func.OnServerInvoke = nil :: any
	self.remotes:Destroy()
	self:clearRecipients()
	if self.instanceConn then
		self.instanceConn:Disconnect()
	end
	if self.instance then
		self.instance:SetAttribute(NetworkerUtils.INSTANCE_ATTRIBUTE, nil)
		self.instance = nil
	end
end

return NetworkerServer
