import Foundation
import SpoonjoyCore

#if canImport(AppIntents)
import AppIntents
import UniformTypeIdentifiers
#if canImport(CoreSpotlight)
import CoreSpotlight
#endif

private typealias SpoonjoyIntentNativeSharePayload = NativeSharePayload

@available(iOS 27.0, macOS 27.0, *)
enum SpoonjoySearchScopeOption: String, AppEnum {
    case all
    case recipes
    case cookbooks
    case chefs
    case shoppingList

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Search Scope")
    }

    static var caseDisplayRepresentations: [SpoonjoySearchScopeOption: DisplayRepresentation] {
        [
            .all: DisplayRepresentation(title: "All"),
            .recipes: DisplayRepresentation(title: "Recipes"),
            .cookbooks: DisplayRepresentation(title: "Cookbooks"),
            .chefs: DisplayRepresentation(title: "Chefs"),
            .shoppingList: DisplayRepresentation(title: "Shopping List")
        ]
    }

    var searchScope: SearchScope {
        switch self {
        case .all:
            SearchScope.all
        case .recipes:
            SearchScope.recipes
        case .cookbooks:
            SearchScope.cookbooks
        case .chefs:
            SearchScope.chefs
        case .shoppingList:
            SearchScope.shoppingList
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct OpenRecipeIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Recipe"
    static let description = IntentDescription("Open a Spoonjoy recipe.")

    @Parameter(title: "Recipe", description: "The recipe to open, by its name.", requestValueDialog: "Which Spoonjoy recipe?")
    var recipe: SpoonjoyRecipeEntity

    init() {
        recipe = SpoonjoyRecipeEntity()
    }

    init(recipe: SpoonjoyRecipeEntity) {
        self.recipe = recipe
    }

    func perform() async throws -> some IntentResult {
        let action = try NativeIntentActionResolver().openRecipe(recipe: recipe.descriptor)
        await SpoonjoyIntentTelemetry.recordCompleted(action, intentName: "OpenRecipeIntent", returnsValue: false)
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(action.url), dialog: "Opening recipe in Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct OpenCookbookIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Cookbook"
    static let description = IntentDescription("Open a Spoonjoy cookbook.")

    @Parameter(title: "Cookbook", description: "The cookbook to open, by its name.", requestValueDialog: "Which Spoonjoy cookbook?")
    var cookbook: SpoonjoyCookbookEntity

    init() {
        cookbook = SpoonjoyCookbookEntity()
    }

    init(cookbook: SpoonjoyCookbookEntity) {
        self.cookbook = cookbook
    }

    func perform() async throws -> some IntentResult {
        let action = try NativeIntentActionResolver().openCookbook(cookbook: cookbook.descriptor)
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(action.url), dialog: "Opening cookbook in Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct OpenProfileIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Profile"
    static let description = IntentDescription("Open a Spoonjoy chef profile.")

    @Parameter(title: "Profile", description: "The chef whose profile to open, by name or username.", requestValueDialog: "Which Spoonjoy profile?")
    var profile: SpoonjoyChefProfileEntity

    init() {
        profile = SpoonjoyChefProfileEntity()
    }

    init(profile: SpoonjoyChefProfileEntity) {
        self.profile = profile
    }

    func perform() async throws -> some IntentResult {
        let action = try NativeIntentActionResolver().openProfile(profile: profile.descriptor)
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(action.url), dialog: "Opening profile in Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct OpenSettingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Settings"
    static let description = IntentDescription("Open Spoonjoy settings.")

    func perform() async throws -> some IntentResult {
        let action = NativeIntentActionResolver().openSettings()
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(action.url), dialog: "Opening settings in Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct ReadNotificationPreferencesIntent: AppIntent {
    static let title: LocalizedStringResource = "Read Notification Preferences"
    static let description = IntentDescription("Read your Spoonjoy notification preferences.")

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let stateWriter = try SpoonjoyIntentStateWriter()
        let context = try await stateWriter.captureIntentContext()
        let connectivity = try await stateWriter.notificationAPNsConnectivity(for: context)
        let data = try await stateWriter.notificationAPNsSurfaceData(for: context)
        let summary = try NativeIntentActionResolver().readNotificationPreferences(
            data: data,
            hasCachedPreferences: try await stateWriter.notificationAPNsHasCachedPreferences(for: context),
            connectivity: connectivity
        )
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(value: summary.value, dialog: IntentDialog(stringLiteral: summary.value))
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct UpdateNotificationPreferencesIntent: AppIntent {
    static let title: LocalizedStringResource = "Update Notification Preferences"
    static let description = IntentDescription("Update your Spoonjoy notification preferences.")

    @Parameter(title: "Someone cooks my recipe", description: "On to be notified when someone logs a cook of one of your recipes; off to stop. Leave empty to keep it as it is.")
    var spoons: Bool?

    @Parameter(title: "Someone forks my recipe", description: "On to be notified when someone makes a variation of one of your recipes; off to stop. Leave empty to keep it as it is.")
    var forks: Bool?

    @Parameter(title: "Someone saves my recipe to a cookbook", description: "On to be notified when someone saves your recipe to a cookbook; off to stop. Leave empty to keep it as it is.")
    var cookbookSaves: Bool?

    @Parameter(title: "A fellow chef cooks a new recipe of their own", description: "On to be notified when a fellow chef cooks a new recipe of their own; off to stop. Leave empty to keep it as it is.")
    var fellowChefCooks: Bool?

    init() {
        spoons = nil
        forks = nil
        cookbookSaves = nil
        fellowChefCooks = nil
    }

    init(spoons: Bool?, forks: Bool?, cookbookSaves: Bool?, fellowChefCooks: Bool?) {
        self.spoons = spoons
        self.forks = forks
        self.cookbookSaves = cookbookSaves
        self.fellowChefCooks = fellowChefCooks
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let createdAt = SpoonjoyIntentClock.timestamp()
            let stateWriter = try SpoonjoyIntentStateWriter()
            let context = try await stateWriter.captureIntentContext()
            let connectivity = try await stateWriter.notificationAPNsConnectivity(for: context)
            let data = try await stateWriter.notificationAPNsSurfaceData(for: context)
            let requiresCurrentPreferences = spoons == nil || forks == nil || cookbookSaves == nil || fellowChefCooks == nil
            if requiresCurrentPreferences {
                _ = try NativeIntentActionResolver().readNotificationPreferences(
                    data: data,
                    hasCachedPreferences: try await stateWriter.notificationAPNsHasCachedPreferences(for: context),
                    connectivity: connectivity
                )
            }
            let preferences = SettingsNotificationPreferences(
                notifySpoonOnMyRecipe: spoons ?? data.preferences.notifySpoonOnMyRecipe,
                notifyForkOfMyRecipe: forks ?? data.preferences.notifyForkOfMyRecipe,
                notifyCookbookSaveOfMine: cookbookSaves ?? data.preferences.notifyCookbookSaveOfMine,
                notifyFellowChefOriginCook: fellowChefCooks ?? data.preferences.notifyFellowChefOriginCook
            )
            let action = try NativeIntentActionResolver().updateNotificationPreferences(
                preferences: preferences,
                connectivity: connectivity,
                deliveryCapability: data.deliveryCapability,
                createdAt: createdAt
            )
            let status = try await stateWriter.performNotificationAPNsActionStatus(action, savedAt: createdAt, context: context)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            return .result(dialog: status.dialogMessage(completed: "Updated notification preferences in Spoonjoy.", queued: "Queued notification preference update in Spoonjoy."))
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct OpenNotificationAPNsStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Notification APNs Status"
    static let description = IntentDescription("Open Spoonjoy notification delivery status.")

    func perform() async throws -> some IntentResult {
        let data = try await SpoonjoyIntentStateWriter().notificationAPNsSurfaceData()
        let blockerState: APNsDeliveryBlockerState = data.deliveryCapability.blockerState
        _ = blockerState
        _ = AppleDeveloperProgramBlocker.artifactFileName
        let action = NativeIntentActionResolver().openNotificationAPNsStatus(data: data)
        let message = action.deliveryBlocker?.ownerAction ?? "Opening notification delivery status in Spoonjoy"
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(action.url), dialog: IntentDialog(stringLiteral: message))
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct UpdateProfileDisplayIntent: AppIntent {
    static let title: LocalizedStringResource = "Update Profile Display"
    static let description = IntentDescription("Update your Spoonjoy profile display.")

    @Parameter(title: "Email", description: "Your account's current email address, as shown in Settings. Change it on the Spoonjoy website.")
    var email: String

    @Parameter(title: "Username", description: "The username to show on your Spoonjoy profile, without the @.")
    var username: String

    init() {
        email = ""
        username = ""
    }

    init(email: String, username: String) {
        self.email = email
        self.username = username
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let createdAt = SpoonjoyIntentClock.timestamp()
            let stateWriter = try SpoonjoyIntentStateWriter()
            let context = try await stateWriter.captureIntentContext()
            let action = try NativeIntentActionResolver().updateProfileDisplay(
                email: email,
                username: username,
                connectivity: try await stateWriter.settingsConnectivity(for: context),
                createdAt: createdAt
            )
            let status = try await stateWriter.performSettingsActionStatus(action, savedAt: createdAt, context: context)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            return .result(dialog: status.dialogMessage(completed: "Updated profile in Spoonjoy.", queued: "Queued profile update in Spoonjoy."))
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct UpdateProfilePhotoIntent: AppIntent {
    static let title: LocalizedStringResource = "Update Profile Photo"
    static let description = IntentDescription("Update your Spoonjoy profile photo.")

    @Parameter(title: "Photo", description: "The image file to use as your profile photo.")
    var photo: IntentFile

    init() {
        photo = IntentFile(data: Data(), filename: "profile-photo.jpg", type: .jpeg)
    }

    init(photo: IntentFile) {
        self.photo = photo
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let createdAt = SpoonjoyIntentClock.timestamp()
            let stateWriter = try SpoonjoyIntentStateWriter()
            let context = try await stateWriter.captureIntentContext()
            let contentType = photo.type?.preferredMIMEType ?? "application/octet-stream"
            let media = NativeStagedMediaUpload(
                localStageID: "intent-profile-photo-\(createdAt)",
                fileName: photo.filename,
                contentType: contentType,
                data: photo.data
            )
            _ = SettingsProfilePhotoStagingPolicy.webProfileParity
            let action = try NativeIntentActionResolver().updateProfilePhoto(
                photo: media,
                connectivity: try await stateWriter.settingsConnectivity(for: context),
                createdAt: createdAt
            )
            let status = try await stateWriter.performSettingsActionStatus(action, savedAt: createdAt, context: context)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            return .result(dialog: status.dialogMessage(completed: "Updated profile photo in Spoonjoy.", queued: "Queued profile photo update in Spoonjoy."))
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct RemoveProfilePhotoIntent: AppIntent {
    static let title: LocalizedStringResource = "Remove Profile Photo"
    static let description = IntentDescription("Remove your Spoonjoy profile photo.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let stateWriter: SpoonjoyIntentStateWriter
        let context: NativeIntentAccountContext
        do {
            stateWriter = try SpoonjoyIntentStateWriter()
            context = try await stateWriter.captureIntentContext()
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
        try await requestConfirmation()
        do {
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().removeProfilePhoto(
                connectivity: try await stateWriter.settingsConnectivity(for: context),
                createdAt: createdAt
            )
            let status = try await stateWriter.performSettingsActionStatus(action, savedAt: createdAt, context: context)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            return .result(dialog: status.dialogMessage(completed: "Removed profile photo in Spoonjoy.", queued: "Queued profile photo removal in Spoonjoy."))
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct OpenAPITokensIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Agent Access"
    static let description = IntentDescription("Open Spoonjoy agent access key settings.")

    func perform() async throws -> some IntentResult {
        let action = NativeIntentActionResolver().openAPITokens()
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(action.url), dialog: "Opening agent access settings in Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct CreateAPITokenIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Agent Access Key"
    static let description = IntentDescription("Create a Spoonjoy access key for agents and tools.")

    @Parameter(title: "Name", description: "A name for the new access key, so you can tell later which agent or tool uses it.")
    var name: String

    @Parameter(title: "Scopes", description: "What the key may do, as a list of Spoonjoy scope names.")
    var scopes: [String]

    init() {
        name = ""
        scopes = []
    }

    init(name: String, scopes: [String]) {
        self.name = name
        self.scopes = scopes
    }

    func perform() async throws -> some IntentResult {
        let action = try NativeIntentActionResolver().createAPIToken(
            name: name,
            scopes: scopes,
            connectivity: try await SpoonjoyIntentStateWriter().settingsConnectivity()
        )
        let offlineMessage = SettingsOnlineOnlyReason.apiTokenCreate.message
        let message = action.onlineOnlyReason?.message ?? action.plan.userFacingMessage ?? "Opening agent access settings in Spoonjoy."
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(action.url), dialog: "\(action.onlineOnlyReason == nil ? message : offlineMessage)\(action.onlineOnlyReason == nil ? "" : " This action was not queued.")")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct RevokeAPITokenIntent: AppIntent {
    static let title: LocalizedStringResource = "Revoke Agent Access Key"
    static let description = IntentDescription("Revoke a Spoonjoy access key for agents and tools.")

    @Parameter(title: "Access Key", description: "The agent access key to revoke, by its name.", requestValueDialog: "Which access key should be revoked?")
    var token: SpoonjoyAPITokenEntity

    init() {
        token = SpoonjoyAPITokenEntity()
    }

    init(token: SpoonjoyAPITokenEntity) {
        self.token = token
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let stateWriter: SpoonjoyIntentStateWriter
        let context: NativeIntentAccountContext
        do {
            stateWriter = try SpoonjoyIntentStateWriter()
            context = try await stateWriter.captureIntentContext()
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
        try await requestConfirmation()
        do {
            let action = try NativeIntentActionResolver().revokeAPIToken(
                token: token.descriptor,
                connectivity: try await stateWriter.settingsConnectivity(for: context)
            )
            try await stateWriter.performSettingsAction(action, context: context)
            let offlineMessage = SettingsOnlineOnlyReason.apiTokenRevoke.message
            let message = action.onlineOnlyReason?.message ?? "Revoked access key in Spoonjoy."
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            return .result(dialog: "\(action.onlineOnlyReason == nil ? message : offlineMessage)\(action.onlineOnlyReason == nil ? "" : " This action was not queued.")")
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct OpenAccountConnectionsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Account Connections"
    static let description = IntentDescription("Open Spoonjoy account connection settings.")

    func perform() async throws -> some IntentResult {
        let action = NativeIntentActionResolver().openAccountConnections()
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(action.url), dialog: "Opening account connections in Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct DisconnectAccountConnectionIntent: AppIntent {
    static let title: LocalizedStringResource = "Disconnect Account Connection"
    static let description = IntentDescription("Disconnect a Spoonjoy account connection.")

    @Parameter(title: "Connection", description: "The connected app or agent to disconnect, by its name.", requestValueDialog: "Which connection should be disconnected?")
    var connection: SpoonjoyAccountConnectionEntity

    init() {
        connection = SpoonjoyAccountConnectionEntity()
    }

    init(connection: SpoonjoyAccountConnectionEntity) {
        self.connection = connection
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let stateWriter: SpoonjoyIntentStateWriter
        let context: NativeIntentAccountContext
        do {
            stateWriter = try SpoonjoyIntentStateWriter()
            context = try await stateWriter.captureIntentContext()
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
        try await requestConfirmation()
        do {
            let action = try NativeIntentActionResolver().disconnectAccountConnection(
                connection: connection.descriptor,
                connectivity: try await stateWriter.settingsConnectivity(for: context)
            )
            try await stateWriter.performSettingsAction(action, context: context)
            let offlineMessage = SettingsOnlineOnlyReason.oauthConnectionDisconnect.message
            let message = action.onlineOnlyReason?.message ?? "Disconnected account connection in Spoonjoy."
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            return .result(dialog: "\(action.onlineOnlyReason == nil ? message : offlineMessage)\(action.onlineOnlyReason == nil ? "" : " This action was not queued.")")
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct OpenPasskeysIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Passkeys"
    static let description = IntentDescription("Open Spoonjoy passkey settings.")

    func perform() async throws -> some IntentResult {
        let plan = try NativeIntentActionResolver().openPasskeys(connectivity: try await SpoonjoyIntentStateWriter().settingsConnectivity())
        if plan.onlineOnlyReason != nil {
            return .result(dialog: "\(SettingsOnlineOnlyReason.credentialHandoff.message) This action was not queued.")
        }
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(plan.secureHandoff.url), dialog: "Opening passkey settings in Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct OpenPasswordIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Password"
    static let description = IntentDescription("Open Spoonjoy password settings.")

    func perform() async throws -> some IntentResult {
        let plan = try NativeIntentActionResolver().openPassword(connectivity: try await SpoonjoyIntentStateWriter().settingsConnectivity())
        if plan.onlineOnlyReason != nil {
            return .result(dialog: "\(SettingsOnlineOnlyReason.credentialHandoff.message) This action was not queued.")
        }
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(plan.secureHandoff.url), dialog: "Opening password settings in Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct LinkProviderIntent: AppIntent {
    static let title: LocalizedStringResource = "Link Provider"
    static let description = IntentDescription("Link a sign-in provider to Spoonjoy.")

    @Parameter(title: "Provider", description: "The sign-in provider to link to your Spoonjoy account, such as Google or GitHub.")
    var provider: SpoonjoySettingsAuthProviderOption

    init() {
        provider = .google
    }

    init(provider: SpoonjoySettingsAuthProviderOption) {
        self.provider = provider
    }

    func perform() async throws -> some IntentResult {
        let plan = try NativeIntentActionResolver().linkProvider(provider: provider.authProvider, connectivity: try await SpoonjoyIntentStateWriter().settingsConnectivity())
        if plan.onlineOnlyReason != nil {
            return .result(dialog: "\(SettingsOnlineOnlyReason.credentialHandoff.message) This action was not queued.")
        }
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(plan.secureHandoff.url), dialog: "Opening provider link in Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct LogoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Out"
    static let description = IntentDescription("Log out of Spoonjoy.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let stateWriter: SpoonjoyIntentStateWriter
        let context: NativeIntentAccountContext
        do {
            stateWriter = try SpoonjoyIntentStateWriter()
            context = try await stateWriter.captureIntentContext()
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
        try await requestConfirmation()
        do {
            let action = try NativeIntentActionResolver().logout(connectivity: try await stateWriter.settingsConnectivity(for: context))
            try await stateWriter.performSettingsAction(action, context: context)
            let offlineMessage = SettingsOnlineOnlyReason.logout.message
            let message = action.onlineOnlyReason?.message ?? "Logged out of Spoonjoy."
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            return .result(dialog: "\(action.onlineOnlyReason == nil ? message : offlineMessage)\(action.onlineOnlyReason == nil ? "" : " This action was not queued.")")
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct RevokeCurrentSessionIntent: AppIntent {
    static let title: LocalizedStringResource = "Revoke Current Session"
    static let description = IntentDescription("Revoke the current Spoonjoy session.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let stateWriter: SpoonjoyIntentStateWriter
        let context: NativeIntentAccountContext
        do {
            stateWriter = try SpoonjoyIntentStateWriter()
            context = try await stateWriter.captureIntentContext()
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
        try await requestConfirmation()
        do {
            let action = try NativeIntentActionResolver().revokeCurrentSession(
                connectivity: try await stateWriter.settingsConnectivity(for: context)
            )
            try await stateWriter.performSettingsAction(action, context: context)
            let offlineMessage = SettingsOnlineOnlyReason.sessionRevoke.message
            let message = action.onlineOnlyReason?.message ?? "Revoked the current Spoonjoy session."
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            return .result(dialog: "\(action.onlineOnlyReason == nil ? message : offlineMessage)\(action.onlineOnlyReason == nil ? "" : " This action was not queued.")")
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct SearchSpoonjoyIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Spoonjoy"
    static let description = IntentDescription("Search recipes, cookbooks, chefs, and shopping-list items in Spoonjoy.")

    @Parameter(title: "Query", description: "The words to search for, such as a dish, an ingredient, a cookbook or a chef.", requestValueDialog: "What should I look for in Spoonjoy?")
    var query: String

    @Parameter(title: "Scope", description: "Where to search: everything, recipes, cookbooks, chefs or your shopping list.")
    var scope: SpoonjoySearchScopeOption

    init() {
        query = ""
        scope = .all
    }

    init(query: String, scope: SpoonjoySearchScopeOption = .all) {
        self.query = query
        self.scope = scope
    }

    func perform() async throws -> some IntentResult {
        let action = NativeIntentActionResolver().searchSpoonjoy(query: query, scope: scope.searchScope)
        await SpoonjoyIntentTelemetry.recordCompleted(action, intentName: "SearchSpoonjoyIntent", returnsValue: false)
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(action.url), dialog: "Searching Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct ShareRecipeIntent: AppIntent {
    static let title: LocalizedStringResource = "Share Recipe"
    static let description = IntentDescription("Share a public Spoonjoy recipe URL.")

    @Parameter(title: "Recipe", description: "The recipe to share a link to, by its name.", requestValueDialog: "Which Spoonjoy recipe?")
    var recipe: SpoonjoyRecipeEntity

    init() {
        recipe = SpoonjoyRecipeEntity()
    }

    init(recipe: SpoonjoyRecipeEntity) {
        self.recipe = recipe
    }

    func perform() async throws -> some IntentResult {
        let share = try NativeIntentActionResolver().shareRecipe(recipe: recipe.descriptor)
        guard let publicURL = share.publicURL else {
            throw NativeIntentActionError.shareUnavailable(recipe.descriptor.route)
        }
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(publicURL), dialog: "Sharing recipe from Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct ShareCookbookIntent: AppIntent {
    static let title: LocalizedStringResource = "Share Cookbook"
    static let description = IntentDescription("Share a public Spoonjoy cookbook URL.")

    @Parameter(title: "Cookbook", description: "The cookbook to share a link to, by its name.", requestValueDialog: "Which Spoonjoy cookbook?")
    var cookbook: SpoonjoyCookbookEntity

    init() {
        cookbook = SpoonjoyCookbookEntity()
    }

    init(cookbook: SpoonjoyCookbookEntity) {
        self.cookbook = cookbook
    }

    func perform() async throws -> some IntentResult {
        let share = try NativeIntentActionResolver().shareCookbook(cookbook: cookbook.descriptor)
        guard let publicURL = share.publicURL else {
            throw NativeIntentActionError.shareUnavailable(cookbook.descriptor.route)
        }
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(publicURL), dialog: "Sharing cookbook from Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct ShareShoppingListIntent: AppIntent {
    static let title: LocalizedStringResource = "Share Shopping List"
    static let description = IntentDescription("Share a private Spoonjoy shopping-list transfer value.")

    @Parameter(title: "Shopping List", description: "The shopping list to share.", requestValueDialog: "Which Spoonjoy shopping list?")
    var shoppingList: SpoonjoyShoppingListEntity

    init() {
        shoppingList = SpoonjoyShoppingListEntity()
    }

    init(shoppingList: SpoonjoyShoppingListEntity) {
        self.shoppingList = shoppingList
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let share = try NativeIntentActionResolver().shareShoppingList(shoppingList: shoppingList.descriptor)
        guard let privateTransferValue = share.privateTransferValue,
              share.publicURL == nil,
              case .privateTransfer = share.kind else {
            throw NativeIntentActionError.shareUnavailable(shoppingList.descriptor.route)
        }
        await SpoonjoyIntentTelemetry.recordCompleted(share, intentName: "ShareShoppingListIntent", returnsValue: true)
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(value: privateTransferValue, dialog: "Prepared a private Spoonjoy shopping-list transfer")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct StartCookModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Cooking"
    static let description = IntentDescription("Open a Spoonjoy recipe directly in cook mode.")

    @Parameter(title: "Recipe", description: "The recipe to cook, by its name. Cook mode picks up any progress you saved.", requestValueDialog: "Which Spoonjoy recipe?")
    var recipe: SpoonjoyRecipeEntity

    init() {
        recipe = SpoonjoyRecipeEntity()
    }

    init(recipe: SpoonjoyRecipeEntity) {
        self.recipe = recipe
    }

    func perform() async throws -> some IntentResult {
        let action = try NativeIntentActionResolver().startCookMode(recipe: recipe.descriptor)
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(action.url), dialog: "Starting cook mode in Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct ContinueCookModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Continue Cooking"
    static let description = IntentDescription("Continue cooking a Spoonjoy recipe.")

    @Parameter(title: "Recipe", description: "The recipe you were cooking, by its name. Cook mode picks up where you left off.", requestValueDialog: "Which Spoonjoy recipe?")
    var recipe: SpoonjoyRecipeEntity

    init() {
        recipe = SpoonjoyRecipeEntity()
    }

    init(recipe: SpoonjoyRecipeEntity) {
        self.recipe = recipe
    }

    func perform() async throws -> some IntentResult {
        let action = try NativeIntentActionResolver().continueCookMode(recipe: recipe.descriptor)
        await SpoonjoyInteractionDonor().donateBestEffort(self)
        return .result(opensIntent: OpenURLIntent(action.url), dialog: "Continuing cook mode in Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
extension CookModeSessionError: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        "Open a recipe in Spoonjoy cook mode first."
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct NextCookStepIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Cooking Step"
    static let description = IntentDescription("Move to the next step of the recipe open in Spoonjoy cook mode and read it aloud.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await CookModeSessionCenter.shared.perform(.nextStep)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct PreviousCookStepIntent: AppIntent {
    static let title: LocalizedStringResource = "Previous Cooking Step"
    static let description = IntentDescription("Go back one step in Spoonjoy cook mode and read it aloud.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await CookModeSessionCenter.shared.perform(.previousStep)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct StartCookStepTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Step Timer"
    static let description = IntentDescription("Start the timer for the step on screen in Spoonjoy cook mode.")

    @Parameter(title: "Step", description: "The cooking step on screen, whose timer to start. Leave empty for it.")
    var step: SpoonjoyCookStepEntity?

    init() {}

    init(step: SpoonjoyCookStepEntity?) {
        self.step = step
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if let step, step.id != CookModeSessionCenter.shared.onScreenStep()?.entityID {
            return .result(dialog: "That step is no longer on screen.")
        }
        let message = try await CookModeSessionCenter.shared.perform(.startTimer)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct ReadCookStepIntent: AppIntent {
    static let title: LocalizedStringResource = "Read Current Step"
    static let description = IntentDescription("Read the step on screen in Spoonjoy cook mode aloud.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await CookModeSessionCenter.shared.perform(.readStep)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct ForkRecipeIntent: AppIntent {
    static let title: LocalizedStringResource = "Fork Recipe"
    static let description = IntentDescription("Create a Spoonjoy variation of a recipe.")

    @Parameter(title: "Recipe", description: "The recipe to make your own variation of, by its name.", requestValueDialog: "Which Spoonjoy recipe?")
    var recipe: SpoonjoyRecipeEntity

    @Parameter(title: "Title", description: "The title for your variation. Without one, it's the original title followed by \"my version\".")
    var titleOverride: String

    init() {
        recipe = SpoonjoyRecipeEntity()
        titleOverride = ""
    }

    init(recipe: SpoonjoyRecipeEntity, titleOverride: String = "") {
        self.recipe = recipe
        self.titleOverride = titleOverride
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let asked = try await SpoonjoyIntentStateWriter().captureIntentContext()
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().forkRecipe(recipe: recipe.descriptor, title: titleOverride, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.forkedRecipe(recipeTitle: recipe.descriptor.title, newTitle: titleOverride), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct SaveRecipeToCookbookIntent: AppIntent {
    static let title: LocalizedStringResource = "Save Recipe to Cookbook"
    static let description = IntentDescription("Save a Spoonjoy recipe to a cookbook.")

    @Parameter(title: "Recipe", description: "The recipe to save, by its name.", requestValueDialog: "Which Spoonjoy recipe?")
    var recipe: SpoonjoyRecipeEntity

    @Parameter(title: "Cookbook", description: "The cookbook to save it to, by its name.", requestValueDialog: "Which Spoonjoy cookbook?")
    var cookbook: SpoonjoyCookbookEntity

    init() {
        recipe = SpoonjoyRecipeEntity()
        cookbook = SpoonjoyCookbookEntity()
    }

    init(recipe: SpoonjoyRecipeEntity, cookbook: SpoonjoyCookbookEntity) {
        self.recipe = recipe
        self.cookbook = cookbook
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let asked = try await SpoonjoyIntentStateWriter().captureIntentContext()
            let currentChefID = asked.accountID
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().saveRecipeToCookbook(recipe: recipe.descriptor, cookbook: cookbook.descriptor, currentChefID: currentChefID, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.savedRecipeToCookbook(recipeTitle: recipe.descriptor.title, cookbookTitle: cookbook.descriptor.title), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct CreateCookbookIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Cookbook"
    static let description = IntentDescription("Create a Spoonjoy cookbook.")

    @Parameter(title: "Title", description: "The new cookbook's title.")
    var title: String

    init() {
        title = ""
    }

    init(title: String) {
        self.title = title
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let asked = try await SpoonjoyIntentStateWriter().captureIntentContext()
            let currentChefID = asked.accountID
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().createCookbook(title: title, currentChefID: currentChefID, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.createdCookbook(title: title), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct RenameCookbookIntent: AppIntent {
    static let title: LocalizedStringResource = "Rename Cookbook"
    static let description = IntentDescription("Rename one of your Spoonjoy cookbooks.")

    @Parameter(title: "Cookbook", description: "Your cookbook to rename, by its current name.", requestValueDialog: "Which Spoonjoy cookbook?")
    var cookbook: SpoonjoyCookbookEntity

    @Parameter(title: "Title", description: "The cookbook's new title.")
    var title: String

    init() {
        cookbook = SpoonjoyCookbookEntity()
        title = ""
    }

    init(cookbook: SpoonjoyCookbookEntity, title: String) {
        self.cookbook = cookbook
        self.title = title
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let asked = try await SpoonjoyIntentStateWriter().captureIntentContext()
            let currentChefID = asked.accountID
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().renameCookbook(cookbook: cookbook.descriptor, title: title, currentChefID: currentChefID, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.renamedCookbook(oldTitle: cookbook.descriptor.title, newTitle: title), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct DeleteCookbookIntent: AppIntent {
    static let title: LocalizedStringResource = "Delete Cookbook"
    static let description = IntentDescription("Delete one of your Spoonjoy cookbooks.")

    @Parameter(title: "Cookbook", description: "Your cookbook to delete, by its name.", requestValueDialog: "Which Spoonjoy cookbook?")
    var cookbook: SpoonjoyCookbookEntity

    init() {
        cookbook = SpoonjoyCookbookEntity()
    }

    init(cookbook: SpoonjoyCookbookEntity) {
        self.cookbook = cookbook
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let asker = try? await SpoonjoyIntentStateWriter().captureIntentContext()
        try await requestConfirmation()
        do {
            let asked = try await SpoonjoyIntentStateWriter().requireStillSignedIn(asker)
            let currentChefID = asked.accountID
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().deleteCookbook(cookbook: cookbook.descriptor, currentChefID: currentChefID, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.deletedCookbook(title: cookbook.descriptor.title), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct AddRecipeToCookbookIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Recipe to Cookbook"
    static let description = IntentDescription("Add a Spoonjoy recipe to one of your cookbooks.")

    @Parameter(title: "Recipe", description: "The recipe to add, by its name.", requestValueDialog: "Which Spoonjoy recipe?")
    var recipe: SpoonjoyRecipeEntity

    @Parameter(title: "Cookbook", description: "Your cookbook to add it to, by its name.", requestValueDialog: "Which Spoonjoy cookbook?")
    var cookbook: SpoonjoyCookbookEntity

    init() {
        recipe = SpoonjoyRecipeEntity()
        cookbook = SpoonjoyCookbookEntity()
    }

    init(recipe: SpoonjoyRecipeEntity, cookbook: SpoonjoyCookbookEntity) {
        self.recipe = recipe
        self.cookbook = cookbook
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let asked = try await SpoonjoyIntentStateWriter().captureIntentContext()
            let currentChefID = asked.accountID
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().addRecipeToCookbook(recipe: recipe.descriptor, cookbook: cookbook.descriptor, currentChefID: currentChefID, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.addedRecipeToCookbook(recipeTitle: recipe.descriptor.title, cookbookTitle: cookbook.descriptor.title), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct RemoveRecipeFromCookbookIntent: AppIntent {
    static let title: LocalizedStringResource = "Remove Recipe from Cookbook"
    static let description = IntentDescription("Remove a Spoonjoy recipe from a cookbook.")

    @Parameter(title: "Recipe", description: "The recipe to take out of the cookbook, by its name. The recipe itself is kept.", requestValueDialog: "Which Spoonjoy recipe?")
    var recipe: SpoonjoyRecipeEntity

    @Parameter(title: "Cookbook", description: "The cookbook to take it out of, by its name.", requestValueDialog: "Which Spoonjoy cookbook?")
    var cookbook: SpoonjoyCookbookEntity

    init() {
        recipe = SpoonjoyRecipeEntity()
        cookbook = SpoonjoyCookbookEntity()
    }

    init(recipe: SpoonjoyRecipeEntity, cookbook: SpoonjoyCookbookEntity) {
        self.recipe = recipe
        self.cookbook = cookbook
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let asker = try? await SpoonjoyIntentStateWriter().captureIntentContext()
        try await requestConfirmation()
        do {
            let asked = try await SpoonjoyIntentStateWriter().requireStillSignedIn(asker)
            let currentChefID = asked.accountID
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().removeRecipeFromCookbook(recipe: recipe.descriptor, cookbook: cookbook.descriptor, currentChefID: currentChefID, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.removedRecipeFromCookbook(recipeTitle: recipe.descriptor.title, cookbookTitle: cookbook.descriptor.title), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct DeleteRecipeIntent: AppIntent {
    static let title: LocalizedStringResource = "Delete Recipe"
    static let description = IntentDescription("Delete one of your Spoonjoy recipes.")

    @Parameter(title: "Recipe", description: "Your recipe to delete, by its name.", requestValueDialog: "Which Spoonjoy recipe?")
    var recipe: SpoonjoyRecipeEntity

    init() {
        recipe = SpoonjoyRecipeEntity()
    }

    init(recipe: SpoonjoyRecipeEntity) {
        self.recipe = recipe
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let asker = try? await SpoonjoyIntentStateWriter().captureIntentContext()
        try await requestConfirmation()
        do {
            let asked = try await SpoonjoyIntentStateWriter().requireStillSignedIn(asker)
            let currentChefID = asked.accountID
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().deleteRecipe(recipe: recipe.descriptor, currentChefID: currentChefID, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.deletedRecipe(title: recipe.descriptor.title), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

// AddShoppingListItemIntent, its input and its button are generated from Spoonjoy's one declaration of
// add_shopping_list_item (actions/spoonjoy.actions.mts, vendored from spoonjoy-v2) into actions/generated/OuroActions.swift.
// Here the app binds the one handler every door calls (Siri, Shortcuts, the shopping list's button) and what Siri says.
@available(iOS 27.0, macOS 27.0, *)
@MainActor
enum SpoonjoyAddShoppingListItemBinding {
    /// The sync result of the add just made, for the dialog that follows it in the same perform().
    private static var lastSync: NativeIntentSyncOutcome?

    static func bind() {
        AddShoppingListItemAction.perform = { input in
            lastSync = nil
            if let live = ShoppingLiveAdd.host {
                // The shopping list is on screen: add through its own view model and queue, so it updates in place.
                lastSync = try await live(input).intentSync
            } else {
                lastSync = try await addThroughIntentState(input)
            }
            return AddShoppingListItemOutput()
        }
        AddShoppingListItemAction.dialog = { input, result in
            switch result {
            case .success:
                let sync = lastSync ?? .pending
                lastSync = nil
                return IntentDialog(stringLiteral: NativeIntentDialog.confirmation(NativeIntentDialog.addedShoppingItem(name: input.name), sync: sync))
            case .failure(let error):
                guard let message = NativeIntentDialog.failureMessage(for: error) else { throw error }
                return IntentDialog(stringLiteral: message)
            }
        }
    }

    /// The add with the app's list off screen: queue it in the shared sync store, update the snapshot, donate, send it.
    private static func addThroughIntentState(_ input: AddShoppingListItemInput) async throws -> NativeIntentSyncOutcome {
        let writer = try SpoonjoyIntentStateWriter()
        let asked = try await writer.captureIntentContext()
        let createdAt = SpoonjoyIntentClock.timestamp()
        let action = try NativeIntentActionResolver().addShoppingListItem(
            name: input.name,
            quantity: input.quantity,
            unit: input.unit,
            createdAt: createdAt
        )
        let queued = try await writer.apply(action, savedAt: createdAt, as: asked)
        await SpoonjoyInteractionDonor().donateBestEffort(AddShoppingListItemIntent(input))
        return await writer.syncQueued(queued)
    }
}

extension ShoppingSurfaceMutationOutcome {
    /// The shopping list's outcome in the words Siri uses for an intent's sync.
    var intentSync: NativeIntentSyncOutcome {
        self == .synced ? .synced : .pending
    }
}

/// The on-screen shopping list's add, registered while the list shows, so every door's add updates it in place.
@MainActor
enum ShoppingLiveAdd {
    static var host: (@MainActor (AddShoppingListItemInput) async throws -> ShoppingSurfaceMutationOutcome)?
}

@available(iOS 27.0, macOS 27.0, *)
struct SetShoppingListItemCheckedIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Shopping Item Checked"
    static let description = IntentDescription("Check or uncheck a Spoonjoy shopping-list item.")

    @Parameter(title: "Shopping Item", description: "The shopping-list item to check or uncheck, by its name.", requestValueDialog: "Which Spoonjoy shopping item?")
    var item: SpoonjoyShoppingItemEntity

    @Parameter(title: "Checked", description: "On to check the item off as bought; off to put it back on the list.")
    var checked: Bool

    init() {
        item = SpoonjoyShoppingItemEntity()
        checked = true
    }

    init(item: SpoonjoyShoppingItemEntity, checked: Bool) {
        self.item = item
        self.checked = checked
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let asked = try await SpoonjoyIntentStateWriter().captureIntentContext()
            let createdAt = SpoonjoyIntentClock.timestamp()
            let itemID = try item.resolvedShoppingItemID()
            let action = try NativeIntentActionResolver().setShoppingListItemChecked(
                itemID: itemID,
                checked: checked,
                createdAt: createdAt
            )
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.setShoppingItemChecked(title: item.descriptor.title, checked: checked), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct RemoveShoppingListItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Remove Shopping Item"
    static let description = IntentDescription("Remove an item from the Spoonjoy shopping list.")

    @Parameter(title: "Shopping Item", description: "The shopping-list item to remove, by its name.", requestValueDialog: "Which Spoonjoy shopping item?")
    var item: SpoonjoyShoppingItemEntity

    init() {
        item = SpoonjoyShoppingItemEntity()
    }

    init(item: SpoonjoyShoppingItemEntity) {
        self.item = item
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let asker = try? await SpoonjoyIntentStateWriter().captureIntentContext()
        try await requestConfirmation()
        do {
            let asked = try await SpoonjoyIntentStateWriter().requireStillSignedIn(asker)
            let createdAt = SpoonjoyIntentClock.timestamp()
            let itemID = try item.resolvedShoppingItemID()
            let action = try NativeIntentActionResolver().removeShoppingListItem(
                itemID: itemID,
                createdAt: createdAt
            )
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.removedShoppingItem(title: item.descriptor.title), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct AddRecipeIngredientsToShoppingListIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Recipe Ingredients"
    static let description = IntentDescription("Add a Spoonjoy recipe's ingredients to the shopping list.")

    @Parameter(title: "Recipe", description: "The recipe whose ingredients to add, by its name.", requestValueDialog: "Which Spoonjoy recipe?")
    var recipe: SpoonjoyRecipeEntity

    @Parameter(title: "Scale Factor", description: "How many times the recipe to shop for: 1 for as written, 2 to double it, 0.5 to halve it.")
    var scaleFactor: Double

    init() {
        recipe = SpoonjoyRecipeEntity()
        scaleFactor = 1
    }

    init(recipe: SpoonjoyRecipeEntity, scaleFactor: Double = 1) {
        self.recipe = recipe
        self.scaleFactor = scaleFactor
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let asked = try await SpoonjoyIntentStateWriter().captureIntentContext()
            let createdAt = SpoonjoyIntentClock.timestamp()
            let recipeID = try recipe.resolvedRecipeID()
            let action = try NativeIntentActionResolver().addRecipeIngredientsToShoppingList(
                recipeID: recipeID,
                scaleFactor: scaleFactor,
                createdAt: createdAt
            )
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.addedRecipeIngredients(recipeTitle: recipe.descriptor.title), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
enum SpoonjoyMealOption: String, AppEnum {
    case breakfast
    case lunch
    case dinner
    case side
    case snack
    case drink
    case dessert

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Meal")
    static let caseDisplayRepresentations: [SpoonjoyMealOption: DisplayRepresentation] = [
        .breakfast: "Breakfast",
        .lunch: "Lunch",
        .dinner: "Dinner",
        .side: "Side",
        .snack: "Snack",
        .drink: "Drink",
        .dessert: "Dessert"
    ]

    var mealType: MealType {
        switch self {
        case .breakfast: .breakfast
        case .lunch: .lunch
        case .dinner: .dinner
        case .side: .side
        case .snack: .snack
        case .drink: .drink
        case .dessert: .dessert
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
enum SpoonjoyPlanWeekOption: String, AppEnum {
    case thisWeek
    case nextWeek

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Week")
    static let caseDisplayRepresentations: [SpoonjoyPlanWeekOption: DisplayRepresentation] = [
        .thisWeek: "This Week",
        .nextWeek: "Next Week"
    ]

    var day: MealPlanDay {
        self == .thisWeek ? .current : MealPlanDay.current.adding(days: 7)
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct ReadMealPlanIntent: AppIntent {
    static let title: LocalizedStringResource = "Read Meal Plan"
    static let description = IntentDescription("Read what you planned to eat on a day.")

    @Parameter(title: "Day", description: "The day to read. Leave empty for today.", kind: .date)
    var day: Date?

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        do {
            let day = day.map { MealPlanDay($0, in: .current) } ?? .current
            let plan = try await SpoonjoyIntentStateWriter().mealPlan(of: day)
            let message = try NativeIntentDialog.plannedMeals(on: day, in: plan)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            return .result(value: message, dialog: IntentDialog(stringLiteral: message))
        } catch {
            // An error, never the action's text: a shortcut would pass that on as the plan.
            throw MealPlanReadFailure(error) ?? error
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct PlanRecipeIntent: AppIntent {
    static let title: LocalizedStringResource = "Plan Recipe"
    static let description = IntentDescription("Plan a Spoonjoy recipe for a meal on a day.")

    @Parameter(title: "Recipe", description: "The recipe to plan, by its name.", requestValueDialog: "Which Spoonjoy recipe?")
    var recipe: SpoonjoyRecipeEntity

    @Parameter(title: "Day", description: "The day to plan it for.", kind: .date, requestValueDialog: "Which day?")
    var day: Date

    @Parameter(title: "Meal", description: "The meal to plan it for. It's dinner unless you say otherwise.", default: .dinner)
    var meal: SpoonjoyMealOption

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let createdAt = SpoonjoyIntentClock.timestamp()
            let day = MealPlanDay(day, in: .current)
            let (descriptor, mealType) = (recipe.descriptor, meal.mealType)
            let plan = try await SpoonjoyIntentStateWriter().mealPlan(of: day)
            let step = try await SpoonjoyIntentStateWriter().changeMealPlan(plan, on: day) {
                try NativeIntentActionResolver().planRecipe(recipe: descriptor, on: day, mealType, in: $0, createdAt: createdAt)
            }
            let sent = try await SpoonjoyIntentOutcome.sent(step)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            guard let sent else {
                return .result(dialog: IntentDialog(stringLiteral: NativeIntentDialog.alreadyPlannedRecipe(recipeTitle: descriptor.title, on: day, mealType, in: plan)))
            }
            return .result(dialog: IntentDialog(stringLiteral: NativeIntentDialog.plannedRecipe(
                recipeTitle: descriptor.title, on: day, mealType, in: plan, wasWaiting: sent.wasWaiting, sync: sent.sync
            )))
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct ShopForWeekIntent: AppIntent {
    static let title: LocalizedStringResource = "Shop for the Week"
    static let description = IntentDescription("Add the ingredients for the meals you planned to the Spoonjoy shopping list. This week's start from today.")

    @Parameter(title: "Week", description: "The week to shop for: this one, from today on, or the next.", default: .thisWeek)
    var week: SpoonjoyPlanWeekOption

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let createdAt = SpoonjoyIntentClock.timestamp()
            let day = week.day
            let plan = try await SpoonjoyIntentStateWriter().mealPlan(of: day)
            let step = try await SpoonjoyIntentStateWriter().changeMealPlan(plan, on: day) {
                try NativeIntentActionResolver().shopForWeek($0, createdAt: createdAt)
            }
            let sent = try await SpoonjoyIntentOutcome.sent(step)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            guard let sent else {
                return .result(dialog: IntentDialog(stringLiteral: NativeIntentDialog.nothingToShopFor(plan.week)))
            }
            return .result(dialog: IntentDialog(stringLiteral: NativeIntentDialog.shoppedForWeek(plan, wasWaiting: sent.wasWaiting, sync: sent.sync)))
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct ClearCompletedShoppingItemsIntent: AppIntent {
    static let title: LocalizedStringResource = "Clear Completed Shopping Items"
    static let description = IntentDescription("Remove completed items from the Spoonjoy shopping list.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let asker = try? await SpoonjoyIntentStateWriter().captureIntentContext()
        try await requestConfirmation()
        do {
            let asked = try await SpoonjoyIntentStateWriter().requireStillSignedIn(asker)
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = NativeIntentActionResolver().clearCompletedShoppingItems(createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.clearedCompletedShoppingItems, queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct ClearShoppingListIntent: AppIntent {
    static let title: LocalizedStringResource = "Clear Shopping List"
    static let description = IntentDescription("Remove all items from the Spoonjoy shopping list.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let asker = try? await SpoonjoyIntentStateWriter().captureIntentContext()
        try await requestConfirmation()
        do {
            let asked = try await SpoonjoyIntentStateWriter().requireStillSignedIn(asker)
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = NativeIntentActionResolver().clearShoppingList(createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.clearedShoppingList, queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct LogCookIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Cook"
    static let description = IntentDescription("Log a cook on a Spoonjoy recipe.")

    @Parameter(title: "Recipe", description: "The recipe you cooked, by its name.", requestValueDialog: "Which Spoonjoy recipe did you cook?")
    var recipe: SpoonjoyRecipeEntity

    @Parameter(title: "Note", description: "How it went, in your words. Give this, Next Time, or both.")
    var note: String?

    @Parameter(title: "Next Time", description: "What to change next time you cook it. Give this, Note, or both.")
    var nextTime: String?

    @Parameter(title: "Cooked At", description: "When you cooked it, as an ISO 8601 date and time such as 2026-11-04T18:30:00Z. Leave empty for now.")
    var cookedAt: String?

    init() {
        recipe = SpoonjoyRecipeEntity()
        note = nil
        nextTime = nil
        cookedAt = nil
    }

    init(recipe: SpoonjoyRecipeEntity, note: String? = nil, nextTime: String? = nil, cookedAt: String? = nil) {
        self.recipe = recipe
        self.note = note
        self.nextTime = nextTime
        self.cookedAt = cookedAt
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let asked = try await SpoonjoyIntentStateWriter().captureIntentContext()
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().logCook(recipe: recipe.descriptor, note: note, nextTime: nextTime, cookedAt: cookedAt, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            if case .nativeMutation(let change, _, _) = action {
                await CookModeSessionCenter.shared.changeMade(change, by: asked.accountID)
            }
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.loggedCook(recipeTitle: recipe.descriptor.title), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct EditCookLogIntent: AppIntent {
    static let title: LocalizedStringResource = "Edit Cook Log"
    static let description = IntentDescription("Edit one of your Spoonjoy cook logs.")

    @Parameter(title: "Cook Log", description: "Your cook log to edit, by its recipe and date.", requestValueDialog: "Which Spoonjoy cook log?")
    var spoon: SpoonjoySpoonEntity

    @Parameter(title: "Note", description: "The new note on how it went. Leave empty to keep the current one.")
    var note: String?

    @Parameter(title: "Next Time", description: "The new note on what to change next time. Leave empty to keep the current one.")
    var nextTime: String?

    @Parameter(title: "Cooked At", description: "When you cooked it, as an ISO 8601 date and time such as 2026-11-04T18:30:00Z. Leave empty to keep the current one.")
    var cookedAt: String?

    init() {
        spoon = SpoonjoySpoonEntity()
        note = nil
        nextTime = nil
        cookedAt = nil
    }

    init(spoon: SpoonjoySpoonEntity, note: String? = nil, nextTime: String? = nil, cookedAt: String? = nil) {
        self.spoon = spoon
        self.note = note
        self.nextTime = nextTime
        self.cookedAt = cookedAt
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let asker = try? await SpoonjoyIntentStateWriter().captureIntentContext()
        try await requestConfirmation()
        do {
            let asked = try await SpoonjoyIntentStateWriter().requireStillSignedIn(asker)
            let currentChefID = asked.accountID
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().editCookLog(spoon: spoon.descriptor, note: note, nextTime: nextTime, cookedAt: cookedAt, currentChefID: currentChefID, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.editedCookLog, queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct DeleteCookLogIntent: AppIntent {
    static let title: LocalizedStringResource = "Delete Cook Log"
    static let description = IntentDescription("Delete one of your Spoonjoy cook logs.")

    @Parameter(title: "Cook Log", description: "Your cook log to delete, by its recipe and date.", requestValueDialog: "Which Spoonjoy cook log?")
    var spoon: SpoonjoySpoonEntity

    init() {
        spoon = SpoonjoySpoonEntity()
    }

    init(spoon: SpoonjoySpoonEntity) {
        self.spoon = spoon
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let asker = try? await SpoonjoyIntentStateWriter().captureIntentContext()
        try await requestConfirmation()
        do {
            let asked = try await SpoonjoyIntentStateWriter().requireStillSignedIn(asker)
            let currentChefID = asked.accountID
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().deleteCookLog(spoon: spoon.descriptor, currentChefID: currentChefID, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.deletedCookLog, queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct CreateCoverFromSpoonIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Cover from Cook Log"
    static let description = IntentDescription("Use a Spoonjoy cook-log photo as a recipe cover.")

    @Parameter(title: "Recipe", description: "The recipe that gets the new cover, by its name.", requestValueDialog: "Which Spoonjoy recipe gets the cover?")
    var recipe: SpoonjoyRecipeEntity

    @Parameter(title: "Cook Log", description: "The cook log whose photo becomes the cover.", requestValueDialog: "Which Spoonjoy cook log has the photo?")
    var spoon: SpoonjoySpoonEntity

    @Parameter(title: "Activate", description: "On to show the new cover on the recipe straight away; off to keep it as a spare.")
    var activate: Bool

    @Parameter(title: "Generate Editorial", description: "On to have an AI service restyle the photo as an editorial cover, which sends it to that service; off to use the photo as it is.")
    var generateEditorial: Bool

    init() {
        recipe = SpoonjoyRecipeEntity()
        spoon = SpoonjoySpoonEntity()
        activate = true
        generateEditorial = false
    }

    init(recipe: SpoonjoyRecipeEntity, spoon: SpoonjoySpoonEntity, activate: Bool = true, generateEditorial: Bool = false) {
        self.recipe = recipe
        self.spoon = spoon
        self.activate = activate
        self.generateEditorial = generateEditorial
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let asker = try? await SpoonjoyIntentStateWriter().captureIntentContext()
        try await requestConfirmation()
        do {
            let asked = try await SpoonjoyIntentStateWriter().requireStillSignedIn(asker)
            if generateEditorial {
                try ThirdPartyAIConsentStore().requireConsent(for: .coverFromPhoto)
            }
            let currentChefID = asked.accountID
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().createCoverFromSpoon(recipe: recipe.descriptor, spoon: spoon.descriptor, activate: activate, generateEditorial: generateEditorial, currentChefID: currentChefID, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.createdCoverFromCookLog(recipeTitle: recipe.descriptor.title, activate: activate), queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct CaptureRecipeIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture Recipe"
    static let description = IntentDescription("Save a recipe URL or note into Spoonjoy capture drafts.")

    @Parameter(title: "Source", description: "A recipe's web address, or its text, to save as a draft for importing.", requestValueDialog: "What recipe URL or text should Spoonjoy capture?")
    var source: String

    init() {
        source = ""
    }

    init(source: String) {
        self.source = source
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let asked = try await SpoonjoyIntentStateWriter().captureIntentContext()
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().captureRecipe(
                source: source,
                createdAt: createdAt
            )
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.capturedRecipe, queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct SubmitCaptureImportIntent: AppIntent {
    static let title: LocalizedStringResource = "Submit Capture Import"
    static let description = IntentDescription("Queue a Spoonjoy capture draft for recipe import.")

    @Parameter(title: "Capture Draft", description: "The capture draft to import as a recipe.", requestValueDialog: "Which Spoonjoy capture draft should be imported?")
    var draft: SpoonjoyCaptureDraftEntity

    init() {
        draft = SpoonjoyCaptureDraftEntity()
    }

    init(draft: SpoonjoyCaptureDraftEntity) {
        self.draft = draft
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let asker = try? await SpoonjoyIntentStateWriter().captureIntentContext()
        try await requestConfirmation()
        do {
            let asked = try await SpoonjoyIntentStateWriter().requireStillSignedIn(asker)
            try ThirdPartyAIConsentStore().requireConsent(for: .recipeImport)
            let currentChefID = asked.accountID
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().submitCaptureImport(draft: draft.descriptor, currentChefID: currentChefID, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyIntentTelemetry.recordCompleted(action, intentName: "SubmitCaptureImportIntent", returnsValue: false)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.submittedCaptureImport, queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct OpenCaptureDraftIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Capture Draft"
    static let description = IntentDescription("Open a Spoonjoy capture draft.")

    @Parameter(title: "Capture Draft", description: "The capture draft to open.", requestValueDialog: "Which Spoonjoy capture draft should open?")
    var draft: SpoonjoyCaptureDraftEntity

    init() {
        draft = SpoonjoyCaptureDraftEntity()
    }

    init(draft: SpoonjoyCaptureDraftEntity) {
        self.draft = draft
    }

    func perform() async throws -> some IntentResult {
        let action = try NativeIntentActionResolver().openCaptureDraft(draft: draft.descriptor)
        await SpoonjoyInteractionDonor().donateBestEffort(self)

        return .result(opensIntent: OpenURLIntent(action.url), dialog: "Opening capture draft in Spoonjoy")
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct DiscardCaptureDraftIntent: AppIntent {
    static let title: LocalizedStringResource = "Discard Capture Draft"
    static let description = IntentDescription("Discard a Spoonjoy capture draft and cancel its pending import.")

    @Parameter(title: "Capture Draft", description: "The capture draft to throw away.", requestValueDialog: "Which Spoonjoy capture draft should be discarded?")
    var draft: SpoonjoyCaptureDraftEntity

    init() {
        draft = SpoonjoyCaptureDraftEntity()
    }

    init(draft: SpoonjoyCaptureDraftEntity) {
        self.draft = draft
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let asker = try? await SpoonjoyIntentStateWriter().captureIntentContext()
        try await requestConfirmation()
        do {
            let asked = try await SpoonjoyIntentStateWriter().requireStillSignedIn(asker)
            let currentChefID = asked.accountID
            let createdAt = SpoonjoyIntentClock.timestamp()
            let action = try NativeIntentActionResolver().discardCaptureDraft(draft: draft.descriptor, currentChefID: currentChefID, createdAt: createdAt)
            let queued = try await SpoonjoyIntentStateWriter().apply(action, savedAt: createdAt, as: asked)
            await SpoonjoyInteractionDonor().donateBestEffort(self)
            let dialog = await SpoonjoyIntentOutcome.finished(NativeIntentDialog.discardedCaptureDraft, queued: queued)
            return .result(dialog: dialog)
        } catch {
            return .result(dialog: try SpoonjoyIntentOutcome.failed(error))
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct SpoonjoyAppShortcuts: AppShortcutsProvider {
    // What a cook says with flour on their hands. Every phrase names the app, as Siri requires, and only recipes (an
    // entity Siri can list) ride inside a phrase; shopping items and capture sources are free text, which a phrase
    // can't carry, so Siri asks for them. The recipe phrases follow the kitchen's recipes because the app calls
    // updateAppShortcutParameters() each time it indexes them. config/app-shortcuts.json lists every phrase, and CI
    // holds the built app's metadata to it.
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenRecipeIntent(),
            phrases: [
                "Open a recipe in \(.applicationName)",
                "Show my recipe in \(.applicationName)",
                "Open \(\.$recipe) in \(.applicationName)",
                "Show me \(\.$recipe) in \(.applicationName)"
            ],
            shortTitle: "Open Recipe",
            systemImageName: "book"
        )
        AppShortcut(
            intent: SearchSpoonjoyIntent(),
            phrases: [
                "Search \(.applicationName)",
                "Find something in \(.applicationName)",
                "Find a recipe in \(.applicationName)"
            ],
            shortTitle: "Search Spoonjoy",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: StartCookModeIntent(),
            phrases: [
                "Start cooking in \(.applicationName)",
                "Cook with \(.applicationName)",
                "Let's cook with \(.applicationName)",
                "Cook \(\.$recipe) with \(.applicationName)",
                "Start cooking \(\.$recipe) in \(.applicationName)",
                "Let's make \(\.$recipe) with \(.applicationName)"
            ],
            shortTitle: "Start Cooking",
            systemImageName: "fork.knife"
        )
        AppShortcut(
            intent: ContinueCookModeIntent(),
            phrases: [
                "Continue cooking in \(.applicationName)",
                "Resume cooking with \(.applicationName)",
                "Keep cooking \(\.$recipe) in \(.applicationName)"
            ],
            shortTitle: "Continue Cooking",
            systemImageName: "play.circle"
        )
        AppShortcut(
            intent: NextCookStepIntent(),
            phrases: [
                "Next step in \(.applicationName)",
                "What is the next step in \(.applicationName)",
                "What's next in \(.applicationName)",
                "\(.applicationName) next step"
            ],
            shortTitle: "Next Step",
            systemImageName: "forward.fill"
        )
        AppShortcut(
            intent: PreviousCookStepIntent(),
            phrases: [
                "Previous step in \(.applicationName)",
                "Go back a step in \(.applicationName)",
                "\(.applicationName) go back"
            ],
            shortTitle: "Previous Step",
            systemImageName: "backward.fill"
        )
        AppShortcut(
            intent: StartCookStepTimerIntent(),
            phrases: [
                "Start the step timer in \(.applicationName)",
                "Start this timer in \(.applicationName)",
                "Set the timer in \(.applicationName)"
            ],
            shortTitle: "Start Step Timer",
            systemImageName: "timer"
        )
        AppShortcut(
            intent: ReadCookStepIntent(),
            phrases: [
                "Read the step in \(.applicationName)",
                "Read this step from \(.applicationName)",
                "What's this step in \(.applicationName)",
                "\(.applicationName) say that again"
            ],
            shortTitle: "Read Step",
            systemImageName: "text.bubble"
        )
        AppShortcut(
            intent: AddShoppingListItemIntent(),
            phrases: [
                "Add an item in \(.applicationName)",
                "Add to my \(.applicationName) shopping list",
                "Add to my \(.applicationName) list"
            ],
            shortTitle: "Add Shopping Item",
            systemImageName: "cart.badge.plus"
        )
        AppShortcut(
            intent: CaptureRecipeIntent(),
            phrases: [
                "Capture a recipe in \(.applicationName)",
                "Save a recipe to \(.applicationName)"
            ],
            shortTitle: "Capture Recipe",
            systemImageName: "square.and.arrow.down"
        )
    }
}

@available(iOS 27.0, macOS 27.0, *)
private enum SpoonjoyIntentShortcutBudget {
    static let appShortcutLimit = 10

    static var shortcutsLibraryOnlyIntentNames: [String] {
        [
            String(describing: OpenCookbookIntent()),
            String(describing: ShareRecipeIntent()),
            String(describing: ShareCookbookIntent()),
            String(describing: ShareShoppingListIntent()),
            String(describing: OpenProfileIntent()),
            String(describing: OpenSettingsIntent()),
            String(describing: ReadNotificationPreferencesIntent()),
            String(describing: UpdateNotificationPreferencesIntent()),
            String(describing: OpenNotificationAPNsStatusIntent()),
            String(describing: UpdateProfileDisplayIntent()),
            String(describing: UpdateProfilePhotoIntent()),
            String(describing: RemoveProfilePhotoIntent()),
            String(describing: OpenAPITokensIntent()),
            String(describing: CreateAPITokenIntent()),
            String(describing: RevokeAPITokenIntent()),
            String(describing: OpenAccountConnectionsIntent()),
            String(describing: DisconnectAccountConnectionIntent()),
            String(describing: OpenPasskeysIntent()),
            String(describing: OpenPasswordIntent()),
            String(describing: LinkProviderIntent()),
            String(describing: LogoutIntent()),
            String(describing: RevokeCurrentSessionIntent()),
            String(describing: SetShoppingListItemCheckedIntent()),
            String(describing: RemoveShoppingListItemIntent()),
            String(describing: AddRecipeIngredientsToShoppingListIntent()),
            String(describing: ReadMealPlanIntent()),
            String(describing: PlanRecipeIntent()),
            String(describing: ShopForWeekIntent()),
            String(describing: ClearCompletedShoppingItemsIntent()),
            String(describing: ClearShoppingListIntent()),
            String(describing: ForkRecipeIntent()),
            String(describing: CreateCookbookIntent()),
            String(describing: RenameCookbookIntent()),
            String(describing: DeleteCookbookIntent()),
            String(describing: AddRecipeToCookbookIntent()),
            String(describing: SaveRecipeToCookbookIntent()),
            String(describing: RemoveRecipeFromCookbookIntent()),
            String(describing: DeleteRecipeIntent()),
            String(describing: LogCookIntent()),
            String(describing: EditCookLogIntent()),
            String(describing: DeleteCookLogIntent()),
            String(describing: CreateCoverFromSpoonIntent()),
            String(describing: SubmitCaptureImportIntent()),
            String(describing: OpenCaptureDraftIntent()),
            String(describing: DiscardCaptureDraftIntent())
        ]
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct SpoonjoyInteractionDonor {
    func donate(_ intent: some AppIntent) async throws {
        _ = try await IntentDonationManager.shared.donate(intent: intent)
    }

    func donateBestEffort(_ intent: some AppIntent) async {
        do {
            try await donate(intent)
        } catch {
            return
        }
    }

    func deleteDonations(matching entityIdentifier: EntityIdentifier) async throws {
        try await IntentDonationManager.shared.deleteDonations(matching: IntentDonationMatchingPredicate.entityIdentifier(entityIdentifier))
    }

    func deleteDonations<Intent: AppIntent>(matching intentType: Intent.Type) async throws {
        try await IntentDonationManager.shared.deleteDonations(matching: IntentDonationMatchingPredicate.intentType(intentType))
    }
}

@available(iOS 27.0, macOS 27.0, *)
struct SpoonjoyIntentTelemetry {
    static func recordCompleted(_ action: NativeIntentAction, intentName: String, returnsValue: Bool) async {
        await record(action.telemetryDescriptor(intentName: intentName, returnsValue: returnsValue))
    }

    static func recordCompleted(_ share: NativeIntentShareValue, intentName: String, returnsValue: Bool) async {
        await record(share.telemetryDescriptor(intentName: intentName, returnsValue: returnsValue))
    }

    static func recordFailed(_ error: Error, intentName: String) async {
        await record(NativeIntentTelemetryDescriptor.failed(intentName: intentName, error: error))
    }

    /// Sends the event without making Siri wait for it: renewing the sign-in and sending can outlast Siri's deadline.
    private static func record(_ descriptor: NativeIntentTelemetryDescriptor) async {
        let sending = Task {
            await send(descriptor)
        }
        await AppLeavingForegroundWork.finish(sending, named: "Send Siri telemetry")
    }

    private static func send(_ descriptor: NativeIntentTelemetryDescriptor) async {
        // With the switch off, don't even renew the sign-in for an event that won't go.
        guard UsageReportsSwitch().isOn else {
            return
        }
        do {
            let refresher = SpoonjoyIntentAPIRefresher(vault: SpoonjoyAppTokenVault.current())
            let configuration = try await refresher.validConfiguration()
            await NativeTelemetrySender(transport: URLSessionAPITransport(authenticationRefresher: refresher)).send(
                descriptor.telemetryEvent(environment: "production", metadata: metadata()),
                configuration: configuration
            )
        } catch {
            return
        }
    }

    private static func metadata() -> NativeTelemetryAppMetadata {
        let info = Bundle.main.infoDictionary
        return NativeTelemetryAppMetadata(
            platform: platform(),
            appVersion: nonblankInfoString(info?["CFBundleShortVersionString"]) ?? "0.0.0",
            buildNumber: nonblankInfoString(info?["CFBundleVersion"]) ?? "0",
            installID: NativeInstallID.current()
        )
    }

    private static func platform() -> String {
        #if os(iOS)
        "ios"
        #elseif os(macOS)
        "macos"
        #else
        "unknown"
        #endif
    }

    private static func nonblankInfoString(_ value: Any?) -> String? {
        guard let string = value as? String else {
            return nil
        }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private enum SpoonjoyIntentClock {
    static func timestamp(date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

@available(iOS 27.0, macOS 27.0, *)
private enum SpoonjoyIntentConnectivityProbe {
    static func settingsSurfaceConnectivity() async -> SettingsSurfaceConnectivity {
        var request = URLRequest(url: SpoonjoyAppServer.configuration().baseURL)
        request.httpMethod = "HEAD"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 3

        do {
            _ = try await URLSession.shared.data(for: request)
            return .online
        } catch let error as URLError where spoonjoyIntentIsOffline(error.code) {
            return .offline
        } catch {
            return .online
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
private struct SpoonjoyIntentAPIRefresher: APIAuthenticationRefresher {
    private let refreshCoordinator: RefreshCoordinator
    private let baseURL: URL

    init(vault: any TokenVault, baseURL: URL = SpoonjoyAppServer.configuration().baseURL) {
        self.baseURL = baseURL
        // The same origin rule and refresh lock as the app's sync: a session another server issued is never sent
        // here, and an intent never refreshes the token the app is refreshing at the same moment.
        self.refreshCoordinator = RefreshCoordinator(
            vault: vault,
            refresh: { clientID, refreshToken in
                try await SpoonjoyIntentOAuthSupport.sendDecoded(
                    OAuthRequests.refreshToken(clientID: clientID, refreshToken: refreshToken),
                    configuration: APIClientConfiguration(baseURL: baseURL)
                )
            },
            serverBaseURL: baseURL,
            isChosenServer: { SpoonjoyAppServer.configuration().baseURL == baseURL },
            refreshLock: .keychain,
            // Siri can answer before the refresh ends, and iOS may then suspend the app before the new token is stored.
            keepRunning: { refresh in
                Task { @MainActor in AppLeavingForegroundWork.finish(refresh, named: "Renew sign-in") }
            }
        )
    }

    func signOut(_ context: NativeIntentAccountContext, revoking: Bool) async throws {
        try await context.signOut(using: refreshCoordinator) { [baseURL] session in
            guard revoking else {
                return
            }
            // Best-effort: signing out must clear this device even when the revoke fails.
            _ = try? await SpoonjoyIntentOAuthSupport.send(
                OAuthRequests.revoke(refreshToken: session.refreshToken, clientID: session.clientID),
                configuration: APIClientConfiguration(baseURL: baseURL)
            )
        }
    }

    func validConfiguration() async throws -> APIClientConfiguration {
        APIClientConfiguration(baseURL: baseURL, session: try await refreshCoordinator.validSession(at: Date()))
    }

    func validConfiguration(for context: NativeIntentAccountContext) async throws -> APIClientConfiguration {
        try context.configuration(baseURL: baseURL, for: try await refreshCoordinator.validSession(at: Date()))
    }

    func refreshedConfiguration(
        after _: APIError,
        configuration: APIClientConfiguration
    ) async throws -> APIClientConfiguration {
        let session = try await refreshCoordinator.sessionAfterRejecting(
            accessToken: configuration.bearerToken,
            of: configuration.cook,
            at: Date()
        )
        return try configuration.renewed(by: session)
    }
}

@available(iOS 27.0, macOS 27.0, *)
private enum SpoonjoyIntentOAuthSupport {
    static func sendDecoded<Value: Decodable & Equatable>(
        _ builder: APIRequestBuilder,
        configuration: APIClientConfiguration
    ) async throws -> Value {
        let data = try await send(builder, configuration: configuration)
        if let envelope = try? APIEnvelope<Value>.decode(data) {
            return envelope.data
        }

        return try JSONDecoder().decode(Value.self, from: data)
    }

    static func send(_ builder: APIRequestBuilder, configuration: APIClientConfiguration) async throws -> Data {
        let request = try builder.urlRequest(configuration: configuration)
        guard let url = url(from: request.url, queryItems: request.queryItems) else {
            throw spoonjoyIntentInvalidRequestURL()
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.timeoutInterval = request.timeoutInterval
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.body
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }

        let response: (data: Data, urlResponse: URLResponse)
        do {
            response = try await URLSession.shared.data(for: urlRequest)
        } catch let error as URLError where spoonjoyIntentIsOffline(error.code) {
            throw APITransportError(
                kind: .offline,
                requestID: nil,
                statusCode: nil,
                apiError: nil,
                retryDecision: .retrySameRequest(afterSeconds: 1)
            )
        } catch {
            throw error
        }

        guard let httpResponse = response.urlResponse as? HTTPURLResponse else {
            throw APITransportError(
                kind: .nonHTTPResponse,
                requestID: nil,
                statusCode: nil,
                apiError: nil,
                retryDecision: .doNotRetry
            )
        }

        guard 200...299 ~= httpResponse.statusCode else {
            let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
            if let oauthError = OAuthErrorResponse.transportError(
                statusCode: httpResponse.statusCode,
                isJSON: contentType.contains("json"),
                data: response.data,
                requestID: httpResponse.value(forHTTPHeaderField: "X-Request-ID"),
                retryAfterSeconds: nil
            ) {
                throw oauthError
            }
            throw APITransportError(
                kind: .apiError,
                requestID: httpResponse.value(forHTTPHeaderField: "X-Request-ID"),
                statusCode: httpResponse.statusCode,
                apiError: nil,
                retryDecision: .doNotRetry
            )
        }

        return response.data
    }

    private static func url(from requestURL: APIRequestURL, queryItems: [URLQueryItem]) -> URL? {
        guard var components = URLComponents(url: requestURL.baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.path = requestURL.path
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url
    }

}

@available(iOS 27.0, macOS 27.0, *)
private enum SpoonjoyIntentSettingsActionStatus {
    case completed
    case queued

    func dialogMessage(completed: String, queued: String) -> IntentDialog {
        switch self {
        case .completed:
            IntentDialog(stringLiteral: completed)
        case .queued:
            IntentDialog(stringLiteral: queued)
        }
    }
}

@available(iOS 27.0, macOS 27.0, *)
private struct SpoonjoyIntentSettingsActionExecution {
    let outcome: SettingsActionOutcome?
    let status: SpoonjoyIntentSettingsActionStatus
}

@available(iOS 27.0, macOS 27.0, *)
private struct SpoonjoyIntentSettingsRequestExecution {
    let outcome: SettingsActionOutcome?
    let queued: Bool
}

private func spoonjoyIntentInvalidRequestURL() -> APITransportError {
    APITransportError(
        kind: .invalidRequestURL,
        requestID: nil,
        statusCode: nil,
        apiError: nil,
        retryDecision: .doNotRetry
    )
}

private func spoonjoyIntentIsOffline(_ code: URLError.Code) -> Bool {
    switch code {
    case .notConnectedToInternet,
         .networkConnectionLost,
         .cannotFindHost,
         .cannotConnectToHost,
         .timedOut,
         .internationalRoamingOff,
         .callIsActive,
         .dataNotAllowed:
        true
    default:
        false
    }
}

/// How a write intent finishes in place: it sends what it queued and says what happened, or says why it failed.
@available(iOS 27.0, macOS 27.0, *)
private enum SpoonjoyIntentOutcome {
    static func finished(_ message: String, queued clientMutationIDs: [String]) async -> IntentDialog {
        let sync: NativeIntentSyncOutcome
        if let stateWriter = try? SpoonjoyIntentStateWriter() {
            sync = await stateWriter.syncQueued(clientMutationIDs)
        } else {
            sync = .pending
        }
        return IntentDialog(stringLiteral: NativeIntentDialog.confirmation(message, sync: sync))
    }

    /// Sends the change to the meal plan just queued, or the one still waiting from before. Nil when there is nothing to
    /// change.
    static func sent(_ step: MealPlanIntentStep) async throws -> (wasWaiting: Bool, sync: NativeIntentSyncOutcome)? {
        let writer = try SpoonjoyIntentStateWriter()
        switch step {
        case .queue(let queued):
            return (false, await writer.syncQueued([queued.clientMutationID]))
        case .send(let waiting):
            return (true, await writer.syncQueued(waiting))
        case .nothing:
            return nil
        }
    }

    /// The dialog for a failed write. A cancelled intent ends without one.
    static func failed(_ error: any Error) throws -> IntentDialog {
        guard let message = NativeIntentDialog.failureMessage(for: error) else {
            throw error
        }
        return IntentDialog(stringLiteral: message)
    }
}

@available(iOS 27.0, macOS 27.0, *)
private struct SpoonjoyIntentStateWriter {
    private let store: NativeAppStateStore
    private let syncStore: any NativeSyncStore
    private let cacheStore: NativeDurableCacheStore
    private let authVault: (any TokenVault)?
    private let connectivityProbe: (@Sendable () async -> SettingsSurfaceConnectivity)?

    init(
        fileURL: URL = NativeAppStateLocation.defaultFileURL(),
        syncStore: (any NativeSyncStore)? = nil,
        cacheStore: NativeDurableCacheStore? = nil,
        authVault: (any TokenVault)? = SpoonjoyAppTokenVault.current(),
        connectivityProbe: (@Sendable () async -> SettingsSurfaceConnectivity)? = nil
    ) throws {
        store = NativeAppStateStore(fileURL: fileURL)
        self.authVault = authVault
        self.connectivityProbe = connectivityProbe
        let appDirectory = fileURL.deletingLastPathComponent()
        self.cacheStore = cacheStore ?? NativeDurableCacheStore(
            fileURL: appDirectory.appendingPathComponent("native-durable-cache.json")
        )
        if let syncStore {
            self.syncStore = syncStore
        } else {
            self.syncStore = NativeProcessSyncStore.shared(appDirectory: appDirectory)
        }
    }

    /// Queues `action` for the cook who asked and updates what this device shows them. Returns the client mutation IDs
    /// it queued, so the intent can send them right away.
    @discardableResult
    func apply(_ action: NativeIntentAction, savedAt: String, as asked: NativeIntentAccountContext) async throws -> [String] {
        switch action {
        case .addShoppingListItem(let mutation, _, _):
            let nativeMutation = try NativeQueuedMutation.intentMutation(from: mutation)
            try await asked.append(nativeMutation, to: syncStore, signedInTo: vault())
            try await applyShoppingMutation(nativeMutation, savedAt: savedAt, context: asked, legacyQueuedMutation: mutation)
            return [nativeMutation.clientMutationID]
        case .nativeMutation(let mutation, _, _):
            let appliedMutation: NativeQueuedMutation
            if mutation.queueableKind == .recipeImportSubmit {
                appliedMutation = try await appendNativeMutationIfNeeded(mutation, context: asked)
            } else {
                try await asked.append(mutation, to: syncStore, signedInTo: vault())
                appliedMutation = mutation
            }
            try await applyNativeMutation(appliedMutation, savedAt: savedAt, context: asked)
            return [appliedMutation.clientMutationID]
        case .settingsAction(let plan, let route, let url):
            try await performSettingsAction(NativeIntentSettingsAction(plan: plan, route: route, url: url), context: asked)
            return []
        case .shoppingMutation(let mutation, _, _):
            try await asked.append(mutation, to: syncStore, signedInTo: vault())
            try await applyShoppingMutation(mutation, savedAt: savedAt, context: asked)
            return [mutation.clientMutationID]
        case .captureDraftDiscard(let mutation, let draftID, let draftImportSource, _, _):
            try await discardMatchingCaptureImportMutations(draftImportSource: draftImportSource, context: asked)
            let queuedDiscard = try await appendNativeMutationIfNeeded(mutation, context: asked)
            try await updateSnapshot(for: asked, savedAt: savedAt) { snapshot in
                snapshot.discardingCaptureDraft(id: draftID, savedAt: savedAt)
            }
            await purgeCaptureDraftEntitySurfaces(draftID: draftID, scope: (asked.accountID, asked.environment))
            return [queuedDiscard.clientMutationID]
        case .captureDraft(let draft, _, _):
            let draftCreate = NativeQueuedMutation.captureDraftCreate(
                draftID: draft.id,
                source: .text(draft.rawText),
                clientMutationID: "intent-\(draft.id)",
                createdAt: savedAt
            )
            try await asked.append(draftCreate, to: syncStore, signedInTo: vault())
            try await updateSnapshot(for: asked, savedAt: savedAt) { snapshot in
                snapshot.updatingCaptureDraft(draft, savedAt: savedAt)
            }
            return [draftCreate.clientMutationID]
        case .openRoute:
            return []
        }
    }

    /// Sends `clientMutationIDs` with the same sync engine and shared store the app uses. An edit that cannot be sent
    /// now stays queued, and the app sends it on its next sync.
    func syncQueued(_ clientMutationIDs: [String]) async -> NativeIntentSyncOutcome {
        guard let authVault, let scope = try? await currentIntentScope() else {
            return .pending
        }
        guard let context = NativeIntentAccountContext(accountID: scope.accountID, environment: scope.environment) else {
            return .pending
        }
        let refresher = SpoonjoyIntentAPIRefresher(vault: authVault)
        let engine = NativeSyncEngine(
            store: syncStore,
            transport: URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(authenticationRefresher: refresher))
        )
        let executionScope = NativeSyncExecutionScope(
            expectedAccountID: scope.accountID, environment: scope.environment,
            holdsNewMeals: (try? await syncStore.loadSnapshot())?.holdsNewMeals ?? false
        )
        return await NativeIntentWriteSync.drain(clientMutationIDs: clientMutationIDs) {
            try await engine.bootstrapAndDrain(
                configuration: try await refresher.validConfiguration(for: context),
                trigger: .foreground,
                scope: executionScope
            )
        }
    }

    /// The week `day` is in, as the Plan page would show it.
    func mealPlan(of day: MealPlanDay) async throws -> MealPlanIntentPlan {
        let (reader, refresher, context) = try await mealPlanReader()
        return try await reader.plan(of: day, today: .current) {
            try await refresher.validConfiguration(for: context)
        }
    }

    func captureIntentContext() async throws -> NativeIntentAccountContext {
        let scope = try await currentIntentScope()
        guard let context = NativeIntentAccountContext(accountID: scope.accountID, environment: scope.environment) else {
            throw NativeIntentActionError.authRequired
        }
        return context
    }

    /// Refuses once the cook who asked, captured before a confirmation, has gone. Nil is a cook who wasn't signed in then.
    func requireStillSignedIn(_ asked: NativeIntentAccountContext?) async throws -> NativeIntentAccountContext {
        guard let asked else {
            throw NativeIntentActionError.authRequired
        }
        try await requireCurrentAccount(asked)
        return asked
    }

    /// Queues the change `decide` comes to. A `plan` read for a cook who has signed out since is refused.
    func changeMealPlan(
        _ plan: MealPlanIntentPlan, on day: MealPlanDay,
        decide: @escaping @Sendable (MealPlanIntentPlan) throws -> MealPlanIntentStep
    ) async throws -> MealPlanIntentStep {
        try await mealPlanReader().reader.change(plan, on: day, decide: decide)
    }

    private func mealPlanReader() async throws -> (
        reader: MealPlanIntentReader,
        refresher: SpoonjoyIntentAPIRefresher,
        context: NativeIntentAccountContext
    ) {
        guard let authVault else {
            throw NativeIntentActionError.authRequired
        }
        let scope = try await currentIntentScope()
        guard let context = NativeIntentAccountContext(accountID: scope.accountID, environment: scope.environment) else {
            throw NativeIntentActionError.authRequired
        }
        let refresher = SpoonjoyIntentAPIRefresher(vault: authVault)
        let transport = URLSessionAPITransport(authenticationRefresher: refresher)
        return (MealPlanIntentReader(
            store: syncStore,
            transport: transport,
            accountID: scope.accountID,
            environment: scope.environment,
            isAccountCurrent: { await context.isSignedIn(in: authVault) }
        ), refresher, context)
    }

    func settingsConnectivity() async throws -> SettingsSurfaceConnectivity {
        let syncSnapshot = try await syncStore.loadSnapshot()
        _ = try await trustedIntentScope(from: syncSnapshot)
        let connectivityProbe = self.connectivityProbe ?? SpoonjoyIntentConnectivityProbe.settingsSurfaceConnectivity
        return await connectivityProbe()
    }

    func settingsConnectivity(for context: NativeIntentAccountContext) async throws -> SettingsSurfaceConnectivity {
        try await requireCurrentAccount(context)
        let connectivityProbe = self.connectivityProbe ?? SpoonjoyIntentConnectivityProbe.settingsSurfaceConnectivity
        return await connectivityProbe()
    }

    func notificationAPNsSurfaceData(
        for context: NativeIntentAccountContext? = nil
    ) async throws -> NotificationAPNsSurfaceData {
        let syncSnapshot = try await syncStore.loadSnapshot()
        let scope: (accountID: String, environment: NativeCacheEnvironment)
        if let context {
            try await requireCurrentAccount(context)
            scope = (context.accountID, context.environment)
        } else {
            scope = try await trustedIntentScope(from: syncSnapshot)
        }
        let fallback = try NativeDurableCacheSnapshot(
            schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
            accountID: scope.accountID,
            environment: scope.environment,
            createdAt: Date(),
            records: [],
            dismissedIndicators: []
        )
        let cachedSnapshot = loadScopedCacheSnapshot(scope: scope) ?? fallback
        let cachedData = SnapshotNotificationAPNsSurfaceRepository(
            cache: NativeDurableCache(records: cachedSnapshot.records),
            environment: scope.environment,
            fallbackValidatedAt: Date()
        ).restoreSynchronously()
        let connectivity: NotificationAPNsSurfaceConnectivity
        if let context {
            connectivity = try await notificationAPNsConnectivity(for: context)
        } else {
            connectivity = try await notificationAPNsConnectivity()
        }
        switch connectivity {
        case .offline:
            return cachedData
        case .online:
            break
        }

        guard let authVault else {
            throw NativeIntentActionError.authRequired
        }
        let refresher = SpoonjoyIntentAPIRefresher(vault: authVault)
        do {
            let configuration: APIClientConfiguration
            if let context {
                configuration = try await refresher.validConfiguration(for: context)
            } else {
                configuration = try await refresher.validConfiguration()
            }
            return try await FallbackNotificationAPNsSurfaceRepository(
                primary: LiveNotificationAPNsSurfaceRepository(
                    transport: URLSessionSettingsSurfaceTransport(
                        transport: URLSessionAPITransport(authenticationRefresher: refresher)
                    ),
                    configuration: configuration
                ),
                fallback: SnapshotNotificationAPNsSurfaceRepository(
                    cache: NativeDurableCache(records: cachedSnapshot.records),
                    environment: scope.environment,
                    fallbackValidatedAt: Date()
                )
            ).restore()
        } catch let error as APITransportError where error.isOffline {
            return cachedData
        }
    }

    func notificationAPNsHasCachedPreferences(
        for context: NativeIntentAccountContext? = nil
    ) async throws -> Bool {
        let syncSnapshot = try await syncStore.loadSnapshot()
        let scope: (accountID: String, environment: NativeCacheEnvironment)
        if let context {
            try await requireCurrentAccount(context)
            scope = (context.accountID, context.environment)
        } else {
            scope = try await trustedIntentScope(from: syncSnapshot)
        }
        let fallback = try NativeDurableCacheSnapshot(
            schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
            accountID: scope.accountID,
            environment: scope.environment,
            createdAt: Date(),
            records: [],
            dismissedIndicators: []
        )
        let snapshot = loadScopedCacheSnapshot(scope: scope) ?? fallback
        return snapshot.record(for: .notificationPreferences) != nil
    }

    func notificationAPNsConnectivity() async throws -> NotificationAPNsSurfaceConnectivity {
        let connectivity = try await settingsConnectivity()
        switch connectivity {
        case .online:
            return NotificationAPNsSurfaceConnectivity.online
        case .offline:
            return NotificationAPNsSurfaceConnectivity.offline
        }
    }

    func notificationAPNsConnectivity(
        for context: NativeIntentAccountContext
    ) async throws -> NotificationAPNsSurfaceConnectivity {
        switch try await settingsConnectivity(for: context) {
        case .online:
            NotificationAPNsSurfaceConnectivity.online
        case .offline:
            NotificationAPNsSurfaceConnectivity.offline
        }
    }

    @discardableResult
    func performSettingsAction(
        _ action: NativeIntentSettingsAction,
        context suppliedContext: NativeIntentAccountContext? = nil
    ) async throws -> SettingsActionOutcome? {
        let context: NativeIntentAccountContext
        if let suppliedContext {
            context = suppliedContext
        } else {
            context = try await captureIntentContext()
        }
        return try await executeSettingsAction(action, context: context).outcome
    }

    func performSettingsActionStatus(
        _ action: NativeIntentAction,
        savedAt: String,
        context suppliedContext: NativeIntentAccountContext? = nil
    ) async throws -> SpoonjoyIntentSettingsActionStatus {
        let context: NativeIntentAccountContext
        if let suppliedContext {
            context = suppliedContext
        } else {
            context = try await captureIntentContext()
        }
        switch action {
        case .settingsAction(let plan, let route, let url):
            return try await executeSettingsAction(
                NativeIntentSettingsAction(plan: plan, route: route, url: url),
                context: context
            ).status
        default:
            try await apply(action, savedAt: savedAt, as: context)
            return .completed
        }
    }

    func performNotificationAPNsActionStatus(
        _ action: NativeIntentNotificationAction,
        savedAt: String,
        context suppliedContext: NativeIntentAccountContext? = nil
    ) async throws -> SpoonjoyIntentSettingsActionStatus {
        let context: NativeIntentAccountContext
        if let suppliedContext {
            context = suppliedContext
        } else {
            context = try await captureIntentContext()
        }
        let execution = try await executeNotificationAPNsAction(action, context: context)
        if let mutation = action.plan.offlineFallbackMutation,
           execution.status == .completed {
            try await applyNativeMutation(mutation, savedAt: savedAt, context: context)
        }
        return execution.status
    }

    private func executeNotificationAPNsAction(
        _ action: NativeIntentNotificationAction,
        context: NativeIntentAccountContext
    ) async throws -> SpoonjoyIntentSettingsActionExecution {
        _ = NotificationAPNsActionPlanner.self
        if let blocker = action.deliveryBlocker {
            try await recordNotificationAPNsBlocker(blocker)
            return SpoonjoyIntentSettingsActionExecution(outcome: nil, status: .completed)
        }
        guard action.onlineOnlyReason == nil else {
            return SpoonjoyIntentSettingsActionExecution(outcome: nil, status: .completed)
        }

        let currentQueue = try await currentNativeMutationQueue(for: context)
        if let preflight = action.plan.queuePreflightDecision(queuedMutations: currentQueue.mutations) {
            switch preflight {
            case .queueMutation(let mutation, drainImmediately: _):
                try await context.append(mutation, to: syncStore, signedInTo: vault())
                try await applyNativeMutation(mutation, savedAt: mutation.createdAt, context: context)
            }
            return SpoonjoyIntentSettingsActionExecution(outcome: nil, status: .queued)
        }

        if let request = action.plan.remoteRequestBuilder {
            do {
                let result = try await executeSettingsRequest(
                    request,
                    responseHandling: .refreshOnly,
                    context: context,
                    offlineFallbackMutation: action.plan.offlineFallbackMutation
                )
                if result.queued {
                    if let mutation = action.plan.offlineFallbackMutation {
                        try await applyNativeMutation(mutation, savedAt: mutation.createdAt, context: context)
                    }
                    return SpoonjoyIntentSettingsActionExecution(outcome: nil, status: .queued)
                }
            }
        }
        return SpoonjoyIntentSettingsActionExecution(outcome: nil, status: .completed)
    }

    private func executeSettingsAction(
        _ action: NativeIntentSettingsAction,
        context: NativeIntentAccountContext
    ) async throws -> SpoonjoyIntentSettingsActionExecution {
        guard action.onlineOnlyReason == nil else {
            return SpoonjoyIntentSettingsActionExecution(outcome: nil, status: .completed)
        }

        let currentQueue = try await currentNativeMutationQueue(for: context)
        if let preflight = action.plan.queuePreflightDecision(queuedMutations: currentQueue.mutations) {
            switch preflight {
            case .queueMutation(let mutation, drainImmediately: _):
                try await context.append(mutation, to: syncStore, signedInTo: vault())
                try await applyNativeMutation(mutation, savedAt: mutation.createdAt, context: context)
            }
            return SpoonjoyIntentSettingsActionExecution(outcome: nil, status: .queued)
        }

        var outcome: SettingsActionOutcome?
        if let request = action.plan.remoteRequestBuilder {
            let result = try await executeSettingsRequest(
                request,
                responseHandling: action.plan.responseHandling,
                context: context,
                offlineFallbackMutation: action.plan.offlineFallbackMutation
            )
            if result.queued {
                if let mutation = action.plan.offlineFallbackMutation {
                    try await applyNativeMutation(mutation, savedAt: mutation.createdAt, context: context)
                }
                return SpoonjoyIntentSettingsActionExecution(outcome: nil, status: .queued)
            }
            outcome = result.outcome
        }
        if let sessionOperation = action.plan.sessionOperation {
            try await performSettingsSessionOperation(sessionOperation, context: context)
        }
        return SpoonjoyIntentSettingsActionExecution(outcome: outcome, status: .completed)
    }

    private func applyNativeMutation(
        _ mutation: NativeQueuedMutation,
        savedAt: String,
        context: NativeIntentAccountContext
    ) async throws {
        switch mutation.queueableKind {
        case .shoppingAddItem, .shoppingCheckItem, .shoppingDeleteItem, .shoppingAddFromRecipe, .shoppingClearCompleted, .shoppingClearAll:
            try await applyShoppingMutation(mutation, savedAt: savedAt, context: context)
        case .recipeImportSubmit:
            try await updateSnapshot(for: context, savedAt: savedAt) { snapshot in
                snapshot.recordingCaptureImportRetry(mutation, savedAt: savedAt)
            }
        case .profileDisplayUpdate, .profilePhotoUpload, .profilePhotoRemove:
            try await applySettingsMutation(mutation, savedAt: savedAt, context: context)
        case .notificationPreferenceUpdate:
            try await applyNotificationPreferenceMutation(mutation, savedAt: savedAt, context: context)
        default:
            break
        }
    }

    private func applySettingsMutation(
        _ mutation: NativeQueuedMutation,
        savedAt: String,
        context: NativeIntentAccountContext
    ) async throws {
        switch mutation.queueableKind {
        case .profileDisplayUpdate:
            guard let values = mutation.profileDisplayUpdateValues else {
                return
            }
            try await updateCachedSettingsAccount(savedAt: savedAt, context: context) { account in
                SettingsAccountProfile(
                    id: account.id,
                    email: values.email,
                    username: values.username,
                    photoURL: account.photoURL,
                    hasPassword: account.hasPassword,
                    linkedProviders: account.linkedProviders,
                    passkeys: account.passkeys
                )
            }
        case .profilePhotoRemove:
            try await updateCachedSettingsAccount(savedAt: savedAt, context: context) { account in
                SettingsAccountProfile(
                    id: account.id,
                    email: account.email,
                    username: account.username,
                    photoURL: nil,
                    hasPassword: account.hasPassword,
                    linkedProviders: account.linkedProviders,
                    passkeys: account.passkeys
                )
            }
        case .profilePhotoUpload:
            return
        default:
            return
        }
    }

    private func applyNotificationPreferenceMutation(
        _ mutation: NativeQueuedMutation,
        savedAt: String,
        context: NativeIntentAccountContext
    ) async throws {
        guard let preferences = mutation.notificationPreferenceUpdateValues, await canChangeCache(for: context) else {
            return
        }
        let scope = (accountID: context.accountID, environment: context.environment)
        let savedDate = Self.date(from: savedAt) ?? Date()
        let fallback = try NativeDurableCacheSnapshot(
            schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
            accountID: scope.accountID,
            environment: scope.environment,
            createdAt: savedDate,
            records: [],
            dismissedIndicators: []
        )
        let snapshot = loadScopedCacheSnapshot(scope: scope) ?? fallback
        let nextRecord = try NativeCacheRecord(
            id: NativeCacheDomain.notificationPreferences.stableRecordID,
            metadata: NativeCacheRecordMetadata(
                accountID: scope.accountID,
                environment: scope.environment,
                schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
                domain: .notificationPreferences,
                fetchedAt: snapshot.record(for: .notificationPreferences)?.metadata.fetchedAt ?? savedDate,
                lastValidatedAt: savedDate,
                sourceEndpoint: "/api/v1/me/notification-preferences",
                serverRevision: .localRevision(savedAt)
            ),
            payload: .notificationPreferenceState(preferences)
        )
        let records = snapshot.records.filter { $0.metadata.domain != .notificationPreferences } + [nextRecord]
        try cacheStore.save(try snapshot.copy(records: records))
    }

    private func recordNotificationAPNsBlocker(_ blocker: AppleDeveloperProgramBlocker) async throws {
        _ = blocker.outputPath
    }

    private static func date(from timestamp: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: timestamp)
    }

    private func updateCachedSettingsAccount(
        savedAt: String,
        context: NativeIntentAccountContext,
        transform: (SettingsAccountProfile) -> SettingsAccountProfile
    ) async throws {
        guard await canChangeCache(for: context) else {
            return
        }
        let scope = (accountID: context.accountID, environment: context.environment)
        let fallback = try NativeDurableCacheSnapshot(
            schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
            accountID: scope.accountID,
            environment: scope.environment,
            createdAt: Date(),
            records: [],
            dismissedIndicators: []
        )
        let snapshot = loadScopedCacheSnapshot(scope: scope) ?? fallback
        let records = try snapshot.records.map { record in
            guard record.metadata.domain == .settings,
                  case .settings(let account) = record.payload else {
                return record
            }
            let metadata = NativeCacheRecordMetadata(
                accountID: record.metadata.accountID,
                environment: record.metadata.environment,
                schemaVersion: record.metadata.schemaVersion,
                domain: record.metadata.domain,
                fetchedAt: record.metadata.fetchedAt,
                lastValidatedAt: record.metadata.lastValidatedAt,
                sourceEndpoint: record.metadata.sourceEndpoint,
                serverRevision: .localRevision(savedAt)
            )
            return try NativeCacheRecord(
                id: record.id,
                metadata: metadata,
                payload: .settings(account: transform(account))
            )
        }
        try cacheStore.save(try snapshot.copy(records: records))
    }

    private func applyShoppingMutation(
        _ mutation: NativeQueuedMutation,
        savedAt: String,
        context: NativeIntentAccountContext,
        legacyQueuedMutation: QueuedMutation? = nil
    ) async throws {
        let fallbackChef = ChefSummary(id: context.accountID, username: "Spoonjoy")
        try await updateSnapshot(for: context, savedAt: savedAt) { snapshot in
            guard let updatedShoppingList = mutation.applyingOptimisticShoppingMutation(
                to: snapshot.shoppingList,
                recipes: [],
                fallbackChef: fallbackChef,
                now: savedAt
            ) else {
                return nil
            }
            return try snapshot.updatingShoppingList(
                updatedShoppingList,
                queuedMutation: legacyQueuedMutation,
                savedAt: savedAt
            )
        }
    }

    private func executeSettingsRequest(
        _ request: APIRequestBuilder,
        responseHandling: SettingsActionResponseHandling,
        context: NativeIntentAccountContext,
        offlineFallbackMutation: NativeQueuedMutation?
    ) async throws -> SpoonjoyIntentSettingsRequestExecution {
        guard let authVault else {
            throw NativeIntentActionError.authRequired
        }
        let refresher = SpoonjoyIntentAPIRefresher(vault: authVault)
        let transport = URLSessionAPITransport(authenticationRefresher: refresher)

        switch responseHandling {
        case .refreshOnly, .refreshInBackground:
            let response = try await context.send(
                request,
                using: transport,
                configuration: { try await refresher.validConfiguration(for: context) },
                decode: JSONValue.self,
                to: syncStore,
                signedInTo: authVault,
                offlineFallbackMutation: offlineFallbackMutation
            )
            return SpoonjoyIntentSettingsRequestExecution(outcome: nil, queued: response == nil)
        case .captureCreatedAPIToken:
            let response = try await context.send(
                request,
                using: transport,
                configuration: { try await refresher.validConfiguration(for: context) },
                decode: SettingsCreatedAPIToken.self,
                to: syncStore,
                signedInTo: authVault,
                offlineFallbackMutation: offlineFallbackMutation
            )
            guard let response else {
                return SpoonjoyIntentSettingsRequestExecution(outcome: nil, queued: true)
            }
            return SpoonjoyIntentSettingsRequestExecution(
                outcome: .createdAPIToken(response.data),
                queued: false
            )
        case .captureAccountExport, .deleteAccountThenSignOutLocally, .captureChefBlocks:
            throw NativeIntentActionError.settingsActionUnavailable("Download my data, Delete account and Blocked chefs run from Settings in the app.")
        }
    }

    private func performSettingsSessionOperation(
        _ operation: SettingsSessionOperation,
        context: NativeIntentAccountContext
    ) async throws {
        let authVault = try vault()
        // Signing out can wait on the server, and the person may choose another one and sign in there meanwhile.
        let refresher = SpoonjoyIntentAPIRefresher(vault: authVault)
        try await context.requireSignedIn(in: authVault)
        await stopDeviceNotifications(context: context)
        let syncSnapshot = try await syncStore.loadSnapshot()
        let scope = (accountID: context.accountID, environment: context.environment)
        var failure: (any Error)?
        do {
            try await refresher.signOut(context, revoking: operation == .revokeAndLogout)
        } catch TokenRefreshError.missingSession {
            throw TokenRefreshError.missingSession
        } catch let error as NativeIntentAccountError {
            throw error
        } catch {
            // The session can be gone all the same, so the purge still runs.
            failure = error
        }
        // Last: until the session is gone, a sync in the open app can index this account again.
        try await purgePrivateEntityIndexes(syncSnapshot: syncSnapshot, scope: scope)
        if let failure {
            throw failure
        }
    }

    /// The server keeps sending to a device after it signs out, so stop it first, as signing out in Settings does.
    /// Signing out goes ahead even if this fails.
    private func stopDeviceNotifications(context: NativeIntentAccountContext) async {
        let scope = (accountID: context.accountID, environment: context.environment)
        guard case .apnsStatus(let deviceID, .registered)? = loadScopedCacheSnapshot(scope: scope)?.record(for: .apnsStatus)?.payload else {
            return
        }
        do {
            _ = try await executeSettingsRequest(
                PrivateAccountRequests.revokeAPNSDevice(deviceID: deviceID, clientMutationID: "cm_apns_stop_\(UUID().uuidString)"),
                responseHandling: .refreshOnly,
                context: context,
                offlineFallbackMutation: nil
            )
            try await requireCurrentAccount(context)
            try await syncStore.removeDeviceRegistrations(accountID: context.accountID, environment: context.environment)
            // Read again: the app may have saved something while the server answered.
            if let snapshot = loadScopedCacheSnapshot(scope: scope) {
                try cacheStore.save(snapshot.withoutDeviceNotifications())
            }
        } catch {
            // The server keeps sending, so signing back in still shows them as on, with a way to stop.
        }
    }

    private func purgePrivateEntityIndexes(
        syncSnapshot: NativeSyncSnapshot,
        scope: (accountID: String, environment: NativeCacheEnvironment)
    ) async throws {
        let appSnapshot = loadScopedAppSnapshot(scope: scope)
        let cacheSnapshot = loadScopedCacheSnapshot(scope: scope)
        let accountID = scope.accountID
        let environment = scope.environment

        let shoppingItemIDs = Self.uniquePreservingOrder(
            syncSnapshot.cachedRecords.compactMap { record in
                record.kind == .shoppingItem ? record.resourceID : nil
            } + (appSnapshot?.shoppingList?.activeItems.map(\.id) ?? [])
        )
        let shoppingPlan = ShoppingEntityIndexPurgePlan.accountScopePurge(
            accountID: accountID,
            environment: environment,
            shoppingItemIDs: shoppingItemIDs
        )
        try await purgePrivateEntitySurfaces(
            identifiers: ShoppingEntityCatalog.purgeEntityIdentifiers(accountID: accountID, environment: environment, plan: shoppingPlan),
            domainIdentifiers: ShoppingEntityCatalog.purgeDomainIdentifiers(accountID: accountID, environment: environment, plan: shoppingPlan),
            accountID: accountID,
            environment: environment
        )

        let spoonIDs = Self.uniquePreservingOrder(syncSnapshot.cachedRecords.compactMap { record in
            record.kind == .spoon ? record.resourceID : nil
        })
        let spoonPlan = SpoonEntityIndexPurgePlan.accountScopePurge(
            accountID: accountID,
            environment: environment,
            spoonIDs: spoonIDs
        )
        try await purgePrivateEntitySurfaces(
            identifiers: SpoonEntityCatalog.purgeEntityIdentifiers(accountID: accountID, environment: environment, plan: spoonPlan),
            domainIdentifiers: SpoonEntityCatalog.purgeDomainIdentifiers(accountID: accountID, environment: environment, plan: spoonPlan),
            accountID: accountID,
            environment: environment
        )

        let captureDraftPlan = CaptureDraftEntityIndexPurgePlan.accountScopePurge(
            appSnapshot: appSnapshot,
            cacheSnapshot: cacheSnapshot,
            accountID: accountID,
            environment: environment
        )
        try await purgePrivateEntitySurfaces(
            identifiers: CaptureDraftEntityCatalog.purgeEntityIdentifiers(accountID: accountID, environment: environment, plan: captureDraftPlan),
            domainIdentifiers: CaptureDraftEntityCatalog.purgeDomainIdentifiers(accountID: accountID, environment: environment, plan: captureDraftPlan),
            accountID: accountID,
            environment: environment
        )

        let chefProfileIDs = Self.uniquePreservingOrder(
            syncSnapshot.cachedRecords.compactMap { record in
                record.kind == .profile ? record.resourceID : nil
            } + (cacheSnapshot?.records.compactMap { record in
                guard case .profile(let id) = record.metadata.domain else {
                    return nil
                }
                return id
            } ?? [])
        )
        let chefProfilePlan = ChefProfileEntityIndexPurgePlan.accountScopePurge(
            accountID: accountID,
            environment: environment,
            profileIDs: chefProfileIDs
        )
        try await purgePrivateEntitySurfaces(
            identifiers: ChefProfileEntityCatalog.purgeEntityIdentifiers(accountID: accountID, environment: environment, plan: chefProfilePlan),
            domainIdentifiers: ChefProfileEntityCatalog.purgeDomainIdentifiers(accountID: accountID, environment: environment, plan: chefProfilePlan),
            accountID: accountID,
            environment: environment
        )

        let recipeIDs = Self.uniquePreservingOrder(
            syncSnapshot.cachedRecords.compactMap { record in
                record.kind == .recipe ? record.resourceID : nil
            } + Self.recipeIDs(from: cacheSnapshot)
        )
        let cookbookIDs = Self.uniquePreservingOrder(
            syncSnapshot.cachedRecords.compactMap { record in
                record.kind == .cookbook ? record.resourceID : nil
            } + Self.cookbookIDs(from: cacheSnapshot)
        )
        let recipeCookbookPlan = RecipeCookbookEntityIndexPurgePlan.accountScopePurge(
            accountID: accountID,
            environment: environment,
            recipeIDs: recipeIDs,
            cookbookIDs: cookbookIDs
        )
        try await purgePrivateEntitySurfaces(
            identifiers: RecipeCookbookEntityCatalog.purgeEntityIdentifiers(accountID: accountID, environment: environment, plan: recipeCookbookPlan),
            domainIdentifiers: RecipeCookbookEntityCatalog.purgeDomainIdentifiers(accountID: accountID, environment: environment, plan: recipeCookbookPlan),
            accountID: accountID,
            environment: environment
        )
    }

    private func purgePrivateEntitySurfaces(
        identifiers: [String],
        domainIdentifiers: [String],
        accountID: String,
        environment: NativeCacheEnvironment
    ) async throws {
        guard !identifiers.isEmpty || !domainIdentifiers.isEmpty else {
            return
        }
#if canImport(CoreSpotlight)
        try await SpotlightMaintenanceQueue.shared.run {
            try await SpoonjoySpotlightIndexer().delete(
                identifiers: identifiers,
                domainIdentifiers: domainIdentifiers,
                accountID: accountID,
                environment: environment
            )
        }
#else
        _ = identifiers
        _ = domainIdentifiers
        _ = accountID
        _ = environment
#endif
    }

    private func loadScopedAppSnapshot(scope: (accountID: String, environment: NativeCacheEnvironment)) -> NativeAppSnapshot? {
        let savedAt = SpoonjoyIntentClock.timestamp()
        let fallback = NativeAppSnapshot.bootstrap(
            shoppingList: nil,
            accountID: scope.accountID,
            environment: scope.environment,
            savedAt: savedAt
        )
        return try? store.loadOwn(fallback: fallback)
    }

    private func loadScopedCacheSnapshot(scope: (accountID: String, environment: NativeCacheEnvironment)) -> NativeDurableCacheSnapshot? {
        let fallback = try? NativeDurableCacheSnapshot(
            schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
            accountID: scope.accountID,
            environment: scope.environment,
            createdAt: Date(),
            records: [],
            dismissedIndicators: []
        )
        guard let fallback,
              let snapshot = try? cacheStore.loadOrRecover(fallback: fallback).value,
              snapshot.accountID == scope.accountID,
              snapshot.environment == scope.environment else {
            return nil
        }
        return snapshot
    }

    private static func recipeIDs(from cacheSnapshot: NativeDurableCacheSnapshot?) -> [String] {
        cacheSnapshot?.records.flatMap { record -> [String] in
            switch record.payload {
            case .recipeCatalog(let ids):
                ids
            case .recipeDetail(let id, _):
                [id]
            default:
                []
            }
        } ?? []
    }

    private static func cookbookIDs(from cacheSnapshot: NativeDurableCacheSnapshot?) -> [String] {
        cacheSnapshot?.records.flatMap { record -> [String] in
            switch record.payload {
            case .cookbookList(let ids):
                ids
            case .cookbookDetail(let id, _):
                [id]
            default:
                []
            }
        } ?? []
    }

    private static func uniquePreservingOrder(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    private func currentNativeMutationQueue(for context: NativeIntentAccountContext) async throws -> NativeMutationQueue {
        try await context.updateQueue(in: syncStore, signedInTo: vault()) { NativeQueueUpdate(queue: $0.queue) }.queue
    }

    @discardableResult
    private func appendNativeMutationIfNeeded(
        _ mutation: NativeQueuedMutation, context: NativeIntentAccountContext
    ) async throws -> NativeQueuedMutation {
        // Check and append in one store step, so an edit the app queues meanwhile is neither lost nor duplicated.
        let saved = try await context.updateQueue(in: syncStore, signedInTo: vault()) { snapshot in
            if Self.queuedEquivalent(of: mutation, in: snapshot.queue) != nil {
                return NativeQueueUpdate(queue: snapshot.queue)
            }
            return NativeQueueUpdate(queue: try snapshot.queue.appending(mutation))
        }
        return Self.queuedEquivalent(of: mutation, in: saved.queue) ?? mutation
    }

    /// The queued edit that already does what `mutation` does: the same client mutation, or an import of the same source.
    private static func queuedEquivalent(of mutation: NativeQueuedMutation, in queue: NativeMutationQueue) -> NativeQueuedMutation? {
        if let existingMutation = queue.mutations.first(where: { $0.clientMutationID == mutation.clientMutationID }) {
            return existingMutation
        }
        guard let source = mutation.recipeImportSource else {
            return nil
        }
        return queue.mutations.first(where: {
            $0.queueableKind == .recipeImportSubmit &&
                $0.recipeImportSource == source
        })
    }

    private func discardMatchingCaptureImportMutations(
        draftImportSource: NativeMutationSource?, context: NativeIntentAccountContext
    ) async throws {
        guard let draftImportSource else {
            return
        }
        try await context.updateQueue(in: syncStore, signedInTo: vault()) { snapshot in
            let clientMutationIDs = Set(snapshot.queue.mutations
                .filter {
                    $0.queueableKind == .recipeImportSubmit &&
                        $0.recipeImportSource == draftImportSource
                }
                .map(\.clientMutationID))
            return NativeQueueUpdate(queue: try snapshot.queue.removing(clientMutationIDs: clientMutationIDs))
        }
    }

    private func purgeCaptureDraftEntitySurfaces(
        draftID: String,
        scope: (accountID: String, environment: NativeCacheEnvironment)
    ) async {
        let discardPlan = CaptureDraftEntityIndexPurgePlan.draftDiscardPurge(
            draftID: draftID,
            accountID: scope.accountID,
            environment: scope.environment
        )
        let identifiers = CaptureDraftEntityCatalog.purgeEntityIdentifiers(
            accountID: scope.accountID,
            environment: scope.environment,
            plan: discardPlan
        )
        let domainIdentifiers = CaptureDraftEntityCatalog.purgeDomainIdentifiers(
            accountID: scope.accountID,
            environment: scope.environment,
            plan: discardPlan
        )
#if canImport(CoreSpotlight)
        try? await SpoonjoySpotlightIndexer().delete(
            identifiers: identifiers,
            domainIdentifiers: domainIdentifiers,
            accountID: scope.accountID,
            environment: scope.environment
        )
#endif
    }

    private func currentIntentScope() async throws -> (accountID: String, environment: NativeCacheEnvironment) {
        let syncSnapshot = try await syncStore.loadSnapshot()
        return try await trustedIntentScope(from: syncSnapshot)
    }

    private func vault() throws -> any TokenVault {
        guard let authVault else {
            throw NativeIntentActionError.authRequired
        }
        return authVault
    }

    private func requireCurrentAccount(_ context: NativeIntentAccountContext) async throws {
        try await context.requireSignedIn(in: vault())
    }

    /// Whether what this device holds is still the cook's to change. The change is already queued or made, so a cook
    /// who has gone since only leaves the next cook's copy alone.
    private func canChangeCache(for context: NativeIntentAccountContext) async -> Bool {
        guard let authVault else {
            return false
        }
        return await context.isSignedIn(in: authVault)
    }

    /// Saves what `change` makes of this cook's snapshot, unless they have gone or it returns nil.
    private func updateSnapshot(
        for context: NativeIntentAccountContext, savedAt: String,
        _ change: (NativeAppSnapshot) throws -> NativeAppSnapshot?
    ) async throws {
        guard await canChangeCache(for: context) else {
            return
        }
        let fallback = NativeAppSnapshot
            .bootstrap(
                shoppingList: nil,
                accountID: context.accountID,
                environment: context.environment,
                savedAt: savedAt
            )
            .completingFirstRun(savedAt: savedAt)
        let snapshot = try store.loadOwn(fallback: fallback)
        if let changed = try change(snapshot) {
            try store.save(changed)
        }
    }

    private func trustedIntentScope(from syncSnapshot: NativeSyncSnapshot) async throws -> (accountID: String, environment: NativeCacheEnvironment) {
        guard let session = try await authVault?.loadSession(),
              let accountID = session.accountID else {
            throw NativeIntentActionError.authRequired
        }
        let environment = syncSnapshot.accountID == accountID
            ? (syncSnapshot.environment ?? .production)
            : .production
        return (accountID, environment)
    }

}
#endif
