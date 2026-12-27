import Foundation
import OuroReins
import SpoonjoyReins
import Testing

/// The session the `spoonjoy-reins` tool serves (#727): its clock moves on with each action, so of two recipes cooking
/// the main card shows the one touched last, and the same actions print the same thing every time.
@MainActor
@Suite("spoonjoy-reins clock", .serialized)
struct CommandLineClockTests {
    static let toast = "recipe_tomato_toast"
    static let pasta = "recipe_lemon_pantry_pasta"

    /// Every reply the tool prints for `lines`, as `ReinsCommandLine` serves them.
    private func run(_ lines: [String]) async throws -> [String] {
        let session = try await SpoonjoyReinsLaunch.commandLineSession()
        var replies: [String] = []
        for line in lines {
            let reply = await ReinsWire.handle(line, session: session)
            replies.append(try #require(reply))
        }
        return replies
    }

    private func kitchen(_ reply: String?) throws -> ReinsValue {
        let json = try #require(reply)
        let screen = try #require(try ReinsValue(json: json)["screen"])
        #expect(screen["focus"] == "kitchen")
        return try #require(screen["state"])
    }

    @Test("the cook touched last is on the main card, whichever recipe that is")
    func theCookTouchedLastLeads() async throws {
        try await headless {
            let toastThenPasta = [
                #"do startCooking {"id":"recipe_tomato_toast"}"#,
                #"do checkIngredient {"id":"ingredient_tomato_toast_tomato","checked":true}"#,
                "do goBack",
                #"do startCooking {"id":"recipe_lemon_pantry_pasta"}"#,
                "do nextStep",
                "do goBack",
            ]
            let last = try kitchen(try await run(toastThenPasta).last)
            #expect(last["hero"]?["id"] == .string(Self.pasta), "the main card shows a cook touched earlier")
            #expect(last["alsoOnTheStove"]?.arrayValue?.map { $0["recipeID"] } == [.string(Self.toast)])

            // Touching the toast again brings it back to the main card.
            let back = try kitchen(try await run(toastThenPasta + [
                #"do startCooking {"id":"recipe_tomato_toast"}"#,
                #"do checkIngredient {"id":"ingredient_tomato_toast_tomato","checked":false}"#,
                #"do checkIngredient {"id":"ingredient_tomato_toast_tomato","checked":true}"#,
                "do goBack",
            ]).last)
            #expect(back["hero"]?["id"] == .string(Self.toast))
        }
    }

    @Test("the same actions print the same replies, however long they take")
    func repeatedRunsMatch() async throws {
        try await headless {
            let lines = [#"do startCooking {"id":"recipe_lemon_pantry_pasta"}"#, "do nextStep", "do startTimer", "ls", "do goBack"]
            let first = try await run(lines)
            let second = try await run(lines)
            #expect(first.contains { $0.contains(#""running":true"#) }, "no timer ran, so nothing here reads the clock")
            #expect(second == first)
        }
    }
}
