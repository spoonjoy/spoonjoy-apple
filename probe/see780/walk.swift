import AppKit
import ApplicationServices

if CommandLine.arguments.dropFirst().first == "--trusted" {
    print("AXIsProcessTrusted", AXIsProcessTrusted())
    exit(AXIsProcessTrusted() ? 0 : 3)
}
setvbuf(stdout, nil, _IOLBF, 0)
let pid = pid_t(CommandLine.arguments[1])!
let out = CommandLine.arguments[2]
let ax = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(ax, 5)

struct Item { let el: AXUIElement; let role: String; let label: String; let id: String; let frame: CGRect; let enabled: Bool }

func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
}
func str(_ e: AXUIElement, _ k: String) -> String { (attr(e, k) as? String) ?? "" }
func kids(_ e: AXUIElement) -> [AXUIElement] { (attr(e, "AXChildren") as? [AXUIElement]) ?? [] }
func frame(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let v = attr(e, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = attr(e, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}
func item(_ e: AXUIElement) -> Item {
    let label = [str(e, "AXTitle"), str(e, "AXDescription"), str(e, "AXValue")].first { !$0.isEmpty } ?? ""
    return Item(el: e, role: str(e, "AXRole"), label: label, id: str(e, "AXIdentifier"), frame: frame(e), enabled: (attr(e, "AXEnabled") as? Bool) ?? true)
}
func window() -> AXUIElement? {
    if let w = attr(ax, "AXMainWindow") { return (w as! AXUIElement) }
    return (attr(ax, "AXWindows") as? [AXUIElement])?.first
}
func tree() -> [Item] {
    guard let w = window() else { return [] }
    var all: [Item] = [], stack: [(AXUIElement, Int)] = [(w, 0)]
    while let (e, d) = stack.popLast(), all.count < 3000 {
        all.append(item(e))
        if d < 45 { for k in kids(e).reversed() { stack.append((k, d + 1)) } }
    }
    return all
}
func wframe() -> CGRect { window().map(frame) ?? .zero }
func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }
func front() { NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateAllWindows]); pause(0.4) }

func click(_ p: CGPoint) {
    for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        pause(0.08)
    }
}
func key(_ code: CGKeyCode, _ flags: CGEventFlags) {
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
        e?.flags = flags
        e?.post(tap: .cghidEventTap)
        pause(0.05)
    }
}
func swipeRight() {
    let f = wframe()
    let p = CGPoint(x: f.maxX - 200, y: f.midY)
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    pause(0.2)
    func scroll(_ dx: Int32, _ phase: Int64) {
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0) else { return }
        e.location = p
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        e.post(tap: .cghidEventTap)
        pause(0.016)
    }
    scroll(4, 1)
    for _ in 0..<25 { scroll(24, 2) }
    scroll(0, 4)
}
func menuItem(_ menu: String, _ names: [String]) -> Item? {
    guard let bar = attr(ax, "AXMenuBar") else { return nil }
    for top in kids(bar as! AXUIElement) where str(top, "AXTitle") == menu {
        for m in kids(top) { for i in kids(m) where names.contains(str(i, "AXTitle")) { return item(i) } }
    }
    return nil
}
func sidebarOpen(_ t: [Item]) -> Bool {
    let w = wframe()
    return t.contains { $0.label == "Kitchen Search" && $0.frame.width > 1 && $0.frame.minX >= w.minX && $0.frame.minX < w.minX + 320 }
}
var shots = 0
func shot(_ name: String) {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    let id = list.first { ($0[kCGWindowOwnerPID as String] as? Int) == Int(pid) && ($0[kCGWindowLayer as String] as? Int) == 0 }?[kCGWindowNumber as String] as? Int
    shots += 1
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x"] + (id.map { ["-o", "-l", String($0)] } ?? []) + ["\(out)/\(String(format: "%02d", shots))-\(name).png"]
    try? p.run(); p.waitUntilExit()
}
@discardableResult
func state(_ what: String, texts: Bool = false) -> (back: Bool, sidebar: Bool, title: String) {
    let t = tree()
    let back = menuItem("Go", ["Back"])?.enabled ?? false
    let title = window().map { str($0, "AXTitle") } ?? "none"
    let s = sidebarOpen(t)
    let button = t.first { ($0.role == "AXButton" || $0.role == "AXMenuButton") && ($0.label == "Back" || $0.id == "BackButton" || $0.label.hasPrefix("Back")) }
    print("STATE \(what) | title=\(title) | goBack=\(back) | sidebar=\(s ? "open" : "closed") | backButton=\(button.map { "\($0.label)/\($0.id) \($0.enabled)" } ?? "none")")
    if texts {
        let side = s ? wframe().minX + 230 : wframe().minX
        let seen = t.filter { !$0.label.isEmpty && $0.frame.midX > side && $0.frame.width > 1 }.prefix(45)
        print("  SEES " + seen.map { "\($0.role.dropFirst(2)):\($0.label.prefix(40))" }.joined(separator: " ; "))
    }
    return (back, s, title)
}
func setSidebar(_ open: Bool) {
    if sidebarOpen(tree()) == open { return }
    if let m = menuItem("View", ["Show Sidebar", "Hide Sidebar", "Toggle Sidebar"]) {
        AXUIElementPerformAction(m.el, "AXPress" as CFString)
    } else {
        print("  no sidebar menu item; using Control-Command-S"); key(1, [.maskCommand, .maskControl])
    }
    pause(1.2)
    print("  sidebar asked \(open ? "open" : "closed"), is \(sidebarOpen(tree()) ? "open" : "closed")")
}
func go(_ place: String) {
    let wasOpen = sidebarOpen(tree())
    if !wasOpen { setSidebar(true) }
    let w = wframe()
    let hits = tree().filter { $0.label == place && $0.frame.width > 1 && $0.frame.minX >= w.minX && $0.frame.minX < w.minX + 320 && $0.id != "BackButton" }
    guard let h = hits.first(where: { $0.role == "AXStaticText" }) ?? hits.first else { print("  NO sidebar row \(place)"); return }
    click(CGPoint(x: h.frame.midX, y: h.frame.midY)); pause(1.5)
    print("  clicked sidebar \(place)")
}
func open(_ wanted: String?) -> Bool {
    let w = wframe(), t = tree()
    let left = sidebarOpen(t) ? w.minX + 230 : w.minX
    let content = t.filter { $0.frame.midX > left && $0.frame.minY > w.minY + 60 && $0.frame.midY < w.maxY - 10 && $0.frame.width > 20 && $0.frame.height > 8 }
    let hits = wanted.map { n in content.filter { $0.label.localizedCaseInsensitiveContains(n) } } ?? content.filter { $0.role == "AXButton" && !$0.label.isEmpty }
    guard let h = hits.first(where: { $0.role == "AXButton" }) ?? hits.first else { print("  NOTHING to open for \(wanted ?? "first button")"); return false }
    click(CGPoint(x: h.frame.midX, y: h.frame.midY)); pause(1.8)
    print("  opened \(h.role) \(h.label.prefix(60))")
    return true
}
func back(_ how: String) {
    front()
    switch how {
    case "button":
        let w = wframe()
        if let b = tree().first(where: { $0.role == "AXButton" && ($0.label.hasPrefix("Back") || $0.id == "BackButton") && $0.frame.minY < w.minY + 80 }) {
            click(CGPoint(x: b.frame.midX, y: b.frame.midY))
        } else { print("  NO back button in the toolbar") }
    case "command-[": key(33, .maskCommand)
    case "menu": if let m = menuItem("Go", ["Back"]) { AXUIElementPerformAction(m.el, "AXPress" as CFString) } else { print("  NO Go > Back") }
    default: swipeRight()
    }
    pause(1.5)
}

front()
print("trusted", AXIsProcessTrusted(), "window", wframe())
state("launch", texts: true); shot("launch")
let toolbar = tree().filter { $0.role == "AXButton" && $0.frame.minY < wframe().minY + 60 }
print("TOOLBAR " + toolbar.map { "\($0.label)/\($0.id)" }.joined(separator: " ; "))

let trips: [(place: String, item: String?)] = [("Cookbooks", "Weeknights"), ("My Recipes", "Lemon Pantry Pasta"), ("Chefs", nil)]
let ways = ["button", "command-[", "menu", "swipe"]
for sidebar in [true, false] {
    for trip in trips {
        for way in (trip.place == "Cookbooks" ? ways : ["button", "command-["]) {
            let tag = "\(trip.place.replacingOccurrences(of: " ", with: ""))-\(sidebar ? "open" : "closed")-\(way)"
            print("== \(tag)")
            front(); go(trip.place); setSidebar(sidebar)
            state("list", texts: way == "button" && sidebar)
            guard open(trip.item) else { shot(tag + "-nothing"); continue }
            let there = state("opened", texts: way == "button" && sidebar)
            if way == "button" { shot(tag + "-opened") }
            back(way)
            let after = state("after back")
            print("RESULT \(tag) opened=\(there.back) wentBack=\(there.back && !after.back) sidebarBefore=\(sidebar) onPage=\(there.sidebar) after=\(after.sidebar)")
            if way == "button" || after.back { shot(tag + "-after") }
        }
    }
}
print("== two deep, sidebar open")
front(); go("Cookbooks"); setSidebar(true)
if open("Weeknights") {
    state("cookbook")
    _ = open("Lemon Pantry Pasta"); state("recipe in cookbook", texts: true); shot("two-deep")
    back("command-["); state("after one back")
    back("command-["); state("after two backs"); shot("two-deep-after")
}
print("== another place from an open page")
front(); go("Cookbooks"); _ = open("Weeknights"); go("Chefs"); state("chefs from cookbook"); shot("other-place")
print("== narrow window")
if let w = window() {
    var s = CGSize(width: 700, height: 600)
    AXUIElementSetAttributeValue(w, "AXSize" as CFString, AXValueCreate(.cgSize, &s)!); pause(1)
    print("  window", wframe())
    front(); go("Cookbooks"); setSidebar(true); state("list")
    if open("Weeknights") { state("opened"); shot("narrow-opened"); back("button"); state("after back"); shot("narrow-after") }
}
print("DONE")
