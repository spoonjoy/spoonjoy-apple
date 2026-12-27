# frozen_string_literal: true

# Run: ruby scripts/test/green_commit_test.rb
#
# Publish only from green: TestFlight acts on a commit only
# after its own Native push run passed every check main requires.
require "minitest/autorun"
require "yaml"
require_relative "../lib/green_commit"

class GreenCommitTest < Minitest::Test
  SHA = "a" * 40
  ROOT = File.expand_path("../..", __dir__)

  def queue_run(changes = {})
    { "id" => 5, "head_sha" => SHA, "event" => "merge_group", "path" => ".github/workflows/native.yml" }.merge(changes)
  end

  def green_jobs(names = GreenCommit::REQUIRED_CHECKS)
    names.map { |name| { "name" => name, "status" => "completed", "conclusion" => "success" } }
  end

  # The queue passed the same commit, so a push run skips the Mac checks and the queue's results stand in for them.
  def test_a_skipped_check_counts_only_when_the_queue_passed_every_check_on_that_commit
    skipped = green_jobs.map { |job| job["name"] == "Contracts" ? job : job.merge("conclusion" => "skipped") }
    check = lambda do |queue_jobs, run: queue_run|
      GreenCommit.with_queue_checks(skipped, [run], sha: SHA) { queue_jobs }
    end
    assert_equal green_jobs, check.(green_jobs)
    GreenCommit::REQUIRED_CHECKS.each do |name|
      red = green_jobs.map { |job| job["name"] == name ? job.merge("conclusion" => "cancelled") : job }
      assert_equal skipped, check.(red), name
      assert_equal skipped, check.(green_jobs.reject { |job| job["name"] == name }), name
    end
    assert_equal skipped, check.(green_jobs, run: queue_run("head_sha" => "b" * 40))
    assert_equal skipped, check.(green_jobs, run: queue_run("event" => "pull_request"))
    assert_equal skipped, check.(green_jobs, run: queue_run("path" => ".github/workflows/other.yml"))
  end

  def test_the_queues_pass_never_hides_a_check_that_failed_on_main
    failed = green_jobs.map { |job| job["name"] == "App bundle" ? job.merge("conclusion" => "failure") : job }
    assert_equal failed, GreenCommit.with_queue_checks(failed, [queue_run], sha: SHA) { green_jobs }
  end

  # An explicit TestFlight rollback may select a main commit from before Reins journeys (#212).
  def test_an_explicit_rollback_may_lack_reins_journeys_but_never_fail_it
    old = green_jobs(GreenCommit::REQUIRED_CHECKS - ["Reins journeys"])
    assert_equal GreenCommit::REQUIRED_CHECKS - ["Reins journeys"], GreenCommit.required_for(old, rollback: true)
    assert_equal GreenCommit::REQUIRED_CHECKS, GreenCommit.required_for(old)
    failed = old + [{ "name" => "Reins journeys", "status" => "completed", "conclusion" => "failure" }]
    assert_includes GreenCommit.required_for(failed, rollback: true), "Reins journeys"
    verifier = File.read(File.join(ROOT, "scripts/verify-testflight-release-candidate.rb"))
    assert_match(/validate_required_jobs\(run\.fetch\("id"\), require_release_note: !explicit_rollback_notes, rollback: rollback\)/, verifier)
  end

  def test_required_checks_match_natives_job_names
    native = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/native.yml")))
    names = native.fetch("jobs").values.map { |job| job["name"] }
    GreenCommit::REQUIRED_CHECKS.each { |name| assert_includes names, name }
    agents = File.read(File.join(ROOT, "AGENTS.md"))
    GreenCommit::REQUIRED_CHECKS.each { |name| assert_includes agents, "`#{name}`" }
  end

  def test_testflight_publishes_only_a_green_commit
    testflight = File.read(File.join(ROOT, "scripts/verify-testflight-release-candidate.rb"))
    assert_includes testflight, "GreenCommit::REQUIRED_CHECKS"
  end
end
