import Foundation

public extension Recipe {
    func replacingRecentSpoons(_ recentSpoons: [RecipeDetailRecentSpoon]) -> Recipe {
        Recipe(
            id: id,
            title: title,
            description: description,
            servings: servings,
            chef: chef,
            coverImageURL: coverImageURL,
            coverProvenanceLabel: coverProvenanceLabel,
            coverSourceType: coverSourceType,
            coverVariant: coverVariant,
            href: href,
            canonicalURL: canonicalURL,
            attribution: attribution,
            createdAt: createdAt,
            updatedAt: updatedAt,
            steps: steps,
            cookbooks: cookbooks,
            recentSpoons: recentSpoons
        )
    }

    /// This recipe with the cooks a page already loaded for it. The server's account sync sends recipes without their
    /// cooks, so a saved copy would otherwise empty the list. The copy's own version of a cook wins, since it holds
    /// changes still waiting to be sent.
    func keepingCooks(_ loaded: [RecipeDetailRecentSpoon]) -> Recipe {
        let known = Set(recentSpoons.map(\.id))
        let missing = loaded.filter { $0.recipeID == id && !known.contains($0.id) }
        guard !missing.isEmpty else {
            return self
        }
        return replacingRecentSpoons((recentSpoons + missing).sorted {
            let lhs = $0.cookedAt ?? $0.createdAt
            let rhs = $1.cookedAt ?? $1.createdAt
            return lhs == rhs ? $0.id > $1.id : lhs > rhs
        })
    }
}

public extension RecipeDetailScreenViewModel {
    /// This page with the cooks it already loaded. See `Recipe.keepingCooks`.
    func keepingCooks(_ loaded: [RecipeDetailRecentSpoon]) -> RecipeDetailScreenViewModel {
        var page = self
        page.recipe = recipe.keepingCooks(loaded)
        page.spoonSummary = RecipeDetailSpoonSummary(recipe: page.recipe)
        return page
    }
}
