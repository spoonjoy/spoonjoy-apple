import Foundation
import Testing
@testable import SpoonjoyCore

/// spoonjoy-v2's cook auto-timer contract, played through this app's own cook code: the check a cook makes
/// (`SpoonjoyShell.checkIngredient`), the timers that check starts (`SpoonjoyShell.timersToAutoStart`), the pause
/// (`CookStepTimers.autoStartDelay`), and the start after it (`CookStepTimers.autoStart`) through a real
/// `CookStepTimerRegistry`, as the ring's Start is. The web plays the same file through its cook controllers, so the same
/// checks give a cook the same timers on both. The copy in `docs/source/spoonjoy-v2-cook-auto-timer.json` comes from
/// spoonjoy-v2's `test/fixtures/native-contracts/cook-auto-timer.json`.
@Suite("spoonjoy-v2 cook auto-timer contract")
@MainActor
struct CookAutoTimerContractTests {
    struct Contract: Decodable {
        struct Ingredient: Decodable {
            let id: String
            let name: String
            let quantity: Double
            let unit: String?
        }

        struct Step: Decodable {
            let id: String
            let stepNum: Int
            let stepTitle: String?
            let description: String
            let duration: Int?
            let ingredients: [Ingredient]
        }

        struct RecipeShape: Decodable {
            let id: String
            let title: String
            let steps: [Step]
        }

        struct Expectation: Decodable {
            let running: [String: Int]
        }

        struct Event: Decodable {
            let at: Int
            let check: String?
            let uncheck: String?
            let start: String?
            let cancel: String?
            let dismiss: String?
            let clearProgress: Bool?
            let reopen: Bool?
            let expect: Expectation?
        }

        struct Scenario: Decodable {
            let name: String
            let checked: [String]
            let events: [Event]
        }

        let pauseMs: Int
        let recipe: RecipeShape
        let scenarios: [Scenario]
    }

    /// What one scenario leaves behind: the time each step's timer started, and anything that went wrong.
    final class Play {
        var startedAt: [String: Int] = [:]
        var failures: [String] = []
    }

    static let stamp = "2026-01-01T00:00:00.000Z"

    /// The clock `ms` into a scenario, for a cook that starts then.
    static func clock(at ms: Int) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date(timeIntervalSince1970: 1_767_225_600 + Double(ms) / 1000))
    }

    static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("docs/source/spoonjoy-v2-cook-auto-timer.json")

    static func contract() throws -> Contract {
        try JSONDecoder().decode(Contract.self, from: Data(contentsOf: file))
    }

    static func recipe(_ shape: Contract.RecipeShape) -> Recipe {
        let url = URL(string: "https://spoonjoy.app/recipes/\(shape.id)")!
        return Recipe(
            id: shape.id, title: shape.title, description: nil, servings: nil,
            chef: ChefSummary(id: "contract-chef", username: "contract_chef"),
            coverImageURL: nil, coverProvenanceLabel: nil, coverSourceType: nil, coverVariant: nil,
            href: "/recipes/\(shape.id)", canonicalURL: url,
            attribution: RecipeAttribution(creditText: shape.title, canonicalURL: url, sourceURLRaw: nil, sourceHost: nil, sourceRecipe: nil),
            createdAt: stamp, updatedAt: stamp,
            steps: shape.steps.map { step in
                RecipeStep(
                    id: step.id, stepNum: step.stepNum, stepTitle: step.stepTitle, description: step.description, duration: step.duration,
                    ingredients: step.ingredients.map { RecipeIngredient(id: $0.id, name: $0.name, quantity: $0.quantity, unit: $0.unit) }
                )
            },
            cookbooks: []
        )
    }

    @Test("the pause before an automatic start is the contract's")
    func pause() throws {
        #expect(CookStepTimers.autoStartDelay == .milliseconds(try Self.contract().pauseMs))
    }

    @Test("each scenario leaves the contract's timers running")
    func scenarios() async throws {
        let contract = try Self.contract()
        let recipe = Self.recipe(contract.recipe)
        #expect(contract.scenarios.count >= 14)
        for scenario in contract.scenarios {
            let play = try await Self.play(scenario, recipe: recipe, pauseMs: contract.pauseMs)
            #expect(play.failures.isEmpty, "\(scenario.name): \(play.failures.joined(separator: "; "))")
        }
    }

    /// Plays one scenario on a clock of its own. Restored progress is set directly, as a saved or synced snapshot is, so
    /// only the scenario's own checks go through the cook's check. A timer ends as the Mac's does
    /// (`CookModeSessionCenter.finish`): its step is free the moment it ends. `cancel` is the ring's Cancel, `dismiss`
    /// stops an alarm still sounding, `clearProgress` is a new cook (`SpoonjoyShell.cookProgress` with nothing saved), and
    /// `reopen` is a relaunch: progress from its snapshot, timers from what the registry saved, and nothing still waiting.
    static func play(_ scenario: Contract.Scenario, recipe: Recipe, pauseMs: Int) async throws -> Play {
        let play = Play()
        var savedAlarms: [String: String] = [:]
        var registry = CookStepTimerRegistry(persist: { savedAlarms = $0 })
        var progress = CookModeProgress.starting(recipe: recipe, startedAt: stamp)
        for id in scenario.checked {
            progress = try progress.togglingIngredient(id: id, checked: true, updatedAt: stamp)
        }
        var pending: [(due: Int, cook: String, timers: [CookModeSystemTimerViewModel])] = []
        var alarms: [String: (id: UUID, endsAt: Int)] = [:]
        var now = 0
        // One signed-in chef plays the whole scenario.
        let chef = "contract-chef"

        func key(_ stepID: String) -> String {
            CookStepTimerRegistry.stepKey(owner: chef, recipeID: recipe.id, stepID: stepID)
        }

        func start(_ stepID: String) async throws -> CookStepTimerStartOutcome {
            let at = now
            let minutes = recipe.steps.first { $0.id == stepID }?.duration ?? 0
            return try await registry.start(step: key(stepID)) {
                let id = UUID()
                play.startedAt[stepID] = at
                alarms[stepID] = (id, at + minutes * 60_000)
                return id
            }
        }

        /// Runs the clock to `time`: each timer that ends, and each pause that is over, in turn.
        func advance(to time: Int) async {
            while true {
                let end = alarms.values.map { $0.endsAt }.min()
                let due = pending.first?.due
                guard let next = [end, due].compactMap({ $0 }).min(), next <= time else {
                    return
                }
                now = next
                if next == end {
                    for (stepID, alarm) in alarms where alarm.endsAt == next {
                        registry.forget(alarmID: alarm.id)
                        alarms[stepID] = nil
                    }
                    continue
                }
                let waiting = pending.removeFirst()
                let reached = await CookStepTimers.autoStart(
                    waiting.timers,
                    chosenIn: waiting.cook,
                    by: chef,
                    ownerNow: { chef },
                    steps: recipe.steps,
                    progress: progress,
                    runningStepIDs: registry.runningStepIDs(forRecipe: recipe.id, owner: chef),
                    start: { timer in try await start(timer.stepID) },
                    failed: { stepID, message in play.failures.append("\(stepID) did not start: \(message)") }
                )
                if !reached.isEmpty, progress.startedAt == waiting.cook {
                    progress = progress.rememberingAutoStarted(reached)
                }
            }
        }

        for event in scenario.events {
            await advance(to: event.at)
            now = event.at
            if let id = event.check ?? event.uncheck {
                let next = try SpoonjoyShell.checkIngredient(
                    CookModeViewModel(recipe: recipe, progress: progress), id: id, checked: event.check != nil, updatedAt: stamp
                )
                let timers = SpoonjoyShell.timersToAutoStart(recipe: recipe, from: progress, to: next)
                progress = next
                if !timers.isEmpty {
                    pending.append((due: now + pauseMs, cook: next.startedAt, timers: timers))
                }
            } else if let stepID = event.start {
                _ = try await start(stepID)
            } else if let stepID = event.cancel {
                _ = try registry.cancel(step: key(stepID)) { _ in }
                alarms[stepID] = nil
            } else if let stepID = event.dismiss {
                if let alarm = alarms.removeValue(forKey: stepID) {
                    registry.forget(alarmID: alarm.id)
                }
            } else if event.clearProgress == true {
                progress = SpoonjoyShell.cookProgress(for: recipe, saved: nil, startedAt: Self.clock(at: now))
            } else if event.reopen == true {
                progress = try CookModeProgress.restore(from: progress.snapshot(), recipe: recipe)
                registry = CookStepTimerRegistry(persisted: savedAlarms, persist: { savedAlarms = $0 })
                pending.removeAll()
            } else if let expected = event.expect?.running {
                let runningIDs = registry.runningStepIDs(forRecipe: recipe.id, owner: chef)
                let running = play.startedAt.filter { runningIDs.contains($0.key) }
                if running != expected {
                    play.failures.append("at \(event.at) ms the running timers started at \(running), expected \(expected)")
                }
            } else {
                play.failures.append("at \(event.at) ms an event this runner doesn't know")
            }
        }
        return play
    }
}
