import Foundation
import SpoonjoyCore
import UIKit
import XCTest

/// Throwaway: walks for spoonjoy-apple#767, written from the issues' own words. Each walk notes and photographs what it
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

@MainActor
final class SeeFixes: JourneyTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = true
        executionTimeAllowance = 2400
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

    private func any(_ journey: JourneyApp, _ label: String) -> XCUIElement {
        journey.app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func press(_ element: XCUIElement, _ name: String, seconds: TimeInterval = 10) -> Bool {
        guard element.waitForExistence(timeout: seconds) else {
            See.note("no \(name) to tap")
            return false
        }
        if element.isHittable { element.tap() } else { element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        See.note("tapped \(name)")
        return true
    }

    // MARK: Notifications on this device (#659), and signing out telling the server (#662)

    private static let deviceLines = [
        "This device is not set up for Spoonjoy notifications yet.", "This device is set up for Spoonjoy notifications.",
        "Device setup is saved. Push delivery is limited on this build.", "Push delivery is limited on this build.",
        "Turn On for This Device", "Stop on This Device", "Request Permission"
    ]

    /// What Settings says about this device, reading down the page.
    private func device(_ journey: JourneyApp, _ when: String) {
        let markers = NSPredicate(format: "label IN %@", ["Turn On for This Device", "Stop on This Device", "Open Settings", "Open System Settings"])
        let marker = journey.app.buttons.matching(markers).firstMatch
        for _ in 0..<8 where !(marker.exists && marker.isHittable) { journey.app.swipeUp() }
        See.pause(2)
        let seen = Self.deviceLines.filter { any(journey, $0).exists }
        let denied = See.labels(journey, "permissionDenied")
        See.note("\(when): \(seen.isEmpty ? "none of the known lines" : seen.joined(separator: " | "))\(denied.isEmpty ? "" : " | says notifications are off: \(denied.joined(separator: " / "))")")
        See.shot(when.replacingOccurrences(of: " ", with: "-"))
    }

    private func toSettings(_ journey: JourneyApp) {
        let account = journey.element(JourneyID.kitchenAccount)
        if !account.waitForExistence(timeout: JourneyApp.networkTimeout) { See.open(journey, "kitchen") }
        if !press(account, "the account button", seconds: 30) { See.shot("no-account-button") }
    }

    private func answerAlert(_ button: String) -> Bool {
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let choice = board.alerts.buttons[button].firstMatch
        guard choice.waitForExistence(timeout: 120) else {
            See.note("iOS did not ask for permission")
            return false
        }
        See.shot("ios-asks")
        choice.tap()
        See.note("iOS asked for permission; answered \(button)")
        return true
    }

    /// Switches Allow Notifications on the app's own page in System Settings, as a person would, and comes back.
    private func systemSettings(_ journey: JourneyApp, on: Bool) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName("see.openNotificationSettings" as CFString), nil, nil, true)
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        guard settings.wait(for: .runningForeground, timeout: 30) else { See.note("System Settings did not open"); return }
        let toggle = settings.switches["Allow Notifications"].firstMatch
        guard toggle.waitForExistence(timeout: 30) else {
            See.note("System Settings shows no Allow Notifications")
            See.shot("system-settings-lost")
            journey.app.activate()
            return
        }
        if (toggle.value as? String == "1") != on { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        See.pause(2)
        See.note("System Settings: Allow Notifications is now \(toggle.value as? String ?? "?") (wanted \(on ? "1" : "0"))")
        See.shot("system-settings-\(on ? "on" : "off")")
        journey.app.activate()
        _ = journey.app.wait(for: .runningForeground, timeout: 30)
        See.pause(4)
    }

    func testNotifications() async throws {
        let account = try JourneyAccounts.account(1)
        let journey = JourneyApp.launchFresh(environment: ["DYLD_INSERT_LIBRARIES": See.env("SEE_STAND_IN"), "SEE_WIRE": See.out.appendingPathComponent("wire-\(See.walk).txt").path])
        journey.signIn(as: account.username, password: account.password)
        See.note("signed in: kitchen on screen \(journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout))")
        let turnOn = any(journey, "Turn On for This Device")
        let stop = any(journey, "Stop on This Device")

        toSettings(journey)
        device(journey, "1 before anything")
        _ = press(turnOn, "Turn On")
        if !answerAlert("Don’t Allow"), any(journey, "Request Permission").exists {
            See.pause(5)
            device(journey, "2a after Turn On, never asked")
            _ = press(any(journey, "Request Permission"), "Request Permission")
            _ = answerAlert("Don’t Allow")
        }
        See.pause(5)
        device(journey, "2 after saying no")
        journey.relaunch()
        toSettings(journey)
        device(journey, "3 after saying no and opening the app again")

        systemSettings(journey, on: true)
        device(journey, "4 allowed in System Settings")
        if turnOn.exists { _ = press(turnOn, "Turn On"); See.pause(20) }
        device(journey, "5 turned on")
        journey.relaunch()
        toSettings(journey)
        See.pause(4)
        device(journey, "6 turned on and opened again")

        systemSettings(journey, on: false)
        device(journey, "7 switched off in System Settings, app left open")
        journey.relaunch()
        toSettings(journey)
        device(journey, "8 switched off in System Settings, app opened again")
        systemSettings(journey, on: true)
        device(journey, "9 switched on again")

        if stop.exists {
            _ = press(stop, "Stop")
            let confirm = journey.app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Stop' AND label != 'Stop on This Device'")).firstMatch
            if confirm.waitForExistence(timeout: 5) { _ = press(confirm, "the question's \(confirm.label)") }
            See.pause(6)
            device(journey, "10 stopped")
            journey.relaunch()
            toSettings(journey)
            device(journey, "11 stopped and opened again")
        } else {
            See.note("there is no Stop, though this device registered")
        }

        if turnOn.exists { _ = press(turnOn, "Turn On again"); See.pause(20) }
        device(journey, "12 on before signing out")
        See.note("signing out with a connection")
        for _ in 0..<10 where !journey.element(JourneyID.settingsSignOut).isHittable { journey.app.swipeDown() }
        journey.signOut()
        See.pause(8)
        See.shot("signed-out")
        journey.relaunch()
        See.note("after signing out and opening again: sign-in on screen \(journey.element(JourneyID.passwordSignIn).waitForExistence(timeout: 30))")
        journey.signIn(as: account.username, password: account.password)
        _ = journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout)
        See.pause(6)
        toSettings(journey)
        device(journey, "13 signed in again")
    }

    // MARK: Clear progress keeps the servings and the step (#683)

    func testClearProgress() async throws {
        let account = try JourneyAccounts.account(2)
        let qa = try await JourneyQAClient.signIn(account)
        let steps = ["Chop", "Stir", "Serve"].enumerated().map { index, title in
            RecipeStepDraft(
                stepNum: index + 1, stepTitle: title, description: "\(title) it with care.", duration: nil,
                ingredients: [RecipeIngredientDraft(quantity: 1, unit: "cup", name: "seeflour \(title.lowercased())")], outputStepNums: []
            )
        }
        let id = try await qa.createRecipe(title: "Clear progress soup", servings: "4", steps: steps)
        let journey = signedIn(account)

        See.open(journey, "recipes/\(id)")
        await cook(journey, qa, id, "0 before anything")
        // Twice the servings, on step 2, cleared at once.
        await serves(journey, "Increment", times: 4)
        turn(journey, id, pages: 1)
        await clear(journey, qa, id, "A", relaunchFirst: false, step: 1)
        // The same cook goes on, the app is opened again, and then cleared from the last step.
        turn(journey, id, pages: 1)
        await clear(journey, qa, id, "B", relaunchFirst: true, step: 2)
        // Fewer servings.
        See.open(journey, "recipes/\(id)")
        await serves(journey, "Decrement", times: 6)
        await clear(journey, qa, id, "C", relaunchFirst: false, step: 0)
    }

    private func serves(_ journey: JourneyApp, _ way: String, times: Int) async {
        let chip = journey.element(JourneyID.recipeServes)
        guard chip.waitForExistence(timeout: JourneyApp.networkTimeout) else { See.note("no servings on the page"); return }
        journey.swipeUpUntilHittable(chip)
        chip.tap()
        let button = journey.element("\(JourneyID.recipeServesStepper)-\(way)")
        guard button.waitForExistence(timeout: 10) else { See.note("no \(way)"); See.shot("no-stepper"); return }
        for _ in 0..<times where button.isEnabled { button.tap() }
        See.shot("serves-\(way)")
        journey.dismissPopover()
        See.note("\(way) x\(times): the page says \(See.labels(journey, JourneyID.recipeServes))")
    }

    /// Opens cook mode, turns pages forward, and closes it, back on the recipe page.
    private func turn(_ journey: JourneyApp, _ id: String, pages: Int) {
        See.open(journey, "recipes/\(id)/cook")
        let meta = journey.element(JourneyID.cookStepMeta)
        _ = meta.waitForExistence(timeout: JourneyApp.networkTimeout)
        for _ in 0..<pages { journey.app.swipeLeft(); See.pause(2) }
        See.note("cook mode is on: \(See.labels(journey, JourneyID.cookStepMeta))")
        closeCook(journey)
        See.open(journey, "recipes/\(id)")
    }

    private func closeCook(_ journey: JourneyApp) {
        let close = journey.app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier IN %@", [JourneyID.cookClose, JourneyID.cookSpreadClose])).firstMatch
        See.pause(3)
        if close.exists { close.tap() }
    }

    private func clear(_ journey: JourneyApp, _ qa: JourneyQAClient, _ id: String, _ round: String, relaunchFirst: Bool, step: Int) async {
        let boxes = journey.app.descendants(matching: .any).matching(identifier: JourneyID.recipeDetailIngredient)
        let box = boxes.firstMatch
        _ = box.waitForExistence(timeout: JourneyApp.networkTimeout)
        journey.swipeUpUntilHittable(box)
        box.tap()
        See.pause(5)
        await cook(journey, qa, id, "\(round)1 checked")
        if relaunchFirst {
            journey.relaunch()
            See.open(journey, "recipes/\(id)")
            _ = box.waitForExistence(timeout: JourneyApp.networkTimeout)
        }
        let button = journey.element(JourneyID.recipeDetailClearProgress)
        guard button.waitForExistence(timeout: 10) else { See.note("\(round): no Clear progress"); See.shot("\(round)-no-clear"); return }
        journey.scrollClearOfBars(button)
        See.shot("\(round)-before-clear")
        button.tap()
        See.pause(5)
        See.note("\(round): tapped Clear progress (cook was on step \(step + 1)); the button is \(button.exists ? "still there, so nothing was cleared" : "gone")")
        See.shot("\(round)-after-clear")
        await cook(journey, qa, id, "\(round)2 cleared")
        See.open(journey, "recipes/\(id)/cook")
        _ = journey.element(JourneyID.cookStepMeta).waitForExistence(timeout: JourneyApp.networkTimeout)
        See.pause(2)
        See.note("\(round)3 cook mode opened again: \(See.labels(journey, JourneyID.cookStepMeta)), ingredients \(See.labels(journey, JourneyID.cookIngredient))")
        See.shot("\(round)-cook-after-clear")
        closeCook(journey)
        journey.relaunch()
        See.open(journey, "recipes/\(id)")
        _ = box.waitForExistence(timeout: JourneyApp.networkTimeout)
        await cook(journey, qa, id, "\(round)4 opened again")
    }

    private func cook(_ journey: JourneyApp, _ qa: JourneyQAClient, _ id: String, _ when: String) async {
        let page = See.labels(journey, JourneyID.recipeServes)
        let server = (try? await qa.cookSession(recipeID: id))?.redactedBody ?? "no session"
        See.note("\(when): page says \(page), rows \(See.labels(journey, JourneyID.recipeDetailIngredient)); server: \(server.prefix(700))")
    }

    // MARK: Sign Out in the Settings outside the kitchen (#704), and Try Again with an unreadable file (#729)

    private var appData: URL? {
        let root = URL(fileURLWithPath: See.env("SIMULATOR_SHARED_RESOURCES_DIRECTORY")).appendingPathComponent("Containers/Data/Application")
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        for case let file as URL in walk where file.lastPathComponent == "native-durable-cache.json" || file.lastPathComponent == "native-sync-store.json" {
            return file.deletingLastPathComponent()
        }
        return nil
    }

    private func screen(_ journey: JourneyApp, _ when: String) {
        See.pause(3)
        let app = journey.app
        let where_: String = if app.staticTexts["We couldn't load your kitchen"].exists { "We couldn't load your kitchen" }
            else if journey.element(JourneyID.passwordSignIn).exists { "sign-in" }
            else if journey.element(JourneyID.kitchenRoot).exists { "kitchen" }
            else if journey.element(JourneyID.settingsClose).exists || journey.element(JourneyID.settingsSignOut).exists { "Settings" }
            else { "something else" }
        See.note("\(when): on \(where_); Sign Out \(journey.element(JourneyID.settingsSignOut).exists), Sign In \(app.buttons["settings.signin"].exists), Try Again \(app.buttons["Try Again"].exists), app state \(app.state.rawValue)")
        See.shot(when.replacingOccurrences(of: " ", with: "-"))
    }

    /// From a Settings that is open: signs out and says where that leads, now and after opening the app again.
    private func signOutHere(_ journey: JourneyApp, _ name: String) {
        let out = journey.element(JourneyID.settingsSignOut)
        for _ in 0..<5 where !(out.exists && out.isHittable) { journey.app.swipeUp() }
        guard out.exists else { screen(journey, "\(name) no Sign Out"); return }
        out.tap()
        let confirm = journey.app.buttons.matching(NSPredicate(format: "label == 'Sign Out' AND identifier != 'settings.signout'")).firstMatch
        guard confirm.waitForExistence(timeout: 20) else { screen(journey, "\(name) never asked"); return }
        confirm.tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        See.note("\(name): the website's sign-out page opened: \(safari.wait(for: .runningForeground, timeout: 30))")
        journey.app.activate()
        _ = journey.app.wait(for: .runningForeground, timeout: 30)
        screen(journey, "\(name) after Sign Out")
        for id in ["settings.signin", JourneyID.settingsClose] where !journey.element(JourneyID.passwordSignIn).exists {
            if journey.element(id).exists { _ = press(journey.element(id), id); See.pause(3) }
        }
        screen(journey, "\(name) after leaving Settings")
    }

    func testSignOutOutsideTheKitchen() async throws {
        // 1. The first sync really fails: iOS refuses the plain http address.
        let failed = XCUIApplication()
        failed.launchEnvironment = ["SPOONJOY_API_BASE_URL": "http://example.com", "SPOONJOY_SCREENSHOT_AUTH": "1", "SPOONJOY_JOURNEY_RESET_STATE": "1", "OS_ACTIVITY_DT_MODE": "NO"]
        failed.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        failed.launch()
        See.note("failed first sync: \(failed.staticTexts["We couldn't load your kitchen"].waitForExistence(timeout: 60))")
        if press(failed.buttons["Settings"].firstMatch, "Settings on the failed screen") {
            See.pause(3)
            See.shot("failed-sync-settings")
            let out = failed.buttons["settings.signout"]
            for _ in 0..<4 where !(out.exists && out.isHittable) { failed.swipeUp() }
            See.note("failed first sync: Settings has Sign Out \(out.exists), Sign In \(failed.buttons["settings.signin"].exists), Try Sync Again \(failed.buttons["Try Sync Again"].exists)")
            if out.exists {
                out.tap()
                let confirm = failed.buttons.matching(NSPredicate(format: "label == 'Sign Out' AND identifier != 'settings.signout'")).firstMatch
                if confirm.waitForExistence(timeout: 20) { confirm.tap() }
                See.note("failed first sync: sign-out page opened \(XCUIApplication(bundleIdentifier: "com.apple.mobilesafari").wait(for: .runningForeground, timeout: 30))")
                failed.activate()
                See.pause(3)
                See.note("failed first sync, after Sign Out: Sign Out still offered \(out.exists)")
                See.shot("failed-sync-after-sign-out")
                if failed.buttons["settings.signin"].exists { failed.buttons["settings.signin"].firstMatch.tap(); See.pause(3) }
                See.note("failed first sync, then: sign-in on screen \(failed.buttons["signin.settings"].exists)")
                See.shot("failed-sync-then")
            }
        }
        failed.terminate()

        // 2. An ended session with nothing saved: the server refuses the stand-in session.
        let ended = JourneyApp.launchFresh()
        ended.app.launchEnvironment["SPOONJOY_SCREENSHOT_AUTH"] = "1"
        ended.app.terminate()
        ended.app.launch()
        See.pause(12)
        screen(ended, "ended session")
        if press(ended.element(JourneyID.signInSettings), "Settings on the sign-in screen") {
            screen(ended, "ended session settings")
            signOutHere(ended, "ended session")
        }
        ended.app.launchEnvironment.removeValue(forKey: "SPOONJOY_SCREENSHOT_AUTH")
        ended.app.terminate()

        // 3. A real account, whose file of unsent changes can't be read, and nothing else saved.
        let account = try JourneyAccounts.account(3)
        let journey = signedIn(account)
        See.pause(8)
        journey.app.terminate()
        guard let folder = appData else { See.note("the app's saved files were not found"); return }
        let files = FileManager.default
        See.note("saved: \((try? files.contentsOfDirectory(atPath: folder.path)) ?? [])")
        let store = folder.appendingPathComponent("native-sync-store.json")
        if !files.fileExists(atPath: store.path) { try? Data("{}".utf8).write(to: store); See.note("there was no file of unsent changes; made one") }
        let before = try? Data(contentsOf: store)
        for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where name.contains("cache") {
            try? files.removeItem(at: folder.appendingPathComponent(name))
        }
        try? files.setAttributes([.posixPermissions: 0], ofItemAtPath: store.path)
        journey.relaunch()
        See.pause(15)
        screen(journey, "unreadable file")
        // #729: readable again, and Try Again.
        try? files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: store.path)
        See.note("the file can be read again: \((try? Data(contentsOf: store)) != nil)")
        for round in 1...3 {
            if journey.app.buttons["Try Again"].exists { _ = press(journey.app.buttons["Try Again"], "Try Again"); See.pause(10) }
            screen(journey, "try again \(round)")
        }
        journey.relaunch()
        See.pause(12)
        screen(journey, "readable and opened again")
        // #704: unreadable once more, and signing out.
        journey.app.terminate()
        for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where name.contains("cache") {
            try? files.removeItem(at: folder.appendingPathComponent(name))
        }
        try? files.setAttributes([.posixPermissions: 0], ofItemAtPath: store.path)
        journey.relaunch()
        See.pause(15)
        screen(journey, "unreadable again")
        if press(journey.app.buttons["Settings"].firstMatch, "Settings on the failed screen") {
            screen(journey, "unreadable settings")
            signOutHere(journey, "unreadable")
        }
        journey.relaunch()
        See.pause(10)
        screen(journey, "unreadable signed out and opened again")
        try? files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: store.path)
        See.note("the file is still there: \(files.fileExists(atPath: store.path)), \((try? Data(contentsOf: store))?.count ?? -1) bytes, \(before?.count ?? -1) before")
        journey.relaunch()
        See.pause(8)
        screen(journey, "readable signed out and opened again")
        if journey.element(JourneyID.passwordSignIn).exists {
            journey.signIn(as: account.username, password: account.password)
            _ = journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout)
            screen(journey, "signed in again")
        }
    }

    // MARK: A drawn cover's long title (#642), the tabs (#534), and wrapped buttons at large text (#738)

    func testCovers() async throws {
        let account = try JourneyAccounts.account(4)
        let qa = try await JourneyQAClient.signIn(account)
        let titles = [
            "journey": "Journey ab12cd Shelf J5 of slow Sunday suppers and quick weeknight dinners",
            "longwords": "Grandmother Wilhelmina's Mediterranean celebration vegetables and accompaniments",
            "twice": "Journey ab12cd Shelf J5 of slow Sunday suppers and quick weeknight dinners, with the breads, soups and puddings that go beside them all winter"
        ]
        var books: [String: String] = [:]
        for (name, title) in titles {
            let book = try await qa.createCookbook(title: title)
            books[name] = book
            for number in 1...2 {
                let recipe = try await qa.createRecipe(title: "Cover \(name) \(number)", steps: [
                    RecipeStepDraft(stepNum: 1, stepTitle: "Cook", description: "Cook it.", duration: nil, ingredients: [RecipeIngredientDraft(quantity: 1, unit: "cup", name: "seerice")], outputStepNums: [])
                ])
                try await qa.addRecipe(recipe, toCookbook: book)
            }
        }
        let journey = signedIn(account)
        See.note("tabs: \(journey.app.tabBars.buttons.allElementsBoundByIndex.map(\.label))")
        See.shot("tabs")
        for size in ["", "XXXL", "AccessibilityM"] {
            See.textSize(journey, size.isEmpty ? nil : size)
            journey.relaunch()
            for name in ["journey", "longwords", "twice"] {
                See.open(journey, "cookbooks/\(books[name] ?? "")")
                _ = journey.element(JourneyID.cookbookSearchField).waitForExistence(timeout: JourneyApp.networkTimeout)
                cut(journey, "\(name)\(size.isEmpty ? "" : "-\(size)")")
            }
            if size.isEmpty {
                journey.openTab("Cookbooks")
                See.pause(4)
                cut(journey, "shelf")
            }
        }
        See.textSize(journey, "AccessibilityXL")
        journey.relaunch()
        toSettings(journey)
        for page in 1...4 { See.shot("large-text-settings-\(page)"); journey.app.swipeUp() }
        See.textSize(journey, nil)
    }

    private func cut(_ journey: JourneyApp, _ name: String) {
        See.pause(2)
        let report = try? LayoutAuditCollector.measure(journey.app).report
        let cut = report?.textProblems.filter { $0.kind == .truncated }.map { $0.drawnText ?? $0.text.identifier } ?? []
        See.note("\(name): text read \(report?.drawnTextCount ?? -1); cut short: \(cut)")
        See.shot(name)
    }
}
