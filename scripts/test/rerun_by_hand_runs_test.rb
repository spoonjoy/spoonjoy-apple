# frozen_string_literal: true

require "minitest/autorun"
require "minitest/mock"
require "yaml"
require_relative "../rerun-by-hand-runs"

class RerunByHandRunsTest < Minitest::Test
  UNPLACED = "The job was not acquired by Runner of type hosted even after multiple attempts"

  def job(name, conclusion, id: 1, runner: "") = { "id" => id, "name" => name, "conclusion" => conclusion, "runner_name" => runner }

  # What main does with one ended run: the runs it reran.
  def outcome(jobs:, run: {}, message: UNPLACED, head: "abc", event: "workflow_dispatch", status: "failure", later: [], later_job: "Duo journeys")
    run = { "id" => 7, "name" => "Journeys", "head_branch" => "probe/x", "head_sha" => "abc", "run_attempt" => 1, "workflow_id" => 3,
            "updated_at" => (Time.now - 600).utc.iso8601 }.merge(run)
    reran = []
    answer = lambda do |*args, **|
      next reran << args if args.first == "run"

      case args.join(" ")
      when /event=#{event}&status=#{status}/ then JSON.generate("workflow_runs" => [run])
      when /actions\/runs\?/ then JSON.generate("workflow_runs" => [])
      when /workflows\/3\/runs\?head_sha=abc/ then JSON.generate("workflow_runs" => [run, *later])
      when /runs\/8\/jobs\?/ then JSON.generate([{ "jobs" => [job("Duo journeys", "skipped"), job(later_job, nil)] }])
      when /\/jobs\?/ then JSON.generate([{ "jobs" => jobs }])
      when /annotations/ then JSON.generate([{ "message" => message }])
      when /matching-refs/ then JSON.generate(head ? [{ "ref" => "refs/heads/probe/x-2", "object" => { "sha" => "abc" } }, { "ref" => "refs/heads/#{run['head_branch']}", "object" => { "sha" => head } }] : [])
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

  def test_pushed_and_cancelled_runs_start_again_too
    [%w[push failure], %w[workflow_dispatch cancelled]].each do |event, status|
      refute_empty outcome(jobs: [job("Duo journeys", "cancelled")], event: event, status: status), event
    end
  end

  def test_a_parity_sheet_left_without_pictures_does_not_stop_the_restart
    sheet = job("Parity sheet", "failure", id: 2, runner: "GitHub Actions 1")
    refute_empty outcome(jobs: [job("Duo journeys", "cancelled"), sheet])
    refute_empty outcome(jobs: [job("Parity capture (ipad)", "cancelled"), sheet])
    assert_empty outcome(jobs: [job("Siri journey", "cancelled"), sheet]), "a sheet that had its pictures really failed"
  end

  def test_a_phone_that_passed_on_a_fresh_runner_is_not_tested_again
    fresh = ->(conclusion) { job("Typing on iPhone Duo, on a fresh runner", conclusion, id: 2, runner: "GitHub Actions 1") }
    assert_empty outcome(jobs: [job("Typing on iPhone Duo", "cancelled"), fresh.call("success")])
    refute_empty outcome(jobs: [job("Typing on iPhone Duo", "cancelled"), job("Mac 1", "cancelled", id: 3), fresh.call("success")])
    assert_empty outcome(jobs: [job("Typing on iPhone Duo", "cancelled"), fresh.call("failure")])
  end

  def test_a_run_started_again_since_is_left_alone
    assert_empty outcome(jobs: [job("Duo journeys", "cancelled")], later: [{ "id" => 8, "head_branch" => "probe/x" }])
    refute_empty outcome(jobs: [job("Duo journeys", "cancelled")], later: [{ "id" => 8, "head_branch" => "probe/y" }])
    refute_empty outcome(jobs: [job("Duo journeys", "cancelled")], later: [{ "id" => 8, "head_branch" => "probe/x" }], later_job: "Mac 1"),
                 "a later run of something else doesn't test it"
  end

  def test_the_sweep_runs_it
    wf = YAML.safe_load(File.read(File.expand_path("../../.github/workflows/rerun-unplaced-mac-jobs.yml", __dir__)))
    step = wf["jobs"]["sweep"]["steps"].find { |s| s["run"] == "ruby scripts/rerun-by-hand-runs.rb" }
    assert_equal "${{ !cancelled() }}", step["if"], "a failed sweep doesn't stop it"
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
