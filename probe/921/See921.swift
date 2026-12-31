import XCTest
#if os(iOS)
import AppIntents
import AppIntentsTesting
#endif

/// Throwaway for spoonjoy-apple#921. Drives one release and writes down what it shows. It judges nothing.
@MainActor
final class See921: XCTestCase {
#if os(macOS)
    private let app = XCUIApplication(url: URL(fileURLWithPath: ProcessInfo.processInfo.environment["APP_PATH"] ?? "/nowhere"))
#else
    private let app = XCUIApplication(bundleIdentifier: "app.spoonjoy")
#endif
    private let qa = "https://spoonjoy-v2-qa.mendelow-studio.workers.dev"
    private struct Stop: Error { let why: String }

    override func setUp() { continueAfterFailure = true }

    func test1Settings() async {
        await report("sign in") {
            try await self.launch(reset: true)
            try await self.signIn()
            return "signed in"
        }
        await report("switches") {
            try await self.openSettings()
            await self.dump("settings")
            await self.shot("settings-top")
            let list = self.switches()
            guard let first = list.first else { throw Stop(why: "no switches on the page") }
            try await self.bring(first)
            await self.shot("switches-first")
            if let last = self.switches().last { try await self.bring(last) }
            await self.shot("switches")
            return self.told() + " | server: \(await self.ctl("prefs"))"
        }
        for n in 0..<4 {
            await report("flip switch \(n + 1)") {
                let list = self.switches()
                guard n < list.count else { throw Stop(why: "only \(list.count) switches") }
                let name = self.name(list[n]), before = await self.ctl("prefs")
                try await self.flip(n)
                await self.shot("flipped-\(n + 1)")
                let save = self.app.descendants(matching: .button).matching(NSPredicate(format: "label == %@ OR title == %@", "Save Notifications", "Save Notifications")).firstMatch
                guard save.waitForExistence(timeout: 10) else { throw Stop(why: "no Save button after flipping \(name)") }
                try await self.bring(save)
                self.press(save)
                var after = before
                for _ in 0..<15 where after == before { try await self.wait(2); after = await self.ctl("prefs") }
                return "\"\(name)\" | server before \(before) | after \(after)"
            }
        }
        await report("opened again") {
            self.app.terminate()
            try await self.launch()
            try await self.openSettings()
            if let last = self.switches().last { try await self.bring(last) }
            await self.shot("opened-again")
            return self.told() + " | server: \(await self.ctl("prefs"))"
        }
    }

#if os(macOS)
    func test2SmallestWindow() async {
        await report("smallest window") {
            try await self.launch()
            try await self.openSettings()
            let window = self.app.windows.firstMatch
            let was = window.frame
            let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
            corner.click(forDuration: 0.5, thenDragTo: window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 300, dy: 200)))
            try await self.wait(3)
            if let last = self.switches().last { try await self.bring(last) }
            await self.shot("smallest-window")
            await self.dump("smallest-window")
            return "window \(was.size) -> \(window.frame.size) | \(self.told())"
        }
    }
#else
    func test2LargestText() async {
        await report("largest text") {
            _ = await self.ctl("largest-text")
            try await self.launch()
            try await self.openSettings()
            for n in self.switches().indices {
                try await self.bring(self.switches()[n])
                await self.shot("largest-text-\(n + 1)")
            }
            await self.dump("largest-text")
            _ = await self.ctl("ordinary-text")
            return self.told()
        }
    }

    /// Asks as Siri does: the system runs the app's own action and hands back what it says.
    func test3Siri() async {
        let intents = IntentDefinitions(bundleIdentifier: "app.spoonjoy").intents
        await report("Siri reads them") {
            try await self.launch()
            try await self.wait(20)
            var last = ""
            for _ in 0..<60 {
                do { return try await self.ran(intents["ReadNotificationPreferencesIntent"].makeIntent()) }
                catch { last = String(reflecting: error); try await self.wait(4) }
            }
            throw Stop(why: "never ran: \(last.prefix(500))")
        }
        await report("Siri changes two, reads again") {
            let before = await self.ctl("prefs")
            let said = try await self.ran(intents["UpdateNotificationPreferencesIntent"].makeIntent(forks: true, fellowChefCooks: true))
            try await self.wait(5)
            let read = try await self.ran(intents["ReadNotificationPreferencesIntent"].makeIntent())
            return "asked forks and fellowChefCooks on | \(said) | server before \(before) | after \(await self.ctl("prefs")) | read: \(read)"
        }
    }
    private func ran(_ intent: AnyAppIntent) async throws -> String {
        let result = try await intent.run()
        var text = ""
        Swift.dump(result, to: &text, maxDepth: 12)
        await send("dump?name=siri-\(UUID().uuidString.prefix(4))", text)
        let value: String? = try? result.value
        return "says: \(value ?? "(no value)")"
    }
#endif

    // MARK: Steps

    private func launch(reset: Bool = false) async throws {
        app.launchEnvironment = ["SPOONJOY_API_BASE_URL": qa, "SPOONJOY_JOURNEY_SYNC_LOG": "1"]
        if reset { app.launchEnvironment["SPOONJOY_JOURNEY_RESET_STATE"] = "1" }
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-ApplePersistenceIgnoreState", "YES", "-UITestDisableAnimations"]
        app.launch()
        guard find("journey.syncLog").waitForExistence(timeout: 60) else { await dump("no-launch"); throw Stop(why: "the app started without the test settings") }
        app.launchEnvironment.removeValue(forKey: "SPOONJOY_JOURNEY_RESET_STATE")
    }

    private func signIn() async throws {
        let who = await ctl("account").split(separator: "\n").map(String.init)
        guard who.count == 2 else { throw Stop(why: "no account") }
        let user = find("native sign-in email or username"), password = find("native sign-in password"), go = find("native password sign-in")
        guard user.waitForExistence(timeout: 45) else { await dump("no-sign-in"); throw Stop(why: "no sign-in form") }
        try await bring(user); press(user); try await wait(1); user.typeText(who[0])
        try await bring(password); press(password); try await wait(1); password.typeText(who[1])
#if os(iOS)
        if app.keyboards.firstMatch.exists { password.typeText("\n"); try await wait(3) }
#endif
        if go.exists { try await bring(go); press(go) }
#if os(macOS)
        let opened = find("kitchen.root").waitForExistence(timeout: 90)
#else
        let opened = find("kitchen.account").waitForExistence(timeout: 90)
        for place in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] where place.buttons["Not Now"].exists { place.buttons["Not Now"].tap() }
#endif
        await shot("signed-in")
        guard opened else { await dump("not-signed-in"); throw Stop(why: "the kitchen did not open") }
        try await wait(8)
    }

    private func openSettings() async throws {
#if os(macOS)
        _ = await ctl("open")
#else
        app.open(URL(string: "spoonjoy://settings")!)
#endif
        for _ in 0..<30 { if switches().count >= 4 { break }; try await wait(2) }
        if switches().count < 4 { await dump("few-switches"); await shot("few-switches") }
    }

    /// Every named switch on the page, top to bottom.
    private func switches() -> [XCUIElement] {
        let types = [XCUIElement.ElementType.switch, .checkBox, .toggle].map(\.rawValue)
        return app.descendants(matching: .any).matching(NSPredicate(format: "elementType IN %@", types)).allElementsBoundByIndex
            .filter { !name($0).isEmpty }.sorted { $0.frame.minY < $1.frame.minY }
    }
    private func name(_ element: XCUIElement) -> String { element.label.isEmpty ? element.title : element.label }
    private func told() -> String {
        let list = switches()
        let names = list.map { "\"\(name($0))\"=\($0.value ?? "?") (\(Int($0.frame.width))x\(Int($0.frame.height)))" }
        let near = list.isEmpty ? [] : app.staticTexts.allElementsBoundByIndex
            .filter { $0.frame.midY > list[0].frame.minY - 90 && $0.frame.midY < list[list.count - 1].frame.maxY + 90 }
            .map { $0.label.isEmpty ? "\($0.value ?? "")" : $0.label }
        return "switches: \(names.joined(separator: ", ")) | words around them: \(near)"
    }

    private func flip(_ n: Int) async throws {
        let one = switches()[n], before = "\(one.value ?? "")"
        try await bring(one)
        let inner = one.switches.firstMatch
        let ways: [() -> Void] = [
            { inner.exists ? self.press(inner) : self.press(one) },
            { self.press(one.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))) },
            { self.press(one.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))) },
        ]
        for way in ways {
            way(); try await wait(1.5)
            if "\(switches()[n].value ?? "")" != before { return }
        }
        await dump("not-flipped-\(n + 1)")
        throw Stop(why: "\(name(one)) did not move from \(before)")
    }

    private func bring(_ element: XCUIElement) async throws {
        let window = app.windows.firstMatch
        for _ in 0..<25 {
            let area = window.frame, y = element.frame.midY
            if y > area.minY + area.height * 0.2, y < area.minY + area.height * 0.75 { return }
            let down = y > area.midY
#if os(macOS)
            window.scroll(byDeltaX: 0, deltaY: down ? -150 : 150)
            try await wait(0.5)
            let moved = element.frame.midY
            if abs(moved - y) < 1 { return }
#else
            let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: down ? 0.6 : 0.35))
            from.press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: down ? 0.35 : 0.6)))
            try await wait(0.7)
            if abs(element.frame.midY - y) < 1 { return }
#endif
        }
    }

    private func press(_ element: XCUIElement) {
#if os(macOS)
        element.click()
#else
        element.tap()
#endif
    }
    private func press(_ place: XCUICoordinate) {
#if os(macOS)
        place.click()
#else
        place.tap()
#endif
    }
    private func find(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func wait(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

    // MARK: The helper on the Mac

    private func report(_ title: String, _ body: () async throws -> String) async {
        var line: String
        do { line = try await body() } catch let stop as Stop { line = "NOT COUNTED: \(stop.why)"; await shot("not-counted-\(title)") } catch { line = "NOT COUNTED: \(error)" }
        await send("note", "\(title): \(line)")
    }
    private func dump(_ name: String) async { await send("dump?name=\(name)", app.debugDescription) }
    private func shot(_ name: String) async { _ = await ctl("shot?name=" + name.replacingOccurrences(of: " ", with: "-")) }
    private func send(_ path: String, _ text: String) async {
        var request = URLRequest(url: URL(string: "http://localhost:8750/\(path)")!)
        request.httpMethod = "POST"; request.httpBody = Data(text.utf8)
        _ = try? await URLSession.shared.data(for: request)
    }
    private func ctl(_ path: String) async -> String {
        guard let (data, _) = try? await URLSession.shared.data(from: URL(string: "http://localhost:8750/\(path)")!) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
