import Foundation

/// Reads public recipes with no account, and keeps each one on the device so it opens again with no connection.
public struct GuestRecipeRepository: RecipeCatalogRepository {
    private let live: LiveRecipeCatalogRepository
    private let store: GuestRecipeStore

    public init(server: URL, transport: any SpoonjoyAPITransport = URLSessionAPITransport(), store: GuestRecipeStore, now: @escaping @Sendable () -> Date = Date.init) {
        live = LiveRecipeCatalogRepository(transport: transport, configuration: APIClientConfiguration(baseURL: server), now: now)
        self.store = store
    }

    public func listRecipes(request: RecipeCatalogListRequest) async throws -> RecipeCatalogPage {
        try await live.listRecipes(request: request)
    }

    public func recipeDetail(id: String) async throws -> RecipeCatalogDetailResult {
        do {
            let result = try await live.recipeDetail(id: id)
            await store.read(result.recipe)
            return result
        } catch let error as APITransportError where error.statusCode == 404 {
            // Deleted, or private: the server says the same of both.
            await store.forget(id)
            throw RecipeCatalogRepositoryError.recipeNotFound(id)
        } catch {
            if let saved = await store.savedResult(id) {
                return saved
            }
            throw error
        }
    }
}
