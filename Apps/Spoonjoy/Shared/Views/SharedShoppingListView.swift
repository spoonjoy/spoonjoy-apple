import OuroHX
import SpoonjoyCore
import SwiftUI

/// What a shared list's page can do. The shell keeps the queue and the households.
struct SharedShoppingListActions {
    let queue: @MainActor ([NativeQueuedMutation]) async throws -> Void
    /// Sends again what didn't get through, once its wait has passed, and reads what others changed.
    let refresh: @MainActor () async throws -> Void
    let pickRecipe: () -> Void
}

/// A list a household shares. It works with no connection, and shows what others change while it is open.
struct SharedShoppingListView: View {
    let list: SharedShoppingList
    let cookName: String?
    let waitingCount: Int
    let hasRecipes: Bool
    /// False while another page or cook mode covers it, so it stops asking for changes.
    let isOnScreen: Bool
    @Binding var pickedRecipe: Recipe?
    let actions: SharedShoppingListActions

    @OuroKeptState private var draft = ""
    @FocusState private var isDraftFocused: Bool
    /// The checked items Clear asks about, while it asks.
    @State private var clearing: [Household.Item]?
    /// Counts confirmed Clears, so each one plays its warning.
    @State private var clearedCount = 0
    @State private var couldNotSave = false
    /// Changes being sent now. The page speaks of waiting only once a try didn't get through, so rows don't jump at each tap.
    @State private var sendingCount = 0
    @State private var updates = SharedShoppingRefresh()
    @State private var pageWidth: CGFloat = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        List {
            Group {
                header
                if list.canChange {
                    composer
                } else {
                    Text("You can see this list. An owner can let you add to it.")
                        .font(KitchenTableTheme.bodyNote)
                        .foregroundStyle(KitchenTableTheme.ink2)
                        .accessibilityIdentifier("shopping.shared.viewOnly")
                }
                if list.items.isEmpty {
                    OuroEmptyState(
                        "Nothing on this list yet",
                        description: list.canChange ? "What you add shows for everyone in \(list.householdName)." : nil,
                        alignment: .leading,
                        variant: .outline
                    )
                }
                ForEach(list.items) { item in
                    row(item)
                }
                if list.canChange, !list.checkedItems.isEmpty || clearing != nil {
                    clearChecked
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(KitchenTableTheme.page)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.horizontal, max(KitchenTableTheme.pagePadding, (pageWidth - 720) / 2), for: .scrollContent)
        .contentMargins(.bottom, KitchenTableTheme.compactDockReserve, for: .scrollContent)
        .background(KitchenTableTheme.page.ignoresSafeArea())
        .paperTopEdge()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
        .animation(reduceMotion ? nil : .default, value: list.items)
        .kitchenHaptic(.destructiveConfirm, trigger: clearedCount)
        .reloadsOnPull { await refresh() }
        .task(id: asksForChanges) {
            guard asksForChanges else {
                return
            }
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: updates.wait)
            }
        }
        .onChange(of: pickedRecipe?.id, initial: true) { addPickedRecipe() }
        .accessibilityIdentifier("shopping.shared")
    }

    private var asksForChanges: Bool {
        isOnScreen && scenePhase != .background
    }

    private func refresh() async {
        do {
            try await actions.refresh()
            updates.record(succeeded: true)
        } catch {
            // Leaving the page stops the request, which says nothing about the connection.
            if !Task.isCancelled {
                updates.record(succeeded: false)
            }
        }
    }

    // MARK: Above the items

    @ViewBuilder private var header: some View {
        KitchenTableHeader(title: list.name, subtitle: "Shared with \(list.householdName)", hidesTitleInCompactNavigation: true)
        SharedShoppingRefusals()
        if couldNotSave {
            OuroBanner(
                "Couldn’t save that change",
                description: "Try again.",
                tone: .destructive,
                onDismiss: { withOuroAnimation(.layout, reduceMotion: reduceMotion) { couldNotSave = false } }
            ) { EmptyView() }
        }
        if waitingCount > 0, sendingCount == 0 {
            OfflineStatusView(display: .queuedWork(count: waitingCount, oldestClientMutationID: nil))
        } else if updates.isStale {
            OfflineStatusView(display: .stale(domain: .shoppingList))
        }
    }

    private var composer: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            TextField("Add an item", text: $draft)
                .textFieldStyle(.plain)
                .font(KitchenTableTheme.bodyNote)
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
                .focused($isDraftFocused)
                .ouroKeepsFocus($isDraftFocused)
                .submitLabel(.done)
                .onSubmit(addDraft)
                .onChange(of: draft) { _, text in
                    // The server takes no more than this, so typing stops here.
                    let fitting = SharedShoppingList.fitting(text)
                    if fitting != text {
                        draft = fitting
                    }
                }
                .accessibilityIdentifier("shopping.shared.field")
            Button(action: addDraft) {
                Image(systemName: "plus")
                    .font(.headline.weight(.bold))
                    .frame(width: 48, height: 48)
                    .foregroundStyle(KitchenTableTheme.onInk)
                    .background(KitchenTableTheme.action, in: Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add item")
            .accessibilityIdentifier("shopping.shared.add")
            if hasRecipes {
                Button {
                    isDraftFocused = false
                    actions.pickRecipe()
                } label: {
                    Image(systemName: "book")
                        .font(.headline)
                        .frame(width: 48, height: 48)
                        .foregroundStyle(KitchenTableTheme.ink)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add from recipe")
                .accessibilityIdentifier("shopping.shared.addFromRecipe")
            }
        }
    }

    // MARK: Items

    private func row(_ item: Household.Item) -> some View {
        HStack(spacing: 8) {
            if list.canChange {
                Toggle(isOn: Binding(get: { item.checked }, set: { check(item, $0) })) {
                    words(item)
                }
                .toggleStyle(.largeCheck)
                .accessibilityIdentifier("shopping.shared.item")
            } else {
                KitchenCheckMark(isChecked: item.checked)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                words(item)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(item.checked ? "checked" : "unchecked")
                    .accessibilityIdentifier("shopping.shared.item")
            }
#if os(macOS)
            if list.canChange {
                Button { remove(item) } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(KitchenTableTheme.ink2)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(item.text)")
                .help("Remove")
            }
#endif
        }
        .modifier(RemovesSharedItem(remove: list.canChange ? { remove(item) } : nil))
    }

    private func words(_ item: Household.Item) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.text)
                .font(KitchenTableTheme.instructionBody)
                .foregroundStyle(item.checked ? KitchenTableTheme.ink2 : KitchenTableTheme.ink)
                .strikethrough(item.checked, color: KitchenTableTheme.ink2)
            if let addedBy = list.addedByLine(item, cook: cookName) {
                Text(addedBy)
                    .font(KitchenTableTheme.uiLabel)
                    .foregroundStyle(KitchenTableTheme.ink2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var clearChecked: some View {
        if let clearing {
            OuroBanner(clearing.count == 1 ? "Take 1 checked item off for everyone?" : "Take \(clearing.count) checked items off for everyone?", icon: .none) {
                HStack(spacing: 12) {
                    Button("Clear", role: .destructive) {
                        clearedCount += 1
                        change(list.clearing(clearing, clientMutationID: Self.newID(), createdAt: Self.now))
                        ask(nil)
                    }
                    .buttonStyle(.ouro(.solid, tone: .destructive, size: .sm))
                    .accessibilityIdentifier("shopping.shared.clear.confirm")
                    Button("Keep") { ask(nil) }
                        .buttonStyle(.ouro(.outline, tone: .secondary, size: .sm))
                }
            }
        } else {
            Button("Clear checked") { ask(list.checkedItems) }
                .buttonStyle(.ouro(.outline, tone: .secondary))
                .accessibilityIdentifier("shopping.shared.clear")
        }
    }

    private func ask(_ items: [Household.Item]?) {
        withOuroAnimation(.layout, reduceMotion: reduceMotion) { clearing = items }
    }

    // MARK: Changes

    private func addDraft() {
        guard let add = list.adding(draft, clientMutationID: Self.newID(), createdAt: Self.now) else {
            return
        }
        let typed = draft
        draft = ""
        isDraftFocused = true
        change([add]) { if draft.isEmpty { draft = typed } }
    }

    private func addPickedRecipe() {
        guard let recipe = pickedRecipe else {
            return
        }
        pickedRecipe = nil
        change(list.adding(ingredientsOf: recipe, clientMutationID: Self.newID(), createdAt: Self.now))
    }

    private func check(_ item: Household.Item, _ checked: Bool) {
        change([list.checking(item, checked, clientMutationID: Self.newID(), createdAt: Self.now)])
    }

    private func remove(_ item: Household.Item) {
        change([list.removing(item, clientMutationID: Self.newID(), createdAt: Self.now)])
    }

    private func change(_ changes: [NativeQueuedMutation], orElse undo: @escaping @MainActor () -> Void = {}) {
        guard !changes.isEmpty else {
            return
        }
        sendingCount += 1
        Task { @MainActor in
            defer { sendingCount -= 1 }
            do {
                try await actions.queue(changes)
                couldNotSave = false
            } catch {
                undo()
                withOuroAnimation(.layout, reduceMotion: reduceMotion) { couldNotSave = true }
            }
        }
    }

    private static func newID() -> String { "household-\(UUID().uuidString.lowercased())" }
    private static var now: String { ISO8601DateFormatter().string(from: Date()) }
}

/// Removing takes a swipe and then a tap: a full swipe would take it off for everyone by accident.
private struct RemovesSharedItem: ViewModifier {
    let remove: (() -> Void)?

    @ViewBuilder func body(content: Content) -> some View {
        if let remove {
            content
#if os(iOS)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button("Remove", systemImage: "trash", role: .destructive, action: remove)
                }
#endif
                .contextMenu {
                    Button("Remove", systemImage: "trash", role: .destructive, action: remove)
                }
        } else {
            content
        }
    }
}

/// Shown in place of a shared list that was deleted, or whose household the cook is no longer in.
struct SharedShoppingListGoneView: View {
    let showOwnList: () -> Void

    var body: some View {
        KitchenTablePage {
            SharedShoppingRefusals()
            OuroEmptyState(
                "This list is gone",
                description: "Someone deleted it, or you’re no longer in that household.",
                alignment: .leading,
                variant: .outline
            ) {
                Button("Show Shopping List", action: showOwnList)
                    .buttonStyle(.ouro(.solid))
                    .accessibilityIdentifier("shopping.shared.showOwn")
            }
            .accessibilityIdentifier("shopping.shared.gone")
        }
    }
}

/// What wasn't added to a shared list, and why, until the cook dismisses it. On every page of Shopping, since the list
/// it was for may be gone.
struct SharedShoppingRefusals: View {
    @Environment(\.sharedShoppingRefusals) private var refusals

    var body: some View {
        ForEach(refusals.all) { refusal in
            OuroBanner(
                refusal.title,
                description: ([refusal.reason] + refusal.texts.map { "• \($0)" }).joined(separator: "\n"),
                tone: .warning,
                onDismiss: { refusals.dismiss(refusal) }
            ) { EmptyView() }
                .accessibilityIdentifier("shopping.shared.refusal")
        }
    }
}

struct SharedShoppingRefusalList {
    var all: [SharedShoppingRefusal] = []
    var dismiss: @MainActor (SharedShoppingRefusal) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var sharedShoppingRefusals = SharedShoppingRefusalList()
}

/// The cook's own list and the shared ones, to choose from. The one showing is checked.
struct ShoppingListChoices: View {
    let lists: [SharedShoppingList]
    @Binding var chosen: SharedShoppingList.ID?

    var body: some View {
        choice(nil) { Text("Shopping List") }
        ForEach(lists) { list in
            choice(list.id) {
                Text(list.name)
                Text(list.householdName)
            }
        }
    }

    private func choice<Label: View>(_ id: SharedShoppingList.ID?, @ViewBuilder label: () -> Label) -> some View {
        Toggle(isOn: Binding(get: { chosen == id }, set: { _ in chosen = id }), label: label)
            .accessibilityIdentifier("shopping.choose.\(id?.listID ?? "own")")
    }
}
