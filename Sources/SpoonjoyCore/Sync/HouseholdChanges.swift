import Foundation

// Changes to what is on a shared list. They wait in the queue, so a list can be used in a shop with no signal.
extension NativeQueuedMutation {
    static let localHouseholdItemPrefix = "household_item_local_"

    /// Puts an item on a shared list. Space around it is taken off just as the server does, so its copy there reads the same.
    /// `listName` stays with it, to say where it wasn't added once the list is gone.
    public static func householdAddItem(
        _ text: String, to listID: String, named listName: String? = nil, in householdID: String, clientMutationID: String, createdAt: String
    ) -> NativeQueuedMutation {
        var values: [String: JSONValue] = ["text": .string(text.trimmingCharacters(in: UnitConversion.javaScriptWhitespace))]
        values["householdListName"] = listName.map(JSONValue.string)
        return householdChange(.householdAddItem, listID, householdID, values, clientMutationID, createdAt)
    }

    var householdListName: String? { stringValue("householdListName") }

    /// Checks an item on or off. The last one sent is how it stays, whoever sent it.
    public static func householdCheckItem(id: String, _ checked: Bool, on listID: String, in householdID: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        householdChange(.householdCheckItem, listID, householdID, ["householdItemId": .string(id), "checked": .bool(checked)], clientMutationID, createdAt)
    }

    public static func householdRemoveItem(id: String, from listID: String, in householdID: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        householdChange(.householdRemoveItem, listID, householdID, ["householdItemId": .string(id)], clientMutationID, createdAt)
    }

    private static func householdChange(
        _ kind: NativeQueuedMutationKind,
        _ listID: String,
        _ householdID: String,
        _ values: [String: JSONValue],
        _ clientMutationID: String,
        _ createdAt: String
    ) -> NativeQueuedMutation {
        NativeQueuedMutation(
            clientMutationID: clientMutationID,
            createdAt: createdAt,
            queueableKind: kind,
            values: values.merging(["householdId": .string(householdID), "householdListId": .string(listID)]) { value, _ in value }
        )
    }

    /// The id an item has on this device until the server names it.
    public static func localHouseholdItemID(addedBy clientMutationID: String) -> String {
        localHouseholdItemPrefix + clientMutationID
    }

    /// What this change does to a shared list. Nil for any other change.
    public var householdChange: HouseholdItemChange? {
        let action: HouseholdItemChange.Action? = switch queueableKind {
        case .householdAddItem: stringValue("text").map { .add(text: $0) }
        case .householdCheckItem: boolValue("checked").map { .check($0) }
        case .householdRemoveItem: .remove
        default: nil
        }
        guard let action,
              let householdID = stringValue("householdId"),
              let listID = stringValue("householdListId"),
              let itemID = queueableKind == .householdAddItem
                  ? stringValue("serverHouseholdItemId") ?? Self.localHouseholdItemID(addedBy: clientMutationID)
                  : stringValue("householdItemId") else {
            return nil
        }
        return HouseholdItemChange(householdID: householdID, listID: listID, itemID: itemID, action: action)
    }

    /// Whether this checks or removes an item the server hasn't named: one added on this device.
    var changesHouseholdItemMadeHere: Bool {
        queueableKind != .householdAddItem && householdChange?.itemID.hasPrefix(Self.localHouseholdItemPrefix) == true
    }

    /// Each item orders on its own. One added on this device orders with the change that added it, and waits for it.
    var householdDependencyKey: String {
        let itemID = householdChange?.itemID ?? ""
        return itemID.hasPrefix(Self.localHouseholdItemPrefix)
            ? "household:new:\(itemID.dropFirst(Self.localHouseholdItemPrefix.count))"
            : "household:item:\(itemID)"
    }

    /// The server's id for the item this added. Nil when the answer's household no longer has it: a change sent again is
    /// answered with the id of an item that someone may have taken off since.
    func addedHouseholdItemID(in answer: JSONValue) -> String? {
        let answer = try? answer.decoded(HouseholdAnswer.self)
        return answer?.household?.lists.flatMap(\.items).first { $0.id == answer?.itemID }?.id
    }

    /// What a failed answer means for a change to a shared list. Nil where it means what it does for any other change.
    func householdAnswer(to error: APITransportError, message: String) -> NativeSyncMutationResult? {
        guard householdChange != nil, let apiError = error.apiError else {
            return nil
        }
        switch (apiError.code, apiError.details["resource"]) {
        case ("not_allowed", _) where makesThingHere:
            return .refused(message: "You can only see this list now.")
        case ("not_allowed", _), ("validation_error", _):
            return .refused(message: message)
        // What the cook typed is nowhere else, so it is kept until they have seen why.
        case ("not_found", .string("household")) where makesThingHere:
            return .refused(message: "You're no longer in that household.")
        case ("not_found", .string("household_list")) where makesThingHere:
            return .refused(message: "That list was deleted.")
        case ("not_found", .string("household")), ("not_found", .string("household_list")), ("not_found", .string("household_list_item")):
            // It is gone, so there is nothing left to change. A server without households also answers not_found, but
            // doesn't say what it didn't find.
            return .success(serverRevision: nil)
        default:
            return nil
        }
    }
}
