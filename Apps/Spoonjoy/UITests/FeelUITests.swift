import OuroFeel
import OuroFeelCore
import UIKit
import XCTest

// No feel.picturesMoveOn: no step that stays on its page changes one picture for another. Cook mode's pages are words on an even card, which it leaves out.

/// Ouro Feel (ourostack/ouro-ui-apple) over the fixture kitchen, by genre of jank: the way back from every screen the
/// Chefs page reaches, and, on iPad, the library sidebar closing once you pick a section. They need the seeded fixture
/// kitchen, so only `scripts/check-feel.sh` runs them; anywhere else they skip. Each writes its report to the result
/// bundle and, with `OURO_FEEL_REPORT_DIR`, to that folder.
@MainActor
final class FeelUITests: XCTestCase {
    nonisolated static let fixtureVariable = "SPOONJOY_FEEL_CHECK"

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment[Self.fixtureVariable] == "1",
            "Needs the seeded fixture kitchen; run scripts/check-feel.sh."
        )
    }

    /// Opens the app upright on the kitchen. Each check calls it first: setUp is not on the main actor, and the app is.
    /// Says whether the kitchen came up; if it did not, the test has failed.
    @discardableResult
    private func openApp() -> Bool {
        launchApp()
        let opened = app.descendants(matching: .any)["kitchen.root"].waitForExistence(timeout: 60)
        XCTAssertTrue(opened, "the kitchen opened")
        return opened
    }

    private func launchApp() {
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        let environment = ProcessInfo.processInfo.environment
        for key in ["SPOONJOY_SCREENSHOT_AUTH", "SPOONJOY_SCREENSHOT_RESTORE_CACHE_ONLY", "SPOONJOY_SCREENSHOT_ACCOUNT_ID"] {
            if let value = environment[key] { app.launchEnvironment[key] = value }
        }
        // Spoonjoy reopens on the last page; the walk relaunches to replay paths, so every launch opens on the kitchen.
        app.launchEnvironment["SPOONJOY_LAUNCH_ON_KITCHEN"] = "1"
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-spoonjoy.recipesPage", "recipes"]
        // Ouro Feel's recorder, loaded into the app from this test bundle, for films of a push or a sheet frame by frame.
        let recorder = OuroFeel.injectedRecorderEnvironment
        XCTAssertNotNil(recorder, "the UI test bundle carries OuroFeelRecorderInjectable")
        app.launchEnvironment.merge(recorder ?? [:]) { _, new in new }
        app.launch()
    }

    override func tearDown() async throws {
        try await super.tearDown()
        await MainActor.run {
            app?.terminate()
            app = nil
        }
    }

    /// Straight after launch: signed in to a kitchen, and signed out, as somebody new meets it.
    func testNothingOpensUnasked() {
        launchApp()
        check("signed in", landmark: "kitchen.root")
        app.terminate()

        // Without the fixture kitchen's account, so it opens signed out.
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        check("signed out", landmark: "native password sign-in")

        func check(_ name: String, landmark: String) {
            XCTContext.runActivity(named: name) { _ in
                let feel = OuroFeel(app)
                feel.expect(feel.nothingOpensUnasked())
                XCTAssertTrue(app.descendants(matching: .any)[landmark].firstMatch.waitForExistence(timeout: 60), "\(name): its page never came up, so it was not checked")
                // A slow launch spends the first watch on the loading screen, so the page itself is watched too.
                feel.expect(feel.nothingOpensUnasked())
                Self.keepScreenshot(app, named: "Nothing opens unasked, \(name)")
            }
        }
    }

    /// Every screen one tap from Chefs (each chef's page, and the rest) has a visible way back and a gesture back
    /// (jank item 7: a chef page had neither).
    func testTheWayBackFromChefs() {
        openApp()
        let chefs = FeelEntry("Chefs") { Self.openChefs($0) }
        let feel = OuroFeel(app)
        feel.expect(feel.wayBack(from: [chefs], follow: FeelFollow(types: [.button]), depth: 1, limit: 12))
    }

    /// Every screen a cook can reach, from each tab, from Chefs and from Account and settings, two taps deep: each has
    /// a visible way back and a gesture back. One chef page without them (jank item 7) means the whole app is walked.
    func testTheWayBackFromEveryScreen() {
        openApp()
        let feel = OuroFeel(app)
        feel.expect(feel.wayBack(from: Self.everyEntry, follow: Self.follow, depth: 2, limit: 80))
    }

    /// Where a walk of the whole app starts: the kitchen (where the app launches), each tab in the dock, Chefs, and
    /// Account and settings.
    static var everyEntry: [FeelEntry] {
        [FeelEntry.launch]
            + ["Recipes", "Plan", "Shopping", "Search"].map { title in
                FeelEntry(title) { app in
                    let button = ShellNavigationDriver(app: app).tab(title)
                    if button.waitForExistence(timeout: 30) { button.tap() }
                }
            }
            + [FeelEntry("Cookbooks") { open(button("kitchen.cookbooks.seeAll"), in: $0) }, FeelEntry("Chefs") { openChefs($0) }, FeelEntry("Account and settings") { openAccount($0) }]
    }

    /// What a walk of the whole app taps: rows, links and buttons, but nothing that deletes, signs out, pays or sends
    /// (``FeelFollow/dangerous``), nor anything that saves or creates, so the fixture kitchen stays as seeded.
    static let follow = FeelFollow(
        types: [.cell, .link, .button],
        avoid: FeelFollow.dangerous + ["save", "create", "import", "upload", "camera", "photo", "invite", "rotate", "revoke"]
    )

    /// Closed while it is still growing out of its button, cook mode shrinks back from where it is.
    func testCookModeClosesFromWhereItIs() {
        openApp()
        let cook = app.descendants(matching: .any)["kitchen.recipe.cook"].firstMatch
        XCTAssertTrue(cook.waitForExistence(timeout: 30), "the kitchen has no Cook button, so it was not checked")
        let feel = OuroFeel(app)
        feel.expect(feel.keepsMoving("cook.page", whenPressing: "cook.close") { cook.tap() })
    }

    /// Every screen a cook lands on, each opened the way a cook opens it: as it lands and for two seconds after, nothing
    /// on it jumps once at rest, and nothing is drawn twice; a push, a sheet or cook mode also travels in (no snap) and
    /// comes to rest (its time recorded). Each screen's anchors are the texts it shows near its top that the screen under it
    /// did not, found by opening it once; the second opening is filmed by the app's recorder, frame by frame.
    func testEveryScreenLandsStill() {
        // FEEL_LANDING_ONLY (comma-separated screen names) narrows the run to those screens, to look again at one.
        let only = Set((ProcessInfo.processInfo.environment["FEEL_LANDING_ONLY"] ?? "").split(separator: ",").map(String.init))
        let unknown = only.subtracting(Self.everyLanding.map(\.name))
        XCTAssertTrue(unknown.isEmpty, "FEEL_LANDING_ONLY names no such screen: \(unknown.sorted())")
        for screen in Self.everyLanding where only.isEmpty || only.contains(screen.name) {
            openApp()
            let feel = OuroFeel(app)
            screen.parent(app)
            let before = Self.texts(app)
            guard let door = screen.door(app), door.waitForExistence(timeout: 30) else {
                feel.expect(FeelResult(check: "landing", passed: false, summary: "\(screen.name): its way in was not on screen",
                                       findings: [.couldNotCheck("\(screen.name): its way in was not on screen, so it was not checked")]))
                continue
            }
            Self.tap(door, in: app)
            guard Self.landed(on: screen, in: app) else { continue }
            Thread.sleep(forTimeInterval: 1.5)
            Self.keepScreenshot(app, named: screen.name)
            let anchors = screen.anchors.isEmpty ? Self.newTexts(app, before: before) : screen.anchors
            guard !anchors.isEmpty else {
                feel.expect(FeelResult(check: "landing", passed: false, summary: "\(screen.name): no text of its own to watch",
                                       findings: [.couldNotCheck("\(screen.name): it showed no text near its top that the screen under it did not, so it was not checked")]))
                continue
            }
            app.terminate()
            openApp()
            screen.parent(app)
            guard let again = screen.door(app), again.waitForExistence(timeout: 30) else {
                feel.expect(FeelResult(check: "landing", passed: false, summary: "\(screen.name): its way in was gone the second time",
                                       findings: [.couldNotCheck("\(screen.name): its way in was not on screen the second time, so it was not filmed")]))
                continue
            }
            let recorded = feel.recordedFilm(anchors) {
                Self.tap(again, in: app)
                RunLoop.current.run(until: Date().addingTimeInterval(2.5))
            }
            let slug = screen.name.lowercased().replacingOccurrences(of: " ", with: "-")
            // A text XCUITest reads may be part of a larger element in the app (a stat, a toolbar item), which the
            // recorder cannot find by that label. Watch the anchors it saw; with none seen, the screen is not checked.
            let seen = anchors.filter { !recorded.track($0).isEmpty }
            if seen.isEmpty {
                feel.expect(FeelResult(check: "landing", passed: false, summary: "\(screen.name): the recorder saw none of its texts",
                                       findings: [.couldNotCheck("\(screen.name): the app's recorder found none of \(anchors), so it was not checked")]))
                app.terminate()
                continue
            }
            for anchor in seen {
                Self.judge(feel.record(recorded.jumps(of: anchor), name: "\(slug)-jumps", film: recorded))
            }
            if screen.arrival == .travels, let first = seen.first {
                Self.judge(feel.record(recorded.snaps(of: first, appearing: true), name: "\(slug)-snaps"))
                // How long it takes to settle measures the machine as much as the app (a starved simulator stretches a
                // push to seconds), so the time is recorded; what is judged is the event: it came to rest and stayed.
                let settle = feel.record(recorded.settles(first, within: 1.0), name: "\(slug)-settles")
                let settled = settle.measures["settle"] != nil && !settle.summary.hasPrefix("could not check")
                Self.judge(settled ? FeelResult(check: settle.check, passed: true, summary: "\"\(first)\" came to rest and stayed; " + settle.summary,
                                                measures: settle.measures) : settle)
            }
            // Frame timing on the simulator is a proxy that depends on the Mac (and this is a debug build), so the
            // hitches are reported for each screen, not judged.
            let stamps = recorded.frames.map(\.t)
            if stamps.count > 2 {
                feel.record(FeelHitches.analyze(timestamps: stamps, refresh: 1.0 / 60).result(), name: "\(slug)-hitches")
            }
            // Every copy of each text, on every frame the app draws for 1.5 s at rest (the film then runs on until the
            // texts have held still half a second): a ghost is counted by frame, not by a snapshot a busy machine spaces
            // out. Fewer than 30 frames is too short a look to call clean.
            let after = feel.recordedFilm(seen, copies: true) { RunLoop.current.run(until: Date().addingTimeInterval(1.5)) }
            let ghosts = after.doubleDraws(of: seen)
            Self.judge(feel.record(after.frames.count >= 30 ? ghosts : FeelResult(
                check: ghosts.check, passed: false, summary: "could not check: the app recorded \(after.frames.count) frames at rest",
                findings: [.couldNotCheck("the app recorded only \(after.frames.count) frames at rest, under the 30 a clean look needs")]),
                name: "\(slug)-double-draws", film: after))
            app.terminate()
        }
    }

    /// The control that opens a screen, scrolled into view: a small iPhone holds some of them below its first screenful.
    private func wayIn(to screen: Landing) -> XCUIElement? {
        guard let door = screen.door(app) else { return nil }
        if door.waitForExistence(timeout: 15) { return door }
        for _ in 0..<3 {
            app.swipeUp()
            if door.waitForExistence(timeout: 5) { return door }
        }
        return nil
    }

    /// Every screen a cook lands on keeps its content clear of the clock, the dock and the floating buttons, and its words
    /// whole, off the sides and meant for people, and the clock can be read over it. feel-phones.yml runs it on every
    /// current iPhone.
    func testEveryScreenIsClearAndWhole() {
        // A full-height sheet with its Done in the top corner: on a Duo folded shut, that corner is the clock's.
        let sheet = Landing(name: "Font licences", parent: Self.openAccount, door: Self.button("settings.about.fontLicences"))
        let landings = [Landing(name: "Kitchen", parent: { _ in }, door: { _ in nil })] + Self.everyLanding + [sheet]
        for screen in landings {
            openApp()
            screen.parent(app)
            if screen.name != "Kitchen" {
                guard let door = wayIn(to: screen) else {
                    XCTFail("\(screen.name): its way in was not on screen, so it was not checked")
                    continue
                }
                Self.tap(door, in: app)
                guard Self.landed(on: screen, in: app) else { continue }
            }
            Thread.sleep(forTimeInterval: 2.5)
            Self.keepScreenshot(app, named: screen.name)
            let feel = OuroFeel(app)
            XCTContext.runActivity(named: screen.name) { _ in
                feel.expect(feel.look())
                // Last, since it scrolls. One swipe each way: three took this walk to 33 of the 37 minutes it may run.
                feel.expect(feel.clockStaysReadable(swipes: 1))
            }
            app.terminate()
        }
    }

    /// Saves the app's pages for Ouro Feel's review of what grew since the last build (feel-each-build.yml). It judges nothing.
    func testSaveThePages() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OURO_FEEL_PAGES"] == "1", "feel-each-build.yml runs this once a build is out")
        if openApp() { save { $0.savePage("Kitchen") } }
        // Tabs too: savePages() waits for a tab it tapped to be selected, and Search turns into its field instead.
        // Each with something only its own page has, so a tap that missed never saves another page by this one's name.
        let marked: (String) -> XCUIElement = { self.app.descendants(matching: .any)[$0].firstMatch }
        let picked: (String) -> XCUIElement = {
            self.app.segmentedControls["recipes.picker"].buttons.matching(NSPredicate(format: "selected == true AND " + $0)).firstMatch
        }
        let pages: [(String, () -> XCUIElement)] = [
            ("Recipes tab", { picked("label != 'Cookbooks'") }), ("Cookbooks", { picked("label == 'Cookbooks'") }),
            ("Plan tab", { marked("plan.root") }), ("Shopping List tab", { marked("shopping.segments") }),
            ("Search tab", { marked("search.scopes") }), ("Recipe", { marked("recipeDetail.title") }),
            ("Cookbook", { marked("CookbookDetailHero") }), ("Chefs", { marked("chefs.chef.row") }),
            ("Account and settings", { marked("settings.about.fontLicences") }), ("Add a recipe", { marked("addRecipe.close") }),
        ]
        for (name, itsOwn) in pages {
            // Not XCTUnwrap, which would stop here and lose every page after this one.
            guard let screen = Self.everyLanding.first(where: { $0.name == name }) else { XCTFail("no screen is called \(name)"); continue }
            app.terminate()
            openApp()
            screen.parent(app)
            guard let door = wayIn(to: screen) else { XCTFail("\(name): its way in was not on screen"); continue }
            Self.tap(door, in: app)
            guard itsOwn().waitForExistence(timeout: 60) else { XCTFail("\(name): it didn't open within a minute, so it was not saved"); continue }
            // The screen under it goes on showing for a moment.
            Thread.sleep(forTimeInterval: 2.5)
            save { $0.savePage(name) }
        }

        // What somebody new meets first: signed out, since nothing here says who is signed in.
        app.terminate()
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        if app.buttons["signin.settings"].firstMatch.waitForExistence(timeout: 60) {
            save { $0.savePage("First run 1: Sign in") }
        } else {
            XCTFail("the first screen isn't signing in")
        }

        // What people open Spoonjoy to do, a page at a time, so the review can count the taps. Last, because the
        // kitchen then offers to keep cooking.
        app.terminate()
        guard openApp() else { return }
        save { $0.savePage("Main job 1: Kitchen") }
        let cook = app.buttons["kitchen.recipe.cook"].firstMatch
        guard cook.waitForExistence(timeout: 30) else { return XCTFail("nothing on the kitchen starts cooking") }
        cook.tap()
        // The step's own line: a recipe with one step has no Next.
        guard app.staticTexts["cook.step.meta"].firstMatch.waitForExistence(timeout: 30) else { return XCTFail("cooking didn't start") }
        save { $0.savePage("Main job 2: Cooking") }

        func save(_ pages: (OuroFeel) -> FeelResult) {
            let feel = OuroFeel(app)
            feel.expect(pages(feel))
        }
    }

    /// The same with the keyboard up, wherever a cook types on a main screen, and the page before signing in: a Duo folded
    /// shut keeps little room above the keys. Nothing is sent or saved. `look()` doesn't yet fail on a field the keys cover
    /// (ourostack/ouro-ui-apple#765). It's a test of its own so that feel.yml can give it its own time limit.
    func testTypingIsClearAndWhole() {
        func look(_ name: String) {
            Thread.sleep(forTimeInterval: 1.5)
            Self.keepScreenshot(app, named: name)
            let feel = OuroFeel(app)
            XCTContext.runActivity(named: name) { _ in feel.expect(feel.look()) }
        }
        /// Waits for the keyboard. Once on a new simulator iOS covers it with a tip about sliding to type, and no
        /// keyboard is found under that, so this closes the tip.
        func keyboardIsUp(within seconds: TimeInterval) -> Bool {
            let end = Date(timeIntervalSinceNow: seconds)
            repeat {
                if app.descendants(matching: .any)["UIContinuousPathIntroductionView"].firstMatch.exists {
                    app.buttons["Continue"].firstMatch.tap()
                } else if app.keyboards.firstMatch.waitForExistence(timeout: 1) {
                    return true
                }
            } while Date() < end
            return false
        }
        /// Types into `field`, then looks while the keyboard is still up.
        func look(_ name: String, typing words: String, into field: XCUIElement) {
            guard field.waitForExistence(timeout: 30) else { return XCTFail("\(name): its field was not on screen, so it was not checked") }
            field.tap()
            guard keyboardIsUp(within: 60) else { return XCTFail("\(name): no keyboard, so it was not checked") }
            field.typeText(words)
            XCTAssertTrue(keyboardIsUp(within: 5), "\(name): the keyboard left before the look")
            look(name)
            XCTAssertTrue(app.keyboards.firstMatch.exists, "\(name): the keyboard left during the look")
        }
        func field(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

        openApp()
        Self.open(Self.tab("Search"), in: app)
        look("Search, typing", typing: "toast", into: app.searchFields.firstMatch)
        app.terminate()

        openApp()
        Self.open(Self.tab("Shopping"), in: app)
        look("Shopping List, typing", typing: "lemons", into: app.textFields["Add an item"].firstMatch)
        app.terminate()

        openApp()
        Self.open(Self.button("kitchen.addRecipe"), in: app)
        look("Add a recipe, typing", typing: "https://example.com/toast", into: field("addRecipe.link"))
        app.terminate()

        openApp()
        Self.open(Self.button("kitchen.recipe.open"), in: app)
        Self.open({ $0.descendants(matching: .any)["recipeDetail.actions"].firstMatch }, in: app)
        Self.open({ $0.descendants(matching: .any)["recipeDetail.edit"].firstMatch }, in: app)
        look("Recipe editor, typing", typing: " again", into: field("editor.title"))
        app.terminate()

        // Without the fixture kitchen's account, so it opens signed out.
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        guard field("native password sign-in").waitForExistence(timeout: 60) else {
            return XCTFail("the signed-out page never came up, so it was not checked")
        }
        look("Signed out")
        look("Signed out, typing", typing: "chef@example.com", into: field("native sign-in email or username"))
    }

    /// A recipe's ingredients are the same distance apart all the way down: a name that wraps takes the room it needs
    /// rather than eating the space around it. scripts/check-feel.sh gives the fixture recipe a step with one that wraps.
    func testARecipesIngredientsKeepOneRhythm() {
        openApp()
        app.buttons["kitchen.recipe.open"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["recipeDetail.title"].waitForExistence(timeout: 30), "the recipe opened")
        let rows = app.descendants(matching: .any).matching(identifier: "recipeDetail.ingredient")
        let last = rows.matching(NSPredicate(format: "label BEGINSWITH 'olive oil'")).firstMatch
        // A third of a screen at a time, so the list isn't flung past.
        for _ in 0..<12 {
            if last.exists, last.isHittable { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
            Thread.sleep(forTimeInterval: 1)
        }
        Self.keepScreenshot(app, named: "Ingredients")
        let feel = OuroFeel(app)
        feel.expect(feel.rowsKeepRhythm(prefix: "recipeDetail.ingredient"))
    }

    /// Fails the test on a failed result that `record` already wrote under its own name.
    static func judge(_ result: FeelResult, file: StaticString = #filePath, line: UInt = #line) {
        if !result.passed { XCTFail(result.text, file: file, line: line) }
    }

    /// How a screen arrives, which decides whether the snap and settle checks apply.
    enum Arrival {
        /// A push, a sheet or cook mode: its texts move in, so they must travel (no snap) and settle.
        case travels
        /// A tab, or a link that switches tabs: it appears at once, as a tab does.
        case appears
        /// A recipe page, which zooms out of its cover (`navigationTransition(.zoom)`): its texts fade in place, and the
        /// recorder sees an element's frame, not its opacity, so a snap or a settle cannot be told from a fade.
        case zooms
        /// A page fetched as it opens (a chef's page): it travels in on its loading state and crossfades to the page
        /// once it arrives (`ArrivingFromLoading`), so its texts appear in place, as a fade the recorder cannot see.
        case loads
    }

    /// A screen a cook lands on: where it opens from, the control that opens it, and how it arrives.
    struct Landing {
        let name: String
        let parent: (XCUIApplication) -> Void
        let door: (XCUIApplication) -> XCUIElement?
        var arrival = Arrival.travels
        var anchors: [String] = []
        /// A button only this screen has, for one whose way in can be in the More menu: that tap doesn't wait for the page.
        var landmark: String?
    }

    static func button(_ key: String) -> (XCUIApplication) -> XCUIElement? { { $0.buttons[key].firstMatch } }

    static let chefs = inBar("kitchen.chefs", "Chefs")
    static let account = inBar("kitchen.account", "Account and settings", "Settings")
    static let chefsLandmark = "chefs.chef.row"
    static let accountLandmark = "settings.about.fontLicences"

    /// Opens Chefs, or Account and settings, on the way to something else, and waits for the page itself: a tap in the
    /// More menu doesn't, and a walk that started early would read the kitchen or the menu under the page's name.
    static func openChefs(_ app: XCUIApplication) {
        open(chefs, in: app)
        _ = landed(on: "Chefs", landmark: chefsLandmark, in: app)
    }

    static func openAccount(_ app: XCUIApplication) {
        open(account, in: app)
        _ = landed(on: "Account and settings", landmark: accountLandmark, in: app)
    }

    /// A button of the kitchen's bar. An iPhone Duo folded shut hasn't room for all of them, so iOS puts the last ones in
    /// a More menu, which this opens.
    static func inBar(_ key: String, _ labels: String...) -> (XCUIApplication) -> XCUIElement? {
        { app in
            let button = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN %@", key, labels)).firstMatch
            let more = app.buttons["BottomOverflowBarButtonItem"].firstMatch
            if !button.waitForExistence(timeout: 5), more.exists {
                OuroFeel(app).tap(more)
                pickedFromMore = button
            }
            return button
        }
    }

    /// The button ``inBar(_:_:)`` last opened the More menu for.
    private static var pickedFromMore: XCUIElement?

    /// Taps a screen's way in. From the More menu it goes through Ouro Feel, because XCTest's own tap waits a whole minute
    /// there for animations that never end (ourostack/ouro-ui-apple#640). Anywhere else that wait is wanted: it lets the
    /// page land on a busy Mac.
    static func tap(_ door: XCUIElement, in app: XCUIApplication) {
        if door === pickedFromMore { OuroFeel(app).tap(door) } else { door.tap() }
    }

    /// Whether the screen's landmark came up. If not, it fails the test, so the screen under it is never judged in its place.
    static func landed(on screen: Landing, in app: XCUIApplication) -> Bool {
        guard let landmark = screen.landmark else { return true }
        return landed(on: screen.name, landmark: landmark, in: app)
    }

    static func landed(on name: String, landmark: String, in app: XCUIApplication) -> Bool {
        if app.buttons[landmark].firstMatch.waitForExistence(timeout: 60) { return true }
        XCTFail("\(name): it didn't open within a minute, so it was not checked")
        return false
    }

    static func tab(_ title: String) -> (XCUIApplication) -> XCUIElement? { { ShellNavigationDriver(app: $0).tab(title) } }

    static func tapTab(_ title: String) -> (XCUIApplication) -> Void { { open(tab(title), in: $0) } }

    static func open(_ door: (XCUIApplication) -> XCUIElement?, in app: XCUIApplication) {
        if let button = door(app), button.waitForExistence(timeout: 30) { tap(button, in: app) }
        Thread.sleep(forTimeInterval: 1)
    }

    static func then(_ steps: ((XCUIApplication) -> Void)...) -> (XCUIApplication) -> Void {
        { app in steps.forEach { $0(app) } }
    }

    /// Every screen a cook lands on from the kitchen, each tab, Chefs and Account: 18.
    static var everyLanding: [Landing] {
        let kitchen: (XCUIApplication) -> Void = { _ in }
        let cookbooks: (XCUIApplication) -> Void = { open(button("kitchen.cookbooks.seeAll"), in: $0) }
        let searchToast: (XCUIApplication) -> Void = { app in
            let field = app.searchFields.firstMatch
            if field.waitForExistence(timeout: 30) { field.tap(); field.typeText("toast\n") }
            Thread.sleep(forTimeInterval: 1.5)
        }
        let firstCookbook: (XCUIApplication) -> XCUIElement? = { app in
            app.descendants(matching: .any)["cookbookShelf"].buttons
                .matching(NSPredicate(format: "NOT (label ENDSWITH ', 0 recipes')")).firstMatch
        }
        let firstNumberedRecipe: (XCUIApplication) -> XCUIElement? = { app in
            app.buttons.matching(NSPredicate(format: "label MATCHES '^[0-9]+\\. .*'")).firstMatch
        }
        return [
            Landing(name: "Recipes tab", parent: kitchen, door: tab("Recipes"), arrival: .appears),
            Landing(name: "Plan tab", parent: kitchen, door: tab("Plan"), arrival: .appears),
            // See all switches to the Recipes tab, on its Cookbooks page.
            Landing(name: "Cookbooks", parent: kitchen, door: button("kitchen.cookbooks.seeAll"), arrival: .appears),
            Landing(name: "Shopping List tab", parent: kitchen, door: tab("Shopping"), arrival: .appears),
            Landing(name: "Search tab", parent: kitchen, door: tab("Search"), arrival: .appears),
            Landing(name: "Kitchen tab", parent: tapTab("Recipes"), door: tab("Kitchen"), arrival: .appears),
            Landing(name: "Recipe", parent: kitchen, door: button("kitchen.recipe.open"), arrival: .zooms,
                    anchors: ["recipeDetail.title"]),
            // See all switches to the Recipes tab, so it appears as a tab does rather than travelling in.
            Landing(name: "All recipes", parent: kitchen, door: button("kitchen.recipes.seeAll"), arrival: .appears),
            // Everyone's recipes: the fixture kitchen's recipes are another chef's, so Mine and Saved are empty there.
            // The fixture chef owns the fixture recipes in these checks (check-feel.sh), so the Recipes tab lists them
            // without the network.
            Landing(name: "Recipe from Recipes", parent: tapTab("Recipes"),
                    door: { $0.descendants(matching: .any)["recipes.row"].firstMatch }, arrival: .zooms,
                    anchors: ["recipeDetail.title"]),
            Landing(name: "Cookbook", parent: cookbooks, door: firstCookbook),
            Landing(name: "Recipe in a cookbook", parent: then(cookbooks, { app in
                if let book = firstCookbook(app), book.waitForExistence(timeout: 30) { book.tap() }
                Thread.sleep(forTimeInterval: 1)
            }), door: firstNumberedRecipe, arrival: .zooms, anchors: ["recipeDetail.title"]),
            Landing(name: "Chefs", parent: kitchen, door: chefs, landmark: chefsLandmark),
            Landing(name: "Chef", parent: openChefs, door: button("chefs.chef.row"), arrival: .loads),
            Landing(name: "Search result", parent: then(tapTab("Search"), searchToast), door: button("search.result"),
                    arrival: .zooms, anchors: ["recipeDetail.title"]),
            Landing(name: "Cook mode", parent: kitchen, door: button("kitchen.recipe.cook")),
            Landing(name: "Account and settings", parent: kitchen, door: account, landmark: accountLandmark),
            Landing(name: "Add a recipe", parent: kitchen, door: button("kitchen.addRecipe")),
            Landing(name: "Add from recipe", parent: tapTab("Shopping"), door: button("Add from recipe")),
        ]
    }

    /// Every label on screen, top to bottom, each marked whether it is a text of its own: a static text that is not
    /// part of a button or a link (the app's recorder finds an element by its own label, and a button's text has none).
    static func texts(_ app: XCUIApplication) -> [(label: String, y: CGFloat, own: Bool)] {
        guard let root = try? app.snapshot() else { return [] }
        var found: [(String, CGFloat, Bool)] = []
        var stack: [(XCUIElementSnapshot, Bool)] = [(root, false)]
        let window = root.frame
        while let (node, inControl) = stack.popLast() {
            let control = inControl || node.elementType == .button || node.elementType == .link
            stack.append(contentsOf: node.children.map { ($0, control) })
            guard !node.label.isEmpty, node.frame.width > 0, node.frame.height > 0, window.intersects(node.frame) else { continue }
            found.append((node.label, node.frame.minY, node.elementType == .staticText && !inControl))
        }
        return found.sorted { $0.1 < $1.1 }
    }

    /// Keeps what the screen looked like when its anchors were chosen, beside the reports.
    static func keepScreenshot(_ app: XCUIApplication, named name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "landing-\(name)"
        attachment.lifetime = .keepAlways
        XCTContext.runActivity(named: "Landed on \(name)") { $0.add(attachment) }
        if let dir = ProcessInfo.processInfo.environment["OURO_FEEL_REPORT_DIR"], !dir.isEmpty {
            let slug = name.lowercased().replacingOccurrences(of: " ", with: "-")
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("landing-\(slug).png"))
        }
    }

    /// Up to three texts of its own near the top of the screen now whose words were nowhere on the screen before (not
    /// even as a tab's name), each shown once (a label shown twice on purpose would read as a double draw) and short
    /// enough to be a title rather than a paragraph.
    static func newTexts(_ app: XCUIApplication, before: [(label: String, y: CGFloat, own: Bool)]) -> [String] {
        let old = Set(before.map(\.label))
        let now = texts(app)
        let counts = Dictionary(now.map { ($0.label, 1) }, uniquingKeysWith: +)
        var picked: [String] = []
        for text in now where text.own && !old.contains(text.label) && counts[text.label] == 1 && text.label.count <= 60 {
            picked.append(text.label)
            if picked.count == 3 { break }
        }
        return picked
    }

    /// On iPad in portrait the library sidebar is an overlay: picking a section closes it, and so does a tap beside
    /// it (jank item 8: it stayed open).
    func testTheSidebarClosesOncePicked() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "The sidebar is an overlay only on iPad.")
        openApp()
        let feel = OuroFeel(app)
        let open = FeelOverlay("library sidebar", overlay: "sidebar.addRecipe", pick: "Saved Recipes") { app in
            let toggle = app.buttons.matching(NSPredicate(format: "label == 'Show Sidebar' OR identifier == 'ToggleSidebar'")).firstMatch
            if toggle.waitForExistence(timeout: 30) { toggle.tap() }
        }
        feel.expect(feel.overlays([open]))
    }
}
