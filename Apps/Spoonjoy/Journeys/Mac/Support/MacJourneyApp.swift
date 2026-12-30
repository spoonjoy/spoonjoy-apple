import AppKit
import SpoonjoyCore
import XCTest

/// The Mac app under a journey: `Support/JourneyApp.swift` drives touch, tab bars and the photo picker, so the Mac's
/// target has this one of the same name instead.
@MainActor
struct JourneyApp {
    static let launchTimeout: TimeInterval = 60
    static let networkTimeout: TimeInterval = 60
    static let interactionTimeout: TimeInterval = 15

    let app: XCUIApplication

    /// Launches the app with its saved state cleared, and proves through Settings that it talks to the QA mirror
    /// before anyone signs in. `bringingNoWindow` is the launch where SwiftUI opens none and the app opens one itself.
    static func launchFresh(bringingNoWindow: Bool = false) -> JourneyApp {
        let journey = JourneyApp(app: configured(clearingState: true))
        // Once only: a failed test never reaches its `defer`, and the real journeys must not inherit it.
        if let probe { journey.app.launchEnvironment[probe] = "1" }
        probe = nil
        if bringingNoWindow {
            journey.app.launchEnvironment["SPOONJOY_JOURNEY_NO_LAUNCH_WINDOW"] = "1"
        }
        journey.app.launch()
        journey.waitFor(journey.element(JourneyID.passwordSignIn), timeout: launchTimeout, "The signed-out screen did not appear after a fresh launch.")
        if bringingNoWindow {
            XCTAssertFalse(journey.frontWindow.identifier.contains("AppWindow"), "SwiftUI opened the launch window, so this run proves nothing about the app's own.")
        }
        journey.click(journey.element(JourneyID.signInSettings), "Settings on the sign-in screen")
        let environment = journey.element(JourneyID.settingsEnvironmentValue)
        journey.waitFor(environment, timeout: launchTimeout, "Settings has no Environment row.")
        // A Mac's static text answers with its value where a phone's answers with its label.
        XCTAssertTrue(
            [environment.label, environment.value as? String].contains(JourneyQA.expectedEnvironmentValue),
            "The app is not pointed at the QA mirror; stopping before any sign-in. It says \(environment.label) \(String(describing: environment.value))."
        )
        journey.click(journey.element(JourneyID.settingsClose), "Back from Settings")
        journey.waitFor(journey.element(JourneyID.passwordSignIn), timeout: launchTimeout, "Closing Settings did not return to the sign-in screen.")
        return journey
    }

    static func clearSavedState() {
        let app = configured(clearingState: true)
        app.launch()
        let cleared = app.descendants(matching: .any).matching(identifier: JourneyID.passwordSignIn).firstMatch.waitForExistence(timeout: launchTimeout)
        app.terminate()
        XCTAssertTrue(cleared, "The app did not clear its saved state after the journey.")
    }

    func relaunch() {
        app.terminate()
        app.launchEnvironment.removeValue(forKey: NativeJourneyLaunchReset.environmentKey)
        app.launch()
    }

    private static func configured(clearingState: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SPOONJOY_API_BASE_URL"] = JourneyQA.baseURL.absoluteString
        app.launchEnvironment[NativeSyncDiagnostics.environmentKey] = "1"
        app.launchEnvironment[NativeJourneyConsole.environmentKey] = NativeJourneyConsole.value
        if clearingState {
            app.launchEnvironment[NativeJourneyLaunchReset.environmentKey] = "1"
        }
        // The Mac would otherwise bring back the windows of the launch before.
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-ApplePersistenceIgnoreState", "YES"]
        return app
    }

    func element(_ identifier: String, in window: XCUIElement? = nil) -> XCUIElement {
        (window ?? app).descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func waitFor(_ element: XCUIElement, timeout: TimeInterval, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(message)\n\(app.debugDescription)", file: file, line: line)
    }

    func click(_ element: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        waitFor(element, timeout: Self.interactionTimeout, "\(name) is missing.", file: file, line: line)
        element.click()
    }

    func signIn(as identifier: String, password: String) {
        let field = element(JourneyID.signInIdentifier)
        click(field, "The email or username field")
        field.typeText(identifier)
        // Pasted, so the result bundle, which keeps typed text, never holds the password.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(password, forType: .string)
        defer { NSPasteboard.general.clearContents() }
        click(element(JourneyID.signInPassword), "The password field")
        app.typeKey("v", modifierFlags: .command)
        click(element(JourneyID.passwordSignIn), "Sign In")
    }

    /// The app's windows, the one in front first. A journey tells them apart by what they show, never by name: SwiftUI
    /// names the windows it opens, and the one AppKit opens when a launch brings none has no name.
    static var probe: String?
    var frontWindow: XCUIElement { app.windows.firstMatch }

    private func windows(showing identifier: String?) -> XCUIElementQuery {
        identifier.map { app.windows.containing(.any, identifier: $0) } ?? app.windows
    }

    /// Waits until this many windows show `identifier`, or are open at all.
    func waitForWindows(
        _ count: Int,
        showing identifier: String? = nil,
        timeout: TimeInterval,
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let query = windows(showing: identifier)
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in query.count == count }, object: nil)
        _ = XCTWaiter().wait(for: [reached], timeout: timeout)
        XCTAssertEqual(query.count, count, "\(message)\n\(app.debugDescription)", file: file, line: line)
    }

    /// Opens a second window over the first, which stays on its kitchen.
    func openSecondWindow() {
        waitForWindows(1, timeout: Self.interactionTimeout, "The app did not start with one window.")
        app.typeKey("n", modifierFlags: [.command, .shift])
        waitForWindows(2, timeout: Self.launchTimeout, "New Window opened no second window.")
        waitForWindows(2, showing: JourneyID.kitchenRoot, timeout: Self.networkTimeout, "The two windows do not both show the kitchen.")
    }

    /// Turns the front window from its kitchen to the Shopping List, which is empty.
    func openShoppingListInFrontWindow() {
        let kitchens = windows(showing: JourneyID.kitchenRoot).count
        click(frontWindow.staticTexts[JourneyMacCopy.shoppingList].firstMatch, "Shopping List in the front window's sidebar")
        waitFor(element(JourneyID.shoppingCreateRecipe, in: frontWindow), timeout: Self.interactionTimeout, "The front window does not show the Shopping List.")
        waitForWindows(kitchens - 1, showing: JourneyID.kitchenRoot, timeout: Self.interactionTimeout, "Another window left its kitchen, or the front one did not.")
    }

    /// Of two windows, brings the one behind to the front.
    func showOtherWindow() {
        app.typeKey("`", modifierFlags: .command)
    }

    /// Opens the running app again, as a click on its Dock icon does.
    func reopen() throws {
        let running = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "app.spoonjoy").first, "Spoonjoy is not running.")
        XCTAssertTrue(NSWorkspace.shared.open(try XCTUnwrap(running.bundleURL)), "macOS did not open Spoonjoy.")
    }

    /// Puts the About Spoonjoy panel in front of every window.
    func openAbout() {
        click(app.menuBars.menuBarItems[JourneyMacCopy.appMenu], "The Spoonjoy menu")
        click(app.menuBars.menuItems[JourneyMacCopy.about], "About Spoonjoy")
    }

    /// Opens Settings with ⌘, which must leave the window behind on its kitchen.
    func openSettingsInFrontWindow() {
        app.typeKey(",", modifierFlags: .command)
        waitFor(element(JourneyID.settingsSignOut, in: frontWindow), timeout: Self.launchTimeout, "The front window's Settings has no Sign Out.")
        waitForWindows(1, showing: JourneyID.kitchenRoot, timeout: Self.interactionTimeout, "Opening Settings in the front window moved the other off its kitchen.")
    }

    /// Signs out from the front window's Settings. That also opens the web's sign-out page in the browser.
    func signOutInFrontWindow() {
        click(element(JourneyID.settingsSignOut, in: frontWindow), "Sign Out")
        let confirm = app.buttons.matching(NSPredicate(
            format: "(label == %@ OR title == %@) AND identifier != %@",
            JourneyCopy.signOutConfirm, JourneyCopy.signOutConfirm, JourneyID.settingsSignOut
        )).firstMatch
        click(confirm, "The confirmation's Sign Out")
        waitForWindows(0, showing: JourneyID.settingsSignOut, timeout: Self.networkTimeout, "Settings still offers Sign Out after signing out.")
    }

    func attachScreenshot(named name: String, to test: XCTestCase) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }
}

/// Copy only the Mac shows, for what carries no identifier.
enum JourneyMacCopy {
    static let shoppingList = "Shopping List"
    static let appMenu = "Spoonjoy"
    static let about = "About Spoonjoy"
}
