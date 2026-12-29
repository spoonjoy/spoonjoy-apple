import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

// Throwaway for spoonjoy-apple#869. Has Spoonjoy's bundle id, because the search index only answers the app that filled it.
let args = CommandLine.arguments
let done = DispatchSemaphore(value: 0)
setvbuf(stdout, nil, _IOLBF, 0)
if args[1] == "plant" {
    // What an earlier version could have left: one entry in each domain given, under another account's name.
    let items = args[2].split(separator: "\n").enumerated().map { n, domain in
        let set = CSSearchableItemAttributeSet(contentType: .text)
        set.title = "Quokkaold \(n)"
        set.contentDescription = "left by an earlier account"
        return CSSearchableItem(uniqueIdentifier: "probe-old-\(n)", domainIdentifier: String(domain), attributeSet: set)
    }
    CSSearchableIndex.default().indexSearchableItems(items) { error in
        print("planted \(items.count) entries, error: \(String(describing: error))")
        done.signal()
    }
} else {
    var found: [String] = []
    let query = CSSearchQuery(queryString: "title == \"*\"", attributes: ["title", "contentDescription"])
    query.foundItemsHandler = { items in
        found += items.map { "  \($0.domainIdentifier ?? "-") | \($0.attributeSet.title ?? "") | \($0.attributeSet.contentDescription ?? "")" }
    }
    query.completionHandler = { error in
        print("INDEX of \(Bundle.main.bundleIdentifier ?? "?"): \(found.count) entries, error: \(error.map { "\($0)" } ?? "nil")")
        found.sorted().forEach { print($0) }
        done.signal()
    }
    query.start()
}
if done.wait(timeout: .now() + 25) == .timedOut { print("NO ANSWER in 25 seconds") }
