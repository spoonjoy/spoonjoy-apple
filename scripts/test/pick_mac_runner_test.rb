# frozen_string_literal: true

# Run: ruby scripts/test/pick_mac_runner_test.rb
#
# spoonjoy-apple is public, so a self-hosted runner must never run a stranger's code. Ari's Mac (label
# spoonjoy-local-mac) takes Native's four required Mac jobs only, and only on a trusted run whose Mac runner job picked it.
require "minitest/autorun"
require "minitest/mock"
require "stringio"
require "tmpdir"
require "yaml"
require_relative "../pick-mac-runner"

class PickMacRunnerTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  WORKFLOWS = File.join(ROOT, ".github/workflows")
  NOW = 1_800_000_000
  def native
    @native ||= YAML.safe_load(File.read(File.join(WORKFLOWS, "native.yml")))
  end

  def pick(trusted: true, heartbeat: "v1 #{NOW - 30} ready 40", active: 0, run_started: nil, merge_queue: false)
    PickMacRunner.choose(trusted: trusted, heartbeat: heartbeat, now: NOW, active_local_runs: active,
                         run_started: run_started, merge_queue: merge_queue).first
  end

  def test_only_the_required_mac_jobs_can_reach_the_local_mac
    Dir[File.join(WORKFLOWS, "*.{yml,yaml}")].each do |path|
      YAML.safe_load(File.read(path), aliases: true).fetch("jobs").each do |id, job|
        runs_on = job["runs-on"].to_s
        refute_match(/self-hosted/, runs_on, "#{File.basename(path)} job #{id}: no job asks for any self-hosted runner")
        next if File.basename(path) == "native.yml" && %w[app-bundle swift-tests].include?(id)

        refute_includes runs_on, "spoonjoy-local-mac", "#{File.basename(path)} job #{id} must not run on the local Mac"
      end
    end
  end

  def test_app_bundle_uses_the_local_mac_only_when_picked
    job = native.fetch("jobs").fetch("app-bundle")
    assert_equal "${{ needs.mac-runner.outputs.mac == 'local' && 'spoonjoy-local-mac' || 'xcode-27' }}", job.fetch("runs-on")
    assert_equal "mac-runner", job.fetch("needs")
    assert job.fetch("if").start_with?("${{ !cancelled()"), "App bundle runs even when Mac runner fails"
  end

  def test_swift_tests_use_the_local_mac_only_when_picked
    job = native.fetch("jobs").fetch("swift-tests")
    assert_equal "${{ needs.swift-runner.outputs.mac == 'local' && 'spoonjoy-local-mac' || 'macos-26-intel' }}", job.fetch("runs-on")
    assert_equal "swift-runner", job.fetch("needs")
    assert_equal "${{ !cancelled() && needs.swift-runner.outputs.mac != 'tested' }}", job.fetch("if"), "it runs even when Swift runner fails"
    ruby = job.fetch("steps").find { |step| step["uses"].to_s.start_with?("ruby/setup-ruby@") }
    assert_equal "runner.environment == 'github-hosted'", ruby["if"]
  end

  # setup-ruby's prebuilt Rubies only run from the hosted toolcache path, so on the local Mac App bundle uses its
  # Homebrew Ruby 3.3 instead.
  def test_app_bundle_sets_up_ruby_only_on_hosted_runners
    steps = native.fetch("jobs").fetch("app-bundle").fetch("steps")
    ruby = steps.find { |step| step["uses"].to_s.start_with?("ruby/setup-ruby@") }
    assert_equal "runner.environment == 'github-hosted'", ruby["if"]
    local = steps.find { |step| step["name"] == "Use the local Mac's Ruby 3.3" }
    assert_equal "runner.environment == 'self-hosted'", local["if"]
  end

  # A skipped job skips every job downstream whose if has no status function, and TestFlight needs the
  # required checks behind these two.
  def test_the_jobs_that_pick_never_skip
    { "mac-runner" => "", "swift-runner" => " swift" }.each do |id, argument|
      job = native.fetch("jobs").fetch(id)
      refute job.key?("if"), "#{id} must not skip, or the required checks TestFlight needs skip with it"
      assert_equal "ubuntu-24.04", job.fetch("runs-on")
      assert_equal true, job.fetch("steps").last.fetch("continue-on-error"), "a failed pick falls back to hosted"
      assert_equal "ruby scripts/pick-mac-runner.rb#{argument}", job.fetch("steps").last.fetch("run")
    end
  end

  # rerun-unplaced-mac-jobs.rb reruns Mac runner to move a stuck App bundle, which reruns every job that needs it.
  def test_only_app_bundle_needs_the_mac_runner_job
    needing = native.fetch("jobs").select { |_, job| Array(job["needs"]).include?("mac-runner") }.keys
    assert_equal ["app-bundle"], needing
  end

  def test_app_bundle_keeps_derived_data_in_runner_temp
    steps = native.fetch("jobs").fetch("app-bundle").fetch("steps").map { |step| step["run"].to_s }.join("\n")
    calls = steps.scan(/xcodebuild -project[^\n]*/)
    refute_empty calls
    calls.each { |call| assert_includes call, "-derivedDataPath \"$RUNNER_TEMP/DerivedData\"" }
    assert calls.any? { |call| call.end_with?("$BUILD_FLAGS build-for-testing -only-testing:SpoonjoyJourneys") },
           "the merge queue may be the only build before merging, so it compiles the live journeys too"
  end

  def test_app_bundle_stops_an_xcodebuild_that_stalls
    steps = native.fetch("jobs").fetch("app-bundle").fetch("steps").map { |step| step["run"].to_s }.join("\n")
    builds = steps.lines.map(&:strip).grep(/xcodebuild -/)
    refute_empty builds
    builds.each { |line| assert_match(/\Aruby scripts\/run-tests-and-sample-a-hang\.rb "\$\w+" xcodebuild /, line) }
  end

  def trusted?(event, ref = "refs/pull/1/merge", head: "o/r", author: "arimendelow", sender: "arimendelow", action: "synchronize")
    payload = { "action" => action,
                "pull_request" => { "head" => { "repo" => { "full_name" => head } }, "user" => { "login" => author } },
                "sender" => { "login" => sender } }
    PickMacRunner.trusted_event?(event, ref, repo: "o/r", payload: payload)
  end

  def test_trusts_the_merge_queue_main_and_aris_own_pull_requests
    assert trusted?("merge_group", "refs/heads/gh-readonly-queue/main/pr-1")
    assert trusted?("push", "refs/heads/main")
    assert trusted?("pull_request")
    assert trusted?("pull_request", action: "opened")
  end

  def test_trusts_no_fork_other_person_or_other_event
    refute trusted?("push", "refs/heads/release/1.2.1"), "only main ships"
    refute trusted?("pull_request", head: "stranger/r")
    refute trusted?("pull_request", head: nil), "the fork was deleted"
    refute trusted?("pull_request", author: "stranger")
    refute trusted?("pull_request", sender: "stranger"), "someone else pushed to Ari's pull request"
    %w[reopened ready_for_review].each { |action| refute trusted?("pull_request", action: action), "#{action}: an app may have pushed" }
    refute PickMacRunner.trusted_event?("pull_request", "refs/pull/1/merge")
    refute trusted?("pull_request_target", "refs/heads/main")
    refute trusted?("workflow_dispatch", "refs/heads/main")
    refute trusted?("push", "refs/heads/feature")
  end

  def test_picks_the_idle_local_mac_only_for_a_trusted_run
    assert_equal "local", pick
    assert_equal "hosted", pick(trusted: false)
  end

  def test_picks_hosted_when_the_heartbeat_is_stale_missing_or_garbage
    assert_equal "hosted", pick(heartbeat: "v1 #{NOW - 301} ready 40")
    assert_equal "hosted", pick(heartbeat: nil)
    assert_equal "hosted", pick(heartbeat: "garbage")
  end

  # #747's merge-queue run on 2026-12-27 left for a hosted Mac over a 433s-old heartbeat, though the local Mac was up.
  def test_a_merge_queue_run_stays_through_a_gap_in_the_heartbeat
    gap = ->(age) { "v1 #{NOW - age} busy 58 511" }
    assert_equal "local", pick(merge_queue: true, heartbeat: gap.(433))
    assert_equal "local", pick(merge_queue: true, heartbeat: gap.(1800))
    assert_equal "hosted", pick(merge_queue: true, heartbeat: gap.(1801))
    assert_equal "hosted", pick(heartbeat: "v1 #{NOW - 433} busy 40 5"), "a pull request or a push"
  end

  # #578's merge-queue run on 2026-12-23 went back to the hosted runners that never place it, because #580's App bundle
  # had started here 5 minutes before. In the day to 2026-12-25 15:50Z, 8 pull request and main builds did the same.
  def test_a_run_waits_behind_one_run_on_the_local_mac_and_the_merge_queue_behind_two
    { false => 1, true => 2 }.each do |merge_queue, most|
      { "busy" => "v1 #{NOW - 10} busy 40 60", "ready: the job ahead started after the heartbeat" => "v1 #{NOW - 10} ready 40 5" }.each do |name, heartbeat|
        assert_equal "local", pick(merge_queue: merge_queue, heartbeat: heartbeat, active: 0), name
        assert_equal "local", pick(merge_queue: merge_queue, heartbeat: heartbeat, active: most), name
        assert_equal "hosted", pick(merge_queue: merge_queue, heartbeat: heartbeat, active: most + 1), name
      end
    end
  end

  def test_no_run_uses_a_mac_that_is_full_loaded_offline_or_silent
    [false, true].each do |merge_queue|
      assert_equal "local", pick(merge_queue: merge_queue, heartbeat: "v1 #{NOW - 10} busy 20 60", active: 1)
      assert_equal "hosted", pick(merge_queue: merge_queue, heartbeat: "v1 #{NOW - 10} busy 19 5", active: 1)
      ["busy 40", "busy 60", "loaded 40 x", "busy 40 -1"].each { |rest| assert_equal "hosted", pick(merge_queue: merge_queue, heartbeat: "v1 #{NOW - 10} #{rest}", active: 1), rest }
      %w[low-disk offline unknown].each { |state| assert_equal "hosted", pick(merge_queue: merge_queue, heartbeat: "v1 #{NOW - 10} #{state} 40 5"), state }
      assert_equal "hosted", pick(merge_queue: merge_queue, active: nil)
    end
  end

  def test_a_pull_request_or_push_waits_for_no_heavily_loaded_mac
    assert_equal "hosted", pick(heartbeat: "v1 #{NOW - 10} busy 40 61", active: 1)
  end

  # On 2026-12-24 a load of 31 sent #599's merge-queue App bundle to a hosted runner that GitHub never gave it.
  def test_only_the_merge_queue_uses_an_idle_mac_that_is_loaded
    loaded = ->(load, free: 40) { "v1 #{NOW - 10} loaded #{free} #{load}" }
    # #695's on 2026-12-27 went the same way at 140, which #698's run just before it had left behind (#739).
    assert_equal "local", pick(merge_queue: true, heartbeat: loaded.(140))
    assert_equal "local", pick(merge_queue: true, heartbeat: "v1 #{NOW - 10} busy 40 218", active: 1), "the run before it raised the load"
    assert_equal "hosted", pick(merge_queue: true, heartbeat: loaded.(31, free: 19))
    assert_equal "hosted", pick(heartbeat: loaded.(31)), "a pull request or a push"
    assert_equal "local", pick(heartbeat: "v1 #{NOW - 10} ready 40 30"), "a pull request or a push"
  end

  def test_main_lets_only_the_merge_queue_use_a_loaded_mac
    { "merge_group" => "local", "push" => "hosted", "pull_request" => "queue" }.each do |event, expected|
      Dir.mktmpdir do |dir|
        payload = File.join(dir, "event.json")
        File.write(payload, JSON.generate("action" => "synchronize", "sender" => { "login" => "arimendelow" },
                                          "pull_request" => { "head" => { "repo" => { "full_name" => "o/r" } },
                                                              "user" => { "login" => "arimendelow" } }))
        env = { "GITHUB_EVENT_NAME" => event, "GITHUB_REF" => "refs/heads/main", "GITHUB_REPOSITORY" => "o/r",
                "GITHUB_EVENT_PATH" => payload, "SPOONJOY_LOCAL_MAC" => "v1 #{Time.now.to_i} loaded 40 31" }
        out = StringIO.new
        PickMacRunner.stub(:active_local_runs, 0) do
          PickMacRunner.stub(:attempt_started, nil) { assert_equal expected, PickMacRunner.main(env, out: out), event }
        end
        assert_includes out.string, "the local Mac is loaded (40 GiB free, load 31)", event unless expected == "local"
      end
    end
  end

  def test_main_lets_only_the_merge_queue_wait_behind_two
    { "merge_group" => "local", "push" => "hosted" }.each do |event, expected|
      env = { "GITHUB_EVENT_NAME" => event, "GITHUB_REF" => "refs/heads/main", "GITHUB_REPOSITORY" => "o/r",
              "SPOONJOY_LOCAL_MAC" => "v1 #{Time.now.to_i} busy 40 5" }
      PickMacRunner.stub(:active_local_runs, 2) do
        PickMacRunner.stub(:attempt_started, nil) { assert_equal expected, PickMacRunner.main(env, out: StringIO.new), event }
      end
    end
  end

  # The queue tests two entries at once, so the second finds the first there, and perhaps a pull request's build (#811).
  def test_main_sends_the_swift_jobs_there_only_for_a_queue_run_behind_two_at_most
    [["merge_group", 0, "ready", "local"], ["merge_group", 2, "busy", "local"], ["merge_group", 3, "busy", "hosted"], ["merge_group", 0, "low-disk", "hosted"],
     ["merge_group", nil, "ready", "hosted"], ["push", 0, "ready", "hosted"], ["pull_request", 0, "ready", "hosted"]].each do |event, ahead, state, expected|
      Dir.mktmpdir do |dir|
        env = { "GITHUB_EVENT_NAME" => event, "GITHUB_REF" => "refs/heads/main", "GITHUB_REPOSITORY" => "o/r",
                "GITHUB_OUTPUT" => File.join(dir, "out"), "SPOONJOY_LOCAL_MAC" => "v1 #{Time.now.to_i} #{state} 40 5" }
        PickMacRunner.stub(:active_local_runs, ahead) do
          PickMacRunner.stub(:attempt_started, nil) { PickMacRunner.main(env, out: StringIO.new, swift: true) }
        end
        assert_equal "mac=#{expected}", File.readlines(env["GITHUB_OUTPUT"], chomp: true).last, [event, ahead, state].inspect
      end
    end
  end

  # What the two picks write for this commit when the queue's run ended its Mac checks this way.
  # changed: the files between this commit and the one before it.
  def picks_after(event, conclusion, sha: "a" * 40, fail: false, changed: ["Package.swift"])
    checks = GreenCommit::REQUIRED_CHECKS.map { |name| { "name" => name, "status" => "completed", "conclusion" => "success" } }
    checks.last["conclusion"] = conclusion
    github = lambda do |path|
      raise "gh api #{path} failed: Server Error (HTTP 502)" if fail
      next [{ "jobs" => checks }] if path.include?("/runs/5/jobs")
      next [{ "parents" => [{ "sha" => path.end_with?("a" * 40) ? "b" * 40 : "c" * 40 }] }] if path.include?("/commits/")
      next [{ "files" => changed.map { |file| { "filename" => file } } }] if path.end_with?("/compare/#{"b" * 40}...#{"a" * 40}")
      next [{ "files" => [{ "filename" => "Package.swift" }] }] if path.include?("/compare/")

      [{ "workflow_runs" => [{ "id" => 5, "event" => "merge_group", "head_sha" => sha, "path" => ".github/workflows/native.yml" }] }]
    end
    [false, true].map do |swift|
      Dir.mktmpdir do |dir|
        env = { "GITHUB_EVENT_NAME" => event, "GITHUB_REF" => "refs/heads/main", "GITHUB_REPOSITORY" => "o/r", "GITHUB_SHA" => "a" * 40,
                "GITHUB_OUTPUT" => File.join(dir, "out"), "SPOONJOY_LOCAL_MAC" => "v1 #{Time.now.to_i} offline 40 5" }
        PickMacRunner.stub(:gh_json, github) do
          PickMacRunner.stub(:active_local_runs, 0) do
            PickMacRunner.stub(:attempt_started, nil) { PickMacRunner.main(env, out: StringIO.new, swift: swift) }
          end
        end
        File.read(env["GITHUB_OUTPUT"])
      end
    end.uniq
  end

  def test_a_push_repeats_no_mac_check_the_queue_passed_on_the_same_commit
    assert_equal ["mac=tested\n"], picks_after("push", "success")
    assert_equal ["mac=hosted\n"], picks_after("push", "failure")
    assert_equal ["mac=hosted\n"], picks_after("push", "cancelled"), "it never got a Mac"
    assert_equal ["mac=hosted\n"], picks_after("push", "success", sha: "b" * 40), "another commit"
    assert_equal ["mac=hosted\n"], picks_after("push", "success", fail: true), "GitHub didn't say"
    assert_equal ["mac=hosted\n"], picks_after("merge_group", "success"), "a queue run never counts its own commit's earlier run"
  end

  def test_no_run_repeats_the_mac_checks_for_a_change_they_cant_read
    before = "b" * 40
    %w[push merge_group].each do |event|
      assert_equal ["mac=tested\n"], picks_after(event, "success", sha: before, changed: ["changes/a-tale.md"]), event
      assert_equal ["mac=hosted\n"], picks_after(event, "success", sha: before, changed: ["changes/a-tale.md", "Package.swift"]), event
      assert_equal ["mac=hosted\n"], picks_after(event, "failure", sha: before, changed: ["changes/a-tale.md"]), event
      assert_equal ["mac=hosted\n"], picks_after(event, "success", sha: before, changed: ["changes/a-tale.md"], fail: true), event
    end
    assert_equal ["mac=tested\n"], picks_after("pull_request", "success", sha: before, changed: ["changes/a-tale.md"])
  end

  # On 2026-12-25 three picks met a run seconds old, and one sent a merge-queue run to the hosted Macs past the idle Mac.
  def test_a_run_too_new_to_have_jobs_does_not_rule_out_the_local_mac
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "gh"), <<~SH)
        #!/bin/bash
        case "${@: -1}" in
          *status=queued*) echo '[{"workflow_runs":[{"id":1},{"id":2}]}]' ;;
          *status=*) echo '[{"workflow_runs":[]}]' ;;
          *runs/1/*) echo '[{"jobs":[{"status":"queued","labels":["spoonjoy-local-mac"]},{"status":"in_progress","labels":["spoonjoy-local-mac"]}]}]' ;;
          *) echo '{"status":"404"}'; echo "gh: $REPLY_2" >&2; exit 1 ;;
        esac
      SH
      File.chmod(0o755, File.join(dir, "gh"))
      path = ENV.fetch("PATH")
      count = lambda do |reply, own_run: nil|
        ENV.update("PATH" => "#{dir}:#{path}", "REPLY_2" => reply)
        PickMacRunner.active_local_runs("o/r", own_run)
      ensure
        ENV.update("PATH" => path, "REPLY_2" => nil)
      end
      assert_equal 1, count.("Not Found (HTTP 404)"), "one run, though two of its jobs are there"
      assert_equal 0, count.("Not Found (HTTP 404)", own_run: "1"), "a run is not ahead of itself"
      assert_raises(RuntimeError) { count.("Server Error (HTTP 502)") }
    end
  end

  # vars.SPOONJOY_LOCAL_MAC is read when the run attempt starts, not when the Mac runner job runs. On 2026-11-24 merge-queue
  # runs reached their Mac runner job 8 and 12 minutes after starting, while the heartbeat was written every 2 minutes,
  # and both picks called it stale (620s and 747s). So the heartbeat's age is measured from the attempt's start.
  def test_measures_the_heartbeat_from_when_the_run_attempt_read_it
    started = NOW - 600
    at_start = "v1 #{started - 20} ready 40"
    assert_equal "local", pick(heartbeat: at_start, run_started: started)
    assert_equal "hosted", pick(heartbeat: "v1 #{started - 301} ready 40", run_started: started)
    assert_equal "hosted", pick(heartbeat: at_start), "without the attempt's start, age is measured from now, as before"
  end

  def test_picks_hosted_when_the_run_attempt_started_too_long_ago_to_trust_its_heartbeat
    started = NOW - 1801
    runner, reason = PickMacRunner.choose(trusted: true, heartbeat: "v1 #{started - 10} ready 40", now: NOW, active_local_runs: 0,
                                          run_started: started)
    assert_equal "hosted", runner
    assert_includes reason, "30 min"
  end

  def test_main_reads_the_run_attempts_start_from_github
    Dir.mktmpdir do |dir|
      output = File.join(dir, "out")
      started = Time.now.to_i - 600
      env = { "GITHUB_EVENT_NAME" => "merge_group", "GITHUB_REF" => "refs/heads/gh-readonly-queue/main/pr-1",
              "GITHUB_REPOSITORY" => "spoonjoy/spoonjoy-apple", "GITHUB_RUN_ID" => "7", "GITHUB_RUN_ATTEMPT" => "2",
              "GITHUB_OUTPUT" => output, "SPOONJOY_LOCAL_MAC" => "v1 #{started - 20} ready 40" }
      asked = []
      PickMacRunner.stub(:active_local_runs, 0) do
        PickMacRunner.stub(:gh_json, lambda { |path|
          asked << path
          [{ "run_started_at" => Time.at(started).utc.strftime("%Y-%m-%dT%H:%M:%SZ") }]
        }) do
          assert_equal "local", PickMacRunner.main(env, out: StringIO.new)
        end
      end
      assert_equal ["repos/spoonjoy/spoonjoy-apple/actions/runs/7/attempts/2"], asked
    end
  end

  def test_main_leaves_an_untrusted_pull_requests_app_bundle_to_the_merge_queue_without_calling_github
    Dir.mktmpdir do |dir|
      output = File.join(dir, "out")
      env = { "GITHUB_EVENT_NAME" => "pull_request", "GITHUB_REF" => "refs/pull/1/merge", "GITHUB_OUTPUT" => output }
      assert_equal "queue", PickMacRunner.main(env, out: StringIO.new)
      assert_equal "mac=queue\n", File.read(output)
    end
  end
end
