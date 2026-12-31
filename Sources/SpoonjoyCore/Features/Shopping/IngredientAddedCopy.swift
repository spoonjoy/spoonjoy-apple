import Foundation

/// What the recipe page says after its ingredients go onto the shopping list.
public enum IngredientAddedCopy {
    /// One ingredient, from its row.
    public static func status(name: String, queuedForSync: Bool) -> String {
        queuedForSync ? "\(name) saved for sync" : "\(name) added to your list"
    }

    /// The whole recipe, from Add to list: "1 ingredient added at 1x", "3 ingredients added at 2x".
    public static func recipeStatus(ingredientCount: Int, scale: Double, queuedForSync: Bool) -> String {
        if queuedForSync { return "Ingredients saved for sync" }
        let ingredients = ingredientCount == 1 ? "ingredient" : "ingredients"
        return "\(ingredientCount) \(ingredients) added at \(scale.formatted(.number.precision(.fractionLength(0...2))))x"
    }
}
