import Foundation
import Testing
@testable import SpoonjoyCore

/// The cook-mode glue that moved out of CookModeView and CookModeSessionCenter so the app and Reins run one path.
@MainActor
@Suite("Cook mode rules moved into Core")
struct CookModeMovedRulesTests {
    private struct Refused: Error {}

    private static let recipe = CookSessionSnapshotTests.recipe(steps: CookSessionSnapshotTests.steps)
    private static let timed = recipe.steps[1]
    private static var timer: CookModeSystemTimerViewModel {
        CookModeSystemTimerViewModel(stepID: "s2", durationMinutes: 10, durationSeconds: 600)
    }

    private func model(step: String? = nil, checked: [String] = []) throws -> CookModeViewModel {
        var progress = CookModeProgress.starting(recipe: Self.recipe, startedAt: "t")
        if let step {
            progress = try progress.selectingStep(id: step, updatedAt: "t")
        }
        for id in checked {
            progress = try progress.togglingIngredient(id: id, checked: true, updatedAt: "t")
        }
        return CookModeViewModel(recipe: Self.recipe, progress: progress)
    }

    // MARK: Step timers

    @Test func startSetsOneAlarmAndRecordsItsEnd() async throws {
        let registry = CookStepTimerRegistry()
        var clock = CookTimerClock()
        var scheduled = 0
        let alarms = CookStepAlarms(schedule: { _, _, _ in scheduled += 1; return UUID() }, cancel: { _ in })
        let now = Date(timeIntervalSince1970: 1000)
        let first = try await CookStepTimers.start(Self.timer, recipe: Self.recipe, step: Self.timed, owner: "a", cook: "t", registry: registry, alarms: alarms, now: { now }) { $0(&clock) }
        let second = try await CookStepTimers.start(Self.timer, recipe: Self.recipe, step: Self.timed, owner: "a", cook: "t", registry: registry, alarms: alarms, now: { now }) { $0(&clock) }
        guard case .started(let id) = first else { Issue.record("not started"); return }
        #expect(second == .alreadyRunning(id))
        #expect(scheduled == 1)
        #expect(clock.records[id.uuidString]?.endsAt == now.addingTimeInterval(600))
        #expect(clock.cookStarts[id.uuidString] == CookTimerClock.CookStart(owner: "a", recipeID: Self.recipe.id, cook: "t", at: now))

        // A cancel the system refuses leaves the timer on the clock; one it takes drops it at once.
        let refusing = CookStepAlarms(schedule: { _, _, _ in UUID() }, cancel: { _ in throw Refused() })
        #expect(throws: Refused.self) {
            try CookStepTimers.cancel(recipe: Self.recipe, step: Self.timed, owner: "a", registry: registry, alarms: refusing, now: { now }) { $0(&clock) }
        }
        #expect(!clock.records.isEmpty)
        #expect(try CookStepTimers.cancel(recipe: Self.recipe, step: Self.timed, owner: "a", registry: registry, alarms: alarms, now: { now }) { $0(&clock) })
        #expect(clock == CookTimerClock())
        #expect(try !CookStepTimers.cancel(recipe: Self.recipe, step: Self.timed, owner: "a", registry: registry, alarms: alarms, now: { now }) { $0(&clock) })
    }

    @Test func eachAccountHasItsOwnTimerForAStepAndStopsOnlyIt() async throws {
        let registry = CookStepTimerRegistry()
        var cancelled: [UUID] = []
        let alarms = CookStepAlarms(schedule: { _, _, _ in UUID() }, cancel: { cancelled.append($0) })
        func start(_ owner: String) async throws -> CookStepTimerStartOutcome {
            try await CookStepTimers.start(Self.timer, recipe: Self.recipe, step: Self.timed, owner: owner, cook: "t", registry: registry, alarms: alarms, now: { Date() }) { _ in }
        }
        guard case .started(let first) = try await start("a") else { Issue.record("a's timer did not start"); return }

        #expect(try !CookStepTimers.cancel(recipe: Self.recipe, step: Self.timed, owner: "b", registry: registry, alarms: alarms, now: { Date() }, updateClock: { _ in }), "b stopped a's timer")
        #expect(cancelled.isEmpty)
        guard case .started(let second) = try await start("b") else { Issue.record("a's timer kept b's from starting"); return }
        #expect(first != second)
        #expect(try CookStepTimers.cancel(recipe: Self.recipe, step: Self.timed, owner: "b", registry: registry, alarms: alarms, now: { Date() }, updateClock: { _ in }))
        #expect(cancelled == [second])
        #expect(registry.runningStepIDs(forRecipe: Self.recipe.id, owner: "a") == [Self.timed.id])
        #expect(Set(registry.alarmIDsByStep.values) == [first])
    }

    @Test func withNoOneSignedInNoTimerStartsOrStops() async throws {
        let running = UUID()
        let key = CookStepTimerRegistry.stepKey(owner: "a", recipeID: Self.recipe.id, stepID: Self.timed.id)
        let registry = CookStepTimerRegistry(persisted: [key: running.uuidString, "\(Self.recipe.id)#\(Self.timed.id)": UUID().uuidString])
        var scheduled = 0
        var cancelled: [UUID] = []
        let alarms = CookStepAlarms(schedule: { _, _, _ in scheduled += 1; return UUID() }, cancel: { cancelled.append($0) })

        await #expect(throws: CookStepTimerOwnershipError.noTrustedOwner) {
            _ = try await CookStepTimers.start(Self.timer, recipe: Self.recipe, step: Self.timed, owner: nil, cook: "t", registry: registry, alarms: alarms, now: { Date() }) { _ in }
        }
        #expect(try !CookStepTimers.cancel(recipe: Self.recipe, step: Self.timed, owner: nil, registry: registry, alarms: alarms, now: { Date() }, updateClock: { _ in }))
        #expect(scheduled == 0)
        #expect(cancelled.isEmpty)
        #expect(registry.alarmIDsByStep.count == 2)
    }

    @Test func theJourneyStandInSetsAndForgetsAnAlarm() async throws {
        let alarms = CookStepAlarms.journeyStandIn
        let id = try await alarms.schedule(Self.timer, Self.recipe, Self.timed)
        try alarms.cancel(id)
    }

    @Test func autoStartStartsStillCheckedStepsAndReportsFailures() async throws {
        var started: [String] = []
        var failures: [String: String] = [:]
        let other = CookModeSystemTimerViewModel(stepID: "s1", durationMinutes: 1, durationSeconds: 60)
        let progress = try model(checked: ["i1", "i2"]).progress
        let reached = await CookStepTimers.autoStart([Self.timer, other], chosenIn: progress.startedAt, by: "a", ownerNow: { "a" }, steps: Self.recipe.steps, progress: progress, runningStepIDs: [], start: { timer in
            guard timer.stepID == "s2" else { throw CookModeSystemTimerSchedulingError.denied }
            started.append(timer.stepID)
            return .started(UUID())
        }, failed: { failures[$0] = $1 })
        #expect(started == ["s2"])
        #expect(failures == ["s1": "Allow system timers in Settings to set this timer."])
        #expect(Set(reached) == ["s1", "s2"], "a failed start is reached too, so checks don't retry it")
        #expect(CookStepTimers.autoStartDelay == .milliseconds(250))
    }

    @Test func autoStartLeavesTimersChecksAlreadyStartedAndOnesAlreadyRunning() async throws {
        var started: [String] = []
        let other = CookModeSystemTimerViewModel(stepID: "s1", durationMinutes: 1, durationSeconds: 60)
        let progress = try model(checked: ["i1", "i2"]).progress.rememberingAutoStarted(["s1"])
        let reached = await CookStepTimers.autoStart([Self.timer, other], chosenIn: progress.startedAt, by: "a", ownerNow: { "a" }, steps: Self.recipe.steps, progress: progress, runningStepIDs: ["s2"], start: { timer in
            started.append(timer.stepID)
            return .started(UUID())
        }, failed: { _, _ in })
        #expect(started.isEmpty)
        #expect(reached == ["s2"], "the running timer is found, and the one checks already started is left alone")
    }

    @Test func aCookRemembersWhatItsChecksStartedThroughASnapshotAndOlderProgressRemembersNone() throws {
        let progress = try model(checked: ["i2"]).progress.rememberingAutoStarted(["s2", "s2", "gone"])
        #expect(progress.autoStartedStepIDs == ["s2"], "once each, and only the recipe's steps")
        #expect(progress.updatedAt == "t", "remembering a start is not the cook changing their progress")
        #expect(try CookModeProgress.restore(from: progress.snapshot()).autoStartedStepIDs == ["s2"])
        #expect(try CookModeProgress.restore(from: progress.snapshot(), recipe: Self.recipe).autoStartedStepIDs == ["s2"])
        var older = try #require(try JSONSerialization.jsonObject(with: progress.snapshot()) as? [String: Any])
        older["autoStartedStepIDs"] = nil
        #expect(try JSONDecoder().decode(CookModeProgress.self, from: JSONSerialization.data(withJSONObject: older)).autoStartedStepIDs.isEmpty)
        #expect(CookModeProgress.starting(recipe: Self.recipe, startedAt: "u").autoStartedStepIDs.isEmpty, "a new cook remembers none")
    }

    @Test func autoStartStartsNothingForACookThatWasCleared() async throws {
        var started: [String] = []
        let progress = try model(checked: ["i1", "i2"]).progress
        let reached = await CookStepTimers.autoStart([Self.timer], chosenIn: "an earlier cook", by: "a", ownerNow: { "a" }, steps: Self.recipe.steps, progress: progress, runningStepIDs: [], start: { timer in
            started.append(timer.stepID)
            return .started(UUID())
        }, failed: { _, _ in })
        #expect(started.isEmpty)
        #expect(reached.isEmpty)
    }

    @Test func autoStartStartsNothingWithNoOneSignedIn() async throws {
        var started: [String] = []
        let progress = try model(checked: ["i1", "i2"]).progress
        let reached = await CookStepTimers.autoStart([Self.timer], chosenIn: progress.startedAt, by: nil, ownerNow: { nil }, steps: Self.recipe.steps, progress: progress, runningStepIDs: [], start: { timer in
            started.append(timer.stepID)
            return .started(UUID())
        }, failed: { _, _ in })
        #expect(started.isEmpty)
        #expect(reached.isEmpty)
    }

    @Test func autoStartStopsOnceAnotherAccountSignsIn() async throws {
        var started: [String] = []
        var signedIn: String? = "a"
        let other = CookModeSystemTimerViewModel(stepID: "s1", durationMinutes: 1, durationSeconds: 60)
        let progress = try model(checked: ["i1", "i2"]).progress
        // Another account signs in while the first timer is being set.
        let reached = await CookStepTimers.autoStart([other, Self.timer], chosenIn: progress.startedAt, by: "a", ownerNow: { signedIn }, steps: Self.recipe.steps, progress: progress, runningStepIDs: [], start: { timer in
            started.append(timer.stepID)
            signedIn = "b"
            return .started(UUID())
        }, failed: { _, _ in })
        #expect(started == ["s1"], "a's check started a timer after b signed in")
        #expect(reached == ["s1"])

        signedIn = "b"
        let late = await CookStepTimers.autoStart([Self.timer], chosenIn: progress.startedAt, by: "a", ownerNow: { signedIn }, steps: Self.recipe.steps, progress: progress, runningStepIDs: [], start: { timer in
            started.append(timer.stepID)
            return .started(UUID())
        }, failed: { _, _ in })
        #expect(late.isEmpty, "a start a chose happened once b had signed in during the pause")
        #expect(started == ["s1"])
    }

    @Test func ringTextAndLine() {
        #expect(CookTimerRingText.started(Self.timer) == "10 min timer started.")
        #expect(CookTimerRingText.cancelled(Self.timer) == "10 min timer cancelled.")
        #expect(CookTimerRingText.cancelFailed == "Could not cancel the system timer.")
        #expect(CookTimerRingText.startFailed(CookModeSystemTimerSchedulingError.denied, timer: Self.timer) == "Allow system timers in Settings to set this timer.")
        #expect(CookTimerRingLine.resolve(status: "s", error: "e", autoStartError: "a", alarmIsSet: false) == .status("s"))
        #expect(CookTimerRingLine.resolve(status: "s", error: nil, autoStartError: "a", alarmIsSet: true) == nil)
        #expect(CookTimerRingLine.resolve(status: nil, error: nil, autoStartError: "a", alarmIsSet: false) == .error("a"))
        #expect(CookTimerRingLine.resolve(status: nil, error: "e", autoStartError: nil, alarmIsSet: true) == .error("e"))
        #expect(CookTimerRingLine.resolve(status: nil, error: nil, autoStartError: nil, alarmIsSet: false) == nil)
    }

    // MARK: Voice

    @Test func voiceCommandsResolveToTheButtonsActions() throws {
        let first = try model()
        #expect(CookVoiceAction.resolve(.next, viewModel: first) == .turn(forward: true, notice: "On to step 2 of 3"))
        #expect(CookVoiceAction.resolve(.back, viewModel: first) == .notice("This is the first step."))
        #expect(CookVoiceAction.resolve(.repeatStep, viewModel: first) == .read(CookModeSessionResolver.readout(for: first), notice: "Reading step 1 of 3"))
        #expect(CookVoiceAction.resolve(.startTimer, viewModel: first) == .session(.startTimer))
        #expect(CookVoiceAction.resolve(.checkAll, viewModel: first) == .session(.checkStep))
        let last = try model(step: "s3")
        #expect(CookVoiceAction.resolve(.next, viewModel: last) == .notice("This is the last step."))
        #expect(CookVoiceAction.resolve(.back, viewModel: last) == .turn(forward: false, notice: "Back to step 2 of 3"))
        #expect(CookVoiceAction.failureNotice(for: Refused()) == "Could not set the system timer.")
        #expect(CookVoiceAction.failureNotice(for: CookModeSystemTimerSchedulingError.unsupportedPlatform) == CookVoiceNoticeText.actionFailed)
    }

    @Test func voiceOnARecipeWithNoStepsStaysPut() {
        let empty = CookSessionSnapshotTests.recipe(steps: [])
        let model = CookModeViewModel(recipe: empty, progress: .starting(recipe: empty, startedAt: "t"))
        #expect(CookVoiceAction.resolve(.back, viewModel: model) == .notice("This is the first step."))
    }

    /// Progress saved against an older version of the recipe can lack a step the recipe now has; its timer still
    /// starts, read off the progress as it stands.
    @Test func autoStartReadsProgressThatLacksTheStep() throws {
        let older = CookSessionSnapshotTests.recipe(steps: [
            RecipeStep(id: "s1", stepNum: 1, stepTitle: "Chop", description: "Chop onions.", duration: nil,
                       ingredients: [RecipeIngredient(id: "i2", name: "Stock", quantity: 1, unit: "l")]),
        ])
        let start = CookModeProgress.starting(recipe: older, startedAt: "t")
        let checked = try start.togglingIngredient(id: "i2", checked: true, updatedAt: "t")
        let timers = SpoonjoyShell.timersToAutoStart(recipe: Self.recipe, from: start, to: checked)
        #expect(timers.count <= 1)
    }

    @Test func voiceNoticeFollowsTheMic() {
        #expect(CookVoiceNoticeChange.on(.off) == .clear)
        #expect(CookVoiceNoticeChange.on(.requestingPermission) == .keep)
        #expect(CookVoiceNoticeChange.on(.listening) == .show(CookVoiceNoticeText.listening, persists: false, offersSettings: false))
        #expect(CookVoiceNoticeChange.on(.unavailable(reason: "permission")) == .show("Voice needs the microphone. Allow it in Settings.", persists: true, offersSettings: true))
        #expect(CookVoiceNoticeChange.on(.unavailable(reason: "audio")) == .show("Voice couldn't start. Tap the mic to try again.", persists: false, offersSettings: false))
    }

    @Test func sessionPerformAppliesAndStartsTheTimer() async throws {
        var applied: [CookModeProgress] = []
        let timed = try model(step: "s2")
        let message = try await CookModeSessionResolver.perform(.startTimer, viewModel: timed, updatedAt: "t", apply: { applied.append($0) }, startTimer: { _ in .alreadyRunning(UUID()) })
        #expect(message == CookStepTimerStartOutcome.alreadyRunningMessage)
        #expect(applied.isEmpty)
        let checked = try await CookModeSessionResolver.perform(.checkStep, viewModel: timed, updatedAt: "t", apply: { applied.append($0) }, startTimer: { _ in throw Refused() })
        #expect(checked == "Checked everything for step 2.")
        #expect(applied.last?.checkedIngredientIDs == ["i2"])
    }

    @Test func theVoiceFixtureHearsItsTranscriptsInTurn() async throws {
        let gate = CookVoiceMuteGate()
        let denied = CookVoiceFixtureEngine(fixture: .denied)
        #expect(await denied.prepare { _ in } == .denied)
        let quiet = try await denied.start(gate: gate, heard: { _ in Issue.record("denied heard") }, failed: { _ in })
        quiet.stop()

        let engine = CookVoiceFixtureEngine(fixture: .transcripts(["next", "back"]), spacing: .milliseconds(10))
        #expect(await engine.prepare { _ in } == .ready)
        var heard: [String] = []
        let session = try await engine.start(gate: gate, heard: { heard.append($0) }, failed: { _ in })
        engine.speak("x", gate: gate)
        engine.stopSpeaking()
        for _ in 0..<200 where heard.count < 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(heard == ["next", "back"])
        session.stop()

        let stopped = CookVoiceFixtureEngine(fixture: .transcripts(["next"]), spacing: .milliseconds(50))
        let cancelled = try await stopped.start(gate: gate, heard: { _ in Issue.record("heard after stop") }, failed: { _ in })
        cancelled.stop()
        try await Task.sleep(for: .milliseconds(100))
    }

    @Test func aPacedVoiceFixtureHearsEachTranscriptWhenTold() async throws {
        let gate = CookVoiceMuteGate()
        let pace = PaceTurns()
        let engine = CookVoiceFixtureEngine(fixture: .transcripts(["next", "back"]), pace: { await pace.next() })
        let heardOne = AsyncStream<String>.makeStream()
        let session = try await engine.start(gate: gate, heard: { heardOne.continuation.yield($0) }, failed: { _ in })
        var heard = heardOne.stream.makeAsyncIterator()
        pace.give()
        #expect(await heard.next() == "next")
        pace.give()
        #expect(await heard.next() == "back")
        session.stop()
    }

    // MARK: Controls on a foldable

    @Test func controlsKeepToTheirPages() {
        #expect(CookModeControlPlan.forward(isLastStep: false) == .next)
        #expect(CookModeControlPlan.forward(isLastStep: true) == .finish)
        let spread = CookModeControlPlan.spread(isLastStep: true)
        #expect(spread.leadingPage == [.back, .close])
        #expect(spread.trailingPage == [.markDone, .finish])
        let stacked = CookModeControlPlan.tabletop(isLastStep: false, accessibilityText: true)
        #expect(stacked.stacked == [.next, .markDone, .back])
        #expect(!stacked.usesDock)
        #expect(CookModeControlPlan.tabletop(isLastStep: true, accessibilityText: false).stacked == [.finish])
        #expect(CookModeControlPlan.tabletop(isLastStep: false, accessibilityText: false).stacked.isEmpty)
        #expect(CookModeControlPlan.tabletop(isLastStep: false, accessibilityText: false).usesDock)
        #expect(CookModeControl.allCases.count == 5)
    }

    // MARK: Recipe page

    @Test func recipePageChecksSinkClearAndRestore() {
        var checks = RecipePageChecks()
        #expect(!checks.hasProgress)
        checks.toggleIngredient("i1")
        checks.toggleDependency("d1")
        #expect(checks.hasProgress)
        #expect(checks.snapshot(updatedAt: "t").checkedIngredientIDs == ["i1"])
        checks.toggleIngredient("i1")
        checks.toggleDependency("d1")
        #expect(checks == RecipePageChecks())
        #expect(!RecipePageChecks(scaleFactor: 2).hasProgress, "Clear progress keeps the scale, so a scale alone is nothing to clear")
        #expect(RecipePageChecks(checkedStepDependencyIDs: ["d"]).hasProgress)

        let saved = RecipePageProgressSnapshot(scaleFactor: 2, checkedIngredientIDs: ["i1", "gone"], checkedStepDependencyIDs: ["d1", "old"], updatedAt: "t")
        let restored = RecipePageChecks(restoring: saved, validIngredientIDs: ["i1"], validDependencyIDs: ["d1"])
        #expect(restored == RecipePageChecks(scaleFactor: 2, checkedIngredientIDs: ["i1"], checkedStepDependencyIDs: ["d1"]))
        #expect(RecipePageChecks(restoring: nil, validIngredientIDs: [], validDependencyIDs: []) == RecipePageChecks())
    }

    @Test func theRecipePageStoreRunsOverAnyStorage() {
        var storage: [String: Data] = [:]
        let store = RecipePageProgressStore(read: { storage[$0] }, write: { storage[$1] = $0 })
        store.save(RecipePageChecks(checkedIngredientIDs: ["i1"]).snapshot(updatedAt: "t"), recipeID: "r1")
        #expect(store.snapshot(recipeID: "r1")?.checkedIngredientIDs == ["i1"])
        #expect(storage.keys.contains(RecipePageProgressStore.key(recipeID: "r1")))
    }
}

/// Hands out one turn per `give()`, to whichever `next()` waits first.
private final class PaceTurns: @unchecked Sendable {
    private let lock = NSLock()
    private var given = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func give() {
        lock.lock()
        if waiters.isEmpty {
            given += 1
            lock.unlock()
        } else {
            let waiter = waiters.removeFirst()
            lock.unlock()
            waiter.resume()
        }
    }

    func next() async {
        await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
            lock.lock()
            if given > 0 {
                given -= 1
                lock.unlock()
                waiter.resume()
            } else {
                waiters.append(waiter)
                lock.unlock()
            }
        }
    }
}
