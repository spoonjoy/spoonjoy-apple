# frozen_string_literal: true

require "minitest/autorun"
require "minitest/mock"
require_relative "../rerun-by-hand-runs"

class RerunByHandRunsTest < Minitest::Test
  UNPLACED = "The job was not acquired by Runner of type hosted even after multiple attempts"

  def job(name, conclusion, id: 1, runner: "") = { "id" => id, "name" => name, "conclusion" => conclusion, "runner_name" => runner }

  # What main does with one ended run: the runs it reran.
  def outcome(jobs:, run: {}, message: UNPLACED, head: "abc")
    run = { "id" => 7, "name" => "Journeys", "head_branch" => "probe/x", "head_sha" => "abc", "run_attempt" => 1,
            "updated_at" => (Time.now - 600).utc.iso8601 }.merge(run)
    reran = []
    answer = lambda do |*args, **|
      next reran << args if args.first == "run"

      case args.join(" ")
      when /event=workflow_dispatch&status=failure/ then JSON.generate("workflow_runs" => [run])
      when /actions\/runs\?/ then JSON.generate("workflow_runs" => [])
      when /\/jobs\?/ then JSON.generate([{ "jobs" => jobs }])
      when /annotations/ then JSON.generate([{ "message" => message }])
      when /matching-refs/ then JSON.generate(head ? [{ "ref" => "refs/heads/probe/x-2", "object" => { "sha" => "abc" } }, { "ref" => "refs/heads/probe/x", "object" => { "sha" => head } }] : [])
      else flunk("unexpected call: #{args}")
      end
    end
    capture_io { RerunUnplacedMacJobs.stub(:gh, answer) { RerunByHandRuns.main("GITHUB_REPOSITORY" => "o/r") } }
    reran
  end

  def test_a_run_github_never_gave_a_mac_starts_again
    reran = outcome(jobs: [job("Duo journeys", "cancelled"), job("Siri journey", "skipped"), job("Build", "success", runner: "GitHub Actions 1")])
    assert_equal [["run", "rerun", "7", "--failed", "--repo", "o/r"]], reran
  end

  def test_a_run_that_tested_something_and_failed_is_left_alone
    assert_empty outcome(jobs: [job("Mac 1", "cancelled"), job("Mac 2", "failure", id: 2, runner: "GitHub Actions 1")])
  end

  def test_a_run_somebody_cancelled_is_left_alone
    assert_empty outcome(jobs: [job("Duo journeys", "cancelled")], message: "The run was canceled by @someone.")
    assert_empty outcome(jobs: [job("Duo journeys", "cancelled", runner: "GitHub Actions 1")])
  end

  def test_a_run_whose_branch_moved_on_or_is_gone_is_left_alone
    ["def", nil].each { |head| assert_empty outcome(jobs: [job("Duo journeys", "cancelled")], head: head) }
  end

  def test_main_old_runs_and_the_last_attempt_are_left_alone
    [{ "head_branch" => "main" }, { "updated_at" => (Time.now - 13 * 3600).utc.iso8601 }, { "run_attempt" => 10 }].each do |run|
      assert_empty outcome(jobs: [job("Duo journeys", "cancelled")], run: run), run.inspect
    end
  end

  def test_a_run_that_uploads_a_build_is_never_rerun_from_here
    assert_empty outcome(jobs: [job("Upload Mac App Store build", "cancelled")])
  end
end
