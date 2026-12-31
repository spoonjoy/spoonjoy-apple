import Foundation
import Testing
@testable import SpoonjoyCore

/// Households and their shared lists kept on this device: used offline, sent in order, read back.
///
/// The paths where a change is refused, dropped or answered late come from the model in
/// docs/statecharts/household-list-drain.
@Suite("Household sync")
struct HouseholdSyncTests {
    private static let createdAt = "2026-12-27T09:00:00.000Z"
    private static let goneHousehold = "You're no longer in that household, so this wasn't added."
    private static let configuration = APIClientConfiguration(baseURL: URL(string: "https://spoonjoy.app")!, bearerToken: "sj_token")

    // MARK: Changes to queue

    private static func add(_ id: String, _ text: String = "milk", home: String = "home") -> NativeQueuedMutation {
        .householdAddItem(text, to: "list_\(home)", in: home, clientMutationID: id, createdAt: createdAt)
    }

    private static func check(_ id: String, _ item: String, _ checked: Bool = true, home: String = "home") -> NativeQueuedMutation {
        .householdCheckItem(id: item, checked, on: "list_\(home)", in: home, clientMutationID: id, createdAt: createdAt)
    }

    private static func remove(_ id: String, _ item: String) -> NativeQueuedMutation {
        .householdRemoveItem(id: item, from: "list_home", in: "home", clientMutationID: id, createdAt: createdAt)
    }

    private static func local(_ id: String) -> String {
        NativeQueuedMutation.localHouseholdItemID(addedBy: id)
    }

    // MARK: A device

    private struct Device {
        let store: any NativeSyncStore
        let server: FakeHouseholdServer
        var accountID = "chef_ari"

        /// A device that has read `chef_ari`'s households, among them "home" with these items on its list.
        static func reading(_ items: [String] = [], role: String = "member", store: any NativeSyncStore = InMemoryNativeSyncStore(accountID: "chef_ari", environment: .local, checkpoint: nil, queue: NativeMutationQueue())) async throws -> Device {
            let device = Device(store: store, server: FakeHouseholdServer())
            await device.server.start("home", role: role, items: items)
            try await device.sync.refresh()
            return device
        }

        var sync: HouseholdSync {
            HouseholdSync(store: store, transport: URLSessionAPITransport(session: server), configuration: configuration, accountID: accountID, environment: .local)
        }

        @discardableResult
        func drain(after seconds: TimeInterval = 0) async throws -> NativeSyncReport {
            let now = Date(timeIntervalSince1970: 1_798_000_000 + seconds)
            return try await NativeSyncEngine(store: store, transport: FakePlanSyncTransport(server: server), clock: { now })
                .bootstrapAndDrain(configuration: configuration, trigger: .foreground, scope: NativeSyncExecutionScope(expectedAccountID: accountID, environment: .local))
        }

        func queue(_ mutations: NativeQueuedMutation...) async throws {
            try await store.appendMutations(mutations, accountID: accountID, environment: .local)
        }

        func queued() async throws -> [NativeQueuedMutation] {
            try await store.loadQueue().mutations
        }

        func saved() async throws -> Households? {
            HouseholdSync.saved(in: try await store.loadSnapshot())
        }

        func shown() async throws -> Households? {
            HouseholdSync.shown(in: try await store.loadSnapshot())
        }

        /// What the shared list shows. "+" marks what is checked.
        func items(home: String = "home") async throws -> [String]? {
            try await shown()?.household(id: home)?.lists.flatMap(\.items).map { ($0.checked ? "+" : "") + $0.text }
        }
    }

    // MARK: Reading

    @Test("reading brings the people, roles, invites and lists, and asks for them again only when something changed")
    func reads() async throws {
        let device = try await Device.reading(["eggs"], role: "owner")
        let link = try await device.sync.invite(to: "home", as: .viewer, clientMutationID: "cm_invite")
        #expect(link.absoluteString == "https://spoonjoy.app/join/cm_invite")
        try await device.sync.refresh()

        let home = try #require(try await device.shown()?.household(id: "home"))
        #expect(home.name == "Home home")
        #expect(home.myRole == .owner)
        #expect(home.canChangeLists)
        #expect(home.members.map(\.username) == ["jules", "ari"])
        #expect(home.members.map(\.id) == ["chef_jules", "chef_ari"])
        #expect(home.invites.map(\.role) == [.viewer])
        #expect(home.lists.map(\.name) == ["Groceries"])
        #expect(home.lists[0].items.map(\.addedBy) == ["jules"])

        let before = try await device.saved()
        #expect(before?.version != nil)
        try await device.sync.refresh()
        #expect(try await device.saved() == before)
        await device.server.setMyRole("viewer", in: "home")
        try await device.sync.refresh()
        #expect(try await device.shown()?.household(id: "home")?.canChangeLists == false)
        #expect(try await device.shown()?.household(id: "home")?.invites.isEmpty == true)
    }

    @Test("a read that fails leaves the saved copy as it was")
    func failedRead() async throws {
        let device = try await Device.reading(["eggs"])
        await device.server.setOnline(false)
        await #expect(throws: APITransportError.self) { try await device.sync.refresh() }
        #expect(try await device.items() == ["eggs"])
    }

    // MARK: Offline, then online

    @Test("items added, checked and removed offline show at once and survive a relaunch, then reach everyone once")
    func offlineThenOnline() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-households-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("sync.json")
        let first = try FileBackedNativeSyncStore(fileURL: file)
        try await first.saveQueue(NativeMutationQueue(), accountID: "chef_ari", environment: .local, upsertingCachedRecords: [], deletingCachedRecordKeys: [])
        let before = try await Device.reading(["eggs", "salt"], store: first)
        await before.server.setOnline(false)
        try await before.queue(
            Self.add("cm_milk", " milk\n"), Self.check("cm_check", Self.local("cm_milk")), Self.check("cm_eggs", "item_eggs"),
            Self.remove("cm_salt", "item_salt"), Self.add("cm_tea", "tea"), Self.remove("cm_no_tea", Self.local("cm_tea"))
        )
        #expect(try await before.items() == ["+eggs", "+milk"])

        let device = Device(store: try FileBackedNativeSyncStore(fileURL: file), server: before.server)
        #expect(try await device.items() == ["+eggs", "+milk"])
        #expect(try await device.drain().drainedMutations.isEmpty)
        #expect(try await device.items() == ["+eggs", "+milk"])

        await device.server.setOnline(true)
        #expect(try await device.drain(after: 3_600).conflicts.isEmpty)
        #expect(try await device.queued().isEmpty)
        #expect(await device.server.items(in: "home") == ["+eggs", "+milk"])
        // Shown before the households are read again, and the same afterwards.
        #expect(try await device.items() == ["+eggs", "+milk"])
        try await device.sync.refresh()
        #expect(try await device.items() == ["+eggs", "+milk"])
    }

    @Test("each change goes to its route with only what the server asks for")
    func requests() async throws {
        let device = try await Device.reading(["eggs"])
        try await device.queue(Self.add("cm_add"), Self.check("cm_check", "item_eggs", false), Self.remove("cm_remove", "item_eggs"))
        try await device.drain()
        #expect(await device.server.bodies["cm_add"] == ["clientMutationId": .string("cm_add"), "text": .string("milk")])
        #expect(await device.server.bodies["cm_check"] == ["clientMutationId": .string("cm_check"), "checked": .bool(false)])
        #expect(await device.server.count(of: "DELETE", "/api/v1/households/home/lists/list_home/items/item_eggs?clientMutationId=cm_remove") == 1)
    }

    @Test("a page that was open while an item was sent can still change it by the id it had here")
    func changeByOldID() async throws {
        let device = try await Device.reading()
        try await device.queue(Self.add("cm_milk"))
        try await device.drain()
        try await device.queue(Self.check("cm_check", Self.local("cm_milk")))
        #expect(try await device.items() == ["+milk"])
        try await device.sync.refresh()
        #expect(try await device.items() == ["+milk"])
        try await device.drain()
        #expect(await device.server.items(in: "home") == ["+milk"])

        // Once someone took it off, what still names it by that id has nothing to change.
        await device.server.removeItems(from: "home")
        try await device.sync.refresh()
        #expect(try await device.saved()?.serverIDs.isEmpty == true)
        try await device.queue(Self.check("cm_late", Self.local("cm_milk"), false))
        try await device.drain()
        #expect(try await device.queued().isEmpty)
        #expect(await device.server.bodies["cm_late"] == nil)
    }

    @Test("an item the server has trouble with holds only its own changes")
    func heldAdd() async throws {
        let device = try await Device.reading(["eggs"])
        await device.server.fail("cm_milk", .init(status: 503, code: "temporarily_unavailable"))
        try await device.queue(Self.add("cm_milk"), Self.check("cm_check", Self.local("cm_milk")), Self.check("cm_eggs", "item_eggs"))
        try await device.drain()
        #expect(try await device.queued().map(\.clientMutationID) == ["cm_milk", "cm_check"])
        #expect(await device.server.items(in: "home") == ["+eggs"])
        await device.server.fail("cm_milk", nil)
        try await device.drain(after: 3_600)
        #expect(await device.server.items(in: "home") == ["+eggs", "+milk"])
    }

    // MARK: An answer that never came

    @Test("an item whose answer was lost shows once beside others that read the same, and is on the list once")
    func lostAnswer() async throws {
        let device = try await Device.reading(["milk"])
        await device.server.loseAnswer(to: "cm_milk")
        try await device.queue(Self.add("cm_milk"))
        try await device.drain()
        #expect(await device.server.items(in: "home") == ["milk", "milk"])
        #expect(try await device.items() == ["milk", "milk"])
        try await device.sync.refresh()
        #expect(try await device.items() == ["milk", "milk"])
        // Read twice: the copy that came the first time is still not taken for one that was here before.
        await device.server.add("eggs", to: "home")
        await device.server.setChecked("item_cm_milk", true, in: "home")
        try await device.sync.refresh()
        #expect(try await device.items() == ["milk", "+milk", "eggs"])

        try await device.drain(after: 3_600)
        try await device.sync.refresh()
        #expect(await device.server.items(in: "home") == ["milk", "+milk", "eggs"])
        #expect(try await device.items() == ["milk", "+milk", "eggs"])
        #expect(try await device.saved()?.itemsBeforeUnanswered == nil)
    }

    @Test("two items with the same words whose answers were lost show as two")
    func twoLostAnswers() async throws {
        let device = try await Device.reading()
        for id in ["cm_one", "cm_two"] {
            await device.server.loseAnswer(to: id)
            try await device.queue(Self.add(id))
            try await device.drain()
        }
        await device.server.setChecked("item_cm_one", true, in: "home")
        try await device.sync.refresh()
        #expect(try await device.items() == ["+milk", "milk"])
        try await device.drain(after: 3_600)
        #expect(await device.server.items(in: "home") == ["+milk", "milk"])
        #expect(try await device.items() == ["+milk", "milk"])
    }

    @Test("an item that never arrived doesn't hide one that was there before")
    func addThatNeverArrived() async throws {
        let device = try await Device.reading(["milk"])
        await device.server.fail("cm_milk", .init(status: 503, code: "temporarily_unavailable"))
        try await device.queue(Self.add("cm_milk"))
        try await device.drain()
        #expect(try await device.queued().first?.mayBeOnServer == true)
        try await device.sync.refresh()
        #expect(try await device.items() == ["milk", "milk"])
    }

    @Test("an item someone took off before its answer came stays off")
    func removedBeforeAnswer() async throws {
        let device = try await Device.reading()
        await device.server.loseAnswer(to: "cm_milk")
        try await device.queue(Self.add("cm_milk"), Self.check("cm_check", Self.local("cm_milk")))
        try await device.drain()
        await device.server.removeItems(from: "home")
        try await device.drain(after: 3_600)
        #expect(try await device.queued().isEmpty)
        #expect(try await device.items() == [])
        #expect(await device.server.bodies["cm_check"] == nil)
    }

    // MARK: Reading while something changes

    @Test("a slow read holds up no change, and never puts an older list over it")
    func changeDuringRead() async throws {
        let device = try await Device.reading(["eggs"])
        await device.server.add("salt", to: "home")
        await device.server.whileNextReadTravels {
            try await device.queue(Self.add("cm_milk"), Self.check("cm_eggs", "item_eggs"))
            try await device.drain()
        }
        try await device.sync.refresh()
        #expect(try await device.saved()?.household(id: "home")?.lists[0].items.map(\.text) == ["eggs", "salt", "milk"])
        #expect(try await device.items() == ["+eggs", "salt", "milk"])
    }

    @Test("an item sent without an answer while the lists were being read shows once")
    func lostAnswerDuringRead() async throws {
        let device = try await Device.reading()
        await device.server.loseAnswer(to: "cm_milk")
        await device.server.add("salt", to: "home")
        await device.server.whileNextReadTravels {
            try await device.queue(Self.add("cm_milk"))
            try await device.drain()
        }
        try await device.sync.refresh()
        #expect(try await device.items() == ["salt", "milk"])
    }

    // MARK: Someone else got there first

    @Test("the last check sent wins, and what was already taken off stays off without a word")
    func alreadyGone() async throws {
        let device = try await Device.reading(["eggs", "salt"])
        await device.server.setChecked("item_eggs", true, in: "home")
        try await device.queue(Self.check("cm_eggs", "item_eggs", false))
        try await device.drain()
        #expect(await device.server.items(in: "home") == ["eggs", "salt"])

        await device.server.removeItems(from: "home")
        try await device.queue(Self.check("cm_gone", "item_salt"), Self.remove("cm_gone_too", "item_eggs"))
        #expect(try await device.drain().conflicts.isEmpty)
        #expect(try await device.queued().isEmpty)
        try await device.sync.refresh()
        #expect(try await device.items() == [])
    }

    @Test("an item for a list that was deleted is kept to say why, and never sent again")
    func deletedList() async throws {
        let device = try await Device.reading(["eggs"])
        await device.server.removeLists(from: "home")
        try await device.queue(Self.add("cm_milk"), Self.check("cm_check", Self.local("cm_milk")), Self.check("cm_eggs", "item_eggs"))
        #expect(try await device.drain().conflicts.map(\.message) == ["That list was deleted, so this wasn't added."])
        #expect(try await device.queued().first?.householdChange?.action == .add(text: "milk"))
        #expect(try await device.queued().map(\.clientMutationID) == ["cm_milk", "cm_check"])
        try await device.sync.refresh()
        #expect(try await device.items() == [])

        let sent = await device.server.count(of: "POST", "/api/v1/households")
        try await device.drain(after: 3_600)
        #expect(await device.server.count(of: "POST", "/api/v1/households") == sent)
        // Taken off here, nothing of it is left.
        try await device.queue(Self.remove("cm_remove", Self.local("cm_milk")))
        try await device.drain(after: 7_200)
        #expect(try await device.queued().isEmpty)
    }

    @Test("someone made view-only sees the list as it is, with the server's reason for each change it refused")
    func madeViewOnly() async throws {
        let device = try await Device.reading(["eggs"])
        await device.server.setMyRole("viewer", in: "home")
        try await device.queue(Self.add("cm_milk"), Self.check("cm_eggs", "item_eggs"))
        #expect(try await device.items() == ["+eggs", "milk"])
        try await device.drain()
        #expect(try await device.queued().map(\.refusal) == Array(repeating: "View-only members can't change shared lists.", count: 2))
        #expect(try await device.items() == ["eggs"])

        // Let in again, the next check replaces the refused one.
        await device.server.setMyRole("member", in: "home")
        try await device.queue(Self.check("cm_again", "item_eggs"))
        try await device.drain(after: 3_600)
        #expect(try await device.queued().map(\.clientMutationID) == ["cm_milk"])
        #expect(await device.server.items(in: "home") == ["+eggs"])
    }

    @Test("an error with no rule of its own is held like any other change's")
    func otherErrors() async throws {
        let device = try await Device.reading(["eggs"])
        await device.server.fail("cm_eggs", .init(status: 404, code: "not_found"))
        try await device.queue(Self.check("cm_eggs", "item_eggs"))
        #expect(try await device.drain().conflicts.count == 1)
        #expect(try await device.queued().map(\.refusal) == [nil])
    }

    // MARK: Leaving, being taken out, and signing out

    @Test("taken out of a household, it leaves this device; what was added there is kept to say why, and other households stay")
    func takenOut() async throws {
        let device = try await Device.reading(["eggs"])
        await device.server.start("cabin", items: ["wood"])
        try await device.sync.refresh()
        try await device.queue(
            Self.add("cm_milk"), Self.check("cm_check", Self.local("cm_milk")), Self.check("cm_eggs", "item_eggs"), Self.add("cm_logs", "logs", home: "cabin")
        )
        await device.server.removeMe(from: "home")
        try await device.sync.refresh()
        #expect(try await device.shown()?.all.map(\.id) == ["cabin"])
        #expect(try await device.items(home: "cabin") == ["wood", "logs"])

        try await device.drain()
        #expect(try await device.queued().map(\.clientMutationID) == ["cm_milk", "cm_check"])
        #expect(try await device.queued().first?.refusal == Self.goneHousehold)
        #expect(await device.server.items(in: "home") == ["eggs"])
        #expect(await device.server.items(in: "cabin") == ["wood", "logs"])
    }

    @Test("an item that arrived before the cook was taken out isn't said to be missing")
    func takenOutAfterLostAnswer() async throws {
        let device = try await Device.reading()
        await device.server.loseAnswer(to: "cm_milk")
        try await device.queue(Self.add("cm_milk"))
        try await device.drain()
        await device.server.removeMe(from: "home")
        try await device.sync.refresh()
        #expect(try await device.shown()?.all.isEmpty == true)
        try await device.drain(after: 3_600)
        #expect(try await device.queued().isEmpty)
        #expect(await device.server.items(in: "home") == ["milk"])
    }

    @Test("a refused check goes at the next read, whose list says all there is to say; what was added stays to say why it isn't there")
    func refusedCheck() async throws {
        let device = try await Device.reading(["eggs"])
        await device.server.setMyRole("viewer", in: "home")
        try await device.queue(Self.add("cm_milk"), Self.check("cm_eggs", "item_eggs"))
        try await device.drain()
        #expect(try await device.queued().map(\.clientMutationID) == ["cm_milk", "cm_eggs"])
        try await device.sync.refresh()
        #expect(try await device.queued().map(\.clientMutationID) == ["cm_milk"])
        #expect(try await device.items() == ["eggs"])
    }

    @Test("leaving drops the household and everything waiting for it, without a word")
    func leaving() async throws {
        let device = try await Device.reading(["eggs"])
        await device.server.start("cabin")
        try await device.sync.refresh()
        let ownList = NativeQueuedMutation.planShop(for: MealPlanDay("2026-12-28")!.week(startingOn: 1), clientMutationID: "cm_shop", createdAt: Self.createdAt)
        try await device.queue(Self.add("cm_milk"), Self.add("cm_logs", "logs", home: "cabin"), ownList)
        let answer = try await device.sync.send(.removeMember(householdID: "home", userID: "chef_ari"), clientMutationID: "cm_leave")
        #expect(answer.household == nil)
        #expect(try await device.shown()?.all.map(\.id) == ["cabin"])
        #expect(try await device.queued().map(\.clientMutationID) == ["cm_logs", "cm_shop"])
    }

    @Test("signing out takes shared lists off the device and keeps unsent items for their own cook")
    func signOut() async throws {
        let device = try await Device.reading(["eggs"])
        try await device.queue(Self.add("cm_milk"))
        // Someone else signs in on this device, then signs out again.
        let other = Device(store: device.store, server: FakeHouseholdServer(), accountID: "chef_sam")
        try await other.drain()
        #expect(try await other.shown() == nil)
        #expect(try await other.queued().isEmpty)
        #expect(await other.server.requests.isEmpty)
        // What the first cook's sync still had on its way finds someone else here.
        try await device.sync.refresh()
        await #expect(throws: HouseholdChangeError.notSignedIn) {
            try await device.sync.send(.start(name: "Mine"), clientMutationID: "cm_start")
        }
        #expect(try await other.shown() == nil)

        try await device.drain()
        #expect(await device.server.items(in: "home") == ["eggs", "milk"])
        try await device.sync.refresh()
        #expect(try await device.items() == ["eggs", "milk"])
    }

    @Test("an answer that arrives after someone else signed in is not saved for them")
    func signInDuringAnswer() async throws {
        let device = try await Device.reading(["eggs"])
        let other = Device(store: device.store, server: FakeHouseholdServer(), accountID: "chef_sam")
        await device.server.add("salt", to: "home")
        await device.server.whileNextReadTravels { try await other.drain() }
        try await device.sync.refresh()
        #expect(try await other.saved() == nil)

        try await device.drain()
        await device.server.whileNextChangeTravels { try await other.drain() }
        await #expect(throws: HouseholdChangeError.notSignedIn) {
            try await device.sync.send(.start(name: "Mine"), clientMutationID: "cm_start")
        }
        #expect(try await other.saved() == nil)
    }

    // MARK: Changes that need a connection

    @Test("a household is started, shared, joined, renamed and given lists, and the device has each as it is answered")
    func householdChanges() async throws {
        let device = Device(store: InMemoryNativeSyncStore(accountID: "chef_ari", environment: .local, checkpoint: nil, queue: NativeMutationQueue()), server: FakeHouseholdServer())
        let sync = device.sync
        let started = try #require(try await sync.send(.start(name: "Home"), clientMutationID: "cm_home").household)
        #expect(started.myRole == .owner)
        #expect(try await device.shown()?.all == [started])

        let renamed = try #require(try await sync.send(.rename(householdID: started.id, name: "Ours", baseVersion: started.version), clientMutationID: "cm_name").household)
        #expect(try await device.shown()?.all == [renamed])
        #expect(renamed.name == "Ours")
        await #expect(throws: APITransportError.self) {
            try await sync.send(.rename(householdID: started.id, name: "Late", baseVersion: started.version), clientMutationID: "cm_late")
        }

        let listID = try #require(try await sync.send(.addList(householdID: started.id, name: "Groceries"), clientMutationID: "cm_list").listID)
        try await device.queue(.householdAddItem("milk", to: listID, in: started.id, clientMutationID: "cm_milk", createdAt: Self.createdAt))
        try await device.drain()
        let list = try #require(try await device.sync.send(.addList(householdID: started.id, name: "Market"), clientMutationID: "cm_market").household?.lists.first)
        #expect(list.items.map(\.text) == ["milk"])
        #expect(list.canDelete)

        // Deleting a list drops what still waited for it.
        try await device.queue(.householdAddItem("eggs", to: listID, in: started.id, clientMutationID: "cm_eggs", createdAt: Self.createdAt))
        _ = try await sync.send(.deleteList(householdID: started.id, listID: listID, baseVersion: list.version), clientMutationID: "cm_delete")
        #expect(try await device.shown()?.household(id: started.id)?.lists.map(\.name) == ["Market"])
        #expect(try await device.queued().isEmpty)
        #expect(await device.server.bodies["cm_delete"]?["baseVersion"] == .string(list.version))

        await device.server.start("cabin")
        await device.server.removeMe(from: "cabin")
        let joined = try await sync.send(.join(inviteURL: URL(string: "https://spoonjoy.app/join/cabin")!), clientMutationID: "cm_join")
        #expect(joined.joined == true)
        // In the order the server lists them, so the next read moves nothing.
        #expect(try await device.shown()?.all.map(\.id) == ["cabin", started.id])

        await device.server.setMyRole("owner", in: "cabin")
        let jules = try #require(joined.household?.members.first)
        await #expect(throws: APITransportError.self) {
            try await sync.send(.setRole(householdID: "cabin", userID: jules.id, role: .viewer, baseVersion: "old"), clientMutationID: "cm_old_role")
        }
        let demoted = try await sync.send(.setRole(householdID: "cabin", userID: jules.id, role: .viewer, baseVersion: jules.version), clientMutationID: "cm_role")
        #expect(demoted.household?.members.first?.role == .viewer)
        try await device.queue(Self.add("cm_wood", "wood", home: "cabin"))
        let alone = try await sync.send(.removeMember(householdID: "cabin", userID: jules.id), clientMutationID: "cm_out")
        #expect(alone.household?.members.map(\.id) == ["chef_ari"])
        // Taking someone else out drops nothing of one's own.
        #expect(try await device.queued().map(\.clientMutationID) == ["cm_wood"])
    }

    @Test("a list someone just added to isn't deleted, and what waits for it stays")
    func deleteOfAChangedList() async throws {
        let device = try await Device.reading(["eggs"], role: "owner")
        let list = try #require(try await device.shown()?.household(id: "home")?.lists.first)
        await device.server.add("salt", to: "home")
        try await device.queue(Self.add("cm_milk"))
        await #expect(throws: APITransportError.self) {
            try await device.sync.send(.deleteList(householdID: "home", listID: list.id, baseVersion: list.version), clientMutationID: "cm_delete")
        }
        #expect(try await device.queued().count == 1)
        try await device.sync.refresh()
        #expect(try await device.items() == ["eggs", "salt", "milk"])
    }

    @Test("the last owner can't leave the others, and nothing of theirs is dropped for trying")
    func lastOwner() async throws {
        let device = try await Device.reading(["eggs"], role: "owner")
        try await device.sync.refresh()
        let jules = try #require(try await device.shown()?.household(id: "home")?.members.first)
        _ = try await device.sync.send(.setRole(householdID: "home", userID: jules.id, role: .member, baseVersion: jules.version), clientMutationID: "cm_role")
        try await device.queue(Self.add("cm_milk"))
        await #expect(throws: APITransportError.self) {
            try await device.sync.send(.removeMember(householdID: "home", userID: "chef_ari"), clientMutationID: "cm_leave")
        }
        #expect(try await device.items() == ["eggs", "milk"])
        #expect(try await device.queued().count == 1)
    }

    @Test("a late answer to a change on the household's page never undoes what the server took meanwhile", arguments: [true, false])
    func changeOnPageDuringDrain(canReadAgain: Bool) async throws {
        let device = try await Device.reading(["eggs"], role: "owner")
        let home = try #require(try await device.shown()?.household(id: "home"))
        await device.server.whileNextChangeTravels {
            try await device.queue(Self.add("cm_milk"), Self.check("cm_eggs", "item_eggs"))
            try await device.drain()
            await device.server.setOnline(canReadAgain)
        }
        _ = try await device.sync.send(.rename(householdID: "home", name: "Ours", baseVersion: home.version), clientMutationID: "cm_name")
        #expect(try await device.items() == ["+eggs", "milk"])
        let name = try await device.shown()?.household(id: "home")?.name
        #expect(name == (canReadAgain ? "Ours" : "Home home"))
        await device.server.setOnline(true)
        try await device.sync.refresh()
        #expect(try await device.shown()?.household(id: "home")?.name == "Ours")
    }

    @Test("a household left while another change to it was on its way stays gone")
    func leaveDuringRename() async throws {
        let device = try await Device.reading()
        await device.server.setMyRole("owner", in: "home")
        try await device.sync.refresh()
        let home = try #require(try await device.shown()?.household(id: "home"))
        await device.server.whileNextChangeTravels {
            _ = try await device.sync.send(.removeMember(householdID: "home", userID: "chef_ari"), clientMutationID: "cm_leave")
            await device.server.setOnline(false)
        }
        _ = try await device.sync.send(.rename(householdID: "home", name: "Ours", baseVersion: home.version), clientMutationID: "cm_name")
        #expect(try await device.shown()?.all.isEmpty == true)
        // Leaving again, as when the first answer was lost, is no error.
        await device.server.setOnline(true)
        let again = try await device.sync.send(.removeMember(householdID: "home", userID: "chef_ari"), clientMutationID: "cm_leave_again")
        #expect(again.household == nil)
    }

    @Test("an item the server took is saved before the next change is sent, so it stays if the app quits then")
    func quitAfterAnswer() async throws {
        let device = try await Device.reading(["eggs"])
        await device.server.whileNextChangeTravels {
            await device.server.whileNextChangeTravels {
                let queued = try await device.queued().map(\.clientMutationID)
                let items = try await device.items()
                #expect(queued == ["cm_eggs"])
                #expect(items == ["+eggs", "milk"])
            }
        }
        try await device.queue(Self.add("cm_milk"), Self.check("cm_eggs", "item_eggs"))
        #expect(try await device.drain().drainedMutations.count == 2)
    }

    @Test("reading again when nothing changed writes nothing")
    func unchangedRead() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-household-read-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = try FileBackedNativeSyncStore(fileURL: file)
        try await store.saveQueue(NativeMutationQueue(), accountID: "chef_ari", environment: .local, upsertingCachedRecords: [], deletingCachedRecordKeys: [])
        let device = try await Device.reading(["eggs"], store: store)
        try FileManager.default.removeItem(at: file)
        try await device.sync.refresh()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("an invite whose link was lost is turned off, and another is made")
    func lostInvite() async throws {
        let device = try await Device.reading(role: "owner")
        await device.server.loseAnswer(to: "cm_invite")
        await #expect(throws: APITransportError.self) { try await device.sync.invite(to: "home", as: .member, clientMutationID: "cm_invite") }
        let link = try await device.sync.invite(to: "home", as: .member, clientMutationID: "cm_invite")
        #expect(link.absoluteString == "https://spoonjoy.app/join/cm_invite-again")
        #expect(try await device.shown()?.household(id: "home")?.invites.map(\.id) == ["cm_invite-again"])
    }

    @Test("a server that never says an invite's link is asked only so often, and no invite is left on")
    func inviteWithoutLink() async throws {
        let device = try await Device.reading(role: "owner")
        await device.server.hideInviteLinks()
        await #expect(throws: HouseholdChangeError.noInviteLink) { try await device.sync.invite(to: "home", as: .member, clientMutationID: "cm_invite") }
        #expect(try await device.shown()?.household(id: "home")?.invites.isEmpty == true)
    }

    @Test("a household changed on its page keeps what is waiting for its list, and an unanswered item still shows once")
    func changeWhileWaiting() async throws {
        let device = try await Device.reading(role: "owner")
        await device.server.loseAnswer(to: "cm_milk")
        try await device.queue(Self.add("cm_milk"))
        try await device.drain()
        let home = try #require(try await device.shown()?.household(id: "home"))
        _ = try await device.sync.send(.rename(householdID: "home", name: "Ours", baseVersion: home.version), clientMutationID: "cm_name")
        #expect(try await device.items() == ["milk"])
    }

    @Test("a change to a list this device doesn't have, or a stored change that lacks its parts, changes nothing")
    func strayChanges() async throws {
        let device = try await Device.reading(["eggs"])
        let households = try #require(try await device.shown())
        #expect(households.applying(HouseholdItemChange(householdID: "elsewhere", listID: "list", itemID: "item", action: .remove)) == households)
        #expect(households.applying(HouseholdItemChange(householdID: "home", listID: "list_home", itemID: "item_none", action: .check(true))) == households)
        #expect(households.applying(NativeQueuedMutation.recipeDelete(recipeID: "soup", clientMutationID: "cm_delete", createdAt: "2026-12-28T00:00:00.000Z")) == households)
        let whole = String(decoding: try JSONEncoder().encode(Self.check("cm_check", "item_eggs")), as: UTF8.self)
        let stored = Data(whole.replacingOccurrences(of: "\"householdItemId\"", with: "\"lost\"").utf8)
        let mutation = try JSONDecoder().decode(NativeQueuedMutation.self, from: stored)
        #expect(mutation.householdChange == nil)
        #expect(mutation.dependencyKey == "household:item:")
    }
}
