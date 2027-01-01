import OuroHX
import SpoonjoyCore
import SwiftUI

/// Public, Household or Only me, with what the shown level means under it. The editor and Settings both use it. Where a
/// phone's row is too narrow for the three words, at the largest text sizes, it is a menu.
struct RecipeVisibilityControl: View {
    let label: String
    @Binding var selection: RecipeVisibility?
    /// What to say while no level is shown.
    let unknownNote: String?
    /// Checks the level again, where the last check failed.
    let retry: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ label: String, selection: Binding<RecipeVisibility?>, unknownNote: String? = nil, retry: (() -> Void)? = nil) {
        self.label = label
        _selection = selection
        self.unknownNote = unknownNote
        self.retry = retry
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if dynamicTypeSize >= .xxxLarge {
                Picker(label, selection: $selection) {
                    if selection == nil {
                        Text("Choose").tag(RecipeVisibility?.none)
                    }
                    ForEach(RecipeVisibility.allCases, id: \.self) { level in
                        Text(level.label).tag(Optional(level))
                    }
                }
                .pickerStyle(.menu)
                .tint(KitchenTableTheme.ink)
            } else {
                OuroSegmentedControl(label, selection: $selection, hideLabel: true, fullWidth: true,
                                     items: RecipeVisibility.allCases.map { OuroSegment($0.label, value: Optional($0)) })
                    .frame(maxWidth: 640)
            }
            if let note = selection?.explanation ?? unknownNote {
                Text(note)
                    .font(KitchenTableTheme.bodyNote)
                    .foregroundStyle(KitchenTableTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if selection == nil, let retry {
                Button("Try Again", action: retry)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("visibility.retry")
            }
        }
        .accessibilityElement(children: .contain)
    }
}
