import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// The recipe page and cook mode, headless: one cook of a recipe has one set of checks, as on the web, where the page
/// and cook mode share them. What the page checks, cook mode shows; what cook mode changes, the page shows; Clear
/// progress clears both; a relaunch keeps them; another account on the same device starts with none of them. A check the
/// cook makes counts the same on either: one that completes a timed step starts its timer, which the page shows and can
/// stop, at most once in a cook. Opening or restoring either view never starts a timer.
@MainActor
@Suite("RecipePageCookChecksJourney", .serialized)
struct RecipePageCookChecksJourneyTests {
    static let recipe = "recipe_page_cook"
    static let lemon = "ing_lemon"
    static let salt = "ing_salt"
    static let oil = "ing_oil"

    static let kitchen = SpoonjoyJourneyKitchen(recipes: [
        .init(recipe, "Journey Page And Cook", steps: [
            .init("step_zest", title: "Zest the lemon", "Zest the lemon into a bowl.", minutes: 10, ingredients: [
                .init(lemon, "lemon", 1, "whole"),
                .init(salt, "salt", 1, "tsp"),
                .init(oil, "oil", 2, "tbsp"),
            ]),
            .init("step_serve", title: "Serve", "Spoon the zest over the dish."),
        ]),
    ])

    private func pageChecked(_ screen: ReinsScreen, _ id: String) -> Bool {
        screen.state["checklist"]?[0]?.arrayValue?.first { $0["id"] == .string(id) }?["checked"] == true
    }

    private func cookChecked(_ screen: ReinsScreen, _ id: String) -> Bool {
        screen.state["ingredients"]?.arrayValue?.first { $0["id"] == .string(id) }?["checked"] == true
    }

    /// Another chef signed in on the same device, as after a sign-out and a different sign-in.
    private static func anotherChef() throws -> FixtureTokenVault {
        FixtureTokenVault(session: try AuthSession(
            clientID: "cm_screenshot_validation",
            accessToken: "another_access_token",
            refreshToken: "another_refresh_token",
            tokenType: "Bearer",
            expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
            scope: NativeAuthSession.defaultScope,
            accountID: "chef_another_cook"
        ))
    }

    /// Opens the recipe page with `checked` checked on it.
    private func openRecipe(_ app: HeadlessApp, checking checked: [String]) async throws {
        try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })
        for id in checked {
            try await app.journey.do("toggleIngredient", ["id": .string(id)], until: { pageChecked($0, id) })
        }
    }

    private func startCooking(_ app: HeadlessApp) async throws {
        try await app.journey.do("startCooking", until: { $0.focus == "cook" && $0.state["step"] == "Step 1 of 2" })
    }

    @Test func testCookModeOpensOnThePagesChecksJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [Self.lemon, Self.salt])
            try await startCooking(app)
            #expect(
                cookChecked(app.screen, Self.lemon) && cookChecked(app.screen, Self.salt) && !cookChecked(app.screen, Self.oil),
                "cook mode opened without the checks the page made"
            )
        }
    }

    @Test func testAPageCheckStartsTheStepsTimerWhichThePageShowsAndStopsJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [Self.lemon, Self.salt, Self.oil])
            await app.shell.cook.settle()
            #expect(app.shell.cook.registry.runningStepIDs(forRecipe: Self.recipe, owner: app.shell.cook.owner) == ["step_zest"], "the page's check left the step's timer unstarted")
            try await app.journey.expect("recipe", describing: "the page shows the step's running timer with a way to stop it") {
                $0.state["timers"]?.arrayValue?.contains { $0["step"] == "step_zest" } == true && $0.actionNames.contains("cancelTimer")
            }

            // Stopping it on the page, then unchecking and rechecking there, starts nothing: checks start it once a cook.
            try await app.journey.do("cancelTimer", ["step": "step_zest"], until: { $0.state["timers"]?.arrayValue?.isEmpty ?? true })
            try await app.journey.do("toggleIngredient", ["id": .string(Self.oil)], until: { !pageChecked($0, Self.oil) })
            try await app.journey.do("toggleIngredient", ["id": .string(Self.oil)], until: { pageChecked($0, Self.oil) })
            await app.shell.cook.settle()
            #expect(app.shell.cook.registry.runningStepIDs(forRecipe: Self.recipe, owner: app.shell.cook.owner).isEmpty, "rechecking on the page started the timer a second time")

            // Opening cook mode on the completed step starts nothing either.
            try await startCooking(app)
            await app.shell.cook.settle()
            #expect(app.shell.cook.registry.runningStepIDs(forRecipe: Self.recipe, owner: app.shell.cook.owner).isEmpty, "opening cook mode started the step's timer")
        }
    }

    @Test func testThePageShowsCookModesChecksJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [Self.salt])
            try await startCooking(app)
            try await app.journey.do("checkIngredient", ["id": .string(Self.lemon), "checked": true], until: { cookChecked($0, Self.lemon) })
            try await app.journey.do("checkIngredient", ["id": .string(Self.salt), "checked": false], until: { !cookChecked($0, Self.salt) })
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            #expect(pageChecked(app.screen, Self.lemon), "the page left out the lemon cook mode checked")
            #expect(!pageChecked(app.screen, Self.salt), "the page kept the salt cook mode unchecked")
        }
    }

    @Test func testClearProgressClearsCookModeJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [])
            try await startCooking(app)
            try await app.journey.do("checkIngredient", ["id": .string(Self.lemon), "checked": true], until: { cookChecked($0, Self.lemon) })
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            try await app.journey.do("toggleIngredient", ["id": .string(Self.salt)], until: { pageChecked($0, Self.salt) })
            try await app.journey.do("clearProgress", until: { $0.state["clearProgress"] == false })
            try await startCooking(app)
            #expect(
                !cookChecked(app.screen, Self.lemon) && !cookChecked(app.screen, Self.salt) && !cookChecked(app.screen, Self.oil),
                "cook mode kept checks the page cleared"
            )
        }
    }

    @Test func testARelaunchKeepsCookModesChecksOnThePageJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [])
            try await startCooking(app)
            try await app.journey.do("checkIngredient", ["id": .string(Self.oil), "checked": true], until: { cookChecked($0, Self.oil) })
            try await app.relaunch()
            try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })
            #expect(pageChecked(app.screen, Self.oil), "after a relaunch the page left out the oil checked in cook mode")
        }
    }

    @Test func testAnotherChefStartsWithNoneOfTheChecksJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [Self.lemon])
            #expect(app.shell.content.cookProgress(for: Self.recipe)?.checkedIngredientIDs == [Self.lemon], "the page's check is the first chef's cook")
            var another = app.fixtures
            another.vault = try Self.anotherChef()
            try await app.relaunch(fixtures: another)
            #expect(app.shell.content.cookProgress(for: Self.recipe) == nil, "another chef inherited the first chef's cook")
            #expect(
                app.shell.recipePageProgress.snapshot(recipeID: Self.recipe)?.checkedIngredientIDs.isEmpty ?? true,
                "another chef's recipe page would open on the first chef's checks"
            )
        }
    }
}
