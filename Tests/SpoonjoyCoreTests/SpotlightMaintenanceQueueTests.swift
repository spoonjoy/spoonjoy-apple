import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Spotlight writes and removals keep their order")
struct SpotlightMaintenanceQueueTests {
    @Test("a removal asked for while a write is under way runs after it")
    func removalWaitsForTheWriteUnderWay() async throws {
        let queue = SpotlightMaintenanceQueue()
        let index = Entries()
        let (started, didStart) = AsyncStream.makeStream(of: Void.self)
        let (finish, letFinish) = AsyncStream.makeStream(of: Void.self)

        await queue.enqueueWrite(for: "chef_ari", isSignedIn: { _ in true }) {
            didStart.finish()
            for await _ in finish {}
            await index.add("lemons")
        }
        for await _ in started {}
        await queue.enqueue { await index.removeAll() }
        letFinish.finish()
        try await queue.run {}

        #expect(await index.titles == [])
    }

    @Test("a write whose account has signed out by its turn writes nothing")
    func lateWriteForASignedOutAccountIsDropped() async throws {
        let vault = InMemoryTokenVault()
        try await vault.saveSession(try Self.session(accountID: "chef_ari"))
        let repository = Self.repository(vault: vault, serverBaseURL: nil)
        let queue = SpotlightMaintenanceQueue()
        let index = Entries()
        let write: @Sendable (String?, String) async -> Void = { accountID, title in
            await queue.enqueueWrite(for: accountID, isSignedIn: { await repository.isSignedIn(accountID: $0) }) {
                await index.add(title)
            }
        }

        // The second write is asked for while the account is signed in, and waits behind the sign-out.
        let (signOut, letSignOut) = AsyncStream.makeStream(of: Void.self)
        await write("chef_ari", "lemons")
        await queue.enqueue {
            for await _ in signOut {}
            try? await vault.clearSession()
        }
        await write("chef_ari", "limes")
        await write(nil, "nobody's")
        letSignOut.finish()
        try await queue.run {}

        #expect(await index.titles == ["lemons", "nobody's"])
    }

    @Test("a failed job reports its error and the next one still runs")
    func failureDoesNotStopTheQueue() async throws {
        let queue = SpotlightMaintenanceQueue()
        let index = Entries()

        await #expect(throws: CocoaError.self) {
            try await queue.run { throw CocoaError(.featureUnsupported) }
        }
        await queue.enqueue { await index.add("lemons") }
        try await queue.run {}

        #expect(await index.titles == ["lemons"])
    }

    @Test("signed in means this account, on this server")
    func signedInIsPerAccountAndServer() async throws {
        let production = try #require(URL(string: "https://spoonjoy.app"))
        let qa = try #require(URL(string: "https://qa.example"))
        let vault = InMemoryTokenVault()
        try await vault.saveSession(try Self.session(
            accountID: "chef_ari",
            serverOrigin: NativeAuthSession.canonicalOrigin(of: production)
        ))

        #expect(await Self.repository(vault: vault, serverBaseURL: production).isSignedIn(accountID: "chef_ari"))
        #expect(await !Self.repository(vault: vault, serverBaseURL: production).isSignedIn(accountID: "chef_other"))
        #expect(await !Self.repository(vault: vault, serverBaseURL: qa).isSignedIn(accountID: "chef_ari"))
    }

    private actor Entries {
        private(set) var titles: [String] = []

        func add(_ title: String) {
            titles.append(title)
        }

        func removeAll() {
            titles.removeAll()
        }
    }

    private static func session(accountID: String, serverOrigin: String? = nil) throws -> AuthSession {
        try AuthSession(
            clientID: "client_live",
            accessToken: "sj_access",
            refreshToken: "sj_refresh",
            tokenType: "Bearer",
            // Expired: an account whose session needs a refresh is still signed in.
            expiresAt: Date(timeIntervalSince1970: 0),
            scope: NativeAuthSession.defaultScope,
            accountID: accountID,
            serverOrigin: serverOrigin
        )
    }

    private static func repository(vault: InMemoryTokenVault, serverBaseURL: URL?) -> NativeAuthSessionRepository {
        NativeAuthSessionRepository(
            vault: vault,
            clientName: "Spoonjoy Apple Tests",
            registerClient: { _, _ in "client_live" },
            exchangeCode: { _, _, _, _ in throw CocoaError(.featureUnsupported) },
            refresh: { _, _ in throw CocoaError(.featureUnsupported) },
            revoke: { _, _ in },
            serverBaseURL: serverBaseURL
        )
    }
}
