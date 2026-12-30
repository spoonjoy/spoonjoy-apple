import Foundation

/// What the Kitchen page shows where: the cook on the counter, the recipe the hero leads with, the Cooking now rows and
/// the recipe index. `KitchenView` and Ouro Reins both read it, so the page never names the same recipe twice in two
/// places, and it picks the recipe and the order the web's kitchen does (spoonjoy-v2's kitchen counter contract,
/// `docs/source/spoonjoy-v2-kitchen-counter.json`).
public struct KitchenPageLayout: Equatable, Sendable {
    /// The unfinished cook touched last, which the hero resumes.
    public let counterCook: KitchenCounterCook?
    /// The cook on the counter's recipe, else the kitchen's first recipe.
    public let leadRecipe: Recipe?
    /// The recipes on the stove less the one the hero already leads with.
    public let cookingNow: [CookingNowEntry]
    /// Every recipe less the one the hero leads with, newest update first.
    public let indexedRecipes: [Recipe]

    public init(
        recipes: [Recipe],
        cookProgress: (String) -> CookModeProgress?,
        cookingNow entries: [CookingNowEntry],
        timedCooks: [String: Date] = [:]
    ) {
        // The kitchen's own order; the app's recipe list elsewhere keeps its own.
        let recipes = KitchenRecipeOrder.sorted(recipes)
        // A cook another device ended is off the server's list, so it leaves the counter too.
        let cooking = Set(entries.map(\.recipeID))
        let counterCook = KitchenCounterCook.resolve(recipeIDs: recipes.map(\.id).filter(cooking.contains), timedCooks: timedCooks, progress: cookProgress)
        let leadRecipe = counterCook.flatMap { cook in recipes.first { $0.id == cook.recipeID } } ?? recipes.first
        self.counterCook = counterCook
        self.leadRecipe = leadRecipe
        cookingNow = entries.filter { $0.recipeID != leadRecipe?.id }
        indexedRecipes = leadRecipe.map { lead in recipes.filter { $0.id != lead.id } } ?? recipes
    }
}

/// The order a kitchen lists its recipes in, as the web's kitchen does: newest update first, then newest created, then
/// the highest id, so recipes saved at the same moment always come out the same way.
enum KitchenRecipeOrder {
    static func sorted(_ recipes: [Recipe]) -> [Recipe] {
        recipes
            .map { (recipe: $0, updated: instant($0.updatedAt), created: instant($0.createdAt)) }
            .sorted { lhs, rhs in
                if lhs.updated != rhs.updated { return lhs.updated > rhs.updated }
                if lhs.created != rhs.created { return lhs.created > rhs.created }
                return lhs.recipe.id > rhs.recipe.id
            }
            .map(\.recipe)
    }

    /// A timestamp as a moment, so "12:00:00Z" and "12:00:00.000Z" tie; one that is not a date sorts last.
    private static func instant(_ timestamp: String) -> Date {
        CookingNowBoard.date(timestamp) ?? .distantPast
    }
}

extension CookingNowBoard {
    /// The rows the Kitchen and the tab bar show: the server's list merged with this device's, each with the
    /// kitchen's own cover. `CookingNowCenter` publishes it; Ouro Reins reads it with no server list.
    public static func board(
        server: [CookingNowEntry],
        serverFetchedAt: Date?,
        local: [CookingNowEntry],
        ended: [String: Date] = [:],
        timerOnly: Set<String> = [],
        lastRings: [String: Date] = [:],
        recipes: [Recipe],
        now: Date
    ) -> [CookingNowEntry] {
        showingKitchenCovers(
            merge(server: server, serverFetchedAt: serverFetchedAt, local: local, ended: ended, timerOnly: timerOnly, lastRings: lastRings, now: now),
            recipes: recipes
        )
    }

    /// The tab bar switcher's leading row: the newest recipe on the stove, one tap from its step.
    public static func switcherLead(_ entries: [CookingNowEntry]) -> CookingNowEntry? {
        entries.first
    }
}
