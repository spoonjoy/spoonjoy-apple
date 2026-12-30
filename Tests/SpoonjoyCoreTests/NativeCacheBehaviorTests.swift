import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Native cache behavior contract")
struct NativeCacheBehaviorContract {
    @Test("schema version 2 records metadata and migrates schema version 1 app state")
    func schemaVersionTwoRecordsMetadataAndMigratesSchemaVersionOneAppState() throws {
        let fetchedAt = try instant("2026-06-16T12:00:00.000Z")
        let lastValidatedAt = try instant("2026-06-16T12:05:00.000Z")
        let snapshot = try NativeDurableCacheSnapshot(
            schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
            accountID: "chef_ari",
            environment: .production,
            createdAt: fetchedAt,
            records: productContractRecords(fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
            dismissedIndicators: []
        )
        let restored = try snapshot.validatedForRestore()

        #expect(NativeDurableCacheSnapshot.currentSchemaVersion == 2)
        #expect(restored.schemaVersion == 2)
        #expect(restored.accountID == "chef_ari")
        #expect(restored.environment == .production)
        #expect(restored.records.map(\.metadata.domain) == expectedDomains)
        #expect(NativeCacheDomain.searchResults(query: "lemon", scope: .all).stableRecordID != NativeCacheDomain.searchResults(query: "lemon", scope: .recipes).stableRecordID)
        #expect(restored.record(for: .recipeDetail(id: "recipe_lemon_pantry_pasta"))?.metadata.serverRevision == .etag("\"recipe-detail-v7\""))
        #expect(restored.record(for: .shoppingList)?.metadata.serverRevision == .cursor("shopping-sync-cursor-v3"))
        #expect(restored.record(for: .searchResults(query: "lemon", scope: .all))?.payload == .searchResults(searchSurfaceSnapshot(fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt)))
        #expect(restored.record(for: .searchResults(query: "lemon", scope: .recipes))?.payload == .searchResults(searchSurfaceSnapshot(fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt, scope: .recipes)))
        #expect(NativeDurableCacheSnapshot.offlineProductContractEndpoints.contains("/api/v1/search"))
        for record in restored.records {
            #expect(record.metadata.accountID == "chef_ari")
            #expect(record.metadata.environment == .production)
            #expect(record.metadata.schemaVersion == 2)
            #expect(record.metadata.fetchedAt == fetchedAt)
            #expect(record.metadata.lastValidatedAt == lastValidatedAt)
            #expect(!record.metadata.sourceEndpoint.isEmpty)
            #expect(record.metadata.serverRevision != nil)
        }
        #expect(throws: NativeCacheRecoveryError.self) {
            try snapshot.copy(schemaVersion: 1).validatedForRestore()
        }
        #expect(throws: NativeCacheRecordValidationError.payloadDomainMismatch(
            metadataDomain: .settings,
            payloadDomain: .recipeCatalog
        )) {
            try record(
                domain: .settings,
                payload: .recipeCatalog(recipeIDs: ["recipe_lemon_pantry_pasta"]),
                fetchedAt: fetchedAt,
                lastValidatedAt: lastValidatedAt
            )
        }
        let mismatchedRecordData = try JSONEncoder().encode(NativeCacheRecordWire(
            id: NativeCacheDomain.settings.stableRecordID,
            metadata: metadata(domain: .settings, fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
            payload: .recipeCatalog(recipeIDs: ["recipe_lemon_pantry_pasta"])
        ))
        #expect(throws: NativeCacheRecordValidationError.payloadDomainMismatch(
            metadataDomain: .settings,
            payloadDomain: .recipeCatalog
        )) {
            _ = try JSONDecoder().decode(NativeCacheRecord.self, from: mismatchedRecordData)
        }
        let emptyRecord = try JSONDecoder().decode(
            NativeCacheRecord.self,
            from: try JSONEncoder().encode(NativeCacheRecordWire(
                id: NativeCacheDomain.settings.stableRecordID,
                metadata: metadata(domain: .settings, fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
                payload: .empty
            ))
        )
        #expect(emptyRecord.metadata.domain == .settings)
        #expect(emptyRecord.payload == .empty)

        let shoppingList = try ShoppingListState.decodeFromBundle()
        let queue = try MutationQueue().appending(
            QueuedMutation(
                id: "queued-add-lemons",
                clientMutationID: "mutation-add-lemons",
                createdAt: "2026-06-16T11:57:00.000Z",
                kind: .shoppingAdd(name: "lemons", quantity: 2, unit: nil, categoryKey: "produce", iconKey: "lemon")
            )
        )
        let v1 = try NativeAppSnapshot.bootstrap(shoppingList: shoppingList, savedAt: "2026-06-16T11:58:00.000Z")
            .updatingCookProgress(
                CookModeProgress(recipeID: "recipe_lemon_pantry_pasta", completedStepIDs: ["step_1"], currentStepID: "step_2"),
                savedAt: "2026-06-16T11:59:00.000Z"
            )
            .updatingCaptureDraft(
                CaptureDraft.localText(id: "capture_1", text: "grandma sauce", createdAt: "2026-06-16T11:59:30.000Z"),
                savedAt: "2026-06-16T12:00:00.000Z"
            )
            .copyForCacheMigration(pendingMutations: queue)
        let migrated = try NativeDurableCacheSnapshot.migratingSchemaVersionOne(
            v1,
            accountID: "chef_ari",
            environment: .production,
            migratedAt: fetchedAt
        )
        #expect(migrated.schemaVersion == 2)
        #expect(migrated.record(for: .shoppingList) != nil)
        #expect(migrated.record(for: .cookProgress(recipeID: "recipe_lemon_pantry_pasta")) != nil)
        #expect(migrated.record(for: .captureDraft(id: "capture_1")) != nil)
        #expect(migrated.pendingMutationQueue == queue)
    }

    @Test("freshness policy boundaries and triggers are exact")
    func freshnessPolicyBoundariesAndTriggersAreExact() throws {
        let now = try instant("2026-06-16T12:00:00.000Z")
        let policy = NativeCacheFreshnessPolicy.offlineProductContract

        #expect(policy.threshold(for: .accountBootstrap) == .minutes(15))
        #expect(policy.threshold(for: .settings) == .minutes(15))
        #expect(policy.threshold(for: .shoppingList) == .minutes(15))
        #expect(policy.threshold(for: .recipeDetail(id: "recipe_lemon_pantry_pasta")) == .hours(6))
        #expect(policy.threshold(for: .cookbookDetail(id: "cookbook_weeknight")) == .hours(6))
        #expect(policy.threshold(for: .spoonList(recipeID: "recipe_lemon_pantry_pasta")) == .hours(6))
        #expect(policy.threshold(for: .profile(id: "chef_ari")) == .hours(6))
        #expect(policy.threshold(for: .cookModeBackingData(recipeID: "recipe_lemon_pantry_pasta")) == .hours(6))
        #expect(policy.threshold(for: .recipeCatalog) == .hours(24))
        #expect(policy.threshold(for: .searchResults(query: "lemon", scope: .all)) == .hours(24))
        #expect(policy.threshold(for: .cookProgress(recipeID: "recipe_lemon_pantry_pasta")) == .locallyAuthoritative)
        #expect(policy.threshold(for: .captureDraft(id: "capture_1")) == .locallyAuthoritative)
        #expect(policy.threshold(for: .stagedMedia(id: "stage_photo_1")) == .locallyAuthoritative)

        #expect(policy.freshness(for: try record(domain: .accountBootstrap, lastValidatedAt: now.addingTimeInterval(-15 * 60)), now: now) == .fresh)
        #expect(policy.freshness(for: try record(domain: .accountBootstrap, lastValidatedAt: now.addingTimeInterval(-(15 * 60 + 1))), now: now) == .stale(secondsOverThreshold: 1))
        #expect(policy.freshness(for: try record(domain: .recipeDetail(id: "recipe_lemon_pantry_pasta"), lastValidatedAt: now.addingTimeInterval(-6 * 60 * 60)), now: now) == .fresh)
        #expect(policy.freshness(for: try record(domain: .recipeDetail(id: "recipe_lemon_pantry_pasta"), lastValidatedAt: now.addingTimeInterval(-(6 * 60 * 60 + 1))), now: now) == .stale(secondsOverThreshold: 1))
        #expect(policy.freshness(for: try record(domain: .recipeCatalog, lastValidatedAt: now.addingTimeInterval(-24 * 60 * 60)), now: now) == .fresh)
        #expect(policy.freshness(for: try record(domain: .recipeCatalog, lastValidatedAt: now.addingTimeInterval(-(24 * 60 * 60 + 1))), now: now) == .stale(secondsOverThreshold: 1))
        #expect(policy.freshness(for: try record(domain: .cookProgress(recipeID: "recipe_lemon_pantry_pasta"), lastValidatedAt: now.addingTimeInterval(-30 * 24 * 60 * 60)), now: now) == .locallyAuthoritative)
        #expect(policy.revalidationTriggers(for: .stale(secondsOverThreshold: 1)) == [.launch, .foreground, .accountChanged, .environmentChanged, .networkRecovered, .visibleSurfaceOpened])
    }

    @Test("indicator reducer dismissal store and prefetch policy obey offline contract")
    func indicatorReducerDismissalStoreAndPrefetchPolicyObeyOfflineContract() throws {
        let now = try instant("2026-06-16T12:00:00.000Z")
        let reducer = OfflineIndicatorReducer(accountID: "chef_ari", environment: .production)
        var state = OfflineIndicatorState.synced(lastSyncedAt: now)

        state = reducer.reduce(state, .networkUnavailable(at: now))
        #expect(state.display == .offline)
        #expect(state.isVisible)
        state = reducer.reduce(state, .dismissCurrentIndicator(at: now, cacheFingerprint: "offline-v1"))
        #expect(state.display == .dismissed(previous: .offline, reason: .informationalOnly))
        #expect(!state.isVisible)
        #expect(state.dismissal?.accountID == "chef_ari")

        state = reducer.reduce(state, .cacheBecameStale(domain: .recipeCatalog, at: now.addingTimeInterval(24 * 60 * 60 + 1), cacheFingerprint: "recipe-catalog-v1"))
        #expect(state.display == .dismissed(previous: .stale(domain: .recipeCatalog), reason: .informationalOnly))
        #expect(!state.isVisible)
        state = reducer.reduce(state, .queuedWorkChanged(count: 2, oldestClientMutationID: "mutation_recipe_update_1"))
        #expect(state.display == .queuedWork(count: 2, oldestClientMutationID: "mutation_recipe_update_1"))
        #expect(state.isVisible)
        state = reducer.reduce(state, .dismissCurrentIndicator(at: now, cacheFingerprint: "queued-v1"))
        #expect(state.display == .queuedWork(count: 2, oldestClientMutationID: "mutation_recipe_update_1"))
        #expect(state.isVisible)
        state = reducer.reduce(state, .syncFailed(errorID: "offline-timeout", retryAfter: .seconds(30)))
        #expect(state.display == .syncFailure(errorID: "offline-timeout", retryAfter: .seconds(30)))
        state = reducer.reduce(state, .conflictDetected(recordID: "recipe_lemon_pantry_pasta", mutationID: "mutation_recipe_update_1"))
        #expect(state.display == .conflict(recordID: "recipe_lemon_pantry_pasta", mutationID: "mutation_recipe_update_1"))
        state = reducer.reduce(state, .blockerDetected(kind: .providerSecret(resourceID: "cover_regen_1")))
        #expect(state.display == .blocker(.providerSecret(resourceID: "cover_regen_1")))
        state = reducer.reduce(state, .destructiveConfirmationRequired(actionID: "clear_all_shopping"))
        #expect(state.display == .destructiveConfirmation(actionID: "clear_all_shopping"))
        #expect(state.isVisible)
        state = reducer.reduce(state, .severeStateResolved(at: now.addingTimeInterval(60)))
        #expect(state.display == .synced)

        var dismissalStore = NativeIndicatorDismissalStore()
        let dismissal = NativeIndicatorDismissal(
            accountID: "chef_ari",
            environment: .production,
            hiddenDisplay: .stale(domain: .recipeCatalog),
            dismissedAt: now,
            cacheFingerprint: "recipe-catalog-v1"
        )
        try dismissalStore.persist(dismissal)
        #expect(dismissalStore.isHidden(.stale(domain: .recipeCatalog), accountID: "chef_ari", environment: .production, cacheFingerprint: "recipe-catalog-v1"))
        #expect(!dismissalStore.isHidden(.stale(domain: .recipeCatalog), accountID: "chef_other", environment: .production, cacheFingerprint: "recipe-catalog-v1"))
        #expect(!dismissalStore.isHidden(.stale(domain: .recipeCatalog), accountID: "chef_ari", environment: .local, cacheFingerprint: "recipe-catalog-v1"))
        #expect(!dismissalStore.isHidden(.stale(domain: .recipeCatalog), accountID: "chef_ari", environment: .production, cacheFingerprint: "recipe-catalog-v2"))
        #expect(throws: NativeIndicatorDismissalError.self) {
            try dismissalStore.persist(dismissal.copy(hiddenDisplay: .syncFailure(errorID: "offline-timeout", retryAfter: .seconds(30))))
        }

        let plan = NativeCachePrefetchPolicy.offlineProductContract.plan(
            for: .signedInLaunch(
                accountID: "chef_ari",
                environment: .production,
                recentlyViewedRecipeIDs: ["recipe_lemon_pantry_pasta", "recipe_tomato_soup"],
                activeCookModeRecipeIDs: ["recipe_lemon_pantry_pasta"],
                viewedProfileIDs: ["chef_jules"]
            )
        )
        #expect(plan.requiredReads == [.currentAccount, .kitchen, .notificationPreferences, .tokenMetadata, .connectionStatus, .apnsStatus, .cookbookList, .shoppingList, .recipeDetail(id: "recipe_lemon_pantry_pasta"), .recipeDetail(id: "recipe_tomato_soup"), .cookModeBackingData(recipeID: "recipe_lemon_pantry_pasta"), .profile(id: "chef_jules")])
        #expect(plan.revalidateOn == [.launch, .foreground, .networkRecovered, .visibleSurfaceOpened])
        #expect(!plan.containsOnlineOnlyActions)
        #expect(plan.onlineOnlyActionsQueued.isEmpty)
    }

    @Test("media staging caps secret rejection and corrupt cache recovery are enforced")
    func mediaStagingCapsSecretRejectionAndCorruptCacheRecoveryAreEnforced() throws {
        let policy = NativeMediaStagingPolicy.offlineProductContract
        let oneMiB = 1_024 * 1_024
        #expect(policy.maxIndividualUserSelectedBytes == 25 * oneMiB)
        #expect(policy.maxGeneratedPreviewBytesPerAccount == 128 * oneMiB)
        #expect(policy.maxUnsyncedUserSelectedBytesPerAccount == 512 * oneMiB)
        #expect(policy.maxUnsyncedUserSelectedFilesPerAccount == 100)
        #expect(!policy.allowsSilentEvictionOfUnsyncedUserMedia)

        let metadata = try NativeMediaStagingMetadata(
            accountID: "chef_ari",
            environment: .production,
            localStageID: "stage_photo_1",
            originalFilename: "Ari Kitchen / Private Photo.JPG",
            contentType: "image/jpeg",
            byteCount: 25 * oneMiB,
            createdAt: try instant("2026-06-16T12:00:00.000Z")
        )
        #expect(metadata.privacySafeRelativePath == "chef_ari/production/v2/stage_photo_1.jpeg")
        #expect(metadata.durableMetadata.originalFilename == nil)
        #expect(metadata.durableMetadata.rawLocalFileURL == nil)
        #expect(throws: NativeMediaStagingError.invalidPathComponent("accountID")) {
            _ = try NativeMediaStagingMetadata(
                accountID: "chef/ari",
                environment: .production,
                localStageID: "stage_photo_1",
                originalFilename: "private.jpg",
                contentType: "image/jpeg",
                byteCount: 1,
                createdAt: try instant("2026-06-16T12:00:00.000Z")
            )
        }
        #expect(throws: NativeMediaStagingError.invalidPathComponent("localStageID")) {
            _ = try NativeMediaStagingMetadata(
                accountID: "chef_ari",
                environment: .production,
                localStageID: "..",
                originalFilename: "private.jpg",
                contentType: "image/jpeg",
                byteCount: 1,
                createdAt: try instant("2026-06-16T12:00:00.000Z")
            )
        }
        #expect(policy.evaluateNewUserSelectedMedia(byteCount: 25 * oneMiB, existingUnsyncedBytes: 512 * oneMiB - 25 * oneMiB, existingUnsyncedFileCount: 99) == .accepted)
        #expect(policy.evaluateNewUserSelectedMedia(byteCount: 25 * oneMiB + 1, existingUnsyncedBytes: 0, existingUnsyncedFileCount: 0) == .rejected(.individualFileTooLarge(limitBytes: 25 * oneMiB)))
        #expect(policy.evaluateNewUserSelectedMedia(byteCount: 1, existingUnsyncedBytes: 512 * oneMiB, existingUnsyncedFileCount: 1) == .rejected(.accountByteCapReached(limitBytes: 512 * oneMiB, silentEvictionAllowed: false)))
        #expect(policy.evaluateNewUserSelectedMedia(byteCount: 1, existingUnsyncedBytes: 1, existingUnsyncedFileCount: 100) == .rejected(.accountFileCapReached(limitFiles: 100, silentEvictionAllowed: false)))
        #expect(policy.evaluateGeneratedPreview(bytesAfterWrite: 128 * oneMiB + 1) == .rejected(.generatedPreviewCapReached(limitBytes: 128 * oneMiB)))

        try withTemporaryDirectory { directory in
            let fetchedAt = try instant("2026-06-16T12:00:00.000Z")
            let safeSnapshot = try NativeDurableCacheSnapshot(
                schemaVersion: 2,
                accountID: "chef_ari",
                environment: .production,
                createdAt: fetchedAt,
                records: productContractRecords(fetchedAt: fetchedAt, lastValidatedAt: try instant("2026-06-16T12:05:00.000Z")),
                dismissedIndicators: []
            )
            let fileURL = directory.appendingPathComponent("native-cache.json")
            let store = NativeDurableCacheStore(fileURL: fileURL, clock: .fixed(try instant("2026-06-16T12:10:00.000Z")))
            try store.save(safeSnapshot)
            let raw = try String(contentsOf: fileURL, encoding: .utf8)
            for forbidden in ["sj_access", "ort_refresh", "one-time-token-value", "provider-secret", "passkey-private-key", "https://signed.example", "/Users/arimendelow/Pictures/private.jpg"] {
                #expect(!raw.contains(forbidden))
            }
            #expect(throws: NativeCacheSecurityError.self) { try store.save(safeSnapshot.copy(insertingSecret: .bearerToken("sj_access"))) }
            #expect(throws: NativeCacheSecurityError.self) { try store.save(safeSnapshot.copy(insertingSecret: .refreshToken("ort_refresh"))) }
            #expect(throws: NativeCacheSecurityError.self) { try store.save(safeSnapshot.copy(insertingSecret: .oneTimeTokenValue("one-time-token-value"))) }
            #expect(throws: NativeCacheSecurityError.self) { try store.save(safeSnapshot.copy(insertingSecret: .providerSecret("provider-secret"))) }
            #expect(throws: NativeCacheSecurityError.self) { try store.save(safeSnapshot.copy(insertingSecret: .rawMediaPath("/Users/arimendelow/Pictures/private.jpg"))) }
            #expect(throws: NativeCacheSecurityError.self) { try store.save(safeSnapshot.copy(insertingSecret: .signedURL("https://signed.example/photo.jpg?token=sj_access"))) }
            for secretRecord in try serializableSecretRecords(fetchedAt: fetchedAt, lastValidatedAt: try instant("2026-06-16T12:05:00.000Z")) {
                #expect(throws: NativeCacheSecurityError.self) {
                    try store.save(safeSnapshot.copy(records: [secretRecord]))
                }
            }

            try Data("{ nope".utf8).write(to: fileURL)
            let recovered = try store.loadOrRecover(fallback: safeSnapshot)
            #expect(recovered.value == safeSnapshot)
            #expect(recovered.source == .fallbackAfterCorruption)
            #expect(recovered.recovery == .corruptCacheQuarantined(originalURL: fileURL, quarantineSuffix: "2026-06-16T121000Z"))
            #expect(try String(contentsOf: fileURL, encoding: .utf8) == "{ nope")
            #expect(FileManager.default.fileExists(atPath: fileURL.appendingPathExtension("corrupt.2026-06-16T121000Z").path))
            let recoveredAgain = try store.loadOrRecover(fallback: safeSnapshot)
            #expect(recoveredAgain.recovery == recovered.recovery)
        }
    }
}

private let expectedDomains: [NativeCacheDomain] = [
    .recipeCatalog,
    .recipeDetail(id: "recipe_lemon_pantry_pasta"),
    .cookbookList,
    .cookbookDetail(id: "cookbook_weeknight"),
    .shoppingList,
    .cookProgress(recipeID: "recipe_lemon_pantry_pasta"),
    .captureDraft(id: "capture_share_sheet_1"),
    .profile(id: "chef_ari"),
    .notificationPreferences,
    .tokenMetadata,
    .connectionStatus,
    .apnsStatus,
    .searchResults(query: "lemon", scope: .all),
    .searchResults(query: "lemon", scope: .recipes)
]

private func productContractRecords(fetchedAt: Date, lastValidatedAt: Date) throws -> [NativeCacheRecord] {
    [
        try record(domain: .recipeCatalog, sourceEndpoint: "/api/v1/recipes", serverRevision: .cursor("recipe-catalog-cursor-v1"), payload: .recipeCatalog(recipeIDs: ["recipe_lemon_pantry_pasta"]), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .recipeDetail(id: "recipe_lemon_pantry_pasta"), sourceEndpoint: "/api/v1/recipes/recipe_lemon_pantry_pasta", serverRevision: .etag("\"recipe-detail-v7\""), payload: .recipeDetail(id: "recipe_lemon_pantry_pasta", title: "Lemon Pantry Pasta"), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .cookbookList, sourceEndpoint: "/api/v1/cookbooks", serverRevision: .cursor("cookbook-list-cursor-v1"), payload: .cookbookList(cookbookIDs: ["cookbook_weeknight"]), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .cookbookDetail(id: "cookbook_weeknight"), sourceEndpoint: "/api/v1/cookbooks/cookbook_weeknight", serverRevision: .updatedAt("2026-06-16T11:58:00.000Z"), payload: .cookbookDetail(id: "cookbook_weeknight", title: "Weeknight"), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .shoppingList, sourceEndpoint: "/api/v1/shopping-list", serverRevision: .cursor("shopping-sync-cursor-v3"), payload: .shoppingList(itemIDs: ["item_lemons"], syncCursor: "shopping-sync-cursor-v3"), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .cookProgress(recipeID: "recipe_lemon_pantry_pasta"), sourceEndpoint: "local://cook-progress/recipe_lemon_pantry_pasta", serverRevision: .localRevision("cook-progress-local-v1"), payload: .cookProgress(recipeID: "recipe_lemon_pantry_pasta", completedStepIDs: ["step_1"], currentStepID: "step_2"), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .captureDraft(id: "capture_share_sheet_1"), sourceEndpoint: "local://capture-drafts/capture_share_sheet_1", serverRevision: .localRevision("capture-draft-local-v1"), payload: .captureDraft(id: "capture_share_sheet_1", source: .shareSheetURL("https://spoonjoy.app/recipes/recipe_lemon_pantry_pasta")), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .profile(id: "chef_ari"), sourceEndpoint: "/api/v1/users/chef_ari", serverRevision: .updatedAt("2026-06-16T11:55:00.000Z"), payload: .profile(id: "chef_ari", username: "ari"), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .notificationPreferences, sourceEndpoint: "/api/v1/me/notification-preferences", serverRevision: .etag("\"notification-preferences-v1\""), payload: .notificationPreferences(marketingEnabled: false, cookingRemindersEnabled: true), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .tokenMetadata, sourceEndpoint: "/api/v1/tokens", serverRevision: .etag("\"token-metadata-v2\""), payload: .tokenMetadata(credentials: [NativeTokenMetadata(id: "cred_1", name: "Kitchen iPad", scopes: ["recipes:read"])]), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .connectionStatus, sourceEndpoint: "/api/v1/me/connections", serverRevision: .etag("\"connections-v1\""), payload: .connectionStatus(connections: [NativeConnectionStatus(id: "conn_google", provider: "google", status: .connected)]), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .apnsStatus, sourceEndpoint: "/api/v1/me/apns-devices", serverRevision: .etag("\"apns-v1\""), payload: .apnsStatus(deviceID: "device_ios_1", registrationState: .registered), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .searchResults(query: "lemon", scope: .all), sourceEndpoint: "/api/v1/search", serverRevision: .cursor("search-v1"), payload: .searchResults(searchSurfaceSnapshot(fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt)), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .searchResults(query: "lemon", scope: .recipes), sourceEndpoint: "/api/v1/search", serverRevision: .cursor("search-recipes-v1"), payload: .searchResults(searchSurfaceSnapshot(fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt, scope: .recipes)), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt)
    ]
}

private struct NativeCacheRecordWire: Encodable {
    let id: String
    let metadata: NativeCacheRecordMetadata
    let payload: NativeCachePayload
}

private func metadata(
    domain: NativeCacheDomain,
    sourceEndpoint: String = "/api/v1/test",
    serverRevision: NativeCacheServerRevision = .etag("\"test\""),
    fetchedAt: Date = Date(timeIntervalSince1970: 1_781_612_800),
    lastValidatedAt: Date
) -> NativeCacheRecordMetadata {
    NativeCacheRecordMetadata(
        accountID: "chef_ari",
        environment: .production,
        schemaVersion: 2,
        domain: domain,
        fetchedAt: fetchedAt,
        lastValidatedAt: lastValidatedAt,
        sourceEndpoint: sourceEndpoint,
        serverRevision: serverRevision
    )
}

private func record(
    domain: NativeCacheDomain,
    sourceEndpoint: String = "/api/v1/test",
    serverRevision: NativeCacheServerRevision = .etag("\"test\""),
    payload: NativeCachePayload = .empty,
    fetchedAt: Date = Date(timeIntervalSince1970: 1_781_612_800),
    lastValidatedAt: Date
) throws -> NativeCacheRecord {
    try NativeCacheRecord(
        id: domain.stableRecordID,
        metadata: metadata(
            domain: domain,
            sourceEndpoint: sourceEndpoint,
            serverRevision: serverRevision,
            fetchedAt: fetchedAt,
            lastValidatedAt: lastValidatedAt
        ),
        payload: payload
    )
}

private func searchSurfaceSnapshot(fetchedAt: Date, lastValidatedAt: Date, scope: SearchScope = .all) -> SearchSurfaceCacheSnapshot {
    SearchSurfaceCacheSnapshot(
        accountID: "chef_ari",
        environment: .production,
        query: "lemon",
        scope: scope,
        limit: 20,
        results: [
            SearchSurfaceResult(
                type: .recipe,
                id: "recipe_lemon_pantry_pasta",
                ownerID: "chef_ari",
                ownerUsername: "ari",
                title: "Lemon Pantry Pasta",
                subtitle: "Recipe by ari",
                snippet: "cached search results",
                href: "/recipes/recipe_lemon_pantry_pasta",
                canonicalURL: URL(string: "https://spoonjoy.app/recipes/recipe_lemon_pantry_pasta")!,
                imageURL: nil,
                score: 0.9,
                metadata: ["updatedAt": .string("2026-06-16T11:58:00.000Z")]
            )
        ],
        recentSearches: [
            SearchSurfaceRecentQuery(query: "lemon", scope: .all, lastSearchedAt: fetchedAt)
        ],
        serverRevision: .cursor("search-v1"),
        lastValidatedAt: lastValidatedAt
    )
}

private func serializableSecretRecords(fetchedAt: Date, lastValidatedAt: Date) throws -> [NativeCacheRecord] {
    [
        try record(domain: .profile(id: "bearer"), payload: .profile(id: "bearer", username: "Bearer sj_access_live"), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .profile(id: "refresh"), payload: .profile(id: "refresh", username: "ort_refresh_live"), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .tokenMetadata, payload: .tokenMetadata(credentials: [NativeTokenMetadata(id: "one-time-token-value", name: "One Time", scopes: [])]), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .connectionStatus, serverRevision: .localRevision("provider-secret-google"), payload: .connectionStatus(connections: [NativeConnectionStatus(id: "conn_1", provider: "google", status: .connected)]), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .profile(id: "passkey"), payload: .profile(id: "passkey", username: "passkey-private-key"), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .captureDraft(id: "raw-path"), payload: .captureDraft(id: "raw-path", source: .imageAsset("/Users/arimendelow/Pictures/private.jpg")), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .captureDraft(id: "signed-url"), payload: .captureDraft(id: "signed-url", source: .shareSheetURL("https://signed.example/photo.jpg?signature=abc")), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .captureDraft(id: "signed-url-amz"), payload: .captureDraft(id: "signed-url-amz", source: .shareSheetURL("https://signed.example/photo.jpg?X-Amz-Signature=abc")), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .captureDraft(id: "signed-url-token"), payload: .captureDraft(id: "signed-url-token", source: .shareSheetURL("https://signed.example/photo.jpg?access_token=abc")), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .captureDraft(id: "signed-url-credential"), payload: .captureDraft(id: "signed-url-credential", source: .shareSheetURL("https://signed.example/photo.jpg?credential=abc")), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .captureDraft(id: "signed-url-amz-expires"), payload: .captureDraft(id: "signed-url-amz-expires", source: .shareSheetURL("https://signed.example/photo.jpg?X-Amz-Expires=60")), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt),
        try record(domain: .captureDraft(id: "signed-url-goog"), payload: .captureDraft(id: "signed-url-goog", source: .shareSheetURL("https://signed.example/photo.jpg?X-Goog-Expires=60")), fetchedAt: fetchedAt, lastValidatedAt: lastValidatedAt)
    ]
}

private func instant(_ value: String) throws -> Date {
    let fractionalFormatter = ISO8601DateFormatter()
    fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractionalFormatter.date(from: value) {
        return date
    }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return try #require(formatter.date(from: value))
}

private func withTemporaryDirectory<T>(_ body: (URL) throws -> T) throws -> T {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    return try body(directory)
}
