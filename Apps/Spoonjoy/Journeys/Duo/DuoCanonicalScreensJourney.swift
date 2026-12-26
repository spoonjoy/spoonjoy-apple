import SpoonjoyCore
import XCTest

/// The parity capture on the iPhone Duo, open flat and held sideways like the web's 951 x 669 open Duo: every canonical
/// screen in light and dark (see `ParityCapture`). The open Duo's outer display is off, so the shot that counts is the
/// Mac's screenshot of the inner display, `parity-<screen>-duo-open-<scheme>-inner.png`, saved by the posture driver
/// and kept in the result bundle as well.
///
/// XCTest runs the target's classes in name order, so this runs before DuoJourney, on a Duo no journey has turned yet.
@MainActor
final class DuoCanonicalScreensJourney: JourneyTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        executionTimeAllowance = 1200
    }

    func testCanonicalScreensOnTheOpenDuoJourney() async throws {
        let account = try JourneyAccounts.account(2)
        try DuoHinge.set(.closed)
        XCUIDevice.shared.orientation = .portrait
        try DuoHinge.set(.open)
        let journey = JourneyApp.launchFresh(environment: try DuoHinge.foldEnvironment())
        let capture = ParityCapture(journey: journey, device: "duo-open") { [self] name in
            try DuoHinge.shot(name)
            try DuoHinge.attachShot(name, to: self)
        }

        try capture.signInScreen()
        // UI: held like a book, sign-in keeps its words, fields and buttons off the fold, as the web does
        // (spoonjoy-apple#654); they ran across it, centred on the screen.
        try DuoHinge.assertOffTheFold(journey, on: "Sign-in")
        // Signed in by the Mac, as in DuoJourney: the sign-in form's paste fails on the Duo simulator.
        try DuoHinge.installSession(try await JourneyQAClient.nativeSession(account))
        journey.relaunch()
        try capture.emptyKitchen()
        // UI: held like a book, an empty Kitchen keeps whose kitchen it is and its first-recipe invitation off the fold,
        // as the web does (spoonjoy-apple#654); the invitation's line and Import ran across it.
        try DuoHinge.assertOffTheFold(journey, on: "The empty Kitchen")

        let kitchen = try await ParityCapture.seed(account)
        // The kitchen QA now holds reaches the app on a cold start.
        try verifyAfterRelaunch(journey) {
            try capture.kitchen()
        }
        // UI: held like a book, the Kitchen keeps its header, its dish on the counter and its shelves off the fold, as
        // the web does (spoonjoy-apple#654); the counter card and its title ran across it.
        try DuoHinge.assertOffTheFold(journey, on: "The Kitchen")
        try capture.recipe(kitchen)
        try capture.recipeChecked(kitchen)
        try capture.shopping()
        try capture.cookbooks()
        try capture.cookbook(kitchen)
        // UI: held like a book, a cookbook keeps its cover and its contents off the fold, as the web does
        // (spoonjoy-apple#654); the cover and the contents' rows ran across it.
        try DuoHinge.assertOffTheFold(journey, on: "A cookbook")
        try capture.chef(kitchen)
        // UI: held like a book, a chef's page keeps its header and its shelves off the fold, as the web does
        // (spoonjoy-apple#654); the handle and Edit Profile ran across it.
        try DuoHinge.assertOffTheFold(journey, on: "A chef's page")
        try capture.search()
        try capture.addToListSheet(kitchen)
        // A relaunch closes the Reminders sheet; cook mode comes last, as it puts the recipe under Cooking now.
        journey.relaunch()
        try capture.cookStep(kitchen)
        try capture.cookFinish()
    }
}
