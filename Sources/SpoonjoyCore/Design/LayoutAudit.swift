import Foundation

/// Judges a screen's layout from what the UI test measured: the element frames an accessibility snapshot reports,
/// and the lines of text recognized in a screenshot of the same screen. The UI test does the measuring; this decides
/// what counts as an overlap, a clipped control or text that does not fit, so the rules are unit-tested apart from
/// the simulator.
///
/// Scope: controls are compared with controls. Text is not compared with other text or with controls, so text drawn
/// over text or over a button is not caught.
public enum LayoutAudit {
    /// The most two dock tabs may share, in points, measured across the thinner side of their overlap. UIKit lays the
    /// dock out: the iPhone Duo's closed rail shares 8 pt between neighbours, the iPhone 6.9" dock 12.4 pt.
    public static let dockNeighbourOverlapLimit = 16.0
    /// The deepest a control in a scroll view may run under a dock tab, in points, across the thinner side of the
    /// overlap. The iPhone 6.9" Kitchen's "See all" runs 26.4 pt under the floating dock; deeper, it is buried.
    public static let dockUnderlapLimit = 32.0

    /// Frames are in points and snapshots round them, so edges within half a point count as touching.
    public static let tolerance = 0.5

    public static func audit(
        _ elements: [LayoutAuditElement],
        drawnText: [LayoutAuditDrawnText] = [],
        screen: LayoutAuditRect
    ) -> LayoutAuditReport {
        var skippedOffscreen = 0
        var skippedPartiallyScrolled = 0
        // Controls cut by their scroll view's edge that scrolling reveals, with the visible area and the edges cut. A
        // dock at one of those edges covers them only in passing.
        var partlyScrolled: [Int: (visibleArea: LayoutAuditRect, edges: [Edge])] = [:]
        var interactive: [(element: LayoutAuditElement, visibleFrame: LayoutAuditRect)] = []
        var visibleElements: [(element: LayoutAuditElement, visibleFrame: LayoutAuditRect)] = []
        var texts: [LayoutAuditElement] = []
        var textProblems: [LayoutAuditReport.TextProblem] = []
        var clippedControls: [LayoutAuditReport.ClippedControl] = []

        for element in elements {
            // An element inside a scroll view is visible only where the scroll view and the screen meet; a scroll
            // view entirely off screen hides everything in it.
            let visibleArea: LayoutAuditRect? = if let viewport = element.viewport {
                viewport.intersection(screen)
            } else {
                screen
            }
            guard let visibleArea, let visibleFrame = element.frame.intersection(visibleArea) else {
                // Outside any scroll view nothing can bring a control back on screen, so it is clipped, not skipped.
                if element.role == .interactive, element.viewport == nil, element.frame.area > 0 {
                    clippedControls.append(.init(control: .init(element), visibleFraction: 0))
                } else {
                    skippedOffscreen += 1
                }
                continue
            }
            let crossesVisibleArea = !visibleArea.contains(element.frame)
            switch element.role {
            case .interactive:
                interactive.append((element, visibleFrame))
                visibleElements.append((element, visibleFrame))
                guard crossesVisibleArea else {
                    continue
                }
                if element.viewport != nil, let edges = scrollingReveals(element, beyond: visibleArea, among: elements) {
                    skippedPartiallyScrolled += 1
                    partlyScrolled[element.index] = (visibleArea, edges)
                    continue
                }
                clippedControls.append(.init(
                    control: .init(element),
                    visibleFraction: visibleFrame.area / element.frame.area
                ))
            case .text:
                if crossesVisibleArea, element.viewport != nil {
                    // A scroll view cuts the label at its edge; scrolling shows the rest, so it is not clipped.
                    skippedPartiallyScrolled += 1
                    continue
                }
                texts.append(element)
                visibleElements.append((element, visibleFrame))
                textProblems += geometryProblems(for: element, crossesScreen: crossesVisibleArea)
            }
        }

        textProblems += truncations(in: drawnText, among: visibleElements)

        var overlaps: [LayoutAuditReport.Overlap] = []
        for (offset, first) in interactive.enumerated() {
            for second in interactive[(offset + 1)...] where !first.element.isRelated(to: second.element) {
                guard let shared = first.visibleFrame.intersection(second.visibleFrame) else {
                    continue
                }
                let depth = min(shared.width, shared.height)
                if first.element.sharesDock(with: second.element), depth <= dockNeighbourOverlapLimit {
                    continue
                }
                let pair = [(first.element, second.element), (second.element, first.element)]
                if let (control, dockItem) = pair.first(where: { $0.0.scrollsUnderDock($0.1) }) {
                    let passing = partlyScrolled[control.index].map { cut in
                        cut.edges.contains { $0.faces(dockItem.frame, in: cut.visibleArea) }
                    } ?? false
                    if passing || depth <= dockUnderlapLimit {
                        continue
                    }
                }
                overlaps.append(.init(first: .init(first.element), second: .init(second.element), intersection: shared))
            }
        }

        return LayoutAuditReport(
            noOverlap: overlaps.isEmpty,
            textFits: textProblems.isEmpty,
            controlsOnScreen: clippedControls.isEmpty,
            interactiveCount: interactive.count,
            textCount: texts.count,
            drawnTextCount: drawnText.count,
            skippedOffscreenCount: skippedOffscreen,
            skippedPartiallyScrolledCount: skippedPartiallyScrolled,
            overlaps: overlaps,
            textProblems: textProblems,
            clippedControls: clippedControls
        )
    }

    /// True when a drawn line ends in an ellipsis after real text, which is how a line limit truncates. A bare "..."
    /// is an icon, such as a More button, not cut text.
    public static func isTruncated(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        for ellipsis in ["…", "..."] where trimmed.hasSuffix(ellipsis) {
            return trimmed.dropLast(ellipsis.count).contains { $0.isLetter || $0.isNumber }
        }
        return false
    }

    /// How a control's label is drawn, read from the lines of text recognized inside its frame.
    public enum LabelLines: Equatable, Sendable {
        /// The label's words, and nothing else, on one line.
        case oneLine
        /// The label's words, and nothing else, over more than one line, one under another.
        case wrapped
        /// The text read inside the control is none, part of its label or other words, so how it is drawn is unknown.
        case unread
        /// The control runs off the screen or its scroll view's edge, so part of its label may not be drawn.
        case notFullyOnScreen
    }

    /// Reads how `control`'s label is drawn. Only the boxes of text recognized inside its frame that hold a word of the
    /// label count: a box holding nothing but a short mark, such as an icon read as "D", is dropped from the words and
    /// from the geometry alike. Those boxes fall into rows, top to bottom, each box joining a row only when it shares a
    /// line with every box already in it. Read row by row, left to right, they must give exactly the label's words
    /// (ignoring case and punctuation) before the reading counts: one row is one line, more is wrapped, and anything
    /// else is `unread`, so missing text never passes as one line. Large text sizes wrap labels by design, so this is
    /// not part of `audit`: a journey asks for it at the default size, control by control.
    public static func labelLines(
        of control: LayoutAuditElement,
        drawnText: [LayoutAuditDrawnText],
        screen: LayoutAuditRect
    ) -> LabelLines {
        guard screen.contains(control.frame), control.viewport.map({ $0.contains(control.frame) }) ?? true else {
            return .notFullyOnScreen
        }
        let label = labelWords(control.label)
        let words = { (box: LayoutAuditDrawnText) in Self.labelWords(box.text).filter { $0.count > 2 || label.contains($0) } }
        let boxes = drawnText
            .filter { control.frame.contains(point: $0.frame.center) && !words($0).isEmpty }
            .sorted { ($0.frame.center.y, $0.frame.x) < ($1.frame.center.y, $1.frame.x) }
        var rows: [[LayoutAuditDrawnText]] = []
        for box in boxes {
            if let row = rows.last, row.allSatisfy({ sameRow($0, box) }) {
                rows[rows.count - 1].append(box)
            } else {
                rows.append([box])
            }
        }
        let drawn = rows.flatMap { row in row.sorted { $0.frame.x < $1.frame.x }.flatMap(words) }
        guard !label.isEmpty, drawn == label else {
            return .unread
        }
        return rows.count == 1 ? .oneLine : .wrapped
    }

    private static func sameRow(_ first: LayoutAuditDrawnText, _ second: LayoutAuditDrawnText) -> Bool {
        abs(first.frame.center.y - second.frame.center.y) < min(first.frame.height, second.frame.height) / 2
    }

    private static func labelWords(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    private static func geometryProblems(for text: LayoutAuditElement, crossesScreen: Bool) -> [LayoutAuditReport.TextProblem] {
        var kinds: [LayoutAuditReport.TextProblem.Kind] = []
        if crossesScreen {
            kinds.append(.outsideScreen)
        }
        if let container = text.container, !container.contains(text.frame) {
            kinds.append(.outsideContainer)
        }
        return kinds.map { LayoutAuditReport.TextProblem(kind: $0, text: .init(text)) }
    }

    /// Each truncated line belongs to the smallest visible element whose frame holds the line's center. The audit
    /// reports what was drawn, so a label that differs from its accessibility label is still caught. A line whose
    /// element's own label ends in an ellipsis, such as "Loading…", is not truncated.
    private static func truncations(
        in drawnText: [LayoutAuditDrawnText],
        among visibleElements: [(element: LayoutAuditElement, visibleFrame: LayoutAuditRect)]
    ) -> [LayoutAuditReport.TextProblem] {
        drawnText.filter { isTruncated($0.text) }.compactMap { line in
            let owner = visibleElements
                .filter { $0.visibleFrame.contains(point: line.frame.center) }
                .min { $0.element.frame.area < $1.element.frame.area }?
                .element
            if let owner, isTruncated(owner.label) {
                return nil
            }
            let reference = owner.map(LayoutAuditReport.ElementReference.init) ?? .init(drawnText: line)
            return LayoutAuditReport.TextProblem(kind: .truncated, text: reference, drawnText: line.text)
        }
    }

    /// A control cut by its scroll view's edge is scrolled, not clipped, when other content in the same scroll view
    /// starts at or past that edge. With nothing there, the scroll view does not scroll that way (a pager clipping a
    /// tall control at the screen's bottom), so the control is clipped. A neighbour cut by the same edge does not
    /// count, so two clipped controls cannot excuse each other.
    ///
    /// One exception: the last control in a scroll view laid out under the floating dock, cut at the edge the dock
    /// sits on. Pages under the dock reserve room past their content so it scrolls clear of the dock, but that is
    /// checked, not assumed: the scroll view's measured metrics must show it scrolls along that edge's axis with room
    /// left to carry the control past the dock (`LayoutAuditElement.scrollsClear`). Without metrics there is no
    /// exception. The control must cross the scroll view's edge; one that ends under the dock is judged by
    /// `dockUnderlapLimit`. Returns the edges that cut the control, or nil when scrolling does not reveal it.
    private static func scrollingReveals(_ control: LayoutAuditElement, beyond visibleArea: LayoutAuditRect, among elements: [LayoutAuditElement]) -> [Edge]? {
        let neighbours = elements.filter {
            $0.index != control.index && $0.viewportIndex == control.viewportIndex && !$0.isRelated(to: control)
        }
        let slack = tolerance
        let frame = control.frame
        let edges: [(edge: Edge, crosses: Bool, beyond: (LayoutAuditRect) -> Bool)] = [
            (.left, frame.x < visibleArea.x - slack, { $0.maxX <= visibleArea.x + slack }),
            (.right, frame.maxX > visibleArea.maxX + slack, { $0.x >= visibleArea.maxX - slack }),
            (.top, frame.y < visibleArea.y - slack, { $0.maxY <= visibleArea.y + slack }),
            (.bottom, frame.maxY > visibleArea.maxY + slack, { $0.y >= visibleArea.maxY - slack })
        ]
        let docks = elements.filter { control.scrollsUnderDock($0) }
        let cut = edges.filter(\.crosses)
        guard cut.allSatisfy({ edge in
            neighbours.contains { edge.beyond($0.frame) } || docks.contains {
                edge.edge.faces($0.frame, in: visibleArea) && control.scrollsClear(of: $0.frame, past: edge.edge)
            }
        }) else {
            return nil
        }
        return cut.map(\.edge)
    }

    /// An edge of a scroll view's visible area.
    enum Edge {
        case left, right, top, bottom

        /// True when a dock item sits at this edge: its far side within `dockUnderlapLimit` of the edge, along the
        /// axis the content scrolls across it. Scrolling carries the cut control out from under such a dock. A dock
        /// beside the content (the closed iPhone Duo's side rail over a row cut at the bottom) stays over it.
        func faces(_ dock: LayoutAuditRect, in visibleArea: LayoutAuditRect) -> Bool {
            let gap = switch self {
            case .left: dock.x - visibleArea.x
            case .right: visibleArea.maxX - dock.maxX
            case .top: dock.y - visibleArea.y
            case .bottom: visibleArea.maxY - dock.maxY
            }
            return gap <= LayoutAudit.dockUnderlapLimit
        }
    }
}

public struct LayoutAuditRect: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    var maxX: Double { x + width }
    var maxY: Double { y + height }
    var area: Double { width * height }
    var center: (x: Double, y: Double) { (x + width / 2, y + height / 2) }

    /// The shared area, or nil when the two only touch or miss by no more than the tolerance.
    public func intersection(_ other: LayoutAuditRect) -> LayoutAuditRect? {
        let left = max(x, other.x)
        let top = max(y, other.y)
        let right = min(maxX, other.maxX)
        let bottom = min(maxY, other.maxY)
        guard right - left > LayoutAudit.tolerance, bottom - top > LayoutAudit.tolerance else {
            return nil
        }
        return LayoutAuditRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    public func contains(_ other: LayoutAuditRect) -> Bool {
        let slack = LayoutAudit.tolerance
        return other.x >= x - slack
            && other.y >= y - slack
            && other.maxX <= maxX + slack
            && other.maxY <= maxY + slack
    }

    func contains(point: (x: Double, y: Double)) -> Bool {
        point.x >= x && point.x <= maxX && point.y >= y && point.y <= maxY
    }
}

/// A line of text recognized in a screenshot of the audited screen, in screen points.
public struct LayoutAuditDrawnText: Codable, Equatable, Sendable {
    public let text: String
    public let frame: LayoutAuditRect

    public init(text: String, frame: LayoutAuditRect) {
        self.text = text
        self.frame = frame
    }
}

extension [LayoutAuditDrawnText] {
    /// The lines whose center is not in `area`, or every line when there is no such area. The audit gives a line to
    /// the element that holds its center, so this leaves out exactly the lines `area` holds.
    public func outside(_ area: LayoutAuditRect?) -> [LayoutAuditDrawnText] {
        guard let area else { return self }
        return filter { !area.contains(point: $0.frame.center) }
    }
}

public struct LayoutAuditElement: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable {
        case interactive
        case text
    }

    /// The element's position in the snapshot walk, so ancestors can name it.
    public let index: Int
    public let ancestors: [Int]
    public let role: Role
    public let type: String
    public let identifier: String
    public let label: String
    public let frame: LayoutAuditRect
    /// The nearest scrolling ancestor's frame; nil when nothing between the element and the window scrolls.
    public let viewport: LayoutAuditRect?
    /// The nearest scrolling ancestor's snapshot index, so elements in the same scroll view can be compared.
    public let viewportIndex: Int?
    /// The nearest scrolling ancestor's measured metrics; nil when they were not measured.
    public let scroll: LayoutAuditScrollMetrics?
    /// The nearest non-scrolling ancestor with a frame, which the element must stay inside.
    public let container: LayoutAuditRect?
    /// True for an item of the system tab bar (the app's dock), which UIKit lays out.
    public let isDockItem: Bool

    public init(
        index: Int,
        ancestors: [Int],
        role: Role,
        type: String,
        identifier: String,
        label: String,
        frame: LayoutAuditRect,
        viewport: LayoutAuditRect?,
        viewportIndex: Int? = nil,
        scroll: LayoutAuditScrollMetrics? = nil,
        container: LayoutAuditRect?,
        isDockItem: Bool = false
    ) {
        self.index = index
        self.ancestors = ancestors
        self.role = role
        self.type = type
        self.identifier = identifier
        self.label = label
        self.frame = frame
        self.viewport = viewport
        self.viewportIndex = viewportIndex
        self.scroll = scroll
        self.container = container
        self.isDockItem = isDockItem
    }

    /// A control inside another control (a menu inside a row button) shares its parent's frame by design.
    func isRelated(to other: LayoutAuditElement) -> Bool {
        ancestors.contains(other.index) || other.ancestors.contains(index)
    }

    /// UIKit lays out the dock's tab items, and on the iPhone Duo's closed rail it reports each 58 pt tall at a
    /// 50 pt pitch at every text size, so neighbours share 8 pt. Two dock items may share up to
    /// `LayoutAudit.dockNeighbourOverlapLimit`; each is still compared with every control the app lays out.
    func sharesDock(with other: LayoutAuditElement) -> Bool {
        isDockItem && other.isDockItem
    }

    /// The dock floats in glass over the page, and a scroll view under it is inset so its content scrolls clear of
    /// the dock. A control in a scroll view that runs under the dock, by up to `LayoutAudit.dockUnderlapLimit` (or by any
    /// depth while it is cut by the scroll view's edge, scrolling reveals the rest and the dock sits at that edge), is
    /// passing beneath it, not overlapping it.
    func scrollsUnderDock(_ dockItem: LayoutAuditElement) -> Bool {
        guard dockItem.isDockItem, !isDockItem, let viewport else {
            return false
        }
        return viewport.contains(dockItem.frame)
    }

    /// True when the scroll view's measured metrics show it can carry this control, cut at `edge`, out from under
    /// the dock at that edge: it scrolls along the edge's axis, and the extent left that way is at least the control's
    /// hidden depth plus the dock's clearance from the edge, which is how far the control's far side runs past the
    /// dock's near side.
    func scrollsClear(of dock: LayoutAuditRect, past edge: LayoutAudit.Edge) -> Bool {
        guard let scroll else {
            return false
        }
        let needed = switch edge {
        case .bottom: frame.maxY - dock.y
        case .top: dock.maxY - frame.y
        case .right: frame.maxX - dock.x
        case .left: dock.maxX - frame.x
        }
        return scroll.axis.scrolls(across: edge) && scroll.remainingExtent(toward: edge) + LayoutAudit.tolerance >= needed
    }
}

/// What the app measured of a scroll view at the moment of the audit, in points: its frame on screen, content size,
/// content offset and adjusted content inset (the room UIKit adds for bars and the floating dock).
public struct LayoutAuditScrollMetrics: Codable, Equatable, Sendable {
    public enum Axis: String, Codable, Sendable {
        case none
        case vertical
        case horizontal
        case both

        func scrolls(across edge: LayoutAudit.Edge) -> Bool {
            switch edge {
            case .top, .bottom: self == .vertical || self == .both
            case .left, .right: self == .horizontal || self == .both
            }
        }
    }

    public let frame: LayoutAuditRect
    public let contentWidth: Double
    public let contentHeight: Double
    public let offsetX: Double
    public let offsetY: Double
    public let insetTop: Double
    public let insetLeft: Double
    public let insetBottom: Double
    public let insetRight: Double

    public init(
        frame: LayoutAuditRect,
        contentWidth: Double,
        contentHeight: Double,
        offsetX: Double,
        offsetY: Double,
        insetTop: Double,
        insetLeft: Double,
        insetBottom: Double,
        insetRight: Double
    ) {
        self.frame = frame
        self.contentWidth = contentWidth
        self.contentHeight = contentHeight
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.insetTop = insetTop
        self.insetLeft = insetLeft
        self.insetBottom = insetBottom
        self.insetRight = insetRight
    }

    /// The axes along which the content, with its insets, is larger than the frame.
    public var axis: Axis {
        let vertical = contentHeight + insetTop + insetBottom - frame.height > LayoutAudit.tolerance
        let horizontal = contentWidth + insetLeft + insetRight - frame.width > LayoutAudit.tolerance
        return switch (vertical, horizontal) {
        case (true, true): .both
        case (true, false): .vertical
        case (false, true): .horizontal
        case (false, false): .none
        }
    }

    /// How much farther the content can scroll to bring in what lies past `edge`.
    func remainingExtent(toward edge: LayoutAudit.Edge) -> Double {
        switch edge {
        case .bottom: contentHeight + insetBottom - offsetY - frame.height
        case .top: offsetY + insetTop
        case .right: contentWidth + insetRight - offsetX - frame.width
        case .left: offsetX + insetLeft
        }
    }
}

public struct LayoutAuditReport: Codable, Equatable, Sendable {
    public struct ElementReference: Codable, Equatable, Sendable {
        public let type: String
        public let identifier: String
        public let label: String
        public let frame: LayoutAuditRect

        init(_ element: LayoutAuditElement) {
            type = element.type
            identifier = element.identifier
            label = element.label
            frame = element.frame
        }

        /// A truncated line that no audited element holds.
        init(drawnText: LayoutAuditDrawnText) {
            type = "drawnText"
            identifier = ""
            label = drawnText.text
            frame = drawnText.frame
        }
    }

    public struct Overlap: Codable, Equatable, Sendable {
        public let first: ElementReference
        public let second: ElementReference
        public let intersection: LayoutAuditRect
    }

    public struct TextProblem: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case outsideScreen
            case outsideContainer
            case truncated
        }

        public let kind: Kind
        public let text: ElementReference
        /// For `truncated`: the line as drawn, ellipsis included.
        public let drawnText: String?

        init(kind: Kind, text: ElementReference, drawnText: String? = nil) {
            self.kind = kind
            self.text = text
            self.drawnText = drawnText
        }
    }

    public struct ClippedControl: Codable, Equatable, Sendable {
        public let control: ElementReference
        /// The share of the control's frame left on screen, from 0 to 1.
        public let visibleFraction: Double
    }

    public let noOverlap: Bool
    public let textFits: Bool
    public let controlsOnScreen: Bool
    public let interactiveCount: Int
    public let textCount: Int
    public let drawnTextCount: Int
    public let skippedOffscreenCount: Int
    public let skippedPartiallyScrolledCount: Int
    public let overlaps: [Overlap]
    public let textProblems: [TextProblem]
    public let clippedControls: [ClippedControl]
}
