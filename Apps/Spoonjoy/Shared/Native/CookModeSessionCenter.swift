import Combine
import Foundation
import SpoonjoyCore
#if os(macOS)
import AppKit
import UserNotifications
#endif

enum CookModeSessionError: Error, Equatable {
    case notCooking
}

/// Shows the open cook session outside the app. On iOS this is the session Live Activity.
@MainActor
protocol CookSessionActivityObserving: AnyObject {
    /// The step, checklist or timers changed. `finished` is true from Finish cooking until the cook carries on.
    func cookSessionChanged(_ snapshot: CookSessionSnapshot, deepLink: URL, finished: Bool)
    /// Cook mode closed.
    func cookSessionEnded()
}

/// Lets Siri, Shortcuts and the Live Activity drive cook mode. Each window's cook-mode screen registers while it is
/// on screen; Siri, the Live Activity and the session activity follow the one the cook used last
/// (`CookSessionRegistry`), and every command goes through the same view model methods the buttons use. A screen's
/// own voice commands and automatic timer starts go through its own registration.
@MainActor
final class CookModeSessionCenter {
    struct Registration {
        let viewModel: () -> CookModeViewModel
        let apply: (CookModeProgress) -> Void
        /// Returns the outcome, so a second start for a step that already has a timer says so instead of setting another.
        let startTimer: @MainActor (CookModeSystemTimerViewModel) async throws -> CookStepTimerStartOutcome
        /// An auto-start that failed, with the message the step's ring shows.
        var timerStartFailed: @MainActor (_ stepID: String, _ message: String) -> Void = { _, _ in }
        /// Turns the mic back on when this screen replaced one that had it on (a fold, a rotation, a resize).
        var resumeVoice: @MainActor () -> Void = {}
        /// Turns the mic off because another window's mic came on: one live mic at a time.
        var stopVoice: @MainActor () -> Void = {}
    }

    static let shared = CookModeSessionCenter()

    private static let stepTimersDefaultsKey = "cookMode.stepTimerAlarms"
    private static let timerClockDefaultsKey = "cookMode.stepTimerClock"

    /// The system alarm per step for each account. It outlives cook mode, and the account's sign-out, because a step
    /// timer keeps running after the cook leaves.
    let stepTimers = CookStepTimerRegistry(
        persisted: UserDefaults.standard.dictionary(forKey: CookModeSessionCenter.stepTimersDefaultsKey) as? [String: String] ?? [:],
        persist: { UserDefaults.standard.set($0, forKey: CookModeSessionCenter.stepTimersDefaultsKey) }
    )

    /// Journeys run on a simulator that refuses AlarmKit, so they ask for a stand-in alarm (DEBUG builds only).
    static var usesJourneyAlarmFixture: Bool {
#if DEBUG
        NativeJourneyAlarmFixture.isRequested(environment: ProcessInfo.processInfo.environment)
#else
        false
#endif
    }

    /// How step alarms are set: AlarmKit, the Mac's in-app countdown, or the journeys' stand-in. Here, beside the
    /// registry, so the recipe page's start (`pageChecksChanged`) sets them the way cook mode does.
    static var alarms: CookStepAlarms {
#if os(macOS)
        usesJourneyAlarmFixture ? .journeyStandIn : CookModeInAppTimers.alarms
#else
        usesJourneyAlarmFixture ? .journeyStandIn : CookModeAlarmKitTimerScheduler.alarms
#endif
    }

    /// Each running alarm's end date, length and pause state, which the registry does not keep. It outlives cook
    /// mode with the alarms, so a reopened session still shows how long each timer has left. The kitchen's list follows
    /// `$timerClock`, since a started timer puts its recipe on the stove.
    @Published private(set) var timerClock: CookTimerClock = {
        guard let data = UserDefaults.standard.data(forKey: CookModeSessionCenter.timerClockDefaultsKey),
              let clock = try? JSONDecoder().decode(CookTimerClock.self, from: data) else {
            return CookTimerClock()
        }
        return clock
    }()

    weak var activityObserver: CookSessionActivityObserving? {
        didSet { publishSession() }
    }

    /// The account signed in now (the root view follows `trustedAccountID`). Cook mode, the session Live Activity, Siri
    /// and the timer Live Activity's buttons see, start and stop only its step timers; with no one signed in, none.
    private(set) var owner: String?

    /// The cook signed out, or another account signed in. The session on show was the previous account's, so it ends;
    /// their step alarms keep running, and stay theirs, and a start their checks chose no longer happens.
    func setOwner(_ owner: String?) {
        guard owner != self.owner else {
            return
        }
        let replacesAnAccount = self.owner != nil
        self.owner = owner
        if replacesAnAccount {
            activityObserver?.cookSessionEnded()
        } else {
            publishSession()
        }
    }

    /// Whether the alarm is a step timer of the account signed in now. Another account's, and one no account owns,
    /// is never theirs to pause, resume or stop.
    func owns(alarmID: UUID) -> Bool {
        owner != nil && stepTimers.owner(ofAlarm: alarmID) == owner
    }

    /// Whether the cook's layout lists each step's amounts (`RecipeLayout.stepAmounts`). Off, cook mode has nothing to
    /// check, so "check all" checks nothing and the Live Activity counts steps.
    private(set) var showsStepAmounts = true

    func setShowsStepAmounts(_ shows: Bool) {
        guard shows != showsStepAmounts else {
            return
        }
        showsStepAmounts = shows
        publishSession()
    }

    private var stepTimersSubscription: AnyCancellable?

    private var screens = CookSessionRegistry<Registration>()

    /// The registration Siri, the Live Activity and the session activity act on: the screen the cook used last.
    var registration: Registration? {
        screens.ownerEntry
    }

    private init() {
        // The registry publishes before it stores, so the published value is the one to draw.
        stepTimersSubscription = stepTimers.$alarmIDsByStep
            .dropFirst()
            .sink { [weak self] alarmIDsByStep in
                MainActor.assumeIsolated {
                    self?.publishSession(alarmIDsByStep: alarmIDsByStep)
                }
            }
#if os(macOS)
        CookModeInAppTimers.restore(self)
#endif
    }

    var isCooking: Bool {
        registration != nil
    }

    /// `token` names the cook-mode screen. Registering makes it the screen the session follows.
    func register(token: UUID, isActive: Bool, _ registration: Registration) {
        let recipeID = registration.viewModel().recipe.id
        let registered = screens.register(token, recipeID: recipeID, entry: registration, at: Date().timeIntervalSinceReferenceDate, isActive: isActive)
        publishSession()
        if registered.resumesVoice {
            registration.resumeVoice()
        }
    }

    /// The cook used this screen: its progress changed here, or it was spoken to. The session follows it.
    func use(token: UUID) {
        if screens.use(token) {
            publishSession()
        }
    }

    /// How long to let every window report its new scene phase before deciding whether one came forward alone.
    static let sceneSettleDelay: Duration = .milliseconds(300)

    /// The screen's window became active. It takes the session only if it is the one cook window active once the
    /// phases settle: in Split View both windows come back together after unlocking, Control Center or an alert.
    func sceneBecameActive(token: UUID) {
        screens.sceneActive(token, true)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.sceneSettleDelay)
            guard let self, self.screens.claimIfOnlyActive(token) else {
                return
            }
            self.publishSession()
        }
    }

    func sceneLeftActive(token: UUID) {
        screens.sceneActive(token, false)
    }

    /// This screen's mic came on, so every other window's mic goes off.
    func voiceTurnedOn(token: UUID) {
        for other in screens.entries(except: token) {
            other.stopVoice()
        }
    }

    /// Leaving cook mode. When another window is still cooking, the session passes to it; when none is, the session
    /// activity ends. A running step timer belongs to the system alarm and keeps going, with its own alarm activity.
    /// A screen rebuilt mid-cook gets the session's place and the mic back, whichever of the two screens SwiftUI shows
    /// first; while the owner's replacement may still appear, the activity waits instead of switching recipes.
    func unregister(token: UUID, voiceOn: Bool) {
        let left = screens.unregister(token, voiceOn: voiceOn, at: Date().timeIntervalSinceReferenceDate)
        left.resumeVoiceIn?.resumeVoice()
        if left.sessionEnded {
            activityObserver?.cookSessionEnded()
        } else if left.awaitsReplacement {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(CookSessionRegistry<Registration>.rebuildWindow))
                self?.publishSession()
            }
        } else if left.ownerChanged {
            publishSession()
        }
    }

    /// `owner` made or saved this change. When it logs a cook, their timers no longer keep the recipe on the stove.
    func changeMade(_ change: NativeQueuedMutation?, by owner: String?) {
        guard let owner, let recipeID = change?.loggedCookRecipeID else {
            return
        }
        updateTimerClock { $0.cookLogged(recipeID: recipeID, owner: owner) }
    }

    func updateTimerClock(_ change: (inout CookTimerClock) -> Void) {
        var clock = timerClock
        change(&clock)
        guard clock != timerClock else {
            return
        }
        timerClock = clock
        if let data = try? JSONEncoder().encode(clock) {
            UserDefaults.standard.set(data, forKey: Self.timerClockDefaultsKey)
        }
        publishSession()
    }

    /// Sends the open session to the activity observer. `progress` is passed when it may not have reached the view
    /// yet, such as a Live Activity button handled in the background.
    func publishSession(progress: CookModeProgress? = nil, alarmIDsByStep: [String: UUID]? = nil) {
        guard let activityObserver, let registration else {
            return
        }
        let viewModel = registration.viewModel()
        let recipe = viewModel.recipe
        let current = progress ?? viewModel.progress
        let board = timerClock.board(recipe: recipe, alarmIDsByStep: alarmIDsByStep ?? stepTimers.alarmIDsByStep, owner: owner)
        activityObserver.cookSessionChanged(
            CookSessionSnapshot.make(recipe: recipe, progress: current, board: board, showsStepAmounts: showsStepAmounts),
            deepLink: DeepLinkURLBuilder.url(for: .recipeDetail(id: recipe.id, presentation: .cook)),
            finished: CookSessionSnapshot.isFinished(recipe: recipe, progress: current)
        )
    }

    /// A pause between the last check and the timer starting, so the ring sweeps in after the tick lands.
    static let autoStartDelay = CookStepTimers.autoStartDelay

    /// Called on every change to the open session's checks. When a check completes a step's ingredients and the step
    /// has a duration (`CookAutoTimerPolicy`), the step's timer starts after the pause through the same path the ring
    /// uses, so it is still one alarm per step, and the cook's progress remembers it: checks start a step's timer at
    /// most once in a cook. The start is the account's that checked: if another signs in, or the cook signs out, during
    /// the pause or while the alarm is set, it stops there. Progress that arrives from another device does not come here.
    func checksChanged(token: UUID, from previous: CookModeProgress, to next: CookModeProgress) {
        guard let registration = screens.entry(for: token), previous.checkedIngredientIDs != next.checkedIngredientIDs else {
            return
        }
        let recipe = registration.viewModel().recipe
        let timers = SpoonjoyShell.timersToAutoStart(recipe: recipe, from: previous, to: next)
        guard !timers.isEmpty else {
            return
        }
        let cook = next.startedAt
        let owner = self.owner
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.autoStartDelay)
            // An uncheck during the pause, leaving cook mode, a new cook or another account calls the start off.
            guard let self, let current = self.screens.entry(for: token) else {
                return
            }
            let reached = await CookStepTimers.autoStart(
                timers,
                chosenIn: cook,
                by: owner,
                ownerNow: { self.owner },
                steps: recipe.steps,
                progress: current.viewModel().progress,
                runningStepIDs: self.stepTimers.runningStepIDs(forRecipe: recipe.id, owner: owner),
                start: { try await current.startTimer($0) },
                failed: { current.timerStartFailed($0, $1) }
            )
            let progress = current.viewModel().progress
            guard !reached.isEmpty, progress.startedAt == cook, self.owner == owner else {
                return
            }
            current.apply(progress.rememberingAutoStarted(reached))
        }
    }

    /// A check on the recipe page (`RecipeDetailView`): the cook's own, as in cook mode, so a check that completes a timed
    /// step starts its timer after the same pause, in the same cook and through the same alarms, and the cook's progress
    /// remembers it. `progress` reads the cook as it is when the pause is over; `record` saves it. As in cook mode, the
    /// start is the checking account's, and stops there once another signs in or the cook signs out. Opening the page,
    /// and progress restored or synced, never come here.
    func pageChecksChanged(
        recipe: Recipe,
        from previous: CookModeProgress,
        to next: CookModeProgress,
        progress: @escaping @MainActor () -> CookModeProgress?,
        record: @escaping @MainActor (CookModeProgress) -> Void,
        failed: @escaping @MainActor (String) -> Void
    ) {
        let timers = SpoonjoyShell.timersToAutoStart(recipe: recipe, from: previous, to: next)
        guard !timers.isEmpty else {
            return
        }
        let cook = next.startedAt
        let owner = self.owner
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.autoStartDelay)
            guard let self, let current = progress() else {
                return
            }
            let reached = await CookStepTimers.autoStart(
                timers,
                chosenIn: cook,
                by: owner,
                ownerNow: { self.owner },
                steps: recipe.steps,
                progress: current,
                runningStepIDs: self.stepTimers.runningStepIDs(forRecipe: recipe.id, owner: owner),
                start: { timer in
                    guard let step = recipe.steps.first(where: { $0.id == timer.stepID }) else {
                        throw CookModeSessionError.notCooking
                    }
                    return try await CookStepTimers.start(
                        timer, recipe: recipe, step: step, owner: owner, cook: cook, registry: self.stepTimers, alarms: Self.alarms, now: Date.init,
                        updateClock: self.updateTimerClock
                    )
                },
                failed: { _, message in failed(message) }
            )
            guard !reached.isEmpty, self.owner == owner, let latest = progress(), latest.startedAt == cook else {
                return
            }
            record(latest.rememberingAutoStarted(reached))
        }
    }

    /// The step on screen, for the annotated on-screen entity.
    func onScreenStep() -> CookModeOnScreenStep? {
        registration?.viewModel().onScreenStep
    }

    /// Siri, Shortcuts and the Live Activity: the screen the cook used last.
    func perform(_ command: CookModeSessionCommand, updatedAt: String = ISO8601DateFormatter().string(from: Date())) async throws -> String {
        guard let registration else {
            throw CookModeSessionError.notCooking
        }
        return try await perform(command, on: registration, updatedAt: updatedAt)
    }

    /// A screen's own voice commands act on that screen's recipe, whichever window owns the session.
    func perform(_ command: CookModeSessionCommand, token: UUID) async throws -> String {
        guard let registration = screens.entry(for: token) else {
            throw CookModeSessionError.notCooking
        }
        // Speaking to this window is using it, so the session follows it.
        use(token: token)
        return try await perform(command, on: registration, updatedAt: ISO8601DateFormatter().string(from: Date()))
    }

    private func perform(_ command: CookModeSessionCommand, on registration: Registration, updatedAt: String) async throws -> String {
        try await CookModeSessionResolver.perform(
            command,
            viewModel: registration.viewModel(),
            updatedAt: updatedAt,
            apply: { progress in
                registration.apply(progress)
                publishSession(progress: progress)
            },
            startTimer: { try await registration.startTimer($0) }
        )
    }
}

struct CookModeOnScreenStep: Equatable {
    let recipeID: String
    let recipeTitle: String
    let stepID: String
    let stepNumber: Int
    let stepTitle: String

    var entityID: String {
        "\(recipeID)#\(stepID)"
    }
}

extension CookModeViewModel {
    var onScreenStep: CookModeOnScreenStep? {
        guard let step = activeStep else {
            return nil
        }
        return CookModeOnScreenStep(recipeID: recipe.id, recipeTitle: recipe.title, stepID: step.id, stepNumber: step.stepNum, stepTitle: step.stepTitle ?? "Step \(step.stepNum)")
    }
}

#if os(macOS)
/// The Mac's step timers. macOS has no AlarmKit, so a step's timer counts down in the app, on the same registry and
/// clock the iPhone's alarms use, so the ring, Cancel, Siri and the automatic start all work unchanged. When it ends,
/// the Mac plays a sound (or bounces the Dock icon when Spoonjoy is behind other windows) and frees the step. A
/// notification is scheduled too when Spoonjoy may send them, so the end is announced even if Spoonjoy has quit.
@MainActor
enum CookModeInAppTimers {
    private static var finishTasks: [UUID: Task<Void, Never>] = [:]

    static var alarms: CookStepAlarms {
        CookStepAlarms(
            schedule: { timer, recipe, step in
                let alarmID = UUID()
                let duration = TimeInterval(timer.durationSeconds)
                arm(alarmID, after: duration)
                scheduleNotification(
                    alarmID,
                    after: duration,
                    title: "\(step.stepTitle ?? recipe.title) is ready",
                    body: "\(timer.durationLabel) timer for \(recipe.title), step \(step.stepNum)"
                )
                return alarmID
            },
            cancel: { alarmID in
                finishTasks.removeValue(forKey: alarmID)?.cancel()
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [alarmID.uuidString])
            }
        )
    }

    /// Picks up after a relaunch: timers still running count on, and the steps whose timers ended while Spoonjoy was
    /// closed are freed.
    static func restore(_ center: CookModeSessionCenter) {
        guard !CookModeSessionCenter.usesJourneyAlarmFixture else {
            return
        }
        let now = Date()
        let clock = center.timerClock
        let live = clock.liveAlarmIDs(at: now)
        center.stepTimers.reconcile(activeAlarmIDs: live)
        center.updateTimerClock { $0.retain(activeAlarmIDs: live, now: now) }
        for alarmID in live {
            if let record = clock.records[alarmID.uuidString], record.pausedRemaining == nil {
                arm(alarmID, after: record.endsAt.timeIntervalSince(now))
            }
        }
    }

    private static func arm(_ alarmID: UUID, after delay: TimeInterval) {
        finishTasks[alarmID]?.cancel()
        finishTasks[alarmID] = Task { @MainActor in
            try? await Task.sleep(for: .seconds(max(0, delay)))
            guard !Task.isCancelled else {
                return
            }
            finish(alarmID)
        }
    }

    private static func finish(_ alarmID: UUID) {
        finishTasks[alarmID] = nil
        let center = CookModeSessionCenter.shared
        guard center.stepTimers.alarmIDsByStep.values.contains(alarmID) else {
            return
        }
        if NSApp.isActive {
            NSSound(named: "Glass")?.play()
        } else {
            NSApp.requestUserAttention(.informationalRequest)
        }
        center.stepTimers.forget(alarmID: alarmID)
        center.updateTimerClock { $0.retain(activeAlarmIDs: Set(center.stepTimers.alarmIDsByStep.values), now: Date()) }
    }

    /// Asks once whether Spoonjoy may notify, without holding up the timer, and schedules the end's notification if so.
    private static func scheduleNotification(_ alarmID: UUID, after delay: TimeInterval, title: String, body: String) {
        Task {
            let notifications = UNUserNotificationCenter.current()
            var status = await notifications.notificationSettings().authorizationStatus
            if status == .notDetermined {
                status = (try? await notifications.requestAuthorization(options: [.alert, .sound])) == true ? .authorized : .denied
            }
            guard status == .authorized || status == .provisional, delay > 0 else {
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
            try? await notifications.add(UNNotificationRequest(identifier: alarmID.uuidString, content: content, trigger: trigger))
        }
    }
}
#endif
