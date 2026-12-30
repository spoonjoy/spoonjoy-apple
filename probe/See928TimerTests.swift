import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Throwaway: what each release's kitchen shows once everything is checked, for a timer in every state (#731).
/// It prints what it saw and judges nothing, so both releases run the same steps.
@MainActor
@Suite("See928Timer", .serialized)
struct See928TimerTests {
    static let roast = "recipe_roast"
    static let salad = "recipe_salad"
    static let kitchen = SpoonjoyJourneyKitchen(recipes: [
        .init(roast, "Probe Roast", steps: [
            .init("step_roast", title: "Roast", "Roast it.", minutes: 60, ingredients: [.init("ing_roast", "chicken", 1, "whole")]),
        ]),
        .init(salad, "Probe Salad", steps: [
            .init("step_salad", title: "Toss", "Toss it.", ingredients: [.init("ing_salad", "lettuce", 1, "head")]),
        ]),
    ])

    private func say(_ name: String, _ line: String) {
        print("SEEN \(name) | \(line)")
    }

    private func cooking(_ app: HeadlessApp) -> String {
        let state = app.screen.state
        let hero = state["hero"]?["cooking"] == nil ? nil : state["hero"]?["id"]?.stringValue
        let all = [hero].compactMap(\.self) + (state["alsoOnTheStove"]?.arrayValue ?? []).compactMap { $0["recipeID"]?.stringValue }
        return "\(app.screen.focus):\(all.isEmpty ? "nothing cooking" : all.map { $0.replacingOccurrences(of: "recipe_", with: "") }.joined(separator: "+"))"
    }

    private func open(_ app: HeadlessApp, _ id: String) async throws {
        try await app.journey.do("startCooking", ["id": .string(id)], until: { $0.focus == "cook" && $0.state["recipe"] == .string(id) })
    }

    private func close(_ app: HeadlessApp) async throws {
        try await app.journey.do("goBack", until: { $0.focus == "kitchen" })
    }

    private func check(_ app: HeadlessApp, _ ingredient: String) async {
        _ = await app.session.perform("checkIngredient", input: ["id": .string(ingredient), "checked": true])
        await app.shell.cook.settle()
    }

    /// Everything checked, with the timer the check starts by itself running, and back in the kitchen.
    private func roastChecked(_ name: String, _ clock: SpoonjoyReinsClock) async throws -> HeadlessApp {
        let app = try await HeadlessApp.launch(Self.kitchen, fixtures: SpoonjoyReinsFixtures(now: clock.now))
        try await open(app, Self.roast)
        await check(app, "ing_roast")
        say(name, "checked everything; ring running=\(app.screen.state["ring"]?["running"] == true)")
        try await close(app)
        say(name, "at once: \(cooking(app))")
        return app
    }

    private func later(_ name: String, _ app: HeadlessApp, _ clock: SpoonjoyReinsClock, _ minutes: Double, _ total: String) async throws {
        clock.advance(by: minutes * 60)
        app.shell.cook.dismissEndedAlarms()
        try await app.relaunch()
        say(name, "\(total): \(cooking(app))")
    }

    @Test func a_running() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock(), n = "60-minute timer running"
            let app = try await roastChecked(n, clock)
            try await later(n, app, clock, 29, "29 min")
            try await later(n, app, clock, 2, "31 min, 29 left on the timer")
            try await later(n, app, clock, 28, "59 min, 1 left")
            try await later(n, app, clock, 2, "61 min, rang 1 min ago")
            try await later(n, app, clock, 28, "89 min, rang 29 min ago")
            try await later(n, app, clock, 2, "91 min, rang 31 min ago")
        }
    }

    @Test func b_appLeftOpen() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock(), n = "timer running, app not reopened"
            let app = try await roastChecked(n, clock)
            clock.advance(by: 31 * 60)
            say(n, "31 min: \(cooking(app))")
        }
    }

    @Test func c_paused() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock(), n = "timer paused"
            let app = try await roastChecked(n, clock)
            let alarms = Array(app.shell.cook.registry.alarmIDsByStep.values)
            app.shell.cook.updateClock { board in alarms.forEach { board.pause(alarmID: $0, now: clock.now()) } }
            say(n, "paused \(alarms.count) timer")
            try await later(n, app, clock, 31, "31 min")
            try await later(n, app, clock, 120, "2 h 31 min")
        }
    }

    @Test func d_noTimer() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock(), n = "no timer"
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: SpoonjoyReinsFixtures(now: clock.now))
            try await open(app, Self.salad)
            await check(app, "ing_salad")
            try await close(app)
            say(n, "at once: \(cooking(app))")
            try await later(n, app, clock, 29, "29 min")
            try await later(n, app, clock, 2, "31 min")
        }
    }

    @Test func e_cancelled() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock(), n = "timer cancelled at 5 min"
            let app = try await roastChecked(n, clock)
            clock.advance(by: 300)
            try await open(app, Self.roast)
            try await app.journey.do("cancelTimer", until: { $0.state["ring"]?["running"] == false })
            try await close(app)
            say(n, "5 min: \(cooking(app))")
            try await later(n, app, clock, 31, "36 min")
        }
    }

    @Test func f_finished() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock(), n = "Finish cooking, timer running"
            let app = try await roastChecked(n, clock)
            try await open(app, Self.roast)
            try await app.journey.do("finishCooking", until: { $0.actionNames.contains("keepCooking") })
            try await close(app)
            say(n, "at once: \(cooking(app))")
            try await app.relaunch()
            say(n, "reopened: \(cooking(app))")
        }
    }

    @Test func g_cleared() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock(), n = "Clear progress, timer running"
            let app = try await roastChecked(n, clock)
            clock.advance(by: 31 * 60)
            try await app.journey.do("openRecipe", ["id": .string(Self.roast)], until: { $0.focus == "recipe" })
            try await app.journey.do("clearProgress")
            say(n, "cleared at 31 min; timers on its page=\(app.screen.state["timers"]?.arrayValue?.count ?? -1)")
            try await app.relaunch()
            app.shell.navigate(to: .kitchen)
            try await app.journey.expect("kitchen")
            say(n, "reopened: \(cooking(app))")
        }
    }

    @Test func h_two() async throws {
        try await headless {
            let clock = SpoonjoyReinsClock(), n = "two recipes, one with a timer"
            let app = try await roastChecked(n, clock)
            try await open(app, Self.salad)
            await check(app, "ing_salad")
            try await close(app)
            say(n, "at once: \(cooking(app))")
            try await later(n, app, clock, 31, "31 min")
        }
    }
}
