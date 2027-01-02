import Foundation

/// A recipe that items on the shopping list came from, shown beside the list on a wide screen.
public struct ShoppingRecipeSource: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let coverImageURL: URL?
    /// Every list item that matches one of the recipe's ingredients, in list order.
    public let matchedItemIDs: [String]
    /// The matched items still to buy.
    public let remainingItemIDs: [String]
    /// The number of distinct ingredients the recipe calls for.
    public let ingredientCount: Int
    /// How many of those ingredients are on the list, however many items each one has there.
    public let matchedIngredientCount: Int

    /// Every ingredient the recipe calls for is on the list and in the basket. Amounts aren't compared.
    public var isEverythingInBasket: Bool {
        remainingItemIDs.isEmpty && matchedIngredientCount == ingredientCount
    }

    public var summary: String {
        let inBasket = matchedItemIDs.count - remainingItemIDs.count
        if remainingItemIDs.isEmpty {
            return "All in the basket"
        }
        if inBasket == 0 {
            return "\(remainingItemIDs.count) to buy"
        }
        return "\(remainingItemIDs.count) to buy · \(inBasket) in the basket"
    }
}

/// Works out which recipes the shopping list's items came from.
///
/// Shopping items do not record the recipe that added them, but an item added from a recipe carries the
/// ingredient's name. Matching names after light normalization (case, accents, punctuation, spacing and simple
/// plurals) finds those recipes without guessing: an item matches only an ingredient with the same name.
public enum ShoppingRecipeSources {
    /// The narrowest container that shows the recipes beside the list.
    static let minimumTwoPaneWidth: Double = 740

    /// The list and its recipes side by side, or the list alone. A fold is always where the two part, so it never runs
    /// through the list's amounts; with no fold the list takes the wider side.
    public static func layout(width: Double, height: Double, division: SpreadDivision?) -> BookSpreadLayout {
        if division != nil {
            return .resolve(width: width, height: height, isRegularWidth: true, division: division)
        }
        guard width >= minimumTwoPaneWidth else {
            return .singlePage
        }
        let pane = min(360, width * 0.4)
        return .spread(
            leading: SpreadColumn(minX: 0, width: width - pane),
            gutter: SpreadColumn(minX: width - pane, width: 0),
            trailing: SpreadColumn(minX: width - pane, width: pane),
            source: .screenMiddle
        )
    }

    /// The recipes Add from recipe offers: those whose title holds what the cook typed, by title.
    public static func matching(_ query: String, in recipes: [Recipe]) -> [Recipe] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return recipes
            .filter { query.isEmpty || $0.title.localizedStandardContains(query) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    public static func sources(for items: [ShoppingListItem], recipes: [Recipe]) -> [ShoppingRecipeSource] {
        let listItems = items
            .filter { $0.deletedAt == nil }
            .sorted { ($0.sortIndex, $0.id) < ($1.sortIndex, $1.id) }
        let sources = recipes.compactMap { recipe -> ShoppingRecipeSource? in
            let ingredientNames = Set(recipe.steps.flatMap(\.ingredients).map { normalizedName($0.name) })
            let matched = listItems.filter { ingredientNames.contains(normalizedName($0.name)) }
            guard !matched.isEmpty else {
                return nil
            }
            return ShoppingRecipeSource(
                id: recipe.id,
                title: recipe.title,
                coverImageURL: recipe.displayCoverImageURL,
                matchedItemIDs: matched.map(\.id),
                remainingItemIDs: matched.filter { !$0.isEffectivelyChecked }.map(\.id),
                ingredientCount: ingredientNames.count,
                matchedIngredientCount: Set(matched.map { normalizedName($0.name) }).count
            )
        }
        return sources.sorted { left, right in
            if left.matchedItemIDs.count != right.matchedItemIDs.count {
                return left.matchedItemIDs.count > right.matchedItemIDs.count
            }
            return left.title.localizedStandardCompare(right.title) == .orderedAscending
        }
    }

    /// The titles of the recipes an item came from.
    public static func recipeTitles(forItemID itemID: String, in sources: [ShoppingRecipeSource]) -> [String] {
        sources.filter { $0.matchedItemIDs.contains(itemID) }.map(\.title)
    }

    public static func normalizedName(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let words = folded
            .map { $0.isLetter || $0.isNumber ? $0 : " " }
            .split(separator: " ")
            .map { singular(String($0)) }
        return words.joined(separator: " ")
    }

    private static func singular(_ word: String) -> String {
        if word.hasSuffix("ies"), word.count > 4 {
            return String(word.dropLast(3)) + "y"
        }
        if word.hasSuffix("oes"), word.count > 4 {
            return String(word.dropLast(2))
        }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), word.count > 3 {
            return String(word.dropLast())
        }
        return word
    }
}
