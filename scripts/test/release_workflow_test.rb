# frozen_string_literal: true

# Run: ruby scripts/test/release_workflow_test.rb
#
# main is the only thing that ships. These tests hold the workflows that publish a build and stage the listing to
# that, and the project's files to one version number.
require "json"
require "minitest/autorun"
require "yaml"

class ReleaseWorkflowTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  MAIN_VERSION = "1.3.2"

  def workflow(name)
    YAML.safe_load(File.read(File.join(ROOT, ".github/workflows", name)), aliases: true)
  end

  def dispatch_inputs(name)
    # YAML 1.1 reads the bare key `on` as true.
    workflow(name).fetch(true).fetch("workflow_dispatch").fetch("inputs")
  end

  def source(name)
    File.read(File.join(ROOT, ".github/workflows", name))
  end

  # A fix for a version with App Review merges to main, and the first build that contains it is sent
  # (docs/apple-distribution.md#app-review). No workflow builds, publishes or stages from another branch.
  def test_main_is_the_only_branch_that_ships
    assert_equal ["main"], workflow("native.yml").fetch(true).fetch("push").fetch("branches")
    %w[testflight.yml stage-app-store-listing.yml store-scenes.yml].each do |name|
      refute_match(%r{release_branch|RELEASE_BRANCH|release/}, source(name), name)
    end
    refute File.exist?(File.join(ROOT, ".github/workflows/release-train-drift.yml")),
           "iPhone and Mac are sent separately, so their versions and states differ all the time"
  end

  # Checkout tries a failed fetch again, but git waits for good on a server that says nothing, so a release could sit
  # until its job's limit (#801). A called workflow doesn't get its caller's env, so each of ours sets this
  # itself; Ouro Feel's, also called, is ouro-ui-apple's to set.
  def test_a_release_checkout_gives_up_on_a_silent_server
    called = workflow("testflight.yml").fetch("jobs").values.filter_map { |job| job["uses"] }.grep(%r{\A\./})
    ["testflight.yml", "app-store.yml", *called.map { |uses| File.basename(uses) }].each do |name|
      env = workflow(name).fetch("env", {})
      assert_equal [1000, 30], env.values_at("GIT_HTTP_LOW_SPEED_LIMIT", "GIT_HTTP_LOW_SPEED_TIME"), name
    end
  end

  # A phone GitHub never gave a Mac leaves the called workflow cancelled after it passed on a fresh one, and a condition
  # with no status check of its own then skips the iPhone upload (#836, run 52469347123).
  def test_the_iphone_upload_goes_by_whether_feel_passed_in_the_end
    condition = workflow("testflight.yml").fetch("jobs").fetch("publish-internal").fetch("if")
    assert_match(/\A!cancelled\(\) && /, condition)
    assert_includes condition, "needs.release-gate.outputs.publish == 'true'"
    assert_includes condition, "needs.feel.outputs.passed == 'true'"
  end

  # A rollback to a main commit from before the Mac App Store target (#154) has no Mac export options. Its dispatch
  # publishes iOS and skips the Mac upload with a notice instead of failing the run (#255).
  def test_mac_job_skips_a_source_without_a_mac_app_store_target
    steps = workflow("testflight.yml").fetch("jobs").fetch("publish-mac-app-store").fetch("steps")
    names = steps.map { |step| step["name"] }
    gate_index = steps.index { |step| step["id"] == "mac_target" }
    refute_nil gate_index, "the Mac job needs a mac_target step"
    gate = steps[gate_index]
    assert_operator gate_index, :>, names.index("Verify exact Native release evidence")
    assert_includes gate.fetch("run"), "release-source/distribution/ExportOptions.mac-app-store.plist"
    assert_includes gate.fetch("run"), "::notice"
    assert_match(/-f release-source\/distribution\/ExportOptions\.mac-app-store\.plist \]\]; then\n\s+echo "build=true" >> "\$GITHUB_OUTPUT"\n\s*else\n/, gate.fetch("run"))
    assert_match(/echo "build=false" >> "\$GITHUB_OUTPUT"\n\s*fi/, gate.fetch("run"))
    assert_equal "steps.candidate.outputs.superseded != 'true'", gate.fetch("if")
    steps[(gate_index + 1)..].each do |step|
      condition = step.fetch("if", "")
      if condition.start_with?("always()")
        refute_includes condition, "mac_target", "#{step['name']} cleans up whether or not the Mac build ran"
        next
      end

      assert_equal "steps.mac_target.outputs.build == 'true'", condition, "#{step['name']} must wait for the Mac target check"
    end
    ios = workflow("testflight.yml").fetch("jobs").fetch("publish-internal").fetch("steps")
    assert_equal "steps.candidate.outputs.superseded != 'true'", ios.find { |step| step["name"] == "Install pinned source Ruby bundle" }.fetch("if"),
                 "the iOS job never waits for the Mac target check"
    refute_match(/steps\.candidate\.outputs\.superseded/, steps[(gate_index + 1)..].map { |step| step.fetch("if", "") }.join("\n"))
  end

  def test_staging_reads_the_listing_from_the_commit_proven_green
    text = source("stage-app-store-listing.yml")
    assert_includes text, 'ruby scripts/require-green-commit.rb --repository "$GITHUB_REPOSITORY" --sha "$GITHUB_SHA"'
    assert_match(%r{ref: \$\{\{ steps\.green\.outputs\.sha \}\}}, text, "it must check out the commit proven green")
    assert_match(%r{--listing release-source/distribution/app-store/listing\.json}, text)
    assert_match(%r{checked_in=release-source/distribution/app-store/screenshots}, source("stage-app-store-listing.yml"))
    assert_includes source("stage-app-store-listing.yml"), 'node release-source/scripts/store-frames/render.mjs'
    assert_includes source("stage-app-store-listing.yml"), '--screenshots "${{ steps.frames.outputs.dir }}"'
  end

  # The release train: BOTH stages iOS, then the Mac, with the builds TestFlight published from the one
  # commit proven green, found before any App Store Connect secret is in the job.
  def test_listing_workflows_offer_both_platforms_from_one_commit
    %w[stage-app-store-listing.yml].each do |name|
      assert_includes dispatch_inputs(name).fetch("platform").fetch("options"), "BOTH", name
      steps = workflow(name).fetch("jobs").values.first.fetch("steps")
      train = steps.index { |step| step["id"] == "train" }
      refute_nil train, "#{name} must find both builds"
      assert_equal "inputs.platform == 'BOTH'", steps[train]["if"]
      assert_match(/scripts\/release-train-builds\.rb .*--sha "\$SOURCE_SHA"/, steps[train]["run"])
      assert_equal "${{ steps.green.outputs.sha }}", steps[train].dig("env", "SOURCE_SHA")
      first_secret = steps.index { |step| step.fetch("env", {}).values.any? { |value| value.to_s.include?("secrets.") } }
      assert_operator train, :<, first_secret, "#{name} must find the builds before any secret is in the job"
    end
    stage = source("stage-app-store-listing.yml")
    assert_match(/passes=\(--dry-run --apply\)/, stage, "BOTH must plan both platforms before it writes either")
    assert_match(/--build-id "\$BUILD_ID"/, stage)
  end

  def test_main_is_1_2
    listing = JSON.parse(File.read(File.join(ROOT, "distribution/app-store/listing.json")))
    assert_equal MAIN_VERSION, listing.fetch("version").fetch("versionString")
    refute listing.fetch("mac").key?("version"), "the Mac listing inherits the iOS version string"
    manifest = JSON.parse(File.read(File.join(ROOT, "distribution/apple-distribution.json")))
    testflight = manifest.fetch("channels").find { |channel| channel["id"] == "ios-testflight" }
    assert_equal MAIN_VERSION, testflight.fetch("store").fetch("version")
    generator = File.read(File.join(ROOT, "scripts/generate-xcode-project.rb"))
    assert_equal [MAIN_VERSION] * 2, generator.scan(/"MARKETING_VERSION"\] = "([^"]+)"/).flatten
    project = File.read(File.join(ROOT, "Spoonjoy.xcodeproj/project.pbxproj"))
    assert_equal [MAIN_VERSION], project.scan(/MARKETING_VERSION = ([^;]+);/).flatten.uniq
  end

  # The shared reporter finds a release's commit and its publish step by name, so a rename here would silence it.
  def test_failed_release_report_names_what_testflight_uses
    given = workflow("release-report.yml").fetch("jobs").fetch("report").fetch("with")
    testflight = workflow(given.fetch("workflow"))
    assert_equal [testflight.fetch("name")], workflow("release-report.yml").fetch(true).fetch("workflow_run").fetch("workflows")
    assert testflight.fetch("run-name").start_with?("#{given.fetch("run-name-prefix")}${{"), "run-name must be the prefix, then the commit"
    names = testflight.fetch("jobs").values.flat_map { |job| job.fetch("steps", []) }.map { |step| step["name"] }
    assert_includes names, given.fetch("publish-step")
  end

  def test_distribution_check_ties_listing_to_marketing_version
    check = File.read(File.join(ROOT, "scripts/check-apple-distribution-kit.sh"))
    assert_match(/listing\.json/, check)
    assert_match(/versionString/, check)
  end
end
