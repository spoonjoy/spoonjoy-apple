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
            recentSpoons: recentSpoons,
            visibility: visibility
        )
    }

    /// This recipe with the cooks a page already loaded for it. The server's account sync sends recipes without their
    /// cooks, so a saved copy would otherwise empty the list. The loaded version of a cook wins, since a saved copy can
    /// hold an older one, unless the saved copy says it was deleted since. Changes still waiting to be sent are made by
    /// `SpoonCookLogViewModel.rows`.
    func keepingCooks(_ loaded: [RecipeDetailRecentSpoon]) -> Recipe {
        let deleted = Set(recentSpoons.filter { $0.deletedAt != nil }.map(\.id))
        let ours = loaded.filter { $0.recipeID == id && !deleted.contains($0.id) }
        guard !ours.isEmpty else {
            return self
        }
        let known = Set(ours.map(\.id))
        return replacingRecentSpoons((ours + recentSpoons.filter { !known.contains($0.id) }).sorted {
            let lhs = $0.cookedAt ?? $0.createdAt
            let rhs = $1.cookedAt ?? $1.createdAt
            return lhs == rhs ? $0.id > $1.id : lhs > rhs
        })
    }

    /// The deletions this saved copy missed: its cooks that the server's full list no longer has, such as one deleted
    /// on the web. A cook still waiting to be sent isn't on the server yet, so it isn't one of them.
    func missedCookDeletions(
        serverCooks: [RecipeDetailRecentSpoon],
        queuedMutations: [NativeQueuedMutation],
        at deletedAt: String
    ) -> [NativeQueuedMutation] {
        let known = Set(serverCooks.map(\.id) + queuedMutations.compactMap(\.optimisticSpoonID))
        return recentSpoons.filter { $0.deletedAt == nil && !known.contains($0.id) }.map {
            .spoonDelete(recipeID: id, spoonID: $0.id, clientMutationID: "missed-\($0.id)", createdAt: deletedAt)
        }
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
