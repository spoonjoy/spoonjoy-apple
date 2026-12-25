import OuroHXTesting
import SpoonjoyCore
import XCTest

/// Two people on two iPhones at once, each signed in to a QA account of their own. Phone A is the chef whose recipe it
/// is; phone B is the cook who opens it, logs that they cooked it and leaves a note. The chef then has to find that
/// cook on their own phone. The Two phones job runs both tests together (`.github/workflows/two-phones.yml`), and
/// `OuroPhone` carries what one phone has to tell the other. No push is checked: a GitHub runner's simulators can't get one.
@MainActor
final class TwoPhonesJourney: JourneyTestCase {
    private static let recipeSignal = "recipe"
    private static let cookedSignal = "cooked"
    private static let note = "Added capers and a little more lemon."
    /// Each phone signs in at its own pace, and on a busy runner one can be minutes behind the other.
    private static let otherPhoneTimeout: TimeInterval = 480

    /// Phone A.
    func testChefSeesTheCookJourney() async throws {
        let phone = try OuroPhone(self)
        let chef = try JourneyAccounts.account(1)
        let cook = try JourneyAccounts.account(2)
        let recipeID = try await JourneyQAClient.signIn(chef).createRecipe(
            title: JourneyRecipes.pastaTitle,
            description: JourneyRecipes.pastaDescription,
            servings: "4",
            steps: JourneyRecipes.pastaSteps
        )
        let journey = signIn(as: chef)
        journey.openTab(JourneyCopy.recipesTab)
        journey.openRecipe(titled: JourneyRecipes.pastaTitle, from: JourneyID.recipesRow)
        XCTAssertFalse(journey.copy(JourneyCopy.cooked(by: cook.username)).exists, "The recipe shows a cook before anyone cooked it.")
        journey.goBack()
        try phone.post(Self.recipeSignal, recipeID)

        _ = try phone.wait(for: Self.cookedSignal, timeout: Self.otherPhoneTimeout)
        journey.openRecipe(titled: JourneyRecipes.pastaTitle, from: JourneyID.recipesRow)
        assertShowsTheCook(by: cook, in: journey)
        phone.shot("chef-sees-the-cook")

        verifyAfterRelaunch(journey) {
            journey.openTab(JourneyCopy.recipesTab)
            journey.openRecipe(titled: JourneyRecipes.pastaTitle, from: JourneyID.recipesRow)
            assertShowsTheCook(by: cook, in: journey)
        }
    }

    /// Phone B.
    func testCookLogsTheChefsRecipeJourney() async throws {
        let phone = try OuroPhone(self)
        let cook = try JourneyAccounts.account(2)
        let journey = signIn(as: cook)
        let recipeID = try phone.wait(for: Self.recipeSignal, timeout: Self.otherPhoneTimeout)
        let recipeLink = try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)"))
        journey.openLink(recipeLink)
        XCTAssertTrue(
            journey.element(JourneyID.recipeDetailTitle).waitForExistence(timeout: JourneyApp.networkTimeout),
            "\(recipeLink) did not open the chef's recipe. Screen: \(journey.screen)"
        )

        let start = journey.element(JourneyID.cookLogStart)
        XCTAssertTrue(start.waitForExistence(timeout: JourneyApp.networkTimeout), "The recipe has no way to log a cook. Screen: \(journey.screen)")
        journey.scrollClearOfBars(start)
        start.tap()
        journey.enterText(Self.note, into: JourneyID.cookLogNote)
        let save = journey.element(JourneyID.cookLogSave)
        journey.scrollClearOfBars(save)
        save.tap()
        assertShowsTheCook(by: cook, in: journey)
        phone.shot("cook-logged")

        // The app shows a cook before the server has it, so the chef's phone is told only once QA holds it.
        let chefs = try await JourneyQAClient.signIn(cook).cooks(of: recipeID, waitingFor: cook.username)
        XCTAssertEqual(chefs, [cook.username], "QA should hold one cook of the recipe.")
        try phone.post(Self.cookedSignal)

        verifyAfterRelaunch(journey) {
            journey.openLink(recipeLink)
            assertShowsTheCook(by: cook, in: journey)
        }
    }

    private func signIn(as account: JourneyAccount) -> JourneyApp {
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen. Screen: \(journey.screen)"
        )
        return journey
    }

    /// Who cooked it and what they wrote, scrolled into view as a person would.
    private func assertShowsTheCook(by cook: JourneyAccount, in journey: JourneyApp) {
        let line = journey.copy(JourneyCopy.cooked(by: cook.username))
        XCTAssertTrue(line.waitForExistence(timeout: JourneyApp.networkTimeout), "The recipe does not say \(cook.username) cooked it. Screen: \(journey.screen)")
        journey.scrollClearOfBars(line)
        XCTAssertTrue(line.isHittable, "The cook is on the page but can't be scrolled into view. Screen: \(journey.screen)")
        XCTAssertTrue(journey.copy(Self.note).exists, "The cook's note is missing. Screen: \(journey.screen)")
    }
}
