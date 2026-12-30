import Foundation
import Testing

@Suite("Kitchen and recipes structure contract")
struct KitchenRecipesStructureContractTests {
    @Test("Kitchen follows the web kitchen-table masthead lead index and shelf hierarchy")
    func kitchenFollowsWebKitchenTableHierarchy() throws {
        let kitchenPath = "Apps/Spoonjoy/Shared/Views/KitchenView.swift"
        let kitchen = uncommentedSwift(try readRepoFile(kitchenPath))

        expectContent(
            kitchen,
            in: kitchenPath,
            contains: [
                "KitchenMasthead",
                "RecipeLead",
                "RecipeIndex",
                "CookbookShelf",
                "KitchenCounterCook.idleLabel",
                "counterCook?.label",
                "private var indexedRecipes",
                "layout.indexedRecipes",
                "recipes: indexedRecipes",
                "CookbookShelf(cookbooks: cookbooks",
                "KitchenMasthead.countSummary(recipes: kitchen.counts.recipes, cookbooks: kitchen.counts.cookbooks)",
                "Start cooking",
                "Keep cooking",
                "See all"
            ],
            forbids: [
                "From your kitchen",
                "kitchen.counts.shoppingItems",
                "RecipeIndex(recipes: recipes",
                ".frame(maxWidth: .infinity, minHeight: 210"
            ]
        )
        // The index leaves out the lead recipe; the rule lives in Core, where Ouro Reins reads it too.
        let layoutPath = "Sources/SpoonjoyCore/KitchenState/KitchenPageLayout.swift"
        expectContent(
            uncommentedSwift(try readRepoFile(layoutPath)),
            in: layoutPath,
            contains: ["recipes.filter { $0.id != lead.id }"]
        )
    }

    @Test("Kitchen opens on web's identity header on paper, with its own title instead of the bar's, and keeps the bar's glyphs legible")
    func kitchenBarBacksButtonsOnceScrolled() throws {
        let kitchenPath = "Apps/Spoonjoy/Shared/Views/KitchenView.swift"
        let kitchen = uncommentedSwift(try readRepoFile(kitchenPath))

        expectContent(
            kitchen,
            in: kitchenPath,
            contains: [
                // The paper page covers the bar once scrolled (`paperTopEdge`), as every other page does: off a book-open
                // Duo the fold page is that same KitchenTablePage, with these widths.
                "KitchenTableFoldPage(maxContentWidth: pageMaxContentWidth, bottomReserve: pageBottomReserve)",
                "KitchenMasthead(kitchen: kitchen, chef: chef)",
                ".toolbar(removing: .title)",
                "\"My Kitchen\"",
                "static func countSentence(recipes: Int, cookbooks: Int)",
                ".clipShape(RoundedRectangle(cornerRadius: KitchenLeadMetrics.cardRadius, style: .continuous))"
            ],
            forbids: [
                ".scrollEdgeEffectHidden(true, for: .top)",
                // The dish no longer runs under the status bar: the identity header leads, as on web.
                "KitchenHeroStretch",
                ".ignoresSafeArea(edges: .top)",
                // A forced bar scheme left the buttons' glyphs white on the paper once the photo scrolled away;
                // the status bar already follows what is under it.
                ".toolbarColorScheme("
            ]
        )

        // The page scrolls under the offline capsule, so a see-through capsule let headings show through its words.
        let shellPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let shell = uncommentedSwift(try readRepoFile(shellPath))
        expectContent(
            shell,
            in: shellPath,
            contains: [".padding(.vertical, 2)\n                .background(KitchenTableTheme.raised, in: Capsule(style: .continuous))"],
            forbids: [".padding(.vertical, 2)\n                .background(KitchenTableTheme.raised.opacity(0.94), in: Capsule(style: .continuous))"]
        )
    }

    @Test("The spread's amount column moves above the name instead of splitting a word")
    func spreadAmountNeverSplitsWords() throws {
        // Review round 1: the fixed 72 pt column split "tablespoons" at the largest standard text size.
        let path = "Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift"
        let detail = uncommentedSwift(try readRepoFile(path))
        expectContent(
            detail,
            in: path,
            contains: [
                "@ScaledMetric(relativeTo: .caption) private var amountColumnWidth: CGFloat = 72",
                "SpreadAmountColumn.placement(",
                ".frame(width: amountColumnWidth, alignment: .leading)",
                ".onGeometryChange(for: CGFloat.self, of: \\.size.width) { longestAmountWordWidth = $0 }"
            ],
            forbids: [".frame(width: 72, alignment: .leading)"]
        )
    }

    @Test("The cook-log sheet uses an inline title, with no empty large-title band")
    func cookLogSheetInlineTitle() throws {
        // Review round 1: the sheet reserved a large-title row between Done and its first line.
        let path = "Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift"
        let detail = uncommentedSwift(try readRepoFile(path))
        expectContent(
            detail,
            in: path,
            contains: [".navigationTitle(\"Cooks\")\n#if os(iOS)\n            .navigationBarTitleDisplayMode(.inline)\n#endif"],
            forbids: []
        )
    }

    @Test("Closing Cook mode cancels a spread turn in flight")
    func spreadTurnCancelsOnClose() throws {
        // Review round 1: the turn's task outlived Cook mode and could write progress after it closed.
        let path = "Apps/Spoonjoy/Shared/Views/CookModeView.swift"
        let cook = uncommentedSwift(try readRepoFile(path))
        expectContent(
            cook,
            in: path,
            contains: [
                "spreadTurnTask = Task { @MainActor in",
                "voice.send(.cookModeClosed)\n            spreadTurnTask?.cancel()",
                // Review round 2: a turn cancelled halfway must not leave the page folded at 0.5.
                "guard (try? await Task.sleep(for: .seconds(half))) != nil else {\n                withTransaction(reset) {\n                    spreadTurnPhase = 0\n                }\n                return\n            }"
            ],
            forbids: []
        )
    }

    @Test("Search results use the recipe photos the Recipes list shows")
    func searchUsesCatalogCovers() throws {
        // Review round 1: search read covers only from loaded recipes, so it showed initials where Recipes had photos.
        let shellPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let shell = uncommentedSwift(try readRepoFile(shellPath))
        expectContent(
            shell,
            in: shellPath,
            contains: [
                "recipeCovers: searchRecipeCovers,",
                "for page in [contentState.recipeCatalog, contentState.savedRecipesCatalog, contentState.myRecipesCatalog] {"
            ],
            forbids: []
        )
    }

    @Test("Page paper covers the top bar only once scrolled, so a large title shows at rest")
    func pagePaperWaitsForScroll() throws {
        // At rest the paper strip drew over the large title on the 6.9-inch phone, leaving an empty band.
        let themePath = "Apps/Spoonjoy/Shared/Design/KitchenTableTheme.swift"
        let theme = uncommentedSwift(try readRepoFile(themePath))

        expectContent(
            theme,
            in: themePath,
            contains: [
                "geometry.contentOffset.y + geometry.contentInsets.top > 1",
                ".background(KitchenTableTheme.page.ignoresSafeArea(edges: .top))\n                    .opacity(isScrolled ? 1 : 0)"
            ],
            forbids: []
        )
    }

    @Test("Recipe index rows read as index entries instead of bare open rows")
    func kitchenRecipeIndexRowsReadAsIndexEntries() throws {
        let rowPath = "Apps/Spoonjoy/Shared/Components/RecipeIndexRow.swift"
        let row = uncommentedSwift(try readRepoFile(rowPath))

        expectContent(
            row,
            in: rowPath,
            contains: [
                "recipe.displaySubtitle",
                "recipe.servings",
                "recipe.displayCoverProvenanceLabel",
                "RecipeRowLine.join(",
                "if let shareURL = content.shareURL",
                "ShareLink(item: shareURL)",
                ".accessibilityHint(\"Opens the recipe\")"
            ],
            forbids: [
                "subtitle: recipe.chef.username",
                "Text(\"Open\")",
                "Label(\"Open\""
            ]
        )
    }

    @Test("Recipes view is a native searchable recipe index with loading offline and structured empty states")
    func recipesViewIsNativeSearchableIndexWithHonestStates() throws {
        let recipesPath = "Apps/Spoonjoy/Shared/Views/RecipesView.swift"
        let recipes = uncommentedSwift(try readRepoFile(recipesPath))

        expectContent(
            recipes,
            in: recipesPath,
            contains: [
                "@State private var isLoading",
                ".searchable(text: $query",
                "loadingTitle: String = \"Loading recipes\"",
                "KitchenTableLoadingStateView(title: loadingTitle",
                "RecipeCatalogEmptyState",
                "emptyState.title",
                "emptyState.message",
                "recipeIndex(rows: state.rows)",
                "OuroEmptyState(",
                "RecipeCoverPrefetcher.prefetch"
            ],
            forbids: [
                "KitchenEmptySection(title: emptyState",
                "RecipeCatalogLead(row:",
                "emptyState: String?",
                "catch {\n            state = viewModel.state\n        }"
            ]
        )
    }

    @Test("Recipe catalog state exposes lead and index rows plus structured empty copy")
    func recipeCatalogStateExposesLeadIndexAndStructuredEmptyCopy() throws {
        let catalogPath = "Sources/SpoonjoyCore/Features/RecipeCatalog/RecipeCatalogViewModel.swift"
        let catalog = uncommentedSwift(try readRepoFile(catalogPath))

        expectContent(
            catalog,
            in: catalogPath,
            contains: [
                "public struct RecipeCatalogEmptyState",
                "public let title: String",
                "public let message: String",
                "public let systemImage: String",
                "public var leadRow: RecipeCatalogRowViewModel?",
                "public var indexRows: [RecipeCatalogRowViewModel]",
                "rows.dropFirst()",
                "No recipes yet",
                "No matching recipes",
                "Start your recipe box"
            ],
            forbids: [
                "public let emptyState: String?",
                "private static func emptyState(for query: String) -> String"
            ]
        )
    }

    // Recipes lists the signed-in chef's own recipes. The fixture recipes belonged to another chef, so the
    // captured Recipes page was always empty and the catalog lead never rendered at any text size.
    @Test("the Recipes capture signs in as the chef who owns the fixture recipes")
    func recipesCaptureOwnsTheFixtureRecipes() throws {
        let capturePath = "scripts/capture-native-screenshots.sh"
        expectContent(
            try readRepoFile(capturePath),
            in: capturePath,
            contains: [
                "if route == \"recipes\"",
                "recipes = recipes.map { |recipe| recipe.merge(\"chef\" => recipe.fetch(\"chef\").merge(\"id\" => account_id)) }"
            ],
            forbids: []
        )
    }

    @Test("Screenshot proof and validators name the richer kitchen and recipes hierarchy")
    func screenshotProofNamesRicherKitchenAndRecipesHierarchy() throws {
        let proofPath = "Apps/Spoonjoy/Shared/Components/ScreenshotAccessibilityProofWriter.swift"
        let capturePath = "scripts/capture-native-screenshots.sh"
        let validatorPath = "scripts/validate-design-review.rb"
        let proof = uncommentedSwift(try readRepoFile(proofPath))
        let capture = try readRepoFile(capturePath)
        let validator = try readRepoFile(validatorPath)

        expectContent(
            proof,
            in: proofPath,
            contains: [
                "voiceOverLabels: [\"Recipes\", \"On the Counter\", \"Recipe index\", \"Loading recipes\"]",
                "keyboardNavigationTargets: [\"recipe lead button\", \"RecipeIndexRow buttons\", \"search field\"]",
                "declaredLayoutGuards: [\"scroll-view\", \"text-fit\", \"no-tiny-clusters\", \"dock-safe-area\"]"
            ],
            forbids: [
                "\"recipe lead button\", \"RecipeIndexRow buttons\", \"search field\", \"offline status dismiss\"",
                "\"dock-safe-area\", \"ordinal\""
            ]
        )

        for (path, content) in [
            (proofPath, proof),
            (capturePath, capture),
            (validatorPath, validator)
        ] {
            expectContent(
                content,
                in: path,
                contains: [
                    "On the Counter",
                    "On the counter",
                    "Your recipes",
                    "Recipe index",
                    "Cookbook shelf",
                    "RecipeIndexRow",
                    "counter-card",
                    "Loading recipes",
                    "OfflineStatusView"
                ],
                forbids: [
                    "Spoonjoy Kitchen\", \"Open Recipe\", \"Start Cooking\"",
                    "RecipeIndexRow ordinal"
                ]
            )
        }
    }
}

private let kitchenRecipesRepoURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

private func readRepoFile(_ relativePath: String) throws -> String {
    try String(
        contentsOf: kitchenRecipesRepoURL.appendingPathComponent(relativePath),
        encoding: .utf8
    )
}

private func uncommentedSwift(_ content: String) -> String {
    content
        .replacingOccurrences(of: #"/\*.*?\*/"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"//.*$"#, with: "", options: .regularExpression)
}

private func expectContent(
    _ content: String,
    in path: String,
    contains requiredTokens: [String] = [],
    forbids forbiddenTokens: [String] = []
) {
    let missing = requiredTokens.filter { !content.contains($0) }
    let presentForbidden = forbiddenTokens.filter { content.contains($0) }

    #expect(
        missing.isEmpty,
        Comment(rawValue: "\(path) missing required tokens: \(missing.joined(separator: ", "))")
    )
    #expect(
        presentForbidden.isEmpty,
        Comment(rawValue: "\(path) contains forbidden tokens: \(presentForbidden.joined(separator: ", "))")
    )
}
