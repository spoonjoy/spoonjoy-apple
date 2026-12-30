import Foundation
import Synchronization
import Testing
@testable import SpoonjoyCore

/// The cook's layout choices as the app's store holds and sends them, when something goes wrong on the way: another cook
/// signs in, the disk is full, the server refuses, or its answer is lost.
@MainActor
@Suite("Recipe layout in the app's store")
struct RecipeLayoutStoreTests {
    nonisolated private static let now = Date(timeIntervalSince1970: 1_780_400_000)

    /// The app's clock, which each choice moves on, so no two are made at once.
    private final class Clock: Sendable {
        private let seconds = Mutex<Double>(0)
        var now: Date { RecipeLayoutStoreTests.now.addingTimeInterval(seconds.withLock { $0 }) }
        func tick() { seconds.withLock { $0 += 1 } }
    }

    private struct Kitchen {
        let clock: Clock
        let store: NativeLiveAppStore
        let server: FakeLayoutServer
        let vault: InMemoryTokenVault
        let directory: URL

        /// A sync, and the exchange of layout choices that follows it.
        @MainActor func sync() async {
            await store.bootstrap()
            await store.requestRecipeLayoutSync()?.value
        }

        @MainActor func choose(_ choice: RecipeLayoutChoice, _ on: Bool) {
            var layout = store.recipeLayout
            layout[choice] = on
            clock.tick()
            store.chooseRecipeLayout(layout)
        }
    }

    /// Each cook's token names them: "ari" holds "sj_ari".
    nonisolated private static func session(_ cook: String) throws -> AuthSession {
        try AuthSession(
            clientID: "client_live", accessToken: "sj_\(cook)", refreshToken: "refresh_\(cook)", tokenType: "Bearer",
            expiresAt: now.addingTimeInterval(600), scope: NativeAuthSession.defaultScope, accountID: cook
        )
    }

    private static func withKitchen(_ body: @MainActor (Kitchen) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-layout-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = FakeLayoutServer()
        let clock = Clock()
        let configuration = APIClientConfiguration.spoonjoyProduction
        let syncStore = InMemoryNativeSyncStore(checkpoint: nil, queue: NativeMutationQueue())
        let engine = NativeSyncEngine(store: syncStore, transport: FakePlanSyncTransport(server: server), clock: { clock.now })
        let vault = InMemoryTokenVault()
        try await vault.saveClientID("client_live")
        try await vault.saveSession(try session("ari"))
        let tokens = OAuthTokenResponse(accessToken: "sj_new", refreshToken: "refresh_new", tokenType: "Bearer", expiresIn: 3_600, scope: NativeAuthSession.defaultScope)
        let stateFile = directory.appendingPathComponent("state/native-app-state.json")
        let store = NativeLiveAppStore(dependencies: NativeLiveAppStoreDependencies(
            authSessionRepository: NativeAuthSessionRepository(
                vault: vault, clientName: "Spoonjoy Apple Tests", registerClient: { _, _ in "client_live" },
                exchangeCode: { _, _, _, _ in tokens }, refresh: { _, _ in tokens }, revoke: { _, _ in }, now: { clock.now }
            ),
            cacheStore: NativeDurableCacheStore(fileURL: directory.appendingPathComponent("cache.json")),
            syncStore: syncStore,
            syncEngine: engine,
            syncTriggerCoordinator: NativeSyncTriggerCoordinator(runner: engine, configuration: configuration),
            appStateStoreProvider: { NativeAppStateStore(fileURL: stateFile) },
            configuration: configuration,
            cacheEnvironment: .production,
            cookSessionClient: { _ in OffCookSessionClient() },
            recipeLayoutTransport: { URLSessionAPITransport(session: server, authenticationRefresher: $0) },
            now: { clock.now }
        ))
        try await body(Kitchen(clock: clock, store: store, server: server, vault: vault, directory: directory))
    }

    @Test("a choice still being sent when its cook signs out never reaches the next cook's account")
    func anotherCookSignsIn() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.sync()
            await kitchen.server.holdSaves()
            kitchen.choose(.notes, false)
            try await kitchen.server.waitForHeldSave()

            try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
            #expect(kitchen.store.recipeLayout == .standard)
            await kitchen.server.end("sj_ari")
            try await kitchen.vault.saveSession(try Self.session("bea"))
            await kitchen.server.answerSaves()
            await kitchen.sync()

            #expect(kitchen.store.recipeLayout == .standard)
            #expect(await kitchen.server.saves.map(\.token) == ["sj_ari"], "nothing was sent as the next cook")
            #expect(await kitchen.server.layout(of: "bea")["notes"] == true)
        }
    }

    @Test("an answer that arrives after its cook signed out changes nothing, and a guest's choice goes to nobody's account")
    func answeredAfterSigningOut() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.sync()
            await kitchen.server.holdSaves()
            kitchen.choose(.notes, false)
            try await kitchen.server.waitForHeldSave()

            try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
            kitchen.choose(.largeText, true)
            let guestsLayout = RecipeLayout(miseEnPlace: true, stepAmounts: true, notes: true, largeText: true)
            #expect(kitchen.store.recipeLayout == guestsLayout)
            await kitchen.server.answerSaves()
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(kitchen.store.recipeLayout == guestsLayout)
            #expect(await kitchen.server.saves.map(\.choices) == [["notes": false]])

            try await kitchen.vault.saveSession(try Self.session("bea"))
            await kitchen.sync()
            #expect(kitchen.store.recipeLayout == .standard)
            #expect(await kitchen.server.layout(of: "bea")["largeText"] == false)
        }
    }

    @Test("a choice made while another cook's session is already stored isn't sent as them")
    func anotherSessionIsStored() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.sync()
            try await kitchen.vault.saveSession(try Self.session("bea"))
            kitchen.choose(.notes, false)
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(await kitchen.server.saves.isEmpty)
            #expect(await kitchen.server.layout(of: "bea")["notes"] == true)
        }
    }

    @Test("a choice whose token has ended is sent again with the cook's own renewed one")
    func tokenEnds() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.sync()
            await kitchen.server.end("sj_ari")
            kitchen.choose(.notes, false)
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(await kitchen.server.saves.map(\.token) == ["sj_ari", "sj_new"])
            #expect(!kitchen.store.recipeLayout.notes)
        }
    }

    @Test("when this device can't save, a choice is still shown and sent, and the account's choices still show")
    func diskIsFull() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.sync()
            // Where the kitchen is saved there is now a file, so nothing can be written there.
            let folder = kitchen.directory.appendingPathComponent("state")
            try? FileManager.default.removeItem(at: folder)
            try Data().write(to: folder)

            kitchen.choose(.notes, false)
            #expect(!kitchen.store.recipeLayout.notes)
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(await kitchen.server.layout(of: "ari")["notes"] == false)
            #expect(!kitchen.store.recipeLayout.notes)

            await kitchen.server.choose("largeText", true, as: "ari")
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(kitchen.store.recipeLayout.largeText)
            #expect(!kitchen.store.recipeLayout.notes)
        }
    }

    @Test("a choice the account refuses goes back with the reason, and stops neither the other choices nor the account's")
    func refused() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.sync()
            await kitchen.server.setOnline(false)
            kitchen.choose(.notes, false)
            kitchen.choose(.stepAmounts, false)
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(kitchen.store.recipeLayoutRefusal == nil, "no connection is no refusal")
            #expect(!kitchen.store.recipeLayout.notes)

            await kitchen.server.setOnline(true)
            await kitchen.server.refuse("notes", status: 403)
            await kitchen.server.choose("largeText", true, as: "ari")
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(kitchen.store.recipeLayout.notes, "the account's own choice stands")
            #expect(kitchen.store.recipeLayoutRefusal == "No notes.")
            #expect(kitchen.store.recipeLayout.largeText)
            #expect(!kitchen.store.recipeLayout.stepAmounts)
            #expect(await kitchen.server.layout(of: "ari")["stepAmounts"] == false, "the choice after it was sent")

            let tries = await kitchen.server.saves.count
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(await kitchen.server.saves.count == tries, "a refused choice isn't sent again")

            kitchen.choose(.miseEnPlace, false)
            #expect(kitchen.store.recipeLayoutRefusal == nil)
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(await kitchen.server.layout(of: "ari")["miseEnPlace"] == false)
        }
    }

    @Test("a busy server, a lost answer and a server without the layout all keep the choice to send again", arguments: [503, 429, 404, nil] as [Int?])
    func keptToSendAgain(status: Int?) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.sync()
            if let status {
                await kitchen.server.refuse("notes", status: status)
            } else {
                await kitchen.server.loseNextAnswer()
            }
            kitchen.choose(.notes, false)
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(!kitchen.store.recipeLayout.notes)
            #expect(kitchen.store.recipeLayoutRefusal == nil)

            await kitchen.server.accept("notes")
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(await kitchen.server.layout(of: "ari")["notes"] == false)
            #expect(!kitchen.store.recipeLayout.notes)
        }
    }

    @Test("an error page from something in between is no refusal, and the choice goes out once Spoonjoy answers", arguments: [
        (403, "<html><body>Blocked by this network</body></html>"),
        (400, "{\"ok\":fal"),
    ])
    func notSpoonjoysAnswer(status: Int, text: String) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.sync()
            await kitchen.server.answerInstead((status, text))
            kitchen.choose(.notes, false)
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(!kitchen.store.recipeLayout.notes)
            #expect(kitchen.store.recipeLayoutRefusal == nil)

            await kitchen.server.answerInstead(nil)
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(await kitchen.server.layout(of: "ari")["notes"] == false)
            #expect(!kitchen.store.recipeLayout.notes)
        }
    }

    @Test("a refusal of a choice the cook has since changed again isn't shown against the new one")
    func refusedAfterChangingAgain() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.sync()
            await kitchen.server.refuse("notes", status: 403)
            await kitchen.server.holdSaves()
            kitchen.choose(.notes, false)
            try await kitchen.server.waitForHeldSave()
            kitchen.choose(.notes, true)
            await kitchen.server.acceptAfterHeldSaves("notes")
            await kitchen.store.requestRecipeLayoutSync()?.value
            #expect(kitchen.store.recipeLayoutRefusal == nil)
            #expect(kitchen.store.recipeLayout.notes)
        }
    }

    @Test("a choice changed again while the first is on its way ends as the cook last left it, here and on the account")
    func changedWhileSending() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.sync()
            await kitchen.server.holdSaves()
            kitchen.choose(.notes, false)
            try await kitchen.server.waitForHeldSave()
            kitchen.choose(.largeText, true)
            kitchen.choose(.miseEnPlace, false)
            kitchen.choose(.miseEnPlace, true)
            await kitchen.server.answerSaves()
            await kitchen.store.requestRecipeLayoutSync()?.value
            let expected = RecipeLayout(miseEnPlace: true, stepAmounts: true, notes: false, largeText: true)
            #expect(kitchen.store.recipeLayout == expected)
            #expect(await kitchen.server.layout(of: "ari") == ["miseEnPlace": true, "stepAmounts": true, "notes": false, "largeText": true])
        }
    }
}

/// `/api/v1/me/recipe-layout` in memory, one layout for each cook, for requests as the app sends them.
private actor FakeLayoutServer: URLSessionPerforming {
    struct Save { let token: String; let choices: [String: Bool] }

    private(set) var saves: [Save] = []
    private var layouts: [String: [String: Bool]] = [:]
    private var ended = Set<String>()
    private var refusals: [String: Int] = [:]
    private var page: (status: Int, text: String)?
    private var acceptsAfterRefusal = Set<String>()
    private var isOnline = true
    private var losesAnswer = false
    private var holdsSaves = false
    private var heldSaves: [CheckedContinuation<Void, Never>] = []

    func layout(of cook: String) -> [String: Bool] {
        layouts[cook] ?? ["miseEnPlace": true, "stepAmounts": true, "notes": true, "largeText": false]
    }

    /// The cook chooses this on the website.
    func choose(_ choice: String, _ on: Bool, as cook: String) {
        var layout = layout(of: cook)
        layout[choice] = on
        layouts[cook] = layout
    }

    func setOnline(_ online: Bool) { isOnline = online }
    /// Every save of this choice is answered with `status`.
    func refuse(_ choice: String, status: Int) { refusals[choice] = status }
    func accept(_ choice: String) { refusals[choice] = nil }
    /// Something between the app and Spoonjoy answers every request with this instead. Nil: Spoonjoy answers.
    func answerInstead(_ page: (status: Int, text: String)?) { self.page = page }
    /// The next save is taken, but its answer never arrives.
    func loseNextAnswer() { losesAnswer = true }
    /// The token is worth nothing any more, as after a sign-out.
    func end(_ token: String) { ended.insert(token) }

    /// The server is slow: from now on a save gets no answer until `answerSaves`.
    func holdSaves() { holdsSaves = true }
    func answerSaves() {
        holdsSaves = false
        heldSaves.forEach { $0.resume() }
        heldSaves = []
    }
    /// The saves already held are refused, and this choice is accepted from then on.
    func acceptAfterHeldSaves(_ choice: String) {
        acceptsAfterRefusal.insert(choice)
        answerSaves()
    }
    func waitForHeldSave() async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while heldSaves.isEmpty {
            try #require(ContinuousClock.now < deadline, "the choice was never sent")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard isOnline else {
            throw URLError(.notConnectedToInternet)
        }
        if let page {
            return (Data(page.text.utf8), HTTPURLResponse(url: request.url!, statusCode: page.status, httpVersion: nil, headerFields: ["Content-Type": page.text.hasPrefix("<") ? "text/html" : "application/json"])!)
        }
        let token = String((request.value(forHTTPHeaderField: "Authorization") ?? "").dropFirst("Bearer ".count))
        let sent = request.httpMethod == "PATCH"
            ? try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
            : [:]
        let choices = sent.filter { $0.key != "changedSecondsAgo" }.compactMapValues { $0 as? Bool }
        if !choices.isEmpty {
            saves.append(Save(token: token, choices: choices))
            if holdsSaves {
                await withCheckedContinuation { heldSaves.append($0) }
            }
        }
        guard !ended.contains(token) else {
            return Self.respond(["ok": false, "requestId": "req", "error": ["code": "invalid_token", "message": "Sign in again.", "status": 401]], 401, request)
        }
        if let (choice, status) = refusals.first(where: { choices[$0.key] != nil }) {
            if acceptsAfterRefusal.remove(choice) != nil {
                refusals[choice] = nil
            }
            return Self.respond(["ok": false, "requestId": "req", "error": ["code": "refused", "message": "No \(choice).", "status": status]], status, request)
        }
        // A renewed token is the first cook's.
        let cook = token == "sj_new" ? "ari" : String(token.dropFirst("sj_".count))
        choices.forEach { choose($0.key, $0.value, as: cook) }
        if losesAnswer, !choices.isEmpty {
            losesAnswer = false
            throw URLError(.timedOut)
        }
        return Self.respond(["ok": true, "requestId": "req", "data": ["layout": layout(of: cook)]], 200, request)
    }

    private static func respond(_ object: [String: Any], _ status: Int, _ request: URLRequest) -> (Data, URLResponse) {
        (
            try! JSONSerialization.data(withJSONObject: object),
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        )
    }
}
