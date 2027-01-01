import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Siri and Shortcuts writes finish in place")
struct NativeIntentOutcomeTests {
    private static let appIntentsPath = "Apps/Spoonjoy/Shared/Native/SpoonjoyAppIntents.swift"

    // MARK: Which intents open the app

    @Test("every App Intent is in the catalog, and only the catalog's open-the-app intents open the app")
    func catalogMatchesIntentSource() throws {
        let bodies = try Self.intentBodies()
        #expect(Set(bodies.keys) == Set(NativeIntentResultCatalog.modes.keys))

        for (name, body) in bodies {
            let opensApp = NativeIntentResultCatalog.intentsThatOpenTheApp.contains(name)
            #expect(body.contains("opensIntent") == opensApp, "\(name) opens the app: \(!opensApp)")
            #expect(body.contains("OpenURLIntent") == opensApp, "\(name) builds an OpenURLIntent: \(!opensApp)")
        }
    }

    @Test("the intents that open the app are exactly the ones where seeing the app is the point")
    func openTheAppListIsPinned() {
        #expect(NativeIntentResultCatalog.intentsThatOpenTheApp == [
            "OpenRecipeIntent",
            "OpenCookbookIntent",
            "OpenProfileIntent",
            "OpenSettingsIntent",
            "OpenNotificationAPNsStatusIntent",
            "OpenAPITokensIntent",
            "CreateAPITokenIntent",
            "OpenAccountConnectionsIntent",
            "OpenPasskeysIntent",
            "OpenPasswordIntent",
            "LinkProviderIntent",
            "SearchSpoonjoyIntent",
            "ShareRecipeIntent",
            "ShareCookbookIntent",
            "StartCookModeIntent",
            "ContinueCookModeIntent",
            "OpenCaptureDraftIntent"
        ])
        for (name, mode) in NativeIntentResultCatalog.modes {
            if case .opensApp(let reason) = mode {
                #expect(!reason.isEmpty, "\(name) needs a reason to open the app")
            }
        }
    }

    @Test("write intents queue through the shared store, sync in place, and answer failures with a dialog")
    func writeIntentsFinishInPlace() throws {
        let bodies = try Self.intentBodies()
        let queuedWrites = [
            "ForkRecipeIntent", "SaveRecipeToCookbookIntent", "CreateCookbookIntent", "RenameCookbookIntent",
            "DeleteCookbookIntent", "AddRecipeToCookbookIntent", "RemoveRecipeFromCookbookIntent", "DeleteRecipeIntent",
            "SetShoppingListItemCheckedIntent", "RemoveShoppingListItemIntent",
            "AddRecipeIngredientsToShoppingListIntent", "ClearCompletedShoppingItemsIntent", "ClearShoppingListIntent",
            "LogCookIntent", "EditCookLogIntent", "DeleteCookLogIntent", "CreateCoverFromSpoonIntent",
            "CaptureRecipeIntent", "SubmitCaptureImportIntent", "DiscardCaptureDraftIntent"
        ]
        let settingsWrites = [
            "UpdateNotificationPreferencesIntent", "UpdateProfileDisplayIntent", "UpdateProfilePhotoIntent",
            "RemoveProfilePhotoIntent", "RevokeAPITokenIntent", "DisconnectAccountConnectionIntent", "LogoutIntent",
            "RevokeCurrentSessionIntent"
        ]
        for name in queuedWrites {
            let body = try #require(bodies[name])
            #expect(NativeIntentResultCatalog.modes[name] == .finishesInPlace)
            #expect(body.contains("let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)"), "\(name) queues through the shared store")
            #expect(body.contains("SpoonjoyIntentOutcome.finished(NativeIntentDialog."), "\(name) syncs and confirms in place")
            #expect(body.contains("queued: queued"), "\(name) syncs the edits it queued")
            #expect(body.contains("try SpoonjoyIntentOutcome.failed(error)"), "\(name) answers a failure with a dialog")
            #expect(body.contains("return .result(dialog:"), "\(name) returns a dialog")
        }
        // These two may have a change waiting from before to send instead, so they say what came of either.
        for name in ["PlanRecipeIntent", "ShopForWeekIntent"] {
            let body = try #require(bodies[name])
            #expect(body.contains("SpoonjoyIntentStateWriter().changeMealPlan(plan, on: day)"), "\(name) queues through the shared store")
            #expect(body.contains("try await SpoonjoyIntentOutcome.sent(step)"), "\(name) syncs what it queued")
            #expect(body.contains("wasWaiting: sent.wasWaiting, sync: sent.sync"), "\(name) says what came of it")
            #expect(body.contains("try SpoonjoyIntentOutcome.failed(error)"), "\(name) answers a failure with a dialog")
        }
        for name in settingsWrites {
            let body = try #require(bodies[name])
            #expect(NativeIntentResultCatalog.modes[name] == .finishesInPlace)
            #expect(body.contains("try SpoonjoyIntentOutcome.failed(error)"), "\(name) answers a failure with a dialog")
            #expect(body.contains("return .result(dialog:"), "\(name) returns a dialog")
        }
    }

    @Test("a plan that couldn't be read ends the action with an error, never with text a shortcut could pass on")
    func readingThePlanFails() throws {
        let body = try #require(try Self.intentBodies()["ReadMealPlanIntent"])
        #expect(body.contains("throw MealPlanReadFailure(error) ?? error"))
        #expect(!body.contains("failureMessage"))
        #expect(body.components(separatedBy: "return .result(value:").count == 2)
    }

    @Test("the intent writer returns the edits it queued, and sends them with the app's sync engine")
    func intentWriterSyncsWithTheAppEngine() throws {
        let source = try Self.readRepoFile(Self.appIntentsPath)
        for token in [
            "func apply(_ action: NativeIntentAction, savedAt: String, as asked: NativeIntentAccountContext) async throws -> [String]",
            "NativeSyncEngine(",
            "store: syncStore",
            "URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(authenticationRefresher: refresher))",
            "NativeIntentWriteSync.drain(clientMutationIDs: clientMutationIDs)",
            "expectedAccountID: scope.accountID, environment: scope.environment,",
            "holdsNewMeals: (try? await syncStore.loadSnapshot())?.holdsNewMeals ?? false",
            "NativeIntentDialog.failureMessage(for: error)"
        ] {
            #expect(source.contains(token), "missing \(token)")
        }
    }

    // MARK: Sending queued edits

    @Test("a sync report decides whether the queued edits were sent, refused, or are still waiting")
    func outcomeFromReport() {
        let sent = Self.report(drained: ["cm_eggs", "cm_milk"], conflicts: [])
        #expect(NativeIntentWriteSync.outcome(clientMutationIDs: ["cm_eggs"], report: sent) == .synced)
        #expect(NativeIntentWriteSync.outcome(clientMutationIDs: ["cm_eggs", "cm_milk"], report: sent) == .synced)
        #expect(NativeIntentWriteSync.outcome(clientMutationIDs: ["cm_eggs", "cm_bread"], report: sent) == .pending)
        #expect(NativeIntentWriteSync.outcome(clientMutationIDs: [], report: sent) == .pending)

        let refused = Self.report(drained: [], conflicts: [
            NativeSyncConflict(clientMutationID: "cm_other", kind: .validation, serverRevision: nil, message: "Other"),
            NativeSyncConflict(clientMutationID: "cm_eggs", kind: .validation, serverRevision: nil, message: "Name is too long.")
        ])
        #expect(NativeIntentWriteSync.outcome(clientMutationIDs: ["cm_eggs"], report: refused) == .rejected(message: "Name is too long."))
    }

    @Test("what the server put on the shopping list comes back with the edit that asked for it")
    func outcomeCarriesTheShoppingAnswer() {
        let answer = MealPlanShopAnswer(added: 2, missing: 1)
        let report = Self.report(drained: ["cm_eggs", "cm_shop"], conflicts: [], answers: ["cm_shop": answer])
        #expect(NativeIntentWriteSync.outcome(clientMutationIDs: ["cm_shop"], report: report) == .shopped(answer))
        #expect(NativeIntentWriteSync.outcome(clientMutationIDs: ["cm_eggs"], report: report) == .synced)
        #expect(NativeIntentDialog.confirmation("Done.", sync: .shopped(answer)) == "Done.")

        // Two trips sent together: every meal added counts, and a gone recipe both trips met counts once.
        let both = Self.report(drained: ["cm_shop", "cm_again"], conflicts: [], answers: [
            "cm_shop": answer, "cm_again": MealPlanShopAnswer(added: 1, missing: 1)
        ])
        #expect(NativeIntentWriteSync.outcome(clientMutationIDs: ["cm_shop", "cm_again"], report: both)
            == .shopped(MealPlanShopAnswer(added: 3, missing: 1)))
    }

    @Test("draining reports a finished sync")
    func drainReportsFinishedSync() async {
        let outcome = await NativeIntentWriteSync.drain(clientMutationIDs: ["cm_eggs"]) {
            Self.report(drained: ["cm_eggs"], conflicts: [])
        }
        #expect(outcome == .synced)
    }

    @Test("a failed sync leaves the edit queued")
    func drainFailureLeavesEditQueued() async {
        let outcome = await NativeIntentWriteSync.drain(clientMutationIDs: ["cm_eggs"]) {
            throw APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        }
        #expect(outcome == .pending)
    }

    @Test("a slow sync stops waiting at the timeout and leaves the edit queued")
    func drainTimesOut() async {
        let outcome = await NativeIntentWriteSync.drain(clientMutationIDs: ["cm_eggs"], timeout: .milliseconds(1)) {
            try await Task.sleep(for: .seconds(60))
            return Self.report(drained: ["cm_eggs"], conflicts: [])
        }
        #expect(outcome == .pending)
    }

    @Test("with nothing queued there is nothing to send")
    func drainWithNothingQueued() async {
        let outcome = await NativeIntentWriteSync.drain(clientMutationIDs: []) {
            Issue.record("sync should not run without queued edits")
            return Self.report(drained: [], conflicts: [])
        }
        #expect(outcome == .pending)
        #expect(NativeIntentWriteSync.defaultTimeout == .seconds(5))
    }

    // MARK: What Siri says

    @Test("a confirmation says whether the edit is synced, still waiting, or refused")
    func confirmationDialog() {
        #expect(NativeIntentDialog.confirmation("Added eggs to your shopping list.", sync: .synced) == "Added eggs to your shopping list.")
        #expect(NativeIntentDialog.confirmation("Added eggs to your shopping list.", sync: .pending) == "Added eggs to your shopping list. Spoonjoy will sync it soon.")
        #expect(NativeIntentDialog.confirmation("Added it.", sync: .pending, waiting: "It goes on later.") == "It goes on later.")
        #expect(NativeIntentDialog.confirmation("Added it.", sync: .synced, waiting: "It goes on later.") == "Added it.")
        #expect(NativeIntentDialog.confirmation("Added eggs to your shopping list.", sync: .rejected(message: "Name is too long.")) == "Spoonjoy couldn't save that change: Name is too long.")
    }

    @Test("failures get a clear sentence, and a cancelled intent gets none")
    func failureDialog() {
        #expect(NativeIntentDialog.failureMessage(for: CancellationError()) == nil)
        #expect(NativeIntentDialog.failureMessage(for: MealPlanReadFailure.noPlanner) == "This server has no meal planner.")
        #expect(NativeIntentDialog.failureMessage(for: NativeIntentActionError.authRequired) == "Sign in to Spoonjoy first. Nothing was changed.")
        #expect(NativeIntentDialog.failureMessage(for: NativeIntentActionError.emptyShoppingItem) == "Shopping item name must be non-empty.")
        #expect(NativeIntentDialog.failureMessage(for: TokenRefreshError.missingSession) == NativeIntentDialog.accountChanged)
        #expect(NativeIntentDialog.failureMessage(for: NativeIntentAccountError.accountChangedAfterSending) == NativeIntentDialog.accountChangedAfterSending)
        #expect(NativeIntentDialog.failureMessage(for: TokenRefreshError.sessionExpired) == NativeIntentDialog.signInRequired)
        #expect(NativeIntentDialog.failureMessage(for: TokenRefreshError.sessionRevoked) == NativeIntentDialog.signInRequired)
        #expect(NativeIntentDialog.failureMessage(for: TokenRefreshError.refreshInconclusive) == NativeIntentDialog.genericFailure)
        #expect(NativeIntentDialog.failureMessage(for: Self.transportError(.offline)) == NativeIntentDialog.offlineOnlineOnly)
        #expect(NativeIntentDialog.failureMessage(for: Self.transportError(.cancelled)) == nil)
        #expect(NativeIntentDialog.failureMessage(for: Self.transportError(.apiError)) == NativeIntentDialog.genericFailure)
        #expect(NativeIntentDialog.failureMessage(for: CocoaError(.fileWriteUnknown)) == "Spoonjoy couldn't make that change. Try again, or make it in the app.")
    }

    @Test("a change that was sent and never answered may already be made", arguments: [URLError.Code.networkConnectionLost, .timedOut, .cannotParseResponse])
    func unansweredChange(code: URLError.Code) async throws {
        let message = try await Self.messageRevokingAKey([.failure(URLError(code))])
        #expect(message == "Spoonjoy didn't hear back, so this change may already have been made. Check in the app before you try again.")
    }

    @Test("a change that found no connection was never made", arguments: [URLError.Code.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost])
    func unsentChange(code: URLError.Code) async throws {
        let message = try await Self.messageRevokingAKey([.failure(URLError(code))])
        #expect(message == "You're offline, and this change can't wait for a connection. Nothing was changed.")
    }

    @Test("what was really sent decides, whatever the error, however the request is built", arguments: [
        (URLError.Code.notConnectedToInternet, true, NativeIntentDialog.mayHaveBeenDone as String?),
        (.timedOut, false, NativeIntentDialog.offlineOnlineOnly),
        (.cancelled, true, nil),
    ])
    func whatWasSentDecides(code: URLError.Code, wasSent: Bool, sentence: String?) async throws {
        let transport = URLSessionAPITransport(session: KnowsWhatItSent(code: code, wasSent: wasSent))
        let configuration = APIClientConfiguration(baseURL: APIClientConfiguration.spoonjoyProduction.baseURL, bearerToken: "sj_access")
        let request = TokenCredentialRequests.revokeToken(credentialID: "cred_1")
        let built = try request.urlRequest(configuration: configuration)
        let errors = [
            await #expect(throws: APITransportError.self) { _ = try await transport.send(request, configuration: configuration, decode: JSONValue.self) },
            await #expect(throws: APITransportError.self) { _ = try await transport.send(built, configuration: configuration, decode: JSONValue.self) },
        ]
        for error in errors {
            let error = try #require(error)
            #expect(NativeIntentDialog.failureMessage(for: error) == sentence)
            // A change that can wait is queued only when the error still counts as offline.
            #expect(error.isOffline == (code != .cancelled))
            #expect(error.isCancelled == (code == .cancelled))
        }
    }

    @Test("over a real connection, Siri tells a change the server got from one that never left")
    func realConnection() async throws {
        let vanishing = try LocalServer(vanishes: true)
        #expect(try await Self.messageRevokingAKey(at: vanishing.address(scheme: "http")) == NativeIntentDialog.mayHaveBeenDone)
        #expect(try await Self.messageRevokingAKey(at: vanishing.address(scheme: "http")) == NativeIntentDialog.offlineOnlineOnly, "the server is gone, so this one never left")
        let silent = try LocalServer(vanishes: false)
        #expect(try await Self.messageRevokingAKey(at: silent.address(scheme: "http")) == NativeIntentDialog.mayHaveBeenDone, "read, then timed out")
        let unopened = try LocalServer(vanishes: false)
        #expect(try await Self.messageRevokingAKey(at: unopened.address(scheme: "https")) == NativeIntentDialog.offlineOnlineOnly, "timed out before the connection opened")
    }

    @Test("a change the server refused stays unmade when renewing the sign-in loses the connection")
    func refusedChangeWithNoRenewal() async throws {
        let message = try await Self.messageRevokingAKey([.success(401)], renewing: .failure(Self.transportError(.offline)))
        #expect(message == "You're offline, and this change can't wait for a connection. Nothing was changed.")
    }

    @Test("a change sent again after renewing the sign-in may be made when that answer is lost")
    func resentChangeUnanswered() async throws {
        let renewed = APIClientConfiguration(baseURL: APIClientConfiguration.spoonjoyProduction.baseURL, bearerToken: "sj_access_renewed")
        let message = try await Self.messageRevokingAKey([.success(401), .failure(URLError(.networkConnectionLost))], renewing: .success(renewed))
        #expect(message == NativeIntentDialog.mayHaveBeenDone)
    }

    @Test("confirmations name what changed, and fall back to plain words for a blank name")
    func confirmationSentences() {
        #expect(NativeIntentDialog.addedShoppingItem(name: " eggs ") == "Added eggs to your shopping list.")
        #expect(NativeIntentDialog.addedShoppingItem(name: " ") == "Added that item to your shopping list.")
        #expect(NativeIntentDialog.setShoppingItemChecked(title: "Milk", checked: true) == "Checked off Milk.")
        #expect(NativeIntentDialog.setShoppingItemChecked(title: "Milk", checked: false) == "Unchecked Milk.")
        #expect(NativeIntentDialog.removedShoppingItem(title: "Milk") == "Removed Milk from your shopping list.")
        #expect(NativeIntentDialog.addedRecipeIngredients(recipeTitle: "Shakshuka") == "Added the ingredients for Shakshuka to your shopping list.")
        #expect(NativeIntentDialog.clearedCompletedShoppingItems == "Cleared checked-off items from your shopping list.")
        #expect(NativeIntentDialog.clearedShoppingList == "Cleared your shopping list.")
        #expect(NativeIntentDialog.forkedRecipe(recipeTitle: "Shakshuka", newTitle: " ") == "Made your own version of Shakshuka.")
        #expect(NativeIntentDialog.forkedRecipe(recipeTitle: "Shakshuka", newTitle: "Green Shakshuka") == "Made Green Shakshuka, your own version of Shakshuka.")
        #expect(NativeIntentDialog.savedRecipeToCookbook(recipeTitle: "Shakshuka", cookbookTitle: "Brunch") == "Saved Shakshuka to Brunch.")
        #expect(NativeIntentDialog.addedRecipeToCookbook(recipeTitle: "Shakshuka", cookbookTitle: "") == "Added Shakshuka to your cookbook.")
        #expect(NativeIntentDialog.removedRecipeFromCookbook(recipeTitle: "Shakshuka", cookbookTitle: "Brunch") == "Removed Shakshuka from Brunch.")
        #expect(NativeIntentDialog.createdCookbook(title: "Brunch") == "Created the cookbook Brunch.")
        #expect(NativeIntentDialog.renamedCookbook(oldTitle: "Brunch", newTitle: "Weekend") == "Renamed Brunch to Weekend.")
        #expect(NativeIntentDialog.deletedCookbook(title: "Brunch") == "Deleted the cookbook Brunch.")
        #expect(NativeIntentDialog.deletedRecipe(title: "Shakshuka") == "Deleted Shakshuka.")
        #expect(NativeIntentDialog.loggedCook(recipeTitle: "Shakshuka") == "Logged your cook of Shakshuka.")
        #expect(NativeIntentDialog.editedCookLog == "Updated your cook log.")
        #expect(NativeIntentDialog.deletedCookLog == "Deleted your cook log.")
        #expect(NativeIntentDialog.createdCoverFromCookLog(recipeTitle: "Shakshuka", activate: true) == "Made your cook photo the cover of Shakshuka.")
        #expect(NativeIntentDialog.createdCoverFromCookLog(recipeTitle: "Shakshuka", activate: false) == "Added your cook photo as a cover option for Shakshuka.")
        #expect(NativeIntentDialog.capturedRecipe == "Saved to your capture drafts.")
        #expect(NativeIntentDialog.submittedCaptureImport == "Sent your capture draft to import.")
        #expect(NativeIntentDialog.discardedCaptureDraft == "Discarded the capture draft.")
    }

    // MARK: Helpers

    /// What Siri says after asking to revoke an access key, which can't be queued, when the network answers with `answers` in turn.
    private static func messageRevokingAKey(
        _ answers: [Result<Int, URLError>],
        renewing renewal: Result<APIClientConfiguration, APITransportError> = .failure(transportError(.offline))
    ) async throws -> String? {
        let transport = URLSessionAPITransport(session: ScriptedNetwork(answers), authenticationRefresher: ScriptedRenewal(result: renewal))
        let configuration = APIClientConfiguration(baseURL: APIClientConfiguration.spoonjoyProduction.baseURL, bearerToken: "sj_access")
        let request = TokenCredentialRequests.revokeToken(credentialID: "cred_1")
        let error = await #expect(throws: APITransportError.self) {
            _ = try await transport.send(request, configuration: configuration, decode: JSONValue.self)
        }
        return NativeIntentDialog.failureMessage(for: try #require(error))
    }

    /// What Siri says after asking the server at `address` to revoke an access key over a real session.
    private static func messageRevokingAKey(at address: URL) async throws -> String? {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForResource = 3
        let session = URLSession(configuration: settings)
        defer { session.invalidateAndCancel() }
        let transport = URLSessionAPITransport(session: session)
        let configuration = APIClientConfiguration(baseURL: address, bearerToken: "sj_access")
        let error = await #expect(throws: APITransportError.self) {
            _ = try await transport.send(TokenCredentialRequests.revokeToken(credentialID: "cred_1"), configuration: configuration, decode: JSONValue.self)
        }
        return NativeIntentDialog.failureMessage(for: try #require(error))
    }

    private static func report(drained: [String], conflicts: [NativeSyncConflict], answers: [String: MealPlanShopAnswer] = [:]) -> NativeSyncReport {
        NativeSyncReport(
            trigger: .foreground,
            bootstrapCursor: nil,
            drainedClientMutationIDs: drained,
            planShopAnswers: answers,
            conflicts: conflicts,
            pausedReason: nil,
            retryAfterSeconds: nil
        )
    }

    private static func transportError(_ kind: APITransportErrorKind) -> APITransportError {
        APITransportError(kind: kind, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
    }

    /// Each `struct <Name>: AppIntent` in the intents file, with its source up to the next declaration.
    @Test("the generated add intent finishes in place through the app's one handler")
    func generatedAddIntentFinishesInPlace() throws {
        // AddShoppingListItemIntent is generated from actions/spoonjoy.actions.mts: its perform() runs the handler the
        // app binds in SpoonjoyAddShoppingListItemBinding and says what that handler's dialog returns.
        let body = try #require(Self.intentBodies()["AddShoppingListItemIntent"])
        #expect(NativeIntentResultCatalog.modes["AddShoppingListItemIntent"] == .finishesInPlace)
        #expect(body.contains("AddShoppingListItemAction.run(input)"))
        #expect(body.contains("return .result(dialog:"))
        let binding = try Self.readRepoFile(Self.appIntentsPath)
        #expect(binding.contains("let queued = try await writer.apply(action, savedAt: createdAt, as: asked)"), "queues through the shared store")
        #expect(binding.contains("return await writer.syncQueued(queued)"), "syncs the edit it queued")
        #expect(binding.contains("NativeIntentDialog.confirmation(NativeIntentDialog.addedShoppingItem(name: input.name), sync: sync)"), "confirms in place")
        #expect(binding.contains("NativeIntentDialog.failureMessage(for: error)"), "answers a failure with a dialog")
    }

    private static func intentBodies() throws -> [String: String] {
        try intentBodies(in: readRepoFile(appIntentsPath))
            .merging(intentBodies(in: readRepoFile("actions/generated/OuroActions.swift"))) { first, _ in first }
    }

    private static func intentBodies(in source: String) throws -> [String: String] {
        let pattern = try NSRegularExpression(pattern: #"struct\s+(\w+)\s*:\s*AppIntent\s*\{"#)
        let range = NSRange(source.startIndex..., in: source)
        let matches = pattern.matches(in: source, range: range)
        var bodies: [String: String] = [:]
        for (index, match) in matches.enumerated() {
            let name = String(source[Range(match.range(at: 1), in: source)!])
            let start = Range(match.range, in: source)!.lowerBound
            let end = index + 1 < matches.count
                ? Range(matches[index + 1].range, in: source)!.lowerBound
                : source.endIndex
            var body = String(source[start..<end])
            if let nextDeclaration = body.range(of: "\n@available", options: [], range: body.index(after: body.startIndex)..<body.endIndex) {
                body = String(body[..<nextDeclaration.lowerBound])
            }
            bodies[name] = body
        }
        return bodies
    }

    private static func readRepoFile(_ relativePath: String) throws -> String {
        var candidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        while candidate.path != "/",
              !FileManager.default.fileExists(atPath: candidate.appendingPathComponent("Package.swift").path) {
            candidate.deleteLastPathComponent()
        }
        return try String(contentsOf: candidate.appendingPathComponent(relativePath), encoding: .utf8)
    }
}

private actor ScriptedNetwork: URLSessionPerforming {
    private var answers: [Result<Int, URLError>]

    init(_ answers: [Result<Int, URLError>]) {
        self.answers = answers
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let statusCode = try answers.removeFirst().get()
        let body = #"{"ok":false,"requestId":"req_1","error":{"code":"invalid_token","message":"Expired","status":\#(statusCode)}}"#
        let response = HTTPURLResponse(url: request.url!, statusCode: statusCode, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        return (Data(body.utf8), response)
    }
}

/// A session that fails with `code` and knows whether the request was sent.
private struct KnowsWhatItSent: URLSessionPerforming {
    let code: URLError.Code
    let wasSent: Bool

    func data(for _: URLRequest) async throws -> (Data, URLResponse) {
        throw URLError(code)
    }

    func answer(to _: URLRequest) async throws -> (Data, URLResponse) {
        throw FailedRequest(failure: URLError(code), wasSent: wasSent)
    }
}

/// A local server that takes one connection, reads from it and never answers: it hangs up and is gone, or stays silent
/// until the caller gives up. Asked for https, it never answers the handshake, so the connection never opens.
private final class LocalServer: Sendable {
    private let port: UInt16

    init(vanishes: Bool) throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let listening = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, length) == 0 && listen(listener, 4) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        try #require(listening)
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread {
            let connection = accept(listener, nil, nil)
            var bytes = [UInt8](repeating: 0, count: 4096)
            var count = read(connection, &bytes, bytes.count)
            while !vanishes, count > 0 {
                count = read(connection, &bytes, bytes.count)
            }
            close(listener)
            close(connection)
        }
    }

    func address(scheme: String) throws -> URL {
        try #require(URL(string: "\(scheme)://127.0.0.1:\(port)"))
    }
}

private struct ScriptedRenewal: APIAuthenticationRefresher {
    let result: Result<APIClientConfiguration, APITransportError>

    func refreshedConfiguration(after _: APIError, configuration _: APIClientConfiguration) async throws -> APIClientConfiguration {
        try result.get()
    }
}
