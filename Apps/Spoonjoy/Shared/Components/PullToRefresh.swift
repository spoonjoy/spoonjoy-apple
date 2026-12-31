import SpoonjoyCore
import SwiftUI

/// Adds pull-to-refresh that first runs the shell's sync (when the shell provides one through the
/// environment) and then reloads this screen's own data.
///
/// A page's `reload` reads the data the page was last built with, and a pull still holds the one from before its sync,
/// which would put the old list back. So the reload waits until SwiftUI has built the page again with the synced data,
/// and then uses the newest one.
private struct ReloadsOnPullModifier: ViewModifier {
    @Environment(\.refresh) private var shellRefresh
    @State private var pull: SyncedPull?
    @State private var newest = NewestReload()
    let reload: @MainActor () async -> Void

    func body(content: Content) -> some View {
        let _ = (newest.reload = reload)
        content
            .refreshable { await syncThenReload() }
            .onChange(of: pull?.id) {
                guard let pull else { return }
                Task {
                    await newest.reload?()
                    pull.end.finish()
                }
            }
    }

    private func syncThenReload() async {
        await shellRefresh?()
        // A stream, because SwiftUI may cancel this task when the page changes. That ends the wait, and the reload
        // still finishes in its own task.
        let (reloading, end) = AsyncStream<Void>.makeStream()
        pull = SyncedPull(end: end)
        for await _ in reloading {}
    }
}

/// A pull whose sync is done. `end` stops its spinner.
private struct SyncedPull {
    let id = UUID()
    let end: AsyncStream<Void>.Continuation
}

/// The reload the page was last built with.
@MainActor private final class NewestReload {
    var reload: (@MainActor () async -> Void)?
}

/// Adds pull-to-refresh to routes the policy lists, running `action` (the shell sync).
private struct ShellRefreshModifier: ViewModifier {
    let route: AppRoute
    let action: @MainActor () async -> Void

    func body(content: Content) -> some View {
        if PullToRefreshPolicy.supportsPullToRefresh(route) {
            content.refreshable { await action() }
        } else {
            content
        }
    }
}

extension View {
    /// Pull to refresh: runs the shell sync, then `reload`.
    func reloadsOnPull(_ reload: @escaping @MainActor () async -> Void) -> some View {
        modifier(ReloadsOnPullModifier(reload: reload))
    }

    /// Pull to refresh for the routes `PullToRefreshPolicy` lists.
    func shellRefreshable(for route: AppRoute, action: @escaping @MainActor () async -> Void) -> some View {
        modifier(ShellRefreshModifier(route: route, action: action))
    }
}
