
// Throwaway for spoonjoy-apple#837, laid over the end of FeelUITests.swift: opens each full-height sheet and taps its
// Close or Done where a finger would, at its middle. It judges nothing; the notes and pictures say what happened.
extension FeelUITests {
    func testSeeSheetsClose() throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: try XCTUnwrap(environment["OURO_FEEL_REPORT_DIR"]))
        var notes: [String] = []
        func say(_ line: String) {
            notes.append(line)
            print("SEE \(line)")
            try? notes.joined(separator: "\n").write(to: folder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        }
        func picture(_ name: String) {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
        }
        let account: (XCUIApplication) -> Void = { Self.open(Self.account, in: $0) }
        let sheets: [(Landing, String)] = [
            (Landing(name: "Font licences", parent: account, door: Self.button("settings.about.fontLicences")), "Done"),
            (Landing(name: "Blocked chefs", parent: account, door: Self.button("settings.blockedChefs")), "Done"),
            (Landing(name: "Add a recipe", parent: { _ in }, door: Self.button("kitchen.addRecipe")), "Close"),
            (Landing(name: "Add from recipe", parent: Self.tapTab("Shopping"), door: Self.button("Add from recipe")), "Close"),
        ]
        for turned in [false, true] {
            for (sheet, closeLabel) in sheets {
                let slug = sheet.name.lowercased().replacingOccurrences(of: " ", with: "-") + (turned ? "-turned" : "")
                openApp()
                sheet.parent(app)
                guard let door = wayIn(to: sheet) else {
                    say("\(slug): NOT TRIED, its way in was not on screen")
                    picture("\(slug)-no-way-in")
                    app.terminate()
                    continue
                }
                door.tap()
                let close = app.buttons.matching(NSPredicate(format: "label == %@", closeLabel)).firstMatch
                guard close.waitForExistence(timeout: 15) else {
                    say("\(slug): NOT TRIED, no \(closeLabel) button came up")
                    picture("\(slug)-no-button")
                    app.terminate()
                    continue
                }
                if turned { XCUIDevice.shared.orientation = .landscapeLeft }
                Thread.sleep(forTimeInterval: 3)
                picture("\(slug)-1-open")
                let frame = close.frame
                say("\(slug): \(closeLabel) at \(frame.debugDescription) in a window of \(app.windows.firstMatch.frame.debugDescription), hittable \(close.isHittable)")
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
                let shut = close.waitForNonExistence(timeout: 6)
                Thread.sleep(forTimeInterval: 1)
                picture("\(slug)-2-after-tap")
                say("\(slug): \(shut ? "CLOSED" : "STILL OPEN") after one tap; the app is \(app.state == .runningForeground ? "in front" : "not in front")")
                XCUIDevice.shared.press(.home)
                app.terminate()
            }
        }
        XCUIDevice.shared.orientation = .portrait
        say("finished")
    }
}
