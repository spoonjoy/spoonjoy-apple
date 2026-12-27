import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Cook timer clock")
struct CookTimerClockTests {
    static let a = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    static let b = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
    static let t0 = Date(timeIntervalSince1970: 1_000)

    static var recipe: Recipe {
        CookSessionSnapshotTests.recipe(steps: CookSessionSnapshotTests.steps)
    }

    @Test func startRecordsTheEndDate() {
        var clock = CookTimerClock()
        clock.start(alarmID: Self.a, duration: 600, now: Self.t0)
        let record = clock.records[Self.a.uuidString]
        #expect(record == CookTimerClock.Record(duration: 600, endsAt: Self.t0.addingTimeInterval(600), pausedRemaining: nil))
    }

    @Test func pauseFreezesTheRemainingTimeAndResumeMovesTheEnd() {
        var clock = CookTimerClock()
        clock.start(alarmID: Self.a, duration: 600, now: Self.t0)
        clock.pause(alarmID: Self.a, now: Self.t0.addingTimeInterval(100))
        #expect(clock.records[Self.a.uuidString]?.pausedRemaining == 500)

        // A second pause keeps the first remaining time.
        clock.pause(alarmID: Self.a, now: Self.t0.addingTimeInterval(300))
        #expect(clock.records[Self.a.uuidString]?.pausedRemaining == 500)

        clock.resume(alarmID: Self.a, now: Self.t0.addingTimeInterval(1_000))
        let resumed = clock.records[Self.a.uuidString]
        #expect(resumed?.pausedRemaining == nil)
        #expect(resumed?.endsAt == Self.t0.addingTimeInterval(1_500))
        #expect(resumed?.duration == 600)
    }

    @Test func pauseAfterTheEndKeepsNoNegativeTime() {
        var clock = CookTimerClock()
        clock.start(alarmID: Self.a, duration: 60, now: Self.t0)
        clock.pause(alarmID: Self.a, now: Self.t0.addingTimeInterval(120))
        #expect(clock.records[Self.a.uuidString]?.pausedRemaining == 0)
    }

    @Test func resumeOfARunningTimerAndUnknownAlarmsAreIgnored() {
        var clock = CookTimerClock()
        clock.start(alarmID: Self.a, duration: 600, now: Self.t0)
        let before = clock
        clock.resume(alarmID: Self.a, now: Self.t0.addingTimeInterval(50))
        clock.pause(alarmID: Self.b, now: Self.t0)
        clock.resume(alarmID: Self.b, now: Self.t0)
        #expect(clock == before)
    }

    @Test func retainDropsEndedAlarms() {
        var clock = CookTimerClock()
        clock.start(alarmID: Self.a, duration: 600, now: Self.t0)
        clock.start(alarmID: Self.b, duration: 60, now: Self.t0)
        clock.retain(activeAlarmIDs: [Self.b], now: Self.t0)
        #expect(Set(clock.records.keys) == [Self.b.uuidString])
    }

    private static func cook(_ recipeID: String, at: Date = t0) -> CookTimerClock.CookStart {
        .init(owner: "me", recipeID: recipeID, cook: "c1", at: at)
    }

    @Test func aTimerThatRanOutLeavesItsCookStartedAndACancelledOneDoesNot() {
        let paused = UUID()
        var clock = CookTimerClock()
        clock.start(alarmID: Self.a, duration: 60, now: Self.t0, startedIn: Self.cook("rang"))
        clock.start(alarmID: Self.b, duration: 600, now: Self.t0, startedIn: Self.cook("cancelled"))
        clock.start(alarmID: paused, duration: 60, now: Self.t0, startedIn: Self.cook("paused"))
        clock.pause(alarmID: paused, now: Self.t0.addingTimeInterval(30))

        // An alarm goes off a moment before the end the clock recorded for it.
        clock.retain(activeAlarmIDs: [], now: Self.t0.addingTimeInterval(59))
        #expect(clock.records.isEmpty)
        #expect(clock.cookStarts.keys.sorted() == [Self.a.uuidString])
        #expect(clock.cookStarts[Self.a.uuidString]?.recipeID == "rang")
        #expect(clock.cookStarts[Self.a.uuidString]?.rangAt == Self.t0.addingTimeInterval(60))

        // Ending a timer the clock no longer has changes nothing.
        let ended = clock
        clock.end(alarmID: Self.a, now: Self.t0)
        #expect(clock == ended)
    }

    @Test func aStartedCookIsForgottenOnceTheKitchenWouldDropIt() {
        let later = Self.t0.addingTimeInterval(CookingNowBoard.staleInterval)
        var clock = CookTimerClock()
        clock.start(alarmID: Self.a, duration: 60, now: Self.t0, startedIn: Self.cook("old"))
        clock.end(alarmID: Self.a, now: Self.t0.addingTimeInterval(60))
        clock.start(alarmID: Self.b, duration: 60, now: later.addingTimeInterval(-1))
        #expect(clock.cookStarts.count == 1)
        clock.start(alarmID: Self.b, duration: 60, now: later, startedIn: Self.cook("new", at: later))
        #expect(clock.cookStarts == [Self.b.uuidString: Self.cook("new", at: later)])
    }

    @Test func aClockSavedBeforeTimersRememberedTheirCookStillLoads() throws {
        let saved = Data(#"{"records":{"00000000-0000-0000-0000-00000000000A":{"duration":600,"endsAt":100}}}"#.utf8)
        let clock = try JSONDecoder().decode(CookTimerClock.self, from: saved)
        #expect(clock.records.count == 1)
        #expect(clock.cookStarts.isEmpty)
    }

    @Test func boardJoinsTheRegistryWithTheClockForOneOwnersRecipe() {
        func key(_ owner: String, _ recipe: String, _ step: String) -> String {
            CookStepTimerRegistry.stepKey(owner: owner, recipeID: recipe, stepID: step)
        }
        var clock = CookTimerClock()
        clock.start(alarmID: Self.a, duration: 600, now: Self.t0)
        clock.start(alarmID: Self.b, duration: 300, now: Self.t0)
        clock.pause(alarmID: Self.b, now: Self.t0.addingTimeInterval(60))
        let others = [UUID(), UUID(), UUID()]
        for other in others {
            clock.start(alarmID: other, duration: 60, now: Self.t0)
        }
        let alarms = [
            key("me", "r1", "s2"): Self.a,
            key("me", "r1", "s1"): Self.b,
            key("me", "r2", "s1"): others[0],
            // Another account's timer for the same step, and one saved before timers had owners.
            key("you", "r1", "s3"): others[1],
            "r1#s3": others[2],
            // A step whose alarm the clock never saw has no end date, so it is left out.
            key("me", "r1", "s3"): UUID(),
        ]
        let board = clock.board(recipe: Self.recipe, alarmIDsByStep: alarms, owner: "me")
        // The running timer comes first; the paused one follows by time left, whatever its stale end date.
        #expect(board.ordered == [
            CookTimerEntry(id: key("me", "r1", "s2"), stepNumber: 2, label: "Step 2", endsAt: Self.t0.addingTimeInterval(600), isPaused: false, duration: 600, pausedRemaining: nil),
            CookTimerEntry(id: key("me", "r1", "s1"), stepNumber: 1, label: "Chop", endsAt: Self.t0.addingTimeInterval(300), isPaused: true, duration: 300, pausedRemaining: 240),
        ])
        #expect(clock.board(recipe: Self.recipe, alarmIDsByStep: alarms, owner: "you").ordered.map(\.id) == [key("you", "r1", "s3")])
        #expect(clock.board(recipe: Self.recipe, alarmIDsByStep: alarms, owner: nil).ordered.isEmpty, "with no one signed in, a board shows a timer")
    }

    @Test func clockRoundTripsCodable() throws {
        var clock = CookTimerClock()
        clock.start(alarmID: Self.a, duration: 600, now: Self.t0, startedIn: Self.cook("r1"))
        clock.pause(alarmID: Self.a, now: Self.t0.addingTimeInterval(10))
        let data = try JSONEncoder().encode(clock)
        #expect(try JSONDecoder().decode(CookTimerClock.self, from: data) == clock)
        #expect(CookTimerClock(records: clock.records, cookStarts: clock.cookStarts) == clock)
    }

    @Test func liveAlarmsAreThoseStillCountingOrPaused() {
        let c = UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!
        var clock = CookTimerClock()
        clock.start(alarmID: Self.a, duration: 600, now: Self.t0)
        clock.start(alarmID: Self.b, duration: 60, now: Self.t0)
        clock.start(alarmID: c, duration: 60, now: Self.t0)
        clock.pause(alarmID: c, now: Self.t0.addingTimeInterval(30))

        // Two minutes in, b has ended; a still counts and c is paused with time left.
        #expect(clock.liveAlarmIDs(at: Self.t0.addingTimeInterval(120)) == [Self.a, c])
        // At its end date a timer has ended.
        #expect(clock.liveAlarmIDs(at: Self.t0.addingTimeInterval(600)) == [c])
    }
}
