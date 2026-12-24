# frozen_string_literal: true

# Run: ruby scripts/test/verify_testflight_release_candidate_test.rb
require "minitest/autorun"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"
require_relative "../verify-testflight-release-candidate"

class VerifyTestFlightReleaseCandidateTest < Minitest::Test
  SOURCE = "a" * 40
  MAIN = "b" * 40

  Evidence = Struct.new(:ancestor) do
    def checked_out_sha
      VerifyTestFlightReleaseCandidateTest::SOURCE
    end

    def main_ref
      { "object" => { "sha" => VerifyTestFlightReleaseCandidateTest::MAIN } }
    end

    def main_ancestor?(_source, _main)
      ancestor
    end
  end

  def verify(dir, superseded_ok:, ancestor: true, allow_rollback: false)
    TestFlightReleaseCandidateVerifier.new(
      source_sha: SOURCE, repository: "spoonjoy/spoonjoy-apple", allow_rollback: allow_rollback,
      rollback_reason: allow_rollback ? "test" : "", rollback_notes: "", output_dir: dir,
      evidence: Evidence.new(ancestor), superseded_ok: superseded_ok, github_output: File.join(dir, "out")
    ).verify
  end

  def test_automatic_run_skips_when_main_has_moved_past_it
    Dir.mktmpdir do |dir|
      assert verify(dir, superseded_ok: true)["superseded"]
      assert_includes File.read(File.join(dir, "out")), "superseded=true"
      assert File.exist?(File.join(dir, "testflight-release-candidate-superseded.json"))
    end
  end

  def test_manual_run_still_needs_an_explicit_rollback
    Dir.mktmpdir do |dir|
      error = assert_raises(CandidateVerificationError) { verify(dir, superseded_ok: false) }
      assert_match(/not current main/, error.message)
    end
  end

  def test_a_commit_off_main_is_never_superseded
    Dir.mktmpdir do |dir|
      error = assert_raises(CandidateVerificationError) { verify(dir, superseded_ok: true, ancestor: false) }
      assert_match(/not an ancestor of main/, error.message)
    end
  end

  # main is the only thing that ships: a fix for a version with App Review merges to main like any other.
  def test_only_main_commits_are_candidates
    refute_includes TestFlightReleaseCandidateVerifier.instance_method(:initialize).parameters.map(&:last), :release_branch
    refute_match(/release.branch/i, File.read(File.expand_path("../verify-testflight-release-candidate.rb", __dir__)))
  end

  # Runs each verify step of testflight.yml, word for word, against recorded evidence: the options it passes must be the
  # ones the script takes, or every automatic publish fails.
  def verify_steps
    workflow = YAML.safe_load(File.read(File.expand_path("../../.github/workflows/testflight.yml", __dir__)), aliases: true)
    steps = workflow.fetch("jobs").values.flat_map { |job| job["steps"] || [] }
    steps.select { |step| step["run"].to_s.include?("verify-testflight-release-candidate.rb") }
  end

  def run_step(dir, run, conclusion: "success", main: SOURCE, env: {})
    time = "2026-12-24T00:00:00Z"
    { "checked-out-sha.txt" => SOURCE, "is-main-ancestor.txt" => "true",
      "main-ref.json" => { "object" => { "sha" => main } },
      "runs.json" => { "workflow_runs" => [{ "id" => 7, "run_number" => 3, "run_attempt" => 1, "head_sha" => SOURCE,
                                              "head_branch" => "main", "event" => "push",
                                              "path" => ".github/workflows/native.yml", "status" => "completed",
                                              "conclusion" => conclusion, "created_at" => time, "updated_at" => time }] },
      "jobs.json" => { "jobs" => (GreenCommit::REQUIRED_CHECKS + ["TestFlight release note"]).map do |name|
        { "name" => name, "status" => "completed", "conclusion" => "success" }
      end },
      "artifacts.json" => { "artifacts" => [{ "id" => 9, "name" => "testflight-release-notes-#{SOURCE}", "expired" => false }] },
      "testflight-release-notes.json" => { "schemaVersion" => 1, "sourceSha" => SOURCE, "nativeRunId" => 7,
                                             "nativeRunAttempt" => 1, "generatedAt" => time, "notes" => "A tale." } }
      .each { |name, content| File.write(File.join(dir, name), content.is_a?(String) ? content : JSON.generate(content)) }
    script = File.expand_path("../verify-testflight-release-candidate.rb", __dir__)
    command = run.sub("../scripts/verify-testflight-release-candidate.rb", '"$RUBY" "$SCRIPT" --fixture-dir "$FIXTURES"')
    Open3.capture2e({ "RUBY" => RbConfig.ruby, "SCRIPT" => script, "FIXTURES" => dir, "SOURCE_SHA" => SOURCE,
                      "GITHUB_REPOSITORY" => "spoonjoy/spoonjoy-apple", "GITHUB_OUTPUT" => File.join(dir, "out"),
                      "ALLOW_ROLLBACK" => "false", "SUPERSEDED_OK" => "true", "ROLLBACK_REASON" => "",
                      "ROLLBACK_NOTES" => "" }.merge(env), "bash", "-c", command, chdir: dir)
  end

  def test_the_workflows_own_command_accepts_green_and_refuses_red
    assert_equal 2, verify_steps.length, "one for the iPhone build, one for the Mac build"
    verify_steps.each do |step|
      run = step["run"]
      used = run.scan(/\$\{?([A-Z_]+)/).flatten.uniq.grep_v(/\AGITHUB_/)
      assert_empty used - step["env"].keys, "the step must set every variable its command reads"
      Dir.mktmpdir do |dir|
        out, status = run_step(dir, run)
        assert status.success?, out
        assert_match(/^native_run_id=7$/, File.read(File.join(dir, "out")))
      end
      Dir.mktmpdir do |dir|
        out, status = run_step(dir, run, conclusion: "failure")
        refute status.success?, out
        assert_match(/was not successful/, out)
      end
      Dir.mktmpdir do |dir|
        out, status = run_step(dir, run, main: MAIN)
        assert status.success?, out
        assert_match(/^superseded=true$/, File.read(File.join(dir, "out")))
      end
      Dir.mktmpdir do |dir|
        out, status = run_step(dir, run, main: MAIN, env: { "ALLOW_ROLLBACK" => "true", "SUPERSEDED_OK" => "false",
                                                             "ROLLBACK_REASON" => "a bad build" })
        assert status.success?, out
        assert_match(/^native_run_id=7$/, File.read(File.join(dir, "out")))
      end
    end
  end

  class FakeRunner
    attr_reader :calls

    def initialize(present:)
      @present = present
      @calls = []
    end

    def capture(*arguments, allowed_statuses: [0])
      @calls << arguments
      status = arguments[1] == "cat-file" && !@present ? 128 : 0
      CommandRunner::Result.new(stdout: "", stderr: "", status: status)
    end
  end

  def test_fetches_main_when_the_checkout_predates_it
    runner = FakeRunner.new(present: false)
    assert LiveCandidateEvidence.new(repository: "o/r", output_dir: Dir.tmpdir, runner: runner).main_ancestor?(SOURCE, MAIN)
    assert_includes runner.calls, ["git", "fetch", "--no-tags", "--quiet", "origin", MAIN]
  end

  def test_skips_the_fetch_when_main_is_already_present
    runner = FakeRunner.new(present: true)
    LiveCandidateEvidence.new(repository: "o/r", output_dir: Dir.tmpdir, runner: runner).main_ancestor?(SOURCE, MAIN)
    refute(runner.calls.any? { |call| call[1] == "fetch" })
  end
end
