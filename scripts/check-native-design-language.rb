#!/usr/bin/env ruby
# frozen_string_literal: true

require "optparse"
require "digest"
require "pathname"

ROOT = Pathname.new(__dir__).join("..").expand_path
DEFAULT_NATIVE_DOC = ROOT.join("docs/native-design-language.md")
DEFAULT_WEB_DOC = ROOT.join("docs/source/spoonjoy-v2-design-language.md")
EXPECTED_WEB_DESIGN_SHA256 = "b981e48d5254a16aaf8cbd7e77a866ed52a7a0be3bcb5637bdde5d35fcb0f816"
ENV_WEB_DOC = ENV["SPOONJOY_WEB_DESIGN_DOC"]

options = {
  native_doc: DEFAULT_NATIVE_DOC,
  web_doc: ENV_WEB_DOC && !ENV_WEB_DOC.empty? ? ENV_WEB_DOC : DEFAULT_WEB_DOC
}

OptionParser.new do |parser|
  parser.banner = "Usage: ruby scripts/check-native-design-language.rb [options]"
  parser.on("--native-doc PATH", "Native design-language doc to validate") do |path|
    options[:native_doc] = Pathname.new(path).expand_path
  end
  parser.on("--web-design-doc PATH", "Optional source Spoonjoy web design-language doc") do |path|
    options[:web_doc] = path
    options[:web_doc_explicit] = true
  end
end.parse!

options[:native_doc] = Pathname.new(options[:native_doc]).expand_path
options[:web_doc] = Pathname.new(options[:web_doc]).expand_path

def fail_check(message)
  warn "FAIL: #{message}"
  exit 1
end

def display_path(path)
  expanded = Pathname.new(path).expand_path
  if expanded.to_s.start_with?("#{ROOT}/")
    expanded.relative_path_from(ROOT).to_s
  else
    expanded.to_s
  end
end

def assert_file(path)
  fail_check("#{display_path(path)} is missing") unless path.file?
end

def assert_includes(content, phrases, label, path)
  missing = phrases.reject { |phrase| content.include?(phrase) }
  fail_check("#{display_path(path)} missing #{label}: #{missing.join(", ")}") unless missing.empty?
end

native_doc = options.fetch(:native_doc)
assert_file(native_doc)
native_content = native_doc.read

required_headings = [
  "# Spoonjoy Native Apple Design Language",
  "## Source Language",
  "## Invariants To Preserve",
  "## Native Elements That Should Take Over",
  "## SwiftUI Component Translation",
  "## Main Kitchen Navigation",
  "## Anti-Patterns",
  "## Native Design Review Contract",
  "## Native Product Backlog Seeds",
  "## Risk"
]
assert_includes(native_content, required_headings, "required headings", native_doc)

kitchen_table_invariants = [
  "The Kitchen Table",
  "Food leads.",
  "No default cards.",
  "No section cards.",
  "No equal-weight grids",
  "Cookbook hierarchy beats dashboard equality.",
  "Object-specific surfaces.",
  "Rounded corners are semantic.",
  "0 pt",
  "4 pt",
  "8 pt",
  "999 pt",
  "Role-bound color.",
  "Bone",
  "Charcoal",
  "Brass",
  "Tomato",
  "Herb",
  "Photo overlay",
  "Typography has jobs.",
  "Display serif",
  "Body serif",
  "Condensed UI sans",
  "Kitchen-safe interaction.",
  "large targets",
  "high contrast",
  "stable layouts",
  "Dynamic Type",
  "VoiceOver",
  "reduced motion",
  "no tiny clusters"
]
assert_includes(native_content, kitchen_table_invariants, "Kitchen Table invariants", native_doc)

native_takeover_phrases = [
  "`NavigationStack`",
  "`NavigationSplitView`",
  "Native toolbars",
  "`List`",
  "`Section`",
  "`DisclosureGroup`",
  "`swipeActions`",
  "`EditMode`",
  "`sheet`",
  "`confirmationDialog`",
  "`ShareLink`",
  "`.searchable`",
  "Spotlight",
  "App Intents",
  "`Stepper`",
  "`Toggle`",
  "`ProgressView`",
  "`PhotosPicker`"
]
assert_includes(native_content, native_takeover_phrases, "native takeover primitives", native_doc)

surface_contract_phrases = [
  "Kitchen",
  "Recipe Detail",
  "Shopping List",
  "Cook Mode",
  "Search",
  "Capture",
  "Settings",
  "lead food/cookbook/list object",
  "hero/provenance",
  "inline serves control",
  "modal `Save to Cookbook` flow",
  "web-parity `Steps`",
  "per-step `Ingredients`",
  "step-output dependency rows",
  "receipt rows",
  "large check controls",
  "one focused step",
  "persisted progress",
  "native `.searchable` scopes",
  "typed rows",
  "local draft",
  "offline/auth/environment state"
]
assert_includes(native_content, surface_contract_phrases, "native surface contract", native_doc)

kitchen_navigation_phrases = [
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
]
assert_includes(native_content, kitchen_navigation_phrases, "kitchen navigation contract", native_doc)

manifest_contract_phrases = [
  "design-review.json",
  "mobileScreenshot",
  "desktopScreenshot",
  "dynamicType",
  "voiceOverLabels",
  "keyboardNavigation",
  "contrast",
  "kitchenTableHierarchy",
  "observedReduceMotion",
  "LayoutAuditUITests",
  "blockers[]"
]
assert_includes(native_content, manifest_contract_phrases, "design-review manifest schema", native_doc)

anti_patterns = [
  "generic grouped SwiftUI CRUD app",
  "Default cards as decorative containers",
  "Section cards inside page sections",
  "Equal-weight recipe grids",
  "Decorative glass",
  "fake paper",
  "fake leather",
  "ornamental skeuomorphism",
  "custom menu behavior",
  "Rebuilding native sheets"
]
assert_includes(native_content, anti_patterns, "anti-pattern coverage", native_doc)

fail_check("must reference spoonjoy.app, not spoonjoy.com") if native_content.include?("spoonjoy.com")

web_doc = options[:web_doc]
assert_file(web_doc)
actual_web_sha = Digest::SHA256.file(web_doc).hexdigest
unless actual_web_sha == EXPECTED_WEB_DESIGN_SHA256
  fail_check(
    "#{display_path(web_doc)} SHA-256 #{actual_web_sha} does not match expected " \
    "#{EXPECTED_WEB_DESIGN_SHA256}; update #{display_path(native_doc)} and this contract intentionally"
  )
end

web_content = web_doc.read
web_source_markers = [
  "# Spoonjoy Design Language",
  "## Non-Negotiables",
  "Food leads.",
  "No default cards.",
  "No section cards.",
  "No equal-weight grids as the primary experience.",
  "Rounded corners are semantic.",
  "Color is role-bound.",
  "Typography has jobs.",
  "The UI must work in a kitchen."
]
assert_includes(web_content, web_source_markers, "web source design markers", web_doc)

# A place the app and the website both list in their main navigation has the same name on both, so a cook moving
# between them finds the same word. The app differs only where APPLE_NAVIGATION_NAMES says so and why.
APPLE_NAVIGATION_NAMES = {
  # The Recipes tab holds the cook's own recipes, so everyone's public recipes are its Everyone switch.
  "/recipes" => "Everyone"
}.freeze

def kitchen_navigation(content)
  section = content[/^#+ Main Kitchen Navigation\n(.*?)(?=^#+ |\z)/m, 1].to_s
  section.scan(%r{^- `([^`]+)` -> `(/[^`]*)`}).to_h { |name, route| [route, name] }
end

web_navigation = kitchen_navigation(web_content)
native_navigation = kitchen_navigation(native_content)
fail_check("#{display_path(web_doc)} lists no Main Kitchen Navigation") if web_navigation.empty?
renamed = (web_navigation.keys & native_navigation.keys).map do |route|
  next if native_navigation[route] == APPLE_NAVIGATION_NAMES.fetch(route, web_navigation[route])

  "#{route} is `#{native_navigation[route]}` here but `#{web_navigation[route]}` on the web"
end.compact
unless renamed.empty?
  fail_check("#{display_path(native_doc)} Main Kitchen Navigation must name each place as the web does:\n#{renamed.join("\n")}")
end

# The compact shell is a TabView whose tabs each own a NavigationStack, with Search as the system search tab
# and a tab bar that minimizes on scroll. The tab bar marks the selected tab in brass: iOS draws unselected
# tabs near-black, so a charcoal (action) tint makes the selected tab indistinguishable from the others.
shell_source = ROOT.join("Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift")
assert_file(shell_source)
tab_shell = shell_source.read[/private var compactTabShellContent: some View \{.*?\n    \}\n/m].to_s
fail_check("#{display_path(shell_source)} compactTabShellContent must be a TabView(selection:)") unless tab_shell.include?("TabView(selection: compactTabSelection)")
fail_check("#{display_path(shell_source)} compact tabs must use the Tab API, not .tabItem") if tab_shell.include?(".tabItem") || !tab_shell.include?("Tab(\"Kitchen\"")
fail_check("#{display_path(shell_source)} compact Search must be Tab(..., role: .search)") unless tab_shell.include?("role: .search")
fail_check("#{display_path(shell_source)} compact tab bar must use .tabBarMinimizeBehavior(.onScrollDown)") unless tab_shell.include?(".tabBarMinimizeBehavior(.onScrollDown)")
# The TabView carries .tabViewSearchActivation so iOS draws Search as a separate circle and opens it as the
# bottom search field. The .searchable itself sits on the Search tab's NavigationStack only: attached to the
# TabView, iOS also drew a "Search Spoonjoy" field over every other tab, including the shopping list.
tab_stack = shell_source.read[/@ViewBuilder private func compactTabStack\(for tab: CompactTab\) -> some View \{.*?\n    \}\n/m].to_s
# A capture run that asks for an unfocused search page, and a Search tab that already holds a query (from a link or
# Siri's Search Spoonjoy, so it shows those results), keep the system default through SearchTabActivation; selecting an
# empty Search tab always gets .searchTabSelection.
search_activation = shell_source.read[/private struct SearchTabActivation: ViewModifier \{.*?\n\}\n/m].to_s
uses_search_activation = tab_shell.include?(".tabViewSearchActivation(.searchTabSelection)") ||
  (tab_shell.include?(".modifier(SearchTabActivation(focusesOnSelection: shouldAutoFocusSearchField && !(searchTabSelectedHoldingQuery ?? searchTabHoldsQuery)))") &&
    search_activation.include?("content.tabViewSearchActivation(focusesOnSelection ? .searchTabSelection : .automatic)"))
fail_check("#{display_path(shell_source)} compact TabView must use .tabViewSearchActivation(.searchTabSelection)") unless uses_search_activation
# The capture-only switch must not reach a Release build: outside DEBUG the gate returns true unconditionally,
# and the screenshot environment key is read only inside the DEBUG branch.
if !tab_shell.include?(".tabViewSearchActivation(.searchTabSelection)")
  focus_gate = shell_source.read[/private var shouldAutoFocusSearchField: Bool \{\n(.*?)\n    \}\n/m, 1].to_s
  debug_branch, release_branch = focus_gate.split(/^#else$/, 2)
  release_branch = release_branch.to_s.sub(/\n#endif\s*\z/, "")
  fail_check("#{display_path(shell_source)} shouldAutoFocusSearchField must be #if DEBUG ... #else return true #endif") unless
    debug_branch.to_s.start_with?("#if DEBUG\n") && focus_gate.rstrip.end_with?("#endif") && release_branch.strip == "return true"
  fail_check("#{display_path(shell_source)} the screenshot search-focus key must be read only in the DEBUG branch") if
    release_branch.include?("screenshotDisableSearchFocusEnvironmentKey") || !debug_branch.to_s.include?("screenshotDisableSearchFocusEnvironmentKey")
end
fail_check("#{display_path(shell_source)} compact .searchable must sit on the Search tab's stack only, not on the TabView") if tab_shell.include?(".searchable(") || !tab_stack.include?("if tab == .search") || !tab_stack.include?(".searchable(text: searchText")
fail_check("#{display_path(shell_source)} compact TabView must use .tint(KitchenTableTheme.brass) so the selected tab is visible") unless tab_shell.match?(/^        \.tint\(KitchenTableTheme\.brass\)$/)
fail_check("#{display_path(shell_source)} each compact tab must own a NavigationStack(path:)") unless shell_source.read.include?("NavigationStack(path: compactPath(for: tab))")

# Every corner is a squircle, capsules included (Ari, 2026-11-20: "ABSOLUTELY NO ROUNDED CORNERS / squircle ONLY …
# absolutely NO regressions"). SwiftUI's Capsule, RoundedRectangle, UnevenRoundedRectangle and .rect(cornerRadius:)
# default to circular corners, so each call names style: .continuous, read across lines to its closing parenthesis.
# .cornerRadius(_:) can't be continuous, and style: .circular and the .capsule shorthand are circular by name.
# True circles stay round, as in Ouro's base: Circle(), and a spinner's .progressViewStyle(.circular).
def balanced_arguments(text, open_index)
  depth = 0
  text[open_index..].each_char.with_index do |char, offset|
    depth += 1 if char == "("
    depth -= 1 if char == ")"
    return text[open_index, offset + 1] if depth.zero?
  end
  text[open_index..]
end

def circular_corners(path)
  text = path.read
  code = text.gsub(%r{^[ \t]*//.*$}) { |comment| " " * comment.length }
  found = []
  code.scan(/\b(Capsule|RoundedRectangle|UnevenRoundedRectangle)\(|\.rect\((?=\w*[Rr]adius:)/) do
    match = Regexp.last_match
    arguments = balanced_arguments(code, match.end(0) - 1)
    next if arguments.include?("style: .continuous")

    found << [code[0...match.begin(0)].count("\n") + 1, "#{match[1] || ".rect"}#{arguments.gsub(/\s+/, " ")}"]
  end
  code.each_line.with_index(1) do |line, number|
    found << [number, ".cornerRadius("] if line.include?(".cornerRadius(")
    found << [number, "style: .circular"] if line.match?(/style:\s*\.circular/)
    found << [number, ".capsule"] if line.match?(/(?<![\w.])\.capsule\b(?!\(style: \.continuous)/)
  end
  found.sort.map { |number, what| "#{display_path(path)}:#{number}: #{what}" }
end

corner_sources = Dir.glob(ROOT.join("{Apps,Sources}/**/*.swift").to_s).sort.map { |file| Pathname.new(file) }
fail_check("found only #{corner_sources.count} Swift sources under Apps and Sources") if corner_sources.count < 50
circular = corner_sources.flat_map { |path| circular_corners(path) }
unless circular.empty?
  fail_check("circular corners; every corner is a squircle, so name style: .continuous:\n#{circular.join("\n")}")
end

puts "native design language contract ok"
