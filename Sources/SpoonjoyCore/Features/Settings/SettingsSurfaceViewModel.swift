import Foundation

public enum SettingsSurfaceConnectivity: Equatable, Sendable {
    case online
    case offline
}

public enum SettingsSurfaceSectionID: Equatable, Hashable, Sendable {
    case session
    case profile
    case security
    case notifications
    case apiTokens
    case connections
    case yourData
    case environment
    case offline
}

public struct SettingsSurfaceSection: Equatable, Sendable {
    public let id: SettingsSurfaceSectionID
    public let title: String

    public init(id: SettingsSurfaceSectionID, title: String) {
        self.id = id
        self.title = title
    }
}

public enum SettingsProfilePhotoDraft: Equatable, Sendable {
    case remote(URL)
    case staged(NativeStagedMediaUpload)
}

public struct SettingsProfileDraft: Equatable, Sendable {
    public let email: String
    public let username: String
    public let photo: SettingsProfilePhotoDraft?

    public init(email: String, username: String, photo: SettingsProfilePhotoDraft?) {
        self.email = email
        self.username = username
        self.photo = photo
    }

    /// The profile save for a new username. Email changes happen on the web (Account settings), so the save
    /// sends the account's current email unchanged.
    public func updateUsernameAction(username: String, clientMutationID: String) -> SettingsAction {
        .updateProfile(
            email: email,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            clientMutationID: clientMutationID
        )
    }
}

public enum SettingsSecurityRowID: Equatable, Hashable, Sendable {
    case password
    case passkeys
    case providerLinks
}

public struct SettingsSecurityRow: Equatable, Sendable {
    public let id: SettingsSecurityRowID
    public let title: String
    public let action: SettingsAction

    public init(id: SettingsSecurityRowID, title: String, action: SettingsAction) {
        self.id = id
        self.title = title
        self.action = action
    }
}

public struct SettingsSurfaceConflictBanner: Equatable, Sendable {
    public let localClientMutationID: String
    public let message: String
    public let actionTitle: String

    public init(localClientMutationID: String, message: String, actionTitle: String) {
        self.localClientMutationID = localClientMutationID
        self.message = message
        self.actionTitle = actionTitle
    }
}

public enum SettingsSecureHandoffTarget: Equatable, Sendable {
    case logout
    case passkeys
    case password
    case providerLink(SettingsAuthProvider)
    case accountSettings
    case deleteAccount
}

public struct SettingsSecureHandoff: Equatable, Sendable {
    public let target: SettingsSecureHandoffTarget
    public let url: URL

    public init(target: SettingsSecureHandoffTarget, url: URL) {
        self.target = target
        self.url = url
    }
}

public struct SettingsSecureHandoffRoutes: Equatable, Sendable {
    public let baseURL: URL

    public init(baseURL: URL) {
        self.baseURL = baseURL
    }

    public static let spoonjoyApp = SettingsSecureHandoffRoutes(baseURL: URL(string: "https://spoonjoy.app")!)

    public func handoff(target: SettingsSecureHandoffTarget) -> SettingsSecureHandoff {
        SettingsSecureHandoff(target: target, url: url(for: target))
    }

    private func url(for target: SettingsSecureHandoffTarget) -> URL {
        switch target {
        case .logout:
            return baseURL.appending(path: "logout")
        case .passkeys:
            return URL(string: "\(baseURL.absoluteString)/account/settings#passkeys")!
        case .password:
            return URL(string: "\(baseURL.absoluteString)/account/settings#password")!
        case .providerLink(let provider):
            return URL(string: "\(baseURL.absoluteString)/auth/\(provider.rawValue)?linking=true")!
        case .accountSettings:
            return baseURL.appending(path: "account/settings")
        case .deleteAccount:
            return URL(string: "\(baseURL.absoluteString)/account/settings?section=delete-account#delete-account")!
        }
    }
}

public enum SettingsAction: Equatable, Sendable {
    case updateProfile(email: String, username: String, clientMutationID: String)
    case uploadProfilePhoto(photo: NativeStagedMediaUpload, clientMutationID: String)
    case removeProfilePhoto(clientMutationID: String)
    case updateNotificationPreferences(SettingsNotificationPreferences, clientMutationID: String)
    case createAPIToken(name: String, scopes: [String])
    case revokeAPIToken(credentialID: String)
    case disconnectOAuthConnection(connectionID: String)
    case managePasskeys
    case managePassword
    case linkProvider(SettingsAuthProvider)
    case logout
    case revokeSession
    case exportAccountData(username: String)
    case deleteAccount(confirmUsername: String, proof: AccountDeletionProof)
}

public enum SettingsOnlineOnlyReason: Equatable, Sendable {
    case apiTokenCreate
    case apiTokenRevoke
    case oauthConnectionDisconnect
    case logout
    case sessionRevoke
    case credentialHandoff
    case accountExport
    case accountDeletion

    public var message: String {
        switch self {
        case .apiTokenCreate:
            "Connect to the internet to create an access key."
        case .apiTokenRevoke:
            "Connect to the internet to revoke this access key."
        case .oauthConnectionDisconnect:
            "Connect to the internet to disconnect this OAuth app."
        case .logout:
            "Connect to the internet to sign out securely."
        case .sessionRevoke:
            "Connect to the internet to revoke this session."
        case .credentialHandoff:
            "Connect to the internet to manage credentials securely."
        case .accountExport:
            "Connect to the internet to download your data."
        case .accountDeletion:
            "Connect to the internet to delete your account."
        }
    }
}

public enum SettingsSessionOperation: Equatable, Sendable {
    case logout
    case revokeAndLogout
    /// End the session on this device without asking the server to revoke it: the account was deleted, and the
    /// server dropped its tokens with it.
    case signOutLocally
}

public enum SettingsActionPlanningError: Error, Equatable, Sendable {
    case offlinePolicyRejectedQueueableMutation(NativeQueuedMutationKind)
    case offlinePolicyAllowedOnlineOnlyAction(SettingsOnlineOnlyReason)
}

public typealias SettingsOfflinePolicyDecision = @Sendable (NativeOfflineAction) throws -> NativeOfflineMutationDecision

public struct SettingsActionPlan: Equatable, Sendable {
    public let remoteRequestBuilder: APIRequestBuilder?
    public let queuedMutation: NativeQueuedMutation?
    public let offlineFallbackMutation: NativeQueuedMutation?
    public let secureHandoff: SettingsSecureHandoff?
    public let onlineOnlyReason: SettingsOnlineOnlyReason?
    public let sessionOperation: SettingsSessionOperation?
    public let responseHandling: SettingsActionResponseHandling
    public let userFacingMessage: String?

    public init(
        remoteRequestBuilder: APIRequestBuilder? = nil,
        queuedMutation: NativeQueuedMutation? = nil,
        offlineFallbackMutation: NativeQueuedMutation? = nil,
        secureHandoff: SettingsSecureHandoff? = nil,
        onlineOnlyReason: SettingsOnlineOnlyReason? = nil,
        sessionOperation: SettingsSessionOperation? = nil,
        responseHandling: SettingsActionResponseHandling = .refreshOnly,
        userFacingMessage: String? = nil
    ) {
        self.remoteRequestBuilder = remoteRequestBuilder
        self.queuedMutation = queuedMutation
        self.offlineFallbackMutation = offlineFallbackMutation
        self.secureHandoff = secureHandoff
        self.onlineOnlyReason = onlineOnlyReason
        self.sessionOperation = sessionOperation
        self.responseHandling = responseHandling
        self.userFacingMessage = userFacingMessage
    }
}

public enum SettingsActionQueuePreflightDecision: Equatable, Sendable {
    case queueMutation(NativeQueuedMutation, drainImmediately: Bool)
}

public extension SettingsActionPlan {
    func queuePreflightDecision(queuedMutations: [NativeQueuedMutation]) -> SettingsActionQueuePreflightDecision? {
        if let queuedMutation {
            return .queueMutation(queuedMutation, drainImmediately: false)
        }

        guard let offlineFallbackMutation,
              queuedMutations.contains(where: { $0.blocksDependencyKey(offlineFallbackMutation.dependencyKey) }) else {
            return nil
        }

        return .queueMutation(offlineFallbackMutation, drainImmediately: true)
    }
}

public enum SettingsActionResponseHandling: Equatable, Sendable {
    case refreshOnly
    /// Answer as soon as the server does and refresh the app without waiting, so the caller can show the change at
    /// once. Report and block use it: a full refresh can take long enough that the person leaves the screen first.
    case refreshInBackground
    case captureCreatedAPIToken
    /// Keep the export JSON as a file to share, named for this username.
    case captureAccountExport(username: String)
    /// The account is gone on the server, with every token: sign this device out without a server revoke.
    case deleteAccountThenSignOutLocally
    /// Return the server's list of blocked chefs.
    case captureChefBlocks
}

public enum SettingsActionOutcome: Equatable, Sendable {
    case createdAPIToken(SettingsCreatedAPIToken)
    case exportedAccountData(AccountExportFile)
    case deletedAccount(AccountDeletionResult)
    case chefBlocks([ChefBlock])
}

/// What a failed settings action tells the person. A 4xx answer (other than 401, which the transport handles by
/// refreshing the session) carries a message the person can act on, such as "change your email on the web",
/// so it is shown as the server wrote it. Anything else gets a generic message with a diagnostic code.
public enum SettingsActionFailureMessage {
    /// The server's own message for a 4xx answer other than 401, or nil when there is none to show.
    public static func serverMessage(for error: Error) -> String? {
        guard let apiError = (error as? APITransportError)?.apiError,
              (400..<500).contains(apiError.status),
              apiError.status != 401 else {
            return nil
        }
        let message = apiError.message.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? nil : message
    }

    public static func diagnosticCode(for error: Error) -> String {
        if let transportError = error as? APITransportError {
            if let apiError = transportError.apiError {
                return "settings_api_\(apiError.code)_\(apiError.status)"
            }
            if let statusCode = transportError.statusCode {
                return "settings_http_\(statusCode)"
            }
            return "settings_transport"
        }
        if error is SettingsActionPlanningError {
            return "settings_plan"
        }
        return "settings_unexpected"
    }
}

public struct SettingsActionPlanner: Sendable {
    private let connectivity: SettingsSurfaceConnectivity
    private let secureHandoffRoutes: SettingsSecureHandoffRoutes
    private let offlinePolicyDecision: SettingsOfflinePolicyDecision
    private let now: (@Sendable () -> String)?

    public init(
        connectivity: SettingsSurfaceConnectivity,
        secureHandoffRoutes: SettingsSecureHandoffRoutes,
        offlinePolicyDecision: @escaping SettingsOfflinePolicyDecision = NativeOfflineMutationPolicy.decision(for:),
        now: (@Sendable () -> String)? = nil
    ) {
        self.connectivity = connectivity
        self.secureHandoffRoutes = secureHandoffRoutes
        self.offlinePolicyDecision = offlinePolicyDecision
        self.now = now
    }

    public func plan(_ action: SettingsAction) throws -> SettingsActionPlan {
        switch action {
        case .updateProfile(let email, let username, let clientMutationID):
            let mutation = NativeQueuedMutation.profileDisplayUpdate(
                email: email,
                username: username,
                clientMutationID: clientMutationID,
                createdAt: timestamp()
            )
            return try queueablePlan(
                online: PrivateAccountRequests.updateProfile(email: email, username: username, clientMutationID: clientMutationID),
                mutation: mutation
            )
        case .uploadProfilePhoto(let photo, let clientMutationID):
            let mutation = NativeQueuedMutation.profilePhotoUpload(
                photo: photo,
                clientMutationID: clientMutationID,
                createdAt: timestamp()
            )
            return try queueablePlan(
                online: PrivateAccountRequests.uploadProfilePhoto(
                    photo: UploadFile(fileName: photo.fileName, contentType: photo.contentType, data: photo.data),
                    clientMutationID: clientMutationID
                ),
                mutation: mutation
            )
        case .removeProfilePhoto(let clientMutationID):
            let mutation = NativeQueuedMutation.profilePhotoRemove(clientMutationID: clientMutationID, createdAt: timestamp())
            return try queueablePlan(online: PrivateAccountRequests.removeProfilePhoto(clientMutationID: clientMutationID), mutation: mutation)
        case .updateNotificationPreferences(let preferences, let clientMutationID):
            let mutation = NativeQueuedMutation.notificationPreferenceUpdate(
                notifySpoonOnMyRecipe: preferences.notifySpoonOnMyRecipe,
                notifyForkOfMyRecipe: preferences.notifyForkOfMyRecipe,
                notifyCookbookSaveOfMine: preferences.notifyCookbookSaveOfMine,
                notifyFellowChefOriginCook: preferences.notifyFellowChefOriginCook,
                clientMutationID: clientMutationID,
                createdAt: timestamp()
            )
            return try queueablePlan(
                online: PrivateAccountRequests.updateNotificationPreferences(
                    notifySpoonOnMyRecipe: preferences.notifySpoonOnMyRecipe,
                    notifyForkOfMyRecipe: preferences.notifyForkOfMyRecipe,
                    notifyCookbookSaveOfMine: preferences.notifyCookbookSaveOfMine,
                    notifyFellowChefOriginCook: preferences.notifyFellowChefOriginCook,
                    clientMutationID: clientMutationID
                ),
                mutation: mutation
            )
        case .createAPIToken(let name, let scopes):
            return try onlineOnlyPlan(
                reason: .apiTokenCreate,
                offlineAction: .apiTokenCreate,
                request: TokenCredentialRequests.createToken(name: name, scopes: scopes),
                responseHandling: .captureCreatedAPIToken
            )
        case .revokeAPIToken(let credentialID):
            return try onlineOnlyPlan(
                reason: .apiTokenRevoke,
                offlineAction: .apiTokenRevoke,
                request: TokenCredentialRequests.revokeToken(credentialID: credentialID)
            )
        case .disconnectOAuthConnection(let connectionID):
            return try onlineOnlyPlan(
                reason: .oauthConnectionDisconnect,
                offlineAction: .providerConnectionDisconnect,
                request: PrivateAccountRequests.disconnectConnection(connectionID: connectionID)
            )
        case .managePasskeys:
            return try credentialHandoff(.passkeys, offlineAction: .passkeyOrPasswordChange)
        case .managePassword:
            return try credentialHandoff(.password, offlineAction: .passkeyOrPasswordChange)
        case .linkProvider(let provider):
            return try credentialHandoff(.providerLink(provider), offlineAction: .providerLink)
        case .logout:
            return try onlineOnlyPlan(
                reason: .logout,
                offlineAction: .logout,
                secureHandoff: secureHandoffRoutes.handoff(target: .logout),
                sessionOperation: .logout
            )
        case .revokeSession:
            return try onlineOnlyPlan(
                reason: .sessionRevoke,
                offlineAction: .sessionRevoke,
                sessionOperation: .revokeAndLogout
            )
        case .exportAccountData(let username):
            return try onlineOnlyPlan(
                reason: .accountExport,
                offlineAction: .accountExport,
                request: PrivateAccountRequests.exportAccount(),
                responseHandling: .captureAccountExport(username: username)
            )
        case .deleteAccount(let confirmUsername, let proof):
            return try onlineOnlyPlan(
                reason: .accountDeletion,
                offlineAction: .accountDeletion,
                request: PrivateAccountRequests.deleteAccount(confirmUsername: confirmUsername, proof: proof),
                responseHandling: .deleteAccountThenSignOutLocally
            )
        }
    }

    private func queueablePlan(online: APIRequestBuilder, mutation: NativeQueuedMutation) throws -> SettingsActionPlan {
        let policyDecision = try offlinePolicyDecision(.queuedMutation(mutation))
        guard policyDecision.queueableKind == mutation.queueableKind else {
            throw SettingsActionPlanningError.offlinePolicyRejectedQueueableMutation(mutation.queueableKind)
        }

        switch connectivity {
        case .online:
            return SettingsActionPlan(remoteRequestBuilder: online, offlineFallbackMutation: mutation)
        case .offline:
            return SettingsActionPlan(queuedMutation: mutation)
        }
    }

    private func timestamp() -> String {
        if let now {
            return now()
        }
        return ISO8601DateFormatter().string(from: Date())
    }

    private func credentialHandoff(_ target: SettingsSecureHandoffTarget, offlineAction: NativeOfflineAction) throws -> SettingsActionPlan {
        try onlineOnlyPlan(
            reason: .credentialHandoff,
            offlineAction: offlineAction,
            secureHandoff: secureHandoffRoutes.handoff(target: target)
        )
    }

    private func onlineOnlyPlan(
        reason: SettingsOnlineOnlyReason,
        offlineAction: NativeOfflineAction,
        request: APIRequestBuilder? = nil,
        secureHandoff: SettingsSecureHandoff? = nil,
        sessionOperation: SettingsSessionOperation? = nil,
        responseHandling: SettingsActionResponseHandling = .refreshOnly
    ) throws -> SettingsActionPlan {
        let policyDecision = try offlinePolicyDecision(offlineAction)
        guard policyDecision.queueableKind == nil else {
            throw SettingsActionPlanningError.offlinePolicyAllowedOnlineOnlyAction(reason)
        }

        switch connectivity {
        case .online:
            return SettingsActionPlan(
                remoteRequestBuilder: request,
                secureHandoff: secureHandoff,
                sessionOperation: sessionOperation,
                responseHandling: responseHandling
            )
        case .offline:
            return SettingsActionPlan(
                onlineOnlyReason: reason,
                userFacingMessage: reason.message
            )
        }
    }
}

public enum SettingsProfilePhotoStagingRejection: Equatable, Sendable {
    case unsupportedContentType(String)
    case fileTooLarge(maxBytes: Int)
}

public struct SettingsProfilePhotoStagingResult: Equatable, Sendable {
    public let stagedPhoto: NativeStagedMediaUpload?
    public let rejection: SettingsProfilePhotoStagingRejection?

    public init(stagedPhoto: NativeStagedMediaUpload?, rejection: SettingsProfilePhotoStagingRejection?) {
        self.stagedPhoto = stagedPhoto
        self.rejection = rejection
    }
}

public struct SettingsProfilePhotoStagingPolicy: Equatable, Sendable {
    public let acceptedContentTypes: [String]
    public let maxBytes: Int
    public let allowsSilentEvictionOfUnsyncedPhoto: Bool

    public static let webProfileParity = SettingsProfilePhotoStagingPolicy(
        acceptedContentTypes: ["image/jpeg", "image/png", "image/gif", "image/webp"],
        maxBytes: 5 * 1_024 * 1_024,
        allowsSilentEvictionOfUnsyncedPhoto: false
    )

    public init(acceptedContentTypes: [String], maxBytes: Int, allowsSilentEvictionOfUnsyncedPhoto: Bool) {
        self.acceptedContentTypes = acceptedContentTypes
        self.maxBytes = maxBytes
        self.allowsSilentEvictionOfUnsyncedPhoto = allowsSilentEvictionOfUnsyncedPhoto
    }

    public func stageReplacement(existing: NativeStagedMediaUpload?, candidate: NativeStagedMediaUpload) -> SettingsProfilePhotoStagingResult {
        guard acceptedContentTypes.contains(candidate.contentType) else {
            return SettingsProfilePhotoStagingResult(
                stagedPhoto: existing,
                rejection: .unsupportedContentType(candidate.contentType)
            )
        }
        guard candidate.byteCount <= maxBytes else {
            return SettingsProfilePhotoStagingResult(
                stagedPhoto: existing,
                rejection: .fileTooLarge(maxBytes: maxBytes)
            )
        }
        return SettingsProfilePhotoStagingResult(stagedPhoto: candidate, rejection: nil)
    }

    public func clear(existing: NativeStagedMediaUpload?) -> SettingsProfilePhotoStagingResult {
        SettingsProfilePhotoStagingResult(stagedPhoto: nil, rejection: nil)
    }
}

/// Whose account Settings is about, which decides what it can offer.
public enum SettingsAccountStatus: Equatable, Sendable {
    /// Signed in, with the account's details on this device.
    case loaded
    /// Signed in, but no sync has brought the account's details yet.
    case notLoaded
    /// The server refused the stored session for good. The account is still on this device until the person signs out.
    case sessionEnded
    case signedOut

    /// There is an account on this device to sign out of.
    public var offersSignOut: Bool { self != .signedOut }

    /// The person has to sign in before Spoonjoy can sync.
    public var needsSignIn: Bool { self == .signedOut || self == .sessionEnded }

    static let signOutConfirmation = "Spoonjoy will sign out on this device, then open the website so you can sign out there too."
}

public struct SettingsSurfaceViewModel: Sendable {
    public let data: SettingsSurfaceData
    public let accountStatus: SettingsAccountStatus
    public let sections: [SettingsSurfaceSection]
    public let profileDraft: SettingsProfileDraft?
    public let notificationDraft: SettingsNotificationPreferences?
    public let apiTokenRows: [SettingsAPITokenSummary]
    public let oauthConnectionRows: [SettingsOAuthConnectionSummary]
    public let securityRows: [SettingsSecurityRow]
    public let partialFailureSummary: String?
    public let queuedWorkSummary: String?
    /// Changes kept on this device for someone else, without what they say.
    public let unclaimedChangesNotes: [String]
    /// What "Sign out?" says will happen. Before a sync has named the account, unsent changes can only follow this
    /// sign-in, so it says what becomes of them.
    public let signOutConfirmation: String
    public let conflictBanner: SettingsSurfaceConflictBanner?
    public let offlineIndicator: OfflineIndicatorState
    /// Where the person changes their email: Account settings on the web.
    public let accountSettingsHandoff: SettingsSecureHandoff
    /// Delete account on the web, for an account the app can't confirm (no password, no Apple ID).
    public let accountDeletionWebHandoff: SettingsSecureHandoff

    /// The note under the read-only email: the email changes in Account settings on the web.
    public var emailChangeNote: String {
        "Change your email in Account settings on \(accountSettingsHandoff.url.host() ?? accountSettingsHandoff.url.absoluteString)"
    }

    /// How the delete sheet confirms it is the owner, or nil when signed out.
    public let accountDeletionReauthentication: AccountDeletionReauthentication?
    public let actionPlanner: SettingsActionPlanner
    public let connectivity: SettingsSurfaceConnectivity

    public init(
        data: SettingsSurfaceData,
        queuedMutations: [NativeQueuedMutation],
        conflicts: [NativeSyncConflict],
        connectivity: SettingsSurfaceConnectivity,
        secureHandoffRoutes: SettingsSecureHandoffRoutes,
        now: @escaping @Sendable () -> Date,
        accountNotLoaded: Bool = false,
        sessionEnded: Bool = false,
        unclaimedChanges: NativeUnclaimedChanges = .none,
        unnamedSession: AuthSession? = nil,
        hasDrafts: Bool = false
    ) {
        self.data = data
        unclaimedChangesNotes = unclaimedChanges.notes
        signOutConfirmation = SettingsAccountStatus.signOutConfirmation + Self.unsentChangesNote(count: queuedMutations.count, hasDrafts: hasDrafts, unnamedSession: unnamedSession, unclaimed: unclaimedChanges)
        let hasAccount = data.account != nil
        accountStatus = if sessionEnded {
            .sessionEnded
        } else if hasAccount {
            .loaded
        } else if accountNotLoaded {
            .notLoaded
        } else {
            .signedOut
        }
        let tokenManagementSections = data.tokenManagementAvailability == .available ? [
            SettingsSurfaceSection(id: .apiTokens, title: "Agent access"),
            SettingsSurfaceSection(id: .connections, title: "Connections")
        ] : []
        sections = hasAccount ? [
            SettingsSurfaceSection(id: .profile, title: "Profile"),
            SettingsSurfaceSection(id: .security, title: "Security"),
            SettingsSurfaceSection(id: .notifications, title: "Notifications")
        ] + tokenManagementSections + [
            SettingsSurfaceSection(id: .yourData, title: "Your data"),
            SettingsSurfaceSection(id: .environment, title: "Environment"),
            SettingsSurfaceSection(id: .offline, title: "Offline")
        ] : accountNotLoaded ? [
            SettingsSurfaceSection(id: .environment, title: "Environment"),
            SettingsSurfaceSection(id: .offline, title: "Offline")
        ] : [
            SettingsSurfaceSection(id: .session, title: "Session"),
            SettingsSurfaceSection(id: .environment, title: "Environment"),
            SettingsSurfaceSection(id: .offline, title: "Offline")
        ]
        profileDraft = data.account.map {
            SettingsProfileDraft(
                email: $0.email,
                username: $0.username,
                photo: $0.photoURL.map(SettingsProfilePhotoDraft.remote)
            )
        }
        notificationDraft = data.notifications
        apiTokenRows = data.apiTokens
        oauthConnectionRows = data.oauthConnections
        securityRows = [
            SettingsSecurityRow(id: .password, title: "Password", action: .managePassword),
            SettingsSecurityRow(id: .passkeys, title: "Passkeys", action: .managePasskeys),
            SettingsSecurityRow(id: .providerLinks, title: "Provider Links", action: .linkProvider(.google))
        ]
        partialFailureSummary = Self.partialFailureSummary(data.partialFailures)
        let accountMutations = Self.accountMutations(queuedMutations)
        queuedWorkSummary = Self.queuedWorkSummary(count: accountMutations.count)
        let accountConflicts = Self.accountConflicts(conflicts, queuedMutations: accountMutations)
        conflictBanner = accountConflicts.first.map {
            SettingsSurfaceConflictBanner(
                localClientMutationID: $0.clientMutationID,
                message: $0.message,
                actionTitle: "Review account conflict"
            )
        }
        if let conflict = accountConflicts.first {
            offlineIndicator = OfflineIndicatorState(
                display: .conflict(recordID: conflict.clientMutationID, mutationID: conflict.clientMutationID),
                dismissal: nil
            )
        } else if !accountMutations.isEmpty {
            offlineIndicator = OfflineIndicatorState(
                display: .queuedWork(count: accountMutations.count, oldestClientMutationID: accountMutations.first?.clientMutationID),
                dismissal: nil
            )
        } else if connectivity == .offline {
            offlineIndicator = OfflineIndicatorState(display: .offline, dismissal: nil)
        } else if let partialFailure = data.partialFailures.first {
            offlineIndicator = OfflineIndicatorState(
                display: .syncFailure(errorID: "settings.\(partialFailure.component.rawValue)", retryAfter: nil),
                dismissal: nil
            )
        } else {
            offlineIndicator = Self.offlineIndicator(source: data.source, now: now())
        }
        accountSettingsHandoff = secureHandoffRoutes.handoff(target: .accountSettings)
        accountDeletionWebHandoff = secureHandoffRoutes.handoff(target: .deleteAccount)
        accountDeletionReauthentication = data.account.map {
            AccountDeletionReauthentication(account: $0, routes: secureHandoffRoutes)
        }
        self.connectivity = connectivity
        actionPlanner = SettingsActionPlanner(
            connectivity: connectivity,
            secureHandoffRoutes: secureHandoffRoutes,
            now: { ISO8601DateFormatter().string(from: now()) }
        )
    }

    public static func signedOut(
        environment: NativeCacheEnvironment,
        offline: OfflineState,
        secureHandoffRoutes: SettingsSecureHandoffRoutes,
        unclaimedChanges: NativeUnclaimedChanges = .none
    ) -> SettingsSurfaceViewModel {
        SettingsSurfaceViewModel(
            data: SettingsSurfaceData(
                account: nil,
                notifications: nil,
                apiTokens: [],
                oauthConnections: [],
                environment: environment,
                offline: offline,
                source: .cache(lastValidatedAt: .distantPast)
            ),
            queuedMutations: [],
            conflicts: [],
            connectivity: .online,
            secureHandoffRoutes: secureHandoffRoutes,
            now: Date.init,
            unclaimedChanges: unclaimedChanges
        )
    }

    /// `count` and `hasDrafts` are what `unnamedSession` made. `unclaimed` knows what else signing out would delete.
    static func unsentChangesNote(
        count: Int, hasDrafts: Bool = false, unnamedSession: AuthSession?, unclaimed: NativeUnclaimedChanges = .none
    ) -> String {
        let isUnnamed = unnamedSession != nil
        let canReturn = AuthSession.canSignInAgain(asOwner: unnamedSession?.unnamedQueueOwner)
        let kept = canReturn ? count : 0
        let lost = unclaimed.lostBySigningOut + (isUnnamed && !canReturn ? count : 0)
        var note = ""
        if kept > 0 {
            note = " \(kept) \(kept == 1 ? "change hasn't" : "changes haven't") been sent yet. Sign in the same way again to send \(kept == 1 ? "it" : "them")."
        }
        if lost > 0 {
            let changes = (kept > 0 ? "other " : "") + (lost == 1 ? "change hasn't" : "changes haven't")
            note += " \(lost) \(changes) been sent yet. Once you sign out, Spoonjoy can't send \(lost == 1 ? "it" : "them")."
        }
        if (isUnnamed && hasDrafts && !canReturn) || unclaimed.losesDraftsBySigningOut {
            note += " Once you sign out, you can't open your drafts again."
        }
        return note
    }

    private static func accountMutations(_ mutations: [NativeQueuedMutation]) -> [NativeQueuedMutation] {
        mutations.filter { mutation in
            switch mutation.queueableKind {
            case .profileDisplayUpdate, .profilePhotoUpload, .profilePhotoRemove, .notificationPreferenceUpdate:
                true
            default:
                false
            }
        }
    }

    private static func accountConflicts(
        _ conflicts: [NativeSyncConflict],
        queuedMutations: [NativeQueuedMutation]
    ) -> [NativeSyncConflict] {
        let mutationIDs = Set(queuedMutations.map(\.clientMutationID))
        return conflicts.filter { mutationIDs.contains($0.clientMutationID) }
    }

    private static func queuedWorkSummary(count: Int) -> String? {
        guard count > 0 else {
            return nil
        }
        return "\(count) account \(count == 1 ? "change" : "changes") waiting to sync"
    }

    private static func partialFailureSummary(_ failures: [SettingsSurfacePartialFailure]) -> String? {
        let names = failures.map(\.component.userFacingName)
        guard !names.isEmpty else {
            return nil
        }
        return "Some account settings could not load: \(names.joined(separator: ", "))."
    }

    private static func offlineIndicator(source: SettingsSurfaceDataSource, now: Date) -> OfflineIndicatorState {
        switch source {
        case .live:
            return OfflineIndicatorState(display: .synced, dismissal: nil)
        case .cache(let lastValidatedAt):
            if now.timeIntervalSince(lastValidatedAt) > 300 {
                return OfflineIndicatorState(display: .stale(domain: .settings), dismissal: nil)
            }
            return OfflineIndicatorState(display: .synced, dismissal: nil)
        }
    }
}
