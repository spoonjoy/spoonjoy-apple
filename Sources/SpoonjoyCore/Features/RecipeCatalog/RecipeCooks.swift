import Foundation

public extension Recipe {
    func replacingRecentSpoons(_ recentSpoons: [RecipeDetailRecentSpoon]) -> Recipe {
        Recipe(
            id: id,
            title: title,
            description: description,
            servings: servings,
            chef: chef,
            coverImageURL: coverImageURL,
            coverProvenanceLabel: coverProvenanceLabel,
            coverSourceType: coverSourceType,
            coverVariant: coverVariant,
            href: href,
            canonicalURL: canonicalURL,
            attribution: attribution,
            createdAt: createdAt,
            updatedAt: updatedAt,
            steps: steps,
            cookbooks: cookbooks,
            recentSpoons: recentSpoons
        )
    }

    /// This recipe with the cooks a page already loaded for it. The server's account sync sends recipes without their
    /// cooks, so a saved copy would otherwise empty the list. The loaded version of a cook wins, since a saved copy can
    /// hold an older one, unless the saved copy says it was deleted since. Changes still waiting to be sent are made by
    /// `SpoonCookLogViewModel.rows`.
    func keepingCooks(_ loaded: [RecipeDetailRecentSpoon]) -> Recipe {
        let deleted = Set(recentSpoons.filter { $0.deletedAt != nil }.map(\.id))
        let ours = loaded.filter { $0.recipeID == id && !deleted.contains($0.id) }
        guard !ours.isEmpty else {
            return self
        }
        let known = Set(ours.map(\.id))
        return replacingRecentSpoons((ours + recentSpoons.filter { !known.contains($0.id) }).sorted {
            let lhs = $0.cookedAt ?? $0.createdAt
            let rhs = $1.cookedAt ?? $1.createdAt
            return lhs == rhs ? $0.id > $1.id : lhs > rhs
        })
    }

    /// The deletions this saved copy missed: its cooks that the server's full list no longer has, such as one deleted
    /// on the web. A cook still waiting to be sent isn't on the server yet, so it isn't one of them.
    func missedCookDeletions(
        serverCooks: [RecipeDetailRecentSpoon],
        queuedMutations: [NativeQueuedMutation],
        at deletedAt: String
    ) -> [NativeQueuedMutation] {
        let known = Set(serverCooks.map(\.id) + queuedMutations.compactMap(\.optimisticSpoonID))
        return recentSpoons.filter { $0.deletedAt == nil && !known.contains($0.id) }.map {
            .spoonDelete(recipeID: id, spoonID: $0.id, clientMutationID: NativeQueuedMutation.missedCookDeletionPrefix + $0.id, createdAt: deletedAt)
        }
    }
}

extension NativeQueuedMutation {
    static let missedCookDeletionPrefix = "missed-"

    /// Whether this deletion was worked out from the server's list (`Recipe.missedCookDeletions`), not made by the person.
    var isMissedCookDeletion: Bool {
        clientMutationID.hasPrefix(Self.missedCookDeletionPrefix)
    }
}

/// One of the person's own cooks as saved on this device (`NativeLiveAppStore.keepOwnCooks`), with the time of the server
/// version it came from. An edit made here changes the cook but not that time.
public struct KeptCook: Equatable, Sendable {
    public let version: String
    public let cook: RecipeDetailRecentSpoon

    public init(version: String, cook: RecipeDetailRecentSpoon) {
        self.version = version
        self.cook = cook
    }
}

public extension [RecipeDetailRecentSpoon] {
    /// These cooks, each as the newest server version this device has: a list that began loading before the kept one can
    /// finish after it, with older words.
    func newest(kept: [KeptCook]) -> [KeptCook] {
        map { cook in
            let listed = KeptCook(version: cook.updatedAt, cook: cook)
            return kept.reduce(listed) { newest, kept in
                kept.cook.id == cook.id && kept.version > newest.version ? kept : newest
            }
        }
    }

    /// These cooks with the edits and deletions the person already sent (`NativeSyncSnapshot.sentCookChanges`), which a
    /// list that began loading earlier can't hold. A newer version from the server stays as it is.
    func applyingSentCookChanges(_ changes: [NativeQueuedMutation]) -> [RecipeDetailRecentSpoon] {
        changes.reduce(self) { cooks, change in
            cooks.compactMap { cook in
                guard cook.id == change.optimisticSpoonID else { return cook }
                if change.queueableKind == .spoonDelete { return nil }
                return change.madeAt > cook.updatedAt ? change.updatedSpoon(cook, updatedAt: change.madeAt) : cook
            }
        }
    }
}

extension [KeptCook] {
    /// These once `newer` was kept too.
    func keeping(_ newer: [KeptCook]) -> [KeptCook] {
        let ids = Set(newer.map(\.cook.id))
        return filter { !ids.contains($0.cook.id) } + newer
    }
}

extension NativeSyncSnapshot {
    /// The person's own cooks saved beside their recipes.
    var keptCooks: [KeptCook] {
        cachedRecords.compactMap { record in
            guard record.kind == .spoon, case .updatedAt(let version)? = record.serverRevision,
                  let cook = try? record.payload.decoded(RecipeDetailRecentSpoon.self) else { return nil }
            return KeptCook(version: version, cook: cook)
        }
    }

    /// The edits and deletions of cooks the server took from this device, oldest first, whoever's recipe they are on.
    var sentCookChanges: [NativeQueuedMutation] {
        cachedRecords.first { $0.kind == .sentCookChanges }.flatMap { try? $0.payload.decoded([NativeQueuedMutation].self) } ?? []
    }

    /// The record of `sentCookChanges` once `sent` went too, or nil when none of them belongs in it.
    func sentCookChangesRecord(adding sent: [NativeQueuedMutation]) throws -> NativeSyncCachedRecord? {
        let changes = sentCookChanges.addingSentCookChanges(sent)
        guard changes != sentCookChanges else { return nil }
        return NativeSyncCachedRecord(kind: .sentCookChanges, resourceID: "sent", payload: try JSONValue.encoded(changes), serverRevision: nil)
    }
}

extension [NativeQueuedMutation] {
    /// Only what the person did counts: a cook is also missing from the server's list while its chef is blocked. An edit
    /// counts once the server said when it made it, because this device's clock can't be compared with the server's.
    /// The oldest go first, long after any list that began loading before them.
    func addingSentCookChanges(_ sent: [NativeQueuedMutation]) -> [NativeQueuedMutation] {
        Array((self + sent.filter { change in
            switch change.queueableKind {
            case .spoonDelete: !change.isMissedCookDeletion
            case .spoonUpdate: change.serverMadeAt != nil
            default: false
            }
        }).suffix(100))
    }
}

public extension RecipeDetailScreenViewModel {
    /// This page with the cooks it already loaded. See `Recipe.keepingCooks`.
    func keepingCooks(_ loaded: [RecipeDetailRecentSpoon]) -> RecipeDetailScreenViewModel {
        var page = self
        page.recipe = recipe.keepingCooks(loaded)
        page.spoonSummary = RecipeDetailSpoonSummary(recipe: page.recipe)
        return page
    }
}
