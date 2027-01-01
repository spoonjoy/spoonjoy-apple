import CryptoKit
import DeviceCheck
import Foundation
import Synchronization
import Testing
@testable import SpoonjoyCore

/// A device whose Secure Enclave we can steer.
private final class FakeDevice: AppAttester {
    struct State {
        var made = 0
        var attested: [String] = []
        var signed: [(key: String, hash: Data)] = []
        var attestError: (any Error)?
        /// Keys that aren't on this device.
        var gone: Set<String> = []
        /// While true, Apple is still thinking.
        var stuck = false
        var stuckMaking = false
        var stuckSigning = false
    }

    let isSupported: Bool
    let state = Mutex(State())
    var now: State { state.withLock { $0 } }

    init(isSupported: Bool = true) { self.isSupported = isSupported }

    func makeKey() async throws -> String {
        let key = state.withLock { $0.made += 1; return "key\($0.made)" }
        while now.stuckMaking { await pause() }
        return key
    }

    func attest(_ key: String, hash: Data) async throws -> Data {
        while now.stuck { await pause() }
        return try state.withLock {
            if let error = $0.attestError { throw error }
            if $0.gone.contains(key) { throw DCError(.invalidKey) }
            $0.attested.append(key)
            return Data("attested".utf8)
        }
    }

    func sign(_ key: String, hash: Data) async throws -> Data {
        while now.stuckSigning { await pause() }
        return try state.withLock {
            if $0.gone.contains(key) { throw DCError(.invalidKey) }
            $0.signed.append((key, hash))
            return Data("signed".utf8)
        }
    }

    private func pause() async { try? await Task.sleep(for: .milliseconds(5)) }
}

/// The server's half: numbered challenges, and whatever it says about a key.
private final class FakeServer: URLSessionPerforming {
    struct State { var paths: [String] = []; var keeps = true; var down = false; var dropsKeys = false; var seconds = 600; var keyBodies: [Data] = [] }
    let state = Mutex(State())
    var now: State { state.withLock { $0 } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let path = request.url!.path
        let data: String = try state.withLock {
            if $0.down { throw URLError(.notConnectedToInternet) }
            $0.paths.append(path)
            if path == "/api/v1/native/app-challenge" {
                let count = $0.paths.filter { $0 == path }.count
                return #"{"challenge":"c\#(count)","expiresInSeconds":\#($0.seconds)}"#
            }
            $0.keyBodies.append(request.httpBody!)
            if $0.dropsKeys { throw URLError(.networkConnectionLost) }
            return #"{"kept":\#($0.keeps)}"#
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        return (Data(#"{"ok":true,"requestId":"r","data":\#(data)}"#.utf8), response)
    }
}

@Suite struct AppProofTests {
    private struct Sent: Decodable { var key: String; var challenge: String; var assertion: Data }

    private let device = FakeDevice()
    private let server = FakeServer()
    private let suite = "AppProofTests.\(UUID().uuidString)"

    private func app(_ device: FakeDevice? = nil, patience: Duration = .seconds(60), at url: String = "https://spoonjoy.test") -> AppProof {
        AppProof(baseURL: URL(string: url)!, attester: device ?? self.device, session: server, suite: suite, patience: patience)
    }

    private func header(_ app: AppProof) async throws -> String {
        let request = APIRequestBuilder(
            method: .post,
            pathComponents: ["api", "v1", "auth", "password", "native"],
            queryItems: [],
            headers: ["Content-Type": "application/json"],
            body: Data("{}".utf8)
        )
        .waiting(upTo: 7)
        let proved = try await app.proving(request)
        #expect(proved.body == request.body)
        #expect(proved.headers["Content-Type"] == "application/json")
        #expect(proved.timeoutInterval == 7)
        return try #require(proved.headers["X-App-Proof"])
    }

    private func sent(_ app: AppProof) async throws -> Sent {
        try JSONDecoder().decode(Sent.self, from: #require(Data(base64Encoded: try await header(app))))
    }

    private func until(_ done: () -> Bool) async throws {
        for _ in 0..<4000 where !done() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(done())
    }

    @Test func itSignsEachRequestWithOneKeyAndAFreshChallenge() async throws {
        let app = app()
        await app.prepare()
        let first = try await sent(app)
        let second = try await sent(app)
        #expect([first.key, second.key] == ["key1", "key1"])
        #expect(first.challenge != second.challenge)
        let text = "\(first.challenge)\nPOST\n/api/v1/auth/password/native\n44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"
        #expect(device.now.signed[0].hash == Data(SHA256.hash(data: Data(text.utf8))))
        let kept = try #require(try JSONSerialization.jsonObject(with: server.now.keyBodies[0]) as? [String: String])
        #expect(kept == ["key": "key1", "challenge": "c1", "attestation": Data("attested".utf8).base64EncodedString()])
        // The next launch uses the same key.
        #expect(try await sent(self.app()).key == "key1")
        #expect(device.now.attested == ["key1"])
    }

    @Test func requestsAtTheSameTimeShareAKeyAndNeverAChallenge() async throws {
        let app = app()
        async let a = sent(app)
        async let b = sent(app)
        async let c = sent(app)
        let all = try await [a, b, c]
        #expect(Set(all.map(\.key)) == ["key1"])
        #expect(Set(all.map(\.challenge)).count == 3)
    }

    @Test func anotherServerGetsAnotherKey() async throws {
        #expect(try await sent(app()).key == "key1")
        #expect(try await sent(app(at: "https://home.test")).key == "key2")
        #expect(try await sent(app()).key == "key1")
    }

    @Test func aDeviceThatCantSaysSoAndAsksNobody() async throws {
        let app = app(FakeDevice(isSupported: false))
        await app.prepare()
        #expect(try await header(app) == "unsupported")
        #expect(server.now.paths.isEmpty)
    }

    @Test func whenAppleIsDownItTriesTheSameKeyLater() async throws {
        let app = app()
        device.state.withLock { $0.attestError = DCError(.serverUnavailable) }
        #expect(try await header(app) == "unavailable attest_server_unavailable")
        device.state.withLock { $0.attestError = nil }
        #expect(try await sent(app).key == "key1")
    }

    @Test func whenTheServerIsDownItTriesAgainNextTime() async throws {
        let app = app()
        server.state.withLock { $0.down = true }
        #expect(try await header(app) == "unavailable challenge_unreachable")
        server.state.withLock { $0.down = false }
        #expect(try await sent(app).key == "key1")
    }

    @Test func whenTheConnectionDropsAsItHandsOverTheKeyItTriesAnotherNextTime() async throws {
        let app = app()
        server.state.withLock { $0.dropsKeys = true }
        #expect(try await header(app) == "unavailable keep_unreachable")
        server.state.withLock { $0.dropsKeys = false }
        // Apple vouches for a key once, so the first can't be sent again.
        #expect(try await sent(app).key == "key2")
    }

    @Test func aRequestWithoutABodySignsAnEmptyOne() async throws {
        let request = APIRequestBuilder(method: .get, pathComponents: ["api", "v1", "me"], queryItems: [], headers: [:], body: nil)
        let proved = try await app().proving(request)
        #expect(proved.body == nil)
        let proof = try #require(proved.headers["X-App-Proof"])
        let sent = try JSONDecoder().decode(Sent.self, from: #require(Data(base64Encoded: proof)))
        let text = "\(sent.challenge)\nGET\n/api/v1/me\ne3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        #expect(device.now.signed[0].hash == Data(SHA256.hash(data: Data(text.utf8))))
    }

    @Test func aSlowDeviceHoldsUpOnlyTheFirstSignIn() async throws {
        device.state.withLock { $0.stuck = true }
        #expect(try await header(app(patience: .milliseconds(20))) == "late attest")

        let patient = app(patience: .seconds(3))
        async let one = header(patient)
        async let other = header(patient)
        #expect(try await [one, other] == ["late attest", "late attest"])
        let began = ContinuousClock.now
        for _ in 0..<5 { #expect(try await header(patient) == "late attest") }
        #expect(ContinuousClock.now - began < .seconds(3))

        // Once it's there, it's used.
        device.state.withLock { $0.stuck = false }
        var latest = "late attest"
        for _ in 0..<4000 where latest.hasPrefix("late") {
            try await Task.sleep(for: .milliseconds(5))
            latest = try await header(patient)
        }
        #expect(latest.count > 20)
    }

    @Test func aDeviceSlowToSignSaysSo() async throws {
        device.state.withLock { $0.stuckSigning = true }
        #expect(try await header(app(patience: .seconds(1))) == "late sign")
        device.state.withLock { $0.stuckSigning = false }
    }

    @Test(arguments: [
        (DCError(.unknownSystemFailure), "unknown_system_failure"),
        (DCError(.featureUnsupported), "feature_unsupported"),
        (DCError(.invalidInput), "invalid_input"),
        (DCError(.invalidKey), "invalid_key"),
        // One Apple adds later.
        (NSError(domain: DCError.errorDomain, code: 99), "other"),
        (CancellationError(), "other"),
    ] as [(any Error, String)])
    func whenAppleSaysNoEachSignInSaysWhatItSaid(_ error: any Error, _ reason: String) async throws {
        device.state.withLock { $0.attestError = error }
        let app = app()
        #expect(try await header(app) == "failed attest_\(reason)")
        // It asks nobody again, and still says why.
        #expect(try await header(app) == "failed attest_\(reason)")
        #expect(device.now.made == 1)
    }

    @Test func aRefusedKeyIsntTriedAgainUntilTheNextLaunch() async throws {
        server.state.withLock { $0.keeps = false }
        let app = app()
        #expect(try await header(app) == "failed keep_refused")
        #expect(try await header(app) == "failed keep_refused")
        #expect(server.now.keyBodies.count == 1)
        server.state.withLock { $0.keeps = true }
        #expect(try await sent(self.app()).key == "key2")
    }

    @Test func itMakesAnotherKeyWhenThisOneIsGone() async throws {
        let app = app()
        #expect(try await sent(app).key == "key1")
        // Moved to a new device, so the key we remember isn't here.
        device.state.withLock { $0.gone = ["key1"] }
        #expect(try await sent(app).key == "key2")
        // An answer that says nothing about the key changes nothing.
        await app.heard(nil)
        #expect(try await sent(app).key == "key2")
        // The server lost it, and there's another before anybody asks.
        await app.heard("unknown")
        try await until { device.now.attested.last == "key3" }
        #expect(try await sent(app).key == "key3")
    }

    @Test func whoeverSignsInNextGetsTheirOwnKey() async throws {
        let app = app()
        #expect(try await sent(app).key == "key1")
        await app.signedIn()
        #expect(try await sent(app).key == "key2")
    }

    @Test func aHalfMadeKeyFromAnotherDeviceIsReplaced() async throws {
        device.state.withLock { $0.attestError = DCError(.serverUnavailable) }
        #expect(try await header(app()) == "unavailable attest_server_unavailable")
        device.state.withLock { $0.attestError = nil; $0.gone = ["key1"] }
        #expect(try await sent(app()).key == "key2")
    }

    @Test func aKeyStillBeingMadeAtSignInIsntKeptForTheNextPerson() async throws {
        device.state.withLock { $0.stuckMaking = true }
        let app = app()
        let first = Task { await app.prepare() }
        try await until { device.now.made == 1 }
        await app.signedIn()
        device.state.withLock { $0.stuckMaking = false; $0.stuck = true }
        // The one after it is stopped a step later, while Apple is vouching for it.
        try await until { device.now.made == 2 }
        await app.signedIn()
        device.state.withLock { $0.stuck = false }
        await first.value
        #expect(try await sent(app).key == "key3")
    }

    @Test func aChallengeAboutToRunOutIsntUsed() async throws {
        let app = app()
        await app.prepare()
        server.state.withLock { $0.seconds = 61 }
        #expect(try await sent(app).challenge == "c2")
        await app.prepare()
        try await Task.sleep(for: .seconds(1.1))
        server.state.withLock { $0.seconds = 600 }
        #expect(try await sent(app).challenge != "c3")
    }
}
