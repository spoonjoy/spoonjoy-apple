import OuroFeel
import OuroFeelCore
import UIKit
import XCTest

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
    private func openApp() {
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
        XCTAssertTrue(app.descendants(matching: .any)["kitchen.root"].waitForExistence(timeout: 60), "the kitchen opened")
    }

    override func tearDown() async throws {
        try await super.tearDown()
        await MainActor.run {
            app?.terminate()
            app = nil
        }
    }

    /// Every screen one tap from Chefs (each chef's page, and the rest) has a visible way back and a gesture back
    /// (jank item 7: a chef page had neither).
    func testTheWayBackFromChefs() {
        openApp()
        let chefs = FeelEntry("Chefs") { Self.open(Self.chefs, in: $0) }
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
            + [FeelEntry("Cookbooks") { open(button("kitchen.cookbooks.seeAll"), in: $0) }, FeelEntry("Chefs") { open(chefs, in: $0) }, FeelEntry("Account and settings") { open(account, in: $0) }]
    }

    /// What a walk of the whole app taps: rows, links and buttons, but nothing that deletes, signs out, pays or sends
    /// (``FeelFollow/dangerous``), nor anything that saves or creates, so the fixture kitchen stays as seeded.
    static let follow = FeelFollow(
        types: [.cell, .link, .button],
        avoid: FeelFollow.dangerous + ["save", "create", "import", "upload", "camera", "photo", "invite", "rotate", "revoke"]
    )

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
            door.tap()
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
                again.tap()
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
        for screen in Self.everyScreen {
            openApp()
            screen.parent(app)
            if screen.name != "Kitchen" {
                guard let door = wayIn(to: screen) else {
                    XCTFail("\(screen.name): its way in was not on screen, so it was not checked")
                    continue
                }
                door.tap()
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

    /// No screen a cook lands on slides under a finger in a direction it doesn't scroll, or holds anything wider than
    /// itself; and where the tab bar shows, the page runs underneath it and its last line still comes clear of it.
    func testEveryScreenHoldsItsCanvas() {
        // FEEL_LANDING_ONLY narrows this one too.
        let only = Set((ProcessInfo.processInfo.environment["FEEL_LANDING_ONLY"] ?? "").split(separator: ",").map(String.init))
        let unknown = only.subtracting(Self.everyScreen.map(\.name))
        XCTAssertTrue(unknown.isEmpty, "FEEL_LANDING_ONLY names no such screen: \(unknown.sorted())")
        for screen in Self.everyScreen where only.isEmpty || only.contains(screen.name) {
            openApp()
            screen.parent(app)
            if screen.name != "Kitchen" {
                guard let door = wayIn(to: screen) else {
                    XCTFail("\(screen.name): its way in was not on screen, so it was not checked")
                    continue
                }
                door.tap()
            }
            guard ShellNavigationDriver(app: app).waitUntil(20, { screen.opened(app) }) else {
                Self.keepScreenshot(app, named: "\(screen.name) did not open")
                XCTFail("\(screen.name): it did not open, so it was not checked")
                app.terminate()
                continue
            }
            Thread.sleep(forTimeInterval: 2.5)
            let feel = OuroFeel(app)
            // The bar and not its tabs, because a page's title can read the same as a tab. Cook mode and a sheet cover it,
            // though accessibility still lists it, so there is nothing to float there.
            let bar = app.tabBars.firstMatch
            let showsTheTabBar = !Self.coversTheTabBar.contains(screen.name)
            if showsTheTabBar, !bar.exists {
                XCTFail("\(screen.name): no tab bar was found, so whether the page runs under it was not checked")
            }
            let tabBar = showsTheTabBar && bar.exists ? [bar.identifier, bar.label].first { !$0.isEmpty } ?? "Tab Bar" : nil
            let toEnd: ((OuroFeel) -> Void)? = screen.name == "Account and settings" ? { Self.toTheEndOfAccount($0) } : nil
            XCTContext.runActivity(named: screen.name) { _ in
                // Cook mode's page turns sideways to the next step, and a long step scrolls up and down in it.
                let held = feel.viewportHolds(scrolling: ["cook.page": .both], poses: [.current])
                feel.expect(held)
                if screen.name == "Cook mode" {
                    // It scrolls both ways, so Feel has no direction to drag it in and would pass having tried nothing.
                    cookModeHoldsItsBar()
                } else if held.passed, held.measures["drags", default: 0] < 1 {
                    XCTFail("\(screen.name): nothing was dragged, so whether it slides was not checked")
                }
                if let tabBar {
                    feel.expect(feel.chromeFloats([tabBar], toEnd: toEnd))
                }
            }
            app.terminate()
        }
    }

    private static let coversTheTabBar: Set<String> = ["Cook mode", "Add a recipe", "Add from recipe", "Font licences"]

    /// Cook mode's bar stays where it is, with the finger down and after it lifts, while its page is pulled past its top,
    /// scrolls up, turns to the next step and turns back; and each page comes to rest where the last one was, not part way between two.
    /// scripts/check-feel.sh gives the recipe two steps.
    private func cookModeHoldsItsBar() {
        let find = { (identifier: String) in self.app.descendants(matching: .any)[identifier].firstMatch }
        let bar = ["cook.close", "cook.segments", "cook.more"]
        for identifier in bar + ["cook.page", "cook.step.text"] where !find(identifier).exists {
            XCTFail("Cook mode: \(identifier) was not on screen, so whether it holds still was not checked")
            return
        }
        let before = bar.map { find($0).frame }, pageLeft = find("cook.page").frame.minX
        // Pulled down, the page is out of place only while it's held, so that is what shows a finger was down; scrolled up,
        // it stays there. The pull starts below where one closes Cook mode.
        for (way, from, to, step) in [("down", CGVector(dx: 0.5, dy: 0.4), CGVector(dx: 0.5, dy: 0.75), "Step 1 of 2"),
                                      ("up", CGVector(dx: 0.5, dy: 0.7), CGVector(dx: 0.5, dy: 0.4), "Step 1 of 2"),
                                      ("to the next step", CGVector(dx: 0.8, dy: 0.5), CGVector(dx: 0.2, dy: 0.5), "Step 2 of 2"),
                                      ("back a step", CGVector(dx: 0.2, dy: 0.5), CGVector(dx: 0.8, dy: 0.5), "Step 1 of 2")] {
            // The page itself moves sideways; up and down, it stays and its words move in it.
            let moving = ["up", "down"].contains(way) ? "cook.step.text" : "cook.page"
            let start = find(moving).frame
            let watch = DragWatch(app: app, moving: moving, still: bar)
            // One look takes a second or more on a hosted Mac, and has to fit while the finger is down.
            watch.during {
                app.coordinate(withNormalizedOffset: from)
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: to),
                           withVelocity: .slow, thenHoldForDuration: 5)
            }
            Thread.sleep(forTimeInterval: 1.5)
            guard find("cook.segments").exists, find("cook.segments").label == step, find("cook.page").exists else {
                Self.keepScreenshot(app, named: "Cook mode after a drag \(way)")
                XCTFail("Cook mode: after a drag \(way) it was not on \(step), so whether it holds still was not checked")
                return
            }
            let underTheFinger = watch.looks.filter { look in
                look.moving.allSatisfy { now in
                    switch way {
                    case "up": now.minY < start.minY - 40
                    case "down": now.minY > start.minY + 40
                    default: abs(now.minX - start.minX) > 40
                    }
                }
            }
            XCTAssertFalse(underTheFinger.isEmpty,
                           "Cook mode: a drag \(way) was never seen moving the page, so whether its bar holds still was not checked")
            if way == "up" {
                XCTAssertLessThan(find(moving).frame.minY, start.minY - 40, "Cook mode: a drag up did not scroll its page")
            }
            for (index, identifier) in bar.enumerated() {
                let was = before[index]
                for (when, now) in underTheFinger.map({ ("during it", $0.still[index]) })
                    + [("once it was over", find(identifier).frame)] {
                    guard let now else {
                        XCTFail("Cook mode: a drag \(way) took \(identifier) off the screen")
                        continue
                    }
                    XCTAssertEqual(now.minX, was.minX, accuracy: 1, "Cook mode: a drag \(way) moved \(identifier) sideways \(when)")
                    XCTAssertEqual(now.minY, was.minY, accuracy: 1, "Cook mode: a drag \(way) moved \(identifier) up or down \(when)")
                }
            }
            XCTAssertEqual(find("cook.page").frame.minX, pageLeft, accuracy: 1,
                           "Cook mode: after a drag \(way) its page rests to one side")
        }
        Self.keepScreenshot(app, named: "Cook mode after its drags")
    }

    /// Reads where things are while a finger is down: XCUITest's drag keeps the main run loop turning, so a timer still
    /// fires. Ouro Feel's own drag does the same.
    @MainActor private final class DragWatch {
        /// What moves, before and after the rest was read, and the rest; nil is something that was not on screen.
        struct Look { let moving: [CGRect]; let still: [CGRect?] }
        private(set) var looks: [Look] = []
        private let app: XCUIApplication, moving: String, still: [String]
        private var busy = false

        init(app: XCUIApplication, moving: String, still: [String]) {
            (self.app, self.moving, self.still) = (app, moving, still)
        }

        func during(_ drag: () -> Void) {
            let timer = Timer(timeInterval: 0.1, repeats: true) { _ in
                MainActor.assumeIsolated { self.look() }
            }
            RunLoop.main.add(timer, forMode: .common)
            drag()
            timer.invalidate()
        }

        private func look() {
            guard !busy else { return }
            busy = true
            defer { busy = false }
            guard let first = frame(moving) else { return }
            let held = still.map { frame($0) }
            guard let last = frame(moving) else { return }
            looks.append(Look(moving: [first, last], still: held))
        }

        private func frame(_ identifier: String) -> CGRect? {
            (try? app.descendants(matching: .any)[identifier].firstMatch.snapshot())?.frame
        }
    }

    /// Account and settings is longer than the 15 swipes Ouro Feel gives a page, so this swipes until a swipe no
    /// longer moves it. It watches Font licences, near the end: the page moves as one, so once that row stops, the rest has.
    private static func toTheEndOfAccount(_ feel: OuroFeel) {
        let row = feel.app.descendants(matching: .any)["settings.about.fontLicences"].firstMatch
        var before: CGRect?
        for _ in 0..<40 {
            feel.app.swipeUp()
            Thread.sleep(forTimeInterval: 0.6)
            let now = row.exists ? row.frame : nil
            if let now, now == before { return }
            before = now
        }
        XCTFail("Account and settings: 40 swipes did not reach its end, so its last line was not checked against the tab bar")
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
        /// Whether it is on screen, told by something that differs from the screen it opens from.
        let opened: (XCUIApplication) -> Bool
        var arrival = Arrival.travels
        var anchors: [String] = []
    }

    static func button(_ key: String) -> (XCUIApplication) -> XCUIElement? { { $0.buttons[key].firstMatch } }

    static func shows(_ identifier: String) -> (XCUIApplication) -> Bool {
        { $0.descendants(matching: .any)[identifier].firstMatch.exists }
    }

    static func onTab(_ title: String) -> (XCUIApplication) -> Bool {
        { app in
            let button = ShellNavigationDriver(app: app).tab(title)
            return button.exists && button.isSelected
        }
    }

    static let chefs = inBar("kitchen.chefs", "Chefs")
    static let account = inBar("kitchen.account", "Account and settings", "Settings")

    /// A button of the kitchen's bar. An iPhone Duo folded shut hasn't room for all of them, so iOS puts the last ones in
    /// a More menu, which this opens.
    static func inBar(_ key: String, _ labels: String...) -> (XCUIApplication) -> XCUIElement? {
        { app in
            let button = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN %@", key, labels)).firstMatch
            let more = app.buttons["BottomOverflowBarButtonItem"].firstMatch
            if !button.waitForExistence(timeout: 5), more.exists { more.tap() }
            return button
        }
    }

    static func tab(_ title: String) -> (XCUIApplication) -> XCUIElement? { { ShellNavigationDriver(app: $0).tab(title) } }

    static func tapTab(_ title: String) -> (XCUIApplication) -> Void { { open(tab(title), in: $0) } }

    static func open(_ door: (XCUIApplication) -> XCUIElement?, in app: XCUIApplication) {
        if let button = door(app), button.waitForExistence(timeout: 30) { button.tap() }
        Thread.sleep(forTimeInterval: 1)
    }

    static func then(_ steps: ((XCUIApplication) -> Void)...) -> (XCUIApplication) -> Void {
        { app in steps.forEach { $0(app) } }
    }

    /// The kitchen, every screen a cook lands on from it, and Font licences: a full-height sheet with its Done in the top
    /// corner, which on a Duo folded shut is the clock's.
    static var everyScreen: [Landing] {
        [Landing(name: "Kitchen", parent: { _ in }, door: { _ in nil }, opened: shows("kitchen.root"))] + everyLanding
            + [Landing(name: "Font licences", parent: { open(account, in: $0) }, door: button("settings.about.fontLicences"),
                       opened: shows("settings.fontLicences"))]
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
            Landing(name: "Recipes tab", parent: kitchen, door: tab("Recipes"), opened: onTab("Recipes"), arrival: .appears),
            Landing(name: "Plan tab", parent: kitchen, door: tab("Plan"), opened: shows("plan.root"), arrival: .appears),
            // See all switches to the Recipes tab, on its Cookbooks page.
            Landing(name: "Cookbooks", parent: kitchen, door: button("kitchen.cookbooks.seeAll"),
                    opened: { onTab("Recipes")($0) && shows("cookbookShelf")($0) }, arrival: .appears),
            Landing(name: "Shopping List tab", parent: kitchen, door: tab("Shopping"), opened: onTab("Shopping"), arrival: .appears),
            Landing(name: "Search tab", parent: kitchen, door: tab("Search"), opened: { $0.searchFields.firstMatch.exists }, arrival: .appears),
            Landing(name: "Kitchen tab", parent: tapTab("Recipes"), door: tab("Kitchen"), opened: shows("kitchen.root"), arrival: .appears),
            Landing(name: "Recipe", parent: kitchen, door: button("kitchen.recipe.open"), opened: shows("recipeDetail.title"), arrival: .zooms,
                    anchors: ["recipeDetail.title"]),
            // See all switches to the Recipes tab, so it appears as a tab does rather than travelling in.
            Landing(name: "All recipes", parent: kitchen, door: button("kitchen.recipes.seeAll"), opened: onTab("Recipes"),
                    arrival: .appears),
            // Everyone's recipes: the fixture kitchen's recipes are another chef's, so Mine and Saved are empty there.
            // The fixture chef owns the fixture recipes in these checks (check-feel.sh), so the Recipes tab lists them
            // without the network.
            Landing(name: "Recipe from Recipes", parent: tapTab("Recipes"),
                    door: { $0.descendants(matching: .any)["recipes.row"].firstMatch }, opened: shows("recipeDetail.title"),
                    arrival: .zooms, anchors: ["recipeDetail.title"]),
            Landing(name: "Cookbook", parent: cookbooks, door: firstCookbook, opened: shows("cookbookContentsIndex")),
            Landing(name: "Recipe in a cookbook", parent: then(cookbooks, { app in
                if let book = firstCookbook(app), book.waitForExistence(timeout: 30) { book.tap() }
                Thread.sleep(forTimeInterval: 1)
            }), door: firstNumberedRecipe, opened: shows("recipeDetail.title"), arrival: .zooms,
                    anchors: ["recipeDetail.title"]),
            Landing(name: "Chefs", parent: kitchen, door: chefs, opened: shows("chefs.chef.row")),
            // The fixture chef's one fellow chef is @ari, whose page comes from the live site. Someone else's loaded page has
            // this menu; the loading page and the one that says it couldn't load don't.
            Landing(name: "Chef", parent: { open(chefs, in: $0) }, door: button("chefs.chef.row"),
                    opened: shows("profile.moderationMenu"), arrival: .loads),
            Landing(name: "Search result", parent: then(tapTab("Search"), searchToast), door: button("search.result"),
                    opened: shows("recipeDetail.title"), arrival: .zooms, anchors: ["recipeDetail.title"]),
            Landing(name: "Cook mode", parent: kitchen, door: button("kitchen.recipe.cook"), opened: shows("cook.close")),
            Landing(name: "Account and settings", parent: kitchen, door: account, opened: shows("settings.about.fontLicences")),
            Landing(name: "Add a recipe", parent: kitchen, door: button("kitchen.addRecipe"), opened: shows("addRecipe.close")),
            Landing(name: "Add from recipe", parent: tapTab("Shopping"), door: button("Add from recipe"),
                    opened: { $0.navigationBars["Add from recipe"].exists }),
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
