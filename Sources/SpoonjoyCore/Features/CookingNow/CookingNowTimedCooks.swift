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
