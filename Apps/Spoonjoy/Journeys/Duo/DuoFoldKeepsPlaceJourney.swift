import SpoonjoyCore
import XCTest

/// Opening or shutting the iPhone Duo keeps the cook's place on the pages that read as one column closed and as two
/// pages open: the caret, the words and the results in Search, and the recipe they had scrolled to in a cookbook.
///
/// XCTest runs the target's classes in name order, so this runs before DuoJourney, which turns the Duo. It shares its
/// account with DuoFoldKeepsWorkJourney.
@MainActor
final class DuoFoldKeepsPlaceJourney: JourneyTestCase {
    /// The recipe scrolled to is the eighth in the book, whichever end the book starts from: a row's label begins with its
    /// place. It is out of sight from the top. Closed, the cover is above it, and open it isn't, so a page that only came back
    /// as far down as before would be past it.
    private static let bookLength = 17
    private static let recipeLabel = NSPredicate(format: "label BEGINSWITH %@", "8. Fold Plate")

    override func setUpWithError() throws {
        try super.setUpWithError()
        executionTimeAllowance = 900
    }

    /// A search is typed on the closed Duo and the caret is still in its field.
    func testFoldKeepsTheSearchJourney() async throws {
        let account = try JourneyAccounts.account(3)
        let token = try JourneyAccounts.runToken()
        let title = "Journey \(token) Fold Search"
        let qa = try await JourneyQAClient.signIn(account)
        _ = try await qa.createRecipe(title: title, steps: Self.oneStep)
        let journey = try await signedInOnTheClosedDuo(account)

        journey.openSearch()
        journey.search(for: token)
        let result = journey.element(JourneyID.searchResult, labelContaining: title)
        XCTAssertTrue(
            result.waitForExistence(timeout: JourneyApp.networkTimeout),
            "Searching for \(token) does not list \(title). Screen: \(journey.screen)"
        )
        let tabField = journey.app.searchFields.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        XCTAssertTrue(
            tabField.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "The closed Duo's search field has no caret to keep. Screen: \(journey.screen)"
        )
        try capture("fold-search-1-closed")

        // UI: opened, the words are in the left page's field with the caret, and their results are listed.
        try DuoHinge.set(.open)
        try capture("fold-search-2-opened")
        journey.assertFieldValue(JourneyID.searchField, equals: token)
        XCTAssertTrue(
            result.waitForExistence(timeout: JourneyApp.networkTimeout),
            "After opening the Duo, the search's results are gone. Screen: \(journey.screen)"
        )
        XCTAssertTrue(
            journey.focusedField(JourneyID.searchField).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "After opening the Duo, the search field lost the caret. Screen: \(journey.screen)"
        )

        let pageField = journey.focusedField(JourneyID.searchField)
        assertTypingGoesOn(journey, in: pageField, after: token, when: "After opening the Duo")

        // UI: turned upright, one page again, the bar's field has them; turned on, the page's own has them back. The turn is
        // finished before anything is checked, so a failure leaves the Duo held as the next journey expects.
        try DuoHinge.rotateRight()
        let uprightText = text(in: tabField)
        try capture("fold-search-2b-turned-upright")
        try DuoHinge.rotateRight()
        let turnedOnText = text(in: pageField)
        try capture("fold-search-2c-turned-on")
        try DuoHinge.rotateRight()
        try DuoHinge.rotateRight()
        XCTAssertEqual(uprightText, token, "Turning the open Duo upright lost the caret or what was typed. Screen: \(journey.screen)")
        XCTAssertEqual(turnedOnText, token, "Turning the open Duo sideways lost the caret or what was typed. Screen: \(journey.screen)")

        assertTypingGoesOn(journey, in: pageField, after: token, when: "After turning the open Duo all the way round")
        try capture("fold-search-2d-typed-on")

        // UI: shut again, the same in the Search tab's field.
        try DuoHinge.set(.closed)
        try capture("fold-search-3-closed-again")
        XCTAssertTrue(
            result.waitForExistence(timeout: JourneyApp.networkTimeout),
            "After shutting the Duo, the search's results are gone. Screen: \(journey.screen)"
        )
        XCTAssertTrue(
            tabField.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "After shutting the Duo, the search field lost the caret. Screen: \(journey.screen)"
        )
        XCTAssertEqual(
            tabField.value as? String, token,
            "After shutting the Duo, the search field does not hold what was typed. Screen: \(journey.screen)"
        )
        assertTypingGoesOn(journey, in: tabField, after: token, when: "After shutting the Duo")

        try assertTheCaretStaysInsideTheWords(journey, from: pageField, to: tabField, words: token)
        XCTAssertTrue(
            result.waitForExistence(timeout: JourneyApp.networkTimeout),
            "With the words as they were on the open Duo, the search's results are gone. Screen: \(journey.screen)"
        )

        // UI: with the Duo already open, Search puts the caret in its empty field, opened by its link or from the sidebar.
        try openTheKitchen(journey, leaving: pageField)
        journey.openLink(try XCTUnwrap(URL(string: "spoonjoy://search")))
        XCTAssertTrue(
            pageField.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Search opened by its link on the open Duo has no caret in its field. Screen: \(journey.screen)"
        )
        try openTheKitchen(journey, leaving: pageField)
        chooseSearchInTheSidebar(journey)
        try capture("fold-search-4-from-the-sidebar")
        XCTAssertTrue(
            pageField.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Search chosen in the sidebar did not put the caret in its field. Screen: \(journey.screen)"
        )
        try DuoHinge.set(.closed)

        // The recipe is still found after a cold start.
        let searchLink = try XCTUnwrap(URL(string: "spoonjoy://search?q=\(token)"))
        verifyAfterRelaunch(journey) {
            journey.openLink(searchLink)
            XCTAssertTrue(
                result.waitForExistence(timeout: JourneyApp.networkTimeout),
                "After a relaunch, searching for \(token) does not list \(title). Screen: \(journey.screen)"
            )
        }
    }

    /// A long cookbook is scrolled to its eighth recipe.
    func testFoldKeepsTheCookbooksScrollPlaceJourney() async throws {
        let account = try JourneyAccounts.account(3)
        let token = try JourneyAccounts.runToken()
        let qa = try await JourneyQAClient.signIn(account)
        let cookbookID = try await qa.createCookbook(title: "Journey \(token) Fold Book")
        try await Self.fill(cookbookID, from: 1, with: qa)
        let journey = try await signedInOnTheClosedDuo(account)

        let cookbookLink = try XCTUnwrap(URL(string: "spoonjoy://cookbooks/\(cookbookID)"))
        journey.openLink(cookbookLink)
        let cover = journey.element(JourneyID.cookbookDetailHero)
        XCTAssertTrue(journey.comesIntoView(cover), "The cookbook did not open at its cover. Screen: \(journey.screen)")
        let row = journey.app.buttons.matching(Self.recipeLabel).firstMatch
        XCTAssertFalse(row.isHittable, "The eighth recipe shows without scrolling, so its place proves nothing. Screen: \(journey.screen)")
        drag(journey, until: row, dragsLeft: 16)
        XCTAssertTrue(row.isHittable, "The eighth recipe did not scroll into view. Screen: \(journey.screen)")
        bringNearTheTop(row, in: journey)
        XCTAssertEqual(journey.app.state, .runningForeground, "Dragging the recipe up left Spoonjoy. Screen: \(journey.screen)")
        XCTAssertTrue(row.isHittable, "The eighth recipe left the screen. Screen: \(journey.screen)")
        try capture("fold-cookbook-1-closed")

        // UI: opened, the contents on the right page show that recipe.
        try DuoHinge.set(.open)
        try capture("fold-cookbook-2-opened")
        XCTAssertTrue(
            journey.comesIntoView(row),
            "After opening the Duo, the eighth recipe is not in view. Screen: \(journey.screen)"
        )

        // UI: shut again, the page is on that recipe, not back at the cover.
        try DuoHinge.set(.closed)
        try capture("fold-cookbook-3-closed-again")
        XCTAssertTrue(
            journey.comesIntoView(row),
            "After shutting the Duo, the eighth recipe is not in view. Screen: \(journey.screen)"
        )

        // UI: the recipe is opened and left with Back, and the Duo opened before anything is scrolled: still that recipe.
        row.tap()
        XCTAssertTrue(
            journey.element(JourneyID.recipeDetailTitle).waitForExistence(timeout: JourneyApp.networkTimeout),
            "The eighth recipe did not open. Screen: \(journey.screen)"
        )
        journey.goBack()
        XCTAssertTrue(journey.comesIntoView(row), "Back from the recipe, the eighth recipe is not in view. Screen: \(journey.screen)")
        try DuoHinge.set(.open)
        try capture("fold-cookbook-4-opened-after-back")
        XCTAssertTrue(
            journey.comesIntoView(row),
            "After Back and opening the Duo, the eighth recipe is not in view. Screen: \(journey.screen)"
        )
        try DuoHinge.set(.closed)

        // A cold start is a new visit: the cookbook opens at its cover.
        verifyAfterRelaunch(journey) {
            journey.openLink(cookbookLink)
            XCTAssertTrue(
                journey.comesIntoView(cover),
                "After a relaunch, the cookbook does not open at its cover. Screen: \(journey.screen)"
            )
        }
    }

    private static let oneStep = [
        RecipeStepDraft(
            stepNum: 1,
            stepTitle: "Toast",
            description: "Toast the bread.",
            duration: nil,
            ingredients: [RecipeIngredientDraft(quantity: 1, unit: "slice", name: "bread")],
            outputStepNums: []
        )
    ]

    /// Adds the recipes "Fold Plate 01" to "Fold Plate 17" to the cookbook, in that order.
    private static func fill(_ cookbookID: String, from number: Int, with qa: JourneyQAClient) async throws {
        guard number <= bookLength else {
            return
        }
        let recipeID = try await qa.createRecipe(title: "Fold Plate \(number < 10 ? "0" : "")\(number)", steps: oneStep)
        try await qa.addRecipe(recipeID, toCookbook: cookbookID)
        try await fill(cookbookID, from: number + 1, with: qa)
    }

    /// What a field with the caret holds, or nil if none has it.
    private func text(in focusedField: XCUIElement) -> String? {
        focusedField.waitForExistence(timeout: JourneyApp.interactionTimeout) ? focusedField.value as? String : nil
    }

    /// Opens the Duo, puts the caret inside the words, and types a digit after each move: every one lands behind the last.
    /// Turning on and shutting the Duo held upright both close a system search field, which says its caret is at the start as
    /// it goes. Shutting it held sideways closes the page's own field, which doesn't, so that alone proves nothing.
    /// Opening it closes the Search tab's search before the page's own field is drawn.
    /// Ends with the Duo open and the words as they were.
    private func assertTheCaretStaysInsideTheWords(
        _ journey: JourneyApp, from pageField: XCUIElement, to barField: XCUIElement, words: String
    ) throws {
        try DuoHinge.set(.open)
        XCTAssertTrue(
            pageField.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Opened again, the Duo's search field has no caret to move. Screen: \(journey.screen)"
        )
        pageField.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        pageField.typeText("1")
        journey.assertValue(of: pageField, equals: "1" + words, "A tap did not put the caret in front of the words, so its place proves nothing. Screen: \(journey.screen)", file: #filePath, line: #line)

        // The moves are finished before anything is checked, so a failure leaves the Duo held as the next journey expects.
        try DuoHinge.rotateRight()
        let upright = textAfterTyping("2", in: barField, expecting: "12" + words)
        try DuoHinge.rotateRight()
        let turnedOn = textAfterTyping("3", in: pageField, expecting: "123" + words)
        try capture("fold-search-3b-caret-inside-turned-on")
        try DuoHinge.rotateRight()
        try DuoHinge.set(.closed)
        try DuoHinge.rotateRight()
        let shut = textAfterTyping("4", in: barField, expecting: "1234" + words)
        try capture("fold-search-3c-caret-inside-shut")
        try DuoHinge.set(.open)
        let opened = textAfterTyping("5", in: pageField, expecting: "12345" + words)
        try capture("fold-search-3d-caret-inside-opened")
        XCTAssertEqual(upright, "12" + words, "Turning the open Duo upright moved the caret. Screen: \(journey.screen)")
        XCTAssertEqual(turnedOn, "123" + words, "Turning the open Duo sideways moved the caret. Screen: \(journey.screen)")
        XCTAssertEqual(shut, "1234" + words, "Shutting the Duo held upright moved the caret. Screen: \(journey.screen)")
        XCTAssertEqual(opened, "12345" + words, "Opening the Duo moved the caret. Screen: \(journey.screen)")

        pageField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5))
        journey.assertValue(of: pageField, equals: words, "The digits typed were not taken away. Screen: \(journey.screen)", file: #filePath, line: #line)
    }

    /// What a field with the caret holds once `text` is typed in it, or nil if none has the caret.
    private func textAfterTyping(_ text: String, in focusedField: XCUIElement, expecting expected: String) -> String? {
        guard focusedField.waitForExistence(timeout: JourneyApp.interactionTimeout) else {
            return nil
        }
        focusedField.typeText(text)
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: focusedField)
        _ = XCTWaiter.wait(for: [settled], timeout: JourneyApp.interactionTimeout)
        return focusedField.value as? String
    }

    /// Types one more letter and takes it away again: it lands after the words, so the caret came back where it was. It used
    /// to come back in front of them.
    private func assertTypingGoesOn(
        _ journey: JourneyApp, in focusedField: XCUIElement, after words: String, when moment: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(
            focusedField.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "\(moment), no search field has the caret. Screen: \(journey.screen)", file: file, line: line
        )
        journey.assertValue(of: focusedField, equals: words, "\(moment), the field with the caret does not hold the words. Screen: \(journey.screen)", file: file, line: line)
        focusedField.typeText("q")
        journey.assertValue(of: focusedField, equals: words + "q", "\(moment), typing does not go on after the words. Screen: \(journey.screen)", file: file, line: line)
        focusedField.typeText(XCUIKeyboardKey.delete.rawValue)
        journey.assertValue(of: focusedField, equals: words, "\(moment), the letter typed was not taken away. Screen: \(journey.screen)", file: file, line: line)
    }

    /// Opens the Kitchen by its link and waits for Search's field to go.
    private func openTheKitchen(_ journey: JourneyApp, leaving searchField: XCUIElement) throws {
        journey.openLink(try XCTUnwrap(URL(string: "spoonjoy://kitchen")))
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "The Kitchen did not open from Search. Screen: \(journey.screen)"
        )
        XCTAssertTrue(
            searchField.waitForNonExistence(timeout: JourneyApp.interactionTimeout),
            "The Kitchen still shows Search's field with the caret. Screen: \(journey.screen)"
        )
    }

    /// Chooses Kitchen Search in the library sidebar. A hidden sidebar is shown first; one already out is left alone, as the
    /// same button would hide it. The account's cookbooks are listed above the row and can push it below the screen.
    private func chooseSearchInTheSidebar(_ journey: JourneyApp) {
        let show = journey.app.buttons.matching(
            NSPredicate(format: "label ENDSWITH[c] %@ AND NOT label BEGINSWITH[c] %@", " sidebar", "hide")
        ).firstMatch
        if show.waitForExistence(timeout: JourneyApp.interactionTimeout) {
            show.tap()
        }
        let addRecipe = journey.app.buttons.matching(NSPredicate(format: "identifier == %@", "sidebar.addRecipe")).firstMatch
        XCTAssertTrue(journey.comesIntoView(addRecipe), "The sidebar did not come out. Screen: \(journey.screen)")
        let row = journey.app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Kitchen Search")).firstMatch
        if !row.isHittable {
            addRecipe.swipeUp()
        }
        XCTAssertTrue(journey.comesIntoView(row), "The sidebar does not list Kitchen Search. Screen: \(journey.screen)")
        row.tap()
    }

    /// Drags the page up a third of the screen at a time until `row` shows. A swipe's fling can carry a row right past.
    private func drag(_ journey: JourneyApp, until row: XCUIElement, dragsLeft: Int) {
        guard !row.isHittable, dragsLeft > 0 else {
            return
        }
        journey.dragUpAThird()
        drag(journey, until: row, dragsLeft: dragsLeft - 1)
    }

    /// What is kept is the top of the screen. A row already near it stays, as a drag that hardly moved would be a tap. One at
    /// the bottom is first brought higher: a drag that starts at the bottom edge goes to the Home Screen.
    private func bringNearTheTop(_ row: XCUIElement, in journey: JourneyApp) {
        guard row.frame.midY > journey.app.frame.height * 0.4 else {
            return
        }
        if row.frame.midY > journey.app.frame.height * 0.75 {
            journey.dragUpAThird()
        }
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: journey.app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)),
            withVelocity: .slow,
            thenHoldForDuration: 0.5
        )
    }

    /// Shuts the Duo and launches the app signed in, as DuoFoldKeepsWorkJourney does.
    private func signedInOnTheClosedDuo(_ account: JourneyAccount) async throws -> JourneyApp {
        try DuoHinge.set(.closed)
        XCUIDevice.shared.orientation = .portrait
        let journey = JourneyApp.launchFresh()
        try DuoHinge.installSession(try await JourneyQAClient.nativeSession(account))
        journey.relaunch()
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "The installed session did not open the kitchen. Screen: \(journey.screen)"
        )
        return journey
    }

    /// Keeps the Mac's screenshots of both Duo displays in the result bundle; the app's own are black once it is open.
    private func capture(_ name: String) throws {
        try DuoHinge.shot(name)
        try DuoHinge.attachShot(name, to: self)
    }
}
