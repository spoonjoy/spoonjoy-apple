import SpoonjoyCore
import XCTest

/// Two recipes in two cookbooks, and Saved is the first page opened on a cold start: it lists both, though account sync
/// sends the cookbooks without their recipes. The rules of the list and what it says before it is known are proved
/// headless in SpoonjoyReinsTests; this proves the app and the real server agree.
@MainActor
final class SavedRecipesJourney: JourneyTestCase {
    func testSavedRecipesJourney() async throws {
        let cook = try JourneyAccounts.account(2)
        let token = try JourneyAccounts.runToken()
        let soup = "Journey \(token) Soup J672"
        let tart = "Journey \(token) Tart J672"
        let qa = try await JourneyQAClient.signIn(cook)
        try await file(soup, inNewCookbook: "Journey \(token) Winter J672", using: qa)
        try await file(tart, inNewCookbook: "Journey \(token) Party J672", using: qa)
        let savedLink = try XCTUnwrap(URL(string: "spoonjoy://saved-recipes"))

        let journey = JourneyApp.launchFresh()
        journey.signIn(as: cook.username, password: cook.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen."
        )

        verifyAfterRelaunch(journey) {
            journey.openLink(savedLink)
            XCTAssertTrue(
                journey.element(JourneyID.recipesRow, labelContaining: tart).waitForExistence(timeout: JourneyApp.networkTimeout),
                "Saved does not list the tart from the second cookbook. Screen: \(journey.screen)"
            )
            XCTAssertTrue(
                journey.element(JourneyID.recipesRow, labelContaining: soup).waitForExistence(timeout: JourneyApp.interactionTimeout),
                "Saved does not list the soup from the first cookbook. Screen: \(journey.screen)"
            )
            journey.attachScreenshot(named: "saved-recipes", to: self)
        }
    }

    private func file(_ title: String, inNewCookbook cookbook: String, using qa: JourneyQAClient) async throws {
        let recipeID = try await qa.createRecipe(title: title, steps: [
            RecipeStepDraft(stepNum: 1, stepTitle: "Cook", description: "Cook it.", duration: nil, ingredients: [], outputStepNums: []),
        ])
        let cookbookID = try await qa.createCookbook(title: cookbook)
        try await qa.addRecipe(recipeID, toCookbook: cookbookID)
    }
}
