import Foundation

/// Where a recipe's cover came from, in the words the web's cover badge uses (spoonjoy-v2's CoverProvenanceBadge).
public enum CoverProvenance {
    /// The one label the server gives an AI placeholder, which this app never draws as food photography.
    public static let aiPlaceholderLabel = "AI generated"

    /// The label to show beside a shown cover: the server's, trimmed, with its older wordings read as the web reads
    /// them; nil when there is none.
    public static func displayLabel(_ label: String?) -> String? {
        guard let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else {
            return nil
        }
        switch label.lowercased() {
        case "chef photo":
            return "Original photo"
        case "editorialized chef photo":
            return "Editorial photo"
        case "spoonjoy cookbook", "on the counter":
            return "Saved cover"
        default:
            return label
        }
    }

    /// Whether a chef page's cover is an AI placeholder. Its summaries carry no source type, only the label, and the
    /// server labels nothing else "AI generated"; a missing or unknown label is a cover to draw.
    static func isProfilePlaceholder(_ label: String?) -> Bool {
        label?.trimmingCharacters(in: .whitespacesAndNewlines) == aiPlaceholderLabel
    }
}

/// The quiet line under a recipe row's title, and what VoiceOver reads for the row.
public enum RecipeRowLine {
    /// The parts in order, trimmed, without the empty ones, joined with a middle dot; nil when none is left.
    public static func join(_ parts: [String?]) -> String? {
        let joined = parts
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " \u{00B7} ")
        return joined.isEmpty ? nil : joined
    }

    /// The row's title, then its line.
    public static func spoken(title: String, line: String?) -> String {
        [title, line].compactMap { $0 }.joined(separator: ", ")
    }
}
