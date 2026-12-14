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
        #expect(contract.scenarios.count >= 6)
        for scenario in contract.scenarios {
            let play = try await Self.play(scenario, recipe: recipe, pauseMs: contract.pauseMs)
            #expect(play.failures.isEmpty, "\(scenario.name): \(play.failures.joined(separator: "; "))")
        }
    }

    /// Plays one scenario on a clock of its own. Restored progress is set directly, as a saved or synced snapshot is, so
    /// only the scenario's own checks go through the cook's check.
    static func play(_ scenario: Contract.Scenario, recipe: Recipe, pauseMs: Int) async throws -> Play {
        let play = Play()
        let registry = CookStepTimerRegistry()
        var progress = CookModeProgress.starting(recipe: recipe, startedAt: stamp)
        for id in scenario.checked {
            progress = try progress.togglingIngredient(id: id, checked: true, updatedAt: stamp)
        }
        var pending: [(due: Int, timers: [CookModeSystemTimerViewModel])] = []
        var now = 0

        func start(_ stepID: String) async throws -> CookStepTimerStartOutcome {
            let at = now
            return try await registry.start(step: CookStepTimerRegistry.stepKey(recipeID: recipe.id, stepID: stepID)) {
                play.startedAt[stepID] = at
                return UUID()
            }
        }

        for event in scenario.events {
            while let first = pending.first, first.due <= event.at {
                pending.removeFirst()
                now = first.due
                await CookStepTimers.autoStart(
                    first.timers,
                    steps: recipe.steps,
                    stillChecked: Set(progress.checkedIngredientIDs),
                    start: { timer in try await start(timer.stepID) },
                    failed: { stepID, message in play.failures.append("\(stepID) did not start: \(message)") }
                )
            }
            now = event.at
            if let id = event.check ?? event.uncheck {
                let next = try SpoonjoyShell.checkIngredient(
                    CookModeViewModel(recipe: recipe, progress: progress), id: id, checked: event.check != nil, updatedAt: stamp
                )
                let timers = SpoonjoyShell.timersToAutoStart(
                    recipe: recipe, from: progress, to: next, runningStepIDs: registry.runningStepIDs(forRecipe: recipe.id)
                )
                progress = next
                if !timers.isEmpty {
                    pending.append((due: now + pauseMs, timers: timers))
                }
            } else if let stepID = event.start {
                _ = try await start(stepID)
            } else if let expected = event.expect?.running {
                let runningIDs = registry.runningStepIDs(forRecipe: recipe.id)
                let running = play.startedAt.filter { runningIDs.contains($0.key) }
                if running != expected {
                    play.failures.append("at \(event.at) ms the running timers started at \(running), expected \(expected)")
                }
            }
        }
        return play
    }
}
