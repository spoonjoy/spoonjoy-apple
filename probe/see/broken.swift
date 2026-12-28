import AppKit

// One small program per way a Mac app can fail to open. It takes the place of the real app's program.
@main
@MainActor
struct Broken {
    static func main() {
#if GONE
        exit(0)
#elseif CRASH
        abort()
#else
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
    #if !NO_WINDOW
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Stand-in"
        window.makeKeyAndOrderFront(nil)
    #endif
    #if CRASH_LATER
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { abort() }
    #elseif FREEZE
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { while true { sleep(60) } }
    #endif
        app.run()
#endif
    }
}
