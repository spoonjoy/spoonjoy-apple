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
        journey.openSettingsInFrontWindow()
        journey.attachScreenshot(named: "mac-windows-1-both-signed-in", to: self)
        journey.signOutInFrontWindow()

        // The browser is in front with the web's sign-out page and Spoonjoy is not brought back, because coming back
        // syncs every window: a window that only noticed then would pass too.
        journey.waitForWindows(
            0,
            showing: JourneyID.kitchenRoot,
            timeout: JourneyApp.interactionTimeout,
            "Signing out in one window left the other on the signed-out account's kitchen."
        )
        journey.waitFor(
            journey.element(JourneyID.passwordSignIn),
            timeout: JourneyApp.interactionTimeout,
            "Signing out in one window did not bring the other to the sign-in screen."
        )
        journey.app.activate()
        journey.attachScreenshot(named: "mac-windows-2-both-signed-out", to: self)

        verifyAfterRelaunch(journey) {
            journey.waitFor(journey.element(JourneyID.passwordSignIn), timeout: JourneyApp.launchTimeout, "The app did not stay signed out after a relaunch.")
        }
    }

    /// New Window opens on the page of the window in front, not on the last page any window turned to (#840).
    func testNewWindowOpensOnThePageOfTheWindowInFrontJourney() throws {
        try checkNewWindow(launchBringsNoWindow: false)
    }

    /// The same when the launch brings up no window and the app opens one itself, which the menus' own focus misses.
    func testNewWindowOpensOnThePageOfAWindowTheAppOpenedItselfJourney() throws {
        try checkNewWindow(launchBringsNoWindow: true)
    }

    private func checkNewWindow(launchBringsNoWindow: Bool) throws {
        let account = try JourneyAccounts.account(1)
        let journey = JourneyApp.launchFresh(bringingNoWindow: launchBringsNoWindow)
        journey.signIn(as: account.username, password: account.password)
        journey.waitFor(journey.element(JourneyID.kitchenRoot), timeout: JourneyApp.networkTimeout, "Signing in did not open the kitchen.")

        journey.openSecondWindow()
        journey.openShoppingListInFrontWindow()
        journey.app.typeKey("`", modifierFlags: .command)
        journey.app.typeKey("n", modifierFlags: [.command, .shift])
        journey.waitForWindows(3, timeout: JourneyApp.launchTimeout, "New Window opened no third window.")
        journey.waitForWindows(2, showing: JourneyID.kitchenRoot, timeout: JourneyApp.interactionTimeout, "The third window did not open on the kitchen of the window in front.")

        // With About Spoonjoy in front, the third window is still the last of Spoonjoy's own to have been there.
        journey.openShoppingListInFrontWindow()
        journey.openAbout()
        journey.app.typeKey("n", modifierFlags: [.command, .shift])
        journey.waitForWindows(3, showing: JourneyID.shoppingCreateRecipe, timeout: JourneyApp.launchTimeout, "New Window behind About Spoonjoy did not open on the Shopping List of the window last in front.")
        journey.waitForWindows(1, showing: JourneyID.kitchenRoot, timeout: JourneyApp.interactionTimeout, "A window other than the first shows the kitchen.")
        journey.attachScreenshot(named: "mac-windows-3-front-page", to: self)

        verifyAfterRelaunch(journey) {
            journey.waitFor(journey.element(JourneyID.shoppingCreateRecipe), timeout: JourneyApp.launchTimeout, "The app did not reopen on the page of its last window.")
        }
    }
}
