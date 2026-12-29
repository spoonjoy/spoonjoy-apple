import Foundation
import Testing
@testable import SpoonjoyCore

/// What the Plan page shows and offers, from the plan and the changes still queued.
@Suite("The Plan page")
struct MealPlanWeekTests {
    /// A Wednesday. The plan's weeks start on Monday, 1 June.
    private static let today = MealPlanDay("2026-06-03")!
    private static let createdAt = "2026-06-03T09:00:00.000Z"
    private static let english = Locale(identifier: "en_US")
    private static let lemon = MealPlanRecipeChoice(id: "lemon", title: "Lemon Pasta", coverImageURL: nil, servings: "4")
    private static let stew = MealPlanRecipeChoice(id: "stew", title: "Stew", coverImageURL: nil, servings: nil)

    private static func day(_ number: Int) -> MealPlanDay { MealPlanDay("2026-06-0\(number)")! }

    private static func meal(
        _ id: String, _ recipe: MealPlanRecipeChoice = lemon, on day: Int, _ mealType: MealType = .dinner,
        scale: Double = 1, listed: Bool = false, state: MealPlanRecipe.State = .available
    ) -> MealPlanEntry {
        MealPlanEntry(
            id: id, date: Self.day(day), mealType: mealType, position: 0, kind: .recipe,
            recipe: MealPlanRecipe(id: recipe.id, title: recipe.title, state: state), scaleFactor: scale, onShoppingList: listed
        )
    }

    private static func plan(_ entries: [MealPlanEntry], read: MealPlanDays = MealPlanDays(from: day(1), to: day(7))) -> MealPlan {
        MealPlan(firstDayOfWeek: 1, loadedDays: [read], entries: entries, cursor: nil)
    }

    private static func week(_ plan: MealPlan?, showing: MealPlanDay? = nil, queued: [NativeQueuedMutation] = []) -> MealPlanWeek {
        MealPlanWeek(showing: showing, today: today, plan: plan, queuedMutations: queued, recipes: [lemon, stew], locale: english)
    }

    private static func shop(_ from: Int, _ to: Int) -> NativeQueuedMutation {
        .planShop(for: MealPlanDays(from: day(from), to: day(to)), clientMutationID: "cm_shop", createdAt: createdAt)
    }

    private static func add(_ id: String, on day: Int = 4) -> NativeQueuedMutation {
        MealPlanDraft(.recipe(lemon), on: Self.day(day)).mutation(clientMutationID: id, createdAt: createdAt)
    }

    @Test("a week is seven days under their names, with today marked and the days gone by apart")
    func days() {
        let week = Self.week(Self.plan([Self.meal("m", on: 3)]))
        #expect(week.title == "Jun 1\u{2009}–\u{2009}7")
        #expect(week.isRead)
        #expect(week.isThisWeek)
        #expect(week.schedule.count == 7)
        #expect(week.schedule[2].heading == "Wednesday, Jun 3")
        #expect(week.schedule[2].name == "Wednesday")
        #expect(week.schedule[2].id == "2026-06-03")
        #expect(week.schedule.filter(\.isToday).map(\.day) == [Self.today])
        #expect(week.daysGoneBy.map(\.day) == [Self.day(1), Self.day(2)])
        #expect(week.daysToCome.map(\.day).first == Self.today)
        #expect(week.firstOpenDay == Self.today)
        #expect(week.previousWeek == .plan(week: MealPlanDay("2026-05-25")))
        #expect(week.nextWeek == .plan(week: Self.day(8)))
    }

    @Test("another week starts at its first day, shows whole, and leads back to this one by the link that stays this week")
    func anotherWeek() {
        let next = Self.week(nil, showing: MealPlanDay("2026-06-11"))
        #expect(next.days.from == Self.day(8))
        #expect(!next.isThisWeek)
        #expect(!next.isRead)
        #expect(next.daysGoneBy.isEmpty)
        #expect(next.daysToCome.count == 7)
        #expect(next.firstOpenDay == Self.day(8))
        #expect(next.previousWeek == .plan(week: nil))
    }

    @Test("a meal says how many it serves as its recipe does, and a note says nothing of it")
    func meals() throws {
        let note = MealPlanEntry(id: "n", date: Self.day(3), mealType: .lunch, position: 0, kind: .note, title: "Eating out", note: "Book it")
        let gone = MealPlanEntry(
            id: "x", date: Self.day(3), mealType: .dessert, position: 0, kind: .recipe,
            recipe: MealPlanRecipe(id: nil, title: "Old Cake", state: .deleted)
        )
        let meals = Self.week(Self.plan([
            note, gone, Self.meal("two", on: 3, .dinner, scale: 2, listed: true),
            Self.meal("plain", Self.stew, on: 3, .breakfast), Self.meal("half", Self.stew, on: 3, .snack, scale: 0.5),
            Self.meal("private", on: 3, .drink, state: .unavailable)
        ])).schedule[2].meals

        #expect(meals.map(\.id) == ["plain", "n", "two", "half", "private", "x"])
        #expect(meals.map(\.amount) == [nil, nil, "Serves 8", "Scale 0.5×", "Serves 4", nil])
        #expect(meals.map(\.title) == ["Stew", "Eating out", "Lemon Pasta", "Stew", "Lemon Pasta", "Old Cake"])
        #expect(meals.map(\.openRecipeID) == ["stew", nil, "lemon", "stew", nil, nil])
        #expect(meals.map(\.problem) == [nil, nil, nil, nil, "Its cook no longer shares it", "This recipe was deleted"])
        #expect(meals[2].menuLabel == "More for Lemon Pasta, Wednesday dinner")
        #expect(meals[2].onList == .yes)
        #expect(meals[2].removalQuestion == "What it added to your shopping list stays there.")
        #expect(meals[0].removalQuestion == nil)
    }

    @Test("the list is offered the meals from today on, then says they were added to it")
    func shopping() {
        let offer = Self.week(Self.plan([
            Self.meal("past", on: 2), Self.meal("a", on: 3), Self.meal("b", on: 7), Self.meal("on", on: 5, listed: true),
            Self.meal("gone", on: 6, state: .deleted),
            MealPlanEntry(id: "n", date: Self.day(4), mealType: .lunch, position: 0, kind: .note, title: "Eating out", note: "")
        ]))
        let days = MealPlanDays(from: Self.today, to: Self.day(7))
        #expect(offer.shopping == .offer(days, meals: 2))
        #expect(offer.shopping.label == "Add 2 meals to your shopping list")
        #expect(offer.goneRecipes(in: days) == ["Lemon Pasta"])
        #expect(Self.week(Self.plan([Self.meal("a", on: 3)])).shopping.label == "Add 1 meal to your shopping list")

        let done = Self.week(Self.plan([Self.meal("on", on: 5, listed: true)]))
        #expect(done.shopping == .done)
        #expect(done.shopping.label == "These meals were added to your list")
        // A recipe that is gone says nothing of the rest of the week.
        #expect(Self.week(Self.plan([Self.meal("gone", on: 5, listed: true, state: .deleted)])).shopping == .nothing)
        #expect(Self.week(Self.plan([])).shopping == .nothing)
        #expect(MealPlanWeek.Shopping.nothing.label == nil)

        // The button stays as it was while its change is being sent, though the plan already counts the meals as queued.
        #expect(offer.shopping.buttonLabel(adding: nil) == "Add 2 meals to your shopping list")
        #expect(MealPlanWeek.Shopping.queued.buttonLabel(adding: "Add 2 meals") == "Add 2 meals")
        #expect(MealPlanWeek.Shopping.queued.buttonLabel(adding: nil) == nil)
        #expect(done.shopping.buttonLabel(adding: nil) == nil)
        #expect(Self.week(Self.plan([Self.meal("a", on: 3)]), showing: MealPlanDay("2026-05-27")).shopping == .nothing, "a week that is over")
    }

    @Test("a trip to the list shows on the week it was for, while it is sent and once it is over, and on no other")
    func shopTripKeepsToItsWeek() {
        let (this, next) = (Self.today.week(startingOn: 1), Self.today.adding(days: 7).week(startingOn: 1))
        var trip = MealPlanShopTrip(id: "cm_shop", week: this, label: "Add 2 meals")
        #expect(trip.adding(on: this) == "Add 2 meals")
        #expect(trip.adding(on: next) == nil)
        #expect(trip.outcome(on: this) == nil)
        for outcome in [MealPlanShopTrip.Outcome.sent("Added 2 meals."), .failed("Couldn't add them.")] {
            trip.outcome = outcome
            #expect(trip.adding(on: this) == nil)
            #expect(trip.outcome(on: this) == outcome)
            #expect(trip.outcome(on: next) == nil)
        }
    }

    @Test("a trip to the list made offline covers the meals planned before it, and offers again for one planned or moved since")
    func queuedShopping() {
        let plan = Self.plan([Self.meal("a", on: 3), Self.meal("b", on: 4)])
        let waiting = Self.week(plan, queued: [Self.shop(3, 7)])
        #expect(waiting.shopping == .queued)
        #expect(waiting.shopping.label == "These meals are waiting to go on your list")
        #expect(waiting.schedule[2].meals[0].onList == .queued)
        #expect(waiting.schedule[2].meals[0].removalQuestion != nil)

        let days = MealPlanDays(from: Self.today, to: Self.day(7))
        let move = NativeQueuedMutation.planMoveEntry(id: "b", to: Self.day(4), .dinner, clientMutationID: "cm_move", createdAt: Self.createdAt)
        #expect(Self.week(plan, queued: [Self.shop(3, 7), move]).shopping == .offer(days, meals: 1))
        #expect(Self.week(plan, queued: [move, Self.shop(3, 7)]).shopping == .queued)

        let add = Self.add("cm_new")
        let more = add.applying(to: plan)
        #expect(Self.week(more, queued: [Self.shop(3, 7), add]).shopping == .offer(days, meals: 1))
        #expect(Self.week(more, queued: [add, Self.shop(3, 7)]).shopping == .queued)

        let removal = NativeQueuedMutation.planRemoveEntry(id: "gone", clientMutationID: "cm_remove", createdAt: Self.createdAt)
        let note = NativeQueuedMutation.shoppingClearCompleted(clientMutationID: "cm_clear", createdAt: Self.createdAt)
        #expect(Self.week(plan, queued: [Self.shop(3, 7), removal, note]).shopping == .queued)
    }

    @Test("a meal the server turned down says why, counts for nothing on the list, and any other change it turned down is said apart")
    func refusals() {
        let add = Self.add("cm_no").recordingRefusal( "That recipe isn't shared.")
        let week = Self.week(add.applying(to: Self.plan([])), queued: [add, Self.shop(3, 7).recordingRefusal( "Too many days.")])
        let meal = week.schedule[3].meals[0]
        #expect(meal.isRefused)
        #expect(meal.problem == "Couldn't plan this: That recipe isn't shared.")
        #expect(week.shopping == .nothing)
        #expect(week.refusals == [MealPlanWeek.Refusal(clientMutationID: "cm_shop", message: "Too many days.")])
        #expect(week.refusals[0].id == "cm_shop")
    }

    @Test("a date picker's day is the day the cook picked, in any time zone", arguments: ["Pacific/Kiritimati", "Pacific/Pago_Pago", "GMT"])
    func noon(zone: String) throws {
        let zone = try #require(TimeZone(identifier: zone))
        #expect(MealPlanDay(Self.today.noon(in: zone), in: zone) == Self.today)
    }

    // MARK: Planning

    @Test("recipes to plan are found by title")
    func choices() {
        #expect(MealPlanRecipeChoice.matching(" LEM", in: [Self.stew, Self.lemon]) == [Self.lemon])
        #expect(MealPlanRecipeChoice.matching("", in: [Self.stew, Self.lemon]) == [Self.lemon, Self.stew])
    }

    @Test("a recipe is planned at the scale it was opened at, for dinner until the cook says otherwise")
    func recipeDraft() {
        var draft = MealPlanDraft(.recipe(Self.lemon), on: Self.today, scaleFactor: 2.004)
        #expect(draft.canPlan)
        #expect(draft.problem == nil)
        draft.mealType = .lunch
        let meal = draft.mutation(clientMutationID: "cm", createdAt: Self.createdAt).applying(to: nil)?.entries.first
        #expect(meal?.scaleFactor == 2)
        #expect(meal?.mealType == .lunch)
        #expect(meal?.recipe?.title == "Lemon Pasta")
        #expect(MealPlanDraft(.recipe(Self.lemon), on: Self.today).mealType == .dinner)
    }

    @Test("a note needs a title, and stops at the lengths the server takes")
    func noteDraft() {
        var draft = MealPlanDraft(.note, on: Self.today)
        #expect(!draft.canPlan)
        #expect(draft.problem == nil, "nothing is wrong before anything is typed")
        draft.title = "  \(String(repeating: "a", count: 200))  "
        draft.note = String(repeating: "b", count: 2_000)
        #expect(draft.canPlan)
        #expect(draft.mutation(clientMutationID: "cm", createdAt: Self.createdAt).applying(to: nil)?.entries.first?.note == draft.note)
        draft.note += "b"
        #expect(draft.problem == "The note can be 2,000 characters at most.")
        #expect(!draft.canPlan)
        draft.title += "a"
        draft.title = String(repeating: "a", count: 201)
        #expect(draft.problem == "The title can be 200 characters at most.")
    }

    // MARK: What it says

    @Test("shopping says how many meals went on the list, and names the ones it can't get when it knows them all")
    func shopMessages() {
        #expect(MealPlanShopAnswer(added: 3, missing: 0).message(gone: []) == "Added 3 meals.")
        #expect(MealPlanShopAnswer(added: 1, missing: 1).message(gone: ["Soup"]) == "Added 1 meal. Soup isn't on it: its recipe is gone.")
        #expect(MealPlanShopAnswer(added: 0, missing: 2).message(gone: ["Soup", "Cake"]) == "Nothing new to add. Soup and Cake aren't on it: their recipes are gone.")
        #expect(MealPlanShopAnswer(added: 2, missing: 2).message(gone: ["Soup"]) == "Added 2 meals. 2 meals aren't on it: their recipes are gone.")
        #expect(MealPlanShopAnswer(added: 2, missing: 1).message(gone: []) == "Added 2 meals. 1 meal isn't on it: its recipe is gone.")
        #expect(MealPlanShopAnswer(.object(["added": .number(2), "missing": .number(1)])) == MealPlanShopAnswer(added: 2, missing: 1))
        #expect(MealPlanShopAnswer(.object([:])) == nil)
    }

    @Test("planning and moving say the meal and the day the way people do")
    func notices() {
        func planned(_ day: String, _ mealType: MealType = .dinner) -> String {
            MealPlanNotice.planned("Soup", on: MealPlanDay(day)!, mealType, today: Self.today, locale: Self.english)
        }
        #expect(planned("2026-06-03") == "Soup planned for dinner today")
        #expect(planned("2026-06-04", .side) == "Soup planned as a side tomorrow")
        #expect(planned("2026-06-09") == "Soup planned for dinner on Tuesday")
        #expect(planned("2026-06-10") == "Soup planned for dinner on Wednesday, Jun 10")
        #expect(planned("2026-06-01") == "Soup planned for dinner on Monday, Jun 1")
        #expect(MealPlanNotice.moved("Soup", to: Self.day(4), .lunch, today: Self.today, locale: Self.english) == "Soup moved to lunch tomorrow")
        #expect(MealPlanNotice.removed("Soup") == "Soup removed from your plan")
        #expect(MealType.dessert.name == "Dessert")
    }

    @Test("a planned recipe opens at its planned servings, unless a cook of it is under way")
    func plannedServings() {
        let planned = PlannedServings(recipeID: "lemon", scaleFactor: 2)
        let fresh = CookModeProgress(recipeID: "lemon", stepIDs: ["s1", "s2"], startedAt: Self.createdAt)
        #expect(planned.use(in: fresh) == .apply)
        #expect(planned.use(in: fresh.settingScaleFactor(2, updatedAt: Self.createdAt)) == .nothing)
        #expect(planned.use(in: CookModeProgress(recipeID: "lemon", completedStepIDs: ["s1"], currentStepID: "s2")) == .offer)
    }
}
