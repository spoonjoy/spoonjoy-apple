import XCTest

/// Reads which of the app's windows holds what. Each window carries a one-pixel `journey.window` probe whose value is
/// the system's name for the window and the page it shows, so a journey can tell two windows apart without driving
/// the system's window switcher.
@MainActor
extension JourneyApp {
    /// The probe values of every window of the app that is connected now, such as "<scene id> recipe-cook:<id>".
    var windowProbes: [String] {
        app.descendants(matching: .any).matching(identifier: "journey.window").allElementsBoundByIndex
            .compactMap { $0.value as? String }
    }

    /// What each window's search field holds, in brackets, so an empty one reads "[]".
    var windowSearches: [String] {
        app.descendants(matching: .any).matching(identifier: "journey.windowSearch").allElementsBoundByIndex
            .compactMap { $0.value as? String }
    }

    /// From here on, reads and drives only the window the system calls `sceneID`, the first word of its probe value.
    func work(inWindow sceneID: String) {
        window = app.windows
            .containing(NSPredicate(format: "identifier == 'journey.window' AND value BEGINSWITH %@", "\(sceneID) "))
            .firstMatch
    }

    /// Whether the window has the sidebar in place of the tab bar, as a wide iPad window does.
    var hasSidebar: Bool {
        let shell = window ?? app
        let toggle = shell.buttons.matching(Self.sidebarToggle).firstMatch
        let isUp = NSPredicate { _, _ in shell.tabBars.firstMatch.exists || toggle.exists }
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: isUp, object: nil)], timeout: JourneyApp.launchTimeout)
        return !shell.tabBars.firstMatch.exists && toggle.exists
    }

    /// Chooses `title` in the sidebar, bringing the sidebar back first if the open page put it away.
    func chooseInSidebar(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let shell = window ?? app
        let toggle = shell.buttons.matching(Self.sidebarToggle).firstMatch
        if toggle.label.lowercased().hasPrefix("show") {
            toggle.tap()
        }
        // A pushed page's back button can carry the same title.
        let row = shell.collectionViews.containing(NSPredicate(format: "identifier == 'sidebar.addRecipe'")).firstMatch
            .descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
        XCTAssertTrue(waitForFront(row, timeout: JourneyApp.interactionTimeout), "The sidebar has no \(title). Screen: \(screen)", file: file, line: line)
        row.tap()
    }

    /// The system's own button, "Show Sidebar" or "Hide Sidebar".
    private static let sidebarToggle = NSPredicate(format: "label ENDSWITH[c] ' sidebar'")

    /// Waits until `count` windows of the app are connected and their probes satisfy `settled`, and returns the probes.
    /// A new window connects before the system names it and before it opens the page it was opened for, so a check
    /// on what it shows passes `settled` instead of reading the probes the moment the window appears.
    func waitForWindows(
        _ count: Int,
        timeout: TimeInterval = JourneyApp.networkTimeout,
        settled: @escaping @Sendable ([String]) -> Bool = { _ in true }
    ) -> [String] {
        let windows = app.descendants(matching: .any).matching(identifier: "journey.window")
        let ready = NSPredicate { _, _ in
            let probes = windows.allElementsBoundByIndex.compactMap { $0.value as? String }
            return probes.count >= count && settled(probes)
        }
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: timeout)
        return windowProbes
    }

    /// Waits until at least one window is back and every window holds one of `pages` (probe values from before a kill),
    /// and returns the probes as they then stand. A window restores its page a moment after it connects.
    func waitForWindowsRestored(to pages: [String], timeout: TimeInterval = JourneyApp.networkTimeout) -> [String] {
        let windows = app.descendants(matching: .any).matching(identifier: "journey.window")
        let restored = NSPredicate { _, _ in
            let probes = windows.allElementsBoundByIndex.compactMap { $0.value as? String }
            return !probes.isEmpty && probes.allSatisfy(pages.contains)
        }
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: restored, object: nil)], timeout: timeout)
        return windowProbes
    }

    /// Waits until `element` can be tapped, which only an element in a window on screen can.
    func waitForFront(_ element: XCUIElement, timeout: TimeInterval = JourneyApp.networkTimeout) -> Bool {
        let front = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in element.exists && element.isHittable }, object: nil)
        return XCTWaiter().wait(for: [front], timeout: timeout) == .completed
    }
}
