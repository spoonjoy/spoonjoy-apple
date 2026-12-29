import SpoonjoyCore
import XCTest

/// Holds a screen to no text cut short. Web's faces differ in width from San Francisco and New York, so the recipe,
/// cook step and kitchen are held to this at the default and the largest accessibility text size.
@MainActor
enum JourneyTruncation {
    /// Fails when a line on the page is drawn cut short with an ellipsis, or when the audit can't read the page.
    /// The cooking accessory is separate from the page and deliberately shortens its recipe title.
    static func assertNone(
        _ journey: JourneyApp, on screen: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let accessory = journey.element(JourneyID.cookingNowAccessoryBar)
        let accessoryFrame = accessory.exists ? accessory.frame : nil
        let measurement = try? LayoutAuditCollector.measure(journey.app)
        let report = measurement.map {
            pageReport(elements: $0.elements, drawnText: $0.drawnText, screen: $0.screen, accessoryFrame: accessoryFrame)
        }
        let cut = report?.textProblems.filter { $0.kind == .truncated } ?? []
        XCTAssertNotNil(report, "\(screen): the layout audit could not measure the screen.", file: file, line: line)
        XCTAssertGreaterThan(report?.drawnTextCount ?? 0, 0, "\(screen): the audit read no drawn text.", file: file, line: line)
        XCTAssertTrue(cut.isEmpty, "\(screen) cuts text short: \(cut.map { $0.drawnText ?? $0.text.identifier })", file: file, line: line)
    }

    static func pageReport(
        elements: [LayoutAuditElement], drawnText: [LayoutAuditDrawnText], screen: LayoutAuditRect, accessoryFrame: CGRect?
    ) -> LayoutAuditReport {
        let pageText = drawnText.filter { line in
            let frame = CGRect(x: line.frame.x, y: line.frame.y, width: line.frame.width, height: line.frame.height)
            return !(accessoryFrame?.contains(frame) ?? false)
        }
        return LayoutAudit.audit(elements, drawnText: pageText, screen: screen)
    }

    /// Fails unless each control in `controls` is on the screen once, wholly, carries the label given with it, and has
    /// that label read on one line (`LayoutAudit.labelLines`). The label is bound so the check knows what it measured:
    /// one identifier can carry another label in another state ("Keep cooking" for "Start cooking"). One line is claimed
    /// only from text read inside the control: a control missing, cut off, labelled otherwise, or whose label the text
    /// recognition reads only in part or not at all fails, naming what was read. For the default text size: the largest
    /// sizes wrap labels by design.
    static func assertOnOneLine(
        _ journey: JourneyApp,
        _ controls: [(identifier: String, label: String)],
        on screen: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let measurement = try? LayoutAuditCollector.measure(journey.app)
        XCTAssertNotNil(measurement, "\(screen): the layout audit could not measure the screen.", file: file, line: line)
        let failures: [String] = controls.compactMap { identifier, label in
            let matches = measurement?.elements.filter { $0.role == .interactive && $0.identifier == identifier } ?? []
            guard let measurement, let control = matches.first, matches.count == 1 else {
                return "\(identifier) is on the screen \(matches.count) times"
            }
            guard control.label == label else {
                return "\(identifier) is labelled \"\(control.label)\", not \"\(label)\""
            }
            let reading = LayoutAudit.labelLines(of: control, drawnText: measurement.drawnText, screen: measurement.screen)
            guard reading != .oneLine else {
                return nil
            }
            let frame = control.frame
            let read = measurement.drawnText.filter { text in
                let center = (x: text.frame.x + text.frame.width / 2, y: text.frame.y + text.frame.height / 2)
                return center.x >= frame.x && center.x <= frame.x + frame.width && center.y >= frame.y && center.y <= frame.y + frame.height
            }
            return "\(identifier) \"\(control.label)\" is \(reading), read as \(read.map(\.text))"
        }
        XCTAssertTrue(failures.isEmpty, "\(screen): \(failures.joined(separator: "; "))", file: file, line: line)
    }
}
