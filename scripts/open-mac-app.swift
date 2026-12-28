// The part of open-mac-app.sh that opens the app and watches it. A hosted Mac is slow, so the limits are generous.

import AppKit

let windowLimit = 180.0
let staysOpenFor = 20.0
let quitLimit = 60.0

let appURL = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let name = appURL.deletingPathExtension().lastPathComponent
let started = Date()

func say(_ text: String) {
    print("\(Int(Date().timeIntervalSince(started)))s: \(text)")
    fflush(stdout)
}

func fail(_ reason: String) -> Never {
    say("FAILED: \(reason)")
    exit(1)
}

/// Waits until `condition` holds, for at most `seconds`, and returns whether it did.
func wait(_ seconds: Double, until condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() {
        guard Date() < deadline else { return false }
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    }
    return true
}

func hasWindow(_ pid: pid_t) -> Bool {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.contains { window in
        let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
        return window[kCGWindowOwnerPID as String] as? pid_t == pid
            && window[kCGWindowLayer as String] as? Int == 0
            && bounds["Width", default: 0] >= 200 && bounds["Height", default: 0] >= 200
    }
}

/// Keeps the crash report of an app that died.
func died(_ when: String) -> Never {
    let reports = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
    _ = wait(30) {
        let found = (try? FileManager.default.contentsOfDirectory(at: reports, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let ours = found.filter { report in
            let created = (try? report.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            return report.lastPathComponent.hasPrefix(name) && created >= started
        }
        for report in ours {
            try? FileManager.default.copyItem(at: report, to: output.appendingPathComponent(report.lastPathComponent))
        }
        return !ours.isEmpty
    }
    fail("\(name) stopped running \(when)")
}

/// Keeps what a stuck app was doing, then ends it.
func stuck(_ app: NSRunningApplication, _ reason: String) -> Never {
    let sample = Process()
    sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
    sample.arguments = ["\(app.processIdentifier)", "3", "-file", output.appendingPathComponent("\(name).sample.txt").path]
    if (try? sample.run()) != nil, !wait(60, until: { !sample.isRunning }) { sample.terminate() }
    // Ends this app alone. kill() would take any number, and -1 is everything this user is running.
    _ = app.forceTerminate()
    fail(reason)
}

let configuration = NSWorkspace.OpenConfiguration()
configuration.createsNewApplicationInstance = true
configuration.addsToRecentItems = false
// Leaves the keyboard with whoever is using this Mac.
configuration.activates = false

var app: NSRunningApplication?
var refusal: Error?
NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { opened, error in
    DispatchQueue.main.async { (app, refusal) = (opened, error) }
}
guard wait(windowLimit, until: { app != nil || refusal != nil }) else { fail("macOS did not open \(name) in \(Int(windowLimit)) seconds") }
guard let app else { fail("macOS would not open \(name): \(refusal.map { "\($0)" } ?? "no reason given")") }
let pid = app.processIdentifier
// An app that has already gone has -1 for its number.
guard pid > 0 else { died("as soon as it opened") }
say("\(name) is running")

_ = wait(windowLimit) { hasWindow(pid) || app.isTerminated }
guard !app.isTerminated else { died("before it showed a window") }
guard hasWindow(pid) else { stuck(app, "\(name) showed no window in \(Int(windowLimit)) seconds") }
say("\(name) has a window")

guard !wait(staysOpenFor, until: { app.isTerminated }) else { died("within \(Int(staysOpenFor)) seconds of showing a window") }

// Only a main thread that is still answering can quit.
_ = app.terminate()
guard wait(quitLimit, until: { app.isTerminated }) else { stuck(app, "\(name) is frozen: it did not quit when asked") }
say("\(name) stayed open for \(Int(staysOpenFor)) seconds and quit when asked")
