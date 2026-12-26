# Changelog

## Unreleased

- Enabled strict checking and optimization level 2 for the package and its tests.
- Marked `addClientAccess` for native compilation and skipped scanning plain modules when the access list yields no methods. Custom iterators still run.
- Reused changed-signal and recipient lookups. Added regression tests and a headless server/client loopback check.

## 1.0.1

- Reduced registration overhead in `addClientAccess` by allocating cycle tracking only when following a parent table and avoiding a repeated method lookup. The public API is unchanged.

## 1.0.0

Fork of `leifstout/networker@0.3.1` (commit 5dfa444). Same public API. Depends on
`ayoprismatic/signal` instead of `sleitnick/signal`. Every fix has a test in
`test/spec.luau` that fails on 0.3.1. Tested offline with fake remotes, not in Studio.

### Fixed
- `client:destroy()` destroyed the replicated remote folder. Other clients on the same tag stopped working, and a new client for that tag waited forever. Only the own handle is disconnected now. `fire` and `fetch` on a destroyed client still error.
- A failed `server.new` left its tag, folder and instance attribute taken, so a corrected retry failed too.
- `addClientAccess` called a function `__index` as an iterator, which errored on strict modules and could hang the server. It also ignored methods more than one `__index` level up, counted a method present on two levels as a duplicate, errored on protected metatables, and left its first methods callable when a later one failed.
- A client could make the server error with a non-string method, and choose the length of the warning. Names are cut at 100 characters.
- A call without arguments reached the client method as one `nil`.
- The client waits for both remotes, because the folder can replicate before its children.
- `OnServerInvoke` kept a destroyed networker and its module alive.
- A second copy of the module (an Actor, the command bar) created a second `_remotes` folder that clients never look in.

### Faster
Wrapper cost only, with stub remotes: medians of 21 alternating runs on Lune 0.11.1
(Luau 0.740, -O2) against 0.3.1, 20,000 calls.
- Client receives a call: 6.96 -> 1.85 ms (-73%)
- Client fires: 17.07 -> 4.60 ms (-73%)
- `fireAllExcept` with 40 players: -9% for one exclusion, -9% for 20
- Registering 50 of 200 methods: 16.0 -> 3.4 ms (-79%)
- Registering 5 of 15 methods is 6% slower (4.0 -> 4.3 us per call).

### Known and unchanged
These would change behaviour:
- Recipients are kept until removed, also after the player left, and adding one twice sends twice.
- `fire` with the method name `__set` sets a value on the client.
- A cloned instance inherits `__networkTag`: `server.new` on the clone errors.
- A client for an instance that is destroyed before it gets its tag waits forever.
- Every listed method can be called through both remotes, so a method meant for `fire` also returns its values to `fetch`. Validate arguments and permissions in the methods.
