import XCTest

/// The switch at the bottom of Settings that stops usage counts and crash reports: it's there before anybody signs in,
/// starts on, and stays off after the app is closed and opened again. That nothing is sent with it off is
/// `UsageReportsSwitchTests`.
@MainActor
final class UsageReportsSwitchUITests: XCTestCase {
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

    func testTheSwitchAtTheBottomOfSettingsStaysOff() {
        let first = openSettings(reset: true)
        let isOn = usageReportsSwitch(in: first)
        XCTAssertEqual(isOn.value as? String, "1", "The switch didn't start on.")
        attachScreenshot(first, named: "settings-usage-reports-on")
        // The row is one wide element; the switch itself sits at its trailing edge.
        isOn.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let turnedOff = expectation(for: NSPredicate(format: "value == '0'"), evaluatedWith: isOn)
        wait(for: [turnedOff], timeout: 15)
        attachScreenshot(first, named: "settings-usage-reports-off")
        first.terminate()

        let second = openSettings(reset: false)
        XCTAssertEqual(usageReportsSwitch(in: second).value as? String, "0", "The switch came back on after a relaunch.")
    }

    private func openSettings(reset: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        launchedApp = app
        if reset {
            app.launchEnvironment["SPOONJOY_JOURNEY_RESET_STATE"] = "1"
        }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let settings = app.buttons["signin.settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 60), "The app is not on the sign-in screen. \(app.debugDescription)")
        settings.tap()
        return app
    }

    private func usageReportsSwitch(in app: XCUIApplication) -> XCUIElement {
        let element = app.switches["settings.usageReports"].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 15), "Settings has no switch. \(app.debugDescription)")
        app.swipeUp(velocity: .fast)
        app.swipeUp(velocity: .fast)
        XCTAssertTrue(element.isHittable, "The switch isn't at the bottom of Settings. \(app.debugDescription)")
        return element
    }

    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
