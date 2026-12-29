import CoreText
import Foundation
import OuroHX
@testable import SpoonjoyCore
import SwiftUI
import Testing

/// Trial for #873, never to merge.
@Suite("Semibold ink trial", .serialized)
struct SemiboldInkTrial {
    init() { #expect(KitchenFontFiles.register(KitchenFontFilesTests.bundledURLs).isEmpty) }

    @MainActor
    @Test("ink of semibold, no weight and regular")
    func ink() async throws {
        let rounds = Int(ProcessInfo.processInfo.environment["INK_ROUNDS"] ?? "") ?? 1
        var seen: [String: Int] = [:]
        var first: [String] = []
        for round in 0..<rounds {
            let name = try #require(OuroFont.face(family: "Fraunces", weight: 600)).postScriptName
            let semibold = try Self.draw(KitchenTypeRole.recipeTitle.fixedFont(size: 60))
            let none = try Self.draw(.custom(name, fixedSize: 60))
            let regular = try Self.draw(Font.custom(name, fixedSize: 60).weight(.regular))
            let black = try Self.draw(.custom("Fraunces-9ptBlack", fixedSize: 60))
            let missing = try Self.draw(.custom("NoSuchFont", fixedSize: 60))
            let line = "\(name) semibold=\(semibold) none=\(none) regular=\(regular) black=\(black) missing=\(missing)"
            if seen[line] == nil { first.append("round \(round): \(line)") }
            seen[line, default: 0] += 1
            await Task.yield()
        }
        for line in first { print("INK-FIRST \(line)") }
        for (line, count) in seen { print("INK \(count)x \(line)") }
    }

    @MainActor
    static func draw(_ font: Font) throws -> String {
        let renderer = ImageRenderer(content: Text("Ab").font(font).foregroundStyle(.black).fixedSize())
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        return "\(try KitchenTypeRoleTests.ink(Text("Ab").font(font)))@\(image.width)x\(image.height)"
    }
}
