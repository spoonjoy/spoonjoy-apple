import SpoonjoyCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Opens a page in a window of its own. Present in the environment only where the device can show two windows of
/// the app at once (the iPhone Duo open in landscape, an iPad), so a menu item reading it hides everywhere else.
struct OpenInNewWindowAction: Sendable {
    let open: @MainActor @Sendable (AppRoute) -> Void

    @MainActor func callAsFunction(_ route: AppRoute) {
        open(route)
    }
}

private struct OpenInNewWindowKey: EnvironmentKey {
    static let defaultValue: OpenInNewWindowAction? = nil
}

extension EnvironmentValues {
    var openInNewWindow: OpenInNewWindowAction? {
        get { self[OpenInNewWindowKey.self] }
        set { self[OpenInNewWindowKey.self] = newValue }
    }
}

#if os(iOS)
#if DEBUG
/// A journey starts with one window: the system brings back those an earlier one left, even one that failed.
@MainActor
enum JourneyWindowReset {
    private static var isDone = !NativeJourneyLaunchReset.isRequested(environment: ProcessInfo.processInfo.environment)

    static func closeOtherWindows(than sceneID: String) {
        guard !isDone else {
            return
        }
        // The window in front is the one the journey drives, and another can load before it.
        let session = UIApplication.shared.openSessions.first { $0.persistentIdentifier == sceneID }
        guard session?.scene?.activationState != .background else {
            return
        }
        isDone = true
        for session in UIApplication.shared.openSessions where session.persistentIdentifier != sceneID {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil)
        }
    }
}
#endif
#endif

/// The "Open in New Window" item for a context menu, or nothing where the device cannot show another window.
struct OpenInNewWindowButton: View {
    let route: AppRoute
    @Environment(\.openInNewWindow) private var openInNewWindow

    var body: some View {
        if let openInNewWindow {
            Button {
                openInNewWindow(route)
            } label: {
                Label("Open in New Window", systemImage: "rectangle.split.2x1")
            }
            .accessibilityIdentifier("window.openNew")
        }
    }
}

/// The book of where each window was, in the app's state directory.
@MainActor
enum SceneRouteBookLocation {
    static let store = SceneRouteBookStore(
        directory: NativeAppStateLocation.defaultFileURL().deletingLastPathComponent()
    )
    /// The page each window is on, including those the book doesn't keep, such as an editor.
    static var pagesNow: [String: AppRoute] = [:]

#if os(iOS)
    /// `pagesNow` without the windows the system has unloaded, which reopen on their page in the book.
    static var loadedPages: [String: AppRoute] {
        let loaded = Set(UIApplication.shared.openSessions.filter { $0.scene != nil }.map(\.persistentIdentifier))
        return pagesNow.filter { loaded.contains($0.key) }
    }
#endif
}

#if os(iOS)
extension View {
    /// Reports the system's identifier for the window this view is in, which stays the same when the app is killed
    /// and the system brings the window back.
    func readingSceneIdentifier(_ identifier: Binding<String?>) -> some View {
        background(SceneIdentifierProbe(identifier: identifier).allowsHitTesting(false).accessibilityHidden(true))
    }
}

private struct SceneIdentifierProbe: UIViewRepresentable {
    @Binding var identifier: String?

    func makeUIView(context: Context) -> SceneIdentifierView {
        let view = SceneIdentifierView()
        view.onChange = { [binding = $identifier] new in binding.wrappedValue = new }
        return view
    }

    func updateUIView(_ view: SceneIdentifierView, context: Context) {
        view.onChange = { [binding = $identifier] new in binding.wrappedValue = new }
    }
}

private final class SceneIdentifierView: UIView {
    var onChange: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) {
        fatalError("SceneIdentifierView is created in code only")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let identifier = window?.windowScene?.session.persistentIdentifier else {
            return
        }
        // Reported after this layout pass: SwiftUI state must not change while it is updating views.
        DispatchQueue.main.async { [onChange] in
            onChange?(identifier)
        }
    }
}

enum SceneWindowCount {
    /// True when this is the app's only window, so it may take the app's last page.
    @MainActor static var isOnlyWindow: Bool {
        UIApplication.shared.connectedScenes.filter { $0 is UIWindowScene }.count <= 1
    }
}
#endif
