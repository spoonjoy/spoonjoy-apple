import Foundation

/// A list a household shares, as Shopping shows it.
public struct SharedShoppingList: Equatable, Identifiable, Sendable {
    /// Which list, kept between launches as one word.
    public struct ID: Hashable, RawRepresentable, Sendable {
        public let householdID: String
        public let listID: String

        public init(householdID: String, listID: String) {
            (self.householdID, self.listID) = (householdID, listID)
        }

        public init?(rawValue: String) {
            let parts = rawValue.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, !parts.contains("") else {
                return nil
            }
            self.init(householdID: parts[0], listID: parts[1])
        }

        public var rawValue: String { "\(householdID)/\(listID)" }
    }

    public let id: ID
    public let name: String
    public let householdName: String
    /// False for someone who can only see it.
    public let canChange: Bool
    public let items: [Household.Item]

    public var checkedItems: [Household.Item] {
        items.filter(\.checked)
    }

    /// As much of what was typed as an item can say. The server refuses more than 200, and counts an emoji as two or more.
    public static func fitting(_ text: String) -> String {
        var text = text
        while text.utf16.count > 200 {
            text.removeLast()
        }
        return text
    }
}

/// Things that weren't added to a shared list for one reason, said together until the cook dismisses them.
public struct SharedShoppingRefusal: Equatable, Identifiable, Sendable {
    public let title: String
    public let reason: String
    /// What the cook wanted to add, when the title doesn't say it.
    public let texts: [String]
    public let clientMutationIDs: [String]

    public var id: String { clientMutationIDs[0] }
}

/// The shared lists in Shopping, beside the cook's own.
public struct SharedShoppingLists: Equatable, Sendable {
    /// What Shopping shows.
    public enum Page: Equatable, Sendable {
        /// The cook's own list.
        case own
        case shared(SharedShoppingList)
        /// The list chosen last was deleted, or the cook is no longer in its household.
        case gone

        public var list: SharedShoppingList? {
            if case .shared(let list) = self { list } else { nil }
        }
    }

    public let all: [SharedShoppingList]
    public let refusals: [SharedShoppingRefusal]
    /// How many changes to shared lists haven't reached the server yet.
    public let waitingCount: Int
    private let wereRead: Bool

    public init(households: Households?, queue: [NativeQueuedMutation]) {
        all = (households?.all ?? []).flatMap { household in
            household.lists.map { list in
                SharedShoppingList(
                    id: .init(householdID: household.id, listID: list.id),
                    name: list.name,
                    householdName: household.name,
                    canChange: household.canChangeLists,
                    items: list.items
                )
            }
        }
        wereRead = households != nil
        let changes = queue.filter { $0.householdChange != nil }
        // A check or removal of something that wasn't added has nowhere to go: it leaves with the refusal.
        let notAdded = Set(changes.filter { $0.makesThingHere && $0.refusal != nil }.map(\.dependencyKey))
        waitingCount = changes.filter { $0.refusal == nil && !notAdded.contains($0.dependencyKey) }.count
        refusals = Self.refusals(in: changes)
    }

    /// Never another shared list than the one chosen: when it is gone, the page says so.
    public func page(showing id: SharedShoppingList.ID?) -> Page {
        guard let id, wereRead else {
            return .own
        }
        return all.first { $0.id == id }.map(Page.shared) ?? .gone
    }

    private static func refusals(in changes: [NativeQueuedMutation]) -> [SharedShoppingRefusal] {
        var groups: [(list: String, reason: String, name: String?, adds: [(id: String, text: String)])] = []
        for change in changes {
            guard let reason = change.refusal, let added = change.householdChange, case .add(let text) = added.action else {
                continue
            }
            let add = (id: change.clientMutationID, text: text)
            if let index = groups.firstIndex(where: { $0.list == added.listID && $0.reason == reason }) {
                groups[index].adds.append(add)
            } else {
                groups.append((added.listID, reason, change.householdListName, [add]))
            }
        }
        return groups.map { group in
            let isOne = group.adds.count == 1
            let what = isOne ? "“\(group.adds[0].text)” wasn’t added" : "\(group.adds.count) things weren’t added"
            return SharedShoppingRefusal(
                title: group.name.map { "\(what) to \($0)" } ?? what,
                reason: group.reason,
                texts: isOne ? [] : group.adds.map(\.text),
                clientMutationIDs: group.adds.map(\.id)
            )
        }
    }
}

extension SharedShoppingList {
    /// Puts what someone typed on this list. Nil when there is nothing to put.
    public func adding(_ text: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation? {
        let words = Self.fitting(text.trimmingCharacters(in: .whitespacesAndNewlines))
        return words.isEmpty ? nil : .householdAddItem(
            words, to: id.listID, named: name, in: id.householdID, clientMutationID: clientMutationID, createdAt: createdAt
        )
    }

    /// Puts a recipe's ingredients on this list, a line each: "2 cups flour".
    public func adding(ingredientsOf recipe: Recipe, clientMutationID: String, createdAt: String) -> [NativeQueuedMutation] {
        recipe.steps.flatMap(\.ingredients).enumerated().compactMap { index, ingredient in
            let amount = RecipeQuantityFormatter.amountText(quantity: ingredient.quantity, unit: ingredient.unit, roundCountsUp: true)
            return adding("\(amount) \(ingredient.name)", clientMutationID: "\(clientMutationID)-\(index)", createdAt: createdAt)
        }
    }

    public func checking(_ item: Household.Item, _ checked: Bool, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        .householdCheckItem(id: item.id, checked, on: id.listID, in: id.householdID, clientMutationID: clientMutationID, createdAt: createdAt)
    }

    public func removing(_ item: Household.Item, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        .householdRemoveItem(id: item.id, from: id.listID, in: id.householdID, clientMutationID: clientMutationID, createdAt: createdAt)
    }

    /// Takes off the items the cook was asked about. One that somebody unchecked since stays.
    public func clearing(_ asked: [Household.Item], clientMutationID: String, createdAt: String) -> [NativeQueuedMutation] {
        let ids = Set(asked.map(\.id))
        return checkedItems.filter { ids.contains($0.id) }.enumerated().map { index, item in
            removing(item, clientMutationID: "\(clientMutationID)-\(index)", createdAt: createdAt)
        }
    }

    /// Under an item somebody else added. Nil for the cook's own, and while the server hasn't said who.
    public func addedByLine(_ item: Household.Item, cook username: String?) -> String? {
        item.addedBy.flatMap { $0 == username ? nil : "Added by \($0)" }
    }
}

/// How often an open shared list asks for what others changed.
public struct SharedShoppingRefresh: Equatable, Sendable {
    private var failures = 0

    public init() {}

    /// Ten seconds, and twice as long after each try that failed, up to a minute.
    public var wait: Duration {
        .seconds(min(10 << min(failures, 3), 60))
    }

    /// Whether the list may be out of date: a lost connection for a moment says nothing yet.
    public var isStale: Bool {
        failures >= 3
    }

    public mutating func record(succeeded: Bool) {
        failures = succeeded ? 0 : failures + 1
    }
}

/// When an open shared list sends again what didn't get through, never sooner than the queue itself would.
struct SharedShoppingRetry {
    private var tries = 0
    private var notBefore: Date?

    /// Whether to sync now for a change to a shared list. A change the server didn't answer says when it goes next. One
    /// whose sync failed before reaching it doesn't, so those syncs are spaced here as the queue spaces its own tries.
    mutating func isDue(_ queue: [NativeQueuedMutation], at now: Date) -> Bool {
        // What waits behind an earlier change to the same item goes when that one does.
        var items = Set<String>()
        let due = queue.filter { change in
            items.insert(change.dependencyKey).inserted && change.householdChange != nil && change.refusal == nil && change.conflict == nil
                && change.nextRetryAt.flatMap(NativeSyncClockFormatting.date(from:)).map { $0 <= now } ?? true
        }
        guard !due.isEmpty else {
            self = SharedShoppingRetry()
            return false
        }
        let isDue = notBefore.map { $0 <= now } ?? due.contains { $0.nextRetryAt != nil }
        if isDue || notBefore == nil {
            notBefore = now.addingTimeInterval(TimeInterval(NativeSyncRetrySchedule().baseDelaySeconds(forRetryCount: tries)))
            tries += 1
        }
        return isDue
    }
}
