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
    /// before anyone signs in.
    static func launchFresh() -> JourneyApp {
        let journey = JourneyApp(app: configured(clearingState: true))
        journey.app.launch()
        journey.waitFor(journey.element(JourneyID.passwordSignIn), timeout: launchTimeout, "The signed-out screen did not appear after a fresh launch.")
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

    /// The window SwiftUI opened at launch; its windows carry the scene's name.
    var launchWindow: XCUIElement {
        app.windows.matching(Self.isSwiftUIWindow).firstMatch
    }

    /// The one New Window opened, which AppKit made (`SpoonjoyMacMainWindowCoordinator`), so it carries no scene name.
    var secondWindow: XCUIElement {
        app.windows.matching(NSCompoundPredicate(notPredicateWithSubpredicate: Self.isSwiftUIWindow)).firstMatch
    }

    private static let isSwiftUIWindow = NSPredicate(format: "identifier CONTAINS %@", "AppWindow")

    /// New Window brings back a window that is on screen, so the first is put in the Dock for it to open a second.
    func openSecondWindow() {
        let first = launchWindow
        waitFor(first, timeout: Self.interactionTimeout, "The launch window is missing.")
        let title = first.title
        XCTAssertFalse(title.isEmpty, "The launch window has no title to find it by in the Window menu.")
        app.typeKey("m", modifierFlags: .command)
        // New Window finds a window still on its way to the Dock, so let it get there.
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: first)
        _ = XCTWaiter().wait(for: [gone], timeout: 5)
        app.typeKey("n", modifierFlags: [.command, .shift])
        waitFor(secondWindow, timeout: Self.launchTimeout, "New Window opened no second window.")
        waitFor(element(JourneyID.kitchenRoot, in: secondWindow), timeout: Self.networkTimeout, "The second window does not show the kitchen.")
        click(secondWindow.staticTexts[JourneyMacCopy.settings].firstMatch, "Settings in the second window's sidebar")
        waitFor(element(JourneyID.settingsSignOut, in: secondWindow), timeout: Self.launchTimeout, "The second window's Settings has no Sign Out.")
        bringForward(title)
        waitFor(element(JourneyID.kitchenRoot, in: launchWindow), timeout: Self.launchTimeout, "The first window did not come back on its kitchen.")
    }

    /// Chooses a window by its title in the Window menu, which also takes it out of the Dock.
    func bringForward(_ title: String) {
        let menu = app.menuBars.menuBarItems[JourneyMacCopy.windowMenu]
        click(menu, "The Window menu")
        click(menu.menuItems[title].firstMatch, "“\(title)” in the Window menu")
    }

    /// Signs out from the second window's Settings. That also opens the web's sign-out page in the browser.
    func signOutInSecondWindow() {
        bringForward(secondWindow.title)
        click(element(JourneyID.settingsSignOut, in: secondWindow), "Sign Out")
        let confirm = app.buttons.matching(NSPredicate(
            format: "(label == %@ OR title == %@) AND identifier != %@",
            JourneyCopy.signOutConfirm, JourneyCopy.signOutConfirm, JourneyID.settingsSignOut
        )).firstMatch
        click(confirm, "The confirmation's Sign Out")
        XCTAssertTrue(
            element(JourneyID.settingsSignOut, in: secondWindow).waitForNonExistence(timeout: Self.networkTimeout),
            "The second window still offers Sign Out after signing out.\n\(app.debugDescription)"
        )
    }

    func attachScreenshot(named name: String, to test: XCTestCase) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }
}

/// Copy only the Mac shows, for what carries no identifier: a sidebar row and a menu.
enum JourneyMacCopy {
    static let settings = "Settings"
    static let windowMenu = "Window"
}
