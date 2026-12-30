import XCTest

/// Drives one release's Mac app. Each trial writes a line to results.txt and judges nothing.
@MainActor
final class See928: XCTestCase {
    private let app = XCUIApplication(url: URL(fileURLWithPath: ProcessInfo.processInfo.environment["APP_PATH"] ?? "/nowhere"))
    private let base = "http://localhost:8080"
    private struct Stop: Error { let why: String }
    private static let add = "^POST /api/v1/shopping-list/items$"
    private static let reads = "^GET /api/v1/(shopping-list|me/sync)"
    private static let token = "^POST /oauth/token$"

    override func setUp() { continueAfterFailure = true }

    // MARK: Before the rest: two recipes on the stove, one with a 45-minute timer

    func test01StartTheTimer() async {
        await report("setup") {
            try await self.ctl("seed")
            let r = try await self.ctl("recipe", ["title": "Probe Roast", "ingredient": "probe chicken", "minutes": "45"])
            let s = try await self.ctl("recipe", ["title": "Probe Salad", "ingredient": "probe lettuce"])
            try await self.launch()
            _ = self.find("kitchen.root").waitForExistence(timeout: 45)
            try await self.quiet()
            await self.dump("kitchen")
            var out = "recipes \(r["status"] ?? "?") \(r["why"] ?? "") \(s["status"] ?? "?")"
            for (recipe, timer) in [(r, true), (s, false)] {
                guard let id = recipe["id"] as? String else { throw Stop(why: "no recipe id. \(recipe)") }
                try await self.open("spoonjoy://recipes/\(id)/cook")
                let row = self.find("cookMode.ingredient")
                guard row.waitForExistence(timeout: 20) else { await self.dump("no-cook-\(timer)"); throw Stop(why: "cook mode did not open") }
                await self.dump("cook-\(timer)")
                row.click()
                try await self.wait(3)
                if timer, !self.find("cook.timer.running").exists { self.find("cook.timer.ring").click(); try await self.wait(3) }
                out += " | \(timer ? "timer" : "no timer"): running=\(self.find("cook.timer.running").exists)"
                await self.shot("cook-\(timer)")
                for id in ["cook.close", "cookSpread.close"] where self.find(id).exists { self.find(id).click(); break }
                try await self.wait(2)
            }
            try await self.ctl("start")
            try await self.open("spoonjoy://kitchen")
            return out + " | kitchen: \(await self.stove())"
        }
    }

    // MARK: #845, the list on screen and a slow server

    func test02SlowServerListOnScreen() async {
        for how in ["Siri's action", "the button"] {
            for (n, taken) in [(1, false), (2, true)] {
                let name = "probe \(how == "the button" ? "button" : "voice") plum \(n)"
                await report("845 \(how), answer held 20 s, server \(taken ? "took" : "had not taken") it, app killed") {
                    try await self.list()
                    try await self.ctl("rule", ["match": Self.add, "mode": taken ? "hold" : "holddrop", "when": taken ? "after" : "before", "secs": "20"])
                    return try await self.addThenKill(name, how, waiting: 25)
                }
            }
        }
        await report("845 Siri's action, answer held 20 s, app left open") {
            let name = "probe patient pear"
            try await self.list()
            try await self.ctl("rule", ["match": Self.add, "mode": "hold", "when": "before", "secs": "20"])
            try await self.ctl("ask", ["name": name])
            let said = try await self.said(name, within: 28)
            try await self.wait(22)
            try await self.ctl("clear")
            try await self.settle()
            return "\(said) | later: \(try await self.whereIs(name))"
        }
    }

    // MARK: #852, the answer and the read after it are both lost at once

    func test03LostAnswerListOnScreen() async {
        for how in ["Siri's action", "the button"] {
            for (n, taken) in [(1, false), (2, true)] {
                let name = "probe \(how == "the button" ? "button" : "voice") fig \(n)"
                await report("852 \(how), answer lost and reads fail, server \(taken ? "took" : "had not taken") it, app killed") {
                    try await self.list()
                    try await self.ctl("rule", ["match": Self.add, "mode": "drop", "when": taken ? "after" : "before"])
                    try await self.ctl("rule", ["match": Self.reads, "mode": "fail"])
                    return try await self.addThenKill(name, how, waiting: 12)
                }
            }
        }
    }

    // MARK: #844, an expired sign-in and a slow renewal

    func test04SlowRenewal() async {
        for (n, onScreen) in [(1, false), (2, false), (3, true)] {
            await report("844 try \(n), list \(onScreen ? "on" : "off") screen, sign-in expired, its renewal held 20 s") {
                let name = "probe renewed kiwi \(n)"
                if onScreen { try await self.list() } else { try await self.open("spoonjoy://kitchen"); try await self.settle() }
                self.app.terminate()
                let before = try await self.ctl("expire")
                try await self.ctl("rule", ["match": Self.token, "mode": "hold", "when": "after", "secs": "20"])
                try await self.launch()
                if onScreen { try await self.open("spoonjoy://shopping-list") }
                try await self.wait(1)
                try await self.ctl("ask", ["name": name])
                let said = try await self.said(name, within: 40)
                try await self.wait(20)
                let hits = try await self.ctl("clear")["hits"] ?? "?"
                try await self.settle()
                let after = try await self.ctl("session")
                self.app.terminate()
                try await self.launch()
                try await self.settle()
                try await self.open("spoonjoy://shopping-list"); try await self.wait(3)
                return "\(said) | renewals held \(hits) | minutes left before \(before["minutesLeft"] ?? "?"), after \(after["minutesLeft"] ?? "?") | reopened: signed in=\(!self.find("native password sign-in").exists) | \(try await self.whereIs(name))"
            }
        }
    }

    // MARK: #853, a recipe's ingredients and a lost answer

    func test05RecipeAddedTwice() async {
        for n in 1...3 {
            await report("853 try \(n), the recipe's answer lost after the server took it") {
                let thing = "probe\(["quince", "medlar", "sloe"][n - 1])"
                _ = try await self.ctl("recipe", ["title": "Probe Pie \(n)", "ingredient": thing])
                self.app.terminate(); try await self.launch(); try await self.settle()
                try await self.list()
                try await self.ctl("rule", ["match": "^POST /api/v1/shopping-list/add-from-recipe$", "mode": "drop", "when": "after"])
                try await self.ctl("rule", ["match": Self.reads, "mode": "fail"])
                self.button("Add from recipe").click()
                try await self.wait(2)
                if n == 1 { await self.dump("picker") }
                let row = self.app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Probe Pie \(n)", "Probe Pie \(n)")).firstMatch
                guard row.waitForExistence(timeout: 10) else { await self.dump("no-row-\(n)"); throw Stop(why: "the recipe is not in the picker") }
                row.click()
                try await self.wait(8)
                if n == 1 { await self.dump("picked") }
                let first = try await self.whereIs(thing)
                let hits = try await self.ctl("clear")["hits"] ?? "?"
                if n == 2 { try await self.ctl("kill"); try await self.launch() }
                try await self.leaveAndReturn()
                try await self.settle()
                try await self.open("spoonjoy://shopping-list")
                try await self.wait(3)
                await self.shot("853-\(n)")
                let second = try await self.whereIs(thing)
                self.app.terminate(); try await self.launch(); try await self.settle()
                try await self.open("spoonjoy://shopping-list"); try await self.wait(3)
                return "asked for 2 | hits \(hits) | lost: \(first) | synced: \(second) | reopened: \(try await self.whereIs(thing))"
            }
        }
    }

    // MARK: #731, past 30 minutes with the timer still going

    func test09AfterThirtyMinutes() async {
        for minutes in [32.0, 46.5] {
            await report("731 after \(Int(minutes)) minutes") {
                let began = try await self.start()
                let left = began.addingTimeInterval(minutes * 60).timeIntervalSinceNow
                if left > 0 { try await self.wait(left) }
                self.app.terminate(); try await self.launch()
                try await self.open("spoonjoy://kitchen"); try await self.wait(5)
                await self.shot("731-\(Int(minutes))")
                await self.dump("731-\(Int(minutes))")
                return "\(Int(Date().timeIntervalSince(began) / 60)) min since both were checked | kitchen: \(await self.stove())"
            }
        }
    }

    // MARK: #810, signing in with a typed password; the proxy notes what the app says about itself

    func test10SignIn() async {
        await report("810 typed sign-in") {
            self.app.terminate()
            try await self.launch(reset: true)
            let who = try await self.ctl("account")
            let name = self.find("native sign-in email or username"), password = self.find("native sign-in password")
            guard name.waitForExistence(timeout: 30) else { await self.dump("no-sign-in"); throw Stop(why: "no sign-in form") }
            for _ in 0..<4 where !name.isHittable { self.app.windows.firstMatch.scroll(byDeltaX: 0, deltaY: -240) }
            name.click(); name.typeText(who["username"] as? String ?? "")
            for _ in 0..<4 where !password.isHittable { self.app.windows.firstMatch.scroll(byDeltaX: 0, deltaY: -240) }
            password.click(); password.typeText(who["password"] as? String ?? "")
            let go = self.find("native password sign-in")
            for _ in 0..<4 where !go.isHittable { self.app.windows.firstMatch.scroll(byDeltaX: 0, deltaY: -240) }
            let began = Date()
            go.click()
            let opened = self.find("kitchen.root").waitForExistence(timeout: 60)
            let took = String(format: "%.1f", Date().timeIntervalSince(began))
            await self.shot("810-signed-in")
            return "kitchen opened=\(opened) after \(took) s | \(try await self.ctl("proofs")["proofs"] ?? "?")"
        }
    }

    // MARK: Steps

    private func list() async throws {
        if app.state != .runningForeground { try await launch() }
        try await open("spoonjoy://shopping-list")
        guard app.textFields["Add an item"].firstMatch.waitForExistence(timeout: 20) else { await dump("no-list"); throw Stop(why: "the shopping list did not open") }
        try await settle()
    }

    private func addThenKill(_ name: String, _ how: String, waiting: Double) async throws -> String {
        if how == "the button" {
            let field = app.textFields["Add an item"].firstMatch
            field.click(); field.typeText(name)
            try await wait(0.5)
            button("Add to list").click()
        } else {
            try await ctl("ask", ["name": name])
        }
        // What a person would do: hear the answer, then close the app a moment later.
        let said = try await said(name, within: 7)
        try await wait(0.5)
        let shown = status()
        await shot("\(name)-answered")
        let disk = try await ctl("disk", ["name": name])
        try await ctl("kill")
        try await wait(1)
        let hits = try await ctl("clear")["hits"] ?? "?"
        let server = try await ctl("server", ["name": name])
        try await launch()
        try await settle()
        try await open("spoonjoy://shopping-list"); try await wait(3)
        await shot("\(name)-reopened")
        return "\(said) | screen: \(shown) | saved on the Mac: \(disk) | hits \(hits) | server when killed: \(server["rows"] ?? "?") | reopened: \(try await whereIs(name))"
    }

    private func said(_ name: String, within seconds: Double) async throws -> String {
        let end = Date().addingTimeInterval(seconds)
        var lines: [String] = []
        while Date() < end {
            lines = try await ctl("hook", ["name": name])["lines"] as? [String] ?? []
            if lines.contains(where: { $0.hasPrefix("SAYS") || $0.hasPrefix("THREW") }) { break }
            try await wait(0.2)
        }
        return lines.isEmpty ? "NEVER ASKED" : lines.joined(separator: " ; ") + (lines.contains { $0.hasPrefix("ANSWERED") || $0.hasPrefix("THREW") } ? "" : " ; NO ANSWER in \(Int(seconds)) s")
    }

    private func whereIs(_ name: String) async throws -> String {
        let server = try await ctl("server", ["name": name])["rows"] ?? "?"
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", name, name)).allElementsBoundByIndex.prefix(8)
        let shown = Array(Set(rows.map { "\($0.label) \($0.value as? String ?? "")".trimmingCharacters(in: .whitespaces) })).sorted()
        return "server \(server), on screen \(shown)"
    }

    private func status() -> String {
        let known = ["Shopping list updated", "Saved for sync", "Confirming shopping change…"]
        let seen = known.filter { copy in app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", copy, copy)).firstMatch.exists }
        return seen.isEmpty ? "no message" : seen.joined(separator: ", ")
    }

    private func stove() async -> String {
        let here = { (title: String) in
            self.app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", title, title)).allElementsBoundByIndex.prefix(6)
                .map { "\($0.identifier)[\($0.label)]" }.joined(separator: " ")
        }
        let counter = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] 'On the counter' OR value BEGINSWITH[c] 'On the counter'")).firstMatch.exists
        let cook = find("kitchen.recipe.cook")
        return "main card=\(find("kitchen.recipe").exists ? find("kitchen.recipe").label : "none"), on the counter=\(counter), its button=\(cook.exists ? cook.label : "none") | Cooking now shown=\(find("kitchen.cookingNow").exists) | roast: \(here("Probe Roast")) | salad: \(here("Probe Salad"))"
    }

    private func launch(reset: Bool = false) async throws {
        let e = ProcessInfo.processInfo.environment
        app.launchEnvironment = ["SPOONJOY_API_BASE_URL": base, "SPOONJOY_JOURNEY_SYNC_LOG": "1", "SEE928_DIR": e["SEE928_DIR"] ?? "", "OS_ACTIVITY_DT_MODE": "NO"]
        if reset { app.launchEnvironment["SPOONJOY_JOURNEY_RESET_STATE"] = "1" }
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        guard find("journey.syncLog").waitForExistence(timeout: 30) else { await dump("no-launch"); throw Stop(why: "the app started without the test settings") }
    }

    private func leaveAndReturn() async throws {
        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
        try await wait(1.5)
        app.activate()
    }

    private func open(_ url: String) async throws { try await ctl("open", ["url": url]); try await wait(2) }

    private func find(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func button(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR title == %@", name, name)).firstMatch
    }

    /// No request for 4 seconds, or 40 seconds gone.
    private func settle() async throws {
        try await wait(2)
        for _ in 0..<38 {
            if (try await ctl("quiet")["quiet_for"] as? Double ?? 0) > 4 { return }
            try await wait(1)
        }
    }
    private func quiet() async throws { try await settle() }
    private func wait(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

    private func start() async throws -> Date {
        guard let at = try await ctl("started")["at"] as? Double else { throw Stop(why: "the timer was never started") }
        return Date(timeIntervalSince1970: at)
    }

    // MARK: Plumbing

    private func report(_ name: String, _ body: () async throws -> String) async {
        var line: String
        do { line = try await body() } catch let error as Stop { line = "NOT COUNTED: \(error.why)"; await shot("not-counted-\(name)") } catch { line = "NOT COUNTED: \(error)" }
        _ = try? await ctl("clear")
        _ = try? await ctl("note", ["text": "\(name): \(line)"])
    }

    /// The page as the accessibility tree has it, for reading later.
    private func dump(_ name: String) async {
        var request = URLRequest(url: URL(string: "\(base)/__ctl/dump?name=\(name)")!)
        request.httpMethod = "POST"
        request.httpBody = Data(app.debugDescription.utf8)
        _ = try? await URLSession.shared.data(for: request)
    }
    private func shot(_ name: String) async { _ = try? await ctl("shot", ["name": name]) }

    @discardableResult
    private func ctl(_ command: String, _ query: [String: String] = [:]) async throws -> [String: Any] {
        var parts = URLComponents(string: "\(base)/__ctl/\(command)")!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let (data, response) = try await URLSession.shared.data(from: parts.url!)
        let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Stop(why: "\(command): \(answer["error"] ?? "no answer")") }
        return answer
    }
}
