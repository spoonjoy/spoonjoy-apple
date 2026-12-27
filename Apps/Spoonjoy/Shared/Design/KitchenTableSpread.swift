import OuroHX
import SpoonjoyCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Two facing pages split by a gutter that shades like the fold of a cookbook laid open on the counter.
///
/// `BookSpreadLayout` decides where the gutter goes. Built with the iOS 27.1 SDK and running on iOS 27.1 or later,
/// the gutter follows the hinge: `SpreadLayoutReader` reads the Reserved Region `.division` rect (see
/// `HingeFoldReader` below). Otherwise the gutter sits in the middle of the screen, which is where the iPhone
/// Duo folds. See "iPhone Duo Inner Screen" in docs/native-design-language.md.
struct KitchenTableSpread<Leading: View, Trailing: View>: View {
    let layout: BookSpreadLayout
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    private static var shadowWidth: CGFloat { CGFloat(BookSpreadLayout.gutterShadowWidth) }

    var body: some View {
        let gutterWidth = CGFloat(layout.gutter?.width ?? 0)

        HStack(spacing: 0) {
            leading()
                .frame(width: CGFloat(layout.leadingPage?.width ?? 0))
                .frame(maxHeight: .infinity, alignment: .top)
            Color.clear
                .frame(width: gutterWidth)
            trailing()
                .frame(width: CGFloat(layout.trailingPage?.width ?? 0))
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .overlay(alignment: .leading) {
            foldShadow(gutterWidth: gutterWidth)
                .offset(x: CGFloat(layout.leadingPage?.width ?? 0) - Self.shadowWidth)
        }
        .background(KitchenTableTheme.page.ignoresSafeArea())
    }

    /// One soft shade mirrored about the fold line: darkest at the fold, half as dark at the gutter's edges, and gone
    /// by `gutterShadowWidth` into each page. The pages' gutter-side margin is wider than this, so text never sits in
    /// the shade.
    private func foldShadow(gutterWidth: CGFloat) -> some View {
        let total = gutterWidth + Self.shadowWidth * 2
        let edge = total > 0 ? Self.shadowWidth / total : 0.5
        let shade = KitchenTableTheme.foldShadow
        return LinearGradient(
            stops: [
                .init(color: shade.opacity(0), location: 0),
                .init(color: shade.opacity(0.5), location: edge),
                .init(color: shade, location: 0.5),
                .init(color: shade.opacity(0.5), location: 1 - edge),
                .init(color: shade.opacity(0), location: 1)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(width: total)
        .frame(maxHeight: .infinity)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A page that reads as one column, except on a foldable held open like a book: there `leading` takes the left page
/// and `trailing` the right, split where the system says the fold is (`BookSpreadLayout.atFold`), so nothing sits on
/// the hinge, and each page scrolls on its own. Phones, iPads and a closed Duo keep the one column, `leading` above
/// `trailing`.
struct KitchenTableFoldPage<Leading: View, Trailing: View>: View {
    private let maxContentWidth: CGFloat
    private let bottomReserve: CGFloat
    private let leading: (Bool) -> Leading
    private let trailing: (Bool) -> Trailing

    /// Each side is told whether the page is split, so a page can move a section to the other side, or narrow one, on
    /// the spread and leave the one column as it is.
    init(
        maxContentWidth: CGFloat = 720,
        bottomReserve: CGFloat = KitchenTableTheme.compactDockReserve,
        @ViewBuilder leading: @escaping (_ isSpread: Bool) -> Leading,
        @ViewBuilder trailing: @escaping (_ isSpread: Bool) -> Trailing
    ) {
        self.maxContentWidth = maxContentWidth
        self.bottomReserve = bottomReserve
        self.leading = leading
        self.trailing = trailing
    }

    init(
        maxContentWidth: CGFloat = 720,
        bottomReserve: CGFloat = KitchenTableTheme.compactDockReserve,
        @ViewBuilder leading: @escaping () -> Leading,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.init(maxContentWidth: maxContentWidth, bottomReserve: bottomReserve, leading: { _ in leading() }, trailing: { _ in trailing() })
    }

    var body: some View {
        FoldLayoutReader { layout in
            if layout.isSpread {
                KitchenTableSpread(layout: layout) {
                    KitchenTableSpreadPage(.leading, bottomReserve: bottomReserve) { leading(true) }
                } trailing: {
                    KitchenTableSpreadPage(.trailing, bottomReserve: bottomReserve) { trailing(true) }
                }
            } else {
                KitchenTablePage(maxContentWidth: maxContentWidth, bottomReserve: bottomReserve) {
                    leading(false)
                    trailing(false)
                }
            }
        }
    }
}

/// One scrolling page of a spread, set as `KitchenTablePage` sets its one column.
struct KitchenTableSpreadPage<Content: View>: View {
    private let side: SpreadPageSide
    private let bottomReserve: CGFloat
    private let content: () -> Content

    init(_ side: SpreadPageSide, bottomReserve: CGFloat = KitchenTableTheme.compactDockReserve, @ViewBuilder content: @escaping () -> Content) {
        self.side = side
        self.bottomReserve = bottomReserve
        self.content = content
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KitchenTableTheme.pageSpacing) {
                content()
            }
            .spreadPagePadding(side, top: 20, bottom: bottomReserve)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The right page holds most of what the one column scrolls through, so it takes that column's place when the phone
        // is folded or opened, and gives it back (`KitchenTablePage`): to the row where the page marks its rows
        // (`marksPlace`), and to about as far down where it doesn't.
        .ouroKeepsScroll(side == .trailing ? "page" : "page.leading")
        .background(KitchenTableTheme.page.ignoresSafeArea())
        .paperTopEdge()
    }
}

/// Resolves `BookSpreadLayout.atFold` for the space it is given: a spread only where the system reports a fold, and one
/// page, laid out as if this reader weren't there, everywhere else. What is inside keeps its state as the phone folds.
struct FoldLayoutReader<Content: View>: View {
    @ViewBuilder let content: (BookSpreadLayout) -> Content
    @State private var division: SpreadDivision?

    var body: some View {
        Group {
            if let division {
                GeometryReader { proxy in
                    let layout = BookSpreadLayout.atFold(width: Double(proxy.size.width), height: Double(proxy.size.height), division: division)
                    content(layout)
                        // A sidebar can leave too little room for two pages, which is a change of layout too.
                        .ouroKeepsState(layout: layout.isSpread)
                }
            } else {
                content(.singlePage)
            }
        }
        .ouroKeepsState(layout: division != nil)
        .readingHingeDivision($division)
    }
}

/// A row's or a list's place on the page, for `ouroKeepsScroll`. On iPhone alone: iPad and Mac keep how far down the page is.
private struct PlaceMark<ID: Hashable & Sendable>: ViewModifier {
    let start: ID
    let end: ID?
    @State private var isShown = false
    @State private var visit = 0

    private static var isOnPhone: Bool {
#if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
#else
        false
#endif
    }

    func body(content: Content) -> some View {
        content
            .background(alignment: .top) { mark(start) }
            .background(alignment: .bottom) {
                if let end { mark(end) }
            }
            .onAppear {
                isShown = Self.isOnPhone
                visit += 1
            }
            .onDisappear { isShown = false }
    }

    /// Drawn again each time the row is. Ouro forgets a mark as its page goes under another, and learns it again only when
    /// it moves, so one that stayed would be missing after Back until the cook scrolled.
    @ViewBuilder private func mark(_ id: ID) -> some View {
        if isShown {
            Color.clear
                .frame(height: 0)
                .ouroScrollMark(id)
                // A new mark even where SwiftUI never drew the page without it.
                .id(visit)
        }
    }
}

extension View {
    /// Marks this row, so the page comes back to it when the phone is folded or opened.
    func marksPlace(_ id: String) -> some View {
        modifier(PlaceMark(start: id, end: nil))
    }

    /// Marks where a list starts and ends. A lazy list drops the rows out of sight, so without these a place above or below
    /// it would be measured from whichever row happened to be there.
    func marksList(_ name: String) -> some View {
        modifier(PlaceMark(start: "\(name).start", end: "\(name).end"))
    }

    /// Pads one page of a spread: a wider margin on the gutter side keeps text and tap targets off the fold.
    func spreadPagePadding(_ side: SpreadPageSide, top: CGFloat = 24, bottom: CGFloat = 40) -> some View {
        let insets = BookSpreadLayout.pageInsets(for: side)
        return padding(.leading, CGFloat(insets.leading))
            .padding(.trailing, CGFloat(insets.trailing))
            .padding(.top, top)
            .padding(.bottom, bottom)
    }

    /// A small uppercase running head, like the line at the top of a cookbook page.
    func spreadRunningHead() -> some View {
        font(KitchenTableTheme.runningHead)
            .kitchenEyebrowTracking()
            .textCase(.uppercase)
            .foregroundStyle(KitchenTableTheme.brass)
    }
}

// MARK: - Hinge division (iOS 27.1 SDK)

/// Resolves the spread for the space it is given, following the hinge when the system reports one.
///
/// This replaces a bare `GeometryReader` around `BookSpreadLayout.resolve`: it measures the same space and also
/// hands the Reserved Region `.division` rect, in that space's coordinates, to `resolve(division:)`. With no
/// hinge information it resolves exactly as before, from the width heuristic.
struct SpreadLayoutReader<Content: View>: View {
    let isRegularWidth: Bool
    /// Whether an upright container wide enough for two pages (the iPad held upright) opens too; see
    /// `BookSpreadLayout.minimumTallSpreadWidth`.
    var allowsTallSpread = false
    @ViewBuilder let content: (BookSpreadLayout) -> Content

    @State private var division: SpreadDivision?

    var body: some View {
        GeometryReader { proxy in
            let layout = BookSpreadLayout.resolve(
                width: Double(proxy.size.width),
                height: Double(proxy.size.height),
                isRegularWidth: isRegularWidth,
                division: division,
                allowsTallSpread: allowsTallSpread
            )
            content(layout)
                .ouroKeepsState(layout: layout.isSpread)
#if DEBUG
                .onChange(of: layout, initial: true) { _, layout in
                    SpreadLayoutProbe.record(layout, size: proxy.size)
                }
#endif
        }
        .readingHingeDivision($division)
    }
}

#if DEBUG
/// Appends each resolved layout to `tmp/spoonjoy-spread-layout.log` in the app's data container. The Duo tour workflow
/// reads it to check that the iPhone Duo held open flat opens recipes and cook mode as a spread on the hinge.
enum SpreadLayoutProbe {
    static func record(_ layout: BookSpreadLayout, size: CGSize) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-spread-layout.log")
        let line = Data("container=\(size.width)x\(size.height) \(layout.probeDescription)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            try? line.write(to: url)
        }
    }
}
#endif

/// What the system says about a foldable's fold, in one view's coordinate space.
struct FoldReading: Equatable {
    /// A vertical fold (the screen held like a book).
    var division: SpreadDivision?
    /// A horizontal fold (the screen held tall, or stood half-open on the counter).
    var band: FoldBand?
    var hinge: HingePosture = .unknown
    /// How far the hinge is open, 0° shut to 180° flat, when the system reports it.
    var angleDegrees: Double?

    /// How cook mode should present itself for this reading.
    var posture: CookPosture {
        TabletopLayout.posture(hingeStatus: hinge, angleDegrees: angleDegrees)
    }

    /// The posture a DEBUG build was launched with (`-SpoonjoyForcePosture tabletop`, `book`, `flat` or `closed`), so
    /// screenshots and journeys can show each posture on a simulator whose hinge they cannot move. Always nil in
    /// release builds.
    static let forcedHinge: HingePosture? = {
#if DEBUG
        switch UserDefaults.standard.string(forKey: "SpoonjoyForcePosture") {
        case "tabletop": .partiallyOpen
        // Book is the same half-open hinge with the phone held sideways, so the fold runs down the middle.
        case "book": .partiallyOpen
        case "flat": .fullyOpen
        case "closed": .closed
        default: nil
        }
#else
        nil
#endif
    }()

    /// The hinge `TabletopLayout.resolve` should split for. A bend in the tabletop band stands up even when the
    /// system calls it fully open, and one too shallow to stand on never splits.
    var tabletopHinge: HingePosture {
        switch posture {
        case .tabletop: .partiallyOpen
        case .openFlat: .fullyOpen
        case .closedGlance: .closed
        case .single: .unknown
        }
    }

    /// This reading with a DEBUG forced posture applied. A forced posture carries no angle, so the status decides.
    var applyingForcedHinge: FoldReading {
        guard let forced = Self.forcedHinge else {
            return self
        }
        var reading = self
        reading.hinge = forced
        reading.angleDegrees = nil
        return reading
    }
}

extension View {
    /// Reports the hinge division in this view's coordinate space, or nil when there is none. Compiles to a no-op
    /// unless the app is built with the iOS 27.1 SDK, and does nothing at run time before iOS 27.1.
    func readingHingeDivision(_ division: Binding<SpreadDivision?>) -> some View {
        readingFold(Binding(
            get: { FoldReading(division: division.wrappedValue) },
            set: { division.wrappedValue = $0.division }
        ))
    }

    /// Turns `isFoldable` on once the system reports a hinge or a fold, and leaves it on. An iPhone without one, an iPad
    /// and a Mac never do.
    func noticingHinge(_ isFoldable: Binding<Bool>) -> some View {
        readingFold(Binding(
            get: { FoldReading() },
            set: { reading in
                if !isFoldable.wrappedValue, reading != FoldReading() {
                    isFoldable.wrappedValue = true
                }
            }
        ))
    }

    /// Reports the fold, the hinge posture and the hinge angle in this view's coordinate space. Compiles to a no-op
    /// unless the app is built with the iOS 27.1 SDK, and does nothing at run time before iOS 27.1, where no API
    /// reports a fold.
    @ViewBuilder func readingFold(_ reading: Binding<FoldReading>) -> some View {
#if os(iOS) && SPOONJOY_IOS_27_1_SDK
        if #available(iOS 27.1, *) {
            modifier(HingeFoldReader(reading: reading))
        } else {
            self
        }
#else
        self
#endif
    }
}

#if os(iOS) && SPOONJOY_IOS_27_1_SDK
/// Reads the fold with SwiftUI's own hinge APIs: `onHingeChange` for the hinge's status and angle, and
/// `GeometryProxy.reservedRegions(kind: .division)` for where the fold lies in this view.
@available(iOS 27.1, *)
private struct HingeFoldReader: ViewModifier {
    @Binding var reading: FoldReading
    @State private var hinge: DeviceHinge?

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onChange(of: Self.reading(in: proxy, hinge: hinge), initial: true) { _, new in
                            if reading != new {
                                reading = new
                            }
                        }
                }
                .accessibilityHidden(true)
            }
            .onHingeChange { _, new in
                hinge = new.hinge
            }
    }

    static func posture(_ status: DeviceHinge.Status?) -> HingePosture {
        switch status {
        case .closed?: .closed
        case .partiallyOpen?: .partiallyOpen
        case .fullyOpen?: .fullyOpen
        default: .unknown
        }
    }

    private static func reading(in proxy: GeometryProxy, hinge: DeviceHinge?) -> FoldReading {
        // Open flat, iOS marks the fold inactive, and a plain query drops it; see FoldRegionChoice.
        let regions = proxy.reservedRegions(kind: .division, options: .includeInactive, layoutDirectionBehavior: .fixed)
            .map { region in
                ReportedFoldRegion(
                    minX: Double(region.frame.minX),
                    minY: Double(region.frame.minY),
                    width: Double(region.frame.width),
                    height: Double(region.frame.height),
                    isActive: region.isActive
                )
            }
        let width = Double(proxy.size.width)
        let height = Double(proxy.size.height)
        let posture = posture(hinge?.status)
        let band = FoldRegionChoice.band(from: regions, containerWidth: width, containerHeight: height)
            ?? screenMidline(in: proxy, hinge: posture)
        return FoldReading(
            division: FoldRegionChoice.division(from: regions, containerWidth: width, containerHeight: height),
            band: band,
            hinge: posture,
            angleDegrees: hinge.map { $0.angle.degrees }
        )
    }

    /// With a half-open hinge and no reported fold, the fold is at the middle of the screen, which is not the middle
    /// of this view when it sits under a navigation bar. The global space is the window's.
    private static func screenMidline(in proxy: GeometryProxy, hinge: HingePosture) -> FoldBand? {
        guard hinge == .partiallyOpen, let windowHeight = keyWindowHeight() else {
            return nil
        }
        let midY = Double(windowHeight / 2 - proxy.frame(in: .global).minY)
        guard midY > 0, midY < Double(proxy.size.height) else {
            return nil
        }
        return FoldBand(minY: midY, height: 0)
    }

    /// The key window's height. It is read on every pass, never cached: folding, unfolding or resizing changes the
    /// window's height while a view can keep its size, and this runs only for a half-open hinge that reports no fold.
    private static func keyWindowHeight() -> CGFloat? {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?
            .bounds.height
    }
}
#endif

#if os(iOS)
extension View {
    /// Hides the dock on a pushed page while a foldable is closed and held sideways
    /// (`CompactTab.showsDockOnPushedPage`). It lives here because
    /// this file is the one home for hinge APIs.
    @ViewBuilder func dockFittingClosedCover() -> some View {
#if SPOONJOY_IOS_27_1_SDK
        if #available(iOS 27.1, *) {
            modifier(ClosedCoverDock())
        } else {
            self
        }
#else
        self
#endif
    }
}

#if SPOONJOY_IOS_27_1_SDK
@available(iOS 27.1, *)
private struct ClosedCoverDock: ViewModifier {
    @State private var hinge: HingePosture = .unknown
    @State private var isLandscape = false

    func body(content: Content) -> some View {
        content
            .toolbar(CompactTab.showsDockOnPushedPage(hinge: hinge, isLandscape: isLandscape) ? .automatic : .hidden, for: .tabBar)
            .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { isLandscape = $0 }
            .onHingeChange { _, new in
                hinge = HingeFoldReader.posture(new.hinge?.status)
            }
    }
}
#endif
#endif
