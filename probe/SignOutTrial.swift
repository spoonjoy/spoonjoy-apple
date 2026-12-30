import XCTest

/// Drives the already built Spoonjoy app by its bundle ID. Every trial writes one line to results.txt through the
/// proxy, and a trial that can't be set up says so and is not counted either way.
@MainActor
final class SignOutTrial: XCTestCase {
#if os(macOS)
    private let app = XCUIApplication(url: URL(fileURLWithPath: ProcessInfo.processInfo.environment["APP_PATH"] ?? "/nowhere"))
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.Safari")
    private let kitchenMark = "kitchen.root"
#else
    private let app = XCUIApplication(bundleIdentifier: "app.spoonjoy")
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    private let kitchenMark = "kitchen.account"
#endif
    private let base = "http://localhost:8080"
    private struct SetupFailed: Error { let why: String }

    override func setUp() {
        continueAfterFailure = true
    }

    // MARK: Trials

    /// Types a real sign-in once, then lists the reads one sync makes.
    func test1Discover() async throws {
        await report("discover") {
            try await self.ctl("reset")
            try await self.signInByTyping()
            let recipe = try await self.ctl("recipe")
            let first = try await self.waitQuiet()
            await self.shot("discover-signed-in")
            try await self.ctl("reset")
            try await self.ctl("arm", ["k": "0"])
            try await self.leaveAndReturn()
            let state = try await self.waitQuiet()
            await self.shot("discover-after-foreground")
            return "recipe=\(recipe["status"] ?? "?") \(recipe["why"] ?? "") firstSyncReads=\(first["paths"] ?? []) foregroundReads=\(state["paths"] ?? []) session=\(try await self.session())"
        }
    }

    /// #764: a sync that starts after Sign Out is confirmed gets its answers once sign-out is over. Each is its own
    /// test, so an app that dies in one doesn't end the rest.
    func test2KitchenComesBack1() async throws { await kitchenComesBack(1) }
    func test2KitchenComesBack2() async throws { await kitchenComesBack(2) }
    func test2KitchenComesBack3() async throws { await kitchenComesBack(3) }
    func test2KitchenComesBack4() async throws { await kitchenComesBack(4) }
    func test2KitchenComesBack5() async throws { await kitchenComesBack(5) }

    private func kitchenComesBack(_ k: Int) async {
        for round in 1...2 {
            await report("764 round \(round) held-from-read \(k)") {
                try await self.ctl("reset")
                try await self.signedInKitchen()
                try await self.openSettingsFromKitchen()
                try await self.ctl("arm", ["k": "\(k)", "revoke": "1"])
                try self.confirmSignOut()
                try await self.until("sign-out to reach the server") { ($0["revoke_waiting"] as? Bool) == true }
                try await self.leaveAndReturn()
                let reads = try await self.settledHeld()
                guard reads.held > 0 else {
                    try await self.ctl("release", ["what": "both"])
                    try? await Task.sleep(for: .seconds(4))
                    return "NOT COUNTED: the sync made only \(reads.count) reads. \(self.screen())"
                }
                try await self.ctl("release", ["what": "revoke"])
                try await Task.sleep(for: .seconds(2))
                let between = self.screen()
                try await self.ctl("release", ["what": "sync"])
                var seen: [String] = []
                for _ in 0..<8 {
                    let now = self.screen()
                    if seen.last != now { seen.append(now) }
                    try await Task.sleep(for: .milliseconds(300))
                }
                await self.shot("764-k\(k)-r\(round)-after")
                let session = try await self.session()
                let running = self.app.state.rawValue
                await self.note("764 round \(round) k \(k) SO FAR: beforeAnswers=[\(between)] afterAnswers=\(seen) session=[\(session)] appState=\(running)")
                self.app.activate()
                try await Task.sleep(for: .seconds(4))
                let back = self.screen()
                await self.shot("764-k\(k)-r\(round)-back")
                try await self.relaunch()
                return "reads=\(reads.count) held=\(reads.held) appState=\(running) beforeAnswers=[\(between)] afterAnswers=\(seen) session=[\(session)] returned=[\(back)] relaunched=[\(self.screen())]"
            }
        }
    }

    /// #765: the first sync links the session to its account while Sign Out runs. The app's read of its saved session
    /// is slowed until sign-out has asked to clear it.
    func test3SessionComesBackSlowStorage() async throws {
        for n in 1...5 {
            await report("765 slow-storage try \(n)") {
                try await self.firstSyncRunningInSettings()
                try await self.ctl("slow")
                try await self.ctl("release", ["what": "sync"])
                do {
                    try await self.until("the app to read its session") { ($0["pipe_reading"] as? Bool) == true }
                } catch {
                    try await self.ctl("cancelpipe")
                    try await self.ctl("release", ["what": "both"])
                    throw error
                }
                try await self.ctl("release", ["what": "revoke"])
                try await Task.sleep(for: .seconds(1.5))
                try await self.ctl("letread")
                return try await self.outcome("765-slow-\(n)")
            }
        }
    }

    /// #765 with nothing slowed: the sync's answer and the sign-out answer are let go together, a little apart.
    func test4SessionComesBackSweep() async throws {
        let end = Date().addingTimeInterval(Double(ProcessInfo.processInfo.environment["SWEEP_MINUTES"] ?? "35")! * 60)
        var n = 0
        var uncounted = 0
        while Date() < end, uncounted < 3 {
            n += 1
            let offset = (n * 37) % 400
            let line = await report("765 sweep try \(n) sign-out answer \(offset) ms after the sync's") {
                try await self.firstSyncRunningInSettings()
                try await self.ctl("release", ["what": "both", "revoke_ms": "\(offset)"])
                return try await self.outcome(nil)
            }
            uncounted = line.hasPrefix("NOT COUNTED") ? uncounted + 1 : 0
        }
    }

    /// #765 from the other side: Sign Out is tapped while no sync runs, and coming back to the app starts the first one.
    func test6SignOutThenFirstSync() async throws {
        for way in ["confirmed-then-return", "return-then-confirm"] {
            for n in 1...4 {
                await report("765 \(way) slow-storage try \(n)") {
                    try await self.signOutMeetsFirstSync(way)
                    try await self.ctl("slow")
                    try await self.ctl("release", ["what": "sync"])
                    do {
                        try await self.until("the app to read its session") { ($0["pipe_reading"] as? Bool) == true }
                    } catch {
                        try await self.ctl("cancelpipe")
                        try await self.ctl("release", ["what": "both"])
                        throw error
                    }
                    try await self.ctl("release", ["what": "revoke"])
                    try await Task.sleep(for: .seconds(1.5))
                    try await self.ctl("letread")
                    return try await self.outcome("765-\(way)-\(n)")
                }
            }
            var uncounted = 0
            for n in 1...12 where uncounted < 3 {
                let offset = (n * 37) % 400
                let line = await report("765 \(way) try \(n), nothing slowed, sign-out answer \(offset) ms after the sync's") {
                    try await self.signOutMeetsFirstSync(way)
                    try await self.ctl("release", ["what": "both", "revoke_ms": "\(offset)"])
                    return try await self.outcome(nil)
                }
                uncounted = line.hasPrefix("NOT COUNTED") ? uncounted + 1 : 0
            }
        }
    }

    /// After a sign-out crossed a sync, somebody else signs in and sees only their own kitchen.
    func test5SomeoneElseSignsIn() async throws {
        await report("someone else") {
            try await self.ctl("reset")
            try await self.signedInKitchen()
            try await self.openSettingsFromKitchen()
            try await self.ctl("arm", ["k": "1", "revoke": "1"])
            try self.confirmSignOut()
            try await self.until("sign-out to reach the server") { ($0["revoke_waiting"] as? Bool) == true }
            try await self.leaveAndReturn()
            _ = try await self.settledHeld()
            try await self.ctl("release", ["what": "revoke"])
            try await Task.sleep(for: .seconds(2))
            try await self.ctl("release", ["what": "sync"])
            try await Task.sleep(for: .seconds(3))
            try await self.ctl("reset")
            try await self.relaunch()
            let before = self.screen()
            try await self.signInByTyping(account: 1, launch: false)
            try await self.waitQuiet()
            await self.shot("someone-else")
            let recipeShown = self.app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS 'Probe Lentil Soup'")).firstMatch.exists
            return "before=[\(before)] after=[\(self.screen())] firstPersonsRecipeShown=\(recipeShown)"
        }
    }

    // MARK: Steps

    private func outcome(_ picture: String?) async throws -> String {
        try await Task.sleep(for: .seconds(3))
        let after = screen()
        if let picture { await shot(picture) }
        let session = try await session()
        guard session.contains("session=true") || picture != nil else {
            return "signedOut session=[\(session)] screen=[\(after)]"
        }
        try await relaunch()
        let relaunched = screen()
        if picture == nil { await shot("765-sweep-hit-\(Int(Date().timeIntervalSince1970))") }
        return "\(session.contains("session=true") ? "SESSION LEFT BEHIND" : "signedOut") session=[\(session)] screen=[\(after)] relaunched=[\(relaunched)]"
    }

    /// The first load fails, the person opens Settings from that screen, taps Try Sync Again and signs out. Ends with that sync's answer and the sign-out both held.
    private func firstSyncRunningInSettings() async throws {
        try await ctl("reset")
        app.terminate()
        try await seed()
        try await ctl("fail", ["n": "1"])
        try await launch()
        let settings = app.buttons.matching(NSPredicate(format: "label == 'Settings' OR title == 'Settings'")).firstMatch
        guard app.staticTexts["We couldn't load your kitchen"].waitForExistence(timeout: 30), settings.exists else {
            throw SetupFailed(why: "no failed-first-load screen. \(screen())")
        }
        press(settings)
        guard find("settings.signout").waitForExistence(timeout: 10) else {
            throw SetupFailed(why: "no Sign Out in Settings. \(screen())")
        }
        let retry = app.buttons["Try Sync Again"].firstMatch
        guard retry.waitForExistence(timeout: 10) else {
            throw SetupFailed(why: "no Try Sync Again in Settings. \(screen())")
        }
        try await ctl("fail", ["n": "0"])
        try await ctl("arm", ["k": "1", "revoke": "1"])
        for _ in 0..<6 where !retry.isHittable { scrollDown() }
        press(retry)
        try await until("the first sync to ask") { ($0["held"] as? Int ?? 0) > 0 }
        try confirmSignOut()
        try await until("sign-out to reach the server") { ($0["revoke_waiting"] as? Bool) == true }
    }

    /// The first load fails, so the session has no account yet. Ends with the next sync's answer and the sign-out both held.
    private func signOutMeetsFirstSync(_ way: String) async throws {
        try await ctl("reset")
        app.terminate()
        try await seed()
        try await ctl("fail", ["n": "1"])
        try await launch()
        let settings = app.buttons.matching(NSPredicate(format: "label == 'Settings' OR title == 'Settings'")).firstMatch
        guard app.staticTexts["We couldn't load your kitchen"].waitForExistence(timeout: 30), settings.exists else {
            throw SetupFailed(why: "no failed-first-load screen. \(screen())")
        }
        press(settings)
        guard find("settings.signout").waitForExistence(timeout: 10) else {
            throw SetupFailed(why: "no Sign Out in Settings. \(screen())")
        }
        let linked = try await session()
        guard linked.contains("linked=false") else { throw SetupFailed(why: "the session already had its account. \(linked)") }
        try await ctl("fail", ["n": "0"])
        try await ctl("arm", ["k": "1", "revoke": "1"])
        if way == "confirmed-then-return" {
            try confirmSignOut()
            try await until("sign-out to reach the server") { ($0["revoke_waiting"] as? Bool) == true }
            try await leaveAndReturn()
            try await until("the first sync to ask") { ($0["held"] as? Int ?? 0) > 0 }
        } else {
            try await leaveAndReturn()
            try confirmSignOut()
            try await until("the first sync to ask") { ($0["held"] as? Int ?? 0) > 0 }
            try await until("sign-out to reach the server") { ($0["revoke_waiting"] as? Bool) == true }
        }
    }

    /// The app makes the folder its session goes in the first time it opens.
    private func seed() async throws {
        do {
            try await ctl("seed")
        } catch {
            try await launch(reset: true)
            try await Task.sleep(for: .seconds(3))
            app.terminate()
            try await ctl("seed")
        }
    }

    private func signedInKitchen() async throws {
        app.terminate()
        try await seed()
        try await launch()
        guard find(kitchenMark).waitForExistence(timeout: 45) else {
            throw SetupFailed(why: "the kitchen did not open. \(screen())")
        }
        try await waitQuiet()
    }

    private func openSettingsFromKitchen() async throws {
#if os(macOS)
        app.typeKey(",", modifierFlags: .command)
#else
        find("kitchen.account").tap()
#endif
        guard find("settings.signout").waitForExistence(timeout: 15) else {
            throw SetupFailed(why: "Settings did not open. \(screen())")
        }
        try await waitQuiet()
    }

    private func confirmSignOut() throws {
        let signOut = find("settings.signout")
        guard signOut.waitForExistence(timeout: 10) else {
            throw SetupFailed(why: "Sign Out is gone. \(screen())")
        }
        for _ in 0..<6 where !signOut.isHittable { scrollDown() }
        press(signOut)
        let asked = NSPredicate(format: "(label == 'Sign Out' OR title == 'Sign Out') AND identifier != 'settings.signout'")
#if os(macOS)
        // The app's own buttons include the Touch Bar's copy, which can't be clicked.
        let places: [XCUIElementTypeQueryProvider] = [app.sheets, app.dialogs, app.windows]
#else
        let places: [XCUIElementTypeQueryProvider] = [app]
#endif
        var found: XCUIElement?
        let end = Date().addingTimeInterval(10)
        while found == nil, Date() < end {
            found = places.map { $0.buttons.matching(asked).firstMatch }.first { $0.exists }
        }
        guard let confirm = found else {
            throw SetupFailed(why: "no confirmation. \(screen())")
        }
        press(confirm)
    }

    private func press(_ element: XCUIElement) {
#if os(macOS)
        element.click()
#else
        element.tap()
#endif
    }

    private func scrollDown() {
#if os(macOS)
        app.windows.firstMatch.scroll(byDeltaX: 0, deltaY: -240)
#else
        app.swipeUp()
#endif
    }

    private func leaveAndReturn() async throws {
#if os(macOS)
        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
#else
        XCUIDevice.shared.press(.home)
#endif
        try await Task.sleep(for: .seconds(1.5))
        app.activate()
        _ = app.wait(for: .runningForeground, timeout: 15)
    }

    private func launch(reset: Bool = false) async throws {
        app.launchEnvironment = ["SPOONJOY_API_BASE_URL": base, "SPOONJOY_JOURNEY_SYNC_LOG": "1", "OS_ACTIVITY_DT_MODE": "NO"]
        if reset { app.launchEnvironment["SPOONJOY_JOURNEY_RESET_STATE"] = "1" }
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-UITestDisableAnimations"]
        app.launch()
        guard find("journey.syncLog").waitForExistence(timeout: 30) else {
            throw SetupFailed(why: "the app started without the test settings. \(screen())")
        }
    }

    private func relaunch() async throws {
        app.terminate()
        try await launch()
        let anything = find("native password sign-in")
        _ = anything.waitForExistence(timeout: 8)
        try await Task.sleep(for: .seconds(2))
    }

    private func signInByTyping(account: Int = 0, launch: Bool = true) async throws {
        if launch { try await self.launch(reset: true) }
        let who = try await ctl("account", ["i": "\(account)"])
        let name = find("native sign-in email or username"), password = find("native sign-in password")
        guard name.waitForExistence(timeout: 30) else { throw SetupFailed(why: "no sign-in form. \(screen())") }
        for _ in 0..<4 where !name.isHittable { scrollDown() }
        press(name)
        name.typeText(who["username"] as? String ?? "")
        app.typeText("\n")
        for _ in 0..<4 where !password.isHittable { scrollDown() }
        press(password)
        password.typeText(who["password"] as? String ?? "")
        let button = find("native password sign-in")
        if !button.isHittable { scrollDown() }
        press(button)
        guard find(kitchenMark).waitForExistence(timeout: 60) else {
            await shot("typing-failed")
            throw SetupFailed(why: "typing a sign-in did not open the kitchen. \(screen())")
        }
    }

    // MARK: Reading

    private func find(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func screen() -> String {
        if safari.state == .runningForeground { return "Safari in front" }
        var seen: [String] = []
        let marks = [
            ("native password sign-in", "sign-in form"), ("kitchen.root", "kitchen"), ("kitchen.recipe", "a recipe"),
            ("settings.signout", "Settings with Sign Out"), ("settings.signin", "Settings with Sign In"),
        ]
        for (id, name) in marks where find(id).exists { seen.append(name) }
        for copy in ["We couldn't load your kitchen", "Restoring your kitchen"] where app.staticTexts[copy].exists {
            seen.append(copy)
        }
        if seen.isEmpty {
            let texts = app.staticTexts.allElementsBoundByIndex.prefix(5).map(\.label)
            seen.append("other: \(texts.joined(separator: " / ").prefix(160))")
        }
        return seen.joined(separator: ", ")
    }

    private func session() async throws -> String {
        let s = try await ctl("session")
        let yes = { (key: String) in (s[key] as? Bool).map { $0 ? "true" : "false" } ?? "\(s[key] ?? "?")" }
        return "session=\(yes("session")) linked=\(yes("linked"))"
    }

    @discardableResult
    private func waitQuiet() async throws -> [String: Any] {
        var state: [String: Any] = [:]
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(500))
            state = try await ctl("state")
            if (state["count"] as? Int ?? 0) > 0, (state["quiet_for"] as? Double ?? 0) > 5 { break }
        }
        return state
    }

    private func settledHeld() async throws -> (count: Int, held: Int) {
        var last = -1, same = 0
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(500))
            let count = try await ctl("state")["count"] as? Int ?? 0
            same = count == last ? same + 1 : 0
            last = count
            if count > 0, same >= 4 { break }
        }
        let state = try await ctl("state")
        return (state["count"] as? Int ?? 0, state["held"] as? Int ?? 0)
    }

    private func until(_ what: String, _ test: ([String: Any]) -> Bool) async throws {
        for _ in 0..<100 {
            if test(try await ctl("state")) { return }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw SetupFailed(why: "waited for \(what). \(screen())")
    }

    // MARK: Plumbing

    @discardableResult
    private func report(_ name: String, _ body: () async throws -> String) async -> String {
        var line: String
        do {
            line = try await body()
        } catch let error as SetupFailed {
            line = "NOT COUNTED: \(error.why)"
            await shot("not-counted-\(name)")
        } catch {
            line = "NOT COUNTED: \(error)"
        }
        _ = try? await ctl("note", ["text": "\(name): \(line)"])
        _ = try? await ctl("reset")
        return line
    }

    private func note(_ text: String) async {
        _ = try? await ctl("note", ["text": text])
    }

    private func shot(_ name: String) async {
        _ = try? await ctl("shot", ["name": name])
    }

    @discardableResult
    private func ctl(_ command: String, _ query: [String: String] = [:]) async throws -> [String: Any] {
        var parts = URLComponents(string: "\(base)/__ctl/\(command)")!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let (data, response) = try await URLSession.shared.data(from: parts.url!)
        let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw SetupFailed(why: "\(command): \(answer["error"] ?? "no answer")")
        }
        return answer
    }
}
