import Foundation
import Testing
@testable import SpoonjoyCore

/// The file that holds changes the server hasn't had yet, when the app can't use it.
@Suite("The file of unsent changes can't be opened, or is damaged")
@MainActor
struct UnsentChangesFileTests {
    private static let eggs = NativeQueuedMutation.shoppingAddItem(
        name: "eggs", quantity: 6, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: "cm_eggs", createdAt: "2026-06-16T11:00:00.000Z"
    )

    /// A phone signed in as chef_ari with one unsent change saved, and no connection for now.
    private static func phoneWithUnsentChange() async throws -> DraftsBeforeFirstSyncTests.Phone {
        let phone = try DraftsBeforeFirstSyncTests.Phone()
        try await phone.signIn(as: "chef_ari")
        try await FileBackedNativeSyncStore(fileURL: phone.syncFile).saveQueue(
            NativeMutationQueue(mutations: [eggs]), accountID: "chef_ari", environment: .production
        )
        return phone
    }

    private static func setLocked(_ locked: Bool, _ file: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: locked ? 0 : 0o600], ofItemAtPath: file.path)
    }

    private static func isLoadFailure(_ state: NativeAppBootstrapState) -> Bool {
        if case .syncFailed = state { true } else { false }
    }

    @Test("Try Again opens a file that couldn't be opened at launch, and sends the change in it")
    func tryAgainOpensTheFile() async throws {
        let phone = try await Self.phoneWithUnsentChange()
        defer { phone.erase() }
        try Self.setLocked(true, phone.syncFile)
        try phone.launch(syncStore: NativeProcessSyncStore.shared(appDirectory: phone.directory))
        await phone.app.bootstrap()
        #expect(Self.isLoadFailure(phone.app.bootstrapState))

        // Still shut: trying again changes nothing in the file.
        await phone.app.bootstrap()
        #expect(Self.isLoadFailure(phone.app.bootstrapState))

        try Self.setLocked(false, phone.syncFile)
        #expect(try String(contentsOf: phone.syncFile, encoding: .utf8).contains("cm_eggs"))
        await phone.app.bootstrap()
        #expect(!Self.isLoadFailure(phone.app.bootstrapState))
        #expect(await phone.server.sent == ["chef_ari: cm_eggs"])
    }

    @Test("a damaged file is kept beside the new one, and the kitchen opens")
    func damagedFileIsKept() async throws {
        let phone = try await Self.phoneWithUnsentChange()
        defer { phone.erase() }
        let damaged = try Data(contentsOf: phone.syncFile).dropLast(20)
        try Data(damaged).write(to: phone.syncFile)
        try phone.launch(syncStore: NativeProcessSyncStore.shared(appDirectory: phone.directory))
        await phone.app.bootstrap()

        #expect(!Self.isLoadFailure(phone.app.bootstrapState))
        let kept = try FileManager.default.contentsOfDirectory(at: phone.directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != phone.syncFile.lastPathComponent }
        #expect(kept.contains { (try? Data(contentsOf: $0)) == Data(damaged) })
        #expect(phone.content.unsentChangesMayBeMissing)

        // New changes are saved and sent as usual, and the notice stays until it has been read, even after closing the app.
        try await phone.app.queueMutation(Self.eggs)
        try phone.launch(syncStore: FileBackedNativeSyncStore(openingOnUse: phone.syncFile))
        await phone.app.bootstrap()
        #expect(await phone.server.sent == ["chef_ari: cm_eggs"])
        #expect(phone.content.unsentChangesMayBeMissing)
        await phone.app.dismissUnsentChangesNotice()
        #expect(!phone.content.unsentChangesMayBeMissing)

        try phone.launch(syncStore: FileBackedNativeSyncStore(openingOnUse: phone.syncFile))
        await phone.app.bootstrap()
        #expect(!phone.content.unsentChangesMayBeMissing)
        #expect(try FileManager.default.contentsOfDirectory(at: phone.directory, includingPropertiesForKeys: nil)
            .contains { (try? Data(contentsOf: $0)) == Data(damaged) })
    }

    @Test("while the file can't be read, nothing the app or Siri does replaces it")
    func shutFileIsLeftAlone() async throws {
        let phone = try await Self.phoneWithUnsentChange()
        defer { phone.erase() }
        let saved = try Data(contentsOf: phone.syncFile)
        try Self.setLocked(true, phone.syncFile)
        let store = FileBackedNativeSyncStore(openingOnUse: phone.syncFile)
        let calls: [@Sendable () async throws -> Void] = [
            { _ = try await store.loadQueue() },
            { try await store.saveQueue(NativeMutationQueue()) },
            { try await store.saveQueue(NativeMutationQueue(), accountID: "chef_ari", environment: .production) },
            { _ = try await store.loadCheckpoint() },
            { try await store.saveCheckpoint(NativeSyncCheckpoint(globalCursor: nil, shoppingCursor: nil, updatedAt: "2026-06-16T11:00:00.000Z")) },
            { try await store.clearCheckpoint() },
            { try await store.appendTombstone(NativeSyncTombstone(resourceType: .recipe, resourceID: "soup", parentResourceID: nil, title: "Soup", deletedAt: "2026-06-16T11:00:00.000Z", updatedAt: "2026-06-16T11:00:00.000Z")) },
            { _ = try await store.cachedRecord(kind: .recipe, resourceID: "soup") },
            { _ = try await store.loadSnapshot() },
            { _ = try await store.queuedMutations(accountID: "chef_ari", environment: .production) },
            { try await store.appendMutations([Self.eggs], accountID: "chef_bo", environment: .production) }
        ]
        for call in calls {
            await #expect(throws: NativeSyncStoreError.self) { try await call() }
        }
        #expect(await !store.hasUnseenDamagedFile())

        try Self.setLocked(false, phone.syncFile)
        #expect(try Data(contentsOf: phone.syncFile) == saved)
        #expect(try await store.loadQueue().mutations == [Self.eggs])
    }

    @Test("an account deleted while the file couldn't be read leaves nothing in it once it opens", arguments: [["ari", "bea"], ["bea", "ari"]])
    func deletedAccountLeavesTheFile(cooks: [String]) async throws {
        let phone = try DraftsBeforeFirstSyncTests.Phone()
        defer { phone.erase() }
        // Whoever saves last is the one the file is open for. The other's changes are parked in it.
        let writer = try FileBackedNativeSyncStore(fileURL: phone.syncFile)
        for cook in cooks {
            try await writer.saveQueue(
                NativeMutationQueue(mutations: [.shoppingAddItem(
                    name: "eggs", quantity: 6, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: "cm_\(cook)", createdAt: "2026-06-16T11:00:00.000Z"
                )]), accountID: cook, environment: .production,
                upsertingCachedRecords: [NativeSyncCachedRecord(kind: .recipe, resourceID: "soup_\(cook)", payload: .null, serverRevision: nil)],
                deletingCachedRecordKeys: []
            )
        }
        let isBeaServed = cooks.last == "bea"
        try Self.setLocked(true, phone.syncFile)
        let store = FileBackedNativeSyncStore(openingOnUse: phone.syncFile)
        await #expect(throws: NativeSyncStoreError.self) { try await store.forgetAccount("ari", environment: .production) }
        try Self.setLocked(false, phone.syncFile)

        #expect(try await store.loadQueue().mutations.map(\.clientMutationID) == (isBeaServed ? ["cm_bea"] : []))
        let reopened = try FileBackedNativeSyncStore(fileURL: phone.syncFile)
        for store in [store, reopened] {
            let snapshot = try await store.loadSnapshot()
            #expect(snapshot.cachedRecords.map(\.resourceID) == (isBeaServed ? ["soup_bea"] : []))
            #expect(try await store.queuedMutations(accountID: "ari", environment: .production).isEmpty)
            #expect(try await store.queuedMutations(accountID: "bea", environment: .production).map(\.clientMutationID) == ["cm_bea"])
        }
    }

    @Test("a store with no file has nothing damaged to report")
    func storesWithoutAFile() async throws {
        let store = InMemoryNativeSyncStore(checkpoint: nil, queue: NativeMutationQueue())
        try await store.markDamagedFilesSeen()
        #expect(await !store.hasUnseenDamagedFile())

        // Before the first launch has made the app's folder.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("not-made-\(UUID().uuidString)")
        let firstLaunch = FileBackedNativeSyncStore(openingOnUse: folder.appendingPathComponent("sync.json"))
        #expect(await !firstLaunch.hasUnseenDamagedFile())
    }
}
