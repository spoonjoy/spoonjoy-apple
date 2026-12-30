# Sync drain model

A [`/statechart`](https://github.com/cursor/plugins/tree/main/pstack/skills/statechart) model (TLA+, checked by TLC) of `NativeSyncEngine.bootstrapAndDrain` following one story: offline, you create a recipe and add a step to it, so the step points at the recipe's temporary id until the server names the real one. `Drains` is the set of sync passes on the one shared store: the app's, and the one a Siri or Shortcuts intent starts.

| Rule | In your words |
|---|---|
| `NeverSentWithTemporaryId` | A step on a new recipe is never refused just because it went out with the temporary id. |
| `QueuedStepPointsAtRealRecipe` | Once the recipe is created, a queued step for it points at the real recipe. |
| `AtRestStepPointsAtRealRecipe` | The same, checked only while no sync runs. |
| `StepAddedOnce` | The step is added on the server once. |

- `OneDrain.cfg`: the app's sync alone. Every rule holds.
- `TwoDrains.cfg`: the app and Siri, taking turns (`NativeSyncDrainTurns`). Every rule holds.
- `TwoDrainsBefore.cfg`: the app and Siri at once, as before the turns. The first three rules break; `NativeSyncDrainTurnsTests` is that path as a test.

Run it with pstack's script (it installs TLC through mise, or takes `TLA2TOOLS` and `JAVA`):

```sh
statechart NewRecipeDrain.tla --config TwoDrains.cfg --view view.mjs --out /tmp/sync-drain
```

With the app and Siri taking turns:

```mermaid
---
title: "A new recipe and its first step, made offline"
---
stateDiagram-v2
  state "Legend" as legend {
    lg0: done
    lg1: waiting
  }
  class lg0 teal
  class lg1 blue
  s0: Recipe and step waiting to send
  s1: Recipe saved, step waiting
  s2: Recipe and step saved on the server
  [*] --> s0
  s0 --> s1: the recipe leaves the queue (Siri) or the recipe leaves the queue (the app)
  s1 --> s2: the server adds the step (Siri) or the server adds the step (the app)
  class s0 blue
  class s1 blue
  class s2 teal
```

Two kinds of change have a model of their own, because an answer that never came leaves them unclear: a meal on the plan ([meal-plan-drain](../meal-plan-drain/README.md)) and an item on a shared list ([household-list-drain](../household-list-drain/README.md)). Both are marked as sent before they are sent.

## A change made before any sync has named the account

`WhoseChange.tla` follows one change. Ari signs in, loses the connection before the first sync and makes it, so the app doesn't know which account is Ari's. Ari may sign out, and Bo may sign in on the same device, any number of times and also while a sync of Ari's is still out. It mirrors `NativeMutationQueueParking`, `NativeSyncStore.giveEdits`, `bootstrapAndDrain` and `RefreshCoordinator.sessionAfterRejecting`.

| Rule | In your words |
|---|---|
| `OnlyEverSentAsAri` | The change is never sent as Bo. |
| `NeverInBosQueue` | Bo's screens never show it. |
| `ItsMakerGetsItBack` | Once Ari is signed in and a sync has named the account, the change shows as Ari's. |
| `NeverDeleted` | The change stays until it is sent, or until Ari's own account is deleted or signed out everywhere. |

- `WhoseChange.cfg`: the change is filed under Ari's sign-in, and a sync that is refused stops when someone else has signed in. Every rule holds. A change that was waiting when the app was updated is filed under nobody: it is kept and never sent.
- `WhoseChangeBefore.cfg`: the change is filed under nobody, and the next account a sync names takes it. Every rule but `ItsMakerGetsItBack` breaks.
- `WhoseChangeRefused.cfg`: a refused sync of Ari's goes on with Bo's token. The same three rules break, before and after the server has named Ari.

`ChangesBeforeFirstSyncTests` has each breaking path as a test.

The model takes "the same sign-in" as given. A password or Apple sign-in is the same for the same person each time. A browser sign-in is new each time, so for the model it is another person.

The model follows changes in the queue. It leaves out what the app sends right away with a connection, such as a recipe edit, and the ways that can end when Bo signs in before the answer. The tests in `ChangesBeforeFirstSyncTests` cover those. A shopping change sent right away, or waiting behind one, enters this model when its maker leaves, or when it finds no session to be sent with: it is filed under their sign-in, for the server it was made for. An add that got no answer enters at once, and a clear as soon as the app knows none came. Any other that got none enters with the next change made after it, and ahead of it, unless that change is for an item a lost recipe add made: that one waits for Retry, with every change after it, until an add among them runs out of its 5 seconds and takes them all along. So does an add the server has, when a waiting change is for its item and the list, read again, doesn't show that item: sent again, the add says which item it is. A shopping change Siri makes enters the queue without the app, so every one the app still has under way enters just before it, without waiting for an answer: a clear that entered after Siri's add would remove it. And a change made while earlier ones are being saved, or after they couldn't be, enters behind them instead of going out first. A shopping change that can't be written, because the device is full, is in the queue in memory all the same: the sync sends it in its place, and the next write takes along what is left. A change that is in the file, or a meal or shared item whose sending must be saved first, waits while the file can't be written, and every change behind it waits too. If the file can't be written just after the server took such a change, no other queued or shopping change is sent, by this sync or a later one or right away, until it can: a relaunch would send the change again from the old file, after changes made later. When the server says it had a check, removal or clear already, the device doesn't make it again, because the sync downloaded what came of it first.

```mermaid
---
title: "A change Ari made before any sync, on a device Bo uses too"
---
stateDiagram-v2
  state "Legend" as legend {
    lg0: done
    lg1: waiting
    lg2: idle
  }
  class lg0 teal
  class lg1 blue
  class lg2 tan
  s0: No change yet
  s1: Kept, nobody knows whose
  s2: Waiting for Ari's sign-in
  s3: Forgotten with Ari's account
  s4: In Ari's queue
  s5: Saved on the server as Ari
  [*] --> s0
  [*] --> s1
  s0 --> s2: Ari makes a change
  s2 --> s3: Ari's account is ended everywhere
  s2 --> s4: the server names Ari or Ari's kitchen is shown
  s0 --> s4: Ari makes a change
  s4 --> s3: Ari's account is ended everywhere
  s4 --> s5: the sync sends it as Ari
  class s0 tan
  class s1 blue
  class s2 blue
  class s3 teal
  class s4 blue
  class s5 teal
```

## Held changes: one the server turned down, and one the app can't read

`UnreadableChange.tla` follows four saved changes, in this order: an ordinary one to a recipe, one to that recipe's tags, categories and tools that this build can't read (a newer build saved it), one to another recipe, and a later one to the first recipe. The server can turn the first one down or ask for it later. It covers syncing, losing the connection before or during a sync, closing and opening the app, and discarding at any moment, even while a sync runs.

| Rule | In your words |
|---|---|
| `OtherRecipesStillGo` | An unreadable change never keeps another recipe's change from being sent. |
| `OnlyYouDiscardIt` | It stays until you discard it. |
| `HeldChangeCanBeDiscarded` | Once the app has shown it as held, its recipe offers Discard whenever the app is open, connected or not. If a change ahead of it is held too, that one's banner comes first. |
| `RefusedChangeSaysSo` | Once the server has turned a change down, and until it is sent or settled, its recipe says so, with the way to settle it, whenever the app is open and no sync is running. |
| `NothingToReviewOnceDiscarded` | Once nothing held is left, nothing asks you to review it after the sync ends. |
| `SameRecipeWaitsItsTurn` | A later change to its recipe isn't sent ahead of the ones before it. |

- `Unreadable.cfg`: the app now. Every rule holds.
- `RefusalForgotten.cfg`: the phone doesn't save that the server turned a change down. `RefusedChangeSaysSo` breaks.
- `RefusalSavedAtTheEnd.cfg`: it saves that when the sync ends. `RefusedChangeSaysSo` still breaks when the sync is cut short before then, so the app saves it as soon as the server answers.
- `RefusalLostOnRetry.cfg`: it forgets that when a later sync can't send the change, because the connection went or the server asks for it later. `RefusedChangeSaysSo` breaks.
- `UnreadableReplaced.cfg`: the app also finds the change in the saved queue, but a sync that holds another change replaces what it shows. `HeldChangeCanBeDiscarded` breaks when the change ahead is turned down.
- `UnreadableOnlyHeld.cfg`: the sync holds the change, and only a finished sync shows it. `HeldChangeCanBeDiscarded` breaks when the app opens again, until a sync ends, and `NothingToReviewOnceDiscarded` breaks when you discard it while a sync runs.
- `UnreadableBefore.cfg`: the change stops the sync. `OtherRecipesStillGo` breaks.

`OrganizerStoreTests` has the path of `UnreadableReplaced.cfg` and the two of `UnreadableOnlyHeld.cfg` (reopening without a connection) as tests, and one that relaunches with the change held, discards it and relaunches again. `RecipeOrganizeSendTests` has the path of `UnreadableBefore.cfg`. `HeldChangeRelaunchTests` has the path of `RefusalLostOnRetry.cfg`, checks that the refusal is saved before the sync ends, and reopens the app without a connection after a refusal.

The model leaves out a sync that ends early to sign in again, and discarding a different change while a sync runs, which `HeldChangeRelaunchTests` covers. Settling a clashing edit has its own model below. A change that waits for the server to be set up shows that instead of an earlier refusal.

Each file allows two syncs. With two, `Unreadable.cfg` has too many states to chart, so set `MaxSyncs = 1` in it to draw the one below.

```sh
statechart UnreadableChange.tla --config Unreadable.cfg --view unreadable-view.mjs --out /tmp/unreadable-change
```

```mermaid
---
title: "A saved change to a recipe's tags that can't be read"
---
stateDiagram-v2
  state "Legend" as legend {
    lg0: done
    lg1: waiting
  }
  class lg0 teal
  class lg1 blue
  s0: Held with Discard, the other recipe's change waiting
  s1: Discarded, other changes waiting
  s2: App closed, change still saved
  s3: App closed, change discarded
  s4: Held behind another held change to its recipe
  s5: Held with Discard, the other recipe's change sent
  s6: Discarded, nothing left to send
  [*] --> s0
  s0 --> s1: you discard it
  s0 --> s2: you close the app
  s1 --> s3: you close the app
  s2 --> s0: you open the app
  s3 --> s1: you open the app
  s0 --> s4: the sync is cut short or the sync ends
  s2 --> s4: you open the app
  s0 --> s5: the other recipe's change is sent
  s4 --> s2: you close the app
  s4 --> s0: you discard the one ahead of it
  s5 --> s2: you close the app
  s5 --> s1: you discard it
  s5 --> s4: the sync is cut short or the sync ends
  s1 --> s6: the recipe's later change is sent
  s2 --> s5: you open the app
  s4 --> s5: you discard the one ahead of it
  s6 --> s3: you close the app
  s3 --> s6: you open the app
  class s0 blue
  class s1 blue
  class s2 blue
  class s4 blue
  class s5 blue
  class s6 teal
```

## A clash: which name do you keep?

`ClashingEdit.tla` follows one rename that clashes with a rename made somewhere else. Every sync sends the held edit again, and if the clash has gone meanwhile (somebody put the old name back) the server takes it while the banner still asks. The model lets you choose at any moment, lets the server's answer get lost, and lets the recipe be renamed elsewhere twice more, until the server takes your edit or your choice. Your edit changed the servings as well, and a later edit of yours puts them back.

| Rule | In your words |
|---|---|
| `YourChoiceStands` | Once your choice has gone through, the recipe doesn't have the name you turned away. |
| `YourChoiceIsNotRefused` | Your choice isn't refused because the server had already taken the edit you were asked about. |
| `AsksUntilYouChoose` | A held edit asks until you choose. |
| `YourLaterEditStands` | The later of your own edits is the one that lasts. |

- `ClashingEdit.cfg`: your choice is a new edit that says what you chose, a saved name too. Every rule holds.
- `ClashingEditBefore.cfg`: your choice rewrites the held edit under the same change ID, or removes it when that leaves nothing to send. `YourChoiceStands` and `YourChoiceIsNotRefused` break.
- `ClashingEditOvertaken.cfg`: the running sync sends your later edit ahead of your choice, and the choice then sends the held edit's servings again. `YourLaterEditStands` breaks.

`RecipeEditServerTests` chooses at each of the three moments that broke: while the server's answer is on its way, after it arrived while the same sync sends other changes, and after it was lost. It has the path of `ClashingEditOvertaken.cfg` too.

The model leaves out:

- sending an edit once more after its answer was lost, which the next section covers;
- what the phone shows, which `RecipeEditServerTests` checks when a newer name stands, with and without a clash in the servings;
- a server that finishes saving your edit only after the connection went and your choice arrived. Your edit would then win; nothing covers that.

```sh
statechart ClashingEdit.tla --config ClashingEdit.cfg --view clash-view.mjs --out /tmp/clashing-edit
```

```mermaid
---
title: "A recipe renamed here and somewhere else"
---
stateDiagram-v2
  state "Legend" as legend {
    lg0: done
    lg1: waiting
  }
  class lg0 teal
  class lg1 blue
  s0: Asking which name to keep
  s1: Your choice waits
  s2: Your choice is saved
  s3: Asking, though the server took your edit
  s4: Your choice waits, the server took your edit
  s5: Your edit is saved, nothing to ask
  [*] --> s0
  s0 --> s1: you choose
  s1 --> s2: your choice is sent
  s1 --> s0: your choice clashes with a newer name
  s0 --> s3: the server takes your edit
  s3 --> s4: you choose
  s1 --> s4: the server takes your edit
  s3 --> s5: the sync ends
  s3 --> s2: you choose
  s4 --> s2: your choice is sent
  class s0 blue
  class s1 blue
  class s2 teal
  class s3 blue
  class s4 blue
  class s5 teal
```

## A lost answer: was your edit saved?

`LostAnswer.tla` follows one recipe edit that the server turns down because something else about the recipe changed. The app sends it again on top of the newer version, under the same change ID. Once the server has saved a request, it answers an exact repeat of it as saved, and refuses a different one with the same ID. The connection can drop at any moment, the recipe can change elsewhere twice more, and you can take the edit back.

| Rule | In your words |
|---|---|
| `SavedIsNotRefused` | The app never says the server turned down a change that the server saved. |
| `SavedIsRepeatedExactly` | The next sync sends a saved edit exactly as the server took it. |
| `DoneIsSaved` | An edit leaves the queue as done only once the server has it. |
| `TakenBackIsNotSentAgain` | An edit you took back isn't sent again. |

- `LostAnswer.cfg`: the edit is saved on top of the newer version, if it is still queued, and then sent again. Every rule holds.
- `LostAnswerBefore.cfg`: it is sent again and the queue keeps the edit as it was. `SavedIsNotRefused`, `SavedIsRepeatedExactly` and `TakenBackIsNotSentAgain` break.

`RecipeEditServerTests` takes both paths that broke: `answerLost` and `settledBeforeItIsSentAgain`.

The model leaves out:

- a change elsewhere to the field you edited. Before the server saves your edit, that is the clash above. After a lost answer, the newer value stands and the phone shows it (`renamedAfterTheAnswerWasLost`);
- a choice or a discard between saving the edit again and sending it. The app then sends it, as it does when you choose during any send;
- a server that finishes saving only after the connection went, as in the clash;
- a sync more than 24 hours after the first, when the server has forgotten its answer. The app then compares the edit with the recipe, as it does for any older version.

```sh
statechart LostAnswer.tla --config LostAnswer.cfg --view lost-answer-view.mjs --out /tmp/lost-answer
```

```mermaid
---
title: "A recipe edit whose answer is lost"
---
stateDiagram-v2
  state "Legend" as legend {
    lg0: done
    lg1: waiting
  }
  class lg0 teal
  class lg1 blue
  s0: Your edit waits
  s1: You took it back
  s2: Turned down, the recipe is newer
  s3: Saved, and the phone hasn't heard
  s4: Your edit is saved
  [*] --> s0
  s0 --> s1: you take it back
  s0 --> s2: the server turns it down
  s2 --> s0: it is sent again on top of the newer version
  s2 --> s1: you take it back
  s0 --> s3: the server saves it
  s3 --> s4: the phone hears it is saved
  s3 --> s1: you take it back
  class s0 blue
  class s1 teal
  class s2 blue
  class s3 blue
  class s4 teal
```

## The file of unsent changes

`UnsentFile.tla` follows one unsent change when the file it is saved in is shut for a while (the phone is locked) or damaged for good. It mirrors `FileBackedNativeSyncStore`, which opens its file when it is used.

| Rule | In your words |
|---|---|
| `TryAgainWorks` | Once the file can be read, Try Again opens the kitchen, even if the file is damaged. |
| `OnlyDamagedIsPutAside` | A file is put aside only when it is damaged, never because it is shut, and the app says so. |

- `UnsentFile.cfg`: the app now. Both rules hold.
- `UnsentFileBefore.cfg`: the app opens the file once, when it starts, and refuses a damaged one. `TryAgainWorks` breaks.
- `UnsentFileShutTakenForDamaged.cfg`: a file that is only shut is taken for a damaged one. `OnlyDamagedIsPutAside` breaks.

`UnsentChangesFileTests` has these paths as tests.

```sh
statechart UnsentFile.tla --config UnsentFile.cfg --view unsent-file-view.mjs --out /tmp/unsent-file
```

```mermaid
---
title: "A change saved in a file that is shut or damaged"
---
stateDiagram-v2
  state "Legend" as legend {
    lg0: stuck
    lg1: aside
    lg2: waiting
    lg3: done
  }
  class lg0 orange
  class lg1 purple
  class lg2 blue
  class lg3 teal
  s0: App closed, your change waits
  s1: App closed, your change waits, file damaged
  s2: Kitchen open, your change waits
  s3: App closed, your change waits, file shut
  s4: Kitchen open, your change is kept aside, and the app says so
  s5: We couldn't load your kitchen, your change waits
  s6: Kitchen open, your change is sent
  s7: Kitchen open, your change is kept aside
  s8: App closed, your change is kept aside, notice waiting
  s9: App closed, your change is sent
  s10: App closed, your change is kept aside
  s11: App closed, your change is kept aside, file shut, notice waiting
  s12: App closed, your change is sent, file shut
  s13: App closed, your change is kept aside, file shut
  s14: We couldn't load your kitchen, your change is kept aside
  s15: We couldn't load your kitchen, your change is sent
  [*] --> s0
  s0 --> s1: the file is damaged
  s0 --> s2: you open the app
  s0 --> s3: the phone locks
  s1 --> s4: you open the app
  s2 --> s0: you close the app
  s2 --> s6: a sync sends it
  s3 --> s0: the phone unlocks
  s3 --> s5: you open the app
  s4 --> s7: you say OK
  s4 --> s8: you close the app
  s5 --> s3: you close the app
  s6 --> s9: you close the app
  s7 --> s10: you close the app
  s8 --> s4: you open the app
  s8 --> s11: the phone locks
  s5 --> s0: you close the app
  s5 --> s2: you try again
  s9 --> s6: you open the app
  s9 --> s12: the phone locks
  s10 --> s7: you open the app
  s10 --> s13: the phone locks
  s11 --> s8: the phone unlocks
  s11 --> s14: you open the app
  s12 --> s9: the phone unlocks
  s12 --> s15: you open the app
  s13 --> s10: the phone unlocks
  s13 --> s14: you open the app
  s14 --> s11: you close the app
  s15 --> s12: you close the app
  s14 --> s13: you close the app
  s14 --> s4: you try again
  s14 --> s8: you close the app
  s15 --> s6: you try again
  s15 --> s9: you close the app
  s14 --> s7: you try again
  s14 --> s10: you close the app
  class s0 blue
  class s1 blue
  class s2 blue
  class s3 blue
  class s4 purple
  class s5 orange
  class s6 teal
  class s7 purple
  class s8 purple
  class s9 teal
  class s10 purple
  class s11 purple
  class s12 teal
  class s13 purple
  class s14 orange
  class s15 orange
```
