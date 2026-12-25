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
            let visibleArea: LayoutAuditRect? = if let viewport = element.viewport {
                viewport.intersection(screen)
            } else {
                screen
            }
            guard element.role == .interactive,
                  let visibleArea,
                  let visible = element.frame.intersection(visibleArea),
                  runsInto(fold, visible) else {
                return nil
            }
            return LayoutAuditReport.ElementReference(element)
        }
        let lines = drawnText
            .filter { runsInto(fold, $0.frame) }
            .map(LayoutAuditReport.ElementReference.init(drawnText:))
        return controls + lines
    }

    private static func runsInto(_ fold: SpreadDivision, _ frame: LayoutAuditRect) -> Bool {
        frame.x < fold.maxX - LayoutAudit.tolerance && frame.maxX > fold.minX + LayoutAudit.tolerance
    }
}
