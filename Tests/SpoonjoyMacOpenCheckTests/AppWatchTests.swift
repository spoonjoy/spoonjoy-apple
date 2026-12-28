import Foundation
import Testing
@testable import SpoonjoyMacOpenCheck

/// The check that opens the Mac app before its build is uploaded (scripts/open-mac-app), over a pretend app: nothing
/// here opens or ends a process.
@Suite struct AppWatchTests {
    final class PretendApp: OpenedApp {
        var processIdentifier: pid_t = 4242
        var isTerminated = false
        var quitsWhenAsked = true
        var asked = 0
        var ended = 0

        func terminate() -> Bool {
            asked += 1
            isTerminated = quitsWhenAsked
            return true
        }

        func forceTerminate() -> Bool {
            ended += 1
            isTerminated = true
            return true
        }
    }

    /// Runs the check over a pretend clock. `window` and `stops` are the seconds at which the app shows a window and stops.
    func watch(_ app: PretendApp, window: Double?, stops: Double? = nil) -> (result: AppWatch.Result, sampled: [pid_t]) {
        var now = 0.0
        var sampled: [pid_t] = []
        let result = AppWatch(
            app: app,
            hasWindow: { _ in window.map { now >= $0 } ?? false },
            wait: { seconds, condition in
                let deadline = now + seconds
                while !condition() {
                    guard now < deadline else { return false }
                    now += 1
                    if let stops, now >= stops { app.isTerminated = true }
                }
                return true
            },
            sample: { sampled.append($0) }
        ).result()
        return (result, sampled)
    }

    @Test func anAppThatShowsAWindowStaysAndQuitsPasses() {
        let app = PretendApp()
        #expect(watch(app, window: 3).result == .opened)
        #expect(app.asked == 1 && app.ended == 0)
    }

    /// An app that has gone reads as -1, or still gives its old number, which another process may have by now.
    @Test(arguments: [(-1, false), (-1, true), (0, false), (4242, true)] as [(pid_t, Bool)])
    func anAppGoneBeforeTheCheckLooksHasStoppedAndNothingIsEnded(number: pid_t, isTerminated: Bool) {
        let app = PretendApp()
        app.processIdentifier = number
        app.isTerminated = isTerminated
        let (result, sampled) = watch(app, window: nil)
        #expect(result == .stopped("as soon as it opened"))
        #expect(app.asked == 0 && app.ended == 0 && sampled.isEmpty)
    }

    @Test(arguments: [(nil, "before it showed a window"), (2, "within 20 seconds of showing a window")] as [(Double?, String)])
    func anAppThatCrashesHasStoppedAndNothingIsEnded(window: Double?, when: String) {
        let app = PretendApp()
        #expect(watch(app, window: window, stops: 9).result == .stopped(when))
        #expect(app.asked == 0 && app.ended == 0)
    }

    @Test func anAppWithNoWindowIsEnded() {
        let app = PretendApp()
        let (result, sampled) = watch(app, window: nil)
        #expect(result == .stuck("it showed no window in 180 seconds"))
        #expect(app.asked == 0 && app.ended == 1 && sampled == [4242])
    }

    @Test func aFrozenAppIsEnded() {
        let app = PretendApp()
        app.quitsWhenAsked = false
        let (result, sampled) = watch(app, window: 1)
        #expect(result == .stuck("it is frozen: it did not quit when asked"))
        #expect(app.asked == 1 && app.ended == 1 && sampled == [4242])
    }
}
