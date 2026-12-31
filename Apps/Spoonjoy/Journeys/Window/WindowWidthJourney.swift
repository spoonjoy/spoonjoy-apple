import SpoonjoyCore
import XCTest

/// Making an iPad's window narrower and wider again keeps what the cook was doing, as folding an iPhone Duo does
/// (DuoFoldKeepsWorkJourney): the narrow window has the phone's layout. The window is dragged by its corner, as a person
/// does. It has a target of its own because only an iPad can run it: the one in the Parity capture job. Pulling a page
/// down in the iPad's wide layout is here for the same reason.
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
        XCTAssertGreaterThan(wide, 600, "The window is narrow already: the iPad keeps a window's size from run to run.")
        // Short enough that the corner stays clear of the keyboard.
        dragCorner(journey, by: CGVector(dx: 0, dy: 730 - journey.app.frame.height))

        let step = journey.element(JourneyID.recipeDetailStep(9))
        journey.scrollRecipe(to: step)
        resize(journey, to: 400)
        XCTAssertTrue(journey.comesIntoView(step), "In a narrower window, step 9 is not in view. Screen: \(journey.screen)")
        journey.attachScreenshot(named: "window-scroll-1-narrow", to: self, wholeScreen: true)
        resize(journey, to: wide)
        XCTAssertTrue(journey.comesIntoView(step), "In a wider window, step 9 is not in view. Screen: \(journey.screen)")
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
                journey.element(JourneyID.recipeDetailStep(1), descendantLabelContaining: typedStep).waitForExistence(timeout: JourneyApp.networkTimeout),
                "The recipe does not show the step typed before the window changed. Screen: \(journey.screen)"
            )
        }
    }

    /// In the wide layout, pulling down on My Recipes and on the Shopping List brings in what was added on another
    /// device (#971).
    func testAPullShowsWhatChangedElsewhereInTheWideLayoutJourney() async throws {
        let account = try JourneyAccounts.account(1)
        let token = try JourneyAccounts.runToken()
        let firstRecipe = "Journey \(token) Pull Pasta"
        let addedRecipe = "Journey \(token) Pull Filo"
        let firstItem = "Journey\(token)capers"
        let addedItem = "Journey\(token)anchovies"
        let shoppingLink = try XCTUnwrap(URL(string: "spoonjoy://shopping-list"))
        let qa = try await JourneyQAClient.signIn(account)
        // Two, because the Kitchen offers See all only for the recipes below its lead.
        _ = try await qa.createRecipe(title: "Journey \(token) Pull Chickpeas", steps: JourneyRecipes.chickpeasSteps)
        _ = try await qa.createRecipe(title: firstRecipe, steps: JourneyRecipes.pastaSteps)
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        let seeAll = journey.element(JourneyID.kitchenSeeAllRecipes)
        XCTAssertTrue(
            seeAll.waitForExistence(timeout: JourneyApp.networkTimeout),
            "The Kitchen does not show the account's recipes. Screen: \(journey.screen)"
        )
        XCTAssertGreaterThan(journey.app.frame.width, 600, "The window is narrow, so this is not the wide layout.")

        journey.scrollClearOfBars(seeAll)
        seeAll.tap()
        XCTAssertTrue(
            journey.element(JourneyID.recipesRow, labelContaining: firstRecipe).waitForExistence(timeout: JourneyApp.networkTimeout),
            "See all did not open My Recipes. Screen: \(journey.screen)"
        )
        _ = try await qa.createRecipe(title: addedRecipe, steps: JourneyRecipes.filoSteps)
        journey.assertPullingDownShows(journey.element(JourneyID.recipesRow, labelContaining: addedRecipe), on: "My Recipes")
        journey.attachScreenshot(named: "pull-1-my-recipes-wide", to: self)

        // The link starts the app again, and the first item on screen means the sync that start runs is over.
        try await qa.addShoppingItem(name: firstItem, quantity: 1, unit: "jar")
        journey.openLink(shoppingLink)
        XCTAssertTrue(
            journey.shoppingRow(named: firstItem).waitForExistence(timeout: JourneyApp.networkTimeout),
            "The Shopping List does not show the account's item. Screen: \(journey.screen)"
        )
        try await qa.addShoppingItem(name: addedItem, quantity: 1, unit: "tin")
        journey.assertPullingDownShows(journey.shoppingRow(named: addedItem), on: "the Shopping List")
        journey.attachScreenshot(named: "pull-2-shopping-list-wide", to: self)

        verifyAfterRelaunch(journey) {
            journey.openLink(shoppingLink)
            XCTAssertTrue(
                journey.shoppingRow(named: addedItem).waitForExistence(timeout: JourneyApp.networkTimeout),
                "The Shopping List lost the item the pull brought in. Screen: \(journey.screen)"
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
