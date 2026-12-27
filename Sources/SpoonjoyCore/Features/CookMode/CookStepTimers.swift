import Foundation

/// How a step's system alarm is set and cancelled: AlarmKit in the app, a stand-in on a journey's simulator
/// (`NativeJourneyAlarmFixture`) and in a headless journey.
@MainActor
public struct CookStepAlarms {
    /// Sets the alarm for a step and returns its ID.
    public let schedule: @MainActor (CookModeSystemTimerViewModel, Recipe, RecipeStep) async throws -> UUID
    /// Ends an alarm.
    public let cancel: @MainActor (UUID) throws -> Void

    public init(
        schedule: @escaping @MainActor (CookModeSystemTimerViewModel, Recipe, RecipeStep) async throws -> UUID,
        cancel: @escaping @MainActor (UUID) throws -> Void
    ) {
        self.schedule = schedule
        self.cancel = cancel
    }

    /// The stand-in a journey asks for: each start records a new alarm ID, and Cancel forgets it. The step's registry,
    /// its ring and Cancel run unchanged.
    public static var journeyStandIn: CookStepAlarms {
        CookStepAlarms(schedule: { _, _, _ in UUID() }, cancel: { _ in })
    }
}

/// Starting and cancelling a step's timer, as the ring, an automatic start, Siri and the Live Activity all do it: one
/// alarm per step for each account (`CookStepTimerRegistry`), with its end date recorded on the timer clock. Each takes
/// the account signed in now as `owner`; with none, nothing starts or stops.
public enum CookStepTimers {
    /// Sets `owner`'s alarm for the step unless one of theirs already runs for it, so a second tap or a Siri request never
    /// sets a second one. `updateClock` records the new alarm's end date, read from `now` once the alarm is set, and that
    /// it was started in `cook`, the `startedAt` of the cook's progress. The caller saves that progress if nothing has
    /// yet, so the kitchen can show the recipe as cooking (`CookingNowBoard.timedCooks`). With no owner it throws `CookStepTimerOwnershipError.noTrustedOwner` and sets nothing.
    @MainActor
    public static func start(
        _ timer: CookModeSystemTimerViewModel,
        recipe: Recipe,
        step: RecipeStep,
        owner: String?,
        cook: String,
        registry: CookStepTimerRegistry,
        alarms: CookStepAlarms,
        now: () -> Date,
        updateClock: (_ change: (inout CookTimerClock) -> Void) -> Void
    ) async throws -> CookStepTimerStartOutcome {
        guard let owner else {
            throw CookStepTimerOwnershipError.noTrustedOwner
        }
        return try await registry.start(step: CookStepTimerRegistry.stepKey(owner: owner, recipeID: recipe.id, stepID: step.id)) {
            let alarmID = try await alarms.schedule(timer, recipe, step)
            let startedAt = now()
            updateClock {
                $0.start(
                    alarmID: alarmID,
                    duration: TimeInterval(timer.durationSeconds),
                    now: startedAt,
                    startedIn: .init(owner: owner, recipeID: recipe.id, cook: cook, at: startedAt)
                )
            }
            return alarmID
        }
    }

    /// Cancels `owner`'s alarm for the step. Returns false when they have no timer for it, and when no one is signed in:
    /// another account's alarm, and one no account owns, are never theirs to stop. `updateClock` takes the timer off the
    /// clock at once, so a recipe that was cooking only by this timer leaves the kitchen's list with it.
    @MainActor
    @discardableResult
    public static func cancel(
        recipe: Recipe,
        step: RecipeStep,
        owner: String?,
        registry: CookStepTimerRegistry,
        alarms: CookStepAlarms,
        now: () -> Date,
        updateClock: (_ change: (inout CookTimerClock) -> Void) -> Void
    ) throws -> Bool {
        guard let owner else {
            return false
        }
        let key = CookStepTimerRegistry.stepKey(owner: owner, recipeID: recipe.id, stepID: step.id)
        guard let alarmID = registry.alarmID(forStep: key) else {
            return false
        }
        try registry.cancel(step: key, cancelAlarm: alarms.cancel)
        let cancelledAt = now()
        updateClock { $0.end(alarmID: alarmID, now: cancelledAt) }
        return true
    }

    /// The pause between the last check and an automatic start, so the ring sweeps in after the tick lands.
    public static let autoStartDelay: Duration = .milliseconds(250)

    /// The end of an automatic start, once the pause is over. `owner` is the account whose check chose `timers` and `cook`
    /// the `startedAt` of their cook: when `ownerNow` names anyone else (they signed out, or another account signed in,
    /// during the pause or between two starts), or `progress` belongs to another cook (it was cleared during the pause),
    /// nothing more starts. Otherwise each timer whose step is still fully checked and that this cook's checks have not started
    /// before is reached: one already running is left as it is, the rest start through `start`, the path the ring uses,
    /// and a failure is reported with the message the step's ring shows. Returns the steps reached, for the caller to
    /// remember on the cook's progress as it is then (`CookModeProgress.rememberingAutoStarted`).
    @MainActor
    public static func autoStart(
        _ timers: [CookModeSystemTimerViewModel],
        chosenIn cook: String,
        by owner: String?,
        ownerNow: @MainActor () -> String?,
        steps: [RecipeStep],
        progress: CookModeProgress,
        runningStepIDs: Set<String>,
        start: @MainActor (CookModeSystemTimerViewModel) async throws -> CookStepTimerStartOutcome,
        failed: @MainActor (_ stepID: String, _ message: String) -> Void
    ) async -> [String] {
        guard owner != nil, progress.startedAt == cook else {
            return []
        }
        let stillToStart = CookAutoTimerPolicy.timersStillToStart(timers, steps: steps, stillChecked: Set(progress.checkedIngredientIDs))
        var reached: [String] = []
        for timer in stillToStart where !progress.autoStartedStepIDs.contains(timer.stepID) {
            guard ownerNow() == owner else {
                break
            }
            reached.append(timer.stepID)
            if runningStepIDs.contains(timer.stepID) {
                continue
            }
            do {
                _ = try await start(timer)
            } catch {
                failed(timer.stepID, CookAutoTimerPolicy.startFailureMessage(for: error, timer: timer))
            }
        }
        return reached
    }
}

/// The words a step's timer ring shows under itself.
public enum CookTimerRingText {
    public static let cancelFailed = "Could not cancel the system timer."

    public static func started(_ timer: CookModeSystemTimerViewModel) -> String {
        "\(timer.durationLabel) timer started."
    }

    public static func cancelled(_ timer: CookModeSystemTimerViewModel) -> String {
        "\(timer.durationLabel) timer cancelled."
    }

    /// The message a failed tap on the ring shows.
    public static func startFailed(_ error: Error, timer: CookModeSystemTimerViewModel) -> String {
        CookModeSystemTimerScheduler.message(for: error, fallback: timer.systemUnavailableMessage)
    }
}

/// The one line under a step's timer ring, if any.
public enum CookTimerRingLine: Equatable, Sendable {
    case status(String)
    case error(String)

    /// While the step's alarm runs the ring is the status, so the message from setting it is not repeated, and an
    /// automatic start's failure no longer applies. Otherwise a status wins over an error.
    public static func resolve(status: String?, error: String?, autoStartError: String?, alarmIsSet: Bool) -> CookTimerRingLine? {
        if let status, !alarmIsSet {
            return .status(status)
        }
        if let error = error ?? (alarmIsSet ? nil : autoStartError) {
            return .error(error)
        }
        return nil
    }
}
