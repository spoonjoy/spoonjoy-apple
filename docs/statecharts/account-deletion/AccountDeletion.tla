---- MODULE AccountDeletion ----
\* Ari asks to delete his account, and Bea can sign in on the same device before the server's answer arrives. Each cook
\* can leave one edit waiting to send, and a sync started for one cook can still be running when the other signs in.
\* Mirrors NativeSyncStore.apply, enterScope, forgetAccount and NativeLiveAppStore.leaveDeletedAccount.
CONSTANTS
    WipesOnlyTheirs,  \* the answer removes what is kept for the deleted account, not whatever the device has
    RefusesLatePages  \* the store saves nothing more for an account once it is deleted

Cooks == {"ari", "bea"}

VARIABLES
    user,     \* who is signed in, or "nobody"
    scope,    \* whose kitchen and edits the store serves
    kitchen,  \* whose recipes the store has saved, or "nobody"
    active,   \* unsent edits of the scope, each named for its cook
    parked,   \* unsent edits kept aside, by cook
    made,     \* edits made so far
    sent,     \* edits the server has
    syncing,  \* whose sync is running, or "nobody"
    paged,    \* that sync has saved its page and is sending edits
    deletion  \* "none", "asked", "done" on the server, "answered" on the device

vars == <<user, scope, kitchen, active, parked, made, sent, syncing, paged, deletion>>

Init ==
    /\ user = "ari" /\ scope = "ari" /\ kitchen = "ari"
    /\ active = {} /\ parked = [c \in Cooks |-> {}]
    /\ made = {} /\ sent = {}
    /\ syncing = "nobody" /\ paged = FALSE /\ deletion = "none"

\* enterScope: leaving a scope parks its edits and drops its kitchen.
ActiveIn(c) == IF c = scope THEN active ELSE parked[c]
ParkedIn(c) == IF c = scope THEN parked ELSE [parked EXCEPT ![scope] = @ \cup active, ![c] = {}]
KitchenIn(c) == IF c = scope THEN kitchen ELSE "nobody"

ACookQueuesAnEdit ==
    /\ user # "nobody" /\ user \notin made
    /\ made' = made \cup {user} /\ scope' = user
    /\ active' = ActiveIn(user) \cup {user} /\ parked' = ParkedIn(user) /\ kitchen' = KitchenIn(user)
    /\ UNCHANGED <<user, sent, syncing, paged, deletion>>

ACookSignsOut ==
    /\ user # "nobody" /\ user' = "nobody"
    /\ UNCHANGED <<scope, kitchen, active, parked, made, sent, syncing, paged, deletion>>

ACookSignsIn ==
    /\ \E c \in Cooks \ {user} : (c = "ari" => deletion \in {"none", "asked"}) /\ user' = c
    /\ UNCHANGED <<scope, kitchen, active, parked, made, sent, syncing, paged, deletion>>

ASyncStarts ==
    /\ user # "nobody" /\ syncing = "nobody"
    /\ syncing' = user /\ paged' = FALSE
    /\ UNCHANGED <<user, scope, kitchen, active, parked, made, sent, deletion>>

\* The server may have read the page before it deleted the account.
ASyncSavesItsPage ==
    /\ syncing # "nobody" /\ ~paged
    /\ ~(RefusesLatePages /\ syncing = "ari" /\ deletion = "answered")
    /\ scope' = syncing /\ kitchen' = syncing /\ paged' = TRUE
    /\ active' = ActiveIn(syncing) /\ parked' = ParkedIn(syncing)
    /\ UNCHANGED <<user, made, sent, syncing, deletion>>

TheServerTakesAnEdit ==
    /\ paged /\ scope = syncing
    /\ syncing = "ari" => deletion \in {"none", "asked"}
    /\ \E e \in active : active' = active \ {e} /\ sent' = sent \cup {e}
    /\ UNCHANGED <<user, scope, kitchen, parked, made, syncing, paged, deletion>>

\* Finished, cut off, or refused.
TheSyncEnds ==
    /\ syncing # "nobody" /\ syncing' = "nobody" /\ paged' = FALSE
    /\ UNCHANGED <<user, scope, kitchen, active, parked, made, sent, deletion>>

AriAsksToDelete ==
    /\ user = "ari" /\ deletion = "none" /\ deletion' = "asked"
    /\ UNCHANGED <<user, scope, kitchen, active, parked, made, sent, syncing, paged>>

TheServerDeletesTheAccount ==
    /\ deletion = "asked" /\ deletion' = "done"
    /\ UNCHANGED <<user, scope, kitchen, active, parked, made, sent, syncing, paged>>

TheAnswerArrives ==
    /\ deletion = "done" /\ deletion' = "answered"
    /\ IF WipesOnlyTheirs
       THEN /\ user' = IF user = "ari" THEN "nobody" ELSE user
            /\ active' = IF scope = "ari" THEN {} ELSE active
            /\ kitchen' = IF scope = "ari" THEN "nobody" ELSE kitchen
            /\ parked' = [parked EXCEPT !["ari"] = {}]
       ELSE /\ user' = "nobody" /\ active' = {} /\ kitchen' = "nobody" /\ UNCHANGED parked
    /\ UNCHANGED <<scope, made, sent, syncing, paged>>

Next ==
    \/ ACookQueuesAnEdit \/ ACookSignsOut \/ ACookSignsIn \/ ASyncStarts \/ ASyncSavesItsPage \/ TheServerTakesAnEdit
    \/ TheSyncEnds \/ AriAsksToDelete \/ TheServerDeletesTheAccount \/ TheAnswerArrives
Spec == Init /\ [][Next]_vars

\* Rules you would agree to.
BeasEditIsKept == "bea" \in made => "bea" \in active \cup parked["ari"] \cup parked["bea"] \cup sent
NothingOfADeletedAccountIsLeft ==
    deletion = "answered" => kitchen # "ari" /\ "ari" \notin active \cup parked["ari"] \cup parked["bea"]
TheAnswerSignsOutOnlyAri == [][user = "bea" /\ deletion' # deletion => user' = "bea"]_vars
====
