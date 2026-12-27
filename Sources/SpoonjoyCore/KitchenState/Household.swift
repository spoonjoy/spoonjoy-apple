import Foundation

/// What someone may do in a household.
public enum HouseholdRole: String, Codable, Sendable {
    /// Does everything.
    case owner
    /// Changes the shared lists.
    case member
    /// Only reads.
    case viewer
}

/// People who cook together, with the shopping lists they share.
public struct Household: Codable, Equatable, Identifiable, Sendable {
    public struct Member: Codable, Equatable, Identifiable, Sendable {
        public let userID: String
        /// Changes with their role. Sent back as `baseVersion`.
        public let version: String
        public let username: String
        public let photoURL: URL?
        public let role: HouseholdRole

        public var id: String { userID }

        private enum CodingKeys: String, CodingKey {
            case userID = "userId"
            case version
            case username
            case photoURL = "photoUrl"
            case role
        }
    }

    /// An invite that still works. Its link was shown once, when it was made.
    public struct Invite: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        public let role: HouseholdRole
        /// Whom it was mailed to, when it was sent from the website.
        public let email: String?
        public let expiresAt: String
    }

    public struct List: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        /// Changes with its name and with anything on it. Sent back as `baseVersion`.
        public let version: String
        public let name: String
        public let canDelete: Bool
        public fileprivate(set) var items: [Item]
    }

    public struct Item: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        public let text: String
        public fileprivate(set) var checked: Bool
        /// The username of whoever added it. Nil once their account is gone, and until the server has an item added here.
        public let addedBy: String?
    }

    public let id: String
    /// Changes with its name. Sent back as `baseVersion`.
    public let version: String
    public let name: String
    public let myRole: HouseholdRole
    public let members: [Member]
    /// Empty for everyone but an owner.
    public let invites: [Invite]
    public fileprivate(set) var lists: [List]

    public var canChangeLists: Bool {
        myRole != .viewer
    }
}

/// One change to a shared list.
public struct HouseholdItemChange: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case add(text: String)
        case check(Bool)
        case remove
    }

    public let householdID: String
    public let listID: String
    /// The item, by the id it has on this device while the server hasn't named it.
    public let itemID: String
    public let action: Action
}

/// This device's copy of every household the cook is in.
public struct Households: Codable, Equatable, Sendable {
    public private(set) var all: [Household]
    /// What the server calls exactly this copy. Nil once a change made here was put into it, so the next read is a full one.
    private(set) var version: String?
    /// Goes up with every answered change, so a read that started before one can tell it is out of date.
    private(set) var changeCount = 0
    /// What the server calls the items added on this device, by the id each had here until then, for a page that was
    /// already open and a change it makes. Kept while the item is on its list.
    private(set) var serverIDs: [String: String] = [:]
    /// The items that were here before an item was sent whose answer never came. Nil when every one is answered.
    private(set) var itemsBeforeUnanswered: Set<String>?

    /// Before anything was read.
    static let unread = Households(all: [], version: nil)

    init(all: [Household], version: String?) {
        self.all = all
        self.version = version
    }

    public func household(id: String) -> Household? {
        all.first { $0.id == id }
    }

    /// This copy as the server just answered it. `isUnanswered` says it may hold an item this device doesn't know it added.
    func reading(_ data: HouseholdsReadData, isUnanswered: Bool) -> Households {
        var copy = self
        copy.version = data.version
        if let households = data.households {
            copy.all = households
            copy.serverIDs = serverIDs.filter { copy.itemIDs.contains($0.value) }
        }
        return copy.noting(isUnanswered: isUnanswered, before: itemIDs)
    }

    /// This copy with a household as the server has it after a change, or without it when the cook is no longer in it.
    func replacing(_ householdID: String, with household: Household?, isUnanswered: Bool) -> Households {
        var copy = changed()
        if let index = all.firstIndex(where: { $0.id == householdID }) {
            copy.all.replaceSubrange(index...index, with: household.map { [$0] } ?? [])
        } else if let household {
            copy.all.append(household)
        }
        return copy.noting(isUnanswered: isUnanswered, before: itemIDs)
    }

    /// This copy knowing which item the server calls `serverID`.
    func naming(_ localID: String, _ serverID: String) -> Households {
        var copy = self
        copy.serverIDs[localID] = serverID
        return copy
    }

    /// This copy after the server answered a change, which `version` no longer describes.
    func changed() -> Households {
        var copy = self
        copy.version = nil
        copy.changeCount += 1
        return copy
    }

    /// This copy with a change to a shared list made. One about a list or item that isn't here changes nothing.
    func applying(_ change: HouseholdItemChange) -> Households {
        changingItems(of: change) { items in
            let index = items.firstIndex { $0.id == change.itemID }
            switch (change.action, index) {
            case (.add(let text), nil):
                items.append(Household.Item(id: change.itemID, text: text, checked: false, addedBy: nil))
            case (.check(let checked), let index?):
                items[index].checked = checked
            case (.remove, let index?):
                items.remove(at: index)
            default:
                break
            }
        }
    }

    /// This copy without the server's copy of an item whose add has no answer yet: one with the same words on that list,
    /// among those that came since. Any of them will do, because they read the same.
    func hidingServerCopy(of add: HouseholdItemChange) -> Households {
        let named = Set(serverIDs.values)
        return changingItems(of: add) { items in
            let index = items.firstIndex { item in
                itemsBeforeUnanswered?.contains(item.id) == false && !named.contains(item.id) && add.action == .add(text: item.text)
            }
            if let index {
                items.remove(at: index)
            }
        }
    }

    private var itemIDs: Set<String> {
        Set(all.flatMap(\.lists).flatMap(\.items).map(\.id))
    }

    private func noting(isUnanswered: Bool, before: Set<String>) -> Households {
        var copy = self
        copy.itemsBeforeUnanswered = isUnanswered ? itemsBeforeUnanswered ?? before : nil
        return copy
    }

    private func changingItems(of change: HouseholdItemChange, _ edit: (inout [Household.Item]) -> Void) -> Households {
        guard let household = all.firstIndex(where: { $0.id == change.householdID }),
              let list = all[household].lists.firstIndex(where: { $0.id == change.listID }) else {
            return self
        }
        var copy = self
        edit(&copy.all[household].lists[list].items)
        return copy
    }
}
