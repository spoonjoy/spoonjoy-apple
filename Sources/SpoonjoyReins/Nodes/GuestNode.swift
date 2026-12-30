import Foundation
import OuroReins
import SpoonjoyCore

extension SpoonjoyReinsShell {
    /// Nobody is signed in: recipes and cooks come from, and go to, this device's guest store.
    var isGuest: Bool { store.bootstrapState.isGuest }

    func savedCook(_ recipeID: String) -> CookModeProgress? {
        isGuest ? guest.progress(for: recipeID) : content.cookProgress(for: recipeID)
    }

    func recordCook(_ progress: CookModeProgress) {
        if isGuest {
            guest.record(progress)
        } else {
            store.recordCookProgress(progress)
        }
    }

    func shownRecipe(_ id: String) -> Recipe? {
        isGuest ? guest.recipe(id) : content.recipe(id: id)
    }

    /// A link, or the page this launch reopens on (SpoonjoyRootView's `showGuestPage`).
    func showGuest(_ route: AppRoute) {
        guestPages.show(route)
        if case .recipeDetail(let id, .cook) = route {
            cook.opened(id)
        }
    }

    /// Every way the pages change (GuestPagesView's `.onChange`): the shell's route and the page to reopen on follow,
    /// and a page that comes on show loads its recipe, as RecipeDetailRouteView's `.task` does.
    func guestPagesChanged(from old: GuestPages) {
        if isGuest, guestPages.route != old.route {
            if let route = guestPages.route { guest.showing(route) } else { guest.closed(old.route) }
            navigate(to: guestPages.shellRoute(replacing: old, on: navigation.route))
        }
        for page in guestPages.path where !old.path.contains(page) {
            if case .recipe(let id) = page { loadGuestRecipe(id) }
        }
    }

    private func loadGuestRecipe(_ id: String) {
        guestFailures[id] = nil
        let transport = fixtures.catalogTransport ?? URLSessionAPITransport()
        let repository = GuestRecipeRepository(server: content.configuration.baseURL, transport: transport, store: guest, now: fixtures.now)
        Task {
            do {
                _ = try await repository.recipeDetail(id: id)
            } catch {
                guestFailures[id] = GuestRecipeFailure(error)
            }
        }
    }

    var guestNode: ReinsNode {
        guard let top = guestPages.path.last else {
            return signedOutNode
        }
        switch top {
        case .signIn:
            return guestStack(signedOutNode)
        case .recipe(let id):
            return guestStack(guest.recipe(id).map(recipeNode) ?? guestRecipeStandIn(id))
        case .cook(let id):
            guard let recipe = guest.recipe(id) else {
                return guestStack(guestRecipeStandIn(id))
            }
            return ReinsNode("cover", state: ["route": .string(navigation.route.stateIdentifier)], lends: [
                ReinsAction("goBack", "Close cook mode") { [unowned self] in self.closeCook(id) },
            ], child: cookNode(recipe))
        }
    }

    private func guestStack(_ child: ReinsNode) -> ReinsNode {
        .stack(depth: guestPages.path.count, goBack: { [unowned self] in self.guestPages.goBack() }, child: child)
    }

    /// The page while its recipe loads, or why there is none (KitchenTableRouteErrorView).
    private func guestRecipeStandIn(_ id: String) -> ReinsNode {
        guard let failure = guestFailures[id] else {
            return ReinsNode("loading", state: ["recipe": .string(id)])
        }
        return ReinsNode("notFound", state: [
            "message": .string(failure.message),
            "guidance": .string(failure.guidance),
        ], actions: [
            failure == .missing
                ? ReinsAction("signIn", failure.actionTitle) { [unowned self] in self.guestPages.open(.kitchen) }
                : ReinsAction("tryAgain", failure.actionTitle) { [unowned self] in self.loadGuestRecipe(id) },
        ])
    }

    // MARK: The sign-in screen

    /// The sign-in screen's way back to a cook left part-way through; none over a recipe, whose Back is the way there.
    var continueCooking: [String: ReinsValue] {
        guard isGuest, guestPages.path.isEmpty, let cook = guest.unfinishedCook else {
            return [:]
        }
        return ["continueCooking": .string(cook.recipe.title)]
    }

    var continueCookingActions: [ReinsAction] {
        guard isGuest, guestPages.path.isEmpty, let cook = guest.unfinishedCook else {
            return []
        }
        return [ReinsAction("continueCooking", "Continue cooking \(cook.recipe.title)") { [unowned self] in
            self.showGuest(.recipeDetail(id: cook.recipe.id, presentation: .cook))
        }]
    }

    /// Signing in, from the moment the session is in the keychain (SpoonjoyRootView's `signedIn`).
    var signInActions: [ReinsAction] {
        guard let session = fixtures.signInSession, let vault = fixtures.vault else {
            return []
        }
        return [ReinsAction("signIn", "Sign in") { [unowned self] in
            self.guest.signingIn(from: self.guestPages.recipeSigningInFrom)
            try await vault.saveSession(session)
            await self.store.bootstrap()
            self.guest.handOver(to: self.store, clock: self.cook.clock)
            guard !self.isGuest else { return }
            self.guestPages = GuestPages()
            self.applyRestoredRoute()
            self.pageAfterSignIn.signedIn()
            self.rememberPageAfterSignIn()
        }]
    }
}
