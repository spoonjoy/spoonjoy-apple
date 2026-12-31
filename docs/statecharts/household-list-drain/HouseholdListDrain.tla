---- MODULE HouseholdListDrain ----
\* Offline, you put milk on a list you share (Add) and check it off (Check). The server may take the milk without its
\* answer arriving. Someone may take the milk off, or take you out of the household. Meanwhile the households are read:
\* the question and the answer travel while the queue is sent, and only looking at the copy and saving it take turns
\* with that (HouseholdSync.refresh).
\* Mirrors NativeSyncEngine.bootstrapAndDrain and HouseholdSync, one sync at a time as in meal-plan-drain.
\* Each switch is FALSE for the way it is not built:
\* ReadAgain: an answer is saved even when the server took a change while it was on its way.
\* HideCopy: the server's copy of milk whose answer was lost is shown beside the one still waiting.
\* CheckIsNamed: a check whose item is no longer waiting is sent under the id the item has on this device.
\* AskWhatBecame: reading that you were taken out refuses what waits for the household, without asking the server.
\* SaveAtOnce: this device's copy learns what the server took only when the sync ends, not as each change is answered.
EXTENDS Naturals

CONSTANTS MaxRuns, MaxReads, ReadAgain, HideCopy, CheckIsNamed, AskWhatBecame, SaveAtOnce

VARIABLES
    queued,     \* changes in the stored queue
    refused,    \* the stored Add says why the milk wasn't added
    marked,     \* the stored Add says the server may have it
    named,      \* the stored Check carries the server's id for the milk
    pc,         \* "idle", the change being handled, "sending" or "write"
    unsent,     \* the changes this sync will write back
    outcome,    \* what the write does to the saved copy
    took,       \* the server answered a change in this sync
    milk,       \* on the server: "never", "on", "checked" or "off"
    member,     \* you are in the household
    saved,      \* this device's copy: "gone" (no household), "none" (no milk), "on" or "checked"
    count,      \* how many changes the server took that the copy knows of
    reading,    \* "no", "asked" or "answered"
    readCount,  \* `count` when the question left
    answer,     \* what the server answered, as `saved`
    current,    \* nothing changed on the server since the saved answer was given, or since the answer on its way
    answerCurrent,
    stray,      \* Check was sent under an id the server never gave
    sentAgain,  \* Add was sent after it was refused
    tookBack,   \* saving an answer undid what this device's copy had right
    runs, reads

store == <<queued, refused, marked, named>>
sync == <<pc, unsent, outcome, took>>
server == <<milk, member>>
copy == <<saved, count, current>>
read == <<reading, readCount, answer, answerCurrent, reads>>
notes == <<stray, sentAgain, tookBack, runs>>
vars == <<store, sync, server, copy, read, notes>>

Init ==
    /\ queued = {"Add", "Check"} /\ refused = FALSE /\ marked = FALSE /\ named = FALSE
    /\ pc = "idle" /\ unsent = {} /\ outcome = "same" /\ took = FALSE
    /\ milk = "never" /\ member = TRUE
    /\ saved = "none" /\ count = 0 /\ current = TRUE
    /\ reading = "no" /\ readCount = 0 /\ answer = "none" /\ answerCurrent = FALSE /\ reads = 0
    /\ stray = FALSE /\ sentAgain = FALSE /\ tookBack = FALSE /\ runs = 0

IsOn == milk \in {"on", "checked"}
AsRead == IF ~member THEN "gone" ELSE IF IsOn THEN milk ELSE "none"
\* The server's list changed, so no answer given before describes it.
Outdated == current' = FALSE /\ answerCurrent' = FALSE
\* What a change the server took does to this device's copy.
With(o) == CASE saved = "gone" -> "gone"
             [] o = "add" -> (IF saved = "none" THEN "on" ELSE saved)
             [] o = "addChecked" -> "checked"
             [] o = "check" /\ saved = "on" -> "checked"
             [] OTHER -> saved
CopyLearns(o) == IF SaveAtOnce THEN saved' = With(o) /\ count' = count + 1 ELSE UNCHANGED <<saved, count>>

ASyncStarts ==
    /\ pc = "idle" /\ runs < MaxRuns /\ queued # {}
    /\ pc' = "Add" /\ unsent' = {} /\ outcome' = "same" /\ took' = FALSE
    /\ UNCHANGED <<store, server, copy, read, notes>>

AddIsNotSent ==
    /\ pc = "Add" /\ ("Add" \notin queued \/ refused)
    /\ unsent' = queued \cap {"Add"} /\ pc' = "Check"
    /\ UNCHANGED <<store, outcome, took, server, copy, read, notes>>

AddIsMarked ==
    /\ pc = "Add" /\ "Add" \in queued /\ ~refused
    /\ marked' = TRUE /\ pc' = "sending"
    /\ UNCHANGED <<queued, refused, named, unsent, outcome, took, server, copy, read, notes>>

\* A repeat is answered with the household as it is now, so milk that was taken off since gets no id.
ServerTakesAdd ==
    /\ pc = "sending" /\ (member \/ milk # "never")
    /\ milk' = (IF milk = "never" THEN "on" ELSE milk)
    /\ IF milk = "never" THEN Outdated ELSE UNCHANGED <<current, answerCurrent>>
    /\ queued' = queued \ {"Add"} /\ marked' = FALSE /\ took' = TRUE /\ pc' = "Check"
    /\ IF member /\ milk # "off"
         THEN named' = TRUE /\ outcome' = "add" /\ CopyLearns("add")
         ELSE CopyLearns("same") /\ UNCHANGED <<named, outcome>>
    /\ sentAgain' = (sentAgain \/ refused)
    /\ UNCHANGED <<refused, unsent, member, reading, readCount, answer, reads, stray, tookBack, runs>>

\* You are no longer in the household, and it never got the milk.
ServerRefusesAdd ==
    /\ pc = "sending" /\ ~member /\ milk = "never"
    /\ refused' = TRUE /\ marked' = FALSE /\ pc' = "Add" /\ sentAgain' = (sentAgain \/ refused)
    /\ UNCHANGED <<queued, named, unsent, outcome, took, server, copy, read, stray, tookBack, runs>>

AddNeverArrives ==
    /\ pc = "sending" /\ unsent' = {"Add"} /\ pc' = "Check"
    /\ UNCHANGED <<store, outcome, took, server, copy, read, notes>>

AnswerIsLost ==
    /\ pc = "sending" /\ member /\ milk = "never" /\ milk' = "on" /\ Outdated
    /\ unsent' = {"Add"} /\ pc' = "Check"
    /\ UNCHANGED <<store, outcome, took, member, saved, count, reading, readCount, answer, reads, notes>>

CheckWaits ==
    /\ pc = "Check" /\ ("Check" \notin queued \/ "Add" \in unsent)
    /\ unsent' = unsent \cup (queued \cap {"Check"}) /\ pc' = "write"
    /\ UNCHANGED <<store, outcome, took, server, copy, read, notes>>

\* The milk isn't waiting and the server never named it: it was taken off, or you were.
CheckHasNoItem ==
    /\ pc = "Check" /\ "Check" \in queued /\ "Add" \notin unsent /\ ~named
    /\ IF CheckIsNamed THEN UNCHANGED <<unsent, stray>> ELSE stray' = TRUE /\ unsent' = unsent \cup {"Check"}
    /\ pc' = "write"
    /\ UNCHANGED <<store, outcome, took, server, copy, read, sentAgain, tookBack, runs>>

CheckIsSent ==
    /\ pc = "Check" /\ "Check" \in queued /\ "Add" \notin unsent /\ named
    /\ queued' = queued \ {"Check"} /\ took' = TRUE /\ pc' = "write"
    /\ outcome' = (IF outcome = "add" THEN "addChecked" ELSE "check") /\ CopyLearns("check")
    /\ IF member /\ milk = "on" THEN milk' = "checked" /\ Outdated ELSE UNCHANGED <<milk, current, answerCurrent>>
    /\ UNCHANGED <<refused, marked, named, unsent, member, reading, readCount, answer, reads, notes>>

CheckNeverArrives ==
    /\ pc = "Check" /\ "Check" \in queued /\ "Add" \notin unsent /\ named
    /\ unsent' = unsent \cup {"Check"} /\ pc' = "write"
    /\ UNCHANGED <<store, outcome, took, server, copy, read, notes>>

SyncWritesBack ==
    /\ pc = "write" /\ pc' = "idle" /\ runs' = runs + 1
    /\ queued' = queued \cap unsent
    /\ saved' = (IF SaveAtOnce THEN saved ELSE With(outcome))
    /\ count' = (IF took /\ ~SaveAtOnce THEN count + 1 ELSE count)
    /\ UNCHANGED <<refused, marked, named, unsent, outcome, took, server, current, read, stray, sentAgain, tookBack>>

TheAppQuits ==
    /\ pc # "idle" /\ pc' = "idle" /\ runs' = runs + 1 /\ reading' = "no"
    /\ UNCHANGED <<store, unsent, outcome, took, server, copy, readCount, answer, answerCurrent, reads, stray, sentAgain, tookBack>>

ReadIsAsked ==
    /\ reading = "no" /\ pc = "idle" /\ reads < MaxReads
    /\ reading' = "asked" /\ readCount' = count /\ reads' = reads + 1
    /\ UNCHANGED <<store, sync, server, copy, answer, answerCurrent, notes>>

ReadIsAnswered ==
    /\ reading = "asked" /\ reading' = "answered" /\ answer' = AsRead /\ answerCurrent' = TRUE
    /\ UNCHANGED <<store, sync, server, copy, readCount, reads, notes>>

ReadIsSaved ==
    /\ reading = "answered" /\ pc = "idle"
    /\ IF ReadAgain /\ readCount # count
         THEN /\ reading' = "asked" /\ readCount' = count
              /\ UNCHANGED <<saved, current, queued, refused, tookBack>>
         ELSE /\ reading' = "no" /\ saved' = answer /\ current' = answerCurrent /\ UNCHANGED readCount
              /\ tookBack' = (tookBack \/ (member /\ IsOn /\ saved = milk /\ answer # saved))
              /\ IF AskWhatBecame \/ answer # "gone"
                   THEN UNCHANGED <<queued, refused>>
                   ELSE queued' = queued \ {"Check"} /\ refused' = (refused \/ "Add" \in queued)
    /\ UNCHANGED <<marked, named, sync, server, count, answer, answerCurrent, reads, stray, sentAgain, runs>>

SomeoneTakesMilkOff ==
    /\ IsOn /\ milk' = "off" /\ Outdated
    /\ UNCHANGED <<store, sync, member, saved, count, reading, readCount, answer, reads, notes>>

YouAreTakenOut ==
    /\ member /\ member' = FALSE /\ Outdated
    /\ UNCHANGED <<store, sync, milk, saved, count, reading, readCount, answer, reads, notes>>

Done == pc = "idle" /\ reading = "no" /\ (runs >= MaxRuns \/ queued = {}) /\ UNCHANGED vars

Next ==
    \/ ASyncStarts \/ AddIsNotSent \/ AddIsMarked \/ ServerTakesAdd \/ ServerRefusesAdd \/ AddNeverArrives
    \/ AnswerIsLost \/ CheckWaits \/ CheckHasNoItem \/ CheckIsSent \/ CheckNeverArrives \/ SyncWritesBack
    \/ TheAppQuits \/ ReadIsAsked \/ ReadIsAnswered \/ ReadIsSaved \/ SomeoneTakesMilkOff \/ YouAreTakenOut \/ Done

Spec == Init /\ [][Next]_vars

\* Rules you would agree to.
\* A refused item is never sent again.
RefusedItemIsNotSentAgain == ~sentAgain
\* A check is never sent under an id the server didn't give.
NoCheckOfAnUnnamedItem == ~stray
\* The milk never shows as both the one waiting here and the server's.
ItemShowsOnce == ~("Add" \in queued /\ ~refused /\ saved \in {"on", "checked"} /\ ~(HideCopy /\ marked))
\* The app says the milk wasn't added only when it wasn't.
RefusalIsTrue == (refused /\ "Add" \in queued) => milk = "never"
\* Reading never puts an older list over what this device knows the server took.
ReadTakesNothingBack == ~tookBack
\* An item the server took stays on the list you see, even when the app quits before the sync ends.
TakenItemStays == ("Add" \notin queued /\ member /\ IsOn) => saved # "none"
\* A read that nothing overtook leaves the list as the server has it.
ReadIsListShown == (pc = "idle" /\ current /\ count > 0 /\ queued = {}) => saved = AsRead
====
