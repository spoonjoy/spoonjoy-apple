import SpoonjoyCore
import XCTest

/// Two iPad windows are one account's (#935). Signing out in one used to leave the other on the page and the search of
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
        let before = journey.waitForWindows(2, settled: recipeBesideSearch)
        XCTAssertTrue(recipeBesideSearch(before), "The recipe is not open beside the search: \(before). Screen: \(journey.screen)")
        XCTAssertTrue(journey.windowSearches.contains("[\(title)]"), "No window holds the search: \(journey.windowSearches).")
        journey.attachScreenshot(named: "window-sign-out-1-two-windows", to: self, wholeScreen: true)

        // The recipe's window is in front, so it is the one that turns to Settings and signs out.
        journey.openLink(try XCTUnwrap(URL(string: "spoonjoy://settings")))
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
        let after = journey.waitForWindows(2, settled: everyWindowOnTheKitchen)
        journey.attachScreenshot(named: "window-sign-out-2-next-account", to: self, wholeScreen: true)
        XCTAssertGreaterThanOrEqual(after.count, 2, "The other window is gone: \(after). Screen: \(journey.screen)")
        XCTAssertTrue(everyWindowOnTheKitchen(after), "A window still shows the first account's page: \(after). Screen: \(journey.screen)")
        XCTAssertEqual(Set(journey.windowSearches), ["[]"], "A window still holds the first account's search.")

        verifyAfterRelaunch(journey) {
            let restored = journey.waitForWindowsRestored(to: after)
            XCTAssertFalse(restored.isEmpty, "No window came back after a relaunch. Screen: \(journey.screen)")
            XCTAssertTrue(everyWindowOnTheKitchen(restored), "A window reopened on the first account's page: \(restored). Screen: \(journey.screen)")
        }
    }
}
