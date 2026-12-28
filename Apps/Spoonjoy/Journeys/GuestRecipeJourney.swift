import SpoonjoyCore
import XCTest

/// Live journey: a link to a public recipe opens on the iPhone with nobody signed in, QA answers it without an
/// account, the cook started from it survives a relaunch, and signing in from the recipe brings that cook along. What a
/// guest page offers, a private recipe and going offline are proved headless in SpoonjoyReinsTests.
@MainActor
final class GuestRecipeJourney: JourneyTestCase {
    func testGuestReadsCooksAndSignsInJourney() async throws {
        let account = try JourneyAccounts.account(1)
        let chef = try JourneyAccounts.account(2)
        let token = try JourneyAccounts.runToken()
        let title = "Journey \(token) Guest supper"
        let chefQA = try await JourneyQAClient.signIn(chef)
        let recipeID = try await chefQA.createRecipe(
            title: title,
            servings: "2",
            steps: [
                Self.step(1, "Boil the noodles until just tender.", ingredient: "journeynoodles"),
                Self.step(2, "Toss with the sauce and serve hot.", ingredient: "journeysauce")
            ]
        )
        let link = try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)"))
        let journey = JourneyApp.launchFresh()

        // Live: QA shows the recipe to someone with no account, on the page itself rather than behind sign-in.
        journey.openLink(link)
        XCTAssertTrue(
            journey.element(JourneyID.recipeDetailTitle, labelContaining: title).waitForExistence(timeout: JourneyApp.networkTimeout),
            "The link did not open the recipe with nobody signed in. Screen: \(journey.screen)"
        )
        XCTAssertTrue(journey.element(JourneyID.guestSignIn).exists, "The recipe has no sign-in line. Screen: \(journey.screen)")
        journey.attachScreenshot(named: "00-guest-recipe", to: self)

        // UI: the cook starts, and its checked ingredient is still checked after the app is closed.
        journey.tap(JourneyID.recipeDetailCook)
        journey.tap(JourneyID.cookIngredient)
        journey.attachScreenshot(named: "01-guest-cook", to: self)
        verifyAfterRelaunch(journey) {
            XCTAssertTrue(
                journey.element(JourneyID.cookIngredient).waitForExistence(timeout: JourneyApp.networkTimeout),
                "The relaunch did not return to the guest's cook. Screen: \(journey.screen)"
            )
            XCTAssertTrue(
                journey.element(JourneyID.cookIngredient).isSelected,
                "The checked ingredient was lost on relaunch. Screen: \(journey.screen)"
            )
        }

        // Live: signing in from the recipe stays on it, and QA then holds the cook.
        journey.tap(JourneyID.cookClose)
        journey.tap(JourneyID.guestSignIn)
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.guestSignIn).waitForNonExistence(timeout: JourneyApp.networkTimeout),
            "Signing in left the guest's recipe page up. Screen: \(journey.screen)"
        )
        XCTAssertTrue(
            journey.element(JourneyID.recipeDetailTitle, labelContaining: title).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not return to the recipe. Screen: \(journey.screen)"
        )
        let cooking = try await JourneyQAClient.signIn(account).cookingNowRecipeIDs(until: { $0.contains(recipeID) })
        XCTAssertTrue(cooking.contains(recipeID), "QA does not hold the cook started before signing in. Sync: \(journey.syncLog)")
    }

    private static func step(_ number: Int, _ text: String, ingredient: String) -> RecipeStepDraft {
        RecipeStepDraft(
            stepNum: number,
            stepTitle: "Step \(number)",
            description: text,
            duration: nil,
            ingredients: [RecipeIngredientDraft(quantity: 1, unit: "cup", name: ingredient)],
            outputStepNums: []
        )
    }
}
