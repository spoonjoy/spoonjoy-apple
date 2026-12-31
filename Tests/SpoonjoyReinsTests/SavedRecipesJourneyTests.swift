import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Saved, headless: the Recipes tab's Saved list holds what the website's Saved page holds, though the cookbooks came
/// from account sync without their recipes. While the server's list isn't here, Saved shows what the device knows and
/// says when that isn't all. A recipe's page keeps it in Saved or takes it out, with or without a connection.
@MainActor
@Suite("SavedRecipesJourney", .serialized)
struct SavedRecipesJourney {
    static let jules = SpoonjoyJourneyKitchen.Chef(id: "chef_jules", username: "jules")
    static let mine = "recipe_saved_mine"
    static let soup = "recipe_saved_soup"
    static let tart = "recipe_saved_tart"
    static let stew = "recipe_saved_stew"
    static let notLoaded = "Your saved list hasn't loaded"

    /// The stew and the tart are in the cook's own cookbooks; the soup is in none, and the toast is the cook's own.
    /// `filedSinceSent` recipes were put in a cookbook after this device last had them, so only the cookbook's count tells of
    /// them.
    static func kitchen(filedSinceSent: [String] = [], shelved: Bool = true) -> SpoonjoyJourneyKitchen {
        func recipe(_ id: String, _ title: String, chef: SpoonjoyJourneyKitchen.Chef = jules) -> SpoonjoyJourneyKitchen.RecipeSpec {
            .init(id, title, chef: chef, steps: [.init("step_\(id)", title: "Cook", "Cook it.")])
        }
        return SpoonjoyJourneyKitchen(
            recipes: [recipe(mine, "My Toast", chef: .me), recipe(soup, "Jules Soup"), recipe(tart, "Jules Tart"), recipe(stew, "Jules Stew")],
            cookbooks: [
                .init("cookbook_winter", "Winter", recipeIDs: shelved ? [stew] : [], sentWithRecipes: false, filedSinceSent: filedSinceSent),
                .init("cookbook_party", "Party", recipeIDs: shelved ? [tart] : [], sentWithRecipes: false, filedSinceSent: filedSinceSent),
            ]
        )
    }

    static func api(saved: [String] = [], hasSaved: Bool = true) throws -> SpoonjoyFakeAPI {
        SpoonjoyFakeAPI(
            recipes: try kitchen().recipeValues(),
            saved: saved,
            inCookbooks: [stew: ["cookbook_winter"], tart: ["cookbook_party"]],
            hasSaved: hasSaved
        )
    }

    /// Opens Saved and waits for exactly these recipes in this order (the server's, or without its list the cookbooks'
    /// on the shelf, Party before Winter), with the count under the title and the empty page's title.
    private func openSaved(_ app: HeadlessApp, expecting titles: [String], count: String?, empty: String? = nil) async throws {
        app.shell.navigate(to: .recipes)
        try await app.journey.expect("recipes")
        try await app.journey.do("chooseScope", ["scope": "saved"], until: { Self.isSaved($0.state, titles, count: count, empty: empty) })
    }

    /// Saved once the sync has its answer: before that it can say it is loading, or list what the device knows.
    private static func isSaved(_ state: ReinsValue, _ titles: [String], count: String?, empty: String?) -> Bool {
        let count: ReinsValue = count.map { .string($0) } ?? .null
        let empty: ReinsValue = empty.map { .string($0) } ?? .null
        guard state["scope"] == "saved", state["loading"] == false, state.savedTitles == titles else {
            return false
        }
        return state["count"] == count && state["empty"] == empty
    }

    private func open(_ recipeID: String, in app: HeadlessApp, inSaved: ReinsValue) async throws {
        app.shell.openLink(try #require(URL(string: "spoonjoy://recipes/\(recipeID)")))
        try await app.journey.expect("recipe", describing: "the page of \(recipeID)") { $0.state["id"] == .string(recipeID) && $0.state["inSaved"] == inSaved }
    }

    @Test("Saved lists what is kept in Saved or in a cookbook, once each, follows a save made elsewhere, and stays offline")
    func testSavedListsWhatTheServerHolds() async throws {
        try await headless {
            let api = try Self.api()
            let app = try await HeadlessApp.launch(Self.kitchen(filedSinceSent: [Self.stew, Self.tart]), fixtures: .online(api))
            try await openSaved(app, expecting: ["Jules Stew", "Jules Tart"], count: "2 recipes")

            await api.keepInSaved(Self.soup)
            try await app.relaunch()
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew", "Jules Tart"], count: "3 recipes")

            await api.setOffline(true)
            try await app.relaunch()
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew", "Jules Tart"], count: "3 recipes")
        }
    }

    @Test("opened before the server's first answer, Saved doesn't call itself empty, and fills in when the answer comes")
    func testSavedOpenedBeforeTheFirstAnswer() async throws {
        try await headless {
            let api = try Self.api()
            await api.setOffline(true)
            let app = try await HeadlessApp.launch(Self.kitchen(filedSinceSent: [Self.stew, Self.tart]), fixtures: .online(api))
            try await openSaved(app, expecting: [], count: nil, empty: Self.notLoaded)

            await api.setOffline(false)
            await app.shell.store.bootstrap()
            try await app.journey.expect("recipes", describing: "Saved with the server's recipes") {
                Self.isSaved($0.state, ["Jules Stew", "Jules Tart"], count: "2 recipes", empty: nil)
            }
        }
    }

    @Test("offline with empty cookbooks, Saved says its list hasn't loaded, since a recipe can be kept only in Saved")
    func testSavedUnknownWithEmptyCookbooks() async throws {
        try await headless {
            let api = try Self.api(saved: [Self.soup])
            await api.setOffline(true)
            let app = try await HeadlessApp.launch(Self.kitchen(shelved: false), fixtures: .online(api))
            try await openSaved(app, expecting: [], count: nil, empty: Self.notLoaded)
        }
    }

    @Test("against a server without Saved, the list is what the device knows, counted only when that is all of it")
    func testOlderServer() async throws {
        try await headless {
            let api = try Self.api(hasSaved: false)
            let whole = try await HeadlessApp.launch(Self.kitchen(), fixtures: .online(api))
            try await openSaved(whole, expecting: ["Jules Tart", "Jules Stew"], count: "2 recipes")
            try await open(Self.soup, in: whole, inSaved: .null)
            #expect(!whole.screen.actionNames.contains("setInSaved"), "a server without Saved can't keep a recipe in it")

            let part = try await HeadlessApp.launch(Self.kitchen(filedSinceSent: [Self.tart]), fixtures: .online(api))
            try await openSaved(part, expecting: ["Jules Stew"], count: nil)

            let none = try await HeadlessApp.launch(Self.kitchen(filedSinceSent: [Self.stew, Self.tart]), fixtures: .online(api))
            try await openSaved(none, expecting: [], count: nil, empty: Self.notLoaded)

            let empty = try await HeadlessApp.launch(Self.kitchen(shelved: false), fixtures: .online(api))
            try await openSaved(empty, expecting: [], count: "0 recipes", empty: "No saved recipes yet")
        }
    }

    @Test("Saved goes back to the cookbooks' recipes when the server stops having Saved")
    func testServerWithoutSavedDropsTheList() async throws {
        try await headless {
            let api = try Self.api(saved: [Self.soup])
            let app = try await HeadlessApp.launch(Self.kitchen(), fixtures: .online(api))
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew", "Jules Tart"], count: "3 recipes")
            await api.removeSaved()
            try await app.relaunch()
            try await openSaved(app, expecting: ["Jules Tart", "Jules Stew"], count: "2 recipes")
        }
    }

    @Test("a recipe is kept in Saved and taken out again from its page")
    func testKeepAndTakeOutOnline() async throws {
        try await headless {
            let api = try Self.api()
            let app = try await HeadlessApp.launch(Self.kitchen(), fixtures: .online(api))
            try await open(Self.soup, in: app, inSaved: false)
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == true })
            #expect(await api.saved == [Self.soup])
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew", "Jules Tart"], count: "3 recipes")

            // Taking the stew out of Saved leaves it in its cookbook, so it stays in the list.
            try await open(Self.stew, in: app, inSaved: false)
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == true })
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == false })
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew", "Jules Tart"], count: "3 recipes")

            try await open(Self.soup, in: app, inSaved: true)
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == false })
            #expect(await api.saved == [])
            try await openSaved(app, expecting: ["Jules Stew", "Jules Tart"], count: "2 recipes")

            // The cook's own recipe is already in their kitchen, as on the website.
            try await open(Self.mine, in: app, inSaved: .null)
            #expect(!app.screen.actionNames.contains("setInSaved"))
        }
    }

    @Test("a save made without a connection shows at once, survives a relaunch, and is sent when the connection is back")
    func testKeepOffline() async throws {
        try await headless {
            let api = try Self.api(saved: [Self.tart])
            let app = try await HeadlessApp.launch(Self.kitchen(), fixtures: .online(api))
            await api.setOffline(true)
            try await open(Self.soup, in: app, inSaved: false)
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == true })
            try await open(Self.tart, in: app, inSaved: true)
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == false })
            #expect(await api.saved == [Self.tart], "nothing reached the server")

            // The tart is still in its cookbook, so it keeps its place.
            try await app.relaunch()
            try await openSaved(app, expecting: ["Jules Soup", "Jules Tart", "Jules Stew"], count: "3 recipes")

            await api.setOffline(false)
            try await app.relaunch()
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew", "Jules Tart"], count: "3 recipes")
            #expect(await api.saved == [Self.soup])
            #expect(app.shell.content.queuedMutations.isEmpty)
        }
    }

    @Test("a waiting save of a recipe its cook then deletes is finished, and leaves Saved")
    func testSaveOfDeletedRecipe() async throws {
        try await headless {
            let api = try Self.api()
            let app = try await HeadlessApp.launch(Self.kitchen(), fixtures: .online(api))
            await api.setOffline(true)
            try await open(Self.soup, in: app, inSaved: false)
            try await app.journey.do("setInSaved", until: { $0.state["inSaved"] == true })
            await api.delete(Self.soup)
            await api.setOffline(false)
            try await app.relaunch()
            try await openSaved(app, expecting: ["Jules Stew", "Jules Tart"], count: "2 recipes")
            #expect(app.shell.content.queuedMutations.isEmpty)
        }
    }

    @Test("a save the server turns down is reported, keeps nothing, and can be tried again")
    func testSaveTurnedDown() async throws {
        try await headless {
            let api = try Self.api()
            let app = try await HeadlessApp.launch(Self.kitchen(), fixtures: .online(api))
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
            let app = try await HeadlessApp.launch(Self.kitchen(), fixtures: fixtures)
            try await open(Self.soup, in: app, inSaved: false)
            // Something changed on the website, so the answer held back is a new list, without the save about to be made.
            await api.keepInSaved(Self.tart)
            await gate.close()
            let first = Task { await app.shell.store.bootstrap() }
            await gate.waitUntilHeld()
            let save = Task { try await app.journey.do("setInSaved") }
            while await api.saved.first != Self.soup || app.shell.content.savedRecipes?.recipe(id: Self.soup) == nil {
                try await Task.sleep(for: .milliseconds(5))
            }
            await gate.open()
            await first.value
            _ = try await save.value
            try await openSaved(app, expecting: ["Jules Soup", "Jules Stew", "Jules Tart"], count: "3 recipes")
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

private extension ReinsValue {
    var savedTitles: [String]? { self["rows"]?.arrayValue?.compactMap { $0["title"]?.stringValue } }
}
