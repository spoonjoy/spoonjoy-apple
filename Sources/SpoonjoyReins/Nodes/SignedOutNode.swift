import OuroReins
import SpoonjoyCore

extension SpoonjoyReinsShell {
    /// The sign-in screen (SignedOutSetupView). Signing in talks to the server, so it stays a live journey; the
    /// screen's Settings link is here.
    var signedOutNode: ReinsNode {
        ReinsNode("signIn", state: [
            "title": "Sign in",
            "pendingRoute": .string(navigation.route.stateIdentifier),
        ], actions: [
            ReinsAction("openSettings", "Open Settings") { [unowned self] in self.navigate(to: .settings) },
        ])
    }

    /// The first sync failed with nothing to show (SpoonjoyRootView.syncFailedView).
    func syncFailedNode(_ message: String) -> ReinsNode {
        ReinsNode("syncFailed", state: ["title": "We couldn't load your kitchen", "message": .string(message)], actions: [
            trySyncAgain,
            ReinsAction("openSettings", "Settings") { [unowned self] in self.navigate(to: .settings) },
        ])
    }

    /// Settings outside the kitchen, over the sign-in screen or after a failed sync (SpoonjoyRootView.settingsContent),
    /// whose back button leaves it.
    var standaloneSettingsNode: ReinsNode {
        ReinsNode("standaloneSettings", state: [:], lends: [
            ReinsAction("closeSettings", "Back") { [unowned self] in self.openKitchenFromStandaloneSettings() },
        ], child: settingsNode(openSignIn: { [unowned self] in self.openKitchenFromStandaloneSettings() }))
    }

    private func openKitchenFromStandaloneSettings() {
        navigate(to: .kitchen)
        store.recordingOpenedRoute(.kitchen)
    }
}
