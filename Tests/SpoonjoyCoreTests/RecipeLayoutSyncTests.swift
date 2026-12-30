import Foundation
import Testing
@testable import SpoonjoyCore

/// What this device keeps of the cook's layout choices, and what it asks of `/api/v1/me/recipe-layout`. The journeys in
/// `RecipeLayoutJourneyTests` run the same through the app's store.
@Suite("Recipe layout on the cook's account")
struct RecipeLayoutSyncTests {
    private static let start = Date(timeIntervalSince1970: 1_793_000_000.123)

    private static func choosing(_ record: RecipeLayoutRecord, _ choice: RecipeLayoutChoice, _ on: Bool, after seconds: Double) -> RecipeLayoutRecord {
        var layout = record.layout
        layout[choice] = on
        return record.choosing(layout, at: start.addingTimeInterval(seconds))
    }

    @Test("choices made in one go are sent together, and choices made apart one at a time, oldest first")
    func sendsOldestFirst() {
        let hidden = RecipeLayoutRecord(account: RecipeLayout(miseEnPlace: false, stepAmounts: false, notes: true, largeText: false))
        let shown = hidden.choosing(hidden.layout.showingIngredients, at: Self.start)
        #expect(Set(shown.nextToSend.keys) == ["miseEnPlace", "stepAmounts"])
        let larger = Self.choosing(shown, .largeText, true, after: 5)
        #expect(Set(larger.nextToSend.keys) == ["miseEnPlace", "stepAmounts"])
        let next = larger.answered(shown.layout, to: larger.nextToSend)
        #expect(next.nextToSend == ["largeText": .init(on: true, madeAt: Self.start.addingTimeInterval(5))])
        #expect(next.layout.largeText)
        #expect(next.answered(next.layout, to: next.nextToSend).nextToSend.isEmpty)
    }

    @Test("choosing what is already on show makes no change")
    func nothingChanged() {
        #expect(RecipeLayoutRecord().choosing(.standard, at: Self.start) == RecipeLayoutRecord())
    }

    @Test("a choice changed again while it was being sent is kept, shown and sent again")
    func changedWhileSending() {
        let first = Self.choosing(RecipeLayoutRecord(), .notes, false, after: 0)
        let sent = first.nextToSend
        let again = Self.choosing(first, .notes, true, after: 1)
        let answered = again.answered(first.layout, to: sent)
        #expect(answered.layout.notes)
        #expect(answered.nextToSend == ["notes": .init(on: true, madeAt: Self.start.addingTimeInterval(1))])
    }

    @Test("what the account answers shows, except where a change made here still waits")
    func accountAnswers() {
        let waiting = Self.choosing(RecipeLayoutRecord(), .notes, false, after: 0)
        let read = waiting.answered(RecipeLayout(miseEnPlace: false, stepAmounts: true, notes: true, largeText: true))
        #expect(read.layout == RecipeLayout(miseEnPlace: false, stepAmounts: true, notes: false, largeText: true))
    }

    @Test("the saved kitchen keeps the choices and what is still to send, and one saved before them still opens")
    func savedWithTheKitchen() throws {
        let record = Self.choosing(RecipeLayoutRecord(), .largeText, true, after: 0)
        let kitchen = NativeAppSnapshot.bootstrap(shoppingList: nil, accountID: "chef", environment: .production, savedAt: "2026-12-29T00:00:00.000Z")
        let saved = try JSONEncoder().encode(kitchen.updatingRecipeLayout(record, savedAt: "2026-12-29T00:00:01.000Z").completingFirstRun(savedAt: "2026-12-29T00:00:02.000Z"))
        #expect(try JSONDecoder().decode(NativeAppSnapshot.self, from: saved).recipeLayout == record)
        #expect(try JSONDecoder().decode(NativeAppSnapshot.self, from: JSONEncoder().encode(kitchen)).recipeLayout == nil)
    }

    @Test("the account is read with GET, and a change goes with how long ago it was made")
    func requests() throws {
        let configuration = APIClientConfiguration(baseURL: APIClientConfiguration.spoonjoyProduction.baseURL, bearerToken: "sj_token")
        let read = try RecipeLayoutRequests.read().urlRequest(configuration: configuration)
        #expect(read.method == .get)
        #expect(read.url.path == "/api/v1/me/recipe-layout")

        let changes = Self.choosing(RecipeLayoutRecord(), .notes, false, after: 0).nextToSend
        let save = try RecipeLayoutRequests.save(changes, at: Self.start.addingTimeInterval(90)).urlRequest(configuration: configuration)
        #expect(save.method == .patch)
        #expect(save.url.path == "/api/v1/me/recipe-layout")
        let body = try JSONDecoder().decode([String: JSONValue].self, from: #require(save.body))
        #expect(body == ["notes": .bool(false), "changedSecondsAgo": .number(90)])

        // The clock was set back since.
        let early = try RecipeLayoutRequests.save(changes, at: Self.start.addingTimeInterval(-90)).urlRequest(configuration: configuration)
        #expect(try JSONDecoder().decode([String: JSONValue].self, from: #require(early.body))["changedSecondsAgo"] == .number(0))
    }

    @Test("the answer is the account's four choices")
    func answer() throws {
        let answer = Data(#"{"ok":true,"requestId":"r","data":{"layout":{"miseEnPlace":true,"stepAmounts":false,"notes":true,"largeText":true}}}"#.utf8)
        #expect(try APIEnvelope<RecipeLayoutData>.decode(answer).data.layout == RecipeLayout(miseEnPlace: true, stepAmounts: false, notes: true, largeText: true))
    }
}
