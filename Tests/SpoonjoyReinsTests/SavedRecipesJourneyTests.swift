import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Saved, headless: the Recipes tab's Saved list holds what the website's Saved page holds, though the cookbooks came
/// from account sync without their recipes. While the server's list isn't here, Saved shows what the device knows and
/// says when that isn't all.
@MainActor
@Suite("SavedRecipesJourney", .serialized)
struct SavedRecipesJourney {
    static let jules = SpoonjoyJourneyKitchen.Chef(id: "chef_jules", username: "jules")
    static let soup = "recipe_saved_soup"
    static let tart = "recipe_saved_tart"
    static let stew = "recipe_saved_stew"
    static let notLoaded = "Your saved list hasn't loaded"

    /// The stew and the tart are in the cook's own cookbooks; the soup is in none. `filedSinceSent` recipes were put in
    /// a cookbook after this device last had them, so only the cookbook's count tells of them.
    static func kitchen(filedSinceSent: [String] = [], shelved: Bool = true) -> SpoonjoyJourneyKitchen {
        func recipe(_ id: String, _ title: String) -> SpoonjoyJourneyKitchen.RecipeSpec {
            .init(id, title, chef: jules, steps: [.init("step_\(id)", title: "Cook", "Cook it.")])
        }
        return SpoonjoyJourneyKitchen(
            recipes: [recipe(soup, "Jules Soup"), recipe(tart, "Jules Tart"), recipe(stew, "Jules Stew")],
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
}

private extension ReinsValue {
    var savedTitles: [String]? { self["rows"]?.arrayValue?.compactMap { $0["title"]?.stringValue } }
}
