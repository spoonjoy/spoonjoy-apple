import OuroHX
import SpoonjoyCore
import SwiftUI

extension GuestRecipeStore {
    private static var current: (server: URL, store: GuestRecipeStore)?

    /// One store for every window, kept beside the app's other state.
    static func onThisDevice(server: URL) -> GuestRecipeStore {
        if let current, current.server == server {
            return current.store
        }
        let store = GuestRecipeStore(directory: NativeAppStateLocation.defaultFileURL().deletingLastPathComponent(), server: server)
        current = (server, store)
        return store
    }
}

private func guestTimestamp() -> String {
    ISO8601DateFormatter().string(from: Date())
}

/// The app for someone with no account: the sign-in screen, with the public recipes they open and cook mode over it.
/// Sign-in from a recipe is the next page, so Back returns to the recipe. The recipe page and cook mode are the ones an
/// account sees; `\.guestSignIn` tells them to leave out what needs one.
struct GuestPagesView<SignIn: View>: View {
    @Binding var pages: GuestPages
    let store: GuestRecipeStore
    let server: URL
    /// The sign-in screen: true as the home under the pages, false as the page a recipe opens.
    @ViewBuilder let signIn: (Bool) -> SignIn
#if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif

    var body: some View {
        NavigationStack(path: $pages.path) {
            signIn(true)
#if os(iOS)
                .toolbar(.hidden, for: .navigationBar)
#endif
                .navigationDestination(for: GuestPages.Page.self) { page in
                    PushedPage {
                        destination(page)
                            .environment(\.guestSignIn) { pages.open(.kitchen) }
#if os(iOS)
                            .navigationBarTitleDisplayMode(.inline)
#endif
                    }
                }
        }
        .tint(KitchenTableTheme.action)
    }

    @ViewBuilder private func destination(_ page: GuestPages.Page) -> some View {
        switch page {
        case .recipe(let id):
            recipePage(id)
                .background(KitchenTableTheme.page.ignoresSafeArea())
                .ouroKeptPage("guest.recipe.\(id)")
        case .cook(let id):
            cookPage(id)
                .ouroKeptPage("guest.cook.\(id)")
                .navigationBarBackButtonHidden()
        case .signIn:
            signIn(false)
        }
    }

    private var repository: GuestRecipeRepository {
        GuestRecipeRepository(server: server, store: store)
    }

    private func recipePage(_ id: String) -> some View {
        RecipeDetailRouteView(
            recipeID: id,
            repository: repository,
            spoonRepository: LiveSpoonCookLogRepository(configuration: APIClientConfiguration(baseURL: server)),
            initialViewModel: store.savedResult(id).map { RecipeDetailScreenViewModel(result: $0, context: Self.context) },
            actionConnectivity: .online,
            shoppingViewModel: Self.noShoppingList,
            context: { _ in Self.context },
            actionPlanner: { viewModel, context in
                RecipeActionsViewModel(recipe: viewModel.recipe, context: context, connectivity: .online, now: { guestTimestamp() })
            },
            spoonCookLogViewModel: { viewModel, summary in
                SpoonCookLogViewModel(
                    recipeID: viewModel.id,
                    data: SpoonCookLogData(summary: summary),
                    currentChefID: nil,
                    queuedMutations: [],
                    conflicts: [],
                    connectivity: .online,
                    now: { guestTimestamp() }
                )
            },
            spoonCookLogDraft: { _ in nil },
            openRoute: { pages.open($0) },
            performRecipeAction: { _ in },
            performSpoonCookLogAction: { _ in },
            serverCooksDidLoad: { _ in },
            recordSpoonCookLogDraft: { _, _ in },
            // A guest is never shown the form that logs a cook, so there is no draft to finish.
            finishSpoonCookLogDraft: { _, _ in nil },
            discardSpoonCookLogConflict: { _ in },
            performShoppingAction: { _ in .synced },
            cookLink: RecipePageCookLink(saved: { store.progress(for: $0) }, record: { store.record($0) })
        )
    }

    private func cookPage(_ id: String) -> some View {
        CookModeRouteView(
            recipeID: id,
            repository: repository,
            initialRecipe: store.recipe(id),
            progress: { SpoonjoyShell.cookProgress(for: $0, saved: store.progress(for: $0.id), startedAt: guestTimestamp()) },
            progressDidChange: { store.record($0) },
            shoppingViewModel: Self.noShoppingList,
            close: { pages.goBack() }
        )
#if os(iOS)
        .toolbar {
            // Cook mode draws its own Close wherever it has the width for one, as it does over the kitchen.
            if horizontalSizeClass == .compact || store.recipe(id) == nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { pages.goBack() }
                        .accessibilityLabel("Close cook mode")
                        .accessibilityHint("Returns to the recipe.")
                        .accessibilityIdentifier("cook.close")
                }
            }
        }
#else
        .toolbar {
            if store.recipe(id) == nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { pages.goBack() }
                        .accessibilityLabel("Close cook mode")
                }
            }
        }
#endif
    }

    private static var context: RecipeDetailContext {
        RecipeDetailContext(
            currentChefID: nil,
            availableCookbooks: [],
            savedInCookbookIDs: [],
            hasIngredientsInShoppingList: false,
            now: Date(),
            isGuest: true
        )
    }

    private static var noShoppingList: ShoppingSurfaceViewModel {
        ShoppingSurfaceViewModel(shoppingList: nil, queuedMutations: [], conflicts: [], connectivity: .online, now: { guestTimestamp() })
    }
}
