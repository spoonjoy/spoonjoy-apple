import Foundation

/// The meal plan for Siri and Shortcuts, which answer without the app on screen.
public struct MealPlanIntentReader: Sendable {
    /// How long Siri waits for the server's copy before it answers from this device's.
    public static let patience: Duration = .seconds(3)

    private let store: any NativeSyncStore
    private let transport: any SpoonjoyAPITransport
    private let accountID: String
    private let environment: NativeCacheEnvironment

    public init(store: any NativeSyncStore, transport: any SpoonjoyAPITransport, accountID: String, environment: NativeCacheEnvironment) {
        self.store = store
        self.transport = transport
        self.accountID = accountID
        self.environment = environment
    }

    /// The week `day` is in, with the changes still queued made to it. It asks the server first; when that fails or takes
    /// too long, the answer is the copy on this device, and `isRead` says whether it holds the whole week.
    public func week(
        of day: MealPlanDay,
        today: MealPlanDay,
        locale: Locale = .current,
        patience: Duration = Self.patience,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        configuration: @escaping @Sendable () async throws -> APIClientConfiguration
    ) async throws -> MealPlanWeek {
        // Which day the cook's weeks start on may not be known yet, so these are the days of any week with `day` in it.
        let days = MealPlanDays(from: day.adding(days: -6), to: day.adding(days: 6))
        await NativeIntentWriteSync.finishing(within: patience, sleep: sleep) {
            try? await MealPlanSync(
                store: store, transport: transport, configuration: try await configuration(), accountID: accountID, environment: environment
            ).refresh(today: today, showing: days)
        }
        let snapshot = try await store.loadSnapshot()
        guard snapshot.accountID == accountID, snapshot.environment == environment else {
            throw NativeIntentActionError.authRequired
        }
        return MealPlanWeek(
            showing: day, today: today, plan: MealPlanSync.shownPlan(in: snapshot),
            queuedMutations: snapshot.queue.mutations, recipes: [], locale: locale
        )
    }
}

extension NativeIntentActionResolver {
    /// Plans a recipe as it is written. Nil when it is already planned for that meal, so asking twice plans it once.
    public func planRecipe(
        recipe: RecipeEntityDescriptor, on day: MealPlanDay, _ mealType: MealType, in week: MealPlanWeek, createdAt: String
    ) throws -> NativeIntentAction? {
        let id = try recipeIDForMutation(recipe)
        let isPlanned = week.schedule.flatMap(\.meals).contains { meal in
            !meal.isRefused && meal.entry.date == day && meal.entry.mealType == mealType && meal.entry.recipe?.id == id
        }
        guard !isPlanned else {
            return nil
        }
        var draft = MealPlanDraft(
            .recipe(MealPlanRecipeChoice(id: id, title: recipe.title, coverImageURL: recipe.imageURL, servings: recipe.servings)), on: day
        )
        draft.mealType = mealType
        return planAction(draft.mutation(clientMutationID: "intent-plan-recipe-\(stableToken(id))-\(stableToken(createdAt))", createdAt: createdAt), week)
    }

    /// Puts the ingredients of what is left of a week on the shopping list. Nil when there is nothing to add.
    public func shopForWeek(_ week: MealPlanWeek, createdAt: String) -> NativeIntentAction? {
        guard case .offer(let days, _) = week.shopping else {
            return nil
        }
        return planAction(.planShop(for: days, clientMutationID: "intent-plan-shop-\(stableToken(createdAt))", createdAt: createdAt), week)
    }

    private func planAction(_ mutation: NativeQueuedMutation, _ week: MealPlanWeek) -> NativeIntentAction {
        let route = AppRoute.plan(week: week.isThisWeek ? nil : week.days.from)
        return .nativeMutation(mutation, route: route, url: DeepLinkURLBuilder.url(for: route))
    }
}

extension NativeIntentDialog {
    /// "Today: Porridge for breakfast and Tomato Toast for dinner."
    public static func plannedMeals(on day: MealPlanDay, in week: MealPlanWeek, locale: Locale = .current) -> String {
        let when = MealPlanDates(today: week.today, locale: locale).when(day)
        let meals = week.schedule.filter { $0.day == day }.flatMap(\.meals).filter { !$0.isRefused }
            .map { "\($0.title) \($0.entry.mealType.purpose)" }
        guard !meals.isEmpty else {
            return week.isRead ? "Nothing is planned \(when)." : "Spoonjoy couldn't get your plan. Try again in a moment."
        }
        let said = "\(when.prefix(1).uppercased())\(when.dropFirst()): \(meals.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))."
        return week.isRead ? said : "\(said) There may be more: Spoonjoy couldn't get the whole plan."
    }

    public static func plannedRecipe(
        recipeTitle: String, on day: MealPlanDay, _ mealType: MealType, today: MealPlanDay, locale: Locale = .current
    ) -> String {
        "Planned \(recipeTitle) \(mealType.purpose) \(MealPlanDates(today: today, locale: locale).when(day))."
    }

    public static func alreadyPlannedRecipe(
        recipeTitle: String, on day: MealPlanDay, _ mealType: MealType, today: MealPlanDay, locale: Locale = .current
    ) -> String {
        "\(recipeTitle) is already planned \(mealType.purpose) \(MealPlanDates(today: today, locale: locale).when(day))."
    }

    /// What to say once a week's ingredients are on the list, naming the meals left out because their recipe is gone.
    public static func shoppedForWeek(_ week: MealPlanWeek) -> String {
        let gone = week.goneRecipes(in: MealPlanDays(from: max(week.today, week.days.from), to: week.days.to))
        let done = "Added the ingredients for \(week.spokenName)'s meals to your shopping list."
        return gone.isEmpty ? done : "\(done) \(MealPlanShopAnswer.leftOut(gone.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))), count: gone.count))"
    }

    /// What to say while they aren't on the list yet.
    public static func shoppingForWeekWaits(_ week: MealPlanWeek) -> String {
        "The ingredients for \(week.spokenName)'s meals will go on your shopping list the next time Spoonjoy syncs."
    }

    /// Why there was nothing to add.
    public static func nothingToShopFor(_ week: MealPlanWeek) -> String {
        let name = week.spokenName
        return switch week.shopping {
        case .queued: "The ingredients for \(name)'s meals are already waiting to go on your shopping list."
        case .done: "The ingredients for \(name)'s meals are already on your shopping list."
        case .nothing, .offer: week.isRead ? "There's nothing left to shop for in \(name)'s plan." : "Spoonjoy couldn't get \(name)'s plan. Try again in a moment."
        }
    }
}

extension MealPlanWeek {
    /// Siri shops for this week or the next, no other.
    fileprivate var spokenName: String {
        isThisWeek ? "this week" : "next week"
    }
}
