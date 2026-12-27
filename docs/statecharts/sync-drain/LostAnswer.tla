---- MODULE LostAnswer ----
\* You changed a recipe's title, and something else about the recipe changed on the web. The server turns the edit down, and
\* the app sends it again on top of the newer version. The connection can drop at any moment, and you can take the edit back.
\* Mirrors NativeSyncEngine.send, URLSessionNativeSyncTransport.recipeEditConflictResult and the server's rule for change
\* IDs: the same request again gets the same answer, a different one under the same ID is refused.
EXTENDS Naturals

CONSTANTS
    MaxVersion,     \* how far changes elsewhere can take the recipe
    SaveFirst       \* the edit is saved on top of the newer version, if it is still queued, and then sent again;
                    \* FALSE: it is sent again and the queue keeps the edit as it was, as before

None == MaxVersion + 5

VARIABLES
    version,        \* the recipe's version on the server
    edit,           \* on the phone: "queued", "done" or "takenBack"
    base,           \* the version the queued edit goes on top of
    pc,             \* the sync: "idle", "sent", "turnedDown", "sentAgain" or "saved" (the phone hasn't heard)
    sending,        \* the version the edit goes on top of in the request, which is what makes two requests differ
    newest,         \* the version the server named when it turned the edit down
    taken,          \* `sending` of the request the server took, or None
    refused,        \* the phone says the server turned your change down
    sentTooLate     \* the edit was sent again after you took it back

vars == <<version, edit, base, pc, sending, newest, taken, refused, sentTooLate>>

Init ==
    /\ version = 1 /\ edit = "queued" /\ base = 0 /\ pc = "idle" /\ sending = 0 /\ newest = 0
    /\ taken = None /\ refused = FALSE /\ sentTooLate = FALSE

ChangedElsewhere ==
    /\ version < MaxVersion /\ version' = version + 1
    /\ UNCHANGED <<edit, base, pc, sending, newest, taken, refused, sentTooLate>>

SyncStarts ==
    /\ pc = "idle" /\ edit = "queued" /\ pc' = "sent" /\ sending' = base
    /\ UNCHANGED <<version, edit, base, newest, taken, refused, sentTooLate>>

ServerSavesIt ==
    /\ pc \in {"sent", "sentAgain"} /\ taken = None /\ sending = version
    /\ taken' = sending /\ version' = version + 1 /\ pc' = "saved"
    /\ UNCHANGED <<edit, base, sending, newest, refused, sentTooLate>>

ServerAnswersARepeat ==
    /\ pc \in {"sent", "sentAgain"} /\ taken = sending /\ pc' = "saved"
    /\ UNCHANGED <<version, edit, base, sending, newest, taken, refused, sentTooLate>>

ServerKnowsTheChangeID ==
    /\ pc \in {"sent", "sentAgain"} /\ taken # None /\ taken # sending
    /\ pc' = "idle" /\ refused' = (edit = "queued")
    /\ UNCHANGED <<version, edit, base, sending, newest, taken, sentTooLate>>

\* The second time in one sync, the edit waits for the next one.
ServerTurnsItDown ==
    /\ pc \in {"sent", "sentAgain"} /\ taken = None /\ sending # version
    /\ pc' = IF pc = "sent" THEN "turnedDown" ELSE "idle"
    /\ newest' = version
    /\ UNCHANGED <<version, edit, base, sending, taken, refused, sentTooLate>>

SentAgain ==
    /\ pc = "turnedDown" /\ (SaveFirst => edit = "queued")
    /\ pc' = "sentAgain" /\ sending' = newest
    /\ base' = IF SaveFirst THEN newest ELSE base
    /\ sentTooLate' = (edit = "takenBack")
    /\ UNCHANGED <<version, edit, newest, taken, refused>>

NotSentAgain ==
    /\ pc = "turnedDown" /\ SaveFirst /\ edit = "takenBack" /\ pc' = "idle"
    /\ UNCHANGED <<version, edit, base, sending, newest, taken, refused, sentTooLate>>

PhoneHearsItIsSaved ==
    /\ pc = "saved" /\ pc' = "idle"
    /\ edit' = IF edit = "queued" THEN "done" ELSE edit
    /\ refused' = FALSE
    /\ UNCHANGED <<version, base, sending, newest, taken, sentTooLate>>

ConnectionDrops ==
    /\ pc \in {"sent", "sentAgain", "saved"} /\ pc' = "idle"
    /\ UNCHANGED <<version, edit, base, sending, newest, taken, refused, sentTooLate>>

\* Discarding it, or settling a clash, which makes a new edit (ClashingEdit.tla).
YouTakeItBack ==
    /\ edit = "queued" /\ edit' = "takenBack" /\ refused' = FALSE
    /\ UNCHANGED <<version, base, pc, sending, newest, taken, sentTooLate>>

NothingLeftToDo ==
    /\ pc = "idle" /\ edit # "queued" /\ UNCHANGED vars

Next ==
    \/ ChangedElsewhere \/ SyncStarts \/ ServerSavesIt \/ ServerAnswersARepeat \/ ServerKnowsTheChangeID
    \/ ServerTurnsItDown \/ SentAgain \/ NotSentAgain \/ PhoneHearsItIsSaved \/ ConnectionDrops \/ YouTakeItBack
    \/ NothingLeftToDo

Spec == Init /\ [][Next]_vars

\* Rules you would agree to.
\* The app never says the server turned down a change that the server saved.
SavedIsNotRefused == ~refused
\* The next sync sends a saved edit exactly as the server took it, so the server answers it as saved.
SavedIsRepeatedExactly == (taken # None /\ edit = "queued") => base = taken
\* An edit leaves the queue as done only once the server has it.
DoneIsSaved == edit = "done" => taken # None
\* An edit you took back isn't sent again.
TakenBackIsNotSentAgain == ~sentTooLate
====
