import SpoonjoyCore
import Foundation
import OuroHX
import SwiftUI
#if os(iOS)
import UIKit
#endif

#if os(iOS)
/// Puts the caret after the words when another field takes over from the system's search field, as an open Duo is turned.
/// The system's field reports its caret at the start as it goes, and Ouro, which carries the caret across, gives the new
/// field that, so typing on would go in front of what was typed.
@MainActor
private final class SearchCaretHandover {
    /// One for the app: opening or shutting the Duo builds the page again between the two fields.
    static let shared = SearchCaretHandover()
    /// Longer than the five seconds Ouro keeps a caret for, as it leaves out the time the app was stalled.
    private static let moment: TimeInterval = 10
    private weak var systemField: UITextField?
    private var systemFieldLeftAt: Date?

    func ended(_ field: Any?) {
        guard let field = field as? UISearchTextField else { return }
        (systemField, systemFieldLeftAt) = (field, Date())
    }

    /// `words` is what Search holds, so a field that holds anything else, such as another window's, is left alone. What
    /// the system's field left stays noted until a field has kept the caret, as opening a Duo can swap fields twice.
    func began(_ field: Any?, words: String) {
        guard !words.isEmpty, let leftAt = systemFieldLeftAt, Date().timeIntervalSince(leftAt) < Self.moment,
              let field = field as? UITextField, field !== systemField else { return }
        Task {
            // Ouro places the caret just after the field takes it.
            try? await Task.sleep(for: .milliseconds(100))
            guard systemFieldLeftAt == leftAt, field.isFirstResponder, field.text == words else { return }
            systemFieldLeftAt = nil
            guard let caret = field.selectedTextRange, caret.isEmpty,
                  field.compare(caret.start, to: field.beginningOfDocument) == .orderedSame else { return }
            field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
        }
    }
}
#endif

struct SearchView: View {
    private static let screenshotAccountIDEnvironmentKey = "SPOONJOY_SCREENSHOT_ACCOUNT_ID"
    private static let screenshotDisableSearchFocusEnvironmentKey = "SPOONJOY_SCREENSHOT_DISABLE_SEARCH_FOCUS"
    private static let screenshotProofPathEnvironmentKey = "SPOONJOY_SCREENSHOT_PROOF_PATH"

    @Binding private var search: SearchState
    @State private var inFlightRequest: SearchSurfaceRequest?
    @FocusState private var isSearchFieldFocused: Bool
    /// The field the page draws on a spread. It has a flag of its own: the system field's can still read true as that
    /// field goes, and setting a flag to what it already is moves no caret.
    @FocusState private var isPageFieldFocused: Bool
    /// Whether the page draws the field, so focus is asked for the one field there is.
    @State private var drawsField = false

    private let viewModel: SearchSurfaceViewModel
    private let openRoute: (AppRoute) -> Void
    private let recipeCovers: [String: URL]
    private let cookbookCovers: [String: URL]
    /// The caret that opening Search asks for. The shell keeps it, as folding builds this page again.
    @Binding private var focusRequest: SearchFocusRequest
    /// The caret of the Search tab's field, which the shell owns on iPhone.
    private let searchTabFieldFocus: FocusState<Bool>.Binding?
    /// Whether this is an iPhone that folds, however it is held.
    private let isFoldable: Bool
    private let searchTask: @MainActor @Sendable (SearchState) async -> Void
    private let onDismissOfflineIndicator: @MainActor @Sendable () -> Void
    private let debounce = SearchSurfaceDebouncePolicy(delayMilliseconds: 350, defaultLimit: 20)

    @Environment(\.spoonjoyCompactNavigation) private var usesCompactNavigation
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    init(
        search: Binding<SearchState>,
        viewModel: SearchSurfaceViewModel,
        openRoute: @escaping (AppRoute) -> Void,
        recipeCovers: [String: URL] = [:],
        cookbookCovers: [String: URL] = [:],
        focusRequest: Binding<SearchFocusRequest> = .constant(SearchFocusRequest()),
        searchTabFieldFocus: FocusState<Bool>.Binding? = nil,
        isFoldable: Bool = false,
        searchTask: @escaping @MainActor @Sendable (SearchState) async -> Void = { _ in },
        onDismissOfflineIndicator: @escaping @MainActor @Sendable () -> Void = {}
    ) {
        _search = search
        self.viewModel = viewModel
        self.openRoute = openRoute
        self.recipeCovers = recipeCovers
        self.cookbookCovers = cookbookCovers
        _focusRequest = focusRequest
        self.searchTabFieldFocus = searchTabFieldFocus
        self.isFoldable = isFoldable
        self.searchTask = searchTask
        self.onDismissOfflineIndicator = onDismissOfflineIndicator
    }

    var body: some View {
        Group {
            if usesCompactNavigation {
                // As a Duo opens, the fold can be reported while the Search tab is still up. The page is about to go, and
                // built again it would take the caret back.
                onePage
            } else {
                FoldLayoutReader { layout in
                    if layout.isSpread {
                        spread(layout)
                    } else {
                        onePage
                    }
                }
            }
        }
        .navigationTitle("Search")
        .onAppear {
            focusSearchFieldIfNeeded()
        }
        // The shell's request can come just after the page.
        .onChange(of: focusRequest.isPending) {
            focusSearchFieldIfNeeded()
        }
#if os(iOS)
        // The field says itself that it has the caret, which uses the request up. A focus flag can't: it reads true from when
        // the caret is asked for, field or no field.
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { notification in
            focusRequest.end()
            if isFoldable {
                SearchCaretHandover.shared.began(notification.object, words: search.text)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)) { notification in
            SearchCaretHandover.shared.ended(notification.object)
        }
        // A field asked before it is in a window doesn't take the caret, and asking again changes nothing until the flag
        // has gone back, so ask anew for a few seconds.
        .task(id: focusRequest.isPending) {
            for _ in 0..<10 where focusRequest.isPending {
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, focusRequest.isPending else { return }
                (isSearchFieldFocused, isPageFieldFocused) = (false, false)
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                focusSearchFieldIfNeeded()
            }
        }
#endif
        .onSubmit(of: .search) {
            Task {
                await searchTask(search)
            }
        }
        // A container keeps the page identifier off the result rows, which carry their own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(SearchSurfaceContract.typedRows)
        .accessibilityHint(SearchSurfaceContract.searchableScopes)
        .accessibilityValue(searchableScopeOrder.map(\.rawValue).joined(separator: ", "))
        .task(id: search.route.stateIdentifier) {
            focusSearchFieldIfNeeded()
#if !os(iOS)
            // A Mac field doesn't say that it has the caret until the first letter. Its bar comes with the page, so asking as
            // the page appears and once more here is the whole request.
            focusRequest.end()
#endif
            await writeScreenshotProofIfNeeded()
            await ScreenshotAccessibilityProofWriter.writeIfNeeded(
                route: "search",
                source: "SearchView",
                runtimeContext: screenshotAccessibilityRuntimeContext
            )
            await debounceSearch()
        }
    }

    private var onePage: some View {
        KitchenTablePage {
            resultsHeader
            offlineStatus
            results
        }
#if os(iOS)
        .safeAreaBar(edge: .top) {
            scopePicker
                .padding(.horizontal, KitchenTableTheme.pagePadding)
                .padding(.bottom, 8)
                .frame(maxWidth: 720)
        }
#endif
        .tint(KitchenTableTheme.herb)
        .modifier(SearchFieldChrome(
            ownsSearchField: !usesCompactNavigation,
            text: searchTextBinding,
            scope: searchScopeBinding,
            scopes: searchableScopeOrder,
            isFocused: $isSearchFieldFocused
        ))
        .ouroKeepsFocus(systemFieldFocus, systemFieldName)
    }

    /// The name OuroTextField keeps its own focus by, so a caret in the system's field, the bar's or the Search tab's,
    /// moves to the page's own when the phone is opened mid-search, and back when it is folded. On a device that doesn't
    /// fold, a wide page has a name of its own: an iPad window or a turned iPhone that changes width neither gives nor
    /// takes the caret.
    private var systemFieldName: String {
        usesCompactNavigation || isFoldable ? "OuroTextField.Search Spoonjoy" : "Search.wide"
    }

    private var systemFieldFocus: FocusState<Bool>.Binding {
        if usesCompactNavigation, let searchTabFieldFocus {
            return searchTabFieldFocus
        }
        return $isSearchFieldFocused
    }

    /// Held open like a book, the field takes the left page and the results the right, as on the web, so nothing sits on
    /// the hinge (spoonjoy-apple#654). The system's field spans the whole bar, across the hinge, so here the page draws the
    /// field. The scopes sit under it, not over the results: the right page is narrower, and cut "Shopping" short.
    private func spread(_ layout: BookSpreadLayout) -> some View {
        KitchenTableSpread(layout: layout) {
            KitchenTableSpreadPage(.leading) {
                pageField
#if os(iOS)
                scopePicker
#endif
                offlineStatus
            }
        } trailing: {
            KitchenTableSpreadPage(.trailing) {
                resultsHeader
                results
            }
        }
        .tint(KitchenTableTheme.herb)
#if os(iOS)
        // The shell offers a search field in the bar on every wide page; here it would be a second one.
        .toolbar(removing: .search)
#endif
    }

    private var pageField: some View {
        OuroTextField("Search Spoonjoy", text: searchTextBinding, type: .search, hideLabel: true, clearable: true) {
            Task {
                await searchTask(search)
            }
        }
        .focused($isPageFieldFocused)
        .accessibilityIdentifier("search.field")
        // The page is laid out as one before it knows of the fold, so this field comes after the page has asked for focus.
        .onAppear {
            drawsField = true
            if isSearchFieldFocused {
                // The one page drawn first had the caret, or had been asked to take it.
                isSearchFieldFocused = false
                focusRequest.handOver()
            }
            focusSearchFieldIfNeeded(drawsField: true)
        }
        .onDisappear {
            drawsField = false
            isPageFieldFocused = false
        }
    }

    private var resultsHeader: some View {
        KitchenTableHeader(
            title: "Search",
            subtitle: search.query.isEmpty ? "Find something cookable." : "Results for \(search.query)",
            hidesTitleInCompactNavigation: true
        )
    }

    @ViewBuilder private var offlineStatus: some View {
        if viewModel.offlineIndicator.display.isVisible {
            OfflineStatusView(display: viewModel.offlineIndicator.display, onDismiss: onDismissOfflineIndicator)
        }
    }

    @ViewBuilder private var results: some View {
        if let errorState = viewModel.errorState {
            OuroEmptyState(
                errorState.title,
                systemImage: errorState.systemImage,
                description: errorState.message,
                alignment: .leading
            )
        }

        if viewModel.sections.isEmpty, let emptyState = viewModel.emptyState {
            OuroEmptyState(
                emptyState.title,
                systemImage: emptyState.systemImage,
                description: emptyState.message,
                alignment: .leading
            ) {
                // A narrowed search that finds nothing offers the whole of Spoonjoy as its one way on.
                if !search.query.isEmpty, search.scope != .all {
                    OuroButton("Search everything", systemImage: "magnifyingglass", variant: .soft) {
                        searchScopeBinding.wrappedValue = .all
                    }
                    .accessibilityIdentifier("search.empty.searchEverything")
                }
            }
        } else {
            ForEach(viewModel.sections) { section in
                SearchSurfaceSectionView(section: section, recipeCovers: recipeCovers, cookbookCovers: cookbookCovers, openRoute: openRoute)
            }
        }
    }

    private var shouldAutoFocusSearchField: Bool {
        !Self.truthy(ProcessInfo.processInfo.environment[Self.screenshotDisableSearchFocusEnvironmentKey])
    }

    private static func truthy(_ rawValue: String?) -> Bool {
        guard let value = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return ["1", "true", "yes", "y", "on"].contains(value)
    }

    private func focusSearchFieldIfNeeded() {
        focusSearchFieldIfNeeded(drawsField: drawsField)
    }

    private func focusSearchFieldIfNeeded(drawsField: Bool) {
        // On iPhone the search tab owns the field; selecting the tab activates it.
        guard shouldAutoFocusSearchField, !usesCompactNavigation else {
            isSearchFieldFocused = false
            isPageFieldFocused = false
            return
        }
        // This runs again on every keystroke and whenever the field is drawn anew, and asks only for the caret that opening
        // Search asked for and no field has had yet.
        guard focusRequest.isPending else { return }
        if drawsField {
            isPageFieldFocused = true
        } else {
            isSearchFieldFocused = true
        }
    }

    private var searchTextBinding: Binding<String> {
        Binding(
            get: { search.text },
            set: { text in
                if text != search.text {
                    focusRequest.end()
                }
                let hadQuery = search.hasQuery
                search.update(query: text, scope: search.scope)
                // The debounce plans nothing for an empty field, so its old results would stay.
                if hadQuery && !search.hasQuery {
                    Task {
                        await searchTask(search)
                    }
                }
            }
        )
    }

    private var searchScopeBinding: Binding<SearchScope> {
        Binding(
            get: { search.scope },
            set: { scope in
                focusRequest.end()
                search.update(query: search.text, scope: scope)
                Task {
                    await searchTask(search)
                }
            }
        )
    }

    private var searchableScopeOrder: [SearchScope] {
        viewModel.searchableScopes
    }

#if os(iOS)
    /// On iOS the scopes take a bar of their own at the top of the page, as the Recipes tab's Mine, Saved and Everyone
    /// do, so the page starts beneath them. The system's scope bar floated over the page without making room, and hid
    /// "Results for …", the only place an iPhone shows the query.
    private var scopePicker: some View {
        Picker("Search in", selection: searchScopeBinding) {
            ForEach(searchableScopeOrder, id: \.rawValue) { scope in
                Text(SearchSurfaceNativeChrome.title(for: scope)).tag(scope)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("search.scopes")
    }
#endif

    private var screenshotAccessibilityRuntimeContext: ScreenshotAccessibilityRuntimeContext {
        ScreenshotAccessibilityRuntimeContext(
            dynamicTypeSize: String(describing: dynamicTypeSize),
            reduceMotionEnabled: accessibilityReduceMotion
        )
    }

    @MainActor
    private func debounceSearch() async {
        let decision = debounce.plan(
            previous: viewModel.state,
            next: search,
            inFlight: inFlightRequest
        )
        if decision.cancelsInFlightSearch {
            inFlightRequest = nil
        }
        guard let scheduledRequest = decision.scheduledRequest else {
            return
        }

        inFlightRequest = scheduledRequest
        defer {
            if inFlightRequest == scheduledRequest {
                inFlightRequest = nil
            }
        }
        if decision.delayMilliseconds > 0 {
            try? await Task.sleep(nanoseconds: UInt64(decision.delayMilliseconds) * 1_000_000)
        }
        guard !Task.isCancelled else {
            return
        }

        await searchTask(SearchState(query: scheduledRequest.query, scope: scheduledRequest.scope))
    }

    @MainActor
    private func writeScreenshotProofIfNeeded() async {
#if DEBUG
        guard let rawPath = ProcessInfo.processInfo.environment[Self.screenshotProofPathEnvironmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawPath.isEmpty else {
            return
        }
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard !Task.isCancelled else {
            return
        }
        let accountID = ProcessInfo.processInfo.environment[Self.screenshotAccountIDEnvironmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let outputURL = URL(fileURLWithPath: rawPath)
        let payload: [String: Any] = [
            "route": "search",
            "routeIdentifier": search.route.stateIdentifier,
            "query": search.query,
            "scope": search.scope.rawValue,
            "searchScopes": searchableScopeOrder.map(\.rawValue),
            "accountID": accountID,
            "visibleSections": viewModel.sections.map(\.title),
            "source": "SearchView",
            "writtenAt": ISO8601DateFormatter().string(from: Date())
        ]
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) else {
            return
        }
        try? FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: outputURL, options: [.atomic])
#endif
    }
}

private enum SearchSurfaceContract {
    static let searchableScopes = "searchable scopes"
    static let typedRows = "typed rows"
}

/// On iPhone the shell's search tab owns the search field, applied to the TabView; everywhere else this page
/// owns it, pinned in the navigation bar on iOS. On iOS the scopes are the page's own picker (`scopePicker`); the Mac
/// keeps the system's scope bar.
private struct SearchFieldChrome: ViewModifier {
    let ownsSearchField: Bool
    @Binding var text: String
    @Binding var scope: SearchScope
    let scopes: [SearchScope]
    let isFocused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        if ownsSearchField {
            content
#if os(iOS)
                .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Spoonjoy")
                .searchFocused(isFocused)
#else
                .searchable(text: $text, prompt: "Search Spoonjoy")
                .searchFocused(isFocused)
                .searchScopes($scope) {
                    ForEach(scopes, id: \.rawValue) { scope in
                        Text(SearchSurfaceNativeChrome.title(for: scope)).tag(scope)
                    }
                }
#endif
        } else {
            content
        }
    }
}

enum SearchSurfaceNativeChrome {
    static func title(for scope: SearchScope) -> String {
        scope.compactTitle
    }
}

private struct SearchSurfaceSectionView: View {
    let section: SearchSurfaceSection
    let recipeCovers: [String: URL]
    let cookbookCovers: [String: URL]
    let openRoute: (AppRoute) -> Void
    @Environment(\.moderation) private var moderation
    /// The tab stack's cover-zoom namespace, so a recipe result grows into its recipe.
    @Environment(\.recipeZoomNamespace) private var tabRecipeTransition
    @Namespace private var localRecipeTransition

    /// Results from blocked chefs and things this person reported leave search at once, before the server's own
    /// filtering catches up.
    private var visibleRows: [SearchSurfaceRow] {
        section.rows.filter { !moderation.ledger.hidesSearchResult($0.result) }
    }

    var body: some View {
        if !visibleRows.isEmpty {
            rows
        }
    }

    private var rows: some View {
        KitchenTableSection(title: section.title) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(visibleRows) { row in
                    if row.result.type == .recipe {
                        if row.id != visibleRows.first?.id {
                            RecipeIndexRowSeparator()
                        }
                        RecipeIndexRow(
                            id: row.result.id,
                            title: row.title,
                            detail: [row.subtitle, row.snippetText ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                            coverURL: row.imageURL(recipeCovers: recipeCovers, cookbookCovers: cookbookCovers),
                            shareURL: row.result.canonicalURL,
                            accessibilityLabel: row.accessibilityLabel,
                            namespace: tabRecipeTransition ?? localRecipeTransition
                        ) {
                            openRoute(row.openRoute)
                        }
                        .accessibilityIdentifier("search.result")
                    } else {
                        Button {
                            openRoute(row.openRoute)
                        } label: {
                            SearchSurfaceRowView(row: row, imageURL: row.imageURL(recipeCovers: recipeCovers, cookbookCovers: cookbookCovers))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search.result")
                    }
                }
            }
        }
    }
}

private struct SearchSurfaceRowView: View {
    let row: SearchSurfaceRow
    let imageURL: URL?

    var body: some View {
        KitchenTableObjectRow(title: row.title, subtitle: row.subtitle, detail: row.snippetText, titleFont: KitchenTableTheme.indexTitle) {
            SearchSurfaceThumbnail(row: row, imageURL: imageURL)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.accessibilityLabel)
    }
}

private struct SearchSurfaceThumbnail: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    let row: SearchSurfaceRow
    let imageURL: URL?
    @State private var readinessInstanceID = UUID().uuidString

    var body: some View {
        ZStack {
            if let imageURL {
                CachedAsyncImage(url: imageURL, animation: imageLoadingAnimation) { phase in
                    let readinessPhase = readinessPhase(for: phase)
                    KitchenTableImagePhaseView(phase: phase, reduceMotion: accessibilityReduceMotion) {
                        thumbnailFill
                    }
                    .task(id: readinessPhase) {
                        await record(readinessPhase, token: readinessToken(for: imageURL))
                    }
                }
                .id(imageURL.absoluteString)
                .onDisappear {
                    let token = readinessToken(for: imageURL)
                    Task {
                        await ScreenshotVisualReadiness.removeMedia(token)
                    }
                }
            } else {
                thumbnailFill
            }
        }
        .frame(width: 56, height: 56)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.cover, style: .continuous))
        .recipeZoomSource(id: row.result.type == .recipe ? row.result.id : nil)
    }

    private var imageLoadingAnimation: Animation? {
        accessibilityReduceMotion ? nil : .easeInOut(duration: 0.18)
    }

    private var thumbnailFill: some View {
        ZStack {
            RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.cover, style: .continuous)
                .fill(accent.opacity(0.14))
            Image(systemName: row.systemImage)
                .foregroundStyle(accent)
                .accessibilityHidden(true)
        }
    }

    private var accent: Color {
        switch row.result.type {
        case .recipe:
            KitchenTableTheme.tomato
        case .cookbook:
            KitchenTableTheme.brass
        case .chef:
            KitchenTableTheme.herb
        case .shoppingListItem:
            KitchenTableTheme.ink
        }
    }

    private func readinessPhase(for phase: CachedImagePhase) -> SearchImageReadinessPhase {
        switch phase {
        case .empty:
            .pending
        case .success:
            .loaded
        case .failure:
            .failed
        }
    }

    private func readinessToken(for url: URL) -> ScreenshotVisualReadinessMediaToken {
        ScreenshotVisualReadinessMediaToken(
            resourceID: "search-thumbnail:\(url.absoluteString)",
            instanceID: readinessInstanceID
        )
    }

    private func record(
        _ phase: SearchImageReadinessPhase,
        token: ScreenshotVisualReadinessMediaToken
    ) async {
        switch phase {
        case .pending:
            await ScreenshotVisualReadiness.beginMedia(token)
        case .loaded:
            await ScreenshotVisualReadiness.finishMedia(token, succeeded: true)
        case .failed:
            await ScreenshotVisualReadiness.finishMedia(token, succeeded: false)
        }
    }
}

private enum SearchImageReadinessPhase: Hashable {
    case pending
    case loaded
    case failed
}

private struct KitchenTableImagePhaseView<Placeholder: View>: View {
    let phase: CachedImagePhase
    let reduceMotion: Bool
    @ViewBuilder let placeholder: () -> Placeholder

    var body: some View {
        switch phase {
        case .empty:
            placeholder()
        case .success(let image):
            image
                .resizable()
                .scaledToFill()
                .transition(reduceMotion ? .identity : .opacity)
        case .failure:
            placeholder()
        }
    }
}
