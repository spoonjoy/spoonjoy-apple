import Foundation

/// My Recipes and its filter together: what the Filter sheet lists, what the page says is filtered, and what it says when
/// nothing is left. `RecipesView` and Ouro Reins' recipes page read the same words from here.
public struct MyRecipesFiltering: Equatable, Sendable {
    public let organizers: KitchenOrganizers
    /// Every recipe of the cook's, before the filter and the search.
    public let recipes: [RecipeSummary]
    public var filter: OrganizerFilter
    /// The ingredients of the recipes this device holds, by recipe, since the page's search looks in them too.
    var ingredientNames: [String: [String]] = [:]

    private var recipeIDs: [String] { recipes.map(\.id) }

    public var sections: [OrganizerFilter.Section] { filter.sections(organizers, recipeIDs: recipeIDs) }

    /// "with soup, without spicy", or nil when nothing is filtered.
    public var summary: String? { filter.summary(organizers, recipeIDs: recipeIDs) }

    /// The ids the page lists before a search; it reloads when these change.
    public var filteredIDs: [String] { filter.applied(to: recipes, organizers: organizers).map(\.id) }

    /// "2 recipes with soup, without spicy".
    public func subtitle(countLabel: String?) -> String {
        [countLabel, summary].compactMap(\.self).joined(separator: " ")
    }

    /// The Filter sheet's button, which says what closing it shows. It counts what a typed search leaves too.
    public func showLabel(query: String) -> String {
        let search = RecipeCatalogListRequest(query: query, limit: recipes.count).query
        let shown = filter.applied(to: recipes, organizers: organizers)
            .filter { $0.matches(search, ingredients: ingredientNames[$0.id, default: []]) }
        return switch shown.count {
        case 0: "No recipes match"
        case 1: "Show 1 recipe"
        case let count: "Show \(count) recipes"
        }
    }

    /// What the page says when the filter leaves nothing. Nil when nothing is filtered, so the page says its own.
    public func emptyState(query: String) -> RecipeCatalogEmptyState? {
        guard summary != nil else {
            return nil
        }
        return RecipeCatalogEmptyState(
            title: RecipeCatalogEmptyState.noMatches.title,
            message: query.isEmpty ? "Try fewer filters." : "Try another search or fewer filters.",
            systemImage: "line.3.horizontal.decrease"
        )
    }

    /// The Filter sheet before any recipe is organized.
    public static let nothingOrganized = RecipeCatalogEmptyState(
        title: "Nothing to filter by yet",
        message: "Choose Organize in a recipe's More menu to give it tags, categories and tools.",
        systemImage: "line.3.horizontal.decrease"
    )
}

public extension NativeShellContentState {
    /// Nil when there is nothing to filter: no recipes, or the cook's organizers haven't been read.
    func myRecipesFiltering(_ filter: OrganizerFilter) -> MyRecipesFiltering? {
        let rows = myRecipesCatalog.rows
        guard let organizers, !rows.isEmpty else {
            return nil
        }
        return MyRecipesFiltering(
            organizers: organizers,
            recipes: rows,
            filter: filter,
            ingredientNames: Dictionary(uniqueKeysWithValues: recipes.map { ($0.id, $0.ingredientNames) })
        )
    }
}
