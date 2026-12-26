# frozen_string_literal: true

require "minitest/autorun"
require "minitest/mock"
require "tmpdir"
require "fileutils"
require_relative "../lib/parity_sheet"

class ParitySheetTest < Minitest::Test
  def test_canonical_keys_cover_every_screen_device_and_scheme
    keys = ParitySheet.canonical_keys
    assert_equal 23 * 5 * 2 + 3 * 2, keys.size
    # Every tab's page is a screen: Recipes and Plan as well as Kitchen, Cookbooks and Shopping.
    assert_includes keys, "recipes-iphone-light"
    assert_includes keys, "plan-duo-open-dark"
    # So are the web's pages the app doesn't have yet.
    assert_includes keys, "tags-ipad-landscape-dark"
    assert_includes keys, "households-desktop-light"
    # And screens both apps have that the capture doesn't shoot in the app yet.
    assert_includes keys, "recipe-edit-iphone-light"
    assert_includes keys, "settings-duo-open-dark"
    assert_includes keys, "everyone-recipes-desktop-light"
    assert_includes keys, "saved-recipes-iphone-dark"
    assert_includes keys, "chefs-ipad-landscape-light"
    # The cook journey's screens are on the iPhone only.
    assert_includes keys, "cook-checked-iphone-dark"
    refute_includes keys, "cook-next-ipad-light"
    assert_equal "kitchen-iphone-light", keys.first
    assert_includes keys, "sheet-add-to-list-duo-open-dark"
    assert_includes keys, "kitchen-empty-desktop-light"
    assert_includes keys, "cook-step-ipad-landscape-dark"
  end

  def test_shot_key_reads_web_xcresult_and_duo_names
    assert_equal ["cook-step-iphone-dark", :plain], ParitySheet.shot_key("parity-cook-step-iphone-dark.png")
    # xcresulttool's suggested name carries the attachment index and a UUID.
    assert_equal ["kitchen-empty-ipad-light", :plain],
                 ParitySheet.shot_key("parity-kitchen-empty-ipad-light_0_25CA8CA8-B5AB-447F-87FD-299F1B826922.png")
    # The Duo posture driver saves the inner display with -inner.
    assert_equal ["chef-duo-open-light", :inner], ParitySheet.shot_key("parity-chef-duo-open-light-inner.png")
    # The iPad on its side is a device of its own, not the screen "kitchen-ipad".
    assert_equal ["kitchen-ipad-landscape-light", :plain],
                 ParitySheet.shot_key("parity-kitchen-ipad-landscape-light_3_25CA8CA8-B5AB-447F-87FD-299F1B826922.png")
    assert_nil ParitySheet.shot_key("05-open-landscape-kitchen.png")
    assert_nil ParitySheet.shot_key("parity-kitchen-watch-light.png")
    assert_nil ParitySheet.shot_key("parity-kitchen-iphone-sepia.png")
  end

  def test_index_uses_the_inner_display_for_the_open_duo_and_ignores_it_elsewhere
    index = ParitySheet.index([
      "/a/parity-kitchen-duo-open-light.png",
      "/a/parity-kitchen-duo-open-light-inner.png",
      "/a/parity-recipe-iphone-light.png",
      "/a/parity-recipe-iphone-light-inner.png",
      "/a/parity-shopping-duo-open-dark.png"
    ])
    assert_equal "/a/parity-kitchen-duo-open-light-inner.png", index["kitchen-duo-open-light"]
    assert_equal "/a/parity-recipe-iphone-light.png", index["recipe-iphone-light"]
    # The outer display is off while the Duo is open, so only an inner shot counts.
    refute index.key?("shopping-duo-open-dark")
  end

  def test_web_open_duo_shots_are_plain_and_pair_with_the_native_inner_display
    web = ParitySheet.index([
      "/w/parity-kitchen-duo-open-light.png",
      "/w/parity-kitchen-duo-open-light-inner.png",
      "/w/parity-recipe-iphone-dark.png"
    ], side: :web)
    native = ParitySheet.index(["/n/parity-kitchen-duo-open-light-inner.png"])
    assert_equal "/w/parity-kitchen-duo-open-light.png", web["kitchen-duo-open-light"]
    assert_equal "/w/parity-recipe-iphone-dark.png", web["recipe-iphone-dark"]
    pair = ParitySheet.pairs(web: web, native: native).find { |candidate| candidate.key == "kitchen-duo-open-light" }
    assert pair.complete?
  end

  def test_index_rejects_an_unknown_side
    assert_raises(ArgumentError) { ParitySheet.index(["/a/parity-chef-iphone-dark.png"], side: :desktop) }
  end

  def test_pairs_keep_every_canonical_key_and_mark_missing_sides
    web = { "kitchen-iphone-light" => "/w/k.png", "recipe-desktop-dark" => "/w/r.png" }
    native = { "kitchen-iphone-light" => "/n/k.png" }
    pairs = ParitySheet.pairs(web: web, native: native)
    assert_equal ParitySheet.canonical_keys, pairs.map(&:key)
    kitchen = pairs.find { |pair| pair.key == "kitchen-iphone-light" }
    assert_equal ["/w/k.png", "/n/k.png"], [kitchen.web, kitchen.native]
    assert kitchen.complete?
    recipe = pairs.find { |pair| pair.key == "recipe-desktop-dark" }
    assert_nil recipe.native
    refute recipe.complete?
    assert_equal "recipe-desktop-dark.jpg", recipe.file_name
  end

  def test_missing_side_is_a_grey_panel_never_skipped
    pair = ParitySheet::Pair.new("recipe", "desktop", "dark", "/w/r.png", nil)
    argv = ParitySheet.compose_command(pair, "/out/recipe-desktop-dark.jpg")
    assert_equal "magick", argv.first
    assert_includes argv, "/w/r.png"
    assert_equal 1, argv.count { |arg| arg.start_with?("xc:") }, "the missing native side has no grey panel"
    # No text in the image: the local ImageMagick may have no font support. index.html carries the labels.
    refute_includes argv, "-annotate"
    assert_equal "/out/recipe-desktop-dark.jpg", argv.last
  end
  
  def test_each_shot_is_turned_upright_before_it_is_scaled
    pair = ParitySheet::Pair.new("recipe", "ipad-landscape", "light", "/w/r.png", "/n/r.png")
    argv = ParitySheet.compose_command(pair, "/out/recipe-ipad-landscape-light.jpg")
    ["/w/r.png", "/n/r.png"].each do |path|
      at = argv.index(path)
      assert_equal ["-auto-orient", "-resize"], argv[at + 1, 2], "#{path} is scaled before it is turned upright"
    end
  end

  def test_both_sides_missing_still_draws_two_panels
    pair = ParitySheet::Pair.new("chef", "ipad", "light", nil, nil)
    argv = ParitySheet.compose_command(pair, "/out/chef-ipad-light.jpg")
    assert_equal 2, argv.count { |arg| arg.start_with?("xc:") }
  end
  
  def test_gap_labels_say_which_side_is_missing_and_why
    assert_equal "native: not captured", ParitySheet.gap_label("native", "recipe")
    assert_equal "web: The Apple Reminders list picker; the web adds to the Spoonjoy list in one tap", ParitySheet.gap_label("web", "sheet-add-to-list", "iphone")
    assert_equal "native: Mac capture comes with the Mac store frames (Task 10)", ParitySheet.gap_label("native", "kitchen", "desktop")
    assert_equal "native: An iPhone shows one window", ParitySheet.gap_label("native", "second-window", "iphone")
    assert_equal ["recipe-checked-ipad-light", :plain], ParitySheet.shot_key("parity-recipe-checked-ipad-light.png")
    assert_equal ["second-window-ipad-dark", :plain], ParitySheet.shot_key("parity-second-window-ipad-dark_3_0A1B-2C.png")
    assert_equal "native: Mac capture comes with the Mac store frames (Task 10)", ParitySheet.gap_label("native", "second-window", "desktop")
  end
  
  def test_classify_separates_platform_gaps_capture_debt_and_unknown_misses
    pair = ->(screen, device, web, native) { ParitySheet::Pair.new(screen, device, "light", web, native) }
    assert_equal :complete, ParitySheet.classify(pair.call("kitchen", "iphone", "/w.png", "/n.png"))
    # Apple's Reminders picker has no web counterpart, ever.
    assert_equal :platform, ParitySheet.classify(pair.call("sheet-add-to-list", "iphone", nil, "/n.png"))
    # The web's cook mode has Finish cooking (spoonjoy/spoonjoy-v2#1418), so nothing explains a missing web shot of it.
    assert_equal :missing, ParitySheet.classify(pair.call("cook-finish", "iphone", nil, "/n.png"))
    # The app's capture opens the Recipes tab, so nothing explains a missing native Recipes page.
    assert_equal :missing, ParitySheet.classify(pair.call("recipes", "iphone", "/w.png", nil))
    # The web shoots the recipe with a row checked, so a missing web side has no known reason.
    assert_equal :missing, ParitySheet.classify(pair.call("recipe-checked", "iphone", nil, "/n.png"))
    # Nothing explains a missing native recipe on the iPhone.
    assert_equal :missing, ParitySheet.classify(pair.call("recipe", "iphone", "/w.png", nil))
    # Both sides missing: the worst reason wins.
    assert_equal :missing, ParitySheet.classify(pair.call("recipe", "iphone", nil, nil))
    assert_equal :capture, ParitySheet.classify(pair.call("second-window", "desktop", nil, nil))
    assert_equal :capture, ParitySheet.classify(pair.call("recipe-checked", "desktop", "/w.png", nil))
    assert_equal :platform, ParitySheet.classify(pair.call("second-window", "iphone", nil, nil))
  end

  # No product gap is known today, so this one is made up: the app without the chef page.
  def test_product_gaps_name_their_issue_and_count_apart_from_capture_debt
    known = ParitySheet.method(:gap)
    gap = ->(side, screen, device = nil) { side == "native" && screen == "chef" ? [:product, "No chef page yet (#1)"] : known.call(side, screen, device) }
    ParitySheet.stub(:gap, gap) do
      pairs = ParitySheet.pairs(web: ParitySheet.canonical_keys.grep(/\Achef-/).to_h { |key| [key, "/w/#{key}.png"] }, native: {})
      # Five devices, light and dark. On the Mac the product gap outranks the capture debt.
      assert_equal 10, ParitySheet.tally(pairs)[:product]
      # The web shot is there and the app's gap is known, so the strict sheet doesn't fail the slot.
      refute(ParitySheet.strict_failures(pairs).any? { |failure| failure.start_with?("chef-") })
      assert_includes ParitySheet.index_html(pairs, title: "t"), "product gaps: native: No chef page yet (#1)"
    end
  end

  def test_a_missing_plan_or_recipes_shot_fails_except_on_the_mac
    pair = ->(screen, device, web, native) { ParitySheet::Pair.new(screen, device, "light", web, native) }
    assert_equal :missing, ParitySheet.classify(pair.call("plan", "iphone", "/w.png", nil))
    assert_equal :capture, ParitySheet.classify(pair.call("plan", "desktop", "/w.png", nil))
    assert_equal :missing, ParitySheet.classify(pair.call("recipes", "ipad", "/w.png", nil))
    # The Mac's Recipes page waits with the rest of the Mac capture.
    assert_equal :capture, ParitySheet.classify(pair.call("recipes", "desktop", "/w.png", nil))
    pairs = ParitySheet.pairs(web: { "plan-iphone-light" => "/w/p.png", "recipes-iphone-light" => "/w/r.png" }, native: {})
    failures = ParitySheet.strict_failures(pairs)
    assert(failures.any? { |failure| failure.start_with?("plan-iphone-light:") })
    assert_includes failures, "recipes-iphone-light: no native shot, and no known reason (add the capture, or a GAPS entry)"
  end

  def test_the_apps_missing_tags_and_households_pages_are_product_gaps_that_name_their_issues
    pair = ->(screen, device, web, native) { ParitySheet::Pair.new(screen, device, "light", web, native) }
    assert_equal :product, ParitySheet.classify(pair.call("tags", "iphone", "/w.png", nil))
    assert_equal :product, ParitySheet.classify(pair.call("households", "desktop", "/w.png", nil))
    assert_equal "native: The app has no tags, categories or tools yet (spoonjoy/spoonjoy-apple#591)", ParitySheet.gap_label("native", "tags", "ipad")
    assert_equal "native: The app has no households yet (spoonjoy/spoonjoy-apple#538)", ParitySheet.gap_label("native", "households", "duo-open")
    pairs = ParitySheet.pairs(web: { "tags-iphone-light" => "/w/t.png", "households-ipad-dark" => "/w/h.png" }, native: {})
    failures = ParitySheet.strict_failures(pairs)
    refute(failures.any? { |failure| failure.start_with?("tags-iphone-light:", "households-ipad-dark:") })
    # Once the app shoots one of them, the gap has closed and the sheet says to remove it.
    closed = ParitySheet.pairs(web: { "tags-iphone-light" => "/w/t.png" }, native: { "tags-iphone-light" => "/n/t.png" })
    assert(ParitySheet.strict_failures(closed).any? { |failure| failure.start_with?("tags-iphone-light: has a native shot, but GAPS still lists it") })
  end

  def test_the_editor_and_settings_the_app_has_but_doesnt_shoot_are_capture_debt
    pair = ->(screen, device, web, native) { ParitySheet::Pair.new(screen, device, "light", web, native) }
    assert_equal :capture, ParitySheet.classify(pair.call("recipe-edit", "iphone", "/w.png", nil))
    assert_equal :capture, ParitySheet.classify(pair.call("settings", "ipad-landscape", "/w.png", nil))
    assert_equal "native: ParityJourneys doesn't open the recipe editor yet", ParitySheet.gap_label("native", "recipe-edit", "duo-open")
    assert_equal "native: ParityJourneys doesn't open Settings yet", ParitySheet.gap_label("native", "settings", "ipad")
    # The editor's shots stay apart from the recipe page's.
    assert_equal ["recipe-edit-iphone-light", :plain], ParitySheet.shot_key("parity-recipe-edit-iphone-light.png")
    pairs = ParitySheet.pairs(web: { "recipe-edit-iphone-light" => "/w/e.png", "settings-ipad-dark" => "/w/s.png" }, native: {})
    refute(ParitySheet.strict_failures(pairs).any? { |failure| failure.start_with?("recipe-edit-iphone-light:", "settings-ipad-dark:") })
    # Once ParityJourneys shoots one, the debt is paid and the sheet says to remove it.
    closed = ParitySheet.pairs(web: { "settings-iphone-light" => "/w/s.png" }, native: { "settings-iphone-light" => "/n/s.png" })
    assert(ParitySheet.strict_failures(closed).any? { |failure| failure.start_with?("settings-iphone-light: has a native shot, but GAPS still lists it") })
  end

  def test_the_desktop_bars_other_pages_the_app_has_but_doesnt_shoot_are_capture_debt
    pair = ->(screen, device) { ParitySheet::Pair.new(screen, device, "light", "/w.png", nil) }
    assert_equal :capture, ParitySheet.classify(pair.call("everyone-recipes", "desktop"))
    assert_equal :capture, ParitySheet.classify(pair.call("saved-recipes", "duo-open"))
    assert_equal :capture, ParitySheet.classify(pair.call("chefs", "ipad-landscape"))
    assert_equal "native: ParityJourneys doesn't open Everyone's recipes yet", ParitySheet.gap_label("native", "everyone-recipes", "iphone")
    assert_equal "native: ParityJourneys doesn't open Saved yet", ParitySheet.gap_label("native", "saved-recipes", "ipad")
    assert_equal "native: ParityJourneys doesn't open Chefs yet", ParitySheet.gap_label("native", "chefs", "desktop")
    # Their shots stay apart from the chef page's and the Recipes tab's.
    assert_equal ["chefs-iphone-light", :plain], ParitySheet.shot_key("parity-chefs-iphone-light.png")
    assert_equal ["chef-iphone-light", :plain], ParitySheet.shot_key("parity-chef-iphone-light.png")
    assert_equal ["saved-recipes-ipad-landscape-dark", :plain], ParitySheet.shot_key("parity-saved-recipes-ipad-landscape-dark.png")
    assert_equal ["recipes-ipad-landscape-dark", :plain], ParitySheet.shot_key("parity-recipes-ipad-landscape-dark.png")
  end

  # shot_key drops a shot for a screen SCREENS doesn't list, so a page the web starts shooting would pair with nothing
  # and the sheet would say nothing (the web shot Tags, Households, the editor and Settings that way).
  def test_a_screen_the_web_shoots_that_the_sheet_doesnt_list_fails_a_strict_sheet
    paths = %w[
      /w/parity-kitchen-iphone-light.png /w/parity-pantry-iphone-light.png /w/parity-pantry-ipad-landscape-dark.png
      /w/parity-recipe-edit-desktop-dark.png /w/parity-larder-desktop-light.png /w/notes.png
    ]
    assert_equal [
      "larder: the web shoots it, but SCREENS doesn't list it, so its shots pair with nothing (list it, with a GAPS entry for a side the app lacks)",
      "pantry: the web shoots it, but SCREENS doesn't list it, so its shots pair with nothing (list it, with a GAPS entry for a side the app lacks)",
    ], ParitySheet.unlisted_web_screens(paths)
    assert_equal [], ParitySheet.unlisted_web_screens(%w[/w/parity-kitchen-iphone-light.png /w/parity-chefs-desktop-dark.png])
  end

  def test_strict_failures_name_unknown_misses_and_gaps_that_have_closed
    pairs = ParitySheet.pairs(
      web: { "kitchen-iphone-light" => "/w/k.png", "settings-ipad-light" => "/w/s.png" },
      native: { "settings-ipad-light" => "/n/s.png", "cook-finish-iphone-light" => "/n/cf.png" }
    )
    failures = ParitySheet.strict_failures(pairs)
    assert_includes failures, "kitchen-iphone-light: no native shot, and no known reason (add the capture, or a GAPS entry)"
    assert_includes failures, "settings-ipad-light: has a native shot, but GAPS still lists it (ParityJourneys doesn't open Settings yet); remove the entry"
    # Web cook mode has Finish cooking, so a web capture that doesn't shoot it fails.
    assert_includes failures, "cook-finish-iphone-light: no web shot, and no known reason (add the capture, or a GAPS entry)"
    # The web never has the Reminders picker, so its missing web shot is no failure.
    refute(failures.any? { |failure| failure.start_with?("sheet-add-to-list-") && failure.include?("no web shot") })
    assert_equal 0, ParitySheet.tally(pairs)[:platform] - pairs.count { |pair| ParitySheet.classify(pair) == :platform }
  end

  # A PNG's signature and IHDR chunk are all png_size reads.
  def png(dir, name, width, height)
    path = File.join(dir, name)
    File.binwrite(path, "\x89PNG\r\n\x1a\n".b + [13].pack("N") + "IHDR" + [width, height].pack("NN"))
    path
  end

  def test_points_divide_by_each_sides_scale_and_ignore_orientation
    Dir.mktmpdir do |dir|
      assert_equal [420, 912], ParitySheet.points("native", "iphone", png(dir, "n.png", 1260, 2736))
      assert_equal [393, 852], ParitySheet.points("web", "iphone", png(dir, "w.png", 786, 1704))
      # A turned iPad's shot is portrait pixels; the sizes still match the web's landscape viewport.
      assert_equal [1032, 1376], ParitySheet.points("native", "ipad-landscape", png(dir, "l.png", 2064, 2752))
      assert_equal [1032, 1376], ParitySheet.points("web", "ipad-landscape", png(dir, "wl.png", 2752, 2064))
      assert_raises(ArgumentError) { ParitySheet.png_size(File.join(dir, "x.txt").tap { |path| File.write(path, "not a png at all, really") }) }
    end
  end

  def test_device_mismatches_name_pairs_shot_at_different_sizes
    Dir.mktmpdir do |dir|
      pairs = ParitySheet.pairs(
        web: { "kitchen-iphone-light" => png(dir, "wi.png", 786, 1704), "kitchen-duo-open-light" => png(dir, "wd.png", 1902, 1338) },
        native: { "kitchen-iphone-light" => png(dir, "ni.png", 1260, 2736), "kitchen-duo-open-light" => png(dir, "nd.png", 2853, 2007) }
      )
      assert_equal [
        "kitchen-iphone-light: the web shot is 393x852 points and the native one 420x912; match the capture devices before comparing them"
      ], ParitySheet.device_mismatches(pairs)
    end
  end

  def test_index_html_lists_every_pair_and_labels_each_gap
    pairs = ParitySheet.pairs(web: { "kitchen-iphone-light" => "/w/k.png", "settings-iphone-light" => "/w/s.png" }, native: { "kitchen-iphone-light" => "/n/k.png" })
    html = ParitySheet.index_html(pairs, title: "Baseline")
    assert_includes html, "<title>Baseline</title>"
    assert_includes html, %(src="kitchen-iphone-light.jpg")
    assert_equal ParitySheet.canonical_keys.size, html.scan("<figure").size
    assert_includes html, "1 of #{ParitySheet.canonical_keys.size} pairs complete"
    assert_includes html, "web: The Apple Reminders list picker; the web adds to the Spoonjoy list in one tap"
    assert_includes html, "native: not captured"
    assert_includes html, "known capture gaps: native: ParityJourneys doesn&#39;t open Settings yet"
  end
  
  def test_shot_file_name_round_trips_through_the_index
    assert_equal "parity-chef-ipad-dark.png", ParitySheet.shot_file_name("chef-ipad-dark")
    assert_equal "parity-chef-duo-open-dark-inner.png", ParitySheet.shot_file_name("chef-duo-open-dark")
    index = ParitySheet.index(["/x/#{ParitySheet.shot_file_name("chef-ipad-dark")}", "/x/#{ParitySheet.shot_file_name("chef-duo-open-dark")}"])
    assert_equal %w[chef-duo-open-dark chef-ipad-dark], index.keys.sort
  end

  def test_collect_copies_shots_under_their_canonical_names
    Dir.mktmpdir do |dir|
      source = File.join(dir, "AAA.png")
      File.write(source, "png")
      out = File.join(dir, "shots")
      copied = ParitySheet.collect({ "chef-iphone-dark" => source }, out)
      assert_equal [File.join(out, "parity-chef-iphone-dark.png")], copied
      assert_equal "png", File.read(copied.first)
    end
  end

  def test_export_names_map_xcresult_attachments_to_their_suggested_names
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "AAA.png"), "png")
      File.write(File.join(dir, "BBB.txt"), "log")
      manifest = [{ "attachments" => [
        { "exportedFileName" => "AAA.png", "suggestedHumanReadableName" => "parity-chef-iphone-dark_0_1234.png" },
        { "exportedFileName" => "BBB.txt", "suggestedHumanReadableName" => "parity-chef-iphone-dark-log_0_99.txt" }
      ] }]
      File.write(File.join(dir, "manifest.json"), JSON.generate(manifest))
      assert_equal({ "chef-iphone-dark" => File.join(dir, "AAA.png") }, ParitySheet.index_export(dir))
    end
  end

  def test_unswitched_schemes_finds_a_dark_shot_identical_to_its_light_shot
    Dir.mktmpdir do |dir|
      write = ->(name, bytes) { File.join(dir, name).tap { |path| File.binwrite(path, bytes) } }
      index = {
        "recipe-iphone-light" => write.("a.png", "same"),
        "recipe-iphone-dark" => write.("b.png", "same"),
        "chef-iphone-light" => write.("c.png", "light"),
        "chef-iphone-dark" => write.("d.png", "dark"),
        "shopping-iphone-light" => write.("e.png", "only light")
      }
      assert_equal ["recipe-iphone-light", "shopping-iphone-light"], ParitySheet.unswitched_schemes(index)
      assert_match(/never switched: recipe-iphone-light, shopping-iphone-light\z/, ParitySheet.scheme_failure(index))
      assert_nil ParitySheet.scheme_failure(index.slice("chef-iphone-light", "chef-iphone-dark"))
    end
  end

  SCRIPT = File.expand_path("../parity-sheet.rb", __dir__)

  def check_shots(dir)
    output = IO.popen([RbConfig.ruby, SCRIPT, "--check-shots", dir], err: %i[child out], &:read)
    [$?.success?, output]
  end

  def test_check_shots_fails_on_an_unswitched_duo_pair_and_passes_a_switched_one
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "parity-recipe-duo-open-light-inner.png"), "same")
      File.binwrite(File.join(dir, "parity-recipe-duo-open-dark-inner.png"), "same")
      ok, output = check_shots(dir)
      refute ok
      assert_includes output, "never switched: recipe-duo-open-light"

      File.binwrite(File.join(dir, "parity-recipe-duo-open-dark-inner.png"), "dark")
      ok, output = check_shots(dir)
      assert ok, output
      assert_includes output, "2 checked"
    end
  end

  def test_check_shots_fails_on_an_empty_folder
    Dir.mktmpdir do |dir|
      ok, output = check_shots(dir)
      refute ok
      assert_includes output, "no parity shots"
    end
  end

  # spoonjoy-v2's push to main skips Journeys for a commit the merge queue already tested, so that passing push run
  # has no shots and the queue's run has them: for dae94c3a, push run 50361992801 had none and merge_group run
  # 50357044358 had parity-shots. Taking main's newest passing run found no artifact on every run from 2026-12-15.
  def test_web_shots_run_takes_the_queue_run_when_the_push_to_main_skipped_journeys
    runs = { "dae94c3a" => [50_361_992_801, 50_357_044_358], "1c3d26f3" => [50_307_358_893, 50_303_135_639] }
    artifacts = { 50_357_044_358 => %w[journeys-report parity-shots], 50_303_135_639 => %w[parity-shots] }
    assert_equal 50_357_044_358,
                 ParitySheet.web_shots_run(%w[dae94c3a 1c3d26f3], runs.method(:fetch), ->(run) { artifacts.fetch(run, []) })
  end

  def test_web_shots_run_reads_an_older_main_commit_and_finds_none_without_shots
    runs = { "tip" => [], "older" => [7] }
    assert_equal 7, ParitySheet.web_shots_run(%w[tip older], runs.method(:fetch), ->(_run) { %w[parity-shots] })
    assert_nil ParitySheet.web_shots_run(%w[tip older], runs.method(:fetch), ->(_run) { %w[journeys-report] })
  end
end
