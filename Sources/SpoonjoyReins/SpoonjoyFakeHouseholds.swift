import Foundation

/// The households `SpoonjoyFakeAPI` keeps, with the rules spoonjoy-v2 has for who may change what
/// (`api-v1-households.server.ts`, `household-lists.server.ts`). A change sent again under its `clientMutationId` is
/// answered from the first time and not made twice, and an invite's link is said only once.
struct SpoonjoyFakeHouseholds {
    enum Reply {
        case answered([String: Any])
        case refused(status: Int, code: String, message: String, details: [String: Any])
        /// The change was made, but its answer never arrives.
        case lost
        /// Not a request this fake knows.
        case unknown
    }

    struct Member {
        let id: String
        let username: String
        var role: String
    }

    struct List {
        let id: String
        let name: String
        let madeBy: String
    }

    struct Home {
        let id: String
        var name: String
        var members: [Member]
        var invites: [(id: String, role: String)] = []
        var lists: [List] = []
    }

    private(set) var homes: [Home] = []
    private var answers: [String: [String: Any]] = [:]
    private var losesNextAnswer = false
    private var made = 0
    private let me: Member

    init(accountID: String) {
        me = Member(id: accountID, username: String(accountID.dropFirst("chef_".count)), role: "owner")
    }

    // MARK: What happens outside the app

    mutating func loseNextAnswer() {
        losesNextAnswer = true
    }

    /// Someone opens the household's oldest invite link, which lets one person in.
    mutating func join(_ name: String, as username: String) {
        guard let home = index(named: name), !homes[home].invites.isEmpty else {
            return
        }
        let invite = homes[home].invites.removeFirst()
        homes[home].members.append(Member(id: "chef_\(username)", username: username, role: invite.role))
    }

    mutating func rename(_ name: String, to newName: String) {
        if let home = index(named: name) {
            homes[home].name = newName
        }
    }

    /// Another owner takes the cook out of it.
    mutating func takeCookOut(of name: String) {
        if let home = index(named: name) {
            homes[home].members.removeAll { $0.id == me.id }
        }
    }

    private func index(named name: String) -> Int? {
        homes.firstIndex { $0.name == name }
    }

    // MARK: Answers

    /// `path` is what follows `/api/v1/households`.
    mutating func answer(_ method: String, _ path: [String], query: [String: String], body: [String: Any]) -> Reply {
        if method == "GET", path.isEmpty {
            let mine = homes.sorted { $0.name < $1.name }.compactMap(payload)
            let version = Self.version(of: mine)
            return .answered(query["version"] == version
                ? ["changed": false, "version": version]
                : ["changed": true, "version": version, "households": mine])
        }
        guard let clientMutationID = body["clientMutationId"] as? String else {
            return .unknown
        }
        if let earlier = answers[clientMutationID] {
            return .answered(withHouseholdNow(earlier))
        }
        let reply = path.isEmpty ? start(method, body) : change(method, path, body)
        guard case .answered(let answer) = reply else {
            return reply
        }
        var repeated = answer
        if var invite = answer["invite"] as? [String: Any] {
            invite["url"] = NSNull()
            repeated["invite"] = invite
        }
        answers[clientMutationID] = repeated
        if losesNextAnswer {
            losesNextAnswer = false
            return .lost
        }
        return .answered(withHouseholdNow(answer))
    }

    private mutating func start(_ method: String, _ body: [String: Any]) -> Reply {
        guard method == "POST", let name = body["name"] as? String else {
            return .unknown
        }
        let id = nextID("household")
        homes.append(Home(id: id, name: name, members: [me]))
        return .answered(["created": true, "household": id])
    }

    private mutating func change(_ method: String, _ path: [String], _ body: [String: Any]) -> Reply {
        let target = path.count > 2 ? path[2] : nil
        let isLeaving = method == "DELETE" && path.dropFirst().first == "members" && target == me.id
        guard let home = homes.firstIndex(where: { $0.id == path[0] }), let role = homes[home].members.first(where: { $0.id == me.id })?.role else {
            return isLeaving ? .answered(["removed": true, "household": path[0]]) : Self.missing("household", path[0])
        }
        guard role == "owner" || isLeaving || path.dropFirst().first == "lists" else {
            return Self.notAllowed("Only an owner can do that.")
        }
        var answer: [String: Any] = ["household": path[0]]
        switch (method, path.dropFirst().first, target) {
        case ("PATCH", nil, nil):
            guard let name = body["name"] as? String else {
                return .unknown
            }
            guard isCurrent(body, homes[home].name) else {
                return conflict(home)
            }
            homes[home].name = name
        case ("PATCH", "members", let id?):
            guard let member = homes[home].members.firstIndex(where: { $0.id == id }) else {
                return Self.missing("household_member", id)
            }
            guard id != me.id else {
                return Self.notAllowed("Ask another owner to change your role.")
            }
            guard isCurrent(body, homes[home].members[member].role) else {
                return conflict(home)
            }
            homes[home].members[member].role = body["role"] as? String ?? "member"
        case ("DELETE", "members", let id?):
            let members = homes[home].members
            if isLeaving, role == "owner", members.count > 1, members.filter({ $0.role == "owner" }).count == 1 {
                return Self.notAllowed("Make someone else an owner before you leave.")
            }
            if !isLeaving, members.contains(where: { $0.id == id && $0.role == "owner" }) {
                return Self.notAllowed("Change their role before removing another owner.")
            }
            homes[home].members.removeAll { $0.id == id }
            if homes[home].members.isEmpty {
                homes.remove(at: home)
            }
        case ("POST", "invites", nil):
            let id = nextID("invite")
            let role = body["role"] as? String ?? "member"
            homes[home].invites.append((id, role))
            answer["invite"] = ["id": id, "url": "https://spoonjoy.app/join/\(id)", "role": role, "expiresAt": Self.expiresAt]
        case ("DELETE", "invites", let id?):
            homes[home].invites.removeAll { $0.id == id }
        case ("POST", "lists", nil):
            guard role != "viewer" else {
                return Self.notAllowed("View-only members can't change shared lists.")
            }
            let id = nextID("list")
            homes[home].lists.append(List(id: id, name: body["name"] as? String ?? "", madeBy: me.id))
            answer["listId"] = id
        case ("DELETE", "lists", let id?) where path.count == 3:
            if let list = homes[home].lists.first(where: { $0.id == id }) {
                guard isCurrent(body, list.name) else {
                    return conflict(home)
                }
                guard canDelete(list, as: role) else {
                    return Self.notAllowed("Only an owner or whoever made this list can delete it.")
                }
            }
            homes[home].lists.removeAll { $0.id == id }
        default:
            return .unknown
        }
        return .answered(answer)
    }

    private mutating func nextID(_ kind: String) -> String {
        made += 1
        return "\(kind)_\(made)"
    }

    private func canDelete(_ list: List, as role: String) -> Bool {
        role == "owner" || (role == "member" && list.madeBy == me.id)
    }

    /// Whether the change was based on what the server has now.
    private func isCurrent(_ body: [String: Any], _ value: String) -> Bool {
        body["baseVersion"].map { $0 as? String == Self.version(of: value) } ?? true
    }

    private func conflict(_ home: Int) -> Reply {
        .refused(status: 409, code: "edit_conflict", message: "It changed first; nothing was updated", details: payload(homes[home]).map { ["household": $0] } ?? [:])
    }

    private static func notAllowed(_ message: String) -> Reply {
        .refused(status: 403, code: "not_allowed", message: message, details: [:])
    }

    private static func missing(_ resource: String, _ id: String) -> Reply {
        .refused(status: 404, code: "not_found", message: "Not found", details: ["resource": resource, "id": id])
    }

    private func withHouseholdNow(_ answer: [String: Any]) -> [String: Any] {
        var answer = answer
        let home = homes.first { $0.id == answer["household"] as? String }
        answer["household"] = home.flatMap(payload) ?? NSNull()
        return answer
    }

    /// Nil when the cook isn't in it.
    private func payload(_ home: Home) -> [String: Any]? {
        guard let role = home.members.first(where: { $0.id == me.id })?.role else {
            return nil
        }
        let members: [[String: Any]] = home.members.map {
            ["userId": $0.id, "version": Self.version(of: $0.role), "username": $0.username, "photoUrl": NSNull(), "role": $0.role]
        }
        let invites: [[String: Any]] = role != "owner" ? [] : home.invites.map {
            ["id": $0.id, "role": $0.role, "email": NSNull(), "expiresAt": Self.expiresAt]
        }
        let lists: [[String: Any]] = home.lists.map {
            ["id": $0.id, "version": Self.version(of: $0.name), "name": $0.name, "canDelete": canDelete($0, as: role), "items": [Any]()]
        }
        return [
            "id": home.id, "version": Self.version(of: home.name), "name": home.name, "myRole": role,
            "members": members, "invites": invites, "lists": lists,
        ]
    }

    private static let expiresAt = "2027-01-09T12:00:00.000Z"

    /// The same for the same value in every run, as `Hasher` is not.
    private static func version(of value: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [value], options: .sortedKeys)) ?? Data()
        return String(data.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 16)
    }
}
