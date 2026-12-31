import Foundation

/// What someone has typed, opened and been told on a household's page, or in Kitchen's Cook together.
public struct HouseholdForm: Equatable, Sendable {
    /// Asked in place, under what was pressed.
    public enum Question: Equatable, Sendable {
        /// `baseVersion` is the list they were looking at when they pressed Delete, so one changed since stays.
        case deleteList(id: String, baseVersion: String)
        case removeMember(userID: String)
        case leave
    }

    public struct InviteLink: Equatable, Sendable {
        public let url: URL
        public let role: HouseholdRole
    }

    /// A change whose answer never came or was no. Made again, it goes out as the same one, so the server never does it twice.
    /// Public, like `TypedName`, because the form stores it: app code that holds a form needs both types to link in Release.
    public struct Unfinished: Equatable, Sendable {
        let change: HouseholdChange
        let clientMutationID: String
    }

    public struct TypedName: Equatable, Sendable {
        var text: String
        /// The household as it was when they began. Nil once they were told someone else renamed it.
        var baseVersion: String?
    }

    public var isStarting = false
    public var startName = "" {
        didSet { startName = Household.fittingName(startName) }
    }
    public var listName = "" {
        didSet { listName = Household.fittingName(listName) }
    }
    public var inviteRole = HouseholdRole.member
    /// Whose row is open for changing what they can do.
    public var openPerson: String?
    public var question: Question?
    public private(set) var failure: HouseholdChangeFailure?
    /// The link just made. The server never says it again.
    public private(set) var link: InviteLink?
    /// The cook's own leaving was sent.
    public private(set) var isLeaving = false
    private var typedName: TypedName?
    private var unfinished: [Unfinished] = []

    public init() {}

    // MARK: What each button asks for

    public var start: HouseholdChange? {
        Household.name(typed: startName).map { .start(name: $0) }
    }

    public func addList(to household: Household) -> HouseholdChange? {
        Household.name(typed: listName).map { .addList(householdID: household.id, name: $0) }
    }

    public func name(of household: Household) -> String {
        typedName?.text ?? household.name
    }

    public mutating func type(name: String, for household: Household) {
        let text = Household.fittingName(name)
        guard text != self.name(of: household) else {
            return
        }
        typedName = TypedName(text: text, baseVersion: typedName.map(\.baseVersion) ?? household.version)
    }

    /// Nil while the name is as it was.
    public func rename(_ household: Household) -> HouseholdChange? {
        guard let typedName, let name = Household.name(typed: typedName.text), name != household.name else {
            return nil
        }
        return .rename(householdID: household.id, name: name, baseVersion: typedName.baseVersion ?? household.version)
    }

    // MARK: Sending

    /// The id to send `change` with: the same one as last time if it is being tried again. The page counts as being left
    /// only when `change` takes `accountID`, the cook, out of the household.
    public mutating func begin(_ change: HouseholdChange, by accountID: String? = nil) -> String {
        if case .removeMember(_, let userID) = change {
            isLeaving = userID == accountID
        } else {
            isLeaving = false
        }
        failure = nil
        question = nil
        if let earlier = unfinished.first(where: { $0.change == change }) {
            return earlier.clientMutationID
        }
        let id = "household-\(UUID().uuidString)"
        unfinished.append(Unfinished(change: change, clientMutationID: id))
        return id
    }

    /// The change was made. What was typed for it goes, unless they have typed something else since.
    public mutating func finish(_ change: HouseholdChange) {
        unfinished.removeAll { $0.change == change }
        switch change {
        case .start:
            (isStarting, startName) = (false, "")
        case .rename(_, let name, _):
            typedName = typedName.flatMap { Household.name(typed: $0.text) == name ? nil : TypedName(text: $0.text) }
        case .addList(_, let name):
            listName = Household.name(typed: listName) == name ? "" : listName
        case .setRole, .removeMember:
            openPerson = nil
        case .join, .invite, .turnOffInvite, .deleteList:
            break
        }
    }

    public mutating func finishInvite(as role: HouseholdRole, to household: Household, link url: URL) {
        finish(.invite(householdID: household.id, role: role))
        link = InviteLink(url: url, role: role)
    }

    /// The change wasn't made, or nobody said it was. What was typed stays.
    public mutating func fail(_ change: HouseholdChange, _ error: any Error, in household: Household?) {
        failure = HouseholdChangeFailure(change, error, in: household, isLeaving: isLeaving)
        isLeaving = false
        if error as? HouseholdChangeError == .noInviteLink {
            // Every invite made under that id was turned off.
            unfinished.removeAll { $0.change == change }
        }
        if case .rename = change, HouseholdChangeFailure.isConflict(error) {
            typedName?.baseVersion = nil
        }
    }

    public mutating func dismissLink() {
        link = nil
    }

    /// What to say at `place`. When the row it was for is gone, its section says it.
    public func failure(at place: HouseholdChangeFailure.Place, in household: Household) -> HouseholdChangeFailure? {
        guard let failure else {
            return nil
        }
        var shown = failure.place
        switch shown {
        case .list(let id) where !household.lists.contains(where: { $0.id == id }):
            shown = .lists
        case .person(let id) where !household.members.contains(where: { $0.id == id }):
            shown = .people
        case .invite where !household.isOwner:
            shown = .people
        case .name:
            // It may have been renamed though the answer was lost.
            guard household.isOwner, rename(household) != nil else {
                return nil
            }
        default:
            break
        }
        return shown == place ? failure : nil
    }
}
