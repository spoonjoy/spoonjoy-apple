# frozen_string_literal: true

# Run: ruby scripts/test/release_workflow_test.rb
#
# main is the only thing that ships. These tests hold the workflows that publish to
# that, and the project's files to one version number.
require "json"
require "minitest/autorun"
require "open3"
require "tmpdir"
require "yaml"

class ReleaseWorkflowTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  MAIN_VERSION = "1.3.2"

  def workflow(name)
    YAML.safe_load(File.read(File.join(ROOT, ".github/workflows", name)), aliases: true)
  end

  def source(name)
    File.read(File.join(ROOT, ".github/workflows", name))
  end

  # A fix for a version with App Review merges to main, and the first build that contains it is sent
  # (docs/apple-distribution.md#app-review). No workflow builds, publishes or stages from another branch.
  def test_main_is_the_only_branch_that_ships
    assert_equal ["main"], workflow("native.yml").fetch(true).fetch("push").fetch("branches")
    %w[testflight.yml app-store.yml store-scenes.yml].each do |name|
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

  # A phone GitHub never gave a Mac passes on a fresh one, and the iPhone upload must follow though Feel's own answer may
  # be lost (#836, run 52700947789). Nothing else may start it: a build Feel didn't pass, or one the gate stopped.
  def test_the_iphone_upload_goes_by_whether_feel_passed_in_the_end
    jobs = workflow("testflight.yml").fetch("jobs")
    assert_equal "always() && needs.feel-passed.outputs.passed == 'true' && needs.build-internal.result == 'success' && needs.build-internal.outputs.build != ''", jobs.fetch("publish-internal").fetch("if")
    assert_equal "internal-testflight", jobs.fetch("publish-internal")["environment"], "the keys to TestFlight live there"
    assert_equal "always() && needs.release-gate.result == 'success' && needs.release-gate.outputs.publish == 'true'", jobs.fetch("feel-passed").fetch("if")

    # A name misspelled anywhere between Feel and the upload reads as empty, and no iPhone build is ever sent.
    assert_includes jobs.fetch("publish-internal").fetch("needs"), "feel-passed"
    assert_equal %w[feel release-gate], jobs.fetch("feel-passed").fetch("needs").sort
    ask = jobs.fetch("feel-passed").fetch("steps").fetch(0)
    assert_equal "${{ steps.#{ask.fetch("id")}.outputs.passed }}", jobs.fetch("feel-passed").dig("outputs", "passed")
    assert_equal "${{ needs.feel.outputs.passed }}", ask.dig("env", "SAID")

    sha = "a" * 40
    fresh = ->(conclusion, at = sha) { [{ name: "Ouro Feel / Spoonjoy on iPhone Duo at #{sha}", conclusion: "cancelled" }, { name: "Ouro Feel / Spoonjoy on iPhone Duo, on a fresh runner at #{at}", conclusion: }] }
    assert_equal "passed=true\n", feel_answer(jobs, sha, said: "", jobs_seen: fresh.("success"))
    assert_equal "passed=true\n", feel_answer(jobs, sha, said: "true", jobs_seen: nil), "GitHub isn't asked when Feel said so"
    assert_empty feel_answer(jobs, sha, said: "false", jobs_seen: fresh.("failure"))
    assert_empty feel_answer(jobs, sha, said: "", jobs_seen: fresh.("cancelled"))
    assert_empty feel_answer(jobs, sha, said: "", jobs_seen: fresh.("success", "b" * 40))
    # A first Mac whose simulator broke ends as a success that tested nothing.
    assert_empty feel_answer(jobs, sha, said: "", jobs_seen: [{ name: "Ouro Feel / Spoonjoy on iPhone Duo at #{sha}", conclusion: "success" }])
  end

  # A release waited for a Mac twice, for Feel and then for the build (ourostack/apple-distribution-kit#1097).
  def test_a_release_builds_beside_feel_and_only_the_hand_out_waits_for_it
    jobs = workflow("testflight.yml").fetch("jobs")
    build = jobs.fetch("build-internal")
    hand_out = jobs.fetch("publish-internal")
    assert_equal "release-gate", build.fetch("needs"), "waiting for Feel here is the second wait for a Mac"
    assert_equal "xcode-27", build.fetch("runs-on")
    assert_equal "ubuntu-24.04", hand_out.fetch("runs-on")
    halves = jobs.to_h { |id, job| [id, Array(job["steps"]).filter_map { |step| step["run"].to_s[/ci-publish-testflight\.sh (\w+)/, 1] }] }
    assert_equal({ "build-internal" => ["build"], "publish-internal" => ["testers"] }, halves.reject { |_, runs| runs.empty? })

    # A name misspelled here hands testers nothing.
    upload = build.fetch("steps").find { |step| step["run"].to_s.include?("ci-publish-testflight.sh") }
    given = hand_out.fetch("steps").find { |step| step["run"].to_s.include?("ci-publish-testflight.sh") }.fetch("env")
    { "build" => "SPOONJOY_TESTFLIGHT_BUILD_NUMBER", "version" => "SPOONJOY_TESTFLIGHT_VERSION" }.each do |output, variable|
      assert_equal "${{ steps.#{upload.fetch("id")}.outputs.#{output} }}", build.dig("outputs", output)
      assert_equal "${{ needs.build-internal.outputs.#{output} }}", given.fetch(variable)
    end
  end

  # Runs the step as written, with a gh that answers from the jobs given.
  def feel_answer(jobs, sha, said:, jobs_seen:)
    step = jobs.fetch("feel-passed").fetch("steps").fetch(0)
    Dir.mktmpdir do |dir|
      File.write("#{dir}/jobs.json", JSON.generate(jobs: jobs_seen)) if jobs_seen
      File.write("#{dir}/gh", "#!/bin/sh\nexec jq -r \"$4\" '#{dir}/jobs.json'\n")
      File.chmod(0o755, "#{dir}/gh")
      fresh = step.fetch("env").fetch("FRESH").sub("${{ needs.release-gate.outputs.source_sha }}", sha)
      env = { "PATH" => "#{dir}:#{ENV.fetch("PATH")}", "GITHUB_OUTPUT" => "#{dir}/out", "SAID" => said, "RESULT" => "failure", "JOBS" => "jobs", "FRESH" => fresh }
      File.write("#{dir}/out", "")
      _, err, status = Open3.capture3(env, "bash", "-c", step.fetch("run"))
      assert status.success?, err
      File.read("#{dir}/out")
    end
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
    ios = workflow("testflight.yml").fetch("jobs").fetch("build-internal").fetch("steps")
    assert_equal "steps.candidate.outputs.superseded != 'true'", ios.find { |step| step["name"] == "Install pinned source Ruby bundle" }.fetch("if"),
                 "the iOS job never waits for the Mac target check"
    refute_match(/steps\.candidate\.outputs\.superseded/, steps[(gate_index + 1)..].map { |step| step.fetch("if", "") }.join("\n"))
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
