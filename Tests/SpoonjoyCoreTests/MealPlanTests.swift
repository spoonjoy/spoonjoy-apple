import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Meal plan")
struct MealPlanTests {
    private static func day(_ text: String) throws -> MealPlanDay {
        try #require(MealPlanDay(text))
    }

    private static func meal(_ id: String, _ day: String, _ type: MealType = .dinner, at position: Int = 0) throws -> MealPlanEntry {
        MealPlanEntry(
            id: id, date: try Self.day(day), mealType: type, position: position, kind: .recipe,
            recipe: MealPlanRecipe(id: "recipe_\(id)", title: id)
        )
    }

    private static func answer(_ entries: [MealPlanEntry], cursor: String) throws -> MealPlanReadData {
        MealPlanReadData(firstDayOfWeek: 1, entries: entries, syncCursor: try #require(MealPlanCursor(rawValue: cursor)))
    }

    // MARK: Days

    @Test("a day reads and writes as the API does, and agrees with the Gregorian calendar")
    func days() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        // From 1586, just after the Gregorian calendar began, to 2134.
        for number in stride(from: -140_000, through: 60_000, by: 97) {
            let day = MealPlanDay(number: number)
            let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: Date(timeIntervalSince1970: Double(number) * 86_400))
            #expect(day.text == String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!))
            #expect(day.weekday == parts.weekday! - 1)
            #expect(MealPlanDay(day.text) == day)
        }
        #expect(MealPlanDay("2028-02-29") != nil)
        for wrong in ["2026-02-29", "2026-13-01", "2026-6-2", "2026-06-02T00:00", "2026-06", "+026-06-02", "", "2026-00-10"] {
            #expect(MealPlanDay(wrong) == nil)
        }
    }

    @Test("today is the day where the cook is, not the day in UTC")
    func today() throws {
        // Eight in the evening in Seattle on 2 June is already 3 June in UTC, and noon on 3 June in Tokyo.
        let evening = Date(timeIntervalSince1970: 1_780_455_600)
        #expect(MealPlanDay(evening, in: .gmt).text == "2026-06-03")
        #expect(MealPlanDay(evening, in: try #require(TimeZone(identifier: "America/Los_Angeles"))).text == "2026-06-02")
        #expect(MealPlanDay(evening, in: try #require(TimeZone(identifier: "Asia/Tokyo"))).text == "2026-06-03")
    }

    @Test("a week starts on the plan's first day")
    func weeks() throws {
        // 2 June 2026 is a Tuesday.
        let tuesday = try Self.day("2026-06-02")
        #expect(tuesday.week(startingOn: 1).from.text == "2026-06-01")
        #expect(tuesday.week(startingOn: 1).to.text == "2026-06-07")
        #expect(tuesday.week(startingOn: 0).from.text == "2026-05-31")
        #expect(tuesday.week(startingOn: 6).from.text == "2026-05-30")
        #expect(tuesday.week(startingOn: 2).from == tuesday)
        #expect(tuesday.week(startingOn: 1).days.count == 7)
        #expect(tuesday.week(startingOn: 1).count == 7)
    }

    @Test("a day that isn't one is refused when it is read")
    func undecodableDay() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode([MealPlanDay].self, from: Data(#"["2026-02-30"]"#.utf8))
        }
    }

    // MARK: What the plan says

    @Test("a day's meals come in the order they are eaten")
    func dayOrder() throws {
        let plan = MealPlan.unread
            .adding(try Self.meal("cake", "2026-06-02", .dessert))
            .adding(try Self.meal("rice", "2026-06-02", .dinner, at: 1))
            .adding(try Self.meal("curry", "2026-06-02", .dinner, at: 0))
            .adding(try Self.meal("eggs", "2026-06-02", .breakfast))
            .adding(try Self.meal("soup", "2026-06-03", .lunch))
        #expect(plan.entries(on: try Self.day("2026-06-02")).map(\.id) == ["eggs", "curry", "rice", "cake"])
        #expect(plan.entry(id: "soup")?.mealType == .lunch)
        #expect(plan.entry(id: "missing") == nil)
    }

    @Test("a moved meal goes last on its new day, and one left where it is keeps its place")
    func moving() throws {
        let plan = MealPlan.unread
            .adding(try Self.meal("curry", "2026-06-02", at: 0))
            .adding(try Self.meal("rice", "2026-06-02", at: 1))
            .adding(try Self.meal("soup", "2026-06-03", at: 4))
        let moved = plan.moving(id: "curry", to: try Self.day("2026-06-03"), .dinner)
        #expect(moved.entries(on: try Self.day("2026-06-03")).map(\.id) == ["soup", "curry"])
        #expect(moved.entries(on: try Self.day("2026-06-02")).map(\.id) == ["rice"])
        #expect(plan.moving(id: "curry", to: try Self.day("2026-06-02"), .dinner) == plan)
        #expect(plan.moving(id: "curry", to: try Self.day("2026-06-02"), .lunch).entry(id: "curry")?.mealType == .lunch)
    }

    @Test("shopping midweek is for today and the days left, and a week that is over has none")
    func shoppingDays() throws {
        let week = try Self.day("2026-06-02").week(startingOn: 1)
        #expect(MealPlan.shoppingDays(of: week, today: try Self.day("2026-06-04"))?.from.text == "2026-06-04")
        #expect(MealPlan.shoppingDays(of: week, today: try Self.day("2026-06-04"))?.to == week.to)
        #expect(MealPlan.shoppingDays(of: week, today: try Self.day("2026-05-20")) == week)
        #expect(MealPlan.shoppingDays(of: week, today: week.to)?.count == 1)
        #expect(MealPlan.shoppingDays(of: week, today: try Self.day("2026-06-08")) == nil)
    }

    @Test("only recipes that can still be cooked and aren't on the list yet are there to shop for")
    func entriesToShopFor() throws {
        let gone = MealPlanEntry(
            id: "gone", date: try Self.day("2026-06-02"), mealType: .dinner, position: 1, kind: .recipe,
            recipe: MealPlanRecipe(id: nil, title: "Gone", state: .deleted)
        )
        let note = MealPlanEntry(id: "note", date: try Self.day("2026-06-02"), mealType: .lunch, position: 0, kind: .note, title: "Eating out")
        let plan = MealPlan.unread
            .adding(try Self.meal("curry", "2026-06-02")).adding(gone).adding(note).adding(try Self.meal("later", "2026-06-20"))
        let week = try Self.day("2026-06-02").week(startingOn: 1)
        #expect(plan.entriesToShopFor(in: week).map(\.id) == ["curry"])
        let listed = plan.listing(week)
        #expect(listed.entriesToShopFor(in: week).isEmpty)
        #expect(listed.entries.filter(\.onShoppingList).map(\.id) == ["curry"])
    }

    // MARK: Reading

    @Test("reading more days later keeps the first cursor, so changes in between aren't missed")
    func firstCursorStays() throws {
        let june = MealPlanDays(from: try Self.day("2026-06-01"), to: try Self.day("2026-06-30"))
        let august = MealPlanDays(from: try Self.day("2026-08-01"), to: try Self.day("2026-08-07"))
        let plan = MealPlan.unread
            .reading(june, from: try Self.answer([Self.meal("curry", "2026-06-02")], cursor: "first"))
            .reading(august, from: try Self.answer([Self.meal("soup", "2026-08-02")], cursor: "second"))
        #expect(plan.cursor?.rawValue == "first")
        #expect(plan.isLoaded(june))
        #expect(plan.isLoaded(august))
        #expect(!plan.isLoaded(MealPlanDays(from: june.from, to: august.to)))
        #expect(plan.missingDays(in: MealPlanDays(from: try Self.day("2026-05-30"), to: try Self.day("2026-08-09"))) == [
            MealPlanDays(from: try Self.day("2026-05-30"), to: try Self.day("2026-05-31")),
            MealPlanDays(from: try Self.day("2026-07-01"), to: try Self.day("2026-07-31")),
            MealPlanDays(from: try Self.day("2026-08-08"), to: try Self.day("2026-08-09"))
        ])
        // Days that touch become one stretch.
        let july = MealPlanDays(from: try Self.day("2026-07-01"), to: try Self.day("2026-07-31"))
        #expect(plan.reading(july, from: try Self.answer([], cursor: "third")).loadedDays == [MealPlanDays(from: june.from, to: august.to)])
    }

    @Test("reading days again replaces what was there, and a meal that moved is kept once")
    func rereading() throws {
        let june = MealPlanDays(from: try Self.day("2026-06-01"), to: try Self.day("2026-06-30"))
        let july = MealPlanDays(from: try Self.day("2026-07-01"), to: try Self.day("2026-07-31"))
        let plan = MealPlan.unread
            .reading(june, from: try Self.answer([Self.meal("curry", "2026-06-02"), Self.meal("rice", "2026-06-02")], cursor: "first"))
            .reading(july, from: try Self.answer([Self.meal("curry", "2026-07-02")], cursor: "second"))
        #expect(plan.entries.map(\.id).sorted() == ["curry", "rice"])
        #expect(plan.entry(id: "curry")?.date.text == "2026-07-02")
        #expect(plan.reading(june, from: try Self.answer([], cursor: "third")).entries.map(\.id) == ["curry"])
    }

    @Test("a meal that moved to a day nobody read leaves the copy")
    func applyingChanges() throws {
        let june = MealPlanDays(from: try Self.day("2026-06-01"), to: try Self.day("2026-06-30"))
        let plan = MealPlan.unread.reading(june, from: try Self.answer([
            Self.meal("curry", "2026-06-02"), Self.meal("rice", "2026-06-02"), Self.meal("soup", "2026-06-03")
        ], cursor: "first"))
        let next = plan.applying(MealPlanSyncData(
            changes: [
                .init(id: "curry", entry: try Self.meal("curry", "2026-06-05")),
                .init(id: "rice", entry: nil),
                .init(id: "soup", entry: try Self.meal("soup", "2026-09-01")),
                .init(id: "cake", entry: try Self.meal("cake", "2026-06-06"))
            ],
            nextCursor: try #require(MealPlanCursor(rawValue: "next")),
            hasMore: false
        ))
        #expect(next.entries.map(\.id) == ["curry", "cake"])
        #expect(next.entry(id: "curry")?.date.text == "2026-06-05")
        #expect(next.cursor?.rawValue == "next")
    }

    // MARK: Requests

    /// The example in spoonjoy-v2's docs/api.md, "Meal plan".
    @Test("the documented answer reads, and the requests ask for days and changes")
    func wire() throws {
        let data = Data("""
        {"ok":true,"requestId":"req_1","data":{"plan":{"id":"plan_1","kind":"cook"},"timeZone":"America/Los_Angeles","firstDayOfWeek":1,
        "entries":[
          {"id":"entry_1","version":"9f2c41d07ab35e18","date":"2026-06-02","mealType":"dinner","position":0,"kind":"recipe",
           "recipe":{"id":"recipe_1","title":"Lemon Pasta","coverImageUrl":"https://spoonjoy.app/lemon.jpg","state":"available"},
           "title":"","note":"","scaleFactor":1.5,"onShoppingList":false,"addedBy":{"id":"chef_1","username":"ari"},"updatedAt":"2026-06-01T12:00:00.000Z"},
          {"id":"entry_2","version":"1","date":"2026-06-03","mealType":"lunch","position":0,"kind":"note","recipe":null,
           "title":"Eating out","note":"Table at 1","scaleFactor":1,"onShoppingList":false,"addedBy":{"id":"chef_1","username":"ari"},"updatedAt":"2026-06-01T12:00:00.000Z"}
        ],"syncCursor":"v1.abc"}}
        """.utf8)
        let read = try APIEnvelope<MealPlanReadData>.decode(data).data
        #expect(read.syncCursor.rawValue == "v1.abc")
        #expect(read.entries.map(\.id) == ["entry_1", "entry_2"])
        #expect(read.entries[0].recipe?.coverImageURL?.lastPathComponent == "lemon.jpg")
        #expect(read.entries[0].scaleFactor == 1.5)
        #expect(read.entries[1].title == "Eating out")
        #expect(MealPlanCursor(rawValue: " ") == nil)

        let configuration = APIClientConfiguration(baseURL: URL(string: "https://spoonjoy.app")!, bearerToken: "sj_token")
        let days = MealPlanDays(from: try Self.day("2026-06-01"), to: try Self.day("2026-06-28"))
        let request = try MealPlanRequests.read(days).urlRequest(configuration: configuration)
        #expect(request.url.path == "/api/v1/plan")
        #expect(request.url.queryItems.map(\.description) == ["from=2026-06-01", "to=2026-06-28"])
        #expect(request.headers["Authorization"] == "Bearer sj_token")
        let sync = try MealPlanRequests.sync(since: read.syncCursor).urlRequest(configuration: configuration)
        #expect(sync.url.path == "/api/v1/plan/sync")
        #expect(sync.url.queryItems.map(\.description) == ["limit=50", "cursor=v1.abc"])
    }
}
