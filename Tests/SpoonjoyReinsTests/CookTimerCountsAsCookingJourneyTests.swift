import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Starting a step's timer is cooking (#728): the kitchen shows the recipe with nothing checked and no page turned, on
/// its main card or under Cooking now, and it is still there after a relaunch and after the timer rings. It leaves when
/// the timer is cancelled before its end, when the cook is finished, and never shows for another chef on the device.
@MainActor
@Suite("CookTimerCountsAsCookingJourney", .serialized)
struct CookTimerCountsAsCookingJourneyTests {
    static let beans = "recipe_timed_beans"
    static let rice = "recipe_timed_rice"
    static let beansStep = "step_beans_simmer"

    static let kitchen = SpoonjoyJourneyKitchen(recipes: [
        .init(beans, "Journey Beans", steps: [
            .init(beansStep, title: "Simmer", "Simmer the beans.", minutes: 10, ingredients: [.init("ing_beans", "beans", 1, "cup")]),
            .init("step_beans_serve", title: "Serve", "Spoon into bowls."),
        ]),
        .init(rice, "Journey Rice", steps: [
            .init("step_rice_steam", title: "Steam", "Steam the rice.", minutes: 20, ingredients: [.init("ing_rice", "rice", 1, "cup")]),
            .init("step_rice_serve", title: "Serve", "Fluff and serve."),
        ]),
    ])

    private func launch(_ clock: SpoonjoyReinsClock) async throws -> HeadlessApp {
        try await HeadlessApp.launch(Self.kitchen, fixtures: SpoonjoyReinsFixtures(now: clock.now))
    }

    private func startCooking(_ app: HeadlessApp, _ id: String) async throws {
        try await app.journey.do("startCooking", ["id": .string(id)], until: { $0.focus == "cook" && $0.state["recipe"] == .string(id) })
    }

    private func startTimer(_ app: HeadlessApp) async throws {
        try await app.journey.do("startTimer", until: { $0.state["ring"]?["running"] == true })
    }

    private func closeCook(_ app: HeadlessApp) async throws {
        try await app.journey.do("goBack", until: { $0.focus == "kitchen" })
    }

    /// Starts the beans' timer and sees it put them on the stove, so an empty kitchen later means they were taken off.
    private func startTimedBeans(_ app: HeadlessApp) async throws {
        try await startCooking(app, Self.beans)
        try await startTimer(app)
        try await closeCook(app)
        #expect(cooking(app) == [Self.beans], "the running timer did not put the recipe on the stove")
        try await startCooking(app, Self.beans)
    }

    /// Every recipe the kitchen shows as cooking, the main card first.
    private func cooking(_ app: HeadlessApp) -> [String] {
        let state = app.screen.state
        let hero = state["hero"]?["cooking"] == nil ? nil : state["hero"]?["id"]?.stringValue
        return [hero].compactMap(\.self) + (state["alsoOnTheStove"]?.arrayValue ?? []).compactMap { $0["recipeID"]?.stringValue }
    }

    @Test func testAStartedTimerPutsTheRecipeOnTheStoveJourney() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock()
            let app = try await launch(clock)
            #expect(cooking(app).isEmpty)

            try await startCooking(app, Self.beans)
            try await startTimer(app)
            try await closeCook(app)
            #expect(app.screen.state["hero"]?["id"] == .string(Self.beans), "the main card does not show the recipe whose timer runs")
            #expect(app.screen.state["hero"]?["cooking"] == "Step 1 of 2")

            // Closed and opened again five minutes later, it is still cooking.
            clock.advance(by: 300)
            try await app.relaunch()
            #expect(cooking(app) == [Self.beans], "the recipe left the kitchen after a relaunch while its timer runs")

            // A second timer, started later, leads; the first keeps its place under Cooking now.
            try await startCooking(app, Self.rice)
            try await startTimer(app)
            try await closeCook(app)
            #expect(cooking(app) == [Self.rice, Self.beans])
        }
    }

    @Test func testACancelledTimerTakesTheRecipeOffAgainJourney() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock()
            let app = try await launch(clock)
            try await startTimedBeans(app)
            clock.advance(by: 30)
            try await app.journey.do("cancelTimer", until: { $0.state["ring"]?["running"] == false })
            try await closeCook(app)
            #expect(cooking(app).isEmpty, "a cancelled timer keeps the recipe on the stove")
            try await app.relaunch()
            #expect(cooking(app).isEmpty)

            // With an ingredient checked too, cancelling the timer leaves the cook where it was.
            try await startCooking(app, Self.beans)
            try await startTimer(app)
            _ = await app.session.perform("checkIngredient", input: ["id": "ing_beans", "checked": true])
            await app.shell.cook.settle()
            try await app.journey.do("cancelTimer", until: { $0.state["ring"]?["running"] == false })
            try await closeCook(app)
            #expect(cooking(app) == [Self.beans])
        }
    }

    @Test func testATimerThatRangLeavesTheRecipeOnTheStoveJourney() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock()
            let app = try await launch(clock)
            try await startCooking(app, Self.beans)
            try await startTimer(app)
            try await closeCook(app)
            clock.advance(by: 601)
            app.shell.cook.dismissEndedAlarms()
            #expect(app.shell.cook.registry.alarmIDsByStep.isEmpty, "the timer that rang still holds its step")
            #expect(cooking(app) == [Self.beans], "the recipe left the kitchen the moment its timer rang")
            try await app.relaunch()
            #expect(cooking(app) == [Self.beans])
        }
    }

    @Test func testAFinishedCookLeavesWhileItsTimerRunsJourney() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock()
            let app = try await launch(clock)
            try await startTimedBeans(app)
            clock.advance(by: 5)
            try await app.journey.do("nextStep", until: { $0.actionNames.contains("finishCooking") })
            try await app.journey.do("finishCooking", until: { $0.actionNames.contains("keepCooking") })
            #expect(!app.shell.cook.registry.alarmIDsByStep.isEmpty)
            try await closeCook(app)
            #expect(cooking(app).isEmpty, "a finished cook is still on the stove because its timer runs")

            // Opening it again starts the next cook, which the last cook's timer says nothing about.
            clock.advance(by: 5)
            try await startCooking(app, Self.beans)
            try await closeCook(app)
            #expect(cooking(app).isEmpty, "the last cook's timer counts towards the next cook")
        }
    }

    /// Someone who isn't signed in starts only a timer, then signs in from the recipe's page.
    @Test func testAGuestsTimerIsCookingOnceTheySignInJourney() async throws {
        try await headless {
            var fixtures = SpoonjoyReinsFixtures(vault: .signedOut())
            fixtures.restoresPages = true
            fixtures.catalogTransport = URLSessionAPITransport(session: SpoonjoyFakeAPI(recipes: try Self.kitchen.recipeValues()))
            fixtures.cookSessionClient = { _ in SpoonjoyOffCookSessionClient() }
            fixtures.signInSession = try await FixtureTokenVault.signedIn().loadSession()
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: fixtures)
            app.shell.openLink(URL(string: "https://spoonjoy.app/recipes/\(Self.beans)")!)
            try await app.journey.expect("recipe")
            try await app.journey.do("startCooking", until: { $0.focus == "cook" })
            try await startTimer(app)
            #expect(app.shell.content.cookProgress(for: Self.beans) == nil, "a guest's cook was saved as an account's")
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            try await app.journey.do("signIn", until: { $0.focus == "signIn" })
            try await app.journey.do("signIn", until: { $0.focus == "recipe" && !$0.actionNames.contains("signIn") })
            app.shell.navigate(to: .kitchen)
            try await app.journey.expect("kitchen")
            #expect(cooking(app) == [Self.beans], "the timer came along, but not the cook it started")
        }
    }

    /// #731: with everything checked, the recipe stays while its timer runs and for 30 minutes after it rings.
    @Test func testAFullyCheckedRecipeStaysWhileItsTimerRunsJourney() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock()
            let roast = "recipe_timed_roast"
            let app = try await HeadlessApp.launch(SpoonjoyJourneyKitchen(recipes: [
                .init(roast, "Journey Roast", steps: [
                    .init("step_roast", title: "Roast", "Roast until golden.", minutes: 70, ingredients: [.init("ing_squash", "squash", 1, "whole")]),
                ]),
            ]), fixtures: SpoonjoyReinsFixtures(now: clock.now))
            try await startCooking(app, roast)
            try await startTimer(app)
            _ = await app.session.perform("checkIngredient", input: ["id": "ing_squash", "checked": true])
            await app.shell.cook.settle()
            try await closeCook(app)
            #expect(cooking(app) == [roast])

            clock.advance(by: 40 * 60)
            try await app.relaunch()
            #expect(cooking(app) == [roast], "the recipe left the kitchen with 30 minutes left on its timer")

            // It rings at 70 minutes. The food still has to come out, so the 30 minutes start there.
            clock.advance(by: 31 * 60)
            app.shell.cook.dismissEndedAlarms()
            try await app.relaunch()
            #expect(cooking(app) == [roast], "the recipe left the kitchen as its timer rang")
            clock.advance(by: 30 * 60)
            try await app.relaunch()
            #expect(cooking(app).isEmpty, "the recipe is still cooking half an hour after its timer rang")
        }
    }

    @Test func testAnotherChefsTimerIsNotMyCookingJourney() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock()
            let app = try await launch(clock)
            try await startCooking(app, Self.beans)
            try await startTimer(app)
            try await closeCook(app)
            #expect(cooking(app) == [Self.beans])

            var another = app.fixtures
            another.vault = FixtureTokenVault(session: try CookTimerOwnerJourneyTests.anotherChefSession())
            try await app.relaunch(fixtures: another)
            #expect(cooking(app).isEmpty, "another chef's timer shows as this chef's cooking")

            try await app.relaunch()
            #expect(cooking(app) == [Self.beans], "the chef's own timer no longer counts after signing back in")
        }
    }
}
