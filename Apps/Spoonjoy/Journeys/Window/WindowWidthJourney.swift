import SpoonjoyCore
import XCTest

/// Making an iPad's window narrower and wider again keeps what the cook was doing, as folding an iPhone Duo does
/// (DuoFoldKeepsWorkJourney): the narrow window has the phone's layout. The window is dragged by its corner, as a person
/// does. It has a target of its own because only an iPad can run it: the one in the Parity capture job.
@MainActor
final class WindowWidthJourney: JourneyTestCase {
    /// A long recipe is scrolled to its ninth step; then the editor holds a rewritten step, not saved, with the caret in it.
    func testAnotherWidthKeepsTheRecipeAndTheEditorJourney() async throws {
        let account = try JourneyAccounts.account(1)
        let token = try JourneyAccounts.runToken()
        let typedStep = "Butter the tin after the resize."
        let qa = try await JourneyQAClient.signIn(account)
        let recipeID = try await qa.createRecipe(title: "Journey \(token) Window", steps: JourneyRecipes.filoSteps)
        let recipeLink = try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)"))
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen. Screen: \(journey.screen)"
        )
        journey.openLink(recipeLink)
        XCTAssertTrue(journey.comesIntoView(journey.element(JourneyID.recipeDetailCover)), "The link did not open the recipe. Screen: \(journey.screen)")
        let wide = journey.app.frame.width
        XCTAssertGreaterThan(wide, 940, "The window is too narrow for two pages, which take 900 points: the iPad keeps a window's size from run to run.")
        // Short enough that the corner stays clear of the keyboard.
        dragCorner(journey, by: CGVector(dx: 0, dy: 730 - journey.app.frame.height))

        // Wider than it is tall, and at least 900 points wide, the window lays the recipe open as two pages; narrow, it has the phone's one page.
        let wideStep = journey.element(JourneyID.recipeSpreadStep(9))
        journey.scrollRecipe(to: wideStep, on: journey.element(JourneyID.recipeSpreadMethodPage))
        // The two pages start below the bar. The one page runs under it, up to the window's top.
        let belowTheBar = { @MainActor in journey.app.navigationBars.firstMatch.frame.maxY }
        let place = journey.place(of: wideStep, below: belowTheBar())
        XCTAssertLessThan(abs(place), 1, "Step 9, at \(wideStep.frame), was not dragged to the top of its page. Screen: \(journey.screen)")
        resize(journey, to: 400)
        XCTAssertTrue(journey.comesIntoView(journey.element(JourneyID.recipeDetailStep(9))), "In a narrower window, step 9 is not in view. Screen: \(journey.screen)")
        journey.assertPlaceKept(journey.element(JourneyID.recipeDetailStep(9)), below: { journey.app.frame.minY }, at: place, after: "narrowing the window")
        journey.attachScreenshot(named: "window-scroll-1-narrow", to: self, wholeScreen: true)
        resize(journey, to: wide)
        XCTAssertTrue(journey.comesIntoView(wideStep), "In a wider window, step 9 is not in view. Screen: \(journey.screen)")
        journey.assertPlaceKept(wideStep, below: belowTheBar, at: place, after: "widening the window")
        journey.attachScreenshot(named: "window-scroll-2-wide-again", to: self, wholeScreen: true)

        journey.tap(JourneyID.recipeDetailActions)
        journey.tap(JourneyID.recipeDetailEdit)
        journey.replaceText(in: JourneyID.editorStepDescription(1), with: typedStep)
        // Typing can leave the box half under the bar, and that is then the place that is kept.
        let below = journey.focusedField(JourneyID.editorStepDescription(1))
            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: 40))
        below.press(forDuration: 0.1, thenDragTo: below.withOffset(CGVector(dx: 0, dy: 60)), withVelocity: .slow, thenHoldForDuration: 0.5)
        journey.assertEditorKept(step: typedStep, after: "scrolling the step into view")
        resize(journey, to: 400)
        journey.assertEditorKept(step: typedStep, after: "narrowing the window")
        journey.attachScreenshot(named: "window-editor-1-narrow", to: self, wholeScreen: true)
        resize(journey, to: wide)
        journey.assertEditorKept(step: typedStep, after: "widening the window")
        journey.attachScreenshot(named: "window-editor-2-wide-again", to: self, wholeScreen: true)

        // Live: the step typed before the window changed is what Save sends.
        journey.saveOpenRecipeEditor()
        verifyAfterRelaunch(journey) {
            journey.openLink(recipeLink)
            XCTAssertTrue(
                journey.element(JourneyID.recipeSpreadStep(1), labelContaining: typedStep).waitForExistence(timeout: JourneyApp.networkTimeout),
                "The recipe does not show the step typed before the window changed. Screen: \(journey.screen)"
            )
        }
    }

    private func resize(_ journey: JourneyApp, to width: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        dragCorner(journey, by: CGVector(dx: width - journey.app.frame.width, dy: 0))
        XCTAssertEqual(journey.app.frame.width, width, accuracy: 40, "The window did not change its width.", file: file, line: line)
    }

    private func dragCorner(_ journey: JourneyApp, by offset: CGVector) {
        let corner = journey.app.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -8, dy: -8))
        corner.press(forDuration: 0.1, thenDragTo: corner.withOffset(offset), withVelocity: .default, thenHoldForDuration: 0.3)
    }
}
