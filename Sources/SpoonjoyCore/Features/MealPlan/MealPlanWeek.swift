import Foundation

/// One week of the Plan page, worked out from this device's copy of the plan and the changes still queued. The app and
/// Ouro Reins both draw this.
public struct MealPlanWeek: Equatable, Sendable {
    public struct Day: Equatable, Identifiable, Sendable {
        public let day: MealPlanDay
        /// "Tuesday, Mar 3".
        public let heading: String
        /// "Tuesday".
        public let name: String
        public let isToday: Bool
        public let meals: [Meal]

        public var id: String { day.text }
    }

    public struct Meal: Equatable, Identifiable, Sendable {
        public enum OnList: Equatable, Sendable {
            case no
            /// Shopping for it is queued: its ingredients go on the list once the server has the change.
            case queued
            case yes
        }

        public let entry: MealPlanEntry
        public let title: String
        /// "Serves 8", as the recipe page writes it. Nil for a note, and for a recipe that doesn't say how many it serves
        /// planned as it is written.
        public let amount: String?
        public let onList: OnList
        /// What is wrong with it, in a sentence: the server turned it down, or its recipe is gone.
        public let problem: String?
        /// The server refused to plan it, so there is nothing to move.
        public let isRefused: Bool
        /// "More for Lasagne, Tuesday dinner".
        public let menuLabel: String

        public var id: String { entry.id }

        /// The recipe a tap opens. Nil for a note and for a recipe nobody can open any more.
        public var openRecipeID: String? {
            entry.recipe?.state == .available ? entry.recipe?.id : nil
        }

        /// What to ask before removing it. Nil when it can go at once.
        public var removalQuestion: String? {
            onList == .no ? nil : "What it added to your shopping list stays there."
        }
    }

    /// What the page offers for the week's ingredients.
    public enum Shopping: Equatable, Sendable {
        /// Nothing left this week to shop for.
        case nothing
        case offer(MealPlanDays, meals: Int)
        case queued
        case done

        /// "Add 3 meals to your shopping list".
        public var label: String? {
            switch self {
            case .nothing: nil
            case .offer(_, let meals): "Add \(meals) \(meals == 1 ? "meal" : "meals") to your shopping list"
            // True while it is being sent as well as with no connection: the app's offline line says which.
            case .queued: "These meals are waiting to go on your list"
            // Not that they are on it: the cook may have cleared the list since.
            case .done: "These meals were added to your list"
            }
        }

        /// What the shopping button says, or nil when it has gone. `adding` is what it said when the cook tapped it, while
        /// that is still being sent: the button stays until it is over.
        public func buttonLabel(adding: String?) -> String? {
            if let adding {
                return adding
            }
            guard case .offer = self else {
                return nil
            }
            return label
        }
    }

    /// A move, removal or shopping the server turned down. The plan shows as it was; this says why.
    public struct Refusal: Equatable, Identifiable, Sendable {
        public let clientMutationID: String
        public let message: String

        public var id: String { clientMutationID }
    }

    public let days: MealPlanDays
    public let today: MealPlanDay
    /// "Mar 2 – 8": both ends, so a cook knows whether the day they want is in it.
    public let title: String
    /// Whether this device has read the whole week. Until then a day may hold more meals than it shows.
    public let isRead: Bool
    public let schedule: [Day]
    public let shopping: Shopping
    public let refusals: [Refusal]

    /// `week` is any day of the week to show; nil is this week.
    public init(
        showing week: MealPlanDay?,
        today: MealPlanDay,
        plan: MealPlan?,
        queuedMutations: [NativeQueuedMutation],
        recipes: [MealPlanRecipeChoice],
        locale: Locale = .current
    ) {
        let plan = plan ?? .unread
        let days = (week ?? today).week(startingOn: plan.firstDayOfWeek)
        let dates = MealPlanDates(today: today, locale: locale)
        let refusedAdds = queuedMutations.reduce(into: [String: String]()) { refused, mutation in
            if mutation.queueableKind == .planAddEntry, let refusal = mutation.refusal, let id = mutation.plannedEntryID {
                refused[id] = refusal
            }
        }
        let servings = Dictionary(recipes.map { ($0.id, $0.servings) }, uniquingKeysWith: { first, _ in first })
        let queuedForList = Self.queuedForList(plan: plan, queuedMutations: queuedMutations)
        let schedule = days.days.map { day in
            Day(
                day: day,
                heading: dates.heading(day),
                name: dates.weekday(day),
                isToday: day == today,
                meals: plan.entries(on: day).map { entry in
                    let title = entry.recipe?.title ?? entry.title
                    let refusal = refusedAdds[entry.id]
                    return Meal(
                        entry: entry,
                        title: title,
                        amount: Self.amount(of: entry, servings: servings),
                        onList: entry.onShoppingList ? .yes : queuedForList.contains(entry.id) ? .queued : .no,
                        problem: refusal.map { "Couldn't plan this: \($0)" } ?? entry.recipe?.state.problem,
                        isRefused: refusal != nil,
                        menuLabel: "More for \(title), \(dates.weekday(day)) \(entry.mealType.rawValue)"
                    )
                }
            )
        }
        self.days = days
        self.today = today
        title = dates.range(days)
        isRead = plan.isLoaded(days)
        self.schedule = schedule
        shopping = Self.shopping(for: days, today: today, schedule: schedule)
        refusals = queuedMutations.compactMap { mutation in
            guard mutation.mutatesMealPlan, mutation.queueableKind != .planAddEntry, let message = mutation.refusal else {
                return nil
            }
            return Refusal(clientMutationID: mutation.clientMutationID, message: message)
        }
    }

    public var isThisWeek: Bool {
        days.contains(today)
    }

    public var previousWeek: AppRoute {
        route(toWeekStarting: days.from.adding(days: -7))
    }

    public var nextWeek: AppRoute {
        route(toWeekStarting: days.from.adding(days: 7))
    }

    /// The days of this week that are over, which a narrow page folds away so it opens on today.
    public var daysGoneBy: [Day] {
        isThisWeek ? schedule.filter { $0.day < today } : []
    }

    public var daysToCome: [Day] {
        isThisWeek ? schedule.filter { $0.day >= today } : schedule
    }

    /// The day a meal planned from this page starts out on: today, or the week's first day when today isn't in it.
    public var firstOpenDay: MealPlanDay {
        isThisWeek ? today : days.from
    }

    /// The recipes among `days` that can't go on a list because nobody can open them any more.
    public func goneRecipes(in days: MealPlanDays) -> [String] {
        schedule.filter { days.contains($0.day) }.flatMap(\.meals).filter { meal in
            meal.entry.recipe.map { $0.state != .available } ?? false
        }.map(\.title)
    }

    /// This week has a link of its own, so a page left open is still this week tomorrow.
    private func route(toWeekStarting start: MealPlanDay) -> AppRoute {
        let isThisWeek = MealPlanDays(from: start, to: start.adding(days: 6)).contains(today)
        return .plan(week: isThisWeek ? nil : start)
    }

    private static func amount(of entry: MealPlanEntry, servings: [String: String?]) -> String? {
        guard let recipe = entry.recipe else {
            return nil
        }
        let serves = RecipeServes(servings: recipe.id.flatMap { servings[$0] } ?? nil)
        return serves.statedServings == nil && entry.scaleFactor == 1 ? nil : serves.label(scale: entry.scaleFactor)
    }

    /// The meals a queued trip to the shopping list will take: those planned for its days before it was queued. One
    /// planned or moved since is not in it.
    private static func queuedForList(plan: MealPlan, queuedMutations: [NativeQueuedMutation]) -> Set<String> {
        var covered = Set<String>()
        for mutation in queuedMutations where mutation.refusal == nil {
            if let days = mutation.plannedShoppingDays {
                covered.formUnion(plan.entriesToShopFor(in: days).map(\.id))
            } else if let id = mutation.plannedEntryID, mutation.queueableKind != .planRemoveEntry {
                covered.remove(id)
            }
        }
        return covered
    }

    private static func shopping(for week: MealPlanDays, today: MealPlanDay, schedule: [Day]) -> Shopping {
        guard let days = MealPlan.shoppingDays(of: week, today: today) else {
            return .nothing
        }
        let meals = schedule.filter { days.contains($0.day) }.flatMap(\.meals).filter { !$0.isRefused }
        let toAdd = meals.filter { $0.onList == .no && $0.entry.canGoOnShoppingList }
        if !toAdd.isEmpty {
            return .offer(days, meals: toAdd.count)
        }
        if meals.contains(where: { $0.onList == .queued }) {
            return .queued
        }
        return meals.contains { $0.onList == .yes && $0.entry.recipe?.state == .available } ? .done : .nothing
    }
}

extension MealPlanRecipe.State {
    /// Why the recipe can't be opened.
    var problem: String? {
        switch self {
        case .available: nil
        case .deleted: "This recipe was deleted"
        case .unavailable: "Its cook no longer shares it"
        }
    }
}

/// Days as the plan's screens and Siri write them.
struct MealPlanDates {
    let today: MealPlanDay
    let locale: Locale

    /// "Tuesday, Mar 3".
    func heading(_ day: MealPlanDay) -> String {
        write(day, style.weekday(.wide).month(.abbreviated).day())
    }

    func weekday(_ day: MealPlanDay) -> String {
        write(day, style.weekday(.wide))
    }

    func range(_ days: MealPlanDays) -> String {
        let format = Date.IntervalFormatStyle(locale: locale, timeZone: .gmt).month(.abbreviated).day()
        return format.format(days.from.noon(in: .gmt)..<days.to.noon(in: .gmt))
    }

    /// "today", "tomorrow", "on Thursday" within a week, "on Thursday, Mar 12" further off.
    func when(_ day: MealPlanDay) -> String {
        switch day.number - today.number {
        case 0: "today"
        case 1: "tomorrow"
        case 2...6: "on \(weekday(day))"
        default: "on \(heading(day))"
        }
    }

    private var style: Date.FormatStyle {
        Date.FormatStyle(locale: locale, timeZone: .gmt)
    }

    private func write(_ day: MealPlanDay, _ style: Date.FormatStyle) -> String {
        day.noon(in: .gmt).formatted(style)
    }
}

extension MealPlanDay {
    /// Midday on this day where the cook is, for a date picker.
    public func noon(in timeZone: TimeZone) -> Date {
        let noon = Date(timeIntervalSince1970: Double(number) * 86_400 + 43_200)
        return noon.addingTimeInterval(-Double(timeZone.secondsFromGMT(for: noon)))
    }
}
