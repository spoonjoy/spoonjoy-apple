import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Cook mode on a phone the cook then leaves: a step turned just before Home reaches the server while the app is away,
/// as the web page sends its last save when its tab is hidden, so another device opening the recipe finds that step.
@MainActor
@Suite("CookLeaveAppJourney", .serialized)
struct CookLeaveAppJourneyTests {
    static let recipe = "recipe_cook_leave_app"
    static let zest = "step_zest"
    static let season = "step_season"

    static let kitchen = SpoonjoyJourneyKitchen(recipes: [
        .init(recipe, "Journey Cook Leave App", steps: [
            .init(zest, title: "Zest the lemon", "Zest the lemon into a bowl.", ingredients: [.init("ing_lemon", "lemon", 1, "whole")]),
            .init(season, title: "Season", "Salt the zest.", ingredients: [.init("ing_salt", "salt", 1, "tsp")]),
        ]),
    ])

    @Test func testStepTurnedJustBeforeHomeReachesTheServerJourney() async throws {
        try await headless {
            let server = FittingCookServer(stepIDs: [Self.zest, Self.season], step: Self.zest, scaleFactor: 2, checked: [])
            let api = SpoonjoyFakeAPI(recipes: try Self.kitchen.recipeValues())
            var fixtures = SpoonjoyReinsFixtures.online(api)
            fixtures.cookSessionClient = { _ in FittingCookClient(server: server) }
            // The pause before a change goes outlasts the journey, so only leaving the app can send the turn.
            fixtures.cookSessionPushDelay = .seconds(3_600)
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: fixtures)
            try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })

            // Cook mode reads the session (its scale shows it arrived), then the cook turns to season.
            try await app.journey.do("startCooking", until: { $0.focus == "cook" && $0.state["scale"] == .number(2) })
            try await app.journey.do("nextStep", until: { $0.state["step"] == "Step 2 of 2" })
            #expect(await server.patchedSteps.isEmpty, "the turn went before its pause")

            // Home: the turn goes now, while the app is away.
            try await app.journey.do("leaveApp", until: { $0.state["app"] == "background" })
            await app.shell.cook.settle()
            #expect(await server.stepID == Self.season, "the turn stayed on the phone after the cook left the app")
            #expect(await server.patchedSteps == [Self.season])
        }
    }

    /// The other way round: while the cook is away from the phone, another device turns the step. Coming back to cook
    /// mode reads the session again and shows that step, as the web page does when its tab is visible again.
    @Test func testStepTurnedElsewhereWhileAwayShowsOnReturnJourney() async throws {
        try await headless {
            let server = FittingCookServer(stepIDs: [Self.zest, Self.season], step: Self.zest, scaleFactor: 2, checked: [])
            let api = SpoonjoyFakeAPI(recipes: try Self.kitchen.recipeValues())
            var fixtures = SpoonjoyReinsFixtures.online(api)
            fixtures.cookSessionClient = { _ in FittingCookClient(server: server) }
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: fixtures)
            try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })
            try await app.journey.do("startCooking", until: { $0.focus == "cook" && $0.state["scale"] == .number(2) })
            #expect(app.screen.state["step"] == "Step 1 of 2")

            try await app.journey.do("leaveApp", until: { $0.state["app"] == "background" })
            await app.shell.cook.settle()
            await server.turn(to: Self.season)

            let back = try await app.journey.do("returnToApp", until: { $0.focus == "cook" && $0.state["step"] == "Step 2 of 2" })
            #expect(back.state["stepTitle"] == "Season")
            #expect(await server.patchedSteps.isEmpty, "coming back sent the old step over the other device's turn")
        }
    }
}
