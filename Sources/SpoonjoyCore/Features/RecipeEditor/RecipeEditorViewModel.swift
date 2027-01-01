import Foundation

public enum RecipeEditorConnectivity: Equatable, Sendable {
    case online
    case offline
}

public enum RecipeEditorMode: Equatable, Sendable {
    case create(currentChefID: String, draft: RecipeEditorDraft)
    case edit(recipe: Recipe, currentChefID: String)
}

public enum RecipeEditorConfirmation: Equatable, Sendable {
    case confirmed
    case notConfirmed
}

public enum RecipeEditorAction: Equatable, Sendable {
    case save(clientMutationID: String)
    case createStep(clientMutationID: String, step: RecipeEditorStepDraft)
    case updateStep(stepID: String, clientMutationID: String, title: String?, description: String, duration: Int?, outputStepNums: [Int])
    case deleteStep(stepID: String, clientMutationID: String, confirmation: RecipeEditorConfirmation)
    case reorderStep(stepID: String, toStepNum: Int, clientMutationID: String)
    case addIngredient(stepID: String, clientMutationID: String, ingredient: RecipeEditorIngredientDraft)
    case deleteIngredient(stepID: String, ingredientID: String, clientMutationID: String, confirmation: RecipeEditorConfirmation)
    case replaceOutputUses(inputStepID: String, outputStepNums: [Int], clientMutationID: String)
    case deleteRecipe(clientMutationID: String, confirmation: RecipeEditorConfirmation)

    public var clientMutationID: String {
        switch self {
        case .save(clientMutationID: let clientMutationID),
             .createStep(clientMutationID: let clientMutationID, step: _),
             .updateStep(stepID: _, clientMutationID: let clientMutationID, title: _, description: _, duration: _, outputStepNums: _),
             .deleteStep(stepID: _, clientMutationID: let clientMutationID, confirmation: _),
             .reorderStep(stepID: _, toStepNum: _, clientMutationID: let clientMutationID),
             .addIngredient(stepID: _, clientMutationID: let clientMutationID, ingredient: _),
             .deleteIngredient(stepID: _, ingredientID: _, clientMutationID: let clientMutationID, confirmation: _),
             .replaceOutputUses(inputStepID: _, outputStepNums: _, clientMutationID: let clientMutationID),
             .deleteRecipe(clientMutationID: let clientMutationID, confirmation: _):
            clientMutationID
        }
    }
}

public struct RecipeEditorTool: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
}

public enum RecipeEditorConflictAction: Equatable, Sendable {
    case reviewServerVersion
    case discardLocalChange
}

public struct RecipeEditorConflict: Equatable, Sendable {
    public let resourceID: String
    public let serverRevision: NativeServerRevision?
    public let localClientMutationID: String
    public let message: String
    /// Both versions of each field, when the recipe was changed elsewhere in a field this edit changes too.
    public let recipeEdit: NativeRecipeEditConflict?

    public init(
        resourceID: String,
        serverRevision: NativeServerRevision?,
        localClientMutationID: String,
        message: String,
        recipeEdit: NativeRecipeEditConflict? = nil
    ) {
        self.resourceID = resourceID
        self.serverRevision = serverRevision
        self.localClientMutationID = localClientMutationID
        self.message = message
        self.recipeEdit = recipeEdit
    }

    /// The held change for a sync conflict on a recipe.
    public init(resourceID: String, syncConflict: NativeSyncConflict) {
        let recipeEdit: NativeRecipeEditConflict?
        if case .recipeEdit(let conflict) = syncConflict.kind {
            recipeEdit = conflict
        } else {
            recipeEdit = nil
        }
        self.init(
            resourceID: resourceID,
            serverRevision: syncConflict.serverRevision,
            localClientMutationID: syncConflict.clientMutationID,
            message: syncConflict.message,
            recipeEdit: recipeEdit
        )
    }
}

public struct RecipeEditorConflictBanner: Equatable, Sendable {
    public let title: String
    public let message: String
    public let primaryAction: RecipeEditorConflictAction
    public let secondaryAction: RecipeEditorConflictAction
    public let discardActionTitle: String
}

public struct RecipeEditorMutationPlan: Equatable {
    public let remoteRequestBuilder: APIRequestBuilder?
    public let queuedMutation: NativeQueuedMutation?
    public let offlineFallbackMutation: NativeQueuedMutation?
    public let successRoute: AppRoute?
    public let blockedReason: String?

    public init(
        remoteRequestBuilder: APIRequestBuilder? = nil,
        queuedMutation: NativeQueuedMutation? = nil,
        offlineFallbackMutation: NativeQueuedMutation? = nil,
        successRoute: AppRoute? = nil,
        blockedReason: String? = nil
    ) {
        self.remoteRequestBuilder = remoteRequestBuilder
        self.queuedMutation = queuedMutation
        self.offlineFallbackMutation = offlineFallbackMutation
        self.successRoute = successRoute
        self.blockedReason = blockedReason
    }

    /// False for a plan with nothing to send, such as a save that changed nothing on the recipe itself.
    public var sendsChange: Bool {
        remoteRequestBuilder != nil || queuedMutation != nil || offlineFallbackMutation != nil
    }
}

/// The editor's read of who can see a saved recipe, while this device doesn't know.
public enum RecipeVisibilityCheck: Equatable, Sendable {
    case checking
    case failed

    /// Reads until a read succeeds or the task is cancelled, waiting longer after each failure. `read` returns once the
    /// level is kept, and throws otherwise. A failure stays reported while it tries again by itself.
    @MainActor
    public static func run(
        read: @MainActor () async throws -> Void,
        report: @MainActor (RecipeVisibilityCheck) -> Void,
        pause: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async {
        report(.checking)
        var waits: [Duration] = [.seconds(2), .seconds(5), .seconds(15), .seconds(30)]
        while !Task.isCancelled {
            do {
                try await read()
                return
            } catch {
                guard !Task.isCancelled else {
                    return
                }
                report(.failed)
            }
            do {
                try await pause(waits.isEmpty ? .seconds(60) : waits.removeFirst())
            } catch {
                return
            }
        }
    }
}

/// The recipe came back without saying who can see it.
struct RecipeVisibilityUnreadable: Error {}

public struct RecipeEditorViewModel {
    public private(set) var draft: RecipeEditorDraft
    public let mode: RecipeEditorMode
    public let connectivity: RecipeEditorConnectivity
    public private(set) var conflict: RecipeEditorConflict?
    public let queuedRecipeMutations: [NativeQueuedMutation]
    /// The saved recipe's level, or for a new recipe the cook's setting as this device last read it, which can have
    /// changed since. `nil` when it isn't known.
    public let currentVisibility: RecipeVisibility?
    /// False on a server that has no levels, where a choice couldn't be saved.
    public let offersVisibility: Bool
    private let now: () -> String
    private let ownerChefID: String?
    private let ownerUsername: String?

    public init(
        mode: RecipeEditorMode,
        connectivity: RecipeEditorConnectivity,
        conflict: RecipeEditorConflict? = nil,
        queuedRecipeMutations: [NativeQueuedMutation] = [],
        currentVisibility: RecipeVisibility? = nil,
        offersVisibility: Bool = true,
        now: @escaping () -> String
    ) {
        self.mode = mode
        self.connectivity = connectivity
        self.conflict = conflict
        self.queuedRecipeMutations = queuedRecipeMutations
        self.currentVisibility = currentVisibility
        self.offersVisibility = offersVisibility
        self.now = now

        switch mode {
        case .create(let currentChefID, let draft):
            self.draft = draft
            ownerChefID = currentChefID
            ownerUsername = nil
        case .edit(let recipe, let currentChefID):
            self.draft = RecipeEditorDraft(recipe: recipe, currentChefID: currentChefID)
            ownerChefID = recipe.chef.id
            ownerUsername = recipe.chef.username
        }
    }

    public var route: AppRoute {
        .recipeEditor(id: draft.recipeID)
    }

    /// The level to select for `draft`: the one a save leaves the recipe at. `nil` when it isn't known, and on a new
    /// recipe until the cook picks, because the server applies their setting as it is then.
    public func shownVisibility(of draft: RecipeEditorDraft) -> RecipeVisibility? {
        draft.visibility ?? recipeVisibility
    }

    /// `draft` after the cook picks `level` in this editor.
    public func choosing(_ level: RecipeVisibility, in draft: RecipeEditorDraft) -> RecipeEditorDraft {
        var chosen = draft
        chosen.choose(level, seeing: recipeVisibility)
        return chosen
    }

    /// True for a saved recipe whose level this device never read, such as one saved by an earlier version of the app.
    public var needsVisibility: Bool {
        draft.recipeID != nil && !isOnlyOnThisDevice && offersVisibility && connectivity == .online && recipeVisibility == nil
    }

    /// What to say while no level is selected, and nil once one is.
    public func visibilityNote(of draft: RecipeEditorDraft, check: RecipeVisibilityCheck) -> String? {
        guard shownVisibility(of: draft) == nil else {
            return nil
        }
        if draft.recipeID == nil, let currentVisibility {
            return "Follows your setting for new recipes: \(currentVisibility.label) when this device last checked. Choose a level to set it for this recipe."
        }
        if draft.recipeID == nil || isOnlyOnThisDevice {
            return "Follows your setting for new recipes. Choose a level to set it for this recipe."
        }
        if connectivity == .offline {
            return "You're offline, so we can't check who can see this recipe. It stays as it is unless you choose."
        }
        switch check {
        case .checking:
            return "Checking who can see this recipe…"
        case .failed:
            return "We couldn't check who can see this recipe. It stays as it is unless you choose."
        }
    }

    private var recipeVisibility: RecipeVisibility? {
        draft.recipeID == nil ? nil : currentVisibility
    }

    /// A recipe made offline that hasn't been sent yet, so the server can't say who sees it.
    private var isOnlyOnThisDevice: Bool {
        draft.recipeID?.hasPrefix("recipe_local_") == true
    }

    public var isOwner: Bool {
        ownerChefID == draft.currentChefID
    }

    public var canSubmit: Bool {
        isOwner && conflict == nil && RecipeEditorValidator.validate(draft).isEmpty
    }

    public var ownerTools: [RecipeEditorTool] {
        guard isOwner else {
            return []
        }

        switch draft.recipeID {
        case nil:
            return [RecipeEditorTool(id: "save", title: "Save")]
        case .some:
            return [
                RecipeEditorTool(id: "save", title: "Save"),
                RecipeEditorTool(id: "delete", title: "Delete")
            ]
        }
    }

    public var deleteConfirmationTitle: String {
        "Delete \(draft.titleForRequest)?"
    }

    public var blockingMessage: String? {
        guard !isOwner else {
            return nil
        }

        return "Only \(ownerUsername ?? "the recipe owner") can edit this recipe."
    }

    public var conflictBanner: RecipeEditorConflictBanner? {
        guard let conflict else {
            return nil
        }

        let discardCount = discardMutationCount(for: conflict)
        let discardNote = discardCount > 1
            ? " Discarding will remove \(discardCount) queued edits for this recipe."
            : ""
        return RecipeEditorConflictBanner(
            title: conflict.recipeEdit?.isOnlyVisibility == true
                ? NativeRecipeEditConflict.heldChangeTitle(conflict.recipeEdit)
                : "Recipe changed elsewhere",
            message: "\(conflict.message)\(discardNote)",
            primaryAction: .reviewServerVersion,
            secondaryAction: .discardLocalChange,
            discardActionTitle: discardCount > 1 ? "Discard \(discardCount) Queued Edits" : "Discard Local Edit"
        )
    }

    public var offlineIndicator: OfflineIndicatorState {
        let queued = queuedRecipeMutations.filter { mutation in
            switch mutation.queueableKind {
            case .recipeCreate, .recipeUpdate, .recipeDelete, .recipeStepCreate, .recipeStepUpdate, .recipeStepDelete, .recipeStepReorder, .recipeIngredientAdd, .recipeIngredientDelete, .recipeOutputUsesReplace:
                true
            default:
                false
            }
        }

        if !queued.isEmpty {
            return OfflineIndicatorState(
                display: .queuedWork(count: queued.count, oldestClientMutationID: queued.first?.clientMutationID),
                dismissal: nil
            )
        }

        return OfflineIndicatorState(display: .synced, dismissal: nil)
    }

    public func updatingDraft(_ draft: RecipeEditorDraft) -> RecipeEditorViewModel {
        var copy = self
        copy.draft = draft
        return copy
    }

    /// This editor's current connectivity, conflict and queue, with the recipe as `opened` read it when the
    /// editor opened. The shell rebuilds the view model whenever its content refreshes, which can bring in a
    /// version of the recipe saved elsewhere while the cook edits; the edit must still be compared with, and
    /// based on, the version the cook started from, or the save would overwrite that version unseen.
    public func keepingRecipe(of opened: RecipeEditorViewModel) -> RecipeEditorViewModel {
        RecipeEditorViewModel(
            mode: opened.mode,
            connectivity: connectivity,
            conflict: conflict,
            queuedRecipeMutations: queuedRecipeMutations,
            currentVisibility: currentVisibility,
            offersVisibility: offersVisibility,
            now: now
        )
    }

    public func replacingConflict(_ conflict: RecipeEditorConflict?) -> RecipeEditorViewModel {
        var copy = self
        copy.conflict = conflict
        return copy
    }

    private func discardMutationCount(for conflict: RecipeEditorConflict) -> Int {
        guard let discarded = queuedRecipeMutations.first(where: { $0.clientMutationID == conflict.localClientMutationID }) else {
            return 1
        }

        let discardedDependencyKey = discarded.dependencyKey
        let discardedLocalRecipeID = discarded.queueableKind == .recipeCreate
            ? discarded.optimisticRecipeID
            : nil
        let mutationIDs = queuedRecipeMutations.compactMap { mutation -> String? in
            if mutation.clientMutationID == discarded.clientMutationID {
                return mutation.clientMutationID
            }
            if mutation.dependencyKey == discardedDependencyKey {
                return mutation.clientMutationID
            }
            if let discardedLocalRecipeID, mutation.recipeID == discardedLocalRecipeID {
                return mutation.clientMutationID
            }
            return nil
        }
        return max(1, Set(mutationIDs).count)
    }

    public func plan(_ action: RecipeEditorAction) throws -> RecipeEditorMutationPlan {
        if let blockingMessage {
            return blocked(blockingMessage)
        }

        if conflict != nil {
            return blocked("Resolve the recipe conflict before saving.")
        }

        switch action {
        case .save(let clientMutationID):
            return try savePlan(clientMutationID: clientMutationID)
        case .createStep(let clientMutationID, let step):
            return try createStepPlan(clientMutationID: clientMutationID, step: step)
        case .updateStep(let stepID, let clientMutationID, let title, let description, let duration, let outputStepNums):
            return try updateStepPlan(stepID: stepID, clientMutationID: clientMutationID, title: title, description: description, duration: duration, outputStepNums: outputStepNums)
        case .deleteStep(let stepID, let clientMutationID, let confirmation):
            guard confirmation == .confirmed else {
                return blocked("Confirm before deleting this step.")
            }
            return try deleteStepPlan(stepID: stepID, clientMutationID: clientMutationID)
        case .reorderStep(let stepID, let toStepNum, let clientMutationID):
            return try reorderStepPlan(stepID: stepID, toStepNum: toStepNum, clientMutationID: clientMutationID)
        case .addIngredient(let stepID, let clientMutationID, let ingredient):
            return try addIngredientPlan(stepID: stepID, clientMutationID: clientMutationID, ingredient: ingredient)
        case .deleteIngredient(let stepID, let ingredientID, let clientMutationID, let confirmation):
            guard confirmation == .confirmed else {
                return blocked("Confirm before deleting this ingredient.")
            }
            return try deleteIngredientPlan(stepID: stepID, ingredientID: ingredientID, clientMutationID: clientMutationID)
        case .replaceOutputUses(let inputStepID, let outputStepNums, let clientMutationID):
            return try replaceOutputUsesPlan(inputStepID: inputStepID, outputStepNums: outputStepNums, clientMutationID: clientMutationID)
        case .deleteRecipe(let clientMutationID, let confirmation):
            guard confirmation == .confirmed else {
                return blocked("Confirm before deleting this recipe.")
            }
            return try deleteRecipePlan(clientMutationID: clientMutationID)
        }
    }

    private func savePlan(clientMutationID: String) throws -> RecipeEditorMutationPlan {
        if let issue = RecipeEditorValidator.validate(draft).first {
            return blocked(issue.message)
        }

        if let recipeID = draft.recipeID {
            let edit = recipeEdit
            guard !edit.isEmpty else {
                // Nothing on the recipe itself changed: there is nothing to send.
                return RecipeEditorMutationPlan(successRoute: recipeRoute(recipeID))
            }
            return plan(
                online: try RecipeWriteRequests.updateRecipe(id: recipeID, clientMutationID: clientMutationID, edit: edit),
                offline: NativeQueuedMutation.recipeUpdate(recipeID: recipeID, clientMutationID: clientMutationID, edit: edit, createdAt: now()),
                successRoute: recipeRoute(recipeID)
            )
        }

        // Only a level the cook picked. Without one the server applies their setting as it is when the recipe arrives,
        // which this device's copy of it may not match.
        let visibility = offersVisibility ? draft.visibility : nil
        return plan(
            online: try RecipeWriteRequests.createRecipe(
                clientMutationID: clientMutationID,
                title: draft.titleForRequest,
                description: draft.descriptionForRequest,
                servings: draft.servingsForRequest,
                visibility: visibility,
                steps: draft.apiStepDrafts
            ),
            offline: try NativeQueuedMutation.recipeCreate(
                clientMutationID: clientMutationID,
                title: draft.titleForRequest,
                description: draft.descriptionForRequest,
                servings: draft.servingsForRequest,
                visibility: visibility,
                steps: draft.apiStepDrafts,
                createdAt: now()
            ),
            successRoute: .recipes
        )
    }

    /// The recipe fields the cook changed, based on the version of the recipe the editor opened. The queued
    /// edit keeps that version, so an edit sent later is still checked against what the cook saw.
    public var recipeEdit: NativeRecipeEdit {
        guard case .edit(let recipe, _) = mode else {
            return NativeRecipeEdit(changes: [], expectedUpdatedAt: nil)
        }
        let words = NativeRecipeEdit(
            from: NativeRecipeFields(title: recipe.title, description: recipe.description, servings: recipe.servings),
            to: NativeRecipeFields(title: draft.title, description: draft.description, servings: draft.servings),
            expectedUpdatedAt: recipe.updatedAt
        )
        guard offersVisibility, let level = draft.visibility, level != currentVisibility else {
            return words
        }
        // Compared with the level the cook saw when they picked, not one read since.
        let choice = NativeRecipeFieldChange(
            field: .visibility,
            value: level.rawValue,
            base: draft.visibilitySeen.map { NativeRecipeFieldBase($0.rawValue) }
        )
        return NativeRecipeEdit(changes: words.changes + [choice], expectedUpdatedAt: recipe.updatedAt)
    }

    private func deleteRecipePlan(clientMutationID: String) throws -> RecipeEditorMutationPlan {
        let recipeID = try existingRecipeID()
        return plan(
            online: try RecipeWriteRequests.deleteRecipe(id: recipeID, clientMutationID: clientMutationID, idempotency: .query),
            offline: NativeQueuedMutation.recipeDelete(recipeID: recipeID, clientMutationID: clientMutationID, createdAt: now()),
            successRoute: .recipes
        )
    }

    private func createStepPlan(clientMutationID: String, step: RecipeEditorStepDraft) throws -> RecipeEditorMutationPlan {
        let recipeID = try existingRecipeID()
        return plan(
            online: try RecipeStepRequests.createStep(
                recipeID: recipeID,
                clientMutationID: clientMutationID,
                stepNum: step.stepNum,
                stepTitle: trimmedOptional(step.title),
                description: step.description.trimmingCharacters(in: .whitespacesAndNewlines),
                duration: step.duration,
                ingredients: step.ingredients.map(\.apiDraft),
                outputStepNums: step.outputStepNums
            ),
            offline: try NativeQueuedMutation.recipeStepCreate(
                recipeID: recipeID,
                clientMutationID: clientMutationID,
                stepNum: step.stepNum,
                stepTitle: trimmedOptional(step.title),
                description: step.description.trimmingCharacters(in: .whitespacesAndNewlines),
                duration: step.duration,
                ingredients: step.ingredients.map(\.apiDraft),
                outputStepNums: step.outputStepNums,
                createdAt: now()
            ),
            successRoute: recipeRoute(recipeID)
        )
    }

    private func updateStepPlan(stepID: String, clientMutationID: String, title: String?, description: String, duration: Int?, outputStepNums: [Int]) throws -> RecipeEditorMutationPlan {
        let recipeID = try existingRecipeID()
        return plan(
            online: try RecipeStepRequests.updateStep(
                recipeID: recipeID,
                stepID: stepID,
                clientMutationID: clientMutationID,
                stepTitle: trimmedOptional(title),
                description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                duration: duration,
                outputStepNums: outputStepNums
            ),
            offline: NativeQueuedMutation.recipeStepUpdate(
                recipeID: recipeID,
                stepID: stepID,
                clientMutationID: clientMutationID,
                stepTitle: trimmedOptional(title),
                description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                duration: duration,
                outputStepNums: outputStepNums,
                createdAt: now()
            ),
            successRoute: recipeRoute(recipeID)
        )
    }

    private func deleteStepPlan(stepID: String, clientMutationID: String) throws -> RecipeEditorMutationPlan {
        let recipeID = try existingRecipeID()
        return plan(
            online: try RecipeStepRequests.deleteStep(recipeID: recipeID, stepID: stepID, clientMutationID: clientMutationID, idempotency: .body),
            offline: NativeQueuedMutation.recipeStepDelete(recipeID: recipeID, stepID: stepID, clientMutationID: clientMutationID, createdAt: now()),
            successRoute: recipeRoute(recipeID)
        )
    }

    private func reorderStepPlan(stepID: String, toStepNum: Int, clientMutationID: String) throws -> RecipeEditorMutationPlan {
        let recipeID = try existingRecipeID()
        return plan(
            online: try RecipeStepRequests.reorderStep(recipeID: recipeID, clientMutationID: clientMutationID, stepID: stepID, toStepNum: toStepNum),
            offline: NativeQueuedMutation.recipeStepReorder(recipeID: recipeID, stepID: stepID, toStepNum: toStepNum, clientMutationID: clientMutationID, createdAt: now()),
            successRoute: recipeRoute(recipeID)
        )
    }

    private func addIngredientPlan(stepID: String, clientMutationID: String, ingredient: RecipeEditorIngredientDraft) throws -> RecipeEditorMutationPlan {
        let recipeID = try existingRecipeID()
        return plan(
            online: try RecipeStepRequests.createIngredient(
                recipeID: recipeID,
                stepID: stepID,
                clientMutationID: clientMutationID,
                quantity: ingredient.quantity,
                unit: trimmedOptional(ingredient.unit),
                name: ingredient.name.trimmingCharacters(in: .whitespacesAndNewlines)
            ),
            offline: try NativeQueuedMutation.recipeIngredientAdd(
                recipeID: recipeID,
                stepID: stepID,
                clientMutationID: clientMutationID,
                quantity: ingredient.quantity,
                unit: trimmedOptional(ingredient.unit),
                name: ingredient.name.trimmingCharacters(in: .whitespacesAndNewlines),
                createdAt: now()
            ),
            successRoute: recipeRoute(recipeID)
        )
    }

    private func deleteIngredientPlan(stepID: String, ingredientID: String, clientMutationID: String) throws -> RecipeEditorMutationPlan {
        let recipeID = try existingRecipeID()
        return plan(
            online: try RecipeStepRequests.deleteIngredient(recipeID: recipeID, stepID: stepID, ingredientID: ingredientID, clientMutationID: clientMutationID, idempotency: .header),
            offline: NativeQueuedMutation.recipeIngredientDelete(recipeID: recipeID, stepID: stepID, ingredientID: ingredientID, clientMutationID: clientMutationID, createdAt: now()),
            successRoute: recipeRoute(recipeID)
        )
    }

    private func replaceOutputUsesPlan(inputStepID: String, outputStepNums: [Int], clientMutationID: String) throws -> RecipeEditorMutationPlan {
        let recipeID = try existingRecipeID()
        return plan(
            online: try RecipeStepRequests.replaceOutputUses(recipeID: recipeID, clientMutationID: clientMutationID, inputStepID: inputStepID, outputStepNums: outputStepNums),
            offline: NativeQueuedMutation.recipeOutputUsesReplace(recipeID: recipeID, inputStepID: inputStepID, outputStepNums: outputStepNums, clientMutationID: clientMutationID, createdAt: now()),
            successRoute: recipeRoute(recipeID)
        )
    }

    private func plan(online: APIRequestBuilder, offline: NativeQueuedMutation, successRoute: AppRoute?) -> RecipeEditorMutationPlan {
        switch connectivity {
        case .online:
            RecipeEditorMutationPlan(
                remoteRequestBuilder: online,
                offlineFallbackMutation: offline,
                successRoute: successRoute
            )
        case .offline:
            RecipeEditorMutationPlan(queuedMutation: offline, successRoute: successRoute)
        }
    }

    private func existingRecipeID() throws -> String {
        guard let recipeID = draft.recipeID else {
            throw RecipeEditorPlanningError.missingRecipeID
        }

        return recipeID
    }

    private func recipeRoute(_ recipeID: String) -> AppRoute {
        .recipeDetail(id: recipeID, presentation: .detail)
    }

    private func blocked(_ reason: String) -> RecipeEditorMutationPlan {
        RecipeEditorMutationPlan(blockedReason: reason)
    }
}

public enum RecipeEditorPlanningError: Error, Equatable, Sendable {
    case missingRecipeID
    case missingQueuedMutation
}
