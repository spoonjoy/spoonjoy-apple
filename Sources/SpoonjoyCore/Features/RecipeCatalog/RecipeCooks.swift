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
    /// cooks, so a saved copy would otherwise empty the list. The newer version of a cook wins, and one the saved copy
    /// says was deleted stays deleted. Changes still waiting to be sent are made by `SpoonCookLogViewModel.rows`.
    func keepingCooks(_ loaded: [RecipeDetailRecentSpoon]) -> Recipe {
        let ours = loaded.filter { cook in
            cook.recipeID == id && !recentSpoons.contains { $0.outlasts(cook) }
        }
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

    /// The cooks a load just brought, as they are now: those `chefID` deleted since it began are left out, and those they
    /// edited since read as edited. Someone else's cook, or one with a change still waiting to be sent, stays as loaded.
    func currentCooks(_ loaded: [RecipeDetailRecentSpoon], of chefID: String, waiting: Set<String>) -> [RecipeDetailRecentSpoon] {
        loaded.compactMap { cook in
            guard cook.chefID == chefID, !waiting.contains(cook.id),
                  let saved = recentSpoons.first(where: { $0.outlasts(cook) }) else {
                return cook
            }
            return saved.deletedAt == nil ? saved : nil
        }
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
            .spoonDelete(recipeID: id, spoonID: $0.id, clientMutationID: NativeQueuedMutation.missedCookDeletionPrefix + $0.id, createdAt: deletedAt)
        }
    }
}

extension NativeQueuedMutation {
    static let missedCookDeletionPrefix = "missed-"

    /// Whether this deletion was worked out from the server's list (`Recipe.missedCookDeletions`), not made by the person.
    var isMissedCookDeletion: Bool {
        clientMutationID.hasPrefix(Self.missedCookDeletionPrefix)
    }
}

extension RecipeDetailRecentSpoon {
    /// Whether this saved cook says more than a loaded copy of it: that it was deleted, or something newer.
    func outlasts(_ loaded: RecipeDetailRecentSpoon) -> Bool {
        id == loaded.id && (deletedAt != nil || updatedAt > loaded.updatedAt)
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
