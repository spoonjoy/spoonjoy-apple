# frozen_string_literal: true

# Run: ruby scripts/test/ouro_ui_pin_test.rb
require "fileutils"
require "minitest/autorun"
require "open3"
require "tmpdir"
require "yaml"
require_relative "../lib/ouro_ui_pin"

class OuroUIPinTest < Minitest::Test
  def package(requirement)
    %(dependencies: [\n    .package(url: "https://github.com/ourostack/ouro-ui-apple.git", #{requirement})\n])
  end

  def test_a_release_is_an_exact_version
    assert_equal({ "kind" => "exactVersion", "version" => "0.2.1" }, OuroUIPin.requirement(package(%(exact: "0.2.1"))))
  end

  def test_a_release_candidate_is_an_exact_version
    assert_equal({ "kind" => "exactVersion", "version" => "0.3.0-rc.2" }, OuroUIPin.requirement(package(%(exact: "0.3.0-rc.2"))))
  end

  def test_a_full_commit_is_a_revision
    sha = "3f448500423e9f05acf31c9f52902776b56b7c6e"
    assert_equal({ "kind" => "revision", "revision" => sha }, OuroUIPin.requirement(package(%(revision: "#{sha}"))))
  end

  def test_anything_that_can_move_is_refused
    assert_nil OuroUIPin.requirement(package(%(branch: "main")))
    assert_nil OuroUIPin.requirement(package(%(from: "0.2.1")))
    assert_nil OuroUIPin.requirement(package(%(revision: "3f44850")))
    assert_nil OuroUIPin.requirement(package(%(exact: "0.3")))
    assert_nil OuroUIPin.requirement(package(%("0.2.1"..."0.3.0")))
  end

  def test_the_repository_pin_is_exact
    assert OuroUIPin.requirement(File.read(File.expand_path("../../Package.swift", __dir__)))
  end

  def test_a_workflow_names_a_release_by_its_tag_and_a_commit_as_it_is
    sha = "3f448500423e9f05acf31c9f52902776b56b7c6e"
    assert_equal "v0.2.1", OuroUIPin.ref(package(%(exact: "0.2.1")))
    assert_equal sha, OuroUIPin.ref(package(%(revision: "#{sha}")))
    assert_nil OuroUIPin.ref(package(%(branch: "main")))
  end

  CALLERS = { "testflight.yml" => %w[release-gate feel], "feel-each-build.yml" => %w[build feel] }.freeze
  ROOT = File.expand_path("../..", __dir__)

  def workflow(name) = YAML.load_file(File.join(ROOT, ".github/workflows", name), aliases: true)

  # What the job that reads the version does with a Package.swift: whether it passed, what it hands on and what it said.
  def read_version(name, package_swift)
    step = workflow(name).dig("jobs", CALLERS.fetch(name)[0], "steps").find { |each| each["id"] == "kit" }
    Dir.mktmpdir do |dir|
      FileUtils.cp_r(File.join(ROOT, "scripts"), dir)
      FileUtils.mkdir(File.join(dir, "tested"))
      pinned = name == "testflight.yml" ? "tested/Package.swift" : "Package.swift"
      File.write(File.join(dir, pinned), package_swift) if package_swift
      output = File.join(dir, "output")
      FileUtils.touch(output)
      said, status = Open3.capture2e({ "GITHUB_OUTPUT" => output }, "bash", "-e", "-c", step.fetch("run"), chdir: dir)
      [status.success?, File.read(output), said]
    end
  end

  # Ouro Current moves Package.swift and can't edit a workflow, so a version written in one would stay behind (#738).
  def test_the_phone_checks_run_the_scripts_of_the_version_package_swift_pins
    sha = "3f448500423e9f05acf31c9f52902776b56b7c6e"
    CALLERS.each_key do |name|
      assert_equal [true, "ref=#{sha}\n", ""], read_version(name, package(%(revision: "#{sha}"))), name
      assert_equal [true, "ref=v1.22.0\n", ""], read_version(name, package(%(exact: "1.22.0"))), name
    end
  end

  # Main's workflow needs scripts an old build's version can lack, so only a rollback is checked with today's.
  def test_only_a_rollback_is_checked_with_the_version_main_pins_today
    released, today = "a" * 40, "b" * 40
    select = workflow("testflight.yml").dig("jobs", "release-gate", "steps").find { |step| step["id"] == "select" }
    chosen = lambda do |event, rollback|
      Dir.mktmpdir do |dir|
        # A stand-in for GitHub's answer that main's newest commit is the released one.
        File.write(File.join(dir, "gh"), "#!/bin/sh\necho #{released}\n", perm: 0o755)
        output, summary = %w[output summary].map { |file| File.join(dir, file).tap { |path| FileUtils.touch(path) } }
        env = { "PATH" => "#{dir}:#{ENV.fetch("PATH")}", "GITHUB_REPOSITORY" => "o/r", "GITHUB_SHA" => today, "GITHUB_OUTPUT" => output,
                "GITHUB_STEP_SUMMARY" => summary, "EVENT_NAME" => event, "RUN_HEAD_SHA" => released, "SOURCE_SHA" => released,
                "ALLOW_ROLLBACK" => rollback, "ROLLBACK_REASON" => "a broken build", "ROLLBACK_NOTES" => "Back to Tuesday's build." }
        said, status = Open3.capture2e(env, "bash", "-c", select.fetch("run"))
        assert status.success?, said
        outputs = File.readlines(output, chomp: true).to_h { |line| line.split("=", 2) }
        assert_equal released, outputs["source_sha"], "the build that goes out"
        outputs["kit_from"]
      end
    end
    assert_equal released, chosen.call("workflow_run", "")
    assert_equal released, chosen.call("workflow_dispatch", "false")
    assert_equal today, chosen.call("workflow_dispatch", "true")
  end

  def test_a_pin_in_a_comment_is_not_read
    assert_equal "v1.22.0", OuroUIPin.ref(%(// .package(url: "#{OuroUIPin::URL}", exact: "0.4.0")\n#{package(%(exact: "1.22.0"))}))
    assert_nil OuroUIPin.ref(%(/* .package(url: "#{OuroUIPin::URL}",\n exact: "0.4.0") */\n/* #{package(%(exact: "0.4.0"))} */\n#{package(%(branch: "main"))}))
  end

  # An empty ref would check out main, so a version nobody can read stops the build.
  def test_a_version_that_cannot_be_read_stops_the_phone_checks
    CALLERS.each_key do |name|
      [package(%(branch: "main")), package(%(exact: "1.0.0")) * 2, "let package = 1", "", nil].each do |package_swift|
        passed, handed_on, said = read_version(name, package_swift)
        refute passed, "#{name} with #{package_swift.inspect}"
        assert_empty handed_on
        assert_includes said, "::error title=No Ouro UI for Apple version::"
      end
    end
  end

  def test_each_phone_check_takes_the_version_it_should_with_read_access_only
    calling = Dir[File.join(ROOT, ".github/workflows/*.{yml,yaml}")].select { |path| File.read(path).match?(%r{uses:\s*["']?ourostack/ouro-ui-apple}) }
    assert_equal CALLERS.keys.sort, calling.map { |path| File.basename(path) }.sort
    CALLERS.each do |name, (reads, phones)|
      jobs = workflow(name).fetch("jobs")
      call = jobs.fetch(phones)
      assert_equal "ourostack/ouro-ui-apple/.github/workflows/feel-phones.yml@main", call.fetch("uses")
      assert_equal "${{ needs.#{reads}.outputs.kit }}", call.dig("with", "tooling-ref")
      assert_equal({ "contents" => "read" }, call.fetch("permissions"), "main's workflow could use any access given here")
      refute call.key?("secrets"), name
      assert_equal "${{ steps.kit.outputs.ref }}", jobs.dig(reads, "outputs", "kit")
      steps = jobs.dig(reads, "steps")
      # A read that's skipped or allowed to fail hands on an empty ref.
      reading = steps.last(name == "testflight.yml" ? 3 : 2)
      assert_equal "kit", reading.last["id"], name
      reading.each do |step|
        refute step.key?("continue-on-error"), "#{name}: #{step["name"]}"
        assert_equal call["if"].to_s.sub("needs.#{reads}.outputs", "steps.select.outputs"), step["if"].to_s, "#{name}: read whenever the phones run"
      end
      # The gate reads the version of the build going out, except for a rollback. The check after a release always reads
      # today's: after a rollback, the old build's can lack scripts main's workflow runs, and it would fail for nothing.
      from = { "ref" => "${{ github.sha }}", "sparse-checkout" => "scripts", "persist-credentials" => false }
      # The script always comes from main: a rolled-back commit can be older than the script.
      assert_equal from, reading[0].fetch("with"), "#{name}: where the script comes from"
      if name == "testflight.yml"
        assert_equal({ "ref" => "${{ steps.select.outputs.kit_from }}", "path" => "tested", "sparse-checkout" => "/Package.swift",
                       "sparse-checkout-cone-mode" => false, "persist-credentials" => false }, reading[1].fetch("with"), "whose version the phones run")
        assert_equal "${{ inputs.allow_rollback }}", jobs.dig(reads, "env", "ALLOW_ROLLBACK"), "only somebody who asks gets a rollback"
      end
      [reads, phones].each { |job| refute jobs.fetch(job).key?("continue-on-error"), "#{name}: #{job}" }
    end
  end

  def test_saving_the_pages_can_only_read_and_write_issues
    pages = workflow("feel-each-build.yml").dig("jobs", "pages")
    assert_equal "ourostack/ouro-ui-apple/.github/workflows/feel-phones.yml@main", pages.fetch("uses")
    assert_equal "${{ needs.build.outputs.kit }}", pages.dig("with", "tooling-ref")
    assert_equal true, pages.dig("with", "pages-only"), "a page that won't save would fail the run"
    assert_equal({ "contents" => "read", "actions" => "read", "issues" => "write" }, pages.fetch("permissions"))
    refute pages.key?("secrets")
  end
end
