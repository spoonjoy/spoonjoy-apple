import Foundation
@testable import SpoonjoyCore

/// The meal plan API as spoonjoy-v2's docs/api.md describes it, in memory. Requests arrive as the app sends them.
actor FakePlanServer: URLSessionPerforming {
    struct Refusal: Sendable {
        /// What `error.details.entry` says of the meal: nothing, that it is gone, or that it is still there.
        enum Meal: Sendable { case unsaid, gone, there }

        let status: Int
        let code: String
        var message = "No."
        var meal = Meal.unsaid

        var details: [String: Any] {
            switch meal {
            case .unsaid: [:]
            case .gone: ["entry": NSNull()]
            case .there: ["entry": ["id": "entry"]]
            }
        }
    }

    private(set) var requests: [String] = []
    /// The JSON bodies sent, by `clientMutationId`.
    private(set) var bodies: [String: [String: JSONValue]] = [:]
    private var entries: [String: [String: Any]] = [:]
    private var log: [String] = []
    private var refusals: [String: Refusal] = [:]
    private var oldestCursor = 0
    private var changesPerPage = 50
    private var isOnline = true

    static func entryID(for clientMutationID: String) -> String {
        "entry_\(clientMutationID)"
    }

    // MARK: What the test arranges

    func refuse(_ clientMutationID: String, _ refusal: Refusal) { refusals[clientMutationID] = refusal }
    func accept(_ clientMutationID: String) { refusals[clientMutationID] = nil }
    func setOnline(_ online: Bool) { isOnline = online }
    func forgetChanges() { oldestCursor = log.count + 1 }
    func setChangesPerPage(_ count: Int) { changesPerPage = count }
    func ids() -> [String] { entries.keys.sorted() }
    func day(of id: String) -> String? { entries[id]?["date"] as? String }
    func isListed(_ id: String) -> Bool { entries[id]?["onShoppingList"] as? Bool == true }
    func count(of method: String, _ path: String) -> Int { requests.filter { $0.hasPrefix("\(method) \(path)") }.count }

    /// Someone plans this from another device.
    func plan(_ id: String, on date: String, _ mealType: String = "dinner") {
        put(id, ["kind": "recipe", "date": date, "mealType": mealType, "recipeId": "recipe_\(id)"])
    }

    func remove(_ id: String) {
        entries[id] = nil
        log.append(id)
    }

    // MARK: Answers

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard isOnline else {
            throw URLError(.notConnectedToInternet)
        }
        let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let method = request.httpMethod ?? "GET"
        requests.append("\(method) \(components.path)?\(components.query ?? "")")
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        if let id = body["clientMutationId"] as? String ?? query["clientMutationId"] {
            bodies[id] = request.httpBody.flatMap { try? JSONDecoder().decode([String: JSONValue].self, from: $0) }
            if let refusal = refusals[id] {
                return Self.failure(refusal, request)
            }
        }
        let entryID = components.path.split(separator: "/").last.map(String.init)!
        switch (method, components.path) {
        case ("GET", "/api/v1/plan"):
            let days = query["from"]!...query["to"]!
            return Self.success([
                "firstDayOfWeek": 1, "syncCursor": "c\(log.count)",
                "entries": entries.values.filter { days.contains($0["date"] as! String) }
            ], request)
        case ("GET", "/api/v1/plan/sync"):
            let from = Int(query["cursor"]!.dropFirst())!
            guard from >= oldestCursor else {
                return Self.failure(Refusal(status: 400, code: "invalid_cursor"), request)
            }
            let page = log.dropFirst(from).prefix(changesPerPage)
            return Self.success([
                "changes": page.map { id in
                    ["id": id, "action": entries[id] == nil ? "delete" : "upsert", "entry": entries[id] as Any? ?? NSNull()]
                },
                "nextCursor": "c\(from + page.count)", "hasMore": from + page.count < log.count
            ], request)
        case ("POST", "/api/v1/plan/entries"):
            let id = Self.entryID(for: body["clientMutationId"] as! String)
            if entries[id] == nil, log.contains(id) {
                return Self.success(["created": false, "removed": true, "id": id, "entry": NSNull()], request)
            }
            put(id, body)
            return Self.success(["created": true, "removed": false, "id": id, "entry": entries[id]!], request)
        case ("POST", "/api/v1/plan/shopping-list"):
            let days = (body["from"] as! String)...(body["to"] as! String)
            for (id, entry) in entries where entry["kind"] as? String == "recipe" && days.contains(entry["date"] as! String) {
                entries[id]!["onShoppingList"] = true
                log.append(id)
            }
            return Self.success(["added": 1, "missing": 0], request)
        case ("PATCH", _):
            guard entries[entryID] != nil else {
                return Self.failure(log.contains(entryID)
                    ? Refusal(status: 409, code: "edit_conflict", meal: .gone)
                    : Refusal(status: 404, code: "not_found"), request)
            }
            entries[entryID]!["date"] = body["date"]
            entries[entryID]!["mealType"] = body["mealType"]
            log.append(entryID)
            return Self.success(["entry": entries[entryID]!], request)
        default:
            guard log.contains(entryID) else {
                return Self.failure(Refusal(status: 404, code: "not_found"), request)
            }
            remove(entryID)
            return Self.success(["removed": true, "id": entryID], request)
        }
    }

    private func put(_ id: String, _ body: [String: Any]) {
        let recipeID = body["recipeId"] as? String
        entries[id] = [
            "id": id, "date": body["date"]!, "mealType": body["mealType"]!, "position": 0, "kind": body["kind"]!,
            "recipe": recipeID.map { ["id": $0, "title": "Server \($0)", "coverImageUrl": NSNull(), "state": "available"] } as Any? ?? NSNull(),
            "title": body["title"] ?? "", "note": body["note"] ?? "", "scaleFactor": body["scaleFactor"] ?? 1, "onShoppingList": false
        ]
        log.append(id)
    }

    private static func success(_ data: [String: Any], _ request: URLRequest) -> (Data, URLResponse) {
        respond(["ok": true, "requestId": "req", "data": data], 200, request)
    }

    private static func failure(_ refusal: Refusal, _ request: URLRequest) -> (Data, URLResponse) {
        respond(["ok": false, "requestId": "req", "error": [
            "code": refusal.code, "message": refusal.message, "status": refusal.status, "details": refusal.details
        ]], refusal.status, request)
    }

    private static func respond(_ object: [String: Any], _ status: Int, _ request: URLRequest) -> (Data, URLResponse) {
        (
            try! JSONSerialization.data(withJSONObject: object),
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        )
    }
}

/// Sends queued changes to a `FakePlanServer` through the app's own transport. The account sync before them is empty.
struct FakePlanSyncTransport: NativeSyncTransport {
    let server: FakePlanServer

    func bootstrap(request _: APIRequest, configuration _: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
        .success(cursor: nil, tombstones: [])
    }

    func send(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        try await URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(session: server)).send(mutation, configuration: configuration)
    }
}
