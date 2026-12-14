import Foundation

/// Finds an ingredient's aisle the way spoonjoy-v2's `findRule` does (its `app/lib/ingredient-affordances.ts`), with the
/// rules generated from its contract (`IngredientAisleRules`). `IngredientAisleContractTests` checks every case the web
/// publishes, so the app and the web put "chicken stock" in the same aisle.
enum IngredientAisleMatch {
    private struct Keyword {
        let words: [String]
        let rule: IngredientAisleRules.Rule
        /// The keyword's length as the web counts it (UTF-16), which breaks ties between matches.
        let length: Int
    }

    private static let keywords: [Keyword] = IngredientAisleRules.rules.flatMap { rule in
        rule.keywords.map { keyword in
            Keyword(words: keyword.split(separator: " ").map(String.init), rule: rule, length: keyword.utf16.count)
        }
    }

    /// The rule for an ingredient's name, or nil when none matches (the web's Other).
    ///
    /// A name with the word "frozen", or "ice cream", is Frozen. Otherwise the most specific keyword wins: one that ends
    /// on the name's last word (its head noun, as in "chicken STOCK") beats one that doesn't, then the longer keyword,
    /// then the earlier rule.
    static func rule(for name: String) -> IngredientAisleRules.Rule? {
        let tokens = tokens(name)
        if tokens.contains("frozen") || tokens.joined(separator: " ").contains("ice cream") {
            return IngredientAisleRules.frozen
        }

        var best: (rule: IngredientAisleRules.Rule, endsOnHead: Bool, length: Int)?
        for keyword in keywords where keyword.words.count <= tokens.count {
            for start in 0...(tokens.count - keyword.words.count) {
                let matches = keyword.words.indices.allSatisfy { offset in
                    wordMatches(tokens[start + offset], keyword.words[offset], isLastWord: offset == keyword.words.count - 1)
                }
                guard matches else { continue }
                let endsOnHead = start + keyword.words.count == tokens.count
                if let current = best,
                   !(endsOnHead && !current.endsOnHead),
                   !(endsOnHead == current.endsOnHead && keyword.length > current.length) {
                    continue
                }
                best = (keyword.rule, endsOnHead, keyword.length)
            }
        }
        return best?.rule
    }

    /// The words an ingredient line names: lower-cased, without notes in parentheses or anything after the first comma
    /// ("chicken stock, low sodium" names "chicken stock"), split into runs of letters, digits, apostrophes and hyphens.
    static func tokens(_ name: String) -> [String] {
        let head = withoutParenthesizedNotes(name.lowercased()).split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        var tokens: [String] = []
        var current = ""
        for character in head {
            if character.isLetter || character.isNumber || character == "'" || character == "-" {
                current.append(character)
            } else if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    /// Replaces each "(…)" with a space, as the web's `/\([^)]*\)/g` does; a "(" with no ")" after it stays.
    private static func withoutParenthesizedNotes(_ text: String) -> String {
        var result = ""
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "(") {
            guard let close = rest[open...].firstIndex(of: ")") else { break }
            result += rest[..<open]
            result += " "
            rest = rest[rest.index(after: close)...]
        }
        result += rest
        return result
    }

    /// A keyword word matches a whole token; the keyword's last word also matches its plural ("lemons", "tomatoes",
    /// "berries").
    private static func wordMatches(_ token: String, _ word: String, isLastWord: Bool) -> Bool {
        if token == word { return true }
        guard isLastWord else { return false }
        if token == word + "s" || token == word + "es" { return true }
        return word.hasSuffix("y") && token == String(word.dropLast()) + "ies"
    }
}
