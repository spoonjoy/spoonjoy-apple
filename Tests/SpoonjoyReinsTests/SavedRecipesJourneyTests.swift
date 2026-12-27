import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Saved, headless: the Recipes tab's Saved list holds what the website's Saved page holds, a recipe's page keeps it in
/// Saved or takes it out, and both work without a connection and against a server from before Saved had an API.
@MainActor
@Suite("SavedRecipesJourney", .serialized)
struct SavedRecipesJourney {
    static let jules = SpoonjoyJourneyKitchen.Chef(id: "chef_jules", username: "jules")
    static let mine = "recipe_saved_mine"
    static let soup = "recipe_saved_soup"
    static let tart = "recipe_saved_tart"
    static let stew = "recipe_saved_stew"

    /// The stew is in the cook's own cookbook; the soup and the tart are only on the server's Saved, or nowhere yet.
    static var kitchen: SpoonjoyJourneyKitchen {
        func recipe(_ id: String, _ title: String, chef: SpoonjoyJourneyKitchen.Chef = jules) -> SpoonjoyJourneyKitchen.RecipeSpec {
            .init(id, title, chef: chef, steps: [.init("step_\(id)", title: "Cook", "Cook it.")])
        }
        return SpoonjoyJourneyKitchen(
            recipes: [recipe(mine, "My Toast", chef: .me), recipe(soup, "Jules Soup"), recipe(tart, "Jules Tart"), recipe(stew, "Jules Stew")],
            cookbooks: [.init("cookbook_saved", "Winter", recipeIDs: [stew])]
        )
    }

    static func api(saved: [String] = [], hasSaved: Bool = true) throws -> SpoonjoyFakeAPI {
        SpoonjoyFakeAPI(recipes: try kitchen.recipeValues(), saved: saved, inCookbooks: [stew: ["cookbook_saved"]], hasSaved: hasSaved)
    }

    private func openSaved(_ app: HeadlessApp, expecting titles: [String]) async throws {
        app.shell.navigate(to: .recipes)
        try await app.journey.expect("recipes")
        try await app.journey.do("chooseScope", ["scope": "saved"], until: { $0.state["scope"] == "saved" && $0.state["rows"]?.arrayValue?.compactMap { $0["title"]?.stringValue } == titles })
    }

    private func open(_ recipeID: String, in app: HeadlessApp, inSaved: ReinsValue) async throws {
        app.shell.openLink(try #require(URL(string: "spoonjoy://recipes/\(recipeID)")))
        try await app.journey.expect("recipe", describing: "the page of \(recipeID)") { $0.state["id"] == .string(recipeID) && $0.state["inSaved"] == inSaved }
    }

    @Test("Saved lists what is kept in Saved or in a cookbook, last saved first, and follows a save made elsewhere")
    func testSavedListsWhatTheServerHolds() async throws {
        try await headless {
            let api = try Self.api(saved: [Self.soup])
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: .online(api))
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew"])

            await api.keepInSaved(Self.tart)
            try await app.relaunch()
            try await openSaved(app, expecting: ["Jules Tart", "Jules Soup", "Jules Stew"])

            // The list is still there with no connection.
            await api.setOffline(true)
            try await app.relaunch()
            try await openSaved(app, expecting: ["Jules Tart", "Jules Soup", "Jules Stew"])
        }
    }

    @Test("a recipe is kept in Saved and taken out again from its page")
    func testKeepAndTakeOutOnline() async throws {
        try await headless {
            let api = try Self.api()
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: .online(api))
            try await open(Self.soup, in: app, inSaved: false)
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == true })
            #expect(await api.saved == [Self.soup])
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew"])

            // Taking the stew out of Saved leaves it in its cookbook, so it stays in the list.
            try await open(Self.stew, in: app, inSaved: false)
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == true })
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == false })
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew"])

            try await open(Self.soup, in: app, inSaved: true)
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == false })
            #expect(await api.saved == [])
            try await openSaved(app, expecting: ["Jules Stew"])

            // The cook's own recipe is already in their kitchen, as on the website.
            try await open(Self.mine, in: app, inSaved: .null)
            #expect(!app.screen.actionNames.contains("setInSaved"))
        }
    }

    @Test("a save made without a connection shows at once, survives a relaunch, and is sent when the connection is back")
    func testKeepOffline() async throws {
        try await headless {
            let api = try Self.api(saved: [Self.tart])
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: .online(api))
            await api.setOffline(true)
            try await open(Self.soup, in: app, inSaved: false)
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == true })
            try await open(Self.tart, in: app, inSaved: true)
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == false })
            #expect(await api.saved == [Self.tart], "nothing reached the server")

            try await app.relaunch()
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew"])

            await api.setOffline(false)
            try await app.relaunch()
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew"])
            #expect(await api.saved == [Self.soup])
            #expect(app.shell.content.queuedMutations.isEmpty)
        }
    }

    @Test("a server from before Saved had an API keeps the list of what the cook's cookbooks hold, and offers no Saved")
    func testOlderServer() async throws {
        try await headless {
            let api = try Self.api(hasSaved: false)
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: .online(api))
            try await openSaved(app, expecting: ["Jules Stew"])
            try await open(Self.soup, in: app, inSaved: .null)
            #expect(!app.screen.actionNames.contains("setInSaved"))
        }
    }

    @Test("Saved goes back to the cookbooks' recipes when the server stops having Saved")
    func testServerWithoutSavedDropsTheList() async throws {
        try await headless {
            let api = try Self.api(saved: [Self.soup])
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: .online(api))
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew"])
            await api.removeSaved()
            try await app.relaunch()
            try await openSaved(app, expecting: ["Jules Stew"])
        }
    }

    @Test("a waiting save of a recipe its cook then deletes is finished, and leaves Saved")
    func testSaveOfDeletedRecipe() async throws {
        try await headless {
            let api = try Self.api()
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: .online(api))
            await api.setOffline(true)
            try await open(Self.soup, in: app, inSaved: false)
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == true })
            await api.delete(Self.soup)
            await api.setOffline(false)
            try await app.relaunch()
            try await openSaved(app, expecting: ["Jules Stew"])
            #expect(app.shell.content.queuedMutations.isEmpty)
        }
    }

    @Test("a save the server turns down is reported, keeps nothing, and can be tried again")
    func testSaveTurnedDown() async throws {
        try await headless {
            let api = try Self.api()
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: .online(api))
            try await open(Self.soup, in: app, inSaved: false)
            await api.delete(Self.soup)
            let refusal = await #expect(throws: ReinsJourneyFailure.self) { try await app.journey.do("setInSaved") }
            #expect(refusal?.waitedFor == "do setInSaved to run", "the save itself is refused, not left waiting")
            try await app.journey.expect("recipe", describing: "the soup, still not saved") { $0.state["inSaved"] == false }
            #expect(app.screen.actionNames.contains("setInSaved"))
            #expect(app.shell.content.queuedMutations.isEmpty)
        }
    }

    @Test("a save made while an older answer is on its way stays in the list")
    func testSaveDuringRefresh() async throws {
        try await headless {
            let api = try Self.api()
            let gate = Gate()
            var fixtures = SpoonjoyReinsFixtures.online(api)
            let fetch = try #require(fixtures.savedRecipesFetch)
            fixtures.savedRecipesFetch = { configuration, version in
                let answer = try await fetch(configuration, version)
                try await gate.pass()
                return answer
            }
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: fixtures)
            try await open(Self.soup, in: app, inSaved: false)
            // Something changed on the website, so the answer held back is a new list, without the save about to be made.
            await api.keepInSaved(Self.tart)
            await gate.close()
            let first = Task { try await app.shell.store.bootstrap() }
            await gate.waitUntilHeld()
            let save = Task { try await app.journey.do("setInSaved") }
            while await api.saved.first != Self.soup || app.shell.content.savedRecipes?.recipe(id: Self.soup) == nil {
                try await Task.sleep(for: .milliseconds(5))
            }
            await gate.open()
            _ = try await first.value
            _ = try await save.value
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew"])
        }
    }
}

/// Holds an answer on its way until the test lets it through. Reads after that fail, so none can put the list right.
private actor Gate {
    private var isClosed = false
    private var isDown = false
    private var held: [CheckedContinuation<Void, Never>] = []

    func close() { isClosed = true }

    func open() {
        isClosed = false
        isDown = true
        held.forEach { $0.resume() }
        held = []
    }

    func pass() async throws {
        if isDown { throw URLError(.notConnectedToInternet) }
        if isClosed { await withCheckedContinuation { held.append($0) } }
    }

    func waitUntilHeld() async {
        while held.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
    }
}
