import OuroHX
import SpoonjoyCore
import SwiftUI

private let notificationAPNsDeviceFocusID = "settings-section-notification-apns-device"

struct NotificationAPNsSettingsView: View {
    let viewModel: NotificationAPNsSurfaceViewModel
    var performNotificationAPNsAction: @MainActor @Sendable (NotificationAPNsActionPlan) async throws -> Void
    var checkNotificationPermission: @MainActor @Sendable () async -> APNsPermissionState
    var requestNotificationPermission: @MainActor @Sendable () async throws -> APNsPermissionState
    var requestDeviceRegistrationAction: @MainActor @Sendable (String) async throws -> NotificationAPNsAction
    var openNotificationSettings: @MainActor @Sendable () -> Void
    var onDismissOfflineIndicator: @MainActor @Sendable () -> Void = {}

    @OuroKeptState private var notifySpoonOnMyRecipe = false
    @OuroKeptState private var notifyForkOfMyRecipe = false
    @OuroKeptState private var notifyCookbookSaveOfMine = false
    @OuroKeptState private var notifyFellowChefOriginCook = false
    @OuroKeptState private var notificationDraftID: String? = nil
    @OuroKeptState private var notificationActionMessage: String? = nil
    @OuroKeptState private var notificationActionError: String? = nil
    /// What the system said about notifications when this last asked, which is each time the app comes to the front.
    @State private var checkedPermission: APNsPermissionState?
    @State private var isTurningOn = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        notificationSections
        .task(id: notificationIdentity(viewModel.notificationDraft)) {
            hydrateNotificationDraft(viewModel.notificationDraft)
        }
        .task(id: scenePhase) {
            if scenePhase == .active {
                checkedPermission = await checkNotificationPermission()
            }
        }
    }

    private var notificationSections: some View {
        Group {
            notificationPreferencesSection
            deviceNotificationsSection
            if deliveryBlockerState != .available {
                apnsDeliverySection
            }
            notificationSyncSection
        }
    }

    private var notificationPreferencesSection: some View {
        KitchenTableSection(title: "Notifications", subtitle: "Activity worth interrupting dinner prep") {
            OuroCard {
                NotificationKindToggle(kind: .cooks, isOn: $notifySpoonOnMyRecipe)
                NotificationKindToggle(kind: .forks, isOn: $notifyForkOfMyRecipe)
                NotificationKindToggle(kind: .cookbookSaves, isOn: $notifyCookbookSaveOfMine)
                NotificationKindToggle(kind: .fellowChefCooks, isOn: $notifyFellowChefOriginCook)
                if !notificationSaveDisabled(comparedWith: viewModel.notificationDraft) {
                    Button {
                        planNotificationAPNsAction(
                            .updatePreferences(
                                SettingsNotificationPreferences(
                                    notifySpoonOnMyRecipe: notifySpoonOnMyRecipe,
                                    notifyForkOfMyRecipe: notifyForkOfMyRecipe,
                                    notifyCookbookSaveOfMine: notifyCookbookSaveOfMine,
                                    notifyFellowChefOriginCook: notifyFellowChefOriginCook
                                ),
                                clientMutationID: "cm_notifications_\(UUID().uuidString)"
                            )
                        )
                    } label: {
                        notificationRowLabel("Save Notifications", systemImage: "bell.badge", prominence: .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .settingsCardText()
        }
    }

    private var deviceNotificationsSection: some View {
        KitchenTableSection(title: "This Device", subtitle: "Permission and delivery on this device") {
            OuroCard {
                let banner = viewModel.permissionDeniedBanner(checked: checkedPermission)
                if let banner {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(banner.title, systemImage: "bell.slash")
                            .font(KitchenTableTheme.bodyNote.weight(.semibold))
                            .foregroundStyle(KitchenTableTheme.tomato)
                        Text(banner.message)
                            .font(KitchenTableTheme.bodyNote)
                            .foregroundStyle(KitchenTableTheme.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            openNotificationSettings()
                        } label: {
                            notificationRowLabel(banner.actionTitle, systemImage: "gearshape", prominence: .secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .accessibilityIdentifier("permissionDenied")
                }

                // Not asked yet on this device, such as after moving to a new one: Turn On has to ask first.
                if checkedPermission != .notDetermined, let registration = viewModel.apnsRegistration {
                    if banner == nil {
                        Label(deviceSetupReadyMessage, systemImage: "bell.badge")
                            .font(KitchenTableTheme.bodyNote.weight(.semibold))
                            .foregroundStyle(KitchenTableTheme.herb)
                    }
                    NotificationDiagnosticsDisclosure(
                        registration: registration,
                        blocker: nil,
                        artifactFileName: nil
                    )
                    Button(role: .destructive) {
                        planNotificationAPNsAction(.revokeDevice(
                            deviceID: registration.deviceID,
                            clientMutationID: "cm_apns_revoke_\(UUID().uuidString)"
                        ))
                    } label: {
                        notificationRowLabel("Stop on This Device", systemImage: "trash", prominence: .destructive)
                    }
                    .buttonStyle(.plain)
                } else if banner == nil {
                    Text("This device is not set up for Spoonjoy notifications yet.")
                        .font(KitchenTableTheme.bodyNote)
                        .foregroundStyle(KitchenTableTheme.ink2)
                    Button {
                        turnOnForThisDevice()
                    } label: {
                        notificationRowLabel("Turn On for This Device", systemImage: "iphone.radiowaves.left.and.right", prominence: .primary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isTurningOn)
                }
            }
            .settingsCardText()
        }
        .id(notificationAPNsDeviceFocusID)
    }

    private var apnsDeliverySection: some View {
        KitchenTableSection(title: "Push Delivery", subtitle: "What will arrive on this build") {
            OuroCard {
                switch deliveryBlockerState {
                case .available:
                    EmptyView()
                case .developmentOnly(let blocker):
                    AppleDeveloperProgramBlockerView(
                        blocker: blocker,
                        artifactFileName: viewModel.blockerArtifactFileName
                    )
                case .blocked(let blocker):
                    AppleDeveloperProgramBlockerView(
                        blocker: blocker,
                        artifactFileName: viewModel.blockerArtifactFileName
                    )
                }
            }
            .settingsCardText()
        }
    }

    private var notificationSyncSection: some View {
        KitchenTableSection(title: "Notification Sync", subtitle: "Queued changes and offline state") {
            OuroCard {
                if let summary = viewModel.queuedWorkSummary {
                    Label(summary, systemImage: "arrow.triangle.2.circlepath")
                        .font(KitchenTableTheme.bodyNote)
                        .foregroundStyle(KitchenTableTheme.brass)
                }
                if let notificationActionMessage {
                    Label(notificationActionMessage, systemImage: "checkmark.circle")
                        .font(KitchenTableTheme.bodyNote)
                        .foregroundStyle(KitchenTableTheme.herb)
                }
                notificationActionFailureBanner
                OfflineStatusView(display: viewModel.offlineIndicator.display, onDismiss: onDismissOfflineIndicator)
            }
            .settingsCardText()
        }
    }

    private func notificationRowLabel(
        _ title: String,
        systemImage: String,
        prominence: NotificationRowProminence
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
            Text(title)
                .font(KitchenTableTheme.bodyNote.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.82)
            Spacer(minLength: 8)
        }
        .foregroundStyle(prominence.foreground)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .background(prominence.background, in: RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.panel, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.panel, style: .continuous)
                .strokeBorder(prominence.stroke, lineWidth: 1)
        }
    }

    private func planNotificationAPNsAction(_ action: NotificationAPNsAction) {
        Task { @MainActor in
            await performNotificationAPNsAction(action)
        }
    }

    /// Asks the system for permission, then registers this device. Registering alone would show nothing: a device can be
    /// registered while its notifications are off.
    private func turnOnForThisDevice() {
        isTurningOn = true
        Task { @MainActor in
            defer { isTurningOn = false }
            do {
                notificationActionMessage = nil
                notificationActionError = nil
                guard viewModel.connectivity == .online else {
                    notificationActionError = try viewModel.actionPlanner.planDeviceTokenAcquisition().userFacingMessage
                    return
                }

                let permission = try await requestNotificationPermission()
                checkedPermission = permission
                // Turned down: the banner that replaces this button says where to allow them.
                guard case .authorized = permission else {
                    return
                }
                await performNotificationAPNsAction(try await requestDeviceRegistrationAction("cm_apns_register_\(UUID().uuidString)"))
            } catch {
                // The Mac may answer a refusal with an error, and then the banner is the answer.
                checkedPermission = await checkNotificationPermission()
                if case .denied? = checkedPermission {
                    return
                }
                notificationActionError = notificationActionErrorMessage(for: error, fallback: "Device notifications could not be updated.")
            }
        }
    }

    @MainActor
    private func performNotificationAPNsAction(_ action: NotificationAPNsAction) async {
        do {
            let plan = try viewModel.actionPlanner.plan(action)
            notificationActionMessage = plan.userFacingMessage ?? plan.onlineOnlyReason?.message
            notificationActionError = nil
            try await performNotificationAPNsAction(plan)
            if plan.queuedMutation != nil {
                notificationActionMessage = "Notification change queued."
            } else if plan.deliveryBlocker != nil {
                notificationActionMessage = plan.userFacingMessage
            } else if plan.userFacingMessage == nil {
                notificationActionMessage = nil
            }
        } catch {
            notificationActionError = notificationActionErrorMessage(for: error, fallback: "Notification settings could not be updated.")
        }
    }

    private var deliveryBlockerState: APNsDeliveryBlockerState {
        return viewModel.deliveryBlockerState
    }

    private var deviceSetupReadyMessage: String {
        switch deliveryBlockerState {
        case .available:
            "This device is set up for Spoonjoy notifications."
        case .developmentOnly, .blocked:
            "Device setup is saved. Push delivery is limited on this build."
        }
    }

    @ViewBuilder private var notificationActionFailureBanner: some View {
        if let notificationActionError {
            Label(notificationActionError, systemImage: "exclamationmark.triangle")
                .font(KitchenTableTheme.bodyNote)
                .foregroundStyle(KitchenTableTheme.tomato)
        }
    }

    private func notificationActionErrorMessage(for error: Error, fallback: String) -> String {
        "\(fallback) Try again. Code: \(notificationActionDiagnosticCode(for: error))."
    }

    private func notificationActionDiagnosticCode(for error: Error) -> String {
        if let bridgeError = error as? NotificationAPNsNativeBridgeError {
            switch bridgeError {
            case .unavailable:
                return "apns_bridge_unavailable"
            case .deviceTokenUnavailable:
                return "apns_device_token_unavailable"
            case .deviceTokenRequestAlreadyPending:
                return "apns_device_token_pending"
            case .deviceTokenRequestTimedOut:
                return "apns_device_token_timeout"
            }
        }
        if error is NotificationAPNsActionPlanningError {
            return "apns_plan"
        }
        if let transportError = error as? APITransportError {
            if let apiError = transportError.apiError {
                return "apns_api_\(apiError.code)_\(apiError.status)"
            }
            if let statusCode = transportError.statusCode {
                return "apns_http_\(statusCode)"
            }
            return "apns_transport"
        }
        return "apns_unexpected"
    }

    private func hydrateNotificationDraft(_ preferences: SettingsNotificationPreferences) {
        let identity = notificationIdentity(preferences)
        guard notificationDraftID != identity else {
            return
        }
        notifySpoonOnMyRecipe = preferences.notifySpoonOnMyRecipe
        notifyForkOfMyRecipe = preferences.notifyForkOfMyRecipe
        notifyCookbookSaveOfMine = preferences.notifyCookbookSaveOfMine
        notifyFellowChefOriginCook = preferences.notifyFellowChefOriginCook
        notificationDraftID = identity
    }

    private func notificationSaveDisabled(comparedWith preferences: SettingsNotificationPreferences) -> Bool {
        notifySpoonOnMyRecipe == preferences.notifySpoonOnMyRecipe
            && notifyForkOfMyRecipe == preferences.notifyForkOfMyRecipe
            && notifyCookbookSaveOfMine == preferences.notifyCookbookSaveOfMine
            && notifyFellowChefOriginCook == preferences.notifyFellowChefOriginCook
    }

    private func notificationIdentity(_ preferences: SettingsNotificationPreferences) -> String {
        [
            preferences.notifySpoonOnMyRecipe,
            preferences.notifyForkOfMyRecipe,
            preferences.notifyCookbookSaveOfMine,
            preferences.notifyFellowChefOriginCook
        ]
        .map { $0 ? "1" : "0" }
        .joined()
    }
}

private struct AppleDeveloperProgramBlockerView: View {
    let blocker: AppleDeveloperProgramBlocker
    let artifactFileName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Push delivery is limited on this build.", systemImage: "lock.shield.fill")
                .font(KitchenTableTheme.objectTitle)
                .foregroundStyle(KitchenTableTheme.ink)
            Text("You can still save notification preferences and device setup here.")
                .font(KitchenTableTheme.bodyNote)
                .foregroundStyle(KitchenTableTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            Text("When full push delivery is available, Spoonjoy will use it automatically.")
                .font(KitchenTableTheme.uiLabel)
                .foregroundStyle(KitchenTableTheme.herb)
                .fixedSize(horizontal: false, vertical: true)
            NotificationDiagnosticsDisclosure(
                registration: nil,
                blocker: blocker,
                artifactFileName: artifactFileName
            )
        }
    }

    private var blockerCapabilityContractAnchor: String {
        blocker.capability
    }

    private var blockerOwnerActionContractAnchor: String {
        blocker.ownerAction
    }
}

private struct NotificationDiagnosticsDisclosure: View {
    let registration: APNsRegistrationSummary?
    let blocker: AppleDeveloperProgramBlocker?
    let artifactFileName: String?

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                if let registration {
                    NotificationFactRow(title: "Device ID", value: registration.deviceID)
                    NotificationFactRow(title: "Platform", value: platformLabel(registration.platform))
                    NotificationFactRow(title: "Delivery lane", value: environmentLabel(registration.environment))
                    NotificationFactRow(title: "Setup", value: registrationStateLabel(registration.registrationState))
                }
                if let blocker {
                    NotificationFactRow(title: "Delivery capability", value: blocker.blocked ? "Limited" : "Available")
                    if let artifactFileName {
                        NotificationFactRow(title: "Support note", value: artifactFileName)
                    }
                }
            }
            .padding(.top, 6)
        } label: {
            Label("Details", systemImage: "info.circle")
                .font(KitchenTableTheme.bodyNote.weight(.semibold))
                .foregroundStyle(KitchenTableTheme.ink2)
        }
    }

    private func platformLabel(_ platform: NativeAPNSPlatform) -> String {
        switch platform {
        case .ios:
            "iPhone"
        case .macos:
            "Mac"
        }
    }

    private func environmentLabel(_ environment: APNSEnvironment) -> String {
        switch environment {
        case .development:
            "Local validation"
        case .production:
            "Production"
        }
    }

    private func registrationStateLabel(_ state: NativeAPNSRegistrationState) -> String {
        switch state {
        case .registered:
            "Ready"
        case .unregistered:
            "Not set up"
        }
    }
}

private struct NotificationFactRow: View {
    let title: String
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                titleText
                Spacer(minLength: 12)
                valueText
                    .multilineTextAlignment(.trailing)
            }

            VStack(alignment: .leading, spacing: 4) {
                titleText
                valueText
            }
        }
        .padding(.vertical, 2)
    }

    private var titleText: some View {
        Text(title)
            .font(KitchenTableTheme.uiLabel)
            .foregroundStyle(KitchenTableTheme.brass)
    }

    private var valueText: some View {
        Text(value)
            .font(KitchenTableTheme.bodyNote)
            .foregroundStyle(KitchenTableTheme.ink)
            .lineLimit(3)
            .minimumScaleFactor(0.82)
            .textSelection(.enabled)
    }
}

private enum NotificationRowProminence {
    case primary
    case secondary
    case destructive

    var foreground: Color {
        switch self {
        case .primary:
            KitchenTableTheme.onInk
        case .secondary:
            KitchenTableTheme.ink
        case .destructive:
            KitchenTableTheme.tomato
        }
    }

    var background: Color {
        switch self {
        case .primary:
            KitchenTableTheme.brass
        case .secondary, .destructive:
            KitchenTableTheme.raised
        }
    }

    var stroke: Color {
        switch self {
        case .primary:
            KitchenTableTheme.brass
        case .secondary:
            KitchenTableTheme.hairline.opacity(0.55)
        case .destructive:
            KitchenTableTheme.tomato.opacity(0.42)
        }
    }
}

/// The switch for one kind of notification: its name, and under it what the name leaves out.
struct NotificationKindToggle: View {
    let kind: NotificationKind
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                    .font(KitchenTableTheme.bodyNote)
                    .foregroundStyle(KitchenTableTheme.ink)
                if let explanation = kind.explanation {
                    Text(explanation)
                        .font(KitchenTableTheme.uiLabel)
                        .foregroundStyle(KitchenTableTheme.ink2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .tint(KitchenTableTheme.herb)
    }
}
