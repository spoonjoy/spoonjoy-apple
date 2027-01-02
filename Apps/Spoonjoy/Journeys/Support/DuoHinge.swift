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

    /// Whether iOS sends the keys to `app`, or nil when the simulator's log doesn't say.
    static func appHasKeys(_ app: String, file: StaticString = #filePath, line: UInt = #line) throws -> Bool? {
        switch try ask("keys \(app)", file: file, line: line) {
        case "ok": true
        case "elsewhere": false
        default: nil
        }
    }

    private static func send(
        _ request: String,
        sampling sample: (@MainActor @Sendable () -> Void)? = nil,
        file: StaticString,
        line: UInt
    ) throws {
        let outcome = try ask(request, sampling: sample, file: file, line: line)
        XCTAssertEqual(outcome, "ok", "The posture driver could not do \"\(request)\".", file: file, line: line)
    }

    private static func ask(
        _ request: String,
        sampling sample: (@MainActor @Sendable () -> Void)? = nil,
        file: StaticString,
        line: UInt
    ) throws -> String {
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
        return try String(contentsOf: done, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Launch keys that have the app answer a request for the fold it reads (`LayoutAuditFoldProbe`) with a file in the
    /// driver's request directory, for `assertOffTheFold`: where the request's token is, and where the answer goes.
    static func foldEnvironment() throws -> [String: String] {
        [
            "SPOONJOY_LAYOUT_AUDIT_FOLD_PATH": try foldFile().path,
            "SPOONJOY_LAYOUT_AUDIT_FOLD_ASK_PATH": try foldAskFile().path,
        ]
    }

    /// The Darwin notification the app's `LayoutAuditFoldProbe` answers by writing the fold it reads now.
    static let foldRequest = "app.spoonjoy.layout-audit.fold"

    /// Fails unless the screen gives positive evidence and keeps it off the fold the app reports (`FoldAudit.check`):
    /// the app answers with a fold on this screen, text recognition reads `evidence`'s phrases, and its controls are on
    /// screen, with no control or line of text running into the fold. Each failure is named for what it is, so a screen
    /// nothing could be read on is never taken for a clear one. The fold is where the system puts it, read by the app.
    static func assertOffTheFold(
        _ journey: JourneyApp,
        on screen: String,
        expecting evidence: FoldEvidence,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let answer = try requestFold()
        let measurement = try LayoutAuditCollector.measure(journey.app)
        let findings = FoldAudit.check(
            measurement.elements,
            drawnText: measurement.drawnText,
            fold: answer.fold,
            screen: measurement.screen,
            expecting: evidence
        )
        let reasons = findings.map { describe($0, answered: answer.answered) }
        XCTAssertTrue(reasons.isEmpty, "\(screen) fails its fold check: \(reasons.joined(separator: "; ")).", file: file, line: line)
    }

    /// Asks the running app for the fold it reads now, under a token of its own that the answer must repeat
    /// (`FoldAnswer`), so the fold judged is this launch's and this request's: a file an earlier launch or request left
    /// never counts. That earlier answer is deleted first; a deletion that fails for any reason but a missing file throws.
    private static func requestFold() throws -> (answered: Bool, fold: SpreadDivision?) {
        let answerFile = try foldFile()
        let token = UUID().uuidString
        do {
            try FileManager.default.removeItem(at: answerFile)
        } catch CocoaError.fileNoSuchFile {
            // No earlier answer to clear.
        }
        try Data(token.utf8).write(to: try foldAskFile(), options: .atomic)
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(foldRequest as CFString),
            nil,
            nil,
            true
        )
        let answered = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                FoldAnswer.read(try? Data(contentsOf: answerFile), request: token) != .notThisRequest
            },
            object: nil
        )
        guard XCTWaiter().wait(for: [answered], timeout: 10) == .completed,
              case .answered(let fold) = FoldAnswer.read(try? Data(contentsOf: answerFile), request: token) else {
            return (false, nil)
        }
        return (true, fold)
    }

    private static func describe(_ finding: FoldFinding, answered: Bool) -> String {
        switch finding {
        case .noFold:
            answered ? "the app reports no fold" : "the app didn't answer for its fold within 10 seconds"
        case .foldOffScreen(let fold):
            "the fold the app reports, x \(Int(fold.minX))-\(Int(fold.maxX)), lies off this screen"
        case .unreadable:
            "text recognition read no words, so text on the fold can't be judged"
        case .textNotRead(let phrases):
            "text it must show wasn't read: \(phrases)"
        case .controlsMissing(let identifiers):
            "controls it must show aren't on screen: \(identifiers)"
        case .onTheFold(let crossing):
            "\(crossing.count) on the fold: \(crossing.map(name))"
        }
    }

    private static func name(_ reference: LayoutAuditReport.ElementReference) -> String {
        reference.identifier.isEmpty ? "\"\(reference.label)\"" : "\(reference.identifier) \"\(reference.label)\""
    }

    private static func foldFile() throws -> URL {
        try requestDirectory().appendingPathComponent("fold.json")
    }

    /// The current request's token. The posture driver reads only `<n>.request` files, so this name stays clear of it.
    private static func foldAskFile() throws -> URL {
        try requestDirectory().appendingPathComponent("fold-ask.txt")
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
