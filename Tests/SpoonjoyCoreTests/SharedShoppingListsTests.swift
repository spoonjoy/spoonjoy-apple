import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Shared lists in Shopping")
struct SharedShoppingListsTests {
    private static let createdAt = "2026-12-27T09:00:00.000Z"
    private static let groceries = SharedShoppingList.ID(householdID: "home", listID: "list_home")

    private static func households(role: String = "member", items: [(id: String, checked: Bool, addedBy: String?)] = []) throws -> Households {
        let answer: [String: Any] = ["changed": true, "version": "v1", "households": [[
            "id": "home", "version": "v", "name": "Home", "myRole": role, "members": [], "invites": [],
            "lists": ["list_home", "list_party"].map { list in
                [
                    "id": list, "version": "v", "name": list == "list_home" ? "Groceries" : "Party", "canDelete": false,
                    "items": list == "list_home" ? items.map { ["id": $0.id, "text": $0.id, "checked": $0.checked, "addedBy": $0.addedBy ?? NSNull()] as [String: Any] } : []
                ] as [String: Any]
            }
        ] as [String: Any]]]
        let data = try JSONDecoder().decode(HouseholdsReadData.self, from: JSONSerialization.data(withJSONObject: answer))
        return Households.unread.reading(data, isUnanswered: false)
    }

    private static func groceries(_ items: [(id: String, checked: Bool, addedBy: String?)] = []) throws -> SharedShoppingList {
        try #require(SharedShoppingLists(households: households(items: items), queue: []).all.first)
    }

    private static func refused(_ text: String, on listID: String = "list_home", named name: String? = "Groceries", because reason: String) throws -> NativeQueuedMutation {
        let add = NativeQueuedMutation.householdAddItem(text, to: listID, named: name, in: "home", clientMutationID: "cm_\(text)", createdAt: createdAt)
        return add.recordingRefusal(reason)
    }

    @Test("Shopping shows the cook's own list until they choose a shared one, and says when that one is gone")
    func page() throws {
        let lists = SharedShoppingLists(households: try Self.households(), queue: [])
        #expect(lists.all.map(\.name) == ["Groceries", "Party"])
        #expect(lists.all.map(\.householdName) == ["Home", "Home"])
        #expect(lists.page(showing: nil) == .own)
        #expect(lists.page(showing: Self.groceries) == .shared(lists.all[0]))
        #expect(lists.page(showing: .init(householdID: "home", listID: "list_old")) == .gone)
        #expect(lists.page(showing: Self.groceries).list?.name == "Groceries")
        #expect(lists.page(showing: nil).list == nil)
        let sidebar = { LibrarySidebar.selection(route: $0, sidebarSection: .shoppingList, cookbookEntries: [], sharedList: Self.groceries) }
        #expect(sidebar(.shoppingList) == .sharedList(id: Self.groceries))
        #expect(sidebar(.kitchen) == .section(.shoppingList))
        // Before anything was read nothing says it's gone.
        #expect(SharedShoppingLists(households: nil, queue: []).page(showing: Self.groceries) == .own)
    }

    @Test("someone who can only see a list can't change it")
    func viewOnly() throws {
        #expect(try SharedShoppingLists(households: Self.households(role: "viewer"), queue: []).all.map(\.canChange) == [false, false])
        #expect(try Self.groceries().canChange)
    }

    @Test("the list used last is kept as one word")
    func identifier() {
        #expect(SharedShoppingList.ID(rawValue: Self.groceries.rawValue) == Self.groceries)
        #expect(["", "home", "home/", "/list", "a/b/c"].map(SharedShoppingList.ID.init(rawValue:)) == Array(repeating: nil, count: 5))
    }

    @Test("what wasn't added is said once for each list and reason, with the list's name even when it is gone")
    func refusals() throws {
        let lists = SharedShoppingLists(households: nil, queue: [
            try Self.refused("milk", because: "Gone."),
            try Self.refused("eggs", because: "Gone."),
            try Self.refused("ice", on: "list_party", named: "Party", because: "Gone."),
            try Self.refused("salt", named: nil, because: "Too long."),
            .householdCheckItem(id: "item", true, on: "list_home", in: "home", clientMutationID: "cm_check", createdAt: Self.createdAt),
            .planShop(for: MealPlanDay("2026-12-28")!.week(startingOn: 1), clientMutationID: "cm_shop", createdAt: Self.createdAt)
        ])
        #expect(lists.refusals.map(\.title) == ["2 things weren’t added to Groceries", "“ice” wasn’t added to Party", "“salt” wasn’t added"])
        #expect(lists.refusals.map(\.reason) == ["Gone.", "Gone.", "Too long."])
        #expect(lists.refusals.map(\.texts) == [["milk", "eggs"], [], []])
        #expect(lists.refusals.map(\.clientMutationIDs) == [["cm_milk", "cm_eggs"], ["cm_ice"], ["cm_salt"]])
        #expect(lists.refusals.map(\.id) == ["cm_milk", "cm_ice", "cm_salt"])
        // The refused ones have their own words, and the meal plan's change isn't this list's.
        #expect(lists.waitingCount == 1)
    }

    @Test("what wasn't added isn't waiting, and nor is a check of it; a check of an item still on its way is")
    func waiting() throws {
        let check = { (item: String) in
            NativeQueuedMutation.householdCheckItem(
                id: NativeQueuedMutation.localHouseholdItemID(addedBy: "cm_\(item)"), true, on: "list_home", in: "home",
                clientMutationID: "cm_check_\(item)", createdAt: Self.createdAt
            )
        }
        let refused = [try Self.refused("milk", because: "Gone."), check("milk")]
        #expect(SharedShoppingLists(households: nil, queue: refused).waitingCount == 0)
        let eggs = NativeQueuedMutation.householdAddItem("eggs", to: "list_home", in: "home", clientMutationID: "cm_eggs", createdAt: Self.createdAt)
        #expect(SharedShoppingLists(households: nil, queue: refused + [eggs, check("eggs")]).waitingCount == 2)
    }

    @Test("a change is sent again no sooner than the queue would, however far its sync got")
    func retrying() throws {
        let start = Date(timeIntervalSince1970: 1_798_000_000)
        let later = { (seconds: Double) in start.addingTimeInterval(seconds) }
        let milk = NativeQueuedMutation.householdAddItem("milk", to: "list_home", in: "home", clientMutationID: "cm_milk", createdAt: Self.createdAt)
        let failed = milk.recordingRetry(message: "No.", nextRetryAt: NativeSyncClockFormatting.isoString(later(30)))
        let check = NativeQueuedMutation.householdCheckItem(
            id: NativeQueuedMutation.localHouseholdItemID(addedBy: "cm_milk"), true, on: "list_home", in: "home", clientMutationID: "cm_check", createdAt: Self.createdAt
        )

        /// The seconds at which it says to send, of those it is asked at.
        func sends(_ turns: [(Double, [NativeQueuedMutation])]) -> [Double] {
            var retry = SharedShoppingRetry()
            return turns.filter { retry.isDue($0.1, at: later($0.0)) }.map(\.0)
        }
        #expect(sends([(0, []), (29, [failed, check]), (30, [failed, check])]) == [30])

        // No sync gets as far as the change, so nothing says when it goes next.
        let turns: [Double] = [0, 4, 5, 34, 35, 334, 335, 2_134, 2_135]
        #expect(sends(turns.map { ($0, [milk]) }) == [5, 35, 335, 2_135])
        // Once it is through, the next change starts over.
        #expect(sends([(0, [milk]), (5, [milk]), (6, []), (7, [milk]), (11, [milk]), (12, [milk])]) == [5, 12])

        // Nothing is sent again for what the server turned down, or for another page's change.
        let held = milk.recording(NativeSyncConflict(clientMutationID: "cm_milk", kind: .validation, serverRevision: nil, message: "No."))
        let shop = NativeQueuedMutation.planShop(for: MealPlanDay("2026-12-28")!.week(startingOn: 1), clientMutationID: "cm_shop", createdAt: Self.createdAt)
        for settled in [try [Self.refused("milk", because: "Gone."), check], [held, check], [shop]] {
            #expect(sends([(0, settled), (60, settled)]).isEmpty)
        }
    }

    @Test("an item is added as it was typed, up to what the server takes")
    func adding() throws {
        let list = try Self.groceries()
        #expect(list.adding(" \n", clientMutationID: "cm", createdAt: Self.createdAt) == nil)
        let milk = try #require(list.adding(" 2 litres milk ", clientMutationID: "cm", createdAt: Self.createdAt))
        #expect(milk.householdChange == HouseholdItemChange(
            householdID: "home", listID: "list_home", itemID: NativeQueuedMutation.localHouseholdItemID(addedBy: "cm"), action: .add(text: "2 litres milk")
        ))
        #expect(milk.householdListName == "Groceries")
        let long = list.adding(String(repeating: "a", count: 300), clientMutationID: "cm", createdAt: Self.createdAt)
        #expect(long?.householdChange?.action == .add(text: String(repeating: "a", count: 200)))
        #expect(SharedShoppingList.fitting(String(repeating: "🍋", count: 150)) == String(repeating: "🍋", count: 100))
    }

    @Test("a recipe goes on as a line for each ingredient, with whole things rounded up to what a shop sells")
    func addingRecipe() throws {
        let recipe = Recipe(
            id: "r", title: "Pie", description: nil, servings: nil, chef: ChefSummary(id: "c", username: "ari"),
            coverImageURL: nil, coverProvenanceLabel: nil, coverSourceType: nil, coverVariant: nil,
            href: "/recipes/r", canonicalURL: URL(string: "https://spoonjoy.app/recipes/r")!, attribution: RecipeAttribution(creditText: "ari", canonicalURL: URL(string: "https://spoonjoy.app/recipes/r")!, sourceURLRaw: nil, sourceHost: nil, sourceRecipe: nil),
            createdAt: Self.createdAt, updatedAt: Self.createdAt,
            steps: [RecipeStep(id: "s", stepNum: 1, stepTitle: nil, description: "Mix", duration: nil, ingredients: [
                RecipeIngredient(id: "1", name: "flour", quantity: 2, unit: "cup"),
                RecipeIngredient(id: "2", name: "lemon", quantity: 1.5, unit: "whole")
            ])],
            cookbooks: []
        )
        let adds = try Self.groceries().adding(ingredientsOf: recipe, clientMutationID: "cm", createdAt: Self.createdAt)
        #expect(adds.map { $0.householdChange?.action } == [.add(text: "2 cups flour"), .add(text: "2 lemon")])
        #expect(adds.map(\.clientMutationID) == ["cm-0", "cm-1"])
    }

    @Test("checking, removing and clearing change that item only, and clearing keeps to what the cook was asked about")
    func changing() throws {
        let asked = try Self.groceries([("milk", true, nil), ("eggs", true, nil), ("salt", false, nil)])
        #expect(asked.checking(asked.items[2], true, clientMutationID: "cm", createdAt: Self.createdAt).householdChange?.action == .check(true))
        #expect(asked.removing(asked.items[0], clientMutationID: "cm", createdAt: Self.createdAt).householdChange?.itemID == "milk")
        // Meanwhile Jules put eggs back, and checked off salt.
        let now = try Self.groceries([("milk", true, nil), ("eggs", false, nil), ("salt", true, nil)])
        let cleared = now.clearing(asked.checkedItems, clientMutationID: "cm", createdAt: Self.createdAt)
        #expect(cleared.map { $0.householdChange?.itemID } == ["milk"])
        #expect(cleared.map { $0.householdChange?.action } == [.remove])
        #expect(cleared.map(\.clientMutationID) == ["cm-0"])
    }

    @Test("an item says who added it when it was somebody else")
    func addedBy() throws {
        let list = try Self.groceries([("milk", false, "jules"), ("eggs", false, "ari"), ("salt", false, nil)])
        #expect(list.items.map { list.addedByLine($0, cook: "ari") } == ["Added by jules", nil, nil])
    }

    @Test("an open list asks every ten seconds, less often while that fails, and says so after three failures")
    func refresh() {
        var refresh = SharedShoppingRefresh()
        var waits = [refresh.wait]
        var stale = [refresh.isStale]
        for succeeded in [false, false, false, false, true] {
            refresh.record(succeeded: succeeded)
            waits.append(refresh.wait)
            stale.append(refresh.isStale)
        }
        #expect(waits == [10, 20, 40, 60, 60, 10].map { .seconds($0) })
        #expect(stale == [false, false, false, true, true, false])
    }
}
