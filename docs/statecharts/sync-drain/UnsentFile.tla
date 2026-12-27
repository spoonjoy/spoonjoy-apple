---- MODULE UnsentFile ----
\* You made a change with no connection, and it is saved in the file of unsent changes. The file can be shut for a while (the
\* phone is locked), or damaged for good. Mirrors FileBackedNativeSyncStore.open, which every use of the store goes through.
CONSTANTS
    OpensAgain,     \* each use tries a shut file again; FALSE: the app decides once, when it starts, as before
    KeepsDamaged,   \* a damaged file is moved aside and the app starts a new one; FALSE: the app refuses it, as before
    TellsShutApart  \* FALSE: a file that is only shut is taken for a damaged one

VARIABLES
    file,       \* the file: "good", "shut" or "damaged"
    change,     \* your change: "saved" in the file, "sent", or "aside" in a damaged file that was kept
    app,        \* "closed", "failed" (We couldn't load your kitchen) or "open"
    told,       \* the app says changes may be missing
    stuck       \* Try Again didn't open the kitchen, though the file could be read

vars == <<file, change, app, told, stuck>>

Init == file = "good" /\ change = "saved" /\ app = "closed" /\ told = FALSE /\ stuck = FALSE

PhoneLocks == app = "closed" /\ file = "good" /\ file' = "shut" /\ UNCHANGED <<change, app, told, stuck>>
PhoneUnlocks == file = "shut" /\ file' = "good" /\ UNCHANGED <<change, app, told, stuck>>
FileIsDamaged ==
    /\ app = "closed" /\ file = "good" /\ change = "saved" /\ file' = "damaged"
    /\ UNCHANGED <<change, app, told, stuck>>

Aside == /\ file' = "good" /\ told' = TRUE /\ app' = "open"
         /\ change' = IF change = "saved" THEN "aside" ELSE change

Opens ==
    \/ /\ file = "good" /\ app' = "open" /\ UNCHANGED <<file, change, told>>
    \/ /\ file = "shut" /\ TellsShutApart /\ app' = "failed" /\ UNCHANGED <<file, change, told>>
    \/ /\ file = "shut" /\ ~TellsShutApart /\ Aside
    \/ /\ file = "damaged" /\ KeepsDamaged /\ Aside
    \/ /\ file = "damaged" /\ ~KeepsDamaged /\ app' = "failed" /\ UNCHANGED <<file, change, told>>

YouOpenTheApp == app = "closed" /\ Opens /\ UNCHANGED stuck
YouTryAgain ==
    /\ app = "failed"
    /\ IF OpensAgain THEN Opens ELSE UNCHANGED <<file, change, app, told>>
    /\ stuck' = (file # "shut" /\ app' = "failed")
SyncSendsIt == app = "open" /\ change = "saved" /\ change' = "sent" /\ UNCHANGED <<file, app, told, stuck>>
YouSayOK == app = "open" /\ told /\ told' = FALSE /\ UNCHANGED <<file, change, app, stuck>>
YouCloseTheApp == app # "closed" /\ app' = "closed" /\ stuck' = FALSE /\ UNCHANGED <<file, change, told>>

Next == \/ PhoneLocks \/ PhoneUnlocks \/ FileIsDamaged \/ YouOpenTheApp \/ YouTryAgain \/ SyncSendsIt
        \/ YouSayOK \/ YouCloseTheApp

Spec == Init /\ [][Next]_vars

\* Rules you would agree to.
\* Once the file can be read, Try Again opens the kitchen; so does a file that is damaged for good.
TryAgainWorks == ~stuck
\* A change is put aside only out of a file that is damaged, and the app says so then.
OnlyDamagedIsPutAside == [][change' = "aside" /\ change # "aside" => file = "damaged" /\ told']_vars
====
