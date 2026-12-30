# Meal plan drain model

A [`/statechart`](https://github.com/cursor/plugins/tree/main/pstack/skills/statechart) model (TLA+, checked by TLC) of `NativeSyncEngine.bootstrapAndDrain` and `MealPlanSync`, following one story: offline, you plan a meal, move it to another day and put the week on the shopping list. The server may refuse the meal for good, because its recipe is gone, or take it without its answer arriving. You or another device may take the meal off again, and another device may move it. At any moment the sync may stop early (you are signed out, or leaving the screen cancels it) or the app may quit. One sync runs at a time; [sync-drain](../sync-drain/README.md) covers two.

| Rule | In your words | Test in `MealPlanSyncTests` |
|---|---|---|
| `RefusedMealIsNotSentAgain` | Once a refusal is saved, the meal is not sent again. | `refusedAdd` |
| `NoChangeToAMissingMeal` | A move or removal is never sent under an id the server didn't give. | `followersOfADroppedMeal`, `followersOfARemovedMeal` |
| `MissingMealDoesNotStopShopping` | A meal that isn't on the plan doesn't keep the rest of the week off the shopping list. | `refusedAdd`, `followersOfADroppedMeal` |
| `RemovedMealLeavesNothing` | Take a refused meal off, and the next sync leaves nothing of it waiting. | `removingRefusedAdd` |
| `MealShowsOnce` | A meal whose answer was lost doesn't show beside the server's copy of it, wherever that is by now. | `lostAdd`, `movedBeforeAnswer` |
| `PlanReadIsPlanShown` | With nothing left to send, reading the plan shows the meal if the server has it, where it has it, and only then. | `replayedAnswers`, `quitWhileSending` |

- `Now.cfg`: as built. Every rule holds.
- `AsOtherChanges.cfg`: a refused meal treated like any other change the server turns down, kept, retried and holding what is behind it. `RefusedMealIsNotSentAgain`, `MissingMealDoesNotStopShopping` and `RemovedMealLeavesNothing` break, which is why a refusal is a state of its own (`NativeQueuedMutation.refusal`).
- `ReadingOn.cfg`: reading the plan moves its cursor on while an answer is still missing. `MealShowsOnce` and `PlanReadIsPlanShown` break: for a day the server repeats its first answer as it was, so a meal removed since comes back, and the cursor is already past the removal. That is why a change is marked before it is sent (`NativeQueuedMutation.mayBeOnServer`), and the cursor waits for it.
- `LookingInPlace.cfg`: the server's copy of a meal without an answer is looked for only on the day it was planned for. `MealShowsOnce` breaks once another device moves it, and removing either row would remove the one meal there is. So the copy is any meal with the same contents that is new since the change was sent (`MealPlan.whileUnanswered`); meals that were there before are not taken for it, which the model has none of and `addThatNeverArrived` tests.
- `ForgettingDroppedMeals.cfg`: only the sync that dropped a meal knows that its move and removal must go too. `NoChangeToAMissingMeal` and `MissingMealDoesNotStopShopping` break when that sync stops early.

The model loses only the meal's answer. The answers to a move, a removal and shopping are kept right by the same mark.

## What stays wrong, rarely

All of these need a meal whose answer was lost, and most end when it comes.

- Another cook's identical new meal can stay hidden until then: nothing tells it from the server's copy of ours.
- So can an identical older meal, if the first read of the plan failed, the cursor was lost, or the meal was on a day not read yet and has changed since.
- If another device moves our meal and puts an identical one in its old place, removing the row you see removes the moved one.

## What the model leaves out

- **Reading the plan doesn't hold up a sync.** The server is asked outside the turn a sync takes (`NativeSyncDrainTurns`); only looking at the queue and saving take one. If a sync ran meanwhile and may have changed the plan, the answer is dropped and the plan read again, so what is saved is what one uninterrupted read would have saved, as in the model. `drainDuringSlowRead` tests it. Only a sync counts: two reads at once don't drop each other's answers (`readsAtOnce`).
- **A meal planned before the plan was ever read waits for one try at reading it** (`NativeSyncExecutionScope.holdsNewMeals`), so meals that were already there are known. Only the meal, and what needs it, waits: `slowPlanReadHoldsUpNothing`. A meal planned while such a sync runs waits too: `addDuringSyncBeforeFirstRead`.

Run it with pstack's script (it installs TLC through mise, or takes `TLA2TOOLS` and `JAVA`):

```sh
statechart MealPlanDrain.tla --config Now.cfg --view view.mjs --out /tmp/meal-plan-drain
```

One sync reaches more states than the script will chart. This is the meal's own change, drawn by hand from the model:

```mermaid
---
title: "A meal planned offline, as its change is stored"
---
stateDiagram-v2
  waiting: Waiting to send
  sent: Sent, maybe on the server
  refused: Refused, says why
  gone: Off the queue, on the plan
  nothing: Nothing left of the meal
  [*] --> waiting
  waiting --> sent: marked, then sent
  sent --> sent: no answer, sent again later
  sent --> waiting: signed out on the first try
  sent --> refused: its recipe is gone
  sent --> gone: the server answers with the meal
  sent --> nothing: the server answers that it was removed since
  refused --> nothing: you take the meal off
  gone --> nothing: the plan is read, and the meal was removed
```
