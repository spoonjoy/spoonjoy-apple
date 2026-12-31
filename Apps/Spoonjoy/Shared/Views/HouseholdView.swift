import OuroHX
import SpoonjoyCore
import SwiftUI

/// What the pages about households ask of the store. Each change is answered on the page that asked.
struct HouseholdActions {
    var refresh: @MainActor @Sendable () async throws -> Void = {}
    var change: @MainActor @Sendable (_ change: HouseholdChange, _ clientMutationID: String) async throws -> HouseholdAnswer = { _, _ in
        throw HouseholdChangeError.notSignedIn
    }
    var invite: @MainActor @Sendable (_ householdID: String, _ role: HouseholdRole, _ clientMutationID: String) async throws -> URL = { _, _, _ in
        throw HouseholdChangeError.notSignedIn
    }
}

/// Who someone cooks with: the lists they share, who can do what, invites, its name, and leaving.
struct HouseholdView: View {
    let id: String
    let households: Households?
    let accountID: String?
    /// False while another page or tab covers it, so it stops asking for changes.
    let isOnScreen: Bool
    let actions: HouseholdActions
    let openList: (SharedShoppingList.ID) -> Void
    /// Back to Kitchen, if this page is the one showing.
    let close: () -> Void

    @OuroKeptState private var form: HouseholdForm
    /// The change on its way. One goes at a time.
    @State private var sending: HouseholdChange?
    @State private var reading = HouseholdReading.answered
    @State private var updates = SharedShoppingRefresh()
    /// Counts confirmed deletes, removals and leavings, so each plays its warning.
    @State private var confirmedCount = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let failureID = "household.failure"

    init(
        id: String,
        households: Households?,
        accountID: String?,
        isOnScreen: Bool,
        actions: HouseholdActions,
        openList: @escaping (SharedShoppingList.ID) -> Void,
        close: @escaping () -> Void
    ) {
        self.id = id
        self.households = households
        self.accountID = accountID
        self.isOnScreen = isOnScreen
        self.actions = actions
        self.openList = openList
        self.close = close
        // One household's typing never shows on another's page.
        _form = OuroKeptState(wrappedValue: HouseholdForm(), "household.\(id)")
    }

    var body: some View {
        ScrollViewReader { proxy in
            KitchenTablePage {
                content
            }
            // What went wrong opens under what was pressed, which can be the last thing on screen.
            .onChange(of: form.failure) { _, failure in
                guard failure != nil else { return }
                Task { @MainActor in
                    withOuroAnimation(.layout, reduceMotion: reduceMotion) { proxy.scrollTo(Self.failureID) }
                }
            }
        }
        .kitchenHaptic(.destructiveConfirm, trigger: confirmedCount)
        .reloadsOnPull { await refresh() }
        .task(id: Watching(isShowing: isOnScreen && scenePhase != .background, waitsForSomeone: waitsForSomeone)) {
            guard isOnScreen, scenePhase != .background else {
                return
            }
            await refresh()
            // Someone may be joining right now.
            while waitsForSomeone, !Task.isCancelled {
                try? await Task.sleep(for: updates.wait)
                await refresh()
            }
        }
        .onChange(of: isOnScreen, initial: true) {
            // The leaving was answered while another tab was showing.
            if isOnScreen, form.isLeaving, sending == nil {
                close()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("household.root")
    }

    private struct Watching: Equatable {
        let isShowing: Bool
        let waitsForSomeone: Bool
    }

    private var waitsForSomeone: Bool {
        !(households?.household(id: id)?.invites.isEmpty ?? true)
    }

    private func refresh() async {
        do {
            try await actions.refresh()
            reading.record(nil, isCancelled: Task.isCancelled)
            updates.record(succeeded: true)
        } catch {
            reading.record(error, isCancelled: Task.isCancelled)
            if !Task.isCancelled {
                updates.record(succeeded: false)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch HouseholdPage(id: id, households: households, reading: reading, form: form) {
        case .loading:
            OuroSkeleton(.row, count: 4)
        case .leaving:
            OuroSpinner(label: "Leaving")
        case .couldNotRead:
            OuroEmptyState(
                "Couldn’t load this household",
                description: "Check your connection, then try again.",
                alignment: .leading,
                variant: .outline
            ) {
                Button("Try again") { Task { await refresh() } }
                    .buttonStyle(.ouro(.solid))
                    .accessibilityIdentifier("household.tryAgain")
            }
        case .gone:
            OuroEmptyState(
                "You’re no longer in this household",
                description: "It was deleted, or you left it or were taken out of it.",
                alignment: .leading,
                variant: .outline
            ) {
                Button("Back to Kitchen", action: close)
                    .buttonStyle(.ouro(.solid))
                    .accessibilityIdentifier("household.gone.close")
            }
        case .open(let household):
            KitchenTableHeader(title: household.name, subtitle: household.peopleCount)
            lists(household)
            people(household)
            if household.isOwner {
                invites(household)
                name(household)
            }
            leave(household)
        }
    }

    // MARK: Lists

    private func lists(_ household: Household) -> some View {
        KitchenTableSection(title: "Lists") {
            OuroItemGroup(empty: household.canChangeLists ? nil : "No lists yet.") {
                ForEach(household.lists) { list in
                    VStack(alignment: .leading, spacing: 8) {
                        listRow(list, in: household)
                        if case .deleteList(id: list.id, baseVersion: let version) = form.question {
                            question(
                                "Delete \(list.name)?",
                                "It goes for everyone in the household.",
                                confirm: "Delete",
                                .deleteList(householdID: household.id, listID: list.id, baseVersion: version),
                                in: household
                            )
                        }
                        failure(at: .list(id: list.id), in: household)
                    }
                }
            }
            if household.canChangeLists {
                let addList = form.addList(to: household)
                HouseholdNameField(
                    label: "New list",
                    placeholder: "e.g. Groceries",
                    button: "Add",
                    text: $form.listName,
                    canSend: addList != nil,
                    isSending: addList != nil && sending == addList,
                    isBusy: sending != nil,
                    identifier: "household.newList"
                ) { send(addList, in: household) }
            }
            failure(at: .lists, in: household)
        }
    }

    @ViewBuilder private func listRow(_ list: Household.List, in household: Household) -> some View {
        let open = { openList(SharedShoppingList.ID(householdID: household.id, listID: list.id)) }
        if list.canDelete {
            OuroItem(list.name, description: list.summary, systemImage: "cart", onPress: open) {
                HouseholdRowButton(name: "Delete \(list.name)", systemImage: "trash") {
                    ask(.deleteList(id: list.id, baseVersion: list.version))
                }
                .disabled(sending != nil)
            }
        } else {
            OuroItem(list.name, description: list.summary, systemImage: "cart", onPress: open)
        }
    }

    // MARK: People

    private func people(_ household: Household) -> some View {
        KitchenTableSection(title: "People") {
            OuroItemGroup {
                ForEach(household.members) { person in
                    VStack(alignment: .leading, spacing: 8) {
                        personRow(person, in: household)
                        if household.isOwner, form.openPerson == person.id {
                            choices(for: person, in: household)
                        }
                        failure(at: .person(id: person.id), in: household)
                    }
                }
            }
            failure(at: .people, in: household)
        }
    }

    private func personRow(_ person: Household.Member, in household: Household) -> some View {
        let isMe = person.id == accountID
        let isOpen = form.openPerson == person.id
        return OuroItem(isMe ? "\(person.username) (you)" : person.username, mediaSize: .md) {
            OuroAvatar(name: person.username, url: person.photoURL, size: .md)
        } actions: {
            OuroBadge(person.role.title, tone: .secondary, variant: .soft)
            if household.isOwner, !isMe {
                HouseholdRowButton(name: "Actions for \(person.username)", systemImage: isOpen ? "chevron.up" : "ellipsis") {
                    withOuroAnimation(.layout, reduceMotion: reduceMotion) {
                        form.question = nil
                        form.openPerson = isOpen ? nil : person.id
                    }
                }
                .accessibilityValue(isOpen ? "Open" : "Closed")
            }
        }
    }

    private func choices(for person: Household.Member, in household: Household) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HouseholdRoleChoices(roles: HouseholdRole.everyRole, chosen: person.role, sending: roleBeingSet(for: person)) { role in
                guard role != person.role else {
                    return
                }
                send(.setRole(householdID: household.id, userID: person.id, role: role, baseVersion: person.version), in: household)
            }
            .disabled(sending != nil)
            if person.role == .owner {
                note("To remove them, first make them a member.")
            } else if form.question == .removeMember(userID: person.id) {
                question(
                    "Remove \(person.username)?",
                    "They lose what the household shares. You can invite them again later.",
                    confirm: "Remove",
                    .removeMember(householdID: household.id, userID: person.id),
                    in: household
                )
            } else {
                Button("Remove \(person.username)") { ask(.removeMember(userID: person.id)) }
                    .buttonStyle(.ouro(.outline, tone: .destructive))
                    .disabled(sending != nil)
                    .accessibilityIdentifier("household.person.remove")
            }
        }
    }

    private func roleBeingSet(for person: Household.Member) -> HouseholdRole? {
        guard case .setRole(_, let userID, let role, _) = sending, userID == person.id else {
            return nil
        }
        return role
    }

    // MARK: Invites

    private func invites(_ household: Household) -> some View {
        KitchenTableSection(title: "Invite someone") {
            if let link = form.link {
                newInvite(link, to: household)
            } else {
                makeInvite(to: household)
            }
            failure(at: .invite, in: household)
            if !household.invites.isEmpty {
                OuroItemGroup("Waiting to join") {
                    ForEach(household.invites) { invite in
                        waitingInvite(invite, in: household)
                    }
                }
            }
        }
    }

    private func newInvite(_ link: HouseholdForm.InviteLink, to household: Household) -> some View {
        OuroBanner(
            link.role == .viewer
                ? "Lets one person join and see what you share. Works for 14 days."
                : "Lets one person join as a member. Works for 14 days.",
            description: "Share it now. You can’t see this link again.",
            icon: .none
        ) {
            HStack(spacing: 12) {
                ShareLink("Share invite", item: link.url, subject: Text("Join \(household.name) on Spoonjoy"))
                    .buttonStyle(.ouro(.solid, size: .sm))
                    .accessibilityIdentifier("household.invite.share")
                Button("Done") {
                    withOuroAnimation(.layout, reduceMotion: reduceMotion) { form.dismissLink() }
                }
                .buttonStyle(.ouro(.outline, tone: .secondary, size: .sm))
                .accessibilityIdentifier("household.invite.done")
            }
        }
    }

    @ViewBuilder private func makeInvite(to household: Household) -> some View {
        let invite = HouseholdChange.invite(householdID: household.id, role: form.inviteRole)
        HouseholdRoleChoices(roles: HouseholdRole.invitable, chosen: form.inviteRole, sending: nil) { form.inviteRole = $0 }
            .disabled(sending != nil)
        Button { sendInvite(invite, as: form.inviteRole, to: household) } label: {
            HouseholdSendLabel(title: "Make invite link", isSending: sending == invite)
        }
        .buttonStyle(.ouro(.outline, tone: .secondary))
        .disabled(sending != nil)
        .accessibilityIdentifier("household.invite.make")
    }

    private func waitingInvite(_ invite: Household.Invite, in household: Household) -> some View {
        let turnOff = HouseholdChange.turnOffInvite(householdID: household.id, inviteID: invite.id)
        let ends = invite.expiry.map { " · ends \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
        return OuroItem(invite.email ?? "Invite link", description: invite.role.title + ends) {
            Button { send(turnOff, in: household) } label: {
                HouseholdSendLabel(title: "Turn off", isSending: sending == turnOff)
            }
            .buttonStyle(.ouro(.outline, tone: .secondary, size: .sm))
            .disabled(sending != nil)
            .accessibilityIdentifier("household.invite.turnOff")
        }
    }

    // MARK: Name

    private func name(_ household: Household) -> some View {
        let rename = form.rename(household)
        return KitchenTableSection(title: "Name") {
            HouseholdNameField(
                label: "Household name",
                placeholder: nil,
                button: "Save name",
                text: Binding(get: { form.name(of: household) }, set: { form.type(name: $0, for: household) }),
                canSend: rename != nil,
                isSending: rename != nil && sending == rename,
                isBusy: sending != nil,
                identifier: "household.name"
            ) { send(rename, in: household) }
            failure(at: .name, in: household)
        }
    }

    // MARK: Leaving

    @ViewBuilder private func leave(_ household: Household) -> some View {
        if let accountID {
            VStack(alignment: .leading, spacing: 8) {
                if household.leaving == .needsAnotherOwner {
                    note("To leave, make someone else an owner first.")
                } else if form.question == .leave {
                    question(
                        "Leave \(household.name)?",
                        household.leaving == .alone
                            ? "The household, its lists and its meal plan are deleted."
                            : "You lose what it shares. An owner can invite you again.",
                        confirm: household.leaving == .alone ? "Leave and delete" : "Leave",
                        .removeMember(householdID: household.id, userID: accountID),
                        in: household
                    )
                } else {
                    Button("Leave household") { ask(.leave) }
                        .buttonStyle(.ouro(.outline, tone: .destructive))
                        .disabled(sending != nil)
                        .accessibilityIdentifier("household.leave")
                }
                failure(at: .leave, in: household)
            }
        }
    }

    // MARK: Asking, sending and saying

    private func note(_ words: String) -> some View {
        Text(words)
            .font(KitchenTableTheme.bodyNote)
            .foregroundStyle(KitchenTableTheme.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func ask(_ question: HouseholdForm.Question?) {
        withOuroAnimation(.layout, reduceMotion: reduceMotion) { form.question = question }
    }

    private func question(
        _ title: String,
        _ consequence: String,
        confirm: String,
        _ change: HouseholdChange,
        in household: Household
    ) -> some View {
        OuroBanner(title, description: consequence, icon: .none) {
            HStack(spacing: 12) {
                Button(confirm, role: .destructive) {
                    confirmedCount += 1
                    send(change, in: household)
                }
                .buttonStyle(.ouro(.solid, tone: .destructive, size: .sm))
                .accessibilityIdentifier("household.confirm")
                Button("Keep") { ask(nil) }
                    .buttonStyle(.ouro(.outline, tone: .secondary, size: .sm))
                    .accessibilityIdentifier("household.keep")
            }
            .disabled(sending != nil)
        }
    }

    @ViewBuilder private func failure(at place: HouseholdChangeFailure.Place, in household: Household) -> some View {
        if let failure = form.failure(at: place, in: household) {
            OuroBanner(failure.title, description: failure.message, tone: .destructive)
                .id(Self.failureID)
                .accessibilityIdentifier(Self.failureID)
        }
    }

    private func send(_ change: HouseholdChange?, in household: Household) {
        guard let change else {
            return
        }
        send(change, in: household) { id in
            _ = try await actions.change(change, id)
            form.finish(change)
            if form.isLeaving {
                close()
            }
        }
    }

    private func sendInvite(_ change: HouseholdChange, as role: HouseholdRole, to household: Household) {
        send(change, in: household) { id in
            let url = try await actions.invite(household.id, role, id)
            withOuroAnimation(.layout, reduceMotion: reduceMotion) {
                form.finishInvite(as: role, to: household, link: url)
            }
        }
    }

    /// Not tied to the page, so a change still gets its answer when the person has gone elsewhere.
    private func send(_ change: HouseholdChange, in household: Household, _ work: @escaping @MainActor (_ clientMutationID: String) async throws -> Void) {
        guard sending == nil else {
            return
        }
        sending = change
        let id = form.begin(change, by: accountID)
        Task { @MainActor in
            defer { sending = nil }
            do {
                try await work(id)
            } catch {
                withOuroAnimation(.layout, reduceMotion: reduceMotion) {
                    form.fail(change, error, in: household)
                }
            }
        }
    }
}

/// Cook together, on Kitchen: the cook's households, and how to start one.
struct CookTogetherSection: View {
    let shown: CookTogether
    let actions: HouseholdActions
    let retry: () async -> Void
    let open: (String) -> Void

    @OuroKeptState private var form = HouseholdForm()
    @State private var isSending = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch shown {
        case .hidden:
            EmptyView()
        case .couldNotRead:
            KitchenTableSection(title: "Cook together") {
                OuroBanner("Couldn’t load your households", icon: .none) {
                    Button("Try again") { Task { await retry() } }
                        .buttonStyle(.ouro(.outline, tone: .secondary, size: .sm))
                        .accessibilityIdentifier("kitchen.households.tryAgain")
                }
            }
        case .households(let households):
            KitchenTableSection(
                title: "Cook together",
                subtitle: households.isEmpty ? "Share shopping lists with the people you cook with" : nil
            ) {
                if !households.isEmpty {
                    OuroItemGroup {
                        ForEach(households) { household in
                            OuroItem(household.name, description: household.peopleCount, systemImage: "house") {
                                open(household.id)
                            }
                            .accessibilityIdentifier("kitchen.household.\(household.id)")
                        }
                    }
                }
                if form.isStarting {
                    startForm
                } else {
                    Button(households.isEmpty ? "Start a household" : "Start another household") {
                        withOuroAnimation(.layout, reduceMotion: reduceMotion) { form.isStarting = true }
                    }
                    .buttonStyle(.ouro(households.isEmpty ? .outline : .plain, tone: .secondary))
                    .accessibilityIdentifier("kitchen.household.start")
                }
            }
        }
    }

    @ViewBuilder private var startForm: some View {
        HouseholdNameField(
            label: "Household name",
            placeholder: "e.g. The Lee kitchen",
            button: "Start",
            text: $form.startName,
            canSend: form.start != nil,
            isSending: isSending,
            isBusy: isSending,
            identifier: "kitchen.household.name",
            cancel: { withOuroAnimation(.layout, reduceMotion: reduceMotion) { form.isStarting = false } },
            send: start
        )
        if let failure = form.failure {
            OuroBanner(failure.title, description: failure.message, tone: .destructive)
                .accessibilityIdentifier("kitchen.household.failure")
        }
    }

    private func start() {
        guard let start = form.start, !isSending else {
            return
        }
        isSending = true
        let id = form.begin(start)
        Task { @MainActor in
            defer { isSending = false }
            do {
                let household = try await actions.change(start, id).household
                form.finish(start)
                if let household {
                    open(household.id)
                }
            } catch {
                withOuroAnimation(.layout, reduceMotion: reduceMotion) {
                    form.fail(start, error, in: nil)
                }
            }
        }
    }
}

// MARK: - Parts

/// A name to type, and the button that sends it, which shows once there is something to send.
private struct HouseholdNameField: View {
    let label: String
    let placeholder: String?
    let button: String
    @Binding var text: String
    let canSend: Bool
    let isSending: Bool
    let isBusy: Bool
    let identifier: String
    var cancel: (() -> Void)?
    let send: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 8))
        layout {
            OuroTextField(label, text: $text, placeholder: placeholder, onSubmit: send)
                .accessibilityIdentifier("\(identifier).field")
            if canSend {
                Button(action: send) {
                    HouseholdSendLabel(title: button, isSending: isSending)
                }
                .buttonStyle(.ouro(.outline, tone: .secondary))
                .disabled(isBusy)
                .accessibilityIdentifier("\(identifier).send")
            }
            if let cancel {
                Button("Cancel", action: cancel)
                    .buttonStyle(.ouro(.plain, tone: .secondary))
                    .disabled(isBusy)
                    .accessibilityIdentifier("\(identifier).cancel")
            }
        }
    }
}

/// What someone can do, to choose from, each with what it means. The one they have is checked.
private struct HouseholdRoleChoices: View {
    let roles: [HouseholdRole]
    let chosen: HouseholdRole
    let sending: HouseholdRole?
    let choose: (HouseholdRole) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(roles, id: \.self) { role in
                Button { choose(role) } label: {
                    HStack(alignment: .center, spacing: 12) {
                        if sending == role {
                            OuroSpinner(label: "Saving", size: .sm)
                        } else {
                            Image(systemName: role == chosen ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(role == chosen ? KitchenTableTheme.action : KitchenTableTheme.ink2)
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(role.title)
                                .font(KitchenTableTheme.instructionBody)
                                .foregroundStyle(KitchenTableTheme.ink)
                            Text(role.meaning)
                                .font(KitchenTableTheme.uiLabel)
                                .foregroundStyle(KitchenTableTheme.ink2)
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(role == chosen ? .isSelected : [])
                .accessibilityIdentifier("household.role.\(role.rawValue)")
            }
        }
    }
}

private struct HouseholdRowButton: View {
    let name: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .foregroundStyle(KitchenTableTheme.ink2)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .help(name)
    }
}

private struct HouseholdSendLabel: View {
    let title: String
    let isSending: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isSending {
                OuroSpinner(label: "Saving", size: .sm)
            }
            Text(title)
        }
    }
}
