import Foundation

/// The text and controls a vertical fold runs through. A page held open like a book keeps each to one side of the fold,
/// as the recipe and cook spreads do. A control is judged by its frame, the area that takes a tap. Text is judged by the
/// lines read from a screenshot, where it is drawn, so a label whose frame runs wider than its words is judged by its
/// words. Nothing else on the screen counts: a page's background, a divider or a picture may run across the fold.
public enum FoldAudit {
    /// The controls and the lines of text on screen that run into `fold`, all in the same screen points. One that
    /// reaches into the fold by no more than `LayoutAudit.tolerance` is clear of it. A control in a scroll view counts
    /// only for the part of it the scroll view shows.
    public static func straddlers(
        _ elements: [LayoutAuditElement],
        drawnText: [LayoutAuditDrawnText],
        fold: SpreadDivision,
        screen: LayoutAuditRect
    ) -> [LayoutAuditReport.ElementReference] {
        let controls = elements.compactMap { element -> LayoutAuditReport.ElementReference? in
            guard element.role == .interactive, let visible = visibleFrame(element, on: screen), runsInto(fold, visible) else {
                return nil
            }
            return LayoutAuditReport.ElementReference(element)
        }
        let lines = drawnText
            .filter { runsInto(fold, $0.frame) }
            .map(LayoutAuditReport.ElementReference.init(drawnText:))
        return controls + lines
    }

    /// Everything that keeps a screen from passing its fold check, or none. A screen passes only on positive evidence:
    /// a fold on it, words read from it, and the text and controls it must show. Each kind of failure is its own finding,
    /// so a screen nothing could be read on is told apart from one with something on the fold.
    public static func check(
        _ elements: [LayoutAuditElement],
        drawnText: [LayoutAuditDrawnText],
        fold: SpreadDivision?,
        screen: LayoutAuditRect,
        expecting evidence: FoldEvidence
    ) -> [FoldFinding] {
        var findings: [FoldFinding] = []
        var foldOnScreen: SpreadDivision?
        if let fold {
            if fold.width >= 0, fold.minX >= screen.x, fold.maxX <= screen.maxX {
                foldOnScreen = fold
            } else {
                findings.append(.foldOffScreen(fold))
            }
        } else {
            findings.append(.noFold)
        }
        let read = Set(drawnText.flatMap { words($0.text) })
        if read.isEmpty {
            findings.append(.unreadable)
        } else {
            let unread = evidence.text.filter { !Set(words($0)).isSubset(of: read) }
            if !unread.isEmpty {
                findings.append(.textNotRead(unread))
            }
        }
        let shown = Set(elements.filter { $0.role == .interactive && visibleFrame($0, on: screen) != nil }.map(\.identifier))
        let missing = evidence.controls.filter { !shown.contains($0) }
        if !missing.isEmpty {
            findings.append(.controlsMissing(missing))
        }
        if let foldOnScreen {
            let crossing = straddlers(elements, drawnText: drawnText, fold: foldOnScreen, screen: screen)
            if !crossing.isEmpty {
                findings.append(.onTheFold(crossing))
            }
        }
        return findings
    }

    /// The part of an element a person can see: inside the screen, and inside its scroll view's frame when it has one.
    private static func visibleFrame(_ element: LayoutAuditElement, on screen: LayoutAuditRect) -> LayoutAuditRect? {
        let visibleArea: LayoutAuditRect? = if let viewport = element.viewport {
            viewport.intersection(screen)
        } else {
            screen
        }
        guard let visibleArea else {
            return nil
        }
        return element.frame.intersection(visibleArea)
    }

    private static func runsInto(_ fold: SpreadDivision, _ frame: LayoutAuditRect) -> Bool {
        frame.x < fold.maxX - LayoutAudit.tolerance && frame.maxX > fold.minX + LayoutAudit.tolerance
    }

    /// A text's words, in lower case, without punctuation, so a phrase is found wherever its lines break.
    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

/// What a screen must show before its fold check counts: text read from its screenshot and controls on screen.
public struct FoldEvidence: Equatable, Sendable {
    /// Phrases that must be read. One counts as read when each of its words is among the words read, wherever its lines
    /// break.
    public let text: [String]
    /// Accessibility identifiers of controls that must show on screen, inside their scroll views.
    public let controls: [String]

    public init(text: [String], controls: [String]) {
        self.text = text
        self.controls = controls
    }
}

/// The running app's answer to a journey's request for its fold (`LayoutAuditFoldProbe`, `DuoHinge`). Each request
/// carries a token of its own, and an answer counts only when it repeats that token, so a file an earlier launch or an
/// earlier request left is never read as this one's.
public enum FoldAnswer: Equatable, Sendable {
    /// The app answered this request: its fold, or nil when it reads none.
    case answered(SpreadDivision?)
    /// Nothing answers this request: no file, a file that can't be read, or one written for another request.
    case notThisRequest

    /// The answer in `data` to the request with `token`.
    public static func read(_ data: Data?, request token: String) -> FoldAnswer {
        guard let data,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["request"] as? String == token else {
            return .notThisRequest
        }
        guard let fold = object["fold"] as? [String: Double], let minX = fold["minX"], let width = fold["width"] else {
            return .answered(nil)
        }
        return .answered(SpreadDivision(minX: minX, width: width))
    }

    /// What the app writes for the request with `token`: the token and the fold it reads, or null.
    public static func data(request token: String, fold: SpreadDivision?) -> Data {
        var object: [String: Any] = ["request": token, "fold": NSNull()]
        if let fold {
            object["fold"] = ["minX": fold.minX, "width": fold.width]
        }
        // Strings, numbers and null always serialize.
        return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}

/// One reason a screen fails its fold check (`FoldAudit.check`).
public enum FoldFinding: Equatable, Sendable {
    /// The app reported no fold.
    case noFold
    /// The fold the app reported lies outside the screen measured, so it isn't this screen's.
    case foldOffScreen(SpreadDivision)
    /// Text recognition read no words, so text on the fold can't be judged.
    case unreadable
    /// Words were read, but not these phrases.
    case textNotRead([String])
    /// These controls aren't on screen.
    case controlsMissing([String])
    /// These run into the fold.
    case onTheFold([LayoutAuditReport.ElementReference])
}
