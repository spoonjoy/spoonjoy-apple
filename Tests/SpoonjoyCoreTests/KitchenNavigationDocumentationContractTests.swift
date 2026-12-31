import Foundation
import Testing

@Suite("Kitchen navigation documentation and screenshot contract")
struct KitchenNavigationDocumentationContractTests {
    @Test("native design language mirrors the kitchen drawer model")
    func nativeDesignLanguageMirrorsKitchenDrawerModel() throws {
        let docPath = "docs/native-design-language.md"
        let doc = try readKitchenNavigationRepoFile(docPath)

        expectKitchenNavigationContent(
            doc,
            in: docPath,
            contains: [
                "Main Kitchen Navigation",
                "`Kitchen` -> `/`",
                "`My Recipes` -> `/my-recipes`",
                "`Everyone` -> `/recipes`",
                "`Saved Recipes` -> `/saved-recipes`",
                "`Cookbooks` -> `/cookbooks`",
                "`Plan` -> `/plan`",
                "`Shopping List` -> `/shopping-list`",
                "`Chefs` -> `/chefs`",
                "`Kitchen Search` -> `/search`",
                "compact iPhone tabs are exactly `Kitchen`, `Recipes`, `Plan`, and `Shopping`, plus Search as the tab bar's search tab",
                "Each tab owns its own `NavigationStack`",
                "Saved Recipes are the recipes the current chef kept in Saved or in one of their cookbooks",
                "route matrix covers `kitchen`, `recipes`, `saved-recipes`, `cookbooks`, `plan`, `shopping-list`, `chefs`, and `search`"
            ],
            forbids: [
                "Latest from the kitchen"
            ]
        )
    }

    @Test("native screenshot harness covers saved recipes and chefs routes")
    func nativeScreenshotHarnessCoversSavedRecipesAndChefsRoutes() throws {
        let matrixPath = "scripts/capture-native-screenshot-matrix.sh"
        let capturePath = "scripts/capture-native-screenshots.sh"
        let proofPath = "Apps/Spoonjoy/Shared/Components/ScreenshotAccessibilityProofWriter.swift"
        let validatorPath = "scripts/validate-design-review.rb"
        let matrix = try readKitchenNavigationRepoFile(matrixPath)
        let capture = try readKitchenNavigationRepoFile(capturePath)
        let proof = uncommentedKitchenNavigationSwift(try readKitchenNavigationRepoFile(proofPath))
        let validator = try readKitchenNavigationRepoFile(validatorPath)

        expectKitchenNavigationContent(
            matrix,
            in: matrixPath,
            contains: [
                "\"saved-recipes|saved-recipes|$routes_dir/saved-recipes|$unit_slug-saved-recipes\"",
                "\"chefs|chefs|$routes_dir/chefs|$unit_slug-chefs\""
            ]
        )

        expectKitchenNavigationContent(
            capture,
            in: capturePath,
            contains: [
                "*saved-recipes*",
                "*chefs*",
                "saved-recipes)",
                "expected_recorded_route=\"saved-recipes\"",
                "deep_link_path=\"saved-recipes\"",
                "macos_window_title=\"Saved Recipes\"",
                "chefs)",
                "expected_recorded_route=\"chefs\"",
                "deep_link_path=\"chefs\"",
                "macos_window_title=\"Chefs\"",
                "when \"saved-recipes\" then \"SavedRecipesView\"",
                "when \"chefs\" then \"ChefsView\""
            ]
        )

        expectKitchenNavigationContent(
            proof,
            in: proofPath,
            contains: [
                "case (\"saved-recipes\", \"SavedRecipesView\")",
                "voiceOverLabels: [\"Saved Recipes\", \"Recipe index\", \"Loading saved recipes\"]",
                "hierarchyAnchors: [\"SavedRecipesView\", \"RecipesView\", \"KitchenTableHeader\", \"RecipeCatalogLead\", \"RecipeIndexRow\"]",
                "case (\"chefs\", \"ChefsView\")",
                "voiceOverLabels: [\"Chefs\", \"Fellow chefs\", \"Kitchen visitors\"]",
                "hierarchyAnchors: [\"ChefsView\", \"ProfileSurfaceViewModel\", \"ProfileGraphPage\"]"
            ]
        )

        expectKitchenNavigationContent(
            validator,
            in: validatorPath,
            contains: [
                "\"saved-recipes\"",
                "\"chefs\"",
                "\"Saved Recipes\"",
                "\"ChefsView\""
            ]
        )
    }
}

private let kitchenNavigationRepoURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

private func readKitchenNavigationRepoFile(_ relativePath: String) throws -> String {
    try String(
        contentsOf: kitchenNavigationRepoURL.appendingPathComponent(relativePath),
        encoding: .utf8
    )
}

private func uncommentedKitchenNavigationSwift(_ content: String) -> String {
    content
        .replacingOccurrences(of: #"/\*.*?\*/"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"(?m)//.*$"#, with: "", options: .regularExpression)
}

private func expectKitchenNavigationContent(
    _ content: String,
    in path: String,
    contains requiredTokens: [String] = [],
    forbids forbiddenTokens: [String] = []
) {
    let missing = requiredTokens.filter { !content.contains($0) }
    let presentForbidden = forbiddenTokens.filter { content.contains($0) }

    #expect(
        missing.isEmpty,
        Comment(rawValue: "\(path) missing required tokens: \(missing.joined(separator: ", "))")
    )
    #expect(
        presentForbidden.isEmpty,
        Comment(rawValue: "\(path) contains forbidden tokens: \(presentForbidden.joined(separator: ", "))")
    )
}
