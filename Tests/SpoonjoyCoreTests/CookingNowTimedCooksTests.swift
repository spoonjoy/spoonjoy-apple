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

    private static func timed(_ starts: [(String, String, String, TimeInterval)], owner: String? = "me", progress: CookModeProgress?, recipe: Recipe = pasta) -> [String: Date] {
        CookingNowBoard.timedCooks(clock: clock(starts), owner: owner, progress: progress.map { ["pasta": $0] } ?? [:], recipes: [recipe, CookingNowTests.recipe("soup", title: "Soup", cover: nil)])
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

    @Test("a cook the chef logged after the timer was started is over")
    func aLoggedCookIsOver() throws {
        let progress = try Self.progress()
        func shown(chefID: String = "me", createdAgo: TimeInterval, deletedAt: String? = nil, createdAt: String? = nil) -> Bool {
            let spoon = RecipeDetailRecentSpoon(
                id: "s", chefID: chefID, recipeID: "pasta", cookedAt: nil, photoURL: nil, note: nil, nextTime: nil, deletedAt: deletedAt,
                createdAt: createdAt ?? ISO8601DateFormatter().string(from: Self.now.addingTimeInterval(-createdAgo)), updatedAt: Self.started,
                chef: ChefSummary(id: chefID, username: chefID)
            )
            return !Self.timed([("me", "pasta", Self.started, 60)], progress: progress, recipe: Self.pasta.replacingRecentSpoons([spoon])).isEmpty
        }
        #expect(!shown(createdAgo: 10))
        #expect(shown(createdAgo: 600), "an earlier cook's log ends this one")
        #expect(shown(chefID: "you", createdAgo: 10), "another chef's log ends this cook")
        #expect(shown(createdAgo: 10, deletedAt: Self.started), "a deleted log ends this cook")
        #expect(shown(createdAgo: 10, createdAt: "not a date"))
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
