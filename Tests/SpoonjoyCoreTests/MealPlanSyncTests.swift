import Foundation
import Testing
@testable import SpoonjoyCore

/// The meal plan kept on this device: planned offline, sent in order, read back.
///
/// The paths where a change is refused, held or dropped come from the model in docs/statecharts/meal-plan-drain.
@Suite("Meal plan sync")
struct MealPlanSyncTests {
    private static let today = MealPlanDay(number: 20_606) // Tuesday 2 June 2026
    private static let createdAt = "2026-06-02T09:00:00.000Z"
    private static let configuration = APIClientConfiguration(baseURL: URL(string: "https://spoonjoy.app")!, bearerToken: "sj_token")
    private static let scope = NativeSyncExecutionScope(expectedAccountID: "chef_ari", environment: .local)

    // MARK: Changes to queue

    private static func add(_ id: String, recipe: String = "recipe_lemon", on date: MealPlanDay = today) -> NativeQueuedMutation {
        .planAddEntry(
            cooking: MealPlanRecipe(id: recipe, title: "Lemon Pasta", coverImageURL: URL(string: "https://spoonjoy.app/lemon.jpg")),
            id: recipe, scaleFactor: 2, on: date, .dinner, clientMutationID: id, createdAt: createdAt
        )
    }

    private static func move(_ id: String, entry: String, to date: MealPlanDay = today.adding(days: 1)) -> NativeQueuedMutation {
        .planMoveEntry(id: entry, to: date, .lunch, clientMutationID: id, createdAt: createdAt)
    }

    private static func remove(_ id: String, entry: String) -> NativeQueuedMutation {
        .planRemoveEntry(id: entry, clientMutationID: id, createdAt: createdAt)
    }

    private static func shop(_ id: String) -> NativeQueuedMutation {
        .planShop(for: today.week(startingOn: 1), clientMutationID: id, createdAt: createdAt)
    }

    private static func local(_ id: String) -> String {
        NativeQueuedMutation.localPlanEntryID(addedBy: id)
    }

    // MARK: A device

    private struct Device {
        let store: any NativeSyncStore
        let server: FakePlanServer
        let now: Date

        init(_ queue: [NativeQueuedMutation] = [], server: FakePlanServer = FakePlanServer(), now: Date = Date(timeIntervalSince1970: 1_780_400_000)) throws {
            store = InMemoryNativeSyncStore(accountID: "chef_ari", environment: .local, checkpoint: nil, queue: try NativeMutationQueue(mutations: queue))
            self.server = server
            self.now = now
        }

        @discardableResult
        func drain(after seconds: TimeInterval = 0) async throws -> NativeSyncReport {
            let now = now.addingTimeInterval(seconds)
            return try await NativeSyncEngine(store: store, transport: FakePlanSyncTransport(server: server), clock: { now })
                .bootstrapAndDrain(configuration: configuration, trigger: .foreground, scope: scope)
        }

        func refresh(accountID: String = "chef_ari", showing shown: MealPlanDays? = nil) async throws {
            try await MealPlanSync(
                store: store, transport: URLSessionAPITransport(session: server), configuration: configuration,
                accountID: accountID, environment: .local
            ).refresh(today: today, showing: shown)
        }

        func queue(_ mutation: NativeQueuedMutation) async throws {
            try await store.updateQueue(accountID: "chef_ari", environment: .local) { NativeQueueUpdate(queue: try $0.queue.appending(mutation)) }
        }

        func queued() async throws -> [String] {
            try await store.loadQueue().mutations.map(\.clientMutationID)
        }

        func saved() async throws -> MealPlan? {
            MealPlanSync.savedPlan(in: try await store.loadSnapshot())
        }

        func shown() async throws -> MealPlan? {
            MealPlanSync.shownPlan(in: try await store.loadSnapshot())
        }
    }

    // MARK: Requests

    @Test("each change goes to its route with only what the server asks for")
    func changeRequests() async throws {
        let server = FakePlanServer()
        await server.plan("entry_old", on: "2026-06-02")
        await server.plan("entry_gone", on: "2026-06-02")
        let note = NativeQueuedMutation.planAddEntry(noting: "Eating out", note: "Table at 7", on: Self.today, .lunch, clientMutationID: "cm_note", createdAt: Self.createdAt)
        let device = try Device([Self.add("cm_add"), note, Self.move("cm_move", entry: "entry_old"), Self.remove("cm_remove", entry: "entry_gone"), Self.shop("cm_shop")], server: server)
        #expect(try await device.drain().drainedMutations.count == 5)

        let add = try #require(await server.bodies["cm_add"])
        #expect(Set(add.keys) == ["clientMutationId", "kind", "date", "mealType", "recipeId", "scaleFactor"])
        #expect(add["date"] == .string("2026-06-02"))
        #expect(add["scaleFactor"] == .number(2))
        #expect(await server.bodies["cm_note"].map { Set($0.keys) } == ["clientMutationId", "kind", "date", "mealType", "title", "note"])
        #expect(await server.bodies["cm_move"].map { Set($0.keys) } == ["clientMutationId", "date", "mealType"])
        #expect(await server.bodies["cm_shop"].map { Set($0.keys) } == ["clientMutationId", "from", "to"])
        #expect(await server.day(of: "entry_old") == "2026-06-03")
        #expect(await server.ids() == ["entry_cm_add", "entry_cm_note", "entry_old"])
        #expect(await server.count(of: "DELETE", "/api/v1/plan/entries/entry_gone?clientMutationId=cm_remove") == 1)
    }

    @Test("shopping never asks for more than the seven days the server takes")
    func longShop() throws {
        let month = MealPlanDays(from: Self.today, to: Self.today.adding(days: 30))
        let shop = NativeQueuedMutation.planShop(for: month, clientMutationID: "cm", createdAt: Self.createdAt)
        #expect(shop.plannedShoppingDays?.count == 7)
        #expect(shop.plannedShoppingDays?.from == Self.today)
        #expect(Self.add("cm").plannedShoppingDays == nil)
    }

    // MARK: Offline, then online

    @Test("a meal planned, moved and shopped for offline shows at once, then goes to the server once under its own id")
    func offlineThenOnline() async throws {
        let device = try Device([Self.add("cm_add"), Self.move("cm_move", entry: Self.local("cm_add")), Self.shop("cm_shop")])
        let waiting = try #require(try await device.shown()?.entry(id: Self.local("cm_add")))
        #expect(waiting.date == Self.today.adding(days: 1))
        #expect(waiting.mealType == .lunch)
        #expect(waiting.recipe?.title == "Lemon Pasta")
        #expect(waiting.recipe?.coverImageURL?.lastPathComponent == "lemon.jpg")
        #expect(waiting.scaleFactor == 2)
        // The shopping list hasn't changed until the server says so.
        #expect(!waiting.onShoppingList)

        await device.server.setOnline(false)
        try await device.drain()
        #expect(try await device.queued() == ["cm_add", "cm_move", "cm_shop"])

        await device.server.setOnline(true)
        try await device.drain(after: 3_600)
        #expect(try await device.queued().isEmpty)
        #expect(await device.server.ids() == ["entry_cm_add"])
        #expect(await device.server.day(of: "entry_cm_add") == "2026-06-03")
        // Even before the plan is read back, this device knows what the server took.
        let saved = try #require(try await device.saved())
        #expect(saved.entries.map(\.id) == ["entry_cm_add"])
        #expect(saved.entries.first?.onShoppingList == true)

        try await device.refresh()
        #expect(try await device.shown()?.entries.map(\.recipe?.title) == ["Server recipe_lemon"])
    }

    @Test("a note planned offline shows as a note, and removing it before it was sent leaves nothing")
    func noteAndRemove() async throws {
        let note = NativeQueuedMutation.planAddEntry(noting: "Eating out", note: "Table at 7", on: Self.today, .lunch, clientMutationID: "cm_note", createdAt: Self.createdAt)
        let device = try Device([note])
        let shown = try #require(try await device.shown()?.entries.first)
        #expect(shown.kind == .note)
        #expect(shown.recipe == nil)
        #expect(shown.title == "Eating out")
        #expect(shown.note == "Table at 7")

        try await device.queue(Self.remove("cm_remove", entry: Self.local("cm_note")))
        #expect(try await device.shown()?.entries.isEmpty == true)
        try await device.drain()
        #expect(await device.server.ids().isEmpty)
        #expect(try await device.queued().isEmpty)
    }

    @Test("a queue saved before there were refusals still opens, and a refusal is saved with its change")
    func refusalIsSaved() throws {
        let refused = Self.add("cm_add").recordingRefusal("That recipe is gone.")
        let data = try JSONEncoder().encode(refused)
        #expect(try JSONDecoder().decode(NativeQueuedMutation.self, from: data) == refused)
        let old = String(decoding: try JSONEncoder().encode(Self.add("cm_add")), as: UTF8.self)
        #expect(!old.contains("refusal"))
        #expect(try JSONDecoder().decode(NativeQueuedMutation.self, from: Data(old.utf8)).refusal == nil)
    }

    // MARK: Changes the server refuses

    @Test("a meal whose recipe is gone is never sent again, says why, and holds up nothing but itself", arguments: [
        FakePlanServer.Refusal(status: 409, code: "recipe_unavailable", message: "That recipe is gone."),
        FakePlanServer.Refusal(status: 400, code: "validation_error", message: "That recipe is gone.")
    ])
    func refusedAdd(_ refusal: FakePlanServer.Refusal) async throws {
        let device = try Device([Self.add("cm_gone"), Self.move("cm_move", entry: Self.local("cm_gone")), Self.add("cm_good"), Self.shop("cm_shop")])
        await device.server.refuse("cm_gone", refusal)
        let report = try await device.drain()
        #expect(report.conflicts.map(\.clientMutationID) == ["cm_gone"])
        #expect(report.conflicts.first?.message == "That recipe is gone.")
        #expect(await device.server.ids() == ["entry_cm_good"])
        #expect(await device.server.isListed("entry_cm_good"))
        #expect(try await device.queued() == ["cm_gone", "cm_move"])

        // The server would take it now, but nothing sends it. It still says why.
        await device.server.accept("cm_gone")
        let next = try await device.drain(after: 86_400)
        #expect(next.conflicts.map(\.message) == ["That recipe is gone."])
        #expect(await device.server.count(of: "POST", "/api/v1/plan/entries") == 2)
        #expect(await device.server.count(of: "PATCH", "/api/v1/plan/entries") == 0)
        #expect(try await device.store.loadQueue().mutations.first?.refusal == "That recipe is gone.")
        // It stays on the day it was planned for, so its row can say what happened.
        #expect(try await device.shown()?.entry(id: Self.local("cm_gone")) != nil)
    }

    @Test("removing a refused meal clears it and every change that waited for it")
    func removingRefusedAdd() async throws {
        let device = try Device([Self.add("cm_gone"), Self.move("cm_move", entry: Self.local("cm_gone")), Self.remove("cm_remove", entry: Self.local("cm_gone"))])
        await device.server.refuse("cm_gone", .init(status: 409, code: "recipe_unavailable"))
        let report = try await device.drain()
        #expect(report.conflicts.isEmpty)
        #expect(try await device.queued().isEmpty)
        #expect(try await device.shown()?.entries.isEmpty ?? true)
        #expect(await device.server.requests.count == 1)
    }

    @Test("a refused move is kept with its reason and the meal can still be moved again")
    func refusedMove() async throws {
        let server = FakePlanServer()
        await server.plan("entry_old", on: "2026-06-02")
        await server.refuse("cm_bad", .init(status: 400, code: "validation_error", message: "No such day."))
        let device = try Device([Self.move("cm_bad", entry: "entry_old"), Self.move("cm_good", entry: "entry_old", to: Self.today.adding(days: 2))], server: server)
        try await device.drain()
        #expect(try await device.queued() == ["cm_bad"])
        #expect(await server.day(of: "entry_old") == "2026-06-04")
    }

    @Test("a change turned down for another reason stays and is tried again")
    func otherRefusals() async throws {
        let device = try Device([Self.add("cm_add"), Self.shop("cm_shop")])
        await device.server.refuse("cm_add", .init(status: 403, code: "insufficient_scope", message: "Sign in again."))
        let report = try await device.drain()
        #expect(report.conflicts.map(\.message) == ["Sign in again."])
        // Shopping waits, so it never buys for a week that is missing a meal.
        #expect(try await device.queued() == ["cm_add", "cm_shop"])
        await device.server.accept("cm_add")
        try await device.drain()
        #expect(try await device.queued().isEmpty)
        #expect(await device.server.isListed("entry_cm_add"))
    }

    // MARK: Meals that are gone

    @Test("moving or removing a meal someone else removed counts as done")
    func alreadyGone() async throws {
        let server = FakePlanServer()
        await server.plan("entry_gone", on: "2026-06-02")
        await server.remove("entry_gone")
        let device = try Device([
            Self.move("cm_move", entry: "entry_gone"), Self.remove("cm_remove", entry: "entry_gone"),
            Self.move("cm_move_unknown", entry: "entry_unknown"), Self.remove("cm_remove_unknown", entry: "entry_unknown")
        ], server: server)
        let report = try await device.drain()
        #expect(report.conflicts.isEmpty)
        #expect(try await device.queued().isEmpty)
    }

    @Test("an edit conflict that still has the meal is shown, not counted as done")
    func editConflictWithEntry() async throws {
        let server = FakePlanServer()
        await server.plan("entry_old", on: "2026-06-02")
        await server.refuse("cm_move", .init(status: 409, code: "edit_conflict", meal: .there))
        let device = try Device([Self.move("cm_move", entry: "entry_old")], server: server)
        #expect(try await device.drain().conflicts.count == 1)
        #expect(try await device.queued() == ["cm_move"])
    }

    @Test("an add sent twice whose meal was removed meanwhile isn't added back, and what waited for it goes too")
    func addAnsweredRemoved() async throws {
        let server = FakePlanServer()
        await server.plan("entry_cm_add", on: "2026-06-02")
        await server.remove("entry_cm_add")
        let device = try Device([Self.add("cm_add"), Self.move("cm_move", entry: Self.local("cm_add")), Self.add("cm_other")], server: server)
        try await device.drain()
        #expect(try await device.queued().isEmpty)
        #expect(await server.ids() == ["entry_cm_other"])
        #expect(try await device.shown()?.entries.map(\.id) == ["entry_cm_other"])
        #expect(await server.count(of: "PATCH", "/") == 0)

        // Nothing else about the plan in the same sync leaves no copy to write.
        let alone = try Device([Self.add("cm_add")], server: server)
        try await alone.drain()
        #expect(try await alone.saved() == nil)
    }

    // MARK: Order

    @Test("shopping, and clearing the list, keep the order the cook did them in")
    func shoppingOrder() async throws {
        let clear = NativeQueuedMutation.shoppingClearAll(clientMutationID: "cm_clear", createdAt: Self.createdAt)
        let shop = Self.shop("cm_shop")
        #expect(shop.isHeld(byBlockedDependencyKeys: [clear.dependencyKey]))
        #expect(clear.isHeld(byBlockedDependencyKeys: [shop.dependencyKey]))
        #expect(shop.isHeld(byBlockedDependencyKeys: [Self.add("cm_add").dependencyKey]))
        #expect(shop.isHeld(byBlockedDependencyKeys: [Self.move("cm_move", entry: "entry_old").dependencyKey]))
        #expect(!shop.isHeld(byBlockedDependencyKeys: ["recipe:recipe_lemon"]))
        // A meal planned after the shopping isn't bought for by it.
        #expect(Self.add("cm_add").isHeld(byBlockedDependencyKeys: [shop.dependencyKey]))
        #expect(!Self.add("cm_add").isHeld(byBlockedDependencyKeys: ["plan:entry:entry_old", "recipe:recipe_lemon"]))
    }

    @Test("a meal that cooks a recipe made offline waits for the recipe, and shopping waits for the meal")
    func localRecipe() async throws {
        let create = try NativeQueuedMutation.recipeCreate(clientMutationID: "cm_recipe", title: "Soup", description: nil, servings: nil, steps: [], createdAt: Self.createdAt)
        let device = try Device([create, Self.add("cm_add", recipe: try #require(create.optimisticRecipeID)), Self.shop("cm_shop")])
        await device.server.refuse("cm_recipe", .init(status: 503, code: "unavailable"))
        try await device.drain()
        #expect(try await device.queued() == ["cm_recipe", "cm_add", "cm_shop"])
        #expect(await device.server.requests.allSatisfy { !$0.contains("/plan") })
    }

    // MARK: Reading the plan

    @Test("the plan is read once, then only what changed is asked for")
    func readThenSync() async throws {
        let device = try Device()
        await device.server.plan("curry", on: "2026-06-02")
        await device.server.plan("rice", on: "2026-07-27")
        await device.server.plan("far", on: "2026-12-25")
        try await device.refresh()
        #expect(try await device.saved()?.entries.map(\.id).sorted() == ["curry", "rice"])

        await device.server.setChangesPerPage(1)
        await device.server.remove("curry")
        await device.server.plan("soup", on: "2026-06-04")
        try await device.refresh()
        #expect(try await device.saved()?.entries.map(\.id).sorted() == ["rice", "soup"])
        #expect(await device.server.count(of: "GET", "/api/v1/plan?") == 1)
        #expect(await device.server.count(of: "GET", "/api/v1/plan/sync?") == 2)
        // Nothing new: one question, and nothing is written.
        let before = try await device.store.loadSnapshot()
        try await device.refresh()
        #expect(try await device.store.loadSnapshot() == before)
    }

    @Test("opening a week far away reads it, and changes made before that read still arrive")
    func farWeek() async throws {
        let device = try Device()
        await device.server.plan("curry", on: "2026-06-02")
        try await device.refresh()
        await device.server.plan("far", on: "2026-12-25")
        let week = try #require(MealPlanDay("2026-12-25")).week(startingOn: 1)
        try await device.refresh(showing: week)
        #expect(try await device.saved()?.isLoaded(week) == true)
        #expect(try await device.saved()?.entries(on: try #require(MealPlanDay("2026-12-25"))).map(\.id) == ["far"])
        await device.server.remove("curry")
        await device.server.remove("far")
        try await device.refresh()
        #expect(try await device.saved()?.entries.isEmpty == true)
    }

    @Test("a cursor the server no longer knows reads the days again")
    func invalidCursor() async throws {
        let device = try Device()
        await device.server.plan("curry", on: "2026-06-02")
        try await device.refresh()
        await device.server.remove("curry")
        await device.server.plan("soup", on: "2026-06-04")
        await device.server.forgetChanges()
        try await device.refresh()
        #expect(try await device.saved()?.entries.map(\.id) == ["soup"])
        #expect(await device.server.count(of: "GET", "/api/v1/plan?") == 2)
    }

    @Test("a read that fails keeps the copy, and one for another account changes nothing")
    func failedRead() async throws {
        let device = try Device([Self.add("cm_add")])
        await device.server.plan("curry", on: "2026-06-02")
        try await device.refresh()
        let before = try await device.store.loadSnapshot()
        await device.server.setOnline(false)
        await #expect(throws: APITransportError.self) { try await device.refresh() }
        await device.server.setOnline(true)
        try await device.refresh(accountID: "chef_other")
        #expect(try await device.store.loadSnapshot() == before)
        // The meal still waiting to be sent shows beside the ones read.
        #expect(try await device.shown()?.entries.map(\.id).sorted() == ["curry", Self.local("cm_add")])
    }
}
