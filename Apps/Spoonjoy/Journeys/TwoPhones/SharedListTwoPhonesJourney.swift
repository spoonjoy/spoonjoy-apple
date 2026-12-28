import OuroHXTesting
import SpoonjoyCore
import XCTest

/// Two people shop from one list, each on their own iPhone. The owner adds milk; the other sees it without doing
/// anything, checks it off and adds eggs; the owner sees both. The owner then lets them only look, and last takes them
/// out. The Two phones job runs both tests together.
///
/// The household is set up through the API, as the website would: the app can't yet start or join one.
@MainActor
final class SharedListTwoPhonesJourney: JourneyTestCase {
    private static let listSignal = "list"
    private static let milkSignal = "milk"
    private static let eggsSignal = "eggs"
    private static let viewOnlySignal = "viewOnly"
    private static let sawViewOnlySignal = "sawViewOnly"
    private static let removedSignal = "removed"
    private static let listName = "Groceries"
    private static let otherPhoneTimeout: TimeInterval = 480
    /// An open list asks for changes every 10 seconds, and waits longer after a failed try.
    private static let changeTimeout: TimeInterval = 90

    /// Phone A.
    func testOwnerSharesAListJourney() async throws {
        let phone = try OuroPhone(self)
        let owner = try JourneyAccounts.account(1)
        let guest = try JourneyAccounts.account(2)
        let server = try await JourneyQAClient.signIn(owner)
        // Awaited first: XCTUnwrap takes an autoclosure, which can't wait.
        let started = try await server.household(.start(name: "Journey kitchen"))
        let household = try XCTUnwrap(started.household)
        let added = try await server.household(.addList(householdID: household.id, name: Self.listName))
        let listID = try XCTUnwrap(added.listID)
        let invited = try await server.household(.invite(householdID: household.id, role: .member))
        let invite = try XCTUnwrap(invited.invite?.url)
        let joined = try await JourneyQAClient.signIn(guest).household(.join(inviteURL: invite)).household
        let guestID = try XCTUnwrap(joined?.members.first { $0.username == guest.username }?.userID)

        let journey = signIn(as: owner)
        open(listID, in: journey)
        try phone.post(Self.listSignal, listID)
        add("Milk", in: journey)
        _ = try phone.wait(for: Self.milkSignal, timeout: Self.otherPhoneTimeout)
        assertChecked("Milk", in: journey)
        _ = try phone.wait(for: Self.eggsSignal, timeout: Self.otherPhoneTimeout)
        assertShows("Eggs", in: journey)
        XCTAssertTrue(
            journey.element(JourneyID.sharedListItem, labelContaining: guest.username).waitForExistence(timeout: JourneyApp.networkTimeout),
            "The list doesn't say who added the eggs. Screen: \(journey.screen)"
        )
        phone.shot("owner-sees-both")

        verifyAfterRelaunch(journey) {
            journey.openTab(JourneyCopy.shoppingTab)
            // Shopping reopens on the list it showed last.
            assertChecked("Milk", in: journey)
            assertShows("Eggs", in: journey)
        }

        let version = try XCTUnwrap(joined?.members.first { $0.userID == guestID }?.version)
        try await server.household(.setRole(householdID: household.id, userID: guestID, role: .viewer, baseVersion: version))
        try phone.post(Self.viewOnlySignal)
        _ = try phone.wait(for: Self.sawViewOnlySignal, timeout: Self.otherPhoneTimeout)
        try await server.household(.removeMember(householdID: household.id, userID: guestID))
        try phone.post(Self.removedSignal)
    }

    /// Phone B.
    func testGuestShopsFromTheListJourney() async throws {
        let phone = try OuroPhone(self)
        let guest = try JourneyAccounts.account(2)
        let listID = try phone.wait(for: Self.listSignal, timeout: Self.otherPhoneTimeout)
        let journey = signIn(as: guest)
        open(listID, in: journey)
        let milk = assertShows("Milk", in: journey)
        milk.tap()
        assertChecked("Milk", in: journey)
        try phone.post(Self.milkSignal)
        add("Eggs", in: journey)
        try phone.post(Self.eggsSignal)
        phone.shot("guest-shops")

        // Their own list is one choice away, and doesn't have the shared items.
        choose("own", in: journey)
        XCTAssertTrue(journey.element(JourneyID.sharedListItem).waitForNonExistence(timeout: JourneyApp.interactionTimeout), "The cook's own list still shows the shared items. Screen: \(journey.screen)")
        choose(listID, in: journey)
        assertChecked("Milk", in: journey)

        _ = try phone.wait(for: Self.viewOnlySignal, timeout: Self.otherPhoneTimeout)
        XCTAssertTrue(journey.element(JourneyID.sharedListViewOnly).waitForExistence(timeout: Self.changeTimeout), "The list doesn't say the cook can only see it. Screen: \(journey.screen)")
        XCTAssertFalse(journey.element(JourneyID.sharedListField).exists, "A view-only cook can still add. Screen: \(journey.screen)")
        assertShows("Milk", in: journey)
        phone.shot("guest-can-only-look")
        try phone.post(Self.sawViewOnlySignal)

        _ = try phone.wait(for: Self.removedSignal, timeout: Self.otherPhoneTimeout)
        XCTAssertTrue(journey.element(JourneyID.sharedListShowOwn).waitForExistence(timeout: Self.changeTimeout), "The list stays after the cook was taken out. Screen: \(journey.screen)")
        phone.shot("guest-list-is-gone")
        journey.tap(JourneyID.sharedListShowOwn)
        verifyAfterRelaunch(journey) {
            journey.openTab(JourneyCopy.shoppingTab)
            XCTAssertTrue(journey.element(JourneyID.shoppingCreateRecipe).waitForExistence(timeout: JourneyApp.networkTimeout), "Shopping didn't reopen on the cook's own list. Screen: \(journey.screen)")
            XCTAssertFalse(journey.element(JourneyID.sharedListGone).exists)
        }
    }

    private func signIn(as account: JourneyAccount) -> JourneyApp {
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen. Screen: \(journey.screen)"
        )
        return journey
    }

    private func open(_ listID: String, in journey: JourneyApp) {
        journey.openTab(JourneyCopy.shoppingTab)
        choose(listID, in: journey)
        XCTAssertTrue(journey.element(JourneyID.sharedListField).waitForExistence(timeout: JourneyApp.networkTimeout), "The shared list did not open. Screen: \(journey.screen)")
    }

    /// Picks a list in the title's menu.
    private func choose(_ listID: String, in journey: JourneyApp) {
        journey.openTitleMenu()
        journey.tap(JourneyID.shoppingChoice(listID))
    }

    private func add(_ text: String, in journey: JourneyApp) {
        journey.enterText(text, into: JourneyID.sharedListField)
        journey.pressReturn()
        assertShows(text, in: journey)
    }

    @discardableResult
    private func assertShows(_ text: String, in journey: JourneyApp) -> XCUIElement {
        let item = journey.element(JourneyID.sharedListItem, labelContaining: text)
        XCTAssertTrue(item.waitForExistence(timeout: Self.changeTimeout), "\(text) isn't on the list. Screen: \(journey.screen)")
        return item
    }

    private func assertChecked(_ text: String, in journey: JourneyApp) {
        let item = assertShows(text, in: journey)
        let checked = NSPredicate { object, _ in ["1", "checked"].contains((object as? XCUIElement)?.value as? String) }
        let outcome = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: checked, object: item)], timeout: Self.changeTimeout)
        XCTAssertEqual(outcome, .completed, "\(text) isn't checked off. Screen: \(journey.screen)")
    }
}
