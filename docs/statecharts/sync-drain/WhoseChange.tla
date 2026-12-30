---- MODULE WhoseChange ----
\* Ari signs in, loses the connection and makes a change. No sync has named the account yet. Ari may sign out and Bo may
\* sign in on the same device at any moment, also while a sync of Ari's is still out. Mirrors
\* NativeMutationQueueParking, NativeSyncStore.giveEdits, bootstrapAndDrain and RefreshCoordinator.sessionAfterRejecting.
CONSTANTS
    FiledUnderSignIn,   \* the change is filed under Ari's sign-in; FALSE: under nobody, as before
    NextAccountTakesIt, \* the next account a sync names gets what is filed under nobody, as before
    RefusedSyncStops    \* a sync whose token is refused stops when someone else has signed in; FALSE: it carries on as them

People == {"Ari", "Bo"}
NoSync == [by |-> "nobody", token |-> "nobody", named |-> FALSE]

VARIABLES
    who,     \* who is signed in: a person, or "nobody"
    named,   \* the session knows its account
    sync,    \* the sync that is out: whose changes it may take, whose token it carries, whether the server has named it
    change,  \* Ari's change: "none" (not made yet), filed under "sign-in", "unknown", "Ari" or "Bo", "sent", or "forgotten"
    sentAs   \* the account the server saved it for

vars == <<who, named, sync, change, sentAs>>

\* "unknown" at the start is a change that was waiting when the app was updated.
Init == who = "nobody" /\ named = FALSE /\ sync = NoSync /\ change \in {"none", "unknown"} /\ sentAs = "none"

SignsIn(p) == who = "nobody" /\ who' = p /\ named' = FALSE /\ UNCHANGED <<sync, change, sentAs>>
SignsOut == who # "nobody" /\ who' = "nobody" /\ named' = FALSE /\ UNCHANGED <<sync, change, sentAs>>
\* The screen learns the account's name a moment after the session does, so a change made in between still goes under
\* the sign-in.
AriMakesAChange ==
    /\ who = "Ari" /\ change = "none"
    /\ change' \in (IF FiledUnderSignIn THEN {"sign-in"} ELSE {"unknown"}) \cup (IF named THEN {"Ari"} ELSE {})
    /\ UNCHANGED <<who, named, sync, sentAs>>

SyncStarts ==
    /\ who # "nobody" /\ sync = NoSync /\ sync' = [by |-> who, token |-> who, named |-> FALSE]
    /\ UNCHANGED <<who, named, change, sentAs>>
\* The server refuses the token, so the sync asks for the session that is stored now.
ServerRefusesIt ==
    /\ sync # NoSync /\ sync.token # who
    /\ sync' = IF RefusedSyncStops \/ who = "nobody" THEN NoSync ELSE [sync EXCEPT !.token = who]
    /\ UNCHANGED <<who, named, change, sentAs>>
\* The server names the account of the token. The sync hands over what waited for it, before it sends anything. The name is
\* remembered only for the session the sync ran with.
SyncNamesTheAccount ==
    /\ sync # NoSync /\ ~sync.named /\ sync' = [sync EXCEPT !.named = TRUE]
    /\ named' = (named \/ who = sync.token)
    /\ change' = IF \/ change = "sign-in" /\ sync.by = "Ari"
                    \/ change = "unknown" /\ NextAccountTakesIt THEN sync.token ELSE change
    /\ UNCHANGED <<who, sentAs>>
\* A sync sends what is in the queue of the person it started for.
SyncSendsIt ==
    /\ sync.named /\ change = sync.by /\ change' = "sent" /\ sentAs' = sync.token
    /\ UNCHANGED <<who, named, sync>>
SyncEnds == sync # NoSync /\ sync' = NoSync /\ UNCHANGED <<who, named, change, sentAs>>
\* Every time the kitchen of a named account is shown, it takes what is still under its sign-in.
ShowsTheKitchen ==
    /\ named /\ who = "Ari" /\ change = "sign-in" /\ change' = "Ari"
    /\ UNCHANGED <<who, named, sync, sentAs>>
\* The account is deleted, or signed out everywhere: this device forgets what is that person's.
RevokedEverywhere ==
    /\ who # "nobody" /\ who' = "nobody" /\ named' = FALSE /\ sync' = NoSync
    /\ change' = IF \/ change = "sign-in" /\ who = "Ari"
                    \/ change = who THEN "forgotten" ELSE change
    /\ UNCHANGED sentAs

Next == \/ \E p \in People : SignsIn(p)
        \/ SignsOut \/ AriMakesAChange \/ SyncStarts \/ ServerRefusesIt \/ SyncNamesTheAccount \/ SyncSendsIt \/ SyncEnds
        \/ ShowsTheKitchen \/ RevokedEverywhere

Spec == Init /\ [][Next]_vars /\ WF_vars(ShowsTheKitchen)

\* Rules you would agree to.
OnlyEverSentAsAri == sentAs \in {"none", "Ari"}
\* Bo's queue, which Bo's screens show, never holds it.
NeverInBosQueue == change # "Bo"
\* While Ari is signed in and named, a change under Ari's sign-in soon shows as Ari's.
ItsMakerGetsItBack ==
    (who = "Ari" /\ named /\ change = "sign-in") ~> (change # "sign-in" \/ who # "Ari")
\* A change that was made stays until it is sent, or until Ari's own account is ended everywhere.
NeverDeleted == [][/\ change # "none" => change' # "none"
                   /\ change' = "forgotten" => change = "forgotten" \/ who = "Ari"]_vars
====
