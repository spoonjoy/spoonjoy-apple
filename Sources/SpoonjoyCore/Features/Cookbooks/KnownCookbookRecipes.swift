import Foundation

extension [Cookbook] {
    /// These cookbooks, each with the recipes this device knows are in it. Account sync sends a cookbook with its
    /// `recipeCount` and none of its recipes, so they come from the cook's Saved, whose recipes name their cookbooks.
    /// Until Saved is known they come from the synced recipes, which name theirs too but can be out of date: filing a
    /// recipe sends only the cookbook again. `recipeCount` can be higher than what is known. It can be too low while a
    /// change waits to be sent again, so it doesn't decide what is listed, and a cookbook with a known recipe never
    /// counts none.
    func withKnownRecipes(from recipes: [Recipe], saved: SavedRecipes?) -> [Cookbook] {
        var known: [String: [RecipeSummary]] = [:]
        if let saved {
            for recipe in saved.recipes {
                for id in recipe.cookbookIDs {
                    known[id, default: []].append(recipe.summary)
                }
            }
        } else {
            for recipe in recipes {
                for cookbook in recipe.cookbooks {
                    known[cookbook.id, default: []].append(RecipeSummary(recipe: recipe))
                }
            }
        }
        return map { cookbook in
            let ownIDs = Set(cookbook.recipes.map(\.id))
            let others = known[cookbook.id, default: []].filter { !ownIDs.contains($0.id) }
            let recipes = others + cookbook.recipes
            return cookbook.holding(recipes, recipeCount: Swift.max(cookbook.recipeCount, recipes.isEmpty ? 0 : 1))
        }
    }
}

extension Cookbook {
    func holding(_ recipes: [RecipeSummary], recipeCount: Int) -> Cookbook {
        Cookbook(
            id: id, title: title, chef: chef, recipeCount: recipeCount, cover: cover, href: href, canonicalURL: canonicalURL,
            attribution: attribution, createdAt: createdAt, updatedAt: updatedAt, recipes: recipes
        )
    }
}

/// What a cookbook page's Contents says beside or instead of its recipes.
public enum CookbookContentsNote: Equatable, Sendable {
    case empty(canAddRecipes: Bool)
    /// The cookbook holds recipes, none of them on this device, and the live copy is on its way.
    case loading
    case notLoaded
    /// The page lists some of the cookbook's recipes; this many more aren't on this device.
    case moreNotLoaded(Int)

    public var title: String {
        switch self {
        case .empty: "No recipes yet"
        case .loading: "Loading recipes"
        case .notLoaded: "These recipes haven't loaded"
        case .moreNotLoaded(1): "1 more recipe hasn't loaded"
        case .moreNotLoaded(let count): "\(count) more recipes haven't loaded"
        }
    }

    public var message: String {
        switch self {
        case .empty(canAddRecipes: true): "Add the first recipe from your kitchen."
        case .empty(canAddRecipes: false): "This cookbook is empty."
        case .loading: "Opening the cookbook."
        case .notLoaded, .moreNotLoaded: "Open this cookbook again to try once more."
        }
    }
}
