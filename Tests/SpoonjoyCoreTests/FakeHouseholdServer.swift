import Foundation
@testable import SpoonjoyCore

/// The households API in memory, answering `chef_ari` as spoonjoy-v2 does: `api-v1-households.server.ts` for the routes,
/// `household-lists.server.ts` for who may change a list, and `api-v1.server.ts` for a change sent again, which is
/// answered with the household as it is by then and never with an invite's link. Requests arrive as the app sends them.
actor FakeHouseholdServer: URLSessionPerforming {
    static let me = "chef_ari"

    struct Failure: Error {
        let status: Int
        let code: String
        var message = "No."
        var details: [String: String] = [:]

        static func missing(_ resource: String) -> Failure {
            Failure(status: 404, code: "not_found", details: ["resource": resource, "id": "gone"])
        }
    }

    private struct Item { var text: String; var checked = false; let addedBy: String }
    private struct List { let name: String; let madeBy: String; var items: [(id: String, item: Item)] = [] }
    private struct Home {
        var name: String
        var members: [(id: String, role: String)]
        var invites: [(id: String, role: String)] = []
        var lists: [(id: String, list: List)] = []
    }

    private(set) var requests: [String] = []
    private(set) var bodies: [String: [String: JSONValue]] = [:]
    private var homes: [(id: String, home: Home)] = []
    /// What each accepted change was answered, and the request it answered, by `clientMutationId`.
    private var recorded: [String: (request: String, answer: [String: Any])] = [:]
    private var losesAnswer = Set<String>()
    private var failures: [String: Failure] = [:]
    /// How this server answers a new invite, which spoonjoy-v2 always gives with its link.
    enum InviteAnswer { case whole, hidden, withoutInvite }
    private var inviteAnswer = InviteAnswer.whole
    private var isOnline = true
    private var beforeReadArrives: (@Sendable () async throws -> Void)?
    private var beforeChangeArrives: (@Sendable () async throws -> Void)?

    // MARK: What the test arranges

    func keepInviteLinks(_ answer: InviteAnswer) { inviteAnswer = answer }
    func setOnline(_ online: Bool) { isOnline = online }
    func fail(_ clientMutationID: String, _ failure: Failure?) { failures[clientMutationID] = failure }
    /// The server takes this change, but its answer never arrives. Sent again, it is answered.
    func loseAnswer(to clientMutationID: String) { losesAnswer.insert(clientMutationID) }
    /// Runs `work` once, after the next read was answered and before the answer arrives.
    func whileNextReadTravels(_ work: @escaping @Sendable () async throws -> Void) { beforeReadArrives = work }
    /// The same for the next change.
    func whileNextChangeTravels(_ work: @escaping @Sendable () async throws -> Void) { beforeChangeArrives = work }
    func count(of method: String, _ path: String) -> Int { requests.filter { $0.hasPrefix("\(method) \(path)") }.count }

    /// Someone starts a household, with `chef_ari` in it and one list.
    func start(_ id: String, role: String = "member", items: [String] = []) {
        homes.append((id, Home(name: "Home \(id)", members: [("chef_jules", "owner"), (Self.me, role)], lists: [("list_\(id)", List(name: "Groceries", madeBy: "chef_jules"))])))
        items.forEach { add($0, to: id) }
    }

    /// Jules puts an item on the household's first list. Its id is "item_" and its words.
    func add(_ text: String, to home: String) {
        homes[index(home)!].home.lists[0].list.items.append(("item_\(text)", Item(text: text, addedBy: "jules")))
    }

    func setChecked(_ item: String, _ checked: Bool, in home: String) {
        let index = index(home)!
        homes[index].home.lists[0].list.items[homes[index].home.lists[0].list.items.firstIndex { $0.id == item }!].item.checked = checked
    }

    func removeItems(from home: String) { homes[index(home)!].home.lists[0].list.items = [] }
    func removeLists(from home: String) { homes[index(home)!].home.lists = [] }
    func removeMe(from home: String) { homes[index(home)!].home.members.removeAll { $0.id == Self.me } }
    func setMyRole(_ role: String, in home: String) {
        homes[index(home)!].home.members = homes[index(home)!].home.members.map { $0.id == Self.me ? ($0.id, role) : $0 }
    }

    /// "+" marks what is checked.
    func items(in home: String) -> [String] {
        homes[index(home)!].home.lists.flatMap(\.list.items).map { ($0.item.checked ? "+" : "") + $0.item.text }
    }

    private func index(_ home: String) -> Int? { homes.firstIndex { $0.id == home } }

    // MARK: Answers

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard isOnline else {
            throw URLError(.notConnectedToInternet)
        }
        let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let method = request.httpMethod ?? "GET"
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        requests.append("\(method) \(components.path)?\(components.query ?? "")")
        guard let id = body["clientMutationId"] as? String ?? query["clientMutationId"] else {
            let answer = Self.success(read(knowing: query["version"]), request)
            let work = beforeReadArrives
            beforeReadArrives = nil
            try await work?()
            return answer
        }
        bodies[id] = request.httpBody.flatMap { try? JSONDecoder().decode([String: JSONValue].self, from: $0) }
        let sent = "\(method) \(components.path) \(body.sorted { $0.key < $1.key })"
        if let earlier = recorded[id] {
            guard earlier.request == sent else {
                return Self.failure(Failure(status: 409, code: "idempotency_conflict"), request)
            }
            return Self.success(now(earlier.answer), request)
        }
        if let failure = failures[id] {
            return Self.failure(failure, request)
        }
        switch change(method, components.path.split(separator: "/").dropFirst(2).map(String.init), body, id) {
        case .failure(let failure):
            return Self.failure(failure, request)
        case .success(let answer):
            var saved = answer.data
            if var invite = saved["invite"] as? [String: Any] {
                invite["url"] = NSNull()
                saved["invite"] = invite
            }
            recorded[id] = (sent, saved)
            let arriving = Self.success(now(answer.data), request)
            let work = beforeChangeArrives
            beforeChangeArrives = nil
            try await work?()
            if losesAnswer.remove(id) != nil {
                throw URLError(.timedOut)
            }
            return arriving
        }
    }

    private func read(knowing version: String?) -> [String: Any] {
        let mine = homes.indices.compactMap(payload)
        let now = Self.version(of: mine)
        return version == now ? ["changed": false, "version": now] : ["changed": true, "version": now, "households": mine]
    }

    /// An answer with its household as it is now.
    private func now(_ answer: [String: Any]) -> [String: Any] {
        var answer = answer
        answer["household"] = (answer["household"] as? String).flatMap(index).flatMap(payload) ?? NSNull()
        return answer
    }

    private func payload(_ index: Int) -> [String: Any]? {
        let (id, home) = homes[index]
        guard let role = home.members.first(where: { $0.id == Self.me })?.role else {
            return nil
        }
        return [
            "id": id, "version": Self.version(of: home.name), "name": home.name, "myRole": role,
            "members": home.members.map { member in
                ["userId": member.id, "version": Self.version(of: member.role), "username": String(member.id.dropFirst(5)), "photoUrl": NSNull(), "role": member.role]
            },
            "invites": role != "owner" ? [] : home.invites.map { ["id": $0.id, "role": $0.role, "email": NSNull(), "expiresAt": "2027-01-09T12:00:00.000Z"] },
            "lists": home.lists.map { list in
                let items = list.list.items.map { ["id": $0.id, "text": $0.item.text, "checked": $0.item.checked, "addedBy": $0.item.addedBy] as [String: Any] }
                return ["id": list.id, "version": Self.version(of: [list.list.name, items] as [Any]), "name": list.list.name, "canDelete": role == "owner" || list.list.madeBy == Self.me, "items": items]
            }
        ]
    }

    private struct Answer { let data: [String: Any] }

    private func change(_ method: String, _ path: [String], _ body: [String: Any], _ clientMutationID: String) -> Result<Answer, Failure> {
        if path == ["households"] {
            homes.append((clientMutationID, Home(name: body["name"] as! String, members: [(Self.me, "owner")])))
            return .success(Answer(data: ["created": true, "household": clientMutationID]))
        }
        if path == ["household-invites", "accept"] {
            let id = (body["inviteUrl"] as! String).split(separator: "/").last.map(String.init)!
            let joined = !homes[index(id)!].home.members.contains { $0.id == Self.me }
            if joined {
                homes[index(id)!].home.members.append((Self.me, "member"))
            }
            return .success(Answer(data: ["joined": joined, "household": id]))
        }
        guard let home = index(path[1]), let role = homes[home].home.members.first(where: { $0.id == Self.me })?.role else {
            return .failure(.missing("household"))
        }
        let part = path.count > 3 ? path[3] : ""
        let isStale = { (current: String) in body["baseVersion"].map { $0 as? String != current } ?? false }
        var answer: [String: Any] = ["household": path[1]]
        switch (method, path.dropFirst(2).first, path.count) {
        case ("PATCH", nil, _):
            guard !isStale(Self.version(of: homes[home].home.name)) else {
                return .failure(Failure(status: 409, code: "edit_conflict"))
            }
            homes[home].home.name = body["name"] as! String
        case ("PATCH", "members", _):
            homes[home].home.members = homes[home].home.members.map { $0.id == part ? (part, body["role"] as! String) : $0 }
        case ("DELETE", "members", _):
            homes[home].home.members.removeAll { $0.id == part }
        case ("POST", "invites", _):
            homes[home].home.invites.append((clientMutationID, body["role"] as! String))
            if inviteAnswer != .withoutInvite {
                let url: Any = inviteAnswer == .whole ? "https://spoonjoy.app/join/\(clientMutationID)" : NSNull()
                answer["invite"] = ["id": clientMutationID, "url": url, "role": body["role"]!, "expiresAt": "2027-01-09T12:00:00.000Z"]
            }
        case ("DELETE", "invites", _):
            homes[home].home.invites.removeAll { $0.id == part }
        case ("POST", "lists", 3):
            homes[home].home.lists.append((clientMutationID, List(name: body["name"] as! String, madeBy: Self.me)))
            answer["listId"] = clientMutationID
        case ("DELETE", "lists", 4):
            homes[home].home.lists.removeAll { $0.id == part }
        default:
            guard let list = homes[home].home.lists.firstIndex(where: { $0.id == part }) else {
                return .failure(.missing("household_list"))
            }
            guard role != "viewer" else {
                return .failure(Failure(status: 403, code: "not_allowed", message: "View-only members can't change shared lists."))
            }
            let item = homes[home].home.lists[list].list.items.firstIndex { $0.id == path.last }
            switch (method, item) {
            case ("POST", _):
                let id = "item_\(clientMutationID)"
                homes[home].home.lists[list].list.items.append((id, Item(text: body["text"] as! String, addedBy: "ari")))
                answer["itemId"] = id
            case ("PATCH", nil):
                return .failure(.missing("household_list_item"))
            case ("PATCH", let item?):
                homes[home].home.lists[list].list.items[item].item.checked = body["checked"] as! Bool
            case (_, let item?):
                homes[home].home.lists[list].list.items.remove(at: item)
            default:
                break
            }
        }
        return .success(Answer(data: answer))
    }

    private static func version(of value: Any) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [value], options: .sortedKeys)
        return String(data.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 16)
    }

    private static func success(_ data: [String: Any], _ request: URLRequest) -> (Data, URLResponse) {
        respond(["ok": true, "requestId": "req", "data": data], 200, request)
    }

    private static func failure(_ failure: Failure, _ request: URLRequest) -> (Data, URLResponse) {
        respond(["ok": false, "requestId": "req", "error": [
            "code": failure.code, "message": failure.message, "status": failure.status, "details": failure.details
        ]], failure.status, request)
    }

    private static func respond(_ object: [String: Any], _ status: Int, _ request: URLRequest) -> (Data, URLResponse) {
        (
            try! JSONSerialization.data(withJSONObject: object),
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        )
    }
}
