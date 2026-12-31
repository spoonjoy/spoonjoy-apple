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
    Refusals,           \* what the phone saves when the server turns a change down: "nothing", as before; "atTheEnd"
                        \* of the sync; or "atOnce"
    RetryKeepsRefusal,  \* a refused change that then can't be sent, or has to try later, is still a refused one
    KeepsTheRest        \* showing or discarding another held change keeps U's banner

VARIABLES
    u,          \* "queued" or "gone"
    discarded,  \* you discarded U
    ahead,      \* "queued", "sent" or "gone"
    refused,    \* the server's last answer to Ahead was no
    aheadSaved, \* the phone has saved that answer with Ahead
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

aheads == <<ahead, refused, aheadSaved>>
saved == <<u, discarded, aheads, other, same>>
sync == <<aheadHeld, held, blocked>>
shown == <<known, aheadShown, banner, review>>
vars == <<saved, open, online, pc, sync, shown, stopped, syncs>>

Init ==
    /\ u = "queued" /\ discarded = FALSE /\ other = "queued" /\ same = "queued"
    /\ ahead = "queued" /\ refused = FALSE /\ aheadSaved = FALSE
    /\ open = TRUE /\ online = TRUE /\ pc = "idle"
    /\ aheadHeld = FALSE /\ held = FALSE /\ blocked = FALSE
    /\ known = ShownFromQueue /\ aheadShown = FALSE /\ banner = ShownFromQueue /\ review = FALSE
    /\ stopped = FALSE /\ syncs = 0

SyncStarts ==
    /\ open /\ online /\ pc = "idle" /\ syncs < MaxSyncs
    /\ pc' = "atAhead" /\ aheadHeld' = FALSE /\ held' = FALSE /\ blocked' = FALSE /\ syncs' = syncs + 1
    /\ UNCHANGED <<saved, open, online, shown, stopped>>

ShownFromWhatIsSaved ==
    /\ banner' = (ShownFromQueue /\ u = "queued") /\ aheadShown' = (ahead = "queued" /\ aheadSaved) /\ review' = FALSE

\* No connection: the screen is rebuilt from what is saved on the phone.
SyncFindsNoConnection ==
    /\ open /\ ~online /\ pc = "idle" /\ syncs < MaxSyncs
    /\ ShownFromWhatIsSaved /\ syncs' = syncs + 1
    /\ UNCHANGED <<saved, open, online, pc, sync, known, stopped>>

\* The connection goes part way: nothing the sync found out is reported.
SyncIsCutShort ==
    /\ pc \in {"atAhead", "atU", "atOther", "atSame"} /\ pc' = "idle"
    /\ ShownFromWhatIsSaved
    /\ UNCHANGED <<saved, open, online, sync, known, stopped, syncs>>

AheadIsTurnedDown ==
    /\ pc = "atAhead" /\ ahead = "queued"
    /\ aheadHeld' = TRUE /\ blocked' = TRUE /\ pc' = "atU"
    /\ refused' = TRUE /\ aheadSaved' = (aheadSaved \/ Refusals = "atOnce")
    /\ UNCHANGED <<u, discarded, ahead, other, same, open, online, held, shown, stopped, syncs>>

\* The server asks for it later, or the connection goes while it is sent.
AheadIsToldToTryLater ==
    /\ pc = "atAhead" /\ ahead = "queued"
    /\ blocked' = TRUE /\ pc' = "atU" /\ aheadSaved' = (aheadSaved /\ RetryKeepsRefusal)
    /\ UNCHANGED <<u, discarded, ahead, refused, other, same, open, online, aheadHeld, held, shown, stopped, syncs>>

AheadIsSent ==
    /\ pc = "atAhead" /\ ahead = "queued"
    /\ ahead' = "sent" /\ pc' = "atU" /\ refused' = FALSE /\ aheadSaved' = FALSE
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
    /\ UNCHANGED <<u, discarded, aheads, same, open, online, sync, shown, stopped, syncs>>

ServerSaysTryLater ==
    /\ pc = "atOther" /\ other = "queued" /\ pc' = "atSame"
    /\ UNCHANGED <<saved, open, online, sync, shown, stopped, syncs>>

\* A change left behind blocks later changes to its recipe for the rest of that sync, even if you discard it meanwhile.
SameRecipeWaits ==
    /\ pc = "atSame" /\ blocked /\ pc' = "ending"
    /\ UNCHANGED <<saved, open, online, sync, shown, stopped, syncs>>

SameRecipeIsSent ==
    /\ pc = "atSame" /\ ~blocked /\ same' = "sent" /\ pc' = "ending"
    /\ UNCHANGED <<u, discarded, aheads, other, open, online, sync, shown, stopped, syncs>>

\* A banner needs the change itself, so a discarded one never shows there; the status needs only the sync's report.
SyncEnds ==
    LET reportsU == held /\ (ForgetsDiscarded => u = "queued")
        reportsAhead == aheadHeld /\ (ForgetsDiscarded => ahead = "queued")
        fromQueue == ShownFromQueue /\ (KeepsTheRest \/ ~(reportsU \/ reportsAhead))
    IN
    /\ pc = "ending" /\ pc' = "idle"
    /\ aheadSaved' = (ahead = "queued" /\ (aheadSaved \/ (aheadHeld /\ Refusals # "nothing")))
    /\ aheadShown' = (ahead = "queued" /\ (aheadHeld \/ aheadSaved'))
    /\ banner' = (u = "queued" /\ (held \/ fromQueue))
    /\ review' = (reportsU \/ reportsAhead)
    /\ known' = (known \/ held)
    /\ UNCHANGED <<u, discarded, ahead, refused, other, same, open, online, sync, stopped, syncs>>

YouDiscardTheOneAhead ==
    /\ open /\ aheadShown /\ ahead = "queued"
    /\ ahead' = "gone" /\ aheadShown' = FALSE /\ aheadSaved' = FALSE
    /\ banner' = (u = "queued" /\ (banner \/ (KeepsTheRest /\ ShownFromQueue))) /\ review' = banner'
    /\ UNCHANGED <<u, discarded, refused, other, same, open, online, pc, sync, known, stopped, syncs>>

YouDiscardIt ==
    /\ open /\ banner /\ ~aheadShown /\ u = "queued"
    /\ u' = "gone" /\ discarded' = TRUE /\ banner' = FALSE /\ review' = FALSE
    /\ UNCHANGED <<aheads, other, same, open, online, pc, sync, known, aheadShown, stopped, syncs>>

YouCloseTheApp ==
    /\ open /\ open' = FALSE /\ pc' = "idle"
    /\ aheadHeld' = FALSE /\ held' = FALSE /\ blocked' = FALSE
    /\ aheadShown' = FALSE /\ banner' = FALSE /\ review' = FALSE
    /\ UNCHANGED <<saved, online, known, stopped, syncs>>

YouOpenTheApp ==
    /\ ~open /\ open' = TRUE /\ ShownFromWhatIsSaved
    /\ UNCHANGED <<saved, online, pc, sync, known, stopped, syncs>>

TheConnectionChanges ==
    /\ pc = "idle" /\ online' = ~online
    /\ UNCHANGED <<saved, open, pc, sync, shown, stopped, syncs>>

Next ==
    \/ SyncStarts \/ SyncFindsNoConnection \/ SyncIsCutShort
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
\* A change the server turned down says so, with its way to settle it, whenever the app is open and no sync is running.
RefusedChangeSaysSo == (open /\ pc = "idle" /\ ahead = "queued" /\ refused) => aheadShown
\* Once nothing held is left, nothing asks you to review it (while a sync runs, the status is still the last one's).
NothingToReviewOnceDiscarded == (review /\ pc = "idle") => (u = "queued" \/ ahead = "queued")
\* A later change to its recipe isn't sent ahead of either.
SameRecipeWaitsItsTurn == same = "sent" => (u = "gone" /\ ahead # "queued")
====
