import Foundation
import SpoonjoyCore

/// A Spoonjoy API in the test process, behind the production clients' own `URLSessionPerforming` seam: the app builds
/// the same requests and decodes the same envelopes it would against spoonjoy.app, and nothing leaves the process, so
/// `ReinsNetworkGuard` never sees it. It records every request, so a journey can assert what was sent.
///
/// It serves what the recipe journeys need: the public recipe list (Everyone), a public recipe, search over the recipes by title and
/// ingredient, the sync feed (empty, for the signed-in kitchen), tags, categories and tools, and recipe edits, which it applies only to the version
/// they were based on and otherwise answers `409 edit_conflict` with its own version, as the real server does.
/// It also keeps each account's recipe layout.
/// It also keeps the cook's Saved, as `GET`, `PUT` and `DELETE /api/v1/saved-recipes` do, unless `hasSaved` is false:
/// then it answers those 404, as a self-hosted server from before Saved had an API.
/// It keeps the cook's households too (`SpoonjoyFakeHouseholds`), though not what is on their lists.
/// Any other request is answered 404 and recorded under `unexpected`.
public actor SpoonjoyFakeAPI: URLSessionPerforming {
    public struct Request: Sendable, Equatable {
        public let method: String
        public let path: String
        public let query: [String: String]
        public let body: Data?
        /// The account whose token it carried.
        public let accountID: String?
        /// Whether it carried an account's token.
        public var isAuthorized: Bool { accountID != nil }

        /// The JSON body, decoded.
        public var json: [String: Any]? {
            body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
    }

    /// The fields of a recipe a recipe edit changes, as the server holds them.
    public struct RecipeVersion: Sendable, Equatable {
        public var title: String
        public var description: String?
        public var servings: String?
        public var updatedAt: String
    }

    private var recipes: [Recipe]
    private var versions: [String: RecipeVersion]
    private let accountID: String
    /// Other cooks' accounts, by their access token. Any other token is `accountID`'s.
    private let otherAccounts: [String: String]
    private var savedIDs: [String]
    private var deletedIDs: Set<String> = []
    private let cookbooksOfRecipe: [String: [String]]
    private var hasSaved: Bool
    private var revision = 0
    /// Recipes the server won't show the reader: deleted, or private. It answers 404 for both.
    private var hidden: Set<String> = []
    /// One account's layout choices, and when each was last changed.
    private struct Layout {
        var choices = ["miseEnPlace": true, "stepAmounts": true, "notes": true, "largeText": false]
        var madeAt: [String: Double] = [:]
    }
    private var layouts: [String: Layout] = [:]
    private let now: @Sendable () -> Date
    private var isOffline = false
    private var isSyncFailing = false
    private var organizers: [Organizer] = []
    private var organized: [String: [String]] = [:]
    private var households: SpoonjoyFakeHouseholds
    private var duringNextHouseholdChange: (@MainActor @Sendable () -> Void)?
    /// A name the server turns down, as it does an objectionable one.
    public static let refusedOrganizerName = "refused"
    public private(set) var requests: [Request] = []
    public private(set) var unexpected: [Request] = []

    /// `saved` are the recipes kept in Saved, last saved first; `inCookbooks` names the cookbooks holding others.
    /// `now` is the server's clock; give it the app's when a journey lets time pass.
    public init(
        recipes: [Recipe],
        accountID: String = SpoonjoyFixtureKitchen.accountID,
        otherAccounts: [String: String] = [:],
        saved: [String] = [],
        inCookbooks: [String: [String]] = [:],
        hasSaved: Bool = true,
        now: @escaping @Sendable () -> Date = SpoonjoyReinsFixtures().now
    ) {
        self.now = now
        self.recipes = recipes
        savedIDs = saved
        cookbooksOfRecipe = inCookbooks
        self.hasSaved = hasSaved
        self.accountID = accountID
        self.otherAccounts = otherAccounts
        households = SpoonjoyFakeHouseholds(accountID: accountID)
        versions = Dictionary(uniqueKeysWithValues: recipes.map {
            ($0.id, RecipeVersion(title: $0.title, description: $0.description, servings: $0.servings, updatedAt: $0.updatedAt))
        })
    }

    /// The recipe as the server holds it now.
    public func version(of recipeID: String) -> RecipeVersion? {
        versions[recipeID]
    }

    /// Another device renames the recipe: the server's version moves on, and an edit based on the old one conflicts.
    public func rename(_ recipeID: String, to title: String) {
        guard var version = versions[recipeID] else {
            return
        }
        version.title = title
        version.updatedAt = nextUpdatedAt()
        versions[recipeID] = version
    }

    public func hide(_ recipeID: String) {
        hidden.insert(recipeID)
    }

    /// The layout choices on the account.
    public var recipeLayout: [String: Bool] { layouts[accountID, default: Layout()].choices }

    /// Another device, or the website, changes a layout choice.
    public func chooseLayout(_ choice: String, _ on: Bool) {
        layouts[accountID, default: Layout()].choices[choice] = on
        layouts[accountID, default: Layout()].madeAt[choice] = now().timeIntervalSince1970
    }

    /// While true, every request fails as it does with no connection.
    public func setOffline(_ offline: Bool) {
        isOffline = offline
    }

    /// While true, the account's sync is answered 503.
    public func setSyncFailing(_ failing: Bool) {
        isSyncFailing = failing
    }

    /// What a recipe carries on the server, by name.
    public func organizerNames(on recipeID: String) -> [String] {
        kitchenOrganizers.organizers(on: recipeID).map(\.name)
    }

    /// Another device renames a tag, category or tool: it keeps its id.
    public func renameOrganizer(_ kind: OrganizerKind, from name: String, to newName: String) {
        organizers = organizers.map { organizer in
            organizer.kind == kind && organizer.name == name
                ? Organizer(id: organizer.id, kind: kind, name: newName, slug: OrganizerName.slug(newName))
                : organizer
        }
    }

    /// What the households are called, first started first.
    public var householdNames: [String] {
        households.homes.map(\.name)
    }

    /// Someone opens the household's invite link and joins as what it lets them in as.
    public func join(_ household: String, as username: String) {
        households.join(household, as: username)
    }

    /// Another owner renames the household.
    public func renameHousehold(_ name: String, to newName: String) {
        households.rename(name, to: newName)
    }

    /// Another owner takes the cook out of the household.
    public func takeCookOut(of household: String) {
        households.takeCookOut(of: household)
    }

    /// The next household change is made, but its answer never arrives.
    public func loseNextHouseholdAnswer() {
        households.loseNextAnswer()
    }

    /// What the cook does while the next household change waits for its answer.
    public func duringNextHouseholdChange(_ act: @escaping @MainActor @Sendable () -> Void) {
        duringNextHouseholdChange = act
    }

    private var kitchenOrganizers: KitchenOrganizers {
        KitchenOrganizers(
            version: "v\(organizers.map { "\($0.id)\($0.slug)" }.joined())\(organized.keys.sorted().map { "\($0)\(recipeOrganizerVersion($0))" }.joined())",
            organizers: organizers,
            recipes: organized.filter { !$0.value.isEmpty }.keys.sorted().map { .init(recipeID: $0, version: recipeOrganizerVersion($0), organizerIDs: organized[$0] ?? []) }
        )
    }

    private func recipeOrganizerVersion(_ recipeID: String) -> String {
        let ids = organized[recipeID] ?? []
        return ids.isEmpty ? "none" : ids.sorted().joined(separator: "+")
    }

    private func organize(_ url: URL, recipeID: String, body: [String: Any]) throws -> (Data, URLResponse) {
        func refuse(_ status: Int, _ code: String, _ message: String) throws -> (Data, URLResponse) {
            try respond(url, status, ["ok": false, "requestId": "req_fake_organize", "error": ["code": code, "message": message, "status": status]])
        }
        if let base = body["baseVersion"] as? String, base != recipeOrganizerVersion(recipeID) {
            return try refuse(409, "edit_conflict", "The recipe's organizers changed; nothing was updated")
        }
        let sent = [(OrganizerKind.tag, "tags"), (.category, "categories"), (.tool, "tools")].compactMap { kind, key in (body[key] as? [String]).map { (kind, $0) } }
        if sent.contains(where: { $0.1.contains(Self.refusedOrganizerName) }) {
            return try refuse(400, "validation_error", "That name isn't allowed.")
        }
        for (kind, names) in sent {
            let kept = (organized[recipeID] ?? []).filter { id in organizers.first { $0.id == id }?.kind != kind }
            organized[recipeID] = kept + names.map { name in
                let slug = OrganizerName.slug(name)
                if let existing = organizers.first(where: { $0.kind == kind && $0.slug == slug }) { return existing.id }
                organizers.append(Organizer(id: "org_\(organizers.count + 1)", kind: kind, name: name, slug: slug))
                return "org_\(organizers.count)"
            }
        }
        return try ok(url, ["organizers": [Any]()])
    }

    /// The server is put back to a version from before Saved had an API.
    public func removeSaved() {
        hasSaved = false
    }

    /// A recipe's cook deletes it.
    public func delete(_ recipeID: String) {
        deletedIDs.insert(recipeID)
        savedIDs.removeAll { $0 == recipeID }
    }

    /// The recipes kept in Saved, last saved first.
    public var saved: [String] {
        savedIDs
    }

    /// Another device keeps a recipe in Saved.
    public func keepInSaved(_ recipeID: String) {
        savedIDs = [recipeID] + savedIDs.filter { $0 != recipeID }
    }

    public func requests(_ method: String, _ path: String) -> [Request] {
        requests.filter { $0.method == method && $0.path == path }
    }

    public nonisolated func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        if request.httpMethod != "GET", request.url?.path.hasPrefix("/api/v1/households") == true, let act = await takeHouseholdInterlude() {
            await act()
        }
        return try await answer(request)
    }

    private func takeHouseholdInterlude() -> (@MainActor @Sendable () -> Void)? {
        defer { duringNextHouseholdChange = nil }
        return duringNextHouseholdChange
    }

    private func answer(_ urlRequest: URLRequest) throws -> (Data, URLResponse) {
        let url = urlRequest.url ?? URL(string: "https://spoonjoy.app/")!
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, last in last })
        let request = Request(method: urlRequest.httpMethod ?? "GET", path: url.path, query: query, body: urlRequest.httpBody, accountID: account(of: urlRequest))
        if isOffline {
            throw URLError(.notConnectedToInternet)
        }
        requests.append(request)
        let parts = url.path.split(separator: "/").map(String.init)

        if request.method == "PATCH", parts.count == 4, parts[0...2] == ["api", "v1", "recipes"], versions[parts[3]] != nil {
            return try edit(url, recipeID: parts[3], body: request.json ?? [:])
        }
        if request.method == "GET", parts.count == 4, parts[0...2] == ["api", "v1", "recipes"] {
            guard let recipe = recipes.first(where: { $0.id == parts[3] }), !hidden.contains(recipe.id) else {
                return try respond(url, 404, ["ok": false, "requestId": "req_fake_404", "error": ["code": "not_found", "message": "Recipe not found", "status": 404]])
            }
            return try ok(url, ["recipe": JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe))])
        }
        if request.method == "PUT", parts.count == 5, parts[0...2] == ["api", "v1", "recipes"], parts[4] == "organizers", versions[parts[3]] != nil {
            return try organize(url, recipeID: parts[3], body: request.json ?? [:])
        }
        if hasSaved, parts.starts(with: ["api", "v1", "saved-recipes"]) {
            return try answerSaved(url, request: request, recipeID: parts.count == 4 ? parts[3] : nil)
        }
        if parts.starts(with: ["api", "v1", "households"]) {
            switch households.answer(request.method, Array(parts.dropFirst(3)), query: query, body: request.json ?? [:]) {
            case .answered(let data):
                return try ok(url, data)
            case .refused(let status, let code, let message, let details):
                return try respond(url, status, ["ok": false, "requestId": "req_fake_household", "error": ["code": code, "message": message, "status": status, "details": details] as [String: Any]])
            case .lost:
                throw URLError(.timedOut)
            case .unknown:
                break
            }
        }
        switch (request.method, parts) {
        case ("GET", ["api", "v1", "me", "sync"]) where isSyncFailing:
            return try respond(url, 503, ["ok": false, "requestId": "req_fake_503", "error": ["code": "unavailable", "message": "Try later", "status": 503]])
        case ("GET", ["api", "v1", "organizers"]):
            let now = kitchenOrganizers
            guard query["version"] != now.version else {
                return try ok(url, ["changed": false, "version": now.version])
            }
            var data = try JSONSerialization.jsonObject(with: JSONEncoder().encode(now)) as? [String: Any] ?? [:]
            data["changed"] = true
            data["smartCookbooks"] = [Any]()
            return try ok(url, data)
        case ("GET", ["api", "v1", "me", "sync"]):
            return try ok(url, [
                "freshness": [
                    "accountId": request.accountID ?? accountID,
                    "environment": "production",
                    "schemaVersion": 1,
                    "sourceEndpoint": "/api/v1/me/sync",
                    "generatedAt": "2026-06-01T00:00:00.000Z",
                    "lastValidatedAt": "2026-06-01T00:00:00.000Z",
                ],
                "entries": [Any](),
                "nextCursor": NSNull(),
                "hasMore": false,
            ])
        case ("GET", ["api", "v1", "me", "recipe-layout"]):
            return try ok(url, ["layout": layouts[request.accountID ?? accountID, default: Layout()].choices])
        case ("PATCH", ["api", "v1", "me", "recipe-layout"]):
            return try saveLayout(url, request.json ?? [:], of: request.accountID ?? accountID)
        case ("GET", ["api", "v1", "recipes"]):
            let summaries = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipes))
            return try ok(url, ["query": NSNull(), "limit": 48, "cursor": NSNull(), "nextCursor": NSNull(), "hasMore": false, "recipes": summaries])
        case ("GET", ["api", "v1", "search"]):
            return try search(url, query: query["q"] ?? "", scope: query["scope"] ?? "all", limit: Int(query["limit"] ?? "") ?? 20)
        default:
            unexpected.append(request)
            return try respond(url, 404, ["ok": false, "requestId": "req_fake_404", "error": ["code": "not_found", "message": "Not in the fake Spoonjoy API: \(request.method) \(url.path)", "status": 404]])
        }
    }

    private func account(of request: URLRequest) -> String? {
        request.value(forHTTPHeaderField: "Authorization").map { otherAccounts[$0.replacingOccurrences(of: "Bearer ", with: "")] ?? accountID }
    }

    /// As the real route (spoonjoy-v2's `saveRecipeView`): each choice keeps its newest change, whatever order they
    /// arrive in, except that of two made within five seconds of each other the one that arrives last is kept.
    private func saveLayout(_ url: URL, _ body: [String: Any], of account: String) throws -> (Data, URLResponse) {
        var choices = body
        var layout = layouts[account, default: Layout()]
        let madeAt = now().timeIntervalSince1970 - max(0, choices.removeValue(forKey: "changedSecondsAgo") as? Double ?? 0)
        guard !choices.isEmpty, choices.allSatisfy({ layout.choices[$0.key] != nil && $0.value is Bool }) else {
            return try respond(url, 400, ["ok": false, "requestId": "req_fake_400", "error": ["code": "validation_error", "message": "Send at least one of miseEnPlace, stepAmounts, notes, largeText", "status": 400]])
        }
        for case (let choice, let on as Bool) in choices {
            let last = layout.madeAt[choice] ?? 0
            if madeAt < last - 5 || (on == layout.choices[choice] && madeAt <= last + 5) {
                continue
            }
            layout.choices[choice] = on
            layout.madeAt[choice] = max(madeAt, last)
        }
        layouts[account] = layout
        return try ok(url, ["layout": layout.choices])
    }

    private func answerSaved(_ url: URL, request: Request, recipeID: String?) throws -> (Data, URLResponse) {
        if let recipeID {
            if request.method == "PUT", deletedIDs.contains(recipeID) {
                return try respond(url, 404, ["ok": false, "requestId": "req_fake_404", "error": ["code": "not_found", "message": "Recipe not found", "status": 404, "details": ["resource": "recipe", "recipeId": recipeID]]])
            }
            savedIDs.removeAll { $0 == recipeID }
            if request.method == "PUT" {
                savedIDs.insert(recipeID, at: 0)
            }
            return try ok(url, ["recipeId": recipeID, "inSaved": request.method == "PUT"])
        }
        let ids = savedIDs + cookbooksOfRecipe.keys.sorted().filter { !savedIDs.contains($0) }
        let version = "saved:" + ids.map { savedIDs.contains($0) ? $0 : "(\($0))" }.joined(separator: ",")
        guard request.query["version"] != version else {
            return try ok(url, ["changed": false, "version": version])
        }
        let rows = try ids.compactMap { id in recipes.first { $0.id == id } }.map { recipe -> [String: Any] in
            var row = try JSONSerialization.jsonObject(with: JSONEncoder().encode(RecipeSummary(recipe: recipe))) as? [String: Any] ?? [:]
            row["inSaved"] = savedIDs.contains(recipe.id)
            row["cookbooks"] = (cookbooksOfRecipe[recipe.id] ?? []).map { ["id": $0, "title": $0] }
            return row
        }
        return try ok(url, ["changed": true, "version": version, "recipes": rows])
    }

    private func search(_ url: URL, query: String, scope: String, limit: Int) throws -> (Data, URLResponse) {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matches = recipes.filter { recipe in
            guard !needle.isEmpty else {
                return false
            }
            let title = versions[recipe.id]?.title ?? recipe.title
            return title.lowercased().contains(needle)
                || recipe.steps.contains { $0.ingredients.contains { $0.name.lowercased().contains(needle) } }
        }
        let results = matches.prefix(limit).map { recipe in
            SearchSurfaceResult(
                type: .recipe,
                id: recipe.id,
                ownerID: recipe.chef.id,
                ownerUsername: recipe.chef.username,
                title: versions[recipe.id]?.title ?? recipe.title,
                subtitle: recipe.chef.username,
                snippet: nil,
                href: "/recipes/\(recipe.id)",
                canonicalURL: URL(string: "https://spoonjoy.app/recipes/\(recipe.id)")!,
                imageURL: nil,
                score: 1,
                metadata: [:]
            )
        }
        let data = SearchSurfaceData(query: query, scope: SearchScope(rawValue: scope) ?? .all, limit: limit, isAuthenticated: true, results: Array(results))
        return try ok(url, JSONSerialization.jsonObject(with: JSONEncoder().encode(data)))
    }

    private func edit(_ url: URL, recipeID: String, body: [String: Any]) throws -> (Data, URLResponse) {
        guard var version = versions[recipeID] else {
            throw URLError(.badServerResponse)
        }
        let expected = body["expectedUpdatedAt"] as? String
        if let expected, expected != version.updatedAt {
            return try respond(url, 409, [
                "ok": false,
                "requestId": "req_fake_conflict",
                "error": [
                    "code": "edit_conflict",
                    "message": "The recipe changed after expectedUpdatedAt; nothing was updated",
                    "status": 409,
                    "details": [
                        "reason": "recipe_changed",
                        "expectedUpdatedAt": expected,
                        "currentUpdatedAt": version.updatedAt,
                        "recipe": [
                            "id": recipeID,
                            "title": version.title,
                            "description": version.description ?? NSNull(),
                            "servings": version.servings ?? NSNull(),
                            "updatedAt": version.updatedAt,
                        ] as [String: Any],
                    ] as [String: Any],
                ] as [String: Any],
            ])
        }
        if let title = body["title"] as? String { version.title = title }
        if body.keys.contains("description") { version.description = body["description"] as? String }
        if body.keys.contains("servings") { version.servings = body["servings"] as? String }
        version.updatedAt = nextUpdatedAt()
        versions[recipeID] = version
        return try ok(url, ["recipe": ["id": recipeID, "title": version.title, "updatedAt": version.updatedAt]])
    }

    private func nextUpdatedAt() -> String {
        revision += 1
        return String(format: "2026-06-02T00:00:%02d.000Z", revision % 60)
    }

    private func ok(_ url: URL, _ data: Any) throws -> (Data, URLResponse) {
        try respond(url, 200, ["ok": true, "requestId": "req_fake_ok", "data": data])
    }

    private func respond(_ url: URL, _ status: Int, _ body: [String: Any]) throws -> (Data, URLResponse) {
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        return (try JSONSerialization.data(withJSONObject: body), response)
    }
}

/// Cook sessions switched off: every call answers `.stopped`, so cook mode keeps its progress on the device.
public struct SpoonjoyOffCookSessionClient: CookSessionClient {
    public init() {}
    public func read(recipeID _: String) async -> CookSyncResult { .stopped }
    public func start(recipeID _: String) async -> CookSyncResult { .stopped }
    public func patch(recipeID _: String, server _: CookServerSnapshot, changes _: CookSyncChanges, mutationID _: String) async -> CookSyncResult { .stopped }
}

extension SpoonjoyReinsFixtures {
    /// The fixtures for a signed-in, online kitchen served by `api`: the editor, search and Everyone's catalog send to
    /// it, the sync engine syncs with it, and cook sessions are off.
    public static func online(_ api: SpoonjoyFakeAPI, base: SpoonjoyReinsFixtures = SpoonjoyReinsFixtures()) -> SpoonjoyReinsFixtures {
        var fixtures = base
        fixtures.bootstrapMode = .liveFirst
        fixtures.apiTransport = { URLSessionAPITransport(session: api, authenticationRefresher: $0) }
        fixtures.syncTransport = URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(session: api))
        fixtures.catalogTransport = URLSessionAPITransport(session: api)
        fixtures.cookSessionClient = { _ in SpoonjoyOffCookSessionClient() }
        fixtures.savedRecipesFetch = SavedRecipesRequests.fetch(over: URLSessionAPITransport(session: api))
        fixtures.householdTransport = { URLSessionAPITransport(session: api, authenticationRefresher: $0) }
        return fixtures
    }

    /// The fixtures for a cache-only kitchen whose search and Everyone's catalog are served by `api`. Edits queue on
    /// the device, as they do offline.
    public static func cacheOnly(searchingWith api: SpoonjoyFakeAPI, base: SpoonjoyReinsFixtures = SpoonjoyReinsFixtures()) -> SpoonjoyReinsFixtures {
        var fixtures = base
        fixtures.apiTransport = { URLSessionAPITransport(session: api, authenticationRefresher: $0) }
        fixtures.catalogTransport = URLSessionAPITransport(session: api)
        return fixtures
    }
}
