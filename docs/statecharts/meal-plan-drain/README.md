# Meal plan drain model

A [`/statechart`](https://github.com/cursor/plugins/tree/main/pstack/skills/statechart) model (TLA+, checked by TLC) of `NativeSyncEngine.bootstrapAndDrain` with `PlanAddOutcomes`, following one story: offline, you plan a meal, move it to another day and put the week on the shopping list. The server may refuse the meal for good, because its recipe is gone. You may take the meal off again at any moment, and the app may quit at any moment. One sync runs at a time; [sync-drain](../sync-drain/README.md) covers two.

| Rule | In your words | Test in `MealPlanSyncTests` |
|---|---|---|
| `RefusedMealIsNotSentAgain` | Once a refusal is saved, the meal is not sent again. | `refusedAdd` |
| `NoChangeToAMissingMeal` | A move or removal is never sent for a meal the server doesn't have. | `refusedAdd`, `removingRefusedAdd` |
| `RefusedMealDoesNotStopShopping` | A meal that can never be planned doesn't keep the rest of the week off the shopping list. | `refusedAdd` |
| `RemovedMealLeavesNothing` | Take a refused meal off, and the next sync leaves nothing of it waiting. | `removingRefusedAdd` |

- `Now.cfg`: as built. Every rule holds.
- `AsOtherChanges.cfg`: a refused meal treated like any other change the server turns down, kept, retried and holding what is behind it. Every rule but `NoChangeToAMissingMeal` breaks, which is why a refusal is a state of its own (`NativeQueuedMutation.refusal`).

Run it with pstack's script (it installs TLC through mise, or takes `TLA2TOOLS` and `JAVA`):

```sh
statechart MealPlanDrain.tla --config Now.cfg --view view.mjs --out /tmp/meal-plan-drain
```

One sync, as built (`MaxRuns = 1`):

```mermaid
---
title: "A meal planned offline whose recipe is gone"
---
stateDiagram-v2
  state "Legend" as legend {
    lg0: done
    lg1: waiting
    lg2: refused
  }
  class lg0 teal
  class lg1 blue
  class lg2 purple
  s0: Meal waiting to send, shopping waiting
  s1: Meal and its removal waiting, shopping waiting
  s2: Meal on the server's plan, shopping waiting
  s3: Removal waiting, shopping waiting
  s4: Meal says why it can't be planned, shopping waiting
  s5: Meal on the server's plan, week shopped for
  s6: Nothing left of the meal, shopping waiting
  s7: Removal waiting, week shopped for
  s8: Nothing left of the meal, week shopped for
  s9: Meal says why it can't be planned, week shopped for
  s10: Meal and its removal waiting, week shopped for
  [*] --> s0
  s0 --> s1: you take the meal off
  s0 --> s2: the server adds the meal
  s1 --> s3: the server adds the meal
  s2 --> s3: you take the meal off
  s0 --> s4: the refusal is saved
  s2 --> s5: the sync reaches the shopping
  s4 --> s6: you take the meal off
  s4 --> s1: you take the meal off
  s5 --> s7: you take the meal off
  s3 --> s7: the sync reaches the shopping
  s7 --> s8: the server removes the meal
  s4 --> s9: the sync reaches the shopping
  s9 --> s8: you take the meal off
  s9 --> s10: you take the meal off
  s6 --> s8: the sync reaches the shopping
  s1 --> s10: the sync reaches the shopping
  s10 --> s8: the sync saves what is left to send
  class s0 blue
  class s2 blue
  class s3 blue
  class s4 purple
  class s5 teal
  class s6 blue
  class s7 blue
  class s8 teal
  class s9 purple
  class s10 purple
```
