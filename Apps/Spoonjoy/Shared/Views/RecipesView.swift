import SpoonjoyCore
import Foundation
import OuroHX
import SwiftUI

struct RecipesView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    let viewModel: RecipeCatalogViewModel
    let openRoute: (AppRoute) -> Void
    private let headerEyebrow: String
    private let title: String
    private let searchPrompt: String
    private let loadingTitle: String
    private let loadingSubtitle: String
    private let proofRoute: String
    private let proofSource: String
    private let emptyStateOverride: RecipeCatalogEmptyState?
    /// What a search that finds nothing says, for a list that searches other fields than My Recipes.
    private let noMatchesOverride: RecipeCatalogEmptyState?
    /// The empty list's one way in: Add a recipe for your own kitchen, Open cookbooks for the saved list.
    private let emptyAction: RecipesEmptyAction?
    /// Replaces the result count under the title when the list is not the whole set, like Everyone's most recent.
    private let subtitleOverride: ((RecipeCatalogState) -> String?)?
    /// Loads the list again when it changes while it is open, as Saved does when the server answers after the page opened.
    private let followsChanges: Bool
    /// My Recipes' filter; nil on the other lists, and while there is nothing to filter.
    private let filtering: Binding<MyRecipesFiltering>?
    @OuroKeptState private var isFilterPresented = false
    @OuroKeptState private var state: RecipeCatalogState
    @OuroKeptState private var query: String
    @State private var isLoading = false
    @State private var containerWidth: CGFloat = 0
    /// The tab stack's cover-zoom namespace, so a tapped cover grows into its recipe; its own outside a tab stack.
    @Environment(\.recipeZoomNamespace) private var tabRecipeTransition
    @Namespace private var localRecipeTransition

    init(
        viewModel: RecipeCatalogViewModel,
        openRoute: @escaping (AppRoute) -> Void,
        headerEyebrow: String = "",
        title: String = "My Recipes",
        searchPrompt: String = "Search my recipes",
        loadingTitle: String = "Loading recipes",
        loadingSubtitle: String = "Opening your recipe index.",
        proofRoute: String = "recipes",
        proofSource: String = "RecipesView",
        emptyStateOverride: RecipeCatalogEmptyState? = nil,
        noMatchesOverride: RecipeCatalogEmptyState? = nil,
        emptyAction: RecipesEmptyAction? = nil,
        subtitleOverride: ((RecipeCatalogState) -> String?)? = nil,
        followsChanges: Bool = false,
        filtering: Binding<MyRecipesFiltering>? = nil
    ) {
        self.viewModel = viewModel
        self.openRoute = openRoute
        self.headerEyebrow = headerEyebrow
        self.title = title
        self.searchPrompt = searchPrompt
        self.loadingTitle = loadingTitle
        self.loadingSubtitle = loadingSubtitle
        self.proofRoute = proofRoute
        self.proofSource = proofSource
        self.emptyStateOverride = emptyStateOverride
        self.noMatchesOverride = noMatchesOverride
        self.emptyAction = emptyAction
        self.subtitleOverride = subtitleOverride
        self.followsChanges = followsChanges
        self.filtering = filtering
        // By list: as one list takes another's place both are drawn, and under one name the new one opens with the old one's rows.
        _state = OuroKeptState(wrappedValue: viewModel.state, "state.\(proofRoute)")
        _query = OuroKeptState(wrappedValue: viewModel.state.query, "query.\(proofRoute)")
    }

    private var recipeTransition: Namespace.ID {
        tabRecipeTransition ?? localRecipeTransition
    }

    var body: some View {
        KitchenTablePage(maxContentWidth: CGFloat(RecipeIndexColumns.pageWidth(columns: indexColumns))) {
            KitchenTableHeader(
                eyebrow: headerEyebrow,
                title: title,
                subtitle: subtitleOverride.map { $0(state) }
                    ?? filtering?.wrappedValue.subtitle(countLabel: state.resultCountLabel) ?? state.resultCountLabel,
                hidesTitleInCompactNavigation: true
            )

            if isLoading && state.rows.isEmpty || state.emptyState?.isLoading == true {
                KitchenTableLoadingStateView(title: loadingTitle, subtitle: loadingSubtitle, systemImage: "book")
            } else if state.rows.isEmpty, let filteredOut = filtering?.wrappedValue.emptyState(query: query) {
                filteredEmptyState(filteredOut)
            } else if let emptyState = state.resolvedEmptyState(overridingDefaultWith: emptyStateOverride, noMatches: noMatchesOverride) {
                recipesEmptyState(emptyState)
            } else {
                // The Kitchen already leads with a recipe, so the index starts at the first row instead of
                // repeating that hero.
                recipeIndex(rows: state.rows)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
        .reloadsOnPull { await loadCatalog(query: query) }
        .searchable(text: $query, prompt: searchPrompt)
        .toolbar {
            if let filtering {
                ToolbarItem(placement: .primaryAction) {
                    filterButton(filtering.wrappedValue)
                }
            }
        }
        .ouroFoldSheet(isPresented: $isFilterPresented, closeLabel: nil) {
            if let filtering {
                RecipesFilterSheet(filtering: filtering, query: query)
#if os(macOS)
                    .frame(minWidth: 460, idealWidth: 520, minHeight: 480, idealHeight: 600)
#endif
            }
        }
        .onChange(of: isFilterPresented) { _, isPresented in
            // The sheet's button counts what is typed in the search, so the list has to show it, entered or not.
            guard !isPresented else { return }
            Task { await loadCatalog(query: query) }
        }
        .onChange(of: filtering?.wrappedValue.filteredIDs) {
            Task { await loadCatalog(query: query) }
        }
        .onSubmit(of: .search) {
            Task {
                await loadCatalog(query: query)
            }
        }
        .onChange(of: viewModel.state.rows) { followChanges() }
        .onChange(of: viewModel.state.isComplete) { followChanges() }
        .onChange(of: viewModel.state.emptyState) { followChanges() }
        .task {
            await loadCatalog(query: query)
            await RecipeCoverPrefetcher.prefetch(state.rows.compactMap(\.coverImageURL))
            await ScreenshotAccessibilityProofWriter.writeIfNeeded(
                route: proofRoute,
                source: proofSource,
                runtimeContext: ScreenshotAccessibilityRuntimeContext(
                    dynamicTypeSize: String(describing: dynamicTypeSize),
                    reduceMotionEnabled: accessibilityReduceMotion
                )
            )
        }
    }

    private func filterButton(_ filtering: MyRecipesFiltering) -> some View {
        Button {
            isFilterPresented = true
        } label: {
            Label("Filter", systemImage: filtering.summary == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityValue(filtering.summary.map { "Recipes \($0)" } ?? "")
        .accessibilityIdentifier("recipes.filter")
    }

    private func filteredEmptyState(_ emptyState: RecipeCatalogEmptyState) -> some View {
        OuroEmptyState(emptyState.title, description: emptyState.message, alignment: .leading, variant: .outline) {
            Button {
                filtering?.wrappedValue.filter.clear()
                query = ""
                Task { await loadCatalog(query: "") }
            } label: {
                Label(query.isEmpty ? "Clear filters" : "Clear search and filters", systemImage: "xmark.circle")
            }
            .buttonStyle(.ouro(.outline, tone: .secondary, fullWidth: true))
            .accessibilityIdentifier("recipes.empty.clearFilters")
        }
        .accessibilityIdentifier("recipes.emptyState")
    }

    private func recipesEmptyState(_ emptyState: RecipeCatalogEmptyState) -> some View {
        OuroEmptyState(
            emptyState.title,
            description: emptyState.message.isEmpty ? nil : emptyState.message,
            alignment: .leading,
            variant: .outline
        ) {
            if state.emptyState == .noMatches {
                Button {
                    query = ""
                    Task { await loadCatalog(query: "") }
                } label: {
                    Label("Clear search", systemImage: "xmark.circle")
                }
                .buttonStyle(.ouro(.outline, tone: .secondary, fullWidth: true))
                .accessibilityIdentifier("recipes.empty.clearSearch")
            } else if let emptyAction {
                Button(action: emptyAction.perform) {
                    Label(emptyAction.title, systemImage: emptyAction.systemImage)
                }
                .buttonStyle(.ouro(.solid, fullWidth: true))
                .accessibilityIdentifier("recipes.empty.action")
            }
        }
        .accessibilityIdentifier("recipes.emptyState")
    }

    /// True when the page shows the index, not the loading view or an empty state.
    private var showsIndex: Bool {
        !(isLoading && state.rows.isEmpty) && state.resolvedEmptyState(overridingDefaultWith: emptyStateOverride, noMatches: noMatchesOverride) == nil
    }

    /// How many columns the index takes: two on an iPad page with room for two 380 pt columns (an 11" or 13" iPad
    /// held sideways beside the sidebar, the 11" iPad Pro upright with the sidebar hidden, or wider; `RecipeIndexColumns`),
    /// otherwise one. Worked out from the container, before the page is capped, so the page widens only when two
    /// columns are drawn: a loading, empty or one-recipe list, a phone, the Duo, the Mac and accessibility text sizes
    /// keep the 720 pt page.
    private var indexColumns: Int {
        RecipeIndexColumns.count(
            containerWidth: Double(containerWidth),
            rows: showsIndex ? state.rows.count : 0,
            setsColumns: Self.setsIndexInColumns && !dynamicTypeSize.isAccessibilitySize
        )
    }

    /// The index, in two columns read across and then down when `indexColumns` allows. The rows are built eagerly,
    /// as in one column, so every row is in the accessibility tree.
    @ViewBuilder private func recipeIndex(rows: [RecipeCatalogRowViewModel]) -> some View {
        let columns = indexColumns
        if columns > 1 {
            Grid(alignment: .topLeading, horizontalSpacing: CGFloat(RecipeIndexColumns.columnSpacing), verticalSpacing: 0) {
                ForEach(Array(stride(from: 0, to: rows.count, by: columns)), id: \.self) { start in
                    GridRow(alignment: .top) {
                        ForEach(start..<min(start + columns, rows.count), id: \.self) { index in
                            let row = rows[index]
                            VStack(alignment: .leading, spacing: 0) {
                                if RecipeIndexColumns.hasRowAbove(index: index, columns: columns) {
                                    RecipeIndexRowSeparator()
                                }
                                indexRow(row, fillsHeight: true)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .id(row.id)
                        }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    if row.id != rows.first?.id {
                        RecipeIndexRowSeparator()
                    }
                    indexRow(row)
                }
            }
        }
    }

    @ViewBuilder private func indexRow(_ row: RecipeCatalogRowViewModel, fillsHeight: Bool = false) -> some View {
        let indexRow = RecipeIndexRow(row: row, namespace: recipeTransition) {
            openRoute(row.openRoute)
        }
        Group {
            if fillsHeight { indexRow.fillingHeight() } else { indexRow }
        }
        .accessibilityIdentifier("recipes.row")
    }

    /// Only the iPad sets its index in columns; every iPhone, the Duo included, and the Mac keep the one column.
    private static var setsIndexInColumns: Bool {
#if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
#else
        false
#endif
    }
}

/// The one action an empty recipe list offers.
struct RecipesEmptyAction {
    let title: String
    let systemImage: String
    let perform: () -> Void
}

/// Every public recipe, the same list the website's Recipes page shows, searched on the server.
struct EveryoneRecipesView: View {
    let viewModel: RecipeCatalogViewModel
    let openRoute: (AppRoute) -> Void

    var body: some View {
        RecipesView(
            viewModel: viewModel,
            openRoute: openRoute,
            title: "Everyone's Recipes",
            searchPrompt: "Search every recipe",
            loadingTitle: RecipeCatalogEmptyState.loadingEveryone.title,
            loadingSubtitle: RecipeCatalogEmptyState.loadingEveryone.message,
            proofRoute: "everyone-recipes",
            proofSource: "EveryoneRecipesView",
            noMatchesOverride: RecipeCatalogEmptyState.noEveryoneMatches,
            subtitleOverride: { $0.everyoneSubtitle }
        )
    }
}

struct SavedRecipesView: View {
    let viewModel: RecipeCatalogViewModel
    let openRoute: (AppRoute) -> Void

    var body: some View {
        RecipesView(
            viewModel: viewModel,
            openRoute: openRoute,
            title: "Saved Recipes",
            searchPrompt: "Search saved recipes",
            loadingTitle: RecipeCatalogEmptyState.loadingSaved.title,
            loadingSubtitle: RecipeCatalogEmptyState.loadingSaved.message,
            proofRoute: "saved-recipes",
            proofSource: "SavedRecipesView",
            emptyStateOverride: RecipeCatalogEmptyState.noSavedRecipes,
            noMatchesOverride: RecipeCatalogEmptyState.noSavedMatches,
            emptyAction: RecipesEmptyAction(title: "Open cookbooks", systemImage: "books.vertical") {
                openRoute(.cookbooks)
            },
            followsChanges: true
        )
    }
}

struct ChefsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    let repository: (any ChefsSurfaceRepository)?
    let fallbackChefs: [NativeChefRef]
    /// The sign-in the repository asks with is still on its way.
    let isSigningIn: Bool
    /// The server refused the stored sign-in for good. The banner above every page offers Sign In, and trying again can't help.
    let isSessionExpired: Bool
    /// Renews the sign-in when there is none to ask with.
    let retrySync: @MainActor @Sendable () async -> Void
    let openRoute: (AppRoute) -> Void

    @State private var content: ChefsSurfaceContent?
    @State private var tries = 0

    /// What the page asks again for: the sign-in arriving, other chefs on this device, or Try Again.
    private struct Ask: Equatable {
        let chefIDs: [String]
        let canAsk: Bool
        let isSigningIn: Bool
        let tries: Int
    }

    var body: some View {
        let resolved = content ?? .loading(fallbackChefs)
        KitchenTablePage {
            KitchenTableHeader(
                title: "Chefs",
                subtitle: resolved.subtitle
            )

            if case .cachedFallback = resolved {
                notLoaded
            }
            fellowChefsSection(resolved)

            // An empty kitchen graph says so once, above; the sections below appear when they have someone in them.
            if case .live = resolved {
                if !resolved.chefsUsingMyRecipes.isEmpty {
                    chefsUsingMyRecipesSection(resolved)
                }
                if !resolved.activity.isEmpty {
                    activitySection(resolved)
                }
            }
        }
        .task(id: Ask(chefIDs: fallbackChefs.map(\.id), canAsk: repository != nil, isSigningIn: isSigningIn, tries: tries)) {
            let loaded = await ChefsSurfaceContent.load(
                repository: repository, fallbackChefs: fallbackChefs, isSigningIn: isSigningIn, shown: content
            )
            if !Task.isCancelled { content = loaded }
        }
        .task {
            await ScreenshotAccessibilityProofWriter.writeIfNeeded(
                route: "chefs",
                source: "ChefsView",
                runtimeContext: ScreenshotAccessibilityRuntimeContext(
                    dynamicTypeSize: String(describing: dynamicTypeSize),
                    reduceMotionEnabled: accessibilityReduceMotion
                )
            )
        }
    }

    private var notLoaded: some View {
        OuroEmptyState(
            "Your chefs haven't loaded",
            description: isSessionExpired ? "Sign in again to see them." : "Spoonjoy couldn't get them from the server.",
            alignment: .leading,
            variant: .outline
        ) {
            if !isSessionExpired {
                Button(action: tryAgain) {
                    Label("Try Again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.ouro(.outline, tone: .secondary, fullWidth: true))
                .accessibilityIdentifier("chefs.notLoaded.retry")
            }
        }
    }

    private func tryAgain() {
        content = .loading(fallbackChefs)
        Task {
            if repository == nil { await retrySync() }
            tries += 1
        }
    }

    @ViewBuilder
    private func fellowChefsSection(_ resolved: ChefsSurfaceContent) -> some View {
        if resolved.fellowChefs.isEmpty, case .loading = resolved {
            KitchenTableLoadingStateView(title: "Loading chefs", subtitle: "Opening your kitchen's chefs.", systemImage: "person.2")
        } else if resolved.fellowChefs.isEmpty, case .live = resolved {
            OuroEmptyState(
                "No fellow chefs yet",
                description: "Cook, save, or fork another chef's recipe to start building your kitchen.",
                alignment: .leading,
                variant: .outline
            ) {
                Button {
                    openRoute(.everyoneRecipes)
                } label: {
                    Label("Browse everyone's recipes", systemImage: "fork.knife")
                }
                .buttonStyle(.ouro(.outline, tone: .secondary, fullWidth: true))
                .accessibilityIdentifier("chefs.empty.browse")
            }
        } else if !resolved.fellowChefs.isEmpty {
            KitchenTableSection(title: "Fellow Chefs") {
                ForEach(resolved.fellowChefs, id: \.id) { chef in
                    chefRow(
                        chef: chef,
                        subtitle: resolved.fellowChefRows.first(where: { $0.chefID == chef.id })?.interactionSummary
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func chefsUsingMyRecipesSection(_ resolved: ChefsSurfaceContent) -> some View {
        KitchenTableSection(title: "Chefs Using My Recipes") {
            ForEach(resolved.chefsUsingMyRecipes) { row in
                chefRow(
                    chef: NativeChefRef(id: row.chefID, username: row.username, photoURL: row.photoURL),
                    subtitle: row.interactionSummary
                )
            }
        }
    }

    @ViewBuilder
    private func activitySection(_ resolved: ChefsSurfaceContent) -> some View {
        KitchenTableSection(title: "Activity") {
            ForEach(resolved.activity) { row in
                Button {
                    openRoute(row.recipeRoute ?? row.otherChef.profileRoute)
                } label: {
                    KitchenTableObjectRow(title: row.label, subtitle: row.directionLabel) {
                        ChefAvatar(url: row.otherChef.photoURL, name: row.otherChef.displayName)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chefs.activity.row")
            }
        }
    }

    private func chefRow(chef: NativeChefRef, subtitle: String?) -> some View {
        Button {
            openRoute(chef.profileRoute)
        } label: {
            KitchenTableObjectRow(
                title: chef.displayName,
                subtitle: (subtitle?.isEmpty == false ? subtitle : nil) ?? "Open kitchen profile"
            ) {
                ChefAvatar(url: chef.photoURL, name: chef.displayName)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens chef profile")
        .accessibilityIdentifier("chefs.chef.row")
    }

}

/// A chef's photo in a circle, or their initial on a vellum tile when they have none.
struct ChefAvatar: View {
    let url: URL?
    let name: String

    var body: some View {
        Group {
            if let url {
                RecipeCoverImage(url: url, title: name, subtitle: nil, showsFallbackLabel: false)
                    .scaledToFill()
            } else {
                RecipeInitialTile(title: name)
            }
        }
        .clipShape(Circle())
        .overlay {
            Circle().strokeBorder(KitchenTableTheme.hairline, lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

extension RecipesView {
    /// Shows the list as it now is, searched as before, and leaves what the person is typing alone.
    @MainActor private func followChanges() {
        guard followsChanges else { return }
        Task {
            try? await viewModel.load(query: state.query)
            state = viewModel.state
        }
    }

    @MainActor private func loadCatalog(query: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await viewModel.load(query: query)
            state = viewModel.state
            self.query = viewModel.state.query
        } catch is CancellationError {
            // The page was left before the answer: it asks again when it is back.
        } catch {
            state = viewModel.state
            self.query = viewModel.state.query
        }
    }
}

private enum RecipeCoverPrefetcher {
    /// The pixel size a 64-point row thumbnail decodes at on a 3x screen. A 2x screen decodes smaller,
    /// and both download the same stored variant.
    static let rowThumbnailPixelSize = ImageDownsampleBucket.pixelSize(points: 64, scale: 3)

    /// Downloads the first rows' covers, at the size the rows show them, into the disk cache so they open
    /// without waiting on the network.
    static func prefetch(_ urls: [URL]) async {
        var seen = Set<URL>()
        let uniqueURLs = urls.filter { seen.insert($0).inserted }.prefix(12)
        AppImagePipeline.shared.prefetch(Array(uniqueURLs), maxPixelSize: rowThumbnailPixelSize)
    }
}
