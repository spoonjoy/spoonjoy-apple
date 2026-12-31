import Foundation
@testable import SpoonjoyCore

/// The meal plan API in memory, answering as spoonjoy-v2 does: `api-v1-plan.server.ts` for the plan, `plan.ts` for the
/// rules, and `api-idempotency.server.ts` for a change sent again, whose recorded answer comes back as it was for a day.
/// A change that failed is not recorded, so it runs again. Requests arrive as the app sends them.
actor FakePlanServer: URLSessionPerforming {
    struct Refusal: Error {
        /// What `error.details` says of the meal: nothing, that it was never here, that it is gone, or that it is still there.
        enum Meal: Sendable { case unsaid, unknown, gone, there }

        let status: Int
        let code: String
        var message = "No."
        var meal = Meal.unsaid

        var details: [String: Any] {
            switch meal {
            case .unsaid: [:]
            case .unknown: ["resource": "plan_entry", "entryId": "entry"]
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
    /// What each accepted change was answered, and the request it answered, by `clientMutationId`.
    private var recorded: [String: (request: String, answer: [String: Any])] = [:]
    private var losesAnswer = Set<String>()
    private var refusals: [String: Refusal] = [:]
    private var oldestCursor = 0
    private var changesPerPage = 50
    private var isOnline = true
    private var hasPlanner = true
    private var holdsReads = false
    private var heldReads: [CheckedContinuation<Void, Never>] = []

    static func entryID(for clientMutationID: String) -> String {
        "entry_\(clientMutationID)"
    }

    /// A plan that never had a meal answers a plain time; any other, a place in its changes.
    private static func cursor(after changes: Int) -> String {
        changes == 0 ? "1970-01-01T00:00:00.000Z" : "v1.\(changes)"
    }

    // MARK: What the test arranges

    func refuse(_ clientMutationID: String, _ refusal: Refusal) { refusals[clientMutationID] = refusal }
    func accept(_ clientMutationID: String) { refusals[clientMutationID] = nil }
    /// The server takes this change, but its answer never arrives. Sent again, it is answered.
    func loseAnswer(to clientMutationID: String) { losesAnswer.insert(clientMutationID) }
    /// A day passes: the server no longer knows the changes it was sent.
    func forgetAnswers() { recorded = [:] }
    func setOnline(_ online: Bool) { isOnline = online }
    /// A server from before the meal planner: it knows none of the plan's addresses.
    func dropPlanner() { hasPlanner = false }
    /// The same server, updated.
    func gainPlanner() { hasPlanner = true }
    /// The server is slow: from now on, reading the plan gets no answer until `answerReads`.
    func holdReads() { holdsReads = true }
    func answerReads() {
        holdsReads = false
        heldReads.forEach { $0.resume() }
        heldReads = []
    }
    /// Waits until the app is waiting for the plan, or for this many answers.
    func waitForHeldRead(_ count: Int = 1) async {
        while heldReads.count < count {
            await Task.yield()
        }
    }
    func forgetChanges() { oldestCursor = log.count }
    func setChangesPerPage(_ count: Int) { changesPerPage = count }
    func ids() -> [String] { entries.keys.sorted() }
    func day(of id: String) -> String? { entries[id]?["date"] as? String }
    func isListed(_ id: String) -> Bool { entries[id]?["onShoppingList"] as? Bool == true }
    func count(of method: String, _ path: String) -> Int { requests.filter { $0.hasPrefix("\(method) \(path)") }.count }

    /// Someone plans this from another device.
    func plan(_ id: String, on date: String, _ mealType: String = "dinner") {
        put(id, ["kind": "recipe", "date": date, "mealType": mealType, "recipeId": "recipe_\(id)"])
    }

    /// Someone plans a recipe this device may be planning too, from another device.
    func planAgain(_ id: String, recipe: String, scaleFactor: Double, on date: String) {
        put(id, ["kind": "recipe", "date": date, "mealType": "dinner", "recipeId": recipe, "scaleFactor": scaleFactor])
    }

    /// Someone moves this from another device.
    func move(_ id: String, to date: String) {
        entries[id]!["date"] = date
        log.append(id)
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
        guard hasPlanner else {
            return Self.failure(Refusal(status: 404, code: "not_found", message: "Unknown Spoonjoy API v1 endpoint: \(components.path)"), request)
        }
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        guard let id = body["clientMutationId"] as? String ?? query["clientMutationId"] else {
            // What the server read before it went slow is what it answers.
            let answer = read(components.path, query, request)
            if holdsReads {
                await withCheckedContinuation { heldReads.append($0) }
            }
            return answer
        }
        bodies[id] = request.httpBody.flatMap { try? JSONDecoder().decode([String: JSONValue].self, from: $0) }
        let sent = "\(method) \(components.path) \(body.sorted { $0.key < $1.key })"
        if let earlier = recorded[id] {
            guard earlier.request == sent else {
                return Self.failure(Refusal(status: 409, code: "idempotency_conflict"), request)
            }
            return Self.success(earlier.answer, request)
        }
        if let refusal = refusals[id] {
            return Self.failure(refusal, request)
        }
        switch write(method, components.path, body, id) {
        case .failure(let refusal):
            return Self.failure(refusal, request)
        case .success(let answer):
            recorded[id] = (sent, answer.data)
            if losesAnswer.remove(id) != nil {
                throw URLError(.timedOut)
            }
            return Self.success(answer.data, request)
        }
    }

    private func read(_ path: String, _ query: [String: String], _ request: URLRequest) -> (Data, URLResponse) {
        if path == "/api/v1/plan" {
            let days = query["from"]!...query["to"]!
            return Self.success([
                "firstDayOfWeek": 1, "syncCursor": Self.cursor(after: log.count),
                "entries": entries.values.filter { days.contains($0["date"] as! String) }
            ], request)
        }
        let from = query["cursor"]!.hasPrefix("v1.") ? Int(query["cursor"]!.dropFirst(3))! : 0
        guard from >= oldestCursor else {
            return Self.failure(Refusal(status: 400, code: "invalid_cursor"), request)
        }
        // Each meal comes once, at its last change, as it is now.
        let waiting = log.indices.dropFirst(from).filter { log.lastIndex(of: log[$0]) == $0 }
        let page = waiting.prefix(changesPerPage)
        return Self.success([
            "changes": page.map { index in
                let id = log[index]
                return ["id": id, "action": entries[id] == nil ? "delete" : "upsert", "entry": entries[id] as Any? ?? NSNull()]
            },
            "nextCursor": Self.cursor(after: page.last.map { $0 + 1 } ?? from), "hasMore": page.count < waiting.count
        ], request)
    }

    private struct Answer { let data: [String: Any] }

    private func write(_ method: String, _ path: String, _ body: [String: Any], _ clientMutationID: String) -> Result<Answer, Refusal> {
        let entryID = path.split(separator: "/").last.map(String.init)!
        switch (method, path) {
        case ("POST", "/api/v1/plan/entries"):
            let id = Self.entryID(for: clientMutationID)
            let isNew = !log.contains(id)
            if isNew {
                put(id, body)
            }
            return .success(Answer(data: ["created": isNew, "removed": entries[id] == nil, "id": id, "entry": entries[id] as Any? ?? NSNull()]))
        case ("POST", "/api/v1/plan/shopping-list"):
            let days = (body["from"] as! String)...(body["to"] as! String)
            for (id, entry) in entries where entry["kind"] as? String == "recipe" && days.contains(entry["date"] as! String) {
                entries[id]!["onShoppingList"] = true
                log.append(id)
            }
            return .success(Answer(data: ["added": 1, "missing": 0]))
        case _ where path.hasPrefix("/api/v1/shopping-list"):
            return .success(Answer(data: [:]))
        case _ where !log.contains(entryID):
            return .failure(Refusal(status: 404, code: "not_found", meal: .unknown))
        case ("PATCH", _):
            guard let entry = entries[entryID] else {
                return .failure(Refusal(status: 409, code: "edit_conflict", meal: .gone))
            }
            if entry["date"] as? String != body["date"] as? String || entry["mealType"] as? String != body["mealType"] as? String {
                entries[entryID]!["date"] = body["date"]
                entries[entryID]!["mealType"] = body["mealType"]
                log.append(entryID)
            }
            return .success(Answer(data: ["entry": entries[entryID]!]))
        default:
            if entries[entryID] != nil {
                remove(entryID)
            }
            return .success(Answer(data: ["removed": true, "id": entryID]))
        }
    }

    private func put(_ id: String, _ body: [String: Any]) {
        let recipeID = body["recipeId"] as? String
        // What JavaScript's trim takes, of the characters the tests send.
        let trimmed = { (key: String) in (body[key] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " \n\u{FEFF}")) }
        entries[id] = [
            "id": id, "date": body["date"]!, "mealType": body["mealType"]!, "position": 0, "kind": body["kind"]!,
            "recipe": recipeID.map { ["id": $0, "title": "Server \($0)", "coverImageUrl": NSNull(), "state": "available"] } as Any? ?? NSNull(),
            "title": trimmed("title"), "note": trimmed("note"), "scaleFactor": body["scaleFactor"] ?? 1, "onShoppingList": false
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

/// Sends queued changes to a server in memory through the app's own transport. The account sync before them is empty, or
/// fails as `download` does.
struct FakePlanSyncTransport: NativeSyncTransport {
    let server: any URLSessionPerforming
    var download: @Sendable () throws -> Void = {}

    func bootstrap(request _: APIRequest, configuration _: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
        try download()
        return .success(cursor: nil, tombstones: [])
    }

    func send(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        try await URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(session: server)).send(mutation, configuration: configuration)
    }
}
