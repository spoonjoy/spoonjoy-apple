import OuroHX
import SpoonjoyCore
import SwiftUI

struct ReceiptListView<FailureBanner: View>: View {
    let sections: [ShoppingPresentationSection]
    let pendingItemIDs: Set<String>
    let setChecked: (ShoppingListItem, Bool) -> Void
    let deleteItem: (ShoppingListItem) -> Void
    /// The items whose change failed. A banner opens above its row, where the row just was, so it is on screen even
    /// when the row is the last one showing.
    let failedItemIDs: Set<String>
    let failureBanner: (String) -> FailureBanner
    /// The list's measured content height. The page scrolls the list, so the list is as tall as its rows and never
    /// scrolls inside itself, where its last rows sat under the dock out of the page's reach. Until the first layout
    /// reports a height, `estimatedHeight` stands in.
    @State private var contentHeight: CGFloat?

    init(
        sections: [ShoppingPresentationSection],
        pendingItemIDs: Set<String> = [],
        setChecked: @escaping (ShoppingListItem, Bool) -> Void,
        deleteItem: @escaping (ShoppingListItem) -> Void = { _ in },
        failedItemIDs: Set<String> = [],
        @ViewBuilder failureBanner: @escaping (String) -> FailureBanner
    ) {
        self.sections = sections
        self.pendingItemIDs = pendingItemIDs
        self.setChecked = setChecked
        self.deleteItem = deleteItem
        self.failedItemIDs = failedItemIDs
        self.failureBanner = failureBanner
    }

    var body: some View {
        List {
            ForEach(sections, id: \.id) { section in
                Section {
                    ForEach(section.items) { presentationItem in
                        let item = presentationItem.item
                        if failedItemIDs.contains(item.id) {
                            failureBanner(item.id)
                                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                                .listRowSeparator(.hidden)
                                .listRowBackground(KitchenTableTheme.page)
                        }
                        Toggle(isOn: checkedBinding(for: item)) {
                            ShoppingReceiptRow(
                                item: presentationItem,
                                isPending: pendingItemIDs.contains(item.id)
                            )
                        }
                        .toggleStyle(.largeCheck)
                        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                        .listRowSeparator(.hidden)
                        .listRowBackground(KitchenTableTheme.page)
                        .accessibilityHint(item.isEffectivelyChecked ? "Double tap to move this item back to Need." : "Double tap to move this item to Basket.")
                        .accessibilityIdentifier(pendingItemIDs.contains(item.id)
                            ? "shopping.item.\(item.id).pending"
                            : "shopping.item.\(item.id)")
                        .disabled(pendingItemIDs.contains(item.id))
                        .modifier(ReceiptDeleteSwipeModifier {
                            deleteItem(item)
                        })
                        .contextMenu {
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                deleteItem(item)
                            }
                        }
                    }
                } header: {
                    // The aisle in the serif with how many are in it, in place of an all-caps kicker.
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(section.title)
                            .font(KitchenTableTheme.indexTitle)
                            .foregroundStyle(KitchenTableTheme.ink)
                        Text("\(section.items.count)")
                            .font(KitchenTableTheme.meta.monospacedDigit())
                            .foregroundStyle(KitchenTableTheme.ink2)
                    }
                    .textCase(nil)
                    .padding(.top, 12)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(section.title), \(section.items.count) \(section.items.count == 1 ? "item" : "items")")
                    .accessibilityAddTraits(.isHeader)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListHeaderHeight, 28)
        .contentMargins(.top, 0, for: .scrollContent)
#if os(iOS)
        .listSectionSpacing(0)
#endif
        .background(KitchenTableTheme.page)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
        } action: { _, height in
            contentHeight = height
        }
        .scrollDisabled(contentHeight != nil)
        .frame(minHeight: receiptListHeight)
    }

    private func checkedBinding(for item: ShoppingListItem) -> Binding<Bool> {
        Binding(
            get: { item.isEffectivelyChecked },
            set: { checked in
                setChecked(item, checked)
                AccessibilityNotification.Announcement(
                    checked ? "Moved \(item.name) to Basket." : "Moved \(item.name) to Need."
                ).post()
            }
        )
    }

    /// A fixed guess per row and header cut off the last row once the aisle headers grew, and a 680 pt cap left a
    /// long list scrolling inside the page, so the height is the list's own layout, uncapped.
    private var receiptListHeight: CGFloat {
        max(contentHeight ?? estimatedHeight, 260)
    }

    private var estimatedHeight: CGFloat {
        let rowCount = sections.reduce(0) { $0 + $1.items.count }
        return CGFloat(rowCount * 52 + sections.count * 50 + 28)
    }

}

private struct ShoppingReceiptRow: View {
    let item: ShoppingPresentationItem
    let isPending: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The units picked in the list's menu, on a recipe or in cook mode, kept on the device.
    @AppStorage(UnitSystem.storageKey) private var unitSystem: UnitSystem = .original

    /// The amount in the cook's units, counted things rounded up to whole ones.
    private var quantityText: String {
        item.item.displayQuantity(in: unitSystem)
    }

    var body: some View {
        // No aisle icon per row: the aisle heading above already says where it is.
        HStack(alignment: .center, spacing: 12) {
            // One line per item, as on the web list: name leading, amount trailing. At accessibility text
            // sizes the amount drops under the name so neither is squeezed.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    nameText
                    detailLine
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    nameText
                    if item.item.isEffectivelyChecked {
                        Text("already in basket")
                            .font(KitchenTableTheme.uiLabel)
                            .foregroundStyle(KitchenTableTheme.ink2)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !quantityText.isEmpty {
                    Text(quantityText)
                        .font(KitchenTableTheme.bodyNote.monospacedDigit())
                        .foregroundStyle(KitchenTableTheme.ink2)
                        .lineLimit(1)
                }
            }

            if isPending {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Saving \(item.item.name)")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText(for: item.item))
    }

    private var nameText: some View {
        Text(item.item.name)
            .font(KitchenTableTheme.instructionBody)
            .foregroundStyle(item.item.isEffectivelyChecked ? KitchenTableTheme.ink2 : KitchenTableTheme.ink)
            .strikethrough(item.item.isEffectivelyChecked, color: KitchenTableTheme.ink2)
            // At the accessibility sizes a long name wraps in full instead of truncating.
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var detailLine: some View {
        HStack(spacing: 8) {
            if !quantityText.isEmpty {
                Text(quantityText)
            }
            if item.item.isEffectivelyChecked {
                Text("already in basket")
            }
        }
        .font(KitchenTableTheme.uiLabel)
        .foregroundStyle(KitchenTableTheme.ink2)
        .lineLimit(1)
    }

    private func accessibilityText(for item: ShoppingListItem) -> String {
        let quantity = quantityText.isEmpty ? "" : ", \(quantityText)"
        let basket = item.isEffectivelyChecked ? ", already in basket" : ""
        return "\(item.name)\(quantity)\(basket)"
    }
}

private struct ReceiptDeleteSwipeModifier: ViewModifier {
    let delete: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
#if os(iOS)
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive, action: delete) {
                    Label("Remove", systemImage: "trash")
                }
            }
#else
        content
#endif
    }
}

struct LargeCheckToggleStyle: ToggleStyle {
    private static let minimumCheckTarget: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                KitchenCheckMark(isChecked: configuration.isOn)
                    .frame(width: Self.minimumCheckTarget, height: Self.minimumCheckTarget)

                configuration.label
            }
            .frame(minHeight: Self.minimumCheckTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(OuroCheckboxPressStyle())
        .kitchenHaptic(.ingredientChecked, trigger: configuration.isOn)
        .accessibilityValue(configuration.isOn ? "checked" : "unchecked")
    }
}

extension ToggleStyle where Self == LargeCheckToggleStyle {
    static var largeCheck: LargeCheckToggleStyle {
        LargeCheckToggleStyle()
    }
}
