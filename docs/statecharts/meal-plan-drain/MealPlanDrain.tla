---- MODULE MealPlanDrain ----
\* Offline, you plan a meal (Add), move it to another day (Move) and put the week on the shopping list (Shop).
\* The server can refuse the meal for good: its recipe was deleted meanwhile. Later you may take the meal off again.
\* Mirrors NativeSyncEngine.bootstrapAndDrain with PlanAddOutcomes: load the queue, handle each change in order (skip it
\* if it left the queue meanwhile), save a refusal in the stored queue before going on, then write the drain's outcome
\* with queueAfterDrain. One sync at a time: the sync-drain model covers passes taking turns.
\* RememberRefusal = FALSE handles a refusal as every other change is handled when the server turns it down: kept with
\* an error, everything behind it held, and sent again by the next sync.
EXTENDS Naturals, FiniteSets

CONSTANTS MaxRuns, RememberRefusal

Changes == {"Add", "Move", "Shop", "Remove"}

VARIABLES
    queued,        \* changes in the stored queue
    refused,       \* the stored copy of Add carries the server's refusal
    pc,            \* "idle", the change being handled, "refusal" (answered, not saved yet) or "write"
    loaded,        \* the changes this sync loaded
    unsent,        \* the changes this sync will write back
    hold,          \* "none", "meal" (changes to this meal wait) or "plan" (shopping waits too)
    dropped,       \* this sync dropped the meal and what waited for it
    sawRefusal,    \* the server has refused Add at least once
    onPlan,        \* the meal is on the server's plan
    asked,         \* you asked to take the meal off
    sentAgain,     \* Add was sent after its refusal was saved
    strayMove,     \* Move was sent for a meal the server doesn't have
    whole,         \* the last sync ran to its end and every change it sent was answered
    lastLoaded,    \* the changes that sync had loaded
    runs

vars == <<queued, refused, pc, loaded, unsent, hold, dropped, sawRefusal, onPlan, asked, sentAgain, strayMove, whole, lastLoaded, runs>>

Init ==
    /\ queued = {"Add", "Move", "Shop"} /\ refused = FALSE /\ pc = "idle"
    /\ loaded = {} /\ unsent = {} /\ hold = "none" /\ dropped = FALSE
    /\ sawRefusal = FALSE /\ onPlan = FALSE /\ asked = FALSE
    /\ sentAgain = FALSE /\ strayMove = FALSE /\ whole = FALSE /\ lastLoaded = {} /\ runs = 0

After(c) == CASE c = "Add" -> "Move" [] c = "Move" -> "Shop" [] c = "Shop" -> "Remove" [] c = "Remove" -> "write"
Here(c) == pc = c /\ c \in loaded /\ c \in queued

ASyncStarts ==
    /\ pc = "idle" /\ runs < MaxRuns /\ queued # {}
    /\ pc' = "Add" /\ loaded' = queued /\ unsent' = {} /\ hold' = "none" /\ dropped' = FALSE /\ whole' = TRUE
    /\ UNCHANGED <<queued, refused, sawRefusal, onPlan, asked, sentAgain, strayMove, lastLoaded, runs>>

ChangeSkipped ==
    /\ pc \in Changes /\ (pc \notin loaded \/ pc \notin queued)
    /\ pc' = After(pc)
    /\ UNCHANGED <<queued, refused, loaded, unsent, hold, dropped, sawRefusal, onPlan, asked, sentAgain, strayMove, whole, lastLoaded, runs>>

\* A saved refusal is never sent. If you have since taken the meal off, it goes, and what waited for it.
RefusedMealIsKept ==
    /\ Here("Add") /\ refused /\ RememberRefusal
    /\ IF "Remove" \in loaded
         THEN dropped' = TRUE /\ UNCHANGED <<unsent, hold>>
         ELSE unsent' = unsent \cup {"Add"} /\ hold' = "meal" /\ UNCHANGED dropped
    /\ pc' = "Move"
    /\ UNCHANGED <<queued, refused, loaded, sawRefusal, onPlan, asked, sentAgain, strayMove, whole, lastLoaded, runs>>

Sendable == Here("Add") /\ ~(refused /\ RememberRefusal)

ServerAddsMeal ==
    /\ Sendable /\ ~sawRefusal
    /\ onPlan' = TRUE /\ queued' = queued \ {"Add"} /\ pc' = "Move"
    /\ sentAgain' = (sentAgain \/ refused)
    /\ UNCHANGED <<refused, loaded, unsent, hold, dropped, sawRefusal, asked, strayMove, whole, lastLoaded, runs>>

ServerRefusesMeal ==
    /\ Sendable
    /\ sawRefusal' = TRUE /\ sentAgain' = (sentAgain \/ refused)
    /\ IF RememberRefusal
         THEN pc' = "refusal" /\ UNCHANGED <<unsent, hold>>
         ELSE pc' = "Move" /\ unsent' = unsent \cup {"Add"} /\ hold' = "plan"
    /\ UNCHANGED <<queued, refused, loaded, dropped, onPlan, asked, strayMove, whole, lastLoaded, runs>>

\* One store step puts the refusal on the stored change. The sync then finds it as it would the next time.
RefusalIsSaved ==
    /\ pc = "refusal"
    /\ refused' = ("Add" \in queued) /\ pc' = "Add"
    /\ UNCHANGED <<queued, loaded, unsent, hold, dropped, sawRefusal, onPlan, asked, sentAgain, strayMove, whole, lastLoaded, runs>>

\* The network drops, or the server says try later: the change waits, and the week with it.
MealWaits ==
    /\ Sendable
    /\ unsent' = unsent \cup {"Add"} /\ hold' = "plan" /\ whole' = FALSE /\ pc' = "Move"
    /\ UNCHANGED <<queued, refused, loaded, dropped, sawRefusal, onPlan, asked, sentAgain, strayMove, lastLoaded, runs>>

MoveOrRemove(c) ==
    /\ Here(c)
    /\ pc' = After(c)
    /\ CASE dropped -> UNCHANGED <<queued, unsent, strayMove, onPlan>>
         [] ~dropped /\ hold # "none" -> unsent' = unsent \cup {c} /\ UNCHANGED <<queued, strayMove, onPlan>>
         [] OTHER ->
              /\ strayMove' = (strayMove \/ ~onPlan)
              /\ onPlan' = (onPlan /\ c # "Remove")
              /\ queued' = queued \ {c} /\ UNCHANGED unsent
    /\ UNCHANGED <<refused, loaded, hold, dropped, sawRefusal, asked, sentAgain, whole, lastLoaded, runs>>

HandlesMove == MoveOrRemove("Move")
HandlesRemoval == MoveOrRemove("Remove")

HandlesShopping ==
    /\ Here("Shop")
    /\ IF hold = "plan" THEN unsent' = unsent \cup {"Shop"} /\ UNCHANGED queued
                        ELSE queued' = queued \ {"Shop"} /\ UNCHANGED unsent
    /\ pc' = "Remove"
    /\ UNCHANGED <<refused, loaded, hold, dropped, sawRefusal, onPlan, asked, sentAgain, strayMove, whole, lastLoaded, runs>>

DrainWritesBack ==
    /\ pc = "write"
    /\ queued' = {c \in queued : c \notin loaded \/ c \in unsent}
    /\ refused' = (refused /\ "Add" \in queued')
    /\ lastLoaded' = loaded /\ pc' = "idle" /\ runs' = runs + 1
    /\ UNCHANGED <<loaded, unsent, hold, dropped, sawRefusal, onPlan, asked, sentAgain, strayMove, whole>>

\* removeFromMealPlan: a refused meal is discarded with what waited for it; any other gets a removal in the queue.
YouTakeTheMealOff ==
    /\ ~asked /\ asked' = TRUE
    /\ \/ refused /\ RememberRefusal /\ queued' = queued \ {"Add", "Move"} /\ refused' = FALSE
       \/ queued' = queued \cup {"Remove"} /\ UNCHANGED refused
    /\ UNCHANGED <<pc, loaded, unsent, hold, dropped, sawRefusal, onPlan, sentAgain, strayMove, whole, lastLoaded, runs>>

TheAppQuits ==
    /\ pc # "idle" /\ pc' = "idle" /\ whole' = FALSE /\ runs' = runs + 1
    /\ UNCHANGED <<queued, refused, loaded, unsent, hold, dropped, sawRefusal, onPlan, asked, sentAgain, strayMove, lastLoaded>>

Done == pc = "idle" /\ (runs >= MaxRuns \/ queued = {}) /\ UNCHANGED vars

Next ==
    \/ ASyncStarts \/ ChangeSkipped \/ RefusedMealIsKept \/ ServerAddsMeal \/ ServerRefusesMeal \/ RefusalIsSaved
    \/ MealWaits \/ HandlesMove \/ HandlesShopping \/ HandlesRemoval \/ DrainWritesBack \/ YouTakeTheMealOff
    \/ TheAppQuits \/ Done

Spec == Init /\ [][Next]_vars

\* Rules you would agree to.
Finished == pc = "idle" /\ whole
\* A meal the server has refused is not sent to it again.
RefusedMealIsNotSentAgain == ~sentAgain /\ (Finished /\ sawRefusal /\ "Add" \in queued => refused)
\* Moving or removing a meal is never sent for a meal the server doesn't have.
NoChangeToAMissingMeal == ~strayMove
\* A meal that can never be planned doesn't keep the rest of the week off the shopping list.
RefusedMealDoesNotStopShopping == (Finished /\ "Shop" \in lastLoaded) => "Shop" \notin queued
\* Once a sync has seen that you took a refused meal off, nothing about that meal is left.
RemovedMealLeavesNothing ==
    (Finished /\ sawRefusal /\ {"Add", "Remove"} \subseteq lastLoaded) => queued \cap {"Add", "Move", "Remove"} = {}
====
