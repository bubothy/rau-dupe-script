# Rau Dupe Script

A dupe (item duplication) probe for **Roll A Username** (place id `92988546226876`).
It runs on the client with the Delta Executor. It finds the game's remotes by
itself, records the calls you make, ranks the remotes that could grant or copy
items, and runs one test at a time when you press a button.

Nothing runs at start. Every toggle is off. No remote name is hardcoded.

## Load

One line, for the Delta loader box:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/bubothy/rau-dupe-script/main/main.lua"))()
```

`load.lua` holds that same line if you prefer to host it somewhere else.

## How to use it

1. Run the loader. The menu opens. It is dark, draggable, and it scales to the
   screen size. Right Shift shows or hides it.
2. Open the **Hook** tab and press **Scan and hook**. The scan finds every
   RemoteEvent, UnreliableRemoteEvent and RemoteFunction under ReplicatedStorage,
   ReplicatedFirst, workspace, the player, PlayerGui and the parents of the
   PlayerGui scripts. Capture turns on.
3. Do the action **once by hand**: roll a username, claim a reward, or open a
   case. The call is recorded with its arguments.
4. Look at the candidate list. It shows the ranked remotes and the reason for
   each rank, for example "claim usually grants an item, 2 recorded call(s)".
5. Open the **Dupe** tab. Turn on the method you want. Press **Run**.
   The result is one of: **server rejected**, **count went up**, or
   **cannot tell**.
6. Open the **Dump** tab, press **Build dump**, then **Copy**. Send that text
   back to the person who tuned the script.

## The five test methods

Each method is a separate toggle. Each one needs a call that you made by hand
first, because it replays that recorded call.

| Method | What it does |
| --- | --- |
| Replay the call N times | Fires the recorded call N times with a small delay. The double roll or double claim test. |
| Race: same call, many threads | Sends the same call with no delay from 2 to 4 `task.spawn` threads. The race condition test. |
| Call, then confirmation twice | Fires the call, then fires the matching confirmation or placement remote twice. |
| Invoke twice, compare replies | For a RemoteFunction: calls `InvokeServer` twice and compares the two replies. It flags the case where both replies are identical tables. |
| Local ghost item, then sync | Clones an item into the client inventory table, fires the save or sync remote, then says plainly if the server accepted it or overwrote it. |

Replays and thread sends are clamped to 25 per test. A test never repeats
without you pressing Run again.

## Reading the results

- **server rejected** - the server overwrote or removed what the client added.
- **count went up** - the client inventory count got bigger after the test.
- **cannot tell** - the script found no client inventory, or the reply does not
  show what the server stored. The dump says why.

The dump also lists every remote, every ranked candidate with its reason, every
captured call with its arguments, the inventory table if one was found, and the
result of each test.

## Notes and limits

- The script is one file and uses no UI library. One ScreenGui, one panel.
- Every remote call and every hook is inside a `pcall`. A failed test reports a
  result, it does not break the game.
- The client cannot see the server's real inventory. So a test result is what
  the client can see, not proof of a working dupe.
- If the executor blocks `hookmetamethod`, the Hook tab says so. Some features
  then stay empty.

## Tested and not tested

Tested with a headless Luau run that stubs `game`, the remotes, the hooks and
`setclipboard`: remote scan, namecall hook, wrapper hook, call log with dedupe,
the 300-call cap, candidate ranking, all five test methods, the dump builder,
and the menu build. Not tested in the real game: the remote names, the server
answers and the real inventory.
