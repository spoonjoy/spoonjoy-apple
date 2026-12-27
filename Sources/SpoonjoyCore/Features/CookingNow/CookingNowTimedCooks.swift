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

    /// The fully checked cooks that a list just read from the server leaves out before their 30 minutes there are up: they
    /// were finished, cleared or logged on another device, so their timers here no longer hold them. The server counts
    /// from the last check and says when that ends in `previous`, the list read before; without it, the count starts at
    /// the cook's last change here, which a page turned since the last check makes a little late.
    public static func endedElsewhere(
        previous: [CookingNowEntry],
        fetched: [CookingNowEntry],
        fetchedAt: Date,
        local: [CookingNowEntry],
        progress: [String: CookModeProgress]
    ) -> Set<String> {
        let listed = Set(fetched.map(\.recipeID))
        return Set(local.filter { entry in
            guard entry.isEverythingChecked, !listed.contains(entry.recipeID),
                  let changedAt = progress[entry.recipeID].flatMap({ date($0.updatedAt) }),
                  changedAt <= fetchedAt.addingTimeInterval(-pushAllowance) else {
                return false
            }
            let expiry = previous.first { $0.recipeID == entry.recipeID && $0.isEverythingChecked }?.expiresAt
            return fetchedAt < (expiry.flatMap { $0 > changedAt ? $0 : nil } ?? changedAt.addingTimeInterval(finishedInterval))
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
