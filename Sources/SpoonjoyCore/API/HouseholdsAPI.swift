import Foundation

/// `GET /api/v1/households`: every household the cook is in, or nothing when `version` is the one the app named.
struct HouseholdsReadData: Decodable, Equatable, Sendable {
    let version: String
    let households: [Household]?
}

/// What a change to a household is answered with.
public struct HouseholdAnswer: Decodable, Equatable, Sendable {
    public struct NewInvite: Decodable, Equatable, Sendable {
        public let id: String
        /// Lets one person in. Only the first answer has it, and Spoonjoy doesn't store it.
        public let url: URL?
        public let role: HouseholdRole
        public let expiresAt: String
    }

    /// The household as it is now. Nil when the cook is no longer in it.
    public let household: Household?
    public let invite: NewInvite?
    /// After joining: false when the cook was in it already.
    public let joined: Bool?
    /// The list just made.
    public let listID: String?
    /// The item just added.
    let itemID: String?

    private enum CodingKeys: String, CodingKey {
        case household
        case invite
        case joined
        case listID = "listId"
        case itemID = "itemId"
    }
}

/// A change to who is in a household, its name or its lists. These need a connection: each is answered on the page that
/// asked, and someone else is part of most of them. Changes to what is on a list wait in the queue instead
/// (`NativeQueuedMutation.householdAddItem` and the rest).
///
/// A `baseVersion` is the version of the household, person or list that is on screen. If it has changed since, the
/// server leaves it as it is and answers `edit_conflict`.
public enum HouseholdChange: Equatable, Sendable {
    case start(name: String)
    case join(inviteURL: URL)
    case rename(householdID: String, name: String, baseVersion: String)
    case setRole(householdID: String, userID: String, role: HouseholdRole, baseVersion: String)
    /// Takes someone out. With the cook's own id, leaves.
    case removeMember(householdID: String, userID: String)
    case invite(householdID: String, role: HouseholdRole)
    case turnOffInvite(householdID: String, inviteID: String)
    case addList(householdID: String, name: String)
    case deleteList(householdID: String, listID: String, baseVersion: String)

    /// Nil when the answer says which household it is.
    var householdID: String? {
        switch self {
        case .start, .join:
            nil
        case .rename(let id, _, _), .setRole(let id, _, _, _), .removeMember(let id, _), .invite(let id, _),
             .turnOffInvite(let id, _), .addList(let id, _), .deleteList(let id, _, _):
            id
        }
    }

    /// Whether the cook `userID` gave up `change`, still waiting to be sent, by making this one: they deleted its list, or
    /// left its household.
    func abandons(_ change: HouseholdItemChange, for userID: String) -> Bool {
        switch self {
        case .removeMember(let householdID, userID):
            change.householdID == householdID
        case .deleteList(_, let listID, _):
            change.listID == listID
        default:
            false
        }
    }

    func request(clientMutationID: String) throws -> APIRequestBuilder {
        switch self {
        case .start(let name):
            try write(.post, ["api", "v1", "households"], ["name": name], clientMutationID)
        case .join(let inviteURL):
            try APIRequestSupport.privateJSON(
                method: .post,
                pathComponents: ["api", "v1", "household-invites", "accept"],
                body: ["clientMutationId": clientMutationID, "inviteUrl": inviteURL.absoluteString]
            )
        case .rename(let id, let name, let baseVersion):
            try write(.patch, ["api", "v1", "households", id], ["name": name, "baseVersion": baseVersion], clientMutationID)
        case .setRole(let id, let userID, let role, let baseVersion):
            try write(.patch, ["api", "v1", "households", id, "members", userID], ["role": role.rawValue, "baseVersion": baseVersion], clientMutationID)
        case .removeMember(let id, let userID):
            try write(.delete, ["api", "v1", "households", id, "members", userID], [:], clientMutationID)
        case .invite(let id, let role):
            try write(.post, ["api", "v1", "households", id, "invites"], ["role": role.rawValue], clientMutationID)
        case .turnOffInvite(let id, let inviteID):
            try write(.delete, ["api", "v1", "households", id, "invites", inviteID], [:], clientMutationID)
        case .addList(let id, let name):
            try write(.post, ["api", "v1", "households", id, "lists"], ["name": name], clientMutationID)
        case .deleteList(let id, let listID, let baseVersion):
            try write(.delete, ["api", "v1", "households", id, "lists", listID], ["baseVersion": baseVersion], clientMutationID)
        }
    }

    private func write(_ method: APIRequestMethod, _ pathComponents: [String], _ fields: [String: String], _ clientMutationID: String) throws -> APIRequestBuilder {
        try APIRequestSupport.privateJSON(
            method: method,
            pathComponents: pathComponents,
            body: fields.merging(["clientMutationId": clientMutationID]) { field, _ in field }
        )
    }
}

enum HouseholdRequests {
    /// Every household, unless `version` still describes them all.
    static func read(knowing version: String?) -> APIRequestBuilder {
        APIRequestSupport.privateRead(
            pathComponents: ["api", "v1", "households"],
            queryItems: version.map { [URLQueryItem(name: "version", value: $0)] } ?? []
        )
    }
}
