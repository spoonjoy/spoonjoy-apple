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
        try DuoHinge.assertOffTheFold(journey, on: "Sign-in", expecting: FoldEvidence(
            text: [JourneyCopy.signInWelcome],
            controls: [JourneyID.signInIdentifier, JourneyID.signInPassword, JourneyID.passwordSignIn]
        ))
        // Signed in by the Mac, as in DuoJourney: the sign-in form's paste fails on the Duo simulator.
        try DuoHinge.installSession(try await JourneyQAClient.nativeSession(account))
        journey.relaunch()
        try capture.emptyKitchen()
        // UI: held like a book, an empty Kitchen keeps whose kitchen it is and its first-recipe invitation off the fold,
        // as the web does (spoonjoy-apple#654); the invitation's line and Import ran across it.
        try DuoHinge.assertOffTheFold(journey, on: "The empty Kitchen", expecting: FoldEvidence(
            text: [JourneyCopy.kitchenTitle, JourneyCopy.kitchenEmptyTitle],
            controls: [JourneyID.kitchenEmptyHeroCreate, JourneyID.kitchenEmptyHeroImport]
        ))

        let kitchen = try await ParityCapture.seed(account)
        // The kitchen QA now holds reaches the app on a cold start.
        try verifyAfterRelaunch(journey) {
            try capture.kitchen()
        }
        // UI: held like a book, the Kitchen keeps its header, its dish on the counter and its shelves off the fold, as
        // the web does (spoonjoy-apple#654); the counter card and its title ran across it.
        try DuoHinge.assertOffTheFold(journey, on: "The Kitchen", expecting: FoldEvidence(
            text: [JourneyCopy.kitchenTitle, ParityCapture.soupTitle],
            controls: [JourneyID.kitchenRecipeCook, JourneyID.kitchenRecipeOpen]
        ))
        try capture.recipes()
        try capture.recipe(kitchen)
        try capture.recipeChecked(kitchen)
        try capture.shopping()
        try capture.plan()
        try capture.cookbooks()
        try capture.cookbook(kitchen)
        // UI: held like a book, a cookbook keeps its cover and its contents off the fold, as the web does
        // (spoonjoy-apple#654); the cover and the contents' rows ran across it.
        try DuoHinge.assertOffTheFold(journey, on: "A cookbook", expecting: FoldEvidence(
            text: [ParityCapture.cookbookTitle, ParityCapture.recipeTitle],
            controls: [JourneyID.cookbookRecipeRemove]
        ))
        try capture.chef(kitchen)
        // UI: held like a book, a chef's page keeps its header and its shelves off the fold, as the web does
        // (spoonjoy-apple#654); the handle and Edit Profile ran across it.
        try DuoHinge.assertOffTheFold(journey, on: "A chef's page", expecting: FoldEvidence(
            text: [JourneyCopy.chefEyebrow, ParityCapture.soupTitle],
            controls: [JourneyID.profileEdit, JourneyID.profileKitchenVisitors]
        ))
        try capture.search()
        // UI: held like a book, Search keeps its field, its scopes and its results off the fold, as the web does
        // (spoonjoy-apple#654); all three ran across it.
        // QA's search covers every kitchen, so other cooks' lemon recipes can push the seeded one below the screen: the
        // results' own line and a result stand for them.
        try DuoHinge.assertOffTheFold(journey, on: "Search", expecting: FoldEvidence(
            text: [ParityCapture.searchResultsLine],
            controls: [JourneyID.searchField, JourneyID.searchScopes, JourneyID.searchResult]
        ))
        // UI: every scope is read whole. "Shopping" was cut to "Shoppi…" while they sat on the narrower right page.
        try JourneyTruncation.assertSegmentsWhole(
            journey, in: JourneyID.searchScopes, labels: JourneyCopy.searchScopes, on: "Search on the open Duo"
        )
        // UI: opened from another page without a query, Search has one field, the page's own, with the caret in it.
        journey.openLink(try XCTUnwrap(URL(string: "spoonjoy://kitchen")))
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRecipeCook).waitForExistence(timeout: JourneyApp.networkTimeout),
            "The Kitchen did not open from Search. Screen: \(journey.screen)"
        )
        journey.openLink(try XCTUnwrap(URL(string: "spoonjoy://search")))
        XCTAssertTrue(
            journey.focusedField(JourneyID.searchField).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Search opened without a query did not put the caret in its field. Screen: \(journey.screen)"
        )
        XCTAssertFalse(
            journey.app.searchFields.firstMatch.exists,
            "Search shows the system's field as well as its own. Screen: \(journey.screen)"
        )
        // UI: what is typed on the left page brings its results on the right.
        journey.replaceText(in: JourneyID.searchField, with: ParityCapture.soupTitle)
        let soup = journey.element(JourneyID.searchResult, labelContaining: ParityCapture.soupTitle)
        XCTAssertTrue(
            soup.waitForExistence(timeout: JourneyApp.networkTimeout),
            "Typing \"\(ParityCapture.soupTitle)\" did not list it. Screen: \(journey.screen)"
        )
        XCTAssertGreaterThan(
            soup.frame.minX,
            journey.element(JourneyID.searchField).frame.maxX,
            "Search's results are not on the page to the right of its field. Screen: \(journey.screen)"
        )
        try capture.addToListSheet(kitchen)
        // A relaunch closes the Reminders sheet; cook mode comes last, as it puts the recipe under Cooking now.
        journey.relaunch()
        try capture.cookStep(kitchen)
        try capture.cookFinish()

        // UI: at the largest text size too, every Search scope is read whole and off the fold.
        journey.useLargestAccessibilityTextOnNextLaunch()
        journey.relaunch()
        journey.openLink(try XCTUnwrap(URL(string: "spoonjoy://search?q=lemon")))
        XCTAssertTrue(
            journey.element(JourneyID.searchResult).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Search for lemon lists nothing at the largest text size. Screen: \(journey.screen)"
        )
        try DuoHinge.shot("search-largest-text")
        try DuoHinge.attachShot("search-largest-text", to: self)
        try JourneyTruncation.assertSegmentsWhole(
            journey, in: JourneyID.searchScopes, labels: JourneyCopy.searchScopes, on: "Search on the open Duo at the largest text size"
        )
        try DuoHinge.assertOffTheFold(journey, on: "Search at the largest text size", expecting: FoldEvidence(
            text: [],
            controls: [JourneyID.searchField, JourneyID.searchScopes]
        ))
    }
}
