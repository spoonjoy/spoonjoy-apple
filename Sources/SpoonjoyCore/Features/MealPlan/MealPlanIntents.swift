import Foundation
import Synchronization

/// A week of the plan as Siri and Shortcuts know it.
public struct MealPlanIntentPlan: Sendable {
    /// The week with the changes still queued made to it. `isRead` says whether this device holds all of it.
    public let week: MealPlanWeek
    public let queuedMutations: [NativeQueuedMutation]
    /// Why the server's copy couldn't be read just now. Nil when it was.
    public let failure: MealPlanReadFailure?
    /// Whose plan it is.
    let accountID: String
    let environment: NativeCacheEnvironment

    init(
        week: MealPlanWeek, queuedMutations: [NativeQueuedMutation], failure: MealPlanReadFailure?,
        accountID: String, environment: NativeCacheEnvironment
    ) {
        self.accountID = accountID
        self.environment = environment
        self.week = week
        self.queuedMutations = queuedMutations
        self.failure = failure
    }
}

/// What asking Siri to change the plan comes to.
public enum MealPlanIntentStep: Equatable, Sendable {
    /// A new change, to queue and send.
    case queue(NativeQueuedMutation)
    /// The change was asked for before and still waits on this device, under these `clientMutationID`s: send it again.
    case send([String])
    /// The plan already has it.
    case nothing
}

/// The meal plan for Siri and Shortcuts, which answer without the app on screen.
public struct MealPlanIntentReader: Sendable {
    /// How long Siri waits for the server's copy before it answers from this device's.
    public static let patience: Duration = .seconds(3)

    private let store: any NativeSyncStore
    private let transport: any SpoonjoyAPITransport
    private let accountID: String
    private let environment: NativeCacheEnvironment
    private let isAccountCurrent: @Sendable () async -> Bool

    public init(
        store: any NativeSyncStore,
        transport: any SpoonjoyAPITransport,
        accountID: String,
        environment: NativeCacheEnvironment,
        isAccountCurrent: @escaping @Sendable () async -> Bool = { true }
    ) {
        self.store = store
        self.transport = transport
        self.accountID = accountID
        self.environment = environment
        self.isAccountCurrent = isAccountCurrent
    }

    /// The week `day` is in. It asks the server first; when that fails or takes too long, the answer is the copy on this
    /// device, and `failure` says why. Throws `MealPlanReadFailure.noPlanner` when the server has no plan to change.
    public func plan(
        of day: MealPlanDay,
        today: MealPlanDay,
        locale: Locale = .current,
        patience: Duration = Self.patience,
        configuration: @escaping @Sendable () async throws -> APIClientConfiguration
    ) async throws -> MealPlanIntentPlan {
        // Which day the cook's weeks start on may not be known yet, so these are the days of any week with `day` in it.
        let days = MealPlanDays(from: day.adding(days: -6), to: day.adding(days: 6))
        let answer: Result<Void, MealPlanReadFailure>? = await NativeIntentWriteSync.finishing(within: patience) {
            do {
                let requestConfiguration = try await configuration()
                guard requestConfiguration.accountID == accountID else {
                    throw TokenRefreshError.missingSession
                }
                try await MealPlanSync(
                    store: store, transport: transport, configuration: requestConfiguration, accountID: accountID, environment: environment
                ).refresh(today: today, showing: days)
                return .success(())
            } catch {
                return MealPlanReadFailure(error).map { .failure($0) }
            }
        }
        try Task.checkCancellation()
        guard await isAccountCurrent() else {
            throw TokenRefreshError.missingSession
        }
        let snapshot = try await heldSnapshot()
        let failure: MealPlanReadFailure? = switch answer {
        case .success: nil
        case .failure(.noPlanner): throw MealPlanReadFailure.noPlanner
        case .failure(let failure): failure
        case nil: .failed
        }
        return shown(in: snapshot, on: day, today: today, locale: locale, failure: failure)
    }

    /// Queues the change `decide` comes to for the week `day` is in. `decide` sees the plan as it is in the store step
    /// that queues the change, so of two shortcuts that read the same plan at once, the second finds the first one's
    /// change. A shortcut that was stopped, or whose cook signed out since `plan` was read, changes nothing.
    public func change(
        _ plan: MealPlanIntentPlan,
        on day: MealPlanDay,
        locale: Locale = .current,
        decide: @escaping @Sendable (MealPlanIntentPlan) throws -> MealPlanIntentStep
    ) async throws -> MealPlanIntentStep {
        guard plan.accountID == accountID, plan.environment == environment else {
            throw TokenRefreshError.missingSession
        }
        _ = try await heldSnapshot()
        guard await isAccountCurrent() else {
            throw TokenRefreshError.missingSession
        }
        let decided = Mutex(MealPlanIntentStep.nothing)
        try await store.updateQueue(accountID: accountID, environment: environment, ifStillServing: accountID) { snapshot in
            try Task.checkCancellation()
            let step = try decide(shown(in: snapshot, on: day, today: plan.week.today, locale: locale, failure: plan.failure))
            decided.withLock { $0 = step }
            guard case .queue(let mutation) = step else {
                return NativeQueueUpdate(queue: snapshot.queue)
            }
            return NativeQueueUpdate(queue: try snapshot.queue.appending(mutation))
        }
        return decided.withLock { $0 }
    }

    /// What this device holds, while it is still this cook's.
    private func heldSnapshot() async throws -> NativeSyncSnapshot {
        let snapshot = try await store.loadSnapshot()
        guard snapshot.accountID == accountID, snapshot.environment == environment else {
            throw NativeIntentActionError.authRequired
        }
        return snapshot
    }

    private func shown(
        in snapshot: NativeSyncSnapshot, on day: MealPlanDay, today: MealPlanDay, locale: Locale, failure: MealPlanReadFailure?
    ) -> MealPlanIntentPlan {
        let week = MealPlanWeek(
            showing: day, today: today, plan: MealPlanSync.shownPlan(in: snapshot),
            queuedMutations: snapshot.queue.mutations, recipes: [], locale: locale
        )
        return MealPlanIntentPlan(
            week: week, queuedMutations: snapshot.queue.mutations, failure: failure, accountID: accountID, environment: environment
        )
    }
}

extension NativeIntentActionResolver {
    /// Plans a recipe as it is written, once: not again when it is already planned for that meal.
    public func planRecipe(
        recipe: RecipeEntityDescriptor, on day: MealPlanDay, _ mealType: MealType, in plan: MealPlanIntentPlan, createdAt: String
    ) throws -> MealPlanIntentStep {
        let id = try recipeIDForMutation(recipe)
        let planned = plan.week.schedule.flatMap(\.meals).first { meal in
            !meal.isRefused && meal.entry.date == day && meal.entry.mealType == mealType && meal.entry.recipe?.id == id
        }
        if let planned {
            return sending(plan.queuedMutations.filter { $0.plannedEntryID == planned.id })
        }
        var draft = MealPlanDraft(
            .recipe(MealPlanRecipeChoice(id: id, title: recipe.title, coverImageURL: recipe.imageURL, servings: recipe.servings)), on: day
        )
        draft.mealType = mealType
        return .queue(draft.mutation(clientMutationID: "intent-plan-recipe-\(stableToken(id))-\(stableToken(createdAt))", createdAt: createdAt))
    }

    /// Puts the ingredients of what is left of a week on the shopping list. When the plan couldn't be read, this device's
    /// copy can't say there is nothing to add, so the server is asked anyway: it skips the meals it already added.
    public func shopForWeek(_ plan: MealPlanIntentPlan, createdAt: String) throws -> MealPlanIntentStep {
        switch plan.week.shopping {
        case .offer(let days, _):
            return shop(for: days, createdAt)
        case .queued:
            return waitingTrip(in: plan)
        case .done, .nothing:
            switch plan.failure {
            case nil:
                return .nothing
            case .signedOut:
                throw MealPlanReadFailure.signedOut
            case .offline, .noPlanner, .failed:
                let waiting = waitingTrip(in: plan)
                return waiting == .nothing ? shop(for: plan.week.daysLeft, createdAt) : waiting
            }
        }
    }

    private func shop(for days: MealPlanDays, _ createdAt: String) -> MealPlanIntentStep {
        .queue(.planShop(for: days, clientMutationID: "intent-plan-shop-\(stableToken(createdAt))", createdAt: createdAt))
    }

    private func waitingTrip(in plan: MealPlanIntentPlan) -> MealPlanIntentStep {
        sending(plan.queuedMutations.filter { shop in
            shop.plannedShoppingDays.map { $0.from <= plan.week.days.to && plan.week.days.from <= $0.to } == true
        })
    }

    private func sending(_ changes: [NativeQueuedMutation]) -> MealPlanIntentStep {
        let waiting = changes.filter { $0.refusal == nil }.map(\.clientMutationID)
        return waiting.isEmpty ? .nothing : .send(waiting)
    }
}

extension NativeIntentDialog {
    /// "Today: Porridge for breakfast and Tomato Toast for dinner." Throws when the day couldn't be read and no meal is
    /// known, so a shortcut never takes the reason for the plan. A copy that couldn't be checked with the server says so.
    public static func plannedMeals(on day: MealPlanDay, in plan: MealPlanIntentPlan, locale: Locale = .current) throws -> String {
        let week = plan.week
        let when = MealPlanDates(today: week.today, locale: locale).when(day)
        let meals = week.schedule.filter { $0.day == day }.flatMap(\.meals).filter { !$0.isRefused }
            .map { "\($0.title) \($0.entry.mealType.purpose)" }
        if meals.isEmpty {
            if let failure = plan.failure, !week.isRead {
                throw failure
            }
            return "Nothing is planned \(when).\(unchecked(plan))"
        }
        let said = "\(when.prefix(1).uppercased())\(when.dropFirst()): \(meals.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))."
        return week.isRead ? said + unchecked(plan) : "\(said) There may be more: Spoonjoy couldn't get the whole plan."
    }

    private static func unchecked(_ plan: MealPlanIntentPlan) -> String {
        plan.failure == nil ? "" : " Spoonjoy couldn't check for changes."
    }

    /// What came of planning a recipe. `wasWaiting` when an earlier request for it was still queued and was sent again.
    public static func plannedRecipe(
        recipeTitle: String, on day: MealPlanDay, _ mealType: MealType, in plan: MealPlanIntentPlan, wasWaiting: Bool,
        sync: NativeIntentSyncOutcome, locale: Locale = .current
    ) -> String {
        let when = "\(mealType.purpose) \(MealPlanDates(today: plan.week.today, locale: locale).when(day))"
        if wasWaiting {
            return confirmation("Planned \(recipeTitle) \(when).", sync: sync, waiting: "\(recipeTitle) is already planned \(when). It's waiting to be sent.")
        }
        let said = confirmation("Planned \(recipeTitle) \(when).", sync: sync)
        if plan.failure == nil {
            return said
        }
        if case .rejected = sync {
            return said
        }
        return "\(said) Spoonjoy couldn't check your plan first, so it may be there twice."
    }

    public static func alreadyPlannedRecipe(
        recipeTitle: String, on day: MealPlanDay, _ mealType: MealType, in plan: MealPlanIntentPlan, locale: Locale = .current
    ) -> String {
        "\(recipeTitle) is already planned \(mealType.purpose) \(MealPlanDates(today: plan.week.today, locale: locale).when(day)).\(unchecked(plan))"
    }

    /// What came of shopping for a week: how many meals the server added, how many had been added before, and which it
    /// left out because their recipe is gone. `wasWaiting` as in `plannedRecipe`.
    ///
    /// The server remembers that it added a meal even when the cook clears the list, so this never says a meal is on it.
    public static func shoppedForWeek(_ plan: MealPlanIntentPlan, wasWaiting: Bool, sync: NativeIntentSyncOutcome) -> String {
        let week = plan.week
        guard case .shopped(let answer) = sync else {
            let waiting = wasWaiting
                ? "The ingredients for \(week.spokenName)'s meals are still waiting to go on your shopping list."
                : plan.failure != nil
                ? "Spoonjoy couldn't check your plan. Anything still to add for \(week.spokenName) will go on your shopping list the next time it syncs."
                : "The ingredients for \(week.spokenName)'s meals will go on your shopping list the next time Spoonjoy syncs."
            return confirmation("Sent \(week.spokenName)'s meals to your shopping list.", sync: sync, waiting: waiting)
        }
        let days = week.daysLeft
        let addedBefore = week.schedule.filter { days.contains($0.day) }.flatMap(\.meals)
            .filter { $0.onList == .yes && $0.entry.recipe?.state == .available }.count
        var said = answer.added == 0
            ? "Nothing new went on your shopping list for \(week.spokenName)."
            : "Added the ingredients for \(answer.added) \(answer.added == 1 ? "meal" : "meals") \(week.spokenName) to your shopping list."
        if addedBefore > 0 {
            said += addedBefore == 1 ? " 1 meal was already added." : " \(addedBefore) meals were already added."
        }
        return answer.missing == 0 ? said : "\(said) \(answer.leftOut(gone: week.goneRecipes(in: days)))"
    }

    /// Why there was nothing to add.
    public static func nothingToShopFor(_ week: MealPlanWeek) -> String {
        week.shopping == .done
            ? "The ingredients for \(week.spokenName)'s meals were already added to your shopping list."
            : "There's nothing left to shop for in \(week.spokenName)'s plan."
    }
}

extension MealPlanWeek {
    /// The days still to shop for: Siri shops for this week or the next, and neither is over.
    fileprivate var daysLeft: MealPlanDays {
        MealPlanDays(from: max(today, days.from), to: days.to)
    }

    /// Siri shops for this week or the next, no other.
    fileprivate var spokenName: String {
        isThisWeek ? "this week" : "next week"
    }
}
