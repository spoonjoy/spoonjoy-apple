import Foundation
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

    // MARK: The check, which passes only on positive evidence

    private let signIn = FoldEvidence(text: ["Keep the good recipes close."], controls: ["field", "button"])
    private let welcome = [
        LayoutAuditDrawnText(text: "Keep the good", frame: .init(x: 40, y: 90, width: 300, height: 40)),
        LayoutAuditDrawnText(text: "recipes close.", frame: .init(x: 40, y: 140, width: 300, height: 40))
    ]

    private func check(
        _ elements: [LayoutAuditElement],
        _ drawnText: [LayoutAuditDrawnText],
        fold: SpreadDivision? = SpreadDivision(minX: 600, width: 0)
    ) -> [FoldFinding] {
        FoldAudit.check(elements, drawnText: drawnText, fold: fold, screen: screen, expecting: signIn)
    }

    @Test("a screen with its text read and its controls shown, all clear of the fold, passes")
    func clearWithEvidence() {
        let field = control("field", .init(x: 700, y: 300, width: 400, height: 44))
        let button = control("button", .init(x: 700, y: 360, width: 400, height: 44))

        #expect(check([field, button], welcome) == [])
    }

    @Test("an empty measurement fails as unreadable with its controls missing, never as clear")
    func emptyMeasurement() {
        #expect(check([], []) == [.unreadable, .controlsMissing(["field", "button"])])
    }

    @Test("a partial measurement names the text not read and the control missing, apart from what crosses the fold")
    func partialMeasurement() {
        let field = control("field", .init(x: 500, y: 300, width: 400, height: 44))
        let lines = [LayoutAuditDrawnText(text: "Kitchen sign-in", frame: .init(x: 40, y: 50, width: 160, height: 24))]

        #expect(check([field], lines) == [
            .textNotRead(["Keep the good recipes close."]),
            .controlsMissing(["button"]),
            .onTheFold([LayoutAuditReport.ElementReference(field)])
        ])
    }

    @Test("a control scrolled out of its page counts as missing")
    func scrolledAway() {
        let field = control("field", .init(x: 700, y: 300, width: 400, height: 44))
        let button = control("button", .init(x: 700, y: 1000, width: 400, height: 44), viewport: .init(x: 620, y: 0, width: 680, height: 900))

        #expect(check([field, button], welcome) == [.controlsMissing(["button"])])
    }

    @Test("no fold, or one outside this screen, fails before anything is judged against it")
    func foldNotThisScreens() {
        let field = control("field", .init(x: 500, y: 300, width: 400, height: 44))
        let button = control("button", .init(x: 700, y: 360, width: 400, height: 44))
        let elsewhere = SpreadDivision(minX: 1400, width: 20)

        #expect(check([field, button], welcome, fold: nil) == [.noFold])
        #expect(check([field, button], welcome, fold: elsewhere) == [.foldOffScreen(elsewhere)])
        #expect(check([field, button], welcome, fold: SpreadDivision(minX: 600, width: -1)) == [.foldOffScreen(SpreadDivision(minX: 600, width: -1))])
    }

    // MARK: The app's answer, which counts only for the request it answers

    @Test("an answer to this request reads back as the app wrote it, a fold or none")
    func answerToThisRequest() {
        let fold = SpreadDivision(minX: 1426, width: 0)

        #expect(FoldAnswer.read(FoldAnswer.data(request: "now", fold: fold), request: "now") == .answered(fold))
        #expect(FoldAnswer.read(FoldAnswer.data(request: "now", fold: nil), request: "now") == .answered(nil))
    }

    @Test("a stale answer never counts: one left for an earlier request, or in the format an earlier build wrote")
    func staleAnswer() {
        let earlier = FoldAnswer.data(request: "earlier", fold: SpreadDivision(minX: 600, width: 0))
        let tokenless = Data(#"{"minX":600,"width":0}"#.utf8)

        #expect(FoldAnswer.read(earlier, request: "now") == .notThisRequest)
        #expect(FoldAnswer.read(tokenless, request: "now") == .notThisRequest)
    }

    @Test("no file, or one that isn't an answer, answers nothing")
    func noAnswer() {
        #expect(FoldAnswer.read(nil, request: "now") == .notThisRequest)
        #expect(FoldAnswer.read(Data("half-writ".utf8), request: "now") == .notThisRequest)
        #expect(FoldAnswer.read(Data("null".utf8), request: "now") == .notThisRequest)
    }
}
