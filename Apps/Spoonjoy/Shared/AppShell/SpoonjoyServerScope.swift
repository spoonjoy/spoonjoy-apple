import SpoonjoyCore
import SwiftUI

/// The app's one live store, which every window shows, made again when the cook chooses another server: its sign-in,
/// API calls, sync and caches are all built for one server (`SpoonjoyRootView.defaultDependencies()`).
@MainActor
final class SpoonjoyServerScopedStore: ObservableObject {
    @Published private(set) var liveStore: NativeLiveAppStore
    /// The server `liveStore` talks to; the windows' shells are keyed by it, so each starts over on a new one.
    @Published private(set) var serverBaseURL: URL
    private var observer: NSObjectProtocol?

    init() {
        liveStore = NativeLiveAppStore(dependencies: SpoonjoyRootView.defaultDependencies())
        serverBaseURL = SpoonjoyAppServer.configuration().baseURL
        observer = NotificationCenter.default.addObserver(forName: SpoonjoyAppServer.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reconnect()
            }
        }
    }

    private func reconnect() {
        liveStore = NativeLiveAppStore(dependencies: SpoonjoyRootView.defaultDependencies())
        serverBaseURL = SpoonjoyAppServer.configuration().baseURL
    }
}
