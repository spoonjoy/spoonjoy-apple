# frozen_string_literal: true

# Run: ruby scripts/test/daily_walks_test.rb
require "minitest/autorun"
require_relative "../daily-walks"

class DailyWalksTest < Minitest::Test
  TWO_PHONES = DailyWalks::WALKS.fetch("two-phones")
  NOW = Time.utc(2026, 12, 28, 12)

  class FakeIssues
    attr_reader :log

    def initialize(open) = (@open, @log = open, [])
    def open_issue(_title) = @open ? { "number" => 7 } : nil
    def ensure_label = nil
    def create(title, body) = @log << [:create, title, body]
    def comment(number, text) = @log << [:comment, number, text]
    def update(number, fields) = @log << [:update, number, fields]
  end

  # Each run is [hours since it was made, hours since its walk got a Mac or nil, the walk's conclusion].
  # The last one is this run. Returns [what happened, whether it cancelled itself].
  def walk(command, *runs, issue_open: false, due: "success", of: TWO_PHONES)
    ago = ->(hours) { (NOW - (hours * 3600)).iso8601 }
    list = runs.each_with_index.map { |(made, _, _), id| { "id" => id, "created_at" => ago.(made) } }
    jobs = runs.each_with_index.map do |(made, started, conclusion), id|
      { "run_id" => id, "name" => of.job, "conclusion" => conclusion, "runner_name" => started ? "GitHub Actions 1" : "",
        "started_at" => ago.(started || made), "html_url" => "https://example.com/walk", "head_sha" => "abc" }
    end
    cancelled = false
    gh = lambda do |*args|
      case args
      in ["api", %r{/workflows/#{Regexp.escape(of.workflow)}/runs\?branch=main&}] then JSON.generate("workflow_runs" => list)
      in ["api", %r{/actions/runs/(\d+)/jobs}] then JSON.generate("jobs" => [{ "name" => "Due", "conclusion" => "success", "runner_name" => "x" }, jobs[Regexp.last_match(1).to_i]])
      in ["run", "cancel", id, "--repo", "o/r"]
        assert_equal (runs.size - 1).to_s, id, "it cancels only itself"
        cancelled = true
      end
    end
    issues = FakeIssues.new(issue_open)
    walks = DailyWalks.new(walk: of, repo: "o/r", run_id: (runs.size - 1).to_s, issues: issues, gh: gh, now: NOW, pause: ->(_) {})
    @said, = capture_io do
      command == :report ? walks.report(due: due) : walks.due
    rescue RuntimeError
      raise unless cancelled # the real run has ended by then
    end
    [issues.log, cancelled]
  end

  THIS = [0, nil, nil].freeze

  def test_a_scheduled_walk_goes_ahead_only_when_none_ran_in_the_last_12_hours
    goes = ->(*earlier) { !walk(:due, *earlier, THIS).last }
    assert goes.()
    refute goes.([3, 2, "success"])
    refute goes.([3, 2, "failure"]), "a walk that failed ran"
    assert goes.([3, nil, "cancelled"]), "it never got a Mac"
    refute goes.([3, 2, "cancelled"]), "it ran into the job's time limit"
    assert goes.([3, 2, nil]), "it is still running"
    assert goes.([24, 23, "success"]), "yesterday's"
    refute goes.([24, 2, "success"]), "made yesterday, but it got its Mac two hours ago"
    assert goes.([20, 13, "success"]), "yesterday's, after a long wait for its Mac"
    refute walk(:due, [3, 2, "failure"]).last, "someone reran this run"
  end

  def test_a_failed_walk_opens_one_issue_and_a_pass_closes_it
    log, cancelled = walk(:report, [1, 1, "failure"])
    refute cancelled, "a walk that failed stays red"
    assert_equal [[:create, TWO_PHONES.title]], log.map { |entry| entry.first(2) }
    assert_includes log[0][2], "https://example.com/walk"
    # A job stopped at its time limit ends as cancelled, but it had a Mac (run 51650481692).
    log, cancelled = walk(:report, [1, 1, "cancelled"])
    refute cancelled
    assert_equal [:create], log.map(&:first)
    assert_equal [[:comment, 7]], walk(:report, [1, 1, "failure"], issue_open: true)[0].map { |entry| entry.first(2) }

    assert_equal [[], false], walk(:report, [1, 1, "success"])
    log, = walk(:report, [1, 1, "success"], issue_open: true)
    assert_equal [:comment, :update], log.map(&:first)
    assert_equal({ "state" => "closed" }, log[1][2])
  end

  def test_a_walk_that_never_got_a_mac_ends_as_cancelled_and_three_silent_days_open_the_issue
    never = [1, nil, "cancelled"]
    assert_equal [[], true], walk(:report, never), "the schedule is new"
    assert_equal [[], true], walk(:report, [80, 79, "success"], [30, 29, "success"], never)
    assert_equal [[], true], walk(:report, [80, 60, "success"], never), "it got its Mac within three days"
    log, cancelled = walk(:report, [80, nil, "cancelled"], [30, nil, "cancelled"], never)
    assert cancelled
    assert_equal [[:create, TWO_PHONES.title]], log.map { |entry| entry.first(2) }
    assert_equal [[], true], walk(:report, [80, nil, "cancelled"], never, issue_open: true), "it is already said"
    assert_equal [[], true], walk(:report, [1, nil, "failure"]), "a full lane refused it, so it tested nothing (#592)"
  end

  # The org's list of waits goes by these titles. The first ends a wait, and the second mustn't.
  def test_a_walk_that_stops_itself_says_which_kind_it_was
    said = lambda do |command, *runs|
      walk(command, *runs)
      @said.lines.grep(/^::notice/).map { |line| line[/title=(.*?)::/, 1] }
    end
    assert_equal ["Already answered"], said.(:due, [3, 2, "failure"], THIS)
    assert_equal ["No answer"], said.(:report, [1, nil, "cancelled"])
    assert_empty said.(:report, [1, 1, "success"])
  end

  def test_a_broken_check_before_the_walk_opens_the_issue_once
    skipped = [1, nil, "skipped"]
    log, cancelled = walk(:report, skipped, due: "failure")
    refute cancelled, "the run stays red"
    assert_equal [:create], log.map(&:first)
    assert_equal [[], false], walk(:report, skipped, due: "failure", issue_open: true)
  end

  def test_each_walk_reads_its_own_runs_and_has_its_own_issue
    DailyWalks::WALKS.each_value do |of|
      assert walk(:due, [3, 2, "success"], THIS, of: of).last
      log, = walk(:report, [1, 1, "failure"], of: of)
      assert_equal of.title, log[0][1]
      assert_includes log[0][2], of.results
      assert_includes log[0][2], "`#{of.workflow}` tries"
    end
    %i[workflow job title label].each { |field| assert_equal DailyWalks::WALKS.size, DailyWalks::WALKS.values.map(&field).uniq.size, field.to_s }
  end

  def test_a_run_github_does_not_cancel_ends_as_a_failure
    gh = ->(*args) { args.first == "api" ? JSON.generate("workflow_runs" => [], "jobs" => []) : "" }
    walks = DailyWalks.new(walk: TWO_PHONES, repo: "o/r", run_id: "1", issues: FakeIssues.new(false), gh: gh, now: NOW, pause: ->(_) {})
    capture_io { assert_raises(RuntimeError) { walks.report(due: "success") } }
  end
end
