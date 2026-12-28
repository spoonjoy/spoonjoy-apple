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

The model follows changes in the queue. It leaves out what the app sends right away with a connection, such as a recipe edit, and the ways that can end when Bo signs in before the answer. The tests in `ChangesBeforeFirstSyncTests` cover those.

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
