--!strict
--!optimize 2

local RunService = game:GetService("RunService")

local Packages = script.Parent.Parent
local Signal = require(Packages.Signal)
local NetworkerUtils = require(script.Parent.NetworkerUtils)

type NetworkTag = NetworkerUtils.NetworkTag
type RemotesContainer = NetworkerUtils.RemotesContainer
-- A plain Wally link forwards the constructor but does not re-export Signal's types.
type ChangedSignal<T...> = typeof(Signal.new<<T...>>())

-- Remotes that already have a connection which drops events. Without any connection the
-- engine queues them and replays them into the next client on the same tag.
local drainedEvents: { [RemoteEvent]: boolean } = setmetatable({}, { __mode = "k" }) :: any

--[=[
	NetworkerClient facilitates the communication of client-sided networking and handles server networking instructions  
	@class NetworkerClient  
]=]
local NetworkerClient = {}
NetworkerClient.__index = NetworkerClient

export type NetworkerClient = typeof(setmetatable(
	{} :: {
		networkTag: NetworkTag,
		remotes: RemotesContainer,
		instanceConn: RBXScriptConnection?,
		event: RemoteEvent?,
		func: RemoteFunction?,
		eventConn: RBXScriptConnection?,
		destroyingConn: RBXScriptConnection?,
		changedSignals: { [string]: ChangedSignal<any> },
	},
	NetworkerClient
))

--[=[
	Constructs a new NetworkerClient  
	@param networkTag NetworkTag -- The unqiue tag of the networker  
	@param module {} -- The class or service the networker will be communicating with  
	@return NetworkerClient  
]=]
function NetworkerClient.new(networkTag: NetworkTag, module: {}): NetworkerClient
	assert(RunService:IsClient(), "NetworkerClient can only be created on the client")

	local self = setmetatable({
		networkTag = networkTag,
		changedSignals = {},
	}, NetworkerClient) :: NetworkerClient

	if not RunService:IsRunning() then
		return self
	end

	if typeof(networkTag) == "Instance" then
		local attributeTag = networkTag:GetAttribute(NetworkerUtils.INSTANCE_ATTRIBUTE) :: string?
		if not attributeTag then
			networkTag:GetAttributeChangedSignal(NetworkerUtils.INSTANCE_ATTRIBUTE):Wait()
			attributeTag = networkTag:GetAttribute(NetworkerUtils.INSTANCE_ATTRIBUTE) :: string?
		end

		assert(attributeTag, "NetworkerClient instance does not have a networkTag attribute")
		self.networkTag = attributeTag
	end

	local remotes = script.Parent:WaitForChild("_remotes"):WaitForChild(self.networkTag :: string) :: RemotesContainer
	local event = remotes:WaitForChild("RemoteEvent") :: RemoteEvent
	self.remotes = remotes
	self.event = event
	self.func = remotes:WaitForChild("RemoteFunction") :: RemoteFunction

	self.destroyingConn = remotes.Destroying:Once(function()
		self:destroy()
	end)

	local receiver = module :: { [string]: any }
	self.eventConn = event.OnClientEvent:Connect(function(method: string, ...: any?)
		if method == NetworkerUtils.SET_TAG then
			local key: string, value = ...
			receiver[key] = value
			local signal = self.changedSignals[key]
			if signal then
				signal:Fire(receiver[key])
			end
			return
		end

		local callback: (({}, ...any) -> ())? = receiver[method]
		if not callback then
			error("Method " .. method .. " does not exist on networkTag " .. remotes.Name, 0)
		end
		callback(receiver, ...)
	end)

	return self
end

--[=[
	Gets the Signal for the given key. Changed signals are used to notify the client when a value has been changed on the server using the set methods.  
	@param key string -- The key of the signal  
	@return Signal -- Returns the Signal  
]=]
function NetworkerClient.getServerChangedSignal<T>(self: NetworkerClient, key: string): ChangedSignal<T>
	local signal = self.changedSignals[key]
	if not signal then
		signal = Signal.new()
		self.changedSignals[key] = signal
	end

	return signal
end

--[=[
	calls a method on the server.  
	@param method string -- The method to fire  
	@param ... any -- The arguments to pass to the method  
	@return ()  
]=]
function NetworkerClient.fire(self: NetworkerClient, method: string, ...: any?): ()
	local event = self.event
	if event then
		event:FireServer(method, ...)
	elseif RunService:IsRunning() then
		error("Attempt to fire a destroyed NetworkerClient", 2)
	end
end

--[=[
	calls a method on the server, and returns its result. 
	@param method string -- The method to fire  
	@param ... any -- The arguments to pass to the method  
	@return any? -- The result of the method
	@yields
]=]
function NetworkerClient.fetch(self: NetworkerClient, method: string, ...: any): ...any
	local func = self.func
	if func then
		return func:InvokeServer(method, ...)
	elseif RunService:IsRunning() then
		error("Attempt to fetch from a destroyed NetworkerClient", 2)
	end

	return nil
end

--[=[
	Destroys the NetworkerClient and cleans up all connections  
	@return ()  
]=]
function NetworkerClient.destroy(self: NetworkerClient): ()
	local remotes = self.remotes
	if remotes then
		-- The folder is shared with every other client on this tag and would not replicate again,
		-- so only this client lets go of it. fire and fetch error from here on.
		self.remotes = nil :: any
		local event = self.event :: RemoteEvent
		self.event, self.func = nil, nil
		if not drainedEvents[event] then
			drainedEvents[event] = true
			event.OnClientEvent:Connect(function() end)
		end
		if self.eventConn then
			self.eventConn:Disconnect()
		end
		if self.destroyingConn then
			self.destroyingConn:Disconnect()
		end
	end
	for _, signal in self.changedSignals do
		signal:Destroy()
	end
	if self.instanceConn then
		self.instanceConn:Disconnect()
	end
end

return NetworkerClient
