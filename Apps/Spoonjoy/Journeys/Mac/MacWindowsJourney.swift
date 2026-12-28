import XCTest

/// Every Mac window shows the same account (#838). Each used to have a store of its own, so signing out in one left
/// the others on the account's kitchen.
@MainActor
final class MacWindowsJourney: JourneyTestCase {
    func testSigningOutInOneWindowSignsOutTheOtherJourney() throws {
        let account = try JourneyAccounts.account(1)
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        journey.waitFor(journey.element(JourneyID.kitchenRoot), timeout: JourneyApp.networkTimeout, "Signing in did not open the kitchen.")

        journey.openSecondWindow()
        journey.openSettingsInSecondWindow()
        journey.attachScreenshot(named: "mac-windows-1-both-signed-in", to: self)
        journey.signOutInSecondWindow()

        // The browser is in front with the web's sign-out page and Spoonjoy is not brought back, because coming back
        // syncs every window: a window that only noticed then would pass too.
        journey.waitFor(
            journey.element(JourneyID.passwordSignIn, in: journey.launchWindow),
            timeout: JourneyApp.interactionTimeout,
            "Signing out in the second window did not bring the first to the sign-in screen."
        )
        journey.app.activate()
        XCTAssertFalse(journey.element(JourneyID.kitchenRoot).exists, "A window still shows the signed-out account's kitchen.")
        journey.attachScreenshot(named: "mac-windows-2-both-signed-out", to: self)

        verifyAfterRelaunch(journey) {
            journey.waitFor(journey.element(JourneyID.passwordSignIn), timeout: JourneyApp.launchTimeout, "The app did not stay signed out after a relaunch.")
        }
    }

    /// New Window opens on the page of the window in front, not on the last page any window turned to (#840).
    func testNewWindowOpensOnThePageOfTheWindowInFrontJourney() throws {
        let account = try JourneyAccounts.account(1)
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        journey.waitFor(journey.element(JourneyID.kitchenRoot), timeout: JourneyApp.networkTimeout, "Signing in did not open the kitchen.")

        journey.openSecondWindow()
        journey.click(journey.secondWindow.staticTexts[JourneyMacCopy.shoppingList].firstMatch, "Shopping in the second window's sidebar")
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot, in: journey.secondWindow).waitForNonExistence(timeout: JourneyApp.interactionTimeout),
            "The second window did not leave its kitchen for Shopping."
        )
        journey.app.typeKey("`", modifierFlags: .command)
        journey.app.typeKey("n", modifierFlags: [.command, .shift])
        journey.waitFor(journey.thirdWindow, timeout: JourneyApp.launchTimeout, "New Window opened no third window.")
        journey.waitFor(
            journey.element(JourneyID.kitchenRoot, in: journey.thirdWindow),
            timeout: JourneyApp.interactionTimeout,
            "The third window did not open on the first window's kitchen."
        )
        journey.attachScreenshot(named: "mac-windows-3-front-page", to: self)

        verifyAfterRelaunch(journey) {
            journey.waitFor(journey.element(JourneyID.kitchenRoot), timeout: JourneyApp.launchTimeout, "The app did not reopen on the page of its last window.")
        }
    }
}
