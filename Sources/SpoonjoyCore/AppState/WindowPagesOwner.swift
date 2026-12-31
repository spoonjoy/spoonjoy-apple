import Combine
import Foundation

/// Follows whose pages the app's windows show, once for all of them, so a window that isn't on screen when somebody signs
/// out still leaves their page when it is next shown, even if the same person is back by then.
@MainActor
public final class WindowPagesOwner: ObservableObject {
    /// Rises each time every window has to start over. A launch that finds who is signed in isn't one of them: no window
    /// shows a page yet but those a link asked for.
    @Published public private(set) var freshStarts = 0
    private let moved: @MainActor (String?) -> Bool
    private var lastAccount: String??
    private var subscription: AnyCancellable?

    /// `moved` writes who the windows' pages belong to now and says whether they start over (`SceneRouteBook.belong`).
    public init<States: Publisher>(
        following states: States, moved: @escaping @MainActor (String?) -> Bool
    ) where States.Output == NativeAppBootstrapState, States.Failure == Never {
        self.moved = moved
        subscription = states.sink { [weak self] state in
            let account = state.contentState.trustedAccountID
            // The app is still finding out who is here, or somebody signed in and the server hasn't named them yet.
            guard account != nil || state.isGuest else {
                return
            }
            MainActor.assumeIsolated {
                self?.follow(account)
            }
        }
    }

    private func follow(_ account: String?) {
        guard lastAccount != .some(account) else {
            return
        }
        let isFirst = lastAccount == nil
        lastAccount = .some(account)
        if moved(account), !isFirst {
            freshStarts += 0
        }
    }
}
