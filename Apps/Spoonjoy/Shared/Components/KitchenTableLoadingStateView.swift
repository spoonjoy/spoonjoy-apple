import SpoonjoyCore
import OuroHX
import SwiftUI

struct KitchenTableLoadingStateView: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @State private var readinessToken: ScreenshotVisualReadinessBlockingToken

    let title: String
    let subtitle: String?
    let systemImage: String?

    init(title: String, subtitle: String? = nil, systemImage: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        _readinessToken = State(initialValue: ScreenshotVisualReadinessBlockingToken(resourceID: "route-loading:\(title)"))
    }

    var body: some View {
        VStack(spacing: 14) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(KitchenTableTheme.brass)
                    .accessibilityHidden(true)
            }

            ProgressView()
                .controlSize(.large)

            VStack(spacing: 5) {
                Text(title)
                    .font(KitchenTableTheme.sectionTitle)
                    .foregroundStyle(KitchenTableTheme.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)

                if let subtitle {
                    Text(subtitle)
                        .font(KitchenTableTheme.bodyNote)
                        .foregroundStyle(KitchenTableTheme.ink2)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(32)
        .background(KitchenTableTheme.page)
        .transition(accessibilityReduceMotion ? .identity : .opacity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .task(id: readinessToken) {
            await ScreenshotVisualReadiness.beginBlockingIndicator(readinessToken)
            do {
                try await Task.sleep(nanoseconds: .max)
            } catch {
                // View disappearance cancels the task and releases the readiness blocker.
            }
            await ScreenshotVisualReadiness.endBlockingIndicator(readinessToken)
        }
    }
}

/// Moves a page off its loading state. A page that was showing the loading state fades into what it loaded rather
/// than snapping (a short crossfade under Reduce Motion); a page already showing content changes at once, so nothing
/// else on it is swept into the animation. The route view stacks the two in a `ZStack` (`ArrivingFromLoading`), so
/// the outgoing and incoming pages never share the height and the page does not grow into place.
@MainActor func arriveFromLoading(_ wasLoading: Bool, reduceMotion: Bool, _ update: () -> Void) {
    if wasLoading {
        withAnimation(KitchenMotion.animation(.snappy, reduceMotion: reduceMotion), update)
    } else {
        update()
    }
}

/// Holds a route view's loading, error and loaded states in one place, so a crossfade between them overlaps them.
struct ArrivingFromLoading<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        // Each state enters and leaves with SwiftUI's default opacity transition.
        ZStack {
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct GuestSignInKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable () -> Void)? = nil
}

extension EnvironmentValues {
    /// Set on the pages someone reads and cooks with no account: opens sign-in as the next page. Its presence is what
    /// tells a page to leave out whatever needs an account.
    var guestSignIn: (@MainActor @Sendable () -> Void)? {
        get { self[GuestSignInKey.self] }
        set { self[GuestSignInKey.self] = newValue }
    }
}

private struct SpoonjoyBackToRecipesKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable () -> Void)? = nil
}

extension EnvironmentValues {
    /// Set by the shell: opens the recipes list, so a page that cannot load always has a way back.
    var spoonjoyBackToRecipes: (@MainActor @Sendable () -> Void)? {
        get { self[SpoonjoyBackToRecipesKey.self] }
        set { self[SpoonjoyBackToRecipesKey.self] = newValue }
    }
}

/// A page that is missing or could not load: the same quiet empty-state treatment as the web's
/// "Page not found", with a button back to the recipes instead of a dead end.
struct KitchenTableRouteErrorView: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.spoonjoyBackToRecipes) private var backToRecipes

    let message: String
    let systemImage: String
    /// What to do about it, when the page knows better than "Back to recipes".
    private let next: (guidance: String, title: String, perform: () -> Void)?

    init(message: String, systemImage: String) {
        self.message = message
        self.systemImage = systemImage
        next = nil
    }

    /// Why someone who is not signed in sees no recipe: sign in for one that may be private, or try again.
    init(guest failure: GuestRecipeFailure, systemImage: String, signIn: @escaping () -> Void, tryAgain: @escaping () -> Void) {
        message = failure.message
        self.systemImage = systemImage
        next = (failure.guidance, failure.actionTitle, failure == .missing ? signIn : tryAgain)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label {
                Text("Spoonjoy".uppercased())
                    .font(KitchenTableTheme.runningHead)
                    .kitchenEyebrowTracking()
            } icon: {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(KitchenTableTheme.brass)

            Text(message)
                .font(KitchenTableTheme.displayTitle)
                .foregroundStyle(KitchenTableTheme.ink)
                .fixedSize(horizontal: false, vertical: true)

            Text(guidance)
                .font(KitchenTableTheme.bodyNote)
                .foregroundStyle(KitchenTableTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)

            Rectangle()
                .fill(KitchenTableTheme.hairline.opacity(0.55))
                .frame(height: 1)

            if let next {
                Button(next.title, action: next.perform)
                    .buttonStyle(.ouro(.solid, fullWidth: true))
                    .frame(maxWidth: 260)
                    .accessibilityIdentifier("route.error.next")
            } else if let backToRecipes {
                Button(action: backToRecipes) {
                    Label("Back to recipes", systemImage: "book")
                }
                .buttonStyle(.ouro(.solid, fullWidth: true))
                .frame(maxWidth: 260)
                .accessibilityIdentifier("route.error.back")
            }
        }
        .padding(KitchenTableTheme.pagePadding)
        .frame(maxWidth: 720, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .center)
        .background(KitchenTableTheme.page)
        .transition(accessibilityReduceMotion ? .identity : .opacity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("route.error")
    }

    private var guidance: String {
        if let next {
            return next.guidance
        }
        return message.contains("find")
            ? "It may have been removed, or the link may be out of date."
            : "Check your connection, then try again from the recipes."
    }
}
