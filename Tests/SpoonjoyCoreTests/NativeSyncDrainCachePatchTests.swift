import Foundation
import Testing
@testable import SpoonjoyCore

/// A drain writes the edits the server accepted into the cache. These states used to trap on a force unwrap; a
/// fresh install whose queue drains before an account is known is one of them.
@Suite("Native sync drain cache patch")
struct NativeSyncDrainCachePatchTests {
    private static let createdAt = "2026-06-16T09:00:00.000Z"

    private static let shoppingAdd = NativeQueuedMutation.shoppingAddItem(
        name: "lemons", quantity: 4, unit: "each", categoryKey: "produce", iconKey: "lemon",
        clientMutationID: "cm_shopping_add", createdAt: createdAt
    )

    private static func cachedShoppingItem() throws -> NativeSyncCachedRecord {
        let item = ShoppingListItem(
            id: "item_milk", name: "milk", quantity: 1, unit: nil, checked: false, checkedAt: nil, deletedAt: nil,
            categoryKey: nil, iconKey: nil, sortIndex: 0, updatedAt: createdAt
        )
        return NativeSyncCachedRecord(kind: .shoppingItem, resourceID: item.id, payload: try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(item)), serverRevision: nil)
    }

    @Test
    func drainWithNoAccountSkipsTheCachePatchInsteadOfTrapping() throws {
        let snapshot = NativeSyncSnapshot(checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: [try Self.cachedShoppingItem()])
        let recipeUpdate = NativeQueuedMutation.recipeUpdate(
            recipeID: "recipe_lemon", clientMutationID: "cm_recipe_update", title: "Lemon Pasta", description: nil,
            servings: "4", createdAt: Self.createdAt
        )
        let cookbookCreate = NativeQueuedMutation.cookbookCreate(clientMutationID: "cm_cookbook_create", title: "Weeknights", createdAt: Self.createdAt)

        let patch = try NativeSyncEngine.drainedCachePatch(
            drainedMutations: [Self.shoppingAdd, recipeUpdate, cookbookCreate],
            snapshot: snapshot,
            accountID: nil
        )

        #expect(patch.upserting.isEmpty)
        #expect(patch.deletingCacheKeys.isEmpty)
    }

    @Test
    func shoppingPatchWithNoDrainedEditsAndNoCheckpointReturnsNothingInsteadOfTrapping() throws {
        let snapshot = NativeSyncSnapshot(checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: [try Self.cachedShoppingItem()])

        let patch = try NativeSyncEngine.drainedShoppingCachePatch(drainedMutations: [], snapshot: snapshot, accountID: "chef_ari")

        #expect(patch.upserting.isEmpty)
        #expect(patch.deletingCacheKeys.isEmpty)
    }

    @Test
    func shoppingPatchWithAnAccountStillWritesTheAcceptedEdit() throws {
        let snapshot = NativeSyncSnapshot(checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: [try Self.cachedShoppingItem()])

        let patch = try NativeSyncEngine.drainedCachePatch(drainedMutations: [Self.shoppingAdd], snapshot: snapshot, accountID: "chef_ari")

        #expect(patch.upserting.contains { $0.kind == .shoppingItem })
    }

    private static func lemons(quantity: Double, updatedAt: String) -> ShoppingListItem {
        ShoppingListItem(
            id: "item_lemons", name: "lemons", quantity: quantity, unit: "each", checked: false, checkedAt: nil, deletedAt: nil,
            categoryKey: "produce", iconKey: "lemon", sortIndex: 1, updatedAt: updatedAt
        )
    }

    /// The lemons this device has after a drained add of 4, given what it had downloaded and what the server answered.
    private static func lemonsAfterDrain(
        downloaded: ShoppingListItem?,
        removedAt: String? = nil,
        answer: ShoppingListItem,
        isRepeat: Bool,
        add: NativeQueuedMutation = shoppingAdd
    ) throws -> [ShoppingListItem] {
        var records = [try cachedShoppingItem()]
        if let downloaded {
            records.append(NativeSyncCachedRecord(kind: .shoppingItem, resourceID: downloaded.id, payload: try JSONValue.encoded(downloaded), serverRevision: nil))
        }
        let tombstones = removedAt.map {
            [NativeSyncTombstone(resourceType: .shoppingItem, resourceID: "item_lemons", parentResourceID: nil, title: nil, deletedAt: $0, updatedAt: $0)]
        } ?? []
        let snapshot = NativeSyncSnapshot(checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: records, tombstones: tombstones)
        let drained = add.recordingAddedShoppingItems(NativeSyncAddedShoppingItems(items: [answer], isRepeat: isRepeat))
        let patch = try NativeSyncEngine.drainedShoppingCachePatch(drainedMutations: [drained], snapshot: snapshot, accountID: "chef_ari")
        return try patch.upserting.map { try $0.payload.decoded(ShoppingListItem.self) }.filter { $0.name == "lemons" }
    }

    private static let recipeAdd = NativeQueuedMutation.shoppingAddFromRecipe(
        recipeID: "recipe_lemon", scaleFactor: 1,
        recipeIngredients: [RecipeIngredient(id: "ingredient_lemons", name: "lemons", quantity: 4, unit: "each")],
        clientMutationID: "cm_recipe_add", createdAt: createdAt
    )

    @Test("an add the server already had isn't counted twice, and later changes to its item stand", arguments: [shoppingAdd, recipeAdd])
    func repeatedAddKeepsTheServersItem(add: NativeQueuedMutation) throws {
        let added = Self.lemons(quantity: 4, updatedAt: "2026-06-16T09:00:01.000Z")
        let laterCopy = Self.lemons(quantity: 6, updatedAt: "2026-06-16T09:00:05.000Z")

        #expect(try Self.lemonsAfterDrain(downloaded: added, answer: added, isRepeat: true, add: add) == [added])
        #expect(try Self.lemonsAfterDrain(downloaded: laterCopy, answer: added, isRepeat: true, add: add) == [laterCopy])
        #expect(try Self.lemonsAfterDrain(downloaded: nil, removedAt: "2026-06-16T09:00:05.000Z", answer: added, isRepeat: true, add: add).isEmpty)
        #expect(try Self.lemonsAfterDrain(downloaded: nil, answer: added, isRepeat: true, add: add) == [added])
    }

    @Test("a check, removal or clear the server already had changes nothing here, since what came of it was downloaded", arguments: [
        NativeQueuedMutation.shoppingCheckItem(itemID: "item_milk", checked: true, clientMutationID: "cm_check", createdAt: createdAt),
        .shoppingDeleteItem(itemID: "item_milk", clientMutationID: "cm_delete", createdAt: createdAt),
        .shoppingClearAll(clientMutationID: "cm_clear", createdAt: createdAt),
    ])
    func repeatedChangeIsNotMadeAgain(change: NativeQueuedMutation) throws {
        let snapshot = NativeSyncSnapshot(checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: [try Self.cachedShoppingItem()])
        func isChanged(answer: String) throws -> Bool {
            let data = try JSONDecoder().decode(JSONValue.self, from: Data(answer.utf8))
            let drained = change.recordingAddedShoppingItems(change.addedShoppingItems(from: data))
            let patch = try NativeSyncEngine.drainedShoppingCachePatch(drainedMutations: [drained], snapshot: snapshot, accountID: "chef_ari")
            return !patch.upserting.isEmpty || !patch.deletingCacheKeys.isEmpty
        }

        #expect(try isChanged(answer: #"{"mutation": {"clientMutationId": "cm", "replayed": false}}"#))
        #expect(try !isChanged(answer: #"{"mutation": {"clientMutationId": "cm", "replayed": true}}"#))
    }

    @Test("a first add leaves the item as the server answered, even if it was removed before", arguments: [shoppingAdd, recipeAdd])
    func firstAddTakesTheServersItem(add: NativeQueuedMutation) throws {
        let before = Self.lemons(quantity: 2, updatedAt: "2026-06-16T09:00:01.000Z")
        let answer = Self.lemons(quantity: 6, updatedAt: "2026-06-16T09:00:05.000Z")

        #expect(try Self.lemonsAfterDrain(downloaded: before, answer: answer, isRepeat: false, add: add) == [answer])
        #expect(try Self.lemonsAfterDrain(downloaded: nil, removedAt: "2026-06-16T09:00:01.000Z", answer: answer, isRepeat: false, add: add) == [answer])
    }
}
