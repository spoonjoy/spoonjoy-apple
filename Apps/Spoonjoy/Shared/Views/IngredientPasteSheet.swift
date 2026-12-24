import Foundation
import SpoonjoyCore
import OuroHX
import SwiftUI

/// Paste a block of ingredient text, review the parsed rows (quantity, unit, name), edit them, then add them to a step.
struct IngredientPasteSheet: View {
    let stepNumber: Int
    let makeLocalID: () -> String
    let onAdd: ([RecipeEditorIngredientDraft]) -> Void
    let onCancel: () -> Void

    @OuroKeptState private var text = ""
    @OuroKeptState private var rows: [RecipeEditorIngredientDraft] = []

    var body: some View {
        NavigationStack {
            Form {
                Section("Step \(stepNumber) ingredient text") {
                    TextEditor(text: $text)
                        .ouroKeepsFocus()
                        .frame(minHeight: 110)
                        .accessibilityIdentifier("editor.paste.text")
                        .onChange(of: text) { _, newValue in
                            rows = RecipeEditorIngredientDraft.pasted(newValue, makeID: makeLocalID)
                        }
                    Text("One ingredient per line, like 2 cups rice.")
                        .font(KitchenTableTheme.meta)
                        .foregroundStyle(KitchenTableTheme.ink2)
                }

                Section("Preview") {
                    if rows.isEmpty {
                        Text("Parsed ingredients appear here.")
                            .foregroundStyle(KitchenTableTheme.ink2)
                    }
                    ForEach($rows) { $row in
                        let number = (rows.firstIndex { $0.id == row.id } ?? 0) + 1
                        HStack {
                            TextField("Quantity", value: $row.quantity, format: .number.precision(.fractionLength(0...3)))
                                .ouroKeepsFocus("\(row.id).quantity")
                                .frame(width: 56)
                                .accessibilityIdentifier("editor.paste.row.\(number).quantity")
                            TextField("Unit", text: unitBinding($row.unit))
                                .ouroKeepsFocus("\(row.id).unit")
                                .frame(width: 64)
                                .accessibilityIdentifier("editor.paste.row.\(number).unit")
                            TextField("Ingredient", text: $row.name)
                                .ouroKeepsFocus("\(row.id).name")
                                .accessibilityIdentifier("editor.paste.row.\(number).name")
                            Button(role: .destructive) {
                                rows.removeAll { $0.id == row.id }
                            } label: {
                                Label("Remove Row", systemImage: "minus.circle")
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .navigationTitle("Paste")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                        .accessibilityIdentifier("editor.paste.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(rows.count == 1 ? "Add 1 Ingredient" : "Add \(rows.count) Ingredients") {
                        onAdd(RecipeEditorIngredientDraft.addable(rows))
                    }
                    .disabled(rows.isEmpty)
                    .accessibilityIdentifier("editor.paste.add")
                }
            }
        }
    }

    private func unitBinding(_ unit: Binding<String?>) -> Binding<String> {
        Binding(get: { unit.wrappedValue ?? "" }, set: { unit.wrappedValue = $0.isEmpty ? nil : $0 })
    }
}
