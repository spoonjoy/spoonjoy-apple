import AppIntents
import AppIntentsTesting
import XCTest

/// Throwaway for spoonjoy-apple#887: runs the three plan actions of #848 through the system, and prints what each gave back.
/// It asserts nothing: a person reads the lines, beside what the server held after each step.
@available(iOS 27.0, *)
final class PlanTests: XCTestCase {
    let defs = IntentDefinitions(bundleIdentifier: "app.spoonjoy")
    let newBuild = ProcessInfo.processInfo.environment["BUILD"] != "194"

    /// The helper on the Mac: moves the network and prints what the server holds, in the same log.
    func tell(_ what: String) async {
        var request = URLRequest(url: URL(string: "http://localhost:8750/\(what)")!)
        request.timeoutInterval = 60
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            print("SEE \(what): \(String(decoding: data, as: UTF8.self))")
        } catch { print("SEE \(what) FAILED: \(error)") }
    }
    func step(_ title: String) async {
        print("SEE == \(title)")
        await tell("mark/" + title.replacing(/[^A-Za-z0-9]+/, with: "-"))
    }
    func say(_ name: String, _ make: () async throws -> AnyAppIntent) async {
        let start = Date()
        func took() -> String { String(format: "%.1f s", Date().timeIntervalSince(start)) }
        do {
            let result = try await make().run()
            var text = ""
            dump(result, to: &text, maxDepth: 12)
            let value: String? = try? result.value
            print("SEE RAN \(name) | \(took()) | handed on: \(value ?? "nothing")\nSEE   whole result: \(text.replacing("\n", with: " ").prefix(2500))")
        } catch {
            print("SEE THREW \(name) | \(took()) | \(error.localizedDescription) | \(String(reflecting: error).prefix(600))")
        }
    }
    @MainActor func shot(_ app: XCUIApplication, _ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot()); picture.name = name; picture.lifetime = .keepAlways; add(picture)
    }

    @MainActor func testPlan() async throws {
        continueAfterFailure = true
        let app = XCUIApplication(bundleIdentifier: "app.spoonjoy")
        app.launchEnvironment["SPOONJOY_API_BASE_URL"] = "http://localhost:8749"
        app.launch()
        _ = app.wait(for: .runningForeground, timeout: 60)
        try await Task.sleep(for: .seconds(25)); shot(app, "01-open")
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        func day(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: today)! }
        let dishes = defs.entities["SpoonjoyRecipeEntity"], meals = defs.enums["SpoonjoyMealOption"], weeks = defs.enums["SpoonjoyPlanWeekOption"]

        await step("find the recipes by name")
        var found: [String: AnyAppEntity] = [:]
        for name in ["Quokkaplan Bean Stew", "Quokkaplan Leek Soup"] {
            // App Intents can take minutes to know a freshly installed app (#301), so this allows about five.
            for _ in 1...50 {
                do {
                    let hits = try await dishes.entities(matching: name)
                    print("SEE   \(name): \(hits.map(\.identifier.instanceIdentifier))")
                    if let hit = hits.first { found[name] = hit; break }
                } catch { print("SEE   looking for \(name): \(error.localizedDescription)") }
                try await Task.sleep(for: .seconds(6))
            }
        }
        guard let stew = found["Quokkaplan Bean Stew"], let soup = found["Quokkaplan Leek Soup"] else { print("SEE STOPPED: a recipe wasn't found"); return }

        let intents = defs.intents
        func read(_ name: String, _ day: Date?) async { await say(name) { day == nil ? intents["ReadMealPlanIntent"].makeIntent() : intents["ReadMealPlanIntent"].makeIntent(day: day!) } }
        func plan(_ name: String, _ dish: AnyAppEntity, _ day: Date, _ meal: String?) async {
            await say(name) {
                meal == nil ? intents["PlanRecipeIntent"].makeIntent(recipe: dish, day: day)
                    : intents["PlanRecipeIntent"].makeIntent(recipe: dish, day: day, meal: meals.makeCase(meal!))
            }
        }
        func shop(_ name: String, _ week: String?) async {
            await say(name) { week == nil ? intents["ShopForWeekIntent"].makeIntent() : intents["ShopForWeekIntent"].makeIntent(week: weeks.makeCase(week!)) }
        }

        await step("an action both builds have")
        await say("add the stew's ingredients") { intents["AddRecipeIngredientsToShoppingListIntent"].makeIntent(recipe: stew) }
        await tell("server")
        await step("nothing planned")
        await read("read today", nil); await shop("shop for this week", nil); await tell("server")
        await step("plan the stew today with no meal named")
        await plan("stew today", stew, day(0), nil); await tell("server")
        await read("read with no day", nil); await read("read today", day(0))
        guard newBuild else { return }

        await step("the same again")
        await plan("stew today again", stew, day(0), nil); await tell("server")
        await step("soup for lunch tomorrow")
        await plan("soup tomorrow lunch", soup, day(1), "lunch"); await tell("server"); await read("read tomorrow", day(1))
        await step("two at once")
        async let one: Void = plan("stew breakfast tomorrow, first", stew, day(1), "breakfast")
        async let two: Void = plan("stew breakfast tomorrow, second", stew, day(1), "breakfast")
        _ = await (one, two); await tell("server")
        await step("shop then shop again")
        await shop("shop for this week", nil); await tell("server"); await shop("shop again", "thisWeek"); await tell("server")
        await step("next week")
        await shop("shop next week, nothing planned", "nextWeek"); await plan("stew next week", stew, day(7), "dinner")
        await read("read next week", day(7)); await shop("shop next week", "nextWeek"); await tell("server")
        await step("days outside the two weeks")
        await read("read yesterday", day(-1)); await read("read in 30 days", day(30)); await plan("soup in 30 days", soup, day(30), "dinner"); await tell("server")
        await step("the app shows it")
        app.open(URL(string: "spoonjoy://plan")!); try await Task.sleep(for: .seconds(10)); shot(app, "02-plan")
        for text in app.staticTexts.allElementsBoundByIndex.prefix(60) { print("SEE   on screen: \(text.label)") }

        await step("no connection")
        await tell("offline")
        await read("read tomorrow offline", day(1)); await plan("soup tomorrow dinner offline", soup, day(1), "dinner")
        await plan("soup tomorrow dinner offline again", soup, day(1), "dinner"); await read("read tomorrow offline after", day(1)); await shop("shop offline", nil)
        await step("the connection is back")
        await tell("online"); app.activate(); try await Task.sleep(for: .seconds(60)); shot(app, "03-back"); await tell("server")
        await plan("soup tomorrow dinner once more", soup, day(1), "dinner"); await shop("shop once more", nil); await tell("server")

        await step("a server that does not answer for the plan")
        await tell("hold"); await read("read today, held", day(0)); await plan("soup today lunch, held", soup, day(0), "lunch"); await tell("letgo")
        try await Task.sleep(for: .seconds(30)); await tell("server")
        await read("read today after", day(0))
    }
}
