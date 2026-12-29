import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Planning a week headless, offline throughout: a recipe and a note are planned, the week waits to go on the shopping
/// list, the note is removed and the recipe moved, and each of these is still so after a relaunch. A planned recipe opens
/// at its planned servings. What the server makes of it is proved by the live PlanJourney.
@MainActor
@Suite("PlanJourney", .serialized)
struct PlanJourney {
    static let kitchen = SpoonjoyJourneyKitchen(
        recipes: [
            .init("recipe_plan_stew", "Journey Stew", servings: "4", steps: [
                .init("step_plan_1", title: "Simmer", "Cook it.", ingredients: [.init("ing_plan_1", "journeybeans", 1, "cup")]),
                .init("step_plan_2", title: "Serve", "Serve it.", ingredients: []),
            ]),
        ],
        cookbooks: [.init("cookbook_plan", "Journey Shelf", recipeIDs: ["recipe_plan_stew"])]
    )

    private func meals(_ screen: ReinsScreen, on day: String) -> [ReinsValue] {
        screen.state["days"]?.arrayValue?.first { $0["day"] == .string(day) }?["meals"]?.arrayValue ?? []
    }

    @Test("testPlanJourney")
    func testPlanJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            let today = app.shell.today
            let tomorrow = today.adding(days: 1)
            try await app.journey.do("selectTab", ["tab": "plan"], until: { $0.focus == "plan" })

            // A recipe for tonight. The week was never read, and it can still be planned.
            try await app.journey.do("planMeal", ["day": .string(today.text)], until: { $0.focus == "planMeal" })
            try await app.journey.do("planRecipe", ["recipe": "recipe_plan_stew", "day": .string(today.text), "meal": "dinner"], until: { screen in
                meals(screen, on: today.text).map { $0["title"] } == ["Journey Stew"]
            })
            #expect(meals(app.screen, on: today.text)[0]["amount"] == "Serves 4")
            #expect(app.screen.state["shopping"] == "Add 1 meal to your shopping list")

            // Shopping offline waits, and says so on the meal and in place of the button.
            try await app.journey.do("shop", until: { $0.state["shopping"] == "These meals are waiting to go on your list" })
            #expect(meals(app.screen, on: today.text)[0]["onList"] == "queued")

            // A note for tonight, which is nothing to shop for.
            try await app.journey.do("planMeal", ["day": .string(today.text)], until: { $0.focus == "planMeal" })
            try await app.journey.do("planNote", ["title": "Leftovers", "note": "The rest of the pie", "day": .string(today.text), "meal": "lunch"], until: { screen in
                meals(screen, on: today.text).map { $0["title"] } == ["Leftovers", "Journey Stew"]
            })

            // The plan is there after a relaunch, with the stew still waiting to go on the list, and the note comes off.
            try await app.relaunch()
            try await app.journey.do("selectTab", ["tab": "plan"], until: { meals($0, on: today.text).count == 2 })
            #expect(meals(app.screen, on: today.text)[1]["onList"] == "queued")
            let note = try #require(meals(app.screen, on: today.text)[0]["id"])
            try await app.journey.do("removeMeal", ["id": note], until: { meals($0, on: today.text).map { $0["title"] } == ["Journey Stew"] })

            try await app.relaunch()
            try await app.journey.do("selectTab", ["tab": "plan"], until: { meals($0, on: today.text).map { $0["title"] } == ["Journey Stew"] })

            // Moving the stew to tomorrow keeps it once, on its new day, after a relaunch too.
            let stew = try #require(meals(app.screen, on: today.text)[0]["id"])
            try await app.journey.do("moveMeal", ["id": stew], until: { $0.focus == "moveMeal" })
            try await app.journey.do("move", ["day": .string(tomorrow.text), "meal": "lunch"], until: { $0.focus == "plan" })
            app.shell.navigate(to: .plan(week: tomorrow))
            #expect(meals(app.screen, on: tomorrow.text).map { $0["meal"] } == ["Lunch"])
            #expect(meals(app.screen, on: today.text).isEmpty)
            try await app.relaunch()
            app.shell.navigate(to: .plan(week: today))
            #expect(meals(app.screen, on: today.text).isEmpty)
            app.shell.navigate(to: .plan(week: tomorrow))
            #expect(meals(app.screen, on: tomorrow.text).map { $0["title"] } == ["Journey Stew"])
            #expect(meals(app.screen, on: tomorrow.text).map { $0["meal"] } == ["Lunch"])
        }
    }

    @Test("a meal planned for more people opens its recipe at that size, and a cook under way keeps its own until told otherwise")
    func plannedServings() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            let today = app.shell.today
            let choice = try #require(app.shell.content.recipesToPlan.first)
            _ = try await app.shell.store.queueMutations([
                MealPlanDraft(.recipe(choice), on: today, scaleFactor: 2).mutation(clientMutationID: "cm_double", createdAt: "2026-06-01T00:00:00.000Z"),
            ])
            try await app.journey.do("selectTab", ["tab": "plan"], until: { meals($0, on: today.text).first?["amount"] == "Serves 8" })
            let meal = try #require(meals(app.screen, on: today.text)[0]["id"])
            try await app.journey.do("openMeal", ["id": meal], until: { $0.focus == "recipe" })
            #expect(app.shell.content.cookProgress(for: "recipe_plan_stew")?.scaleFactor == 2)

            // The cook goes back to four and checks something off: now it is under way.
            for serves in [7, 6, 5, 4] {
                try await app.journey.do("decrementServes", until: { $0.state["serves"] == .string("Serves \(serves)") })
            }
            try await app.journey.do("toggleIngredient", ["id": "ing_plan_1"], until: { $0.actionNames.contains("clearProgress") })
            try await app.journey.do("goBack", until: { $0.focus == "plan" })
            try await app.journey.do("openMeal", ["id": meal], until: { $0.actionNames.contains("usePlannedServings") })
            #expect(app.shell.content.cookProgress(for: "recipe_plan_stew")?.scaleFactor == 1)
            try await app.journey.do("usePlannedServings", until: { !$0.actionNames.contains("usePlannedServings") })
            #expect(app.shell.content.cookProgress(for: "recipe_plan_stew")?.scaleFactor == 2)
        }
    }

    @Test("Cookbooks is one tap from the Kitchen's shelf and one from Recipes, and a book opened there goes back to them")
    func cookbooksStayClose() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await app.journey.do("seeAllCookbooks", until: { $0.focus == "cookbooks" })
            #expect(app.screen.context["tabs"]?["selected"] == "recipes")
            try await app.journey.do("openCookbook", ["id": "cookbook_plan"], until: { $0.focus == "cookbook" })
            try await app.journey.do("goBack", until: { $0.focus == "cookbooks" })
            try await app.journey.do("chooseScope", ["scope": "mine"], until: { $0.focus == "recipes" })
            try await app.journey.do("chooseScope", ["scope": "cookbooks"], until: { $0.focus == "cookbooks" })
        }
    }
}
