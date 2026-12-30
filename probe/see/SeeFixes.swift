import Foundation
import SpoonjoyCore
import UIKit
import XCTest

/// Throwaway: walks for spoonjoy-apple#673, written from the issues' own words. Each walk notes and photographs what it
/// finds and keeps going, on a release without the fix as on one with it; a person reads the notes and the pictures.
@MainActor
enum See {
    static func env(_ name: String) -> String { ProcessInfo.processInfo.environment[name] ?? "" }
    static var out: URL { URL(fileURLWithPath: env("SEE_OUT"), isDirectory: true) }
    static var walk: String { env("SEE_WALK") }

    static func note(_ text: String) {
        let line = "[\(walk) \(ISO8601DateFormatter().string(from: Date()))] \(text)\n"
        print("SEE \(line)")
        let file = out.appendingPathComponent("notes-\(walk).txt")
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: file)
        }
    }

    static func shot(_ name: String) {
        pause(1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: out.appendingPathComponent("\(walk)-\(name).png"))
    }

    static func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    static func frame(_ element: XCUIElement) -> String {
        guard element.exists else { return "missing" }
        let f = element.frame
        return "x \(Int(f.minX))-\(Int(f.maxX)) y \(Int(f.minY))-\(Int(f.maxY))"
    }

    static func textSize(_ journey: JourneyApp, _ size: String?) {
        let key = "-UIPreferredContentSizeCategoryName"
        if let index = journey.app.launchArguments.firstIndex(of: key) {
            journey.app.launchArguments.removeSubrange(index...(index + 1))
        }
        if let size { journey.app.launchArguments += [key, "UICTContentSizeCategory\(size)"] }
    }

    static func open(_ journey: JourneyApp, _ path: String) {
        if let url = URL(string: "spoonjoy://\(path)") { journey.openLink(url) }
    }

    static func labels(_ journey: JourneyApp, _ id: String) -> [String] {
        journey.app.descendants(matching: .any).matching(identifier: id).allElementsBoundByIndex.map(\.label)
    }

    // Two phones on one Mac tell each other how far they are with files.
    static func post(_ name: String, _ text: String = "") {
        try? Data(text.utf8).write(to: out.appendingPathComponent("said-\(name)"), options: .atomic)
        note("said \(name)")
    }

    static func wait(for name: String, seconds: TimeInterval) -> String? {
        let file = out.appendingPathComponent("said-\(name)")
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let data = try? Data(contentsOf: file) { return String(decoding: data, as: UTF8.self) }
            pause(1)
        }
        note("never heard \(name) in \(Int(seconds)) s")
        return nil
    }
}

/// The account on QA's server, as another of its devices. A sign-in lasts 15 minutes and a walk lasts longer, so this
/// signs in again: with the first one's token, every later read was refused and noted only as "unreadable".
@MainActor
final class SeeServer {
    private let account: JourneyAccount
    private var client: JourneyQAClient
    private var signedIn = Date()
    /// Why the last read gave no list.
    private(set) var trouble = ""

    init(_ account: JourneyAccount) async throws {
        self.account = account
        client = try await JourneyQAClient.signIn(account)
    }

    func current() async -> JourneyQAClient {
        if Date().timeIntervalSince(signedIn) > 600 { await signInAgain() }
        return client
    }

    func signInAgain() async {
        do {
            client = try await JourneyQAClient.signIn(account)
            signedIn = Date()
        } catch {
            See.note("the walk could not sign in to the server again: \(error)")
        }
    }

    func createRecipe(title: String, steps: [RecipeStepDraft]) async throws -> String {
        try await current().createRecipe(title: title, steps: steps)
    }

    /// The body of `GET /api/v1/cooking-now`: what the web Kitchen and agents read. Nil, with the reason in `trouble`, when
    /// the server gave none.
    func cookingNow() async -> String? {
        for attempt in 1...2 {
            guard let token = await current().configuration.bearerToken else {
                trouble = "no token"
                return nil
            }
            var request = URLRequest(url: JourneyQA.baseURL.appendingPathComponent("api/v1/cooking-now"))
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 30
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 200 { return String(decoding: data, as: UTF8.self) }
                trouble = "HTTP \(status)"
                guard status == 401, attempt == 1 else { return nil }
                await signInAgain()
            } catch {
                trouble = "no answer, error \((error as NSError).code)"
                return nil
            }
        }
        return nil
    }
}

@MainActor
final class SeeFixes: JourneyTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = true
        executionTimeAllowance = See.walk.hasPrefix("one-phone") ? 5400 : 2400
    }

    private func signedIn(_ account: JourneyAccount) -> JourneyApp {
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        if !journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout) {
            See.note("first sign-in did not open the kitchen; trying once more")
            See.shot("sign-in-failed")
            journey.signIn(as: account.username, password: account.password)
            _ = journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout)
        }
        See.note("signed in: kitchen on screen \(journey.element(JourneyID.kitchenRoot).exists)")
        return journey
    }

    // MARK: "Start cooking" on two lines (#629) and "Results for" under the scope bar (#665)

    func testKitchenAndSearch() async throws {
        let account = try JourneyAccounts.account(Int(See.env("SEE_ACCOUNT")) ?? 1)
        let kitchen = try await ParityCapture.seed(account)
        XCUIDevice.shared.orientation = .portrait
        let journey = signedIn(account)

        lead(journey, "kitchen-default")
        for size in ["XS", "XL", "XXL", "XXXL"] {
            See.textSize(journey, size)
            journey.relaunch()
            lead(journey, "kitchen-text-\(size)")
        }
        See.textSize(journey, nil)
        journey.relaunch()
        XCUIDevice.shared.orientation = .landscapeLeft
        lead(journey, "kitchen-on-its-side")
        XCUIDevice.shared.orientation = .portrait

        See.open(journey, "search?q=lemon")
        results(journey, "search-link", "lemon")
        for scope in ["Recipes", "Books", "Chefs", "Shopping", "All"] {
            let button = scopeButton(journey, scope)
            if button.exists, button.isHittable { button.tap() } else { See.note("scope \(scope) can't be tapped") }
            results(journey, "search-link-\(scope)", "lemon")
        }
        journey.app.swipeUp()
        results(journey, "search-scrolled", "lemon")
        journey.app.swipeDown()
        journey.app.swipeDown()
        results(journey, "search-scrolled-back", "lemon")
        let field = journey.app.searchFields.firstMatch
        if field.waitForExistence(timeout: 5) {
            journey.search(for: "soup")
            results(journey, "search-typing", "soup")
            journey.pressReturn()
            results(journey, "search-typed", "soup")
            journey.search(for: "zzqxv")
            journey.pressReturn()
            results(journey, "search-nothing-found", "zzqxv")
        } else {
            See.note("no search field on the results page")
        }
        See.open(journey, "search?q=lemon")
        XCUIDevice.shared.orientation = .landscapeLeft
        results(journey, "search-on-its-side", "lemon")
        XCUIDevice.shared.orientation = .portrait
        for size in ["XXXL", "AccessibilityXXXL"] {
            See.textSize(journey, size)
            journey.relaunch()
            See.open(journey, "search?q=lemon")
            results(journey, "search-text-\(size)", "lemon")
        }
        See.textSize(journey, nil)
        journey.relaunch()

        // The same button says Keep cooking once the recipe is on the go.
        See.open(journey, "recipes/\(kitchen.soupID)/cook")
        let ingredient = journey.element(JourneyID.cookIngredient)
        if ingredient.waitForExistence(timeout: JourneyApp.networkTimeout) {
            journey.swipeUpUntilHittable(ingredient)
            ingredient.tap()
        }
        See.pause(3)
        let close = journey.app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier IN %@", [JourneyID.cookClose, JourneyID.cookSpreadClose])).firstMatch
        if close.exists { close.tap() }
        See.open(journey, "kitchen")
        lead(journey, "kitchen-keep-cooking")
    }

    private func lead(_ journey: JourneyApp, _ name: String) {
        let cook = journey.element(JourneyID.kitchenRecipeCook)
        let found = cook.waitForExistence(timeout: JourneyApp.networkTimeout)
        if found { journey.swipeUpUntilHittable(cook) }
        let recipe = journey.element(JourneyID.kitchenRecipeOpen)
        See.note("\(name): \"\(found ? cook.label : "-")\" \(See.frame(cook)); \"\(recipe.exists ? recipe.label : "-")\" \(See.frame(recipe))")
        See.shot(name)
    }

    private func scopeButton(_ journey: JourneyApp, _ title: String) -> XCUIElement {
        // The tab bar has a Recipes and a Shopping of its own, lower down, so take the topmost.
        let all = journey.app.buttons.matching(NSPredicate(format: "label == %@", title)).allElementsBoundByIndex
        return all.min { $0.frame.minY < $1.frame.minY } ?? journey.app.buttons[title].firstMatch
    }

    private func results(_ journey: JourneyApp, _ name: String, _ query: String) {
        _ = journey.element(JourneyID.searchResult).waitForExistence(timeout: 15)
        See.pause(2)
        let line = journey.copy("Results for \(query)")
        let bar = scopeButton(journey, "Books")
        let overlap = line.exists && bar.exists && line.frame.minY < bar.frame.maxY && bar.frame.minY < line.frame.maxY
        See.note("\(name): Results line \(See.frame(line)); scopes \(See.frame(bar)); share rows of the screen: \(overlap)")
        See.shot(name)
    }

    // MARK: a finished cook stays in Cooking now elsewhere (#663)

    private struct Recipes: Codable {
        /// Finished after a check and a turned page.
        var finished = ""
        /// Only closed: it has to stay.
        var closed = ""
        /// Finished after turning pages and checking nothing.
        var turnedOnly = ""
        /// Finished while the other phone has it open.
        var openElsewhere = ""
        /// Finished, and the app killed straight away.
        var killed = ""

        var all: [(String, String)] {
            [("finished", finished), ("closed", closed), ("turnedOnly", turnedOnly), ("openElsewhere", openElsewhere), ("killed", killed)]
        }
    }

    /// Which of these recipes the server's Cooking now lists.
    private func cookingNow(_ client: SeeServer, _ recipes: Recipes) async -> [String]? {
        guard let body = await client.cookingNow() else { return nil }
        return recipes.all.filter { body.contains($0.1) }.map(\.0)
    }

    private func server(_ client: SeeServer, _ recipes: Recipes, _ when: String) async {
        let list = await cookingNow(client, recipes)
        See.note("server's Cooking now \(when): \(list.map { $0.joined(separator: ", ") } ?? "unreadable (\(client.trouble))")")
    }

    /// Reads the server every other second until `name` is on its list, or off it, for up to `seconds`.
    private func server(_ client: SeeServer, _ recipes: Recipes, waitsFor name: String, listed: Bool, seconds: Int = 60) async {
        let start = Date()
        while Date().timeIntervalSince(start) < Double(seconds) {
            if let list = await cookingNow(client, recipes), list.contains(name) == listed {
                See.note("server's Cooking now \(listed ? "has" : "no longer has") \(name) after \(Int(Date().timeIntervalSince(start))) s: \(list.joined(separator: ", "))")
                return
            }
            try? await Task.sleep(for: .seconds(2))
        }
        See.note("server's Cooking now STILL \(listed ? "lacks" : "has") \(name) after \(seconds) s")
        await server(client, recipes, "then")
    }

    private func steps(_ word: String) -> [RecipeStepDraft] {
        ["Chop", "Stir", "Serve"].enumerated().map { index, title in
            RecipeStepDraft(
                stepNum: index + 1, stepTitle: title, description: "\(title) the \(word) with care.", duration: nil,
                ingredients: [RecipeIngredientDraft(quantity: 1, unit: "cup", name: "\(word) \(title.lowercased())")],
                outputStepNums: []
            )
        }
    }

    private func cook(_ journey: JourneyApp, _ id: String) {
        See.open(journey, "recipes/\(id)/cook")
        XCTAssertTrue(journey.element(JourneyID.cookStepText).waitForExistence(timeout: JourneyApp.networkTimeout), "Cook mode did not open.")
        See.pause(2)
    }

    private func turn(_ journey: JourneyApp, times: Int = 1, back: Bool = false) {
        for _ in 0..<times {
            let page = journey.element(JourneyID.cookPage)
            if back { page.swipeRight() } else { page.swipeLeft() }
            See.pause(2)
        }
    }

    private func check(_ journey: JourneyApp) {
        let ingredient = journey.element(JourneyID.cookIngredient)
        guard ingredient.waitForExistence(timeout: 15) else { return See.note("no ingredient to check") }
        journey.swipeUpUntilHittable(ingredient)
        ingredient.tap()
        See.pause(1)
    }

    private func close(_ journey: JourneyApp) {
        // Give the app's own short pause before it sends time to pass, as a cook putting the phone down would.
        See.pause(4)
        let button = journey.element(JourneyID.cookClose)
        if button.waitForExistence(timeout: 5) { button.tap() }
        See.pause(2)
    }

    private func finish(_ journey: JourneyApp, _ name: String) -> Bool {
        let button = journey.element(JourneyID.cookFinish)
        guard button.waitForExistence(timeout: 10) else {
            See.note("\(name): no Finish cooking on the last page; meta \(See.labels(journey, JourneyID.cookStepMeta))")
            See.shot("\(name)-no-finish")
            return false
        }
        journey.swipeUpUntilHittable(button)
        button.tap()
        return true
    }

    private func done(_ journey: JourneyApp) {
        let button = journey.element("cook.finish.done")
        if button.waitForExistence(timeout: 10) { button.tap() } else { See.note("no Done after Finish cooking") }
        See.pause(2)
    }

    private func page(_ journey: JourneyApp, _ name: String) {
        let ingredient = journey.element(JourneyID.cookIngredient)
        let state = ingredient.exists ? "\"\(ingredient.label)\" value \(String(describing: ingredient.value)) selected \(ingredient.isSelected)" : "none"
        See.note("\(name): cook mode \(See.labels(journey, JourneyID.cookStepMeta)); ingredient \(state); Finish shown \(journey.element(JourneyID.cookFinish).exists); Done shown \(journey.element("cook.finish.done").exists)")
        See.shot(name)
    }

    private func kitchen(_ journey: JourneyApp, _ name: String) {
        See.open(journey, "kitchen")
        _ = journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: 30)
        See.pause(6)
        See.note("\(name): Cooking now cards \(See.labels(journey, JourneyID.kitchenCookingNowCard)); lead button \(See.labels(journey, JourneyID.kitchenRecipeCook)); bar \(See.labels(journey, JourneyID.cookingNowAccessoryResume))")
        See.shot(name)
        journey.app.swipeUp()
        See.note("\(name), lower: Cooking now cards \(See.labels(journey, JourneyID.kitchenCookingNowCard))")
        See.shot("\(name)-lower")
    }

    /// The phone the cook finishes on.
    func testCookPhoneA() async throws {
        let account = try JourneyAccounts.account(4)
        let client = try await SeeServer(account)
        var recipes = Recipes()
        recipes.finished = try await client.createRecipe(title: "Finished Fennel", steps: steps("fennel"))
        recipes.closed = try await client.createRecipe(title: "Closed Carrots", steps: steps("carrots"))
        recipes.turnedOnly = try await client.createRecipe(title: "Turned Turnips", steps: steps("turnips"))
        recipes.openElsewhere = try await client.createRecipe(title: "Elsewhere Eggs", steps: steps("eggs"))
        recipes.killed = try await client.createRecipe(title: "Killed Kale", steps: steps("kale"))
        let journey = signedIn(account)

        cook(journey, recipes.finished); check(journey); turn(journey); close(journey)
        cook(journey, recipes.closed); check(journey); close(journey)
        cook(journey, recipes.turnedOnly); turn(journey); close(journey)
        cook(journey, recipes.openElsewhere); check(journey); turn(journey); close(journey)
        cook(journey, recipes.killed); check(journey); close(journey)
        for name in ["finished", "closed", "turnedOnly", "openElsewhere", "killed"] {
            await server(client, recipes, waitsFor: name, listed: true, seconds: 30)
        }
        kitchen(journey, "a-before-finishing")
        See.post("started", String(decoding: try JSONEncoder().encode(recipes), as: UTF8.self))
        _ = See.wait(for: "b-open", seconds: 700)

        cook(journey, recipes.finished)
        page(journey, "a-finished-reopened")
        turn(journey)
        if finish(journey, "a-finished") {
            See.pause(2)
            page(journey, "a-finished-after-finish")
            done(journey)
        }
        await server(client, recipes, waitsFor: "finished", listed: false)
        kitchen(journey, "a-after-first-finish")

        cook(journey, recipes.turnedOnly)
        turn(journey)
        if finish(journey, "a-turned-only") { See.pause(2); done(journey) }
        await server(client, recipes, waitsFor: "turnedOnly", listed: false)

        cook(journey, recipes.openElsewhere)
        turn(journey)
        if finish(journey, "a-open-elsewhere") { See.pause(2); done(journey) }
        await server(client, recipes, waitsFor: "openElsewhere", listed: false)

        cook(journey, recipes.killed)
        turn(journey, times: 2)
        if finish(journey, "a-killed") { See.pause(0.5) }
        journey.app.terminate()
        See.note("killed the app half a second after Finish cooking")
        await server(client, recipes, waitsFor: "killed", listed: false, seconds: 20)
        journey.relaunch()
        await server(client, recipes, waitsFor: "killed", listed: false)
        await server(client, recipes, "after every finish")
        kitchen(journey, "a-after-every-finish")
        See.post("finished")
        _ = See.wait(for: "b-done", seconds: 700)

        await server(client, recipes, "after the other phone looked")
        journey.relaunch()
        kitchen(journey, "a-relaunched")
        cook(journey, recipes.finished)
        page(journey, "a-finished-cooked-again")
        close(journey)
        await server(client, recipes, "after opening the finished recipe again and closing it")

        // Finished by mistake: turn back a page and carry on.
        cook(journey, recipes.closed)
        turn(journey, times: 2)
        if finish(journey, "a-by-mistake") {
            See.pause(8)
            await server(client, recipes, "after finishing the closed one by mistake")
            turn(journey, times: 2, back: true)
            page(journey, "a-by-mistake-turned-back")
            close(journey)
            await server(client, recipes, waitsFor: "closed", listed: true, seconds: 30)
        }
        journey.relaunch()
        kitchen(journey, "a-last")
    }

    /// The cook's other phone, on the same account.
    func testCookPhoneB() async throws {
        let account = try JourneyAccounts.account(4)
        let journey = signedIn(account)
        guard let text = See.wait(for: "started", seconds: 1200),
              let recipes = try? JSONDecoder().decode(Recipes.self, from: Data(text.utf8)) else {
            return XCTFail("The other phone never started.")
        }
        let client = try await SeeServer(account)
        journey.relaunch()
        kitchen(journey, "b-before-finishing")
        cook(journey, recipes.finished)
        page(journey, "b-finished-before")
        close(journey)
        cook(journey, recipes.openElsewhere)
        page(journey, "b-open-elsewhere-before")
        See.post("b-open")

        _ = See.wait(for: "finished", seconds: 1200)
        See.pause(10)
        page(journey, "b-open-elsewhere-still-open")
        await server(client, recipes, "with the finished cook still open on the other phone")
        close(journey)
        kitchen(journey, "b-after-finishing")
        await server(client, recipes, "after the other phone closed it")
        journey.relaunch()
        kitchen(journey, "b-relaunched")
        cook(journey, recipes.finished)
        page(journey, "b-finished-cooked-again")
        close(journey)
        await server(client, recipes, "after the other phone opened the finished recipe")
        See.post("b-done")
    }

    // MARK: no recipes from a server of your own (#536)

    func testServerOfYourOwn() async throws {
        let account = try JourneyAccounts.account(1)
        let address = try JourneySelfHostedServer.address()
        let server = try SpoonjoyServerAddress.parse(address)
        let kitchen = try await JourneyQAClient.signIn(account, on: server.baseURL)
        _ = try await kitchen.createRecipe(title: "Homegrown Lentil Soup", steps: steps("lentils"))
        _ = try await kitchen.createCookbook(title: "Homegrown Suppers")
        let journey = JourneyApp.launchFresh()
        journey.tap(JourneyID.signInServer)
        journey.tap(JourneyID.serverOwn)
        journey.replaceText(in: JourneyID.serverAddress, with: address)
        journey.tap(JourneyID.serverUse)
        _ = journey.element(JourneyID.signInServer, labelContaining: server.displayName).waitForExistence(timeout: JourneyApp.networkTimeout)
        See.note("sign-in names \(See.labels(journey, JourneyID.signInServer))")
        journey.signIn(as: account.username, password: account.password)
        See.note("kitchen opened: \(journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout))")
        mine(journey, "server-signed-in")
        journey.relaunch()
        mine(journey, "server-relaunched")
        _ = try await kitchen.createRecipe(title: "Second Helping Stew", steps: steps("beans"))
        journey.relaunch()
        mine(journey, "server-new-recipe")
        journey.openTab(JourneyCopy.cookbooksTab)
        See.pause(4)
        See.note("cookbook shown: \(journey.app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Homegrown Suppers'")).firstMatch.exists)")
        See.shot("server-cookbooks")
    }

    private func mine(_ journey: JourneyApp, _ name: String) {
        _ = journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout)
        See.pause(8)
        See.shot("\(name)-kitchen")
        journey.openTab(JourneyCopy.recipesTab)
        let row = journey.element(JourneyID.recipesRow)
        _ = row.waitForExistence(timeout: 20)
        let empty = journey.app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'No recipes yet'")).firstMatch.exists
        See.note("\(name): Mine lists \(See.labels(journey, JourneyID.recipesRow)); says No recipes yet: \(empty)")
        See.shot("\(name)-mine")
        journey.openTab(JourneyCopy.kitchenTab)
    }
}
