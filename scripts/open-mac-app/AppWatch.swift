import Foundation

/// What the check can do to the app it opened. NSRunningApplication is one, and its two ways to end an app reach that
/// app alone. Never end it by number: kill() takes any number, and -1, the number of an app that has already gone,
/// means everything this user is running.
protocol OpenedApp {
    var processIdentifier: pid_t { get }
    var isTerminated: Bool { get }
    func terminate() -> Bool
    func forceTerminate() -> Bool
}

/// Watches an app that was just opened: it has to show a window, stay open, and quit when asked.
struct AppWatch {
    enum Result: Equatable {
        case opened
        /// It had gone, so there was nothing to end.
        case stopped(String)
        /// It was still there, so it was ended.
        case stuck(String)
    }

    // A hosted Mac is slow, so the limits are generous.
    static let windowLimit = 180.0
    static let staysOpenFor = 20.0
    static let quitLimit = 60.0

    let app: any OpenedApp
    let hasWindow: (pid_t) -> Bool
    /// Waits at most this many seconds for the condition, and returns whether it came.
    let wait: (Double, () -> Bool) -> Bool
    /// Keeps what a stuck app was doing.
    let sample: (pid_t) -> Void

    func result() -> Result {
        let number = app.processIdentifier
        let gone = { number <= 0 || app.isTerminated }
        guard !gone() else { return .stopped("as soon as it opened") }

        _ = wait(Self.windowLimit) { hasWindow(number) || gone() }
        guard !gone() else { return .stopped("before it showed a window") }
        guard hasWindow(number) else { return end(number, "it showed no window in \(Int(Self.windowLimit)) seconds") }

        guard !wait(Self.staysOpenFor, gone) else {
            return .stopped("within \(Int(Self.staysOpenFor)) seconds of showing a window")
        }

        // Only a main thread that is still answering can quit.
        _ = app.terminate()
        guard wait(Self.quitLimit, gone) else { return end(number, "it is frozen: it did not quit when asked") }
        return .opened
    }

    private func end(_ number: pid_t, _ reason: String) -> Result {
        sample(number)
        _ = app.forceTerminate()
        return .stuck(reason)
    }
}
