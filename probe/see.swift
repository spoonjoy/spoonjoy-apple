import AppKit
import ApplicationServices

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
if args[1] == "trusted" { print("Accessibility", AXIsProcessTrusted()); exit(AXIsProcessTrusted() ? 0 : 3) }
struct Item { let el: AXUIElement; let role, label, id, value: String; let frame: CGRect }

func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
}
func str(_ e: AXUIElement, _ k: String) -> String {
    let v = attr(e, k)
    return (v as? String) ?? (v as? NSNumber)?.stringValue ?? ""
}
func kids(_ e: AXUIElement) -> [AXUIElement] { (attr(e, "AXChildren") as? [AXUIElement]) ?? [] }
func frame(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let v = attr(e, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = attr(e, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}
func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }

let appName = ProcessInfo.processInfo.environment["PROBE_APP"] ?? "Spoonjoy"
let app = NSWorkspace.shared.runningApplications.first { $0.executableURL?.lastPathComponent == appName }
// Ends the app the moment its session is gone from the file a debug build keeps it in, or some milliseconds later.
if args[1] == "killwhen" {
    guard let app else { print("  NOT RUNNING"); exit(0) }
    func signedIn() -> Bool { ((try? String(contentsOfFile: args[2], encoding: .utf8)) ?? "").contains("\"session\"") }
    guard signedIn() else { print("  NO SESSION TO WATCH"); exit(0) }
    let end = Date().addingTimeInterval(60)
    while signedIn(), Date() < end { usleep(500) }
    guard Date() < end else { print("  THE SESSION NEVER WENT"); exit(0) }
    usleep(UInt32(args[3])! * 1000)
    print("  session gone; ended the app \(args[3]) ms later: \(kill(app.processIdentifier, SIGKILL))")
    exit(0)
}
let pid = app?.processIdentifier ?? -1
let ax = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(ax, 5)
if !["spotlight", "shot", "away", "allow", "key", "has-window", "around"].contains(args[1]) { app?.activate(options: [.activateAllWindows]); pause(0.5) }

if args[1] == "has-window" {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    exit(all.contains { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0 } ? 0 : 1)
}
let windows = (attr(ax, "AXWindows") as? [AXUIElement]) ?? []
let main = attr(ax, "AXMainWindow").map { $0 as! AXUIElement } ?? windows.first
let ordered = (main.map { [$0] } ?? []) + windows.filter { w in main.map { !CFEqual($0, w) } ?? true }
func tree() -> [Item] { ordered.flatMap { tree($0) } }
/// Brings the window holding a control to the front, so a click lands on it and not on a window over it.
func raise(_ item: Item) -> CGRect {
    var e = item.el
    while str(e, "AXRole") != "AXWindow", let up = attr(e, "AXParent") { e = up as! AXUIElement }
    AXUIElementPerformAction(e, "AXRaise" as CFString); pause(0.4)
    return frame(e)
}
func tree(_ top: AXUIElement) -> [Item] {
    var all: [Item] = [], stack = [(top, 0)]
    while let (e, d) = stack.popLast(), all.count < 3000 {
        let label = [str(e, "AXTitle"), str(e, "AXDescription")].first { !$0.isEmpty } ?? ""
        all.append(Item(el: e, role: str(e, "AXRole"), label: label, id: str(e, "AXIdentifier"), value: str(e, "AXValue"), frame: frame(e)))
        if d < 45 { for k in kids(e).reversed() { stack.append((k, d + 1)) } }
    }
    return all
}
func click(_ p: CGPoint) {
    for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        pause(0.08)
    }
}

func shot(_ out: String, _ name: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "\(out)/\(name).png"]
    try? p.run(); p.waitUntilExit()
}
func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
        e?.flags = flags; e?.post(tap: .cghidEventTap); pause(0.05)
    }
}
func typeText(_ text: String) {
    for c in text {
        let units = Array(String(c).utf16)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
            e?.flags = []
            e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            e?.post(tap: .cghidEventTap)
        }
        pause(0.03)
    }
}
func others(_ names: [String]) -> [(String, AXUIElement)] {
    NSWorkspace.shared.runningApplications.compactMap { a in
        let n = a.executableURL?.lastPathComponent ?? ""
        return names.contains(n) ? (n, AXUIElementCreateApplication(a.processIdentifier)) : nil
    }
}

switch args[1] {
case "shot": shot(args[2], args[3])
case "has": exit(tree().contains { $0.id == args[2] || $0.label == args[2] } ? 0 : 1)
case "resize":
    guard let w = main else { print("  NO WINDOW"); exit(0) }
    var origin = CGPoint(x: 10, y: 40), size = CGSize(width: Double(args[2])!, height: Double(args[3])!)
    AXUIElementSetAttributeValue(w, "AXPosition" as CFString, AXValueCreate(.cgPoint, &origin)!)
    AXUIElementSetAttributeValue(w, "AXSize" as CFString, AXValueCreate(.cgSize, &size)!); pause(2)
    print("  asked for \(args[2])x\(args[3]); window is \(frame(w)), display is \(CGDisplayBounds(CGMainDisplayID()))")
case "shows": exit(tree().contains { $0.value == args[2] } ? 0 : 1)
case "around": // what is on screen, and what the Shortcuts and Siri windows say
    let seen = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).map { "\($0[kCGWindowOwnerName as String] ?? "?") layer \($0[kCGWindowLayer as String] ?? 0)" }
    var said = ["on screen: " + Set(seen).sorted().joined(separator: "; ")]
    for a in NSWorkspace.shared.runningApplications {
        let n = a.executableURL?.lastPathComponent ?? ""
        guard ["shortcut", "siri", "notificationcenter", "workflow", "coreservicesuiagent"].contains(where: { n.lowercased().contains($0) }) else { continue }
        let e = AXUIElementCreateApplication(a.processIdentifier); AXUIElementSetMessagingTimeout(e, 3)
        let items = ((attr(e, "AXWindows") as? [AXUIElement]) ?? []).flatMap { tree($0) }
        said += items.filter { !($0.label + $0.value).isEmpty }.prefix(150).map { "  \(n) | \($0.role.dropFirst(2)) | \($0.label) | \($0.value)" }
        for b in items where b.role == "AXButton" && ["Allow", "Always Allow", "Continue", "OK", "Done", "Run"].contains(b.label) && n != "Shortcuts" {
            said.append("  pressed \(b.label) of \(n): \(AXUIElementPerformAction(b.el, "AXPress" as CFString).rawValue)")
        }
    }
    let words = said.joined(separator: "\n"); print("-- \(args[3])\n" + words)
    try? words.write(toFile: "\(args[2])/\(args[3]).txt", atomically: true, encoding: .utf8)
case "find": // types in the window's search field
    let fields = tree().filter { $0.role == "AXTextField" && (str($0.el, "AXSubrole") == "AXSearchField" || $0.label.contains("Search")) }
    guard let f = fields.max(by: { $0.frame.minX < $1.frame.minX }) else { print("  NO SEARCH FIELD"); exit(0) }
    _ = raise(f); click(CGPoint(x: f.frame.midX, y: f.frame.midY)); pause(0.5)
    AXUIElementSetAttributeValue(f.el, "AXFocused" as CFString, kCFBooleanTrue); pause(0.3)
    key(0, .maskCommand); key(51); typeText(args[2]); pause(3); print("  searched for \(args[2]); it holds \(str(f.el, "AXValue"))")
case "double":
    guard let h = tree().last(where: { $0.label == args[2] || $0.value == args[2] }) else { print("  NOT THERE: \(args[2])"); exit(0) }
    let p = CGPoint(x: h.frame.midX, y: h.frame.midY)
    for n in 1...2 { for t in [CGEventType.leftMouseDown, .leftMouseUp] {
        let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
        e?.setIntegerValueField(.mouseEventClickState, value: Int64(n)); e?.post(tap: .cghidEventTap); pause(0.05)
    } }
    pause(2); print("  double-clicked \(args[2]) \(h.frame)")
case "away":
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate(options: [])
    pause(1); print("  Finder in front; Spoonjoy active: \(app?.isActive ?? false)")
case "key":
    if args[2] == "escape" { key(53); break }
    app?.activate(options: [.activateAllWindows]); pause(1)
    key(args[2] == "quit" ? 12 : 43, .maskCommand)
case "type":
    guard let f = tree().first(where: { $0.id == args[2] }), let text = try? String(contentsOfFile: args[3], encoding: .utf8) else { print("  NO FIELD: \(args[2])"); exit(0) }
    _ = raise(f); AXUIElementPerformAction(f.el, "AXScrollToVisible" as CFString); pause(0.5)
    let r = frame(f.el); click(CGPoint(x: r.midX, y: r.midY)); pause(0.5)
    AXUIElementSetAttributeValue(f.el, "AXFocused" as CFString, kCFBooleanTrue); pause(0.3)
    key(0, .maskCommand); key(51); typeText(text); pause(0.5)
    print("  typed \(text.count) characters in \(args[2]); it holds \(str(f.el, "AXValue").count)")
case "menu":
    guard let b = tree().first(where: { $0.id == args[2] && ["AXMenuButton", "AXPopUpButton", "AXButton"].contains($0.role) }) ?? tree().first(where: { $0.id == args[2] }) else { print("  NO MENU: \(args[2])"); exit(0) }
    let r = frame(b.el); click(CGPoint(x: r.midX, y: r.midY)); pause(1.5)
    guard let i = tree(ax).first(where: { $0.role == "AXMenuItem" && $0.label == args[3] }) else {
        print("  NOT IN THE MENU: \(args[3]); there: \(tree(b.el).filter { $0.role == "AXMenuItem" }.map(\.label))"); key(53); exit(0)
    }
    print("  chose \(args[3]): \(AXUIElementPerformAction(i.el, "AXPress" as CFString).rawValue)")
case "confirm":
    let hits = tree(ax).filter { $0.role == "AXButton" && $0.label == args[2] && !$0.id.hasPrefix("settings.") }
    guard let b = hits.last else { print("  NOTHING TO CONFIRM: \(args[2])"); exit(0) }
    print("  confirmed \(args[2]) (1 of \(hits.count)): \(AXUIElementPerformAction(b.el, "AXPress" as CFString).rawValue)")
case "allow":
    for (name, el) in others(["UserNotificationCenter", "universalAccessAuthWarn", "CoreServicesUIAgent", "tccd"]) {
        for b in tree(el) where b.role == "AXButton" && ["Allow Full Access", "Allow", "OK"].contains(b.label) {
            print("  \(name) asked; pressed \(b.label): \(AXUIElementPerformAction(b.el, "AXPress" as CFString).rawValue)")
        }
    }
case "step":
    let hits = tree(ax).filter { $0.id == args[2] }
    let inner = hits.flatMap { tree($0.el) }.first { $0.role == "AXIncrementor" } ?? hits.first
    guard let s = inner else { print("  NO STEPPER: \(args[2])"); exit(0) }
    for _ in 0..<4 { print("  stepped up: \(AXUIElementPerformAction(s.el, "AXIncrement" as CFString).rawValue)"); pause(0.4) }
case "spotlight":
    key(49, .maskCommand); pause(2)
    typeText(args[4]); pause(7)
    shot(args[2], args[3])
    let lines = others(["Spotlight"]).flatMap { tree($0.1) }.filter { !($0.label + $0.value).isEmpty }.map { "  \($0.role.dropFirst(2)) | \($0.label) | \($0.value)" }
    print("-- Spotlight, searched for \(args[4])\n" + lines.prefix(40).joined(separator: "\n"))
    try? lines.joined(separator: "\n").write(toFile: "\(args[2])/\(args[3]).txt", atomically: true, encoding: .utf8)
    key(53); pause(0.4); key(53)
case "look":
    let out = args[2], name = args[3]
    var lines = ["window: " + (main.map { "\(str($0, "AXTitle")) \(frame($0)) of \(windows.count)" } ?? "none")]
    for i in tree() where !(i.label + i.value + i.id).isEmpty {
        lines.append("  \(i.role.dropFirst(2)) | \(i.label) | \(i.value) | \(i.id)")
    }
    let text = lines.joined(separator: "\n")
    print("-- \(name)\n" + lines.prefix(70).joined(separator: "\n"))
    try? text.write(toFile: "\(out)/\(name).txt", atomically: true, encoding: .utf8)
    shot(out, name)
case "press":
    let hits = tree().filter { $0.id == args[2] || $0.label == args[2] }
    guard let h = hits.first(where: { ["AXButton", "AXCheckBox"].contains($0.role) }) ?? hits.first else { print("  NOT THERE: \(args[2])"); exit(0) }
    let w = raise(h); AXUIElementPerformAction(h.el, "AXScrollToVisible" as CFString); pause(0.8)
    let f = frame(h.el)
    if w.insetBy(dx: 4, dy: 50).contains(CGPoint(x: f.midX, y: f.midY)) {
        click(CGPoint(x: f.midX, y: f.midY)); print("  clicked \(args[2]) \(f)")
    } else {
        print("  pressed \(args[2]) out of view \(f): \(AXUIElementPerformAction(h.el, "AXPress" as CFString).rawValue)")
    }
case "back":
    let top = main.map { frame($0).minY + 80 } ?? 0
    if let b = tree().first(where: { $0.role == "AXButton" && ($0.label.hasPrefix("Back") || $0.id == "BackButton" || $0.label == "chevron.backward") && $0.frame.minY < top }) {
        click(CGPoint(x: b.frame.midX, y: b.frame.midY)); print("  clicked Back")
    } else { print("  NO back button in the toolbar") }
default: exit(2)
}
