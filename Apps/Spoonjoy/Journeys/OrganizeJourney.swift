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
        journey.attachScreenshot(named: "organize-typed", to: self)
        // UI: names typed but not added go along with Save.
        journey.tap(JourneyID.organizeSave)
        XCTAssertTrue(
            journey.element(JourneyID.recipeDetailOrganizers, labelContaining: tag).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "The recipe page doesn't show its new tag. Screen: \(journey.screen)"
        )
        journey.attachScreenshot(named: "organize-recipe-page", to: self)
        let stored = try await qa.organizerNames(on: soupID, waitingFor: [tag, category])
        XCTAssertEqual(stored, [tag, category])

        verifyAfterRelaunch(journey) {
            journey.openTab(JourneyCopy.recipesTab)
            XCTAssertTrue(
                journey.element(JourneyID.recipesRow, labelContaining: toast).waitForExistence(timeout: JourneyApp.networkTimeout),
                "My Recipes doesn't list both recipes before filtering. Screen: \(journey.screen)"
            )
            journey.tap(JourneyID.recipesFilter)
            let has = journey.element(JourneyID.filterHas, labelContaining: tag)
            XCTAssertTrue(has.waitForExistence(timeout: JourneyApp.networkTimeout), "Filter doesn't offer the tag. Screen: \(journey.screen)")
            has.tap()
            journey.attachScreenshot(named: "organize-filter", to: self)
            journey.tap(JourneyID.filterShow)
            XCTAssertTrue(
                journey.element(JourneyID.recipesRow, labelContaining: toast).waitForNonExistence(timeout: JourneyApp.interactionTimeout),
                "A recipe without the tag still shows. Screen: \(journey.screen)"
            )
            XCTAssertTrue(journey.element(JourneyID.recipesRow, labelContaining: soup).exists, "The recipe with the tag is gone. Screen: \(journey.screen)")
            journey.attachScreenshot(named: "organize-filtered", to: self)
        }
    }
}
