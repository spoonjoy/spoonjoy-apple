import SpoonjoyCore
import XCTest

/// Holds a screen to no text cut short. Web's faces differ in width from San Francisco and New York, so the recipe,
/// cook step and kitchen are held to this at the default and the largest accessibility text size.
@MainActor
enum JourneyTruncation {
    /// Fails when a line on the screen is drawn cut short with an ellipsis, read from a screenshot by the layout audit
    /// (`LayoutAuditCollector`), naming each cut line, or when the audit can't read the screen.
    static func assertNone(
        _ journey: JourneyApp, on screen: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let report = try? LayoutAuditCollector.measure(journey.app).report
        let cut = report?.textProblems.filter { $0.kind == .truncated } ?? []
        XCTAssertNotNil(report, "\(screen): the layout audit could not measure the screen.", file: file, line: line)
        XCTAssertGreaterThan(report?.drawnTextCount ?? 0, 0, "\(screen): the audit read no drawn text.", file: file, line: line)
        XCTAssertTrue(cut.isEmpty, "\(screen) cuts text short: \(cut.map { $0.drawnText ?? $0.text.identifier })", file: file, line: line)
    }

    /// Fails when one of the controls named by `identifiers` draws its label broken over lines
    /// (`LayoutAudit.wrappedLabels`), or is not on the screen to measure. For the default text size: the largest sizes
    /// wrap labels by design.
    static func assertOnOneLine(
        _ journey: JourneyApp, _ identifiers: [String], on screen: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let measurement = try? LayoutAuditCollector.measure(journey.app)
        XCTAssertNotNil(measurement, "\(screen): the layout audit could not measure the screen.", file: file, line: line)
        let measured = Set(measurement?.elements.map(\.identifier) ?? [])
        let missing = identifiers.filter { !measured.contains($0) }
        XCTAssertTrue(missing.isEmpty, "\(screen): \(missing) not on the screen to measure.", file: file, line: line)
        let wrapped = measurement.map { LayoutAudit.wrappedLabels($0.elements, drawnText: $0.drawnText, screen: $0.screen) } ?? []
        let named = wrapped.filter { identifiers.contains($0.identifier) }
        XCTAssertTrue(named.isEmpty, "\(screen) breaks a button's label over lines: \(named.map(\.label))", file: file, line: line)
    }
}
