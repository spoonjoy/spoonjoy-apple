import Foundation

extension CookingNowBoard {
    /// The recipes whose current cook had a step timer started by `owner`, and when the latest was started. A started
    /// timer is cooking even with nothing checked and no page turned, while it runs and after it rings; one cancelled
    /// before its end no longer counts (`CookTimerClock.end`).
    ///
    /// Only the cook in `progress` counts: finishing it, starting over or clearing it makes the next one, which a timer
    /// from before says nothing about, even one still running. Logging the cook here ends it too
    /// (`CookTimerClock.cookLogged`), as the server's list does for the cooks it knows.
    public static func timedCooks(
        clock: CookTimerClock,
        owner: String?,
        progress: [String: CookModeProgress]
    ) -> [String: Date] {
        let starts = clock.cookStarts.values.filter { $0.owner == owner && progress[$0.recipeID]?.startedAt == $0.cook }
        return Dictionary(starts.map { ($0.recipeID, $0.at) }, uniquingKeysWith: max)
    }

    /// When the last timer `owner` started in each recipe's current cook rings, or rang. A recipe with everything checked
    /// waits for it (`isCurrent`), since what the timer is for is still cooking.
    public static func lastRings(
        clock: CookTimerClock,
        owner: String?,
        progress: [String: CookModeProgress],
        now: Date
    ) -> [String: Date] {
        let rings = clock.cookStarts.compactMap { alarmID, start -> (String, Date)? in
            guard start.owner == owner, let cook = progress[start.recipeID], cook.startedAt == start.cook, !cook.isFinished else {
                return nil
            }
            return clock.ringsAt(alarmID: alarmID, now: now).map { (start.recipeID, $0) }
        }
        return Dictionary(rings, uniquingKeysWith: max)
    }

    /// The cooks that were finished, cleared or logged on another device while a timer here held them (`lastRings`).
    /// `previous`, the list read before, had the cook fully checked until an expiry still to come at `fetchedAt`, and the
    /// list just read leaves it out. Nothing less is proof: a missing row can also mean that the server's 30 minutes are
    /// up, or that it hasn't heard of the cook.
    public static func endedElsewhere(
        previous: [CookingNowEntry],
        fetched: [CookingNowEntry],
        fetchedAt: Date,
        local: [CookingNowEntry]
    ) -> Set<String> {
        let unexpired = Set(previous.filter { $0.isEverythingChecked && $0.expiresAt.map { $0 > fetchedAt } == true }.map(\.recipeID))
        let dropped = unexpired.subtracting(fetched.map(\.recipeID))
        return Set(local.filter {
            $0.isEverythingChecked && dropped.contains($0.recipeID) && $0.lastTouchedAt <= fetchedAt.addingTimeInterval(-pushAllowance)
        }.map(\.recipeID))
    }

    /// The timed cooks the server has nothing to list for: it lists a cook once something is checked or its step is past
    /// the first, and knows neither its timers nor its done marks.
    public static func timerOnlyCooks(_ timedCooks: [String: Date], progress: [String: CookModeProgress]) -> Set<String> {
        Set(timedCooks.keys.filter { recipeID in
            guard let cook = progress[recipeID] else {
                return false
            }
            return !cook.hasStarted || cook.activeStepIndex == 0 && cook.checkedIngredientIDs.isEmpty && cook.checkedStepOutputUseIDs.isEmpty
        })
    }
}
