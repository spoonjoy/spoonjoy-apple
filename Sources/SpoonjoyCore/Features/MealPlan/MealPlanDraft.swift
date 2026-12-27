import Foundation

/// A recipe the cook can plan: one of their own, or one they saved in a cookbook.
public struct MealPlanRecipeChoice: Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let coverImageURL: URL?
    /// The servings as the recipe states them.
    public let servings: String?

    public init(id: String, title: String, coverImageURL: URL?, servings: String?) {
        self.id = id
        self.title = title
        self.coverImageURL = coverImageURL
        self.servings = servings
    }

    public init(_ recipe: Recipe) {
        self.init(id: recipe.id, title: recipe.title, coverImageURL: recipe.displayCoverImageURL, servings: recipe.servings)
    }

    /// Those whose title holds what the cook typed, by title.
    public static func matching(_ query: String, in choices: [MealPlanRecipeChoice]) -> [MealPlanRecipeChoice] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return choices
            .filter { query.isEmpty || $0.title.localizedStandardContains(query) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

extension NativeShellContentState {
    /// The cook's own recipes and the ones they saved, all of which can be planned without a connection.
    public var recipesToPlan: [MealPlanRecipeChoice] {
        var seen = Set<String>()
        return (myRecipesCatalog.rows + savedRecipesCatalog.rows)
            .filter { seen.insert($0.id).inserted }
            .map { MealPlanRecipeChoice(id: $0.id, title: $0.title, coverImageURL: $0.displayCoverImageURL, servings: $0.servings) }
    }

    /// The Plan page's week.
    public func mealPlanWeek(showing week: MealPlanDay?, today: MealPlanDay, locale: Locale = .current) -> MealPlanWeek {
        MealPlanWeek(
            showing: week,
            today: today,
            plan: mealPlan,
            queuedMutations: queuedMutations,
            recipes: recipesToPlan + recipes.map { MealPlanRecipeChoice($0) },
            locale: locale
        )
    }
}

/// A meal being planned: a recipe at a scale or a note, with its day and meal.
public struct MealPlanDraft: Hashable, Sendable {
    public enum Contents: Hashable, Sendable {
        case recipe(MealPlanRecipeChoice)
        case note
    }

    /// The longest title and text the server takes, counted as it counts them.
    public static let longestTitle = 200
    public static let longestNote = 2_000

    public let contents: Contents
    public var day: MealPlanDay
    public var mealType = MealType.dinner
    public var scaleFactor = 1.0
    public var title = ""
    public var note = ""

    /// `scaleFactor` is the scale a recipe was opened at when it is planned from its own page.
    public init(_ contents: Contents, on day: MealPlanDay, scaleFactor: Double = 1) {
        self.contents = contents
        self.day = day
        self.scaleFactor = RecipeServes.normalizedScale(scaleFactor)
    }

    /// Why it can't be planned yet, said only once there is something to say.
    public var problem: String? {
        guard contents == .note else {
            return nil
        }
        if Self.length(title) > Self.longestTitle {
            return "The title can be \(Self.longestTitle) characters at most."
        }
        return Self.length(note) > Self.longestNote ? "The note can be 2,000 characters at most." : nil
    }

    public var canPlan: Bool {
        problem == nil && (contents != .note || Self.length(title) > 0)
    }

    public func mutation(clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        switch contents {
        case .recipe(let recipe):
            .planAddEntry(
                cooking: MealPlanRecipe(id: recipe.id, title: recipe.title, coverImageURL: recipe.coverImageURL),
                id: recipe.id,
                scaleFactor: scaleFactor,
                on: day,
                mealType,
                clientMutationID: clientMutationID,
                createdAt: createdAt
            )
        case .note:
            .planAddEntry(noting: title, note: note, on: day, mealType, clientMutationID: clientMutationID, createdAt: createdAt)
        }
    }

    private static func length(_ text: String) -> Int {
        text.trimmingCharacters(in: UnitConversion.javaScriptWhitespace).utf16.count
    }
}

/// How many meals the server put on the shopping list, and how many it couldn't because their recipe is gone.
public struct MealPlanShopAnswer: Equatable, Sendable {
    public let added: Int
    public let missing: Int

    public init(added: Int, missing: Int) {
        self.added = added
        self.missing = missing
    }

    /// Nil when the server's answer doesn't count them.
    init?(_ data: JSONValue) {
        guard case .object(let fields) = data, case .number(let added)? = fields["added"], case .number(let missing)? = fields["missing"] else {
            return nil
        }
        self.init(added: Int(added), missing: Int(missing))
    }

    /// "Added 3 meals. Lasagne isn't on it: its recipe is gone." `gone` names the recipes this device knows are gone,
    /// used only when it accounts for every one the server left out.
    public func message(gone: [String]) -> String {
        let done = added == 0 ? "Nothing new to add" : "Added \(added) \(added == 1 ? "meal" : "meals")"
        guard missing > 0 else {
            return "\(done)."
        }
        let names = gone.count == missing ? gone.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) : "\(missing) \(missing == 1 ? "meal" : "meals")"
        return "\(done). \(Self.leftOut(names, count: missing))"
    }

    /// "Lasagne isn't on it: its recipe is gone."
    static func leftOut(_ names: String, count: Int) -> String {
        count == 1 ? "\(names) isn't on it: its recipe is gone." : "\(names) aren't on it: their recipes are gone."
    }
}

/// One tap on the shopping button, kept with the week it was for: the cook can turn to another week while it is sent.
public struct MealPlanShopTrip: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case sent(String)
        case failed(String)
    }

    public let id: String
    public let week: MealPlanDays
    private let label: String
    /// Nil while it is being sent.
    public var outcome: Outcome?

    /// `label` is what the button said when it was tapped.
    public init(id: String, week: MealPlanDays, label: String) {
        self.id = id
        self.week = week
        self.label = label
    }

    /// What the button keeps saying on `week` while this is being sent.
    public func adding(on week: MealPlanDays) -> String? {
        week == self.week && outcome == nil ? label : nil
    }

    /// What it came to, for `week` alone.
    public func outcome(on week: MealPlanDays) -> Outcome? {
        week == self.week ? outcome : nil
    }
}

/// The servings a recipe opened from the plan was planned at, until its page has used them or the cook has said no.
public struct PlannedServings: Equatable, Sendable {
    public let recipeID: String
    public let scaleFactor: Double

    public init(recipeID: String, scaleFactor: Double) {
        self.recipeID = recipeID
        self.scaleFactor = scaleFactor
    }

    /// What the recipe page does with them as it opens. A cook already under way keeps its own amounts, or its checks
    /// would be for other ones; the page then offers these instead.
    public enum Use: Equatable, Sendable {
        case apply
        case offer
        case nothing
    }

    public func use(in cook: CookModeProgress) -> Use {
        if cook.scaleFactor == RecipeServes.normalizedScale(scaleFactor) {
            return .nothing
        }
        return cook.hasStarted && !cook.isFinished ? .offer : .apply
    }
}

/// What the app says after a change to the plan.
public enum MealPlanNotice {
    public static func planned(_ title: String, on day: MealPlanDay, _ mealType: MealType, today: MealPlanDay, locale: Locale = .current) -> String {
        "\(title) planned \(mealType.purpose) \(MealPlanDates(today: today, locale: locale).when(day))"
    }

    public static func moved(_ title: String, to day: MealPlanDay, _ mealType: MealType, today: MealPlanDay, locale: Locale = .current) -> String {
        "\(title) moved to \(mealType.rawValue) \(MealPlanDates(today: today, locale: locale).when(day))"
    }

    public static func removed(_ title: String) -> String {
        "\(title) removed from your plan"
    }
}

extension MealType {
    /// "Dinner".
    public var name: String {
        rawValue.capitalized
    }

    /// "for dinner", "as a side".
    var purpose: String {
        switch self {
        case .breakfast, .lunch, .dinner, .dessert: "for \(rawValue)"
        case .side, .snack, .drink: "as a \(rawValue)"
        }
    }
}
