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
    static let notLoaded = "Your saved list hasn't loaded yet"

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

    /// Opens Saved and waits for exactly these recipes, with the count under the title and the empty page's title.
    private func openSaved(_ app: HeadlessApp, expecting titles: [String], count: String?, empty: String? = nil) async throws {
        app.shell.navigate(to: .recipes)
        try await app.journey.expect("recipes")
        try await app.journey.do("chooseScope", ["scope": "saved"], until: { $0.state["scope"] == "saved" && $0.state.savedTitles == titles })
        expectSaved(app, count: count, empty: empty)
    }

    private func expectSaved(_ app: HeadlessApp, count: String?, empty: String?) {
        #expect(app.screen.state["count"] == count.map(ReinsValue.string) ?? .null)
        #expect(app.screen.state["empty"] == empty.map(ReinsValue.string) ?? .null)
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
            try await app.journey.expect("recipes", describing: "Saved with the server's recipes") { $0.state["scope"] == "saved" && $0.state.savedTitles == ["Jules Stew", "Jules Tart"] }
            expectSaved(app, count: "2 recipes", empty: nil)
        }
    }

    @Test("against a server without Saved, the list is what the device knows, counted only when that is all of it")
    func testOlderServer() async throws {
        try await headless {
            let api = try Self.api(hasSaved: false)
            let whole = try await HeadlessApp.launch(Self.kitchen(), fixtures: .online(api))
            try await openSaved(whole, expecting: ["Jules Stew", "Jules Tart"], count: "2 recipes")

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
            try await openSaved(app, expecting: ["Jules Stew", "Jules Tart"], count: "2 recipes")
        }
    }
}

private extension ReinsValue {
    var savedTitles: [String]? { self["rows"]?.arrayValue?.compactMap { $0["title"]?.stringValue } }
}
