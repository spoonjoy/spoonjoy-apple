# Household list drain model

A [`/statechart`](https://github.com/cursor/plugins/tree/main/pstack/skills/statechart) model (TLA+, checked by TLC) of `NativeSyncEngine.bootstrapAndDrain` and `HouseholdSync`, following one story: offline, you put milk on a list you share and check it off. The server may take the milk without its answer arriving. Someone may take the milk off, or take you out of the household. The households are read meanwhile, and the queue may be sent while that answer is on its way. The app may quit at any moment. [meal-plan-drain](../meal-plan-drain/README.md) covers removing something that was refused, and [sync-drain](../sync-drain/README.md) two syncs at once.

| Rule | In your words | Test in `HouseholdSyncTests` |
|---|---|---|
| `ReadTakesNothingBack` | Reading never puts an older list over a change the server took. | `changeDuringRead` |
| `TakenItemStays` | An item the server took stays on the list you see, even when the app quits before the sync ends. | `quitAfterAnswer` |
| `ItemShowsOnce` | An item whose answer was lost doesn't show beside the server's copy of it. | `lostAnswer`, `lostAnswerDuringRead`, and `twoLostAnswers` for two alike, which the model has none of |
| `NoCheckOfAnUnnamedItem` | A check is never sent under an id the server didn't give. | `removedBeforeAnswer`, `changeByOldID` |
| `RefusalIsTrue` | The app says an item wasn't added only when it wasn't. | `takenOut`, `takenOutAfterLostAnswer` |
| `RefusedItemIsNotSentAgain` | Once a refusal is saved, the item is not sent again. | `deletedList` |
| `ReadIsListShown` | With nothing left to send, reading shows the list as the server has it. | `offlineThenOnline`, `alreadyGone` |

- `Now.cfg`: as built. Every rule holds.
- `SavingOldAnswers.cfg`: an answer is saved even when the server took a change while it was on its way. `ReadTakesNothingBack` breaks, which is why the copy counts its answered changes (`Households.changeCount`) and the households are read again.
- `SavingAtTheEnd.cfg`: the copy learns what the server took only when the sync ends. `TakenItemStays` breaks when the app quits before that, so each answer is saved together with taking its change off the queue.
- `ShowingBoth.cfg`: the server's copy of an item without an answer isn't hidden. `ItemShowsOnce` breaks, which is why the copy remembers what was on the lists before (`Households.itemsBeforeUnanswered`).
- `SendingLocalIDs.cfg`: a check whose item is no longer waiting is sent under the id the item has on this device. `NoCheckOfAnUnnamedItem` breaks.
- `RefusingUnasked.cfg`: reading that you were taken out refuses what waits for that household there and then. `RefusalIsTrue` breaks when the milk had arrived, so only the server's answer to the item itself refuses it.

Four things are outside the model:

- A change made on the household's page is answered with the household too, and that answer can be overtaken the same way. `HouseholdSync.send` makes the same comparison before saving it (`changeOnPageDuringDrain`, `leaveDuringRename`).
- A deleted list and being made view-only refuse the item as being taken out does (`deletedList`, `madeViewOnly`).
- A refused check or removal leaves the queue at the next read, because the list as it is says all there is to say (`refusedCheck`). A refused item stays until you dismiss it.
- The server knows a repeated request for 24 hours. An item sent again after that is judged as a new one: it can come back after someone took it off, or be refused though it had arrived (spoonjoy/spoonjoy-v2#1539).

Run it with pstack's script (it installs TLC through mise, or takes `TLA2TOOLS` and `JAVA`), or with TLC itself:

```sh
java -cp tla2tools.jar tlc2.TLC -config Now.cfg HouseholdListDrain.tla
```

This is the item's own change, drawn by hand from the model:

```mermaid
---
title: "An item added offline, as its change is stored"
---
stateDiagram-v2
  waiting: Waiting to send
  sent: Sent, maybe on the server
  refused: Refused, says why
  gone: Off the queue, on the list
  nothing: Nothing left of the item
  [*] --> waiting
  waiting --> sent: marked, then sent
  sent --> sent: no answer, sent again later
  sent --> refused: the list is deleted, or you are view-only or taken out
  sent --> gone: the server answers with the item
  sent --> nothing: the server answers that it was taken off since
  refused --> nothing: you dismiss it
  gone --> nothing: the households are read, and the item was taken off
```
