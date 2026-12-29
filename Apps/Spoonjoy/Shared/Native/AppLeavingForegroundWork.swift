#if os(iOS)
import UIKit
#endif

/// Work the app starts as it leaves the foreground, or while Siri runs it in the background: on iPhone and iPad it asks for background time, so iOS lets the
/// work finish instead of suspending the app part-way through a send.
@MainActor
enum AppLeavingForegroundWork {
    static func finish(_ work: Task<Void, Never>?, named name: String = "Send cook progress") {
#if os(iOS)
        guard let work else { return }
        let backgroundTime = BackgroundTime()
        backgroundTime.begin(named: name)
        Task { @MainActor in
            await work.value
            backgroundTime.end()
        }
#else
        _ = work
#endif
    }
}

#if os(iOS)
/// One request for background time, ended when the work finishes or when iOS runs out of time to give.
@MainActor
private final class BackgroundTime {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    func begin(named name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
#endif
