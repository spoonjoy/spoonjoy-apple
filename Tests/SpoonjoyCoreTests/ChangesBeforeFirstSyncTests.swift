import Foundation
import Testing
@testable import SpoonjoyCore

/// Changes made after signing in, before a sync has told the app which account it is, go out as the person who made them.
@Suite("Changes made before the first sync", .timeLimit(.minutes(2)))
@MainActor
struct ChangesBeforeFirstSyncTests {
    private typealias Keychain = DraftsBeforeFirstSyncTests.Keychain
    private typealias Phone = DraftsBeforeFirstSyncTests.Phone
    private typealias Waiting = DraftsBeforeFirstSyncTests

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

    @Test("when someone else signs in while the server refuses a request, that request is not sent again as them", arguments: [true, false], [true, false])
    func refusedRequestStaysItsMakers(named: Bool, aChange: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: !named)
        await phone.server.fail(with: URLError(.badServerResponse))
        _ = try await phone.app.queueMutations([Self.milk(), try Self.diaryImport()])
        await phone.app.bootstrap()

        await phone.server.answer(for: "chef_ari")
        await phone.server.refuse(aChange: aChange) { [weak phone] in
            _ = try await phone?.changeHands(to: "chef_bo")
        }
        await phone.app.bootstrap()
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_bo")
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(await phone.server.sent.isEmpty)
        try await phone.signOut()

        try await phone.signIn(as: "chef_ari")
        #expect(await phone.server.sent == ["chef_ari: cm_milk", "chef_ari: cm_import"])
    }

    @Test("a sync that names the account after someone else has signed in doesn't give them its name")
    func lateNameIsNotTheNextPersons() async throws {
        let phone = try await Self.phoneWithWaitingChanges()
        defer { phone.erase() }
        await phone.server.answer(for: "chef_ari")
        let repository = phone.app.authSessionRepository
        let ari = try #require(try await phone.vault.loadSession())
        try await phone.changeHands(to: "chef_bo").value
        await #expect(throws: TokenRefreshError.missingSession) {
            _ = try await repository.bindAccountID("chef_ari", to: ari)
        }
        #expect(try await phone.vault.loadSession()?.accountID != "chef_ari")
    }

    @Test("a sync that learns its account's name just as someone else signs in leaves them their own sign-in")
    func lateNameThroughTheApp() async throws {
        let phone = try await Self.phoneWithWaitingChanges()
        defer { phone.erase() }
        await phone.server.answer(for: "chef_ari")
        await phone.server.afterNextAnswer { [weak phone] in
            try await phone?.signInInAnotherWindow(as: "chef_bo")
        }
        await phone.app.bootstrap()
        #expect(try await phone.vault.loadSession()?.accountID != "chef_ari")
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_bo")
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(await !phone.server.sent.contains { $0.hasPrefix("chef_bo") })
    }

    /// What a window sends right away, outside the queue.
    enum DirectSend: CaseIterable, Sendable {
        case importRecipe, saveRecipe, createRecipe, changeSettings, deleteAccount

        @MainActor
        func send(from app: NativeLiveAppStore, making change: NativeQueuedMutation = ChangesBeforeFirstSyncTests.milk()) async throws {
            let request = ModerationRequests.blocks()
            switch self {
            case .importRecipe: _ = try await app.executeCaptureImportRequest(request)
            case .saveRecipe: try await app.executeRecipeEditorRequest(request, making: change)
            case .createRecipe: _ = try await app.executeRecipeCreateRequest(request, making: [change])
            case .changeSettings: _ = try await app.executeSettingsActionRequest(request, responseHandling: .refreshOnly, making: change)
            case .deleteAccount: _ = try await app.executeSettingsActionRequest(request, responseHandling: .deleteAccountThenSignOutLocally)
            }
        }

        /// Whether the queue could hold it too. An import's draft stays with its maker instead.
        var isAChange: Bool { [.saveRecipe, .createRecipe, .changeSettings].contains(self) }
    }

    /// Answers each of those requests.
    private nonisolated static let taken = Data(#"""
        {"deleted": true, "reassignedRecipes": 0, "deletedRecipes": 0, "recipe": {
            "id": "secret_soup", "title": "Gran's secret soup", "description": null, "servings": null,
            "chef": {"id": "chef_ari", "username": "ari", "photoUrl": null},
            "coverImageUrl": null, "coverProvenanceLabel": null, "coverSourceType": null, "coverVariant": null,
            "href": "/recipes/secret_soup", "canonicalUrl": "https://spoonjoy.app/recipes/secret_soup",
            "attribution": {"creditText": "Ari", "canonicalUrl": "https://spoonjoy.app/recipes/secret_soup", "sourceUrl": null, "sourceHost": null, "sourceRecipe": null},
            "createdAt": "2026-06-24T09:00:00.000Z", "updatedAt": "2026-06-24T09:00:00.000Z", "steps": [], "cookbooks": [], "recentSpoons": []
        }}
        """#.utf8)

    @Test("what is sent right away stays its maker's when someone else signs in before the server answers", arguments: DirectSend.allCases, [true, false])
    func lateAnswerStaysItsMakers(what: DirectSend, isTaken: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.answerNextDirect(with: isTaken ? Self.taken : nil) { [weak phone] in
            try await phone?.changeHands(to: "chef_bo").value
            await phone?.app.bootstrap()
        }
        // Not an offline error: the screens queue an offline copy for whoever is signed in.
        await #expect(throws: TokenRefreshError.missingSession) { try await what.send(from: phone.app) }
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_bo")
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(phone.content.recipes.isEmpty)
        #expect(await phone.server.sent.isEmpty)
        #expect(try await phone.vault.loadSession()?.accountID == "chef_bo")
        try await phone.signOut()

        // An edit the server didn't get goes out once its maker is back.
        try await phone.signIn(as: "chef_ari")
        #expect(await phone.server.sent == (what.isAChange && !isTaken ? ["chef_ari: cm_milk"] : []))
    }

    enum LeavingError: CaseIterable, Sendable {
        case signedOut, cancelled, serverTrouble, signInRefused, offline

        var error: any Error {
            let api = { (status: Int) in
                APITransportError(kind: .apiError, requestID: nil, statusCode: status, apiError: nil, retryDecision: .doNotRetry)
            }
            return switch self {
            case .signedOut: TokenRefreshError.missingSession
            case .cancelled: CancellationError()
            case .serverTrouble: api(503)
            case .signInRefused: api(401)
            case .offline: APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
            }
        }
    }

    @Test("however a request ends after its maker left, the change waits for them", arguments: LeavingError.allCases)
    func changeWaitsHoweverItEnds(ending: LeavingError) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.answerNextDirect(with: nil) { [weak phone] in
            try await phone?.changeHands(to: "chef_bo").value
            await phone?.app.bootstrap()
            throw ending.error
        }
        await #expect(throws: TokenRefreshError.missingSession) { try await DirectSend.saveRecipe.send(from: phone.app) }
        await phone.app.bootstrap()
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(await phone.server.sent.isEmpty)
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari")
        #expect(await phone.server.sent == ["chef_ari: cm_milk"])
    }

    @Test("a change the server turned down after its maker left is over, but one it was still busy with is sent again", arguments: [true, false])
    func refusedChangeIsNotSentAgain(isBusy: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.answerNextDirect(with: nil) { [weak phone] in
            try await phone?.changeHands(to: "chef_bo").value
            await phone?.app.bootstrap()
            throw APITransportError(
                kind: .apiError, requestID: nil, statusCode: isBusy ? 409 : 422, apiError: nil,
                retryDecision: isBusy ? .retrySameRequest(afterSeconds: nil) : .doNotRetry
            )
        }
        await #expect(throws: TokenRefreshError.missingSession) { try await DirectSend.saveRecipe.send(from: phone.app) }
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari")
        #expect(await phone.server.sent == (isBusy ? ["chef_ari: cm_milk"] : []))
    }

    @Test("a change waits for its maker when signing out calls off the request for a new token", arguments: [true, false])
    func changeWaitsWhenSigningOutCancelsTheRefresh(isSavedWhileSigningOut: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        try await phone.expireToken()
        await phone.server.whileRefreshing { [weak phone] in
            if !isSavedWhileSigningOut { await phone?.startSigningOut() }
            try await Waiting.wait(for: "signing out to call off the refresh") { false }
        }
        if isSavedWhileSigningOut {
            await phone.server.whileRevoking { [server = phone.server] in
                try await Waiting.wait(for: "the app to ask for a new token") { await server.isRefreshing }
            }
            phone.startSigningOut()
            try await Waiting.wait(for: "signing out to reach the server") { await phone.server.isRevoking }
        }
        await #expect(throws: TokenRefreshError.missingSession) { try await DirectSend.saveRecipe.send(from: phone.app) }
        try await phone.signingOut?.value
        #expect(phone.content.authSessionState.session == nil)
        #expect(await phone.server.sentDirectly.isEmpty)
        try await phone.signIn(as: "chef_ari")
        #expect(await phone.server.sent == ["chef_ari: cm_milk"])
    }

    @Test("a change that fails while its maker signs out waits for them, or goes out if they can't be signed out", arguments: [true, false])
    func changeThatFailsWhileSigningOut(signsOut: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.fail(with: URLError(.badServerResponse))
        await phone.server.answer(for: "chef_ari")
        if !signsOut { await phone.vault.refuseToForget() }
        // Signing out tells the server first. Meanwhile the request fails, and the change is kept without a sync, which
        // would still be for the account that is leaving.
        await phone.server.whileRevoking { [weak phone] in
            try await Waiting.wait(for: "the change to be kept") { await phone?.hasKeptAChange != false }
            #expect(await phone?.server.hasAnswered == false)
        }
        await phone.server.answerNextDirect(with: nil) { [weak phone] in
            await phone?.startSigningOut()
            try await Waiting.wait(for: "signing out to reach the server") { await phone?.server.isRevoking != false }
            throw LeavingError.serverTrouble.error
        }
        await #expect(throws: TokenRefreshError.missingSession) { try await DirectSend.saveRecipe.send(from: phone.app) }
        phone.hasKeptAChange = true
        if signsOut {
            try await phone.signingOut?.value
            #expect(phone.content.authSessionState.session == nil)
            try await phone.signIn(as: "chef_ari")
        } else {
            await #expect(throws: Keychain.Refusal.self) { try await phone.signingOut?.value }
            await phone.app.waitForSync()
            #expect(phone.content.trustedAccountID == "chef_ari")
        }
        #expect(await phone.server.sent == ["chef_ari: cm_milk"])
    }

    @Test("someone who signs straight back in while a change is sent gets it sent once, or hears why it was refused", arguments: [true, false])
    func signingStraightBackIn(isRefused: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.answerNextDirect(with: nil) { [weak phone] in
            try await phone?.signOut()
            try await phone?.signIn(as: "chef_ari")
            if isRefused {
                throw APITransportError(kind: .apiError, requestID: nil, statusCode: 422, apiError: nil, retryDecision: .doNotRetry)
            }
        }
        let error = await #expect(throws: (any Error).self) { try await DirectSend.saveRecipe.send(from: phone.app) }
        #expect((error as? APITransportError)?.statusCode == (isRefused ? 422 : nil))
        #expect(isRefused || error as? TokenRefreshError == .missingSession)
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_ari")
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(await phone.server.sent == (isRefused ? [] : ["chef_ari: cm_milk"]))
    }

    @Test("a change waits for its maker who leaves while the app gets a new token for it", arguments: [true, false])
    func changeWaitsThroughARefresh(someoneElseSignsIn: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        try await phone.expireToken()
        await phone.server.whileRefreshing { [weak phone] in
            if someoneElseSignsIn {
                try await phone?.changeHands(to: "chef_bo").value
                await phone?.app.bootstrap()
            } else {
                try await phone?.signOut()
            }
            throw APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        }
        await #expect(throws: TokenRefreshError.missingSession) { try await DirectSend.saveRecipe.send(from: phone.app) }
        #expect(await phone.server.sentDirectly.isEmpty)
        if someoneElseSignsIn {
            await phone.app.bootstrap()
            #expect(phone.content.queuedMutations.isEmpty)
            #expect(await phone.server.sent.isEmpty)
            try await phone.signOut()
        }
        try await phone.signIn(as: "chef_ari")
        #expect(await phone.server.sent == ["chef_ari: cm_milk"])
    }

    @Test("someone who signs in while a sync still finds nobody signed in is signed in when it ends")
    func signingInDuringASignedOutSync() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        await phone.server.answer(for: "chef_ari")
        await phone.vault.afterNextRead { [weak phone] in try await phone?.enterPassword(of: "chef_ari") }
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_ari")
    }

    @Test("someone who signs in as a sync makes its last check for them is signed in when it ends")
    func signingInDuringTheLastCheck() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        await phone.server.answer(for: "chef_ari")
        await phone.duringTheCheckAfterSignedOutIsShown { [weak phone] in
            try await phone?.enterPassword(of: "chef_ari")
            await phone?.app.requestSync()
        }
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_ari")
    }

    @Test("someone who signs back in while a sync finds their old session no good is synced when it ends", arguments: [TokenRefreshError.sessionExpired, .missingSession])
    func signingBackInDuringARefusedSync(refusal: TokenRefreshError) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.fail(with: URLError(.badServerResponse))
        _ = try await phone.app.queueMutations([Self.milk()])
        await phone.app.waitForSync()
        await phone.server.answer(for: "chef_ari")
        try await phone.expireToken()
        await phone.server.whileRefreshing { [weak phone] in
            try await phone?.enterPassword(of: "chef_ari")
            await phone?.app.requestSync()
            throw refusal
        }
        await phone.app.bootstrap()
        #expect(!phone.content.isSessionExpired)
        #expect(await phone.server.sent == ["chef_ari: cm_milk"])
    }

    @Test("a new recipe's photo is never sent as someone who signed in before it, and goes to that recipe", arguments: [true, false], [true, false])
    func photoStaysWithItsMaker(someoneElseSignsIn: Bool, beforeTheAnswer: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let create = Self.milk("cm_soup")
        let photo = NativeQueuedMutation.coverUpload(
            recipeID: "recipe_local_cm_soup",
            image: NativeStagedMediaUpload(localStageID: "stage_soup", fileName: "cover.jpg", contentType: "image/jpeg", data: Data([1])),
            clientMutationID: "cm_photo", activate: true, generateEditorial: false, createdAt: Self.madeAt
        )
        // They leave while the server makes the recipe, or during the sync after that.
        await phone.server.answerNextDirect(with: Self.taken) { [weak phone] in
            guard beforeTheAnswer else { return }
            if someoneElseSignsIn {
                try await phone?.changeHands(to: "chef_bo").value
                await phone?.app.bootstrap()
            } else {
                try await phone?.signOut()
            }
        }
        if !beforeTheAnswer {
            await phone.server.afterNextAnswer { [weak phone] in
                if someoneElseSignsIn {
                    _ = try await phone?.changeHands(to: "chef_bo")
                } else {
                    await phone?.startSigningOut()
                    try await Waiting.wait(for: "signing out to end the session") { try await phone?.vault.loadSession() == nil }
                }
            }
        }
        await #expect(throws: TokenRefreshError.missingSession) {
            try await phone.app.executeRecipeCreateRequest(ModerationRequests.blocks(), making: [create, photo])
        }
        await phone.app.bootstrap()
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(await phone.server.sent.isEmpty)
        if someoneElseSignsIn { try await phone.signOut() }
        try await phone.signIn(as: "chef_ari")
        #expect(await phone.server.sent == ["chef_ari: cm_photo"])
        #expect(await phone.server.photoRecipes == ["secret_soup"])
    }

    @Test("a new API token is never shown to someone who signed in while the kitchen synced")
    func tokenIsNotShownToTheNextPerson() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let token = Data(#"""
            {"token": "sj_secret", "credential": {
                "id": "cred", "name": "Script", "tokenPrefix": "sj_s", "scopes": ["recipes:read"],
                "createdAt": "2026-10-09T08:00:00.000Z", "updatedAt": "2026-10-09T08:00:00.000Z"
            }}
            """#.utf8)
        await phone.server.answerNextDirect(with: token) {}
        await phone.server.afterNextAnswer { [weak phone] in
            _ = try await phone?.changeHands(to: "chef_bo")
        }
        await #expect(throws: TokenRefreshError.missingSession) {
            try await phone.app.executeSettingsActionRequest(ModerationRequests.blocks(), responseHandling: .captureCreatedAPIToken)
        }
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_bo")
    }

    @Test("an account deleted from a window that missed the next sign-in leaves that person signed in")
    func deletionLeavesTheNextPersonSignedIn() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.answerNextDirect(with: Self.taken) { [weak phone] in
            try await phone?.signInInAnotherWindow(as: "chef_bo")
        }
        try await DirectSend.deleteAccount.send(from: phone.app)
        #expect(phone.content.trustedAccountID == "chef_bo")
        #expect(try await phone.vault.loadSession()?.accountID == "chef_bo")
    }

    @Test("an account deleted while another window signs it out leaves nobody signed in, and none of its changes")
    func deletionAfterAnotherWindowSignedOut() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.fail(with: URLError(.badServerResponse))
        _ = try await phone.app.queueMutations([Self.milk()])
        #expect(try String(contentsOf: phone.syncFile, encoding: .utf8).contains("cm_milk"))
        await phone.server.answerNextDirect(with: Self.taken) { [weak phone] in
            try await phone?.vault.clearSession()
        }
        try await DirectSend.deleteAccount.send(from: phone.app)
        #expect(phone.showsSignedOut)
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(try !String(contentsOf: phone.syncFile, encoding: .utf8).contains("cm_milk"))
    }

    @Test("what the server answers while its maker is still signed in is theirs", arguments: DirectSend.allCases)
    func answerIsItsMakers(what: DirectSend) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.answerNextDirect(with: Self.taken) {}
        try await what.send(from: phone.app)
        #expect(phone.content.recipes.map(\.id) == (what == .importRecipe ? ["secret_soup"] : []))
        #expect(phone.content.trustedAccountID == (what == .deleteAccount ? nil : "chef_ari"))
    }

    @Test("a window still showing one person's kitchen sends nothing as the person who signed in from another window", arguments: DirectSend.allCases, [true, false])
    func staleWindowSendsNothing(what: DirectSend, named: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: !named)
        // While Ari is signed in, it goes out as Ari.
        await #expect(throws: APITransportError.self) { try await what.send(from: phone.app, making: Self.milk("cm_first")) }
        #expect(await phone.server.sentDirectly == ["chef_ari"])

        try await phone.signInInAnotherWindow(as: "chef_bo")
        await #expect(throws: TokenRefreshError.missingSession) { try await what.send(from: phone.app) }
        #expect(await phone.server.sentDirectly == ["chef_ari"])

        // The window catches up by itself, and an edit made in it waits for its maker.
        await phone.app.waitForSync()
        #expect(phone.content.trustedAccountID == "chef_bo")
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(await phone.server.sent.isEmpty)
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari")
        #expect(await phone.server.sent == (what.isAChange ? ["chef_ari: cm_milk"] : []))
    }

    @Test("cook progress that comes back after someone else signed in is not put in their kitchen")
    func cookProgressStaysItsCooks() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        let cookServer = FakeCookServer()
        phone.cookServers = ["chef_ari": cookServer]
        try phone.launch()
        // Both cook the same recipe. Bo is still on its first step.
        try await phone.signIn(as: "chef_bo", thenOffline: true)
        phone.app.recordCookProgress(CookModeProgress(recipeID: "soup", stepIDs: ["step_1", "step_2"], startedAt: Self.madeAt))
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari")
        phone.app.recordCookProgress(CookModeProgress(recipeID: "soup", stepIDs: ["step_1", "step_2"], startedAt: Self.madeAt))
        await phone.app.requestCookSync().value
        await cookServer.seed(recipeID: "soup", progress: CookSyncProgress(activeStepIndex: 1, scaleFactor: 1, checkedIngredientIDs: [], checkedStepOutputIDs: []), revision: 4)

        await cookServer.holdNextRead()
        phone.app.cookModeOpened(recipeID: "soup")
        await cookServer.waitUntilReadIsHeld()
        // Signing out ends with a sync. If Bo is in by then, it opens Bo's kitchen and then waits for the held read.
        let signingOut = try await phone.changeHands(to: "chef_bo")
        async let kitchen: Void = phone.app.bootstrap()
        do {
            try await Waiting.wait(for: "the next person's kitchen") { phone.content.trustedAccountID == "chef_bo" }
        } catch {
            await cookServer.releaseRead()
            throw error
        }
        await cookServer.releaseRead()
        await kitchen
        try await signingOut.value
        await phone.app.waitForSync()
        #expect(phone.content.trustedAccountID == "chef_bo")
        #expect(phone.content.cookProgressByRecipeID["soup"]?.activeStepIndex == 0)
    }

    @Test("a change made while the first sync finishes is in sight at once, even if the connection goes again")
    func changeDuringTheFirstSync() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        phone.app.recordCaptureDraft(CaptureDraft(id: "page", source: .text, rawText: "Soup", imageAssetIdentifier: nil, createdAt: Self.madeAt))
        phone.duringFirstSync = {
            await phone.server.fail(with: URLError(.badServerResponse))
            _ = try? await phone.app.queueMutations([Self.milk()])
        }
        await phone.reconnect(as: "chef_ari")
        phone.duringFirstSync = nil
        #expect(phone.content.trustedAccountID == "chef_ari")
        #expect(phone.content.queuedMutations.map(\.clientMutationID) == ["cm_milk"])
        try phone.launch()
        await phone.app.bootstrap()
        #expect(phone.content.queuedMutations.map(\.clientMutationID) == ["cm_milk"])
        await phone.reconnect(as: "chef_ari")
        #expect(await phone.server.sent == ["chef_ari: cm_milk"])
    }

    @Test("changes handed over go out in the order they were made")
    func handOverKeepsTheOrderThingsWereDone() async throws {
        let store = InMemoryNativeSyncStore(checkpoint: nil, queue: NativeMutationQueue())
        let added = { (id: String, minute: Int) in
            NativeQueuedMutation.shoppingAddItem(name: id, quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: id, createdAt: "2026-10-09T08:0\(minute):00.000Z")
        }
        try await store.appendMutations([added("second", 2)], accountID: "unbound:password-ari", environment: .production)
        try await store.appendMutations([added("first", 1), added("third", 3)], accountID: "chef_ari", environment: .production)
        try await store.giveEdits(of: "unbound:password-ari", to: "chef_ari", environment: .production)
        #expect(await store.loadSnapshot().queue.mutations.map(\.clientMutationID) == ["first", "second", "third"])
    }

    @Test("a sync the screen starts by itself sends the waiting changes as their maker too")
    func screensOwnSync() async throws {
        let phone = try await Self.phoneWithWaitingChanges()
        defer { phone.erase() }
        await phone.server.answer(for: "chef_ari")
        try await phone.app.syncTriggerCoordinator.handle(.foreground)
        #expect(await phone.server.sent == ["chef_ari: cm_milk", "chef_ari: cm_import"])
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

    @MainActor
    private final class SecondChange {
        var task: Task<ShoppingSurfaceMutationOutcome, any Error>?
        /// What its maker does meanwhile.
        var leaving: Task<Void, any Error>?
    }

    /// How an account ends: its cook deletes it, or it is signed out everywhere, which the next sync finds out. Before the
    /// first sync the app doesn't know the account yet, only how its cook signed in.
    enum AccountEnd: CaseIterable, Sendable {
        case deleted, deletedBeforeTheFirstSync, signedOutEverywhere, signedOutEverywhereBeforeTheFirstSync

        var isDeleted: Bool { [.deleted, .deletedBeforeTheFirstSync].contains(self) }
        var isNamed: Bool { [.deleted, .signedOutEverywhere].contains(self) }
    }

    private static func endAccount(_ phone: Phone, in window: NativeLiveAppStore? = nil, isDeleted: Bool) async throws {
        let window: NativeLiveAppStore = window ?? phone.app
        if isDeleted {
            await phone.server.answerNextDirect(with: taken) {}
            try await DirectSend.deleteAccount.send(from: window)
        } else {
            await phone.server.fail(with: TokenRefreshError.sessionRevoked)
            await window.bootstrap()
        }
    }

    /// Ari signs in again after his account ended. A deleted account doesn't come back: he gets a new one.
    private static func signInAgain(_ phone: Phone, isDeleted: Bool) async throws {
        try await phone.signIn(as: "chef_ari", newAccount: isDeleted ? "chef_ari2" : nil)
    }

    /// Nothing Ari made before the account ended is saved or sent, but a change made since signing in again is kept as ever.
    private static func expectOnlyLaterChangesAreKept(_ phone: Phone, isDeleted: Bool) async throws {
        let saved = try String(contentsOf: phone.syncFile, encoding: .utf8)
        #expect(!saved.contains("cm_milk") && !saved.contains("cm_photo"))
        try await signInAgain(phone, isDeleted: isDeleted)
        #expect(await phone.server.sent.isEmpty)
        #expect(phone.content.queuedMutations.isEmpty)
        await phone.server.answerNextDirect(with: nil) { [weak phone] in try await phone?.signOut() }
        await #expect(throws: TokenRefreshError.missingSession) {
            try await DirectSend.saveRecipe.send(from: phone.app, making: milk("cm_later"))
        }
        try await signInAgain(phone, isDeleted: isDeleted)
        #expect(await phone.server.sent == [isDeleted ? "chef_ari2: cm_later" : "chef_ari: cm_later"])
    }

    @Test("a save still out when its maker's account ends isn't kept, however it ends", arguments: LeavingError.allCases, AccountEnd.allCases)
    func saveStillOutGoesWithTheAccount(ending: LeavingError, end: AccountEnd) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: !end.isNamed)
        await phone.server.answerNextDirect(with: nil) { @MainActor [weak phone] in
            guard let phone else { return }
            try await Self.endAccount(phone, isDeleted: end.isDeleted)
            throw ending.error
        }
        await #expect(throws: TokenRefreshError.missingSession) { try await DirectSend.saveRecipe.send(from: phone.app) }
        try await Self.expectOnlyLaterChangesAreKept(phone, isDeleted: end.isDeleted)
    }

    @Test("a save from before the account ended isn't kept once its maker has signed in again", arguments: AccountEnd.allCases)
    func saveStillOutIsNotKeptForANewSignIn(end: AccountEnd) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: !end.isNamed)
        await phone.server.answerNextDirect(with: nil) { @MainActor [weak phone] in
            guard let phone else { return }
            try await Self.endAccount(phone, isDeleted: end.isDeleted)
            try await Self.signInAgain(phone, isDeleted: end.isDeleted)
            throw LeavingError.offline.error
        }
        // Not an offline error: the screens would queue an offline copy.
        await #expect(throws: TokenRefreshError.missingSession) { try await DirectSend.saveRecipe.send(from: phone.app) }
        await phone.app.bootstrap()
        try await Self.expectOnlyLaterChangesAreKept(phone, isDeleted: end.isDeleted)
    }

    @Test("a new recipe's photo isn't kept when its maker's account ends before the recipe is made", arguments: AccountEnd.allCases)
    func photoGoesWithTheAccount(end: AccountEnd) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: !end.isNamed)
        await phone.server.answerNextDirect(with: Self.taken) { @MainActor [weak phone] in
            guard let phone else { return }
            try await Self.endAccount(phone, isDeleted: end.isDeleted)
        }
        await #expect(throws: TokenRefreshError.missingSession) {
            try await phone.app.executeRecipeCreateRequest(ModerationRequests.blocks(), making: [Self.milk(), Self.photo])
        }
        try await Self.expectOnlyLaterChangesAreKept(phone, isDeleted: end.isDeleted)
    }

    private static let photo = NativeQueuedMutation.coverUpload(
        recipeID: "recipe_local_cm_milk",
        image: NativeStagedMediaUpload(localStageID: "stage_soup", fileName: "cover.jpg", contentType: "image/jpeg", data: Data([1])),
        clientMutationID: "cm_photo", activate: true, generateEditorial: false, createdAt: madeAt
    )

    /// What happens to a new recipe that one window is sending, once the account has ended in another.
    enum SaveInTheOtherWindow: CaseIterable, Sendable {
        case getsNoAnswer, getsNoAnswerAfterSigningInAgain, isTaken
    }

    @Test("a recipe and its photo still out in one window go when the account ends in another", arguments: SaveInTheOtherWindow.allCases, AccountEnd.allCases)
    func saveStillOutInAnotherWindow(save: SaveInTheOtherWindow, end: AccountEnd) async throws {
        let phone = try Phone(hasPhotoFolder: true)
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: !end.isNamed)
        let other = phone.openWindow()
        await other.bootstrap()
        await phone.server.answerNextDirect(with: save == .isTaken ? Self.taken : nil) { @MainActor [weak phone] in
            guard let phone else { return }
            try await Self.endAccount(phone, in: other, isDeleted: end.isDeleted)
            if save == .getsNoAnswerAfterSigningInAgain {
                await phone.server.answer(for: end.isDeleted ? "chef_ari2" : "chef_ari")
                try await phone.enterPassword(of: "chef_ari")
                await other.bootstrap()
            }
        }
        await #expect(throws: TokenRefreshError.missingSession) {
            try await phone.app.executeRecipeCreateRequest(ModerationRequests.blocks(), making: [Self.milk(), Self.photo])
        }
        #expect(phone.savedPhotos.isEmpty)
        await phone.app.bootstrap()
        try await Self.expectOnlyLaterChangesAreKept(phone, isDeleted: end.isDeleted)
    }

    /// How an edit made in a window that hasn't synced ends, once its maker has signed in again in another.
    enum LaterEdit: CaseIterable, Sendable {
        case getsNoAnswer, getsNoAnswerWhileSigningOut
    }

    /// Ari's account ends in another window, and he signs in again there. The other window may not show him yet.
    private static func comeBack(_ phone: Phone, isDeleted: Bool, isShown: Bool) async throws {
        let other = phone.openWindow()
        await other.bootstrap()
        try await endAccount(phone, in: other, isDeleted: isDeleted)
        await phone.server.answer(for: isDeleted ? "chef_ari2" : "chef_ari")
        try await phone.enterPassword(of: "chef_ari")
        if isShown { await other.bootstrap() }
    }

    @Test("an edit that gets no answer is kept when its maker was signed out everywhere and signed in again in another window", arguments: [true, false], [true, false])
    func editAfterSigningInAgainElsewhere(isNamed: Bool, isShown: Bool) async throws {
        for edit in LaterEdit.allCases {
            let phone = try Phone(hasPhotoFolder: true)
            defer { phone.erase() }
            try await phone.signIn(as: "chef_ari", thenOffline: !isNamed)
            try await Self.comeBack(phone, isDeleted: false, isShown: isShown)

            switch edit {
            case .getsNoAnswer:
                await phone.server.answerNextDirect(with: nil) {}
                // An offline error, so the screen queues a copy, as it does for anyone still signed in.
                let error = await #expect(throws: APITransportError.self) {
                    try await phone.app.executeRecipeCreateRequest(ModerationRequests.blocks(), making: [Self.milk()])
                }
                #expect(error?.isOffline == true)
                _ = try await phone.app.queueMutations([Self.milk()])
                await phone.app.bootstrap()
            case .getsNoAnswerWhileSigningOut:
                await phone.server.answerNextDirect(with: nil) { [weak phone] in try await phone?.signOut() }
                await #expect(throws: TokenRefreshError.missingSession) {
                    try await phone.app.executeRecipeCreateRequest(ModerationRequests.blocks(), making: [Self.milk(), Self.photo])
                }
                #expect(phone.savedPhotos.count == 1)
                #expect(await phone.server.sent.isEmpty)
                try await phone.signIn(as: "chef_ari")
            }
            #expect(await phone.server.sent.first == "chef_ari: cm_milk")
            #expect(await phone.server.sentDirectly == ["chef_ari"])
        }
    }

    @Test("an edit the server didn't take leaves its editor open when its maker signed in again in another window", arguments: [422, 503], [true, false])
    func editorStaysOpenUntilTheServerTakesTheEdit(status: Int, isShownMeanwhile: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let other = phone.openWindow()
        await other.bootstrap()
        try await Self.endAccount(phone, in: other, isDeleted: false)
        await phone.server.answer(for: "chef_ari")
        try await phone.enterPassword(of: "chef_ari")
        // Showing the new sign-in would take the editor away, with what was typed.
        let shown = try #require(phone.content.authSessionState.session)
        await phone.server.answerNextDirect(with: nil) {
            if isShownMeanwhile { await other.bootstrap() }
            throw APITransportError(kind: .apiError, requestID: nil, statusCode: status, apiError: nil, retryDecision: .doNotRetry)
        }
        let error = await #expect(throws: APITransportError.self) { try await DirectSend.saveRecipe.send(from: phone.app) }
        #expect(error?.statusCode == status)
        #expect(phone.content.authSessionState.session == shown)

        await phone.server.answerNextDirect(with: Self.taken) {}
        try await DirectSend.saveRecipe.send(from: phone.app)
        #expect(phone.content.authSessionState.session != shown)
        #expect(await phone.server.sentDirectly == ["chef_ari", "chef_ari"])
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_ari")
        #expect(await phone.server.sent.isEmpty)
    }

    /// Who signs in in another window after Ari was signed out everywhere, before any window shows it. A sign-in through
    /// the browser has no account name until a sync, in this window or the other.
    enum NextSignIn: CaseIterable, Sendable {
        case ari, ariInTheBrowser, ariInTheBrowserNamedHere, ariAfterDeletingHisAccount, bo, boInTheBrowser

        var isAriBack: Bool { [.ari, .ariInTheBrowser, .ariInTheBrowserNamedHere].contains(self) }

        @MainActor
        func enter(_ phone: Phone) async throws {
            switch self {
            case .ari, .ariInTheBrowser, .ariInTheBrowserNamedHere: await phone.server.answer(for: "chef_ari")
            case .ariAfterDeletingHisAccount: await phone.server.answer(for: "chef_ari2")
            case .bo, .boInTheBrowser: await phone.server.answer(for: "chef_bo")
            }
            switch self {
            case .ari, .ariAfterDeletingHisAccount: try await phone.enterPassword(of: "chef_ari")
            case .bo: try await phone.enterPassword(of: "chef_bo")
            case .ariInTheBrowser, .ariInTheBrowserNamedHere, .boInTheBrowser: try await phone.enterInBrowser()
            }
        }
    }

    @Test("drafts and cooking from before a window shows a new sign-in are kept only if it is the same person's", arguments: NextSignIn.allCases)
    func workBeforeTheNewSignInIsShown(next: NextSignIn) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let other = phone.openWindow()
        await other.bootstrap()
        try await Self.endAccount(phone, in: other, isDeleted: next == .ariAfterDeletingHisAccount)
        try await next.enter(phone)

        let draft = { CaptureDraft(id: $0, source: .text, rawText: "text of \($0)", imageAssetIdentifier: nil, createdAt: "2026-05-28T23:00:00Z") }
        phone.app.recordCaptureDraft(draft("typo"))
        phone.app.discardCaptureDraft(id: "typo")
        phone.app.recordCookProgress(CookModeProgress(recipeID: "soup", stepIDs: ["step_1", "step_2"], startedAt: "2026-05-28T23:00:00Z"))
        let log = { SpoonCookLogDraftState(recipeID: "soup", note: $0, nextTime: nil, stagedPhoto: nil, useAsRecipeCover: false, updatedAt: "2026-05-28T23:00:00Z") }
        phone.app.recordSpoonCookLogDraft(log("more"), forRecipeID: "soup")
        phone.app.recordSpoonCookLogDraft(log("more salt"), forRecipeID: "soup")
        phone.app.recordCaptureDraft(draft("later"))
        if next != .ariInTheBrowserNamedHere { await other.bootstrap() }
        await phone.app.bootstrap()
        if next.isAriBack {
            try await Waiting.wait(for: "what Ari made to be saved") { phone.content.captureDraft?.id == "later" }
        } else {
            #expect(phone.content.trustedAccountID == (next == .ariAfterDeletingHisAccount ? "chef_ari2" : "chef_bo"))
            #expect(phone.content.captureDraft == nil)
            try await phone.signOut()
        }
        await other.waitForSync()

        try phone.launch()
        if next.isAriBack {
            await phone.app.bootstrap()
        } else {
            try await phone.signIn(as: "chef_ari", newAccount: next == .ariAfterDeletingHisAccount ? "chef_ari2" : nil)
        }
        phone.app.discardCaptureDraft(id: "typo")
        #expect(phone.content.captureDraft?.id == (next.isAriBack ? "later" : nil))
        #expect(Set(phone.content.cookProgressByRecipeID.keys) == (next.isAriBack ? ["soup"] : []))
        #expect(phone.content.spoonCookLogDraftsByRecipeID.mapValues(\.note) == (next.isAriBack ? ["soup": "more salt"] : [:]))
        #expect(try String(contentsOf: phone.appStateFile, encoding: .utf8).contains("text of later") == next.isAriBack)
    }

    @Test("a shopping change from before a window shows a new sign-in is kept only if it is the same person's", arguments: NextSignIn.allCases)
    func shoppingBeforeTheNewSignInIsShown(next: NextSignIn) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let other = phone.openWindow()
        await other.bootstrap()
        try await Self.endAccount(phone, in: other, isDeleted: next == .ariAfterDeletingHisAccount)
        try await next.enter(phone)
        let sentBefore = await phone.server.sentDirectly
        let soap = try Self.shoppingAdd("soap")
        if next == .ariAfterDeletingHisAccount {
            await #expect(throws: TokenRefreshError.missingSession) { try await phone.app.performShoppingMutation(soap) }
        } else {
            // Until a sync names Bo, he could be Ari signing in another way.
            if next == .ari { await phone.server.answerNextDirect(with: nil) {} }
            #expect(try await phone.app.performShoppingMutation(soap) == .queuedForSync)
        }
        #expect(await phone.server.sentDirectly == sentBefore + (next == .ari ? ["chef_ari"] : []))
        await phone.app.bootstrap()
        #expect(await phone.server.sent == (next.isAriBack ? ["chef_ari: cm_soap"] : []))
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(phone.content.trustedAccountID == (next.isAriBack ? "chef_ari" : next == .ariAfterDeletingHisAccount ? "chef_ari2" : "chef_bo"))
        #expect(try !String(contentsOf: phone.syncFile, encoding: .utf8).contains("cm_soap"))
    }

    @Test("changes from before a window shows a new browser sign-in are saved in order without a connection, and sent or deleted once a sync tells whose it is", arguments: [true, false])
    func changesWaitUntilTheBrowserSignInIsNamed(isAri: Bool) async throws {
        let phone = try Phone(hasPhotoFolder: true)
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let other = phone.openWindow()
        await other.bootstrap()
        try await Self.endAccount(phone, in: other, isDeleted: false)
        await phone.server.fail(with: URLError(.badServerResponse))
        try await phone.enterInBrowser()

        phone.app.recordCaptureDraft(CaptureDraft(id: "later", source: .text, rawText: "Soup", imageAssetIdentifier: nil, createdAt: "2026-05-28T23:00:00Z"))
        _ = try await phone.app.queueMutations(isAri ? [Self.milk()] : [Self.milk(), Self.photo])
        let clear = try Self.shopping(.clearAll(clientMutationID: "cm_clear", confirmation: .confirmed))
        let soap = try Self.shoppingAdd("soap")
        let clearing = Task { try await phone.app.performShoppingMutation(clear) }
        // The sync that follows the first can show the new sign-in while this one is being saved. It is kept all the same.
        let adding = Task { try await phone.app.performShoppingMutation(soap) }
        #expect(try await clearing.value == .queuedForSync)
        _ = await adding.result
        try await Waiting.wait(for: "the soap to be saved") { try String(contentsOf: phone.syncFile, encoding: .utf8).contains("cm_soap") }
        await phone.app.waitForSync()
        #expect(await phone.server.sent.isEmpty)
        #expect(await phone.server.sentDirectly.isEmpty)
        #expect(phone.savedPhotos.count == (isAri ? 0 : 1))

        try phone.launch()
        await phone.reconnect(as: isAri ? "chef_ari" : "chef_bo")
        #expect(await phone.server.sent == (isAri ? ["chef_ari: cm_milk", "chef_ari: cm_clear", "chef_ari: cm_soap"] : []))
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(phone.savedPhotos.isEmpty)
        #expect(phone.content.captureDraft?.id == (isAri ? "later" : nil))
        #expect(try String(contentsOf: phone.appStateFile, encoding: .utf8).contains("Soup") == isAri)
        let saved = try String(contentsOf: phone.syncFile, encoding: .utf8)
        #expect(!["cm_photo", "cm_milk", "cm_clear", "cm_soap"].contains { saved.contains($0) })
    }

    @Test("a shopping change made while a slow request keeps the new sign-in off the screen is kept")
    func shoppingWhileASlowRequestIsOut() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        try await Self.comeBack(phone, isDeleted: false, isShown: false)
        await phone.server.answerNextDirect(with: Self.taken) { @MainActor [weak phone] in
            guard let phone else { return }
            await phone.server.answerNextDirect(with: nil) {}
            #expect(try await phone.app.performShoppingMutation(Self.shoppingAdd("soap")) == .queuedForSync)
            _ = try await phone.app.queueMutations([Self.milk()])
        }
        try await DirectSend.saveRecipe.send(from: phone.app)
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_ari")
        #expect(await Set(phone.server.sent) == ["chef_ari: cm_soap", "chef_ari: cm_milk"])
        #expect(await phone.server.sentDirectly == ["chef_ari", "chef_ari"])
    }

    @Test("a shopping change from before its maker was signed out everywhere isn't sent once they are back in another window")
    func waitingShoppingChangeGoesWithTheSignIn() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let (first, second) = (try Self.shoppingAdd("milk"), try Self.shoppingAdd("soap"))
        let waiting = SecondChange()
        await phone.server.answerNextDirect(with: nil) { @MainActor [weak phone] in
            guard let phone else { return }
            waiting.task = Task { try await phone.app.performShoppingMutation(second) }
            try await Waiting.wait(for: "the second change to be in line") { phone.content.shoppingList?.items.contains { $0.name == "soap" } == true }
            try await Self.comeBack(phone, isDeleted: false, isShown: true)
        }
        await #expect(throws: CancellationError.self) { try await phone.app.performShoppingMutation(first) }
        await #expect(throws: CancellationError.self) { try await waiting.task?.value }
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_ari")
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(await phone.server.sent.isEmpty)
        #expect(await phone.server.sentDirectly == ["chef_ari"])
    }

    @Test("an edit isn't kept when its maker's account ended in another window and they haven't signed in again", arguments: AccountEnd.allCases)
    func editAfterTheAccountEndedElsewhere(end: AccountEnd) async throws {
        let phone = try Phone(hasPhotoFolder: true)
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: !end.isNamed)
        let other = phone.openWindow()
        await other.bootstrap()
        try await Self.endAccount(phone, in: other, isDeleted: end.isDeleted)
        let sentBefore = await phone.server.sentDirectly.count
        await #expect(throws: TokenRefreshError.missingSession) {
            try await phone.app.executeRecipeCreateRequest(ModerationRequests.blocks(), making: [Self.milk(), Self.photo])
        }
        #expect(phone.savedPhotos.isEmpty)
        #expect(await phone.server.sentDirectly.count == sentBefore)
        await phone.app.bootstrap()
        try await Self.expectOnlyLaterChangesAreKept(phone, isDeleted: end.isDeleted)
    }

    @Test("an edit made where a deleted account is still shown isn't kept for the new account made by signing in the same way", arguments: [true, false])
    func editOfADeletedAccountIsNotForTheNextOne(isNamed: Bool) async throws {
        let phone = try Phone(hasPhotoFolder: true)
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: !isNamed)
        try await Self.comeBack(phone, isDeleted: true, isShown: false)
        await phone.server.answerNextDirect(with: nil) {}
        await #expect(throws: TokenRefreshError.missingSession) {
            try await phone.app.executeRecipeCreateRequest(ModerationRequests.blocks(), making: [Self.milk(), Self.photo])
        }
        #expect(phone.savedPhotos.isEmpty)
        await phone.app.bootstrap()
        try await Self.expectOnlyLaterChangesAreKept(phone, isDeleted: true)
    }

    @Test("what someone makes offline after being signed out everywhere in another window is kept only if they signed in again there", arguments: [true, false], [true, false])
    func offlineWorkAfterTheSignInEndedElsewhere(isNamed: Bool, isBack: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: !isNamed)
        let other = phone.openWindow()
        await other.bootstrap()
        try await Self.endAccount(phone, in: other, isDeleted: false)
        await phone.server.fail(with: URLError(.badServerResponse))
        if isBack {
            try await phone.enterPassword(of: "chef_ari")
            await other.bootstrap()
        }

        let startedAt = "2026-05-28T23:00:00Z"
        phone.app.recordCaptureDraft(CaptureDraft(id: "later", source: .text, rawText: "Soup", imageAssetIdentifier: nil, createdAt: startedAt))
        phone.app.recordCookProgress(CookModeProgress(recipeID: "soup", stepIDs: ["step_1", "step_2"], startedAt: startedAt))
        let soap = try Self.shoppingAdd("soap")
        if isBack {
            await phone.server.answerNextDirect(with: nil) {}
            #expect(try await phone.app.performShoppingMutation(soap) == .queuedForSync)
            _ = try await phone.app.queueMutations([Self.milk()])
        } else {
            await #expect(throws: (any Error).self) { try await phone.app.performShoppingMutation(soap) }
            await #expect(throws: TokenRefreshError.missingSession) { try await phone.app.queueMutations([Self.milk()]) }
            // Nobody is signed in who could be Ari, so his draft goes as soon as the app has looked.
            try await Waiting.wait(for: "the draft to be deleted") { try !String(contentsOf: phone.appStateFile, encoding: .utf8).contains("Soup") }
        }
        #expect(await phone.server.sent.isEmpty)

        // The app quits once its windows are at rest, so that only the next launch can send anything.
        await phone.app.waitForSync()
        await other.waitForSync()
        try phone.launch()
        if isBack {
            await phone.reconnect(as: "chef_ari")
        } else {
            try await phone.signIn(as: "chef_ari")
        }
        #expect(await phone.server.sent == (isBack ? ["chef_ari: cm_soap", "chef_ari: cm_milk"] : []))
        #expect(phone.content.captureDraft?.id == (isBack ? "later" : nil))
        #expect(Set(phone.content.cookProgressByRecipeID.keys) == (isBack ? ["soup"] : []))
    }

    @Test("a photo is kept only with the change that sends it", arguments: [true, false])
    func photoOfAChangeThatCannotBeSaved(isDeleted: Bool) async throws {
        let phone = try Phone(hasPhotoFolder: true)
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.answerNextDirect(with: nil) { @MainActor [weak phone] in
            // The store turns a deleted account's changes away.
            if isDeleted { _ = try await phone?.syncStore.forgetAccount("chef_ari", environment: .production) }
            await phone?.server.fail(with: URLError(.badServerResponse))
            throw LeavingError.signedOut.error
        }
        await #expect(throws: TokenRefreshError.missingSession) {
            try await phone.app.executeRecipeCreateRequest(ModerationRequests.blocks(), making: [Self.photo])
        }
        #expect(phone.savedPhotos.isEmpty == isDeleted)
        #expect(try String(contentsOf: phone.syncFile, encoding: .utf8).contains("cm_photo") == !isDeleted)
        await phone.app.bootstrap()
    }

    private static func shoppingAdd(_ name: String) throws -> ShoppingSurfaceMutationPlan {
        try shopping(.addItem(name: name, quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: "cm_\(name)"))
    }

    private static func shopping(_ action: ShoppingSurfaceAction) throws -> ShoppingSurfaceMutationPlan {
        try ShoppingSurfaceViewModel(shoppingList: ShoppingListState.decodeFromBundle(), queuedMutations: [], conflicts: [], connectivity: .online, now: { madeAt })
            .plan(action)
    }

    private static func shoppingAddFromRecipe(_ name: String) throws -> ShoppingSurfaceMutationPlan {
        let ingredient = RecipeIngredient(id: "ingredient_\(name)", name: name, quantity: 1, unit: nil)
        return try ShoppingSurfaceViewModel(shoppingList: ShoppingListState.decodeFromBundle(), queuedMutations: [], conflicts: [], connectivity: .online, now: { madeAt })
            .plan(.addRecipeIngredients(recipeID: "recipe_\(name)", scaleFactor: 1, recipeIngredients: [ingredient], clientMutationID: "cm_\(name)"))
    }

    @Test("a shopping change waiting behind another isn't sent as whoever signs in from another window")
    func waitingShoppingChangeIsNotSentAsTheNextPerson() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let (first, second) = (try Self.shoppingAdd("milk"), try Self.shoppingAdd("soap"))
        let waiting = SecondChange()
        await phone.server.answerNextDirect(with: Data("{}".utf8)) { @MainActor [weak phone] in
            waiting.task = Task { try await phone?.app.performShoppingMutation(second) ?? .synced }
            try await Waiting.wait(for: "the second change to be in line") { phone?.content.shoppingList?.items.contains { $0.name == "soap" } == true }
            try await phone?.signInInAnotherWindow(as: "chef_bo")
            await phone?.app.bootstrap()
        }
        await #expect(throws: CancellationError.self) { try await phone.app.performShoppingMutation(first) }
        await #expect(throws: CancellationError.self) { try await waiting.task?.value }
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_bo")
        #expect(await phone.server.sentDirectly == ["chef_ari"])
        #expect(phone.content.shoppingList?.items.contains { ["milk", "soap"].contains($0.name) } != true)
        #expect(phone.app.shoppingMutationFeedback == nil)

        // Both are kept for Ari.
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari")
        try await Self.expectMilkAndSoapMadeOnce(phone)
    }

    /// Ari adds milk, then soap, which waits behind it. `leaving` happens while the server has the milk, before its answer.
    /// Both changes end partway through it, so this waits for the rest of it too.
    /// When Ari is back by the end of it, the soap may have gone out by then.
    private static func leave(_ phone: Phone, isBackAfterwards: Bool = false, by leaving: @escaping @MainActor (Phone) async throws -> Void) async throws {
        let (first, second) = (try shoppingAdd("milk"), try shoppingAdd("soap"))
        let waiting = SecondChange()
        await phone.server.answerNextDirect(with: Data("{}".utf8)) { @MainActor [weak phone] in
            guard let phone else { return }
            waiting.task = Task { try await phone.app.performShoppingMutation(second) }
            try await Waiting.wait(for: "the second change to be in line") { phone.content.shoppingList?.items.contains { $0.name == "soap" } == true }
            waiting.leaving = Task { try await leaving(phone) }
            try await waiting.leaving?.value
        }
        await #expect(throws: CancellationError.self) { try await phone.app.performShoppingMutation(first) }
        await #expect(throws: CancellationError.self) { try await waiting.task?.value }
        try await waiting.leaving?.value
        let made = await phone.server.made
        #expect(made == ["chef_ari: cm_milk"] || (isBackAfterwards && made == ["chef_ari: cm_milk", "chef_ari: cm_soap"]))
    }

    /// Nobody on screen is told of Ari's changes, and none has been sent again.
    private static func expectNothingOfAris(on phone: Phone) async {
        #expect(await phone.server.sent.isEmpty)
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(phone.content.shoppingList?.items.contains { ["milk", "soap"].contains($0.name) } != true)
        #expect(phone.app.shoppingMutationFeedback == nil)
    }

    /// The milk is asked for again, since its answer never came, with the very same request, so it is made only once.
    private static func expectMilkAndSoapMadeOnce(_ phone: Phone) async throws {
        try await Waiting.wait(for: "the changes kept for Ari to go out") { await phone.server.sent.count >= 2 }
        #expect(await phone.server.sent == ["chef_ari: cm_milk", "chef_ari: cm_soap"])
        #expect(await phone.server.made == ["chef_ari: cm_milk", "chef_ari: cm_soap"])
        #expect(await phone.server.clashes.isEmpty)
    }

    /// Whether the phone has room to save anything.
    private static func setRoom(_ hasRoom: Bool, in directory: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: hasRoom ? 0o755 : 0o555], ofItemAtPath: directory.path)
    }

    @Test("a shopping change that couldn't be saved is saved by Retry, or with the next change, and both go out in order", arguments: [false, true])
    func failedSaveIsMadeGood(retries: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.fail(with: URLError(.badServerResponse))
        try Self.setRoom(false, in: phone.directory)
        defer { try? Self.setRoom(true, in: phone.directory) }
        await #expect(throws: ShoppingMutationCoordinatorError.unsaved) { try await phone.app.performShoppingMutation(Self.shoppingAdd("milk")) }
        await #expect(throws: (any Error).self) { try await phone.app.retryShoppingMutationRecovery() }
        #expect(phone.app.shoppingMutationFeedback?.retryIntent == .persistAlreadyAppliedBatch(["cm_milk"]))
        // The sync that finds the milk would write it too.
        await phone.app.waitForSync()

        try Self.setRoom(true, in: phone.directory)
        if retries {
            #expect(try await phone.app.retryShoppingMutationRecovery() == .queuedForSync)
            #expect(phone.app.shoppingMutationFeedback == nil)
        }
        #expect(try await phone.app.performShoppingMutation(Self.shoppingAdd("soap")) == .queuedForSync)
        #expect(phone.app.shoppingMutationFeedback == nil)
        await phone.app.waitForSync()
        #expect(try await FileBackedNativeSyncStore(fileURL: phone.syncFile).loadQueue().mutations.map(\.clientMutationID) == ["cm_milk", "cm_soap"])
        await phone.reconnect(as: "chef_ari")
        try await Self.expectMilkAndSoapMadeOnce(phone)
    }

    /// Ari, offline on a full phone, adds milk, ticks it and clears the list. None of it can be saved.
    private static func changeListWithoutRoom(on phone: Phone) async throws {
        try await phone.signIn(as: "chef_ari")
        await phone.server.fail(with: URLError(.badServerResponse))
        try setRoom(false, in: phone.directory)
        let actions: [ShoppingSurfaceAction] = [
            .addItem(name: "milk", quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: "cm_milk"),
            .setItemChecked(itemID: "item_local_cm_milk", checked: true, clientMutationID: "cm_tick"),
            .clearAll(clientMutationID: "cm_clear", confirmation: .confirmed)
        ]
        for action in actions {
            let list = try phone.content.shoppingList ?? .decodeFromBundle()
            let plan = try ShoppingSurfaceViewModel(shoppingList: list, queuedMutations: [], conflicts: [], connectivity: .online, now: { madeAt }).plan(action)
            await #expect(throws: ShoppingMutationCoordinatorError.unsaved) { try await phone.app.performShoppingMutation(plan) }
        }
        #expect(phone.app.shoppingMutationFeedback?.retryIntent == .persistAlreadyAppliedBatch(["cm_milk", "cm_tick", "cm_clear"]))
        await phone.app.waitForSync()
        #expect(phone.app.shoppingMutationFeedback != nil)
        #expect(await phone.server.sent.isEmpty)
    }

    private static func expectMilkTickedAndCleared(_ phone: Phone) async {
        let inOrder = ["chef_ari: cm_milk", "chef_ari: cm_tick", "chef_ari: cm_clear"]
        #expect(await phone.server.sent == inOrder)
        #expect(await phone.server.made == inOrder)
        #expect(await phone.server.clashes.isEmpty)
        #expect(phone.app.shoppingMutationFeedback == nil)
    }

    @Test("on a phone that stays full, shopping changes still reach the server, in order and once each")
    func changesLeaveAFullPhone() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        defer { try? Self.setRoom(true, in: phone.directory) }
        try await Self.changeListWithoutRoom(on: phone)

        await phone.server.answer(for: "chef_ari")
        await phone.server.answerChanges(with: .success(
            serverRevision: nil,
            idRemaps: [NativeSyncIDRemap(localID: "item_local_cm_milk", serverID: "item_milk")]
        ))
        // It still can't be saved, but the sync it asks for sends everything.
        await #expect(throws: ShoppingChangesNotWritten.self) { try await phone.app.retryShoppingMutationRecovery() }
        await phone.app.waitForSync()
        await Self.expectMilkTickedAndCleared(phone)
        #expect(try await phone.app.retryShoppingMutationRecovery() == .synced)

        // Nothing goes out again once there is room.
        try Self.setRoom(true, in: phone.directory)
        await phone.reconnect(as: "chef_ari")
        await Self.expectMilkTickedAndCleared(phone)
    }

    @Test("once a full phone has room, the next sync saves its shopping changes, even with no connection")
    func syncSavesOnceThereIsRoom() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        defer { try? Self.setRoom(true, in: phone.directory) }
        try await Self.changeListWithoutRoom(on: phone)

        try Self.setRoom(true, in: phone.directory)
        await phone.app.requestSync().value
        #expect(phone.app.shoppingMutationFeedback == nil)
        #expect(try await FileBackedNativeSyncStore(fileURL: phone.syncFile).loadQueue().mutations.map(\.clientMutationID) == ["cm_milk", "cm_tick", "cm_clear"])
        await phone.reconnect(as: "chef_ari")
        await Self.expectMilkTickedAndCleared(phone)
    }

    /// Adds milk to the list on screen, with whatever is queued before it.
    private static func addMilk(on phone: Phone) async throws -> ShoppingSurfaceMutationOutcome {
        let list = try phone.content.shoppingList ?? .decodeFromBundle()
        let plan = try ShoppingSurfaceViewModel(
            shoppingList: list, queuedMutations: phone.content.queuedMutations, conflicts: [], connectivity: .online, now: { madeAt }
        ).plan(.addItem(name: "milk", quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: "cm_milk"))
        return try await phone.app.performShoppingMutation(plan)
    }

    /// The list was cleared and then milk was added, once each, and a relaunch leaves it so.
    private static func expectMilkOutlivesTheClear(_ phone: Phone) async throws {
        try await Waiting.wait(for: "the milk to be sent") { await phone.server.sent.count >= 2 }
        await phone.app.waitForSync()
        try phone.launch()
        await phone.app.bootstrap()
        await phone.app.waitForSync()
        #expect(await phone.server.sent == ["chef_ari: cm_clear", "chef_ari: cm_milk"])
        #expect(await phone.server.sentDirectly.isEmpty)
        #expect(phone.content.shoppingList?.items.contains { $0.name == "milk" && $0.deletedAt == nil } == true)
    }

    @Test("a saved clear waits while the phone is full, and an item added after it isn't sent first or cleared by it")
    func savedClearWaitsForRoom() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.fail(with: URLError(.badServerResponse))
        _ = try await phone.app.queueMutations([.shoppingClearAll(clientMutationID: "cm_clear", createdAt: Self.madeAt)])
        await phone.app.waitForSync()
        try Self.setRoom(false, in: phone.directory)
        defer { try? Self.setRoom(true, in: phone.directory) }

        await phone.server.answer(for: "chef_ari")
        await phone.app.requestSync().value
        #expect(await phone.server.sent.isEmpty)
        #expect(phone.content.offlineIndicatorState.display == .blocker(.storageFull))
        await #expect(throws: ShoppingMutationCoordinatorError.unsaved) { try await Self.addMilk(on: phone) }
        await phone.app.requestSync().value
        #expect(await phone.server.sent.isEmpty)
        #expect(await phone.server.sentDirectly.isEmpty)

        try Self.setRoom(true, in: phone.directory)
        await phone.app.requestSync().value
        try await Self.expectMilkOutlivesTheClear(phone)
    }

    @Test("when the phone fills up just after a clear was sent, nothing follows it until the clear is off the phone")
    func nothingFollowsAClearStillInTheFile() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.fail(with: URLError(.badServerResponse))
        _ = try await phone.app.queueMutations([.shoppingClearAll(clientMutationID: "cm_clear", createdAt: Self.madeAt)])
        await phone.app.waitForSync()
        let directory = phone.directory
        defer { try? Self.setRoom(true, in: directory) }
        await phone.server.afterNextChange { try await Self.setRoom(false, in: directory) }

        await phone.server.answer(for: "chef_ari")
        await phone.app.requestSync().value
        #expect(await phone.server.sent == ["chef_ari: cm_clear"])
        await #expect(throws: ShoppingMutationCoordinatorError.unsaved) { try await Self.addMilk(on: phone) }
        await phone.app.requestSync().value
        #expect(await phone.server.sent == ["chef_ari: cm_clear"])
        #expect(await phone.server.sentDirectly.isEmpty)
        #expect(phone.content.offlineIndicatorState.display == .blocker(.storageFull))

        try Self.setRoom(true, in: directory)
        await phone.app.requestSync().value
        try await Self.expectMilkOutlivesTheClear(phone)
    }

    @Test("what Siri adds while a clear waits for its answer enters the queue behind the clear, before that answer")
    func siriAddsBehindAClearUnderWay() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        // Siri runs in the app's process and shares its store.
        let store = try FileBackedNativeSyncStore(fileURL: phone.syncFile)
        try phone.launch(syncStore: store)
        try await phone.signIn(as: "chef_ari")
        let clear = try Self.shopping(.clearAll(clientMutationID: "cm_clear", confirmation: .confirmed))
        let siri = SecondChange()
        await phone.server.answerNextDirect(with: nil) { @MainActor in
            siri.leaving = Task {
                await NativeLiveAppStore.saveShoppingChangesUnderWay(before: Self.milk(), in: store)
                try await store.appendMutations([Self.milk()], accountID: "chef_ari", environment: .production)
            }
            try await siri.leaving?.value
        }
        #expect(try await phone.app.performShoppingMutation(clear) == .queuedForSync)
        #expect(phone.app.shoppingMutationFeedback == nil)
        try await siri.leaving?.value
        await phone.app.waitForSync()
        await phone.app.requestSync().value

        // This server keeps no list. Taken in this order, the clear can't remove the milk.
        #expect(await phone.server.sent == ["chef_ari: cm_clear", "chef_ari: cm_milk"])
        #expect(await phone.server.clashes.isEmpty)
        try phone.launch()
        await phone.app.bootstrap()
        await phone.app.waitForSync()
        #expect(await phone.server.sent.count == 2)
    }

    /// Puts the ingredients of a planned day on the shopping list, as the meal plan's button does.
    private static func shopForTheDay(on phone: Phone) async throws -> NativeQueuedMutationBatchResult {
        let day = MealPlanDay(number: 20_606)
        return try await phone.app.queueMutations(
            [.planShop(for: MealPlanDays(from: day, to: day), clientMutationID: "cm_shop", createdAt: madeAt)], drainImmediately: true
        )
    }

    @MainActor
    private final class ShoppingForTheDay {
        var task: Task<NativeQueuedMutationBatchResult, any Error>?
    }

    @Test("ingredients added from the meal plan while a clear waits for its answer enter the queue behind the clear")
    func mealPlanShopsBehindAClearUnderWay() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let clear = try Self.shopping(.clearAll(clientMutationID: "cm_clear", confirmation: .confirmed))
        await phone.server.fail(with: URLError(.badServerResponse))
        let shopping = ShoppingForTheDay()
        await phone.server.answerNextDirect(with: nil) { @MainActor in
            shopping.task = Task { try await Self.shopForTheDay(on: phone) }
            // Only then does the clear's request time out.
            try await Waiting.wait(for: "the ingredients to be queued") { phone.content.queuedMutations.contains { $0.clientMutationID == "cm_shop" } }
        }
        #expect(try await phone.app.performShoppingMutation(clear) == .queuedForSync)
        #expect(try await shopping.task?.value.remainingSubmittedClientMutationIDs == ["cm_shop"])
        #expect(phone.app.shoppingMutationFeedback == nil)

        await phone.reconnect(as: "chef_ari")
        await phone.app.waitForSync()
        // This server keeps no list. Taken in this order, the clear can't remove the ingredients.
        #expect(await phone.server.sent == ["chef_ari: cm_clear", "chef_ari: cm_shop"])
        #expect(await phone.server.clashes.isEmpty)
    }

    @Test("ingredients added from the meal plan just before the server changes are kept, behind the clear, for the server they were made for")
    func mealPlanShoppingStaysWithItsServer() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let clear = try Self.shopping(.clearAll(clientMutationID: "cm_clear", confirmation: .confirmed))
        let shopping = ShoppingForTheDay()
        await phone.server.answerNextDirect(with: nil) { @MainActor in
            await phone.server.move(to: .preview)
            // The server changes while the clear is being saved ahead of the ingredients.
            shopping.task = Task { try await Self.shopForTheDay(on: phone) }
            await Task { await phone.app.switchEnvironment(.preview) }.value
        }
        await #expect(throws: CancellationError.self) { try await phone.app.performShoppingMutation(clear) }
        #expect(try await shopping.task?.value.remainingSubmittedClientMutationIDs == ["cm_shop"])
        await phone.app.bootstrap()
        #expect(await phone.server.sent.isEmpty)
        #expect(phone.content.queuedMutations.isEmpty)

        await phone.server.move(to: .production)
        await phone.app.switchEnvironment(.production)
        try await Waiting.wait(for: "the changes kept for Ari to go out") { await phone.server.sent.count >= 2 }
        #expect(await phone.server.sent == ["chef_ari: cm_clear", "chef_ari: cm_shop"])
        #expect(await phone.server.clashes.isEmpty)
    }

    /// Keeps `store` busy until the semaphore it returns is signalled, so whatever is asked of it meanwhile waits in line.
    private static func hold(_ store: FileBackedNativeSyncStore) async -> DispatchSemaphore {
        let release = DispatchSemaphore(value: 0)
        await withCheckedContinuation { held in
            Task { await keepBusy(store, until: release, saying: held) }
        }
        return release
    }

    @Test("ingredients added from the meal plan just before somebody else signs in are kept for their maker, behind the clear")
    func mealPlanShoppingStaysWithItsMaker() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        let store = try FileBackedNativeSyncStore(fileURL: phone.syncFile)
        try phone.launch(syncStore: store)
        try await phone.signIn(as: "chef_ari")
        let clear = try Self.shopping(.clearAll(clientMutationID: "cm_clear", confirmation: .confirmed))
        // The clear asks the store whether it can go out, and gets no answer until this window has heard of Bo. So Bo
        // comes on screen while the clear still has to be saved ahead of the ingredients.
        let release = await Self.hold(store)
        let clearing = Task { try await phone.app.performShoppingMutation(clear) }
        try await phone.signInInAnotherWindow(as: "chef_bo")
        let shopping = Task { try await Self.shopForTheDay(on: phone) }
        let bosFirstSync = Task { await phone.app.bootstrap() }
        await #expect(throws: CancellationError.self) { try await clearing.value }
        release.signal()
        #expect(try await shopping.value.remainingSubmittedClientMutationIDs == ["cm_shop"])
        await bosFirstSync.value
        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_bo")
        await Self.expectNothingOfAris(on: phone)
        #expect(await phone.server.sentDirectly.isEmpty)

        try await phone.signInInAnotherWindow(as: "chef_ari")
        await phone.app.bootstrap()
        try await Waiting.wait(for: "the changes kept for Ari to go out") { await phone.server.sent.count >= 2 }
        #expect(await phone.server.sent == ["chef_ari: cm_clear", "chef_ari: cm_shop"])
        #expect(await phone.server.clashes.isEmpty)
        await phone.app.bootstrap()
        #expect(await phone.server.sent.count == 2)
        #expect(phone.content.queuedMutations.isEmpty)
    }

    @Test("ticks made after a recipe add got no answer outlive the app closing, and go out behind it")
    func ticksFollowALostRecipeAdd() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.answerNextDirect(with: nil) { throw try #require(MilkEnds.calledOff.error) }
        #expect(try await phone.app.performShoppingMutation(Self.shoppingAddFromRecipe("milk")) == .recovering)
        let sentDirectly = await phone.server.sentDirectly
        await phone.server.fail(with: URLError(.badServerResponse))

        // The second is made while the first is being saved.
        let ticks = try [("item_local_cm_milk-ingredient-1", "cm_tick"), ("item_lemons", "cm_lemons")].map { item, id in
            let plan = try ShoppingSurfaceViewModel(
                shoppingList: phone.content.shoppingList, queuedMutations: [], conflicts: [], connectivity: .online, now: { Self.madeAt }
            ).plan(.setItemChecked(itemID: item, checked: true, clientMutationID: id))
            return Task { try await phone.app.performShoppingMutation(plan) }
        }
        // Nobody taps Retry before the app closes.
        try await Waiting.wait(for: "the ticks to be saved") {
            try await FileBackedNativeSyncStore(fileURL: phone.syncFile).loadQueue().mutations.map(\.clientMutationID) == ["cm_milk", "cm_tick", "cm_lemons"]
        }
        for tick in ticks { #expect(try await tick.value == .queuedForSync) }
        #expect(phone.app.shoppingMutationFeedback == nil)
        await phone.app.waitForSync()
        #expect(await phone.server.sent.isEmpty)

        await phone.server.answer(for: "chef_ari")
        await phone.server.answerChanges(with: .success(
            serverRevision: nil,
            idRemaps: [NativeSyncIDRemap(localID: "item_local_cm_milk-ingredient-1", serverID: "item_milk")]
        ))
        try phone.launch()
        await phone.app.bootstrap()
        await phone.app.waitForSync()
        #expect(await phone.server.sent == ["chef_ari: cm_milk", "chef_ari: cm_tick", "chef_ari: cm_lemons"])
        #expect(await phone.server.sentDirectly == sentDirectly)
        #expect(await phone.server.clashes.isEmpty)
    }

    @Test("a change that isn't for the shopping list, or is in another queue, leaves a shopping change under way alone", arguments: [true, false])
    func otherChangesLeaveAShoppingChangeAlone(isForTheList: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        let store = try FileBackedNativeSyncStore(fileURL: phone.syncFile)
        try phone.launch(syncStore: store)
        try await phone.signIn(as: "chef_ari")
        let elsewhere = try FileBackedNativeSyncStore(fileURL: phone.directory.appendingPathComponent("elsewhere.json"))
        let change = isForTheList ? Self.milk() : .recipeDelete(recipeID: "recipe_soup", clientMutationID: "cm_soup", createdAt: Self.madeAt)
        await phone.server.answerNextDirect(with: Data("{}".utf8)) {
            await NativeLiveAppStore.saveShoppingChangesUnderWay(before: change, in: isForTheList ? elsewhere : store)
        }
        // The server has it, and only the list couldn't be read after it.
        #expect(try await phone.app.performShoppingMutation(Self.shoppingAdd("soap")) == .recovering)
        #expect(await phone.server.sent.isEmpty)
    }

    @Test("a change that couldn't be saved isn't queued, and can be saved again", arguments: ["chef_ari", "unbound:password-ari"])
    func failedAppendIsTakenBack(maker: String) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        let store = try FileBackedNativeSyncStore(fileURL: phone.syncFile)
        try await store.appendMutations([Self.milk("cm_bos")], accountID: "chef_bo", environment: .production)
        try Self.setRoom(false, in: phone.directory)
        defer { try? Self.setRoom(true, in: phone.directory) }
        await #expect(throws: (any Error).self) {
            try await store.appendMutations([Self.milk()], accountID: maker, environment: .production)
        }
        #expect(try await store.queuedMutations(accountID: maker, environment: .production).isEmpty)

        try Self.setRoom(true, in: phone.directory)
        try await store.appendMutations([Self.milk()], accountID: maker, environment: .production)
        let saved = try FileBackedNativeSyncStore(fileURL: phone.syncFile)
        #expect(try await saved.queuedMutations(accountID: maker, environment: .production).map(\.clientMutationID) == ["cm_milk"])
        #expect(try await saved.queuedMutations(accountID: "chef_bo", environment: .production).map(\.clientMutationID) == ["cm_bos"])
    }

    @Test("a shopping change still waiting at sign-out is kept for its maker and sent once they are back", arguments: [false, true])
    func signOutKeepsWaitingShoppingChanges(milkIsQueuedAlready: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        if milkIsQueuedAlready {
            await phone.server.fail(with: URLError(.badServerResponse))
            _ = try await phone.app.queueMutations([#require(try Self.shoppingAdd("milk").savedForLater)])
        }
        try await Self.leave(phone) { try await $0.signOut() }

        try await phone.signIn(as: "chef_bo")
        await Self.expectNothingOfAris(on: phone)
        try await phone.signOut()

        try await phone.signIn(as: "chef_ari")
        try await Self.expectMilkAndSoapMadeOnce(phone)
    }

    @Test("a shopping change still waiting when the server changes is kept for the server it was made for")
    func changeOfServerKeepsWaitingShoppingChanges() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        try await Self.leave(phone) { phone in
            await phone.server.move(to: .preview)
            await phone.app.switchEnvironment(.preview)
        }
        await phone.app.bootstrap()
        await Self.expectNothingOfAris(on: phone)

        await phone.server.move(to: .production)
        await phone.app.switchEnvironment(.production)
        try await Self.expectMilkAndSoapMadeOnce(phone)
    }

    @Test("a shopping change still waiting is there for the store that takes this one's place")
    func nextStoreFindsWaitingShoppingChanges() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        try await Self.leave(phone) { await $0.app.keepWaitingShoppingChanges() }
        try phone.launch()
        await phone.app.bootstrap()
        try await Self.expectMilkAndSoapMadeOnce(phone)
    }

    @Test("a shopping change still waiting when the session runs out is sent after its maker comes back through the browser")
    func browserSignInSendsWaitingShoppingChanges() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        try await Self.leave(phone, isBackAfterwards: true) { phone in
            await phone.server.fail(with: TokenRefreshError.sessionExpired)
            await phone.app.bootstrap()
            #expect(phone.content.authSessionState.session?.accountID == "chef_ari")
            try await phone.signIn(as: "chef_ari", inBrowser: true)
        }
        try await Self.expectMilkAndSoapMadeOnce(phone)
    }

    /// How the milk's request ends while its maker is leaving.
    enum MilkEnds: CaseIterable, Sendable {
        case made, timedOut, calledOff, sessionGone

        var error: (any Error)? {
            switch self {
            case .made, .timedOut: nil
            case .calledOff: APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
            case .sessionGone: TokenRefreshError.sessionExpired
            }
        }

        /// The milk waits for Retry when the list couldn't be read after it. The rest is saved to go out later.
        var outcome: ShoppingSurfaceMutationOutcome { [.made, .calledOff].contains(self) ? .recovering : .queuedForSync }
        /// In the order they were made. Only milk the server is known to have isn't asked for again.
        var sentLater: [String] { self == .made ? ["chef_ari: cm_soap"] : ["chef_ari: cm_milk", "chef_ari: cm_soap"] }
    }

    /// When another window ends the session, the screen can move on before a change ends, and then its caller is told nothing.
    private static func expectEnd(_ outcome: ShoppingSurfaceMutationOutcome, mayLoseScreen: Bool, of change: () async throws -> ShoppingSurfaceMutationOutcome?) async throws {
        do {
            #expect(try await change() == outcome)
        } catch is CancellationError where mayLoseScreen {}
    }

    /// Ari adds milk, then soap. `leaving` begins while the server has the milk, and both changes end before Ari has left.
    /// Milk whose request is called off comes from a recipe, as a plain add would be saved and sent at once.
    private static func addMilkAndSoap(_ phone: Phone, milk: MilkEnds, mayLoseScreen: Bool = false, whileLeaving leaving: @escaping @MainActor (Phone) async throws -> Void) async throws {
        let (first, second) = (try milk == .calledOff ? shoppingAddFromRecipe("milk") : shoppingAdd("milk"), try shoppingAdd("soap"))
        let waiting = SecondChange()
        await phone.server.answerNextDirect(with: milk == .made ? Data("{}".utf8) : nil) { @MainActor [weak phone] in
            guard let phone else { return }
            waiting.task = Task { try await phone.app.performShoppingMutation(second) }
            try await Waiting.wait(for: "the second change to be in line") { phone.content.shoppingList?.items.contains { $0.name == "soap" } == true }
            try await leaving(phone)
            if let error = milk.error { throw error }
        }
        // Whatever happens, signing out may go on after this.
        defer { phone.hasKeptAChange = true }
        try await expectEnd(milk.outcome, mayLoseScreen: mayLoseScreen) { try await phone.app.performShoppingMutation(first) }
        try await expectEnd(.queuedForSync, mayLoseScreen: mayLoseScreen) { try await waiting.task?.value }
        #expect(await phone.server.sent.isEmpty)
    }

    private static func expectSentOnce(_ phone: Phone, _ expected: [String]) async throws {
        try await Waiting.wait(for: "the changes kept for Ari to go out") { await phone.server.sent.count >= expected.count }
        #expect(await phone.server.sent == expected)
        #expect(await phone.server.made.sorted() == ["chef_ari: cm_milk", "chef_ari: cm_soap"])
        #expect(await phone.server.clashes.isEmpty)
    }

    @Test("shopping changes that end while their maker is signing out are kept for them", arguments: MilkEnds.allCases)
    func changesThatEndDuringSignOutAreKept(milk: MilkEnds) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        try await phone.turnOnNotifications()
        await phone.server.whileStoppingDevice { @MainActor [weak phone] in
            try await Waiting.wait(for: "both changes to end") { phone?.hasKeptAChange != false }
        }
        try await Self.addMilkAndSoap(phone, milk: milk) { phone in
            phone.startSigningOut()
            try await Waiting.wait(for: "signing out to tell the server about the device") { await phone.server.isStoppingDevice }
        }
        try await phone.signingOut?.value

        try await phone.signIn(as: "chef_bo")
        await Self.expectNothingOfAris(on: phone)
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari")
        try await Self.expectSentOnce(phone, milk.sentLater)
    }

    @Test("a shopping change made while the server ends the session is kept for its maker")
    func changeMadeWhileTheSessionEndsIsKept() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let plan = try Self.shoppingAdd("milk")
        await phone.server.whileRevoking { @MainActor [weak phone] in
            let outcome = try await phone?.app.performShoppingMutation(plan)
            #expect(outcome == .queuedForSync)
        }
        try await phone.signOut()
        await Self.expectNothingOfAris(on: phone)
        try await phone.signIn(as: "chef_ari")
        try await Waiting.wait(for: "the change kept for Ari to go out") { await !phone.server.sent.isEmpty }
        #expect(await phone.server.sent == ["chef_ari: cm_milk"])
        #expect(await phone.server.made == ["chef_ari: cm_milk"])
    }

    @Test("shopping changes that end once the session has run out are sent after a browser sign-in", arguments: [MilkEnds.made, .sessionGone])
    func changesThatEndAfterTheSessionRanOutAreKept(milk: MilkEnds) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        try await Self.addMilkAndSoap(phone, milk: milk) { phone in
            try await phone.expireToken()
            await phone.server.endTheSession()
            await phone.app.bootstrap()
            #expect(phone.content.isSessionExpired)
        }
        try await phone.signIn(as: "chef_ari", inBrowser: true)
        try await Self.expectSentOnce(phone, milk.sentLater)
    }

    @Test("shopping changes that end after another window signed their maker out are kept for them", arguments: [false, true])
    func changesThatEndAfterAnotherWindowSignedOutAreKept(someoneElseIsIn: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        try await Self.addMilkAndSoap(phone, milk: .made, mayLoseScreen: true) { phone in
            if someoneElseIsIn {
                try await phone.signInInAnotherWindow(as: "chef_bo")
            } else {
                try await phone.vault.clearSession()
            }
        }
        #expect(await phone.server.sentDirectly == ["chef_ari"])

        try await phone.signIn(as: "chef_bo")
        await Self.expectNothingOfAris(on: phone)
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari")
        try await Self.expectSentOnce(phone, MilkEnds.made.sentLater)
    }

    @Test("shopping changes still waiting go with an account that is deleted or signed out everywhere", arguments: [true, false])
    func endedAccountTakesItsWaitingShoppingChanges(isDeleted: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.syncFilesWhileForgetting = []
        try await Self.leave(phone) { phone in
            try await Self.endAccount(phone, isDeleted: isDeleted)
        }
        // The app may quit at any moment, so they mustn't be saved for a while either.
        #expect(!phone.syncFilesWhileForgetting.isEmpty)
        let savedInTheEnd = try String(contentsOf: phone.syncFile, encoding: .utf8)
        for file in phone.syncFilesWhileForgetting + [savedInTheEnd] {
            let saved = try #require(file)
            #expect(!saved.contains("cm_milk") && !saved.contains("cm_soap"))
        }
        try await Self.signInAgain(phone, isDeleted: isDeleted)
        #expect(await phone.server.sent.isEmpty)
    }

    @Test("shopping changes still waiting in one window go when their maker's account ends in another", arguments: [true, false])
    func accountEndedInAnotherWindowTakesWaitingShoppingChanges(isDeleted: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let other = phone.openWindow()
        await other.bootstrap()
        let (first, second) = (try Self.shoppingAdd("milk"), try Self.shoppingAdd("soap"))
        let waiting = SecondChange()
        await phone.server.answerNextDirect(with: nil) { @MainActor [weak phone] in
            guard let phone else { return }
            waiting.task = Task { try await phone.app.performShoppingMutation(second) }
            try await Waiting.wait(for: "the second change to be in line") { phone.content.shoppingList?.items.contains { $0.name == "soap" } == true }
            try await Self.endAccount(phone, in: other, isDeleted: isDeleted)
        }
        await #expect(throws: CancellationError.self) { try await phone.app.performShoppingMutation(first) }
        await #expect(throws: CancellationError.self) { try await waiting.task?.value }
        await phone.app.bootstrap()
        #expect(try !String(contentsOf: phone.syncFile, encoding: .utf8).contains("cm_soap"))
        try await Self.expectOnlyLaterChangesAreKept(phone, isDeleted: isDeleted)
    }

    /// How a request ends without the server saying whether it made the change.
    enum NoAnswer: CaseIterable, Sendable {
        case offline, serverTrouble

        var error: (any Error)? {
            switch self {
            case .offline: nil
            case .serverTrouble: APITransportError(kind: .apiError, requestID: nil, statusCode: 503, apiError: nil, retryDecision: .retrySameRequest(afterSeconds: nil))
            }
        }
    }

    @Test("a shopping add that gets no answer while its maker signs out waits for them alone, or goes out if they can't be signed out", arguments: NoAnswer.allCases, [true, false])
    func shoppingAddWithoutAnAnswerWhileSigningOut(ending: NoAnswer, signsOut: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        try await phone.turnOnNotifications()
        if !signsOut { await phone.vault.refuseToForget() }
        await phone.server.whileStoppingDevice { @MainActor [weak phone] in
            try await Waiting.wait(for: "the add to end") { phone?.hasKeptAChange != false }
        }
        await phone.server.answerNextDirect(with: nil) { @MainActor [weak phone] in
            phone?.startSigningOut()
            try await Waiting.wait(for: "signing out to tell the server about the device") { await phone?.server.isStoppingDevice != false }
            if let error = ending.error { throw error }
        }
        do {
            // Whatever happens, signing out may go on after this.
            defer { phone.hasKeptAChange = true }
            #expect(try await phone.app.performShoppingMutation(Self.shoppingAdd("milk")) == .queuedForSync)
            #expect(await phone.server.sent.isEmpty)
        }
        if signsOut {
            try await phone.signingOut?.value
            try await phone.signIn(as: "chef_bo")
            #expect(phone.content.trustedAccountID == "chef_bo")
            #expect(phone.content.queuedMutations.isEmpty)
            #expect(phone.content.shoppingList?.items.contains { $0.name == "milk" } != true)
            #expect(phone.app.shoppingMutationFeedback == nil)
            #expect(await phone.server.sent.isEmpty)
            try await phone.signOut()
            try await phone.signIn(as: "chef_ari")
        } else {
            await #expect(throws: Keychain.Refusal.self) { try await phone.signingOut?.value }
            await phone.app.waitForSync()
            #expect(phone.content.trustedAccountID == "chef_ari")
        }
        #expect(await phone.server.sent == ["chef_ari: cm_milk"])
    }

    @Test("an add saved because the server took too long is its maker's, whoever signs in before or after it is saved", arguments: [true, false], [true, false])
    func addSavedAtItsDeadlineIsItsMakers(isNamed: Bool, beforeItIsSaved: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: !isNamed)
        #expect(phone.content.trustedAccountID == (isNamed ? "chef_ari" : nil))
        // No sync gets through as Ari, so the saved add is still waiting when Bo signs in.
        await phone.server.fail(with: URLError(.badServerResponse))
        await phone.server.answerNextDirect(with: nil) { @MainActor [weak phone] in
            if beforeItIsSaved { try await phone?.signInInAnotherWindow(as: "chef_bo") }
            await phone?.shoppingAddLimit.pass()
            try await Task.sleep(for: .seconds(60))
        }
        #expect(try await phone.app.performShoppingMutation(Self.shoppingAdd("soap")) == .queuedForSync)
        if !beforeItIsSaved {
            await phone.app.waitForSync()
            #expect(phone.content.queuedMutations.map(\.clientMutationID) == ["cm_soap"])
            try await phone.signInInAnotherWindow(as: "chef_bo")
        }

        await phone.app.bootstrap()
        #expect(phone.content.trustedAccountID == "chef_bo")
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(phone.content.shoppingList?.items.contains { $0.name == "soap" } != true)
        #expect(phone.app.shoppingMutationFeedback == nil)
        #expect(await phone.server.sent.isEmpty)
        #expect(await phone.server.sentDirectly == ["chef_ari"])

        try await phone.signInInAnotherWindow(as: "chef_ari")
        await phone.app.bootstrap()
        #expect(await phone.server.sent == ["chef_ari: cm_soap"])
        #expect(phone.content.queuedMutations.isEmpty)
    }

    /// Where a shopping change is when its maker's account is being removed. The session goes between emptying the account's
    /// saved work and clearing it from Spotlight.
    enum LateShoppingChange: CaseIterable, Sendable {
        case answerLost, stillOut, madeOnceTheSessionIsGone

        var isSent: Bool { self != .madeOnceTheSessionIsGone }
    }

    @Test("a change made while the app is removing its maker's account isn't kept", arguments: [true, false], LateShoppingChange.allCases)
    func changeMadeWhileTheAccountIsRemoved(isDeleted: Bool, change: LateShoppingChange) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let plan = try Self.shoppingAdd("milk")
        let tap = SecondChange()
        let act: @MainActor () async throws -> Void = { [weak phone] in
            guard let phone else { return }
            let session = try await phone.vault.loadSession()
            #expect((session != nil) == change.isSent)
            let sentBefore = await phone.server.sentDirectly.count
            if change.isSent {
                await phone.server.answerNextDirect(with: nil) {
                    if change == .stillOut { try await Waiting.wait(for: "the sign-in screen to call off the request") { false } }
                }
            }
            tap.task = Task { try await phone.app.performShoppingMutation(plan) }
            if change == .stillOut {
                try await Waiting.wait(for: "the shopping change to reach the server") { await phone.server.sentDirectly.count > sentBefore }
            } else {
                _ = await tap.task?.result
            }
            let sent = await Array(phone.server.sentDirectly.dropFirst(sentBefore))
            #expect(sent == (change.isSent ? ["chef_ari"] : []))
            await #expect(throws: TokenRefreshError.missingSession) { try await phone.app.queueMutations([Self.milk()]) }
            #expect(try !String(contentsOf: phone.syncFile, encoding: .utf8).contains("cm_milk"))
        }
        if change.isSent {
            await phone.beforeTheSessionGoes(act)
        } else {
            phone.whileForgetting = act
        }
        try await Self.endAccount(phone, isDeleted: isDeleted)
        await #expect(throws: CancellationError.self) { try await tap.task?.value }
        #expect(phone.app.shoppingMutationFeedback == nil)
        try await Self.expectOnlyLaterChangesAreKept(phone, isDeleted: isDeleted)
    }

    @MainActor
    private final class Settling {
        var result: Result<Void, any Error>?
    }

    @Test("a choice between two versions of a recipe, made while the app is removing its maker's account, isn't kept", arguments: [true, false])
    func conflictSettledWhileTheAccountIsRemoved(isDeleted: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        let clash = NativeRecipeEditConflict(
            fields: [.init(field: .title, mine: "Better soup", theirs: "Their soup")],
            unconflicted: [],
            server: NativeRecipeServerVersion(fields: NativeRecipeFields(title: "Their soup", description: nil, servings: nil), updatedAt: Self.madeAt)
        )
        await phone.server.answerChanges(with: .conflict(kind: .recipeEdit(clash), serverRevision: .updatedAt(Self.madeAt), message: NativeRecipeEditConflict.message))
        try await phone.app.queueMutations([.recipeUpdate(
            recipeID: "soup", clientMutationID: "cm_held", title: "Better soup", description: nil, servings: nil, createdAt: Self.madeAt
        )])
        await phone.app.bootstrap()
        #expect(phone.content.syncConflicts.map(\.clientMutationID) == ["cm_held"])
        let sentBefore = await phone.server.sent

        let settling = Settling()
        phone.whileForgetting = { [weak phone] in
            guard let phone else { return }
            let before = try String(contentsOf: phone.syncFile, encoding: .utf8)
            // The other version, as that choice is saved even once the held edit has left the queue. It ends with a sync, which
            // could wait for this very moment, so it isn't waited for directly.
            Task {
                do {
                    try await phone.app.resolveRecipeEditConflict(clientMutationID: "cm_held", keeping: .theirs)
                    settling.result = .success(())
                } catch {
                    settling.result = .failure(error)
                }
            }
            try await Waiting.wait(for: "the choice to be turned down") { settling.result != nil }
            // A cook the server turns out to have deleted changes nothing either: updating the saved copies would write the file for this account.
            try await phone.app.recordSentChanges([.spoonDelete(recipeID: "soup", spoonID: "cook_1", clientMutationID: "cm_cook", createdAt: Self.madeAt)])
            #expect(try String(contentsOf: phone.syncFile, encoding: .utf8) == before)
        }
        try await Self.endAccount(phone, isDeleted: isDeleted)
        let settled = try #require(settling.result)
        #expect(throws: TokenRefreshError.missingSession) { try settled.get() }
        let saved = try String(contentsOf: phone.syncFile, encoding: .utf8)
        #expect(!saved.contains("Their soup") && !saved.contains("cm_held") && !saved.contains("settled-recipe-edit"))

        await phone.server.answerChanges(with: nil)
        try await Self.signInAgain(phone, isDeleted: isDeleted)
        #expect(await phone.server.sent == sentBefore)
        #expect(phone.content.queuedMutations.isEmpty)
        #expect(phone.content.syncConflicts.isEmpty)
    }

    @Test("shopping changes still waiting stay for their maker when it is someone else's account that is signed out everywhere")
    func someoneElsesEndedAccountLeavesWaitingShoppingChanges() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        try await Self.leave(phone) { phone in
            try await phone.signInInAnotherWindow(as: "chef_bo")
            try await Self.endAccount(phone, isDeleted: false)
        }
        #expect(phone.content.authSessionState.session == nil)
        await Self.expectNothingOfAris(on: phone)
        try await phone.signIn(as: "chef_ari")
        try await Self.expectMilkAndSoapMadeOnce(phone)
    }

    @Test("a shopping change to try again is only ever sent again as its maker", arguments: ["chef_ari", "chef_bo"])
    func shoppingRetryIsItsMakers(next: String) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.answerNextDirect(with: nil) {
            throw APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        }
        // An add would be saved to the queue at once instead.
        let check = try Self.shopping(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_lemons"))
        #expect(try await phone.app.performShoppingMutation(check) == .recovering)
        let sentBefore = await phone.server.sentDirectly.count

        try await phone.signInInAnotherWindow(as: next)
        await phone.app.bootstrap()
        #expect((phone.app.shoppingMutationFeedback != nil) == (next == "chef_ari"))
        _ = try? await phone.app.retryShoppingMutationRecovery()
        let sentAfter = await phone.server.sentDirectly.dropFirst(sentBefore)
        #expect(sentAfter.isEmpty == (next == "chef_bo"))
        #expect(sentAfter.allSatisfy { $0 == "chef_ari" })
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

    @Test("a change handed over is saved once, under one name, also when it is handed over twice")
    func handedOverChangeIsThereOnce() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-hand-over-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("native-sync-store.json")
        let store = try FileBackedNativeSyncStore(fileURL: file)
        try await store.appendMutations([Self.milk()], accountID: "unbound:password-ari", environment: .production)
        try await store.giveEdits(of: "unbound:password-ari", to: "chef_ari", environment: .production)
        let saved = try await FileBackedNativeSyncStore(fileURL: file).loadSnapshot()
        #expect(saved.accountID == "chef_ari")
        #expect(saved.queue.mutations.map(\.clientMutationID) == ["cm_milk"])
        #expect(saved.parkedQueues.isEmpty)
        // Handed over twice, it is still there once.
        try await store.appendMutations([Self.milk()], accountID: "unbound:password-ari", environment: .production)
        try await store.giveEdits(of: "unbound:password-ari", to: "chef_ari", environment: .production)
        #expect(try await store.loadSnapshot().queue.mutations.map(\.clientMutationID) == ["cm_milk"])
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
    func signingOutWithOneChange(savedWorkID: String, said: String) throws {
        let session = try AuthSession(clientID: "client", accessToken: "a", refreshToken: "r", tokenType: "Bearer", expiresAt: .distantFuture, scope: NativeAuthSession.defaultScope, savedWorkID: savedWorkID)
        #expect(SettingsSurfaceViewModel.unsentChangesNote(count: 1, unnamedSession: session) == " \(said)")
        #expect(SettingsSurfaceViewModel.unsentChangesNote(count: 0, unnamedSession: session).isEmpty)
        let drafts = SettingsSurfaceViewModel.unsentChangesNote(count: 1, hasDrafts: true, unnamedSession: session)
        #expect(drafts == " \(said)" + (savedWorkID == "5B7C" ? " Once you sign out, you can't open your drafts again." : ""))
        #expect(SettingsSurfaceViewModel.unsentChangesNote(count: 1, unnamedSession: nil).isEmpty)
    }
}

private func keepBusy(
    _: isolated FileBackedNativeSyncStore, until release: DispatchSemaphore, saying held: CheckedContinuation<Void, Never>
) {
    held.resume()
    _ = release.wait(timeout: .now() + 60)
}
