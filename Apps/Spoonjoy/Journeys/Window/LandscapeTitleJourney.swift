import SpoonjoyCore
import XCTest

/// On an iPad held sideways, a page's title starts where the page does (#858: the bar's large title started at the
/// screen's edge, 100 pt and more to the left of the centred page). Runs before `WindowWidthJourney`, which leaves the
/// window short.
@MainActor
final class LandscapeTitleJourney: JourneyTestCase {
    func testLandscapeTitlesStartWhereTheirPagesDoJourney() async throws {
        let account = try JourneyAccounts.account(1)
        let token = try JourneyAccounts.runToken()
        let qa = try await JourneyQAClient.signIn(account)
        // Enough that the list scrolls on a 13" iPad.
        try await qa.createRecipes(20, titled: "Journey \(token) Loaf")
        let onlyMatchWord = "Sardines"
        _ = try await qa.createRecipe(title: "\(onlyMatchWord) \(token)", steps: Array(JourneyRecipes.pastaSteps.prefix(1)))
        // Cookbooks draws its shelf, and Shopping its segments, only with something to show.
        _ = try await qa.createCookbook(title: "Journey \(token) Shelf")
        try await qa.addShoppingItem(name: "Journey \(token) flour", quantity: 1, unit: "cup")

        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen. Screen: \(journey.screen)"
        )
        defer { ParityCapture.turn(.portrait) }

        // Upright, the bar keeps the title.
        let recipes = Page(link: "recipes", title: JourneyCopy.myRecipes, content: JourneyID.recipesRow)
        try open(recipes, in: journey)
        XCTAssertTrue(barTitle(recipes, in: journey).exists, "Upright, the bar does not show \(recipes.title). Screen: \(journey.screen)")
        XCTAssertFalse(heading(recipes, in: journey).exists, "Upright, the page repeats the bar's title. Screen: \(journey.screen)")

        ParityCapture.turn(.landscapeLeft)
        XCTAssertGreaterThan(journey.app.frame.width, journey.app.frame.height, "The iPad did not turn on its side.")
        let cookbooks = Page(link: "cookbooks", title: JourneyCopy.cookbooks, content: JourneyID.cookbookShelf)
        let plan = Page(link: "plan", title: JourneyCopy.planTab, content: JourneyID.planWeek)
        let shopping = Page(link: "shopping-list", title: JourneyCopy.shoppingList, content: JourneyID.shoppingSegments)

        try assertLinesUp(recipes, in: journey, sidebarShown: false, insetAtLeast: 100)
        try assertLinesUp(cookbooks, in: journey, sidebarShown: false, insetAtLeast: 100)
        try assertLinesUp(plan, in: journey, sidebarShown: false, insetAtLeast: 100)
        try assertLinesUp(shopping, in: journey, sidebarShown: false, insetAtLeast: 40)

        try assertLinesUp(recipes, in: journey, sidebarShown: true, insetAtLeast: 200)
        try assertLinesUp(cookbooks, in: journey, sidebarShown: true, insetAtLeast: 200)
        try assertLinesUp(plan, in: journey, sidebarShown: true, insetAtLeast: 200)
        try assertLinesUp(shopping, in: journey, sidebarShown: true, insetAtLeast: 200)

        // The title moves into the bar as the page scrolls, and back out.
        try open(recipes, in: journey)
        journey.setSidebar(shown: false)
        journey.app.swipeUp()
        XCTAssertTrue(
            barTitle(recipes, in: journey).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Scrolled, the bar does not show \(recipes.title). Screen: \(journey.screen)"
        )
        XCTAssertLessThanOrEqual(
            heading(recipes, in: journey).frame.maxY, journey.app.navigationBars.firstMatch.frame.maxY + 1,
            "The bar shows the title while the page still does."
        )
        journey.attachScreenshot(named: "landscape-title-scrolled", to: self, wholeScreen: true)
        journey.app.swipeDown()
        XCTAssertTrue(
            barTitle(recipes, in: journey).waitForNonExistence(timeout: JourneyApp.interactionTimeout),
            "Back at the top, the bar still shows \(recipes.title). Screen: \(journey.screen)"
        )

        // The bar shows no title at rest, and the back button of a page opened from it still has its name.
        journey.element(JourneyID.recipesRow).tap()
        let back = journey.app.navigationBars.buttons[JourneyID.systemBackButton]
        XCTAssertTrue(back.waitForExistence(timeout: JourneyApp.networkTimeout), "The recipe has no back button. Screen: \(journey.screen)")
        XCTAssertEqual(back.label, recipes.title, "The recipe's back button does not name the page it goes back to.")
        back.tap()

        // One recipe is a narrower page, so its title sits further in.
        try open(recipes, in: journey)
        journey.setSidebar(shown: false)
        journey.search(for: onlyMatchWord)
        journey.pressReturn()
        let narrowed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in journey.count(JourneyID.recipesRow) == 1 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [narrowed], timeout: JourneyApp.networkTimeout), .completed, "Searching did not leave one recipe. Screen: \(journey.screen)")
        assertHeadingLinesUp(recipes, in: journey, sidebarShown: false, when: "one-recipe", insetAtLeast: 300)

        // Opened sideways, the title is in place too.
        try verifyAfterRelaunch(journey) {
            try assertLinesUp(cookbooks, in: journey, sidebarShown: false, when: "relaunched", insetAtLeast: 100)
        }
    }

    private struct Page {
        let link: String
        let title: String
        /// The first thing under the title that starts at the page's own edge.
        let content: String
    }

    private func heading(_ page: Page, in journey: JourneyApp) -> XCUIElement {
        journey.element(JourneyID.pageTitle, labelContaining: page.title)
    }

    private func barTitle(_ page: Page, in journey: JourneyApp) -> XCUIElement {
        journey.app.navigationBars.staticTexts[page.title].firstMatch
    }

    private func open(_ page: Page, in journey: JourneyApp, file: StaticString = #filePath, line: UInt = #line) throws {
        journey.openLink(try XCTUnwrap(URL(string: "spoonjoy://\(page.link)")))
        XCTAssertTrue(
            journey.comesIntoView(journey.element(page.content)),
            "\(page.title) did not open. Screen: \(journey.screen)", file: file, line: line
        )
    }

    private func assertLinesUp(
        _ page: Page, in journey: JourneyApp, sidebarShown: Bool, when state: String? = nil, insetAtLeast inset: CGFloat,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        try open(page, in: journey, file: file, line: line)
        // A link starts the app again, with the sidebar as it first opens.
        journey.setSidebar(shown: sidebarShown, file: file, line: line)
        assertHeadingLinesUp(page, in: journey, sidebarShown: sidebarShown, when: state ?? (sidebarShown ? "sidebar-shown" : "sidebar-hidden"), insetAtLeast: inset, file: file, line: line)
    }

    /// The title's left edge is the content's, and `insetAtLeast` from the window's, so a page that fills the window
    /// can't pass by chance.
    private func assertHeadingLinesUp(
        _ page: Page, in journey: JourneyApp, sidebarShown: Bool, when state: String, insetAtLeast inset: CGFloat,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let heading = heading(page, in: journey)
        let content = journey.element(page.content)
        XCTAssertTrue(journey.comesIntoView(heading), "\(page.title) (\(state)) has no heading. Screen: \(journey.screen)", file: file, line: line)
        // The page slides while the sidebar opens or closes.
        let settled = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in abs(heading.frame.minX - content.frame.minX) <= 2 }, object: nil
        )
        _ = XCTWaiter.wait(for: [settled], timeout: JourneyApp.interactionTimeout)
        journey.attachScreenshot(named: "landscape-title-\(page.link)-\(state)", to: self, wholeScreen: true)
        let sidebar = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in journey.sidebarShows == sidebarShown }, object: nil)
        XCTAssertEqual(
            XCTWaiter.wait(for: [sidebar], timeout: JourneyApp.interactionTimeout), .completed,
            "\(page.title) (\(state)): the sidebar is not \(sidebarShown ? "shown" : "hidden"). Screen: \(journey.screen)", file: file, line: line
        )
        XCTAssertEqual(
            heading.frame.minX, content.frame.minX, accuracy: 2,
            "\(page.title) (\(state)) does not start where its page does.", file: file, line: line
        )
        XCTAssertGreaterThan(heading.frame.minX, inset, "\(page.title) (\(state)) fills the window, so this proves nothing.", file: file, line: line)
        XCTAssertFalse(barTitle(page, in: journey).exists, "\(page.title) (\(state)) shows in the bar and the page at once.", file: file, line: line)
    }
}
