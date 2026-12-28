import Foundation
import Testing
@testable import SpoonjoyCore

@MainActor
@Suite("Cook step timer registry")
struct CookStepTimerRegistryTests {
    private struct Failure: Error {}
    private let step = CookStepTimerRegistry.stepKey(owner: "chef-a", recipeID: "recipe-1", stepID: "step-2")
    private let otherStep = CookStepTimerRegistry.stepKey(owner: "chef-a", recipeID: "recipe-1", stepID: "step-3")

    @Test("a step key names the account that owns the timer, the recipe and the step")
    func stepKeyNamesOwnerRecipeAndStep() {
        #expect(step == "owned/chef%2Da/recipe%2D1/step%2D2")
        #expect(CookStepTimerRegistry.owner(ofKey: step) == "chef-a")
    }

    @Test("no two owners, recipes and steps share a key, whatever characters they hold")
    func stepKeysNeverCollide() {
        let triples = [
            ("a/b", "c", "d"), ("a", "b/c", "d"), ("a", "b", "c/d"), ("a#b", "c", "d"), ("a", "b#c", "d"),
            ("a%2Fb", "c", "d"), ("a", "%2F", "d"), ("é", "c", "d"), ("e\u{301}", "c", "d"), ("", "a", "b"), ("a", "", "b"),
        ]
        let keys = triples.map { CookStepTimerRegistry.stepKey(owner: $0.0, recipeID: $0.1, stepID: $0.2) }

        #expect(Set(keys).count == triples.count)
        #expect(keys.map { CookStepTimerRegistry.owner(ofKey: $0) } == triples.map { $0.0 as String? })
        #expect(keys.allSatisfy { !$0.contains("#") })
    }

    @Test("a key saved before timers had owners, or one that is not a whole owned key, has no owner")
    func unownedKeysHaveNoOwner() {
        #expect(CookStepTimerRegistry.owner(ofKey: "recipe-1#step-2") == nil)
        // A legacy key whose recipe id happens to look owned.
        #expect(CookStepTimerRegistry.owner(ofKey: "owned/chef/recipe/x#step") == nil)
        #expect(CookStepTimerRegistry.owner(ofKey: "owned/chef/recipe") == nil)
        #expect(CookStepTimerRegistry.owner(ofKey: "chef/recipe/step/more") == nil)
        #expect(CookStepTimerRegistry.owner(ofKey: "owned/%ZZ/recipe/step") == nil)
    }

    @Test("an alarm's owner is the account whose key holds it; a legacy or unknown alarm has none")
    func ownerOfAlarm() {
        let owned = UUID()
        let legacy = UUID()
        let registry = CookStepTimerRegistry(persisted: [step: owned.uuidString, "recipe-1#step-2": legacy.uuidString])

        #expect(registry.owner(ofAlarm: owned) == "chef-a")
        #expect(registry.owner(ofAlarm: legacy) == nil)
        #expect(registry.owner(ofAlarm: UUID()) == nil)
    }

    @Test("starting a step's timer keeps its alarm ID and saves it")
    func startKeepsAlarmID() async throws {
        let alarm = UUID()
        var saved: [[String: String]] = []
        let registry = CookStepTimerRegistry(persist: { saved.append($0) })

        let outcome = try await registry.start(step: step) { alarm }

        #expect(outcome == .started(alarm))
        #expect(registry.alarmID(forStep: step) == alarm)
        #expect(saved == [[step: alarm.uuidString]])
    }

    @Test("starting again while the step's timer runs sets no second alarm")
    func secondStartIsRefused() async throws {
        let alarm = UUID()
        let registry = CookStepTimerRegistry()
        var scheduled = 0
        _ = try await registry.start(step: step) { scheduled += 1; return alarm }

        let again = try await registry.start(step: step) { scheduled += 1; return UUID() }

        #expect(again == .alreadyRunning(alarm))
        #expect(scheduled == 1)
        #expect(again.message(startedMessage: "set") == CookStepTimerStartOutcome.alreadyRunningMessage)
        #expect(CookStepTimerStartOutcome.started(alarm).message(startedMessage: "set") == "set")
    }

    @Test("a second request while the first is still setting the alarm is ignored")
    func concurrentStartIsIgnored() async throws {
        let alarm = UUID()
        let registry = CookStepTimerRegistry()
        var inner: CookStepTimerStartOutcome?

        let outer = try await registry.start(step: step) {
            inner = try await registry.start(step: step) { UUID() }
            return alarm
        }

        #expect(inner == .alreadyStarting)
        #expect(outer == .started(alarm))
        #expect(CookStepTimerStartOutcome.alreadyStarting.message(startedMessage: "set") == CookStepTimerStartOutcome.alreadyRunningMessage)
    }

    @Test("a failed start leaves the step free to try again")
    func failedStartFreesStep() async throws {
        let registry = CookStepTimerRegistry()

        await #expect(throws: Failure.self) {
            _ = try await registry.start(step: step) { throw Failure() }
        }
        #expect(registry.alarmID(forStep: step) == nil)

        let alarm = UUID()
        #expect(try await registry.start(step: step) { alarm } == .started(alarm))
    }

    @Test("each step has its own timer")
    func stepsAreIndependent() async throws {
        let first = UUID()
        let second = UUID()
        let registry = CookStepTimerRegistry()

        _ = try await registry.start(step: step) { first }
        let other = try await registry.start(step: otherStep) { second }

        #expect(other == .started(second))
        #expect(registry.alarmIDsByStep == [step: first, otherStep: second])
    }

    @Test("running step ids are bare ids for one owner's recipe; another account's and unowned timers are not theirs")
    func runningStepIDsForRecipe() async throws {
        let registry = CookStepTimerRegistry(persisted: ["r1#s4": UUID().uuidString])
        _ = try await registry.start(step: CookStepTimerRegistry.stepKey(owner: "a", recipeID: "r1", stepID: "s1")) { UUID() }
        _ = try await registry.start(step: CookStepTimerRegistry.stepKey(owner: "a", recipeID: "r1", stepID: "s/2")) { UUID() }
        _ = try await registry.start(step: CookStepTimerRegistry.stepKey(owner: "a", recipeID: "r10", stepID: "s9")) { UUID() }
        _ = try await registry.start(step: CookStepTimerRegistry.stepKey(owner: "b", recipeID: "r1", stepID: "s3")) { UUID() }

        #expect(registry.runningStepIDs(forRecipe: "r1", owner: "a") == ["s1", "s/2"])
        #expect(registry.runningStepIDs(forRecipe: "r1", owner: "b") == ["s3"])
        #expect(registry.runningStepIDs(forRecipe: "none", owner: "a").isEmpty)
        #expect(registry.runningStepIDs(forRecipe: "r1", owner: nil).isEmpty)
    }

    @Test("cancel ends the step's alarm and frees the step")
    func cancelEndsAlarm() async throws {
        let alarm = UUID()
        var saved: [[String: String]] = []
        let registry = CookStepTimerRegistry(persist: { saved.append($0) })
        _ = try await registry.start(step: step) { alarm }
        var cancelled: [UUID] = []

        let didCancel = try registry.cancel(step: step) { cancelled.append($0) }

        #expect(didCancel)
        #expect(cancelled == [alarm])
        #expect(registry.alarmID(forStep: step) == nil)
        #expect(saved.last == [:])
    }

    @Test("cancel on a step with no timer does nothing")
    func cancelWithoutTimer() throws {
        let registry = CookStepTimerRegistry()
        var cancelled: [UUID] = []

        #expect(try registry.cancel(step: step) { cancelled.append($0) } == false)
        #expect(cancelled.isEmpty)
    }

    @Test("a refused cancel keeps the alarm so the cook can try again")
    func refusedCancelKeepsAlarm() async throws {
        let alarm = UUID()
        let registry = CookStepTimerRegistry()
        _ = try await registry.start(step: step) { alarm }

        #expect(throws: Failure.self) { try registry.cancel(step: step) { _ in throw Failure() } }
        #expect(registry.alarmID(forStep: step) == alarm)
    }

    @Test("an alarm stopped from the Live Activity frees its step")
    func forgetFreesStep() async throws {
        let alarm = UUID()
        let kept = UUID()
        let registry = CookStepTimerRegistry()
        _ = try await registry.start(step: step) { alarm }
        _ = try await registry.start(step: otherStep) { kept }

        registry.forget(alarmID: alarm)

        #expect(registry.alarmIDsByStep == [otherStep: kept])
    }

    @Test("alarms the system no longer has are dropped, and an unchanged map is not saved again")
    func reconcileDropsEndedAlarms() async throws {
        let ended = UUID()
        let running = UUID()
        var saves = 0
        let registry = CookStepTimerRegistry(persist: { _ in saves += 1 })
        _ = try await registry.start(step: step) { ended }
        _ = try await registry.start(step: otherStep) { running }

        registry.reconcile(activeAlarmIDs: [running])
        #expect(registry.alarmIDsByStep == [otherStep: running])
        #expect(saves == 3)

        registry.reconcile(activeAlarmIDs: [running])
        #expect(saves == 3)
    }

    @Test("taking over someone's timers leaves none that nobody can stop, and one timer to a step")
    func takeOverMovesEveryTimerAndCancelsASecondOne() async throws {
        let onlyTheirs = UUID(), theirSecond = UUID(), mine = UUID(), anothers = UUID()
        func key(_ owner: String, _ recipe: String) -> String {
            CookStepTimerRegistry.stepKey(owner: owner, recipeID: recipe, stepID: "step")
        }
        let registry = CookStepTimerRegistry(persisted: [
            key("guest", "soup"): onlyTheirs.uuidString,
            key("guest", "bread"): theirSecond.uuidString,
            key("chef", "bread"): mine.uuidString,
            key("other", "soup"): anothers.uuidString,
        ])

        // The system won't cancel the second alarm: it stays on record, to be tried again.
        registry.takeOver(from: "guest", to: "chef") { _ in throw Failure() }
        #expect(registry.alarmIDsByStep[key("chef", "soup")] == onlyTheirs)
        #expect(registry.alarmIDsByStep[key("guest", "bread")] == theirSecond)

        var cancelled: [UUID] = []
        registry.takeOver(from: "guest", to: "chef") { cancelled.append($0) }
        #expect(cancelled == [theirSecond])
        #expect(registry.alarmIDsByStep == [key("chef", "soup"): onlyTheirs, key("chef", "bread"): mine, key("other", "soup"): anothers])

        let before = registry.alarmIDsByStep
        registry.takeOver(from: "chef", to: "chef") { cancelled.append($0) }
        #expect(registry.alarmIDsByStep == before && cancelled == [theirSecond], "their own timers were stopped")
    }

    @Test("saved timers come back after a relaunch, skipping unreadable IDs")
    func restoresPersistedTimers() {
        let alarm = UUID()
        let registry = CookStepTimerRegistry(persisted: [step: alarm.uuidString, otherStep: "not-a-uuid"])

        #expect(registry.alarmIDsByStep == [step: alarm])
    }
}

@Suite("Journey alarm fixture")
struct NativeJourneyAlarmFixtureTests {
    @Test("the launch environment key turns the stand-in alarm on")
    func environmentKey() {
        #expect(NativeJourneyAlarmFixture.isRequested(environment: [NativeJourneyAlarmFixture.environmentKey: " TRUE "]))
        #expect(NativeJourneyAlarmFixture.isRequested(environment: [NativeJourneyAlarmFixture.environmentKey: "yes"]))
        #expect(NativeJourneyAlarmFixture.isRequested(environment: [NativeJourneyAlarmFixture.environmentKey: "1"]))
        #expect(!NativeJourneyAlarmFixture.isRequested(environment: [NativeJourneyAlarmFixture.environmentKey: "0"]))
        #expect(!NativeJourneyAlarmFixture.isRequested(environment: [:]))
    }
}
