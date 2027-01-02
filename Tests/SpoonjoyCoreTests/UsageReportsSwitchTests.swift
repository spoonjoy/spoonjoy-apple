import Foundation
import Synchronization
import Testing
@testable import SpoonjoyCore

@Suite("The switch for usage counts and crash reports")
struct UsageReportsSwitchTests {
    @Test("with the switch off, no event reaches the network, and turning it on sends again")
    func eventsFollowTheSwitch() async throws {
        try await withSwitch { usageReports in
            let network = CountingTransport()
            let sender = NativeTelemetrySender(transport: network, usageReports: usageReports)
            let event = NativeTelemetryEvent(name: .launchCompleted, stage: "launch", environment: "production")

            await sender.send(event, configuration: .spoonjoyProduction)
            #expect(network.paths == ["api/v1/native/telemetry"])

            usageReports.set(false)
            await sender.send(event, configuration: .spoonjoyProduction)
            #expect(network.paths.count == 1)

            usageReports.set(true)
            await sender.send(event, configuration: .spoonjoyProduction)
            #expect(network.paths.count == 2)
        }
    }

    @Test("turning it off throws away waiting crash reports, on disk too, so turning it on again sends none of them")
    func turningOffDiscardsWaitingReports() async throws {
        try await withSwitch { usageReports in
            let fileURL = Self.queueURL()
            let network = CountingTransport()
            let queue = NativeDiagnosticQueue(fileURL: fileURL, usageReports: usageReports)
            await queue.enqueue([NativeDiagnosticReport(kind: .crash, diagnosticID: "waiting")])

            usageReports.set(false)
            await queue.discardIfOff()
            #expect(!FileManager.default.fileExists(atPath: fileURL.path))

            await queue.enqueue([NativeDiagnosticReport(kind: .hang, diagnosticID: "while-off")])
            usageReports.set(true)
            for queue in [queue, NativeDiagnosticQueue(fileURL: fileURL, usageReports: usageReports)] {
                await flush(queue, to: network)
            }
            #expect(network.paths.isEmpty)
        }
    }

    @Test("reports an earlier launch left behind are thrown away, not sent, when the switch is off")
    func flushWhileOffDiscards() async throws {
        try await withSwitch { usageReports in
            let fileURL = Self.queueURL()
            let network = CountingTransport()
            await NativeDiagnosticQueue(fileURL: fileURL, usageReports: usageReports)
                .enqueue([NativeDiagnosticReport(kind: .crash, diagnosticID: "left-behind")])

            usageReports.set(false)
            await flush(NativeDiagnosticQueue(fileURL: fileURL, usageReports: usageReports), to: network)
            #expect(network.paths.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        }
    }

    @Test("turning it off while reports are going out stops the ones after")
    func turningOffDuringAFlush() async throws {
        try await withSwitch { usageReports in
            let queue = NativeDiagnosticQueue(fileURL: Self.queueURL(), usageReports: usageReports)
            await queue.enqueue(["first", "second", "third"].map { NativeDiagnosticReport(kind: .crash, diagnosticID: $0) })

            let result = await queue.flush { report in
                #expect(report.diagnosticID == "first")
                usageReports.set(false)
                return .accepted
            }
            #expect(result == NativeDiagnosticFlushResult(sent: 1, dropped: 2, remaining: 0))
        }
    }

    private func flush(_ queue: NativeDiagnosticQueue, to network: CountingTransport) async {
        await queue.flush { report in
            await NativeDiagnosticsSender(transport: network).send(report, configuration: .spoonjoyProduction)
        }
    }

    private func withSwitch(_ body: (UsageReportsSwitch) async throws -> Void) async throws {
        let suite = "spoonjoy-usage-reports-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try await body(UsageReportsSwitch(defaults: defaults))
    }

    private static func queueURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("usage-reports-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(NativeDiagnosticQueue.fileName)
    }
}

/// Counts what reaches the network, and answers nothing.
private final class CountingTransport: SpoonjoyAPITransport {
    private let sent = Mutex<[String]>([])

    var paths: [String] {
        sent.withLock { $0 }
    }

    func send<Value: Decodable & Equatable>(
        _ request: APIRequestBuilder,
        configuration: APIClientConfiguration,
        decode valueType: Value.Type
    ) async throws -> APIEnvelope<Value> {
        sent.withLock { $0.append(request.pathComponents.joined(separator: "/")) }
        throw URLError(.notConnectedToInternet)
    }
}
