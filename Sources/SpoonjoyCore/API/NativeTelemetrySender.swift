import Foundation

/// The app's only way to send a telemetry event, so the switch in Settings (`UsageReportsSwitch`) holds for all of them.
/// Telemetry is diagnostic only: a failed send is dropped and never reaches the person.
public struct NativeTelemetrySender: Sendable {
    private let transport: any SpoonjoyAPITransport
    private let usageReports: UsageReportsSwitch

    public init(
        transport: any SpoonjoyAPITransport = URLSessionAPITransport(),
        usageReports: UsageReportsSwitch = UsageReportsSwitch()
    ) {
        self.transport = transport
        self.usageReports = usageReports
    }

    public func send(_ event: NativeTelemetryEvent, configuration: APIClientConfiguration) async {
        guard usageReports.isOn else {
            return
        }
        _ = try? await transport.send(
            try NativeTelemetryRequests.recordEvent(event),
            configuration: configuration,
            decode: NativeTelemetryResponse.self
        )
    }
}
