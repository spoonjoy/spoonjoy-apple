import Testing
@testable import SpoonjoyCore

@Suite("Fold audit")
struct FoldAuditTests {
    /// The open Duo held like a book, with its fold off the middle of a 1300-point screen.
    private let screen = LayoutAuditRect(x: 0, y: 0, width: 1300, height: 900)
    private let fold = SpreadDivision(minX: 600, width: 0)

    private func control(_ identifier: String, _ frame: LayoutAuditRect, viewport: LayoutAuditRect? = nil) -> LayoutAuditElement {
        LayoutAuditElement(index: 0, ancestors: [], role: .interactive, type: "button", identifier: identifier, label: identifier, frame: frame, viewport: viewport, container: nil)
    }

    @Test("a control across the fold, or into the hinge's band, runs into it; one clear of it, or touching it, does not")
    func controlsAcrossTheFold() {
        let across = control("across", .init(x: 500, y: 100, width: 200, height: 44))
        let left = control("left", .init(x: 100, y: 100, width: 495, height: 44))
        let touching = control("touching", .init(x: 600.4, y: 200, width: 300, height: 44))
        let inBand = control("inBand", .init(x: 560, y: 300, width: 35, height: 44))
        let band = SpreadDivision(minX: 590, width: 20)

        #expect(FoldAudit.straddlers([across, left, touching], drawnText: [], fold: fold, screen: screen).map(\.identifier) == ["across"])
        #expect(FoldAudit.straddlers([inBand, left], drawnText: [], fold: band, screen: screen).map(\.identifier) == ["inBand", "left"])
    }

    @Test("text is judged by the lines drawn: a line across the fold runs into it, a wide label with short words does not")
    func drawnTextAcrossTheFold() {
        let wideLabel = LayoutAuditElement(index: 1, ancestors: [], role: .text, type: "staticText", identifier: "", label: "Kitchen sign-in", frame: .init(x: 200, y: 50, width: 900, height: 24), viewport: nil, container: nil)
        let lines = [
            LayoutAuditDrawnText(text: "Kitchen sign-in", frame: .init(x: 200, y: 50, width: 160, height: 24)),
            LayoutAuditDrawnText(text: "Keep the good recipes close.", frame: .init(x: 200, y: 90, width: 520, height: 40))
        ]

        #expect(FoldAudit.straddlers([wideLabel], drawnText: lines, fold: fold, screen: screen).map(\.label) == ["Keep the good recipes close."])
    }

    @Test("a control in a scroll view counts for the part the scroll view shows")
    func scrolledControls() {
        let page = LayoutAuditRect(x: 0, y: 0, width: 580, height: 900)
        let clipped = control("clipped", .init(x: 400, y: 100, width: 400, height: 44), viewport: page)
        let hidden = control("hidden", .init(x: 500, y: 100, width: 200, height: 44), viewport: .init(x: 0, y: 0, width: 400, height: 900))
        let offScreen = control("offScreen", .init(x: 500, y: 100, width: 200, height: 44), viewport: .init(x: 1400, y: 0, width: 400, height: 900))
        let shown = control("shown", .init(x: 500, y: 100, width: 200, height: 44), viewport: .init(x: 0, y: 0, width: 1300, height: 900))

        #expect(FoldAudit.straddlers([clipped, hidden, offScreen, shown], drawnText: [], fold: fold, screen: screen).map(\.identifier) == ["shown"])
    }
}
