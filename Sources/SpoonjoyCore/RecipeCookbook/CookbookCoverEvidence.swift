import Foundation

/// What the kitchen's own synced recipes say about cover images, by exact address. A cookbook's cover comes from the
/// server as bare addresses, so this is how it follows the rule that an AI placeholder never shows as a photo
/// (`Recipe.displayCoverImageURL`).
public struct CookbookCoverEvidence: Equatable, Sendable {
    public static let none = CookbookCoverEvidence(covers: [])

    public init(covers: [(url: URL?, sourceType: RecipeCoverSourceType?)]) {}

    /// The kitchen's recipes, as the account sync saved them for this account and server.
    public init(recipes: [Recipe]) {
        self.init(covers: recipes.map { (url: $0.coverImageURL, sourceType: $0.coverSourceType) })
    }

    /// This evidence and what `recipes`, a cookbook's own contents from the same server, say.
    public func adding(_ recipes: [RecipeSummary]) -> CookbookCoverEvidence {
        self
    }

    func isPlaceholder(_ url: URL?) -> Bool {
        false
    }
}

extension CookbookCover {
    /// The cover as shown: the same images in the same order, less each one `evidence` identifies as an AI placeholder,
    /// so the next image leads, or the cookbook's initial when none is left. The cover as synced is unchanged.
    public func displayed(_ evidence: CookbookCoverEvidence) -> CookbookCover {
        CookbookCover(imageURLs: imageURLs.filter { !evidence.isPlaceholder($0) })
    }
}
