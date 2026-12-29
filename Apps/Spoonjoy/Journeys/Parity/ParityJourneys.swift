import SpoonjoyCore
import XCTest

/// The parity capture on the iPhone and the iPad: every canonical screen in light and dark, kept in the result bundle
/// as `parity-<screen>-<device>-<scheme>` for `scripts/parity-sheet.rb` (see `ParityCapture`). It is its own target,
/// SpoonjoyParityJourneys, which the Parity capture job runs on each device with an account of its own.
@MainActor
final class ParityJourneys: JourneyTestCase {
    /// The iPad capture takes 8 to 10 minutes on a passing run, so it gets 20, as journeys.yml allows. Set here because
    /// the base class's 600 overrides the command line's default allowance (#437).
    override func setUpWithError() throws {
        try super.setUpWithError()
        executionTimeAllowance = 1200
    }

    func testParityScreensJourney() async throws {
        let account = try JourneyAccounts.account(1)
        // Every shot starts upright; on the iPad, ParityCapture turns it on its side for the landscape shot and back.
        ParityCapture.turn(.portrait)
        let journey = JourneyApp.launchFresh()
        let capture = ParityCapture(journey: journey, device: ParityCapture.deviceName) { [self] name in
            // A turned iPad and a second window are shot whole, so the shot shows the screen, not one window.
            journey.attachScreenshot(named: name, to: self, wholeScreen: name.contains("-ipad-landscape-") || name.contains("second-window"))
        }

        try capture.signInScreen()
        try await capture.signInToEmptyKitchen(account)

        let kitchen = try await ParityCapture.seed(account)
        // The kitchen QA now holds reaches the app on a cold start.
        try verifyAfterRelaunch(journey) {
            try capture.kitchen()
        }
        try capture.recipes()
        try capture.recipe(kitchen)
        try capture.recipeChecked(kitchen)
        try capture.shopping()
        try capture.plan()
        try capture.cookbooks()
        try capture.cookbook(kitchen)
        try capture.chef(kitchen)
        try capture.search()
        // The kitchen's other pages, before cook mode, which would put the rice under Cooking now on each of them.
        try capture.everyoneRecipes()
        try capture.savedRecipes()
        try capture.chefs()
        try capture.recipeEditor(kitchen)
        try capture.settings()
        try capture.addToListSheet(kitchen)
        // A relaunch closes the Reminders sheet; cook mode comes last, as it puts the recipe under Cooking now.
        journey.relaunch()
        try capture.cookStep(kitchen)
        try capture.cookJourney()
        try capture.cookFinish()
        // Leaves a second window open.
        try capture.secondWindow(kitchen)
        // Last, as it signs out: the same recipe and cook mode with no account.
        try capture.guestPages(kitchen, on: JourneyApp.launchFresh())
    }
}
