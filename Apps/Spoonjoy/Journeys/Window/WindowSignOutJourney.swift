import SpoonjoyCore
import XCTest

/// Every iPad window is one account's (#935). Signing out in one used to leave the others on the page and the search of
/// the account before, for whoever signed in next.
@MainActor
final class WindowSignOutJourney: JourneyTestCase {
    func testTheNextAccountFindsEveryWindowOnTheKitchenJourney() async throws {
        let first = try JourneyAccounts.account(1)
        let next = try JourneyAccounts.account(2)
        let title = "Journey \(try JourneyAccounts.runToken()) Two Windows"
        let qa = try await JourneyQAClient.signIn(first)
        let recipeID = try await qa.createRecipe(title: title, steps: JourneyRecipes.filoSteps)
        var search = try XCTUnwrap(URLComponents(string: "spoonjoy://search"))
        search.queryItems = [URLQueryItem(name: "q", value: title)]
        let searchLink = try XCTUnwrap(search.url)

        let journey = JourneyApp.launchFresh()
        journey.signIn(as: first.username, password: first.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen. Screen: \(journey.screen)"
        )
        journey.openLink(searchLink)
        let result = journey.element(JourneyID.searchResult, labelContaining: title)
        XCTAssertTrue(result.waitForExistence(timeout: JourneyApp.networkTimeout), "Search does not find \(title). Screen: \(journey.screen)")
        result.press(forDuration: 1.2)
        let openInNewWindow = journey.copy(JourneyCopy.openInNewWindow)
        XCTAssertTrue(
            openInNewWindow.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "The result's menu has no Open in New Window. Screen: \(journey.screen)"
        )
        openInNewWindow.tap()
        let recipeBesideSearch: @Sendable ([String]) -> Bool = { windows in
            windows.contains { $0.contains(recipeID) } && windows.contains { $0.contains(" search") }
        }
        let opened = journey.waitForWindows(2, settled: recipeBesideSearch)
        XCTAssertTrue(recipeBesideSearch(opened), "The recipe is not open beside the search: \(opened). Screen: \(journey.screen)")
        journey.attachScreenshot(named: "window-sign-out-1-two-windows", to: self, wholeScreen: true)

        // From here on nothing opens a link, which starts the app again and empties every window by itself.
        let movedWindow = try XCTUnwrap(opened.first { $0.contains(recipeID) }?.components(separatedBy: " ").first)
        journey.work(inWindow: movedWindow)

        // That window goes elsewhere, and asking for the recipe again leaves it there and opens another.
        if journey.hasSidebar {
            journey.chooseInSidebar(JourneyCopy.recipesSidebarRow)
        } else {
            journey.openTab(JourneyCopy.recipesTab)
        }
        let row = journey.element(JourneyID.recipesRow, labelContaining: title)
        XCTAssertTrue(row.waitForExistence(timeout: JourneyApp.networkTimeout), "Recipes does not list \(title). Screen: \(journey.screen)")
        row.press(forDuration: 1.2)
        XCTAssertTrue(
            openInNewWindow.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "The row's menu has no Open in New Window. Screen: \(journey.screen)"
        )
        openInNewWindow.tap()
        let again = journey.waitForWindows(3, settled: recipeBesideSearch)
        XCTAssertTrue(again.contains("\(movedWindow) recipes"), "The window on Recipes was moved: \(again). Screen: \(journey.screen)")
        let recipeWindow = try XCTUnwrap(
            again.first { $0.contains(recipeID) }?.components(separatedBy: " ").first,
            "No window shows the recipe: \(again). Screen: \(journey.screen)"
        )
        journey.work(inWindow: recipeWindow)

        if journey.hasSidebar {
            journey.chooseInSidebar(JourneyCopy.settingsSidebarRow)
        } else {
            journey.openTab(JourneyCopy.kitchenTab)
            journey.openSettings()
        }
        XCTAssertTrue(
            journey.element(JourneyID.settingsSignOut).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Settings did not open. Screen: \(journey.screen)"
        )
        let before = journey.windowProbes
        XCTAssertTrue(before.contains { !$0.hasPrefix(recipeWindow) && $0.contains(" search") }, "The other window left its search before the sign-out: \(before).")
        XCTAssertTrue(journey.windowSearches.contains("[\(title)]"), "The other window's search is empty before the sign-out: \(journey.windowSearches).")
        journey.signOut()
        journey.tap(JourneyID.settingsSignIn)
        journey.signIn(as: next.username, password: next.password)
        let everyWindowOnTheKitchen: @Sendable ([String]) -> Bool = { windows in
            windows.allSatisfy { $0.hasSuffix(" kitchen") }
        }
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in as the next account did not open the kitchen. Screen: \(journey.screen)"
        )
        let after = journey.waitForWindows(3, settled: everyWindowOnTheKitchen)
        journey.attachScreenshot(named: "window-sign-out-2-next-account", to: self, wholeScreen: true)
        XCTAssertGreaterThanOrEqual(after.count, 3, "A window is gone: \(after). Screen: \(journey.screen)")
        XCTAssertTrue(everyWindowOnTheKitchen(after), "A window still shows the first account's page: \(after). Screen: \(journey.screen)")
        XCTAssertEqual(Set(journey.windowSearches), ["[]"], "A window still holds the first account's search.")

        journey.window = nil
        verifyAfterRelaunch(journey) {
            let restored = journey.waitForWindowsRestored(to: after)
            XCTAssertFalse(restored.isEmpty, "No window came back after a relaunch. Screen: \(journey.screen)")
            XCTAssertTrue(everyWindowOnTheKitchen(restored), "A window reopened on the first account's page: \(restored). Screen: \(journey.screen)")
            XCTAssertEqual(Set(journey.windowSearches), ["[]"], "A window reopened on the first account's search.")
        }
    }
}
