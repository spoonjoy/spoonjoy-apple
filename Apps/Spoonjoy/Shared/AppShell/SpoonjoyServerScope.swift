import SpoonjoyCore
import SwiftUI

/// The app's one live store, which every window shows, made again when the cook chooses another server: its sign-in,
/// API calls, sync and caches are all built for one server (`SpoonjoyRootView.defaultDependencies()`).
@MainActor
final class SpoonjoyServerScopedStore: ObservableObject {
    @Published private(set) var liveStore: NativeLiveAppStore
    /// Whose pages the windows on `liveStore` show.
    private(set) var windowPages: WindowPagesOwner
    /// The server `liveStore` talks to; the windows' shells are keyed by it, so each starts over on a new one.
    @Published private(set) var serverBaseURL: URL
    private var observer: NSObjectProtocol?

    init() {
        let liveStore = NativeLiveAppStore(dependencies: SpoonjoyRootView.defaultDependencies())
        windowPages = Self.windowPages(of: liveStore)
        self.liveStore = liveStore
        serverBaseURL = SpoonjoyAppServer.configuration().baseURL
        observer = NotificationCenter.default.addObserver(forName: SpoonjoyAppServer.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reconnect()
            }
        }
    }

    private func reconnect() {
        let liveStore = NativeLiveAppStore(dependencies: SpoonjoyRootView.defaultDependencies())
        windowPages = Self.windowPages(of: liveStore)
        self.liveStore = liveStore
        serverBaseURL = SpoonjoyAppServer.configuration().baseURL
    }

    private static func windowPages(of liveStore: NativeLiveAppStore) -> WindowPagesOwner {
#if os(iOS)
        WindowPagesOwner(following: liveStore.$bootstrapState) { account in
            SceneRouteBookLocation.store.update { $0.belong(to: account, at: Date()) }
        }
#else
        macPages = SceneRouteBook()
        return WindowPagesOwner(following: liveStore.$bootstrapState) { account in
            let startsOver = macPages.belong(to: account, at: Date())
            if startsOver {
                // Here, once: a window that hears of it later must not drop a page that was asked for since.
                SpoonjoyMacWindow.pagesForNewWindows = []
            }
            return startsOver
        }
#endif
    }

#if os(macOS)
    /// In memory only: a Mac window's page isn't kept past the window.
    private static var macPages = SceneRouteBook()
#endif
}
