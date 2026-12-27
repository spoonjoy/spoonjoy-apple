import OuroReins
import SpoonjoyCore

extension SpoonjoyReinsShell {
    /// The sign-in screen (SignedOutSetupView). Signing in talks to the server, so it stays a live journey; a journey
    /// about what follows it gives the session it ends with (`SpoonjoyReinsFixtures.signInSession`).
    var signedOutNode: ReinsNode {
        ReinsNode("signIn", state: .object([
            "title": "Sign in",
            "pendingRoute": .string(navigation.route.stateIdentifier),
        ].merging(continueCooking) { $1 }), actions: [
            ReinsAction("openSettings", "Open Settings") { [unowned self] in self.navigate(to: .settings) },
        ] + signInActions + continueCookingActions)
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
        ], child: settingsNode(openSignIn: { [unowned self] in self.openSignInFromStandaloneSettings() }))
    }

    private func openSignInFromStandaloneSettings() {
        if isGuest, guestPages.route != nil {
            guestPages.open(.kitchen)
        }
        openKitchenFromStandaloneSettings()
    }

    private func openKitchenFromStandaloneSettings() {
        navigate(to: guestPages.route ?? .kitchen)
        store.recordingOpenedRoute(.kitchen)
    }
}
