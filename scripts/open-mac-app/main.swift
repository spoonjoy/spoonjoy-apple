// The part of open-mac-app.sh that opens the app and watches it.

import AppKit

extension NSRunningApplication: OpenedApp {}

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

func wait(_ seconds: Double, until condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() {
        guard Date() < deadline else { return false }
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    }
    return true
}

func hasWindow(_ number: pid_t) -> Bool {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.contains { window in
        let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
        return window[kCGWindowOwnerPID as String] as? pid_t == number
            && window[kCGWindowLayer as String] as? Int == 0
            && bounds["Width", default: 0] >= 200 && bounds["Height", default: 0] >= 200
    }
}

func sample(_ number: pid_t) {
    let sample = Process()
    sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
    sample.arguments = ["\(number)", "3", "-file", output.appendingPathComponent("\(name).sample.txt").path]
    if (try? sample.run()) != nil, !wait(60, until: { !sample.isRunning }) { sample.terminate() }
}

/// macOS writes a crash report a little after the crash.
func keepCrashReports() {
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
}

let configuration = NSWorkspace.OpenConfiguration()
configuration.createsNewApplicationInstance = true
configuration.addsToRecentItems = false

var app: NSRunningApplication?
var refusal: Error?
NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { opened, error in
    DispatchQueue.main.async { (app, refusal) = (opened, error) }
}
guard wait(AppWatch.windowLimit, until: { app != nil || refusal != nil }) else { fail("macOS did not open \(name) in \(Int(AppWatch.windowLimit)) seconds") }
guard let app else { fail("macOS would not open \(name): \(refusal.map { "\($0)" } ?? "no reason given")") }
say("macOS opened \(name)")

switch AppWatch(app: app, hasWindow: hasWindow, wait: wait, sample: sample).result() {
case .opened:
    say("\(name) showed a window, stayed open for \(Int(AppWatch.staysOpenFor)) seconds and quit when asked")
case .stopped(let when):
    keepCrashReports()
    fail("\(name) stopped running \(when)")
case .stuck(let reason):
    fail("\(name) was ended, because \(reason)")
}
