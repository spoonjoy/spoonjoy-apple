# frozen_string_literal: true

# Run: ruby scripts/test/borrow_mac_test.rb
require "minitest/autorun"
require "minitest/mock"
require "tmpdir"
require_relative "../borrow-mac"

class BorrowMacTest < Minitest::Test
  SHA = "a" * 40
  TITLE = "app-bundle at #{SHA} (app-bundle-7-2)"

  # Answers gh from a script: `runs` is what each listing shows, `states` what each look at the run says (nil: GitHub
  # refuses the read). Returns [dispatched requests, whether it passed, whether the result was downloaded].
  def borrow(runs: [[TITLE]], states: [%w[queued], %w[in_progress], %w[completed success]], argv: %w[run app-bundle journeys=true])
    dispatched = []
    downloaded = false
    gh = lambda do |*args, token: nil, input: nil|
      if args[1].to_s.end_with?("/dispatches")
        assert_equal "app", token
        dispatched << JSON.parse(input)
        ""
      elsif args.first == "run"
        downloaded = args.include?("5")
        ""
      elsif args[1].include?("?")
        titles = runs.size > 1 ? runs.shift : runs.first
        JSON.generate("workflow_runs" => titles.map { |t| { "id" => 5, "display_title" => t, "html_url" => "https://run" } })
      else
        state = states.shift
        raise "gh api failed: HTTP 502" unless state

        JSON.generate("status" => state[0], "conclusion" => state[1])
      end
    end
    env = { "GITHUB_RUN_ID" => "7", "GITHUB_RUN_ATTEMPT" => "2", "GITHUB_SHA" => SHA, "BORROW_TOKEN" => "app", "RUNNER_TEMP" => "/tmp" }
    passed = true
    capture_io do
      BorrowMac.stub(:gh, gh) { BorrowMac.stub(:pause, nil) { BorrowMac.main(argv, env) } }
    rescue SystemExit => e
      passed = e.success?
    end
    [dispatched, passed, downloaded]
  end

  def test_asks_for_this_commit_and_passes_with_the_borrowed_run
    dispatched, passed, downloaded = borrow
    assert_equal [{ "event_type" => "app-bundle",
                    "client_payload" => { "id" => "app-bundle-7-2", "sha" => SHA, "journeys" => "true" } }], dispatched
    assert passed
    assert downloaded
  end

  def test_fails_when_the_borrowed_run_did_not_pass
    %w[failure cancelled timed_out].each do |conclusion|
      _, passed, downloaded = borrow(states: [["completed", conclusion]])
      refute passed, conclusion
      refute downloaded
    end
  end

  def test_waits_for_its_own_run_never_another_attempts
    assert borrow(runs: [[], [TITLE.sub("7-2", "7-1")], [TITLE]])[1]
    refute borrow(runs: [[TITLE.sub("7-2", "7-1")]])[1], "GitHub never started ours"
  end

  def test_a_read_github_refuses_is_asked_again
    assert borrow(states: [nil, %w[in_progress], nil, %w[completed success]])[1]
  end

  def test_a_cancelled_run_stops_the_mac_it_borrowed
    dispatched, = borrow(argv: %w[stop app-bundle])
    assert_equal ["stop", "app-bundle-7-2"], [dispatched[0]["event_type"], dispatched[0]["client_payload"]["id"]]
  end
end
