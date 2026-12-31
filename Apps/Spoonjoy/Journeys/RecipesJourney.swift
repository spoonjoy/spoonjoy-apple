import SpoonjoyCore
import XCTest

/// The recipe lists at the largest accessibility text size: the Kitchen's lead keeps both actions reachable and
/// My Recipes' index row wraps inside the screen. Also, that pulling a page down syncs it. Editing, search and scaling are proved headless in
/// SpoonjoyReinsTests.
@MainActor
final class RecipesJourney: JourneyTestCase {
    func testRecipesJourney() async throws {
        let account = try JourneyAccounts.account(1)
        let token = try JourneyAccounts.runToken()
        let title = "Journey \(token) Lemon Pasta J2"
        let qa = try await JourneyQAClient.signIn(account)
        // An older second recipe, so My Recipes has an index row under the lead. Its long title must wrap at the
        // largest text size.
        let indexTitle = "Journey \(token) Slow-Braised Short Ribs with Gremolata J2"
        _ = try await qa.createRecipe(
            title: indexTitle,
            steps: [
                RecipeStepDraft(
                    stepNum: 1,
                    stepTitle: "Braise the ribs",
                    description: "Braise the ribs until tender.",
                    duration: nil,
                    ingredients: [],
                    outputStepNums: []
                )
            ]
        )
        _ = try await qa.createRecipe(
            title: title,
            servings: "4",
            steps: [
                RecipeStepDraft(
                    stepNum: 1,
                    stepTitle: "Tear the basil",
                    description: "Tear the basil leaves into a bowl.",
                    duration: nil,
                    ingredients: [RecipeIngredientDraft(quantity: 1, unit: "cup", name: "Journey\(token)basil")],
                    outputStepNums: []
                )
            ]
        )
        let journey = JourneyApp.launchFresh()

        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen."
        )
        JourneyTruncation.assertNone(journey, on: "The Kitchen at the default text size")
        // UI: the lead's two actions keep their labels on one line, as on the web: "Start cooking" broke over two
        // lines on an iPhone, given half the row beside Recipe (parity-shots-iphone, run 51599533966).
        // The lead sits under the chef's header, so this journey's long title puts its buttons under the tab bar.
        journey.scrollClearOfBars(journey.element(JourneyID.kitchenRecipeCook))
        JourneyTruncation.assertOnOneLine(
            journey,
            [(JourneyID.kitchenRecipeCook, "Start cooking"), (JourneyID.kitchenRecipeOpen, "Recipe")],
            on: "The Kitchen's lead at the default text size"
        )

        journey.useLargestAccessibilityTextOnNextLaunch()
        verifyAfterRelaunch(journey) {
            // UI: at the largest text size the Kitchen's lead still names the recipe and keeps both actions reachable.
            journey.openTab(JourneyCopy.kitchenTab)
            XCTAssertTrue(
                journey.element(JourneyID.kitchenRecipe, labelContaining: title).waitForExistence(timeout: JourneyApp.networkTimeout),
                "The Kitchen lost its lead recipe at the largest text size. Screen: \(journey.screen)"
            )
            let cook = journey.element(JourneyID.kitchenRecipeCook)
            XCTAssertTrue(cook.waitForExistence(timeout: JourneyApp.interactionTimeout), "Start cooking is missing at the largest text size.")
            // The lead grows with the text under the chef's header, so its buttons can sit a few screens down.
            journey.swipeUpUntilHittable(cook)
            XCTAssertTrue(cook.isHittable, "Start cooking cannot be tapped at the largest text size. Screen: \(journey.screen)")
            XCTAssertTrue(journey.element(JourneyID.kitchenRecipeOpen).exists, "The Recipe button is missing at the largest text size.")
            journey.attachScreenshot(named: "06a-kitchen-accessibility-text-size", to: self)
            JourneyTruncation.assertNone(journey, on: "The Kitchen at the largest text size")

            // UI: on My Recipes the shared index row stacks and wraps at this size instead of running off the screen.
            // The lead fills the first screen, so the index row sits further down.
            journey.openTab(JourneyCopy.recipesTab)
            let row = journey.element(JourneyID.recipesRow, labelContaining: indexTitle)
            XCTAssertTrue(row.waitForExistence(timeout: JourneyApp.networkTimeout), "My Recipes has no index row for the older recipe at the largest text size.")
            journey.swipeUpUntilHittable(row)
            let screenFrame = journey.app.windows.firstMatch.frame
            XCTAssertTrue(row.isHittable, "The index row cannot be tapped at the largest text size. Screen: \(journey.screen)")
            XCTAssertGreaterThanOrEqual(row.frame.minX, screenFrame.minX, "The recipe row starts off the screen at the largest text size.")
            XCTAssertLessThanOrEqual(row.frame.maxX, screenFrame.maxX, "The recipe row runs off the screen at the largest text size.")
            journey.attachScreenshot(named: "06b-recipe-row-accessibility-text-size", to: self)

            // UI: the recipe page wraps its Fraunces title, eyebrows and Source Serif steps at this size, never cutting one.
            row.tap()
            XCTAssertTrue(
                journey.element(JourneyID.recipeDetailTitle).waitForExistence(timeout: JourneyApp.networkTimeout),
                "The recipe page did not open at the largest text size. Screen: \(journey.screen)"
            )
            JourneyTruncation.assertNone(journey, on: "The recipe page at the largest text size")
            journey.attachScreenshot(named: "06c-recipe-accessibility-text-size", to: self)
        }
    }

    /// Pulling down on the Shopping List and on My Recipes brings in what was added on another device (#971).
    func testAPullShowsWhatChangedElsewhereJourney() async throws {
        let account = try JourneyAccounts.account(1)
        let token = try JourneyAccounts.runToken()
        let firstItem = "Journey\(token)capers"
        let addedItem = "Journey\(token)anchovies"
        let firstRecipe = "Journey \(token) Pull Pasta"
        let addedRecipe = "Journey \(token) Pull Filo"
        let qa = try await JourneyQAClient.signIn(account)
        try await qa.addShoppingItem(name: firstItem, quantity: 1, unit: "jar")
        _ = try await qa.createRecipe(title: firstRecipe, steps: JourneyRecipes.pastaSteps)
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen. Screen: \(journey.screen)"
        )

        // The first item on screen means the sync that signing in starts is over.
        journey.openTab(JourneyCopy.shoppingTab)
        XCTAssertTrue(
            journey.shoppingRow(named: firstItem).waitForExistence(timeout: JourneyApp.networkTimeout),
            "The Shopping List does not show the account's item. Screen: \(journey.screen)"
        )
        try await qa.addShoppingItem(name: addedItem, quantity: 1, unit: "tin")
        journey.assertPullingDownShows(journey.shoppingRow(named: addedItem), on: "the Shopping List")

        journey.openTab(JourneyCopy.recipesTab)
        XCTAssertTrue(
            journey.element(JourneyID.recipesRow, labelContaining: firstRecipe).waitForExistence(timeout: JourneyApp.networkTimeout),
            "My Recipes does not show the account's recipe. Screen: \(journey.screen)"
        )
        _ = try await qa.createRecipe(title: addedRecipe, steps: JourneyRecipes.filoSteps)
        journey.assertPullingDownShows(journey.element(JourneyID.recipesRow, labelContaining: addedRecipe), on: "My Recipes")

        verifyAfterRelaunch(journey) {
            journey.openTab(JourneyCopy.recipesTab)
            XCTAssertTrue(
                journey.element(JourneyID.recipesRow, labelContaining: addedRecipe).waitForExistence(timeout: JourneyApp.networkTimeout),
                "My Recipes lost the recipe the pull brought in. Screen: \(journey.screen)"
            )
            journey.openTab(JourneyCopy.shoppingTab)
            XCTAssertTrue(
                journey.shoppingRow(named: addedItem).waitForExistence(timeout: JourneyApp.networkTimeout),
                "The Shopping List lost the item the pull brought in. Screen: \(journey.screen)"
            )
        }
    }
}
