import Foundation
@testable import SpoonjoyCore
import Testing

@Suite("Tags, categories and tools")
struct KitchenOrganizersTests {
    static let soup = Organizer(id: "org_soup", kind: .category, name: "Soup", slug: "soup")
    static let weeknight = Organizer(id: "org_weeknight", kind: .tag, name: "weeknight", slug: "weeknight")
    static let spicy = Organizer(id: "org_spicy", kind: .tag, name: "Spicy", slug: "spicy")
    static let pot = Organizer(id: "org_pot", kind: .tool, name: "Dutch oven", slug: "dutch-oven")

    static let kitchen = KitchenOrganizers(version: "v1", organizers: [soup, weeknight, spicy, pot], recipes: [
        .init(recipeID: "minestrone", version: "r1", organizerIDs: ["org_soup", "org_weeknight"]),
        .init(recipeID: "tom-yum", version: "r2", organizerIDs: ["org_soup", "org_spicy"]),
    ])

    // MARK: Names

    /// The expected values are the web's own: spoonjoy-v2 test/domains/kitchen/organizer.test.ts and its slug rule.
    @Test("a name's slug is the server's", arguments: [
        ("Quick", "quick"), ("quick!", "quick"), ("  Dutch   oven ", "dutch-oven"), ("Crème brûlée", "creme-brulee"),
        ("½ sheet", "1-2-sheet"), ("スープ", "スープ"), ("ジャム", "ジャム"), ("汤", "汤"), ("🌶️", "u1f336-fe0f"), ("!!", "u21-21"),
    ])
    func slugs(name: String, slug: String) {
        #expect(OrganizerName.slug(name) == slug)
    }

    @Test("a name is trimmed with single spaces, and one that is empty or over 60 characters isn't a name")
    func names() {
        #expect(OrganizerName.normalized("  Dutch \n oven ") == "Dutch oven")
        #expect(OrganizerName.normalized("   ") == nil)
        #expect(OrganizerName.normalized(String(repeating: "a", count: 60)) != nil)
        #expect(OrganizerName.normalized(String(repeating: "a", count: 61)) == nil)
    }

    // MARK: Reading

    @Test("the server's answer is read, and a kind this version doesn't know is left out")
    func decodes() throws {
        let answer = try JSONDecoder().decode(KitchenOrganizersAnswer.self, from: Data("""
        {"changed":true,"version":"v9","organizers":[
          {"id":"a","version":"1","kind":"tag","name":"weeknight","slug":"weeknight"},
          {"id":"b","version":"1","kind":"season","name":"Winter","slug":"winter"}],
         "recipes":[{"recipeId":"r","version":"x","organizerIds":["a","b"]}],"smartCookbooks":[]}
        """.utf8))
        guard case .changed(let organizers) = answer else {
            Issue.record("Expected organizers")
            return
        }
        #expect(organizers.version == "v9")
        #expect(organizers.organizers(on: "r").map(\.name) == ["weeknight"])
        #expect(try JSONDecoder().decode(KitchenOrganizersAnswer.self, from: Data(#"{"changed":false,"version":"v9"}"#.utf8)) == .unchanged)
    }

    @Test("a recipe's names are one line, spoken with their kinds, and a recipe with none has no line")
    func lines() {
        let kitchen = KitchenOrganizers(version: "v", organizers: [Self.pot, Self.soup, Self.weeknight, Self.spicy], recipes: [
            .init(recipeID: "stew", version: "1", organizerIDs: ["org_pot", "org_weeknight", "org_soup", "org_spicy"]),
        ])
        #expect(kitchen.line(on: "stew") == "Spicy · weeknight · Soup · Dutch oven")
        #expect(kitchen.spokenLine(on: "stew") == "Tags: Spicy, weeknight. Categories: Soup. Tools: Dutch oven.")
        #expect(kitchen.line(on: "toast") == nil)
        #expect(kitchen.spokenLine(on: "toast") == "")
    }

    @Test("a read says which version is already here, so an unchanged kitchen isn't sent again")
    func readRequest() {
        #expect(KitchenOrganizers.readRequest(knownVersion: "v7").queryItems == [URLQueryItem(name: "version", value: "v7")])
        #expect(KitchenOrganizers.readRequest(knownVersion: "").queryItems.isEmpty)
        #expect(KitchenOrganizers.readRequest().queryItems.isEmpty)
    }

    // MARK: Organize

    @Test("each field says what it adds, with examples the server would take", arguments: [
        (OrganizerKind.tag, "Add a tag"), (.category, "Add a category"), (.tool, "Add a tool"),
    ])
    func fields(kind: OrganizerKind, title: String) throws {
        #expect(kind.addTitle == title)
        var form = RecipeOrganizeForm(recipeID: "toast", organizers: KitchenOrganizers(version: "v", organizers: [], recipes: []))
        form.typed[kind] = kind.examples
        let added = try #require(form.change()).added
        #expect(added.count > 1, "the examples show that commas separate names")
        #expect(added.allSatisfy { $0.kind == kind })
        #expect(Set(added.map(\.name)) == Set(kind.examples.components(separatedBy: ", ")))
    }

    @Test("a change that couldn't be saved on the device says which recipe, keeps the choices and stops saying so on the next try")
    func saveFailure() {
        var form = RecipeOrganizeForm(recipeID: "tom-yum", organizers: Self.kitchen)
        form.typed[.tag] = "soup"
        let change = form.change()
        form.saveFailed(recipeTitle: "Tom Yum")
        #expect(form.saveFailure?.title == "Couldn't organize Tom Yum")
        #expect(form.saveFailure?.message == "Your choices are still here. Try again in a moment.")
        #expect(form.change() == change)
        form.saveStarted()
        #expect(form.saveFailure == nil)
    }

    @Test("the Organize sheet lists what the recipe has first, and saving sends only what changed")
    func organizeForm() throws {
        var form = RecipeOrganizeForm(recipeID: "tom-yum", organizers: Self.kitchen)
        #expect(form.choices[.tag]?.map(\.name) == ["Spicy", "weeknight"])
        #expect(!form.hasChanges)

        form.toggle(Self.spicy)
        form.typed[.tag] = "Weeknight, Lunch"
        form.addTyped(.tag)
        #expect(form.choices[.tag]?.map(\.name) == ["Lunch", "Spicy", "weeknight"], "a name the cook already has checks its row")
        #expect(form.typed[.tag] == "")
        // Typed and not added: Save adds it.
        form.typed[.tool] = "wok"

        let change = try #require(form.change())
        #expect(change.added.map(\.name) == ["Lunch", "weeknight", "wok"])
        #expect(change.removed.map(\.name) == ["Spicy"])
        #expect(Self.kitchen.applying(change, to: "tom-yum").organizers(on: "tom-yum").map(\.name) == ["Lunch", "weeknight", "Soup", "wok"])
    }

    @Test("a name that is too long stays in its field with the reason, and Save waits")
    func organizeFormLongName() {
        var form = RecipeOrganizeForm(recipeID: "tom-yum", organizers: Self.kitchen)
        form.typed[.tag] = String(repeating: "a", count: 61)
        form.addTyped(.tag)
        #expect(form.problem(.tag) == "Use 60 characters or fewer.")
        #expect(form.change() == nil)
        #expect(form.hasChanges)
    }

    @Test("unchecking and checking a row again is no change")
    func organizeFormNoChange() {
        var form = RecipeOrganizeForm(recipeID: "tom-yum", organizers: Self.kitchen)
        form.toggle(Self.spicy)
        #expect(form.hasChanges)
        form.toggle(Self.spicy)
        #expect(!form.hasChanges)
    }

    // MARK: Filter

    static func summary(_ id: String) throws -> RecipeSummary {
        let url = "https://spoonjoy.app/recipes/\(id)"
        return try JSONDecoder().decode(RecipeSummary.self, from: JSONSerialization.data(withJSONObject: [
            "id": id, "title": id, "chef": ["id": "chef_ari", "username": "ari"], "href": "/recipes/\(id)", "canonicalUrl": url,
            "attribution": ["creditText": "ari", "canonicalUrl": url], "createdAt": "2026-06-01T00:00:00.000Z", "updatedAt": "2026-06-01T00:00:00.000Z",
        ] as [String: Any]))
    }

    @Test("a filter keeps recipes with every one asked for and none left out, and says so")
    func filters() throws {
        var filtering = MyRecipesFiltering(organizers: Self.kitchen, recipes: try ["minestrone", "tom-yum", "toast"].map(Self.summary), filter: OrganizerFilter())
        #expect(filtering.filteredIDs == ["minestrone", "tom-yum", "toast"])
        #expect(filtering.summary == nil)
        #expect(filtering.sections.map(\.kind) == [.tag, .category], "a kind on no recipe has no section")
        #expect(filtering.sections.flatMap(\.rows).map(\.countLabel) == ["1 recipe", "1 recipe", "2 recipes"])

        filtering.filter.toggle(.has, Self.soup.key)
        #expect(filtering.filteredIDs == ["minestrone", "tom-yum"])
        #expect(filtering.showLabel(query: "tom") == "Show 1 recipe", "a typed search counts too")
        filtering.ingredientNames = ["minestrone": ["cannellini beans"]]
        #expect(filtering.showLabel(query: " Beans ") == "Show 1 recipe", "it finds ingredients, as the page's search does")

        filtering.filter.toggle(.leavesOut, Self.spicy.key)
        #expect(filtering.filteredIDs == ["minestrone"])
        #expect(filtering.subtitle(countLabel: "1 recipe") == "1 recipe with Soup, without Spicy")

        filtering.filter.toggle(.has, Self.spicy.key)
        #expect(filtering.filteredIDs == ["tom-yum"], "a row is either had or left out")
        filtering.filter.toggle(.has, Self.weeknight.key)
        #expect(filtering.filteredIDs.isEmpty)
        #expect(filtering.showLabel(query: "") == "No recipes match")
        #expect(filtering.emptyState(query: "")?.message == "Try fewer filters.")

        filtering.filter.toggle(.has, Self.weeknight.key)
        filtering.filter.toggle(.has, Self.spicy.key)
        #expect(filtering.filteredIDs == ["minestrone", "tom-yum"], "choosing a chosen row clears it")

        filtering.filter.clear()
        #expect(filtering.filteredIDs == ["minestrone", "tom-yum", "toast"])
        #expect(filtering.summary == nil)
        #expect(Set(filtering.sections.map(\.id)).count == filtering.sections.count, "each section is its own")
    }

    @Test("a name that is gone from every recipe stops filtering")
    func filterDropsGoneNames() throws {
        var filter = OrganizerFilter()
        filter.toggle(.has, Self.pot.key)
        let filtering = MyRecipesFiltering(organizers: Self.kitchen, recipes: try [Self.summary("minestrone")], filter: filter)
        #expect(filtering.filteredIDs == ["minestrone"])
        #expect(filtering.summary == nil)
        #expect(filtering.emptyState(query: "") == nil)
    }

    @Test("a tag and a tool of one name are told apart")
    func filterNamesKinds() {
        let tag = Organizer(id: "t", kind: .tag, name: "Grill", slug: "grill")
        let tool = Organizer(id: "u", kind: .tool, name: "Grill", slug: "grill")
        let organizers = KitchenOrganizers(version: "v", organizers: [tag, tool], recipes: [.init(recipeID: "r", version: "1", organizerIDs: ["t", "u"])])
        var filter = OrganizerFilter()
        filter.toggle(.has, tag.key)
        filter.toggle(.has, tool.key)
        #expect(filter.summary(organizers, recipeIDs: ["r"]) == "with Grill (tag) and Grill (tool)")
    }
}

// MARK: - Sending

@Suite("Sending a recipe's tags, categories and tools")
struct RecipeOrganizeSendTests {
    typealias Fixture = KitchenOrganizersTests

    static func mutation(added: [Organizer] = [], removed: [Organizer] = [], recipeID: String = "tom-yum") throws -> NativeQueuedMutation {
        try .recipeOrganize(recipeID: recipeID, clientMutationID: "cm_organize", change: RecipeOrganizerChange(added: added, removed: removed), createdAt: "2026-12-26T00:00:00.000Z")
    }

    /// `mutation` as this build reads it when it was saved by one that knows a kind of name this one doesn't.
    static func unreadable(_ mutation: NativeQueuedMutation) throws -> NativeQueuedMutation {
        let saved = try #require(String(data: JSONEncoder().encode(mutation), encoding: .utf8))
        let newer = saved.replacingOccurrences(of: #""kind":"tag""#, with: #""kind":"season""#)
        #expect(newer != saved)
        return try JSONDecoder().decode(NativeQueuedMutation.self, from: Data(newer.utf8))
    }

    static func send(_ mutation: NativeQueuedMutation, to server: OrganizerServer) async throws -> NativeSyncMutationResult {
        try await URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(session: server))
            .send(mutation, configuration: APIClientConfiguration(baseURL: URL(string: "https://spoonjoy.app")!, bearerToken: "sj_access"))
    }

    @Test("only the kinds that changed are sent, whole and by name, based on the version just read")
    func sendsChangedKinds() async throws {
        let server = OrganizerServer(states: [Fixture.kitchen])
        let lunch = try #require(Organizer(typed: "Lunch", kind: .tag))
        #expect(try await Self.send(Self.mutation(added: [lunch], removed: [Fixture.spicy]), to: server) == .success(serverRevision: nil))
        let body = await server.bodies.first
        #expect(await server.paths.last == "/api/v1/recipes/tom-yum/organizers")
        #expect(body == OrganizerServer.Body(clientMutationId: "cm_organize-v1", baseVersion: "r2", tags: ["Lunch"]))
    }

    @Test("a recipe with none is based on none, and taking the last one off sends an empty list")
    func emptyLists() async throws {
        let first = OrganizerServer(states: [Fixture.kitchen])
        _ = try await Self.send(Self.mutation(added: [Fixture.soup], recipeID: "toast"), to: first)
        #expect(await first.bodies.first == OrganizerServer.Body(clientMutationId: "cm_organize-v1", baseVersion: "none", categories: ["Soup"]))

        let last = OrganizerServer(states: [Fixture.kitchen])
        _ = try await Self.send(Self.mutation(removed: [Fixture.soup]), to: last)
        #expect(await last.bodies.first == OrganizerServer.Body(clientMutationId: "cm_organize-v1", baseVersion: "r2", categories: []))
    }

    @Test("a rename made on the web while the change waited stands")
    func renameElsewhereStands() async throws {
        let renamed = Organizer(id: "org_soup", kind: .category, name: "Soups & stews", slug: "soups-stews")
        let server = OrganizerServer(states: [KitchenOrganizers(version: "v2", organizers: [renamed, Fixture.weeknight, Fixture.spicy], recipes: Fixture.kitchen.recipes)])
        let lunch = try #require(Organizer(typed: "Lunch", kind: .category))
        _ = try await Self.send(Self.mutation(added: [lunch]), to: server)
        #expect(await server.bodies.first?.categories == ["Lunch", "Soups & stews"])

        // Taking off the renamed one takes it off, whatever it is called now.
        let removing = OrganizerServer(states: [KitchenOrganizers(version: "v2", organizers: [renamed, Fixture.spicy], recipes: Fixture.kitchen.recipes)])
        _ = try await Self.send(Self.mutation(removed: [Fixture.soup]), to: removing)
        #expect(await removing.bodies.first?.categories == [])
    }

    @Test("a change the server already has sends nothing, so a retry after a lost answer is done")
    func alreadyMade() async throws {
        let server = OrganizerServer(states: [Fixture.kitchen])
        #expect(try await Self.send(Self.mutation(added: [Fixture.spicy]), to: server) == .success(serverRevision: nil))
        #expect(await server.bodies.isEmpty)
    }

    @Test("a recipe organized elsewhere between the read and the write is read again and keeps both changes")
    func conflictReadsAgain() async throws {
        let moved = KitchenOrganizers(version: "v2", organizers: Fixture.kitchen.organizers, recipes: [.init(recipeID: "tom-yum", version: "r9", organizerIDs: ["org_soup", "org_spicy", "org_weeknight"])])
        let server = OrganizerServer(states: [Fixture.kitchen, moved], answers: [.conflict, .ok])
        let lunch = try #require(Organizer(typed: "Lunch", kind: .tag))
        #expect(try await Self.send(Self.mutation(added: [lunch]), to: server) == .success(serverRevision: nil))
        #expect(await server.bodies.last == OrganizerServer.Body(clientMutationId: "cm_organize-v2", baseVersion: "r9", tags: ["Lunch", "Spicy", "weeknight"]))

        let busy = OrganizerServer(states: [Fixture.kitchen, moved], answers: [.conflict, .conflict])
        #expect(try await Self.send(Self.mutation(added: [lunch]), to: busy) == .retry(
            afterSeconds: 5, message: "This recipe's tags, categories and tools are changing somewhere else."
        ))
        #expect(await busy.bodies.map(\.clientMutationId) == ["cm_organize-v1", "cm_organize-v2"])
        #expect(await busy.paths.count == 4, "two reads and two writes, then it waits")

        let refused = OrganizerServer(states: [Fixture.kitchen, moved], answers: [.conflict, .refused])
        #expect(try await Self.send(Self.mutation(added: [lunch]), to: refused) == .conflict(kind: .validation, serverRevision: nil, message: "That name isn't allowed."))
    }

    @Test("without an answer, to the read or the write, the change waits and is tried again", arguments: [OrganizerServer.Answer.offline, .unavailable])
    func waitsForTheServer(answer: OrganizerServer.Answer) async throws {
        let lunch = try #require(Organizer(typed: "Lunch", kind: .tag))
        let read = OrganizerServer(states: [Fixture.kitchen], reads: [answer])
        guard case .retry(5, _) = try await Self.send(Self.mutation(added: [lunch]), to: read) else {
            Issue.record("A read without an answer should wait 5 seconds")
            return
        }
        #expect(await read.paths == ["/api/v1/organizers"], "nothing is written without a read")

        let write = OrganizerServer(states: [Fixture.kitchen], answers: [answer])
        guard case .retry(5, _) = try await Self.send(Self.mutation(added: [lunch]), to: write) else {
            Issue.record("A write without an answer should wait 5 seconds")
            return
        }
        #expect(await write.bodies.count == 1)
    }

    @Test("a signed-out read asks to sign in, and a refused one is held")
    func refusedRead() async throws {
        let lunch = try #require(Organizer(typed: "Lunch", kind: .tag))
        #expect(try await Self.send(Self.mutation(added: [lunch]), to: OrganizerServer(states: [Fixture.kitchen], reads: [.signedOut])) == .authFailure(message: "Sign in again."))
        #expect(try await Self.send(Self.mutation(added: [lunch]), to: OrganizerServer(states: [Fixture.kitchen], reads: [.refused])) == .conflict(kind: .validation, serverRevision: nil, message: "That name isn't allowed."))
    }

    @Test("a name the server refuses is held with its reason")
    func refusedName() async throws {
        let server = OrganizerServer(states: [Fixture.kitchen], answers: [.refused])
        let name = try #require(Organizer(typed: "Refused", kind: .tag))
        #expect(try await Self.send(Self.mutation(added: [name]), to: server) == .conflict(kind: .validation, serverRevision: nil, message: "That name isn't allowed."))
    }

    @Test("a saved change this build can't read is held, and the changes behind it still go")
    func damagedChange() async throws {
        let damaged = try Self.unreadable(Self.mutation(added: [Fixture.weeknight]))
        let server = OrganizerServer(states: [Fixture.kitchen])
        let behind = try NativeQueuedMutation.recipeOrganize(
            recipeID: "toast", clientMutationID: "cm_behind", change: RecipeOrganizerChange(added: [Fixture.soup], removed: []), createdAt: "2026-12-26T00:00:01.000Z"
        )
        let store = InMemoryNativeSyncStore(accountID: "chef_ari", environment: .production, checkpoint: nil, queue: try NativeMutationQueue(mutations: [damaged, behind]))
        let report = try await Self.drain(OrganizerDrain(server), store)
        #expect(report.conflicts.map(\.clientMutationID) == ["cm_organize"])
        #expect(report.drainedClientMutationIDs == ["cm_behind"])
        #expect(await server.paths == ["/api/v1/organizers", "/api/v1/recipes/toast/organizers"])
        let left = try await store.loadQueue().mutations
        #expect(left.map(\.clientMutationID) == ["cm_organize"])
        #expect(left.first?.lastError == "This change can't be read. Discard it, then organize the recipe again.")
    }

    @Test("organizing a recipe the server has just made uses the server's id for it")
    func followsNewRecipeID() async throws {
        let create = try NativeQueuedMutation.recipeCreate(clientMutationID: "cm_create", title: "Toast", description: nil, servings: nil, steps: [], createdAt: "2026-12-26T00:00:00.000Z")
        let localID = try #require(create.optimisticRecipeID)
        let organize = try Self.mutation(added: [Fixture.soup], recipeID: localID)
        let server = OrganizerServer(states: [Fixture.kitchen])
        let store = InMemoryNativeSyncStore(accountID: "chef_ari", environment: .production, checkpoint: nil, queue: try NativeMutationQueue(mutations: [create, organize]))
        let report = try await Self.drain(OrganizerDrain(server, newID: NativeSyncIDRemap(localID: localID, serverID: "toast")), store)
        #expect(report.drainedClientMutationIDs == ["cm_create", "cm_organize"])
        #expect(await server.paths.last == "/api/v1/recipes/toast/organizers")
    }

    static func drain(_ transport: OrganizerDrain, _ store: any NativeSyncStore) async throws -> NativeSyncReport {
        try await NativeSyncEngine(store: store, transport: transport).bootstrapAndDrain(
            configuration: configuration, trigger: .foreground, scope: NativeSyncExecutionScope(expectedAccountID: "chef_ari", environment: .production)
        )
    }

    @Test("the change has no request of its own, because one is built from what the server has")
    func needsServerState() throws {
        #expect(throws: NativeQueuedMutationRequestError.needsServerState) {
            try Self.mutation(added: [Fixture.weeknight]).requestBuilder()
        }
    }

    // MARK: The saved copy

    static func engine(_ server: OrganizerServer, _ store: any NativeSyncStore) -> NativeSyncEngine {
        NativeSyncEngine(store: store, transport: URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(session: server)))
    }

    static let configuration = APIClientConfiguration(baseURL: URL(string: "https://spoonjoy.app")!, bearerToken: "sj_access")

    @Test("a read is saved with waiting changes shown on top, for this account only")
    func refresh() async throws {
        let store = InMemoryNativeSyncStore(accountID: "chef_ari", environment: .production, checkpoint: nil, queue: try NativeMutationQueue(mutations: [Self.mutation(removed: [Fixture.spicy])]))
        let shown = try await Self.engine(OrganizerServer(states: [Fixture.kitchen]), store).refreshOrganizers(configuration: Self.configuration, accountID: "chef_ari", environment: .production)
        #expect(shown?.organizers(on: "tom-yum").map(\.name) == ["Soup"])
        let saved = await KitchenOrganizers.cached(in: store.loadSnapshot().cachedRecords)
        #expect(saved == Fixture.kitchen, "the saved copy is the server's, so its version can be asked about")

        let other = try await Self.engine(OrganizerServer(states: [Fixture.kitchen]), store).refreshOrganizers(configuration: Self.configuration, accountID: "chef_other", environment: .production)
        #expect(other == nil)
    }

    @Test("a server that says nothing about them leaves the saved copy, and other waiting changes don't touch it")
    func unchanged() async throws {
        let deletion = NativeQueuedMutation.recipeDelete(recipeID: "tom-yum", clientMutationID: "cm_delete", createdAt: "2026-12-26T00:00:00.000Z")
        #expect(deletion.organizerChange == nil)
        #expect(Fixture.kitchen.applying([deletion]) == Fixture.kitchen)

        let store = InMemoryNativeSyncStore(accountID: "chef_ari", environment: .production, checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: [try Fixture.kitchen.cachedRecord()])
        let engine = NativeSyncEngine(store: store, transport: ServerWithoutOrganizers())
        #expect(try await engine.refreshOrganizers(configuration: Self.configuration, accountID: "chef_ari", environment: .production) == nil)
        #expect(await KitchenOrganizers.cached(in: store.loadSnapshot().cachedRecords) == Fixture.kitchen)
    }

    @Test("someone else signing in while the names are read keeps their own kitchen on this device")
    func refreshAcrossASignIn() async throws {
        let store = InMemoryNativeSyncStore(accountID: "chef_ari", environment: .production, checkpoint: nil, queue: NativeMutationQueue())
        let engine = NativeSyncEngine(store: store, transport: SignInDuringRead(store: store))
        await #expect(throws: TokenRefreshError.missingSession) {
            try await engine.refreshOrganizers(configuration: Self.configuration, accountID: "chef_ari", environment: .production)
        }
        #expect(await store.loadSnapshot().accountID == "chef_bo")
        #expect(await KitchenOrganizers.cached(in: store.loadSnapshot().cachedRecords) == nil)
    }
}

/// Another person signs in from another window while the names are being read.
private struct SignInDuringRead: NativeSyncTransport {
    let store: any NativeSyncStore

    func bootstrap(request _: APIRequest, configuration _: APIClientConfiguration) async throws -> NativeSyncBootstrapResult { .success(cursor: nil, tombstones: []) }
    func send(_: NativeQueuedMutation, configuration _: APIClientConfiguration) async throws -> NativeSyncMutationResult { .success(serverRevision: nil) }
    func readOrganizers(knownVersion _: String?, configuration _: APIClientConfiguration) async throws -> KitchenOrganizersAnswer {
        try await store.updateQueue(accountID: "chef_bo", environment: .production) { NativeQueueUpdate(queue: $0.queue) }
        return .changed(KitchenOrganizersTests.kitchen)
    }
}

private struct ServerWithoutOrganizers: NativeSyncTransport {
    func bootstrap(request _: APIRequest, configuration _: APIClientConfiguration) async throws -> NativeSyncBootstrapResult { .success(cursor: nil, tombstones: []) }
    func send(_: NativeQueuedMutation, configuration _: APIClientConfiguration) async throws -> NativeSyncMutationResult { .success(serverRevision: nil) }
}

/// Sends organizing to `server`, and takes every other change, giving a new recipe `newID`.
struct OrganizerDrain: NativeSyncTransport {
    private let sender: URLSessionNativeSyncTransport
    private let newID: NativeSyncIDRemap?

    init(_ server: OrganizerServer, newID: NativeSyncIDRemap? = nil) {
        sender = URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(session: server))
        self.newID = newID
    }

    func bootstrap(request _: APIRequest, configuration _: APIClientConfiguration) async throws -> NativeSyncBootstrapResult { .success(cursor: nil, tombstones: []) }
    func send(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        guard mutation.queueableKind == .recipeOrganize else {
            return .success(serverRevision: nil, idRemaps: newID.map { [$0] } ?? [])
        }
        return try await sender.send(mutation, configuration: configuration)
    }
}

/// `reads` answers `GET /organizers` in turn, and then it answers each of `states` in turn and then the last; `PUT` answers `answers` in turn and then OK.
actor OrganizerServer: URLSessionPerforming {
    enum Answer { case ok, conflict, refused, offline, unavailable, signedOut }

    struct Body: Decodable, Equatable, Sendable {
        var clientMutationId: String
        var baseVersion: String
        var tags: [String]?
        var categories: [String]?
        var tools: [String]?
    }

    private var states: [KitchenOrganizers]
    private var answers: [Answer]
    private var reads: [Answer]
    private(set) var bodies: [Body] = []
    private(set) var paths: [String] = []

    init(states: [KitchenOrganizers], answers: [Answer] = [], reads: [Answer] = []) {
        self.states = states
        self.reads = reads
        self.answers = answers
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        paths.append(url.path)
        func respond(_ status: Int, _ body: [String: Any]) throws -> (Data, URLResponse) {
            (try JSONSerialization.data(withJSONObject: body), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!)
        }
        func answer(_ answer: Answer) throws -> (Data, URLResponse) {
            switch answer {
            case .ok:
                return try respond(200, ["ok": true, "requestId": "req_2", "data": [String: Any]()])
            case .conflict:
                return try respond(409, ["ok": false, "requestId": "req_3", "error": ["code": "edit_conflict", "message": "Changed.", "status": 409, "details": ["recipe": ["id": "tom-yum"]]]])
            case .refused:
                return try respond(400, ["ok": false, "requestId": "req_4", "error": ["code": "validation_error", "message": "That name isn't allowed.", "status": 400]])
            case .offline:
                throw URLError(.notConnectedToInternet)
            case .unavailable:
                return try respond(503, ["ok": false, "requestId": "req_5", "error": ["code": "unavailable", "message": "Try again.", "status": 503]])
            case .signedOut:
                return try respond(401, ["ok": false, "requestId": "req_6", "error": ["code": "invalid_token", "message": "Sign in again.", "status": 401]])
            }
        }
        if request.httpMethod == "GET" {
            if !reads.isEmpty {
                return try answer(reads.removeFirst())
            }
            let state = states.count > 1 ? states.removeFirst() : states[0]
            let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state))
            var data = try #require(json as? [String: Any])
            data["changed"] = true
            return try respond(200, ["ok": true, "requestId": "req_1", "data": data])
        }
        let body = try #require(request.httpBody)
        bodies.append(try JSONDecoder().decode(Body.self, from: body))
        return try answer(answers.isEmpty ? .ok : answers.removeFirst())
    }
}
