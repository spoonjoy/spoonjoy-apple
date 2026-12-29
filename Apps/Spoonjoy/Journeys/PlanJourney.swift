import SpoonjoyCore
import UIKit
import XCTest

/// Throwaway for spoonjoy-apple#566, in place of the plan journey: people-as-agents use the app live. Each test signs one
/// of them in, then does what each file in `WALK_DIR/in` says and answers in `WALK_DIR/out` with a picture and the words
/// on the screen. It judges nothing.
@MainActor
final class PlanJourney: JourneyTestCase {
    private var walk: URL!
    private var seat = ""
    private var spoken: [CGRect] = []
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// Somebody new, from the signed-out screen, with nothing saved.
    func test1New() async throws {
        try begin("new")
        let account = try JourneyAccounts.account(1)
        let journey = JourneyApp.launchFresh()
        try listen(journey, account: account)
    }

    /// Somebody cooking tonight, who reads at a large text size.
    func test2Cook() async throws {
        try begin("cook")
        let account = try JourneyAccounts.account(2)
        try await stock(account)
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout))
        journey.app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        journey.relaunch()
        try listen(journey, account: nil)
    }

    /// Somebody who can't see the screen, and gets only what VoiceOver would read.
    func test3VoiceOver() async throws {
        try begin("voiceover")
        let account = try JourneyAccounts.account(3)
        try await stock(account)
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout))
        try listen(journey, account: nil)
    }

    private func begin(_ name: String) throws {
        walk = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["WALK_DIR"]))
        seat = name
        executionTimeAllowance = 7200
    }

    private func stock(_ account: JourneyAccount) async throws {
        let qa = try await JourneyQAClient.signIn(account)
        func step(_ number: Int, _ title: String, _ words: String, _ minutes: Int?, _ things: [(Double, String, String)]) -> RecipeStepDraft {
            RecipeStepDraft(
                stepNum: number, stepTitle: title, description: words, duration: minutes,
                ingredients: things.map { RecipeIngredientDraft(quantity: $0.0, unit: $0.1, name: $0.2) }, outputStepNums: []
            )
        }
        let soup = try await qa.createRecipe(
            title: "Red Lentil Soup", description: "A weeknight soup with lemon at the end.", servings: "4",
            steps: [
                step(1, "Soften the onion", "Cook the onion in the oil over medium heat until it is soft.", 8, [(1, "whole", "yellow onion"), (2, "tbsp", "olive oil")]),
                step(2, "Simmer the lentils", "Add the lentils, cumin and stock. Simmer until the lentils fall apart.", 20, [(1.5, "cup", "red lentils"), (2, "tsp", "ground cumin"), (6, "cup", "vegetable stock")]),
                step(3, "Finish with lemon", "Take it off the heat and stir in the lemon juice.", nil, [(1, "whole", "lemon")]),
            ]
        )
        _ = try await qa.createRecipe(
            title: "Skillet Cornbread", description: "Crisp at the edges.", servings: "8",
            steps: [
                step(1, "Mix the batter", "Whisk everything together until just combined.", nil, [(1.5, "cup", "cornmeal"), (1, "cup", "buttermilk"), (2, "whole", "eggs")]),
                step(2, "Bake", "Bake in a hot buttered skillet at 425 degrees until golden.", 22, [(3, "tbsp", "butter")]),
            ]
        )
        let book = try await qa.createCookbook(title: "Weeknights")
        try await qa.addRecipe(soup, toCookbook: book)
        try await qa.addShoppingItem(name: "coffee", quantity: 1, unit: "bag")
    }

    // MARK: One instruction at a time

    private func listen(_ journey: JourneyApp, account: JourneyAccount?) throws {
        continueAfterFailure = true
        let files = FileManager.default
        var number = 0
        var notes: [String] = []
        while true {
            Thread.sleep(forTimeInterval: 1.5)
            try answer(journey.app, number, notes)
            number += 1
            let order = walk.appendingPathComponent("in/\(seat)-\(number).txt")
            // The first may take longer, because somebody has to notice that a Mac has come.
            let deadline = Date().addingTimeInterval(number == 1 ? 1800 : 900)
            while !files.fileExists(atPath: order.path) {
                guard Date() < deadline else { return }
                Thread.sleep(forTimeInterval: 0.5)
            }
            notes = []
            for line in try String(contentsOf: order, encoding: .utf8).split(separator: "\n") {
                let words = line.split(separator: " ", maxSplits: 1).map(String.init)
                if words[0] == "leave" { return }
                notes.append("\(line): \(act(words[0], words.count > 1 ? words[1] : "", journey, account))")
            }
        }
    }

    private func act(_ verb: String, _ rest: String, _ journey: JourneyApp, _ account: JourneyAccount?) -> String {
        let app = journey.app
        let numbers = rest.split(separator: " ").compactMap { Double($0) }
        switch verb {
        case "tap" where numbers.count == 2:
            at(app, numbers[0], numbers[1]).tap()
        case "hold" where numbers.count == 2:
            at(app, numbers[0], numbers[1]).press(forDuration: 1.2)
        case "drag" where numbers.count == 4:
            at(app, numbers[0], numbers[1]).press(forDuration: 0.05, thenDragTo: at(app, numbers[2], numbers[3]))
        case "activate" where numbers.count == 1:
            let index = Int(numbers[0]) - 1
            guard spoken.indices.contains(index) else { return "there is no item with that number" }
            at(app, spoken[index].midX, spoken[index].midY).tap()
        case "next-page", "previous-page":
            let screen = app.frame
            let low = at(app, screen.midX, screen.height * 0.72), high = at(app, screen.midX, screen.height * 0.3)
            if verb == "next-page" { low.press(forDuration: 0.05, thenDragTo: high) } else { high.press(forDuration: 0.05, thenDragTo: low) }
        case "type":
            let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
            guard focused.waitForExistence(timeout: 3) else { return "nothing is ready for typing" }
            focused.typeText(rest.replacingOccurrences(of: "\\n", with: "\n"))
        case "erase" where numbers.count == 1:
            let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
            guard focused.exists else { return "nothing is ready for typing" }
            focused.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: min(200, Int(numbers[0]))))
        case "wait":
            Thread.sleep(forTimeInterval: min(60, numbers.first ?? 2))
        case "home":
            XCUIDevice.shared.press(.home)
        case "reopen":
            app.activate()
        case "sign-in":
            guard let account else { return "already signed in" }
            guard journey.element(JourneyID.passwordSignIn).exists else { return "this isn't the sign-in screen" }
            journey.signIn(as: account.username, password: account.password)
            _ = journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout)
        default:
            return "not understood"
        }
        return "done"
    }

    /// A system question is drawn by the system, so a touch on it goes there: touching the app would answer it by itself.
    private func at(_ app: XCUIApplication, _ x: Double, _ y: Double) -> XCUICoordinate {
        let target = springboard.alerts.firstMatch.exists || app.state != .runningForeground ? springboard : app
        return target.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func answer(_ app: XCUIApplication, _ number: Int, _ notes: [String]) throws {
        let out = walk.appendingPathComponent("out"), name = "\(seat)-\(number)"
        let shot = XCUIScreen.main.screenshot()
        try shot.pngRepresentation.write(to: walk.appendingPathComponent("full/\(name).png"))
        let image = shot.image
        let alert = springboard.alerts.firstMatch
        let front = app.state == .runningForeground
        let size = front ? app.frame.size : springboard.frame.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        try small.write(to: out.appendingPathComponent("\(name).jpg"))

        spoken = []
        var lines: [String] = []
        let root: XCUIElement = alert.exists ? alert : (front ? app : springboard)
        if let tree = try? root.snapshot() { read(tree, on: CGRect(origin: .zero, size: size), into: &lines) }
        let text = notes.map { "> \($0)" } + (front ? [] : ["(The app is not in front.)"]) + lines
        try text.joined(separator: "\n").write(to: out.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
        try Data().write(to: out.appendingPathComponent("\(name).done"))
    }

    /// The elements VoiceOver would stop at, in order: a control is one stop, with whatever is inside it.
    private func read(_ element: any XCUIElementSnapshot, on screen: CGRect, into lines: inout [String]) {
        let kinds: [XCUIElement.ElementType: String] = [
            .button: "button", .link: "link", .textField: "text field", .secureTextField: "secure text field", .searchField: "search field",
            .textView: "text field", .switch: "switch", .toggle: "switch", .slider: "adjustable", .stepper: "adjustable", .image: "image",
            .staticText: "", .tab: "tab", .menuItem: "button", .segmentedControl: "", .key: "key", .cell: "", .other: "",
        ]
        let controls: Set<XCUIElement.ElementType> = [.button, .link, .textField, .secureTextField, .searchField, .textView, .switch, .toggle, .slider, .menuItem, .tab]
        if element.elementType == .keyboard { lines.append("(The keyboard is up.)"); return }
        let isControl = controls.contains(element.elementType)
        let value = (element.value as? String) ?? ""
        let label = element.label.isEmpty ? (element.placeholderValue ?? "") : element.label
        let shown = element.frame.width > 1 && element.frame.height > 1 && screen.contains(CGPoint(x: element.frame.midX, y: element.frame.midY))
        let hidden = element.identifier.hasPrefix("journey.")
        // A container that names its content is read only when nothing inside it is.
        let speaks = isControl || (element.children.isEmpty && !label.isEmpty)
        if speaks, shown, !hidden, let kind = kinds[element.elementType] {
            spoken.append(element.frame)
            var said = [label.isEmpty ? "(no name)" : label]
            if !value.isEmpty, value != label { said.append(value) }
            if !kind.isEmpty { said.append(kind) }
            if element.isSelected { said.append("selected") }
            if !element.isEnabled { said.append("dimmed") }
            lines.append("\(spoken.count). " + said.joined(separator: ", "))
        }
        if !isControl { for child in element.children { read(child, on: screen, into: &lines) } }
    }
}
