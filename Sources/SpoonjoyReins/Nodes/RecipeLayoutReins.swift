import Foundation
import OuroReins
import SpoonjoyCore

struct RecipeLayoutChange: ReinsInput {
    let choice: String
    let on: Bool
}

extension SpoonjoyReinsShell {
    /// The signed-in cook's layout choices, for every recipe: the one place the recipe page and cook mode read them from
    /// and change them.
    ///
    /// The web keeps them on the cook's account. The API has no way to read or change them yet (spoonjoy-v2#1522); once
    /// it does, this property loads and saves them there. Until then a change lasts while the app is open, and
    /// never reaches the next cook to sign in.
    var recipeLayout: RecipeLayout {
        get {
            guard let kept = page.recipeLayout, kept.owner == content.trustedAccountID else {
                return .standard
            }
            return kept.layout
        }
        set { page.recipeLayout = (content.trustedAccountID, newValue) }
    }

    /// What those choices show on the recipe's page.
    func recipeLayoutParts(_ recipe: Recipe, scaleFactor: Double) -> RecipeLayoutParts {
        let cooks = SpoonCookLogViewModel(
            recipeID: recipe.id,
            data: SpoonCookLogData(spoons: recipe.recentSpoons),
            currentChefID: content.trustedAccountID,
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
            "notice": parts.ingredientsHidden ? .string(RecipeLayoutParts.ingredientsHiddenMessage) : .null,
        ]
    }

    func recipeLayoutActions(_ parts: RecipeLayoutParts) -> [ReinsAction] {
        var actions = [
            ReinsAction("changeLayout", "Turn one of the layout choices on or off, for every recipe, while the app is open", input: RecipeLayoutChange.self) { [unowned self] input in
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
