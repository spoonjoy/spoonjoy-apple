import Foundation

/// A quantity with a normalized unit, such as 2 cups or 12 (no unit), or the words of one the cook judges ("to taste").
public struct ReminderQuantity: Equatable, Sendable {
    public let value: Double?
    /// The unit in the form amounts are added by: "cup" for "cups", "carton" for "cartons".
    public let unit: String?
    /// The unit as it was given, "cartons", which is how a unit the recipe page has no plural for is shown.
    let spelling: String?
    /// The cook judges it, so it has no number, whatever was given: a recipe stores salt to taste as 1 "to taste".
    var isJudged: Bool { judgedWords != nil }
    private let judgedWords: String?

    public init(value: Double?, unit: String?) {
        let spelling = ReminderIngredientText.unitSpelling(unit)
        let unit = ReminderIngredientText.normalizedUnit(unit)
        judgedWords = unit.flatMap(RecipeQuantityFormatter.judgedWords)
        self.value = judgedWords == nil ? value : nil
        self.unit = judgedWords ?? unit
        self.spelling = unit == nil ? nil : spelling
    }

    /// The same amount, however its unit is spelled.
    public static func == (first: ReminderQuantity, second: ReminderQuantity) -> Bool {
        first.value == second.value && first.unit == second.unit
    }

    /// The text shown in a reminder title and in notes, for example "1 1/2 cups" or "to taste". Empty when there is
    /// neither a number nor such words.
    public var displayText: String {
        guard let value else {
            return judgedWords ?? ""
        }
        let number = ReminderIngredientText.formatNumber(value)
        guard let unit, let spelling else {
            return number
        }
        return "\(number) \(ReminderIngredientText.displayUnit(unit, spelling: spelling, isPlural: value > 1 && number != "1"))"
    }

    /// Reads text such as "2 cups", "1/2 tsp", "12" or "to taste". Any words after a number are kept as the unit.
    static func parse(_ text: String) -> ReminderQuantity? {
        guard let match = ReminderIngredientText.firstMatch(
            #"^\s*(\#(ReminderIngredientText.numberPattern))\s*(.*?)\s*$"#,
            in: text
        ) else {
            let judged = ReminderQuantity(value: nil, unit: text)
            return judged.isJudged ? judged : nil
        }
        return ReminderQuantity(
            value: ReminderIngredientText.number(from: match[1]),
            unit: match[2]
        )
    }
}

/// Name and quantities extracted from free text such as "2 cups flour", "Eggs (12)" or "Salt (2 tsp + to taste)".
public struct ReminderParsedText: Equatable, Sendable {
    /// Every amount the text gives; empty when it gives none.
    public let quantities: [ReminderQuantity]
    public let name: String
}

/// Pure text rules for matching ingredient names against reminder titles.
public enum ReminderIngredientText {
    /// A bracket, with any brackets inside it: "(2 (14 oz) can)".
    private static let bracket = #"\((?:[^()]|\([^()]*\))*\)"#

    // MARK: Name keys

    /// The comparison key for an ingredient name: lowercase, folded accents, no prep notes, singular last word.
    public static func key(for raw: String) -> String {
        var text = raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        text = replacing(bracket, in: text, with: " ")
        // Then one that never closes, unless the name is inside it.
        text = replacing(#"\([^)]*\)|(?<=[a-z0-9])\s*\([^)]*$"#, in: text, with: " ")
        if let cut = text.firstIndex(where: { $0 == "," || $0 == ";" }) {
            text = String(text[..<cut])
        }
        text = text.replacingOccurrences(of: "&", with: " and ")
        text = replacing(#"[^a-z0-9]+"#, in: text, with: " ")
        text = replacing("(?<=[a-z0-9])(?: (?:\(RecipeQuantityFormatter.wordsNamesCarry)))+ ?$", in: text, with: "")
        var words = text.split(separator: " ").map(String.init)
        while words.count > 1, let first = words.first, leadingDescriptors.contains(first) {
            words.removeFirst()
        }
        guard let last = words.last else {
            return ""
        }
        words[words.count - 1] = singularized(last)
        let phrase = words.joined(separator: " ")
        return synonyms[phrase] ?? phrase
    }

    private static let leadingDescriptors: Set<String> = [
        "large", "medium", "small", "big", "fresh", "ripe", "chopped", "diced", "minced", "sliced", "grated"
    ]

    private static let synonyms: [String: String] = [
        "scallion": "green onion",
        "spring onion": "green onion",
        "aubergine": "eggplant",
        "courgette": "zucchini",
        "garbanzo bean": "chickpea",
        "garbanzo": "chickpea"
    ]

    private static let uncountable: Set<String> = ["molasses", "hummus", "couscous", "asparagus", "swiss", "citrus", "bass"]

    private static let irregularSingulars: [String: String] = [
        "leaves": "leaf", "loaves": "loaf", "halves": "half", "knives": "knife", "shelves": "shelf",
        "wolves": "wolf", "calves": "calf", "chilies": "chili", "chillies": "chili"
    ]

    private static let simplePlurals: Set<String> = ["cookies", "pies", "brownies", "smoothies", "veggies"]

    static func singularized(_ word: String) -> String {
        if let irregular = irregularSingulars[word] {
            return irregular
        }
        guard word.count > 3, word.hasSuffix("s"), !uncountable.contains(word),
              !word.hasSuffix("ss"), !word.hasSuffix("us"), !word.hasSuffix("is")
        else {
            return word
        }
        if simplePlurals.contains(word) {
            return String(word.dropLast())
        }
        if word.hasSuffix("ies") {
            return String(word.dropLast(3)) + "y"
        }
        if ["oes", "ches", "shes", "xes", "sses"].contains(where: word.hasSuffix) {
            return String(word.dropLast(2))
        }
        return String(word.dropLast())
    }

    // MARK: Units

    private static let unitTable: [String: String] = {
        let groups: [String: [String]] = [
            "cup": ["cup", "cups"],
            "tbsp": ["tbsp", "tbsps", "tbs", "tablespoon", "tablespoons"],
            "tsp": ["tsp", "tsps", "teaspoon", "teaspoons"],
            "oz": ["oz", "ounce", "ounces"],
            "lb": ["lb", "lbs", "pound", "pounds"],
            "g": ["g", "gram", "grams", "gm"],
            "kg": ["kg", "kgs", "kilogram", "kilograms"],
            "ml": ["ml", "milliliter", "milliliters", "millilitre", "millilitres"],
            "l": ["l", "liter", "liters", "litre", "litres"],
            "gal": ["gal", "gallon", "gallons"],
            "qt": ["qt", "quart", "quarts"],
            "pt": ["pt", "pint", "pints"],
            "clove": ["clove", "cloves"],
            "can": ["can", "cans", "tin", "tins"],
            "bunch": ["bunch", "bunches"],
            "pinch": ["pinch", "pinches"],
            "dash": ["dash", "dashes"],
            "handful": ["handful", "handfuls"],
            "stick": ["stick", "sticks"],
            "slice": ["slice", "slices"],
            "package": ["package", "packages", "pkg", "pkgs"],
            "head": ["head", "heads"],
            "sprig": ["sprig", "sprigs"],
            "jar": ["jar", "jars"],
            "bottle": ["bottle", "bottles"],
            "bag": ["bag", "bags"],
            "box": ["box", "boxes"],
            "stalk": ["stalk", "stalks"],
            "fillet": ["fillet", "fillets"]
        ]
        var table: [String: String] = [:]
        for (canonical, spellings) in groups {
            for spelling in spellings {
                table[spelling] = canonical
            }
        }
        return table
    }()

    static func unitSpelling(_ raw: String?) -> String? {
        let unit = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return unit?.isEmpty == false ? unit : nil
    }

    static func normalizedUnit(_ raw: String?) -> String? {
        guard let unit = unitSpelling(raw) else {
            return nil
        }
        if let known = unitTable[unit] {
            return known
        }
        // "whole" is how a counted ingredient is stored, not a word a cook writes.
        if unit == "whole" || unit == "wholes" {
            return nil
        }
        // Older reminders have an s on any unit: "2 dls", "2 toes". `singularized` leaves the first alone, and takes "es"
        // off the second as it does for potatoes.
        let hasPlainPlural = ((2...3).contains(unit.count) && unit.hasSuffix("s")) || unit.hasSuffix("oes")
        return hasPlainPlural ? String(unit.dropLast()) : singularized(unit)
    }

    /// The unit as recipes write it: the plural of a word that has one ("2 cups"), one spelling for an abbreviation
    /// ("2 tbsp"), and any other unit as it was given ("3 each", "2 cartons").
    static func displayUnit(_ unit: String, spelling: String, isPlural: Bool) -> String {
        if let plural = RecipeQuantityFormatter.pluralUnits[unit] {
            return isPlural ? plural : unit
        }
        return unitTable[unit] ?? spelling
    }

    // MARK: Numbers

    static let numberPattern = #"(?:\d+\s+\d+/\d+|\d+/\d+|\d*[½¼¾⅓⅔⅛⅜⅝⅞]|\d+(?:\.\d+)?)"#

    private static let unicodeFractions: [Character: Double] = [
        "½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1.0 / 3.0, "⅔": 2.0 / 3.0,
        "⅛": 0.125, "⅜": 0.375, "⅝": 0.625, "⅞": 0.875
    ]

    static func number(from text: String) -> Double {
        var total = 0.0
        for part in text.split(whereSeparator: { $0 == " " }) {
            var digits = ""
            for character in part {
                if let fraction = unicodeFractions[character] {
                    total += fraction
                } else {
                    digits.append(character)
                }
            }
            if digits.contains("/") {
                let pieces = digits.split(separator: "/").compactMap { Double($0) }
                total += pieces[0] / pieces[1]
            } else if let whole = Double(digits) {
                total += whole
            }
        }
        return total
    }

    private static let fractionGlyphs: [(Double, String)] = [
        (1.0 / 8.0, "1/8"), (1.0 / 4.0, "1/4"), (1.0 / 3.0, "1/3"), (3.0 / 8.0, "3/8"), (1.0 / 2.0, "1/2"),
        (5.0 / 8.0, "5/8"), (2.0 / 3.0, "2/3"), (3.0 / 4.0, "3/4"), (7.0 / 8.0, "7/8")
    ]

    static func formatNumber(_ value: Double) -> String {
        // Any reminder's bracket can hold a number, such as a parcel's, too long for an Int.
        guard abs(value) < 1e15 else {
            return String(format: "%.0f", value)
        }
        let whole = value.rounded(.down)
        let remainder = value - whole
        if remainder < 0.01 {
            return String(Int(whole))
        }
        if remainder > 0.99 {
            return String(Int(whole) + 1)
        }
        if let fraction = fractionGlyphs.first(where: { abs($0.0 - remainder) < 0.01 }) {
            return whole == 0 ? fraction.1 : "\(Int(whole)) \(fraction.1)"
        }
        let rounded = (value * 100).rounded() / 100
        return String(rounded)
    }

    // MARK: Parsing

    /// Splits a name that carries an amount the cook judges: "salt, to taste" is salt, and "to taste". Nil when the
    /// name says no such words, is nothing else, or holds them inside a longer bracket.
    static func splitJudgedName(_ name: String) -> (name: String, amount: ReminderQuantity)? {
        guard let match = firstMatch("(?i)^(.*?)[\\s,(]+(\(RecipeQuantityFormatter.wordsNamesCarry))[\\s.)]*$", in: name),
              !match[1].isEmpty, !match[1].contains("(") || match[1].hasSuffix(")") else {
            return nil
        }
        return (match[1], ReminderQuantity(value: nil, unit: match[2]))
    }

    private static let trailingBracket = "^(.*?)\\s*(\(bracket))$"

    /// The amounts in a title's bracket when they are Spoonjoy's, and nil for anything else a person put there: "2 for
    /// tonight + 1 for Freezer" is theirs, and stays as it is. On a reminder with Spoonjoy's notes, its amounts are in
    /// units those notes give. Without notes, they are written just as Spoonjoy writes them.
    private static func writtenAmounts(_ bracket: String, notedUnits: Set<String?>?) -> [ReminderQuantity]? {
        let texts = bracket.dropFirst().dropLast().components(separatedBy: " + ")
        let quantities = texts.compactMap(ReminderQuantity.parse)
        guard quantities.count == texts.count, zip(quantities, texts).allSatisfy({ quantity, text in
            quantity.isJudged || notedUnits?.contains(quantity.unit) ?? (quantity.displayText == text && !text.contains(","))
        }) else {
            return nil
        }
        return quantities
    }

    /// Whether an earlier bracket is several of Spoonjoy's amounts. Its units may have left the notes since, so units
    /// recipes commonly use count too. "1 for the kids + 1 for work" is a person's.
    private static func isSeveralAmounts(_ bracket: String, notedUnits: Set<String?>?) -> Bool {
        [notedUnits ?? knownUnits, knownUnits].contains { (writtenAmounts(bracket, notedUnits: $0) ?? []).count > 1 }
    }

    /// The units recipes commonly use, and none at all.
    private static let knownUnits: Set<String?> = Set((Array(unitTable.values) + Array(RecipeQuantityFormatter.pluralUnits.keys)).map(Optional.some) + [nil])

    /// Splits "2 cups flour", "Flour (2 cups)", "Eggs x2", "Flour - 2 cups", "Salt (to taste)" or
    /// "Butter (2 tbsp + 1 stick)" into its quantities and a name. `notedUnits` are the units in the reminder's notes from
    /// Spoonjoy, when it has them.
    static func parse(_ text: String, notedUnits: Set<String?>? = nil) -> ReminderParsedText {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let leading = firstMatch(
            #"^(\#(numberPattern))(?:\s*(?:-|–|to)\s*(\#(numberPattern)))?\s*(?:x\b)?\s*(.*)$"#,
            in: trimmed
        ) {
            let value = number(from: leading[2].isEmpty ? leading[1] : leading[2])
            var rest = leading[3]
            var unit: String?
            if let word = firstMatch(#"^([A-Za-z]+)\.?(?:\s+(.*))?$"#, in: rest), unitTable[word[1].lowercased()] != nil {
                unit = word[1]
                rest = word[2]
            }
            if let ofMatch = firstMatch(#"^of\s+(.*)$"#, in: rest) {
                rest = ofMatch[1]
            }
            return ReminderParsedText(quantities: [ReminderQuantity(value: value, unit: unit)], name: rest)
        }
        if let trailing = firstMatch(trailingBracket, in: trimmed), let quantities = writtenAmounts(trailing[2], notedUnits: notedUnits) {
            var name = trailing[1]
            // Spoonjoy once wrote the amounts again after the old ones on each send. Only the last are current.
            while let earlier = firstMatch(trailingBracket, in: name),
                  earlier[2] == trailing[2] || (quantities.count > 1 && isSeveralAmounts(earlier[2], notedUnits: notedUnits)) {
                name = earlier[1]
            }
            guard quantities.allSatisfy(\.isJudged) else {
                return ReminderParsedText(quantities: quantities, name: name)
            }
            // "Eggs (2) (optional)" gives a number too.
            let rest = parse(name, notedUnits: notedUnits)
            return ReminderParsedText(quantities: rest.quantities + quantities, name: rest.name)
        }
        let trailingPatterns = [
            #"^(.*?)\s*\(\s*(\#(numberPattern))\s*([A-Za-z. ]*?)\s*\)$"#,
            #"^(.*?)\s+x\s*(\#(numberPattern))()$"#,
            #"^(.*?)\s+[-–—]\s+(\#(numberPattern))\s*([A-Za-z. ]*)$"#
        ]
        for pattern in trailingPatterns {
            if let trailing = firstMatch(pattern, in: trimmed) {
                return ReminderParsedText(
                    quantities: [ReminderQuantity(value: number(from: trailing[2]), unit: trailing[3])],
                    name: trailing[1]
                )
            }
        }
        return ReminderParsedText(quantities: [], name: trimmed)
    }

    // MARK: Regex helpers

    /// Returns the whole match and each capture group; groups that did not take part are empty strings.
    static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else {
            return nil
        }
        return (0..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    private static func replacing(_ pattern: String, in text: String, with template: String) -> String {
        text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }
}
