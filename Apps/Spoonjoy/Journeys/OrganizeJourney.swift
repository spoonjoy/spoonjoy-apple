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
        _ = try await qa.createRecipe(title: toast, steps: [step])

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
        journey.openRecipe(titled: soup, from: JourneyID.recipesRow)
        journey.tap(JourneyID.recipeDetailActions)
        journey.tap(JourneyID.recipeDetailOrganize)
        journey.enterText(tag, into: JourneyID.organizeTagField)
        journey.enterText(category, into: JourneyID.organizeCategoryField)
        try pictures.shootPortraitSchemes("organize")
        // UI: names typed but not added go along with Save.
        journey.tap(JourneyID.organizeSave)
        XCTAssertTrue(
            journey.element(JourneyID.recipeDetailOrganizers, labelContaining: tag).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "The recipe page doesn't show its new tag. Screen: \(journey.screen)"
        )
        try pictures.shootPortraitSchemes("organized-recipe")
        let stored = try await qa.organizerNames(on: soupID, waitingFor: [tag, category])
        XCTAssertEqual(stored, [tag, category])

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
            try pictures.shootPortraitSchemes("filter")
            journey.tap(JourneyID.filterShow)
            XCTAssertTrue(
                journey.element(JourneyID.recipesRow, labelContaining: toast).waitForNonExistence(timeout: JourneyApp.interactionTimeout),
                "A recipe without the tag still shows. Screen: \(journey.screen)"
            )
            XCTAssertTrue(journey.element(JourneyID.recipesRow, labelContaining: soup).exists, "The recipe with the tag is gone. Screen: \(journey.screen)")
            try pictures.shootPortraitSchemes("filtered-recipes")
        }

        // UI: at the largest text size the filter's names wrap, and a row and the button that shows the list stay reachable.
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
            try pictures.shootPortraitSchemes("filter-largest-text")
        }
    }
}
