import Foundation

/// A vertical band of the screen that content must stay out of, such as the fold of a foldable iPhone.
///
/// Built with the iOS 27.1 SDK, the app reads the Reserved Region `.division` rect, converts it with
/// `SpreadDivision(frame:in:)` and passes it to `BookSpreadLayout.resolve`. Without a division (an older SDK, an
/// older OS, or a screen with no fold) the spread splits the screen down the middle, which is where the fold of
/// the iPhone Duo sits.
public struct SpreadDivision: Equatable, Sendable {
    public let minX: Double
    public let width: Double

    public init(minX: Double, width: Double) {
        self.minX = minX
        self.width = width
    }

    public var maxX: Double {
        minX + width
    }

    /// Converts a division rect reported by the system into a vertical band of the container.
    ///
    /// The rect is in the container's coordinates. It must be a vertical fold: it has to be narrower than the
    /// container is wide and at least as tall as half the container, otherwise a side-by-side spread would not
    /// follow it and the heuristic layout is the right answer, so this returns nil. The band is clamped to the
    /// container's width.
    public init?(
        frameMinX: Double,
        frameWidth: Double,
        frameHeight: Double,
        containerWidth: Double,
        containerHeight: Double
    ) {
        guard frameWidth > 0,
              frameWidth < containerWidth,
              frameHeight >= containerHeight / 2,
              frameHeight > frameWidth
        else {
            return nil
        }
        let minX = max(0, frameMinX)
        let maxX = min(containerWidth, frameMinX + frameWidth)
        guard maxX > minX else {
            return nil
        }
        self.init(minX: minX, width: maxX - minX)
    }
}

/// A horizontal slice of the spread: a page or the gutter between pages.
public struct SpreadColumn: Equatable, Sendable {
    public let minX: Double
    public let width: Double

    public init(minX: Double, width: Double) {
        self.minX = minX
        self.width = width
    }

    public var maxX: Double {
        minX + width
    }
}

/// Which page of an open spread.
public enum SpreadPageSide: Equatable, Sendable {
    case leading
    case trailing
}

/// Margins for one page, named by direction and by their relation to the gutter.
public struct SpreadPageInsets: Equatable, Sendable {
    public let leading: Double
    public let trailing: Double
    /// The margin on the side away from the gutter.
    public let outer: Double
    /// The margin on the gutter side.
    public let inner: Double
}

/// Whether a regular-width screen reads as one page or opens into a two-page spread, like a cookbook laid flat.
public enum BookSpreadLayout: Equatable, Sendable {
    /// Where the gutter between the two pages came from.
    public enum GutterSource: Equatable, Sendable {
        /// The middle of the screen. This is where the fold of the iPhone Duo sits.
        case screenMiddle
        /// A division the system reported, such as the fold of a foldable.
        case hardwareDivision
    }

    case singlePage
    case spread(leading: SpreadColumn, gutter: SpreadColumn, trailing: SpreadColumn, source: GutterSource)

    /// The narrowest landscape screen that opens into a spread without a hardware division.
    public static let minimumSpreadWidth: Double = 900
    /// The narrowest upright screen that opens into a spread, for a view that allows it (the recipe): the iPad held
    /// upright, whose single page otherwise leaves a narrow column floating in the middle. The open iPhone Duo held
    /// tall is narrower, so it keeps its single page.
    public static let minimumTallSpreadWidth: Double = 760
    /// The narrowest a page may be. Below this a division cannot open a spread.
    public static let minimumPageWidth: Double = 360
    /// The margin on the side of a page away from the gutter.
    public static let outerMargin: Double = 28
    /// The margin on the gutter side. Wider than the outer margin so tap targets stay clear of the fold.
    public static let innerMargin: Double = 40
    /// How far the fold's soft shadow reaches into each page from the gutter.
    public static let gutterShadowWidth: Double = 24

    /// Resolves the layout for a container.
    ///
    /// - Parameters:
    ///   - width: The width of the container that holds the spread, in points.
    ///   - height: The height of that container, in points.
    ///   - isRegularWidth: Whether the horizontal size class is regular. Compact width is always one page.
    ///   - division: The fold, if the system reported one, in the container's coordinates. Built from the
    ///     Reserved Region `.division` rect with `SpreadDivision(frameMinX:...)`.
    ///   - allowsTallSpread: Whether an upright container at least `minimumTallSpreadWidth` wide opens too. Off by
    ///     default: cook mode and the shell's sidebar keep the landscape rule.
    public static func resolve(
        width: Double,
        height: Double,
        isRegularWidth: Bool,
        division: SpreadDivision? = nil,
        allowsTallSpread: Bool = false
    ) -> BookSpreadLayout {
        guard isRegularWidth else {
            return .singlePage
        }
        if let division {
            let leading = SpreadColumn(minX: 0, width: division.minX)
            let trailing = SpreadColumn(minX: division.maxX, width: width - division.maxX)
            guard leading.width >= minimumPageWidth, trailing.width >= minimumPageWidth else {
                return .singlePage
            }
            return .spread(
                leading: leading,
                gutter: SpreadColumn(minX: division.minX, width: division.width),
                trailing: trailing,
                source: .hardwareDivision
            )
        }
        let opensWide = width >= minimumSpreadWidth && width > height
        let opensTall = allowsTallSpread && width >= minimumTallSpreadWidth && height >= width
        guard opensWide || opensTall else {
            return .singlePage
        }
        let middle = width / 2
        return .spread(
            leading: SpreadColumn(minX: 0, width: middle),
            gutter: SpreadColumn(minX: middle, width: 0),
            trailing: SpreadColumn(minX: middle, width: width - middle),
            source: .screenMiddle
        )
    }

    /// Two pages only where a fold divides the screen, split at it, whatever the screen's width or size class; one page
    /// without a fold. For a screen that reads as one page everywhere but on a foldable held open like a book, such as
    /// sign-in: a phone, an iPad or a closed Duo keep their layout, and a fold that leaves a page too narrow keeps one.
    public static func atFold(width: Double, height: Double, division: SpreadDivision?) -> BookSpreadLayout {
        guard let division else {
            return .singlePage
        }
        return resolve(width: width, height: height, isRegularWidth: true, division: division)
    }

    /// The margins for one page of a spread.
    public static func pageInsets(for side: SpreadPageSide) -> SpreadPageInsets {
        switch side {
        case .leading:
            SpreadPageInsets(leading: outerMargin, trailing: innerMargin, outer: outerMargin, inner: innerMargin)
        case .trailing:
            SpreadPageInsets(leading: innerMargin, trailing: outerMargin, outer: outerMargin, inner: innerMargin)
        }
    }

    /// The recipe cover's height on the spread's left page: 220 pt on a page of the open Duo, and on a page at least
    /// 560 pt wide (the iPad's) about the photo's own landscape shape, up to 420 pt, so it reads as a picture rather
    /// than a letterbox strip across a wide page.
    public static func coverHeight(pageWidth: Double) -> Double {
        guard pageWidth >= 560 else { return 220 }
        let imageWidth = pageWidth - outerMargin - innerMargin
        return min(max(220, imageWidth * 0.62), 420)
    }

    /// Whether the library sidebar should step aside so an open recipe can use the whole screen and put its
    /// gutter on the fold. Only a recipe opened for reading does this; cook mode already hides the sidebar.
    public static func hidesLibrarySidebar(route: AppRoute, windowLayout: BookSpreadLayout) -> Bool {
        guard windowLayout.isSpread, case .recipeDetail(_, .detail) = route else {
            return false
        }
        return true
    }

    public var isSpread: Bool {
        if case .spread = self {
            return true
        }
        return false
    }

    public var leadingPage: SpreadColumn? {
        if case .spread(let leading, _, _, _) = self {
            return leading
        }
        return nil
    }

    public var gutter: SpreadColumn? {
        if case .spread(_, let gutter, _, _) = self {
            return gutter
        }
        return nil
    }

    public var trailingPage: SpreadColumn? {
        if case .spread(_, _, let trailing, _) = self {
            return trailing
        }
        return nil
    }

    public var source: GutterSource? {
        if case .spread(_, _, _, let source) = self {
            return source
        }
        return nil
    }
}

extension BookSpreadLayout {
    /// How a DEBUG build records each layout a spread reader resolves, so the Duo tour can check the spread without
    /// a UI test: `single-page`, or `spread source=hardware-division leading=… gutter=minX+width trailing=…`.
    public var probeDescription: String {
        switch self {
        case .singlePage:
            return "single-page"
        case .spread(let leading, let gutter, let trailing, let source):
            let sourceName = source == .hardwareDivision ? "hardware-division" : "screen-middle"
            return "spread source=\(sourceName) leading=\(leading.width) gutter=\(gutter.minX)+\(gutter.width) trailing=\(trailing.width)"
        }
    }
}
