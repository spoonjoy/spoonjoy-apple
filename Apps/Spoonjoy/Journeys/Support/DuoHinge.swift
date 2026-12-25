import Foundation
import SpoonjoyCore
import XCTest

/// Folds and opens the iPhone Duo simulator from inside a journey. Only Device Hub, on the Mac, can move the
/// simulator's hinge, so the journey writes a numbered request file and `scripts/duo/posture-driver.swift`, which the
/// Duo journeys job runs on the Mac, presses the matching Device Hub button and answers with a `.done` file.
@MainActor
enum DuoHinge {
    enum Posture: String {
        case closed = "Closed"
        case open = "Open"
    }

    nonisolated static let directoryVariable = "SPOONJOY_DUO_POSTURE_DIR"
    /// Where the posture driver saves its display screenshots.
    nonisolated static let screensVariable = "SPOONJOY_DUO_SCREENS_DIR"
    /// A press reopens Device Hub, finds the button and waits eight seconds for the simulator to settle.
    private static let requestTimeout: TimeInterval = 90
    /// The last request's number. XCTest starts the runner again after a failed test, and the driver goes on counting.
    private static var sequence: Int?

    /// Moves the hinge and waits until the simulator has settled in the new posture.
    /// `sample` runs each time the wait checks for the driver's answer (about once a second), so a journey can watch
    /// the screen while the hinge moves, not only once it has settled.
    static func set(
        _ posture: Posture,
        sampling sample: (@MainActor @Sendable () -> Void)? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        try send(posture.rawValue, sampling: sample, file: file, line: line)
    }

    /// Turns the Duo a quarter turn clockwise, as Device Hub's Rotate Right does. The open Duo starts held sideways,
    /// and `XCUIDevice.orientation` does not turn the inner screen.
    static func rotateRight(file: StaticString = #filePath, line: UInt = #line) throws {
        try send("Rotate Right", file: file, line: line)
    }

    /// Saves the Mac's screenshots of both Duo displays, which show every window of the app at once.
    static func shot(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        try send("shot \(name)", file: file, line: line)
    }

    /// Keeps the Mac's screenshots of both Duo displays from `shot(name)` in the result bundle, as `name` (the outer
    /// display) and `name-inner`. Once the Duo is open, the app's own screenshot and `XCUIScreen`'s are black (every
    /// frame of a77ceffb's duo-journeys-xcresult had mean 0), while the Mac's are not.
    static func attachShot(_ name: String, to testCase: XCTestCase) throws {
        let directory = try screensDirectory()
        try attach(directory.appendingPathComponent("\(name).png"), named: name, to: testCase)
        try attach(directory.appendingPathComponent("\(name)-inner.png"), named: "\(name)-inner", to: testCase)
    }

    private static func attach(_ file: URL, named name: String, to testCase: XCTestCase) throws {
        let attachment = XCTAttachment(data: try Data(contentsOf: file), uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        testCase.add(attachment)
    }

    private static func screensDirectory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment[screensVariable], !path.isEmpty else {
            throw DuoHingeError.missingScreensDirectory
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Has the Mac install `session` as the app's saved sign-in (the DEBUG file vault in the app's data container),
    /// so the next launch is signed in. On the Duo simulator the sign-in form's paste failed every way tried (runs
    /// 40110150926, 40111789546, 40113266863, 40114806670), and typing the password would record it in the result
    /// bundle. The session file sits in the driver's request directory, which is never uploaded, until the driver
    /// moves it.
    static func installSession(_ session: AuthSession, file: StaticString = #filePath, line: UInt = #line) throws {
        struct VaultFile: Encodable {
            let clientID: String
            let session: AuthSession
        }
        let data = try JSONEncoder().encode(VaultFile(clientID: session.clientID, session: session))
        try data.write(to: try requestDirectory().appendingPathComponent("session.json"), options: .atomic)
        try send("session", file: file, line: line)
    }

    private static func send(
        _ request: String,
        sampling sample: (@MainActor @Sendable () -> Void)? = nil,
        file: StaticString,
        line: UInt
    ) throws {
        let directory = try requestDirectory()
        let number = try (sequence ?? FileManager.default.contentsOfDirectory(atPath: directory.path).count { $0.hasSuffix(".request") }) + 1
        sequence = number
        let base = directory.appendingPathComponent(String(format: "%02d", number))
        let done = base.appendingPathExtension("done")
        try Data(request.utf8).write(to: base.appendingPathExtension("request"), options: .atomic)
        let path = done.path
        let answered = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                // XCTWaiter evaluates the predicate on the main thread, where the journey waits.
                MainActor.assumeIsolated { sample?() }
                return FileManager.default.fileExists(atPath: path)
            },
            object: nil
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [answered], timeout: requestTimeout),
            .completed,
            "The posture driver did not answer \"\(request)\" within \(Int(requestTimeout)) seconds.",
            file: file,
            line: line
        )
        let outcome = try String(contentsOf: done, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(outcome, "ok", "The posture driver could not do \"\(request)\".", file: file, line: line)
    }

    /// Launch keys that have the app write the fold it reads (`LayoutAuditFoldProbe`) to a file in the driver's request
    /// directory, for `assertOffTheFold`.
    static func foldEnvironment() throws -> [String: String] {
        ["SPOONJOY_LAYOUT_AUDIT_FOLD_PATH": try foldFile().path]
    }

    /// Fails when a control or a line of text on the screen runs into the fold the app reports (`FoldAudit`), naming
    /// each, or when the app reports no fold: a screen is never cleared without one. The fold is where the system puts
    /// it, read by the app, so a fold off the screen's middle is judged where it is.
    static func assertOffTheFold(_ journey: JourneyApp, on screen: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let fold = try? readFold()
        XCTAssertNotNil(fold, "\(screen): the app reports no fold on the open Duo.", file: file, line: line)
        let measurement = try LayoutAuditCollector.measure(journey.app)
        let straddlers = fold.map { FoldAudit.straddlers(measurement.elements, drawnText: measurement.drawnText, fold: $0, screen: measurement.screen) } ?? []
        let named = straddlers.map { $0.identifier.isEmpty ? "\"\($0.label)\"" : "\($0.identifier) \"\($0.label)\"" }
        let place = fold.map { "x \(Int($0.minX))-\(Int($0.maxX))" } ?? "no fold"
        XCTAssertTrue(straddlers.isEmpty, "\(screen) puts \(straddlers.count) on the fold at \(place): \(named)", file: file, line: line)
    }

    private static func foldFile() throws -> URL {
        try requestDirectory().appendingPathComponent("fold.json")
    }

    /// The fold the app last wrote, or nil when it wrote that there is none.
    private static func readFold() throws -> SpreadDivision? {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: foldFile()), options: [.fragmentsAllowed])
        guard let values = object as? [String: Double], let minX = values["minX"], let width = values["width"] else {
            return nil
        }
        return SpreadDivision(minX: minX, width: width)
    }

    private static func requestDirectory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment[directoryVariable], !path.isEmpty else {
            throw DuoHingeError.missingDirectory
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

enum DuoHingeError: Error, CustomStringConvertible {
    case missingDirectory
    case missingScreensDirectory

    var description: String {
        switch self {
        case .missingDirectory:
            "\(DuoHinge.directoryVariable) is not set. The Duo journeys job passes the posture driver's request directory as TEST_RUNNER_\(DuoHinge.directoryVariable)."
        case .missingScreensDirectory:
            "\(DuoHinge.screensVariable) is not set. The Duo journeys job passes the posture driver's screenshot directory as TEST_RUNNER_\(DuoHinge.screensVariable)."
        }
    }
}

/// How many of one sheet were on screen each time the journey looked, with the seconds since the first look: about
/// once a second while the hinge moves, then once more after the simulator has settled. The settled look is the one
/// that counts. Two seen only while the hinge moves can be the old sheet animating away, so those looks are recorded,
/// not judged.
@MainActor
final class SheetWatch {
    private var looks: [(seconds: TimeInterval, count: Int)] = []
    private let started = Date()

    func record(_ count: Int) {
        looks.append((Date().timeIntervalSince(started), count))
    }

    /// The count at the last look.
    var settled: Int {
        looks.last?.count ?? 0
    }

    var summary: String {
        let list = looks.map { String(format: "%.1fs:%d", $0.seconds, $0.count) }.joined(separator: " ")
        return "Sheets on screen in \(looks.count) looks (seconds since the first look: how many): \(list)"
    }
}
