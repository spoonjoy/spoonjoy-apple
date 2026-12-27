---- MODULE WhoseChange ----
\* Ari signs in with no connection and makes a change. No sync has named the account yet. Ari may sign out, and Bo may
\* sign in on the same device. Mirrors NativeMutationQueueParking, NativeSyncStore.giveEdits and bootstrapAndDrain.
CONSTANTS
    FiledUnderSignIn,   \* the change is filed under Ari's sign-in; FALSE: under nobody, as before
    NextAccountTakesIt  \* the next account a sync names gets what is filed under nobody, as before

People == {"Ari", "Bo"}

VARIABLES
    who,     \* who is signed in: a person, or "nobody"
    named,   \* a sync has named the account
    change,  \* Ari's change is filed under: "none" (not made yet), "sign-in", "unknown", "Ari", "Bo" or "sent"
    sentAs   \* the account the server saved it for

vars == <<who, named, change, sentAs>>

\* "unknown" at the start is a change that was waiting when the app was updated.
Init == who = "nobody" /\ named = FALSE /\ change \in {"none", "unknown"} /\ sentAs = "none"

SignsIn(p) == who = "nobody" /\ who' = p /\ named' = FALSE /\ UNCHANGED <<change, sentAs>>
SignsOut == who # "nobody" /\ who' = "nobody" /\ named' = FALSE /\ UNCHANGED <<change, sentAs>>
AriMakesAChange ==
    /\ who = "Ari" /\ ~named /\ change = "none"
    /\ change' = IF FiledUnderSignIn THEN "sign-in" ELSE "unknown"
    /\ UNCHANGED <<who, named, sentAs>>
\* The sync names the account and hands over what waited for it, before it sends anything.
SyncNamesTheAccount ==
    /\ who # "nobody" /\ ~named /\ named' = TRUE
    /\ change' = IF \/ change = "sign-in" /\ who = "Ari"
                    \/ change = "unknown" /\ NextAccountTakesIt THEN who ELSE change
    /\ UNCHANGED <<who, sentAs>>
SyncSendsIt ==
    /\ named /\ change = who /\ change' = "sent" /\ sentAs' = who
    /\ UNCHANGED <<who, named>>

Next == \/ \E p \in People : SignsIn(p)
        \/ SignsOut \/ AriMakesAChange \/ SyncNamesTheAccount \/ SyncSendsIt

Spec == Init /\ [][Next]_vars

\* Rules you would agree to.
OnlyEverSentAsAri == sentAs \in {"none", "Ari"}
\* Bo's queue, which Bo's screens show, never holds it.
NeverInBosQueue == change # "Bo"
\* Once a sync has named Ari again, a change filed under Ari's sign-in is Ari's to send.
ItsMakerGetsItBack == who = "Ari" /\ named => change # "sign-in"
\* A change that was made stays until it is sent.
NeverDeleted == [][change # "none" => change' # "none"]_vars
====
