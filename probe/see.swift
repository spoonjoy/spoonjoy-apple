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

let app = NSWorkspace.shared.runningApplications.first { $0.executableURL?.lastPathComponent == "Spoonjoy" }
let pid = app?.processIdentifier ?? -1
let ax = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(ax, 5)
if !["spotlight", "shot", "away", "allow", "key"].contains(args[1]) { app?.activate(options: [.activateAllWindows]); pause(0.5) }

let windows = (attr(ax, "AXWindows") as? [AXUIElement]) ?? []
let main = attr(ax, "AXMainWindow").map { $0 as! AXUIElement } ?? windows.first
func tree(_ root: AXUIElement? = nil) -> [Item] {
    guard let top = root ?? main else { return [] }
    var all: [Item] = [], stack = [(top, 0)]
    while let (e, d) = stack.popLast(), all.count < 3000 {
        let label = [str(e, "AXTitle"), str(e, "AXDescription")].first { !$0.isEmpty } ?? ""
        all.append(Item(el: e, role: str(e, "AXRole"), label: label, id: str(e, "AXIdentifier"), value: str(e, "AXValue"), frame: frame(e)))
        if d < 45 { for k in kids(e).reversed() { stack.append((k, d + 1)) } }
    }
    return all
}
func everything() -> [Item] {
    let one = tree()
    return windows.count > 1 ? one + windows.flatMap { tree($0) } : one
}
func says(_ i: Item, _ text: String) -> Bool {
    (i.label + " " + i.value).contains(text) || tree(i.el).contains { ($0.label + " " + $0.value).contains(text) }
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
case "away":
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate(options: [])
    pause(1); print("  Finder in front; Spoonjoy active: \(app?.isActive ?? false)")
case "key":
    if args[2] == "settings" { app?.activate(options: [.activateAllWindows]); pause(1); key(43, .maskCommand) } else { key(53) }
case "type":
    guard let f = everything().first(where: { $0.id == args[2] && $0.role.hasPrefix("AXText") }) ?? everything().first(where: { $0.id == args[2] }), let text = try? String(contentsOfFile: args[3], encoding: .utf8) else { print("  NO FIELD: \(args[2])"); exit(0) }
    AXUIElementPerformAction(f.el, "AXScrollToVisible" as CFString); pause(0.5)
    let r = frame(f.el); click(CGPoint(x: r.midX, y: r.midY)); pause(0.5)
    AXUIElementSetAttributeValue(f.el, "AXFocused" as CFString, kCFBooleanTrue); pause(0.3)
    key(0, .maskCommand); key(51); typeText(text); pause(0.5)
    print("  typed \(text.count) characters in \(args[2]); it holds \(str(f.el, "AXValue").count)")
case "menu":
    let all = everything().filter { $0.id == args[2] && (args.count < 5 || says($0, args[4])) }
    guard let b = all.first(where: { ["AXMenuButton", "AXPopUpButton", "AXButton"].contains($0.role) }) ?? all.first else { print("  NO MENU: \(args[2])"); exit(0) }
    AXUIElementPerformAction(b.el, "AXScrollToVisible" as CFString); pause(0.6)
    let r = frame(b.el); click(CGPoint(x: r.midX, y: r.midY)); pause(1.5)
    let bar = (kids(ax).filter { str($0, "AXRole") == "AXMenuBar" }).flatMap { tree($0) }.map(\.el)
    let open = (tree(ax) + tree(b.el)).filter { i in i.role == "AXMenuItem" && !bar.contains { CFEqual($0, i.el) } }
    guard let i = open.first(where: { $0.label == args[3] }) else {
        print("  NOT IN THE MENU: \(args[3]); there: \(open.map(\.label))"); key(53); exit(0)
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
    for _ in 0..<(args.count > 3 ? Int(args[3])! : 4) { print("  stepped up: \(AXUIElementPerformAction(s.el, "AXIncrement" as CFString).rawValue)"); pause(0.4) }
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
    let hits = everything().filter { ($0.id == args[2] || $0.label == args[2] || $0.value == args[2]) && (args.count < 4 || says($0, args[3])) }
    guard let h = hits.first(where: { ["AXButton", "AXCheckBox", "AXRadioButton"].contains($0.role) }) ?? hits.first else { print("  NOT THERE: \(args[2])"); exit(0) }
    AXUIElementPerformAction(h.el, "AXScrollToVisible" as CFString); pause(0.8)
    let f = frame(h.el), w = main.map(frame) ?? .zero
    if w.insetBy(dx: 4, dy: 50).contains(CGPoint(x: f.midX, y: f.midY)) {
        click(CGPoint(x: f.midX, y: f.midY)); print("  clicked \(args[2]) \(f)")
    } else {
        print("  pressed \(args[2]) out of view \(f): \(AXUIElementPerformAction(h.el, "AXPress" as CFString).rawValue)")
    }
case "date":
    let near = everything().filter { $0.id == args[2] }.flatMap { tree($0.el) }
    guard let d = near.first(where: { $0.role == "AXDateTimeArea" }) ?? near.first else { print("  NO DATE: \(args[2])"); exit(0) }
    let f = ISO8601DateFormatter(); f.formatOptions = [.withFullDate]
    let want = f.date(from: args[3])!.addingTimeInterval(12 * 3600)
    let set = AXUIElementSetAttributeValue(d.el, "AXValue" as CFString, want as CFDate).rawValue
    pause(0.5)
    if set != 0 {
        let r = frame(d.el); click(CGPoint(x: r.midX, y: r.midY)); pause(0.3); key(126); pause(0.3)
    }
    print("  set \(args[2]) (\(d.role)) to \(args[3]): \(set); it holds \(String(describing: attr(d.el, "AXValue")))")
case "back":
    let top = main.map { frame($0).minY + 80 } ?? 0
    if let b = tree().first(where: { $0.role == "AXButton" && ($0.label.hasPrefix("Back") || $0.id == "BackButton" || $0.label == "chevron.backward") && $0.frame.minY < top }) {
        click(CGPoint(x: b.frame.midX, y: b.frame.midY)); print("  clicked Back")
    } else { print("  NO back button in the toolbar") }
default: exit(2)
}
