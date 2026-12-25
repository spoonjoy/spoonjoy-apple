import XCTest

/// Drives the app's shell for the navigation genre checks (`BackNavigationUITests`, `OverlayDismissalUITests`) on
/// whichever layout the simulator gives it: the tab bar on an iPhone or a folded Duo, the sidebar on an iPad or an
/// open Duo. The checks themselves (`assertGoesBack…`, `assertSidebarStepsAside…`) are the parts Ouro Feel's
/// back-affordance and overlay-dismissal checks will replace when they land in ouro-ui-apple.
///
/// Like the motion checks, these need the screenshot fixture kitchen seeded into the simulator, so only
/// `scripts/check-motion.sh` runs them; anywhere else they skip.
@MainActor
struct ShellNavigationDriver {
    nonisolated static let fixtureVariable = "SPOONJOY_MOTION_CHECK"

    let app: XCUIApplication

    /// A place the shell can go: its tab on the phone, its sidebar row on the iPad.
    enum Place: String {
        case kitchen, recipes, cookbooks, chefs, shopping, search

        var tabTitle: String {
            switch self {
            case .kitchen, .chefs: "Kitchen"
            case .recipes: "Recipes"
            case .cookbooks: "Cookbooks"
            case .shopping: "Shopping"
            case .search: "Search"
            }
        }

        var sidebarTitle: String {
            switch self {
            case .kitchen: "Kitchen"
            case .recipes: "My Recipes"
            case .cookbooks: "Cookbooks"
            case .chefs: "Chefs"
            case .shopping: "Shopping List"
            case .search: "Kitchen Search"
            }
        }
    }

    static func launch() -> XCUIApplication {
        let app = XCUIApplication()
        let environment = ProcessInfo.processInfo.environment
        for key in ["SPOONJOY_SCREENSHOT_AUTH", "SPOONJOY_SCREENSHOT_RESTORE_CACHE_ONLY", "SPOONJOY_SCREENSHOT_ACCOUNT_ID"] {
            if let value = environment[key] {
                app.launchEnvironment[key] = value
            }
        }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func text(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// Whether the shell has come up, in either layout.
    var shellIsUp: Bool {
        app.tabBars.firstMatch.exists || sidebarToggle.exists || sidebarRow.exists
    }

    /// Whether the shell is the split view with a sidebar, rather than the tab bar.
    var usesSidebar: Bool {
        _ = waitUntil(10) { shellIsUp }
        return !app.tabBars.firstMatch.exists && (sidebarToggle.exists || sidebarRow.exists)
    }

    var sidebarToggle: XCUIElement {
        // The system's own toggle, "Show Sidebar" or "Hide Sidebar"; the sidebar's own rows carry "sidebar." identifiers.
        app.buttons.matching(NSPredicate(format: "label ENDSWITH[c] ' sidebar'")).firstMatch
    }

    /// The sidebar's Kitchen Search row, which only the sidebar has.
    var sidebarRow: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Kitchen Search'")).firstMatch
    }

    var sidebarShows: Bool {
        sidebarRow.exists && sidebarRow.isHittable
    }

    /// A row of the sidebar by its title. A pushed page's back button and the page itself can carry the same title,
    /// so the row is the match inside the sidebar's column that is not a back button.
    func sidebarRow(_ title: String) -> XCUIElement {
        // The sidebar column is at most 400 points wide on every layout the checks run on.
        let column: CGFloat = 400
        let matches = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ AND identifier != 'BackButton'", title))
            .allElementsBoundByIndex
        return matches.first { $0.frame.maxX <= column && $0.isHittable } ?? matches.first ?? app.otherElements["missing sidebar row \(title)"]
    }

    /// Puts away a sidebar that stays beside the page, as a wide iPad keeps it, with the system's own button.
    func hideSidebar(file: StaticString = #filePath, line: UInt = #line) {
        guard sidebarShows else { return }
        sidebarToggle.tap()
        XCTAssertTrue(waitUntil(10) { !sidebarShows }, "The sidebar button did not put the sidebar away.", file: file, line: line)
        // The page then widens to the whole window; let it settle so the next touch lands where it aims.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    func showSidebar(file: StaticString = #filePath, line: UInt = #line) {
        if sidebarShows {
            return
        }
        XCTAssertTrue(sidebarToggle.waitForExistence(timeout: 10), "No sidebar button.\n\(app.debugDescription)", file: file, line: line)
        // "Hide Sidebar" means it is already out, only covered (by the "Save Password?" alert in Store scenes run
        // 45766699742); tapping it would put the sidebar away.
        if sidebarToggle.label.lowercased().hasPrefix("hide") {
            XCTAssertTrue(waitUntil(10) { sidebarShows }, "The sidebar is out but covered.\n\(app.debugDescription)", file: file, line: line)
            return
        }
        sidebarToggle.tap()
        XCTAssertTrue(waitUntil(10) { sidebarShows }, "The sidebar button did not show the sidebar.", file: file, line: line)
    }

    /// A tab by its title, which every tab button carries from the start (VoiceOver reads it). A closed Duo stands its
    /// tabs in a rail that XCUITest doesn't report as a tab bar; there the tab is the button with its title.
    func tab(_ title: String) -> XCUIElement {
        guard !app.tabBars.firstMatch.exists else { return app.tabBars.buttons[title].firstMatch }
        return app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'BackButton'", title)).firstMatch
    }

    func go(to place: Place, file: StaticString = #filePath, line: UInt = #line) {
        if usesSidebar {
            showSidebar(file: file, line: line)
            sidebarRow(place.sidebarTitle).tap()
            // On an upright iPad the sidebar steps aside after the choice; wait for it, so the next tap reaches
            // the page.
            _ = waitUntil(3) { !sidebarShows }
            // The page then widens to the whole window; let it settle so the next tap lands where it aims.
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        } else {
            // Once chosen, the Search tab turns into its field and leaves the dock.
            if place == .search, app.searchFields.firstMatch.exists {
                return
            }
            let tab = tab(place.tabTitle)
            _ = tab.waitForExistence(timeout: 3)
            // The tab bar shrinks to the current tab when a page scrolls down (.tabBarMinimizeBehavior(.onScrollDown));
            // scrolling back up brings the other tabs back.
            for _ in 0..<4 where !tab.exists {
                app.swipeDown(velocity: .fast)
            }
            XCTAssertTrue(tab.waitForExistence(timeout: 10), "The tab bar has no \(place.rawValue) tab.", file: file, line: line)
            tab.tap()
            if place == .search {
                return
            }
            // Tapping the selected tab again pops it to its root.
            tab.tap()
            if place == .chefs {
                let chefs = element("kitchen.chefs")
                XCTAssertTrue(chefs.waitForExistence(timeout: 10), "The Kitchen has no Chefs link.", file: file, line: line)
                chefs.tap()
            }
        }
    }

    /// The system back button of the page on top.
    var backButton: XCUIElement {
        app.navigationBars.buttons.matching(identifier: "BackButton").firstMatch
    }

    /// Slides a finger in from the left edge of the screen, as a person goes back by swiping.
    func edgeSwipe() {
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.003, dy: 0.5))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.1)
    }

    /// Pulls a sheet down by its own bar (the bar holding `control`), as a person flicks a sheet away.
    func swipeSheetDown(holding control: XCUIElement) {
        let bar = app.navigationBars.containing(NSPredicate(format: "label == %@", control.label)).firstMatch
        let grip = (bar.exists ? bar : control).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let window = app.windows.firstMatch.frame
        let start = bar.exists ? bar.frame : control.frame
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: window.maxY - start.midY - 20)), withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// Waits until the element has stopped moving, so a touch aimed at its frame lands on it.
    func waitUntilStill(_ element: XCUIElement) -> Bool {
        var last = CGRect.null
        return waitUntil(10) {
            Thread.sleep(forTimeInterval: 0.3)
            defer { last = element.frame }
            return element.frame == last
        }
    }

    func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if condition() {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return condition()
    }

    // MARK: Checks (to switch to Ouro Feel's back-affordance check)

    /// A page opened from another has a back button, the back button returns, and so does a swipe in from the edge.
    func assertGoesBack(
        _ name: String,
        from place: Place,
        home: () -> XCUIElement,
        open: () -> Void,
        page: () -> XCUIElement,
        backTo: (() -> XCUIElement)? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for way in ["the back button", "an edge swipe"] {
            go(to: place, file: file, line: line)
            XCTAssertTrue(home().waitForExistence(timeout: 15), "\(name): the starting page did not show.", file: file, line: line)
            open()
            XCTAssertTrue(page().waitForExistence(timeout: 15), "\(name): the page did not open.", file: file, line: line)
            if way == "the back button" {
                XCTAssertTrue(
                    backButton.waitForExistence(timeout: 5) && backButton.isHittable,
                    "\(name): the page has no back button.", file: file, line: line
                )
                backButton.tap()
            } else {
                // Beside an open sidebar the screen's edge belongs to the sidebar, not the page, so a swipe there
                // isn't meant to go back (#625).
                hideSidebar(file: file, line: line)
                edgeSwipe()
            }
            XCTAssertTrue(
                waitUntil(15) { !page().exists && (backTo?() ?? home()).exists },
                "\(name): \(way) did not go back.", file: file, line: line
            )
        }
    }

    // MARK: Checks (to switch to Ouro Feel's overlay-dismissal check)

    /// A sidebar that squeezes or covers the page steps aside once a destination is chosen.
    func assertSidebarStepsAsideAfterChoosing(_ title: String, lands: () -> XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        showSidebar(file: file, line: line)
        sidebarRow(title).tap()
        XCTAssertTrue(lands().waitForExistence(timeout: 15), "Choosing \(title) did not open it.", file: file, line: line)
        XCTAssertTrue(waitUntil(10) { !sidebarShows }, "The sidebar stayed over the page after choosing \(title).", file: file, line: line)
    }

    // MARK: Checks (to switch to Ouro Feel's doubled-content check)

    /// A title shows once on screen: in the bar or in the page, not both. Rows of a sidebar that has stepped aside
    /// sit off the window, so only text inside the window, outside the sidebar and above the tab bar counts.
    func assertShowsOnce(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        // Let a large title settle before counting.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let window = app.windows.firstMatch.frame
        let sidebarEdge: CGFloat = sidebarShows ? 400 : 0
        // The phone's tab bar names the tab too; that is navigation, not the page's title.
        let tabBar = app.tabBars.firstMatch
        let pageBottom = tabBar.exists ? tabBar.frame.minY : window.maxY
        let shown = app.staticTexts.matching(NSPredicate(format: "label == %@", title)).allElementsBoundByIndex.filter {
            let frame = $0.frame
            return !frame.isEmpty && window.intersects(frame) && frame.minX >= sidebarEdge && frame.maxY <= pageBottom
        }
        XCTAssertEqual(shown.count, 1, "\(title) shows \(shown.count) times: \(shown.map { $0.frame })", file: file, line: line)
    }
}
