import SpoonjoyCore
import SwiftUI

/// The cook's layout choices and the way to change them, for the recipe page and cook mode. The store keeps them on the
/// cook's account.
struct RecipeLayoutSetting {
    var layout = RecipeLayout.standard
    /// Why the account didn't take the last choice.
    var refusal: String?
    var choose: @MainActor (RecipeLayout) -> Void = { _ in }

    @MainActor func binding(_ choice: RecipeLayoutChoice) -> Binding<Bool> {
        Binding(
            get: { layout[choice] },
            set: { isOn in
                var next = layout
                next[choice] = isOn
                choose(next)
            }
        )
    }

    /// Larger text sets the recipe's words a quarter larger, on top of the person's own text size.
    var typeScale: Double {
        layout.largeText ? 1.25 : 1
    }
}

extension EnvironmentValues {
    @Entry var recipeLayoutSetting = RecipeLayoutSetting()
}

/// Layout, in the More menu of the recipe page and cook mode: the web's four choices, each with a checkmark, for every
/// recipe.
struct RecipeLayoutMenu: View {
    @Environment(\.recipeLayoutSetting) private var setting

    var body: some View {
        Menu {
            ForEach(RecipeLayoutChoice.allCases) { choice in
                Toggle(choice.label, isOn: setting.binding(choice))
                    .accessibilityIdentifier("recipeLayout.\(choice.rawValue)")
            }
#if os(iOS)
            // The menu stays open, so a cook can change more than one.
            .menuActionDismissBehavior(.disabled)
#endif
        } label: {
            Label("Layout", systemImage: "list.bullet.rectangle")
        }
        .accessibilityIdentifier("recipeLayout.menu")
    }
}

/// Why the account didn't take a layout choice, shown where the page shows any other change that failed.
struct RecipeLayoutRefusal: View {
    @Environment(\.recipeLayoutSetting) private var setting

    var body: some View {
        if let refusal = setting.refusal {
            Label(refusal, systemImage: "exclamationmark.triangle")
                .font(KitchenTableTheme.uiLabel)
                .foregroundStyle(KitchenTableTheme.tomato)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("recipeLayout.refusal")
        }
    }
}

/// The parts of the layout that aren't a step's own: mise en place, the line that says the ingredients are hidden, and
/// the next-time notes. Each shows only when it has something to say.
struct RecipeLayoutPartsView: View {
    enum Part {
        case ingredients, nextTime
    }

    enum Place {
        /// A section of the recipe page.
        case page
        /// Beside "For this step" in cook mode.
        case cook
    }

    let parts: RecipeLayoutParts
    let part: Part
    let place: Place
    /// False for a touch that turned the page, so a swipe that starts on Show ingredients doesn't also change the layout.
    var allowsTap: @MainActor () -> Bool = { true }

    @Environment(\.recipeLayoutSetting) private var setting

    var body: some View {
        switch part {
        case .ingredients:
            if parts.ingredientsHidden {
                ingredientsHidden
            } else if !parts.miseEnPlace.isEmpty {
                // Plain lines: the steps' own rows are what a cook checks off, and those checks start timers.
                section("Mise en place", lines: parts.miseEnPlace, role: .uiLabel, identifier: "recipeLayout.miseEnPlaceList")
            }
        case .nextTime:
            if !parts.nextTimeNotes.isEmpty {
                section("Next time", lines: parts.nextTimeNotes, role: .bodyNote, identifier: "recipeLayout.nextTimeList")
            }
        }
    }

    private func section(_ title: String, lines: [String], role: KitchenTypeRole, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch place {
            case .page:
                KitchenSectionHeader(title: title, titleScale: setting.typeScale)
            case .cook:
                Text(title)
                    .font(KitchenTypeRole.meta.font(scaledBy: setting.typeScale).weight(.semibold))
                    .foregroundStyle(KitchenTableTheme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 8) {
                // Two cooks can leave the same note, so a line is known by its place.
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(role.font(scaledBy: setting.typeScale))
                        .foregroundStyle(KitchenTableTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private var ingredientsHidden: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(RecipeLayoutParts.ingredientsHiddenMessage)
                .font(KitchenTableTheme.bodyNote)
                .foregroundStyle(KitchenTableTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("recipeLayout.ingredientsHidden")
            Button("Show ingredients") {
                guard allowsTap() else { return }
                setting.choose(setting.layout.showingIngredients)
            }
            .font(KitchenTableTheme.control)
            .foregroundStyle(KitchenTableTheme.brass)
            .buttonStyle(.plain)
            .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
            .accessibilityIdentifier("recipeLayout.showIngredients")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
