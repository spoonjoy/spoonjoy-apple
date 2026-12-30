import Foundation
import SpoonjoyCore
import XCTest

/// Throwaway: sign-in and Search on an iPhone Duo for spoonjoy-apple#673. Every picture is the Mac's, of both displays.
@MainActor
final class SeeDuo: JourneyTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = true
        executionTimeAllowance = 4200
    }

    private func note(_ text: String) {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SEE_OUT"] ?? "", isDirectory: true)
        let file = folder.appendingPathComponent("notes-\(ProcessInfo.processInfo.environment["SEE_WALK"] ?? "duo").txt")
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        print("SEE \(text)")
        try? (old + text + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    private func signIn(_ journey: JourneyApp, _ name: String) throws {
        let there = journey.element(JourneyID.passwordSignIn).waitForExistence(timeout: 30)
        pause(1)
        let window = journey.app.windows.firstMatch.frame
        let ids = [JourneyID.signInIdentifier, JourneyID.signInPassword, JourneyID.passwordSignIn, JourneyID.signInStatus, JourneyID.signInSettings, JourneyID.signInServer]
        let frames = ids.map { id -> String in
            let element = journey.element(id)
            guard element.exists else { return "\(id) missing" }
            return "\(id) x \(Int(element.frame.minX))-\(Int(element.frame.maxX))"
        }
        note("\(name): sign-in there \(there); window \(Int(window.width)) x \(Int(window.height)), middle \(Int(window.midX)); \(frames.joined(separator: "; "))")
        try DuoHinge.shot("duo-\(name)")
    }

    private func size(_ journey: JourneyApp, _ size: String?) {
        let key = "-UIPreferredContentSizeCategoryName"
        if let index = journey.app.launchArguments.firstIndex(of: key) { journey.app.launchArguments.removeSubrange(index...(index + 1)) }
        if let size { journey.app.launchArguments += [key, "UICTContentSizeCategory\(size)"] }
    }

    func testSignInAndSearchOnTheDuo() async throws {
        let account = try JourneyAccounts.account(Int(ProcessInfo.processInfo.environment["SEE_ACCOUNT"] ?? "") ?? 1)
        try DuoHinge.set(.closed)
        XCUIDevice.shared.orientation = .portrait
        let journey = JourneyApp.launchFresh()
        try signIn(journey, "sign-in-shut")
        try DuoHinge.set(.open)
        try signIn(journey, "sign-in-opened-while-showing")
        journey.relaunch()
        try signIn(journey, "sign-in-launched-open")

        let name = journey.element(JourneyID.signInIdentifier)
        if name.exists { name.tap(); name.typeText("nobody-at-all") }
        try signIn(journey, "sign-in-typing")
        let word = journey.element(JourneyID.signInPassword)
        if word.exists { word.tap(); word.typeText("not-a-password") }
        app(journey, tapOrReturn: JourneyID.passwordSignIn)
        pause(12)
        try signIn(journey, "sign-in-refused")

        journey.relaunch()
        try DuoHinge.rotateRight()
        try signIn(journey, "sign-in-turned-once")
        try DuoHinge.rotateRight()
        try signIn(journey, "sign-in-turned-twice")
        try DuoHinge.rotateRight()
        try DuoHinge.rotateRight()
        for step in ["XXXL", "AccessibilityXL"] {
            size(journey, step)
            journey.relaunch()
            try signIn(journey, "sign-in-text-\(step)")
        }
        size(journey, nil)

        _ = try await ParityCapture.seed(account)
        try DuoHinge.installSession(try await JourneyQAClient.nativeSession(account))
        journey.relaunch()
        note("kitchen after the session went in: \(journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: 45))")
        try search(journey, "search-open")
        try DuoHinge.rotateRight()
        try search(journey, "search-open-turned")
        try DuoHinge.set(.closed)
        try search(journey, "search-shut")
        note("walk complete")
    }

    private func app(_ journey: JourneyApp, tapOrReturn id: String) {
        let button = journey.element(id)
        if button.exists, button.isHittable { button.tap() } else { journey.pressReturn() }
    }

    private func search(_ journey: JourneyApp, _ name: String) throws {
        if let url = URL(string: "spoonjoy://search?q=lemon") { journey.openLink(url) }
        _ = journey.element(JourneyID.searchResult).waitForExistence(timeout: 30)
        pause(2)
        let line = journey.copy("Results for lemon")
        let books = journey.app.buttons["Books"].firstMatch
        note("\(name): Results line \(line.exists ? "\(line.frame)" : "missing"); Books \(books.exists ? "\(books.frame)" : "missing")")
        try DuoHinge.shot("duo-\(name)")
    }
}
