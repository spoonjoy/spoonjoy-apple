import SpoonjoyCore
import XCTest

/// Planning a meal against the real server, where the phone's date is not the server's: the meal lands on the phone's
/// own day, its ingredients go on the shopping list once, it moves, it opens the recipe at the servings it was planned
/// for, and it is there after a relaunch. Offline changes, notes and removal are proved headless in SpoonjoyReinsTests.
@MainActor
final class PlanJourney: JourneyTestCase {
    func testPlanJourney() async throws {
        let account = try JourneyAccounts.account(3)
        let token = try JourneyAccounts.runToken()
        let title = "Journey \(token) Stew J9"
        let ingredient = "journey\(token)beans"
        let zone = try zoneWhereTheDateDiffersFromUTC()
        let today = MealPlanDay(Date(), in: zone)

        let qa = try await JourneyQAClient.signIn(account)
        _ = try await qa.createRecipe(
            title: title,
            servings: "4",
            steps: [
                RecipeStepDraft(
                    stepNum: 1,
                    stepTitle: "Simmer",
                    description: "Simmer until thick.",
                    duration: nil,
                    ingredients: [RecipeIngredientDraft(quantity: 1, unit: "cup", name: ingredient)],
                    outputStepNums: []
                )
            ]
        )

        let journey = JourneyApp.launchFresh(environment: ["TZ": zone.identifier])
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen."
        )

        // Dinner tonight, for five instead of four.
        journey.openTab(JourneyCopy.planTab)
        let add = journey.element(JourneyID.planAdd(on: today.text))
        XCTAssertTrue(add.waitForExistence(timeout: JourneyApp.networkTimeout), "The plan has no \(today.text). Screen: \(journey.screen)")
        journey.swipeUpUntilHittable(add)
        add.tap()
        let recipe = journey.element(JourneyID.planPickRecipe, labelContaining: title)
        XCTAssertTrue(recipe.waitForExistence(timeout: JourneyApp.interactionTimeout), "The sheet does not list \(title). Screen: \(journey.screen)")
        journey.swipeUpUntilHittable(recipe)
        recipe.tap()
        journey.increment(JourneyID.planServes)
        journey.attachScreenshot(named: "09a-plan-a-meal", to: self)
        journey.tap(JourneyID.planSave)
        assertMeal(in: journey, "Dinner", title, "Serves 5")

        // Its ingredients go on the list, and the page stops offering to add them again.
        journey.tap(JourneyID.planShop)
        XCTAssertTrue(
            journey.element(JourneyID.planShopped).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Shopping for the week never finished. Screen: \(journey.screen)"
        )
        XCTAssertFalse(journey.element(JourneyID.planShop).exists, "The week can be added to the list twice.")
        assertMeal(in: journey, title, JourneyCopy.addedToYourList)
        journey.attachScreenshot(named: "09b-plan-shopped", to: self)
        journey.tap(JourneyID.planOpenList)
        XCTAssertTrue(
            journey.app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", ingredient)).firstMatch
                .waitForExistence(timeout: JourneyApp.networkTimeout),
            "The shopping list has no \(ingredient). Screen: \(journey.screen)"
        )

        // Lunch instead.
        journey.openTab(JourneyCopy.planTab)
        journey.tap(JourneyID.planMealMore)
        journey.app.buttons[JourneyCopy.moveMeal].firstMatch.tap()
        journey.tap(JourneyID.planMealType)
        journey.app.buttons[JourneyCopy.lunch].firstMatch.tap()
        journey.tap(JourneyID.planMove)
        assertMeal(in: journey, "Lunch", title, "Serves 5")

        let planned = try await qa.plannedMeal(on: today) { $0.recipe?.title == title && $0.mealType == .lunch }
        XCTAssertEqual(planned.scaleFactor, 1.25, "QA has the meal at other servings.")
        XCTAssertTrue(planned.onShoppingList, "QA does not have the meal on the shopping list.")

        verifyAfterRelaunch(journey) {
            journey.openTab(JourneyCopy.planTab)
            assertMeal(in: journey, "Lunch", title, "Serves 5")
            let meal = journey.element(JourneyID.planMeal, labelContaining: title)
            journey.swipeUpUntilHittable(meal)
            meal.tap()
            XCTAssertTrue(
                journey.element(JourneyID.recipeServes, labelContaining: "5").waitForExistence(timeout: JourneyApp.networkTimeout),
                "The recipe did not open at the servings it was planned for. Screen: \(journey.screen)"
            )
            // Changed to six and checked off, the recipe is being cooked: opened from the plan once more, it keeps its own
            // servings and offers the plan's, and still does after a look at another tab.
            journey.tap(JourneyID.recipeServes)
            journey.increment(JourneyID.recipeServesStepper)
            journey.dismissPopover()
            let beans = journey.element(JourneyID.recipeDetailIngredient, labelContainingIgnoringCase: ingredient)
            journey.swipeUpUntilHittable(beans)
            beans.tap()
            goBackToPlan(journey)
            meal.tap()
            let offer = journey.element(JourneyID.recipeUsePlannedServings)
            XCTAssertTrue(offer.waitForExistence(timeout: JourneyApp.interactionTimeout), "The recipe does not offer the plan's servings. Screen: \(journey.screen)")
            journey.openTab(JourneyCopy.kitchenTab)
            journey.openTab(JourneyCopy.planTab)
            XCTAssertTrue(offer.waitForExistence(timeout: JourneyApp.interactionTimeout), "Another tab took the offer of the plan's servings away. Screen: \(journey.screen)")
            goBackToPlan(journey)

            // Cookbooks, which Plan took the tab of, is one tap from the Kitchen.
            journey.openTab(JourneyCopy.kitchenTab)
            let cookbooks = journey.element(JourneyID.kitchenSeeAllCookbooks)
            XCTAssertTrue(cookbooks.waitForExistence(timeout: JourneyApp.interactionTimeout), "The Kitchen has no way to Cookbooks. Screen: \(journey.screen)")
            journey.swipeUpUntilHittable(cookbooks)
            cookbooks.tap()
            let page = journey.app.segmentedControls[JourneyID.recipesPicker].buttons[JourneyCopy.cookbooksScope]
            XCTAssertTrue(page.waitForExistence(timeout: JourneyApp.interactionTimeout) && page.isSelected, "See all did not open Cookbooks. Screen: \(journey.screen)")
        }
    }

    private func goBackToPlan(_ journey: JourneyApp, file: StaticString = #filePath, line: UInt = #line) {
        journey.goBack()
        XCTAssertTrue(
            journey.element(JourneyID.planRoot).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Back from a planned recipe did not return to the plan. Screen: \(journey.screen)", file: file, line: line
        )
    }

    /// Pago Pago is a day behind UTC until 11:00 UTC, and Kiritimati a day ahead from 10:00.
    private func zoneWhereTheDateDiffersFromUTC() throws -> TimeZone {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let isMorning = utc.component(.hour, from: Date()) < 11
        return try XCTUnwrap(TimeZone(identifier: isMorning ? "Pacific/Pago_Pago" : "Pacific/Kiritimati"))
    }

    private func assertMeal(in journey: JourneyApp, _ parts: String..., file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: parts.map { NSPredicate(format: "label CONTAINS %@", $0) })
        let meal = journey.app.descendants(matching: .any).matching(identifier: JourneyID.planMeal).matching(predicate).firstMatch
        XCTAssertTrue(
            meal.waitForExistence(timeout: JourneyApp.networkTimeout),
            "The plan does not show \(parts.joined(separator: ", ")). Screen: \(journey.screen)", file: file, line: line
        )
    }
}
