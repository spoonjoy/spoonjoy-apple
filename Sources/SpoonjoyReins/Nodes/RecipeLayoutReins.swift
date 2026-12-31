import Foundation
import OuroReins
import SpoonjoyCore

struct RecipeLayoutChange: ReinsInput {
    let choice: String
    let on: Bool
}

extension SpoonjoyReinsShell {
    /// The cook's layout choices, for every recipe: the one place the recipe page and cook mode read them from and change
    /// them. The store keeps them on the cook's account.
    var recipeLayout: RecipeLayout {
        get { store.recipeLayout }
        set { store.chooseRecipeLayout(newValue) }
    }

    /// What those choices show on the recipe's page.
    func recipeLayoutParts(_ recipe: Recipe, scaleFactor: Double) -> RecipeLayoutParts {
        let cooks = SpoonCookLogViewModel(
            recipeID: recipe.id,
            data: SpoonCookLogData(spoons: recipe.recentSpoons),
            currentChefID: content.trustedAccountID,
            keptCooks: content.keptCooks,
            sentChanges: content.sentCookChanges,
            queuedMutations: content.queuedMutations,
            conflicts: [],
            connectivity: .online,
            now: { [now = timestamp()] in now }
        )
        return RecipeLayoutParts(
            recipe: recipe,
            layout: recipeLayout,
            nextTimeNotes: RecipeLayoutParts.nextTimeNotes(from: cooks.rows),
            scaleFactor: scaleFactor,
            unitSystem: unitSystem
        )
    }

    /// The choices, then the parts they show: the list, the notes and the line that says the ingredients are hidden.
    func recipeLayoutState(_ parts: RecipeLayoutParts) -> ReinsValue {
        [
            "choices": .array(RecipeLayoutChoice.allCases.map {
                ["choice": .string($0.rawValue), "label": .string($0.label), "on": .bool(recipeLayout[$0])]
            }),
            "miseEnPlace": .array(parts.miseEnPlace.map(ReinsValue.string)),
            "nextTime": .array(parts.nextTimeNotes.map(ReinsValue.string)),
            "stepAmounts": .bool(parts.stepAmounts),
            "largeText": .bool(parts.largeText),
            "refusal": store.recipeLayoutRefusal.map(ReinsValue.string) ?? .null,
            "notice": parts.ingredientsHidden ? .string(RecipeLayoutParts.ingredientsHiddenMessage) : .null,
        ]
    }

    func recipeLayoutActions(_ parts: RecipeLayoutParts) -> [ReinsAction] {
        var actions = [
            ReinsAction("changeLayout", "Turn one of the layout choices on or off, for every recipe", input: RecipeLayoutChange.self) { [unowned self] input in
                guard let choice = RecipeLayoutChoice(rawValue: input.choice) else { return }
                self.recipeLayout[choice] = input.on
            }.narrowed(.object(properties: ["choice": .oneOf(RecipeLayoutChoice.allCases.map(\.rawValue)), "on": .boolean], required: ["choice", "on"])),
        ]
        if parts.ingredientsHidden {
            actions.append(ReinsAction("showIngredients", "Show ingredients, in both places that list them") { [unowned self] in
                self.recipeLayout = self.recipeLayout.showingIngredients
            })
        }
        return actions
    }
}
