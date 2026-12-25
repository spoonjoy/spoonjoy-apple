---- MODULE ServerAddress ----
\* One account on a Spoonjoy server of the cook's own. The app files that server's kitchen and edits under its
\* address; the server calls itself by another word, "local" or "production". Builds before #536 stored the kitchen
\* under the server's word. Siri and Shortcuts file an edit under whatever word the stored kitchen has, and the app
\* files one under the address, so one cook's unsent edits can sit under both.
\* Mirrors NativeSyncStore.apply, enterScope and NativeMutationQueueParking: entering another scope parks the active
\* edits under the scope left behind and brings back the ones parked for the scope entered.
\* TakesMisfiled: a page filed under the address also brings back the edits parked under the server's own word.
CONSTANT TakesMisfiled

Edits == {"siri", "app"}
Labels == {"word", "address"}

VARIABLES
    build,   \* "old" stores the kitchen under the server's word, "new" under its address
    label,   \* what the store files the kitchen and its active edits under
    active,  \* unsent edits the next sync sends
    parked,  \* unsent edits kept aside, by label
    sent,    \* edits the server has
    made,    \* edits the cook has made
    syncing  \* a sync has filed its page and is sending edits

vars == <<build, label, active, parked, sent, made, syncing>>

Init ==
    /\ build = "old" /\ label = "word"
    /\ active = {} /\ parked = [l \in Labels |-> {}]
    /\ sent = {} /\ made = {} /\ syncing = FALSE

\* enterScope: what is active and parked once the store files under l.
ActiveIn(l) == IF l = label THEN active ELSE parked[l]
ParkedIn(l) == IF l = label THEN parked ELSE [parked EXCEPT ![label] = @ \cup active, ![l] = {}]

SiriQueuesAnEdit ==
    /\ "siri" \notin made
    /\ made' = made \cup {"siri"} /\ active' = active \cup {"siri"}
    /\ UNCHANGED <<build, label, parked, sent, syncing>>

TheAppQueuesAnEdit ==
    /\ "app" \notin made
    /\ made' = made \cup {"app"}
    /\ label' = "address"
    /\ active' = ActiveIn("address") \cup {"app"}
    /\ parked' = ParkedIn("address")
    /\ UNCHANGED <<build, sent, syncing>>

TheAppUpdates ==
    /\ build = "old"
    /\ build' = "new" /\ syncing' = FALSE
    /\ UNCHANGED <<label, active, parked, sent, made>>

ASyncFilesItsPage ==
    /\ ~syncing
    /\ LET l == IF build = "old" THEN "word" ELSE "address"
           takes == TakesMisfiled /\ build = "new"
       IN /\ label' = l
          /\ active' = ActiveIn(l) \cup (IF takes THEN ParkedIn(l)["word"] ELSE {})
          /\ parked' = IF takes THEN [ParkedIn(l) EXCEPT !["word"] = {}] ELSE ParkedIn(l)
    /\ syncing' = TRUE
    /\ UNCHANGED <<build, sent, made>>

TheServerTakesAnEdit ==
    /\ syncing
    /\ \E e \in active : active' = active \ {e} /\ sent' = sent \cup {e}
    /\ UNCHANGED <<build, label, parked, made, syncing>>

\* The sync ends: finished, cut off by the network, or stopped with the app.
TheSyncEnds ==
    /\ syncing /\ syncing' = FALSE
    /\ UNCHANGED <<build, label, active, parked, sent, made>>

Next == SiriQueuesAnEdit \/ TheAppQueuesAnEdit \/ TheAppUpdates \/ ASyncFilesItsPage \/ TheServerTakesAnEdit \/ TheSyncEnds
Spec == Init /\ [][Next]_vars

\* Rules you would agree to.
\* An edit is unsent or sent, never gone and never both.
EveryEditIsKept == made = active \cup parked["word"] \cup parked["address"] \cup sent
NoEditIsBothSentAndWaiting == sent \cap (active \cup parked["word"] \cup parked["address"]) = {}
\* Once the updated app syncs, the kitchen is where the app looks, and no edit of this cook is left where no sync sends it.
KitchenIsWhereTheAppLooks == (build = "new" /\ syncing) => label = "address"
NoEditIsStranded == (build = "new" /\ syncing) => parked["word"] = {} /\ parked["address"] = {}
====
