import Foundation
import OuroReins
import SpoonjoyCore

struct HouseholdNameInput: ReinsInput { let name: String }
struct HouseholdListInput: ReinsInput { let list: String }
struct HouseholdPersonInput: ReinsInput { let person: String }
struct HouseholdRoleInput: ReinsInput { let role: String }
struct HouseholdInviteInput: ReinsInput { let invite: String }

// MARK: - Cook together, on Kitchen

extension SpoonjoyReinsShell {
    private var cookTogether: CookTogether {
        CookTogether(households: content.households, reading: page.householdReading)
    }

    /// `CookTogetherSection`. Nil while it is hidden.
    var cookTogetherState: ReinsValue? {
        switch cookTogether {
        case .hidden:
            return nil
        case .couldNotRead:
            return ["problem": "Couldn’t load your households"]
        case .households(let households):
            let form = page.startHousehold
            let rows: [ReinsValue] = households.map { ["name": .string($0.name), "people": .string($0.peopleCount)] }
            return [
                "households": .array(rows),
                "typed": form.isStarting ? .string(form.startName) : .null,
                "failure": Self.words(form.failure),
            ]
        }
    }

    var cookTogetherActions: [ReinsAction] {
        switch cookTogether {
        case .hidden:
            return []
        case .couldNotRead:
            return [ReinsAction("retryHouseholds", "Try again to load your households") { [unowned self] in await self.readHouseholds() }]
        case .households(let households):
            var actions: [ReinsAction] = []
            if !households.isEmpty {
                actions.append(ReinsAction("openHousehold", "Open a household", input: HouseholdNameInput.self) { [unowned self] input in
                    guard let household = households.first(where: { $0.name == input.name }) else { return }
                    await self.openHousehold(household.id)
                }.narrowed(Self.input("name", oneOf: households.map(\.name))))
            }
            guard page.startHousehold.isStarting else {
                actions.append(ReinsAction("startHousehold", households.isEmpty ? "Start a household" : "Start another household") { [unowned self] in
                    self.page.startHousehold.isStarting = true
                })
                return actions
            }
            actions.append(ReinsAction("typeHouseholdName", "Type the new household's name", input: HouseholdNameInput.self) { [unowned self] input in
                self.page.startHousehold.startName = input.name
            })
            actions.append(ReinsAction("cancelHousehold", "Cancel starting a household") { [unowned self] in
                self.page.startHousehold.isStarting = false
            })
            if let start = page.startHousehold.start {
                actions.append(ReinsAction("createHousehold", "Start") { [unowned self] in
                    let id = self.page.startHousehold.begin(start)
                    do {
                        let household = try await self.store.changeHousehold(start, clientMutationID: id).household
                        self.page.startHousehold.finish(start)
                        if let household {
                            await self.openHousehold(household.id)
                        }
                    } catch {
                        self.page.startHousehold.fail(start, error, in: nil)
                    }
                })
            }
            return actions
        }
    }

    /// The page reads the households as it appears.
    private func openHousehold(_ id: String) async {
        move { $0.openHouseholdFromKitchen(id) }
        await readHouseholds()
    }

    private func readHouseholds() async {
        do {
            try await store.refreshHouseholds()
            page.householdReading.record(nil)
        } catch {
            page.householdReading.record(error)
        }
    }

    private static func words(_ failure: HouseholdChangeFailure?) -> ReinsValue {
        failure.map { .string("\($0.title). \($0.message)") } ?? .null
    }

    private static func input(_ name: String, oneOf values: [String]) -> ReinsSchema {
        .object(properties: [name: .oneOf(Array(Set(values)).sorted())], required: [name])
    }
}

// MARK: - A household's page

extension SpoonjoyReinsShell {
    /// `HouseholdView`.
    func householdNode(_ id: String) -> ReinsNode {
        let form = page.householdForms[id] ?? HouseholdForm()
        let refresh = ReinsAction("refresh", "Read the household again, as pulling the page down or coming back to the app does") { [unowned self] in
            await self.readHouseholds()
        }
        let close = ReinsAction("backToKitchen", "Back to Kitchen") { [unowned self] in self.closeHousehold(id) }
        switch HouseholdPage(id: id, households: content.households, reading: page.householdReading, form: form) {
        case .loading:
            return ReinsNode("household", state: ["page": "loading"], actions: [refresh])
        case .leaving:
            return ReinsNode("household", state: ["page": "leaving"], actions: [])
        case .couldNotRead:
            return ReinsNode("household", state: ["page": "Couldn’t load this household"], actions: [refresh])
        case .gone:
            return ReinsNode("household", state: ["page": "You’re no longer in this household"], actions: [refresh, close])
        case .open(let household):
            var actions = [refresh]
            actions += listActions(household, form)
            if household.isOwner {
                actions += peopleActions(household, form)
                actions += inviteActions(household, form)
                actions += nameActions(household, form)
            }
            actions += questionActions(household, form)
            return ReinsNode("household", state: state(of: household, form), actions: actions)
        }
    }

    private func state(of household: Household, _ form: HouseholdForm) -> ReinsValue {
        let lists: [ReinsValue] = household.lists.map { ["name": .string($0.name), "summary": .string($0.summary)] }
        let people: [ReinsValue] = household.members.map { person in
            ["name": .string(person.username), "role": .string(person.role.title), "isYou": .bool(person.id == content.trustedAccountID)]
        }
        let invites: [ReinsValue] = household.invites.map { ["id": .string($0.id), "role": .string($0.role.title)] }
        var places: [HouseholdChangeFailure.Place] = [.lists, .people, .invite, .name, .leave]
        places += household.lists.map { HouseholdChangeFailure.Place.list(id: $0.id) }
        places += household.members.map { HouseholdChangeFailure.Place.person(id: $0.id) }
        let failure = places.compactMap { form.failure(at: $0, in: household) }.first
        return [
            "page": "open",
            "title": .string(household.name),
            "people": .array(people),
            "lists": .array(lists),
            "typedList": .string(form.listName),
            "invites": .array(invites),
            "link": form.link.map { .string($0.url.absoluteString) } ?? .null,
            "name": .string(form.name(of: household)),
            "leaving": household.leaving == .needsAnotherOwner ? "To leave, make someone else an owner first." : .null,
            "question": Self.words(form.question, in: household),
            "failure": Self.words(failure),
        ]
    }

    private static func words(_ question: HouseholdForm.Question?, in household: Household) -> ReinsValue {
        switch question {
        case .deleteList(let id, _):
            household.lists.first { $0.id == id }.map { .string("Delete \($0.name)?") } ?? .null
        case .removeMember(let id):
            household.members.first { $0.id == id }.map { .string("Remove \($0.username)?") } ?? .null
        case .leave:
            .string("Leave \(household.name)?")
        case nil:
            .null
        }
    }

    private func listActions(_ household: Household, _ form: HouseholdForm) -> [ReinsAction] {
        var actions: [ReinsAction] = []
        if household.canChangeLists {
            actions.append(ReinsAction("typeListName", "Type the new list's name", input: HouseholdNameInput.self) { [unowned self] input in
                self.edit(household.id) { $0.listName = input.name }
            })
        }
        if household.canChangeLists, let addList = form.addList(to: household) {
            actions.append(ReinsAction("addList", "Add the list") { [unowned self] in await self.send(addList, in: household) })
        }
        let deletable = household.lists.filter(\.canDelete)
        if !deletable.isEmpty {
            actions.append(ReinsAction("deleteList", "Delete a list, which asks first", input: HouseholdListInput.self) { [unowned self] input in
                guard let list = deletable.first(where: { $0.name == input.list }) else { return }
                self.edit(household.id) { $0.question = .deleteList(id: list.id, baseVersion: list.version) }
            }.narrowed(Self.input("list", oneOf: deletable.map(\.name))))
        }
        return actions
    }

    private func peopleActions(_ household: Household, _ form: HouseholdForm) -> [ReinsAction] {
        let others = household.members.filter { $0.id != content.trustedAccountID }
        guard !others.isEmpty else {
            return []
        }
        var actions = [
            ReinsAction("openPerson", "Open what you can change about someone", input: HouseholdPersonInput.self) { [unowned self] input in
                self.edit(household.id) { form in
                    form.question = nil
                    form.openPerson = others.first { $0.username == input.person }?.id
                }
            }.narrowed(Self.input("person", oneOf: others.map(\.username))),
        ]
        guard let person = others.first(where: { $0.id == form.openPerson }) else {
            return actions
        }
        actions.append(ReinsAction("setRole", "Choose what \(person.username) can do", input: HouseholdRoleInput.self) { [unowned self] input in
            guard let role = HouseholdRole(rawValue: input.role), role != person.role else { return }
            await self.send(.setRole(householdID: household.id, userID: person.id, role: role, baseVersion: person.version), in: household)
        }.narrowed(Self.input("role", oneOf: HouseholdRole.everyRole.map(\.rawValue))))
        if person.role != .owner {
            actions.append(ReinsAction("removePerson", "Remove \(person.username), which asks first") { [unowned self] in
                self.edit(household.id) { $0.question = .removeMember(userID: person.id) }
            })
        }
        return actions
    }

    private func inviteActions(_ household: Household, _ form: HouseholdForm) -> [ReinsAction] {
        var actions: [ReinsAction] = []
        if form.link != nil {
            actions.append(ReinsAction("doneWithInvite", "Done with the invite link") { [unowned self] in
                self.edit(household.id) { $0.dismissLink() }
            })
        } else {
            let role = form.inviteRole
            actions.append(ReinsAction("chooseInviteRole", "Choose what the invite lets someone in as", input: HouseholdRoleInput.self) { [unowned self] input in
                guard let role = HouseholdRole(rawValue: input.role) else { return }
                self.edit(household.id) { $0.inviteRole = role }
            }.narrowed(Self.input("role", oneOf: HouseholdRole.invitable.map(\.rawValue))))
            actions.append(ReinsAction("makeInvite", "Make invite link") { [unowned self] in
                await self.send(.invite(householdID: household.id, role: role), in: household) { id in
                    let url = try await self.store.inviteToHousehold(id: household.id, as: role, clientMutationID: id)
                    self.edit(household.id) { $0.finishInvite(as: role, to: household, link: url) }
                }
            })
        }
        if !household.invites.isEmpty {
            actions.append(ReinsAction("turnOffInvite", "Turn off an invite", input: HouseholdInviteInput.self) { [unowned self] input in
                await self.send(.turnOffInvite(householdID: household.id, inviteID: input.invite), in: household)
            }.narrowed(Self.input("invite", oneOf: household.invites.map(\.id))))
        }
        return actions
    }

    private func nameActions(_ household: Household, _ form: HouseholdForm) -> [ReinsAction] {
        var actions = [
            ReinsAction("typeName", "Type the household's name", input: HouseholdNameInput.self) { [unowned self] input in
                self.edit(household.id) { $0.type(name: input.name, for: household) }
            },
        ]
        if let rename = form.rename(household) {
            actions.append(ReinsAction("saveName", "Save name") { [unowned self] in await self.send(rename, in: household) })
        }
        return actions
    }

    /// Leave household, and the answers to the question the page is asking.
    private func questionActions(_ household: Household, _ form: HouseholdForm) -> [ReinsAction] {
        var actions: [ReinsAction] = []
        guard let accountID = content.trustedAccountID else {
            return actions
        }
        if household.leaving != .needsAnotherOwner, form.question != .leave {
            actions.append(ReinsAction("leave", "Leave household, which asks first") { [unowned self] in
                self.edit(household.id) { $0.question = .leave }
            })
        }
        let confirmed: HouseholdChange
        switch form.question {
        case .deleteList(let id, let baseVersion):
            confirmed = .deleteList(householdID: household.id, listID: id, baseVersion: baseVersion)
        case .removeMember(let id):
            confirmed = .removeMember(householdID: household.id, userID: id)
        case .leave:
            confirmed = .removeMember(householdID: household.id, userID: accountID)
        case nil:
            return actions
        }
        actions.append(ReinsAction("confirm", "Yes, do it") { [unowned self] in await self.send(confirmed, in: household) })
        actions.append(ReinsAction("keep", "Keep") { [unowned self] in self.edit(household.id) { $0.question = nil } })
        return actions
    }

    private func edit(_ id: String, _ change: (inout HouseholdForm) -> Void) {
        change(&page.householdForms[id, default: HouseholdForm()])
    }

    private func send(_ change: HouseholdChange, in household: Household) async {
        await send(change, in: household) { [unowned self] id in
            _ = try await self.store.changeHousehold(change, clientMutationID: id)
            self.edit(household.id) { $0.finish(change) }
            if self.page.householdForms[household.id]?.isLeaving == true {
                self.closeHousehold(household.id)
            }
        }
    }

    private func send(_ change: HouseholdChange, in household: Household, _ work: @MainActor (_ clientMutationID: String) async throws -> Void) async {
        var form = page.householdForms[household.id] ?? HouseholdForm()
        let id = form.begin(change, by: content.trustedAccountID)
        page.householdForms[household.id] = form
        do {
            try await work(id)
        } catch {
            edit(household.id) { $0.fail(change, error, in: household) }
        }
    }

    /// Back to Kitchen, if this page is the one showing. What was typed on it goes with the page.
    private func closeHousehold(_ id: String) {
        guard navigation.route == .household(id: id) else {
            return
        }
        navigate(to: .kitchen)
        page.householdForms[id] = nil
    }
}
