import Foundation
import Testing
@testable import SpoonjoyCore

/// Changes made after signing in, before a sync has told the app which account it is, go out as the person who made them.
@Suite("Changes made before the first sync")
@MainActor
struct ChangesBeforeFirstSyncTests {
    private typealias Phone = DraftsBeforeFirstSyncTests.Phone

    private nonisolated static let madeAt = "2026-10-09T08:00:00.000Z"

    private nonisolated static func milk(_ id: String = "cm_milk") -> NativeQueuedMutation {
        .shoppingAddItem(name: "Oat milk", quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: id, createdAt: madeAt)
    }

    /// A recipe import carries its private text with it.
    private static func diaryImport() throws -> NativeQueuedMutation {
        let page = CaptureDraft(id: "diary", source: .text, rawText: "Gran's secret soup", imageAssetIdentifier: nil, createdAt: madeAt)
        return .recipeImportSubmit(source: try page.importSource(), clientMutationID: "cm_import", createdAt: madeAt)
    }

    private static func phoneWithWaitingChanges(inBrowser: Bool = false) async throws -> Phone {
        let phone = try Phone()
        try await phone.signIn(as: "chef_ari", inBrowser: inBrowser, thenOffline: true)
        _ = try await phone.app.queueMutations([milk(), try diaryImport()])
        return phone
    }

    private static func notes(_ phone: Phone) -> [String] {
        phone.app.bootstrapState.settingsSurfaceViewModel.unclaimedChangesNotes
    }

    @Test("a change and an import made offline are never sent as the next person, and go out once their maker is back")
    func changesGoOutAsTheirMaker() async throws {
        let phone = try await Self.phoneWithWaitingChanges()
        defer { phone.erase() }
        #expect(phone.app.bootstrapState.settingsSurfaceViewModel.signOutConfirmation.hasSuffix("2 changes haven't been sent yet. Sign in the same way again to send them."))
        try await phone.signOut()

        try await phone.signIn(as: "chef_bo", thenOffline: true)
        #expect(phone.content.queuedMutations.isEmpty)
        _ = try await phone.app.queueMutations([Self.milk("cm_bos")])
        await phone.reconnect(as: "chef_bo")
        await phone.app.bootstrap()
        #expect(await phone.server.sent == ["chef_bo: cm_bos"])
        // Bo learns that something is kept here, and nothing of what it says or who made it.
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(Self.notes(phone) == ["2 changes on this device were made before Spoonjoy knew whose account it was. They will be sent when the person who made them signs in the same way again."])
        try await phone.signOut()

        try await phone.signIn(as: "chef_ari")
        #expect(await phone.server.sent == ["chef_bo: cm_bos", "chef_ari: cm_milk", "chef_ari: cm_import"])
        #expect(Self.notes(phone).isEmpty)
        await phone.app.bootstrap()
        #expect(await phone.server.sent.count == 3)
    }

    @Test("the person who made a change still sees it waiting after a relaunch, and nobody else's kitchen")
    func waitingChangesStayInSight() async throws {
        let phone = try await Self.phoneWithWaitingChanges()
        defer { phone.erase() }
        try phone.launch()
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == nil)
        #expect(phone.content.queuedMutations.map(\.clientMutationID) == ["cm_milk", "cm_import"])
        #expect(Self.notes(phone).isEmpty)
    }

    @Test("changes wait beside another account's, and each goes out as its own")
    func twoAccountsWaitTogether() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_bo")
        await phone.server.fail(with: URLError(.badServerResponse))
        _ = try await phone.app.queueMutations([Self.milk("cm_bos")])
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        _ = try await phone.app.queueMutations([Self.milk()])
        #expect(phone.content.queuedMutations.map(\.clientMutationID) == ["cm_milk"])
        await phone.reconnect(as: "chef_ari")
        #expect(await phone.server.sent == ["chef_ari: cm_milk"])
        try await phone.signOut()
        try await phone.signIn(as: "chef_bo")
        #expect(await phone.server.sent == ["chef_ari: cm_milk", "chef_bo: cm_bos"])
    }

    @Test("a browser sign-in doesn't say who it was, so its unsent changes are kept, never sent, and it says so before signing out")
    func browserSignInCannotBeMatched() async throws {
        let phone = try await Self.phoneWithWaitingChanges(inBrowser: true)
        defer { phone.erase() }
        #expect(phone.app.bootstrapState.settingsSurfaceViewModel.signOutConfirmation.hasSuffix("2 changes haven't been sent yet. Once you sign out, Spoonjoy can't send them."))
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari", inBrowser: true)
        #expect(await phone.server.sent.isEmpty)
        #expect(Self.notes(phone) == ["2 changes on this device can't be sent, because Spoonjoy can't tell who made them. They are still saved here."])
        #expect(try String(contentsOf: phone.syncFile, encoding: .utf8).contains("Gran's secret soup"))
    }

    @Test("changes that were waiting when the app was updated don't say whose they are: they are kept, counted, and never sent")
    func changesFromBeforeTheUpdate() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await FileBackedNativeSyncStore(fileURL: phone.syncFile).appendMutations([Self.diaryImport()], accountID: nil, environment: .production)
        try phone.launch()
        try await phone.signIn(as: "chef_bo", thenOffline: true)
        _ = try await phone.app.queueMutations([Self.milk("cm_bos")])
        await phone.reconnect(as: "chef_bo")
        await phone.app.bootstrap()
        #expect(await phone.server.sent == ["chef_bo: cm_bos"])
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(Self.notes(phone) == ["1 change on this device can't be sent, because Spoonjoy can't tell who made it. It is still saved here."])
        #expect(try String(contentsOf: phone.syncFile, encoding: .utf8).contains("Gran's secret soup"))
    }

    @Test("an app closed before its sync could hand the changes over sends them at the next one, once")
    func handOverIsNotLost() async throws {
        let store = InMemoryNativeSyncStore(checkpoint: nil, queue: NativeMutationQueue())
        try await store.appendMutations([Self.milk()], accountID: "unbound:password-ari", environment: .production)
        // The first of the two saves happened, then the app was closed.
        try await store.appendMutations([Self.milk()], accountID: "chef_ari", environment: .production)
        try await store.giveEdits(of: "unbound:password-ari", to: "chef_ari", environment: .production)
        try await store.giveEdits(of: "unbound:password-ari", to: "chef_ari", environment: .production)
        let snapshot = await store.loadSnapshot()
        #expect(snapshot.queue.mutations.map(\.clientMutationID) == ["cm_milk"])
        #expect(snapshot.parkedQueues.isEmpty)
    }

    @Test("when a sign-in is ended everywhere before any sync, its changes leave this device and nobody else's do")
    func revokingForgetsOnlyThatSignIn() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_bo")
        await phone.server.fail(with: URLError(.badServerResponse))
        _ = try await phone.app.queueMutations([Self.milk("cm_bos")])
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        _ = try await phone.app.queueMutations([try Self.diaryImport()])

        await phone.server.fail(with: TokenRefreshError.sessionRevoked)
        await phone.app.bootstrap()
        #expect(try !String(contentsOf: phone.syncFile, encoding: .utf8).contains("Gran's secret soup"))
        try await phone.signIn(as: "chef_bo")
        #expect(await phone.server.sent == ["chef_bo: cm_bos"])
    }

    @Test("Settings counts what is kept for someone else, one or many")
    func notes() {
        #expect(NativeUnclaimedChanges.none.notes.isEmpty)
        #expect(NativeUnclaimedChanges(waitingForSignIn: 1, ofUnknownPerson: 2).notes == [
            "1 change on this device was made before Spoonjoy knew whose account it was. It will be sent when the person who made it signs in the same way again.",
            "2 changes on this device can't be sent, because Spoonjoy can't tell who made them. They are still saved here.",
        ])
    }

    @Test("Sign out says what happens to one unsent change", arguments: [("password-ari", "1 change hasn't been sent yet. Sign in the same way again to send it."), ("5B7C", "1 change hasn't been sent yet. Once you sign out, Spoonjoy can't send it.")])
    func signingOutWithOneChange(signInID: String, said: String) throws {
        let session = try AuthSession(clientID: "client", accessToken: "a", refreshToken: "r", tokenType: "Bearer", expiresAt: .distantFuture, scope: NativeAuthSession.defaultScope, signInID: signInID)
        #expect(SettingsSurfaceViewModel.unsentChangesNote(count: 1, unnamedSession: session) == " \(said)")
        #expect(SettingsSurfaceViewModel.unsentChangesNote(count: 0, unnamedSession: session).isEmpty)
        #expect(SettingsSurfaceViewModel.unsentChangesNote(count: 1, unnamedSession: nil).isEmpty)
    }
}
