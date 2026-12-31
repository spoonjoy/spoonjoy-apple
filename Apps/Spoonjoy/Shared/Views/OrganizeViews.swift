import OuroHX
import SpoonjoyCore
import SwiftUI

/// What a recipe's page needs to file the recipe under tags, categories and tools. The shell gives it; nil while the
/// cook's organizers haven't been read, and then nothing about them shows.
struct RecipeOrganizing {
    let organizers: KitchenOrganizers
    let save: @MainActor (_ recipeID: String, _ change: RecipeOrganizerChange) async throws -> Void
}

extension EnvironmentValues {
    @Entry var recipeOrganizing: RecipeOrganizing? = nil
}

/// Organize, from your own recipe's More menu: check what the recipe goes under, or type a new name.
struct OrganizeRecipeSheet: View {
    let recipeTitle: String
    let save: @MainActor (RecipeOrganizerChange) async throws -> Void
    @OuroKeptState private var form: RecipeOrganizeForm
    @State private var isSaving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.ouroFoldSheetClose) private var close

    private static let failureID = "organize.failure"

    init(recipeID: String, recipeTitle: String, organizers: KitchenOrganizers, save: @escaping @MainActor (RecipeOrganizerChange) async throws -> Void) {
        self.recipeTitle = recipeTitle
        self.save = save
        _form = OuroKeptState(wrappedValue: RecipeOrganizeForm(recipeID: recipeID, organizers: organizers))
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                page
                    // Save is above the page, so its answer is at the top, where it can have been scrolled away.
                    .onChange(of: form.saveFailure) { _, failure in
                        guard failure != nil else { return }
                        Task { @MainActor in
                            withOuroAnimation(.layout, reduceMotion: reduceMotion) { proxy.scrollTo(Self.failureID) }
                        }
                    }
            }
            .navigationTitle("Organize")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { close() }
                        .accessibilityIdentifier("organize.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: saveChange)
                        .disabled(isSaving || form.change() == nil)
                        .accessibilityIdentifier("organize.save")
                }
            }
        }
        // Cancel is the way to drop a change; a stray swipe isn't.
        .interactiveDismissDisabled(form.hasChanges)
    }

    /// Closes once the change is saved on this device; it is sent now, or when there is a connection.
    private func saveChange() {
        guard let change = form.change() else { return }
        guard !change.isEmpty else { return close() }
        isSaving = true
        form.saveStarted()
        Task {
            do {
                try await save(change)
                close()
            } catch {
                withOuroAnimation(.layout, reduceMotion: reduceMotion) { form.saveFailed(recipeTitle: recipeTitle) }
            }
            isSaving = false
        }
    }

    private var page: some View {
        KitchenTablePage(bottomReserve: 32) {
            if let failure = form.saveFailure {
                OuroBanner(failure.title, description: failure.message, tone: .destructive)
                    .id(Self.failureID)
                    .accessibilityIdentifier(Self.failureID)
            }
            ForEach(OrganizerKind.allCases, id: \.self) { kind in
                KitchenTableSection(title: kind.pluralTitle) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(form.choices[kind] ?? []) { organizer in
                            OuroCheckbox(organizer.name, isOn: Binding(
                                get: { form.isChosen(organizer) },
                                set: { _ in form.toggle(organizer) }
                            ))
                            .accessibilityIdentifier("organize.\(kind.rawValue).choice")
                        }
                        addField(kind)
                            .padding(.top, 8)
                    }
                }
            }
        }
    }

    private func addField(_ kind: OrganizerKind) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 8))
        return layout {
            OuroTextField(
                kind.addTitle,
                text: Binding(get: { form.typed[kind] ?? "" }, set: { form.typed[kind] = $0 }),
                placeholder: kind.examples,
                error: form.problem(kind)
            ) {
                form.addTyped(kind)
            }
            .accessibilityIdentifier("organize.\(kind.rawValue).field")
            if form.problem(kind) == nil, !(form.typed[kind] ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Add") { form.addTyped(kind) }
                    .buttonStyle(.ouro(.outline, tone: .secondary))
                    .accessibilityLabel(kind.addTitle)
                    .accessibilityIdentifier("organize.\(kind.rawValue).add")
            }
        }
    }
}

/// Filter, on My Recipes: tap a row for recipes that have it, or its Leave out for recipes that don't.
struct RecipesFilterSheet: View {
    @Binding var filtering: MyRecipesFiltering
    /// What is typed in the page's search, so the button counts what closing the sheet shows.
    let query: String
    @Environment(\.ouroFoldSheetClose) private var close
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let sections = filtering.sections
        NavigationStack {
            KitchenTablePage(bottomReserve: 32) {
                if sections.isEmpty {
                    OuroEmptyState(
                        MyRecipesFiltering.nothingOrganized.title,
                        description: MyRecipesFiltering.nothingOrganized.message,
                        alignment: .leading,
                        variant: .outline
                    )
                    .accessibilityIdentifier("filter.empty")
                }
                ForEach(sections) { section in
                    KitchenTableSection(title: section.kind.pluralTitle) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(section.rows) { row in
                                filterRow(row)
                            }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(sections.isEmpty ? "Done" : filtering.showLabel(query: query)) { close() }
                    .buttonStyle(.ouro(.solid, fullWidth: true))
                    .accessibilityIdentifier("filter.show")
                    .padding(.horizontal, KitchenTableTheme.pagePadding)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
            }
            .navigationTitle("Filter")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                if !sections.isEmpty {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Clear") { filtering.filter.clear() }
                            .disabled(filtering.summary == nil)
                            .accessibilityIdentifier("filter.clear")
                    }
                }
            }
        }
    }

    private func filterRow(_ row: OrganizerFilter.Row) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            Button {
                filtering.filter.toggle(.has, row.id)
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    OuroCheckboxMark(isOn: row.choice == .has)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.organizer.name)
                            .font(KitchenTableTheme.uiLabel)
                            .foregroundStyle(KitchenTableTheme.ink)
                        Text(row.countLabel)
                            .font(KitchenTableTheme.meta)
                            .foregroundStyle(KitchenTableTheme.ink2)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(OuroCheckboxPressStyle())
            .accessibilityLabel("\(row.organizer.name), \(row.organizer.kind.singular), \(row.countLabel)")
            .accessibilityValue(OuroChoiceMetrics.checkboxValue(isOn: row.choice == .has, indeterminate: false))
            .accessibilityAddTraits(.isToggle)
            .accessibilityIdentifier("filter.has")

            Button(row.choice == .leavesOut ? "Left out" : "Leave out") {
                filtering.filter.toggle(.leavesOut, row.id)
            }
            .buttonStyle(.ouro(row.choice == .leavesOut ? .solid : .outline, tone: .secondary, size: .sm))
            .accessibilityLabel("Leave out \(row.organizer.name), \(row.organizer.kind.singular)")
            .accessibilityAddTraits(row.choice == .leavesOut ? .isSelected : [])
            .accessibilityIdentifier("filter.leaveOut")
        }
        .padding(.vertical, 6)
    }
}
