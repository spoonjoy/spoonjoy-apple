import Foundation

/// What the kitchen's own synced recipes say about cover images, by exact address. A cookbook's cover comes from the
/// server as bare addresses, so this is how it follows the rule that an AI placeholder never shows as a photo
/// (`Recipe.displayCoverImageURL`).
public struct CookbookCoverEvidence: Equatable, Sendable {
    public static let none = CookbookCoverEvidence(covers: [])

    /// Each known address and every source type a recipe gives it; `nil` is a recipe that gives none.
    private let sourceTypes: [URL: Set<RecipeCoverSourceType?>]

    public init(covers: [(url: URL?, sourceType: RecipeCoverSourceType?)]) {
        sourceTypes = Self.merging(covers, into: [:])
    }

    /// The kitchen's recipes, as the account sync saved them for this account and server.
    public init(recipes: [Recipe]) {
        self.init(covers: recipes.map { (url: $0.coverImageURL, sourceType: $0.coverSourceType) })
    }

    private init(sourceTypes: [URL: Set<RecipeCoverSourceType?>]) {
        self.sourceTypes = sourceTypes
    }

    /// This evidence and what `recipes`, a cookbook's own contents from the same server, say.
    public func adding(_ recipes: [RecipeSummary]) -> CookbookCoverEvidence {
        CookbookCoverEvidence(sourceTypes: Self.merging(recipes.map { (url: $0.coverImageURL, sourceType: $0.coverSourceType) }, into: sourceTypes))
    }

    /// True only when every known recipe with exactly this address calls it an AI placeholder. An address no recipe
    /// has, or one a recipe gives another type or none, is not.
    func isPlaceholder(_ url: URL?) -> Bool {
        guard let url, let types = sourceTypes[url] else {
            return false
        }
        return types == [RecipeCoverSourceType.aiPlaceholder]
    }

    private static func merging(
        _ covers: [(url: URL?, sourceType: RecipeCoverSourceType?)],
        into known: [URL: Set<RecipeCoverSourceType?>]
    ) -> [URL: Set<RecipeCoverSourceType?>] {
        var merged = known
        for case let (url?, sourceType) in covers {
            merged[url, default: []].insert(sourceType)
        }
        return merged
    }
}

extension CookbookCover {
    /// The cover as shown: the same images in the same order, less each one `evidence` identifies as an AI placeholder,
    /// so the next image leads, or the cookbook's initial when none is left. The cover as synced is unchanged.
    public func displayed(_ evidence: CookbookCoverEvidence) -> CookbookCover {
        CookbookCover(imageURLs: imageURLs.filter { !evidence.isPlaceholder($0) })
    }
}
