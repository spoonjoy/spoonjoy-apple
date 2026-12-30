import Foundation
import OuroReins
import SpoonjoyCore
import Synchronization
@testable import SpoonjoyReins
import Testing

/// Headless layout journey: the recipe page and cook mode follow the cook's four Print and layout choices, as the web's
/// `RecipeCookView` does (spoonjoy-v2 commit 6bb72807, `test/components/cook/recipe-cook-view.test.tsx`).
@MainActor
@Suite("RecipeLayoutJourney", .serialized)
struct RecipeLayoutJourneyTests {
    static let recipe = "recipe_layout"
    static let rice = "ing_layout_rice"
    static let moreRice = "ing_layout_more_rice"
    static let friend = SpoonjoyJourneyKitchen.Chef(id: "chef_layout_friend", username: "friend")

    static let kitchen = SpoonjoyJourneyKitchen(recipes: [
        .init(recipe, "Journey Garlic Rice", steps: [
            .init("step_layout_cook", title: "Cook", "Cook it.", ingredients: [
                .init(rice, "rice", 1, "cup"),
                .init("ing_layout_salt", "salt", 1, "to taste"),
            ]),
            .init("step_layout_rest", title: "Rest", "Rest it.", ingredients: [.init(moreRice, "Rice", 1, "cup")]),
        ], cooks: [
            .init("spoon_layout_old", on: "2026-02-01T00:00:00.000Z", nextTime: "Less salt."),
            .init("spoon_layout_friend", by: friend, on: "2026-05-01T00:00:00.000Z", nextTime: "Not my note."),
            .init("spoon_layout_new", on: "2026-04-01T00:00:00.000Z", nextTime: "More garlic."),
        ]),
        .init("recipe_layout_other", "Journey Other Rice", steps: [
            .init("step_layout_other", "Cook it.", ingredients: [.init("ing_layout_other", "wild rice", 2, "cup")]),
        ]),
    ])

    private func launch() async throws -> HeadlessApp {
        let app = try await HeadlessApp.launch(Self.kitchen)
        try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })
        return app
    }

    private func layout(_ screen: ReinsScreen, _ key: String) -> ReinsValue? {
        screen.state["recipeLayout"]?[key]
    }

    private func change(_ app: HeadlessApp, _ choice: String, _ on: Bool) async throws {
        try await app.journey.do("changeLayout", ["choice": .string(choice), "on": .bool(on)], until: { screen in
            layout(screen, "choices")?.arrayValue?.first { $0["choice"] == .string(choice) }?["on"] == .bool(on)
        })
    }

    @Test func testTheRecipeOpensOnMiseEnPlaceEachStepsAmountsAndMyNotes() async throws {
        try await headless {
            let app = try await launch()
            #expect(layout(app.screen, "miseEnPlace") == ["2 cups rice", "salt, to taste"])
            #expect(layout(app.screen, "nextTime") == ["More garlic.", "Less salt."])
            #expect(layout(app.screen, "largeText") == false)
            #expect(layout(app.screen, "notice") == .null)
            #expect(app.screen.state["ingredientRows"]?.arrayValue?.map { $0["amount"] } == ["1 cup", "to taste", "1 cup"])

            // The list follows Serves and Units.
            try await app.journey.do("pickUnits", ["system": "metric"], until: { layout($0, "miseEnPlace") == ["475 ml rice", "salt, to taste"] })
            try await app.journey.do("pickUnits", ["system": "original"], until: { layout($0, "miseEnPlace") == ["2 cups rice", "salt, to taste"] })
            try await app.journey.do("incrementServes", until: { layout($0, "miseEnPlace") == ["2 ½ cups rice", "salt, to taste"] })

            // Cook mode's first step has the list and the notes; the next has only its own amounts.
            try await app.journey.do("startCooking", until: { $0.focus == "cook" })
            #expect(layout(app.screen, "miseEnPlace") == ["2 ½ cups rice", "salt, to taste"])
            #expect(layout(app.screen, "nextTime") == ["More garlic.", "Less salt."])
            try await app.journey.do("nextStep", until: { $0.state["step"] == "Step 2 of 2" })
            #expect(layout(app.screen, "miseEnPlace") == [])
            #expect(layout(app.screen, "nextTime") == [])
            #expect(app.screen.state["ingredients"]?.arrayValue?.count == 1)
        }
    }

    @Test func testWithoutAmountsInTheStepsTheListStaysOnEveryStepAndNothingCountsChecks() async throws {
        try await headless {
            let app = try await launch()
            try await app.journey.do("toggleIngredient", ["id": .string(Self.rice)], until: { $0.state["clearProgress"] == true })
            try await change(app, "stepAmounts", false)
            #expect(app.screen.state["ingredientRows"] == [])
            #expect(app.screen.state["checklist"] == [])
            #expect(app.screen.state["steps"]?.arrayValue?.map { $0["ingredients"] } == [[], []])
            #expect(app.screen.state["clearProgress"] == false)
            #expect(!app.screen.actions.contains { ["toggleIngredient", "clearProgress"].contains($0.name) })

            try await app.journey.do("startCooking", until: { $0.focus == "cook" })
            try await app.journey.do("nextStep", until: { $0.state["step"] == "Step 2 of 2" })
            #expect(layout(app.screen, "miseEnPlace") == ["2 cups rice", "salt, to taste"])
            #expect(layout(app.screen, "nextTime") == [])
            #expect(app.screen.state["ingredients"] == [])
            #expect(app.screen.state["page"] == .null)
            #expect(!app.screen.actions.contains { $0.name == "checkIngredient" })

            // The check is still the cook's: the amounts bring it back.
            try await change(app, "stepAmounts", true)
            try await app.journey.do("previousStep", until: { $0.state["step"] == "Step 1 of 2" })
            #expect(app.screen.state["ingredients"]?.arrayValue?.first { $0["id"] == .string(Self.rice) }?["checked"] == true)
        }
    }

    @Test func testWithBothListsOffTheIngredientsAreHiddenUntilShown() async throws {
        try await headless {
            let app = try await launch()
            try await change(app, "miseEnPlace", false)
            #expect(layout(app.screen, "notice") == .null)
            #expect(!app.screen.actions.contains { $0.name == "showIngredients" })
            try await change(app, "stepAmounts", false)
            try await change(app, "notes", false)
            try await change(app, "largeText", true)
            #expect(layout(app.screen, "notice") == "Ingredients are hidden in this layout.")
            #expect(layout(app.screen, "miseEnPlace") == [])
            #expect(layout(app.screen, "nextTime") == [])

            // Cook mode says so on every step, and brings them back in both places.
            try await app.journey.do("startCooking", until: { $0.focus == "cook" })
            #expect(layout(app.screen, "notice") == "Ingredients are hidden in this layout.")
            try await app.journey.do("nextStep", until: { $0.state["step"] == "Step 2 of 2" })
            try await app.journey.do("showIngredients", until: { layout($0, "notice") == .null })
            #expect(app.screen.state["ingredients"]?.arrayValue?.count == 1)
            #expect(layout(app.screen, "largeText") == true, "Show ingredients leaves the other choices")
            try await app.journey.do("previousStep", until: { $0.state["step"] == "Step 1 of 2" })
            #expect(layout(app.screen, "miseEnPlace") == ["2 cups rice", "salt, to taste"])
            #expect(layout(app.screen, "nextTime") == [])
        }
    }

    @Test func testAChoiceHoldsForEveryRecipeAndOutlastsTheApp() async throws {
        try await headless {
            let app = try await launch()
            try await change(app, "miseEnPlace", false)
            try await app.journey.do("goBack", until: { $0.focus == "kitchen" })
            try await app.journey.do("openRecipe", ["id": "recipe_layout_other"], until: { $0.focus == "recipe" })
            #expect(layout(app.screen, "miseEnPlace") == [])
            #expect(!app.shell.recipeLayout.miseEnPlace)

            // The choices are kept with the cook's kitchen, so opening the app again finds them.
            try await app.relaunch()
            #expect(!app.shell.recipeLayout.miseEnPlace)
            #expect(app.shell.recipeLayout.stepAmounts)
        }
    }

    // MARK: On the cook's account

    /// A clock the app and the server both read, which a test moves on.
    private final class Clock: Sendable {
        private let seconds = Mutex<Double>(1_793_000_000)
        var now: Date { Date(timeIntervalSince1970: seconds.withLock { $0 }) }
        func pass(_ time: Double) { seconds.withLock { $0 += time } }
    }

    /// The next cook to sign in here, on the sign-in screen.
    private static let nextCook = "chef_layout_next"

    private func online() async throws -> (app: HeadlessApp, api: SpoonjoyFakeAPI, clock: Clock) {
        let clock = Clock()
        let api = SpoonjoyFakeAPI(recipes: try Self.kitchen.recipeValues(), otherAccounts: ["next_access": Self.nextCook], now: { clock.now })
        // With the online settings surface, which Sign Out needs.
        var fixtures = SpoonjoyReinsFixtures.online(api, base: .online(vault: try .signedIn(), now: { clock.now }))
        fixtures.signInSession = try AuthSession(
            clientID: "cm_next",
            accessToken: "next_access",
            refreshToken: "next_refresh",
            tokenType: "Bearer",
            expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
            scope: NativeAuthSession.defaultScope,
            accountID: Self.nextCook
        )
        let app = try await HeadlessApp.launch(Self.kitchen, fixtures: fixtures)
        try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })
        return (app, api, clock)
    }

    /// Waits until the server has been asked this often.
    private func sent(_ api: SpoonjoyFakeAPI, _ method: String, times: Int, by account: String = SpoonjoyFixtureKitchen.accountID) async throws {
        let deadline = ContinuousClock.now + HeadlessApp.stepDeadline
        while await api.requests(method, "/api/v1/me/recipe-layout").filter({ $0.accountID == account }).count < times {
            try #require(ContinuousClock.now < deadline, "the server never got \(times) \(method)s")
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func testAChoiceReachesTheAccountAndAnotherDevicesChoiceShowsHere() async throws {
        try await headless {
            let (app, api, _) = try await online()
            try await change(app, "largeText", true)
            try await sent(api, "PATCH", times: 1)
            #expect(await api.recipeLayout["largeText"] == true)
            #expect(await api.recipeLayout["notes"] == true, "only what the cook changed is sent")

            await api.chooseLayout("notes", false)
            app.shell.store.requestSync()
            try await app.journey.expect("recipe", describing: "the website's choice shows") { layout($0, "nextTime") == [] }
            #expect(layout(app.screen, "largeText") == true)
            #expect(await api.unexpected.isEmpty)
        }
    }

    @Test func testTheNextCookNeitherSeesNorSendsTheLastOnesChoices() async throws {
        try await headless {
            let (app, api, _) = try await online()
            try await change(app, "largeText", true)
            try await sent(api, "PATCH", times: 1)
            try await app.journey.do("goBack", until: { $0.focus == "kitchen" })
            try await app.journey.do("openSettings", until: { $0.focus == "settings" })
            try await app.journey.do("signOut", until: { $0.focus == "confirmSignOut" })
            try await app.journey.do("confirm", until: { $0.actionNames.contains("closeSettings") })
            #expect(app.shell.recipeLayout == .standard, "signed out, the last cook's choices are gone")
            try await app.journey.do("closeSettings", until: { $0.focus == "signIn" })

            try await app.journey.do("signIn", until: { $0.focus != "signIn" })
            try await sent(api, "GET", times: 1, by: Self.nextCook)
            #expect(app.shell.recipeLayout == .standard)
            #expect(await api.requests("PATCH", "/api/v1/me/recipe-layout").map(\.accountID) == [SpoonjoyFixtureKitchen.accountID])
            #expect(await api.recipeLayout["largeText"] == true, "the first cook's choice stays on their account")
        }
    }

    @Test func testChoicesMadeOfflineShowAtOnceAndTheNewestOfEachWins() async throws {
        try await headless {
            let (app, api, clock) = try await online()
            try await sent(api, "GET", times: 1)
            await api.setOffline(true)
            try await change(app, "stepAmounts", false)
            clock.pass(60)
            try await change(app, "notes", false)
            // The website changes one of them after that, before this device is back.
            clock.pass(600)
            await api.chooseLayout("stepAmounts", true)
            clock.pass(60)

            // They outlast the app, and show before there is a connection.
            try await app.relaunch()
            try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })
            #expect(layout(app.screen, "stepAmounts") == false)
            #expect(layout(app.screen, "nextTime") == [])

            await api.setOffline(false)
            app.shell.store.requestSync()
            try await sent(api, "PATCH", times: 2)
            try await app.journey.expect("recipe", describing: "the website's later choice stands") { layout($0, "stepAmounts") == true }
            #expect(layout(app.screen, "nextTime") == [], "notes were changed last on this device")
            #expect(await api.recipeLayout == ["miseEnPlace": true, "stepAmounts": true, "notes": false, "largeText": false])
            // One at a time, each with its own age, the oldest first.
            let bodies = await api.requests("PATCH", "/api/v1/me/recipe-layout").compactMap(\.json)
            #expect(bodies.map { $0["changedSecondsAgo"] as? Double } == [720, 660])
            #expect(bodies.map { Set($0.keys) } == [["changedSecondsAgo", "stepAmounts"], ["changedSecondsAgo", "notes"]])
        }
    }
}
