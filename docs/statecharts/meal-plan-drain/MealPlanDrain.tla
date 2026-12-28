---- MODULE MealPlanDrain ----
\* Offline, you plan a meal (Add), move it to another day (Move) and put the week on the shopping list (Shop).
\* The server can refuse the meal for good: its recipe was deleted meanwhile. Later you may take the meal off again,
\* here or on another device, which may also move it. The server can also take the meal without its answer arriving.
\* Mirrors NativeSyncEngine.bootstrapAndDrain and MealPlanSync: load the queue, handle each change in order (skip it if
\* it left the queue meanwhile), mark a change before it is sent, save a refusal before going on, then write the drain's
\* outcome with queueAfterDrain. Reading the plan takes turns with that. One sync at a time: the sync-drain model covers
\* passes taking turns.
\* Each switch is FALSE for the way it is not built:
\* RememberRefusal: a refusal is handled as for every other change, kept with an error, holding what is behind it.
\* AskAgainFromBefore: reading moves the cursor on, and shows the copy it read, while an answer is still missing.
\* FindMovedCopy: the server's copy of a meal without an answer is looked for only where the meal was planned.
\* NeverSendLocalID: only the drain that dropped the meal knows that its move and removal must go too.
EXTENDS Naturals, FiniteSets

CONSTANTS MaxRuns, RememberRefusal, AskAgainFromBefore, FindMovedCopy, NeverSendLocalID

Changes == {"Add", "Move", "Shop", "Remove"}

VARIABLES
    queued,        \* changes in the stored queue
    refused,       \* the stored copy of Add carries the server's refusal
    marked,        \* the stored copy of Add says the server may have it
    named,         \* the stored Move and Remove carry the server's id for the meal
    pc,            \* "idle", the change being handled, "sending", "refusal" (answered, not saved yet) or "write"
    loaded,        \* the changes this sync loaded
    unsent,        \* the changes this sync will write back
    hold,          \* "none", "meal" (changes to this meal wait) or "plan" (shopping waits too)
    dropped,       \* this sync dropped the meal and what waited for it
    outcome,       \* what the write does to the saved copy: "same", "add", "move" or "remove" the meal
    sawRefusal,    \* the server has refused Add at least once
    meal,          \* on the server: "never", "on" the plan, or "off" it again
    elsewhere,     \* another device moved it to a day you didn't choose
    recorded,      \* the server still has its answer to Add, and gives it again as it was
    changes,       \* how often the server's plan changed
    cursor,        \* how many of those changes this device has read
    saved,         \* the meal, as the server has it, is in this device's copy
    savedElsewhere, \* and this device's copy has it there
    read,          \* the plan was read just now
    asked,         \* you asked to take the meal off
    sentAgain,     \* Add was sent after its refusal was saved
    stray,         \* Move or Remove was sent under an id the server never gave
    whole,         \* the last sync ran to its end and every change it sent was answered
    lastLoaded,    \* the changes that sync had loaded
    runs

server == <<meal, elsewhere, recorded, changes>>
copy == <<cursor, saved, savedElsewhere>>
drain == <<loaded, unsent, hold, dropped, outcome>>
notes == <<sawRefusal, asked, sentAgain, stray, lastLoaded, runs>>
vars == <<queued, refused, marked, named, pc, drain, server, copy, read, notes, whole>>

Init ==
    /\ queued = {"Add", "Move", "Shop"} /\ refused = FALSE /\ marked = FALSE /\ named = FALSE /\ pc = "idle"
    /\ loaded = {} /\ unsent = {} /\ hold = "none" /\ dropped = FALSE /\ outcome = "same"
    /\ elsewhere = FALSE /\ savedElsewhere = FALSE
    /\ sawRefusal = FALSE /\ meal = "never" /\ recorded = FALSE /\ changes = 0 /\ cursor = 0 /\ saved = FALSE
    /\ read = FALSE /\ asked = FALSE /\ sentAgain = FALSE /\ stray = FALSE /\ whole = FALSE /\ lastLoaded = {} /\ runs = 0

After(c) == CASE c = "Add" -> "Move" [] c = "Move" -> "Shop" [] c = "Shop" -> "Remove" [] c = "Remove" -> "write"
Here(c) == pc = c /\ c \in loaded /\ c \in queued

ASyncStarts ==
    /\ pc = "idle" /\ runs < MaxRuns /\ queued # {}
    /\ pc' = "Add" /\ loaded' = queued /\ unsent' = {} /\ hold' = "none" /\ dropped' = FALSE /\ outcome' = "same"
    /\ whole' = TRUE /\ read' = FALSE
    /\ UNCHANGED <<queued, refused, marked, named, server, copy, notes>>

ChangeSkipped ==
    /\ pc \in Changes /\ (pc \notin loaded \/ pc \notin queued)
    /\ pc' = After(pc)
    /\ UNCHANGED <<queued, refused, marked, named, drain, server, copy, read, notes, whole>>

\* A saved refusal is never sent. If you have since taken the meal off, it goes, and what waited for it.
RefusedMealIsKept ==
    /\ Here("Add") /\ refused /\ RememberRefusal
    /\ IF "Remove" \in loaded
         THEN dropped' = TRUE /\ UNCHANGED <<unsent, hold>>
         ELSE unsent' = unsent \cup {"Add"} /\ hold' = "meal" /\ UNCHANGED dropped
    /\ pc' = "Move"
    /\ UNCHANGED <<queued, refused, marked, named, loaded, outcome, server, copy, read, notes, whole>>

\* One store step marks the change, then it is sent.
MealIsMarked ==
    /\ Here("Add") /\ ~(refused /\ RememberRefusal)
    /\ marked' = TRUE /\ pc' = "sending"
    /\ UNCHANGED <<queued, refused, named, drain, server, copy, read, notes, whole>>

Sending == pc = "sending"
Took == IF meal = "never" THEN meal' = "on" /\ recorded' = TRUE /\ changes' = changes + 1 /\ UNCHANGED elsewhere ELSE UNCHANGED server

\* A repeat within a day gets the first answer again, with the meal in it even if it has been removed since. After that
\* the server says how the meal is now.
ServerAddsMeal ==
    /\ Sending /\ (meal = "never" => ~sawRefusal)
    /\ Took
    /\ queued' = queued \ {"Add"} /\ marked' = FALSE /\ pc' = "Move" /\ sentAgain' = (sentAgain \/ refused)
    /\ IF meal = "off" /\ ~recorded
         THEN dropped' = TRUE /\ UNCHANGED <<named, outcome>>
         ELSE named' = TRUE /\ outcome' = "add" /\ UNCHANGED dropped
    /\ UNCHANGED <<refused, loaded, unsent, hold, copy, read, sawRefusal, asked, stray, lastLoaded, runs, whole>>

ServerRefusesMeal ==
    /\ Sending /\ meal = "never"
    /\ sawRefusal' = TRUE /\ sentAgain' = (sentAgain \/ refused)
    /\ IF RememberRefusal
         THEN pc' = "refusal" /\ UNCHANGED <<unsent, hold, marked>>
         ELSE pc' = "Move" /\ unsent' = unsent \cup {"Add"} /\ hold' = "plan" /\ marked' = FALSE
    /\ UNCHANGED <<queued, refused, named, loaded, dropped, outcome, server, copy, read, asked, stray, lastLoaded, runs, whole>>

\* One store step puts the refusal on the stored change. The sync then finds it as it would the next time.
RefusalIsSaved ==
    /\ pc = "refusal"
    /\ refused' = ("Add" \in queued) /\ marked' = FALSE /\ pc' = "Add"
    /\ UNCHANGED <<queued, named, drain, server, copy, read, notes, whole>>

\* The network drops before or after the server took the meal: the change waits, and the week with it.
Waits == unsent' = unsent \cup {"Add"} /\ hold' = "plan" /\ whole' = FALSE /\ pc' = "Move"
MealNeverArrives ==
    /\ Sending /\ Waits
    /\ UNCHANGED <<queued, refused, marked, named, loaded, dropped, outcome, server, copy, read, notes>>
AnswerIsLost ==
    /\ Sending /\ (meal = "never" => ~sawRefusal) /\ Took /\ Waits
    /\ UNCHANGED <<queued, refused, marked, named, loaded, dropped, outcome, copy, read, notes>>

\* You are signed out (401), or leaving the screen cancels the sync: this change and the rest go back as they are.
SyncStopsEarly ==
    /\ pc \in Changes \cup {"sending"}
    /\ LET rest == CASE pc \in {"Add", "sending"} -> Changes [] pc = "Move" -> {"Move", "Shop", "Remove"}
                     [] pc = "Shop" -> {"Shop", "Remove"} [] pc = "Remove" -> {"Remove"}
       IN unsent' = unsent \cup (rest \cap loaded)
    /\ whole' = FALSE /\ pc' = "write"
    /\ UNCHANGED <<queued, refused, marked, named, loaded, hold, dropped, outcome, server, copy, read, notes>>

\* Without the server's id, a change waits while the meal does, and otherwise goes.
Unnamed(c) ==
    IF "Add" \in unsent THEN unsent' = unsent \cup {c} ELSE UNCHANGED unsent
MoveOrRemove(c) ==
    /\ Here(c) /\ pc' = After(c)
    /\ \/ /\ ~named /\ (NeverSendLocalID \/ dropped \/ hold # "none")
          /\ IF dropped THEN UNCHANGED unsent ELSE Unnamed(c)
          /\ UNCHANGED <<queued, stray, server, outcome, hold>>
       \/ /\ ~named /\ ~(NeverSendLocalID \/ dropped \/ hold # "none")
          /\ stray' = TRUE /\ unsent' = unsent \cup {c} /\ hold' = "plan"
          /\ UNCHANGED <<queued, server, outcome>>
       \/ /\ named
          /\ queued' = queued \ {c}
          /\ IF meal = "on"
               THEN /\ meal' = (IF c = "Remove" THEN "off" ELSE "on") /\ elsewhere' = FALSE
                    /\ changes' = changes + 1 /\ UNCHANGED recorded
               ELSE UNCHANGED server
          /\ outcome' = CASE c = "Remove" -> "remove" [] outcome = "add" -> "add" [] OTHER -> "move"
          /\ UNCHANGED <<unsent, stray, hold>>
    /\ UNCHANGED <<refused, marked, named, loaded, dropped, copy, read, sawRefusal, asked, sentAgain, lastLoaded, runs, whole>>

HandlesMove == MoveOrRemove("Move")
HandlesRemoval == MoveOrRemove("Remove")

HandlesShopping ==
    /\ Here("Shop")
    /\ IF hold = "plan" THEN unsent' = unsent \cup {"Shop"} /\ UNCHANGED queued
                        ELSE queued' = queued \ {"Shop"} /\ UNCHANGED unsent
    /\ pc' = "Remove"
    /\ UNCHANGED <<refused, marked, named, loaded, hold, dropped, outcome, server, copy, read, notes, whole>>

DrainWritesBack ==
    /\ pc = "write"
    /\ queued' = {c \in queued : c \notin loaded \/ c \in unsent}
    /\ refused' = (refused /\ "Add" \in queued') /\ marked' = (marked /\ "Add" \in queued')
    /\ saved' = CASE outcome = "add" -> TRUE [] outcome = "remove" -> FALSE [] OTHER -> saved
    /\ savedElsewhere' = (savedElsewhere /\ outcome = "same")
    /\ lastLoaded' = loaded /\ pc' = "idle" /\ runs' = runs + 1
    /\ UNCHANGED <<named, drain, server, cursor, read, sawRefusal, asked, sentAgain, stray, whole>>

\* The server says how a meal is now if it changed after the cursor.
YouReadThePlan ==
    /\ pc = "idle" /\ ~read /\ read' = TRUE
    /\ saved' = IF cursor < changes THEN meal = "on" ELSE saved
    /\ savedElsewhere' = IF cursor < changes THEN meal = "on" /\ elsewhere ELSE savedElsewhere
    /\ cursor' = IF AskAgainFromBefore /\ marked THEN cursor ELSE changes
    /\ UNCHANGED <<queued, refused, marked, named, pc, drain, server, notes, whole>>

\* removeFromMealPlan: a refused meal is discarded with what waited for it; any other gets a removal in the queue.
YouTakeTheMealOff ==
    /\ ~asked /\ asked' = TRUE /\ read' = FALSE
    /\ \/ refused /\ RememberRefusal /\ queued' = queued \ {"Add", "Move"} /\ refused' = FALSE
       \/ queued' = queued \cup {"Remove"} /\ UNCHANGED refused
    /\ UNCHANGED <<marked, named, pc, drain, server, copy, sawRefusal, sentAgain, stray, lastLoaded, runs, whole>>

AnotherDeviceRemovesIt ==
    /\ meal = "on" /\ meal' = "off" /\ elsewhere' = FALSE /\ changes' = changes + 1 /\ read' = FALSE
    /\ UNCHANGED <<queued, refused, marked, named, pc, drain, recorded, copy, notes, whole>>

AnotherDeviceMovesIt ==
    /\ meal = "on" /\ ~elsewhere /\ elsewhere' = TRUE /\ changes' = changes + 1 /\ read' = FALSE
    /\ UNCHANGED <<queued, refused, marked, named, pc, drain, meal, recorded, copy, notes, whole>>

ADayPasses ==
    /\ pc = "idle" /\ recorded /\ recorded' = FALSE
    /\ UNCHANGED <<queued, refused, marked, named, pc, drain, meal, elsewhere, changes, copy, read, notes, whole>>

TheAppQuits ==
    /\ pc # "idle" /\ pc' = "idle" /\ whole' = FALSE /\ runs' = runs + 1
    /\ UNCHANGED <<queued, refused, marked, named, drain, server, copy, read, sawRefusal, asked, sentAgain, stray, lastLoaded>>

Done == pc = "idle" /\ (runs >= MaxRuns \/ queued = {}) /\ UNCHANGED vars

Next ==
    \/ ASyncStarts \/ ChangeSkipped \/ RefusedMealIsKept \/ MealIsMarked \/ ServerAddsMeal \/ ServerRefusesMeal
    \/ RefusalIsSaved \/ MealNeverArrives \/ AnswerIsLost \/ SyncStopsEarly \/ HandlesMove \/ HandlesShopping
    \/ HandlesRemoval \/ DrainWritesBack \/ YouReadThePlan \/ YouTakeTheMealOff \/ AnotherDeviceRemovesIt
    \/ AnotherDeviceMovesIt \/ ADayPasses \/ TheAppQuits \/ Done

Spec == Init /\ [][Next]_vars

\* Rules you would agree to.
Finished == pc = "idle" /\ whole
\* A meal the server has refused is not sent to it again.
RefusedMealIsNotSentAgain == ~sentAgain /\ (Finished /\ sawRefusal /\ "Add" \in queued => refused)
\* Moving or removing a meal is never sent under an id the server didn't give.
NoChangeToAMissingMeal == ~stray
\* A meal that isn't on the plan doesn't keep the rest of the week off the shopping list.
MissingMealDoesNotStopShopping == (Finished /\ "Shop" \in lastLoaded) => "Shop" \notin queued
\* Once a sync has seen that you took a refused meal off, nothing about that meal is left.
RemovedMealLeavesNothing ==
    (Finished /\ sawRefusal /\ {"Add", "Remove"} \subseteq lastLoaded) => queued \cap {"Add", "Move", "Remove"} = {}
\* The meal never shows as both the copy waiting here and the one read from the server.
MealShowsOnce ==
    ~("Add" \in queued /\ saved /\ ~(AskAgainFromBefore /\ marked /\ (FindMovedCopy \/ ~savedElsewhere)))
\* With nothing left to send, reading the plan shows the meal if the server has it, where it has it, and only then.
PlanReadIsPlanShown ==
    (read /\ pc = "idle" /\ queued = {}) => ((saved <=> meal = "on") /\ (saved => (savedElsewhere <=> elsewhere)))
====
