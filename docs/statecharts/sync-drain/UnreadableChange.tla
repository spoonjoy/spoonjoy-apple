---- MODULE UnreadableChange ----
\* Four saved changes, in the order they were made: Ahead changes a recipe, U files that recipe under tags but can no
\* longer be read (an older build opened a newer one's queue), Other changes another recipe, and Same changes U's recipe.
\* Mirrors NativeSyncEngine.bootstrapAndDrain (hold U, send the rest, write back) and what NativeLiveAppStore shows:
\* the recipe page's held banner, with Discard, and the "Changes need review" status. One sync at a time: passes take
\* turns (NewRecipeDrain.tla).
EXTENDS Naturals

CONSTANTS
    MaxSyncs,
    HoldsUnreadable,    \* an unreadable change is held; FALSE: it stops the sync, as before
    ShownFromQueue,     \* the app finds an unreadable change in the saved queue; FALSE: only a finished sync shows it
    ForgetsDiscarded,   \* a finished sync leaves out a change you discarded while it ran
    KeepsTheRest        \* showing or discarding another held change keeps U's banner

VARIABLES
    u,          \* "queued" or "gone"
    discarded,  \* you discarded U
    ahead,      \* "queued", "sent" or "gone"
    other, same,\* "queued" or "sent"
    open, online,
    pc,         \* the sync: "idle", "atAhead", "atU", "atOther", "atSame", "ending"
    aheadHeld,  \* the server turned Ahead down in this sync
    held,       \* this sync held U
    blocked,    \* this sync left a change to U's recipe behind, so later ones to it wait
    known,      \* the app has shown you U is held
    aheadShown, \* the recipe shows Ahead's banner, in front of U's
    banner,     \* U's recipe has U's held banner, with Discard
    review,     \* the status says "Changes need review"
    stopped,    \* a sync stopped at U and left Other behind
    syncs

saved == <<u, discarded, ahead, other, same>>
sync == <<aheadHeld, held, blocked>>
shown == <<known, aheadShown, banner, review>>
vars == <<saved, open, online, pc, sync, shown, stopped, syncs>>

Init ==
    /\ u = "queued" /\ discarded = FALSE /\ ahead = "queued" /\ other = "queued" /\ same = "queued"
    /\ open = TRUE /\ online = TRUE /\ pc = "idle"
    /\ aheadHeld = FALSE /\ held = FALSE /\ blocked = FALSE
    /\ known = ShownFromQueue /\ aheadShown = FALSE /\ banner = ShownFromQueue /\ review = FALSE
    /\ stopped = FALSE /\ syncs = 0

SyncStarts ==
    /\ open /\ online /\ pc = "idle" /\ syncs < MaxSyncs
    /\ pc' = "atAhead" /\ aheadHeld' = FALSE /\ held' = FALSE /\ blocked' = FALSE /\ syncs' = syncs + 1
    /\ UNCHANGED <<saved, open, online, shown, stopped>>

\* No connection: the screen is rebuilt from what is saved on the phone.
SyncFindsNoConnection ==
    /\ open /\ ~online /\ pc = "idle" /\ syncs < MaxSyncs
    /\ banner' = (ShownFromQueue /\ u = "queued") /\ aheadShown' = FALSE /\ review' = FALSE /\ syncs' = syncs + 1
    /\ UNCHANGED <<saved, open, online, pc, sync, known, stopped>>

AheadIsTurnedDown ==
    /\ pc = "atAhead" /\ ahead = "queued"
    /\ aheadHeld' = TRUE /\ blocked' = TRUE /\ pc' = "atU"
    /\ UNCHANGED <<saved, open, online, held, shown, stopped, syncs>>

AheadIsToldToTryLater ==
    /\ pc = "atAhead" /\ ahead = "queued"
    /\ blocked' = TRUE /\ pc' = "atU"
    /\ UNCHANGED <<saved, open, online, aheadHeld, held, shown, stopped, syncs>>

AheadIsSent ==
    /\ pc = "atAhead" /\ ahead = "queued"
    /\ ahead' = "sent" /\ pc' = "atU"
    /\ UNCHANGED <<u, discarded, other, same, open, online, sync, shown, stopped, syncs>>

AheadIsGone ==
    /\ pc = "atAhead" /\ ahead # "queued" /\ pc' = "atU"
    /\ UNCHANGED <<saved, open, online, sync, shown, stopped, syncs>>

\* The sync doesn't reach U, so what it reports leaves U out.
UnreadableWaits ==
    /\ pc = "atU" /\ u = "queued" /\ blocked /\ pc' = "atOther"
    /\ UNCHANGED <<saved, open, online, sync, shown, stopped, syncs>>

UnreadableIsHeld ==
    /\ pc = "atU" /\ u = "queued" /\ ~blocked /\ HoldsUnreadable
    /\ held' = TRUE /\ blocked' = TRUE /\ pc' = "atOther"
    /\ UNCHANGED <<saved, open, online, aheadHeld, shown, stopped, syncs>>

UnreadableStopsTheSync ==
    /\ pc = "atU" /\ u = "queued" /\ ~blocked /\ ~HoldsUnreadable
    /\ pc' = "idle" /\ stopped' = (stopped \/ other = "queued")
    /\ UNCHANGED <<saved, open, online, sync, shown, syncs>>

UnreadableIsGone ==
    /\ pc = "atU" /\ u = "gone" /\ pc' = "atOther"
    /\ UNCHANGED <<saved, open, online, sync, shown, stopped, syncs>>

OtherRecipeIsSent ==
    /\ pc = "atOther" /\ other' = "sent" /\ pc' = "atSame"
    /\ UNCHANGED <<u, discarded, ahead, same, open, online, sync, shown, stopped, syncs>>

ServerSaysTryLater ==
    /\ pc = "atOther" /\ other = "queued" /\ pc' = "atSame"
    /\ UNCHANGED <<saved, open, online, sync, shown, stopped, syncs>>

\* A change left behind blocks later changes to its recipe for the rest of that sync, even if you discard it meanwhile.
SameRecipeWaits ==
    /\ pc = "atSame" /\ blocked /\ pc' = "ending"
    /\ UNCHANGED <<saved, open, online, sync, shown, stopped, syncs>>

SameRecipeIsSent ==
    /\ pc = "atSame" /\ ~blocked /\ same' = "sent" /\ pc' = "ending"
    /\ UNCHANGED <<u, discarded, ahead, other, open, online, sync, shown, stopped, syncs>>

\* A banner needs the change itself, so a discarded one never shows there; the status needs only the sync's report.
SyncEnds ==
    LET reportsU == held /\ (ForgetsDiscarded => u = "queued")
        reportsAhead == aheadHeld /\ (ForgetsDiscarded => ahead = "queued")
        fromQueue == ShownFromQueue /\ (KeepsTheRest \/ ~(reportsU \/ reportsAhead))
    IN
    /\ pc = "ending" /\ pc' = "idle"
    /\ aheadShown' = (aheadHeld /\ ahead = "queued")
    /\ banner' = (u = "queued" /\ (held \/ fromQueue))
    /\ review' = (reportsU \/ reportsAhead)
    /\ known' = (known \/ held)
    /\ UNCHANGED <<saved, open, online, sync, stopped, syncs>>

YouDiscardTheOneAhead ==
    /\ open /\ aheadShown /\ ahead = "queued"
    /\ ahead' = "gone" /\ aheadShown' = FALSE
    /\ banner' = (u = "queued" /\ (banner \/ (KeepsTheRest /\ ShownFromQueue))) /\ review' = banner'
    /\ UNCHANGED <<u, discarded, other, same, open, online, pc, sync, known, stopped, syncs>>

YouDiscardIt ==
    /\ open /\ banner /\ ~aheadShown /\ u = "queued"
    /\ u' = "gone" /\ discarded' = TRUE /\ banner' = FALSE /\ review' = FALSE
    /\ UNCHANGED <<ahead, other, same, open, online, pc, sync, known, aheadShown, stopped, syncs>>

YouCloseTheApp ==
    /\ open /\ open' = FALSE /\ pc' = "idle"
    /\ aheadHeld' = FALSE /\ held' = FALSE /\ blocked' = FALSE
    /\ aheadShown' = FALSE /\ banner' = FALSE /\ review' = FALSE
    /\ UNCHANGED <<saved, online, known, stopped, syncs>>

YouOpenTheApp ==
    /\ ~open /\ open' = TRUE /\ banner' = (ShownFromQueue /\ u = "queued")
    /\ UNCHANGED <<saved, online, pc, sync, known, aheadShown, review, stopped, syncs>>

TheConnectionChanges ==
    /\ pc = "idle" /\ online' = ~online
    /\ UNCHANGED <<saved, open, pc, sync, shown, stopped, syncs>>

Next ==
    \/ SyncStarts \/ SyncFindsNoConnection
    \/ AheadIsTurnedDown \/ AheadIsToldToTryLater \/ AheadIsSent \/ AheadIsGone
    \/ UnreadableWaits \/ UnreadableIsHeld \/ UnreadableStopsTheSync \/ UnreadableIsGone
    \/ OtherRecipeIsSent \/ ServerSaysTryLater \/ SameRecipeWaits \/ SameRecipeIsSent \/ SyncEnds
    \/ YouDiscardTheOneAhead \/ YouDiscardIt \/ YouCloseTheApp \/ YouOpenTheApp \/ TheConnectionChanges

Spec == Init /\ [][Next]_vars

\* Rules you would agree to.
\* An unreadable change never keeps another recipe's change from being sent.
OtherRecipesStillGo == ~stopped
\* It stays until you discard it.
OnlyYouDiscardIt == u = "gone" => discarded
\* Once the app has shown it as held, its recipe offers Discard whenever the app is open, connected or not (after the
\* banner of a held change ahead of it, if there is one).
HeldChangeCanBeDiscarded == (open /\ known /\ u = "queued") => banner
\* Once nothing held is left, nothing asks you to review it (while a sync runs, the status is still the last one's).
NothingToReviewOnceDiscarded == (review /\ pc = "idle") => (u = "queued" \/ ahead = "queued")
\* A later change to its recipe isn't sent ahead of either.
SameRecipeWaitsItsTurn == same = "sent" => (u = "gone" /\ ahead # "queued")
====
