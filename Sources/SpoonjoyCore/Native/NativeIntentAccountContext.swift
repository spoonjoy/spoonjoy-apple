import Foundation

public enum NativeIntentAccountError: Error, Equatable, Sendable {
    /// The cook who asked has gone, and the server may already have done what they asked.
    case accountChangedAfterSending
}

/// The cook who asked Siri or Shortcuts for something, from when they asked until it is done.
public struct NativeIntentAccountContext: Equatable, Sendable {
    public let accountID: String
    public let environment: NativeCacheEnvironment

    public init?(accountID: String?, environment: NativeCacheEnvironment?) {
        guard let accountID = accountID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !accountID.isEmpty,
              let environment else {
            return nil
        }
        self.accountID = accountID
        self.environment = environment
    }

    public func isSignedIn(in vault: any TokenVault) async -> Bool {
        (try? await vault.loadSession())?.accountID == accountID
    }

    public func requireSignedIn(in vault: any TokenVault) async throws {
        guard try await vault.loadSession()?.accountID == accountID else {
            throw TokenRefreshError.missingSession
        }
    }

    public func configuration(baseURL: URL, for session: AuthSession) throws -> APIClientConfiguration {
        guard session.accountID == accountID else {
            throw TokenRefreshError.missingSession
        }
        return APIClientConfiguration(baseURL: baseURL, session: session)
    }

    /// Queues `mutation` for this cook. Queueing for a cook who has gone would switch the store to them and clear what it
    /// holds for the next one, so that throws `TokenRefreshError.missingSession` instead.
    public func append(
        _ mutation: NativeQueuedMutation,
        to store: any NativeSyncStore,
        signedInTo vault: any TokenVault
    ) async throws {
        try await updateQueue(in: store, signedInTo: vault) {
            NativeQueueUpdate(queue: try $0.queue.appending(mutation))
        }
    }

    /// `NativeSyncStore.updateQueue` for this cook, refused like `append` once they have gone.
    @discardableResult
    public func updateQueue(
        in store: any NativeSyncStore,
        signedInTo vault: any TokenVault,
        _ transform: @Sendable (NativeSyncSnapshot) throws -> NativeQueueUpdate
    ) async throws -> NativeQueueUpdate {
        let seenAccountID = try await store.loadSnapshot().accountID
        try await requireSignedIn(in: vault)
        return try await store.updateQueue(
            accountID: accountID, environment: environment, ifStillServing: seenAccountID, transform
        )
    }

    /// Sends `request`, or queues `offlineFallbackMutation` and returns nil when there is no connection, whether it is
    /// `configuration` (which may renew the session) or the request that finds out.
    public func send<Value: Decodable & Equatable>(
        _ request: APIRequestBuilder,
        using transport: any SpoonjoyAPITransport,
        configuration: () async throws -> APIClientConfiguration,
        decode valueType: Value.Type,
        to store: any NativeSyncStore,
        signedInTo vault: any TokenVault,
        offlineFallbackMutation: NativeQueuedMutation? = nil
    ) async throws -> APIEnvelope<Value>? {
        var wasSent = false
        do {
            let signedIn = try await configuration()
            guard signedIn.accountID == accountID else {
                throw TokenRefreshError.missingSession
            }
            wasSent = true
            return try await transport.send(request, configuration: signedIn, decode: valueType)
        } catch let error as APITransportError where error.isOffline {
            guard let offlineFallbackMutation else {
                throw error
            }
            do {
                try await append(offlineFallbackMutation, to: store, signedInTo: vault)
            } catch TokenRefreshError.missingSession where wasSent {
                throw NativeIntentAccountError.accountChangedAfterSending
            }
            return nil
        }
    }

    /// Signs this cook out of the coordinator's server and leaves anyone who has signed in since. Their session can be
    /// renewed while `revoke` waits for the server, so the renewed one is revoked and cleared too.
    public func signOut(
        using coordinator: RefreshCoordinator,
        revoke: @Sendable (AuthSession) async -> Void
    ) async throws {
        var wasRevoked = false
        while let session = try await coordinator.storedSession() {
            guard session.accountID == accountID else {
                if wasRevoked {
                    throw NativeIntentAccountError.accountChangedAfterSending
                }
                throw TokenRefreshError.missingSession
            }
            await revoke(session)
            wasRevoked = true
            // Once another server is chosen, what is stored is no longer this one's to clear.
            if try await coordinator.disconnect(refreshToken: session.refreshToken) || !coordinator.isOnChosenServer() {
                return
            }
        }
    }
}
