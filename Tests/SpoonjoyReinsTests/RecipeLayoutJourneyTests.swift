import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Headless layout journey: the recipe page and cook mode follow the cook's four Print and layout choices, as the web's
/// `RecipeCookView` does (spoonjoy-v2 commit 6bb72807, `test/components/cook/recipe-cook-view.test.tsx`).
@MainActor
@Suite("RecipeLayoutJourney", .serialized)
struct RecipeLayoutJourneyTests {
    static let recipe = "recipe_layout"
    static let rice = "ing_layout_rice"
    static let moreRice = "ing_layout_more_rice"
    static let friend = SpoonjoyJourneyKitchen.Chef(id: "chef_layout_friend", username: "friend")

    static let kitchen = SpoonjoyJourneyKitchen(recipes: [
        .init(recipe, "Journey Garlic Rice", steps: [
            .init("step_layout_cook", title: "Cook", "Cook it.", ingredients: [
                .init(rice, "rice", 1, "cup"),
                .init("ing_layout_salt", "salt", 1, "to taste"),
            ]),
            .init("step_layout_rest", title: "Rest", "Rest it.", ingredients: [.init(moreRice, "Rice", 1, "cup")]),
        ], cooks: [
            .init("spoon_layout_old", on: "2026-02-01T00:00:00.000Z", nextTime: "Less salt."),
            .init("spoon_layout_friend", by: friend, on: "2026-05-01T00:00:00.000Z", nextTime: "Not my note."),
            .init("spoon_layout_new", on: "2026-04-01T00:00:00.000Z", nextTime: "More garlic."),
        ]),
        .init("recipe_layout_other", "Journey Other Rice", steps: [
            .init("step_layout_other", "Cook it.", ingredients: [.init("ing_layout_other", "wild rice", 2, "cup")]),
        ]),
    ])

    private func launch() async throws -> HeadlessApp {
        let app = try await HeadlessApp.launch(Self.kitchen)
        try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })
        return app
    }

    private func layout(_ screen: ReinsScreen, _ key: String) -> ReinsValue? {
        screen.state["recipeLayout"]?[key]
    }

    private func change(_ app: HeadlessApp, _ choice: String, _ on: Bool) async throws {
        try await app.journey.do("changeLayout", ["choice": .string(choice), "on": .bool(on)], until: { screen in
            layout(screen, "choices")?.arrayValue?.first { $0["choice"] == .string(choice) }?["on"] == .bool(on)
        })
    }

    @Test func testTheRecipeOpensOnMiseEnPlaceEachStepsAmountsAndMyNotes() async throws {
        try await headless {
            let app = try await launch()
            #expect(layout(app.screen, "miseEnPlace") == ["2 cups rice", "salt, to taste"])
            #expect(layout(app.screen, "nextTime") == ["More garlic.", "Less salt."])
            #expect(layout(app.screen, "largeText") == false)
            #expect(layout(app.screen, "notice") == .null)
            #expect(app.screen.state["ingredientRows"]?.arrayValue?.map { $0["amount"] } == ["1 cup", "to taste", "1 cup"])

            // The list follows Serves and Units.
            try await app.journey.do("pickUnits", ["system": "metric"], until: { layout($0, "miseEnPlace") == ["475 ml rice", "salt, to taste"] })
            try await app.journey.do("pickUnits", ["system": "original"], until: { layout($0, "miseEnPlace") == ["2 cups rice", "salt, to taste"] })
            try await app.journey.do("incrementServes", until: { layout($0, "miseEnPlace") == ["2 ½ cups rice", "salt, to taste"] })

            // Cook mode's first step has the list and the notes; the next has only its own amounts.
            try await app.journey.do("startCooking", until: { $0.focus == "cook" })
            #expect(layout(app.screen, "miseEnPlace") == ["2 ½ cups rice", "salt, to taste"])
            #expect(layout(app.screen, "nextTime") == ["More garlic.", "Less salt."])
            try await app.journey.do("nextStep", until: { $0.state["step"] == "Step 2 of 2" })
            #expect(layout(app.screen, "miseEnPlace") == [])
            #expect(layout(app.screen, "nextTime") == [])
            #expect(app.screen.state["ingredients"]?.arrayValue?.count == 1)
        }
    }

    @Test func testWithoutAmountsInTheStepsTheListStaysOnEveryStepAndNothingCountsChecks() async throws {
        try await headless {
            let app = try await launch()
            try await app.journey.do("toggleIngredient", ["id": .string(Self.rice)], until: { $0.state["clearProgress"] == true })
            try await change(app, "stepAmounts", false)
            #expect(app.screen.state["ingredientRows"] == [])
            #expect(app.screen.state["checklist"] == [])
            #expect(app.screen.state["steps"]?.arrayValue?.map { $0["ingredients"] } == [[], []])
            #expect(app.screen.state["clearProgress"] == false)
            #expect(!app.screen.actions.contains { ["toggleIngredient", "clearProgress"].contains($0.name) })

            try await app.journey.do("startCooking", until: { $0.focus == "cook" })
            try await app.journey.do("nextStep", until: { $0.state["step"] == "Step 2 of 2" })
            #expect(layout(app.screen, "miseEnPlace") == ["2 cups rice", "salt, to taste"])
            #expect(layout(app.screen, "nextTime") == [])
            #expect(app.screen.state["ingredients"] == [])
            #expect(app.screen.state["page"] == .null)
            #expect(!app.screen.actions.contains { $0.name == "checkIngredient" })

            // The check is still the cook's: the amounts bring it back.
            try await change(app, "stepAmounts", true)
            try await app.journey.do("previousStep", until: { $0.state["step"] == "Step 1 of 2" })
            #expect(app.screen.state["ingredients"]?.arrayValue?.first { $0["id"] == .string(Self.rice) }?["checked"] == true)
        }
    }

    @Test func testWithBothListsOffTheIngredientsAreHiddenUntilShown() async throws {
        try await headless {
            let app = try await launch()
            try await change(app, "miseEnPlace", false)
            #expect(layout(app.screen, "notice") == .null)
            #expect(!app.screen.actions.contains { $0.name == "showIngredients" })
            try await change(app, "stepAmounts", false)
            try await change(app, "notes", false)
            try await change(app, "largeText", true)
            #expect(layout(app.screen, "notice") == "Ingredients are hidden in this layout.")
            #expect(layout(app.screen, "miseEnPlace") == [])
            #expect(layout(app.screen, "nextTime") == [])

            // Cook mode says so on every step, and brings them back in both places.
            try await app.journey.do("startCooking", until: { $0.focus == "cook" })
            #expect(layout(app.screen, "notice") == "Ingredients are hidden in this layout.")
            try await app.journey.do("nextStep", until: { $0.state["step"] == "Step 2 of 2" })
            try await app.journey.do("showIngredients", until: { layout($0, "notice") == .null })
            #expect(app.screen.state["ingredients"]?.arrayValue?.count == 1)
            #expect(layout(app.screen, "largeText") == true, "Show ingredients leaves the other choices")
            try await app.journey.do("previousStep", until: { $0.state["step"] == "Step 1 of 2" })
            #expect(layout(app.screen, "miseEnPlace") == ["2 cups rice", "salt, to taste"])
            #expect(layout(app.screen, "nextTime") == [])
        }
    }

    @Test func testAChoiceHoldsForEveryRecipeAndNeverForTheNextCook() async throws {
        try await headless {
            let app = try await launch()
            try await change(app, "miseEnPlace", false)
            try await app.journey.do("goBack", until: { $0.focus == "kitchen" })
            try await app.journey.do("openRecipe", ["id": "recipe_layout_other"], until: { $0.focus == "recipe" })
            #expect(layout(app.screen, "miseEnPlace") == [])
            #expect(!app.shell.recipeLayout.miseEnPlace)

            app.shell.page.recipeLayout?.owner = "chef_layout_next"
            #expect(app.shell.recipeLayout == .standard)
        }
    }
}
