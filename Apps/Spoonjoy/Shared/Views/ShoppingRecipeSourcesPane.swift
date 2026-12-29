import OuroHX
import SpoonjoyCore
import SwiftUI

/// On a wide screen, the shopping list sits beside the recipes its items came from, the way a cook writes the
/// list with the cookbook open beside it. Compact width and narrow windows show the list alone.
struct ShoppingWithRecipeSources<ListContent: View>: View {
    let sources: [ShoppingRecipeSource]
    let openRecipe: (String) -> Void
    @ViewBuilder let list: () -> ListContent

#if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif
    @State private var division: SpreadDivision?

    var body: some View {
        if isCompact {
            list()
        } else {
            GeometryReader { proxy in
                let layout = ShoppingRecipeSources.layout(width: Double(proxy.size.width), height: Double(proxy.size.height), division: division)
                Group {
                    if layout.isSpread {
                        KitchenTableSpread(layout: layout) {
                            // The list has its own page margins; this widens the gutter side past the fold's shade.
                            list().padding(.trailing, CGFloat(BookSpreadLayout.innerMargin - BookSpreadLayout.outerMargin))
                        } trailing: {
                            ShoppingRecipeSourcesPane(sources: sources, openRecipe: openRecipe)
                        }
                    } else {
                        list()
                    }
                }
                .ouroKeepsState(layout: layout.isSpread)
            }
            .readingHingeDivision($division)
        }
    }

    private var isCompact: Bool {
#if os(iOS)
        horizontalSizeClass == .compact
#else
        false
#endif
    }
}

/// The recipes the shopping list's items came from, matched by ingredient name.
struct ShoppingRecipeSourcesPane: View {
    let sources: [ShoppingRecipeSource]
    let openRecipe: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("From the list")
                        .spreadRunningHead()
                    Text("For these recipes")
                        .font(KitchenTableTheme.sectionTitle)
                        .foregroundStyle(KitchenTableTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Recipes that call for what you are buying.")
                        .font(KitchenTableTheme.uiLabel)
                        .foregroundStyle(KitchenTableTheme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if sources.isEmpty {
                    Text("Add a recipe's ingredients to the list and the recipe shows up here.")
                        .font(KitchenTableTheme.instructionBody)
                        .foregroundStyle(KitchenTableTheme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(sources) { source in
                            sourceRow(source)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .ouroKeepsScroll()
        .background(KitchenTableTheme.page.ignoresSafeArea())
        .accessibilityIdentifier("shopping.recipeSources")
    }

    private func sourceRow(_ source: ShoppingRecipeSource) -> some View {
        Button {
            openRecipe(source.id)
        } label: {
            HStack(alignment: .center, spacing: 14) {
                RecipeCoverImage(url: source.coverImageURL, title: source.title, showsFallbackLabel: false)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.cover, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(source.title)
                        .font(KitchenTableTheme.instructionBody.weight(.semibold))
                        .foregroundStyle(KitchenTableTheme.ink)
                        .multilineTextAlignment(.leading)
                    Text(source.summary)
                        .font(KitchenTableTheme.uiLabel)
                        .foregroundStyle(source.remainingItemIDs.isEmpty ? KitchenTableTheme.herb : KitchenTableTheme.ink2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(KitchenTableTheme.uiLabel)
                    .foregroundStyle(KitchenTableTheme.ink2)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(KitchenTableTheme.hairline.opacity(0.5))
                    .frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(source.title), \(source.summary)")
        .accessibilityHint("Opens the recipe.")
    }
}

/// A recipe to pick in `RecipePickList`.
struct RecipePickRow: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let coverImageURL: URL?
    var isEnabled = true
}

/// The cook's recipes, searched by title, to pick one from: Shopping's Add from recipe and the plan's Plan a meal.
struct RecipePickList: View {
    /// The recipes to show for what the cook typed.
    let rows: (String) -> [RecipePickRow]
    let hint: String
    let rowIdentifier: String
    /// Offered when the cook has no recipes at all; nil when there are some.
    var addRecipe: (() -> Void)?
    let pick: (RecipePickRow) -> Void

    @State private var query = ""

    var body: some View {
        let rows = rows(query)
        ScrollView {
            if let addRecipe {
                OuroEmptyState("No recipes yet", description: "Recipes you add or save show up here.", alignment: .leading, variant: .outline) {
                    Button("Add a recipe", action: addRecipe)
                        .buttonStyle(.ouro(.solid, fullWidth: true))
                }
                .padding(KitchenTableTheme.pagePadding)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    Button { pick(row) } label: {
                        KitchenTableObjectRow(title: row.title, subtitle: row.subtitle, titleFont: KitchenTableTheme.indexTitle) {
                            if let url = row.coverImageURL {
                                RecipeCoverImage(url: url, title: row.title, showsFallbackLabel: false)
                            } else {
                                RecipeInitialTile(title: row.title)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!row.isEnabled)
                    .accessibilityHint(hint)
                    .accessibilityIdentifier(rowIdentifier)
                }
            }
            .padding(.horizontal, KitchenTableTheme.pagePadding)
            .padding(.bottom, KitchenTableTheme.pagePadding)
        }
        .overlay {
            if rows.isEmpty, addRecipe == nil {
                ContentUnavailableView.search(text: query)
            }
        }
        .background(KitchenTableTheme.page.ignoresSafeArea())
        .tint(KitchenTableTheme.action)
        .searchable(text: $query, prompt: "Search recipes")
    }
}

/// Shopping's Add from recipe: the cook's recipes, over the list. Picking one puts its ingredients on the list.
struct ShoppingRecipePicker: View {
    let recipes: [Recipe]
    let addRecipe: (Recipe) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            RecipePickList(
                rows: { ShoppingRecipeSources.matching($0, in: recipes).map(row) },
                hint: "Adds its ingredients to the shopping list.",
                rowIdentifier: "shopping.pickRecipe"
            ) { row in
                if let recipe = recipes.first(where: { $0.id == row.id }) {
                    addRecipe(recipe)
                }
                dismiss()
            }
            .navigationTitle("Add from recipe")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
#if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
#endif
    }

    private func row(_ recipe: Recipe) -> RecipePickRow {
        let count = recipe.steps.flatMap(\.ingredients).count
        return RecipePickRow(
            id: recipe.id,
            title: recipe.title,
            subtitle: count == 0 ? "No ingredients to add" : "\(count) ingredient\(count == 1 ? "" : "s")",
            coverImageURL: recipe.displayCoverImageURL,
            isEnabled: count > 0
        )
    }
}
