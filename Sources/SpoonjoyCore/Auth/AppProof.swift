import CryptoKit
import DeviceCheck
import Foundation
import Synchronization

/// Apple's App Attest on this device. The app hands in the system's; tests use their own.
public protocol AppAttester: Sendable {
    var isSupported: Bool { get }
    func makeKey() async throws -> String
    /// Asks Apple to say that our app made this key.
    func attest(_ key: String, hash: Data) async throws -> Data
    func sign(_ key: String, hash: Data) async throws -> Data
}

/// Shows the server that a sign-in comes from the real app on a real device. Nobody sees it, and it holds a sign-in up
/// for `patience` at most. The server's half is app/lib/app-attest.server.ts in spoonjoy-v2.
///
/// The device makes a key, and Apple says it's our app's. Then it signs each sign-in request, with a challenge the
/// server gave out and takes once.
public actor AppProof {
    public static let header = "X-App-Proof"

    /// What the header says when there's no proof. The server lets the request through and counts why. After the word comes
    /// how far it got and what stopped it, such as `failed attest_invalid_key` or `late attest`.
    public enum Without: String, Sendable {
        /// This device can't make one, such as the simulator.
        case unsupported
        /// Apple or the server didn't answer.
        case unavailable
        /// This device or the server said no.
        case failed
        /// It took longer than `patience`.
        case late
    }

    private enum Failure: Error { case unreachable, refused }

    /// What a proof takes, in order. The server knows these names and the ones in `Stopped.reason`.
    private enum Step: String { case challenge, make, attest, keep, sign }

    /// What went wrong, and where.
    private struct Stopped: Error {
        var step: Step
        var cause: any Error

        /// Keeps the step an error already names.
        static func from(_ error: any Error, at step: Step) -> Stopped {
            error as? Stopped ?? Stopped(step: step, cause: error)
        }

        var keyIsGone: Bool { (cause as? DCError)?.code == .invalidKey }

        var header: String {
            let without: Without = switch cause {
            case Failure.unreachable: .unavailable
            case let error as DCError where error.code == .serverUnavailable: .unavailable
            default: .failed
            }
            return "\(without.rawValue) \(step.rawValue)_\(reason)"
        }

        private var reason: String {
            switch cause {
            case Failure.unreachable: "unreachable"
            case Failure.refused: "refused"
            case let error as DCError:
                switch error.code {
                case .unknownSystemFailure: "unknown_system_failure"
                case .featureUnsupported: "feature_unsupported"
                case .invalidInput: "invalid_input"
                case .invalidKey: "invalid_key"
                case .serverUnavailable: "server_unavailable"
                default: "other"
                }
            default: "other"
            }
        }
    }

    struct Challenge: Decodable, Equatable { var challenge: String; var expiresInSeconds: Double }
    struct Kept: Decodable, Equatable { var kept: Bool }
    private struct Key: Encodable { var key: String; var challenge: String; var attestation: Data }
    private struct Proof: Encodable { var key: String; var challenge: String; var assertion: Data }

    private let configuration: APIClientConfiguration
    private let transport: URLSessionAPITransport
    private let suite: String?
    private let patience: Duration
    private let attester: any AppAttester
    /// A server knows only the keys it was given, so each has its own.
    private let keyName: String
    private let newKeyName: String
    private var held: (challenge: String, until: Date)?
    private var preparing: Task<Void, any Error>?
    /// Proofs still being made after their request went without.
    private var overdue: Set<UUID> = []
    private var making: Set<UUID> = []
    /// Proofs that have their key and challenge, and only need the device to sign.
    private var signing: Set<UUID> = []
    /// What getting ready is waiting for.
    private var step = Step.challenge
    /// Once Apple or the server refuses a key, another would go the same way, so it waits for the next launch.
    /// Until then, each request says what that was.
    private var refused: Stopped?
    /// Goes up when the key is forgotten, so one still being made isn't kept for whoever comes next.
    private var turn = 0

    /// `suite` names the defaults the key's name is kept in, or nil for the app's own.
    public init(
        baseURL: URL,
        attester: any AppAttester,
        session: any URLSessionPerforming = URLSession.shared,
        suite: String? = nil,
        patience: Duration = .seconds(1.5)
    ) {
        configuration = APIClientConfiguration(baseURL: baseURL)
        transport = URLSessionAPITransport(session: session)
        self.suite = suite
        self.patience = patience
        self.attester = attester
        keyName = "AppProof.key.\(baseURL.absoluteString)"
        newKeyName = "AppProof.newKey.\(baseURL.absoluteString)"
    }

    /// Without a suite, these are the app's own.
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    /// Gets a key and a challenge ready, so the next proof is quick. Call it when somebody might be about to sign in.
    public func prepare() async {
        guard attester.isSupported else { return }
        try? await getReady()
    }

    /// The same request, with its proof or the reason there is none.
    public nonisolated func proving(_ request: APIRequestBuilder) async throws -> APIRequestBuilder {
        let path = try request.urlRequest(configuration: configuration).url.path
        let proof = await proof(method: request.method.rawValue, path: path, body: request.body ?? Data())
        return request.adding(header: Self.header, value: proof)
    }

    private nonisolated func proof(method: String, path: String, body: Data) async -> String {
        guard attester.isSupported else { return Without.unsupported.rawValue }
        // One slow answer is enough of a wait. Until it comes, the rest go without at once.
        if let late = await stillLate { return late }
        let id = UUID()
        // A task group would wait for the slow one, so whichever is first answers.
        return await withCheckedContinuation { continuation in
            let first = First(continuation)
            Task { first.answer(await self.make(id, method: method, path: path, body: body)) }
            Task {
                try? await Task.sleep(for: patience)
                // Said first, so whoever asks next already knows not to wait.
                first.answer(await self.isOverdue(id))
            }
        }
    }

    /// Call it with the header a response carries, if any. `unknown` means the server no longer has this key.
    public func heard(_ answer: String?) {
        guard answer == "unknown" else { return }
        forget()
        Task { await prepare() }
    }

    /// Somebody signed in. Whoever signs in next on this device gets their own key, so none ties two accounts together.
    public func signedIn() {
        forget()
    }

    private func forget() {
        turn += 1
        defaults.removeObject(forKey: keyName)
        defaults.removeObject(forKey: newKeyName)
    }

    private func late(_ id: UUID) -> String { "\(Without.late.rawValue) \((signing.contains(id) ? .sign : step).rawValue)" }

    private var stillLate: String? { overdue.first.map(late) }

    private func isOverdue(_ id: UUID) -> String {
        if making.contains(id) { overdue.insert(id) }
        return late(id)
    }

    private func make(_ id: UUID, method: String, path: String, body: Data) async -> String {
        making.insert(id)
        defer {
            making.remove(id)
            signing.remove(id)
            overdue.remove(id)
        }
        return await sign(id, method: method, path: path, body: body)
    }

    private func sign(_ id: UUID, method: String, path: String, body: Data) async -> String {
        do {
            let end = [method, path, Self.hex(SHA256.hash(data: body))].joined(separator: "\n")
            let proof: Proof
            do {
                proof = try await signed(id, end)
            } catch let stopped as Stopped where stopped.keyIsGone {
                // Keys don't move to a new device, but what we remember about them does.
                forget()
                proof = try await signed(id, end)
            }
            return try JSONEncoder().encode(proof).base64EncodedString()
        } catch {
            return Stopped.from(error, at: .sign).header
        }
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private func signed(_ id: UUID, _ end: String) async throws -> Proof {
        let (key, challenge) = try await take()
        signing.insert(id)
        defer { signing.remove(id) }
        do {
            let assertion = try await attester.sign(key, hash: Data(SHA256.hash(data: Data("\(challenge)\n\(end)".utf8))))
            return Proof(key: key, challenge: challenge, assertion: assertion)
        } catch {
            throw Stopped(step: .sign, cause: error)
        }
    }

    /// The key, and a challenge nobody else gets.
    private func take() async throws -> (key: String, challenge: String) {
        guard let ready = self.ready else {
            try await getReady()
            return try await take()
        }
        held = nil
        return ready
    }

    private var ready: (key: String, challenge: String)? {
        guard let key = defaults.string(forKey: keyName), let held, held.until > .now else { return nil }
        return (key, held.challenge)
    }

    /// One at a time, so two callers never make two keys. It looks again after waiting, because the key can be
    /// forgotten meanwhile.
    private func getReady() async throws {
        while ready == nil {
            if let preparing {
                try await preparing.value
                continue
            }
            let task = Task {
                defer { preparing = nil }
                do {
                    if defaults.string(forKey: keyName) == nil { try await register() }
                    if held.map({ $0.until <= .now }) ?? true { held = try await challenge() }
                } catch {
                    throw Stopped.from(error, at: step)
                }
            }
            preparing = task
            try await task.value
        }
    }

    private func register() async throws {
        if let refused { throw refused }
        let turn = turn
        let challenge = try await challenge().challenge
        let remembered = defaults.string(forKey: newKeyName)
        do {
            let key: String
            if let remembered {
                key = remembered
            } else {
                step = .make
                key = try await attester.makeKey()
                guard turn == self.turn else { return }
                defaults.set(key, forKey: newKeyName)
            }
            step = .attest
            let attestation = try await attester.attest(key, hash: Data(SHA256.hash(data: Data(challenge.utf8))))
            step = .keep
            let answer: Kept = try await post(pathComponents: ["api", "v1", "native", "app-key"], Key(key: key, challenge: challenge, attestation: attestation))
            guard answer.kept else { throw Failure.refused }
            guard turn == self.turn else { return }
            defaults.set(key, forKey: keyName)
            defaults.removeObject(forKey: newKeyName)
        } catch let error as DCError where error.code == .serverUnavailable {
            // Apple asks for the same key again later.
            throw error
        } catch {
            // Apple attests a key once, so this one is spent.
            if turn == self.turn { defaults.removeObject(forKey: newKeyName) }
            // One we remember may have been made on another device, which says nothing about the next.
            let moved = remembered != nil && (error as? DCError)?.code == .invalidKey
            if case Failure.unreachable = error {} else if !moved { refused = Stopped(step: step, cause: error) }
            throw error
        }
    }

    private func challenge() async throws -> (challenge: String, until: Date) {
        step = .challenge
        let sent = Date.now
        let answer: Challenge = try await post(pathComponents: ["api", "v1", "native", "app-challenge"], nil)
        // A minute early, so it can't run out on the way.
        return (answer.challenge, sent.addingTimeInterval(answer.expiresInSeconds - 60))
    }

    private func post<Answer: Decodable & Equatable & Sendable>(pathComponents: [String], _ key: Key?) async throws -> Answer {
        let request = APIRequestBuilder(
            method: .post,
            pathComponents: pathComponents,
            queryItems: [],
            headers: key == nil ? [:] : ["Content-Type": "application/json"],
            body: try key.map { try JSONEncoder().encode($0) },
            responseCachePolicy: .privateNoStore
        )
        // Whatever went wrong on the way says nothing about the key, and a server without App Attest answers 404.
        guard let answer = try? await transport.send(request, configuration: configuration, decode: Answer.self) else {
            throw Failure.unreachable
        }
        return answer.data
    }
}

/// Gives a continuation the first answer and drops the rest.
private final class First: Sendable {
    private let waiting: Mutex<CheckedContinuation<String, Never>?>

    init(_ continuation: CheckedContinuation<String, Never>) { waiting = Mutex(continuation) }

    func answer(_ value: String) {
        let first = waiting.withLock { waiting in
            defer { waiting = nil }
            return waiting
        }
        first?.resume(returning: value)
    }
}
