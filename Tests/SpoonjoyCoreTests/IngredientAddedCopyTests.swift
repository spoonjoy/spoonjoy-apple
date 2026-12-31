import Testing
@testable import SpoonjoyCore

@Suite("Adding one ingredient says which")
struct IngredientAddedCopyTests {
    @Test("online, the ingredient is on the list")
    func added() {
        #expect(IngredientAddedCopy.status(name: "lemon", queuedForSync: false) == "lemon added to your list")
    }

    @Test("offline, that ingredient is saved for sync")
    func queued() {
        #expect(IngredientAddedCopy.status(name: "lemon", queuedForSync: true) == "lemon saved for sync")
    }

    @Test("a recipe with one ingredient says one ingredient, as the web says one item")
    func recipeWithOneIngredient() {
        #expect(IngredientAddedCopy.recipeStatus(ingredientCount: 1, scale: 1, queuedForSync: false) == "1 ingredient added at 1x")
    }

    @Test("a recipe with more ingredients counts them at the page's scale")
    func recipeWithMoreIngredients() {
        #expect(IngredientAddedCopy.recipeStatus(ingredientCount: 3, scale: 2, queuedForSync: false) == "3 ingredients added at 2x")
    }

    @Test("offline, the recipe's ingredients are saved for sync")
    func recipeQueued() {
        #expect(IngredientAddedCopy.recipeStatus(ingredientCount: 1, scale: 1, queuedForSync: true) == "Ingredients saved for sync")
    }
}
