import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Native sync read diagnostics")
struct NativeSyncReadDiagnosticsTests {
    private static let chef = ChefSummary(id: "chef_synthetic", username: "synthetic-cook")
    private static let chosenServer = NativeCacheEnvironment.preview(host: "http---localhost-8080")
    private static let configuration = APIClientConfiguration(
        baseURL: URL(string: "http://localhost:8080")!,
        bearerToken: "synthetic-token"
    )

    @Test("records nothing until enabled")
    func recordsNothingUntilEnabled() throws {
        let reads = NativeSyncReadDiagnostics()
        reads.recordSyncStarted()
        reads.recordSyncDecoded(Self.syncData(environment: .local), applied: Self.syncData(environment: .local), scope: Self.scope)
        reads.recordSyncApplied(NativeSyncApplyResult(upsertedCacheKeys: ["recipe:recipe_synthetic"], removedCacheKeys: [], tombstones: []))
        reads.recordSyncFailed(Self.transportError(.offline, status: nil))
        reads.recordStoredKitchen(accountID: "chef_synthetic", environment: .local, expectedAccountID: "chef_synthetic", expectedEnvironment: Self.chosenServer)
        reads.recordKitchenShown(try Self.content(recipes: [Self.recipe()], signedIn: true))

        #expect(reads.enabled == false)
        #expect(reads.summary == "no sync reads")
    }

    @Test("the self-hosted journey turns it on with a key of its own")
    func environmentKey() {
        #expect(NativeSyncReadDiagnostics.environmentKey != NativeSyncDiagnostics.environmentKey)
        #expect(NativeSyncReadDiagnostics.isRequested(environment: [NativeSyncReadDiagnostics.environmentKey: " yes "]))
        #expect(NativeSyncReadDiagnostics.isRequested(environment: [NativeSyncDiagnostics.environmentKey: "1"]) == false)
        #expect(NativeSyncReadDiagnostics.isRequested(environment: [NativeSyncReadDiagnostics.environmentKey: "0"]) == false)
    }

    @Test("a chosen server's sync is filed under its address, whether the server calls itself local, preview or production")
    func serverEnvironmentLabelIsToldApart() async throws {
        let local = NativeSyncReadDiagnostics()
        local.enable()
        try await Self.bootstrap(serverEnvironment: .local, reads: local)
        #expect(local.summary == "sync: started 1, decoded 1, failed 0 (last: none), recipes received 1, recipes applied 1, server said local yes, relabelled yes, environment matches after relabelling yes, server account matches yes | stored: not read | shown: not shown")

        let preview = NativeSyncReadDiagnostics()
        preview.enable()
        try await Self.bootstrap(serverEnvironment: .preview, reads: preview)
        #expect(preview.summary == "sync: started 1, decoded 1, failed 0 (last: none), recipes received 1, recipes applied 1, server said local no, relabelled yes, environment matches after relabelling yes, server account matches yes | stored: not read | shown: not shown")

        let production = NativeSyncReadDiagnostics()
        production.enable()
        try await Self.bootstrap(serverEnvironment: .production, reads: production)
        #expect(production.summary == "sync: started 1, decoded 1, failed 0 (last: none), recipes received 1, recipes applied 1, server said local no, relabelled yes, environment matches after relabelling yes, server account matches yes | stored: not read | shown: not shown")
    }

    @Test("the reload says whether the stored kitchen matched and what Mine lists, with no identifiers")
    func reloadIsToldApartWithoutIdentifiers() throws {
        let mismatched = NativeSyncReadDiagnostics()
        mismatched.enable()
        mismatched.recordStoredKitchen(accountID: "chef_synthetic", environment: .local, expectedAccountID: "chef_synthetic", expectedEnvironment: Self.chosenServer)
        mismatched.recordKitchenShown(try Self.content(recipes: [], signedIn: true))
        #expect(mismatched.summary == "sync: started 0, decoded 0, failed 0 (last: none), recipes received 0, recipes applied 0, server said local unknown, relabelled unknown, environment matches after relabelling unknown, server account matches unknown | stored: trusted chef yes, account matches yes, environment matches no | shown: recipes 0, mine 0")

        let signedOut = NativeSyncReadDiagnostics()
        signedOut.enable()
        signedOut.recordStoredKitchen(accountID: "chef_synthetic", environment: Self.chosenServer, expectedAccountID: nil, expectedEnvironment: Self.chosenServer)
        signedOut.recordKitchenShown(try Self.content(recipes: [Self.recipe()], signedIn: false))
        #expect(signedOut.summary.hasSuffix("| stored: trusted chef no, account matches no, environment matches yes | shown: recipes 1, mine 0"))

        let matched = NativeSyncReadDiagnostics()
        matched.enable()
        matched.recordStoredKitchen(accountID: "chef_synthetic", environment: Self.chosenServer, expectedAccountID: "chef_synthetic", expectedEnvironment: Self.chosenServer)
        matched.recordKitchenShown(try Self.content(recipes: [Self.recipe()], signedIn: true))
        #expect(matched.summary.hasSuffix("| stored: trusted chef yes, account matches yes, environment matches yes | shown: recipes 1, mine 1"))

        for summary in [mismatched.summary, signedOut.summary, matched.summary] {
            for secret in ["chef_synthetic", "synthetic-cook", "recipe_synthetic", "Synthetic Lentil Soup", "localhost", "synthetic-token"] {
                #expect(summary.contains(secret) == false)
            }
        }
    }

    @Test("a failed page says whether the server answered and whether the answer decoded")
    func failuresSayHowFarAPageGot() {
        let reads = NativeSyncReadDiagnostics()
        reads.enable()
        reads.recordSyncStarted()
        #expect(reads.summary.hasPrefix("sync: started 1, decoded 0, failed 0 (last: none)"))

        reads.recordSyncFailed(Self.transportError(.offline, status: nil))
        #expect(reads.summary.hasPrefix("sync: started 1, decoded 0, failed 1 (last: no answer)"))
        reads.recordSyncFailed(Self.transportError(.apiError, status: 503))
        #expect(reads.summary.hasPrefix("sync: started 1, decoded 0, failed 2 (last: answered 503)"))
        reads.recordSyncFailed(Self.transportError(.apiError, status: nil))
        #expect(reads.summary.hasPrefix("sync: started 1, decoded 0, failed 3 (last: answered without a status)"))
        reads.recordSyncFailed(Self.transportError(.malformedJSONResponse, status: 200))
        #expect(reads.summary.hasPrefix("sync: started 1, decoded 0, failed 4 (last: answered, did not decode)"))
        reads.recordSyncFailed(NativeSyncBootstrapPagingError.missingNextCursor(page: 1))
        #expect(reads.summary.hasPrefix("sync: started 1, decoded 0, failed 5 (last: other)"))
    }

    private static var scope: NativeSyncExecutionScope {
        NativeSyncExecutionScope(expectedAccountID: chef.id, environment: chosenServer)
    }

    private static func bootstrap(serverEnvironment: NativeCacheEnvironment, reads: NativeSyncReadDiagnostics) async throws {
        let store = InMemoryNativeSyncStore(checkpoint: nil, queue: try NativeMutationQueue(mutations: []))
        let engine = NativeSyncEngine(
            store: store,
            transport: FixedBootstrapTransport(result: .syncData(syncData(environment: serverEnvironment))),
            clock: { Date(timeIntervalSince1970: 1_780_010_000) },
            readDiagnostics: reads
        )
        _ = try await engine.bootstrapAndDrain(configuration: configuration, trigger: .accountChanged, scope: scope)
    }

    private static func syncData(environment: NativeCacheEnvironment) -> NativeSyncData {
        NativeSyncData(
            freshness: NativeSyncFreshness(
                accountID: chef.id,
                environment: environment,
                schemaVersion: 2,
                sourceEndpoint: "/api/v1/me/sync",
                generatedAt: "2026-07-05T18:45:00.000Z",
                lastValidatedAt: "2026-07-05T18:45:00.000Z"
            ),
            entries: [
                NativeSyncEntry(
                    action: .upsert,
                    kind: .profile,
                    resourceID: chef.id,
                    updatedAt: "2026-07-05T18:45:01.000Z",
                    payload: .object(["username": .string(chef.username)]),
                    tombstone: nil
                ),
                NativeSyncEntry(
                    action: .upsert,
                    kind: .recipe,
                    resourceID: "recipe_synthetic",
                    updatedAt: "2026-07-05T18:45:02.000Z",
                    payload: .object(["title": .string("Synthetic Lentil Soup")]),
                    tombstone: nil
                )
            ],
            nextCursor: nil,
            hasMore: false
        )
    }

    private static func transportError(_ kind: APITransportErrorKind, status: Int?) -> APITransportError {
        APITransportError(kind: kind, requestID: nil, statusCode: status, apiError: nil, retryDecision: .doNotRetry)
    }

    private static func content(recipes: [Recipe], signedIn: Bool) throws -> NativeShellContentState {
        let session = try AuthSession(
            clientID: NativeAuthSession.nativeAppClientID,
            accessToken: "synthetic-token",
            refreshToken: "synthetic-refresh",
            tokenType: "Bearer",
            expiresAt: Date(timeIntervalSince1970: 1_900_000_000),
            scope: NativeAuthSession.defaultScope,
            accountID: chef.id
        )
        return NativeShellContentState.empty(
            authSessionState: signedIn ? .authenticated(session) : .signedOut,
            environment: chosenServer,
            configuration: configuration,
            offlineIndicatorState: OfflineIndicatorState(display: .synced, dismissal: nil)
        )
        .copy(recipes: recipes)
    }

    private static func recipe() -> Recipe {
        let canonicalURL = URL(string: "http://localhost:8080/recipes/recipe_synthetic")!
        return Recipe(
            id: "recipe_synthetic",
            title: "Synthetic Lentil Soup",
            description: nil,
            servings: nil,
            chef: chef,
            coverImageURL: nil,
            coverProvenanceLabel: nil,
            coverSourceType: nil,
            coverVariant: nil,
            href: "/recipes/recipe_synthetic",
            canonicalURL: canonicalURL,
            attribution: RecipeAttribution(
                creditText: "Recipe by \(chef.username)",
                canonicalURL: canonicalURL,
                sourceURLRaw: nil,
                sourceHost: nil,
                sourceRecipe: nil
            ),
            createdAt: "2026-07-05T18:45:02.000Z",
            updatedAt: "2026-07-05T18:45:02.000Z",
            steps: [],
            cookbooks: []
        )
    }
}

private struct FixedBootstrapTransport: NativeSyncTransport {
    let result: NativeSyncBootstrapResult

    func bootstrap(request _: APIRequest, configuration _: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
        result
    }

    func send(_: NativeQueuedMutation, configuration _: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        .success(serverRevision: nil)
    }
}
