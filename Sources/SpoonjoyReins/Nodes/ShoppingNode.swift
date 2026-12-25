import Foundation
import OuroReins
import SpoonjoyCore

extension SpoonjoyReinsShell {
    /// The Shopping List. Its recipe entry and its menu's Units are modelled: with no recipes it offers Add a recipe
    /// (`ShoppingListView.createRecipeButton`), and otherwise Add from recipe, which opens the recipe picker. The items show
    /// their amounts in the picked units (`ShoppingReceiptRow`).
    var shoppingNode: ReinsNode {
        let hasRecipes = !content.recipes.isEmpty
        let system = unitSystem
        return ReinsNode("shopping", state: [
            "recipeAction": hasRecipes ? "Add from recipe" : "Add a recipe",
            "units": unitsState,
            "items": .array((content.shoppingList?.items ?? []).filter { $0.deletedAt == nil }.map { item in
                ["name": .string(item.name), "amount": .string(item.displayQuantity(in: system))]
            }),
            "x-unmodelled": "the list's aisles, filters and composer",
        ], actions: [
            hasRecipes
                ? ReinsAction("addFromRecipe", "Add from recipe") { [unowned self] in self.sheet = .pickShoppingRecipe }
                : ReinsAction("addRecipe", "Add a recipe") { [unowned self] in self.presentAddRecipe() },
        ] + (content.shoppingList == nil ? [] : [
            // The list's menu, where Units sits, shows once there is a list (`ShoppingListView.shoppingHeaderTools`).
            pickUnitsAction("pickUnits", "Pick the units the list's amounts are written in, from its menu"),
        ]))
    }

    /// `ShoppingRecipePicker`: the cook's recipes over the list. Picking one adds its ingredients and closes.
    var pickShoppingRecipeNode: ReinsNode {
        let recipes = ShoppingRecipeSources.matching("", in: content.recipes)
        return ReinsNode("shoppingRecipePicker", state: [
            "recipes": .array(recipes.map { ["id": .string($0.id), "title": .string($0.title)] }),
            "x-unmodelled": "the sheet's search field",
        ], actions: [
            ReinsAction("close", "Close") { [unowned self] in self.sheet = nil },
            ReinsAction("addIngredients", "Add a recipe's ingredients to the list", input: RecipeID.self) { [unowned self] input in
                guard let recipe = self.content.recipe(id: input.id) else { return }
                self.sheet = nil
                let plan = try ShoppingSurfaceViewModel(
                    shoppingList: self.content.shoppingList,
                    queuedMutations: self.content.queuedMutations,
                    conflicts: self.content.syncConflicts,
                    connectivity: .online,
                    now: { [timestamp = self.timestamp()] in timestamp }
                ).plan(.addRecipeIngredients(
                    recipeID: recipe.id,
                    scaleFactor: 1,
                    recipeIngredients: recipe.steps.flatMap(\.ingredients),
                    clientMutationID: "shopping-recipe-\(UUID().uuidString)"
                ))
                _ = try await self.store.performShoppingMutation(plan)
            },
        ])
    }
}
