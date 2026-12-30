
// Throwaway, for ourostack testing only: asks for an add the way Siri does, by running the app's own App Intent, and
// writes down when the one handler behind Siri and the list's button was asked, when it answered and what it said.
@available(iOS 27.0, macOS 27.0, *)
@MainActor
enum See928Hook {
    private static var folder: URL?

    static func start() {
        guard let path = ProcessInfo.processInfo.environment["SEE928_DIR"], folder == nil else { return }
        folder = URL(fileURLWithPath: path)
        log("READY build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")
        guard let perform = AddShoppingListItemAction.perform, let dialog = AddShoppingListItemAction.dialog else { return log("NOT BOUND") }
        AddShoppingListItemAction.perform = { input in
            let start = Date()
            log("ASKED \(input.name) | list on screen: \(ShoppingLiveAdd.host != nil)")
            do {
                let output = try await perform(input)
                log("ANSWERED \(input.name) | \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
                return output
            } catch {
                log("THREW \(input.name) | \(String(format: "%.1f", Date().timeIntervalSince(start))) s | \(type(of: error))")
                throw error
            }
        }
        AddShoppingListItemAction.dialog = { input, result in
            let words = try await dialog(input, result)
            log("SAYS \(input.name) | \(said(words))")
            return words
        }
        Task { @MainActor in
            let ask = URL(fileURLWithPath: path).appendingPathComponent("ask.json")
            while true {
                if let data = try? Data(contentsOf: ask), let asked = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let name = asked["name"] as? String {
                    try? FileManager.default.removeItem(at: ask)
                    let quantity = asked["quantity"] as? Double
                    Task { @MainActor in _ = try? await AddShoppingListItemIntent(AddShoppingListItemInput(name: name, quantity: quantity, unit: nil)).perform() }
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private static func said(_ words: Any) -> String {
        let all = String(describing: words).replacingOccurrences(of: "\n", with: " ")
        guard let from = all.range(of: "key: \""), let to = all.range(of: "\"", range: from.upperBound..<all.endIndex) else { return String(all.prefix(600)) }
        return String(all[from.upperBound..<to.lowerBound])
    }

    private static func log(_ text: String) {
        guard let file = folder?.appendingPathComponent("hook.txt") else { return }
        if !FileManager.default.fileExists(atPath: file.path) { try? Data().write(to: file) }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((text + "\n").utf8))
        try? handle.close()
    }
}
