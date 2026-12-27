import Foundation

extension CookingNowBoard {
    /// The recipes whose current cook had a step timer started by `owner`, and when the latest was started. A started
    /// timer is cooking even with nothing checked and no page turned, while it runs and after it rings; one cancelled
    /// before its end no longer counts (`CookTimerClock.end`).
    ///
    /// Only the cook in `progress` counts: finishing it, starting over or clearing it makes the next one, which a timer
    /// from before says nothing about, even one still running. As the server does with its own rows, a cook `owner`
    /// logged after the timer was started means that cook is over.
    public static func timedCooks(
        clock: CookTimerClock,
        owner: String?,
        progress: [String: CookModeProgress],
        recipes: [Recipe]
    ) -> [String: Date] {
        let starts = clock.cookStarts.values.filter { $0.owner == owner && progress[$0.recipeID]?.startedAt == $0.cook }
        var timed = Dictionary(starts.map { ($0.recipeID, $0.at) }, uniquingKeysWith: max)
        for recipe in recipes {
            guard let startedAt = timed[recipe.id] else {
                continue
            }
            let wasLogged = recipe.recentSpoons.contains { spoon in
                spoon.chefID == owner && spoon.deletedAt == nil && date(spoon.createdAt).map { $0 >= startedAt } == true
            }
            if wasLogged {
                timed[recipe.id] = nil
            }
        }
        return timed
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
