import SpoonjoyCore
import XCTest

/// Tags and categories on the web's own server: a cook files a recipe from its page, QA holds the names, and after a
/// relaunch My Recipes filters by them. Offline changes, refusals and leaving out are proved headless in
/// SpoonjoyReinsTests (OrganizeJourneyTests).
@MainActor
final class OrganizeJourney: JourneyTestCase {
    func testOrganizeJourney() async throws {
        let account = try JourneyAccounts.account(1)
        let token = try JourneyAccounts.runToken()
        let soup = "Journey \(token) White Bean Soup J9"
        let toast = "Journey \(token) Cinnamon Toast J9"
        let tag = "Weeknight \(token)"
        let category = "Soup \(token)"
        let qa = try await JourneyQAClient.signIn(account)
        let step = RecipeStepDraft(stepNum: 1, stepTitle: "Cook", description: "Cook it.", duration: nil, ingredients: [], outputStepNums: [])
        let soupID = try await qa.createRecipe(title: soup, steps: [step])
        let toastID = try await qa.createRecipe(title: toast, steps: [step])
        // Enough names that Filter's list runs on behind its button.
        try await qa.organize(toastID, addingCategories: [
            "Baking", "Breakfast", "Brunch", "Dessert", "Dinner", "Holiday", "Kids", "Lunch", "Picnic", "Snack", "Starter", "Sunday",
        ])

        let journey = JourneyApp.launchFresh()
        let pictures = ParityCapture(journey: journey, device: ParityCapture.deviceName) { [self] name in
            journey.attachScreenshot(named: name, to: self)
        }
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen."
        )
        journey.openTab(JourneyCopy.recipesTab)
        // UI: Filter and Organize come with the cook's names, which are read after the recipes.
        XCTAssertTrue(
            journey.element(JourneyID.recipesFilter).waitForExistence(timeout: JourneyApp.networkTimeout),
            "My Recipes doesn't offer Filter. Screen: \(journey.screen)"
        )
        journey.openRecipe(titled: soup, from: JourneyID.recipesRow)
        journey.tap(JourneyID.recipeDetailActions)
        journey.tap(JourneyID.recipeDetailOrganize)
        journey.enterText(tag, into: JourneyID.organizeTagField)
        journey.enterText(category, into: JourneyID.organizeCategoryField)
        try pictures.shootPortraitSchemes("organize")
        // UI: names typed but not added go along with Save.
        journey.tap(JourneyID.organizeSave)
        let line = journey.element(JourneyID.recipeDetailOrganizers, labelContaining: tag)
        XCTAssertTrue(line.waitForExistence(timeout: JourneyApp.interactionTimeout), "The recipe page doesn't show its new tag. Screen: \(journey.screen)")
        let stored = try await qa.organizerNames(on: soupID, waitingFor: [tag, category])
        XCTAssertEqual(stored, [tag, category])
        XCTAssertTrue(
            journey.copy(JourneyCopy.oneChangeWaiting).waitForNonExistence(timeout: JourneyApp.networkTimeout),
            "The page still says the change is waiting after QA has it. Screen: \(journey.screen)"
        )
        journey.scrollClearOfBars(line)
        XCTAssertTrue(line.isHittable, "The recipe's tags can't be scrolled into view. Screen: \(journey.screen)")
        try pictures.shootPortraitSchemes("organized-recipe")

        try verifyAfterRelaunch(journey) {
            journey.openTab(JourneyCopy.recipesTab)
            XCTAssertTrue(
                journey.element(JourneyID.recipesRow, labelContaining: toast).waitForExistence(timeout: JourneyApp.networkTimeout),
                "My Recipes doesn't list both recipes before filtering. Screen: \(journey.screen)"
            )
            journey.tap(JourneyID.recipesFilter)
            let has = journey.element(JourneyID.filterHas, labelContaining: tag)
            XCTAssertTrue(has.waitForExistence(timeout: JourneyApp.networkTimeout), "Filter doesn't offer the tag. Screen: \(journey.screen)")
            has.tap()
            assertNamesRunBehindTheButton(journey)
            try pictures.shootPortraitSchemes("filter")
            journey.tap(JourneyID.filterShow)
            // The sheet has gone once the list behind it can be tapped; only then does a missing row mean anything.
            XCTAssertTrue(
                journey.element(JourneyID.recipesRow, labelContaining: soup).wait(for: \.isHittable, toEqual: true, timeout: JourneyApp.interactionTimeout),
                "The recipe with the tag isn't listed after Filter closes. Screen: \(journey.screen)"
            )
            XCTAssertTrue(
                journey.element(JourneyID.recipesRow, labelContaining: toast).waitForNonExistence(timeout: JourneyApp.interactionTimeout),
                "A recipe without the tag still shows. Screen: \(journey.screen)"
            )
            try pictures.shootPortraitSchemes("filtered-recipes")
        }

        // UI: at the largest text size names wrap, and every part of filtering and organizing stays reachable.
        journey.useLargestAccessibilityTextOnNextLaunch()
        try verifyAfterRelaunch(journey) {
            journey.openTab(JourneyCopy.recipesTab)
            journey.tap(JourneyID.recipesFilter)
            let has = journey.element(JourneyID.filterHas, labelContaining: tag)
            XCTAssertTrue(has.waitForExistence(timeout: JourneyApp.networkTimeout), "Filter doesn't offer the tag at the largest text size. Screen: \(journey.screen)")
            journey.swipeUpUntilHittable(has)
            XCTAssertTrue(has.isHittable, "The tag can't be tapped at the largest text size. Screen: \(journey.screen)")
            XCTAssertTrue(journey.element(JourneyID.filterShow).isHittable, "The button that shows the list can't be tapped at the largest text size.")
            JourneyTruncation.assertNone(journey, on: "Filter at the largest text size")
            assertNamesRunBehindTheButton(journey)
            try pictures.shootPortraitSchemes("filter-largest-text")
            has.tap()
            journey.tap(JourneyID.filterShow)
            let row = journey.element(JourneyID.recipesRow, labelContaining: soup)
            XCTAssertTrue(row.waitForExistence(timeout: JourneyApp.interactionTimeout), "The filtered list doesn't show the recipe at the largest text size. Screen: \(journey.screen)")
            journey.swipeUpUntilHittable(row)
            try pictures.shootPortraitSchemes("filtered-recipes-largest-text")
            row.tap()
            let line = journey.element(JourneyID.recipeDetailOrganizers, labelContaining: tag)
            XCTAssertTrue(line.waitForExistence(timeout: JourneyApp.networkTimeout), "The recipe page doesn't show its tag at the largest text size. Screen: \(journey.screen)")
            journey.scrollClearOfBars(line)
            XCTAssertTrue(line.isHittable, "The recipe's tags can't be scrolled into view at the largest text size. Screen: \(journey.screen)")
            try pictures.shootPortraitSchemes("organized-recipe-largest-text")
            journey.tap(JourneyID.recipeDetailActions)
            journey.tap(JourneyID.recipeDetailOrganize)
            // UI: with a name typed, Add stands under the field instead of squeezing it.
            journey.enterText("Quick", into: JourneyID.organizeTagField)
            try pictures.shootPortraitSchemes("organize-largest-text")
            journey.tap(JourneyID.organizeCancel)
        }
    }

    /// So the picture that follows shows what a name looks like where the button floats over it.
    private func assertNamesRunBehindTheButton(_ journey: JourneyApp, line: UInt = #line) {
        let button = journey.element(JourneyID.filterShow).frame
        let rows = journey.app.descendants(matching: .any).matching(identifier: JourneyID.filterHas).allElementsBoundByIndex
        XCTAssertTrue(rows.contains { $0.frame.intersects(button) }, "No name runs behind the button that shows the list. Screen: \(journey.screen)", line: line)
    }
}
