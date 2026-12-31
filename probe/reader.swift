import AppKit
import CoreSpotlight
import EventKit

// Throwaway for spoonjoy-apple#849. Built into two small apps: one with Spoonjoy's own bundle id, because the search
// index only answers the app that filled it, and one that reads Reminders.
let args = CommandLine.arguments
let done = DispatchSemaphore(value: 0)
setvbuf(stdout, nil, _IOLBF, 0)

if args[1] == "spotlight" {
    var found: [String] = []
    let query = CSSearchQuery(queryString: "title == \"*quokka*\"cd || contentDescription == \"*quokka*\"cd || title == \"*\"", attributes: ["title", "contentDescription"])
    query.foundItemsHandler = { items in
        found += items.map { "  \($0.domainIdentifier ?? "-") | \($0.attributeSet.title ?? "") | \($0.attributeSet.contentDescription ?? "")" }
    }
    query.completionHandler = { error in
        print("index of \(Bundle.main.bundleIdentifier ?? "?"): \(found.count) entries, error: \(String(describing: error))")
        found.sorted().forEach { print($0) }
        done.signal()
    }
    query.start()
} else {
    let store = EKEventStore()
    Task {
        let allowed = (try? await store.requestFullAccessToReminders()) ?? false
        if args[1] == "make-list" {
            let list = EKCalendar(for: .reminder, eventStore: store)
            list.title = "Groceries"
            list.source = store.defaultCalendarForNewReminders()?.source ?? store.sources.first { $0.sourceType == .local } ?? store.sources.first
            do { try store.saveCalendar(list, commit: true); print("made the Groceries list") } catch { print("NO LIST MADE: \(error)") }
        }
        let lists = store.calendars(for: .reminder)
        print("reminders access: \(allowed), lists: \(lists.map(\.title))")
        store.fetchReminders(matching: store.predicateForReminders(in: lists)) { reminders in
            for reminder in (reminders ?? []).sorted(by: { ($0.title ?? "") < ($1.title ?? "") }) {
                print("  [\(reminder.calendar?.title ?? "")] \(reminder.title ?? "") -- notes: \((reminder.notes ?? "").replacingOccurrences(of: "\n", with: " / "))")
            }
            print("  \(reminders?.count ?? 0) reminders")
            done.signal()
        }
    }
}
if done.wait(timeout: .now() + 25) == .timedOut { print("no answer in 25 seconds") }
