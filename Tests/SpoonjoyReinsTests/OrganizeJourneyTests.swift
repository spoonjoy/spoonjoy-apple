import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Tags, categories and tools headless: a cook files their recipes from Organize, filters My Recipes by them, and finds
/// both again after a relaunch. `SpoonjoyFakeAPI` answers through the production clients, so the change runs the real
/// queue. The live layer is Apps/Spoonjoy/Journeys/OrganizeJourney.swift.
@MainActor
@Suite("OrganizeJourney", .serialized)
struct OrganizeJourney {
    static let soup = "recipe_org_soup"
    static let curry = "recipe_org_curry"
    static let toast = "recipe_org_toast"

    static var kitchen: SpoonjoyJourneyKitchen {
        SpoonjoyJourneyKitchen(recipes: [(soup, "White Bean Soup"), (curry, "Green Curry"), (toast, "Toast")].map { id, title in
            .init(id, title, steps: [.init("step_\(id)", "Cook it.", ingredients: [.init("ing_\(id)", "salt", 1, "tsp")])])
        })
    }

    private static func open(_ id: String, _ journey: ReinsJourney) async throws {
        try await journey.do("selectTab", ["tab": "recipes"], until: { $0.focus == "recipes" || $0.focus == "recipe" })
        if journey.session.ls().focus == "recipe" {
            try await journey.do("goBack", until: { $0.focus == "recipes" })
        }
        try await journey.do("openRecipe", ["id": .string(id)], until: { $0.focus == "recipe" && $0.state["id"] == .string(id) })
    }

    /// Files a recipe from its More menu.
    private static func organize(_ id: String, _ names: [(kind: String, name: String)], _ journey: ReinsJourney, shows line: String) async throws {
        try await open(id, journey)
        try await journey.do("organize", until: { $0.focus == "organize" })
        for (kind, name) in names {
            try await journey.do("type", ["kind": .string(kind), "name": .string(name)])
        }
        try await journey.do("save", until: { $0.focus == "recipe" && $0.state["organizers"] == .string(line) })
    }

    @Test("a cook files recipes, filters by what they have and leaves some out, and all of it is there after a relaunch")
    func organizeAndFilter() async throws {
        try await headless {
            let api = SpoonjoyFakeAPI(recipes: try Self.kitchen.recipeValues())
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: .online(api))

            // Before anything is organized, Filter says where to start.
            try await app.journey.do("selectTab", ["tab": "recipes"], until: { $0.focus == "recipes" && $0.actionNames.contains("filter") })
            try await app.journey.do("filter", until: { $0.focus == "filterRecipes" && $0.state["empty"] != .null })
            try await app.journey.do("close", until: { $0.focus == "recipes" })

            try await Self.organize(Self.soup, [("tag", "weeknight"), ("category", "Soup"), ("tool", "Dutch oven")], app.journey, shows: "weeknight · Soup · Dutch oven")
            try await Self.organize(Self.curry, [("tag", "Weeknight, spicy")], app.journey, shows: "spicy · weeknight")
            #expect(await api.organizerNames(on: Self.curry) == ["spicy", "weeknight"], "the server has one weeknight, not two")

            // Another device renames the tag.
            await api.renameOrganizer(.tag, from: "weeknight", to: "Weeknights")
            try await app.relaunch()
            let journey = app.journey
            try await Self.open(Self.soup, journey)
            try await journey.expect("recipe", describing: "the recipe kept what it is filed under, renamed") { $0.state["organizers"] == "Weeknights · Soup · Dutch oven" }
            try await journey.do("goBack", until: { $0.focus == "recipes" })

            try await journey.do("filter", until: { $0.focus == "filterRecipes" })
            try await journey.do("has", ["kind": "tag", "name": "Weeknights"], until: { $0.state["show"] == "Show 2 recipes" })
            try await journey.do("leaveOut", ["kind": "tag", "name": "spicy"], until: { $0.state["show"] == "Show 1 recipe" })
            let filtered = try await journey.do("close", until: { $0.focus == "recipes" && $0.state["count"] == "1 recipe with Weeknights, without spicy" })
            #expect(filtered.state["rows"]?.arrayValue?.compactMap { $0["title"]?.stringValue } == ["White Bean Soup"])

            // A filter nothing passes says so and offers the way out.
            try await journey.do("filter", until: { $0.focus == "filterRecipes" })
            try await journey.do("leaveOut", ["kind": "category", "name": "Soup"], until: { $0.state["show"] == "No recipes match" })
            try await journey.do("close", until: { $0.focus == "recipes" && $0.state["empty"] == "No matching recipes" })
            try await journey.do("clearFilters", until: { $0.state["count"] == "3 recipes" })
            #expect(await api.unexpected.isEmpty)
        }
    }

    @Test("a change made offline shows at once, survives a relaunch and is sent when there is a connection")
    func organizeOffline() async throws {
        try await headless {
            let api = SpoonjoyFakeAPI(recipes: try Self.kitchen.recipeValues())
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: .online(api))
            try await Self.organize(Self.soup, [("category", "Soup")], app.journey, shows: "Soup")

            try await app.relaunch(fixtures: .cacheOnly(searchingWith: api))
            try await Self.open(Self.soup, app.journey)
            try await app.journey.do("organize", until: { $0.focus == "organize" })
            try await app.journey.do("toggle", ["kind": "category", "name": "Soup"])
            try await app.journey.do("type", ["kind": "tag", "name": "Lunch"])
            try await app.journey.do("save", until: { $0.focus == "recipe" && $0.state["organizers"] == "Lunch" })
            #expect(await api.organizerNames(on: Self.soup) == ["Soup"], "nothing was sent")

            try await app.relaunch(fixtures: .cacheOnly(searchingWith: api))
            try await Self.open(Self.soup, app.journey)
            try await app.journey.expect("recipe", describing: "the waiting change still shows") { $0.state["organizers"] == "Lunch" }

            try await app.relaunch(fixtures: .online(api))
            #expect(await api.organizerNames(on: Self.soup) == ["Lunch"])
            try await Self.open(Self.soup, app.journey)
            try await app.journey.expect("recipe", describing: "the sent change shows") { $0.state["organizers"] == "Lunch" }
        }
    }

    @Test("a name the server refuses is held on the recipe with the reason, and discarding it puts the page back")
    func refusedName() async throws {
        try await headless {
            let api = SpoonjoyFakeAPI(recipes: try Self.kitchen.recipeValues())
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: .online(api))
            let journey = app.journey
            try await Self.open(Self.toast, journey)
            try await journey.do("organize", until: { $0.focus == "organize" })
            try await journey.do("type", ["kind": "tag", "name": .string(SpoonjoyFakeAPI.refusedOrganizerName)])
            let held = try await journey.do("save", until: { $0.focus == "recipe" && $0.state["heldChange"]?["message"] != nil })
            #expect(held.state["heldChange"]?["message"]?.stringValue?.contains("That name isn't allowed.") == true)
            try await journey.do("discardHeldChange", until: { $0.state["heldChange"] == .null && $0.state["organizers"] == .null })
        }
    }

    @Test("a change that can't be saved on the device keeps the sheet open, says so there, and saves when tried again")
    func saveFails() async throws {
        try await headless {
            let api = SpoonjoyFakeAPI(recipes: try Self.kitchen.recipeValues())
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: .online(api))
            let journey = app.journey
            let allowWriting = { (allowed: Bool) in
                try FileManager.default.setAttributes([.posixPermissions: allowed ? 0o755 : 0o555], ofItemAtPath: app.directory.path)
            }
            defer { try? allowWriting(true) }
            try await Self.open(Self.soup, journey)
            try await journey.do("organize", until: { $0.focus == "organize" })
            try await journey.do("type", ["kind": "tag", "name": "Cozy"])
            try allowWriting(false)
            let failed = try await journey.do("save", until: { $0.state["failure"] != nil })
            #expect(failed.focus == "organize")
            #expect(failed.state["failure"] == "Couldn't organize White Bean Soup. Your choices are still here. Try again in a moment.")
            #expect(failed.state["Tags"]?["typed"] == "Cozy")

            try allowWriting(true)
            try await journey.do("save", until: { $0.focus == "recipe" && $0.state["organizers"] == "Cozy" })
            #expect(await api.organizerNames(on: Self.soup) == ["Cozy"])
        }
    }

    @Test("Cancel keeps the recipe as it was")
    func cancel() async throws {
        try await headless {
            let api = SpoonjoyFakeAPI(recipes: try Self.kitchen.recipeValues())
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: .online(api))
            try await Self.open(Self.toast, app.journey)
            try await app.journey.do("organize", until: { $0.focus == "organize" })
            try await app.journey.do("type", ["kind": "tag", "name": "breakfast"])
            try await app.journey.do("cancel", until: { $0.focus == "recipe" && $0.state["organizers"] == .null })
            #expect(await api.requests("PUT", "/api/v1/recipes/\(Self.toast)/organizers").isEmpty)
        }
    }
}
