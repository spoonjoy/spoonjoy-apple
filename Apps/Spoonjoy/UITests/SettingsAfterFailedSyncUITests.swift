import XCTest

/// "We couldn't load your kitchen" tells the cook to open Settings to sign out. That screen's Sign Out was missing, or
/// asked "Sign out?" and then did nothing (#704).
///
/// The app opens signed in to a plain http address, which iOS refuses to call, so its first sync really fails without
/// reaching a server. (A closed port or an unknown host counts as offline, which opens the kitchen instead.) The
/// session is the screenshot fixture's, held in memory: no account is used. The Shopping UI tests job in journeys.yml
/// runs this with the rest of the target.
@MainActor
final class SettingsAfterFailedSyncUITests: XCTestCase {
    private var launchedApp: XCUIApplication?

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // Async, for the same reason as SpoonjoyShoppingUITests.tearDown: terminate() is main-actor isolated.
    override func tearDown() async throws {
        try await super.tearDown()
        await MainActor.run {
            launchedApp?.terminate()
            launchedApp = nil
        }
    }

    func testSettingsSignsOutAndLeadsToSignInAfterTheFirstSyncFailed() {
        let app = XCUIApplication()
        launchedApp = app
        app.launchEnvironment["SPOONJOY_API_BASE_URL"] = "http://example.com"
        app.launchEnvironment["SPOONJOY_SCREENSHOT_AUTH"] = "1"
        app.launchEnvironment["SPOONJOY_JOURNEY_RESET_STATE"] = "1"
        app.launchEnvironment["OS_ACTIVITY_DT_MODE"] = "NO"
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        XCTAssertTrue(app.staticTexts["We couldn't load your kitchen"].waitForExistence(timeout: 60), "The first sync did not fail. \(app.debugDescription)")
        app.buttons["Settings"].firstMatch.tap()

        let signOut = app.buttons["settings.signout"]
        XCTAssertTrue(signOut.waitForExistence(timeout: 15), "Settings has no Sign Out. \(app.debugDescription)")
        attachScreenshot(app, named: "settings-after-failed-sync")
        signOut.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Sign Out' AND identifier != 'settings.signout'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 45), "Sign Out did not ask first. \(app.debugDescription)")
        attachScreenshot(app, named: "settings-sign-out-question")
        confirm.tap()

        // Signing out opens the website's own sign-out page.
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 60), "Sign Out did nothing.")
        app.activate()

        XCTAssertTrue(signOut.waitForNonExistence(timeout: 15), "Settings still offers Sign Out.")
        app.buttons["settings.signin"].firstMatch.tap()
        XCTAssertTrue(app.buttons["signin.settings"].waitForExistence(timeout: 15), "The app is not on the sign-in screen. \(app.debugDescription)")
    }

    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
