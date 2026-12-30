import Foundation

// What the recipe page and cook mode show of a recipe: the web's Print and layout choices.
//
// A port of spoonjoy-v2 commit 6bb72807: the choices, their defaults and the mise en place list are
// `app/domains/cooking/model/recipe-page.ts`; what each combination shows is `app/components/cook/cook-layout.ts` and
// `RecipeCookView.tsx`. `RecipeLayoutTests` holds this file to what the web's code writes, recorded by
// `scripts/record-v2-recipe-layout.mts`: change both together.

/// One of the four choices, under the web's name for it.
public enum RecipeLayoutChoice: String, CaseIterable, Identifiable, Sendable {
    /// Everything to get out, scaled and combined, above the steps.
    case miseEnPlace
    /// Each step lists its own amounts.
    case stepAmounts
    /// The next-time notes from your own cooks of this recipe.
    case notes
    /// Larger type, to read from across the counter.
    case largeText

    public var id: String { rawValue }

    /// How the choice reads where a person makes it.
    public var label: String {
        switch self {
        case .miseEnPlace: "Mise en place at the top"
        case .stepAmounts: "Amounts in each step"
        case .notes: "Your next-time notes"
        case .largeText: "Larger text"
        }
    }
}

/// The four choices together. They are the cook's, for every recipe.
public struct RecipeLayout: Codable, Equatable, Sendable {
    public var miseEnPlace: Bool
    public var stepAmounts: Bool
    public var notes: Bool
    public var largeText: Bool

    public init(miseEnPlace: Bool, stepAmounts: Bool, notes: Bool, largeText: Bool) {
        self.miseEnPlace = miseEnPlace
        self.stepAmounts = stepAmounts
        self.notes = notes
        self.largeText = largeText
    }

    /// What a cook who has chosen nothing gets.
    public static let standard = RecipeLayout(miseEnPlace: true, stepAmounts: true, notes: true, largeText: false)

    /// What Show ingredients turns on: both places that list them. The other choices stay.
    public var showingIngredients: RecipeLayout {
        RecipeLayout(miseEnPlace: true, stepAmounts: true, notes: notes, largeText: largeText)
    }

    public subscript(choice: RecipeLayoutChoice) -> Bool {
        get { self[keyPath: Self.keyPath(choice)] }
        set { self[keyPath: Self.keyPath(choice)] = newValue }
    }

    private static func keyPath(_ choice: RecipeLayoutChoice) -> WritableKeyPath<RecipeLayout, Bool> {
        switch choice {
        case .miseEnPlace: \.miseEnPlace
        case .stepAmounts: \.stepAmounts
        case .notes: \.notes
        case .largeText: \.largeText
        }
    }
}

/// What a layout shows of one recipe, on its page or, through `onCookStep(_:)`, on a step of cook mode.
public struct RecipeLayoutParts: Equatable, Sendable {
    /// What the page and cook mode say, beside Show ingredients, while `ingredientsHidden`.
    public static let ingredientsHiddenMessage = "Ingredients are hidden in this layout."
    /// The most next-time notes shown.
    private static let maxNotes = 3

    /// Neither place that lists the ingredients is on, and the recipe has some: say so, and offer to show them.
    public let ingredientsHidden: Bool
    /// The lines of the mise en place list; empty when there is no list to show.
    public private(set) var miseEnPlace: [String]
    /// Each step lists what it uses, to check off. Off, nothing on the screen counts checks or offers to clear them.
    public let stepAmounts: Bool
    /// The reader's newest next-time notes; empty when there are none to show.
    public private(set) var nextTimeNotes: [String]
    public let largeText: Bool

    /// The recipe page's parts. `nextTimeNotes` are the reader's own, newest first (`nextTimeNotes(from:)`).
    public init(
        recipe: Recipe,
        layout: RecipeLayout,
        nextTimeNotes: [String],
        scaleFactor: Double = 1,
        unitSystem: UnitSystem = .original
    ) {
        let ingredients = recipe.steps.flatMap(\.ingredients)
        ingredientsHidden = !layout.miseEnPlace && !layout.stepAmounts && !ingredients.isEmpty
        miseEnPlace = layout.miseEnPlace
            ? MiseEnPlace.lines(ingredients.map(MiseEnPlace.Ingredient.init), scaleFactor: scaleFactor, unitSystem: unitSystem)
            : []
        stepAmounts = layout.stepAmounts
        self.nextTimeNotes = layout.notes ? Array(nextTimeNotes.prefix(Self.maxNotes)) : []
        largeText = layout.largeText
    }

    /// Cook mode's parts on the step at `index`. The first step is where a cook gets things out and reads their notes.
    /// With no amounts in the steps, mise en place is the only place they show, so it stays on every step.
    public func onCookStep(_ index: Int) -> RecipeLayoutParts {
        guard index > 0 else {
            return self
        }
        var parts = self
        parts.nextTimeNotes = []
        if stepAmounts {
            parts.miseEnPlace = []
        }
        return parts
    }

    /// The reader's own next-time notes, newest cook first, from the cook log's rows (`SpoonCookLogViewModel.rows`).
    public static func nextTimeNotes(from cooks: [SpoonCookLogRow]) -> [String] {
        cooks
            .filter(\.isOwnedByCurrentChef)
            .sorted {
                let lhs = $0.spoon.cookedAt ?? $0.spoon.createdAt
                let rhs = $1.spoon.cookedAt ?? $1.spoon.createdAt
                return lhs == rhs ? $0.id > $1.id : lhs > rhs
            }
            .compactMap(\.nextTime)
    }
}

/// Everything a recipe uses, once each. Web's `miseEnPlaceLines`.
enum MiseEnPlace {
    struct Ingredient {
        /// Nil for an amount without a number, which the web's list takes and the API's recipes never have.
        let quantity: Double?
        let unit: String?
        let name: String

        var judged: String? { RecipeQuantityFormatter.judgedAmount(unit: unit, name: name) }
        var amount: UnitAmount { UnitAmount(quantity: quantity, unit: unit) }
    }

    /// The same food in units that add up is one line (100 ml and 1 cup of milk), in the first amount's unit, and
    /// amounts that can't be added stay apart. In the order the recipe first uses each.
    static func lines(_ ingredients: [Ingredient], scaleFactor: Double, unitSystem: UnitSystem) -> [String] {
        // By the name's bytes: Swift calls "crème" typed two ways equal, and JavaScript, so the web, doesn't.
        var places: [[UInt8]: Int] = [:]
        var foods: [[[Ingredient]]] = []
        for ingredient in ingredients {
            let food = Array(ingredient.name.trimmingCharacters(in: UnitConversion.javaScriptWhitespace).lowercased().utf8)
            guard let place = places[food] else {
                places[food] = foods.count
                foods.append([[ingredient]])
                continue
            }
            if let index = foods[place].firstIndex(where: { addsUp($0, ingredient) }) {
                foods[place][index].append(ingredient)
            } else {
                foods[place].append([ingredient])
            }
        }
        return foods.joined().map { group in
            let first = group[0]
            // One amount goes as it is, since adding goes by way of millilitres and grams and can leave 1.125 a
            // hair under. An amount the cook judges is only words, so the first says it for all.
            var total = first.amount
            if group.count > 1, first.judged == nil, let sum = UnitConversion.combine(group.map(\.amount)) {
                total = sum
            }
            let amount = UnitConversion.amountText(in: unitSystem, quantity: total.quantity.map { $0 * scaleFactor }, unit: first.unit)
            return RecipeQuantityFormatter.ingredientLine(amount: amount, unit: first.unit, name: first.name)
        }
    }

    /// Two of one food that make one line: amounts that add up, or the same amount a cook judges ("to taste").
    private static func addsUp(_ group: [Ingredient], _ ingredient: Ingredient) -> Bool {
        if let judged = ingredient.judged {
            return group[0].judged?.lowercased() == judged.lowercased()
        }
        return UnitConversion.combine((group + [ingredient]).map(\.amount)) != nil
    }
}

private extension MiseEnPlace.Ingredient {
    init(_ ingredient: RecipeIngredient) {
        self.init(quantity: ingredient.quantity, unit: ingredient.unit, name: ingredient.name)
    }
}
