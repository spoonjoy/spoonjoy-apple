import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Cook mode over a recipe another device has changed: the server's copy has a step this device has not loaded yet
/// (rinse, added before zest), so the same step has a different index on each side. The server keeps the step by its id
/// and works out its index in its own copy (spoonjoy-v2 `workers/cook-session-api.ts`, `fitChangesToRecipe`), so cook
/// mode resumes on, and sends, the step by its id.
@MainActor
@Suite("CookStepByIDJourney", .serialized)
struct CookStepByIDJourneyTests {
    static let recipe = "recipe_cook_step_id"
    static let rinse = "step_rinse"
    static let zest = "step_zest"
    static let season = "step_season"
    static let lemon = "ing_lemon"
    static let salt = "ing_salt"

    /// The recipe as this device loaded it: zest, then season.
    static let kitchen = SpoonjoyJourneyKitchen(recipes: [
        .init(recipe, "Journey Cook Step Id", steps: [
            .init(zest, title: "Zest the lemon", "Zest the lemon into a bowl.", ingredients: [.init(lemon, "lemon", 1, "whole")]),
            .init(season, title: "Season", "Salt the zest.", ingredients: [.init(salt, "salt", 1, "tsp")]),
        ]),
    ])

    private func checked(_ screen: ReinsScreen, _ id: String) -> Bool {
        screen.state["ingredients"]?.arrayValue?.first { $0["id"] == .string(id) }?["checked"] == true
    }

    @Test func testCookModeKeepsTheStepByIDWhenTheRecipeChangedElsewhereJourney() async throws {
        try await headless {
            // The server's copy is rinse, zest, season, and the cook is on zest there: index 1, which is season's index here.
            let server = FittingCookServer(stepIDs: [Self.rinse, Self.zest, Self.season], step: Self.zest, scaleFactor: 2, checked: [Self.lemon])
            let api = SpoonjoyFakeAPI(recipes: try Self.kitchen.recipeValues())
            var fixtures = SpoonjoyReinsFixtures.online(api)
            fixtures.cookSessionClient = { _ in FittingCookClient(server: server) }
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: fixtures)
            try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })

            // Cook mode reads the session (its scale shows it arrived) and resumes on zest, the step the server names,
            // with zest's check, and sends nothing back.
            let resumed = try await app.journey.do("startCooking", until: { $0.focus == "cook" && $0.state["scale"] == .number(2) })
            #expect(resumed.state["step"] == "Step 1 of 2", "cook mode resumed on the step at the server's index")
            #expect(resumed.state["stepTitle"] == "Zest the lemon")
            #expect(checked(resumed, Self.lemon))
            #expect(await server.patchedSteps.isEmpty, "resuming sent the session back")

            // The cook turns to season, which has zest's server index here, while another device checks season's salt.
            try await app.journey.do("nextStep", until: { $0.state["step"] == "Step 2 of 2" })
            await server.check(Self.salt)

            // Reopening cook mode reads the session again: the server holds season, with both devices' checks.
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            let reopened = try await app.journey.do("startCooking", until: { $0.focus == "cook" && checked($0, Self.salt) })
            #expect(reopened.state["step"] == "Step 2 of 2")
            #expect(checked(reopened, Self.salt))
            #expect(await server.stepID == Self.season, "the server kept zest after the cook turned to season")
            #expect(await server.patchedSteps.last == Self.season)
        }
    }
}

/// The cook session for one recipe, with the server's own copy of the recipe's steps. It fits each change to that copy
/// as spoonjoy-v2's Worker does: a step named by id goes to that step wherever it is now, and a step named only by index
/// becomes whichever step is at that index in the copy. It reads a change in the wire form the app sends and answers in
/// the wire form, so the app decodes what it would from the real server.
actor FittingCookServer {
    private let stepIDs: [String]
    private(set) var stepID: String
    private(set) var revision = 3
    private var scaleFactor: Double
    private var checked: [String]
    /// The step each change the server took left the session on.
    private(set) var patchedSteps: [String] = []

    init(stepIDs: [String], step: String, scaleFactor: Double, checked: [String]) {
        self.stepIDs = stepIDs
        stepID = step
        self.scaleFactor = scaleFactor
        self.checked = checked
    }

    /// Another device checks an ingredient, which moves the session on a revision.
    func check(_ ingredientID: String) {
        checked.append(ingredientID)
        revision += 1
    }

    /// Another device turns to a step, which moves the session on a revision.
    func turn(to stepID: String) {
        self.stepID = stepID
        revision += 1
    }

    func snapshot() -> CookServerSnapshot? {
        let progress: [String: Any] = [
            "activeStepIndex": stepIDs.firstIndex(of: stepID) ?? 0,
            "activeStepId": stepID,
            "scaleFactor": scaleFactor,
            "checkedIngredientIds": checked,
            "checkedStepOutputIds": [String](),
        ]
        let state: [String: Any] = ["attemptId": "attempt_other_device", "revision": revision, "progress": progress]
        guard let data = try? JSONSerialization.data(withJSONObject: state) else {
            return nil
        }
        return try? JSONDecoder().decode(CookServerSnapshot.self, from: data)
    }

    func patch(server: CookServerSnapshot, changes: CookSyncChanges) -> CookSyncResult {
        guard server.revision == revision else {
            return snapshot().map { CookSyncResult.conflict($0) } ?? .rejected
        }
        let wire = changes.jsonObject
        if let id = wire["activeStepId"] as? String {
            guard stepIDs.contains(id) else {
                return .rejected
            }
            stepID = id
        } else if let index = wire["activeStepIndex"] as? Int {
            guard stepIDs.indices.contains(index) else {
                return .rejected
            }
            stepID = stepIDs[index]
        }
        if let scale = wire["scaleFactor"] as? Double {
            scaleFactor = scale
        }
        if let ids = wire["checkedIngredientIds"] as? [String] {
            checked = ids
        }
        revision += 1
        patchedSteps.append(stepID)
        return .state(snapshot())
    }
}

/// The app's cook-session client, answered by a `FittingCookServer`.
struct FittingCookClient: CookSessionClient {
    let server: FittingCookServer

    func read(recipeID _: String) async -> CookSyncResult {
        .state(await server.snapshot())
    }

    func start(recipeID _: String) async -> CookSyncResult {
        .state(await server.snapshot())
    }

    func patch(recipeID _: String, server snapshot: CookServerSnapshot, changes: CookSyncChanges, mutationID _: String) async -> CookSyncResult {
        await server.patch(server: snapshot, changes: changes)
    }
}
