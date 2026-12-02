> **AI-improved fork.** This is `ayoprismatic/networker`, a fork of [Networker](https://github.com/leifstout/networker) by Leif Stout.
> Its changes were made with AI assistance (Claude) and checked against a contract suite (`test/spec.luau`) that runs on the original source too.
> It is not affiliated with or endorsed by the upstream author. For the original package, use `leifstout/networker` on Wally.
>
> ```toml
> Networker = "ayoprismatic/networker@^1.0.0"
> ```
>
> Every change is listed in [CHANGELOG.md](CHANGELOG.md).

# Networker
A complete replacement for RemoteEvents

# Server

```luau
local myService = {}

function myService:init()
	-- initialize networker to the service/object
	self.networker = Networker.server.new("myService", self, {
		self.printTest,
	})
end

-- client has access to call this because it's included in the client access table
function myService:printTest(player: Player)
	print(`{player.Name} called the print test`)
end

function myService:addPoints(player: Player, points: number)
	...
end

return myService
```

# Client

```luau
local serviceClient = {}

local networker = Networker.client.new("myService", serviceClient)
networker:fire("printTest")

```
