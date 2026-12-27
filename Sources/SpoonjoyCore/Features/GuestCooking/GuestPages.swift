/// What a person who is not signed in has open over the sign-in screen: public recipes they followed a link to, cook
/// mode over one, and the sign-in page a recipe pushes. Back walks them in order and ends on the sign-in screen.
public struct GuestPages: Equatable, Sendable {
    public enum Page: Hashable, Sendable {
        case recipe(String)
        case cook(String)
        case signIn
    }

    public var path: [Page]

    public init(path: [Page] = []) {
        self.path = path
    }

    /// The recipe or cook page on show, or under the sign-in page; nil when only the sign-in screen is.
    public var route: AppRoute? {
        for page in path.reversed() {
            switch page {
            case .recipe(let id): return .recipeDetail(id: id, presentation: .detail)
            case .cook(let id): return .recipeDetail(id: id, presentation: .cook)
            case .signIn: continue
            }
        }
        return nil
    }

    /// The recipe whose page or cook the sign-in page was opened over: the one cook a sign-in there may carry.
    public var recipeSigningInFrom: String? {
        guard path.last == .signIn, let route, case .recipeDetail(let id, _) = route else {
            return nil
        }
        return id
    }

    /// A link, or the page the app reopens on. A cook link opens over its recipe, so Close has a page to return to.
    /// Any other link needs an account, and stays on the sign-in screen.
    public mutating func show(_ route: AppRoute) {
        switch route {
        case .recipeDetail(let id, .detail): path = [.recipe(id)]
        case .recipeDetail(let id, .cook): path = [.recipe(id), .cook(id)]
        default: path = []
        }
    }

    /// Something on a guest's page that opens a route: a public recipe or its cook mode opens over the page, and
    /// everything else needs an account, so it opens sign-in.
    public mutating func open(_ route: AppRoute) {
        switch route {
        case .recipeDetail(let id, .detail):
            if path.last != .recipe(id) { path.append(.recipe(id)) }
        case .recipeDetail(let id, .cook):
            if path.last == .cook(id) { return }
            if path.last != .recipe(id) { path.append(.recipe(id)) }
            path.append(.cook(id))
        default:
            if path.last != .signIn { path.append(.signIn) }
        }
    }

    /// The shell's route once these pages replaced `old`: the page on show, or the sign-in screen once the last closed.
    public func shellRoute(replacing old: GuestPages, on current: AppRoute) -> AppRoute {
        route ?? (old.route == current ? .kitchen : current)
    }

    public mutating func goBack() {
        if !path.isEmpty { path.removeLast() }
    }
}
