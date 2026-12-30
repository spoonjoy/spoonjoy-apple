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

    /// Nobody who signs in next gets a page from before: not on the window that stayed behind on Settings, and not on
    /// the one New Window opens from it (#840).
    func testSigningInAgainStartsEveryWindowAfreshJourney() throws {
        let account = try JourneyAccounts.account(1)
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        journey.waitFor(journey.element(JourneyID.kitchenRoot), timeout: JourneyApp.networkTimeout, "Signing in did not open the kitchen.")

        journey.openSecondWindow()
        journey.openShoppingListInFrontWindow()
        journey.openSettingsInFrontWindow()
        journey.signOutInFrontWindow()
        journey.app.activate()

        journey.showOtherWindow()
        journey.waitFor(journey.element(JourneyID.passwordSignIn, in: journey.frontWindow), timeout: JourneyApp.interactionTimeout, "The window that was on the kitchen is not in front.")
        journey.signIn(as: account.username, password: account.password)
        journey.waitForWindows(1, showing: JourneyID.kitchenRoot, timeout: JourneyApp.networkTimeout, "Signing in again did not open the kitchen, or took the other window off Settings.")

        journey.showOtherWindow()
        journey.waitFor(journey.element(JourneyID.settingsSignOut, in: journey.frontWindow), timeout: JourneyApp.interactionTimeout, "The window on Settings is not in front.")
        journey.app.typeKey("n", modifierFlags: [.command, .shift])
        journey.waitForWindows(3, timeout: JourneyApp.launchTimeout, "New Window opened no third window.")
        journey.waitForWindows(2, showing: JourneyID.kitchenRoot, timeout: JourneyApp.interactionTimeout, "New Window opened a page from before the sign-out.")
        journey.attachScreenshot(named: "mac-windows-4-signed-in-again", to: self)

        verifyAfterRelaunch(journey) {
            journey.waitFor(journey.element(JourneyID.kitchenRoot), timeout: JourneyApp.launchTimeout, "The app reopened on a page from before the sign-out.")
        }
    }

    /// New Window opens on the page of the window in front, not on the last page any window turned to (#840).
    func testNewWindowOpensOnThePageOfTheWindowInFrontJourney() throws {
        let journey = try openNewWindows(launchBringsNoWindow: false)
        verifyAfterRelaunch(journey) {
            journey.waitFor(journey.element(JourneyID.shoppingCreateRecipe), timeout: JourneyApp.launchTimeout, "The app did not reopen on the page of its last window.")
        }
    }

    /// The same when the launch brings up no window and the app opens one itself, which the menus' own focus misses.
    func testNewWindowOpensOnThePageOfAWindowTheAppOpenedItselfJourney() throws {
        let journey = try openNewWindows(launchBringsNoWindow: true)
        verifyAfterRelaunch(journey) {
            journey.waitFor(journey.element(JourneyID.shoppingCreateRecipe), timeout: JourneyApp.launchTimeout, "The app did not reopen on the page of its last window.")
        }
    }

    /// The window the app opened itself is kept when it closes. Brought back, it answers the menus again.
    func testTheAppsOwnWindowAnswersTheMenusOnceItIsBackJourney() throws {
        let account = try JourneyAccounts.account(1)
        let journey = JourneyApp.launchFresh(bringingNoWindow: true)
        journey.signIn(as: account.username, password: account.password)
        journey.waitFor(journey.element(JourneyID.kitchenRoot), timeout: JourneyApp.networkTimeout, "Signing in did not open the kitchen.")
        journey.openShoppingListInFrontWindow()

        journey.app.typeKey("w", modifierFlags: .command)
        journey.waitForWindows(0, timeout: JourneyApp.interactionTimeout, "The window did not close.")
        try journey.reopen()
        journey.waitForWindows(1, showing: JourneyID.shoppingCreateRecipe, timeout: JourneyApp.launchTimeout, "Opening the app again did not bring its window back on the Shopping List.")
        journey.app.typeKey(",", modifierFlags: .command)
        journey.waitFor(journey.element(JourneyID.settingsSignOut, in: journey.frontWindow), timeout: JourneyApp.launchTimeout, "The window that came back did not turn to Settings.")

        verifyAfterRelaunch(journey) {
            journey.waitFor(journey.element(JourneyID.shoppingCreateRecipe), timeout: JourneyApp.launchTimeout, "The app did not reopen on the last page before Settings.")
        }
    }

    /// Before each New Window, the window in front shows one page and the last page any window turned to is the other.
    private func openNewWindows(launchBringsNoWindow: Bool) throws -> JourneyApp {
        let account = try JourneyAccounts.account(1)
        let journey = JourneyApp.launchFresh(bringingNoWindow: launchBringsNoWindow)
        journey.signIn(as: account.username, password: account.password)
        journey.waitFor(journey.element(JourneyID.kitchenRoot), timeout: JourneyApp.networkTimeout, "Signing in did not open the kitchen.")

        journey.openSecondWindow()
        journey.openShoppingListInFrontWindow()
        journey.showOtherWindow()
        journey.waitFor(journey.element(JourneyID.kitchenRoot, in: journey.frontWindow), timeout: JourneyApp.interactionTimeout, "The first window is not in front.")
        journey.app.typeKey("n", modifierFlags: [.command, .shift])
        journey.waitForWindows(3, timeout: JourneyApp.launchTimeout, "New Window opened no third window.")
        journey.waitForWindows(2, showing: JourneyID.kitchenRoot, timeout: JourneyApp.interactionTimeout, "The third window did not open on the kitchen of the window in front.")

        journey.app.typeKey("w", modifierFlags: .command)
        journey.waitForWindows(2, timeout: JourneyApp.interactionTimeout, "The third window did not close.")
        journey.showOtherWindow()
        journey.waitFor(journey.element(JourneyID.shoppingCreateRecipe, in: journey.frontWindow), timeout: JourneyApp.interactionTimeout, "The window on the Shopping List is not in front.")
        journey.openAbout()
        journey.app.typeKey("n", modifierFlags: [.command, .shift])
        journey.waitForWindows(2, showing: JourneyID.shoppingCreateRecipe, timeout: JourneyApp.launchTimeout, "New Window behind About Spoonjoy did not open on the Shopping List of the window last in front.")
        journey.waitForWindows(1, showing: JourneyID.kitchenRoot, timeout: JourneyApp.interactionTimeout, "A window other than the first shows the kitchen.")
        journey.attachScreenshot(named: "mac-windows-3-front-page", to: self)
        return journey
    }

    /// Throwaway: the same key with the old action behind it. This one should fail.
    func testOldNewWindowShouldFailJourney() throws {
        let journey = JourneyApp.launchFresh()
        journey.app.launchEnvironment["PROBE_OLD_NEW_WINDOW"] = "1"
        journey.relaunch()
        journey.waitFor(journey.element(JourneyID.passwordSignIn), timeout: JourneyApp.launchTimeout, "The relaunch did not show sign-in.")
        journey.app.typeKey("n", modifierFlags: [.command, .shift])
        journey.waitForWindows(2, timeout: JourneyApp.interactionTimeout, "OLD ACTION: New Window opened no second window.")
    }

    /// Throwaway: the old Settings command, which turned every window. This one should fail.
    func testOldSettingsShouldFailJourney() throws {
        let journey = try signedInAgain(with: "PROBE_OLD_SETTINGS")
        journey.openSecondWindow()
        journey.openSettingsInFrontWindow()
    }

    /// Throwaway: a store for each window, as before. Signing out in one should leave the other on its kitchen, so this
    /// one should fail.
    func testOldStoresShouldFailJourney() throws {
        let journey = try signedInAgain(with: "PROBE_OLD_STORES")
        journey.openSecondWindow()
        journey.openSettingsInFrontWindow()
        journey.signOutInFrontWindow()
        journey.waitForWindows(0, showing: JourneyID.kitchenRoot, timeout: JourneyApp.interactionTimeout, "OLD STORES: signing out in one window left the other on the kitchen.")
    }

    /// Throwaway: the menus' own focus decides, as before. About Spoonjoy should lose the page, so this one should fail.
    func testOldFocusBehindAboutShouldFailJourney() throws {
        JourneyApp.probe = "PROBE_OLD_FOCUS"
        _ = try openNewWindows(launchBringsNoWindow: false)
    }

    /// Throwaway: the same for a window the app opened itself, which should fail at the first New Window from it.
    func testOldFocusOnTheAppsOwnWindowShouldFailJourney() throws {
        JourneyApp.probe = "PROBE_OLD_FOCUS"
        _ = try openNewWindows(launchBringsNoWindow: true)
    }

    /// Throwaway: every window keeps its page over a sign-out, as before. This one should fail.
    func testOldPagesShouldFailJourney() throws {
        JourneyApp.probe = "PROBE_OLD_PAGES"
        try testSigningInAgainStartsEveryWindowAfreshJourney()
    }

    private func signedInAgain(with probe: String) throws -> JourneyApp {
        let account = try JourneyAccounts.account(1)
        let journey = JourneyApp.launchFresh()
        journey.app.launchEnvironment[probe] = "1"
        journey.relaunch()
        journey.signIn(as: account.username, password: account.password)
        journey.waitFor(journey.element(JourneyID.kitchenRoot), timeout: JourneyApp.networkTimeout, "Signing in did not open the kitchen.")
        return journey
    }
}
