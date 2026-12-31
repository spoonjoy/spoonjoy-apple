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

        init(_ queue: [NativeQueuedMutation] = [], server: FakePlanServer = FakePlanServer(), now: Date = Date(timeIntervalSince1970: 1_780_400_000), store: (any NativeSyncStore)? = nil) throws {
            self.store = try store ?? InMemoryNativeSyncStore(accountID: "chef_ari", environment: .local, checkpoint: nil, queue: try NativeMutationQueue(mutations: queue))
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

    @Test("a slow read of the plan stops no drain, and never saves over what the drain got accepted")
    func drainDuringSlowRead() async throws {
        let device = try Device()
        try await device.refresh()
        await device.server.plan("curry", on: "2026-06-03")
        await device.server.holdReads()
        async let reading: Void = device.refresh()
        await device.server.waitForHeldRead()
        try await device.queue(Self.add("cm_add"))
        try await device.drain()
        #expect(await device.server.ids() == ["curry", "entry_cm_add"])
        await device.server.answerReads()
        try await reading
        #expect(try await device.saved()?.entries.map(\.id).sorted() == ["curry", "entry_cm_add"])
        // The first answer was read before the meal was planned, so the plan was read again.
        #expect(await device.server.count(of: "GET", "/api/v1/plan/sync") == 2)
    }

    @Test("two reads at once each take their first answer, while a change still waits to be sent")
    func readsAtOnce() async throws {
        let device = try Device()
        try await device.refresh()
        try await device.queue(Self.add("cm_add"))
        await device.server.holdReads()
        async let one: Void = device.refresh()
        async let other: Void = device.refresh()
        await device.server.waitForHeldRead(2)
        await device.server.answerReads()
        _ = try await (one, other)
        #expect(await device.server.count(of: "GET", "/api/v1/plan/sync") == 2)
    }

    @Test("a slow read is dropped when someone else signed in before it was answered")
    func signInDuringSlowRead() async throws {
        let device = try Device()
        await device.server.plan("curry", on: "2026-06-03")
        await device.server.holdReads()
        async let reading: Void = device.refresh()
        await device.server.waitForHeldRead()
        try await device.store.saveQueue(try NativeMutationQueue(mutations: []), accountID: "chef_other", environment: .local)
        await device.server.answerReads()
        try await reading
        #expect(try await device.store.loadSnapshot().accountID == "chef_other")
        #expect(try await device.saved() == nil)
    }

    @Test("a slow read is kept when the drain meanwhile had nothing to do with the plan")
    func unrelatedDrainDuringSlowRead() async throws {
        let device = try Device()
        try await device.refresh()
        await device.server.plan("curry", on: "2026-06-03")
        await device.server.holdReads()
        async let reading: Void = device.refresh()
        await device.server.waitForHeldRead()
        try await device.drain()
        await device.server.answerReads()
        try await reading
        #expect(try await device.saved()?.entries.map(\.id) == ["curry"])
        #expect(await device.server.count(of: "GET", "/api/v1/plan/sync") == 1)
    }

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

    @Test("a saved change that lost a detail still opens, and touches no other meal")
    func damagedChanges() throws {
        func dropping(_ key: String, from mutation: NativeQueuedMutation) throws -> NativeQueuedMutation {
            var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(mutation)) as? [String: Any])
            var kind = try #require(saved["kind"] as? [String: Any])
            #expect(kind.removeValue(forKey: key) != nil)
            saved["kind"] = kind
            return try JSONDecoder().decode(NativeQueuedMutation.self, from: JSONSerialization.data(withJSONObject: saved))
        }
        let untitled = try dropping("plannedRecipeTitle", from: Self.add("cm_add"))
        let plan = try #require(untitled.applying(to: nil))
        #expect(plan.entries.map(\.recipe?.title) == [""])
        let aimless = try dropping("entryId", from: Self.move("cm_move", entry: Self.local("cm_add")))
        #expect(aimless.applying(to: plan) == plan)
        #expect(aimless.dependencyKey != untitled.dependencyKey)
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

    @Test("a refused move doesn't stop the meal being moved again")
    func refusedMove() async throws {
        let server = FakePlanServer()
        await server.plan("entry_old", on: "2026-06-02")
        await server.refuse("cm_bad", .init(status: 400, code: "validation_error", message: "No such day."))
        let device = try Device([Self.move("cm_bad", entry: "entry_old"), Self.move("cm_good", entry: "entry_old", to: Self.today.adding(days: 2))], server: server)
        try await device.drain()
        #expect(try await device.queued().isEmpty)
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

    // MARK: Answers that never arrive

    @Test("a meal whose answer was lost shows once, and keeps the changes other devices make coming in")
    func lostAdd() async throws {
        let device = try Device([Self.add("cm_add")])
        try await device.refresh()
        await device.server.loseAnswer(to: "cm_add")
        try await device.drain()
        try await device.refresh()
        #expect(await device.server.ids() == ["entry_cm_add"])
        #expect(try await device.shown()?.entries.map(\.id) == [Self.local("cm_add")])

        // Still unanswered: the plan is read all the same.
        await device.server.plan("curry", on: "2026-06-04")
        try await device.refresh()
        #expect(try await device.shown()?.entries.map(\.id).sorted() == ["curry", Self.local("cm_add")])

        try await device.drain(after: 3_600)
        try await device.refresh()
        #expect(try await device.shown()?.entries.map(\.id).sorted() == ["curry", "entry_cm_add"])
    }

    @Test("an old answer never brings back a meal removed since, or an old day", arguments: [false, true])
    func replayedAnswers(readsBeforeRetry: Bool) async throws {
        let server = FakePlanServer()
        await server.plan("curry", on: "2026-06-02")
        let device = try Device([Self.add("cm_add"), Self.move("cm_move", entry: "curry")], server: server)
        try await device.refresh()
        await server.loseAnswer(to: "cm_add")
        await server.loseAnswer(to: "cm_move")
        try await device.drain()
        #expect(try await device.queued() == ["cm_add", "cm_move"])
        #expect(try await device.shown()?.entries.map(\.id).sorted() == ["curry", Self.local("cm_add")])
        #expect(try await device.shown()?.entry(id: "curry")?.date == Self.today.adding(days: 1))
        // Another device removes the one and moves the other, before the retry.
        await server.remove("entry_cm_add")
        await server.move("curry", to: "2026-06-05")
        if readsBeforeRetry {
            try await device.refresh()
        }
        try await device.drain(after: 3_600)
        try await device.refresh()
        #expect(try await device.queued().isEmpty)
        #expect(try await device.shown()?.entries.map(\.id) == ["curry"])
        #expect(try await device.shown()?.entry(id: "curry")?.date.text == "2026-06-05")
    }

    @Test("the same holds when the app quits while a change is being sent, and when the days must be read again")
    func quitWhileSending() async throws {
        let device = try Device([Self.add("cm_add")])
        try await device.refresh()
        await device.server.loseAnswer(to: "cm_add")
        // The app is gone before the drain can write anything after the send.
        let quitting = QuittingTransport(FakePlanSyncTransport(server: device.server))
        await #expect(throws: QuittingTransport.Quit.self) {
            try await NativeSyncEngine(store: device.store, transport: quitting, clock: { device.now })
                .bootstrapAndDrain(configuration: Self.configuration, trigger: .foreground, scope: Self.scope)
        }
        await device.server.remove("entry_cm_add")
        await device.server.forgetChanges()
        try await device.refresh()
        try await device.drain()
        #expect(try await device.shown()?.entries.map(\.id) == ["entry_cm_add"])
        try await device.refresh()
        #expect(try await device.shown()?.entries.isEmpty == true)
        // Answered, so the next read starts where this one ended.
        let reads = await device.server.count(of: "GET", "/api/v1/plan?")
        try await device.refresh()
        #expect(await device.server.count(of: "GET", "/api/v1/plan?") == reads)
    }

    @Test("a change that may be on the server is still known as one after the app is opened again")
    func unansweredChangeIsSaved() async throws {
        let device = try Device([Self.add("cm_add")])
        await device.server.loseAnswer(to: "cm_add")
        try await device.drain()
        let queue = try await device.store.loadQueue()
        #expect(queue.mutations.map(\.mayBeOnServer) == [true])
        #expect(try JSONDecoder().decode(NativeMutationQueue.self, from: JSONEncoder().encode(queue)) == queue)
        // One that was never sent is saved as it always was.
        #expect(!String(decoding: try JSONEncoder().encode(Self.add("cm_new")), as: UTF8.self).contains("mayBeOnServer"))
    }

    @Test("the same meal planned twice shows twice, whether or not the second was answered")
    func sameMealTwice() async throws {
        let device = try Device([Self.add("cm_one")])
        try await device.drain()
        try await device.queue(Self.add("cm_two"))
        await device.server.loseAnswer(to: "cm_two")
        try await device.drain()
        try await device.refresh()
        #expect(try await device.shown()?.entries(on: Self.today).map(\.id) == ["entry_cm_one", Self.local("cm_two")])
    }

    @Test("a meal another device moved before its answer came shows once, as the one still queued", arguments: [false, true])
    func movedBeforeAnswer(cursorIsLost: Bool) async throws {
        let device = try Device([Self.add("cm_add")])
        try await device.refresh()
        await device.server.loseAnswer(to: "cm_add")
        try await device.drain()
        try await device.refresh()
        await device.server.move("entry_cm_add", to: "2026-06-05")
        if cursorIsLost {
            await device.server.forgetChanges()
        }
        try await device.refresh()
        #expect(try await device.shown()?.entries.map(\.id) == [Self.local("cm_add")])
        try await device.drain(after: 3_600)
        try await device.refresh()
        #expect(try await device.shown()?.entries.map(\.date.text) == ["2026-06-05"])
    }

    @Test("a meal whose answer was lost before the plan was ever read shows once")
    func lostAddBeforeTheFirstRead() async throws {
        let device = try Device([Self.add("cm_add")])
        await device.server.loseAnswer(to: "cm_add")
        try await device.drain()
        try await device.refresh()
        #expect(try await device.shown()?.entries.map(\.id) == [Self.local("cm_add")])
    }

    @Test("a meal that never arrived hides no other: the same recipe on another day, or already in its place", arguments: ["2026-06-01", "2026-06-02"])
    func addThatNeverArrived(date: String) async throws {
        let server = FakePlanServer()
        await server.planAgain("old", recipe: "recipe_lemon", scaleFactor: 2, on: date)
        let device = try Device([Self.add("cm_add")], server: server)
        try await device.refresh()
        await server.refuse("cm_add", .init(status: 503, code: "unavailable"))
        try await device.drain()
        for day in ["2026-06-03", "2026-12-25", date] {
            // Even when the older meal changes meanwhile, or leaves the days this device has read for a while.
            try await device.refresh()
            #expect(try await device.shown()?.entries.map(\.id).sorted() == ["old", Self.local("cm_add")])
            await server.move("old", to: day)
            try await device.refresh(showing: try #require(MealPlanDay(day)).week(startingOn: 1))
        }
        #expect(try await device.shown()?.entry(id: "old")?.date.text == date)
    }

    @Test("a second meal the server named meanwhile isn't taken for the one still unanswered")
    func namedMealIsNotTheUnansweredOne() async throws {
        let device = try Device([Self.add("cm_one")])
        try await device.refresh()
        await device.server.refuse("cm_one", .init(status: 503, code: "unavailable"))
        try await device.drain()
        try await device.refresh()
        try await device.queue(Self.add("cm_two"))
        try await device.drain()
        try await device.refresh()
        #expect(try await device.shown()?.entries.map(\.id).sorted() == ["entry_cm_two", Self.local("cm_one")])
    }

    @Test("a note sent with space around its text shows once after a lost answer")
    func noteWithSpaces() async throws {
        // JavaScript's trim takes the byte-order mark and leaves U+0085.
        let note = NativeQueuedMutation.planAddEntry(
            noting: " Eating out \n", note: "\u{FEFF}Table at 7\u{0085}", on: Self.today, .dinner, clientMutationID: "cm_note", createdAt: Self.createdAt
        )
        let device = try Device([note])
        try await device.refresh()
        await device.server.loseAnswer(to: "cm_note")
        try await device.drain()
        try await device.refresh()
        #expect(try await device.shown()?.entries.map(\.title) == ["Eating out"])
        #expect(await device.server.bodies["cm_note"]?["note"] == .string("Table at 7\u{0085}"))
    }

    @Test("a meal planned for a week never opened can still be moved by the id its page has")
    func changeInAWeekNeverRead() async throws {
        let day = Self.today.adding(days: 200)
        let device = try Device([Self.add("cm_add", on: day)])
        try await device.refresh()
        try await device.drain()
        try await device.refresh()
        try await device.queue(Self.move("cm_move", entry: Self.local("cm_add"), to: day.adding(days: 1)))
        try await device.drain()
        #expect(await device.server.day(of: "entry_cm_add") == day.adding(days: 1).text)
        // Still known when the days must be read again.
        await device.server.forgetChanges()
        await device.server.move("entry_cm_add", to: day.text)
        await device.server.forgetChanges()
        try await device.refresh()
        try await device.queue(Self.remove("cm_remove", entry: Self.local("cm_add")))
        try await device.drain()
        #expect(await device.server.ids().isEmpty)
    }

    @Test("a meal sent again a day later is still the same meal")
    func lostAddAfterADay() async throws {
        let device = try Device([Self.add("cm_add"), Self.move("cm_move", entry: Self.local("cm_add"))])
        await device.server.loseAnswer(to: "cm_add")
        try await device.drain()
        await device.server.forgetAnswers()
        try await device.drain(after: 90_000)
        try await device.refresh()
        #expect(await device.server.ids() == ["entry_cm_add"])
        #expect(try await device.shown()?.entries.map(\.date) == [Self.today.adding(days: 1)])
    }

    // MARK: Changes to a meal this device named

    @Test("a sync cut short after its meal was dropped sends nothing for that meal, and shopping goes on", arguments: [false, true])
    func followersOfADroppedMeal(isSignedOut: Bool) async throws {
        let device = try Device([
            Self.add("cm_gone"), Self.add("cm_other"), Self.move("cm_move", entry: Self.local("cm_gone")),
            Self.remove("cm_remove", entry: Self.local("cm_gone")), Self.shop("cm_shop")
        ])
        await device.server.refuse("cm_gone", .init(status: 409, code: "recipe_unavailable"))
        await device.server.refuse("cm_other", isSignedOut ? .init(status: 401, code: "authentication_required") : .init(status: 503, code: "unavailable"))
        try await device.drain()
        await device.server.accept("cm_other")
        let report = try await device.drain(after: 3_600)
        #expect(report.conflicts.isEmpty)
        #expect(try await device.queued().isEmpty)
        #expect(await device.server.isListed("entry_cm_other"))
        #expect(await device.server.requests.allSatisfy { !$0.contains("plan_local_") })
    }

    @Test("the followers of a meal removed elsewhere go even when the app quits before they are reached")
    func followersOfARemovedMeal() async throws {
        let server = FakePlanServer()
        await server.plan("entry_cm_add", on: "2026-06-02")
        await server.remove("entry_cm_add")
        // The add left the queue in an earlier sync; the app quit before its followers' turn.
        let device = try Device([Self.move("cm_move", entry: Self.local("cm_add")), Self.remove("cm_remove", entry: Self.local("cm_add")), Self.shop("cm_shop")], server: server)
        #expect(try await device.drain().conflicts.isEmpty)
        #expect(try await device.queued().isEmpty)
        #expect(await server.count(of: "PATCH", "/") == 0)
        #expect(await server.count(of: "DELETE", "/") == 0)
        #expect(await server.count(of: "POST", "/api/v1/plan/shopping-list") == 1)
    }

    @Test("a sync cancelled just after its meal was dropped keeps the rest, and the next sends nothing for that meal")
    func cancelledAfterADroppedMeal() async throws {
        let server = FakePlanServer()
        await server.plan("entry_cm_add", on: "2026-06-02")
        await server.remove("entry_cm_add")
        let device = try Device([
            Self.add("cm_add"), Self.move("cm_move", entry: Self.local("cm_add")),
            Self.remove("cm_remove", entry: Self.local("cm_add")), Self.shop("cm_shop")
        ], server: server)
        let engine = NativeSyncEngine(store: device.store, transport: CancellingTransport(server: server), clock: { [now = device.now] in now })
        _ = try await Task { try await engine.bootstrapAndDrain(configuration: Self.configuration, trigger: .foreground, scope: Self.scope) }.value
        #expect(try await device.queued() == ["cm_move", "cm_remove", "cm_shop"])
        #expect(try await device.drain().conflicts.isEmpty)
        #expect(try await device.queued().isEmpty)
        #expect(await server.count(of: "PATCH", "/") == 0)
        #expect(await server.count(of: "DELETE", "/") == 0)
        #expect(await server.count(of: "POST", "/api/v1/plan/shopping-list") == 1)
    }

    @Test("a change made on a page that still shows the meal under this device's id reaches the meal")
    func changeUnderTheOldID() async throws {
        let device = try Device([Self.add("cm_add")])
        try await device.drain()
        try await device.refresh()
        try await device.queue(Self.move("cm_move", entry: Self.local("cm_add")))
        #expect(try await device.shown()?.entries.map(\.date) == [Self.today.adding(days: 1)])
        try await device.drain()
        #expect(await device.server.day(of: "entry_cm_add") == "2026-06-03")
        #expect(try await device.queued().isEmpty)
    }

    @Test("only the plan saying a meal isn't on it counts as gone, not a server without a meal plan")
    func serverWithoutAPlan() async throws {
        let server = FakePlanServer()
        await server.plan("curry", on: "2026-06-02")
        await server.refuse("cm_move", .init(status: 404, code: "not_found"))
        let device = try Device([Self.move("cm_move", entry: "curry"), Self.shop("cm_shop")], server: server)
        #expect(try await device.drain().conflicts.count == 1)
        #expect(try await device.queued() == ["cm_move", "cm_shop"])
    }

    @Test("a refused move changes nothing on screen, and goes once the meal is moved again or removed")
    func refusedMoveOnScreen() async throws {
        let server = FakePlanServer()
        await server.plan("curry", on: "2026-06-02")
        await server.refuse("cm_bad", .init(status: 400, code: "validation_error", message: "No such day."))
        let device = try Device([Self.move("cm_bad", entry: "curry", to: Self.today.adding(days: 5))], server: server)
        try await device.refresh()
        #expect(try await device.drain().conflicts.map(\.message) == ["No such day."])
        #expect(try await device.shown()?.entry(id: "curry")?.date == Self.today)

        try await device.queue(Self.move("cm_good", entry: "curry", to: Self.today.adding(days: 2)))
        #expect(try await device.shown()?.entry(id: "curry")?.date == Self.today.adding(days: 2))
        #expect(try await device.drain().conflicts.isEmpty)
        #expect(try await device.queued().isEmpty)
        #expect(try await device.shown()?.entry(id: "curry")?.date == Self.today.adding(days: 2))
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

    @Test("a meal waits, with everything after it, until the device has room to note that it is being sent")
    func mealWaitsForRoom() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-full-plan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func setRoom(_ hasRoom: Bool) throws {
            try FileManager.default.setAttributes([.posixPermissions: hasRoom ? 0o755 : 0o555], ofItemAtPath: directory.path)
        }
        let file = directory.appendingPathComponent("sync.json")
        let store = try FileBackedNativeSyncStore(fileURL: file)
        try await store.saveQueue(try NativeMutationQueue(mutations: [Self.add("cm_add"), Self.shop("cm_shop")]), accountID: "chef_ari", environment: .local)
        let device = try Device(store: store)
        try setRoom(false)
        defer { try? setRoom(true) }
        for _ in 1...2 {
            #expect(try await device.drain().isHeldForSpace)
            #expect(await device.server.requests.allSatisfy { !$0.hasPrefix("POST") })
            #expect(try await store.loadQueue().mutations.map(\.mayBeOnServer) == [false, false])
        }

        // With room again it is noted before it is sent, so an app that closes before the answer knows it may be made.
        try setRoom(true)
        await #expect(throws: QuittingTransport.Quit.self) {
            try await NativeSyncEngine(store: store, transport: QuittingTransport(FakePlanSyncTransport(server: device.server)), clock: { device.now })
                .bootstrapAndDrain(configuration: Self.configuration, trigger: .foreground, scope: Self.scope)
        }
        #expect(try await FileBackedNativeSyncStore(fileURL: file).loadQueue().mutations.first?.mayBeOnServer == true)
        #expect(try await device.drain().isHeldForSpace == false)
        #expect(try await device.queued().isEmpty)
        #expect(await device.server.ids() == ["entry_cm_add"])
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

/// Sends each change, then dies before its answer can be used, as an app that is killed does.
private struct QuittingTransport: NativeSyncTransport {
    struct Quit: Error {}
    let transport: FakePlanSyncTransport

    init(_ transport: FakePlanSyncTransport) { self.transport = transport }

    func bootstrap(request: APIRequest, configuration: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
        try await transport.bootstrap(request: request, configuration: configuration)
    }

    func send(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        _ = try await transport.send(mutation, configuration: configuration)
        throw Quit()
    }
}

/// Cancels the sync once its first change is answered, as leaving the screen does.
private struct CancellingTransport: NativeSyncTransport {
    let server: FakePlanServer

    func bootstrap(request: APIRequest, configuration: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
        try await FakePlanSyncTransport(server: server).bootstrap(request: request, configuration: configuration)
    }

    func send(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        let result = try await FakePlanSyncTransport(server: server).send(mutation, configuration: configuration)
        withUnsafeCurrentTask { $0?.cancel() }
        return result
    }
}
