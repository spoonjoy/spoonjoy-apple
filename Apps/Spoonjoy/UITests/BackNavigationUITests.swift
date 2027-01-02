import XCTest

/// Back navigation, as a genre: every page opened from another has a back button and goes back with a swipe in from
/// the edge, and every sheet has a close control and goes away with a swipe down. Run on an iPhone (tab bar) and on an
/// iPad (sidebar); on the iPad, Chefs then a chef used to have neither (Ari, 2026-11-05).
@MainActor
final class BackNavigationUITests: XCTestCase {
    private var app: XCUIApplication!
    private var shell: ShellNavigationDriver { ShellNavigationDriver(app: app) }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment[ShellNavigationDriver.fixtureVariable] == "1",
            "Needs the seeded fixture kitchen; run scripts/check-motion.sh."
        )
    }

    /// Opens the app upright. Each check calls it first: setUp is not on the main actor, and the app is.
    private func openApp() {
        XCUIDevice.shared.orientation = .portrait
        app = ShellNavigationDriver.launch()
        // The app reopens on the page the last check left it on, so the checks wait for the shell, not the Kitchen.
        XCTAssertTrue(shell.waitUntil(60) { shell.shellIsUp }, "The app did not open.")
    }

    override func tearDown() async throws {
        try await super.tearDown()
        await MainActor.run {
            app?.terminate()
            app = nil
        }
    }

    /// Walks every kind of pushed page the fixture kitchen has: a recipe from a Kitchen row and from the counter, a
    /// cookbook from the shelf, a recipe from a cookbook, and a chef from Chefs.
    func testEveryPushedPageGoesBackByButtonAndEdgeSwipe() {
        openApp()
        let recipePage = { self.shell.element("recipeDetail.cook") }

        shell.assertGoesBack(
            "Kitchen, then a recipe", from: .kitchen,
            home: { self.shell.element("kitchen.root") },
            // Tomato Toast, updated after the pasta, is on the counter, so the pasta is the Kitchen's row.
            open: { self.shell.text("Lemon Pantry Pasta").firstMatchTap() },
            page: recipePage
        )
        shell.assertGoesBack(
            "Kitchen, then the recipe on the counter", from: .kitchen,
            home: { self.shell.element("kitchen.root") },
            open: { self.shell.element("kitchen.recipe.open").firstMatchTap() },
            page: recipePage
        )
        shell.assertGoesBack(
            "Cookbooks, then a cookbook", from: .cookbooks,
            home: { self.shell.element("cookbookShelf") },
            open: { self.shell.text("Weeknights").firstMatchTap() },
            page: { self.shell.element("cookbookContentsIndex") }
        )
        shell.assertGoesBack(
            "A cookbook, then a recipe", from: .cookbooks,
            home: { self.shell.element("cookbookShelf") },
            open: {
                self.shell.text("Weeknights").firstMatchTap()
                XCTAssertTrue(self.shell.element("cookbookContentsIndex").waitForExistence(timeout: 15))
                self.shell.text("Tomato Toast").firstMatchTap()
            },
            page: recipePage,
            backTo: { self.shell.element("cookbookContentsIndex") }
        )
        shell.assertGoesBack(
            "Chefs, then a chef", from: .chefs,
            home: { self.shell.element("chefs.chef.row") },
            open: { self.shell.element("chefs.chef.row").firstMatchTap() },
            page: { self.shell.element("profile.moderationMenu") }
        )
    }

    /// Sideways, an iPad keeps the sidebar beside a page chosen in it. A page opened from that one takes the whole
    /// window, so a swipe from the screen's edge goes back, and then the sidebar is as it was (#625).
    func testAPageOpenedBesideTheSidebarGoesBackByEdgeSwipe() throws {
        openApp()
        try XCTSkipUnless(shell.usesSidebar, "The phone layout has no sidebar.")
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        shell.showSidebar()
        // The sidebar calls /search Search, as the web does (#1002), and its row opens the Search page and its field.
        let searchRow = shell.element("sidebar.search")
        XCTAssertEqual(searchRow.label, "Search", "The sidebar's search row is not called Search.")
        let openSidebar = XCTAttachment(screenshot: app.screenshot())
        openSidebar.name = "sidebar-open"
        openSidebar.lifetime = .keepAlways
        XCTContext.runActivity(named: "The sidebar is open, with its Search row") { $0.add(openSidebar) }
        searchRow.tap()
        XCTAssertTrue(
            shell.waitUntil(15) { shell.element("search.scopes").exists && app.searchFields.firstMatch.exists },
            "The sidebar's Search row did not open the Search page and its field."
        )
        // Sideways the sidebar stays beside Search, so Cookbooks is chosen from it straight away: a keyboard raised for
        // the field can cover the Search row that showSidebar looks for.
        shell.sidebarRow("Cookbooks").tap()
        for sidebar in ["open", "put away"] {
            let shelf = shell.element("cookbookShelf")
            XCTAssertTrue(shelf.waitForExistence(timeout: 15), "Cookbooks did not open.")
            if sidebar == "put away" {
                shell.sidebarToggle.tap()
            }
            XCTAssertTrue(shell.waitUntil(10) { shell.sidebarShows == (sidebar == "open") }, "The sidebar is not \(sidebar).")
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            shell.text("Weeknights").firstMatchTap()
            let contents = shell.element("cookbookContentsIndex")
            XCTAssertTrue(contents.waitForExistence(timeout: 15) && shell.waitUntil(5) { !shell.sidebarShows }, "The cookbook did not take the whole window.")
            // Brought back by hand, the sidebar steps aside again for the next page.
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            shell.showSidebar()
            shell.text("Tomato Toast").firstMatchTap()
            let recipe = shell.element("recipeDetail.cook")
            XCTAssertTrue(recipe.waitForExistence(timeout: 15) && shell.waitUntil(5) { !shell.sidebarShows }, "The recipe did not take the whole window.")
            shell.edgeSwipe()
            XCTAssertTrue(shell.waitUntil(15) { !recipe.exists && contents.exists }, "An edge swipe did not go back to the cookbook.")
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            shell.edgeSwipe()
            XCTAssertTrue(shell.waitUntil(15) { !contents.exists && shelf.exists }, "With the sidebar \(sidebar), an edge swipe did not go back.")
            // Long enough for a sidebar that comes back late to be seen.
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            XCTAssertEqual(shell.sidebarShows, sidebar == "open", "Going back did not leave the sidebar \(sidebar).")
        }
    }

    /// A recipe found in Search goes back to the results (#225: the page had no back button and no swipe).
    func testARecipeFoundInSearchGoesBackToTheResults() {
        openApp()
        shell.assertGoesBack(
            "Search, then a recipe", from: .search,
            home: { self.app.searchFields.firstMatch },
            open: {
                // The second way back starts on the results the first one came back to.
                let field = self.app.searchFields.firstMatch
                if field.value as? String != "toast" {
                    field.tap()
                    field.typeText("toast\n")
                }
                self.shell.element("search.result").firstMatchTap()
            },
            page: { self.shell.element("recipeDetail.cook") },
            backTo: { self.shell.element("search.result") }
        )
    }

    /// Add from recipe chooses a recipe over the Shopping List and comes back to it (#226: it left for the Search tab,
    /// which had no way back). Choosing one puts its ingredients on the list.
    func testAddFromRecipeStaysOnTheShoppingList() {
        openApp()
        let addFromRecipe = app.buttons["Add from recipe"].firstMatch
        for way in ["Close", "a swipe down", "choosing a recipe"] {
            shell.go(to: .shopping)
            XCTAssertTrue(addFromRecipe.waitForExistence(timeout: 15), "The list has no Add from recipe.")
            addFromRecipe.tap()
            let close = app.buttons["Close"]
            XCTAssertTrue(close.waitForExistence(timeout: 10), "Add from recipe has no close control.")
            switch way {
            case "Close": close.tap()
            case "a swipe down": shell.swipeSheetDown(holding: close)
            default: app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tomato Toast'")).firstMatch.firstMatchTap()
            }
            XCTAssertTrue(shell.waitUntil(8) { !close.exists && addFromRecipe.isHittable }, "\(way) did not go back to the list.")
        }
        XCTAssertTrue(shell.waitUntil(10) { self.app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'tomato'")).count > 0 },
                      "Tomato Toast's ingredients are not on the list.")
    }

    /// Cook mode started from the Kitchen's counter closes back to the Kitchen, by its Close and by a pull on the lower
    /// edge of its own bar (#215: Close pushed the recipe, and a pull there did nothing).
    func testCookModeFromTheKitchenClosesBackToTheKitchen() {
        openApp()
        // Beside a sidebar, cook mode is a page and not a cover, so there is nothing to pull away.
        for way in shell.usesSidebar ? ["its close button"] : ["its close button", "a pull on its bar"] {
            shell.go(to: .kitchen)
            let cook = shell.element("kitchen.recipe.cook")
            XCTAssertTrue(cook.waitForExistence(timeout: 30), "The Kitchen has no recipe to cook.")
            cook.tap()
            let close = shell.element("cook.close")
            XCTAssertTrue(close.waitForExistence(timeout: 30) && shell.waitUntilStill(app.navigationBars.firstMatch), "Cook mode did not open.")
            if way == "its close button" {
                close.tap()
            } else {
                // Just above the bar's lower edge, where a pull used to belong to the page.
                let bar = app.navigationBars.firstMatch.frame
                let origin = app.coordinate(withNormalizedOffset: .zero)
                let start = origin.withOffset(CGVector(dx: app.frame.midX, dy: bar.maxY - 8))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: app.frame.height * 0.6)),
                            withVelocity: .fast, thenHoldForDuration: 0)
            }
            XCTAssertTrue(shell.waitUntil(10) { !close.exists }, "Cook mode did not close with \(way).")
            XCTAssertTrue(shell.waitUntil(10) { shell.element("kitchen.root").isHittable },
                          "Closing cook mode with \(way) did not land back on the Kitchen. Back: \(shell.backButton.exists ? shell.backButton.label : "none")")
            XCTAssertFalse(shell.backButton.exists, "Closing cook mode with \(way) pushed a page onto the Kitchen.")
        }
    }

    /// Every sheet the fixture kitchen can open has a close control, and a swipe down closes it too.
    func testEverySheetClosesByButtonAndSwipeDown() {
        openApp()
        for way in ["its close button", "a swipe down"] {
            // Add a recipe, from the bar's plus.
            shell.go(to: .kitchen)
            shell.element("kitchen.addRecipe").tap()
            let close = app.buttons["Close"]
            XCTAssertTrue(close.waitForExistence(timeout: 10), "Add a recipe has no close control.")
            if way == "its close button" {
                close.tap()
            } else {
                shell.swipeSheetDown(holding: close)
            }
            XCTAssertTrue(shell.waitUntil(8) { !close.exists }, "Add a recipe did not close with \(way).")
        }
    }
}

private extension XCUIElement {
    /// Taps it, scrolling down first if it starts below the screen: a row that isn't drawn yet can't be found.
    func firstMatchTap() {
        if !waitForExistence(timeout: 3) {
            XCUIApplication().swipeUp(velocity: .slow)
        }
        XCTAssertTrue(waitForExistence(timeout: 15), "\(self) is not on screen.")
        tap()
    }
}
