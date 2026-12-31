import Foundation
import Synchronization
import Testing
@testable import SpoonjoyCore

/// Households as the app's store holds them, against a `FakeHouseholdServer`.
@MainActor
@Suite("Households in the app's store", .serialized)
struct HouseholdStoreTests {
    nonisolated private static let now = Date(timeIntervalSince1970: 1_798_000_000)
    private static let createdAt = "2026-12-27T09:00:00.000Z"

    private static func add(_ id: String, _ text: String = "milk") -> NativeQueuedMutation {
        .householdAddItem(text, to: "list_home", in: "home", clientMutationID: id, createdAt: createdAt)
    }

    /// The time on the device, which a test moves on.
    fileprivate final class Clock: Sendable {
        private let time = Mutex(HouseholdStoreTests.now)
        var now: Date { time.withLock { $0 } }
        func pass(_ seconds: TimeInterval) { time.withLock { $0 += seconds } }
    }

    /// The download that starts every sync, before anything waiting is sent.
    fileprivate final class Downloads: Sendable {
        private let state = Mutex<(count: Int, failure: APITransportError?)>((0, nil))
        var count: Int { state.withLock { $0.count } }
        func fail(_ kind: APITransportErrorKind?, statusCode: Int? = nil) {
            state.withLock {
                $0.failure = kind.map { APITransportError(kind: $0, requestID: nil, statusCode: statusCode, apiError: nil, retryDecision: .doNotRetry) }
            }
        }
        func start() throws {
            try state.withLock {
                $0.count += 1
                if let failure = $0.failure { throw failure }
            }
        }
    }

    fileprivate struct App {
        /// The app opened again on the same device.
        let reopen: @MainActor @Sendable () -> NativeLiveAppStore
        let store: NativeLiveAppStore
        let server: FakeHouseholdServer
        let vault: InMemoryTokenVault
        let syncStore: InMemoryNativeSyncStore
        /// Where the kitchen is saved.
        let kitchen: URL
        let clock: Clock
        let downloads: Downloads

        @MainActor var households: Households? { store.bootstrapState.contentState.households }
        @MainActor var items: [String]? { households?.household(id: "home")?.lists.flatMap(\.items).map(\.text) }

        func signIn(_ accountID: String?) async throws {
            try await vault.saveSession(try AuthSession(
                clientID: "client_live", accessToken: "sj_access", refreshToken: "sj_refresh", tokenType: "Bearer",
                expiresAt: now.addingTimeInterval(600), scope: NativeAuthSession.defaultScope, accountID: accountID
            ))
        }
    }

    private static func withApp(readsHouseholds: Bool = true, _ body: @MainActor (App) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-household-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = FakeHouseholdServer()
        let clock = Clock()
        let downloads = Downloads()
        let configuration = APIClientConfiguration.spoonjoyProduction
        let syncStore = InMemoryNativeSyncStore(checkpoint: nil, queue: NativeMutationQueue())
        let engine = NativeSyncEngine(store: syncStore, transport: FakePlanSyncTransport(server: server, download: { try downloads.start() }), clock: { clock.now })
        let vault = InMemoryTokenVault()
        try await vault.saveClientID("client_live")
        let tokens = OAuthTokenResponse(accessToken: "sj_access", refreshToken: "sj_refresh", tokenType: "Bearer", expiresIn: 3_600, scope: NativeAuthSession.defaultScope)
        let transport: @Sendable (any APIAuthenticationRefresher) -> any SpoonjoyAPITransport = { refresher in
            URLSessionAPITransport(session: server, authenticationRefresher: refresher)
        }
        let makeStore: @MainActor @Sendable () -> NativeLiveAppStore = { NativeLiveAppStore(dependencies: NativeLiveAppStoreDependencies(
            authSessionRepository: NativeAuthSessionRepository(
                vault: vault, clientName: "Spoonjoy Apple Tests", registerClient: { _, _ in "client_live" },
                exchangeCode: { _, _, _, _ in tokens }, refresh: { _, _ in tokens }, revoke: { _, _ in }, now: { clock.now }
            ),
            cacheStore: NativeDurableCacheStore(fileURL: directory.appendingPathComponent("cache.json")),
            syncStore: syncStore,
            syncEngine: engine,
            syncTriggerCoordinator: NativeSyncTriggerCoordinator(runner: engine, configuration: configuration),
            appStateStoreProvider: { nil },
            configuration: configuration,
            cacheEnvironment: .production,
            cookSessionClient: { _ in OffCookSessionClient() },
            householdTransport: readsHouseholds ? transport : nil,
            now: { clock.now }
        )) }
        let app = App(reopen: makeStore, store: makeStore(), server: server, vault: vault, syncStore: syncStore, kitchen: directory.appendingPathComponent("cache.json"), clock: clock, downloads: downloads)
        try await app.signIn("chef_ari")
        await server.start("home", role: "owner", items: ["eggs"])
        try await body(app)
        await app.store.waitForSyncAndHouseholds()
    }

    @Test("a sync shows the shared lists, and a change to one shows at once and reaches everyone")
    func syncAndChange() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            #expect(app.items == ["eggs"])

            try await app.store.queueMutation(Self.add("cm_milk"))
            #expect(app.items == ["eggs", "milk"])
            app.store.requestSync()
            await app.store.waitForSyncAndHouseholds()
            #expect(await app.server.items(in: "home") == ["eggs", "milk"])
            #expect(app.items == ["eggs", "milk"])
            #expect(app.store.bootstrapState.contentState.queuedMutations.isEmpty)

            await app.server.add("salt", to: "home")
            try await app.store.refreshHouseholds()
            #expect(app.items == ["eggs", "milk", "salt"])
        }
    }

    @MainActor
    private final class Ended {
        var isTrue = false
    }

    @Test("a refresh on another page ends while the households are still being read")
    func otherPagesDoNotWaitForHouseholds() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.add("salt", to: "home")
            let (answered, answer) = AsyncStream.makeStream(of: Void.self)
            // Whether or not the refresh ended, the read must, or the test never would.
            defer { answer.finish() }
            await app.server.whileNextReadTravels { for await _ in answered {} }

            app.store.requestSync(trigger: .foreground)
            let ended = Ended()
            let refresh = Task { @MainActor in
                await app.store.waitForSync()
                ended.isTrue = true
            }
            try await DraftsBeforeFirstSyncTests.wait(for: "the refresh to end") { ended.isTrue }
            #expect(app.items == ["eggs"])

            answer.finish()
            await refresh.value
            await app.store.waitForSyncAndHouseholds()
            #expect(app.items == ["eggs", "salt"])
        }
    }

    @Test("a household changed on its page shows as it is answered, and a refusal brings what is there now")
    func changes() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            let home = try #require(app.households?.household(id: "home"))
            try await app.store.changeHousehold(.rename(householdID: "home", name: "Ours", baseVersion: home.version), clientMutationID: "cm_name")
            #expect(app.households?.household(id: "home")?.name == "Ours")
            let link = try await app.store.inviteToHousehold(id: "home", as: .member, clientMutationID: "cm_invite")
            #expect(link.absoluteString == "https://spoonjoy.app/join/cm_invite")

            await app.store.waitForSyncAndHouseholds()
            await app.server.add("salt", to: "home")
            await #expect(throws: APITransportError.self) {
                try await app.store.changeHousehold(.rename(householdID: "home", name: "Late", baseVersion: home.version), clientMutationID: "cm_late")
            }
            await app.store.waitForSyncAndHouseholds()
            #expect(app.items == ["eggs", "salt"])
        }
    }

    @Test("a household whose answer was lost is started once when its page tries again")
    func startAgain() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            var form = HouseholdForm()
            form.startName = "The Lees"
            let start = try #require(form.start)
            await app.server.loseAnswer(to: form.begin(start))
            do {
                try await app.store.changeHousehold(start, clientMutationID: form.begin(start))
                Issue.record("its answer was lost")
            } catch {
                form.fail(start, error, in: nil)
            }
            #expect(form.failure?.message.contains("needs a connection") == true)

            let answer = try await app.store.changeHousehold(start, clientMutationID: form.begin(start))
            form.finish(start)
            #expect(answer.household?.name == "The Lees")
            #expect(app.households?.all.map(\.name).sorted() == ["Home home", "The Lees"])
        }
    }

    @Test("taken out of a household, the app stops showing it and says which item wasn't sent")
    func takenOut() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.removeMe(from: "home")
            try await app.store.queueMutation(Self.add("cm_milk"))
            app.store.requestSync()
            await app.store.waitForSyncAndHouseholds()
            await app.store.waitForSyncAndHouseholds()
            let gone = "You're no longer in that household."
            #expect(app.households?.all.isEmpty == true)
            #expect(app.store.bootstrapState.contentState.queuedMutations.map(\.refusal) == [gone])
            #expect(app.store.bootstrapState.contentState.syncConflicts.map(\.message) == [gone])

            // Once they have seen it, it goes.
            try await app.store.discardQueuedMutation(clientMutationID: "cm_milk")
            #expect(app.store.bootstrapState.contentState.queuedMutations.isEmpty)
        }
    }

    @Test("leaving drops what waited for that household, with nothing left to tell")
    func leaving() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.fail("cm_milk", .init(status: 400, code: "validation_error"))
            try await app.store.queueMutation(Self.add("cm_milk"))
            app.store.requestSync()
            await app.store.waitForSyncAndHouseholds()
            #expect(app.store.bootstrapState.contentState.syncConflicts.count == 1)
            try await app.store.changeHousehold(.removeMember(householdID: "home", userID: "chef_ari"), clientMutationID: "cm_leave")
            #expect(app.households?.all.isEmpty == true)
            #expect(app.store.bootstrapState.contentState.queuedMutations.isEmpty)
            await app.store.waitForSyncAndHouseholds()
            #expect(app.store.bootstrapState.contentState.syncConflicts.isEmpty)
        }
    }

    @Test("someone else signing in sees nothing of the first cook's households, who gets them back with what was unsent")
    func anotherCook() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.setOnline(false)
            try await app.store.queueMutation(Self.add("cm_milk"))
            #expect(app.items == ["eggs", "milk"])

            try await app.signIn("chef_sam")
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            #expect(app.households == nil)
            #expect(app.store.bootstrapState.contentState.queuedMutations.isEmpty)

            await app.server.setOnline(true)
            try await app.signIn("chef_ari")
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            #expect(await app.server.items(in: "home") == ["eggs", "milk"])
            #expect(app.items == ["eggs", "milk"])
        }
    }

    @Test("without a named cook or a way to read households, none are read and no change is sent")
    func notSignedIn() async throws {
        try await Self.withApp(readsHouseholds: false) { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            #expect(app.households == nil)
            await #expect(throws: HouseholdChangeError.notSignedIn) {
                try await app.store.changeHousehold(.start(name: "Mine"), clientMutationID: "cm_start")
            }
        }
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            let read = await app.server.requests.count
            // The keychain already holds someone else's session, and the store hasn't seen it yet.
            try await app.signIn("chef_sam")
            await #expect(throws: HouseholdChangeError.notSignedIn) {
                try await app.store.changeHousehold(.start(name: "Mine"), clientMutationID: "cm_start")
            }
            await app.store.waitForSyncAndHouseholds()
            #expect(await app.server.requests.count == read)
        }
    }

    @Test("signing out takes the households off the device and keeps what is unsent, which goes out after signing in again")
    func signOut() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.setOnline(false)
            try await app.store.queueMutation(Self.add("cm_milk"))
            try await app.store.performSettingsSessionOperation(.logout)
            #expect(app.households == nil)
            #expect(HouseholdSync.saved(in: await app.syncStore.loadSnapshot()) == nil)

            await app.server.setOnline(true)
            try await app.signIn("chef_ari")
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            #expect(await app.server.items(in: "home") == ["eggs", "milk"])
            #expect(app.items == ["eggs", "milk"])
        }
    }

    @Test("signed out by a shortcut or another window, the next sync takes the households off the device and keeps what is unsent")
    func signedOutElsewhere() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.setOnline(false)
            try await app.store.queueMutation(Self.add("cm_milk"))
            try await app.vault.clearSession()
            await app.store.bootstrap()
            #expect(app.households == nil)
            #expect(HouseholdSync.saved(in: await app.syncStore.loadSnapshot()) == nil)

            await app.server.setOnline(true)
            try await app.signIn("chef_ari")
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            #expect(await app.server.items(in: "home") == ["eggs", "milk"])
        }
    }

    @Test("the households leave as soon as nobody is signed in, and stay for whoever is")
    func forgetting() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.store.forgetHouseholds()
            await app.store.forgetHouseholds(afterRevoking: "sj_before")
            #expect(HouseholdSync.saved(in: await app.syncStore.loadSnapshot())?.household(id: "home") != nil)

            // Disconnect on the sign-in screen does these two, with no sync after them.
            try await app.store.authSessionRepository.revokeAndLogout()
            await app.store.forgetHouseholds()
            #expect(HouseholdSync.saved(in: await app.syncStore.loadSnapshot()) == nil)
        }
    }

    /// How the maker of a change can leave the screen while the device is still saving it.
    enum Departure: CaseIterable, Sendable {
        case changeOfServer, signedOut, anotherCook

        @MainActor
        fileprivate func leave(_ app: App) async throws {
            switch self {
            case .changeOfServer:
                await app.store.switchEnvironment(.preview)
            case .signedOut:
                // Signed out from another window. The sign-in screen waits for whatever is being saved unless the saved
                // kitchen can't be read, which shows it at once.
                try Data("unreadable".utf8).write(to: app.kitchen)
                try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: app.kitchen.path)
                try await app.vault.clearSession()
                await app.store.bootstrap()
            case .anotherCook:
                try await app.signIn("chef_sam")
                await app.store.bootstrap()
            }
        }

        @MainActor
        fileprivate func comeBack(_ app: App) async throws {
            switch self {
            case .changeOfServer:
                await app.store.switchEnvironment(.production)
            case .signedOut, .anotherCook:
                if self == .signedOut {
                    try FileManager.default.removeItem(at: app.kitchen)
                }
                try await app.signIn("chef_ari")
                await app.store.bootstrap()
            }
        }
    }

    /// Adds milk with no connection, and lets its maker leave the screen while the device is still saving it. Says what
    /// the screen shows as the add ends.
    private static func addMilk(_ app: App, asMakerLeavesBy departure: Departure) async throws -> (added: Result<Void, any Error>, queued: Int, showsFailure: Bool) {
        let (syncStore, store) = (app.syncStore, app.store)
        let saves = DispatchSemaphore(value: 0)
        await withCheckedContinuation { (isBusy: CheckedContinuation<Void, Never>) in
            Task.detached {
                try await syncStore.updateQueue(accountID: "chef_ari", environment: .production) { snapshot in
                    isBusy.resume()
                    saves.wait()
                    return NativeQueueUpdate(queue: snapshot.queue)
                }
            }
        }
        let adding = Task.immediate { @MainActor () -> (added: Result<Void, any Error>, queued: Int, showsFailure: Bool) in
            let added: Result<Void, any Error>
            do {
                try await store.queueMutation(Self.add("cm_milk"))
                added = .success(())
            } catch {
                added = .failure(error)
            }
            let shown = store.bootstrapState
            guard case .syncFailed = shown else { return (added, shown.contentState.queuedMutations.count, false) }
            return (added, shown.contentState.queuedMutations.count, true)
        }
        let leaving = Task.immediate { @MainActor in try await departure.leave(app) }
        do {
            // Whether or not they left, the save must end, or the test never would.
            defer { saves.signal() }
            try await DraftsBeforeFirstSyncTests.wait(for: "the maker to leave the screen") { app.households == nil }
        }
        let result = await adding.value
        try await leaving.value
        return result
    }

    @Test("a change to a shared list still being saved when its maker leaves the screen is kept for them", arguments: Departure.allCases)
    func leftWhileSaving(by departure: Departure) async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.setOnline(false)
            let ended = try await Self.addMilk(app, asMakerLeavesBy: departure)
            try ended.added.get()
            #expect(ended.queued == 0)
            await app.store.waitForSyncAndHouseholds()
            #expect(app.households == nil)
            #expect(app.store.bootstrapState.contentState.queuedMutations.isEmpty)

            await app.server.setOnline(true)
            try await departure.comeBack(app)
            await app.store.waitForSyncAndHouseholds()
            #expect(await app.server.items(in: "home") == ["eggs", "milk"])
            #expect(app.items == ["eggs", "milk"])
        }
    }

    @Test("a change that couldn't be saved says nothing on the screen that follows its maker's", arguments: Departure.allCases)
    func failedSaveWhileLeaving(by departure: Departure) async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.setOnline(false)
            try await app.store.queueMutation(Self.add("cm_milk"))
            // The queue takes no second change with the same id.
            let ended = try await Self.addMilk(app, asMakerLeavesBy: departure)
            #expect(throws: (any Error).self) { try ended.added.get() }
            #expect(!ended.showsFailure)
        }
    }

    @Test("while a shared list is open, a change the server failed to take goes again once its wait has passed, and no sooner")
    func sendingAgain() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.fail("cm_milk", .init(status: 500, code: "internal_error"))
            try await app.store.queueMutation(Self.add("cm_milk"))
            await app.store.requestSync().value
            await app.store.waitForSyncAndHouseholds()

            // The seconds since the last try, and how often the change has gone out by then.
            for (seconds, sent) in [(4.0, 1), (1, 2), (29, 2), (1, 3)] {
                if sent == 3 {
                    await app.server.fail("cm_milk", nil)
                }
                app.clock.pass(seconds)
                try await app.store.refreshSharedLists()
                await app.store.waitForSyncAndHouseholds()
                #expect(await app.server.count(of: "POST", "/api/v1/households") == sent)
            }
            #expect(await app.server.items(in: "home") == ["eggs", "milk"])
            #expect(app.items == ["eggs", "milk"])
            #expect(app.store.bootstrapState.contentState.queuedMutations.isEmpty)
        }
    }

    @Test("after minutes without a connection, a change goes soon after the open list is read again", arguments: [true, false])
    func connectionBack(readsFailedToo: Bool) async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            app.downloads.fail(.offline)
            await app.server.setOnline(!readsFailedToo)
            try await app.store.queueMutation(Self.add("cm_milk"))
            await app.store.waitForSyncAndHouseholds()
            for seconds in [0.0, 5, 30, 300] {
                app.clock.pass(seconds)
                try? await app.store.refreshSharedLists()
                await app.store.waitForSyncAndHouseholds()
            }
            #expect(app.store.bootstrapState.contentState.queuedMutations.map(\.nextRetryAt) == [nil])

            app.downloads.fail(nil)
            await app.server.setOnline(true)
            for seconds in [60.0, 10, 10] {
                app.clock.pass(seconds)
                try await app.store.refreshSharedLists()
                await app.store.waitForSyncAndHouseholds()
            }
            #expect(await app.server.items(in: "home") == ["eggs", "milk"])
            #expect(app.store.bootstrapState.contentState.queuedMutations.isEmpty)
        }
    }

    @Test("a sync the server answers with an error isn't asked for more often because the open list can be read")
    func syncFailsAlone() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            app.downloads.fail(.apiError, statusCode: 500)
            try await app.store.queueMutation(Self.add("cm_milk"))
            await app.store.waitForSyncAndHouseholds()
            let before = app.downloads.count
            // The seconds since the last try, and the syncs asked for by then.
            for (seconds, syncs) in [(0.0, 0), (5, 1), (29, 1), (1, 2), (299, 2), (1, 3)] {
                app.clock.pass(seconds)
                try await app.store.refreshSharedLists()
                await app.store.waitForSyncAndHouseholds()
                #expect(app.downloads.count - before == syncs)
            }
        }
    }

    @Test("while a shared list is open, a change whose answer timed out goes again, and is there once")
    func askingAgain() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.loseAnswer(to: "cm_milk")
            try await app.store.queueMutation(Self.add("cm_milk"))
            await app.store.requestSync().value
            await app.store.waitForSyncAndHouseholds()
            #expect(app.store.bootstrapState.contentState.queuedMutations.count == 1)

            await app.server.add("salt", to: "home")
            app.clock.pass(5)
            try await app.store.refreshSharedLists()
            await app.store.waitForSyncAndHouseholds()
            #expect(app.items == ["eggs", "milk", "salt"])
            #expect(app.store.bootstrapState.contentState.queuedMutations.isEmpty)
        }
    }

    @Test("a change to a shared list that finds no session is kept, and sent once there is one")
    func noSession() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.fail("cm_milk", FakeHouseholdServer.Failure(status: 401, code: "invalid_token"))
            try await app.store.queueMutation(Self.add("cm_milk"))
            app.store.requestSync()
            await app.store.waitForSyncAndHouseholds()
            #expect(app.store.bootstrapState.contentState.queuedMutations.map(\.clientMutationID) == ["cm_milk"])
            #expect(app.store.bootstrapState.contentState.queuedMutations.map(\.refusal) == [nil])

            await app.server.fail("cm_milk", nil)
            try await app.signIn("chef_ari")
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            #expect(await app.server.items(in: "home") == ["eggs", "milk"])
        }
    }

    @Test("a page still open when the server named an item changes it at once by the id it had")
    func changeByOldID() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            try await app.store.queueMutation(Self.add("cm_milk"))
            app.store.requestSync()
            await app.store.waitForSyncAndHouseholds()
            try await app.store.queueMutation(.householdRemoveItem(
                id: NativeQueuedMutation.localHouseholdItemID(addedBy: "cm_milk"), from: "list_home", in: "home", clientMutationID: "cm_remove", createdAt: Self.createdAt
            ))
            #expect(app.items == ["eggs"])
        }
    }

    @Test("someone with shared lists and nothing else sees them as the app opens with no connection")
    func opensOffline() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.setOnline(false)
            let reopened = app.reopen()
            await reopened.bootstrap()
            #expect(reopened.bootstrapState.contentState.households?.household(id: "home") != nil)
            if case .restoringCache = reopened.bootstrapState { Issue.record("still loading") }
            await reopened.waitForSyncAndHouseholds()
        }
    }

    @Test("signing out while the households are being read shows none")
    func signOutDuringRead() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.add("salt", to: "home")
            await app.server.whileNextReadTravels {
                try await app.store.performSettingsSessionOperation(.signOutLocally)
            }
            try await app.store.refreshHouseholds()
            #expect(app.households == nil)
            #expect(HouseholdSync.saved(in: await app.syncStore.loadSnapshot()) == nil)
        }
    }

    @Test("an answer that arrives as the device's store moves to someone else changes nothing on screen")
    func storeMovesDuringRead() async throws {
        try await Self.withApp { app in
            await app.store.bootstrap()
            await app.store.waitForSyncAndHouseholds()
            await app.server.add("salt", to: "home")
            await app.server.whileNextReadTravels {
                try await app.syncStore.appendMutations([], accountID: "chef_sam", environment: .production)
            }
            try await app.store.refreshHouseholds()
            #expect(app.items == ["eggs"])
        }
    }
}
