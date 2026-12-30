import Foundation
import OuroReins
import SpoonjoyCore

extension SpoonjoyReinsShell {
    /// Settings (SettingsView over `settingsSurfaceViewModel`): the account, the environment row, and the rows the
    /// journeys use. Server-only rows are off offline (`onlineOnlyActionsDisabled`); the account's own sections need a
    /// known account, and Sign Out needs one on this device (`SettingsAccountStatus`).
    /// `openSignIn` is nil in the kitchen, whose banner signs in.
    func settingsNode(openSignIn: (@MainActor () -> Void)?) -> ReinsNode {
        let surface = store.bootstrapState.settingsSurfaceViewModel
        let disabled = surface.onlineOnlyActionsDisabled
        let account = surface.data.account
        var rows: [String] = []
        var actions: [ReinsAction] = []
        if account != nil {
            rows = ["Blocked chefs", "Download my data", "Delete account…"]
            actions.append(ReinsAction("openBlockedChefs", "Blocked chefs") { [unowned self] in try await self.openBlockedChefs() })
        }
        if !disabled, account != nil, surface.data.newRecipeVisibility != nil {
            actions.append(ReinsAction("setNewRecipeVisibility", "Change who can see your new recipes", input: VisibilityLevel.self) { [unowned self] input in
                guard let level = RecipeVisibility(rawValue: input.level) else { return }
                await self.runSettingsAction(.updateNewRecipeVisibility(level), surface: surface)
            }.narrowed(VisibilityLevel.schema))
        }
        if !disabled, let username = account?.username {
            actions.append(ReinsAction("downloadData", "Download my data") { [unowned self] in
                await self.runSettingsAction(.exportAccountData(username: username), surface: surface)
            })
            if let form = surface.accountDeletionForm() {
                actions.append(ReinsAction("deleteAccount", "Delete account…") { [unowned self] in self.sheet = .deleteAccount(form) })
            }
        }
        if surface.accountStatus == .notLoaded {
            rows.append("Try Sync Again")
            actions.append(trySyncAgain)
        }
        if surface.accountStatus.needsSignIn, let openSignIn {
            rows.append("Sign In")
            actions.append(ReinsAction("signIn", "Sign In") { openSignIn() })
        }
        if surface.accountStatus.offersSignOut {
            rows.append("Sign Out")
            if !disabled {
                actions.append(ReinsAction("signOut", "Sign Out") { [unowned self] in self.sheet = .confirmSignOut })
            }
        }
        return ReinsNode("settings", state: [
            "account": account.map { ["username": .string($0.username), "email": .string($0.email)] } ?? .null,
            "accountStatus": .string(String(describing: surface.accountStatus)),
            "environment": .string(surface.data.environment.rawValue),
            "newRecipeVisibility": surface.data.newRecipeVisibility.map { .string($0.rawValue) } ?? .null,
            "connectivity": .string(disabled ? "offline" : "online"),
            "rows": .array(rows.map(ReinsValue.string)),
            "disabled": .array(disabled ? ["Download my data", "Delete account…", "Sign Out"].filter(rows.contains).map(ReinsValue.string) : []),
            "signOutOffReason": disabled && account == nil && surface.accountStatus.offersSignOut
                ? .string(SettingsOnlineOnlyReason.logout.message) : .null,
            "message": page.settingsMessage.map(ReinsValue.string) ?? .null,
        ], actions: actions)
    }

    /// Try Again on the failed first sync, and Try Sync Again in Settings: both launch the sync again.
    var trySyncAgain: ReinsAction {
        ReinsAction("trySyncAgain", "Try Sync Again") { [unowned self] in
            await self.store.bootstrap()
            self.applyRestoredRoute()
        }
    }

    /// The Delete account sheet (AccountDeletionSheet). Deleting asks the server, so only Cancel is headless.
    func deleteAccountSheetNode(_ form: AccountDeletionForm) -> ReinsNode {
        ReinsNode("deleteAccount", state: [
            "username": .string(form.username),
            "reauthentication": .string(String(describing: form.reauthentication)),
        ], actions: [
            ReinsAction("cancel", "Cancel") { [unowned self] in self.sheet = nil },
        ])
    }

    /// The "Sign out?" confirmation; Sign Out runs the logout plan.
    var confirmSignOutSheetNode: ReinsNode {
        ReinsNode("confirmSignOut", state: [
            "title": "Sign out?",
            "message": .string(SettingsAccountStatus.signOutConfirmation),
        ], actions: [
            ReinsAction("confirm", "Sign Out") { [unowned self] in
                self.sheet = nil
                await self.runSettingsAction(.logout, surface: self.store.bootstrapState.settingsSurfaceViewModel)
            },
            ReinsAction("cancel", "Cancel") { [unowned self] in self.sheet = nil },
        ])
    }

    /// SettingsView's `planSettingsAction`, then the store's `performSettingsAction`: one runner
    /// (`SettingsActionPlan.perform`) over the live store's methods. The secure hand-off opens Safari in the app;
    /// here it is recorded in `page.openedURLs`.
    func runSettingsAction(_ action: SettingsAction, surface: SettingsSurfaceViewModel) async {
        do {
            let plan = try surface.actionPlanner.plan(action)
            page.settingsMessage = plan.onlineOnlyReason?.message ?? plan.userFacingMessage
            let outcome = try await store.performSettingsAction(plan) { [unowned self] in self.page.openedURLs.append($0) }
            if case .exportedAccountData? = outcome {
                page.settingsMessage = "Your data is ready to save or share."
            } else if case .updateNewRecipeVisibility = action, plan.onlineOnlyReason == nil {
                page.settingsMessage = "Saved."
            }
        } catch {
            page.settingsMessage = SettingsActionFailureMessage.serverMessage(for: error)
                ?? "Settings could not be updated. Try again. Code: \(SettingsActionFailureMessage.diagnosticCode(for: error))."
        }
    }
}
