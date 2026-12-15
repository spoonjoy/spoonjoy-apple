import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Step timers belong to the chef who started them. A timer keeps running on the device after its chef signs out, and
/// another chef signed in on the same device neither sees it nor stops it, nor is held back by it: their own start sets
/// an alarm of their own, their Cancel stops only theirs, and the first chef finds theirs again, under the same alarm,
/// when they sign back in. A start the first chef's check chose does not happen once another chef has signed in. A
/// timer saved before timers had owners is no one's: its alarm keeps running, and no chef sees, stops or waits on it.
@MainActor
@Suite("CookTimerOwnerJourney", .serialized)
struct CookTimerOwnerJourneyTests {
    static let recipe = "recipe_timer_owner"
    static let step = "step_zest"
    static let lemon = "ing_lemon"
    static let salt = "ing_salt"
    static let oil = "ing_oil"
    static let anotherChefID = "chef_another_cook"

    static let kitchen = SpoonjoyJourneyKitchen(recipes: [
        .init(recipe, "Journey Timer Owner", steps: [
            .init(step, title: "Zest the lemon", "Zest the lemon into a bowl.", minutes: 10, ingredients: [
                .init(lemon, "lemon", 1, "whole"),
                .init(salt, "salt", 1, "tsp"),
                .init(oil, "oil", 2, "tbsp"),
            ]),
            .init("step_serve", title: "Serve", "Spoon the zest over the dish."),
        ]),
    ])

    private static func anotherChefSession() throws -> AuthSession {
        try AuthSession(
            clientID: "cm_screenshot_validation",
            accessToken: "another_access_token",
            refreshToken: "another_refresh_token",
            tokenType: "Bearer",
            expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
            scope: NativeAuthSession.defaultScope,
            accountID: anotherChefID
        )
    }

    /// The timers file as the app keeps it in the kitchen folder.
    private struct SavedTimers: Encodable {
        let alarms: [String: String]
        let clock: CookTimerClock
    }

    private func checked(_ screen: ReinsScreen, _ id: String) -> Bool {
        screen.state["ingredients"]?.arrayValue?.first { $0["id"] == .string(id) }?["checked"] == true
    }

    private func startCooking(_ app: HeadlessApp) async throws {
        try await app.journey.do("startCooking", ["id": .string(Self.recipe)], until: { $0.focus == "cook" && $0.state["step"] == "Step 1 of 2" })
    }

    private func alarms(_ app: HeadlessApp) -> Set<UUID> {
        Set(app.shell.cook.registry.alarmIDsByStep.values)
    }

    @Test func testAnotherChefNeitherSeesNorStopsTheFirstChefsTimerJourney() async throws {
        try await headless {
            var fixtures = SpoonjoyReinsFixtures()
            fixtures.vault = try FixtureTokenVault.signedIn()
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: fixtures)
            try await startCooking(app)
            try await app.journey.do("startTimer", until: { $0.state["ring"]?["running"] == true })
            let recipe = try #require(app.shell.content.recipe(id: Self.recipe))
            let step = try #require(recipe.steps.first)
            let timer = try #require(app.shell.cook.model(recipe).systemTimer)
            let first = try #require(app.shell.cook.registry.alarmIDsByStep.values.first)

            // Another chef signs in on the same device. Their kitchen is their own, so cook mode is driven as its
            // ring is: the recipe the first chef cooked, the step's timer.
            var another = fixtures
            another.vault = FixtureTokenVault(session: try Self.anotherChefSession())
            try await app.relaunch(fixtures: another)
            #expect(app.shell.content.trustedAccountID == Self.anotherChefID)
            #expect(app.shell.cook.entry(recipe: recipe, step: step) == nil, "the second chef's ring shows the first chef's timer")

            // Their Cancel, before they start anything, leaves the first chef's alarm running.
            app.shell.cook.cancelRing(timer, recipe: recipe, step: step)
            #expect(alarms(app) == [first], "the second chef's Cancel stopped the first chef's timer")

            // Their own start sets an alarm of their own, beside the first chef's.
            await app.shell.cook.tapRing(timer, recipe: recipe)
            let both = alarms(app)
            #expect(both.count == 2 && both.contains(first), "the first chef's timer kept the second chef's own from starting")
            #expect(app.shell.cook.scheduledAlarms.count == 1, "the second chef's start set no alarm of their own")
            #expect(app.shell.cook.entry(recipe: recipe, step: step) != nil, "the second chef's ring does not show their own timer")

            // Their Cancel stops only theirs.
            app.shell.cook.cancelRing(timer, recipe: recipe, step: step)
            #expect(alarms(app) == [first], "the second chef's Cancel did not stop exactly their own timer")
            #expect(app.shell.cook.entry(recipe: recipe, step: step) == nil, "the second chef's ring still shows a timer")

            // The first chef signs back in: their timer still runs, under the alarm it started with.
            try await app.relaunch(fixtures: fixtures)
            #expect(app.shell.content.trustedAccountID == SpoonjoyFixtureKitchen.accountID)
            try await startCooking(app)
            #expect(app.screen.state["ring"]?["running"] == true, "the first chef's timer is gone after another chef signed in and out")
            #expect(alarms(app) == [first], "the first chef's timer runs under another alarm than the one it started with")
            #expect(app.screen.actionNames.contains("cancelTimer"), "the first chef cannot stop their own timer")
        }
    }

    @Test func testAStartChosenBeforeAnotherChefSignedInDoesNotHappenJourney() async throws {
        try await headless {
            let vault = try FixtureTokenVault.signedIn()
            var fixtures = SpoonjoyReinsFixtures()
            fixtures.vault = vault
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: fixtures)
            let hold = SpoonjoyReinsVoicePacer()
            app.shell.cook.autoStartHold = hold
            try await startCooking(app)
            for id in [Self.lemon, Self.salt, Self.oil] {
                try await app.journey.do("checkIngredient", ["id": .string(id), "checked": true], until: { checked($0, id) })
            }

            // The last check chose the step's timer; during the pause another chef signs in on the device.
            try await vault.saveSession(try Self.anotherChefSession())
            await app.shell.store.bootstrap()
            #expect(app.shell.content.trustedAccountID == Self.anotherChefID)
            hold.release()
            await app.shell.cook.settle()

            #expect(app.shell.cook.scheduledAlarms.isEmpty, "the first chef's check started a timer after another chef signed in")
            #expect(alarms(app).isEmpty, "a timer runs after another chef signed in during the pause")
            #expect(
                app.shell.content.cookProgress(for: Self.recipe)?.autoStartedStepIDs.isEmpty ?? true,
                "the first chef's start was remembered on the second chef's cook"
            )
        }
    }

    @Test func testATimerSavedBeforeTimersHadOwnersIsNoOnesJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            let unowned = UUID()
            let unownedKey = "\(Self.recipe)#\(Self.step)"
            var clock = CookTimerClock()
            clock.start(alarmID: unowned, duration: 600, now: app.fixtures.now())
            try JSONEncoder().encode(SavedTimers(alarms: [unownedKey: unowned.uuidString], clock: clock))
                .write(to: app.directory.appendingPathComponent("native-cook-timers.json"), options: .atomic)
            try await app.relaunch()
            #expect(app.shell.cook.registry.alarmIDsByStep == [unownedKey: unowned], "the saved timer was not read back")

            try await startCooking(app)
            #expect(app.screen.state["ring"]?["running"] == false, "a timer no chef owns shows as the chef's")
            #expect(!app.screen.actionNames.contains("cancelTimer"), "the chef is offered Cancel on a timer no chef owns")

            // The chef's own start is not held back by it, and their Cancel stops only theirs.
            try await app.journey.do("startTimer", until: { $0.state["ring"]?["running"] == true })
            #expect(app.shell.cook.scheduledAlarms.count == 1, "the timer no chef owns kept the chef's own from starting")
            #expect(app.shell.cook.registry.alarmIDsByStep[unownedKey] == unowned)
            try await app.journey.do("cancelTimer", until: { $0.state["ring"]?["running"] == false })
            #expect(app.shell.cook.registry.alarmIDsByStep == [unownedKey: unowned], "the chef's Cancel stopped the timer no chef owns")
        }
    }
}
