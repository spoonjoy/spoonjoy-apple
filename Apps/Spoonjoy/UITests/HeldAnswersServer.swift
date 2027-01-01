import Foundation
import Network

/// A small server for the checks of what Spoonjoy says before it knows. It answers with spoonjoy-v2's own recorded answers
/// (`docs/source/spoonjoy-v2-api-recordings`) and holds each one back until the test lets it go.
///
/// The app gives up on a server it hears nothing from for 15 seconds (`APIRequestTimeout`), so a held answer begins at once and
/// sends a blank every few seconds, which JSON allows in front of its first brace: to the app it is a slow answer.
final class HeldAnswersServer: @unchecked Sendable {
    /// The cook in the recordings.
    static let accountID = "id_001"

    private struct Answer {
        let method: String
        let path: [String]
        let status: Int
        let body: Data
    }

    // Everything below is touched only on `queue`.
    private let queue = DispatchQueue(label: "held-answers")
    private var answers: [Answer] = []
    private var listener: NWListener?
    private var waiting: [(connection: NWConnection, body: Data)] = []
    private var letThrough: Set<String>?
    private var blanks: DispatchSourceTimer?
    private var heldCount = 0
    private var lastAsked = Date()
    private var log: [String] = []
    private var unknown: Set<String> = []

    /// Starts listening and returns the address to give the app.
    func start(recordings: URL) throws -> String {
        answers = try Self.read(recordings)
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: queue)
            receive(connection, so: Data())
        }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 10)
        guard let port = listener.port, port != .any else { throw URLError(.cannotConnectToHost) }
        self.listener = listener
        let blanks = DispatchSource.makeTimerSource(queue: queue)
        blanks.schedule(deadline: .now() + 4, repeating: 4)
        blanks.setEventHandler { [weak self] in
            self?.waiting.forEach { $0.connection.send(content: Self.chunk(Data(" ".utf8)), completion: .idempotent) }
        }
        blanks.resume()
        self.blanks = blanks
        return "http://localhost:\(port.rawValue)"
    }

    func stop() {
        queue.sync {
            blanks?.cancel()
            listener?.cancel()
            waiting.forEach { $0.connection.cancel() }
            waiting = []
        }
    }

    /// Holds every answer from now on, except to these paths.
    func hold(except paths: Set<String> = []) {
        queue.sync {
            waiting.forEach { $0.connection.cancel() }
            (waiting, letThrough, heldCount) = ([], paths, 0)
        }
    }

    /// Lets go of every held answer, and holds no more.
    func release() {
        queue.sync {
            letThrough = nil
            lastAsked = Date()
            waiting.forEach { finish($0.connection, $0.body) }
            waiting = []
        }
    }

    /// Whether something was held since the last `hold`, and the app then got every answer and stopped asking.
    func heldAndThenAnswered(within seconds: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if queue.sync(execute: { waiting.isEmpty && Date().timeIntervalSince(lastAsked) > 2 }) { return queue.sync { heldCount > 0 } }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    /// What the app asked since the last look, each with whether it was held.
    func takeLog() -> [String] {
        queue.sync {
            defer { log = [] }
            return log
        }
    }

    /// What the app asked that nothing is recorded for. It got a 404, so what it then showed isn't what a cook sees.
    var unanswered: [String] { queue.sync { unknown.sorted() } }

    // MARK: The recordings

    private static func read(_ folder: URL) throws -> [Answer] {
        struct Entry: Decodable { let name: String }
        let names = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: folder.appendingPathComponent("index.json"))).map(\.name)
        var found: [Answer] = []
        // The first good answer recorded for a route is the one it gets, so these come before the rest. A cook session that
        // belongs to no recipe here would be refused, so there is none.
        let first = ["shopping-list-read-full", "cook-session-read-empty"]
        let others = names.filter { !first.contains($0) && !$0.hasSuffix("-empty") && !$0.hasSuffix("-unchanged") }
        for name in first + others {
            let data = try Data(contentsOf: folder.appendingPathComponent("\(name).json"))
            guard let recording = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let endpoint = recording["endpoint"] as? String, let status = recording["status"] as? Int,
                  (200 ..< 300).contains(status), let body = recording["body"] as? [String: Any] else { continue }
            let parts = endpoint.split(separator: " ", maxSplits: 1).map(String.init)
            // Only what a launch or a page reads, and the two things the app reports: a check changes nothing of the cook's.
            guard parts.count == 2, parts[0] == "GET" || ["native-telemetry", "apns-device-register"].contains(name) else { continue }
            let whole = try name == "me-sync" ? withShopping(body, from: folder) : body
            let text = try String(decoding: JSONSerialization.data(withJSONObject: dated(whole, name: name)), as: UTF8.self)
            found.append(Answer(method: parts[0], path: segments(parts[1]), status: status, body: Data(text.utf8)))
        }
        return found
    }

    /// The recorded sync was made after the whole shopping list was taken off, so it gets the list as it was before.
    private static func withShopping(_ body: [String: Any], from folder: URL) throws -> [String: Any] {
        let list = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("shopping-list-read-full.json")))
        guard let list = ((((list as? [String: Any])?["body"] as? [String: Any])?["data"] as? [String: Any])?["shoppingList"] as? [String: Any])?["items"] as? [[String: Any]],
              var data = body["data"] as? [String: Any], let entries = data["entries"] as? [[String: Any]] else { return body }
        data["entries"] = entries.filter { $0["kind"] as? String != "shoppingItem" } + list.map {
            ["action": "upsert", "kind": "shoppingItem", "resourceId": $0["id"] ?? "", "updatedAt": $0["updatedAt"] ?? "", "payload": $0]
        }
        return body.merging(["data": data]) { $1 }
    }

    /// The recordings hold one made-up moment. A meal that is to be seen has to be this week's, and a sync has to be fresh.
    private static func dated(_ body: [String: Any], name: String) -> [String: Any] {
        guard var data = body["data"] as? [String: Any] else { return body }
        let now = ISO8601DateFormatter.string(from: Date(), timeZone: .gmt, formatOptions: [.withInternetDateTime, .withFractionalSeconds])
        switch name {
        case "me-sync":
            if let freshness = data["freshness"] as? [String: Any] {
                data["freshness"] = freshness.merging(["generatedAt": now, "lastValidatedAt": now]) { $1 }
            }
        case "plan-read":
            let today = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
            data["entries"] = (data["entries"] as? [[String: Any]])?.map { $0.merging(["date": today]) { $1 } }
        case "plan-sync":
            data["changes"] = [Any]()
        case "cooking-now":
            let tomorrow = ISO8601DateFormatter.string(from: Date().addingTimeInterval(86_400), timeZone: .gmt, formatOptions: [.withInternetDateTime, .withFractionalSeconds])
            data["recipes"] = (data["recipes"] as? [[String: Any]])?.map { $0.merging(["touchedAt": now, "expiresAt": tomorrow]) { $1 } }
        case "search":
            // It was recorded signed out, for "pasta". The check is signed in and looks for lemon, which is on the list too.
            data["query"] = "lemon"
            data["isAuthenticated"] = true
            let lemon: [String: Any] = [
                "type": "shopping-list-item", "id": "uuid_019", "ownerId": accountID, "ownerUsername": "contract_chef",
                "title": "lemon", "subtitle": "Shopping list item for contract_chef", "snippet": "lemon 1 whole produce citrus unchecked",
                "href": "/shopping-list", "canonicalUrl": "http://localhost/shopping-list", "imageUrl": NSNull(), "score": -0.5,
                "metadata": ["quantity": 1, "unit": "whole", "checked": false, "categoryKey": "produce", "iconKey": "citrus", "sortIndex": 4] as [String: Any],
            ]
            data["results"] = (data["results"] as? [[String: Any]] ?? []) + [lemon]
        default: break
        }
        return body.merging(["data": data]) { $1 }
    }

    private static func segments(_ path: String) -> [String] { path.split(separator: "/").map(String.init) }

    // MARK: HTTP, as much as the app needs

    private func receive(_ connection: NWConnection, so soFar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard let self else { return }
            let all = soFar + (data ?? Data())
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                if done || error != nil { connection.cancel() } else { receive(connection, so: all) }
                return
            }
            let head = String(decoding: all[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let length = head.first { $0.lowercased().hasPrefix("content-length:") }
                .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
            if all.count - all.distance(from: all.startIndex, to: end.upperBound) < length, !done, error == nil {
                receive(connection, so: all)
                return
            }
            let request = head[0].split(separator: " ").map(String.init)
            guard request.count >= 2 else { connection.cancel(); return }
            answer(connection, method: request[0], path: request[1].components(separatedBy: "?")[0])
        }
    }

    private func answer(_ connection: NWConnection, method: String, path: String) {
        let asked = Self.segments(path), isReport = path.hasSuffix("/telemetry")
        let found = answers.first { answer in
            answer.method == method && answer.path.count == asked.count
                && zip(answer.path, asked).allSatisfy { $0.hasPrefix("{") || $0 == $1 }
        }
        if !isReport { lastAsked = Date() }
        if found == nil { unknown.insert("\(method) \(path)") }
        // Nothing the app shows waits for what it reports, and a held report would use up one of its few connections.
        let holds = !isReport && letThrough.map { !$0.contains(path) } ?? false
        log.append("\(holds ? "held" : "answered") \(method) \(path)\(found == nil ? " (nothing recorded)" : "")")
        let status = found?.status ?? 404
        let body = found?.body ?? Data(#"{"ok":false,"requestId":"held-answers","error":{"code":"not_found","message":"Nothing recorded","status":404}}"#.utf8)
        let head = "HTTP/1.1 \(status) Recorded\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .idempotent)
        if holds {
            heldCount += 1
            waiting.append((connection, body))
        } else {
            finish(connection, body)
        }
    }

    private func finish(_ connection: NWConnection, _ body: Data) {
        connection.send(content: Self.chunk(body) + Data("0\r\n\r\n".utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    private static func chunk(_ data: Data) -> Data { Data("\(String(data.count, radix: 16))\r\n".utf8) + data + Data("\r\n".utf8) }
}
