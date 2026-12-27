import SpoonjoyCore
import XCTest

/// Changes the server turns down, on a cookbook's page and the shopping list: each says what wasn't changed and why, on
/// screen, without scrolling. What every kind of failure says is proved in `ChangeFailureTests`; this proves the
/// real server's refusals reach the person. Another device makes each change impossible while its page is open.
@MainActor
final class RefusedChangesJourney: JourneyTestCase {
    func testRefusedCookbookChangesJourney() async throws {
        let account = try JourneyAccounts.account(2)
        let token = try JourneyAccounts.runToken()
        let (title, taken) = ("Journey \(token) Shelf J706", "Journey \(token) Taken J706")
        let inside = "Journey \(token) Inside J706"
        let qa = try await JourneyQAClient.signIn(account)
        let cookbookID = try await qa.createCookbook(title: title)
        _ = try await qa.createCookbook(title: taken)
        let insideID = try await qa.createRecipe(title: inside, steps: Self.steps)
        _ = try await qa.createRecipe(title: "Journey \(token) Outside J706", steps: Self.steps)
        try await qa.addRecipe(insideID, toCookbook: cookbookID)

        let journey = JourneyApp.launchFresh()
        let capture = capture(journey)
        signIn(account, in: journey)
        let link = try XCTUnwrap(URL(string: "spoonjoy://cookbooks/\(cookbookID)"))
        journey.openLink(link)
        openTools(in: journey)
        journey.replaceText(in: JourneyID.cookbookTitleField, with: taken)
        journey.pressReturn()
        journey.tap(JourneyID.cookbookRename)
        assertFailure("Couldn't rename \(title)", in: journey)
        try capture.shootPortraitSchemes("cookbook-rename-refused")
        verifyAfterRelaunch(journey) {
            journey.openLink(link)
            openTools(in: journey)
            journey.assertFieldValue(JourneyID.cookbookTitleField, equals: title)
        }

        // Its cook deletes the cookbook on another device. The account can hold other journeys' recipes, so whichever the
        // picker offers is the one that can't be added.
        try await qa.deleteCookbook(cookbookID)
        tap(JourneyID.cookbookAdd, in: journey)
        assertFailure("Couldn't add ", in: journey)
        try capture.shootPortraitSchemes("cookbook-add-refused")

        tap(JourneyID.cookbookDelete, in: journey)
        journey.tap(JourneyID.cookbookConfirm)
        assertFailure("Couldn't delete \(title)", in: journey)
        try capture.shootPortraitSchemes("cookbook-delete-refused")

        journey.app.swipeDown()
        tap(JourneyID.cookbookRemove, in: journey)
        journey.tap(JourneyID.cookbookConfirm)
        assertFailure("Couldn't remove \(inside)", in: journey)
        try capture.shootPortraitSchemes("cookbook-remove-refused")
    }

    func testRefusedShoppingChangeJourney() async throws {
        let account = try JourneyAccounts.account(2)
        let token = try JourneyAccounts.runToken().lowercased()
        let (name, keptName) = ("journey \(token) plums j706", "journey \(token) pears j706")
        let qa = try await JourneyQAClient.signIn(account)
        try await qa.addShoppingItem(name: name, quantity: 2, unit: "each")
        try await qa.addShoppingItem(name: keptName, quantity: 2, unit: "each")
        let list = try await qa.shoppingList(waitingForItemNamed: keptName)
        let item = try XCTUnwrap(list.receiptItems.first { $0.name.localizedCaseInsensitiveContains(name) })
        let kept = try XCTUnwrap(list.receiptItems.first { $0.name.localizedCaseInsensitiveContains(keptName) })

        let journey = JourneyApp.launchFresh()
        let capture = capture(journey)
        signIn(account, in: journey)
        journey.openTab(JourneyCopy.shoppingTab)
        let row = journey.element(JourneyID.shoppingItem(item.id))
        XCTAssertTrue(row.waitForExistence(timeout: JourneyApp.networkTimeout), "The list does not show the item. Screen: \(journey.screen)")
        journey.scrollClearOfBars(row)

        try await qa.deleteShoppingItem(item.id)
        row.tap()
        assertFailure("Couldn't move \(item.name) to Basket", id: JourneyID.shoppingFailure, in: journey)
        XCTAssertTrue(row.waitForNonExistence(timeout: JourneyApp.interactionTimeout), "The item is still on the list. Screen: \(journey.screen)")
        try capture.shootPortraitSchemes("shopping-check-refused")
        verifyAfterRelaunch(journey) {
            journey.openTab(JourneyCopy.shoppingTab)
            XCTAssertTrue(
                journey.element(JourneyID.shoppingItem(kept.id)).waitForExistence(timeout: JourneyApp.networkTimeout),
                "The list did not load. Screen: \(journey.screen)"
            )
            XCTAssertFalse(row.exists, "The removed item came back. Screen: \(journey.screen)")
        }
    }

    private static let steps = [
        RecipeStepDraft(stepNum: 1, stepTitle: "Simmer", description: "Simmer it.", duration: nil, ingredients: [], outputStepNums: []),
    ]

    private func capture(_ journey: JourneyApp) -> ParityCapture {
        ParityCapture(journey: journey, device: ParityCapture.deviceName) { [self] name in
            journey.attachScreenshot(named: name, to: self)
        }
    }

    private func signIn(_ account: JourneyAccount, in journey: JourneyApp) {
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen."
        )
    }

    private func openTools(in journey: JourneyApp) {
        let tools = journey.element(JourneyID.cookbookOwnerTools)
        XCTAssertTrue(tools.waitForExistence(timeout: JourneyApp.networkTimeout), "The cookbook page has no owner tools. Screen: \(journey.screen)")
        journey.swipeUpUntilHittable(tools)
        tools.tap()
        XCTAssertTrue(journey.element(JourneyID.cookbookTitleField).waitForExistence(timeout: JourneyApp.interactionTimeout), "The owner tools did not open. Screen: \(journey.screen)")
    }

    /// Scrolls to a control on the page, then taps it.
    private func tap(_ id: String, in journey: JourneyApp) {
        journey.scrollClearOfBars(journey.element(id))
        journey.tap(id)
    }

    /// The message is on screen without scrolling, so the person who tapped sees it.
    private func assertFailure(
        _ title: String,
        id: String = JourneyID.cookbookFailure,
        in journey: JourneyApp,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let message = journey.element(id, descendantLabelContaining: title)
        let isShown = expectation(for: NSPredicate(format: "exists == true AND isHittable == true"), evaluatedWith: message)
        XCTAssertEqual(
            XCTWaiter().wait(for: [isShown], timeout: JourneyApp.networkTimeout), .completed,
            "Nothing on screen says \(title). Screen: \(journey.screen)", file: file, line: line
        )
    }
}
