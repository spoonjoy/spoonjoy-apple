import Foundation
import Testing

/// Native's ingredient rows, checks and section headers take web's look (parity 1.2, Task 8): a serif name with its
/// aisle in muted serif under it and the amount on the right, a brass check with a bone tick, and one section header
/// (eyebrow, Fraunces title with tracked meta at the trailing edge, a full-width rule under it). These read the
/// views' source, as the repo's other view contracts do, because SwiftUI views can't be built in this test target.
@Suite("Kitchen components match web")
struct KitchenComponentParityTests {
    static let views = "Apps/Spoonjoy/Shared/Views"
    static let components = "Apps/Spoonjoy/Shared/Components"

    /// Web's checklist box is Ouro's `Checkbox` box in the cookbook theme (`--primary: var(--sj-brass)`): a squircle that
    /// fills with brass, then draws its tick along its path. Native draws the same box, OuroHX's `OuroCheckboxMark`,
    /// which takes its brass and paper from the cookbook theme and its motion from core's tokens, never an SF Symbol swap.
    @Test("a checked ingredient is Ouro's brass box with a drawn tick, on every checklist")
    func testCheckedIngredientUsesBrass() throws {
        let mark = try Self.source("\(Self.components)/KitchenCheckMark.swift")
        #expect(mark.contains("OuroCheckboxMark(isOn: isChecked)"))
        #expect(!mark.contains("Image(systemName:"), "The box is drawn, not an SF Symbol.")
        #expect(!mark.contains("circle"), "The box is a squircle, as web's is.")
        #expect(!mark.contains("herb"), "Herb is for cooked and finished, not a checked ingredient.")
        #expect(!mark.contains(".opacity("), "The mark takes the theme's colours as they are.")

        let rows = [
            try Self.declaration("struct RecipeSpreadIngredientRow", in: "\(Self.views)/RecipeDetailView.swift"),
            try Self.declaration("struct RecipeStepChecklistRow", in: "\(Self.views)/RecipeDetailView.swift"),
            try Self.declaration("struct CookIngredientCheckStyle", in: "\(Self.views)/CookModeComponents.swift"),
            // Web's checked shopping row is the same brass box (`--primary: var(--sj-brass)`).
            try Self.declaration("struct LargeCheckToggleStyle", in: "\(Self.components)/ReceiptListView.swift"),
        ]
        for row in rows {
            #expect(row.contains("KitchenCheckMark("), "\(row.prefix(60))")
            // The box presses in under the finger, as web's does; the row itself stays still.
            #expect(row.contains(".buttonStyle(OuroCheckboxPressStyle())"), "\(row.prefix(60))")
            #expect(!row.contains("symbolEffect"), "\(row.prefix(60)) animates a symbol, not the box")
            #expect(!row.contains("KitchenTableTheme.herb"), "\(row.prefix(60))")
            #expect(!row.contains("checkmark.circle.fill"), "\(row.prefix(60)) draws its own check")
        }
    }

    @Test("ingredient rows are serif name, muted serif aisle in sentence case and the amount on the right, with no cart")
    func ingredientRowsMatchWeb() throws {
        let stepRow = try Self.declaration("struct RecipeStepChecklistRow", in: "\(Self.views)/RecipeDetailView.swift")
        #expect(!stepRow.contains("systemImage"), "No icon per row.")
        #expect(!stepRow.contains(".textCase(.uppercase)"), "The aisle is in sentence case.")
        #expect(stepRow.contains("KitchenIngredientText("))

        let spreadRow = try Self.declaration("struct RecipeSpreadIngredientRow", in: "\(Self.views)/RecipeDetailView.swift")
        #expect(spreadRow.contains("KitchenIngredientText("))
        let cookLabel = try Self.declaration("struct CookModeIngredientChecklistLabel", in: "\(Self.views)/CookModeView.swift")
        #expect(cookLabel.contains("KitchenIngredientText("))

        let text = try Self.source("\(Self.components)/KitchenIngredientText.swift")
        #expect(text.contains(".font(KitchenTypeRole.bodyNote.font(scaledBy: layoutSetting.typeScale))"), "The name is serif, and grows with Larger text.")
        #expect(text.contains(".font(KitchenTableTheme.ingredientNote)"), "The aisle is muted serif.")
        #expect(text.contains(".foregroundStyle(KitchenTableTheme.ink2)"))
        #expect(!text.contains(".textCase(") && !text.contains(".uppercased()"))
        #expect(!text.contains(".opacity("))

        let detail = try Self.source("\(Self.views)/RecipeDetailView.swift")
        #expect(!detail.contains(#"systemImage: "cart","#), "The cart icon on every row is gone.")
    }

    @Test("Add to list stays on every ingredient row, by context menu and by the same accessibility action")
    func addToListStaysOnTheRow() throws {
        let detail = try Self.source("\(Self.views)/RecipeDetailView.swift")
        let modifier = try Self.source("\(Self.components)/KitchenIngredientAddToList.swift")
        #expect(modifier.contains(".contextMenu {"))
        #expect(modifier.contains(#"Label("Add to list", systemImage: "cart.badge.plus")"#))
        #expect(modifier.contains(#".accessibilityAction(named: "Add to list", add)"#))
        // Both of the recipe page's ingredient rows carry it, and it adds that one ingredient.
        #expect(detail.components(separatedBy: ".kitchenIngredientAddToList(").count - 1 == 2)
        #expect(detail.contains("func addIngredientToList(_ ingredient: RecipeDetailIngredientRow)"))
        #expect(detail.contains(".addItem("))
        #expect(detail.contains("IngredientAddedCopy.status(name: oneItemNamed, queuedForSync: outcome == .queuedForSync)"))
    }

    @Test("the section header is an eyebrow, a Fraunces title with tracked meta at the trailing edge, and a rule below")
    func testSectionHeaderLayout() throws {
        let header = try Self.source("\(Self.components)/KitchenSectionHeader.swift")
        #expect(header.contains("struct KitchenSectionHeader<Action: View>: View"))
        #expect(header.contains("let eyebrow: String?"))
        #expect(header.contains("let title: String"))
        #expect(header.contains("let meta: String?"))
        #expect(!header.contains(".opacity("))

        // In the body: the eyebrow, then the title and the meta on one line, then the rule under them.
        let body = try #require(header.components(separatedBy: "var body: some View {").last)
        let eyebrow = try #require(body.range(of: ".kitchenEyebrow()"))
        let title = try #require(body.range(of: "titleText"))
        let meta = try #require(body.range(of: "metaText"))
        let action = try #require(body.range(of: "action()"))
        let rule = try #require(body.range(of: ".fill(KitchenTableTheme.lineStrong)"))
        #expect(eyebrow.lowerBound < title.lowerBound, "The eyebrow sits above the title.")
        #expect(title.lowerBound < meta.lowerBound, "The meta follows the title on its line.")
        #expect(meta.lowerBound < action.lowerBound, "A section action sits at the end of the title line, as web's does.")
        #expect(action.lowerBound < rule.lowerBound, "The rule runs under them all.")
        #expect(Self.containsLines(header, ["private var titleText: some View {", "Text(title)", ".font(KitchenTypeRole.sectionTitle.font(scaledBy: titleScale))"]))
        #expect(header.contains(".kitchenEyebrow(KitchenTableTheme.ink2)"), "The meta is tracked like web's.")
        #expect(header.contains("Spacer(minLength:"), "The meta keeps to the trailing edge.")
        #expect(header.contains(".frame(maxWidth: .infinity, minHeight: 1, maxHeight: 1)"))
        // VoiceOver hears one header: the title as its label and the meta as its value. The eyebrow is a kicker.
        #expect(Self.containsLines(header, [".accessibilityAddTraits(.isHeader)", #".accessibilityValue(meta ?? "")"#]))
        let metaText = try #require(header.components(separatedBy: "private var metaText: some View {").last)
        #expect(metaText.contains(".accessibilityHidden(true)"))
        #expect(Self.containsLines(header, [".kitchenEyebrow()", ".accessibilityHidden(true)"]))

        let section = try Self.declaration("struct KitchenTableSection", in: "Apps/Spoonjoy/Shared/Design/KitchenTableTheme.swift")
        #expect(section.contains("KitchenSectionHeader(eyebrow: eyebrow, title: title, meta: meta)"))
        // With no subtitle, the accessory (Kitchen's "See all") rides in the header, not on a row of its own.
        #expect(section.contains("KitchenSectionHeader(eyebrow: eyebrow, title: title, meta: meta, action: accessory)"))
        let kitchenSection = try Self.declaration("struct RecipeIndex: View", in: "\(Self.views)/KitchenView.swift")
        #expect(kitchenSection.contains(#"KitchenTableSection(title: "Your recipes", meta: summary)"#))
        #expect(kitchenSection.contains("} accessory: {"))
        #expect(!kitchenSection.contains("subtitle:"), "Kitchen has no subtitle, so See all sits in the header.")

        // Every section uses it; these take web's eyebrow and meta.
        let cookingNow = try Self.source("\(Self.views)/CookingNowViews.swift")
        #expect(cookingNow.contains(#"KitchenTableSection(eyebrow: "On the stove", title: "Cooking now", meta: meta)"#))
        #expect(detail(contains: #"KitchenTableSection(eyebrow: "Cook mode", title: "Steps", meta: showsStepAmounts ? "Tap ingredients as you go" : nil)"#))
        let cookbooks = try Self.source("\(Self.views)/CookbooksView.swift")
        #expect(cookbooks.contains(#"KitchenTableSection(title: "Cookbook Shelf", meta:"#))
        let profile = try Self.source("\(Self.views)/ProfileView.swift")
        for title in ["Recipes", "Cookbooks", "Cooked"] {
            #expect(profile.contains(#"KitchenTableSection(title: "\#(title)", meta:"#), "\(title)")
        }
    }

    @Test("a long chef handle breaks between its words: two lines then a middle cut, or at the accessibility sizes whole words that scale")
    func longHandleBreaksAtWords() throws {
        let header = try Self.declaration("struct KitchenTableHeader", in: "Apps/Spoonjoy/Shared/Design/KitchenTableTheme.swift")
        #expect(header.contains("let titleIsHandle: Bool"))
        #expect(header.contains("WholeWordText(title, isHandle: titleIsHandle)"))
        #expect(header.contains("WholeWordText(line: subtitle)"), "A subtitle's byline handle never breaks mid-word.")
        let wholeWords = try Self.declaration("struct WholeWordText", in: "Apps/Spoonjoy/Shared/Design/KitchenTableTheme.swift")
        #expect(wholeWords.contains("plainText = ChefHandle.breakingAtWords(text)"), "Below the accessibility sizes the handle is plain text.")
        #expect(wholeWords.contains("words = ChefHandle.words(text)"), "At the accessibility sizes it wraps whole words.")
        #expect(wholeWords.contains(".minimumScaleFactor(minimumScaleFactor)"), "A word too wide for its line scales down whole.")
        #expect(!wholeWords.contains("truncationMode"))
        // VoiceOver reads the whole handle, not the break points or the ellipsis.
        #expect(header.contains(".accessibilityLabel(titleIsHandle ? \"@\\(title)\" : title)"))
        #expect(!header.contains("minimumScaleFactor"), "Below the accessibility sizes the handle keeps the title size.")
        #expect(header.contains(".lineLimit(titleIsHandle ? 2 : nil)"), "A title that is not a handle wraps in full.")
        #expect(header.contains(".truncationMode(.middle)"), "Past two lines the handle keeps its start and end.")

        let profile = try Self.source("\(Self.views)/ProfileView.swift")
        #expect(Self.containsLines(profile, ["title: viewModel.header.username,", "subtitle: viewModel.header.joinedLabel,", "titleFont: KitchenTableTheme.recipeTitle,", "titleIsHandle: true"]), "The handle is set at web's title size, not display size.")
        #expect(!profile.contains("title: \"@\\(viewModel.header.username)\""))
    }

    /// Web's chef page lists cookbooks as Ouro `Item` rows whose media is the first recipe photo in the book, or the
    /// title's `Cover` when none has one (`app/routes/users.$identifier.tsx`), not as cards.
    @Test("a chef's cookbook row shows the book's first recipe photo, as web's chef page does")
    func chefCookbookRowShowsItsPhoto() throws {
        let shelf = try Self.declaration("struct ProfileCookbookShelf", in: "\(Self.views)/ProfileView.swift")
        #expect(Self.containsLines(shelf, [
            "if let coverImageURL = cookbook.coverImageURL {",
            #"RecipeCoverImage(url: coverImageURL, title: cookbook.title, subtitle: "Cover", showsFallbackLabel: false)"#,
            "} else {",
            "RecipeInitialTile(title: cookbook.title)",
        ]))
        #expect(shelf.contains("openRoute(cookbook.openRoute)"), "The whole row still opens the cookbook.")
        #expect(!shelf.contains("OuroCard("), "Web's chef page draws rows, not cards.")
    }

    @Test("photographs take the photo radius and a lifted cover takes web's soft shadow")
    func photosAndCoversTakeTheirTokens() throws {
        let cover = try Self.source("\(Self.components)/RecipeCoverImage.swift")
        #expect(cover.contains(".kitchenLiftShadow()"))
        #expect(!cover.contains(".shadow(color:"))
        let plate = try Self.declaration("struct CookingNowPlate", in: "\(Self.views)/CookingNowViews.swift")
        #expect(plate.contains("RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.photo"))
        #expect(!plate.contains("cornerRadius: 14"))
        let spread = try Self.source("\(Self.views)/RecipeDetailView.swift")
        #expect(Self.containsLines(spread, [".frame(height: CGFloat(BookSpreadLayout.coverHeight(pageWidth: Double(pageWidth))))", ".clipShape(RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.photo, style: .continuous))"]))
    }

    @Test("recipe titles and chef bylines wrap like web's instead of ending in an ellipsis")
    func titlesAndBylinesWrap() throws {
        // The Live journeys' truncation audit caught both with CI's long QA handles and recipe titles.
        let row = try Self.declaration("struct RecipeIndexRow: View", in: "\(Self.components)/RecipeIndexRow.swift")
        #expect(row.contains("Text(content.title)"))
        #expect(!row.contains(".lineLimit("), "An index row's title and detail wrap in full at every text size.")

        let object = try Self.declaration("struct KitchenTableObjectRow", in: "Apps/Spoonjoy/Shared/Design/KitchenTableTheme.swift")
        #expect(!object.contains(".lineLimit("), "The rows on Cookbooks, Profile and Search wrap too (#250).")

        let meta = try Self.source("\(Self.views)/RecipeDetailView.swift")
        // The byline under the title carries the chef, as web's does; the meta row no longer repeats them.
        #expect(meta.contains(#"WholeWordText(line: chef.displayName, lead: "By", leadColor: KitchenTableTheme.ink2)"#), "A byline's handle never breaks inside a word.")
        #expect(meta.contains(#".accessibilityLabel("By \(chef.displayName)")"#))
        #expect(!Self.containsLines(meta, [#"Text("by \(viewModel.recipe.chef.username)")"#, ".lineLimit(1)"]))
        #expect(meta.contains("AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))"), "A wrapped byline hangs from the meta line's baseline.")

        let kitchen = try Self.source("\(Self.views)/KitchenView.swift")
        #expect(kitchen.contains(#""by \(recipe.chef.username)""#))
        let lead = try Self.declaration("struct RecipeLead", in: "\(Self.views)/KitchenView.swift")
        #expect(lead.contains("WholeWordText(line: meta)"), "The lead's byline breaks between words, never inside the handle.")
        let identity = try Self.declaration("struct KitchenIdentityLine", in: "\(Self.views)/KitchenView.swift")
        #expect(identity.contains("WholeWordText(chef.username, isHandle: true)"), "The identity line's handle never breaks mid-word.")
        #expect(!identity.contains(".lineLimit("))
    }

    // MARK: - Source

    private func detail(contains text: String) -> Bool {
        (try? Self.source("\(Self.views)/RecipeDetailView.swift").contains(text)) ?? false
    }

    static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// True when `expected` appear as consecutive lines of `text`, ignoring indentation.
    static func containsLines(_ text: String, _ expected: [String]) -> Bool {
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !expected.isEmpty, lines.count >= expected.count else { return false }
        return (0...(lines.count - expected.count)).contains { Array(lines[$0..<($0 + expected.count)]) == expected }
    }

    @Test("step names dress as on web: ink in cook mode, ink-soft STEP eyebrow, Fraunces names in the spread's Method")
    func stepNamesMatchWeb() throws {
        // Web: `RecipeCookView.tsx` sets the step name in `--sj-ink`, `StepCard.tsx` the "STEP 1" eyebrow in `--sj-ink-soft`.
        let heading = try Self.member("private func stepHeading(", in: "\(Self.views)/CookModeView.swift")
        #expect(heading.contains(".foregroundStyle(KitchenTableTheme.ink)"))
        #expect(!heading.contains("KitchenTableTheme.brass"))
        let eyebrow = try Self.member("private func stepEyebrow(", in: "\(Self.views)/RecipeDetailView.swift")
        #expect(eyebrow.contains(".kitchenEyebrow(KitchenTableTheme.ink2)"))
        let spreadStep = try Self.member("private func spreadMethodStepText(", in: "\(Self.views)/RecipeDetailView.swift")
        #expect(spreadStep.contains("KitchenTypeRole.stepTitle.font(scaledBy: layoutSetting.typeScale)"))
        #expect(!spreadStep.contains("KitchenTableTheme.objectTitle"))
    }

    /// A member declared at one level of indentation, up to its closing brace.
    static func member(_ start: String, in path: String) throws -> String {
        let text = try source(path)
        let begin = try #require(text.range(of: start), "\(start) in \(path)")
        let end = text.range(of: "\n    }\n", range: begin.upperBound..<text.endIndex)?.upperBound ?? text.endIndex
        return String(text[begin.lowerBound..<end])
    }

    /// One top-level declaration: from its line to the closing brace at the start of a line.
    static func declaration(_ start: String, in path: String) throws -> String {
        let text = try source(path)
        let begin = try #require(text.range(of: start), "\(start) in \(path)")
        let end = text.range(of: "\n}\n", range: begin.upperBound..<text.endIndex)?.upperBound ?? text.endIndex
        return String(text[begin.lowerBound..<end])
    }
}
