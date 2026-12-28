import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Cook session sync")
struct CookSessionSyncTests {
    private static func progress(
        step: Int = 0,
        scale: Double = 1,
        ingredients: [String] = [],
        outputs: [String] = []
    ) -> CookSyncProgress {
        CookSyncProgress(
            activeStepIndex: step,
            scaleFactor: scale,
            checkedIngredientIDs: ingredients,
            checkedStepOutputIDs: outputs
        )
    }

    private static func server(
        attempt: String = "attempt-1",
        revision: Int = 0,
        _ progress: CookSyncProgress = .initial
    ) -> CookServerSnapshot {
        CookServerSnapshot(attemptID: attempt, revision: revision, progress: progress)
    }

    private static let bounds = CookSyncBounds(
        stepCount: 3,
        ingredientIDs: ["a", "b", "c"],
        stepOutputIDs: ["o1", "o2"]
    )

    // MARK: Merge rules

    @Test("progress is the same regardless of id order")
    func sameProgress() {
        #expect(Self.progress(ingredients: ["a", "b"]).isSame(as: Self.progress(ingredients: ["b", "a"])))
        #expect(!Self.progress(step: 1).isSame(as: .initial))
        #expect(!Self.progress(scale: 2).isSame(as: .initial))
        #expect(!Self.progress(ingredients: ["a"]).isSame(as: .initial))
        #expect(!Self.progress(outputs: ["o1"]).isSame(as: .initial))
    }

    @Test("normalizing clamps the step and scale and drops ids the recipe does not have")
    func normalizing() {
        let normalized = Self.progress(step: 9, scale: 99, ingredients: ["a", "a", "zzz"], outputs: ["o2", "x"])
            .normalized(to: Self.bounds)
        #expect(normalized == Self.progress(step: 2, scale: 50, ingredients: ["a"], outputs: ["o2"]))
        #expect(Self.progress(step: -4, scale: 0.01).normalized(to: Self.bounds) == Self.progress(step: 0, scale: 0.25))
        #expect(Self.progress(scale: .nan).normalized(to: Self.bounds).scaleFactor == 1)
        #expect(Self.progress(scale: 1.234).normalized(to: Self.bounds).scaleFactor == 1.23)
        let empty = CookSyncBounds(stepCount: 0, ingredientIDs: [], stepOutputIDs: [])
        #expect(Self.progress(step: 3).normalized(to: empty).activeStepIndex == 0)
    }

    @Test("a changed step or scale wins over the server's, otherwise the server's stands")
    func mergeStepAndScale() {
        let base = Self.progress(step: 1, scale: 1)
        let remote = Self.progress(step: 2, scale: 3)
        #expect(CookSyncProgress.merge(base: base, local: Self.progress(step: 0, scale: 1), remote: remote).activeStepIndex == 0)
        #expect(CookSyncProgress.merge(base: base, local: Self.progress(step: 1, scale: 2), remote: remote).scaleFactor == 2)
        let untouched = CookSyncProgress.merge(base: base, local: base, remote: remote)
        #expect(untouched.activeStepIndex == 2)
        #expect(untouched.scaleFactor == 3)
    }

    @Test("two devices checking different ingredients both keep their checks")
    func mergeChecks() {
        let merged = CookSyncProgress.merge(
            base: Self.progress(ingredients: ["a"], outputs: ["o1"]),
            local: Self.progress(ingredients: ["a", "b"], outputs: []),
            remote: Self.progress(ingredients: ["a", "c"], outputs: ["o1", "o2"])
        )
        #expect(merged.checkedIngredientIDs == ["a", "c", "b"])
        #expect(merged.checkedStepOutputIDs == ["o2"])
    }

    @Test("an uncheck here removes the check the server still has, and a check both sides made is kept once")
    func mergeUncheckAndDuplicates() {
        let merged = CookSyncProgress.merge(
            base: Self.progress(ingredients: ["a", "b"]),
            local: Self.progress(ingredients: ["b", "c"]),
            remote: Self.progress(ingredients: ["a", "b", "c"])
        )
        #expect(merged.checkedIngredientIDs == ["b", "c"])
    }

    /// spoonjoy-v2's mergeCookProgress keeps a cook finished or cleared on another device ended when this device only
    /// turned a page (spoonjoy/spoonjoy-v2#1466): the server at the first step with nothing checked, after a cook that
    /// had checks, means the cook ended there.
    @Test("a cook finished on another device stays finished when only the step moved here")
    func mergeKeepsACookEndedElsewhereEnded() {
        let base = Self.progress(step: 2, ingredients: ["rice"], outputs: ["use-1"])
        let finished = Self.progress()
        let turned = Self.progress(step: 1, ingredients: ["rice"], outputs: ["use-1"])
        #expect(CookSyncProgress.merge(base: base, local: turned, remote: finished) == finished)
        #expect(CookSyncProgress.merge(
            base: Self.progress(step: 2, outputs: ["use-1"]),
            local: Self.progress(step: 1, outputs: ["use-1"]),
            remote: finished
        ) == finished)
        // Unchecking here as well changes nothing: that check went with the cook.
        #expect(CookSyncProgress.merge(base: base, local: Self.progress(step: 1), remote: finished) == finished)
    }

    @Test("this device's step stands when the cook goes on: a new check here, or progress still on the server")
    func mergeKeepsTheStepWhileTheCookGoesOn() {
        let base = Self.progress(step: 2, ingredients: ["rice"])
        let turned = Self.progress(step: 1, ingredients: ["rice"])
        #expect(CookSyncProgress.merge(base: base, local: Self.progress(step: 1, ingredients: ["rice", "lemon"]), remote: Self.progress())
            == Self.progress(step: 1, ingredients: ["lemon"]))
        // Checking alone starts the cook again on the step it was made at, not on the first (spoonjoy/spoonjoy-v2#1487).
        #expect(CookSyncProgress.merge(base: base, local: Self.progress(step: 2, ingredients: ["rice", "lemon"]), remote: Self.progress())
            == Self.progress(step: 2, ingredients: ["lemon"]))
        #expect(CookSyncProgress.merge(base: base, local: turned, remote: Self.progress(step: 1)).activeStepIndex == 1)
        #expect(CookSyncProgress.merge(base: base, local: turned, remote: Self.progress(ingredients: ["stock"])).activeStepIndex == 1)
        #expect(CookSyncProgress.merge(base: base, local: turned, remote: Self.progress(outputs: ["use-1"])).activeStepIndex == 1)
        // Nothing was checked, so nothing says whether the other device finished or only turned back.
        #expect(CookSyncProgress.merge(base: Self.progress(step: 2), local: Self.progress(step: 1), remote: Self.progress()).activeStepIndex == 1)
    }

    @Test("changes lists only the fields that differ")
    func changes() {
        let from = Self.progress(step: 0, scale: 1, ingredients: ["a"], outputs: ["o1"])
        #expect(from.changes(to: from).isEmpty)
        let all = from.changes(to: Self.progress(step: 2, scale: 2, ingredients: ["b"], outputs: []))
        #expect(all.activeStepIndex == 2)
        #expect(all.scaleFactor == 2)
        #expect(all.checkedIngredientIDs == ["b"])
        #expect(all.checkedStepOutputIDs == [])
        #expect(!all.isEmpty)
        let json = all.jsonObject
        #expect(Set(json.keys) == ["activeStepIndex", "scaleFactor", "checkedIngredientIds", "checkedStepOutputIds"])
        #expect(from.changes(to: Self.progress(step: 1, ingredients: ["a"], outputs: ["o1"])).jsonObject.keys.sorted() == ["activeStepIndex"])
    }

    @Test("progress and server state use the server's field names")
    func wireNames() throws {
        let data = Data("""
        {"attemptId":"attempt-9","revision":4,"version":1,"progress":{"activeStepIndex":1,"scaleFactor":2,"checkedIngredientIds":["a"],"checkedStepOutputIds":["o1"]}}
        """.utf8)
        let decoded = try JSONDecoder().decode(CookServerSnapshot.self, from: data)
        #expect(decoded == Self.server(attempt: "attempt-9", revision: 4, Self.progress(step: 1, scale: 2, ingredients: ["a"], outputs: ["o1"])))
        let roundTrip = try JSONDecoder().decode(CookServerSnapshot.self, from: JSONEncoder().encode(decoded))
        #expect(roundTrip == decoded)
    }

    // MARK: Steps by id

    /// The recipe as this device loaded it, with its step ids.
    private static let stepBounds = CookSyncBounds(stepIDs: ["zest", "season", "serve"], ingredientIDs: ["a", "b", "c"], stepOutputIDs: ["o1", "o2"])

    private static func step(_ index: Int, _ id: String?, ingredients: [String] = []) -> CookSyncProgress {
        CookSyncProgress(activeStepIndex: index, activeStepID: id, scaleFactor: 1, checkedIngredientIDs: ingredients, checkedStepOutputIDs: [])
    }

    @Test("a step is the same step by its id when both sides have one, and by its index otherwise")
    func sameStepByID() {
        #expect(Self.step(1, "zest").isOnSameStep(as: Self.step(2, "zest")))
        #expect(!Self.step(1, "season").isOnSameStep(as: Self.step(1, "zest")))
        #expect(Self.step(1, "season").isOnSameStep(as: Self.step(1, nil)))
        #expect(!Self.step(1, nil).isOnSameStep(as: Self.step(2, "season")))
        #expect(!Self.step(1, "season").isSame(as: Self.step(1, "zest")))
    }

    @Test("normalizing finds the step by its id in the recipe as loaded, and names the step it lands on")
    func normalizingByID() {
        #expect(Self.step(2, "zest").normalized(to: Self.stepBounds) == Self.step(0, "zest"))
        // A step this recipe does not have falls back to its index, put in range.
        #expect(Self.step(7, "rinse").normalized(to: Self.stepBounds) == Self.step(2, "serve"))
        #expect(Self.step(1, nil).normalized(to: Self.stepBounds) == Self.step(1, "season"))
        // Without the recipe's step ids, the step goes by its index.
        #expect(Self.step(1, "zest").normalized(to: Self.bounds) == Self.step(1, nil))
    }

    @Test("the same step at another index is no change, and a changed step is sent by its id")
    func mergeAndChangesByID() {
        // The server's copy has a step before zest, so zest has index 1 there, and season has index 1 here.
        let server = Self.step(1, "zest")
        let turned = Self.step(1, "season")
        let merged = CookSyncProgress.merge(base: server, local: turned, remote: server)
        #expect(merged == turned)
        let changes = server.changes(to: merged)
        #expect(changes == CookSyncChanges(activeStepIndex: 1, activeStepID: "season"))
        #expect(changes.jsonObject["activeStepId"] as? String == "season")
        // Zest at index 0 here and at index 1 on the server is the same step: the server's stands, and nothing is sent.
        #expect(CookSyncProgress.merge(base: server, local: Self.step(0, "zest"), remote: Self.step(2, "zest")) == Self.step(2, "zest"))
        #expect(server.changes(to: Self.step(0, "zest")).isEmpty)
        #expect(Self.step(0, "zest").normalized(to: Self.stepBounds, keeping: server) == server)
    }

    @Test("a step the server names that this recipe does not have stays the server's across unrelated changes")
    func unknownServerStepIsKept() {
        // The server is on rinse, a step another device added; here cook mode shows the step its index lands on.
        let server = Self.step(2, "rinse", ingredients: ["a"])
        let shown = server.normalized(to: Self.stepBounds)
        #expect(shown.activeStepID == "serve")
        let checked = Self.step(shown.activeStepIndex, shown.activeStepID, ingredients: ["a", "b"])
        let restored = checked.restoringUnknown(from: server, bounds: Self.stepBounds)
        #expect(restored.activeStepID == "rinse")
        #expect(restored.activeStepIndex == 2)
        // Only the check goes back.
        let merged = CookSyncProgress.merge(base: server, local: restored, remote: server)
        #expect(server.changes(to: merged) == CookSyncChanges(checkedIngredientIDs: ["a", "b"]))
        // Turning to another step here is a change of its own.
        #expect(Self.step(0, "zest").restoringUnknown(from: server, bounds: Self.stepBounds).activeStepID == "zest")
    }

    @Test("a session saved before steps were kept by id is matched by index, and a changed step goes with its id")
    func legacyServerStep() async throws {
        let data = Data(#"{"attemptId":"a1","revision":2,"progress":{"activeStepIndex":1,"scaleFactor":1,"checkedIngredientIds":[],"checkedStepOutputIds":[]}}"#.utf8)
        let legacy = try JSONDecoder().decode(CookServerSnapshot.self, from: data)
        #expect(legacy.progress.activeStepID == nil)
        #expect(Self.step(1, "season").isSame(as: legacy.progress))
        let final = CookServerSnapshot(attemptID: "a1", revision: 3, progress: Self.step(2, "serve"))
        let client = ScriptedCookSessionClient(patch: [.state(final)])
        let result = await CookSessionReconciler(client: client, mutationID: { "mutation" })
            .reconcile(recipeID: "r1", local: Self.step(2, "serve"), known: legacy, pull: false, bounds: Self.stepBounds)
        #expect(result.outcome == .synced)
        #expect(await client.patches.map(\.changes) == [CookSyncChanges(activeStepIndex: 2, activeStepID: "serve")])
    }

    @Test("a stale revision replays the step change by its id onto the server's newer state")
    func conflictReplaysStepByID() async {
        let known = CookServerSnapshot(attemptID: "a1", revision: 1, progress: Self.step(1, "zest"))
        let newer = CookServerSnapshot(attemptID: "a1", revision: 2, progress: Self.step(1, "zest", ingredients: ["c"]))
        let final = CookServerSnapshot(attemptID: "a1", revision: 3, progress: Self.step(1, "season", ingredients: ["c"]))
        let client = ScriptedCookSessionClient(patch: [.conflict(newer), .state(final)])
        let result = await CookSessionReconciler(client: client, mutationID: { "mutation" })
            .reconcile(recipeID: "r1", local: Self.step(1, "season"), known: known, pull: false, bounds: Self.stepBounds)
        #expect(result.outcome == .synced)
        #expect(result.progress == final.progress)
        let sent = CookSyncChanges(activeStepIndex: 1, activeStepID: "season")
        #expect(await client.patches.map(\.changes) == [sent, sent])
    }

    @Test("the step id travels under the server's field name")
    func stepIDWireName() throws {
        let progress = Self.step(1, "season")
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(progress)) as? [String: Any])
        #expect(object["activeStepId"] as? String == "season")
        #expect(try JSONDecoder().decode(CookSyncProgress.self, from: JSONEncoder().encode(progress)) == progress)
    }

    // MARK: Requests

    @Test("requests go to the cook-session endpoints with a bearer token and the site origin, and no cook-user header")
    func requests() throws {
        let configuration = APIClientConfiguration(baseURL: URL(string: "https://spoonjoy.app")!, bearerToken: "sj_token")
        let read = try CookSessionRequests.read(recipeID: "r 1").urlRequest(configuration: configuration)
        #expect(read.method == .get)
        #expect(read.url.path == "/api/cook-sessions/r%201")
        #expect(read.headers["Authorization"] == "Bearer sj_token")
        #expect(read.headers["X-Spoonjoy-Cook-User"] == nil)

        let start = try CookSessionRequests.start(recipeID: "r1", origin: "https://spoonjoy.app").urlRequest(configuration: configuration)
        #expect(start.method == .post)
        #expect(start.url.path == "/api/cook-sessions/r1/start")
        #expect(start.headers["Origin"] == "https://spoonjoy.app")
        #expect(start.headers["Authorization"] == "Bearer sj_token")
        #expect(start.body == nil)

        let patch = try CookSessionRequests.patch(
            recipeID: "r1",
            server: Self.server(attempt: "attempt-1", revision: 3),
            changes: CookSyncChanges(activeStepIndex: 2),
            mutationID: "m1",
            origin: "https://spoonjoy.app"
        ).urlRequest(configuration: configuration)
        #expect(patch.method == .patch)
        #expect(patch.url.path == "/api/cook-sessions/r1")
        #expect(patch.headers["Origin"] == "https://spoonjoy.app")
        #expect(patch.headers["Content-Type"] == "application/json")
        #expect(patch.headers["X-Spoonjoy-Cook-User"] == nil)
        let bodyData = try #require(patch.body)
        let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        #expect(Set(body.keys) == ["attemptId", "expectedRevision", "mutationId", "changes"])
        #expect(body["attemptId"] as? String == "attempt-1")
        #expect(body["expectedRevision"] as? Int == 3)
        #expect(body["mutationId"] as? String == "m1")
        #expect((body["changes"] as? [String: Any])?["activeStepIndex"] as? Int == 2)
    }

    @Test("the origin is the scheme, host and any port of the base URL")
    func origin() {
        #expect(CookSessionRequests.origin(for: URL(string: "https://spoonjoy.app/some/path")!) == "https://spoonjoy.app")
        #expect(CookSessionRequests.origin(for: URL(string: "http://127.0.0.1:8787")!) == "http://127.0.0.1:8787")
        #expect(CookSessionRequests.origin(for: URL(string: "/relative")!) == "https://")
    }

    // MARK: Client

    private static func client(
        _ session: ScriptedCookURLSession,
        baseURL: String = "https://spoonjoy.app"
    ) -> URLSessionCookSessionClient {
        URLSessionCookSessionClient(
            session: session,
            configuration: APIClientConfiguration(baseURL: URL(string: baseURL)!, bearerToken: "sj_token")
        )
    }

    private static let stateBody = """
    {"state":{"version":1,"recipeId":"r1","attemptId":"attempt-1","status":"active","revision":2,"progress":{"activeStepIndex":1,"scaleFactor":1,"checkedIngredientIds":["a"],"checkedStepOutputIds":[]}}}
    """

    @Test("the client sends each operation and reads the session state")
    func clientOperations() async throws {
        let session = ScriptedCookURLSession(responses: [
            .json(200, Self.stateBody),
            .json(201, Self.stateBody),
            .json(200, Self.stateBody),
            .json(200, #"{"state":null}"#)
        ])
        let client = Self.client(session)
        let expected = Self.server(attempt: "attempt-1", revision: 2, Self.progress(step: 1, ingredients: ["a"]))

        #expect(await client.read(recipeID: "r1") == .state(expected))
        // A stalled server fails a cook-session request after 15 s, not the system's 60 s.
        #expect(await session.requests.first?.timeoutInterval == 15)
        #expect(await client.start(recipeID: "r1") == .state(expected))
        #expect(await client.patch(
            recipeID: "r1",
            server: expected,
            changes: CookSyncChanges(scaleFactor: 2),
            mutationID: "m2"
        ) == .state(expected))
        #expect(await client.read(recipeID: "r2") == .state(nil))

        let requests = await session.requests
        #expect(requests.map(\.httpMethod) == ["GET", "POST", "PATCH", "GET"])
        #expect(requests.map(\.timeoutInterval) == [15, 15, 15, 15])
        #expect(requests[0].url?.absoluteString == "https://spoonjoy.app/api/cook-sessions/r1")
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer sj_token")
        #expect(requests[1].value(forHTTPHeaderField: "Origin") == "https://spoonjoy.app")
        #expect(requests[2].value(forHTTPHeaderField: "Origin") == "https://spoonjoy.app")
        #expect(requests[2].value(forHTTPHeaderField: "X-Spoonjoy-Cook-User") == nil)
    }

    @Test("the client classifies every answer the docs describe")
    func clientClassification() async {
        let conflict = """
        {"error":{"code":"stale_revision","message":"x","retryable":false,"state":{"version":1,"recipeId":"r1","attemptId":"attempt-2","revision":5,"progress":{"activeStepIndex":0,"scaleFactor":1,"checkedIngredientIds":[],"checkedStepOutputIds":[]}}}}
        """
        let unavailable = #"{"error":{"code":"cook_session_protocol_unavailable","message":"x","retryable":true}}"#
        let cases: [(ScriptedCookURLSession.Response, CookSyncResult)] = [
            (.json(409, conflict), .conflict(Self.server(attempt: "attempt-2", revision: 5))),
            (.json(409, #"{"error":{"code":"stale_revision"}}"#), .stopped),
            (.json(401, #"{"error":{"code":"authentication_required"}}"#), .unauthenticated),
            (.json(403, #"{"error":{"code":"insufficient_scope"}}"#), .stopped),
            (.json(404, #"{"error":{"code":"not_found"}}"#), .missing),
            (.json(400, #"{"error":{"code":"invalid_request"}}"#), .rejected),
            (.json(412, #"{"error":{"code":"user_mismatch"}}"#), .stopped),
            (.json(428, #"{"error":{"code":"user_header_required"}}"#), .stopped),
            (.json(503, unavailable), .stopped),
            (.json(503, #"{"error":{"code":"other"}}"#), .transient(retryAfterSeconds: nil)),
            (.json(500, "not json"), .transient(retryAfterSeconds: nil)),
            (.json(429, "{}", retryAfter: "7"), .transient(retryAfterSeconds: 7)),
            (.json(429, "{}", retryAfter: "soon"), .transient(retryAfterSeconds: nil)),
            (.json(429, "{}", retryAfter: "-1"), .transient(retryAfterSeconds: nil)),
            (.json(200, #"{"state":{"attemptId":1}}"#), .transient(retryAfterSeconds: nil)),
            (.json(200, "[]"), .transient(retryAfterSeconds: nil)),
            (.nonHTTP, .transient(retryAfterSeconds: nil)),
            (.failure(URLError(.notConnectedToInternet)), .transient(retryAfterSeconds: nil))
        ]
        for (response, expected) in cases {
            let client = Self.client(ScriptedCookURLSession(responses: [response]))
            #expect(await client.read(recipeID: "r1") == expected)
        }
    }

    @Test("a base URL that cannot be requested stops sync, and a patch that cannot be encoded is rejected")
    func clientUnrequestable() async {
        let session = ScriptedCookURLSession(responses: [])
        let client = Self.client(session, baseURL: "mailto:chef@spoonjoy.app")
        #expect(await client.read(recipeID: "r1") == .stopped)
        // The default session is the shared URLSession; nothing is sent for a URL that cannot be requested.
        let sharedSession = URLSessionCookSessionClient(
            configuration: APIClientConfiguration(baseURL: URL(string: "mailto:chef@spoonjoy.app")!, bearerToken: nil)
        )
        #expect(await sharedSession.start(recipeID: "r1") == .stopped)
        #expect(await Self.client(session).patch(
            recipeID: "r1",
            server: Self.server(),
            changes: CookSyncChanges(scaleFactor: .nan),
            mutationID: "m"
        ) == .rejected)
        #expect(await session.requests.isEmpty)
    }

    // MARK: Reconciler

    private static func reconcile(
        _ client: ScriptedCookSessionClient,
        local: CookSyncProgress,
        known: CookServerSnapshot? = nil,
        pull: Bool = true
    ) async -> CookSyncReconciliation {
        await CookSessionReconciler(client: client, mutationID: { "mutation" })
            .reconcile(recipeID: "r1", local: local, known: known, pull: pull, bounds: bounds)
    }

    @Test("nothing on the server and nothing here starts nothing")
    func reconcileNothing() async {
        let client = ScriptedCookSessionClient(read: [.state(nil)])
        let result = await Self.reconcile(client, local: .initial)
        #expect(result == CookSyncReconciliation(progress: .initial, server: nil, outcome: .synced))
        #expect(await client.calls == ["read"])
    }

    @Test("progress with no server session starts one and sends the progress")
    func reconcileStartsAndPatches() async {
        let local = Self.progress(step: 1, ingredients: ["a"])
        let started = Self.server(revision: 0)
        let patched = Self.server(revision: 1, local)
        let client = ScriptedCookSessionClient(read: [.state(nil)], start: [.state(started)], patch: [.state(patched)])
        let result = await Self.reconcile(client, local: local)
        #expect(result == CookSyncReconciliation(progress: local, server: patched, outcome: .synced))
        #expect(await client.calls == ["read", "start", "patch"])
        #expect(await client.patches.map(\.changes) == [CookSyncProgress.initial.changes(to: local)])
        #expect(await client.patches.first?.mutationID == "mutation")
        #expect(await client.patches.first?.server == started)
    }

    @Test("a stale revision replays the pending changes on top of the server's newer state")
    func reconcileConflictReplays() async {
        let base = Self.server(revision: 1, Self.progress(ingredients: ["a"]))
        let local = Self.progress(ingredients: ["a", "b"])
        let newer = Self.server(revision: 2, Self.progress(step: 2, ingredients: ["a", "c"]))
        let final = Self.server(revision: 3, Self.progress(step: 2, ingredients: ["a", "c", "b"]))
        let client = ScriptedCookSessionClient(patch: [.conflict(newer), .state(final)])
        let result = await Self.reconcile(client, local: local, known: base, pull: false)
        #expect(result.outcome == .synced)
        #expect(result.server == final)
        #expect(result.progress == final.progress)
        let patches = await client.patches
        #expect(patches.count == 2)
        #expect(patches[0].server == base)
        #expect(patches[0].changes == CookSyncChanges(checkedIngredientIDs: ["a", "b"]))
        // The second send is built from the newer state and carries only what that state lacks.
        #expect(patches[1].server == newer)
        #expect(patches[1].changes == CookSyncChanges(checkedIngredientIDs: ["a", "c", "b"]))
        #expect(await client.calls == ["patch", "patch"])
    }

    @Test("a new attempt on the server is merged against a fresh base")
    func reconcileNewAttempt() async {
        let base = Self.server(attempt: "attempt-1", revision: 4, Self.progress(step: 2, ingredients: ["a"]))
        let local = Self.progress(step: 2, ingredients: ["a", "b"])
        let newAttempt = Self.server(attempt: "attempt-2", revision: 0)
        let final = Self.server(attempt: "attempt-2", revision: 1, Self.progress(step: 2, ingredients: ["a", "b"]))
        let client = ScriptedCookSessionClient(patch: [.conflict(newAttempt), .state(final)])
        let result = await Self.reconcile(client, local: local, known: base, pull: false)
        #expect(result.server == final)
        // Against attempt-2's empty base every local check is a pending change.
        #expect(await client.patches[1].changes == CookSyncChanges(activeStepIndex: 2, checkedIngredientIDs: ["a", "b"]))
    }

    @Test("a session that is gone is started again")
    func reconcileMissingRestarts() async {
        let base = Self.server(revision: 1, Self.progress(step: 1))
        let local = Self.progress(step: 2)
        let restarted = Self.server(attempt: "attempt-2", revision: 0)
        let final = Self.server(attempt: "attempt-2", revision: 1, local)
        let client = ScriptedCookSessionClient(start: [.state(restarted)], patch: [.missing, .state(final)])
        let result = await Self.reconcile(client, local: local, known: base, pull: false)
        #expect(result == CookSyncReconciliation(progress: local, server: final, outcome: .synced))
        #expect(await client.calls == ["patch", "start", "patch"])
    }

    @Test("a server that already has this device's progress needs no send")
    func reconcileAlreadySynced() async {
        let state = Self.server(revision: 2, Self.progress(step: 1, ingredients: ["a"]))
        let client = ScriptedCookSessionClient(read: [.state(state)])
        let result = await Self.reconcile(client, local: state.progress, known: state)
        #expect(result == CookSyncReconciliation(progress: state.progress, server: state, outcome: .synced))
        #expect(await client.calls == ["read"])
    }

    @Test("reading brings in progress from another device")
    func reconcilePullsRemoteProgress() async {
        let known = Self.server(revision: 1, Self.progress(ingredients: ["a"]))
        let remote = Self.server(revision: 2, Self.progress(step: 2, ingredients: ["a", "b"]))
        let client = ScriptedCookSessionClient(read: [.state(remote)])
        let result = await Self.reconcile(client, local: known.progress, known: known)
        #expect(result == CookSyncReconciliation(progress: remote.progress, server: remote, outcome: .synced))
    }

    // This used to trim the server's progress to this device's recipe and remember the trimmed copy as the
    // server's state, which made the next exchange send the trim and erase the other device's checks. The server's
    // state is now kept as the server holds it; the app fits it to the recipe only for display.
    @Test("a refused change adopts the server's progress and remembers the server's state as it is")
    func reconcileRejectedAdopts() async {
        let remote = Self.server(revision: 3, Self.progress(step: 9, ingredients: ["a", "a", "gone"]))
        let client = ScriptedCookSessionClient(read: [.state(remote)], patch: [.rejected])
        let result = await Self.reconcile(client, local: Self.progress(step: 1), known: Self.server(revision: 3), pull: false)
        #expect(result.progress == Self.progress(step: 9, ingredients: ["a", "gone"]))
        #expect(result.progress.normalized(to: Self.bounds) == Self.progress(step: 2, ingredients: ["a"]))
        #expect(result.server == remote)
        #expect(result.outcome == .synced)
    }

    @Test("a check made on a newer version of the recipe survives this device's send")
    func reconcileKeepsChecksThisDeviceDoesNotKnow() async {
        // The web added "salt" to the recipe and checked it; this device still has the old recipe and checks "a".
        let known = Self.server(revision: 1, Self.progress(ingredients: []))
        let remote = Self.server(revision: 2, Self.progress(ingredients: ["salt"], outputs: ["o9"]))
        let accepted = Self.server(revision: 3, Self.progress(ingredients: ["salt", "a"], outputs: ["o9"]))
        let client = ScriptedCookSessionClient(read: [.state(remote)], patch: [.state(accepted)])
        let result = await Self.reconcile(client, local: Self.progress(ingredients: ["a"]), known: known)

        #expect(await client.patches.map(\.changes) == [CookSyncChanges(checkedIngredientIDs: ["salt", "a"])])
        #expect(result.server == accepted)
        #expect(result.outcome == .synced)
    }

    @Test("ids and a step this device cannot show are not read as the cook undoing them")
    func reconcileDoesNotUndoWhatThisDeviceCannotShow() async {
        // The server is on step 5 of the newer recipe with "salt" checked. This device has three steps, so it shows
        // step 3 (index 2) and no salt. The cook here checks "b".
        let known = Self.server(revision: 4, Self.progress(step: 5, ingredients: ["salt"]))
        let shown = Self.progress(step: 2, ingredients: ["b"])
        let accepted = Self.server(revision: 5, Self.progress(step: 5, ingredients: ["salt", "b"]))
        let client = ScriptedCookSessionClient(patch: [.state(accepted)])
        let result = await Self.reconcile(client, local: shown, known: known, pull: false)

        #expect(await client.patches.map(\.changes) == [CookSyncChanges(checkedIngredientIDs: ["salt", "b"])])
        #expect(result.server == accepted)

        // Moving to another step here is a real change and is sent, fitted to this device's recipe.
        let moved = ScriptedCookSessionClient(patch: [.state(Self.server(revision: 5, Self.progress(step: 1, ingredients: ["salt"])))])
        _ = await Self.reconcile(moved, local: Self.progress(step: 1), known: known, pull: false)
        #expect(await moved.patches.map(\.changes) == [CookSyncChanges(activeStepIndex: 1)])
    }

    @Test("when the server refuses ids this device kept, the change is sent again fitted to this device's recipe")
    func reconcileRetriesFittedWhenKeptIDsAreRefused() async {
        // The web checked "pepper", then the recipe was edited: pepper removed. The server still holds the pepper
        // check but refuses any list that names it. This device has the edited recipe and checks "a".
        let known = Self.server(revision: 2, Self.progress(step: 7, ingredients: ["pepper"]))
        let accepted = Self.server(revision: 3, Self.progress(step: 2, ingredients: ["a"]))
        let client = ScriptedCookSessionClient(patch: [.rejected, .state(accepted)])
        let result = await Self.reconcile(client, local: Self.progress(step: 2, ingredients: ["a"]), known: known, pull: false)

        #expect(await client.patches.map(\.changes) == [
            CookSyncChanges(checkedIngredientIDs: ["pepper", "a"]),
            CookSyncChanges(activeStepIndex: 2, checkedIngredientIDs: ["a"])
        ])
        #expect(result == CookSyncReconciliation(progress: accepted.progress, server: accepted, outcome: .synced))

        // Refused again, fitted: the device shows the server's progress, as before.
        let refused = ScriptedCookSessionClient(read: [.state(known)], patch: [.rejected, .rejected])
        let adopted = await Self.reconcile(refused, local: Self.progress(step: 2, ingredients: ["a"]), known: known, pull: false)
        #expect(await refused.calls == ["patch", "patch", "read"])
        #expect(adopted.server == known)
    }

    @Test("only this device's own changes are fitted to its recipe")
    func normalizingKeepsWhatTheServerHolds() {
        let server = Self.progress(step: 7, scale: 80, ingredients: ["salt"], outputs: ["o9"])
        let kept = Self.progress(step: 7, scale: 80, ingredients: ["salt", "a", "zzz", "a"], outputs: ["o9", "x"])
            .normalized(to: Self.bounds, keeping: server)
        #expect(kept == Self.progress(step: 7, scale: 80, ingredients: ["salt", "a"], outputs: ["o9"]))
        let changed = Self.progress(step: 9, scale: 99).normalized(to: Self.bounds, keeping: server)
        #expect(changed == Self.progress(step: 2, scale: 50))

        let restored = Self.progress(step: 2, ingredients: ["a"]).restoringUnknown(from: server, bounds: Self.bounds)
        #expect(restored == Self.progress(step: 7, ingredients: ["a", "salt"], outputs: ["o9"]))
        #expect(Self.progress(step: 1).restoringUnknown(from: server, bounds: Self.bounds).activeStepIndex == 1)
        #expect(Self.progress(step: 0).restoringUnknown(from: Self.progress(step: -3), bounds: Self.bounds).activeStepIndex == -3)
        #expect(Self.progress(step: 1, ingredients: ["a"]).restoringUnknown(from: Self.progress(step: 1, ingredients: ["b"]), bounds: Self.bounds) == Self.progress(step: 1, ingredients: ["a"]))
    }

    @Test("a refused change with no session on the server falls back to the defaults")
    func reconcileRejectedWithoutSession() async {
        let client = ScriptedCookSessionClient(read: [.state(nil)], patch: [.rejected])
        let result = await Self.reconcile(client, local: Self.progress(step: 1), known: Self.server(), pull: false)
        #expect(result == CookSyncReconciliation(progress: .initial, server: nil, outcome: .synced))
    }

    @Test("a refused change whose follow-up read fails keeps the device's progress")
    func reconcileRejectedReadFails() async {
        let local = Self.progress(step: 1)
        let known = Self.server()
        let client = ScriptedCookSessionClient(read: [.transient(retryAfterSeconds: nil)], patch: [.rejected])
        let result = await Self.reconcile(client, local: local, known: known, pull: false)
        #expect(result == CookSyncReconciliation(progress: local, server: known, outcome: .retryLater))
    }

    @Test("failures keep the device's progress and say what to do next")
    func reconcileFailures() async {
        let local = Self.progress(step: 1)
        let known = Self.server(revision: 1)
        let cases: [(CookSyncResult, CookSyncOutcome)] = [
            (.transient(retryAfterSeconds: 3), .retryLater),
            (.unauthenticated, .signedOut),
            (.stopped, .off),
            (.missing, .off),
            (.rejected, .off),
            (.conflict(known), .off)
        ]
        for (answer, outcome) in cases {
            // Failing the read.
            let readFails = await Self.reconcile(ScriptedCookSessionClient(read: [answer]), local: local, known: known)
            #expect(readFails == CookSyncReconciliation(progress: local, server: known, outcome: outcome))
            // Failing the start.
            let startFails = await Self.reconcile(
                ScriptedCookSessionClient(read: [.state(nil)], start: [answer]),
                local: local,
                known: known
            )
            #expect(startFails == CookSyncReconciliation(progress: local, server: known, outcome: outcome))
            // Failing the send: answers that have their own handling are covered by the tests above.
            switch answer {
            case .missing, .rejected, .conflict:
                continue
            default:
                let patchFails = await Self.reconcile(
                    ScriptedCookSessionClient(patch: [answer]),
                    local: local,
                    known: known,
                    pull: false
                )
                #expect(patchFails == CookSyncReconciliation(progress: local, server: known, outcome: outcome))
            }
        }
        // A start that answers "no session" cannot be used either.
        let nullStart = await Self.reconcile(
            ScriptedCookSessionClient(read: [.state(nil)], start: [.state(nil)]),
            local: local
        )
        #expect(nullStart == CookSyncReconciliation(progress: local, server: nil, outcome: .off))
    }

    @Test("a server that keeps moving ends the exchange after four rounds")
    func reconcileGivesUpAfterFourRounds() async {
        let known = Self.server(revision: 0)
        let moving = (1...4).map { CookSyncResult.conflict(Self.server(revision: $0)) }
        let client = ScriptedCookSessionClient(patch: moving)
        let result = await Self.reconcile(client, local: Self.progress(step: 1), known: known, pull: false)
        #expect(result == CookSyncReconciliation(progress: Self.progress(step: 1), server: known, outcome: .retryLater))
        #expect(await client.patches.count == CookSessionReconciler.maxRounds)
    }

    @Test("the default mutation id is a fresh lowercase UUID")
    func defaultMutationID() async {
        let client = ScriptedCookSessionClient(patch: [.state(Self.server(revision: 1, Self.progress(step: 1)))])
        _ = await CookSessionReconciler(client: client).reconcile(
            recipeID: "r1",
            local: Self.progress(step: 1),
            known: Self.server(),
            pull: false,
            bounds: Self.bounds
        )
        let id = await client.patches.first?.mutationID ?? ""
        #expect(UUID(uuidString: id) != nil)
        #expect(id == id.lowercased())
    }

    // MARK: Cook mode progress mapping

    @Test("cook mode progress maps onto the server's shape and back, keeping completed steps local")
    func progressMapping() throws {
        let recipe = NativeLiveStoreCookFixtures.recipe
        var progress = CookModeProgress.starting(recipe: recipe, startedAt: "2026-10-05T00:00:00Z")
        progress = try progress.markingStepCompleted("step_1", updatedAt: "t1")
        progress = progress.advancing()
        progress = try progress.togglingIngredient(id: "ing_a", checked: true, updatedAt: "t2")
        #expect(progress.syncProgress == CookSyncProgress(
            activeStepIndex: 1, activeStepID: "step_2", scaleFactor: 1, checkedIngredientIDs: ["ing_a"], checkedStepOutputIDs: []
        ))
        #expect(progress.syncBounds == CookSyncBounds(stepIDs: ["step_1", "step_2"], ingredientIDs: ["ing_a", "ing_b"], stepOutputIDs: []))

        let applied = progress.applyingSyncProgress(Self.progress(step: 0, scale: 2, ingredients: ["ing_b"]), updatedAt: "t3")
        #expect(applied.activeStepIndex == 0)
        #expect(applied.scaleFactor == 2)
        #expect(applied.checkedIngredientIDs == ["ing_b"])
        #expect(applied.completedStepIDs == ["step_1"])
        #expect(applied.updatedAt == "t3")

        // The server's index is in the recipe as the server holds it; its step id finds the step here.
        let byID = progress.applyingSyncProgress(
            CookSyncProgress(activeStepIndex: 2, activeStepID: "step_1", scaleFactor: 1, checkedIngredientIDs: [], checkedStepOutputIDs: []),
            updatedAt: "t4"
        )
        #expect(byID.activeStepIndex == 0)
    }

    @Test("a finished cook goes to the server as cleared, and turning back a step carries on with it")
    func finishedCookClearsTheServer() throws {
        let recipe = NativeLiveStoreCookFixtures.recipe
        let cooking = try CookModeProgress.starting(recipe: recipe, startedAt: "t0")
            .togglingIngredient(id: "ing_a", checked: true, updatedAt: "t1")
            .settingScaleFactor(2, updatedAt: "t1")
            .selectingStep(id: "step_2", updatedAt: "t2")
        // Marking the last step done, which older versions used for Finish cooking, ends nothing.
        let marked = try cooking.markingStepCompleted("step_2", updatedAt: "t3")
        #expect(!marked.isFinished)
        #expect(marked.syncProgress == cooking.syncProgress)

        let finished = cooking.finishing(at: "t3")
        #expect(finished.isFinished)
        #expect(finished.completedStepIDs == ["step_2"])
        // The server hears the first step and no checks; the scale stays as it was.
        #expect(cooking.syncProgress.changes(to: finished.syncProgress) == CookSyncChanges(
            activeStepIndex: 0, activeStepID: "step_1", checkedIngredientIDs: []
        ))
        // It survives being saved and read against a recipe whose steps have changed since.
        #expect(try CookModeProgress.restore(from: finished.snapshot()) == finished)
        #expect(try CookModeProgress.restore(from: finished.snapshot(), recipe: recipe).isFinished)

        // Until the next cook the checks stay, so turning back, or Keep cooking, brings the cook back whole. Reaching the
        // last step again finishes nothing.
        let resumed = try finished.selectingStep(id: "step_1", updatedAt: "t4")
        #expect(!resumed.isFinished)
        #expect(resumed.syncProgress.checkedIngredientIDs == ["ing_a"])
        #expect(try !resumed.selectingStep(id: "step_2", updatedAt: "t5").isFinished)
        #expect(try finished.selectingStep(id: "step_2", updatedAt: "t4").isFinished)
        #expect(finished.keepingCooking(updatedAt: "t4").syncProgress == cooking.syncProgress)

        // The recipe page reads a finished cook as a new one at the same scale.
        let next = CookModeProgress.current(for: recipe, saved: finished, startedAt: "t5")
        #expect(next == finished.startingOver(at: "t5"))
        #expect(next.scaleFactor == 2)
        #expect(!next.hasStarted)
        #expect(CookModeProgress.current(for: recipe, saved: cooking, startedAt: "t5") == cooking)
    }

    @Test("a cook another device finished starts over here, and so does a finished one another device cooks again")
    func remoteFinishStartsOver() throws {
        let recipe = NativeLiveStoreCookFixtures.recipe
        let cooking = try CookModeProgress.starting(recipe: recipe, startedAt: "t0")
            .togglingIngredient(id: "ing_a", checked: true, updatedAt: "t1")
            .markingStepCompleted("step_1", updatedAt: "t1")
            .selectingStep(id: "step_2", updatedAt: "t2")
        let over = cooking.applyingSyncProgress(Self.progress(step: 0), updatedAt: "t3")
        #expect(over == cooking.startingOver(at: "t3"))
        #expect(!over.hasStarted)

        // Another device's cook replaces a finished one, and its last step is not a finish.
        let again = cooking.finishing(at: "t3").applyingSyncProgress(Self.progress(step: 1), updatedAt: "t4")
        #expect(again.activeStepIndex == 1)
        #expect(again.startedAt == "t4")
        #expect(again.completedStepIDs.isEmpty)
        #expect(!again.isFinished)
        #expect(again.hasStarted, "a cook under way elsewhere is on Cooking now, not cleared")

        // Another device cleared the checks: the step stays, and everything else about that cook goes.
        let cleared = cooking.rememberingAutoStarted(["step_1"]).applyingSyncProgress(Self.progress(step: 1, scale: 2), updatedAt: "t3")
        #expect(cleared.activeStepIndex == 1 && cleared.scaleFactor == 2 && cleared.startedAt == "t3")
        #expect(cleared.completedStepIDs.isEmpty && cleared.autoStartedStepIDs.isEmpty)
        #expect(!cleared.hasStarted)

        // Cleared there, then turned to another step: a cook under way again.
        let carriedOn = try cooking.selectingStep(id: "step_1", updatedAt: "t3").applyingSyncProgress(Self.progress(step: 1), updatedAt: "t4")
        #expect(carriedOn.hasStarted && carriedOn.completedStepIDs.isEmpty)

        // The last check taken off by hand in another window of this device keeps the steps done.
        let unchecked = cooking.applyingSyncProgress(Self.progress(step: 1), updatedAt: "t3", cleared: false)
        #expect(unchecked.completedStepIDs == ["step_1"] && unchecked.hasStarted)

        // A scale picked elsewhere keeps the steps done on a cook that has checked nothing yet.
        let done = try CookModeProgress.starting(recipe: recipe, startedAt: "t0").markingStepCompleted("step_1", updatedAt: "t1")
        #expect(done.applyingSyncProgress(Self.progress(step: 0, scale: 2), updatedAt: "t2").completedStepIDs == ["step_1"])
    }

    // MARK: Finish cooking and other devices

    private static let ended = "2026-12-25T18:00:00Z"
    private static let before = "2026-12-25T17:59:00.000Z"
    private static let after = "2026-12-25T18:30:00.000Z"

    private static func written(_ updatedAt: String?, revision: Int, _ progress: CookSyncProgress) -> CookServerSnapshot {
        CookServerSnapshot(attemptID: "attempt-1", revision: revision, progress: progress, updatedAt: updatedAt)
    }

    private static func reconcileEnd(
        _ client: ScriptedCookSessionClient,
        local: CookSyncProgress = .initial,
        known: CookServerSnapshot?
    ) async -> CookSyncReconciliation {
        await CookSessionReconciler(client: client, mutationID: { "mutation" })
            .reconcile(recipeID: "r1", local: local, known: known, endedAt: ended, pull: false, bounds: bounds)
    }

    @Test("a finish clears checks another device made before it, and ids this recipe no longer has")
    func finishClearsWhatCameBefore() async {
        let known = Self.written(Self.before, revision: 1, Self.progress(step: 2, ingredients: ["a"]))
        let remote = Self.written(Self.before, revision: 2, Self.progress(step: 2, ingredients: ["a", "b", "gone"]))
        let cleared = Self.written(Self.after, revision: 3, .initial)
        let client = ScriptedCookSessionClient(patch: [.conflict(remote), .state(cleared)])
        let result = await Self.reconcileEnd(client, known: known)
        #expect(result.server == cleared)
        #expect(!result.progress.holdsACook)
        #expect(result.outcome == .synced)
        #expect(await client.patches.last?.changes.checkedIngredientIDs == [])
        #expect(await client.patches.last?.changes.activeStepIndex == 0)
    }

    @Test("a finish never clears a cook another device started after it, or one with no time")
    func finishLeavesALaterCook() async {
        let known = Self.written(Self.before, revision: 1, Self.progress(step: 2, scale: 2, ingredients: ["a"]))
        for updatedAt in [Self.after, nil] {
            let live = Self.written(updatedAt, revision: 5, Self.progress(step: 1, ingredients: ["a", "b"]))
            let client = ScriptedCookSessionClient(patch: [.conflict(live)])
            let result = await Self.reconcileEnd(client, local: Self.progress(scale: 2), known: known)
            #expect(result == CookSyncReconciliation(progress: live.progress, server: live, outcome: .synced))
            #expect(await client.patches.count == 1)
        }
    }

    @Test("a finish leaves another session alone, however old its last write")
    func finishLeavesAnotherSession() async {
        let known = Self.written(Self.before, revision: 1, Self.progress(step: 2, ingredients: ["a"]))
        let other = CookServerSnapshot(attemptID: "attempt-2", revision: 1, progress: Self.progress(step: 1, ingredients: ["b"]), updatedAt: Self.before)
        let client = ScriptedCookSessionClient(patch: [.conflict(other)])
        let result = await Self.reconcileEnd(client, known: known)
        #expect(result == CookSyncReconciliation(progress: other.progress, server: other, outcome: .synced))
    }

    @Test("a finish names no step the server's recipe may have lost, and waits when it is refused")
    func finishFitsAnEditedRecipe() async {
        let known = Self.written(Self.before, revision: 1, Self.step(2, "serve", ingredients: ["a"]))
        let client = ScriptedCookSessionClient(patch: [.rejected])
        let result = await Self.reconcileEnd(client, local: Self.step(0, "zest"), known: known)
        #expect(await client.patches.first?.changes == CookSyncChanges(activeStepIndex: 0, checkedIngredientIDs: []))
        // Reading the server's progress back would undo the finish.
        #expect(await client.calls == ["patch"])
        #expect(result == CookSyncReconciliation(progress: Self.step(0, "zest"), server: known, outcome: .off))
    }

    @Test("a cook begun here after an unsent finish replaces the finished one, and joins a later one")
    func nextCookAfterAnUnsentFinish() async {
        let known = Self.written(Self.before, revision: 1, Self.progress(step: 2, ingredients: ["a"]))
        let next = Self.progress(ingredients: ["c"])
        let alone = ScriptedCookSessionClient(patch: [.state(Self.written(Self.after, revision: 2, next))])
        let replaced = await Self.reconcileEnd(alone, local: next, known: known)
        #expect(replaced.progress.isSame(as: next))
        #expect(await alone.patches.first?.changes.checkedIngredientIDs == ["c"])

        let live = Self.written(Self.after, revision: 5, Self.progress(step: 1, ingredients: ["b"]))
        let both = Self.progress(step: 1, ingredients: ["b", "c"])
        let shared = ScriptedCookSessionClient(patch: [.conflict(live), .state(Self.written(Self.after, revision: 6, both))])
        let joined = await Self.reconcileEnd(shared, local: next, known: known)
        #expect(joined.progress.isSame(as: both))
    }

    @Test("a cook that began and ended offline starts nothing on the server")
    func finishedOfflineStartsNothing() async {
        let client = ScriptedCookSessionClient(read: [.state(nil)])
        let result = await Self.reconcileEnd(client, local: Self.progress(scale: 2), known: nil)
        #expect(result == CookSyncReconciliation(progress: Self.progress(scale: 2), server: nil, outcome: .synced))
        #expect(await client.calls == ["read"])
    }

    @Test("a finish waits for the server to hear it, and carrying on takes it back")
    func finishWaitsForTheServer() throws {
        let cooking = try CookModeProgress(recipeID: "r1", stepIDs: ["s1", "s2"], startedAt: "t0").selectingStep(id: "s2", updatedAt: "t1")
        let base = NativeAppSnapshot.bootstrap(shoppingList: nil, savedAt: "t0").updatingCookProgress(cooking, savedAt: "t1")
        #expect(base.cookEndsByRecipeID.isEmpty)
        let finished = base.updatingCookProgress(cooking.finishing(at: "t2"), savedAt: "t2")
        #expect(finished.cookEndsByRecipeID == ["r1": "t2"])
        #expect(try JSONDecoder().decode(NativeAppSnapshot.self, from: JSONEncoder().encode(finished)) == finished)

        #expect(finished.updatingCookProgress(cooking.keepingCooking(updatedAt: "t3"), savedAt: "t3").cookEndsByRecipeID.isEmpty)
        let next = finished.updatingCookProgress(cooking.startingOver(at: "t3"), savedAt: "t3")
        #expect(next.cookEndsByRecipeID == ["r1": "t2"])

        func heard(_ end: String?) -> [String: String] {
            finished.updatingCookSync(progress: nil, server: nil, heardEnd: end, recipeID: "r1", savedAt: "t4").cookEndsByRecipeID
        }
        #expect(heard("t2").isEmpty)
        #expect(heard("t1") == ["r1": "t2"])
        // Once heard, another change to the finished cook does not send it again.
        let told = finished.updatingCookSync(progress: nil, server: nil, heardEnd: "t2", recipeID: "r1", savedAt: "t4")
        #expect(told.updatingCookProgress(cooking.finishing(at: "t2").settingScaleFactor(2, updatedAt: "t5"), savedAt: "t5").cookEndsByRecipeID.isEmpty)
    }

    @Test("app snapshots remember the server state and still open without it")
    func snapshotPersistence() throws {
        let progress = CookModeProgress(recipeID: "r1", stepIDs: ["s1"], startedAt: "t0")
        let base = NativeAppSnapshot.bootstrap(shoppingList: nil, savedAt: "t0")
        let server = Self.server(revision: 2, Self.progress(ingredients: ["a"]))
        let updated = base.updatingCookSync(progress: progress, server: server, recipeID: "r1", savedAt: "t1")
        #expect(updated.cookSessionServerByRecipeID["r1"] == server)
        #expect(updated.cookProgress(for: "r1") == progress)
        let reopened = try JSONDecoder().decode(NativeAppSnapshot.self, from: JSONEncoder().encode(updated))
        #expect(reopened == updated)
        #expect(updated.updatingCookSync(progress: nil, server: nil, recipeID: "r1", savedAt: "t2").cookSessionServerByRecipeID["r1"] == nil)
        // An app snapshot saved before cook sync existed has no server state.
        var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any])
        legacy.removeValue(forKey: "cookSessionServerByRecipeID")
        let decoded = try JSONDecoder().decode(NativeAppSnapshot.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(decoded.cookSessionServerByRecipeID.isEmpty)
    }
}

enum NativeLiveStoreCookFixtures {
    static let recipe = Recipe.cookSyncFixture(id: "recipe_cook_sync")
}

actor ScriptedCookURLSession: URLSessionPerforming {
    enum Response {
        case json(Int, String, retryAfter: String? = nil)
        case nonHTTP
        case failure(URLError)
    }

    private var responses: [Response]
    private(set) var requests: [URLRequest] = []

    init(responses: [Response]) {
        self.responses = responses
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        switch responses.removeFirst() {
        case .json(let status, let body, let retryAfter):
            var headers = ["Content-Type": "application/json"]
            if let retryAfter {
                headers["Retry-After"] = retryAfter
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
            return (Data(body.utf8), response)
        case .nonHTTP:
            return (Data(), URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil))
        case .failure(let error):
            throw error
        }
    }
}

actor ScriptedCookSessionClient: CookSessionClient {
    struct Patch: Equatable {
        let server: CookServerSnapshot
        let changes: CookSyncChanges
        let mutationID: String
    }

    private var reads: [CookSyncResult]
    private var starts: [CookSyncResult]
    private var patchResults: [CookSyncResult]
    private(set) var calls: [String] = []
    private(set) var patches: [Patch] = []

    init(read: [CookSyncResult] = [], start: [CookSyncResult] = [], patch: [CookSyncResult] = []) {
        reads = read
        starts = start
        patchResults = patch
    }

    func read(recipeID _: String) async -> CookSyncResult {
        calls.append("read")
        // A call nothing scripted answers stops the exchange; tests assert on `calls` and `patches`.
        return reads.isEmpty ? .stopped : reads.removeFirst()
    }

    func start(recipeID _: String) async -> CookSyncResult {
        calls.append("start")
        // A call nothing scripted answers stops the exchange; tests assert on `calls` and `patches`.
        return starts.isEmpty ? .stopped : starts.removeFirst()
    }

    func patch(recipeID _: String, server: CookServerSnapshot, changes: CookSyncChanges, mutationID: String) async -> CookSyncResult {
        calls.append("patch")
        patches.append(Patch(server: server, changes: changes, mutationID: mutationID))
        // A call nothing scripted answers stops the exchange; tests assert on `calls` and `patches`.
        return patchResults.isEmpty ? .stopped : patchResults.removeFirst()
    }
}

extension Recipe {
    /// A two-step recipe with two ingredients, for cook sync tests.
    static func cookSyncFixture(id: String) -> Recipe {
        let canonicalURL = URL(string: "https://spoonjoy.app/recipes/\(id)")!
        return Recipe(
            id: id,
            title: "Cook Sync Soup",
            description: "Sync across devices.",
            servings: "2",
            chef: ChefSummary(id: "chef_ari", username: "ari"),
            coverImageURL: nil,
            coverProvenanceLabel: nil,
            coverSourceType: nil,
            coverVariant: nil,
            href: "/recipes/\(id)",
            canonicalURL: canonicalURL,
            attribution: RecipeAttribution(
                creditText: "By ari",
                canonicalURL: canonicalURL,
                sourceURLRaw: nil,
                sourceHost: nil,
                sourceRecipe: nil
            ),
            createdAt: "2026-10-05T00:00:00.000Z",
            updatedAt: "2026-10-05T00:00:00.000Z",
            steps: [
                RecipeStep(
                    id: "step_1",
                    stepNum: 1,
                    stepTitle: "Chop",
                    description: "Chop.",
                    duration: 5,
                    ingredients: [RecipeIngredient(id: "ing_a", name: "onion", quantity: 1, unit: "each")]
                ),
                RecipeStep(
                    id: "step_2",
                    stepNum: 2,
                    stepTitle: "Simmer",
                    description: "Simmer.",
                    duration: 20,
                    ingredients: [RecipeIngredient(id: "ing_b", name: "stock", quantity: 2, unit: "cup")]
                )
            ],
            cookbooks: [],
            recentSpoons: []
        )
    }
}
