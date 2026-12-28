import Foundation

/// Whether this device takes Spoonjoy's notifications from Apple. The app has one, because each of its windows, and
/// Siri, can sign the same device in or out.
@MainActor
public final class NativeDeviceNotifications {
    private let requestRegistration: @MainActor () async throws -> NotificationAPNsAction
    private let stopAccepting: @MainActor () -> Void
    /// The device has registered since the app opened and since the last sign-out, so no sync needs to do it again.
    private(set) var isUpToDate = false
    /// Tells a registration that someone signed out while it was on its way.
    private(set) var signOutCount = 0

    /// `register` asks Apple for this device's token; `stopAccepting` makes the device turn Spoonjoy's notifications
    /// away until it registers again.
    public init(
        register: @escaping @MainActor () async throws -> NotificationAPNsAction,
        stopAccepting: @escaping @MainActor () -> Void
    ) {
        self.requestRegistration = register
        self.stopAccepting = stopAccepting
    }

    /// Call when the session leaves this device. The server may not have heard, and would go on sending, so the device
    /// itself stops.
    public func signedOut() {
        isUpToDate = false
        signOutCount += 1
        stopAccepting()
    }

    /// Fails when someone signed out while Apple made the token: it belongs to nobody now.
    func register() async throws -> NotificationAPNsAction {
        let count = signOutCount
        let action = try await requestRegistration()
        guard count == signOutCount else {
            throw NotificationAPNsNativeBridgeError.deviceTokenUnavailable
        }
        return action
    }

    func markUpToDate() {
        isUpToDate = true
    }
}
