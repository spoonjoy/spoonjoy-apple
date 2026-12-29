import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Cooking together headless: starting a household from Kitchen, then its page's lists, people, invites, name and
/// leaving. `SpoonjoyFakeAPI` answers through the production clients, with spoonjoy-v2's rules for who may do what.
@MainActor
@Suite("HouseholdJourney", .serialized)
struct HouseholdJourney {
    static let home = "The Lee kitchen"

    static var kitchen: SpoonjoyJourneyKitchen {
        SpoonjoyJourneyKitchen(recipes: [
            .init("recipe_household_soup", "White Bean Soup", steps: [.init("step_soup", "Cook it.", ingredients: [.init("ing_soup", "salt", 1, "tsp")])]),
        ])
    }

    private static func launch() async throws -> (app: HeadlessApp, api: SpoonjoyFakeAPI) {
        let api = SpoonjoyFakeAPI(recipes: try kitchen.recipeValues())
        return (try await HeadlessApp.launch(kitchen, fixtures: .online(api)), api)
    }

    private static func start(_ journey: ReinsJourney) async throws {
        try await journey.expect("kitchen", describing: "Cook together shows") { $0.actionNames.contains("startHousehold") }
        try await journey.do("startHousehold", until: { $0.actionNames.contains("typeHouseholdName") })
        try await journey.do("typeHouseholdName", ["name": .string(home)], until: { $0.actionNames.contains("createHousehold") })
        try await journey.do("createHousehold", until: { $0.focus == "household" && $0.state["title"] == .string(home) })
    }

    /// Invites someone, who joins, and reads the page again.
    private static func welcome(_ username: String, _ api: SpoonjoyFakeAPI, _ journey: ReinsJourney) async throws {
        try await journey.do("makeInvite", until: { $0.actionNames.contains("doneWithInvite") })
        await api.join(home, as: username)
        try await journey.do("refresh", until: { names($0, "people").contains(username) })
        try await journey.do("doneWithInvite", until: { $0.actionNames.contains("makeInvite") })
    }

    private static func names(_ screen: ReinsScreen, _ key: String) -> [String] {
        screen.state[key]?.arrayValue?.compactMap { $0["name"]?.stringValue } ?? []
    }

    private static func role(of username: String, _ screen: ReinsScreen) -> String? {
        screen.state["people"]?.arrayValue?.first { $0["name"]?.stringValue == username }?["role"]?.stringValue
    }

    @Test("a cook starts a household and its first list, and both are there after a relaunch")
    func startAndFirstList() async throws {
        try await headless {
            let (app, api) = try await Self.launch()
            try await Self.start(app.journey)
            #expect(app.screen.state["people"]?.arrayValue?.first?["role"] == "Owner")
            try await app.journey.do("typeListName", ["name": "Groceries"], until: { $0.actionNames.contains("addList") })
            try await app.journey.do("addList", until: { Self.names($0, "lists") == ["Groceries"] && $0.state["typedList"] == "" })

            try await app.relaunch()
            let journey = app.journey
            try await journey.expect("kitchen", describing: "the household is on Kitchen") { $0.actionNames.contains("openHousehold") }
            try await journey.do("openHousehold", ["name": .string(Self.home)], until: { $0.focus == "household" && Self.names($0, "lists") == ["Groceries"] })

            // Deleting asks first, and Keep keeps it.
            try await journey.do("deleteList", ["list": "Groceries"], until: { $0.state["question"] == "Delete Groceries?" })
            try await journey.do("keep", until: { $0.state["question"] == .null })
            #expect(Self.names(app.screen, "lists") == ["Groceries"])
            try await journey.do("deleteList", ["list": "Groceries"], until: { $0.actionNames.contains("confirm") })
            try await journey.do("confirm", until: { Self.names($0, "lists").isEmpty })
            #expect(await api.unexpected.isEmpty)
        }
    }

    @Test("an owner invites someone, hands the household over and leaves it")
    func inviteHandOverAndLeave() async throws {
        try await headless {
            let (app, api) = try await Self.launch()
            let journey = app.journey
            try await Self.start(journey)
            try await journey.do("chooseInviteRole", ["role": "viewer"])
            let invited = try await journey.do("makeInvite", until: { $0.state["link"] != .null })
            #expect(invited.state["link"]?.stringValue?.hasPrefix("https://spoonjoy.app/join/") == true)
            await api.join(Self.home, as: "sam")
            try await journey.do("refresh", until: { Self.role(of: "sam", $0) == "View-only" })
            #expect(app.screen.state["invites"] == [], "the link let one person in")
            #expect(app.screen.state["leaving"] == "To leave, make someone else an owner first.")
            #expect(!app.screen.actionNames.contains("leave"))

            try await journey.do("openPerson", ["person": "sam"], until: { $0.actionNames.contains("setRole") })
            try await journey.do("setRole", ["role": "owner"], until: { Self.role(of: "sam", $0) == "Owner" })
            try await journey.do("leave", until: { $0.state["question"] == .string("Leave \(Self.home)?") })
            try await journey.do("confirm", until: { $0.focus == "kitchen" })
            #expect(!app.screen.actionNames.contains("openHousehold"))
            #expect(await api.householdNames == [Self.home], "it stays for sam")

            try await app.relaunch()
            try await app.journey.expect("kitchen", describing: "the household is gone for the cook") {
                $0.actionNames.contains("startHousehold") && !$0.actionNames.contains("openHousehold")
            }
            #expect(await api.unexpected.isEmpty)
        }
    }

    @Test("an owner turns off a link nobody used, and takes someone out")
    func turnOffAndRemove() async throws {
        try await headless {
            let (app, api) = try await Self.launch()
            let journey = app.journey
            try await Self.start(journey)
            try await Self.welcome("sam", api, journey)

            try await journey.do("makeInvite", until: { $0.actionNames.contains("turnOffInvite") })
            let invite = try #require(app.screen.state["invites"]?.arrayValue?.first?["id"])
            try await journey.do("turnOffInvite", ["invite": invite], until: { $0.state["invites"] == [] })

            try await journey.do("openPerson", ["person": "sam"], until: { $0.actionNames.contains("removePerson") })
            try await journey.do("removePerson", until: { $0.state["question"] == "Remove sam?" })
            try await journey.do("confirm", until: { !Self.names($0, "people").contains("sam") })
            #expect(app.screen.focus == "household", "taking someone out leaves the cook where they were")
            #expect(await api.unexpected.isEmpty)
        }
    }

    @Test("an invite made while the page asks about leaving shows its link on the page")
    func inviteWhileAskedAboutLeaving() async throws {
        try await headless {
            let (app, api) = try await Self.launch()
            let journey = app.journey
            try await Self.start(journey)
            try await journey.do("leave", until: { $0.state["question"] == .string("Leave \(Self.home)?") })
            try await journey.do("makeInvite", until: {
                $0.focus == "household" && $0.state["link"]?.stringValue?.hasPrefix("https://spoonjoy.app/join/") == true
            })
            #expect(await api.householdNames == [Self.home])
            #expect(await api.unexpected.isEmpty)
        }
    }

    @Test("a list added while the page asks about leaving shows on the page, which stays open")
    func addListWhileAskedAboutLeaving() async throws {
        try await headless {
            let (app, api) = try await Self.launch()
            let journey = app.journey
            try await Self.start(journey)
            try await journey.do("typeListName", ["name": "Groceries"], until: { $0.actionNames.contains("addList") })
            try await journey.do("leave", until: { $0.state["question"] == .string("Leave \(Self.home)?") })
            try await journey.do("addList", until: { $0.focus == "household" && Self.names($0, "lists") == ["Groceries"] })
            #expect(await api.householdNames == [Self.home])
            #expect(await api.unexpected.isEmpty)
        }
    }

    @Test("a name someone else changed first is shown, and saving again uses the cook's")
    func renamedElsewhere() async throws {
        try await headless {
            let (app, api) = try await Self.launch()
            let journey = app.journey
            try await Self.start(journey)
            try await journey.do("typeName", ["name": "Lee & Park"], until: { $0.actionNames.contains("saveName") })
            await api.renameHousehold(Self.home, to: "Number 9")
            let held = try await journey.do("saveName", until: { $0.state["failure"] != .null && $0.state["title"] == "Number 9" })
            #expect(held.state["failure"]?.stringValue?.hasPrefix("Someone else renamed it first") == true)
            #expect(held.state["name"] == "Lee & Park", "what was typed stays")
            try await journey.do("saveName", until: { $0.state["title"] == "Lee & Park" && $0.state["failure"] == .null })
            #expect(await api.householdNames == ["Lee & Park"])
        }
    }

    @Test("a cook who goes to another page while a household is being started stays on it")
    func startThenGoElsewhere() async throws {
        try await headless {
            let (app, api) = try await Self.launch()
            let journey = app.journey
            try await journey.expect("kitchen", describing: "Cook together shows") { $0.actionNames.contains("startHousehold") }
            try await journey.do("startHousehold", until: { $0.actionNames.contains("typeHouseholdName") })
            try await journey.do("typeHouseholdName", ["name": .string(Self.home)], until: { $0.actionNames.contains("createHousehold") })
            let shell = app.shell
            await api.duringNextHouseholdChange { shell.select(.recipes) }
            try await journey.do("createHousehold")
            #expect(await api.householdNames == [Self.home], "it was started")
            #expect(app.screen.focus == "recipes", "the household opened over the page the cook went to")

            try await journey.do("selectTab", ["tab": "kitchen"], until: { $0.focus == "kitchen" && $0.actionNames.contains("openHousehold") })
            try await journey.do("openHousehold", ["name": .string(Self.home)], until: { $0.focus == "household" && $0.state["title"] == .string(Self.home) })
            #expect(await api.unexpected.isEmpty)
        }
    }

    @Test("starting offline keeps the name, and a start whose answer was lost makes one household")
    func offlineAndLostAnswer() async throws {
        try await headless {
            let (app, api) = try await Self.launch()
            let journey = app.journey
            try await journey.expect("kitchen", describing: "Cook together shows") { $0.actionNames.contains("startHousehold") }
            try await journey.do("startHousehold", until: { $0.actionNames.contains("typeHouseholdName") })
            try await journey.do("typeHouseholdName", ["name": .string(Self.home)], until: { $0.actionNames.contains("createHousehold") })

            await api.setOffline(true)
            let failed = try await journey.do("createHousehold", until: { $0.state["cookTogether"]?["failure"] != .null })
            #expect(failed.state["cookTogether"]?["failure"]?.stringValue?.contains("Changing a household needs a connection.") == true)
            #expect(failed.state["cookTogether"]?["typed"] == .string(Self.home))

            await api.setOffline(false)
            await api.loseNextHouseholdAnswer()
            try await journey.do("createHousehold", until: { $0.focus == "kitchen" && $0.state["cookTogether"]?["failure"] != .null })
            #expect(await api.householdNames == [Self.home], "the server made it")
            try await journey.do("createHousehold", until: { $0.focus == "household" && $0.state["title"] == .string(Self.home) })
            #expect(await api.householdNames == [Self.home], "and made it once")
        }
    }

    @Test("a cook taken out of a household is told so on its page")
    func takenOut() async throws {
        try await headless {
            let (app, api) = try await Self.launch()
            let journey = app.journey
            try await Self.start(journey)
            try await Self.welcome("sam", api, journey)
            await api.takeCookOut(of: Self.home)
            try await journey.do("refresh", until: { $0.state["page"] == "You’re no longer in this household" })
            try await journey.do("backToKitchen", until: { $0.focus == "kitchen" && !$0.actionNames.contains("openHousehold") })
        }
    }
}
