# frozen_string_literal: true

# Run: ruby scripts/test/borrow_mac_test.rb
require "minitest/autorun"
require "minitest/mock"
require "tmpdir"
require "yaml"
require_relative "../borrow-mac"

class BorrowMacTest < Minitest::Test
  SHA = "a" * 40
  MAC = { "runner_name" => "GitHub Actions 1", "steps" => [{ "status" => "completed" }] }.freeze
  UNPLACED = { "conclusion" => "cancelled", "runner_name" => "", "steps" => [] }.freeze
  DEAD = { "conclusion" => "cancelled", "runner_name" => "GitHub Actions 1", "steps" => [{ "status" => "in_progress" }] }.freeze

  def title(try) = "app-bundle at #{SHA} (app-bundle-7-2-#{try})"

  # Plays GitHub. `ends` is how each try's run ends: [conclusion, job]. `started` says whether a try's run ever shows up;
  # `drops` is how many requests GitHub refuses first. Returns [requests sent, whether it passed, the run downloaded].
  def borrow(ends: [["success", MAC]], started: ->(_) { true }, drops: 0, argv: %w[run app-bundle journeys=true])
    sent = []
    downloaded = nil
    try = -> { sent.count { |request| request["event_type"] == "app-bundle" } }
    gh = lambda do |*args, token: nil, input: nil|
      raise "HTTP 502" if (drops -= 1) >= 0
      if args[1].end_with?("/dispatches")
        assert_equal "app", token
        sent << JSON.parse(input)
      elsif args[0] == "run"
        downloaded = args[2]
      elsif args[1].include?("/runs?")
        # Another attempt's run is always listed too.
        titles = [title(try.call).sub("7-2", "7-1"), (title(try.call) if started.call(try.call))].compact
        next JSON.generate("workflow_runs" => titles.each_with_index.map { |t, i| { "id" => i * try.call, "display_title" => t, "html_url" => "u" } })
      elsif args[1].end_with?("/jobs")
        next JSON.generate("jobs" => [ends[try.call - 1][1]])
      else
        next JSON.generate("status" => "completed", "conclusion" => ends[try.call - 1][0])
      end
      ""
    end
    passed = true
    Dir.mktmpdir do |dir|
      env = { "GITHUB_RUN_ID" => "7", "GITHUB_RUN_ATTEMPT" => "2", "GITHUB_SHA" => SHA, "BORROW_TOKEN" => "app", "RUNNER_TEMP" => dir }
      File.write(File.join(dir, "borrowed-id"), "app-bundle-7-2-1") if argv == %w[stop]
      capture_io do
        BorrowMac.stub(:gh, gh) { BorrowMac.stub(:pause, nil) { BorrowMac.main(argv, env) } }
      rescue SystemExit => e
        passed = e.success?
      end
    end
    [sent, passed, downloaded]
  end

  def test_asks_for_this_commit_and_passes_with_its_own_run
    sent, passed, downloaded = borrow
    assert_equal [{ "event_type" => "app-bundle",
                    "client_payload" => { "id" => "app-bundle-7-2-1", "sha" => SHA, "journeys" => "true" } }], sent
    assert passed
    assert_equal "1", downloaded
  end

  def test_a_build_that_fails_is_never_tried_again
    [["failure", MAC], ["cancelled", MAC.merge("conclusion" => "cancelled")], ["timed_out", MAC]].each do |ending|
      sent, passed, downloaded = borrow(ends: [ending, ["success", MAC]])
      refute passed, ending.first
      assert_nil downloaded
      assert_equal 1, sent.size
    end
  end

  def test_a_build_github_lost_is_asked_for_again_up_to_three_times
    [UNPLACED, DEAD].each do |job|
      sent, passed, downloaded = borrow(ends: [["cancelled", job], ["success", MAC]])
      assert passed
      assert_equal "2", downloaded
      assert_equal %w[app-bundle-7-2-1 app-bundle-7-2-2], sent.map { |request| request["client_payload"]["id"] }
    end
    sent, passed, = borrow(ends: [["cancelled", UNPLACED]] * 4)
    refute passed
    assert_equal 3, sent.size
  end

  def test_a_run_github_never_started_is_stopped_and_asked_for_again
    sent, passed, = borrow(ends: [nil, ["success", MAC]], started: ->(try) { try == 2 })
    assert passed
    assert_equal [%w[app-bundle app-bundle-7-2-1], %w[stop app-bundle-7-2-1], %w[app-bundle app-bundle-7-2-2]],
                 (sent.map { |request| [request["event_type"], request["client_payload"]["id"]] })
  end

  def test_a_request_github_drops_is_sent_again
    assert borrow(drops: 3)[1]
  end

  def test_a_cancelled_run_stops_the_mac_it_borrowed
    sent, = borrow(argv: %w[stop])
    assert_equal %w[stop app-bundle-7-2-1], [sent[0]["event_type"], sent[0]["client_payload"]["id"]]
  end

  # App bundle builds on a Mac of its own or on a borrowed one, never neither, and a cancelled one gives the Mac back.
  def test_native_builds_exactly_once_and_stops_what_it_borrowed
    native = YAML.safe_load(File.read(File.join(__dir__, "../../.github/workflows/native.yml"))).fetch("jobs")
    job = native.fetch("app-bundle")
    condition = ->(command) { job.fetch("steps").find { |step| step["run"].to_s.include?(command) }.fetch("if") }
    assert_equal "needs.mac-runner.outputs.mac != 'borrowed'", condition.call("scripts/app-bundle.sh")
    assert_equal "needs.mac-runner.outputs.mac == 'borrowed'", condition.call("borrow-mac.rb run app-bundle journeys=\"$COMPILE_JOURNEYS\"")
    assert_equal "cancelled() && needs.mac-runner.outputs.mac == 'borrowed'", condition.call("borrow-mac.rb stop")
    assert_equal "${{ github.event_name == 'pull_request' }}", job.fetch("env").fetch("COMPILE_JOURNEYS")
    assert_includes native.fetch("mac-runner").fetch("steps").last.fetch("env").fetch("CAN_BORROW"), "secrets.OURO_CURRENT_PRIVATE_KEY != ''"
  end
end
