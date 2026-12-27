import Foundation
import Testing
@testable import SpoonjoyCore

/// What Siri and Shortcuts read from the meal plan, change in it, and say.
@Suite("Siri and the meal plan")
struct MealPlanIntentTests {
    /// Tuesday 2 June 2026. The week starts on Monday, 1 June.
    private static let today = MealPlanDay(number: 20_606)
    private static let createdAt = "2026-06-02T09:00:00.000Z"
    private static let english = Locale(identifier: "en_US")
    private static let configuration = APIClientConfiguration(baseURL: URL(string: "https://spoonjoy.app")!, bearerToken: "sj_token")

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

    private static func recipe() throws -> RecipeEntityDescriptor {
        try RecipeEntityDescriptor(recipe: try #require(try RecipeFixtureCatalog.decodeFromBundle().recipe(id: "recipe_lemon_pantry_pasta")))
    }

    // MARK: Reading

    @Test("the plan is read from the server first, with the changes still queued on top")
    func readsTheServerFirst() async throws {
        let server = FakePlanServer()
        await server.plan("curry", on: "2026-06-02")
        let queued = NativeQueuedMutation.planAddEntry(noting: "Leftovers", note: "", on: Self.today, .lunch, clientMutationID: "cm_note", createdAt: Self.createdAt)
        let week = try await Self.reader(Self.store(queue: [queued]), server).week(of: Self.today, today: Self.today, locale: Self.english) { Self.configuration }
        #expect(week.isRead)
        #expect(week.schedule[1].meals.map(\.entry.mealType) == [.lunch, .dinner])
    }

    @Test("with no connection, or a server that takes too long, Siri answers from this device's copy")
    func answersFromTheCopy() async throws {
        let plan = MealPlan(firstDayOfWeek: 1, loadedDays: [Self.today.week(startingOn: 1)], entries: [Self.meal("a", "Tomato Toast")], cursor: nil)
        let server = FakePlanServer()
        await server.setOnline(false)
        let offline = try await Self.reader(Self.store(plan), server).week(of: Self.today, today: Self.today) { Self.configuration }
        #expect(offline.schedule[1].meals.map(\.title) == ["Tomato Toast"])

        let slow = try await Self.reader(Self.store(plan), FakePlanServer()).week(of: Self.today, today: Self.today, sleep: { _ in }) {
            try await Task.sleep(for: .seconds(60))
            return Self.configuration
        }
        #expect(slow.schedule[1].meals.map(\.title) == ["Tomato Toast"])
        #expect(MealPlanIntentReader.patience == .seconds(3))
    }

    @Test("another account's plan is never read")
    func otherAccount() async throws {
        let store = try await Self.store()
        await #expect(throws: NativeIntentActionError.authRequired) {
            try await Self.reader(store, FakePlanServer(), accountID: "chef_other").week(of: Self.today, today: Self.today) { Self.configuration }
        }
    }

    @Test("a day's meals are said in the order they are eaten, and an empty or unread day says so")
    func saysTheDay() {
        let both = [Self.meal("b", "Tomato Toast"), Self.meal("a", "Porridge", .breakfast)]
        func said(_ week: MealPlanWeek, _ day: MealPlanDay = Self.today) -> String {
            NativeIntentDialog.plannedMeals(on: day, in: week, locale: Self.english)
        }
        #expect(said(Self.week(both)) == "Today: Porridge for breakfast and Tomato Toast for dinner.")
        let thursday = Self.today.adding(days: 2)
        #expect(said(Self.week([Self.meal("a", "Salad", on: thursday, .side)]), thursday) == "On Thursday: Salad as a side.")
        #expect(said(Self.week(both), thursday) == "Nothing is planned on Thursday.")
        #expect(said(Self.week([], isRead: false)) == "Spoonjoy couldn't get your plan. Try again in a moment.")
        #expect(said(Self.week([both[0]], isRead: false)) == "Today: Tomato Toast for dinner. There may be more: Spoonjoy couldn't get the whole plan.")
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
        let action = try #require(try resolver.planRecipe(recipe: recipe, on: Self.today, .lunch, in: Self.week([]), createdAt: Self.createdAt))
        #expect(action.route == .plan(week: nil))
        let mutation = try #require(action.nativeQueuedMutation)
        #expect(mutation.clientMutationID.hasPrefix("intent-plan-recipe-"))
        let planned = Self.week([], queued: [mutation])
        let meal = try #require(planned.schedule[1].meals.first)
        #expect(meal.title == recipe.title)
        #expect(meal.entry.mealType == .lunch)
        #expect(meal.entry.scaleFactor == 1)

        #expect(try resolver.planRecipe(recipe: recipe, on: Self.today, .lunch, in: planned, createdAt: Self.createdAt) == nil)
        #expect(try resolver.planRecipe(recipe: recipe, on: Self.today, .dinner, in: planned, createdAt: Self.createdAt) != nil)
        let next = Self.today.adding(days: 7)
        #expect(try resolver.planRecipe(recipe: recipe, on: next, .lunch, in: Self.week([], of: next), createdAt: Self.createdAt)?.route == .plan(week: MealPlanDay("2026-06-08")))
        #expect(throws: NativeIntentActionError.unresolvedRecipeEntity) {
            try resolver.planRecipe(recipe: .placeholder, on: Self.today, .lunch, in: planned, createdAt: Self.createdAt)
        }
    }

    @Test("Siri says what it planned and when")
    func saysWhatItPlanned() {
        let tomorrow = Self.today.adding(days: 1)
        #expect(NativeIntentDialog.plannedRecipe(recipeTitle: "Stew", on: tomorrow, .dinner, today: Self.today) == "Planned Stew for dinner tomorrow.")
        #expect(NativeIntentDialog.alreadyPlannedRecipe(recipeTitle: "Stew", on: Self.today, .snack, today: Self.today) == "Stew is already planned as a snack today.")
    }

    // MARK: Shopping for a week

    @Test("shopping takes what is left of the week, and says which meals can't go on the list")
    func shopsForTheWeek() throws {
        let gone = Self.meal("g", "Lasagne", on: Self.today.adding(days: 1), state: .deleted)
        let resolver = NativeIntentActionResolver()
        let week = Self.week([Self.meal("a", "Stew")])
        let action = try #require(resolver.shopForWeek(week, createdAt: Self.createdAt))
        #expect(action.nativeQueuedMutation?.plannedShoppingDays == MealPlanDays(from: Self.today, to: MealPlanDay("2026-06-07")!))
        #expect(NativeIntentDialog.shoppedForWeek(week) == "Added the ingredients for this week's meals to your shopping list.")
        #expect(NativeIntentDialog.shoppedForWeek(Self.week([Self.meal("a", "Stew"), gone])) == "Added the ingredients for this week's meals to your shopping list. Lasagne isn't on it: its recipe is gone.")
        #expect(NativeIntentDialog.shoppingForWeekWaits(Self.week([], of: Self.today.adding(days: 7))) == "The ingredients for next week's meals will go on your shopping list the next time Spoonjoy syncs.")
    }

    @Test("with nothing to add, nothing is queued and Siri says why")
    func nothingToShopFor() throws {
        let shop = try #require(NativeIntentActionResolver().shopForWeek(Self.week([Self.meal("a", "Stew")]), createdAt: Self.createdAt)?.nativeQueuedMutation)
        let cases = [
            (MealPlanWeek(showing: nil, today: Self.today, plan: MealPlan(firstDayOfWeek: 1, loadedDays: [], entries: [Self.meal("a", "Stew")], cursor: nil), queuedMutations: [shop], recipes: []),
             "The ingredients for this week's meals are already waiting to go on your shopping list."),
            (Self.week([Self.meal("a", "Stew", listed: true)]), "The ingredients for this week's meals are already on your shopping list."),
            (Self.week([]), "There's nothing left to shop for in this week's plan."),
            (Self.week([], isRead: false), "Spoonjoy couldn't get this week's plan. Try again in a moment.")
        ]
        for (week, sentence) in cases {
            #expect(NativeIntentActionResolver().shopForWeek(week, createdAt: Self.createdAt) == nil)
            #expect(NativeIntentDialog.nothingToShopFor(week) == sentence)
        }
    }

    // MARK: Sending it

    @Test("a meal planned before the plan was ever read waits for the app to read it, and one planned after goes at once")
    func holdsNewMeals() async throws {
        let add = NativeQueuedMutation.planAddEntry(noting: "Leftovers", note: "", on: Self.today, .lunch, clientMutationID: "cm_note", createdAt: Self.createdAt)
        #expect(try await Self.store(queue: [add]).loadSnapshot().holdsNewMeals)
        #expect(try await !Self.store().loadSnapshot().holdsNewMeals)
        let read = try await Self.store(queue: [add])
        _ = try await Self.reader(read, FakePlanServer()).week(of: Self.today, today: Self.today) { Self.configuration }
        #expect(try await !read.loadSnapshot().holdsNewMeals)
    }
}
