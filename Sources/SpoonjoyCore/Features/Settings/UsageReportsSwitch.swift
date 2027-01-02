import Foundation

/// The switch at the bottom of Settings: whether this device sends usage counts and crash reports. On until somebody
/// turns it off. It belongs to the device, not the account, and App Intents run in the app's process, so Shortcuts and
/// Siri follow it too. The server still counts the requests it answers.
public struct UsageReportsSwitch: @unchecked Sendable {
    public static let key = "SpoonjoySendsUsageReports"
    public static let title = "Send usage counts and crash reports"
    public static let detail = "From this device, to help us fix and improve Spoonjoy."

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var isOn: Bool {
        defaults.object(forKey: Self.key) as? Bool ?? true
    }

    public func set(_ isOn: Bool) {
        defaults.set(isOn, forKey: Self.key)
    }
}
