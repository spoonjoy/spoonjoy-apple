import OuroFeel
import OuroFeelCore
import XCTest

/// Spoonjoy says only what it knows (Ouro Feel's `saysOnlyWhatItKnows`): while an answer from the server is still on its way,
/// no page says something the answer then takes back. The pages are read before and after the answers, on a first launch and on
/// one that remembers the last. `scripts/check-feel.sh` runs it; anywhere else it skips.
///
/// It reports what it finds and fails only when it couldn't look: whoever reads the report and its pictures says which are real.
@MainActor
final class FeelKnownUITests: XCTestCase {
    private var app: XCUIApplication!
    private let server = HeldAnswersServer()
    private var address = ""

    private typealias Page = (name: String, steps: [(XCUIApplication) -> XCUIElement?], typed: String?, itsOwn: String)

    /// Every page that shows something from the server, each with what opens it from the kitchen and what only it has, so that a
    /// tap that missed never reads another page by this one's name.
    private static let pages: [Page] = [
        ("Kitchen", [], nil, "identifier == 'kitchen.root'"),
        ("Recipes", [FeelUITests.tab("Recipes")], nil, "selected == true AND label == 'Mine'"),
        ("Saved recipes", [FeelUITests.tab("Recipes"), recipesPage("Saved")], nil, "selected == true AND label == 'Saved'"),
        ("Everyone's recipes", [FeelUITests.tab("Recipes"), recipesPage("Everyone")], nil, "selected == true AND label == 'Everyone'"),
        ("Cookbooks", [FeelUITests.tab("Recipes"), recipesPage("Cookbooks")], nil, "selected == true AND label == 'Cookbooks'"),
        ("Cookbook", [FeelUITests.tab("Recipes"), recipesPage("Cookbooks"), { $0.descendants(matching: .any)["cookbookShelf"].buttons.firstMatch }], nil, "identifier == 'CookbookDetailHero'"),
        ("Plan", [FeelUITests.tab("Plan")], nil, "identifier == 'plan.root'"),
        ("Shopping", [FeelUITests.tab("Shopping")], nil, "identifier == 'shopping.segments'"),
        ("Search", [FeelUITests.tab("Search")], nil, "identifier == 'search.scopes'"),
        ("Search results", [FeelUITests.tab("Search")], "lemon\n", "label == 'Results for lemon'"),
        ("Recipe", [FeelUITests.button("kitchen.recipe.open")], nil, "identifier == 'recipeDetail.title'"),
        ("Chefs", [FeelUITests.chefs], nil, "identifier == 'chefs.chef.row' OR label IN {'Loading chefs', 'No fellow chefs yet'}"),
        ("Account and settings", [FeelUITests.account], nil, "identifier == 'settings.about.fontLicences'"),
    ]

    private static func recipesPage(_ title: String) -> (XCUIApplication) -> XCUIElement? {
        { $0.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch }
    }

    override func setUp() async throws {
        try await super.setUp()
        let environment = ProcessInfo.processInfo.environment
        guard environment[FeelUITests.fixtureVariable] == "1", let recordings = environment["SPOONJOY_API_RECORDINGS"] else {
            throw XCTSkip("Needs the recorded answers; run scripts/check-feel.sh.")
        }
        continueAfterFailure = true
        address = try server.start(recordings: URL(fileURLWithPath: recordings))
    }

    override func tearDown() async throws {
        app?.terminate()
        app = nil
        server.stop()
        try await super.tearDown()
    }

    /// From the launch itself to the kitchen, then each page with the kitchen in and every other answer still on its way.
    func testItSaysOnlyWhatItKnowsOnAFirstLaunch() {
        server.hold()
        launch(afresh: true)
        XCTAssertTrue(app.staticTexts["Spoonjoy"].firstMatch.waitForExistence(timeout: 60), "the app never came up, so its launch was not checked")
        check("Launch", when: "a first launch") { [app] in app!.descendants(matching: .any)["kitchen.root"].waitForExistence(timeout: 60) }
        app.terminate()
        for page in Self.pages {
            server.hold(except: ["/api/v1/me/sync"])
            launch(afresh: true)
            look(at: page, when: "a first launch")
        }
        XCTAssertEqual(server.unanswered, [], "the app asked for these and nothing is recorded, so what it showed then isn't what a cook sees")
    }

    /// Each page as the last launch left it, with every answer still on its way.
    func testItSaysOnlyWhatItKnowsOnARememberedLaunch() {
        server.release()
        launch(afresh: true)
        XCTAssertTrue(app.descendants(matching: .any)["kitchen.root"].waitForExistence(timeout: 90), "the first launch never reached the kitchen, so there is nothing to remember")
        Thread.sleep(forTimeInterval: 5)
        app.terminate()
        for page in Self.pages {
            server.hold()
            launch(afresh: false)
            look(at: page, when: "a remembered launch")
        }
        XCTAssertEqual(server.unanswered, [], "the app asked for these and nothing is recorded, so what it showed then isn't what a cook sees")
    }

    private func look(at page: Page, when: String) {
        defer { app.terminate() }
        guard app.descendants(matching: .any)["kitchen.root"].waitForExistence(timeout: 60) else {
            return XCTFail("\(page.name), on \(when): the kitchen never came up, so it was not checked")
        }
        for step in page.steps {
            guard let door = step(app), door.waitForExistence(timeout: 30) else {
                FeelUITests.keepScreenshot(app, named: "No way in to \(page.name), \(when)")
                return XCTFail("\(page.name), on \(when): its way in never came up, so it was not checked")
            }
            FeelUITests.tap(door, in: app)
            Thread.sleep(forTimeInterval: 1)
        }
        if let typed = page.typed {
            let field = app.searchFields.firstMatch
            guard field.waitForExistence(timeout: 30) else {
                return XCTFail("\(page.name), on \(when): its field never came up, so it was not checked")
            }
            field.tap()
            field.typeText(typed)
            Thread.sleep(forTimeInterval: 1.5)
        }
        guard app.descendants(matching: .any).matching(NSPredicate(format: page.itsOwn)).firstMatch.waitForExistence(timeout: 30) else {
            FeelUITests.keepScreenshot(app, named: "Not \(page.name), \(when)")
            return XCTFail("\(page.name), on \(when): it didn't open, so it was not checked")
        }
        check(page.name, when: when)
    }

    /// Reads the page, lets the answers in and reads it again. They are in when the app has had each one and asks for no more.
    private func check(_ page: String, when: String, until arrived: () -> Bool = { true }) {
        XCTContext.runActivity(named: "\(page), on \(when)") { _ in
            if page == "Everyone's recipes" {
                // The list shown before this one can lend it rows the answer has too, and then nothing is taken back.
                let loading = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Loading recipes"))
                XCTAssertTrue(loading.firstMatch.exists, "Everyone's Recipes, on \(when), lists recipes before the server has said which there are")
            }
            let feel = OuroFeel(app)
            let known = feel.record(feel.saysOnlyWhatItKnows(when: "\(when), \(page)") {
                FeelUITests.keepScreenshot(app, named: "\(page), \(when), 1 before the answers")
                server.release()
                return arrived() && server.heldAndThenAnswered(within: 45)
            }, name: "says only what it knows, \(when), \(page)")
            FeelUITests.keepScreenshot(app, named: "\(page), \(when), 2 after them")
            let asked = server.takeLog().joined(separator: "\n")
            XCTContext.runActivity(named: "What the app asked") { $0.add(XCTAttachment(string: asked)) }
            // A page that never asks says the same before and after, and may be wrong both times.
            if let question = ["Chefs": "GET /api/v1/me/chefs", "Search results": "GET /api/v1/search"][page] {
                XCTAssertTrue(asked.contains(question), "\(page), on \(when), never asked the server\n\(asked)")
            }
            XCTAssertFalse(known.findings.contains(where: \.unchecked), "\(known.text)\n\(asked)")
            print("FEEL: \(page), on \(when), says only what it knows: \(known.text)\nFEEL asked:\n\(asked)")
        }
    }

    private func launch(afresh: Bool) {
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchEnvironment = [
            "SPOONJOY_API_BASE_URL": address,
            "SPOONJOY_SCREENSHOT_AUTH": "1",
            "SPOONJOY_SCREENSHOT_ACCOUNT_ID": HeldAnswersServer.accountID,
            "SPOONJOY_LAUNCH_ON_KITCHEN": "1",
        ]
        if afresh { app.launchEnvironment["SPOONJOY_JOURNEY_RESET_STATE"] = "1" }
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }
}
