---- MODULE ClashingEdit ----
\* You renamed a recipe, it was renamed elsewhere too, and the app asks which name to keep. Every sync sends the held edit
\* again, so the server can take it while the banner still asks.
\* Mirrors NativeSyncEngine.bootstrapAndDrain, NativeRecipeEdit.merged(with:) and
\* NativeLiveAppStore.resolveRecipeEditConflict. One sync at a time: passes take turns (NewRecipeDrain.tla).
EXTENDS Naturals

CONSTANTS
    MaxChanges,         \* how often the recipe is renamed elsewhere after the clash
    ChoiceIsANewEdit    \* your choice is a new edit that says what you chose; FALSE: the held edit is rewritten under the
                        \* same change ID, or removed when that leaves nothing to send, as before

VARIABLES
    server,     \* the name on the server: "opened" (as you first saw it), "mine", "theirs" or "newer"
    changes,
    held,       \* the held edit is in the saved queue
    taken,      \* the server has taken the held edit's change ID
    pc,         \* the sync: "idle", "sending" the held edit, "answered" (taken, and the phone hasn't heard),
                \* "rest" (sending other changes)
    asks,       \* the banner asks which name to keep
    choice,     \* "none", "mine" or "theirs"
    settled     \* the edit your choice made: "none", "queued", "done" or "refused"

vars == <<server, changes, held, taken, pc, asks, choice, settled>>

Init ==
    /\ server = "theirs" /\ changes = 0 /\ held = TRUE /\ taken = FALSE
    /\ pc = "idle" /\ asks = TRUE /\ choice = "none" /\ settled = "none"

\* Once your choice is sent, a later change elsewhere is a story of its own.
RenamedElsewhere ==
    /\ changes < MaxChanges /\ ~taken /\ settled \in {"none", "queued"}
    /\ changes' = changes + 1
    /\ \E name \in {"opened", "newer"} : name # server /\ server' = name
    /\ UNCHANGED <<held, taken, pc, asks, choice, settled>>

\* Left out: the held edit sent once more after its answer was lost.
SyncStarts ==
    /\ pc = "idle" /\ held /\ ~taken /\ pc' = "sending"
    /\ UNCHANGED <<server, changes, held, taken, asks, choice, settled>>

ServerTakesTheHeldEdit ==
    /\ pc = "sending" /\ server = "opened"
    /\ server' = "mine" /\ taken' = TRUE /\ pc' = "answered"
    /\ UNCHANGED <<changes, held, asks, choice, settled>>

ServerTurnsItDown ==
    /\ pc = "sending" /\ server # "opened" /\ pc' = "rest"
    /\ UNCHANGED <<server, changes, held, taken, asks, choice, settled>>

\* The phone takes the edit off the queue by its change ID, and with it a choice saved under that ID.
PhoneHearsItWasTaken ==
    /\ pc = "answered" /\ held' = FALSE /\ pc' = "rest"
    /\ settled' = IF settled = "queued" /\ ~ChoiceIsANewEdit THEN "done" ELSE settled
    /\ UNCHANGED <<server, changes, taken, asks, choice>>

TheAnswerIsLost ==
    /\ pc = "answered" /\ pc' = "idle"
    /\ UNCHANGED <<server, changes, held, taken, asks, choice, settled>>

SyncEnds ==
    /\ pc = "rest" /\ pc' = "idle" /\ asks' = held
    /\ UNCHANGED <<server, changes, held, taken, choice, settled>>

YouChoose ==
    /\ asks /\ asks' = FALSE /\ choice' \in {"mine", "theirs"} /\ held' = FALSE
    /\ settled' = IF ChoiceIsANewEdit THEN "queued"
                  ELSE IF held /\ choice' = "mine" THEN "queued" ELSE "done"
    /\ UNCHANGED <<server, changes, taken, pc>>

\* It goes on top of the name you saw. The saved name you chose replaces only yours.
YourChoiceIsSent ==
    /\ pc = "idle" /\ settled = "queued" /\ (ChoiceIsANewEdit \/ ~taken)
    /\ (choice = "mine" => server \in {"mine", "theirs"})
    /\ server' = IF choice = "mine" THEN "mine" ELSE IF server = "mine" THEN "theirs" ELSE server
    /\ settled' = "done"
    /\ UNCHANGED <<changes, held, taken, pc, asks, choice>>

ServerKnowsTheChangeID ==
    /\ pc = "idle" /\ settled = "queued" /\ ~ChoiceIsANewEdit /\ taken
    /\ settled' = "refused"
    /\ UNCHANGED <<server, changes, held, taken, pc, asks, choice>>

\* You kept your name, and the recipe has a name you haven't seen: the app asks again.
YourChoiceClashes ==
    /\ pc = "idle" /\ settled = "queued" /\ choice = "mine" /\ server \notin {"mine", "theirs"}
    /\ settled' = "none" /\ choice' = "none" /\ held' = TRUE /\ taken' = FALSE /\ asks' = TRUE
    /\ UNCHANGED <<server, changes, pc>>

NothingLeftToDo ==
    /\ pc = "idle" /\ ~asks /\ settled # "queued" /\ UNCHANGED vars

Next ==
    \/ RenamedElsewhere \/ SyncStarts \/ ServerTakesTheHeldEdit \/ ServerTurnsItDown \/ PhoneHearsItWasTaken
    \/ TheAnswerIsLost \/ SyncEnds \/ YouChoose
    \/ YourChoiceIsSent \/ ServerKnowsTheChangeID \/ YourChoiceClashes \/ NothingLeftToDo

Spec == Init /\ [][Next]_vars

\* Rules you would agree to.
\* Once your choice has gone through, the recipe doesn't have the name you turned away.
YourChoiceStands == (pc = "idle" /\ settled = "done") => (choice = "mine" <=> server = "mine")
\* Your choice isn't refused because the server had already taken the edit you were asked about.
YourChoiceIsNotRefused == settled # "refused"
\* A held edit asks until you choose.
AsksUntilYouChoose == (pc = "idle" /\ held) => asks
====
