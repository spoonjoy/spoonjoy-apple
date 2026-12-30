import Foundation
import Testing
@testable import SpoonjoyCore

/// A started step timer is cooking (#728), with nothing checked and no page turned.
@Suite("Cooking now: a started timer")
struct CookingNowTimedCooksTests {
    private static let now = CookingNowTests.now
    private static let started = "2026-10-24T09:00:00Z"
    private static let pasta = CookingNowTests.recipe("pasta", title: "Pasta", cover: nil)

    private static func progress(_ recipeID: String = "pasta", active: Int = 0, completed: [String] = [], updatedAt: String = started) throws -> CookModeProgress {
        try CookingNowTests.progress(recipeID: recipeID, steps: ["\(recipeID)-1", "\(recipeID)-2"], active: active, ingredients: ["i"], checked: [], completed: completed, updatedAt: updatedAt, startedAt: started)
    }

    /// A clock with one timer per `(owner, recipe, cook, seconds before now)`.
    private static func clock(_ starts: [(String, String, String, TimeInterval)]) -> CookTimerClock {
        var clock = CookTimerClock()
        for (owner, recipeID, cook, ago) in starts {
            let at = now.addingTimeInterval(-ago)
            clock.start(alarmID: UUID(), duration: 60, now: at, startedIn: .init(owner: owner, recipeID: recipeID, cook: cook, at: at))
        }
        return clock
    }

    private static func timed(_ starts: [(String, String, String, TimeInterval)], owner: String? = "me", progress: CookModeProgress?) -> [String: Date] {
        CookingNowBoard.timedCooks(clock: clock(starts), owner: owner, progress: progress.map { ["pasta": $0] } ?? [:])
    }

    @Test("the latest timer the signed-in chef started in the current cook counts")
    func currentCookOfTheOwner() throws {
        let progress = try Self.progress()
        #expect(Self.timed([("me", "pasta", Self.started, 90), ("me", "pasta", Self.started, 30)], progress: progress) == ["pasta": Self.now.addingTimeInterval(-30)])
        #expect(Self.timed([("you", "pasta", Self.started, 30)], progress: progress).isEmpty, "another chef's timer counts")
        #expect(Self.timed([("me", "pasta", Self.started, 30)], owner: nil, progress: progress).isEmpty, "with no one signed in a timer counts")
        #expect(Self.timed([("me", "pasta", "an earlier cook", 30)], progress: progress).isEmpty, "an earlier cook's timer counts")
        #expect(Self.timed([("me", "pasta", Self.started, 30)], progress: nil).isEmpty)
        #expect(Self.timed([("me", "pasta", Self.started, 30)], progress: progress.startingOver(at: "2026-10-24T09:30:00Z")).isEmpty, "a timer counts after starting over")
    }

    @Test("logging a cook ends the chef's timed cook of that recipe, until another timer is started")
    func loggingTheCookEndsIt() throws {
        let progress = ["pasta": try Self.progress(), "soup": try Self.progress("soup")]
        var clock = Self.clock([("me", "pasta", Self.started, 60), ("me", "soup", Self.started, 60), ("you", "pasta", Self.started, 60)])
        func timed(_ owner: String) -> Set<String> {
            Set(CookingNowBoard.timedCooks(clock: clock, owner: owner, progress: progress).keys)
        }
        clock.cookLogged(recipeID: "pasta", owner: "me")
        #expect(timed("me") == ["soup"])
        #expect(timed("you") == ["pasta"], "another chef's log ended this chef's cook")
        #expect(clock.records.count == 3, "logging a cook stopped a timer")

        clock.start(alarmID: UUID(), duration: 60, now: Self.now, startedIn: .init(owner: "me", recipeID: "pasta", cook: Self.started, at: Self.now))
        #expect(timed("me") == ["pasta", "soup"])
    }

    @Test("only a new cook log, with a photo or without, says a recipe was logged")
    func changesThatLogACook() {
        func log(photo: Bool) -> NativeQueuedMutation {
            photo
                ? .spoonCreatePhoto(recipeID: "pasta", photo: NativeStagedMediaUpload(localStageID: "stage", fileName: "p.jpg", contentType: "image/jpeg", byteCount: 1), clientMutationID: "m", note: nil, nextTime: nil, cookedAt: nil, useAsRecipeCover: false, createdAt: Self.started)
                : .spoonCreate(recipeID: "pasta", clientMutationID: "m", note: "Good", nextTime: nil, cookedAt: nil, photoURL: nil, useAsRecipeCover: false, createdAt: Self.started)
        }
        #expect(log(photo: false).loggedCookRecipeID == "pasta")
        #expect(log(photo: true).loggedCookRecipeID == "pasta")
        #expect(NativeQueuedMutation.recipeDelete(recipeID: "pasta", clientMutationID: "m", createdAt: Self.started).loggedCookRecipeID == nil)
    }

    @Test("a timer alone lists the recipe on its step, touched when the timer was started, until the cook is finished")
    func aTimerListsTheRecipe() throws {
        let progress = try Self.progress()
        let at = Self.now.addingTimeInterval(-30)
        func rows(_ progress: CookModeProgress, _ timed: [String: Date]) -> [CookingNowEntry] {
            CookingNowBoard.localEntries(progress: ["pasta": progress], recipes: [Self.pasta], timedCooks: timed)
        }
        #expect(rows(progress, [:]).isEmpty)
        let row = try #require(rows(progress, ["pasta": at]).first)
        #expect(row.stepIndex == 0 && row.stepCount == 2 && row.checkedCount == 0)
        #expect(row.lastTouchedAt == at)
        #expect(rows(progress.finishing(at: Self.started), ["pasta": at]).isEmpty, "a finished cook is listed because its timer runs")

        // A page turned after the timer started is the later touch.
        let turned = ISO8601DateFormatter().string(from: Self.now)
        #expect(rows(try Self.progress(active: 1, updatedAt: turned), ["pasta": at]).first?.lastTouchedAt == CookingNowBoard.date(turned))
    }

    @Test("a server list without the recipe takes off a cook the server lists, and leaves one that is only a timer")
    func theServerIsNotToldOfTimers() throws {
        let timed = ["pasta": Self.now.addingTimeInterval(-900)]
        func shown(_ progress: CookModeProgress) -> Bool {
            !CookingNowBoard.board(
                server: [], serverFetchedAt: Self.now,
                local: CookingNowBoard.localEntries(progress: ["pasta": progress], recipes: [Self.pasta], timedCooks: timed),
                timerOnly: CookingNowBoard.timerOnlyCooks(timed, progress: ["pasta": progress]), recipes: [Self.pasta], now: Self.now
            ).isEmpty
        }
        let progress = try Self.progress()
        #expect(shown(progress))
        // The server doesn't list a cook for a step marked done, either.
        #expect(shown(try Self.progress(completed: ["pasta-1"])))
        #expect(!shown(try Self.progress(active: 1)))
        #expect(!shown(try progress.togglingIngredient(id: "i", checked: true, updatedAt: Self.started)))
        #expect(CookingNowBoard.timerOnlyCooks(timed, progress: [:]).isEmpty)
    }

    @Test("the last timer of the chef's current cook says when it rings, running, paused or rung")
    func whenTheLastTimerRings() throws {
        let progress = try Self.progress()
        let id = UUID()
        var clock = CookTimerClock()
        func start(_ alarmID: UUID, owner: String = "me", cook: String = Self.started, minutes: Double) {
            clock.start(alarmID: alarmID, duration: minutes * 60, now: Self.now, startedIn: .init(owner: owner, recipeID: "pasta", cook: cook, at: Self.now))
        }
        func ring(owner: String? = "me", _ progress: CookModeProgress? = progress, at minutes: Double = 0) -> Double? {
            CookingNowBoard.lastRings(clock: clock, owner: owner, progress: progress.map { ["pasta": $0] } ?? [:], now: Self.now.addingTimeInterval(minutes * 60))["pasta"]
                .map { $0.timeIntervalSince(Self.now) / 60 }
        }
        start(UUID(), minutes: 10)
        start(id, minutes: 40)
        start(UUID(), owner: "you", minutes: 90)
        start(UUID(), cook: "an earlier cook", minutes: 95)
        #expect(ring() == 40)
        #expect(ring(owner: "you") == 90)
        #expect(ring(owner: nil) == nil)
        #expect(ring(nil) == nil)
        #expect(ring(progress.finishing(at: Self.started)) == nil, "a finished cook waits for its timer")

        // Paused with 30 minutes left, it rings 30 minutes after whenever it is read.
        clock.pause(alarmID: id, now: Self.now.addingTimeInterval(600))
        #expect(ring(at: 25) == 55)
        clock.resume(alarmID: id, now: Self.now.addingTimeInterval(1500))
        #expect(ring(at: 25) == 55)

        // Rung and dismissed, also after a relaunch, it is remembered; cancelled, it isn't.
        clock.end(alarmID: id, now: Self.now.addingTimeInterval(3300))
        clock = try JSONDecoder().decode(CookTimerClock.self, from: JSONEncoder().encode(clock))
        #expect(ring(at: 60) == 55)
        let cancelled = UUID()
        start(cancelled, minutes: 80)
        #expect(ring() == 80)
        clock.end(alarmID: cancelled, now: Self.now)
        #expect(ring() == 55)
    }

    @Test("everything checked, a recipe stays until 30 minutes after its last timer rings, whatever the server's list says")
    func aCheckedRecipeWaitsForItsTimer() throws {
        let touched = Self.now.addingTimeInterval(-45 * 60)
        func row(checked: Int = 1, touched: Date = touched, expiresAt: Date? = nil) -> CookingNowEntry {
            CookingNowEntry(recipeID: "pasta", title: "Pasta", stepIndex: 1, stepCount: 2, checkedCount: checked, totalCount: 1, lastTouchedAt: touched, expiresAt: expiresAt)
        }
        func shown(server: [CookingNowEntry] = [], local: [CookingNowEntry] = [], ringIn minutes: Double?) -> Bool {
            !CookingNowBoard.merge(
                server: server, serverFetchedAt: Self.now, local: local,
                lastRings: minutes.map { ["pasta": Self.now.addingTimeInterval($0 * 60)] } ?? [:], now: Self.now
            ).isEmpty
        }
        #expect(!shown(local: [row()], ringIn: nil))
        #expect(shown(local: [row()], ringIn: 40), "the recipe left while its timer runs")
        #expect(shown(local: [row()], ringIn: -29), "the recipe left just after its timer rang")
        #expect(!shown(local: [row()], ringIn: -30))
        // With something unchecked the server still lists the cook, so its absence means it was cleared.
        #expect(!shown(local: [row(checked: 0)], ringIn: 40))
        // The server's own row, saved before it expired there.
        let expired = row(expiresAt: Self.now.addingTimeInterval(-900))
        #expect(!shown(server: [expired], ringIn: nil))
        #expect(shown(server: [expired], ringIn: 40))
        #expect(!shown(local: [row(touched: Self.now.addingTimeInterval(-CookingNowBoard.staleInterval))], ringIn: 40), "a timer keeps a recipe past three days")
    }

    @Test("a fully checked cook ended on another device only when the server's list drops it before the expiry it gave")
    func aCheckedCookEndedElsewhere() throws {
        let checkedAt = try #require(ISO8601DateFormatter().date(from: Self.started))
        func row(checked: Int = 1, touched: Double = 0, expiresIn minutes: Double? = nil) -> CookingNowEntry {
            CookingNowEntry(
                recipeID: "pasta", title: "Pasta", stepIndex: 0, stepCount: 2, checkedCount: checked, totalCount: 1,
                lastTouchedAt: checkedAt.addingTimeInterval(touched * 60), expiresAt: minutes.map { checkedAt.addingTimeInterval($0 * 60) }
            )
        }
        func ended(readAfter minutes: Double, previous: [CookingNowEntry], fetched: [CookingNowEntry] = [], local: CookingNowEntry? = nil) -> Bool {
            CookingNowBoard.endedElsewhere(
                previous: previous, fetched: fetched, fetchedAt: checkedAt.addingTimeInterval(minutes * 60), local: [local ?? row()]
            ) == ["pasta"]
        }
        let listed = [row(expiresIn: 30)]
        #expect(ended(readAfter: 5, previous: listed))
        #expect(!ended(readAfter: 5, previous: listed, fetched: listed))
        #expect(!ended(readAfter: 5, previous: listed, local: row(touched: 4)), "the cook carried on here a minute ago")
        #expect(!ended(readAfter: 5, previous: listed, local: row(checked: 0)))
        #expect(!ended(readAfter: 30, previous: listed), "the server's own 30 minutes ended the cook")
        // Pages turned and steps marked done after the last check don't move the server's expiry.
        #expect(!ended(readAfter: 32, previous: listed, local: row(touched: 25)))
        #expect(!ended(readAfter: 32, previous: [], local: row(touched: 25)))
        #expect(!ended(readAfter: 35, previous: [], local: row(touched: 25)), "the read after the expiry ended the cook")
        #expect(!ended(readAfter: 40, previous: listed, local: row(touched: 32)))
        // Checked offline, the server was never told of the cook, or only of an earlier part of it.
        #expect(!ended(readAfter: 5, previous: []))
        #expect(!ended(readAfter: 35, previous: [row(checked: 0, expiresIn: 4320)]))
    }

    @Test("the main card resumes the cook touched last, a started timer included")
    func theCounterFollowsTheTimer() throws {
        let progress = ["pasta": try Self.progress(), "soup": try Self.progress("soup", active: 1, updatedAt: "2026-10-24T10:00:00Z")]
        func counter(_ timedAt: String?) -> String? {
            KitchenCounterCook.resolve(recipeIDs: ["soup", "pasta"], timedCooks: timedAt.map { ["pasta": CookingNowBoard.date($0)!] } ?? [:]) { progress[$0] }?.recipeID
        }
        #expect(counter(nil) == "soup")
        #expect(counter("2026-10-24T09:30:00Z") == "soup")
        #expect(counter("2026-10-24T10:30:00Z") == "pasta")

        // A cook saved with no readable time gives way to one with a time.
        let undated = ["pasta": try Self.progress(active: 1, updatedAt: ""), "soup": progress["soup"]]
        #expect(KitchenCounterCook.resolve(recipeIDs: ["pasta", "soup"]) { undated[$0] ?? nil }?.recipeID == "soup")
    }
}
