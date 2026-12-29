# frozen_string_literal: true

# Run: ruby scripts/test/changelog_test.rb
require "json"
require "minitest/autorun"
require "open3"
require "tmpdir"
require "yaml"
require_relative "../lib/changelog"

class ChangelogTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def fragment(dir, name, meta, body = "The pale button glowed amber at last.")
    File.write(File.join(dir, name), "---\n#{meta}\n---\n#{body}\n")
  end

  def errors_for(meta, body = "A tale.", name: "a-tale.md")
    Dir.mktmpdir do |dir|
      fragment(dir, name, meta, body)
      Changelog.load(dir).last
    end
  end

  def test_checked_in_fragments_are_valid
    fragments, errors = Changelog.load(File.join(ROOT, "changes"))
    assert_equal [], errors
    # Right after a version bump archives the old version, changes/ holds no fragments; that is valid.
    assert_kind_of Array, fragments
  end

  # Ouro Current writes this fragment into its Ouro UI update pull requests (.github/ouro-current.json), so the
  # Changelog fragment check passes without a label. It must stay valid with the longest release names it fills in.
  def test_the_fragment_ouro_current_writes_is_valid
    rules = JSON.parse(File.read(File.join(ROOT, ".github/ouro-current.json")))
    assert_equal "changes/ouro-ui.md", rules.dig("changelog", "path")
    text = rules.dig("changelog", "text").gsub("{releases}", "Ouro UI core v10.20.30, Ouro UI for Apple v10.20.30 and Ouro UI v10.20.30")
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "ouro-ui.md"), text)
      fragments, errors = Changelog.load(dir)
      assert_equal [], errors
      assert_equal 1, fragments.length
    end
  end

  def test_a_tale_needs_one_plain_testflight_line
    assert_equal ["a-tale.md: testflight needs one plain line saying what changed"], errors_for("order: 1")
    assert_match(/at most 160/, errors_for("testflight: #{'x' * 161}").first)
    assert_match(/testflight is plain text/, errors_for("testflight: '**Bold** claim'").first)
  end

  def test_the_body_is_plain_text_for_the_app_store
    { "# Heading" => "heading", "Some **bold**" => "bold", "Run `x`" => "backtick", "See [it](https://x)" => "link",
      "- item" => "list marker", "<b>hi</b>" => "HTML" }.each do |body, what|
      assert_match(/#{what}/, errors_for("testflight: ok", body).join, body)
    end
    assert_equal [], errors_for("testflight: ok", "• A bullet is fine.\n• So is a second.")
  end

  def test_front_matter_is_checked
    assert_match(/unknown front matter colour/, errors_for("testflight: ok\ncolour: red").join)
    assert_match(/platforms must list/, errors_for("testflight: ok\nplatforms: [watch]").join)
    assert_match(/order must be a whole number/, errors_for("testflight: ok\norder: soon").join)
    assert_match(/kind is "saga"/, errors_for("testflight: ok\nkind: saga").join)
    assert_match(/a prologue has no testflight line/, errors_for("testflight: ok\nkind: prologue").join)
    assert_match(/name it like/, errors_for("testflight: ok", name: "Big_Change.md").join)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "bare.md"), "No front matter here.\n")
      assert_match(/start with a --- front matter block/, Changelog.load(dir).last.join)
    end
  end

  # Front matter is read literally, so a PR number or a colon in the TestFlight line is never cut short.
  def test_front_matter_is_read_literally
    Dir.mktmpdir do |dir|
      fragment(dir, "hash.md", "testflight: Fixes the crash in the #270 flow: shopping stays checked\nplatforms: ios, mac", "Fixed.")
      fragment(dir, "quoted.md", "testflight: \"Quoted: still fine\"\nplatforms: [mac]\norder: -3", "Mac.")
      fragments = Changelog.load!(dir)
      assert_equal "Fixes the crash in the #270 flow: shopping stays checked", fragments.find { |f| f.slug == "hash" }.testflight
      assert_equal %w[ios mac], fragments.find { |f| f.slug == "hash" }.platforms
      quoted = fragments.find { |f| f.slug == "quoted" }
      assert_equal ["Quoted: still fine", ["mac"], -3], [quoted.testflight, quoted.platforms, quoted.order]
    end
    assert_match(/look like key: value/, errors_for("testflight: ok\njust words").join)
    assert_match(/testflight is set twice/, errors_for("testflight: ok\ntestflight: again").join)
  end

  def test_a_tale_the_mac_shows_uses_no_iphone_only_words
    ["Tap Next.", "It shows on the Lock Screen.", "In the Dynamic Island.", "On iPhone Duo.", "Follows the hinge."].each do |body|
      assert_match(/the Mac shows this tale/, errors_for("testflight: ok", body).join, body)
      assert_equal [], errors_for("testflight: ok\nplatforms: [ios]", body), body
    end
    assert_equal [], errors_for("testflight: ok", "A tapestry of flavours.")
  end

  def test_dotfiles_in_changes_are_ignored
    Dir.mktmpdir do |dir|
      fragment(dir, "amber.md", "testflight: a")
      File.write(File.join(dir, ".DS_Store"), "\x00\x01")
      assert_equal [[], 1], [Changelog.load(dir).last, Changelog.load(dir).first.length]
    end
  end

  def test_whats_new_reads_prologue_tales_by_order_then_name_then_epilogue
    Dir.mktmpdir do |dir|
      fragment(dir, "zeta.md", "testflight: z\norder: 10", "Zeta.")
      fragment(dir, "alpha.md", "testflight: a\norder: 10", "Alpha.")
      fragment(dir, "first.md", "testflight: f\norder: 1", "First.")
      fragment(dir, "default.md", "testflight: d", "Default order.")
      fragment(dir, "mac-only.md", "testflight: m\nplatforms: [mac]", "Mac.")
      fragment(dir, "aaa-end.md", "kind: epilogue", "The end.")
      fragment(dir, "zzz-start.md", "kind: prologue", "Once upon a time.")
      Dir.mkdir(File.join(dir, "released"))
      fragment(File.join(dir, "released"), "old.md", "testflight: old", "Old news.")
      fragments = Changelog.load!(dir)
      assert_equal "Once upon a time.\n\nFirst.\n\nAlpha.\n\nZeta.\n\nDefault order.\n\nThe end.", Changelog.whats_new(fragments, "ios")
      assert_includes Changelog.whats_new(fragments, "mac"), "Mac."
      # Same input, same text: nothing depends on file system order or the clock.
      assert_equal Changelog.whats_new(fragments.reverse, "ios"), Changelog.whats_new(fragments, "ios")
    end
  end

  def test_one_prologue_per_platform
    Dir.mktmpdir do |dir|
      fragment(dir, "p1.md", "kind: prologue", "One.")
      fragment(dir, "p2.md", "kind: prologue\nplatforms: [mac]", "Two.")
      assert_equal ["mac has 2 prologues (p1, p2); a release tells one"], Changelog.load(dir).last
    end
  end

  def test_testflight_notes_lead_with_this_build
    Dir.mktmpdir do |dir|
      fragment(dir, "amber.md", "testflight: Buttons fill amber at night.\norder: 30")
      fragment(dir, "wrap.md", "testflight: Titles wrap.\norder: 20")
      fragment(dir, "ipad.md", "testflight: Titles use the display serif.\nplatforms: [ios]")
      fragment(dir, "intro.md", "kind: prologue")
      fragments = Changelog.load!(dir)
      notes = Changelog.testflight_notes(fragments, added_slugs: ["amber"], subject: "Amber (#270)")
      assert_equal "New in this build:\n• Buttons fill amber at night.\n\nNot on the App Store yet:\n• Titles wrap.\n" \
                   "• Titles use the display serif. (iPhone and iPad only)", notes
      quiet = Changelog.testflight_notes(fragments, added_slugs: [], subject: "Faster CI (#1)")
      assert quiet.start_with?("No change you can see in this build: Faster CI (#1)\n\nNot on the App Store yet:")
      assert_equal "No change you can see in this build: Faster CI (#1)",
                   Changelog.testflight_notes(fragments, added_slugs: [], subject: "Faster CI (#1)", not_live_slugs: [])
    end
  end

  def check(changes, labels: [])
    Changelog.check_pull_request(changes: changes, labels: labels)
  end

  def test_an_app_change_needs_a_fragment_or_the_skip_label
    app = [%w[M Apps/Spoonjoy/Shared/Views/Recipe.swift]]
    assert_match(/adds no fragment in changes/, check(app).join)
    assert_equal [], check(app + [%w[A changes/amber.md]])
    assert_equal [], check(app + [%w[M changes/amber.md]]), "amending a waiting tale counts"
    assert_equal [], check(app, labels: ["no-user-facing-change"])
    assert_match(/adds no fragment/, check(app + [%w[A changes/README.md]]).join)
    assert_match(/adds no fragment/, check(app + [%w[A changes/released/1.1/old.md]]).join)
    assert_match(/adds no fragment/, check(app + [%w[D changes/amber.md]]).join)
    assert_match(/adds no fragment/, check([%w[M Sources/SpoonjoyCore/Sync.swift]]).join)
    assert_match(/adds no fragment/, check([%w[M Package.resolved]]).join)
    assert_match(/adds no fragment/, check([%w[M Spoonjoy.xcodeproj/project.pbxproj]]).join)
  end

  def test_changes_outside_the_app_need_nothing
    ["Tests/SpoonjoyCoreTests/X.swift", "Apps/Spoonjoy/Journeys/CookJourney.swift", "Apps/Spoonjoy/UITests/A.swift",
     ".github/workflows/native.yml", "scripts/changelog.rb", "docs/apple-distribution.md", "Sources/SpoonjoyReins/R.swift",
     "distribution/app-store/listing.json"].each do |path|
      assert_equal [], check([["M", path]]), path
    end
  end

  # Each build is its own version now, so the waiting tales are never one What's New: the App Store workflow tells
  # only the ones since the live build and cuts at the limit (app_store_candidate.rb). While App Review holds a
  # platform, tales pile up here, and that must not fail every pull request that adds one more.
  def test_waiting_tales_may_outgrow_one_whats_new
    Dir.mktmpdir do |dir|
      fragment(dir, "one.md", "testflight: one", "a" * 2500)
      fragment(dir, "two.md", "testflight: two\nplatforms: [ios]", "b" * 2500)
      fragments, errors = Changelog.load(dir)
      assert_equal [], errors
      assert_equal "a" * 2500, Changelog.whats_new(fragments, "ios"), "What's New stops before the tale that would not fit"
      fragment(dir, "z-lines.md", "testflight: lines\nplatforms: [mac]", (["• a line"] * 300).join("\n"))
      assert_equal "a" * 2500, Changelog.whats_new(Changelog.load!(dir), "mac"), "a tale is told whole or not at all"
      fragment(dir, "huge.md", "testflight: huge\nplatforms: [mac]\norder: 0", "word " * 1000)
      huge = Changelog.whats_new(Changelog.load!(dir), "mac")
      assert_operator huge.length, :<=, 4000
      assert huge.end_with?(" word"), "a tale too long on its own ends on a whole word"
    end
  end

  # Each automatic Ouro UI update adds a tale with the same words, and 1.3.3 told it twice (#631).
  def test_tales_with_the_same_words_are_told_once
    Dir.mktmpdir do |dir|
      fragment(dir, "ouro-ui.md", "testflight: one", "The shared parts are newer.")
      fragment(dir, "ouro-ui-2.md", "testflight: two", "The shared parts are newer.")
      fragment(dir, "soup.md", "testflight: soup", "The soup is hot.")
      assert_equal "The shared parts are newer.\n\nThe soup is hot.", Changelog.whats_new(Changelog.load!(dir), "ios")
    end
  end

  def shipped_folder(files)
    folder = Dir.mktmpdir("shipped-")
    files.each { |name, (meta, body)| fragment(folder, name, meta, body) }
    folder
  end

  # A tale leaves changes/ once every platform it is for has it live, word for word.
  def test_retire_deletes_a_tale_once_every_platform_it_is_for_has_shipped_it
    both = ["testflight: b", "Both."]
    ipad = ["testflight: i\nplatforms: [ios]", "iPad."]
    mac = ["testflight: m\nplatforms: [mac]", "Mac."]
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "README.md"), "Readme stays.")
      { "both.md" => both, "ipad.md" => ipad, "mac.md" => mac, "edited.md" => ["testflight: e", "Told better since."],
        "new.md" => ["testflight: n", "New."] }.each { |name, (meta, body)| fragment(dir, name, meta, body) }
      ios_live = shipped_folder("both.md" => both, "ipad.md" => ipad, "edited.md" => ["testflight: e", "As it shipped."])
      mac_behind = shipped_folder("mac.md" => mac)

      assert_equal %w[ipad mac], Changelog.retire(dir, shipped: { "ios" => ios_live, "mac" => mac_behind })
      assert_equal %w[both edited new], Changelog.load!(dir).map(&:slug).sort,
                   "the Mac has not shipped both.md, and edited.md changed after it shipped"

      mac_caught_up = shipped_folder("mac.md" => mac, "both.md" => both)
      assert_equal %w[both], Changelog.retire(dir, shipped: { "ios" => ios_live, "mac" => mac_caught_up })
      assert_equal [], Changelog.retire(dir, shipped: { "ios" => ios_live, "mac" => mac_caught_up })
      assert_equal %w[README.md edited.md new.md], Dir.children(dir).sort, "deleted, not moved: an edit merged meanwhile must conflict"
    end
  end

  def test_retire_leaves_a_platform_with_nothing_live_alone
    Dir.mktmpdir do |dir|
      fragment(dir, "both.md", "testflight: b", "Both.")
      fragment(dir, "ipad.md", "testflight: i\nplatforms: [ios]", "iPad.")
      live = shipped_folder("both.md" => ["testflight: b", "Both."], "ipad.md" => ["testflight: i\nplatforms: [ios]", "iPad."])

      assert_equal %w[ipad], Changelog.retire(dir, shipped: { "ios" => live, "mac" => nil })
    end
  end

  # #603 was opened with a label, so two runs started. One cancelled the other, GitHub counted the cancelled one, and the
  # pull request couldn't join the merge queue (#605).
  def test_a_new_pull_requests_two_runs_both_finish_and_agree
    workflow = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/changelog.yml")))
    job = workflow.fetch("jobs").fetch("fragment")
    refute workflow.key?("concurrency") || job.key?("concurrency"), "one run could cancel the other"
    check = job.fetch("steps").find { |step| step["run"].to_s.include?("--labels") }
    assert_match(/labels="\$\(gh api .*--labels "\$labels"/m, check.to_h["run"], "the event's labels differ between the two runs")
  end

  def test_the_command_line_validates_and_prints
    out, status = Open3.capture2e(RbConfig.ruby, File.join(ROOT, "scripts/changelog.rb"), "validate")
    assert status.success?, out
    assert_match(/^ios: \d+ fragment\(s\) waiting$/, out)
    out, status = Open3.capture2e(RbConfig.ruby, File.join(ROOT, "scripts/changelog.rb"), "whats-new", "--platform", "MAC_OS")
    assert status.success?, out
    assert_equal Changelog.whats_new(Changelog.load!(File.join(ROOT, "changes")), "mac"), out.chomp
  end
end
