import Foundation
import Synchronization
import Testing
@testable import SpoonjoyCore

/// What Siri and Shortcuts read from the meal plan, change in it, and say.
@Suite("Siri and the meal plan")
struct MealPlanIntentTests {
    /// Tuesday 2 June 2026. The week starts on Monday, 1 June.
    private static let today = MealPlanDay(number: 20_606)
    private static let createdAt = "2026-06-02T09:00:00.000Z"
    private static let english = Locale(identifier: "en_US")
    private static let configuration = APIClientConfiguration(
        baseURL: URL(string: "https://spoonjoy.app")!,
        bearerToken: "sj_token",
        cook: SignedInCook(accountID: "chef_ari")
    )

    private static func store(_ plan: MealPlan? = nil, queue: [NativeQueuedMutation] = []) async throws -> any NativeSyncStore {
        let store = InMemoryNativeSyncStore(accountID: "chef_ari", environment: .local, checkpoint: nil, queue: try NativeMutationQueue(mutations: queue))
        if let plan {
            let record = try MealPlanSync.record(of: plan)
            try await store.updateQueue(accountID: "chef_ari", environment: .local) { NativeQueueUpdate(queue: $0.queue, upsertingCachedRecords: [record]) }
        }
        return store
    }

    private static func reader(_ store: any NativeSyncStore, _ server: FakePlanServer, accountID: String = "chef_ari") -> MealPlanIntentReader {
        MealPlanIntentReader(store: store, transport: URLSessionAPITransport(session: server), accountID: accountID, environment: .local)
    }

    private static func meal(
        _ id: String, _ title: String, on day: MealPlanDay = today, _ mealType: MealType = .dinner,
        listed: Bool = false, state: MealPlanRecipe.State = .available
    ) -> MealPlanEntry {
        MealPlanEntry(
            id: id, date: day, mealType: mealType, position: 0, kind: .recipe,
            recipe: MealPlanRecipe(id: "recipe_\(id)", title: title, state: state), scaleFactor: 1, onShoppingList: listed
        )
    }

    private static func week(_ entries: [MealPlanEntry], of day: MealPlanDay = today, isRead: Bool = true, queued: [NativeQueuedMutation] = []) -> MealPlanWeek {
        let days = isRead ? [day.week(startingOn: 1)] : []
        let plan = queued.reduce(MealPlan(firstDayOfWeek: 1, loadedDays: days, entries: entries, cursor: nil)) { $1.applying(to: $0) ?? $0 }
        return MealPlanWeek(showing: day, today: today, plan: plan, queuedMutations: queued, recipes: [], locale: english)
    }

    private static func plan(_ week: MealPlanWeek, queued: [NativeQueuedMutation] = [], failure: MealPlanReadFailure? = nil) -> MealPlanIntentPlan {
        MealPlanIntentPlan(week: week, queuedMutations: queued, failure: failure, accountID: "chef_ari", environment: .local)
    }

    private static func recipe() throws -> RecipeEntityDescriptor {
        try RecipeEntityDescriptor(recipe: try #require(try RecipeFixtureCatalog.decodeFromBundle().recipe(id: "recipe_lemon_pantry_pasta")))
    }

    // MARK: Reading

    @Test("the plan is read from the server first, with the changes still queued on top")
    func readsTheServerFirst() async throws {
        let server = FakePlanServer()
        await server.plan("curry", on: "2026-06-02")
        let queued = NativeQueuedMutation.planAddEntry(noting: "Leftovers", note: "", on: Self.today, .lunch, clientMutationID: "cm_note", createdAt: Self.createdAt)
        let plan = try await Self.reader(Self.store(queue: [queued]), server).plan(of: Self.today, today: Self.today, locale: Self.english) { Self.configuration }
        #expect(plan.failure == nil)
        #expect(plan.queuedMutations == [queued])
        #expect(plan.week.isRead)
        #expect(plan.week.schedule[1].meals.map(\.entry.mealType) == [.lunch, .dinner])
    }

    @Test("with no connection, or a server that takes too long, Siri answers from this device's copy and knows it")
    func answersFromTheCopy() async throws {
        let plan = MealPlan(firstDayOfWeek: 1, loadedDays: [Self.today.week(startingOn: 1)], entries: [Self.meal("a", "Tomato Toast")], cursor: nil)
        let server = FakePlanServer()
        await server.setOnline(false)
        let offline = try await Self.reader(Self.store(plan), server).plan(of: Self.today, today: Self.today) { Self.configuration }
        #expect(offline.failure == .offline)
        #expect(offline.week.schedule[1].meals.map(\.title) == ["Tomato Toast"])

        let slow = try await Self.reader(Self.store(plan), FakePlanServer()).plan(of: Self.today, today: Self.today, patience: .milliseconds(1)) {
            try await Task.sleep(for: .seconds(60))
            return Self.configuration
        }
        #expect(slow.failure == .failed)
        #expect(slow.week.schedule[1].meals.map(\.title) == ["Tomato Toast"])
        #expect(MealPlanIntentReader.patience == .seconds(3))
    }

    @Test("a server without a meal planner is named before anything is planned on it")
    func noPlanner() async throws {
        let server = FakePlanServer()
        await server.dropPlanner()
        let store = try await Self.store()
        await #expect(throws: MealPlanReadFailure.noPlanner) {
            try await Self.reader(store, server).plan(of: Self.today, today: Self.today) { Self.configuration }
        }
        #expect(try await store.loadSnapshot().queue.mutations.isEmpty)
        #expect(String(localized: MealPlanReadFailure.noPlanner.localizedStringResource) == "This server has no meal planner.")
    }

    @Test("a shortcut stopped while the plan is read gets no plan to act on")
    func stopped() async throws {
        let store = try await Self.store()
        let reading = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await Self.reader(store, FakePlanServer()).plan(of: Self.today, today: Self.today) { Self.configuration }
        }
        reading.cancel()
        await #expect(throws: CancellationError.self) { try await reading.value }
    }

    @Test("another account's plan is never read")
    func otherAccount() async throws {
        let store = try await Self.store()
        await #expect(throws: NativeIntentActionError.authRequired) {
            try await Self.reader(store, FakePlanServer(), accountID: "chef_other").plan(of: Self.today, today: Self.today) { Self.configuration }
        }
    }

    @Test("a meal-plan request with another cook's session is never sent")
    func refusesAnotherCooksConfiguration() async throws {
        let store = try await Self.store()
        let server = FakePlanServer()
        let otherConfiguration = APIClientConfiguration(
            baseURL: URL(string: "https://spoonjoy.app")!,
            bearerToken: "other_cook_token",
            cook: SignedInCook(accountID: "chef_other")
        )
        let plan = try await Self.reader(store, server).plan(of: Self.today, today: Self.today) { otherConfiguration }

        #expect(plan.failure == .signedOut)
        #expect(await server.requests.isEmpty)
    }

    @Test("a cook who signs out while Siri reads gets no meal-plan answer")
    func signedOutWhileReading() async throws {
        let store = try await Self.store()
        let server = FakePlanServer()
        await server.holdReads()
        let isSignedIn = Mutex(true)
        let reader = MealPlanIntentReader(
            store: store,
            transport: URLSessionAPITransport(session: server),
            accountID: "chef_ari",
            environment: .local,
            isAccountCurrent: { isSignedIn.withLock { $0 } }
        )
        let task = Task {
            try await reader.plan(of: Self.today, today: Self.today) { Self.configuration }
        }
        await server.waitForHeldRead()
        isSignedIn.withLock { $0 = false }
        await server.answerReads()
        await #expect(throws: TokenRefreshError.missingSession) { try await task.value }
    }

    @Test("a cook who signs out while a meal-plan change is prepared queues nothing")
    func queuesNothingWhenCookSignsOutDuringPreparation() async throws {
        let store = try await Self.store()
        let reader = MealPlanIntentReader(
            store: store,
            transport: URLSessionAPITransport(session: FakePlanServer()),
            accountID: "chef_ari",
            environment: .local,
            isAccountCurrent: { false }
        )
        let plan = Self.plan(Self.week([Self.meal("a", "Stew")]))
        await #expect(throws: TokenRefreshError.missingSession) {
            try await reader.change(plan, on: Self.today) { _ in
                .queue(.planShop(for: Self.today.week(startingOn: 1), clientMutationID: "cm_shop", createdAt: Self.createdAt))
            }
        }
        #expect(try await store.loadQueue().mutations.isEmpty)
    }

    @Test("a sign-in landing just before a meal-plan change is queued keeps the store with the next cook")
    func queuingNeverSwitchesTheStoreBack() async throws {
        let store = try await Self.store()
        let theirs = NativeQueuedMutation.planShop(for: Self.today.week(startingOn: 1), clientMutationID: "cm_theirs", createdAt: Self.createdAt)
        let reader = MealPlanIntentReader(
            store: store,
            transport: URLSessionAPITransport(session: FakePlanServer()),
            accountID: "chef_ari",
            environment: .local,
            isAccountCurrent: {
                _ = try? await store.appendMutations([theirs], accountID: "chef_other", environment: .local)
                return true
            }
        )
        let plan = Self.plan(Self.week([Self.meal("a", "Stew")]))
        await #expect(throws: TokenRefreshError.missingSession) {
            try await reader.change(plan, on: Self.today) { _ in
                .queue(.planShop(for: Self.today.week(startingOn: 1), clientMutationID: "cm_shop", createdAt: Self.createdAt))
            }
        }
        let snapshot = try await store.loadSnapshot()
        #expect(snapshot.accountID == "chef_other")
        #expect(snapshot.queue.mutations == [theirs])
    }

    @Test("a day's meals are said in the order they are eaten, and an empty day says so")
    func saysTheDay() throws {
        let both = [Self.meal("b", "Tomato Toast"), Self.meal("a", "Porridge", .breakfast)]
        func said(_ week: MealPlanWeek, _ day: MealPlanDay = Self.today, failure: MealPlanReadFailure? = nil) throws -> String {
            try NativeIntentDialog.plannedMeals(on: day, in: Self.plan(week, failure: failure), locale: Self.english)
        }
        #expect(try said(Self.week(both)) == "Today: Porridge for breakfast and Tomato Toast for dinner.")
        let thursday = Self.today.adding(days: 2)
        #expect(try said(Self.week([Self.meal("a", "Salad", on: thursday, .side)]), thursday) == "On Thursday: Salad as a side.")
        // This device holds the whole week, so it can answer with no connection, but the plan may have changed since.
        #expect(try said(Self.week(both), thursday) == "Nothing is planned on Thursday.")
        #expect(try said(Self.week(both), thursday, failure: .offline) == "Nothing is planned on Thursday. Spoonjoy couldn't check for changes.")
        #expect(try said(Self.week([both[0]]), failure: .failed) == "Today: Tomato Toast for dinner. Spoonjoy couldn't check for changes.")
        #expect(throws: MealPlanReadFailure.offline) { try said(Self.week([], isRead: false), failure: .offline) }
        #expect(try said(Self.week([both[0]], isRead: false), failure: .failed) == "Today: Tomato Toast for dinner. There may be more: Spoonjoy couldn't get the whole plan.")
    }

    @Test("today is the day it is where the cook is")
    func today() {
        let before = MealPlanDay(.now, in: .current)
        let current = MealPlanDay.current
        #expect(before <= current && current <= MealPlanDay(.now, in: .current))
    }

    // MARK: Planning a recipe

    @Test("a recipe is planned as written for its day and meal, and only once")
    func plansARecipe() throws {
        let recipe = try Self.recipe()
        let resolver = NativeIntentActionResolver()
        func step(_ mealType: MealType, in plan: MealPlanIntentPlan, on day: MealPlanDay = Self.today) throws -> MealPlanIntentStep {
            try resolver.planRecipe(recipe: recipe, on: day, mealType, in: plan, createdAt: Self.createdAt)
        }
        let mutation = try #require(try step(.lunch, in: Self.plan(Self.week([]))).queued)
        #expect(mutation.clientMutationID.hasPrefix("intent-plan-recipe-"))
        let planned = Self.week([], queued: [mutation])
        let meal = try #require(planned.schedule[1].meals.first)
        #expect(meal.title == recipe.title)
        #expect(meal.entry.mealType == .lunch)
        #expect(meal.entry.scaleFactor == 1)

        // Asked again while the first is still queued, it is sent again; once it has gone, there is nothing to do.
        #expect(try step(.lunch, in: Self.plan(planned, queued: [mutation])) == .send([mutation.clientMutationID]))
        #expect(try step(.lunch, in: Self.plan(planned)) == .nothing)
        #expect(try step(.dinner, in: Self.plan(planned, queued: [mutation])).queued != nil)
        let next = Self.today.adding(days: 7)
        #expect(try step(.lunch, in: Self.plan(Self.week([], of: next)), on: next).queued != nil)
        #expect(throws: NativeIntentActionError.unresolvedRecipeEntity) {
            try resolver.planRecipe(recipe: .placeholder, on: Self.today, .lunch, in: Self.plan(planned), createdAt: Self.createdAt)
        }
    }

    @Test("Siri says what it planned and when, what is still waiting, and when it couldn't check for the same meal")
    func saysWhatItPlanned() {
        func said(_ sync: NativeIntentSyncOutcome, wasWaiting: Bool = false, failure: MealPlanReadFailure? = nil) -> String {
            NativeIntentDialog.plannedRecipe(
                recipeTitle: "Stew", on: Self.today.adding(days: 1), .dinner, in: Self.plan(Self.week([]), failure: failure), wasWaiting: wasWaiting, sync: sync
            )
        }
        #expect(said(.synced) == "Planned Stew for dinner tomorrow.")
        #expect(said(.pending) == "Planned Stew for dinner tomorrow. Spoonjoy will sync it soon.")
        #expect(said(.synced, wasWaiting: true, failure: .offline) == "Planned Stew for dinner tomorrow.")
        #expect(said(.pending, wasWaiting: true, failure: .offline) == "Stew is already planned for dinner tomorrow. It's waiting to be sent.")
        #expect(said(.synced, failure: .failed) == "Planned Stew for dinner tomorrow. Spoonjoy couldn't check your plan first, so it may be there twice.")
        #expect(said(.rejected(message: "No."), failure: .failed) == "Spoonjoy couldn't save that change: No.")
        #expect(NativeIntentDialog.alreadyPlannedRecipe(recipeTitle: "Stew", on: Self.today, .snack, in: Self.plan(Self.week([]))) == "Stew is already planned as a snack today.")
        #expect(NativeIntentDialog.alreadyPlannedRecipe(recipeTitle: "Stew", on: Self.today, .snack, in: Self.plan(Self.week([]), failure: .offline)) == "Stew is already planned as a snack today. Spoonjoy couldn't check for changes.")
    }

    // MARK: Queueing it

    @Test("two shortcuts that read the same plan at once plan the recipe once, even when the first is already sent")
    func plansOnceTogether() async throws {
        let recipe = try Self.recipe()
        let store = try await Self.store()
        let reader = Self.reader(store, FakePlanServer())
        let plan = try await reader.plan(of: Self.today, today: Self.today) { Self.configuration }
        func ask(_ createdAt: String) async throws -> MealPlanIntentStep {
            try await reader.change(plan, on: Self.today) {
                try NativeIntentActionResolver().planRecipe(recipe: recipe, on: Self.today, .dinner, in: $0, createdAt: createdAt)
            }
        }
        let first = try #require(try await ask(Self.createdAt).queued)
        #expect(try await ask("2026-06-02T09:00:01.000Z") == .send([first.clientMutationID]))
        #expect(try await store.loadQueue().mutations == [first])

        let empty = MealPlan(firstDayOfWeek: 1, loadedDays: [Self.today.week(startingOn: 1)], entries: [], cursor: nil)
        let sent = try MealPlanSync.record(of: try #require(first.applying(to: empty)))
        try await store.updateQueue(accountID: "chef_ari", environment: .local) { _ in
            NativeQueueUpdate(queue: NativeMutationQueue(), upsertingCachedRecords: [sent])
        }
        #expect(try await ask("2026-06-02T09:00:02.000Z") == .nothing)
        #expect(try await store.loadQueue().mutations.isEmpty)
    }

    @Test("a shortcut that is stopped, or whose cook signed out after it read the plan, queues nothing")
    func queuesNothing() async throws {
        let store = try await Self.store()
        let plan = Self.plan(Self.week([Self.meal("a", "Stew")]))
        let shop: @Sendable (MealPlanIntentPlan) throws -> MealPlanIntentStep = { _ in
            .queue(.planShop(for: Self.today.week(startingOn: 1), clientMutationID: "cm_shop", createdAt: Self.createdAt))
        }
        await #expect(throws: TokenRefreshError.missingSession) {
            try await Self.reader(store, FakePlanServer(), accountID: "chef_other").change(plan, on: Self.today, decide: shop)
        }
        let stopped = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await Self.reader(store, FakePlanServer()).change(plan, on: Self.today, decide: shop)
        }
        stopped.cancel()
        await #expect(throws: CancellationError.self) { try await stopped.value }
        #expect(try await store.loadQueue().mutations.isEmpty)
    }

    // MARK: Shopping for a week

    @Test("shopping takes what is left of the week, and says what was added, what was there already and what is missing")
    func shopsForTheWeek() throws {
        let stew = Self.meal("a", "Stew")
        let shop = try #require(try NativeIntentActionResolver().shopForWeek(Self.plan(Self.week([stew])), createdAt: Self.createdAt).queued)
        #expect(shop.plannedShoppingDays == MealPlanDays(from: Self.today, to: MealPlanDay("2026-06-07")!))

        // Monday is over, so its meal is in none of these numbers.
        let week = Self.week([
            Self.meal("m", "Soup", on: Self.today.adding(days: -1), listed: true),
            stew, Self.meal("b", "Curry", listed: true), Self.meal("c", "Pie", listed: true),
            Self.meal("g", "Lasagne", on: Self.today.adding(days: 1), state: .deleted),
            Self.meal("h", "Trifle", on: Self.today.adding(days: 2), listed: true, state: .deleted)
        ])
        let onlyGone = Self.week([Self.meal("g", "Lasagne", listed: true, state: .deleted)])
        #expect(try NativeIntentActionResolver().shopForWeek(Self.plan(onlyGone), createdAt: Self.createdAt) == .nothing)
        #expect(NativeIntentDialog.nothingToShopFor(onlyGone) == "There's nothing left to shop for in this week's plan.")
        func said(_ added: Int, _ missing: Int) -> String {
            NativeIntentDialog.shoppedForWeek(Self.plan(week), wasWaiting: false, sync: .shopped(MealPlanShopAnswer(added: added, missing: missing)))
        }
        #expect(said(1, 2) == "Added the ingredients for 1 meal this week to your shopping list. 2 meals were already added. Lasagne and Trifle aren't on it: their recipes are gone.")
        #expect(said(0, 0) == "Nothing new went on your shopping list for this week. 2 meals were already added.")
        #expect(NativeIntentDialog.shoppedForWeek(
            Self.plan(Self.week([stew, Self.meal("b", "Curry", listed: true)])), wasWaiting: false, sync: .shopped(MealPlanShopAnswer(added: 1, missing: 0))
        ) == "Added the ingredients for 1 meal this week to your shopping list. 1 meal was already added.")
        #expect(NativeIntentDialog.shoppedForWeek(
            Self.plan(Self.week([stew, stew])), wasWaiting: false, sync: .shopped(MealPlanShopAnswer(added: 2, missing: 0))
        ) == "Added the ingredients for 2 meals this week to your shopping list.")
    }

    @Test("a trip that isn't sent yet says so, and asking again sends the one that waits")
    func shoppingWaits() throws {
        let next = Self.today.adding(days: 7)
        func said(_ sync: NativeIntentSyncOutcome, wasWaiting: Bool, failure: MealPlanReadFailure? = nil) -> String {
            NativeIntentDialog.shoppedForWeek(Self.plan(Self.week([], of: next), failure: failure), wasWaiting: wasWaiting, sync: sync)
        }
        #expect(said(.pending, wasWaiting: false) == "The ingredients for next week's meals will go on your shopping list the next time Spoonjoy syncs.")
        #expect(said(.pending, wasWaiting: false, failure: .offline) == "Spoonjoy couldn't check your plan. Anything still to add for next week will go on your shopping list the next time it syncs.")
        #expect(said(.pending, wasWaiting: true) == "The ingredients for next week's meals are still waiting to go on your shopping list.")
        #expect(said(.synced, wasWaiting: false) == "Sent next week's meals to your shopping list.")
        #expect(said(.rejected(message: "No."), wasWaiting: true) == "Spoonjoy couldn't save that change: No.")

        let resolver = NativeIntentActionResolver()
        let stew = Self.meal("a", "Stew")
        let shop = try #require(try resolver.shopForWeek(Self.plan(Self.week([stew])), createdAt: Self.createdAt).queued)
        let later = NativeQueuedMutation.planShop(for: next.week(startingOn: 1), clientMutationID: "cm_later", createdAt: Self.createdAt)
        let note = NativeQueuedMutation.planAddEntry(noting: "Leftovers", note: "", on: Self.today, .lunch, clientMutationID: "cm_note", createdAt: Self.createdAt)
        let queued = [shop, later, note]
        let waiting = Self.plan(Self.week([stew], queued: queued), queued: queued, failure: .offline)
        #expect(waiting.week.shopping == .queued)
        #expect(try resolver.shopForWeek(waiting, createdAt: Self.createdAt) == .send([shop.clientMutationID]))
    }

    @Test("with nothing to add, nothing is queued and Siri says why")
    func nothingToShopFor() throws {
        let resolver = NativeIntentActionResolver()
        let cases = [
            (Self.week([Self.meal("a", "Stew", listed: true)]), "The ingredients for this week's meals were already added to your shopping list."),
            (Self.week([]), "There's nothing left to shop for in this week's plan.")
        ]
        for (week, sentence) in cases {
            #expect(try resolver.shopForWeek(Self.plan(week), createdAt: Self.createdAt) == .nothing)
            #expect(NativeIntentDialog.nothingToShopFor(week) == sentence)
        }
    }

    @Test("an old copy that has nothing to add doesn't decide it: the server is asked, once")
    func shopsWhenThePlanCouldNotBeRead() throws {
        let resolver = NativeIntentActionResolver()
        let left = MealPlanDays(from: Self.today, to: MealPlanDay("2026-06-07")!)
        for week in [Self.week([Self.meal("a", "Stew", listed: true)]), Self.week([]), Self.week([], isRead: false)] {
            let shop = try #require(try resolver.shopForWeek(Self.plan(week, failure: .offline), createdAt: Self.createdAt).queued)
            #expect(shop.plannedShoppingDays == left)
            // Asked again before that is sent, it is sent again.
            #expect(try resolver.shopForWeek(Self.plan(week, queued: [shop], failure: .failed), createdAt: Self.createdAt) == .send([shop.clientMutationID]))
            #expect(throws: MealPlanReadFailure.signedOut) {
                try resolver.shopForWeek(Self.plan(week, failure: .signedOut), createdAt: Self.createdAt)
            }
        }
    }

    // MARK: Sending it

    @Test("a meal planned before the plan was ever read waits for the app to read it, and one planned after goes at once")
    func holdsNewMeals() async throws {
        let add = NativeQueuedMutation.planAddEntry(noting: "Leftovers", note: "", on: Self.today, .lunch, clientMutationID: "cm_note", createdAt: Self.createdAt)
        #expect(try await Self.store(queue: [add]).loadSnapshot().holdsNewMeals)
        #expect(try await Self.store().loadSnapshot().holdsNewMeals)
        let read = try await Self.store(queue: [add])
        _ = try await Self.reader(read, FakePlanServer()).plan(of: Self.today, today: Self.today) { Self.configuration }
        #expect(try await !read.loadSnapshot().holdsNewMeals)
    }
}

private extension MealPlanIntentStep {
    var queued: NativeQueuedMutation? {
        guard case .queue(let mutation) = self else {
            return nil
        }
        return mutation
    }
}
