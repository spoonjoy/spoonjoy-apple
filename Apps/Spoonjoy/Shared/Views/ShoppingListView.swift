import Foundation
import SpoonjoyCore
import OuroHX
import SwiftUI

struct ShoppingListView: View {
#if os(iOS)
    @Environment(\.editMode) private var editMode: Binding<EditMode>?
#endif
    @OuroKeptState private var addItemForm = ShoppingAddItemFormState()
    @OuroKeptState private var actionStatusMessage: String? = nil
    @OuroKeptState private var remindersErrorMessage: String? = nil
    /// The changes that weren't made, until the next one starts.
    @OuroKeptState private var failedChanges: [FailedShoppingChange] = []
    @OuroKeptState private var activeConfirmationDialog: ShoppingConfirmationDialog? = nil
    @State private var pendingItemIDs: Set<String> = []
    @State private var changesUnderWay = 0
    @State private var isRecovering = false
    @OuroKeptState private var viewMode: ShoppingListViewMode = .all
    @OuroKeptState private var activeCategory = "all"
    @State private var checkHapticTick = 0
    @OuroKeptState private var remindersSender = SpoonjoyRemindersSender()
    /// The units the list's amounts are written in, picked in its menu as on web, kept on the device.
    @AppStorage(UnitSystem.storageKey) private var unitSystem: UnitSystem = .original
    /// The page container's width, measured before the page is capped, for setting the aisles in columns on an iPad.
    @State private var containerWidth: CGFloat = 0
    @FocusState private var isItemFieldFocused: Bool
    @FocusState private var isRetryButtonFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.spoonjoyCompactNavigation) private var usesCompactNavigation

    private let viewModel: ShoppingSurfaceViewModel
    private let actionDidPlan: @MainActor @Sendable (ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome
    private let shoppingMutationFeedback: ShoppingMutationFeedback?
    private let retryShoppingMutationRecovery: @MainActor @Sendable () async throws -> ShoppingSurfaceMutationOutcome
    private let hasRecipes: Bool
    private let pickRecipe: () -> Void
    @Binding private var pickedRecipe: Recipe?
    private let createRecipe: () -> Void
    private let onDismissOfflineIndicator: @MainActor @Sendable () -> Void

    init(
        viewModel: ShoppingSurfaceViewModel,
        actionDidPlan: @escaping @MainActor @Sendable (ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome,
        shoppingMutationFeedback: ShoppingMutationFeedback?,
        retryShoppingMutationRecovery: @escaping @MainActor @Sendable () async throws -> ShoppingSurfaceMutationOutcome,
        hasRecipes: Bool,
        pickRecipe: @escaping () -> Void,
        pickedRecipe: Binding<Recipe?>,
        createRecipe: @escaping () -> Void,
        onDismissOfflineIndicator: @escaping @MainActor @Sendable () -> Void
    ) {
        let screenshotEnvironment = ProcessInfo.processInfo.environment
        let initialMode: ShoppingListViewMode
        if let rawMode = screenshotEnvironment["SPOONJOY_SCREENSHOT_SHOPPING_MODE"],
           let configuredMode = ShoppingListViewMode(rawValue: rawMode) {
            initialMode = configuredMode
        } else {
            initialMode = .all
        }
        let initialCategory: String
        if let configuredCategory = screenshotEnvironment["SPOONJOY_SCREENSHOT_SHOPPING_CATEGORY"] {
            initialCategory = configuredCategory
        } else {
            initialCategory = "all"
        }
        let initialPendingItemIDs: Set<String> = screenshotEnvironment["SPOONJOY_SCREENSHOT_SHOPPING_VARIANT"] == "pending" ? ["item_lemons"] : []
        self.viewModel = viewModel
        (_viewMode, _activeCategory, _pendingItemIDs) = (
            OuroKeptState(wrappedValue: initialMode),
            OuroKeptState(wrappedValue: initialCategory),
            State(initialValue: initialPendingItemIDs)
        )
        (self.actionDidPlan, self.shoppingMutationFeedback, self.retryShoppingMutationRecovery) = (
            actionDidPlan, shoppingMutationFeedback, retryShoppingMutationRecovery
        )
        _pickedRecipe = pickedRecipe
        (self.hasRecipes, self.pickRecipe, self.createRecipe) = (hasRecipes, pickRecipe, createRecipe)
        self.onDismissOfflineIndicator = onDismissOfflineIndicator
    }

    var body: some View {
        ScrollViewReader { proxy in
            page
                // A change made from the menu or by an item since taken off the list has no row to be said at, and the
                // page may be scrolled past its top.
                .onChange(of: noticesAtTop) { _, notices in
                    if !notices.isEmpty { showFailures(with: proxy) }
                }
                .onChange(of: remindersErrorMessage) { _, message in
                    if message != nil { showFailures(with: proxy) }
                }
        }
    }

    private static let failureID = "shopping.failure"

    private func showFailures(with proxy: ScrollViewProxy) {
        Task { @MainActor in
            withOuroAnimation(.layout, reduceMotion: accessibilityReduceMotion) { proxy.scrollTo(Self.failureID) }
        }
    }

    private var page: some View {
        KitchenTablePage(maxContentWidth: CGFloat(ShoppingAisleColumns.pageWidth(columns: aisleColumnCount)), topPadding: usesCompactNavigation ? 4 : 20) {
            shoppingRunHeader
            SharedShoppingRefusals()
            VStack(alignment: .leading, spacing: 10) {
                shoppingReceiptComposer
                if let presentation = shoppingPresentation, !(shoppingList?.items.isEmpty ?? true) {
                    shoppingModeStrip(presentation)
                }
                activeFilterLine
                statusBanner
            }
            shoppingReceiptState
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
        .onChange(of: pickedRecipe?.id, initial: true) { addPickedRecipe() }
        .spoonjoyRemindersSend(remindersSender)
        .onChange(of: remindersSender.statusMessage) { _, message in
            if let message {
                remindersErrorMessage = nil
                actionStatusMessage = message
            }
        }
        .onChange(of: remindersSender.errorMessage) { _, message in
            if let message {
                actionStatusMessage = nil
                remindersErrorMessage = message
            }
        }
        .confirmationDialog(
            activeConfirmationDialog?.prompt.title ?? "",
            isPresented: Binding(
                get: { activeConfirmationDialog != nil },
                set: { isPresented in
                    if !isPresented {
                        activeConfirmationDialog = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            if let dialog = activeConfirmationDialog {
                Button(dialog.prompt.confirmButtonTitle, role: dialog.prompt.isDestructive ? .destructive : nil) {
                    runAction(dialog.confirmedAction)
                    activeConfirmationDialog = nil
                }
                Button("Cancel", role: .cancel) {
                    activeConfirmationDialog = nil
                }
            }
        } message: {
            if let message = activeConfirmationDialog?.prompt.message {
                Text(message)
            }
        }
#if os(iOS)
        .toolbar {
            if usesCompactNavigation, shoppingList != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    receiptActionsMenu
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
            }
        }
        // At the accessibility sizes the page's own header carries the title and the run summary instead.
        .navigationSubtitle(usesCompactNavigation && !dynamicTypeSize.isAccessibilitySize ? viewModel.shoppingRunSummary : "")
#endif
        .sensoryFeedback(.selection, trigger: checkHapticTick)
        // Every door's add (this list's button, Siri, Shortcuts) runs one handler; while the list shows, it adds here,
        // through this view model and its queue, so the list updates in place and the form gives its feedback.
        .onChange(of: viewModel.shoppingList, initial: true) { registerLiveAdd() }
        .onDisappear { ShoppingLiveAdd.host = nil }
        .task(id: viewModel.activeCountLabel) {
            await ScreenshotAccessibilityProofWriter.writeIfNeeded(
                route: "shopping-list",
                source: "ShoppingListView",
                runtimeContext: screenshotAccessibilityRuntimeContext
            )
        }
    }

#if os(iOS)
    private var currentEditMode: EditMode? {
        editMode?.wrappedValue
    }
#endif

    private var screenshotAccessibilityRuntimeContext: ScreenshotAccessibilityRuntimeContext {
        ScreenshotAccessibilityRuntimeContext(
            dynamicTypeSize: String(describing: dynamicTypeSize),
            reduceMotionEnabled: accessibilityReduceMotion
        )
    }

    /// On a phone the navigation bar carries the title, the run summary (as its subtitle) and the actions
    /// menu, so the list leads with the composer and the items. Wide layouts keep the full header. At the
    /// accessibility sizes the bar's large title would end in "…", so the phone shows the header too, wrapping
    /// between words, while the actions menu stays in the bar.
    @ViewBuilder private var shoppingRunHeader: some View {
        if !usesCompactNavigation {
            KitchenTableHeader(
                title: "Shopping List",
                subtitle: viewModel.shoppingRunSummary,
                hidesTitleInCompactNavigation: true
            ) {
                shoppingHeaderTools
            }
        } else if dynamicTypeSize.isAccessibilitySize {
            KitchenTableHeader(
                title: "Shopping List",
                subtitle: viewModel.shoppingRunSummary,
                hidesTitleInCompactNavigation: true
            )
        }
    }

    private var shoppingTitleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Shopping")
                .font(KitchenTableTheme.displayTitle)
                .foregroundStyle(KitchenTableTheme.ink)
            Text(viewModel.activeCountLabel)
                .font(KitchenTableTheme.uiLabel)
                .foregroundStyle(KitchenTableTheme.brass)
        }
    }

    @ViewBuilder private var shoppingHeaderTools: some View {
        HStack(spacing: 8) {
            if shoppingList != nil {
                receiptActionsMenu
            }

#if os(iOS)
            if currentEditMode == .active {
                Label("Editing", systemImage: "slider.horizontal.3")
                    .font(KitchenTableTheme.uiLabel)
                    .foregroundStyle(KitchenTableTheme.ink2)
            }
#endif
        }
    }

    private var receiptActionsMenu: some View {
        Menu {
            // The aisle filter lives here; Need, Basket and All sit on the page under the composer, as on web.
            if let presentation = shoppingPresentation, presentation.categoryOptions.count > 1 {
                shoppingCategoryFilters(presentation)
                Divider()
            }
            Button {
                remindersSender.send(
                    ingredients: ReminderIncomingIngredient.fromShoppingItems(shoppingList?.items ?? []),
                    source: .shoppingList
                )
            } label: {
                Label("Send to Reminders", systemImage: "checklist")
            }
            Button {
                remindersSender.chooseList()
            } label: {
                Label(
                    remindersSender.currentListTitle.map { "Reminders list: \($0)" } ?? "Choose Reminders list",
                    systemImage: "list.bullet"
                )
            }
            Button("Clear checked") {
                clearCompleted()
            }
            Button("Clear all", role: .destructive) {
                clearAll()
            }
            // Web's Units radio group at the foot of the list's menu; one choice for the list, recipes and cook mode.
            Picker(selection: $unitSystem) {
                ForEach(UnitSystem.allCases) { system in
                    Text(system.label).tag(system)
                }
            } label: {
                Label("Units", systemImage: "ruler")
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("shopping.units")
        } label: {
            if usesCompactNavigation {
                Image(systemName: "ellipsis.circle")
                    .accessibilityLabel("Receipt actions")
            } else {
                Group {
                    if isAccessibilityLayout {
                        Image(systemName: "ellipsis.circle")
                            .accessibilityLabel("Receipt actions")
                    } else {
                        Label("Receipt actions", systemImage: "ellipsis.circle")
                    }
                }
                .font(KitchenTableTheme.uiLabel)
                .foregroundStyle(KitchenTableTheme.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
                .glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .modifier(CompactMenuTapTarget(isCompact: usesCompactNavigation))
    }

    private var shoppingList: ShoppingListState? {
        viewModel.shoppingList
    }

    private var shoppingPresentation: ShoppingPresentationModel? {
        viewModel.presentation(mode: viewMode, activeCategory: activeCategory)
    }

    /// Need, Basket and All, as web's filter: Ouro's segmented control, full width up to web's 40rem column
    /// (`<SegmentedControl label="View" hideLabel fullWidth>`). At the largest text sizes three counted labels can't
    /// share a phone's row, so it becomes a menu showing the view.
    @ViewBuilder private func shoppingModeStrip(_ presentation: ShoppingPresentationModel) -> some View {
        Group {
            if dynamicTypeSize >= .xxxLarge {
                Picker("Show", selection: modeSelection) {
                    ForEach(presentation.modeOptions, id: \.mode) { option in
                        Text(option.label).tag(option.mode)
                    }
                }
                .pickerStyle(.menu)
                .tint(KitchenTableTheme.ink)
                .accessibilityIdentifier("shopping.mode")
            } else {
                OuroSegmentedControl("View", selection: modeSelection, hideLabel: true, fullWidth: true,
                                     items: presentation.modeOptions.map { OuroSegment($0.label, value: $0.mode) })
                    .frame(maxWidth: 640)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("shopping.segments")
            }
        }
    }

    /// The aisle filter, as a submenu in the ⋯ menu; a list with one aisle has nothing to filter.
    @ViewBuilder private func shoppingCategoryFilters(_ presentation: ShoppingPresentationModel) -> some View {
        if presentation.categoryOptions.count > 1 {
            Picker(selection: $activeCategory) {
                ForEach(presentation.categoryOptions, id: \.self) { category in
                    Text(categoryLabel(category)).tag(category)
                }
            } label: {
                Label("Aisle: \(categoryLabel(presentation.activeCategory))", systemImage: "basket")
            }
            .pickerStyle(.menu)
        }
    }

    /// Changing the view resets the aisle, as the old bar did, so a filter never hides a whole view.
    private var modeSelection: Binding<ShoppingListViewMode> {
        Binding(
            get: { viewMode },
            set: { mode in
                viewMode = mode
                activeCategory = "all"
            }
        )
    }

    /// While the list is narrowed, one quiet line says how, with the way back to everything.
    @ViewBuilder private var activeFilterLine: some View {
        // The view is already on the page's segmented control; this line names only an aisle filter.
        if let presentation = shoppingPresentation, presentation.activeCategory != "all" {
            let layout = isAccessibilityLayout
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                activeFilterLabel(presentation)
                if !isAccessibilityLayout {
                    Spacer(minLength: 8)
                }
                showAllButton
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shopping.activeFilter")
        }
    }

    private func activeFilterLabel(_ presentation: ShoppingPresentationModel) -> some View {
        Label("Showing \(presentation.activeCategory)", systemImage: "line.3.horizontal.decrease")
            .font(KitchenTableTheme.uiLabel)
            .foregroundStyle(KitchenTableTheme.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var showAllButton: some View {
        Button("Show all") {
            activeCategory = "all"
        }
        .font(KitchenTableTheme.uiLabel.weight(.semibold))
        .foregroundStyle(KitchenTableTheme.brass)
        .buttonStyle(.plain)
        .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
        .accessibilityIdentifier("shopping.showAll")
    }

    private var shoppingReceiptComposer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isAccessibilityLayout {
                itemNameField
                addItemButton
            } else {
                HStack(spacing: 8) {
                    itemNameField
                    compactAddItemButton
                    compactRecipeActionButton
                }
            }
            if isAccessibilityLayout {
                recipeActionButton
            }
        }
    }

    private var addItemControls: some View {
        shoppingReceiptComposer
    }

    private var itemNameField: some View {
        TextField("Add an item", text: $addItemForm.itemName)
            .textFieldStyle(.plain)
            .font(KitchenTableTheme.bodyNote)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
            .focused($isItemFieldFocused)
            .ouroKeepsFocus($isItemFieldFocused)
            .onSubmit(addItem)
    }

    private var quantityField: some View {
        TextField("Amount", text: $addItemForm.itemQuantity)
            .ouroKeepsFocus()
            .textFieldStyle(.plain)
            .font(KitchenTableTheme.bodyNote)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
            .frame(maxWidth: 120)
#if os(iOS)
            .keyboardType(.decimalPad)
#endif
    }

    private var unitField: some View {
        TextField("Measure", text: $addItemForm.itemUnit)
            .ouroKeepsFocus()
            .textFieldStyle(.plain)
            .font(KitchenTableTheme.bodyNote)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
            .frame(maxWidth: .infinity)
    }

    /// The declaration's label for add_shopping_list_item (actions/spoonjoy.actions.mts), the App Intent's title.
    private static let addItemLabel = String(localized: AddShoppingListItemIntent.title)

    /// The form as the action's input, or nil while it can't be one (no item, or an amount that isn't a number above 0).
    private var addItemInput: AddShoppingListItemInput? {
        let name = addItemForm.itemName.trimmingCharacters(in: .whitespacesAndNewlines)
        let quantityText = addItemForm.itemQuantity.trimmingCharacters(in: .whitespacesAndNewlines)
        // Unbound (an OS before the app binds its actions), the form adds the old way.
        guard !name.isEmpty, AddShoppingListItemAction.perform != nil else { return nil }
        let quantity: Double?
        if quantityText.isEmpty {
            quantity = nil
        } else if let parsed = Double(quantityText), parsed.isFinite, parsed > 0 {
            quantity = parsed
        } else {
            return nil
        }
        return AddShoppingListItemInput(name: name, quantity: quantity, unit: addItemForm.itemUnit.isEmpty ? nil : addItemForm.itemUnit)
    }

    /// Button(intent:) through the generated AddShoppingListItemButton when the form is an input; otherwise the plain
    /// button, whose press says what to fix ("Enter an item before adding it to your shopping list.").
    @ViewBuilder
    private func addItemControl<Content: View>(@ViewBuilder label: () -> Content) -> some View {
        if let input = addItemInput {
            AddShoppingListItemButton(input, label: label)
        } else {
            Button(action: addItem, label: label)
        }
    }

    private var addItemButton: some View {
        addItemControl {
            Label(Self.addItemLabel, systemImage: "plus.circle")
        }
        .buttonStyle(.ouro(.solid, fullWidth: true))
    }

    private var compactAddItemButton: some View {
        addItemControl {
            Image(systemName: "plus")
                .font(.headline.weight(.bold))
                .frame(width: 48, height: 48)
                .foregroundStyle(KitchenTableTheme.onInk)
                .background(KitchenTableTheme.action, in: Circle())
                .glassEffect(.regular.interactive(), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.addItemLabel)
    }

    private func openRecipePicker() {
        isItemFieldFocused = false
        pickRecipe()
    }

    /// Adds the picked recipe the way the list makes its other changes, so a failed add can be retried here.
    private func addPickedRecipe() {
        guard let recipe = pickedRecipe else {
            return
        }
        pickedRecipe = nil
        runAction(.addRecipeIngredients(
            recipeID: recipe.id,
            scaleFactor: 1,
            recipeIngredients: recipe.steps.flatMap(\.ingredients),
            clientMutationID: clientMutationID(prefix: "shopping-recipe")
        ), recipeTitle: recipe.title)
    }

    private var addFromRecipeButton: some View {
        Button(action: openRecipePicker) {
            Label("Add from recipe", systemImage: "book")
        }
        .buttonStyle(.ouro(.outline, tone: .secondary, fullWidth: true))
    }

    private var createRecipeButton: some View {
        Button(action: createRecipe) {
            Label("Add a recipe", systemImage: "plus")
        }
        .buttonStyle(.ouro(.outline, tone: .secondary, fullWidth: true))
        .accessibilityIdentifier("shopping.createRecipe")
    }

    /// The phone composer keeps the recipe action beside the add button as an icon, so it costs no row.
    @ViewBuilder private var compactRecipeActionButton: some View {
        if hasRecipes {
            Button(action: openRecipePicker) {
                Label("Add from recipe", systemImage: "book")
                    .labelStyle(.iconOnly)
                    .font(.headline)
                    .frame(width: 48, height: 48)
                    .foregroundStyle(KitchenTableTheme.ink)
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
        } else {
            Button(action: createRecipe) {
                Label("Add a recipe", systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .font(.headline)
                    .frame(width: 48, height: 48)
                    .foregroundStyle(KitchenTableTheme.ink)
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("shopping.createRecipe")
        }
    }

    @ViewBuilder private var recipeActionButton: some View {
        if isAccessibilityLayout && hasRecipes {
            Button(action: openRecipePicker) {
                Label("Recipes", systemImage: "book")
            }
            .buttonStyle(.ouro(.outline, tone: .secondary, fullWidth: true))
            .accessibilityLabel("Add from recipe")
        } else if isAccessibilityLayout {
            Button(action: createRecipe) {
                Label("Add a recipe", systemImage: "plus")
            }
            .buttonStyle(.ouro(.outline, tone: .secondary, fullWidth: true))
            .accessibilityIdentifier("shopping.createRecipe")
        } else if hasRecipes {
            addFromRecipeButton
        } else {
            createRecipeButton
        }
    }

    private var isAccessibilityLayout: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    private func categoryLabel(_ category: String) -> String {
        category == "all" ? "All aisles" : category
    }

    @ViewBuilder private var shoppingReceiptState: some View {
        if let presentation = shoppingPresentation, let emptyTitle = presentation.emptyTitle {
            shoppingMarketEmptyState(
                title: emptyTitle,
                message: presentation.emptyMessage!
            )
        } else if let presentation = shoppingPresentation {
            aisleColumns(presentation.sections)
        } else if let receiptState = viewModel.shoppingReceiptState {
            ShoppingReceiptStateView(state: receiptState, clearChecked: clearCompleted)
        }
    }

    /// The aisles in columns, down then across, when the list is wide enough for two (`ShoppingAisleColumns`): the
    /// upright 13" iPad beside its recipes pane, or wider. A phone, the open Duo, the Mac, a narrow window and
    /// accessibility text sizes keep the one list.
    @ViewBuilder private func aisleColumns(_ sections: [ShoppingPresentationSection]) -> some View {
        let columns = aisleColumnCount
        if columns > 1 {
            let ranges = ShoppingAisleColumns.split(heights: sections.map { $0.items.count + 1 }, columns: columns)
            HStack(alignment: .top, spacing: CGFloat(ShoppingAisleColumns.columnSpacing)) {
                // Columns are named by position, so checking an item that moves an aisle to the next column keeps each
                // column's List (its measured height and any open swipe) and only moves rows.
                ForEach(Array(ranges.enumerated()), id: \.offset) { _, range in
                    ReceiptListView(
                        sections: Array(sections[range]),
                        pendingItemIDs: pendingItemIDs,
                        setChecked: settingChecked,
                        deleteItem: deleteItem,
                        failedItemIDs: failedRowIDs
                    ) { itemID in
                        failureBanners(rowNotices(itemID))
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                }
            }
        } else {
            ReceiptListView(
                sections: sections,
                pendingItemIDs: pendingItemIDs,
                setChecked: settingChecked,
                deleteItem: deleteItem,
                failedItemIDs: failedRowIDs
            ) { itemID in
                failureBanners(rowNotices(itemID))
            }
        }
    }

    /// How many columns the aisles take, worked out from the page's container before the page is capped, so the page
    /// widens only when three columns are drawn. An empty list keeps one column and the 760 pt page.
    private var aisleColumnCount: Int {
        let aisles = shoppingPresentation.flatMap { $0.emptyTitle == nil ? $0.sections.count : nil } ?? 0
        return ShoppingAisleColumns.count(
            containerWidth: Double(containerWidth),
            aisles: aisles,
            setsColumns: Self.setsAislesInColumns && !dynamicTypeSize.isAccessibilitySize
        )
    }

    /// Only the iPad sets its aisles in columns; every iPhone, the Duo included, keeps the one list.
    private static var setsAislesInColumns: Bool {
#if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
#else
        false
#endif
    }

    private func shoppingMarketEmptyState(title: String, message: String) -> some View {
        OuroEmptyState(title, description: message, alignment: .leading, variant: .outline)
    }

    @ViewBuilder private var statusBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            if viewModel.offlineIndicator.display != .synced {
                OfflineStatusView(display: viewModel.offlineIndicator.display, onDismiss: onDismissOfflineIndicator)
            }
            if let conflictBanner = viewModel.conflictBanner {
                Label(conflictBanner.message, systemImage: "exclamationmark.triangle")
                    .font(KitchenTableTheme.uiLabel)
                    .foregroundStyle(KitchenTableTheme.tomato)
                    .accessibilityHint(conflictBanner.actionTitle)
            }
            if let visibleActionStatusMessage {
                Label(visibleActionStatusMessage, systemImage: "checkmark.circle")
                    .font(KitchenTableTheme.uiLabel)
                    .foregroundStyle(KitchenTableTheme.herb)
            }
            if remindersErrorMessage != nil || !noticesAtTop.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    failureBanners(noticesAtTop)
                    if let remindersErrorMessage {
                        OuroBanner(remindersErrorMessage, tone: .destructive)
                    }
                }
                .id(Self.failureID)
            }
        }
    }

    private var visibleActionStatusMessage: String? {
        actionStatusMessage ?? addItemForm.actionStatusMessage
    }

    private var failureNotices: [ShoppingFailureNotice] {
        ShoppingFailureNotice.notices(
            failures: failedChanges.map(\.failure),
            feedback: effectiveShoppingMutationFeedback,
            isChanging: changesUnderWay > 0
        )
    }

    /// The items whose failure is said at their row: the ones showing.
    private var failedRowIDs: Set<String> {
        let failed = Set(failureNotices.compactMap(\.itemID))
        guard !failed.isEmpty, let sections = shoppingPresentation?.sections else { return [] }
        return failed.intersection(sections.flatMap(\.items).map(\.item.id))
    }

    private func rowNotices(_ itemID: String) -> [ShoppingFailureNotice] {
        failureNotices.filter { $0.itemID == itemID }
    }

    private var noticesAtTop: [ShoppingFailureNotice] {
        let rows = failedRowIDs
        return failureNotices.filter { notice in notice.itemID.map { !rows.contains($0) } ?? true }
    }

    /// Says what wasn't changed. Retry shows only where it does something.
    private func failureBanners(_ notices: [ShoppingFailureNotice]) -> some View {
        ForEach(notices) { notice in
            OuroBanner(notice.title, description: notice.message, tone: notice.isUnconfirmed ? .warning : .destructive) {
                if notice.retry != .none {
                    Button("Retry", action: { retry(notice) })
                        .buttonStyle(.ouro(.outline, tone: .secondary, size: .sm))
                        .disabled(notice.retry == .recovery && isRecovering)
                        .focused($isRetryButtonFocused)
                        .accessibilityHint("Retries only the failed shopping action.")
                }
            }
            .accessibilityIdentifier("shopping.failure")
        }
    }

    private var effectiveShoppingMutationFeedback: ShoppingMutationFeedback? {
        if let shoppingMutationFeedback {
            return shoppingMutationFeedback
        }
#if DEBUG
        guard ProcessInfo.processInfo.environment["SPOONJOY_SCREENSHOT_SHOPPING_VARIANT"] == "row-error" else {
            return nil
        }
        return ShoppingMutationFeedback(
            identity: ShoppingSurfaceMutationIdentity(
                kind: .setItemChecked,
                clientMutationID: "screenshot-row-error",
                itemID: "item_lemons"
            ),
            state: .failed,
            title: "Couldn't move lemons to Basket",
            message: "Try again in a moment.",
            retryIntent: .reconcileOnly(nil)
        )
#else
        return nil
#endif
    }

    /// A new change ends what earlier ones said. While others are still being sent, only the failure it replaces goes.
    private func clearFailures(for change: ShoppingChangeFailure) {
        withOuroAnimation(.layout, reduceMotion: accessibilityReduceMotion) {
            guard changesUnderWay == 0 else {
                failedChanges.removeAll { $0.failure.isReplaced(by: change) }
                return
            }
            failedChanges = []
            remindersErrorMessage = nil
        }
    }

    private func show(_ failure: ShoppingChangeFailure, of action: ShoppingSurfaceAction, recipeTitle: String? = nil) {
        withOuroAnimation(.layout, reduceMotion: accessibilityReduceMotion) {
            failedChanges.append(FailedShoppingChange(failure: failure, action: action, recipeTitle: recipeTitle))
            actionStatusMessage = nil
            addItemForm.actionStatusMessage = nil
        }
        isRetryButtonFocused = failure.canRetry
    }

    /// Return in the item field, or a press while the form isn't an input yet. A valid form runs the action's one
    /// handler, as the button does; an invalid one gets the form's own message.
    private func addItem() {
        if let input = addItemInput {
            Task { @MainActor in _ = try? await AddShoppingListItemAction.run(input) }
            return
        }
        Task { @MainActor in
            actionStatusMessage = nil
            clearFailures(for: ShoppingChangeFailure(
                .addItem(name: addItemForm.itemName, quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: ""),
                in: nil
            ))
            changesUnderWay += 1
            defer { changesUnderWay -= 1 }
            var submittedForm = addItemForm
            await submittedForm.submit(
                viewModel: viewModel,
                clientMutationID: clientMutationID(prefix: "shopping-add"),
                actionDidPlan: actionDidPlan
            )
            addItemForm = submittedForm
            if let failure = submittedForm.actionFailure {
                show(failure, of: .addItem(
                    name: submittedForm.itemName,
                    quantity: Double(submittedForm.itemQuantity),
                    unit: submittedForm.itemUnit,
                    categoryKey: nil,
                    iconKey: nil,
                    clientMutationID: ""
                ))
            }
        }
    }

    /// Registers this list's add as the action's live path: plan it on the current view model, send it with the
    /// list's own queue, and clear the form when the add came from it.
    private func registerLiveAdd() {
        ShoppingLiveAdd.host = { input in
            let action = ShoppingSurfaceAction.addItem(
                name: input.name,
                quantity: input.quantity,
                unit: input.unit ?? "",
                categoryKey: nil,
                iconKey: nil,
                clientMutationID: clientMutationID(prefix: "shopping-add")
            )
            actionStatusMessage = nil
            clearFailures(for: ShoppingChangeFailure(action, in: viewModel.shoppingList))
            changesUnderWay += 1
            defer { changesUnderWay -= 1 }
            do {
                let outcome = try await actionDidPlan(viewModel.plan(action))
                clearForm(added: input.name)
                addItemForm.actionStatusMessage = outcome.statusMessage
                return outcome
            } catch ShoppingMutationCoordinatorError.unsaved {
                // It is on the list, and the feedback says it isn't saved.
                clearForm(added: input.name)
                addItemForm.actionStatusMessage = nil
                throw ShoppingMutationCoordinatorError.unsaved
            } catch {
                show(ShoppingChangeFailure(action, in: viewModel.shoppingList, error: error), of: action)
                throw error
            }
        }
    }

    /// Empties the form once what it holds is on the list.
    private func clearForm(added name: String) {
        guard addItemForm.itemName.trimmingCharacters(in: .whitespacesAndNewlines) == name.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        addItemForm.itemName = ""
        addItemForm.itemQuantity = ""
        addItemForm.itemUnit = ""
    }

    private func settingChecked(_ item: ShoppingListItem, _ checked: Bool) {
        checkHapticTick += 1
        runAction(.setItemChecked(
            itemID: item.id,
            checked: checked,
            clientMutationID: clientMutationID(prefix: checked ? "shopping-check" : "shopping-uncheck")
        ), pendingItemID: item.id)
    }

    private func deleteItem(_ item: ShoppingListItem) {
        runAction(.deleteItem(
            itemID: item.id,
            clientMutationID: clientMutationID(prefix: "shopping-delete"),
            confirmation: .required
        ), pendingItemID: item.id)
    }

    private func clearCompleted() {
        runAction(.clearCompleted(
            clientMutationID: clientMutationID(prefix: "shopping-clear-completed"),
            confirmation: .required
        ))
    }

    private func clearAll() {
        runAction(.clearAll(
            clientMutationID: clientMutationID(prefix: "shopping-clear-all"),
            confirmation: .required
        ))
    }

    /// `recipeTitle` names the recipe whose ingredients are being added, for the message if they can't be. A retry leaves
    /// what the other failed changes say, since they haven't been tried again.
    private func runAction(_ action: ShoppingSurfaceAction, pendingItemID: String? = nil, recipeTitle: String? = nil, isRetry: Bool = false) {
        Task {
            await perform(action, pendingItemID: pendingItemID, recipeTitle: recipeTitle, isRetry: isRetry)
        }
    }

    @MainActor private func perform(_ action: ShoppingSurfaceAction, pendingItemID: String?, recipeTitle: String?, isRetry: Bool) async {
        let planned = Result { try viewModel.plan(action) }
        if let prompt = try? planned.get().confirmationPrompt {
            activeConfirmationDialog = ShoppingConfirmationDialog(
                prompt: prompt,
                confirmedAction: confirmedAction(for: action)
            )
            return
        }
        if !isRetry {
            clearFailures(for: ShoppingChangeFailure(action, in: viewModel.shoppingList, recipeTitle: recipeTitle))
        }
        changesUnderWay += 1
        if let pendingItemID {
            pendingItemIDs.insert(pendingItemID)
        }
        defer {
            changesUnderWay -= 1
            if let pendingItemID {
                pendingItemIDs.remove(pendingItemID)
            }
        }
        do {
            let plan = try planned.get()
            if let blockedReason = plan.blockedReason {
                show(ShoppingChangeFailure(action, in: viewModel.shoppingList, recipeTitle: recipeTitle, reason: blockedReason), of: action)
                return
            }
            actionStatusMessage = try await actionDidPlan(plan).statusMessage
            addItemForm.actionStatusMessage = nil
            if case .addItem(let name, _, _, _, _, _) = action {
                clearForm(added: name)
            }
        } catch ShoppingMutationCoordinatorError.dependencyRejected, ShoppingMutationCoordinatorError.unsaved {
            // The feedback says what to act on: the change this one waited on, or saving it.
            actionStatusMessage = nil
        } catch {
            show(ShoppingChangeFailure(action, in: viewModel.shoppingList, recipeTitle: recipeTitle, error: error), of: action, recipeTitle: recipeTitle)
        }
    }

    private func retry(_ notice: ShoppingFailureNotice) {
        switch notice.retry {
        case .none:
            break
        case .sameChange:
            guard let index = failedChanges.firstIndex(where: { $0.failure.clientMutationID == notice.id }) else { return }
            let change = failedChanges.remove(at: index)
            runAction(resubmittedAction(change.action), recipeTitle: change.recipeTitle, isRetry: true)
        case .recovery:
            Task { @MainActor in
                isRecovering = true
                defer { isRecovering = false }
                // The feedback says what is left when this doesn't finish the change.
                actionStatusMessage = try? await retryShoppingMutationRecovery().statusMessage
                addItemForm.actionStatusMessage = nil
            }
        }
    }

    private func resubmittedAction(_ action: ShoppingSurfaceAction) -> ShoppingSurfaceAction {
        switch action {
        case .addItem(let name, let quantity, let unit, let categoryKey, let iconKey, _):
            .addItem(name: name, quantity: quantity, unit: unit, categoryKey: categoryKey, iconKey: iconKey, clientMutationID: clientMutationID(prefix: "shopping-add-retry"))
        case .setItemChecked(let itemID, let checked, _):
            .setItemChecked(itemID: itemID, checked: checked, clientMutationID: clientMutationID(prefix: "shopping-check-retry"))
        case .deleteItem(let itemID, _, let confirmation):
            .deleteItem(itemID: itemID, clientMutationID: clientMutationID(prefix: "shopping-delete-retry"), confirmation: confirmation)
        case .addRecipeIngredients(let recipeID, let scaleFactor, let recipeIngredients, _):
            .addRecipeIngredients(recipeID: recipeID, scaleFactor: scaleFactor, recipeIngredients: recipeIngredients, clientMutationID: clientMutationID(prefix: "shopping-recipe-retry"))
        case .clearCompleted(_, let confirmation):
            .clearCompleted(clientMutationID: clientMutationID(prefix: "shopping-clear-completed-retry"), confirmation: confirmation)
        case .clearAll(_, let confirmation):
            .clearAll(clientMutationID: clientMutationID(prefix: "shopping-clear-all-retry"), confirmation: confirmation)
        }
    }

    private func confirmedAction(for action: ShoppingSurfaceAction) -> ShoppingSurfaceAction {
        switch action {
        case .deleteItem(let itemID, let clientMutationID, _):
            .deleteItem(itemID: itemID, clientMutationID: clientMutationID, confirmation: .confirmed)
        case .clearCompleted(let clientMutationID, _):
            .clearCompleted(clientMutationID: clientMutationID, confirmation: .confirmed)
        case .clearAll(let clientMutationID, _):
            .clearAll(clientMutationID: clientMutationID, confirmation: .confirmed)
        case .addItem, .setItemChecked, .addRecipeIngredients:
            action
        }
    }

    private func clientMutationID(prefix: String) -> String {
        "\(prefix)-\(UUID().uuidString)"
    }
}

private struct CompactMenuTapTarget: ViewModifier {
    let isCompact: Bool

    func body(content: Content) -> some View {
        if isCompact {
            content.frame(minWidth: KitchenTableTheme.minimumTouchTarget, minHeight: KitchenTableTheme.minimumTouchTarget)
        } else {
            content
        }
    }
}

/// A change that wasn't made, with what Retry needs to make it again.
private struct FailedShoppingChange: Equatable {
    let failure: ShoppingChangeFailure
    let action: ShoppingSurfaceAction
    let recipeTitle: String?
}

private struct ShoppingConfirmationDialog: Identifiable {
    let id: UUID
    let prompt: ShoppingActionConfirmationPrompt
    let confirmedAction: ShoppingSurfaceAction

    init(prompt: ShoppingActionConfirmationPrompt, confirmedAction: ShoppingSurfaceAction) {
        self.id = UUID()
        self.prompt = prompt
        self.confirmedAction = confirmedAction
    }
}

private struct ShoppingReceiptStateView: View {
    let state: ShoppingReceiptState
    let clearChecked: () -> Void

    /// Clear checked when everything is in the basket, and otherwise no button: the composer above already offers
    /// both typing an item and the recipe action, so repeating "Add a recipe" here showed it twice.
    var body: some View {
        OuroEmptyState(
            state.title,
            description: state.message,
            alignment: .leading,
            variant: .outline
        ) {
            if state.action == .clearChecked {
                Button(action: clearChecked) {
                    Label(ShoppingReceiptAction.clearChecked.title, systemImage: "checkmark.circle")
                }
                .buttonStyle(.ouro(.outline, tone: .secondary, fullWidth: true))
            }
        }
    }
}
