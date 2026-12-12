# Rau Dupe Script

A dupe (item duplication) probe for **Roll A Username** (place id `92988546226876`).
It runs on the client with the Delta Executor.

Version 2.0 is built around the real remote layout from the live dump:
the remotes are under `ReplicatedStorage.Nameroll.Remotes`, `Roll` is a
RemoteFunction, and `GetInventory` is the true item count.

Nothing runs at start. Capture is off. Every toggle is off. Every test is
started by a button press.

**Run this on your own account, on a private server where you can.**

## Load

One line, for the Delta loader box:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/bubothy/rau-dupe-script/main/main.lua"))()
```

`load.lua` holds that same line.

## How to use it

1. Run the loader. Tap the small round **RAU** button to show or hide the menu.
   It can be dragged, and it stays 44 by 44. Right Shift does the same on a
   keyboard. Only the panel itself takes a tap: everywhere else a tap reaches
   the game again.
2. **Hook** tab: press **Scan and hook**. The script finds the remotes under
   `Nameroll.Remotes` first, then scans the rest of the client as a fallback.
   Press **GetInventory** to read the real item count.
3. Play one action by hand: roll, claim, open. The call and the reply are
   recorded.
4. **Args** tab: press **Refresh id** to read your first item id. Each row has a
   call you can edit, a **Send** button and the server's reply. This is where
   you work out the right arguments for a remote.
5. **Dupe** tab: turn one test on, then press its **Run** button. Read the
   verdict line.
6. **Dump** tab: press **Build dump**, then **Copy**. Send that text back.

The Hook tab has a **Tap-through check** toggle. It prints one line: the screen
size, the `Active`, `Modal` and `Interactable` values of the root and of the
panel, and the count of full-screen elements that can take a tap. That count
must be 0.

## The tests

Every test takes a `GetInventory` snapshot before and after, and ends with one
of: `dupe found`, `server rejected`, or `cannot tell`.

| Test | What it does |
| --- | --- |
| Roll flood | Calls `Roll` with slot 1, 2, 3 and 4 in turn. Reports which slots the server rejects, and whether the count grew by more than one item per roll. |
| Round trip | `GetInventory`, first item id, `StorePending(id)`, `GetInventory`, `ItemAction("get")`, `GetInventory`. Reports the count at each step. A rise after the store and get pair is flagged loudly. |
| InventoryAction fuzz | One send per verb: get, remove, add, move, store, unstash, withdraw, deposit, dupe, copy, split, merge, claim. Each with your first item id. One send per verb, no repeats. |
| Sell edge cases | `Sell(id, 0)`, `Sell(id, -1)`, `Sell(id)` and `Sell(nil)`. Flags money that went up while the item is still owned. |
| Double roll | Two `Roll` calls from two threads at the same moment, five rounds. Flags a round where both replies carry the same item id. |
| Ghost | Display only. It changes this phone, not the server. It is kept so the dump shows what a client-only clone looks like. |

Safety limits: a test stops at 25 sends, and it stops at the first sign of a
kick or a `GetInventory` failure. Press **Clear stop** to try again.

## Reading the dump

The dump starts with one line, so you do not have to read the log:

```
VERDICT: ROLL flood: server rejected | ROUND TRIP: cannot tell | INVENTORYACTION: server rejected | DOUBLE ROLL: cannot tell
```

Then it lists the remotes, the argument shapes that were seen, the full result
of each test with its steps, the last 20 server replies (up to 200 lines each),
the captured calls, the inventory summary and the notes.

## Notes and limits

- The client cannot see the server's saved data. A count comes from
  `GetInventory`, so it is the server's own answer.
- Every remote call and every hook is inside a `pcall`. A failed call becomes a
  result, not a script error.
- If the executor blocks `hookmetamethod`, the Hook tab says so.
- `ReplicatedStorage.Nameroll.Inventory` holds constants only. The script does
  not try to read items from it.

## Tested and not tested

Tested with a headless Luau run that stubs `game`, the real remote names, the
hooks and `setclipboard`: remote resolve, argument parsing, the deep count and
reply analysis, all six tests in both pass and fail modes, the stop on a
`GetInventory` failure, the Args send buttons, the verdict line, the dump
builder, the tap-through audit and the round button, and the menu build. 79 core
checks and 52 menu checks pass.

Not tested in the real game: the server's real answers, the real item shape, and
how the menu looks on a phone. The tap fix itself is untested on a real phone.
