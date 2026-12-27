---- MODULE UnreadableChange ----
\* Three saved changes, in the order they were made: U files a recipe under tags but can no longer be read (an older
\* build opened a newer one's queue), Other changes another recipe, and Same changes U's recipe.
\* Mirrors NativeSyncEngine.bootstrapAndDrain (hold U, send the rest, write back) and what NativeLiveAppStore shows:
\* the recipe page's held banner, with Discard, and the "Changes need review" status. One sync at a time: passes take
\* turns (NewRecipeDrain.tla).
EXTENDS Naturals

CONSTANTS
    MaxSyncs,
    HoldsUnreadable,    \* an unreadable change is held; FALSE: it stops the sync, as before
    ShownFromQueue,     \* the app finds an unreadable change in the saved queue; FALSE: only a finished sync shows it
    ForgetsDiscarded    \* a finished sync leaves out a change you discarded while it ran

VARIABLES
    u,          \* "queued" or "gone"
    discarded,  \* you discarded U
    other, same,\* "queued" or "sent"
    open, online,
    pc,         \* the sync: "idle", "atU", "atOther", "atSame", "ending"
    held,       \* this sync held U
    known,      \* a sync has told you U is held
    banner,     \* U's recipe shows the held banner, with Discard
    review,     \* the status says "Changes need review"
    stopped,    \* a sync stopped at U and left Other behind
    syncs

vars == <<u, discarded, other, same, open, online, pc, held, known, banner, review, stopped, syncs>>

Init ==
    /\ u = "queued" /\ discarded = FALSE /\ other = "queued" /\ same = "queued"
    /\ open = TRUE /\ online = TRUE /\ pc = "idle" /\ held = FALSE /\ known = FALSE
    /\ banner = ShownFromQueue /\ review = FALSE /\ stopped = FALSE /\ syncs = 0

SyncStarts ==
    /\ open /\ online /\ pc = "idle" /\ syncs < MaxSyncs
    /\ pc' = "atU" /\ held' = FALSE /\ syncs' = syncs + 1
    /\ UNCHANGED <<u, discarded, other, same, open, online, known, banner, review, stopped>>

\* No connection: the screen is rebuilt from what is saved on the phone.
SyncFindsNoConnection ==
    /\ open /\ ~online /\ pc = "idle" /\ syncs < MaxSyncs
    /\ banner' = (ShownFromQueue /\ u = "queued") /\ review' = FALSE /\ syncs' = syncs + 1
    /\ UNCHANGED <<u, discarded, other, same, open, online, pc, held, known, stopped>>

UnreadableIsHeld ==
    /\ pc = "atU" /\ u = "queued" /\ HoldsUnreadable
    /\ held' = TRUE /\ pc' = "atOther"
    /\ UNCHANGED <<u, discarded, other, same, open, online, known, banner, review, stopped, syncs>>

UnreadableStopsTheSync ==
    /\ pc = "atU" /\ u = "queued" /\ ~HoldsUnreadable
    /\ pc' = "idle" /\ stopped' = (stopped \/ other = "queued")
    /\ UNCHANGED <<u, discarded, other, same, open, online, held, known, banner, review, syncs>>

UnreadableIsGone ==
    /\ pc = "atU" /\ u = "gone" /\ pc' = "atOther"
    /\ UNCHANGED <<u, discarded, other, same, open, online, held, known, banner, review, stopped, syncs>>

OtherRecipeIsSent ==
    /\ pc = "atOther" /\ other' = "sent" /\ pc' = "atSame"
    /\ UNCHANGED <<u, discarded, same, open, online, held, known, banner, review, stopped, syncs>>

ServerSaysTryLater ==
    /\ pc = "atOther" /\ other = "queued" /\ pc' = "atSame"
    /\ UNCHANGED <<u, discarded, other, same, open, online, held, known, banner, review, stopped, syncs>>

\* A held change blocks later changes to the same recipe for the rest of that sync, even if you discard it meanwhile.
SameRecipeWaits ==
    /\ pc = "atSame" /\ held /\ pc' = "ending"
    /\ UNCHANGED <<u, discarded, other, same, open, online, held, known, banner, review, stopped, syncs>>

SameRecipeIsSent ==
    /\ pc = "atSame" /\ ~held /\ same' = "sent" /\ pc' = "ending"
    /\ UNCHANGED <<u, discarded, other, open, online, held, known, banner, review, stopped, syncs>>

\* The banner needs the change itself, so a discarded one never shows there; the status needs only the sync's report.
SyncEnds ==
    /\ pc = "ending" /\ pc' = "idle"
    /\ banner' = (u = "queued" /\ (held \/ ShownFromQueue))
    /\ review' = (held /\ (ForgetsDiscarded => u = "queued"))
    /\ known' = (known \/ held)
    /\ UNCHANGED <<u, discarded, other, same, open, online, held, stopped, syncs>>

YouDiscardIt ==
    /\ open /\ banner /\ u = "queued"
    /\ u' = "gone" /\ discarded' = TRUE /\ banner' = FALSE /\ review' = FALSE
    /\ UNCHANGED <<other, same, open, online, pc, held, known, stopped, syncs>>

YouCloseTheApp ==
    /\ open /\ open' = FALSE /\ pc' = "idle" /\ held' = FALSE /\ banner' = FALSE /\ review' = FALSE
    /\ UNCHANGED <<u, discarded, other, same, online, known, stopped, syncs>>

YouOpenTheApp ==
    /\ ~open /\ open' = TRUE /\ banner' = (ShownFromQueue /\ u = "queued")
    /\ UNCHANGED <<u, discarded, other, same, online, pc, held, known, review, stopped, syncs>>

TheConnectionChanges ==
    /\ pc = "idle" /\ online' = ~online
    /\ UNCHANGED <<u, discarded, other, same, open, pc, held, known, banner, review, stopped, syncs>>

Next ==
    \/ SyncStarts \/ SyncFindsNoConnection \/ UnreadableIsHeld \/ UnreadableStopsTheSync \/ UnreadableIsGone
    \/ OtherRecipeIsSent \/ ServerSaysTryLater \/ SameRecipeWaits \/ SameRecipeIsSent \/ SyncEnds
    \/ YouDiscardIt \/ YouCloseTheApp \/ YouOpenTheApp \/ TheConnectionChanges

Spec == Init /\ [][Next]_vars

\* Rules you would agree to.
\* An unreadable change never keeps another recipe's change from being sent.
OtherRecipesStillGo == ~stopped
\* It stays until you discard it.
OnlyYouDiscardIt == u = "gone" => discarded
\* Once you've been told it is held, its recipe offers Discard whenever the app is open, connected or not.
HeldChangeCanBeDiscarded == (open /\ known /\ u = "queued") => banner
\* After you discard it, nothing asks you to review it.
NothingToReviewOnceDiscarded == review => u = "queued"
\* A later change to its recipe isn't sent ahead of it.
SameRecipeWaitsItsTurn == same = "sent" => u = "gone"
====
