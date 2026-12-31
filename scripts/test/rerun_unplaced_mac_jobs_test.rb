# frozen_string_literal: true

# Run: ruby scripts/test/rerun_unplaced_mac_jobs_test.rb
#
# GitHub's hosted macOS pool sometimes never places a job and cancels it after 15 to 35 minutes with "The job was not
# acquired by Runner of type hosted even after multiple attempts" (#450). A pull request's Native run with only such
# jobs failing gets its failed jobs rerun, and a merge-queue entry its pull request put back in the queue, a bounded
# number of times; anything else is left alone.
require "json"
require "minitest/autorun"
require "time"
require "yaml"
require_relative "../rerun-unplaced-mac-jobs"

class RerunUnplacedMacJobsTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  UNPLACED = "The job was not acquired by Runner of type hosted even after multiple attempts"

  def job(name, conclusion, runner: nil, messages: [])
    { "name" => name, "conclusion" => conclusion, "runner_name" => runner, "messages" => messages }
  end

  TIME_LIMIT = "The job has exceeded the maximum execution time of 30m0s"

  # A job whose machine died: GitHub stops it past its time limit, and the step it was in never ends.
  def dead(name, messages: [TIME_LIMIT], step: "in_progress")
    job(name, "cancelled", runner: "GitHub Actions 7", messages: messages)
      .merge("steps" => [{ "name" => "Set up job", "status" => "completed" }, { "name" => "Run it", "status" => step }])
  end

  def decide(event: "pull_request", attempt: 1, jobs:, branch: "g")
    RerunUnplacedMacJobs.decide(event: event, attempt: attempt, jobs: jobs, branch: branch)
  end

  def test_reruns_a_pull_request_run_whose_only_failure_is_an_unplaced_job
    jobs = [job("Swift tests", "cancelled", runner: "", messages: [UNPLACED]), job("Contracts", "success", runner: "GitHub Actions 1"),
            job("Journeys", "skipped")]
    action, reason = decide(jobs: jobs)
    assert_equal :rerun, action
    assert_includes reason, "Swift tests"
  end

  def test_leaves_a_run_with_a_real_failure_alone
    jobs = [job("Swift tests", "cancelled", runner: "", messages: [UNPLACED]),
            job("Contracts", "failure", runner: "GitHub Actions 1", messages: ["Process completed with exit code 1."])]
    assert_equal :none, decide(jobs: jobs).first
  end

  def test_a_builds_unsaved_pages_leave_its_phones_to_be_rerun
    phone = job("Feel / Spoonjoy on iPhone 17 at abc", "cancelled", runner: "", messages: [UNPLACED])
    pages = job("Pages / Spoonjoy pages from iPhone 17 at abc", "failure", runner: "GitHub Actions 1")
    assert_equal :rerun, decide(event: "workflow_run", branch: "main", jobs: [phone, pages]).first
    assert_equal :none, decide(event: "workflow_run", branch: "main", jobs: [pages]).first
    # A call cancelled before it starts is listed by its own name alone.
    assert_equal :rerun, decide(event: "workflow_run", branch: "main", jobs: [phone, job("Pages", "cancelled", runner: "", messages: [])]).first
  end

  def test_a_phone_that_passed_on_a_fresh_runner_is_not_run_again
    phone = job("Ouro Feel / Spoonjoy on iPhone Duo at abc", "cancelled", runner: "", messages: [UNPLACED])
    again = ->(conclusion, **more) { job("Ouro Feel / Spoonjoy on iPhone Duo, on a fresh runner at abc", conclusion, **more) }
    mac = job("Upload Mac App Store build", "cancelled", runner: "", messages: [UNPLACED]).merge("id" => 6)
    main = { event: "workflow_run", branch: "main" }
    assert_equal :none, decide(**main, jobs: [phone, again.("success")]).first
    assert_equal :rerun, decide(**main, jobs: [phone, again.("cancelled", runner: "", messages: [UNPLACED])]).first
    assert_equal :none, decide(**main, jobs: [phone, again.("failure", runner: "GitHub Actions 1")]).first

    # --failed would run the phone again, and the iPhone upload after it.
    action, reason = decide(**main, jobs: [phone, again.("success"), mac])
    assert_equal :rerun, action
    refute_includes reason, "iPhone Duo"
    smoke = job("Launch smoke", "cancelled", runner: "", messages: [UNPLACED]).merge("id" => 7)
    sent = job("Publish internal TestFlight", "success", runner: "GitHub Actions 1")
    [[[mac], %w[--job 6]], [[mac, smoke, sent], %w[--job 6]], [[mac, smoke], %w[9 --failed]]].each do |others, how|
      calls = []
      RerunUnplacedMacJobs.stub(:gh, ->(*args, **) { calls << args }) do
        RerunUnplacedMacJobs.rerun_elsewhere("o/r", 9, [phone, again.("success"), *others])
      end
      assert_equal [["run", "rerun", *how, "--repo", "o/r"]], calls
    end
  end

  def test_leaves_a_job_cancelled_for_another_reason_alone
    assert_equal :none, decide(jobs: [job("Swift tests", "cancelled", runner: "", messages: [])]).first
    assert_equal :none, decide(jobs: [job("Swift tests", "cancelled", runner: "GitHub Actions 1", messages: [UNPLACED])]).first
  end

  # Reins journeys' Mac died in #578's merge-queue run on 2026-12-23 (#558, job 158958688372). That run's App bundle was
  # then cancelled by hand; this is the run without that.
  def test_a_job_whose_machine_died_counts_as_unplaced
    action, reason = decide(event: "merge_group", jobs: [dead("Reins journeys"), job("Contracts", "success", runner: "GitHub Actions 1")])
    assert_equal :requeue, action
    assert_includes reason, "Reins journeys"
    assert_includes reason, "#558"
    both = [dead("Reins journeys"), job("App bundle", "cancelled", runner: "", messages: [UNPLACED])]
    action, reason = decide(event: "merge_group", jobs: both)
    assert_equal :requeue, action, "#569's run on 2026-12-23 had one of each"
    assert_includes reason, "never placed App bundle"
    assert_equal :rerun, decide(event: "push", branch: "main", jobs: [dead("Swift tests")]).first
    assert_equal :none, decide(attempt: 3, jobs: [dead("Swift tests")]).first
    assert_equal :none, decide(jobs: [dead("Reins journeys"), job("Contracts", "failure", runner: "GitHub Actions 1")]).first
  end

  # Ari's Mac went away on 2026-12-28 and GitHub still gave it #792's Swift tests (run 52398103000): the job names the
  # Mac but has no steps at all. Its App bundle, waiting for the same Mac, was stopped as a leftover.
  def test_a_job_that_ran_out_of_time_without_a_step_lost_its_machine
    swift = job("Swift tests", "cancelled", runner: "spoonjoy-local-mac-m1pro", messages: ["The job has exceeded the maximum execution time of 45m0s"])
            .merge("steps" => [])
    waiting = job("App bundle", "cancelled", runner: "", messages: ["The run was canceled by @github-actions[bot]."])
    action, reason = decide(event: "merge_group", jobs: [swift, waiting, job("Contracts", "success", runner: "GitHub Actions 1")])
    assert_equal :requeue, action
    assert_includes reason, "Swift tests"
    assert_equal :none, decide(event: "merge_group", jobs: [swift.merge("messages" => ["The run was canceled by @arimendelow."]), waiting]).first
  end

  # #711 on 2026-12-27: GitHub never placed its App bundle and the queue dropped it while Swift tests still ran. Stopping
  # that leftover (orphan-runs.yml) must not cost it its way back.
  def test_a_queue_run_stopped_as_a_leftover_is_judged_by_what_had_already_failed
    stopped = job("Swift tests", "cancelled", runner: "GitHub Actions 2", messages: ["The run was canceled by @github-actions[bot]."])
    unplaced = job("App bundle", "cancelled", runner: "", messages: [UNPLACED])
    waiting = job("TestFlight release note", "cancelled", messages: [])
    assert_equal :requeue, decide(event: "merge_group", jobs: [unplaced, stopped, waiting]).first
    assert_equal :none, decide(event: "merge_group", jobs: [stopped]).first
    assert_equal :none, decide(event: "merge_group", jobs: [unplaced, stopped, job("Contracts", "failure", runner: "GitHub Actions 1")]).first
    by_hand = stopped.merge("messages" => ["The run was canceled by @arimendelow."])
    assert_equal :none, decide(event: "merge_group", jobs: [unplaced, by_hand, waiting]).first, "somebody stopped it on purpose"
  end

  # In 12 days of runs a step was also left open in 5 jobs somebody or a newer commit cancelled, and 6 ordinary timeouts
  # had the same message; only the 14 whose machine died had both.
  def test_an_ordinary_timeout_or_a_cancelled_job_is_not_a_dead_machine
    assert_equal :none, decide(jobs: [dead("App bundle", step: "completed")]).first, "it was slow: the machine closed its steps"
    ["The run was canceled by @arimendelow.",
     "Canceling since a higher priority waiting request for native-refs/pull/531/merge exists"].each do |message|
      assert_equal :none, decide(jobs: [dead("Reins journeys", messages: [message])]).first
      assert_equal :none, decide(jobs: [dead("Reins journeys"), job("App bundle", "cancelled", runner: "", messages: [message])]).first
    end
  end

  # Cancelling a run in the 5 minutes a dead job runs past its limit leaves no message on that job, only jobs cancelled
  # before they started: #557's run 51104868730 was cancelled that way on 2026-12-22. Without a cancel they are skipped.
  def test_a_run_cancelled_while_a_dead_job_was_stopping_is_left_alone
    assert_equal :none, decide(jobs: [dead("Reins journeys"), job("App Intents X-ray", "cancelled", runner: "")]).first
    assert_equal :rerun, decide(jobs: [dead("Reins journeys"), job("App Intents X-ray", "skipped", runner: "")]).first
  end

  def test_stops_after_the_third_attempt
    jobs = [job("Swift tests", "cancelled", runner: "", messages: [UNPLACED])]
    assert_equal :rerun, decide(attempt: 2, jobs: jobs).first
    action, reason = decide(attempt: 3, jobs: jobs)
    assert_equal :none, action
    assert_includes reason, "attempt 3"
  end

  # A rerun can't put a merge-queue entry whose run failed back in line: its pull request
  # goes back in the queue instead (#511 dropped three times on 2026-12-15 for this alone, #514). A push to main
  # has TestFlight waiting on it: on 2026-12-15 Native #2036, #2038 and #2048 on main each lost a job to
  # an unplaced runner and stayed red, holding TestFlight, until someone reran them by hand.
  def test_requeues_a_merge_queue_entry_and_reruns_pushes_to_main_only
    jobs = [job("App bundle", "cancelled", runner: "", messages: [UNPLACED])]
    assert_equal :requeue, decide(event: "merge_group", jobs: jobs).first
    assert_equal :none, decide(event: "merge_group", attempt: 3, jobs: jobs).first
    assert_equal :rerun, decide(event: "push", branch: "main", jobs: jobs).first
    assert_equal :none, decide(event: "push", branch: "release/1.3", jobs: jobs).first
    assert_equal :none, decide(event: "push", branch: "slugger/x", jobs: jobs).first
  end

  QUEUE_RUN = { "event" => "merge_group", "run_attempt" => 1, "head_sha" => "failedsha",
                "head_branch" => "gh-readonly-queue/main/pr-511-de9b95d71059dd5b0c68a9ea52b3e3b22d4732ca" }.freeze

  # Runs main against a fake gh: the run's jobs failed as given, and #511 is in the given state with the given comments.
  # Later reads of the pull request return the states in `later`, one per read, then keep the last.
  def run_main(jobs:, pr: {}, comments: [], env: { "QUEUE_TOKEN" => "app" }, later: [], messages: {}, run: QUEUE_RUN, head: "failedsha",
               dequeue_fails: false, testflight_runs: [], feel_runs: {}, attempts: [])
    calls = []
    pull = { "id" => "PR_511", "number" => 511, "state" => "OPEN", "isInMergeQueue" => false, "mergeQueueEntry" => nil,
             "comments" => { "nodes" => comments.map { |body| { "body" => body } } } }.merge(pr)
    reads = [pull] + later.map { |state| pull.merge(state) }
    fake = lambda do |*args|
      calls << args
      case args.join(" ")
      when %r{runs/9/attempts/\d+/jobs} then JSON.generate([{ "jobs" => jobs }])
      when %r{runs/9/jobs\?filter=all} then JSON.generate([{ "jobs" => attempts }])
      when %r{runs/9\z} then JSON.generate(run)
      when %r{check-runs/(\d+)/} then JSON.generate([{ "message" => messages.fetch(Regexp.last_match(1).to_i, UNPLACED) }])
      when %r{repos/o/r/pulls } then JSON.generate([{ "head" => { "sha" => head } }])
      when %r{repos/o/r/commits/main\z} then JSON.generate("sha" => head)
      when %r{workflows/testflight.yml/runs} then JSON.generate("workflow_runs" => testflight_runs)
      when %r{workflows/feel-each-build.yml/runs} then JSON.generate("workflow_runs" => [run, *feel_runs.keys.map { |id| { "id" => id } }])
      when %r{runs/(\d+)/jobs} then JSON.generate([{ "jobs" => feel_runs.fetch(Regexp.last_match(1).to_i).map { |name| { "name" => name } } }])
      when /dequeuePullRequest/ then dequeue_fails ? raise("gh api graphql -f failed") : ""
      when /pullRequest\(number/
        JSON.generate("data" => { "repository" => { "pullRequest" => reads.size > 1 ? reads.shift : reads.first } })
      else ""
      end
    end
    original = RerunUnplacedMacJobs.method(:gh)
    original_pause = RerunUnplacedMacJobs.method(:pause)
    RerunUnplacedMacJobs.define_singleton_method(:gh, &fake)
    RerunUnplacedMacJobs.define_singleton_method(:pause) { |_seconds| calls << [:pause] }
    out, = capture_io { RerunUnplacedMacJobs.main({ "GITHUB_REPOSITORY" => "o/r", "RUN_ID" => "9" }.merge(env)) }
    [out, calls]
  ensure
    RerunUnplacedMacJobs.define_singleton_method(:gh, original) if original
    RerunUnplacedMacJobs.define_singleton_method(:pause, original_pause) if original_pause
  end

  # #520 on 2026-12-16: the job read the pull request before GitHub had dropped the entry that just failed.
  def test_waits_for_the_queue_to_drop_the_entry_that_failed_then_requeues
    failing_entry = { "isInMergeQueue" => true, "mergeQueueEntry" => { "headCommit" => { "oid" => "failedsha" } } }
    out, calls = run_main(jobs: [unplaced_job], pr: failing_entry, later: [failing_entry, { "isInMergeQueue" => false }])
    assert enqueued?(calls), out
    assert_equal 2, calls.count { |call| call == [:pause] }
  end

  # #574 on 2026-12-23: GitHub keeps a failed entry while one ahead of it still waits, and builds later ones on it (#581).
  def test_takes_the_failed_entry_out_itself_when_the_queue_keeps_it_then_requeues
    failing_entry = { "isInMergeQueue" => true, "mergeQueueEntry" => { "headCommit" => { "oid" => "failedsha" } } }
    out, calls = run_main(jobs: [unplaced_job], pr: failing_entry, later: [failing_entry] * 8 + [{ "isInMergeQueue" => false }])
    dequeue = calls.index { |call| call.join(" ").include?("dequeuePullRequest") }
    enqueue = calls.index { |call| call.join(" ").include?("enqueuePullRequest") }
    assert dequeue && enqueue && dequeue < enqueue, out
    assert_includes calls[dequeue], "id=PR_511"
    assert_equal({ token: "app" }, calls[dequeue].last)
  end

  def test_requeues_when_github_dropped_the_failed_entry_just_before_it_was_taken_out
    failing_entry = { "isInMergeQueue" => true, "mergeQueueEntry" => { "headCommit" => { "oid" => "failedsha" } } }
    out, calls = run_main(jobs: [unplaced_job], pr: failing_entry, dequeue_fails: true,
                          later: [failing_entry] * 8 + [{ "isInMergeQueue" => false }])
    assert enqueued?(calls), out
  end

  def test_never_takes_out_an_entry_someone_put_back
    failing_entry = { "isInMergeQueue" => true, "mergeQueueEntry" => { "headCommit" => { "oid" => "failedsha" } } }
    fresh = { "isInMergeQueue" => true, "mergeQueueEntry" => nil }
    _, calls = run_main(jobs: [unplaced_job], pr: failing_entry, later: [failing_entry] * 7 + [fresh])
    refute(calls.any? { |call| call.join(" ").include?("dequeuePullRequest") })
    refute enqueued?(calls)
  end

  def test_gives_up_loudly_if_the_failed_entry_never_leaves
    failing_entry = { "isInMergeQueue" => true, "mergeQueueEntry" => { "headCommit" => { "oid" => "failedsha" } } }
    error = assert_raises(RuntimeError) { run_main(jobs: [unplaced_job], pr: failing_entry) }
    assert_includes error.message, "by hand"
  end

  def unplaced_job
    { "id" => 1, "name" => "App bundle", "conclusion" => "cancelled", "runner_name" => "" }
  end

  def enqueued?(calls)
    calls.any? { |call| call.join(" ").include?("enqueuePullRequest") }
  end

  def test_puts_the_pull_request_back_in_the_queue_as_the_app_and_says_so
    out, calls = run_main(jobs: [unplaced_job])
    assert_includes out, "requeue: GitHub never placed App bundle on attempt 1"
    enqueue = calls.find { |call| call.join(" ").include?("enqueuePullRequest") }
    assert_includes enqueue, "id=PR_511"
    assert_equal({ token: "app" }, enqueue.last, "the workflow's own token would start no merge_group run")
    comment = calls.find { |call| call.first(2) == %w[pr comment] }
    assert_equal "511", comment[2]
    assert_includes comment[comment.index("--body") + 1], RerunUnplacedMacJobs::REQUEUE_MARKER
    refute(calls.any? { |call| call.first(2) == %w[run rerun] }, "rerunning a merge-group run doesn't requeue")
  end

  def test_puts_a_pull_request_back_when_a_machine_died_unless_somebody_cancelled_another_job
    jobs = [dead("Reins journeys").merge("id" => 2), unplaced_job]
    out, calls = run_main(jobs: jobs, messages: { 2 => TIME_LIMIT })
    assert enqueued?(calls), out
    assert_includes calls.find { |call| call.first(2) == %w[pr comment] }.join(" "), "Reins journeys"
    out, calls = run_main(jobs: jobs, messages: { 1 => "The run was canceled by @arimendelow.", 2 => TIME_LIMIT })
    refute enqueued?(calls), out
  end

  TESTFLIGHT_RUN = { "id" => 9, "event" => "workflow_run", "run_attempt" => 1, "head_sha" => "whatever main was", "head_branch" => "main",
                     "display_title" => "TestFlight #{'a' * 40}", "status" => "completed" }.freeze

  # Run 51468789371 lost its publish job this way on 2026-12-24 (#594). Only failed jobs run again: a finished upload stays.
  def test_retries_testflight_only_for_mains_newest_commit_with_no_other_run_waiting
    publish = { "id" => 1, "name" => "Publish internal TestFlight", "conclusion" => "cancelled", "runner_name" => "" }
    done = { "id" => 3, "name" => "Upload Mac App Store build", "conclusion" => "success", "runner_name" => "GitHub Actions 1" }
    rerun = lambda do |job: publish, head: "a".*(40), messages: {}, others: [], attempt: 1, attempts: []|
      run = TESTFLIGHT_RUN.merge("run_attempt" => attempt)
      _, calls = run_main(jobs: [job, done], run: run, head: head, messages: messages, testflight_runs: [run, *others], attempts: attempts)
      calls.select { |call| call.first(2) == %w[run rerun] }
    end
    assert_equal [%w[run rerun 9 --failed --repo o/r]], rerun.()
    assert_empty rerun.(head: "b" * 40), "main moved on, and its own run publishes"
    refute_empty rerun.(attempt: 19), "testers would wait for main's next commit (#836)"
    assert_empty rerun.(attempt: 3, head: "b" * 40)
    assert_empty rerun.(attempt: 20)
    smoke = dead("Launch smoke").merge("id" => 1)
    hung = ->(*attempts) { { attempt: 5, job: smoke, messages: { 1 => TIME_LIMIT }, attempts: attempts.map { |n| smoke.merge("run_attempt" => n) } } }
    refute_empty rerun.(**hung.(5)), "one Mac died after four attempts that never got one"
    assert_empty rerun.(**hung.(2, 4, 5)), "a Mac that keeps dying"
    rollback = { "id" => 10, "event" => "workflow_dispatch", "display_title" => "TestFlight #{'c' * 40}" }
    %w[pending in_progress].each { |status| assert_empty rerun.(others: [rollback.merge("status" => status)]), "it would replace or delay a rollback" }
    refute_empty rerun.(others: [rollback.merge("status" => "completed")])
    old = TESTFLIGHT_RUN.merge("id" => 8, "status" => "in_progress", "display_title" => "TestFlight #{'b' * 40}")
    refute_empty rerun.(others: [old]), "a run for a commit main has passed publishes nothing"
    refute RerunUnplacedMacJobs.waited_on?("workflow_dispatch", "main"), "a person's own TestFlight run"
    refute RerunUnplacedMacJobs.waited_on?("workflow_run", "release/1.2")
    assert_empty rerun.(job: dead("Publish internal TestFlight").merge("id" => 1), messages: { 1 => TIME_LIMIT }), "testers may have it"
    refute_empty rerun.(job: dead("Build for TestFlight").merge("id" => 1), messages: { 1 => TIME_LIMIT }), "a second upload reaches nobody by itself"
  end

  def test_retries_a_builds_feel_run_until_a_newer_build_has_one
    phones = { "id" => 1, "name" => "Feel / Build Spoonjoy for the phones", "conclusion" => "cancelled", "runner_name" => "" }
    run = TESTFLIGHT_RUN.merge("display_title" => "Feel of TestFlight #{'a' * 40}")
    _, calls = run_main(jobs: [phones], run: run, head: "b" * 40, testflight_runs: [TESTFLIGHT_RUN.merge("id" => 8, "status" => "in_progress")])
    assert_includes calls, %w[run rerun 9 --failed --repo o/r]

    find = "Find the published build"
    reran = lambda do |feel_runs|
      _, calls = run_main(jobs: [phones], run: run, feel_runs: feel_runs)
      calls.any? { |call| call.first(2) == %w[run rerun] }
    end
    refute reran.(10 => [find, "Feel / Build Spoonjoy for the phones"]), "it would hold the Macs the newest build waits for"
    assert reran.(10 => [find, "Feel"]), "a newer run that found no build"
    assert reran.(8 => [find, "Feel / Build Spoonjoy for the phones"]), "an older build"

    nothing_published = [{ "id" => 1, "name" => "Find the published build", "conclusion" => "cancelled", "runner_name" => "GitHub Actions 1" },
                         { "id" => 2, "name" => "Feel", "conclusion" => "skipped", "runner_name" => "" }]
    _, calls = run_main(jobs: nothing_published, run: run, messages: { 1 => "The run was canceled by @github-actions[bot]." })
    assert_empty calls.select { |call| call.first(2) == %w[run rerun] }, "it cancelled itself: there was no build to test"
  end

  # A hung Mac doesn't stop the retry (#558, #594). A Launch smoke that failed does, and so does a cancel.
  def test_testflight_is_retried_beside_a_hung_mac_but_never_after_a_red_launch_smoke
    retry_for = ->(*jobs) { decide(event: "workflow_run", branch: "main", jobs: jobs).first }
    unplaced = ->(name) { job(name, "cancelled", runner: "", messages: [UNPLACED]) }
    publish, mac = RerunUnplacedMacJobs::PUBLISHERS
    red = ->(name) { job(name, "failure", runner: "GitHub Actions 1", messages: ["Process completed with exit code 1."]) }
    smoke = "Launch smoke / Launch smoke (iPhone Duo, iPhone, iPad)"
    assert_equal :rerun, retry_for.(unplaced.(publish), unplaced.(mac), dead(smoke))
    assert_equal :rerun, retry_for.(dead(smoke))
    assert_equal :none, retry_for.(unplaced.(publish), red.(smoke)), "a crash that passes on a second try would reach the App Store"
    crashed_then_hung = dead(smoke)
    crashed_then_hung["steps"].unshift("name" => "Install fresh", "status" => "completed", "conclusion" => "failure")
    assert_equal :none, retry_for.(unplaced.(publish), crashed_then_hung)
    by_hand = ->(name) { job(name, "cancelled", runner: "GitHub Actions 1", messages: ["The run was canceled by someone."]) }
    assert_equal :none, retry_for.(unplaced.(publish), by_hand.(smoke)), "a person stopped it"
    assert_equal :none, retry_for.(unplaced.(smoke), dead(mac)), "it may have uploaded"
    assert_equal :none, retry_for.(unplaced.(smoke), red.(publish))
    names = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/testflight.yml")), aliases: true).fetch("jobs").values.map { |entry| entry["name"] }
    assert_empty RerunUnplacedMacJobs::PUBLISHERS - names, "testflight.yml renamed a job that uploads"
  end

  def test_reruns_a_pull_requests_run_only_while_it_is_for_the_newest_commit
    run = { "event" => "pull_request", "run_attempt" => 1, "head_sha" => "abc", "head_branch" => "g",
            "head_repository" => { "owner" => { "login" => "o" } } }
    reran = ->(calls) { calls.any? { |call| call.first(2) == %w[run rerun] } }
    assert reran.(run_main(jobs: [unplaced_job], run: run, head: "abc").last)
    refute reran.(run_main(jobs: [unplaced_job], run: run, head: "newer").last), "it would cancel the newer commit's checks"
  end

  # Two of main's old runs, rerun at 19:03Z on 2026-12-27, held places in the xcode-27 line TestFlight was waiting in.
  def test_reruns_mains_run_only_for_its_newest_commit
    run = { "event" => "push", "run_attempt" => 1, "head_sha" => "abc", "head_branch" => "main" }
    reran = ->(calls) { calls.any? { |call| call.first(2) == %w[run rerun] } }
    assert reran.(run_main(jobs: [unplaced_job], run: run, head: "abc").last)
    refute reran.(run_main(jobs: [unplaced_job], run: run, head: "newer").last), "nothing ships from it now"
  end

  def test_counts_earlier_requeues_toward_the_attempt_limit
    marker = RerunUnplacedMacJobs::REQUEUE_MARKER
    out, calls = run_main(jobs: [unplaced_job], comments: ["Put back. #{marker}", "lgtm"])
    assert_includes out, "on attempt 2"
    assert enqueued?(calls)
    out, calls = run_main(jobs: [unplaced_job], comments: [marker, marker])
    assert_includes out, "attempt 3 was the last"
    refute enqueued?(calls)
  end

  def test_leaves_a_closed_already_queued_or_really_failed_entry_out
    refute enqueued?(run_main(jobs: [unplaced_job], pr: { "state" => "MERGED" }).last)
    refute enqueued?(run_main(jobs: [unplaced_job], pr: { "isInMergeQueue" => true, "mergeQueueEntry" => { "headCommit" => { "oid" => "newsha" } } }).last),
           "someone already put it back"
    failed = { "id" => 2, "name" => "Swift tests", "conclusion" => "failure", "runner_name" => "GitHub Actions 3" }
    refute enqueued?(run_main(jobs: [unplaced_job, failed]).last)
  end

  def test_without_the_app_it_fails_loudly_instead_of_enqueueing_with_a_token_that_stalls
    error = assert_raises(RuntimeError) { run_main(jobs: [unplaced_job], env: {}) }
    assert_includes error.message, "by hand"
  end

  # Sometimes GitHub neither places a job nor cancels it: on 2026-11-24 #460's Reins journeys sat queued with no runner
  # for over an hour while other macos-26 jobs were placed, and as the head of lane b's even group it held every even
  # pull request's short checks. The sweep finds such a job (queued for a runner, not pending in a lane) and restarts it.
  NOW = Time.utc(2026, 11, 24, 20, 30)

  def queued(name, minutes, labels: ["macos-26"], status: "queued", runner: "")
    { "name" => name, "status" => status, "runner_name" => runner, "labels" => labels,
      "started_at" => (NOW - (minutes * 60)).utc.iso8601 }
  end

  def stuck(jobs)
    RerunUnplacedMacJobs.stuck_jobs(jobs, now: NOW)
  end

  def test_finds_a_hosted_mac_job_queued_for_a_runner_past_the_limit
    assert_equal ["Reins journeys"], stuck([queued("Reins journeys", 101), queued("Swift tests", 96)]).map { |j| j["name"] }
    assert_equal ["App bundle"], stuck([queued("App bundle", 101, labels: ["xcode-27"])]).map { |j| j["name"] }
  end

  def test_ignores_jobs_waiting_in_a_lane_running_or_off_the_hosted_macs
    # Duo journeys left its lane at 23:16Z on 2026-12-22, created at 14:53Z, and got a Mac at 23:49Z (run 51062237734).
    assert_empty stuck([queued("Journeys / Duo journeys", 512, labels: ["xcode-27"])]), "its wait was for its lane"
    assert_empty stuck([queued("Swift tests", 120, status: "in_progress", runner: "GitHub Actions 1")])
    assert_empty stuck([queued("Contracts", 120, labels: ["ubuntu-24.04"])])
    assert_empty stuck([queued("App bundle", 45, labels: ["spoonjoy-local-mac"])]), "it may be behind two builds"
  end

  # GitHub keeps a job for a self-hosted Mac that went offline, and offers it to no other.
  def test_moves_a_build_that_waited_too_long_for_the_local_mac_in_any_run
    build = [queued("App bundle", 46, labels: ["spoonjoy-local-mac"])]
    assert_equal build, stuck(build)
    assert_empty stuck([queued("App bundle", 120, labels: ["spoonjoy-local-mac"], status: "in_progress", runner: "spoonjoy-local-mac-m1pro")])
    %w[pull_request merge_group push].each { |event| assert_equal :restart, sweep(event: event, stuck: build, busy: 5).first, event }
    assert_equal :none, sweep(stuck: build, attempt: 3).first
    assert_equal :cancel, sweep(stuck: build, open: false).first
  end

  # Sweeps the given runs, each with an App bundle that has waited for the local Mac since 2000 and the other `jobs`.
  # A Hash of `jobs` gives each run, by id, its own.
  # `entries` holds the queue entry's commit at each read of the pull request (nil: not in the queue), then keeps the last.
  def sweep_local(runs, env: { "QUEUE_TOKEN" => "app" }, comments: [], jobs: [], entries: ["sha11", "sha11", nil], main: "sha3", main_later: main, placed: false, jobs_later: nil, labels: ["spoonjoy-local-mac"], since: "2000-01-01T00:00:00Z", started: since)
    calls = []
    entries = entries.dup
    runs = runs.map { |run| { "head_sha" => "sha#{run['id']}", "run_attempt" => 1, "path" => ".github/workflows/native.yml", "status" => "queued", "run_started_at" => started }.merge(run) }
    build = queued("App bundle", 0, labels: labels).merge("started_at" => since)
    reads = Hash.new(0)
    fake = lambda do |*args, token: nil|
      calls << args
      case args.join(" ")
      when /actions\/runs\?status=(\w+)/ then JSON.generate("workflow_runs" => Regexp.last_match(1) == "queued" ? runs : [])
      when %r{runs/(\d+)/jobs}
        id = Regexp.last_match(1)
        reads[id] += 1
        others = jobs_later && reads[id] > 1 ? jobs_later : jobs
        state = if calls.include?(["run", "cancel", id, "--repo", "o/r"]) then { "status" => "completed", "conclusion" => "cancelled" }
                elsif placed && reads[id] > 1 then { "status" => "in_progress", "runner_name" => "spoonjoy-local-mac-m1pro" }
                else {}
                end
        JSON.generate([{ "jobs" => [{ "id" => 5, "name" => "Mac runner", "status" => "completed", "conclusion" => "success" }, build.merge(state), *(others.is_a?(Hash) ? others.fetch(id.to_i, []) : others)] }])
      when %r{runs/\d+\z} then JSON.generate("status" => "completed")
      when %r{repos/o/r/commits/main\z} then JSON.generate("sha" => calls.any? { |call| call.first(2) == %w[run cancel] } ? main_later : main)
      when %r{repos/o/r/pulls .*head=:g\z} then JSON.generate([{ "head" => { "sha" => "sha7" } }])
      when %r{repos/o/r/pulls } then "[]"
      when /enqueuePullRequest|\Arun (cancel|rerun)|\Apr comment/ then ""
      when /pullRequest\(number/
        raise "asked without the app's token" unless token == "app"

        sha = entries.size > 1 ? entries.shift : entries.first
        JSON.generate("data" => { "repository" => { "pullRequest" => {
          "id" => "PR", "number" => args.join(" ")[/number=(\d+)/, 1].to_i, "state" => "OPEN", "isInMergeQueue" => !sha.nil?,
          "mergeQueueEntry" => sha && { "headCommit" => { "oid" => sha } }, "comments" => { "nodes" => comments.map { |body| { "body" => body } } }
        } } })
      else raise "unexpected gh #{args.join(' ')}"
      end
    end
    original = RerunUnplacedMacJobs.method(:gh)
    original_pause = RerunUnplacedMacJobs.method(:pause)
    RerunUnplacedMacJobs.define_singleton_method(:gh, &fake)
    RerunUnplacedMacJobs.define_singleton_method(:pause) { |_seconds| calls << [:pause] }
    error = nil
    out, = capture_io do
      RerunUnplacedMacJobs.sweep({ "GITHUB_REPOSITORY" => "o/r" }.merge(env))
    rescue RuntimeError => e
      error = e.message
    end
    [out, calls, error]
  ensure
    RerunUnplacedMacJobs.define_singleton_method(:gh, original) if original
    RerunUnplacedMacJobs.define_singleton_method(:pause, original_pause) if original_pause
  end

  def cancels(calls) = calls.select { |call| call.first(2) == %w[run cancel] }.map { |call| call[2] }

  def requeues(calls) = calls.select { |call| call.first(2) == %w[pr comment] }.map { |call| call[2] }

  QUEUED = { "id" => 11, "event" => "merge_group", "head_branch" => "gh-readonly-queue/main/pr-511-abc" }.freeze
  PULL = { "id" => 7, "event" => "pull_request", "head_branch" => "g" }.freeze
  MAIN = { "id" => 3, "event" => "push", "head_branch" => "main" }.freeze

  def test_the_sweep_picks_a_mac_again_for_the_build_of_mains_newest_commit
    _, calls, error = sweep_local([MAIN])
    assert_nil error
    assert_equal ["3"], cancels(calls)
    assert_includes calls, %w[run rerun --job 5 --repo o/r], "Mac runner picks again, and App bundle follows"
    # An older commit's run would take TestFlight's one waiting place from the newest commit's.
    out, calls, = sweep_local([MAIN], main: "newer")
    assert_includes out, "main has a newer commit"
    assert_empty cancels(calls)
    out, calls, = sweep_local([MAIN], main_later: "newer")
    assert_includes out, "not rerun"
    refute(calls.any? { |call| call.first(2) == %w[run rerun] })
  end

  def test_the_sweep_puts_a_stuck_queue_entry_back_before_it_reruns_a_pull_request
    _, calls, error = sweep_local([PULL, QUEUED])
    assert_nil error
    assert_equal %w[7 11], cancels(calls)
    assert_equal ["511"], requeues(calls)
    assert_equal 1, calls.count([:pause]), "it waits for the queue to drop the stopped entry"
    comment = calls.index { |call| call.first(2) == %w[pr comment] }
    assert_includes calls[comment].last, "waited over 45 minutes for Ari's Mac"
    assert_includes calls[comment].last, RerunUnplacedMacJobs::REQUEUE_MARKER
    reruns = calls.each_index.select { |index| calls[index].first(2) == %w[run rerun] }
    assert_equal 1, reruns.size, "a queue run is never rerun"
    assert_operator comment, :<, reruns.first
  end

  # #590 left the queue at 03:56Z on 2026-12-24 when its Swift tests failed, while its App bundle stayed queued till 04:11Z.
  def test_the_sweep_leaves_a_queue_run_alone_when_its_entry_is_gone_or_failing
    { "taken out" => { entries: [nil] }, "rebuilt" => { entries: ["newer"] },
      "failing" => { jobs: [{ "name" => "Swift tests", "status" => "completed", "conclusion" => "failure" }] },
      "stopped" => { jobs: [{ "name" => "Swift tests", "status" => "completed", "conclusion" => "cancelled" }] } }.each do |name, state|
      out, calls, error = sweep_local([QUEUED], **state)
      assert_nil error, name
      assert_includes out, "its entry failed or left the queue", name
      assert_empty cancels(calls) + requeues(calls), name
    end
  end

  def test_the_sweep_never_stops_a_queue_run_it_cannot_put_back
    _, calls, error = sweep_local([PULL, QUEUED], env: {})
    assert_includes error, "app token"
    assert_equal ["7"], cancels(calls), "the rest is still swept"
    marker = RerunUnplacedMacJobs::REQUEUE_MARKER
    assert_equal ["511"], requeues(sweep_local([QUEUED], comments: [marker])[1])
    out, calls, = sweep_local([QUEUED], comments: [marker] * 2)
    assert_includes out, "attempt 3 was the last"
    assert_empty cancels(calls)
  end

  # #747's queue run waited for GitHub's Macs from 20:35Z to 22:50Z on 2026-12-27 while Ari's Mac was idle (#739).
  def test_the_sweep_moves_a_queue_run_github_has_not_placed_to_the_idle_local_mac
    idle = { "QUEUE_TOKEN" => "app", "SPOONJOY_LOCAL_MAC" => "v1 #{Time.now.to_i - 1300} loaded 61 351" }
    _, calls, error = sweep_local([QUEUED], env: idle, labels: ["xcode-27"], since: (Time.now - 840).utc.iso8601, started: (Time.now - 1260).utc.iso8601)
    assert_nil error
    assert_equal ["11"], cancels(calls), "its App bundle was queued 7 minutes into the run"
    assert_equal ["511"], requeues(calls)
    assert_includes calls.find { |call| call.first(2) == %w[pr comment] }.last, "while Ari's Mac was idle"

    ours = [{ "name" => "Swift tests", "status" => "in_progress", "labels" => ["spoonjoy-local-mac"] }]
    { "offline" => { env: idle.merge("SPOONJOY_LOCAL_MAC" => "v1 #{Time.now.to_i - 1900} ready 61 5") },
      "short of disk" => { env: idle.merge("SPOONJOY_LOCAL_MAC" => "v1 #{Time.now.to_i} low-disk 9 5") },
      "running a job of ours" => { env: idle, jobs: ours }, "just placed" => { env: idle, placed: true } }.each do |name, state|
      _, calls, error = sweep_local([QUEUED], labels: ["xcode-27"], **state)
      assert_nil error, name
      assert_empty cancels(calls), name
    end
    _, calls, = sweep_local([QUEUED], env: idle, labels: ["xcode-27"], since: (Time.now - 1140).utc.iso8601)
    assert_empty cancels(calls), "GitHub has 20 minutes to place it"
    _, calls, = sweep_local([MAIN], env: idle, labels: ["xcode-27"])
    assert_empty cancels(calls), "main's run has no place in the queue to go back to"
  end

  # #791's run was stopped at 08:07Z on 2026-12-28, its third job 5 minutes in, because its fourth had waited its turn
  # for 48 minutes: App bundle had taken 35 of them.
  def test_the_sweep_leaves_a_job_whose_turn_has_not_come_on_a_working_local_mac
    working = [{ "name" => "Reins journeys", "status" => "in_progress", "labels" => ["spoonjoy-local-mac"], "runner_name" => "spoonjoy-local-mac-m1pro" }]
    _, calls, error = sweep_local([QUEUED], jobs: working)
    assert_nil error
    assert_empty cancels(calls)
    _, calls, = sweep_local([PULL, QUEUED], jobs: { 11 => working })
    assert_empty cancels(calls), "another run's job keeps that Mac busy too"
    ended = ->(minutes) { working.first.merge("status" => "completed", "conclusion" => "success", "completed_at" => (Time.now - (minutes * 60)).utc.iso8601) }
    _, calls, = sweep_local([PULL, QUEUED], jobs: { 11 => [ended[1]] })
    assert_empty cancels(calls), "between two jobs it looks idle for a few seconds"
    _, calls, = sweep_local([QUEUED], jobs: [ended[46]])
    assert_equal ["11"], cancels(calls), "it has stopped taking jobs"
    _, calls, = sweep_local([QUEUED], jobs: [working.first.merge("labels" => ["macos-26-intel"], "runner_name" => "GitHub Actions 1")])
    assert_equal ["11"], cancels(calls), "a hosted Mac at work says nothing about Ari's"
  end

  # #819, #820 and #821 lost required checks that were running on hosted Macs on 2026-12-29 (#811).
  def test_the_sweep_leaves_a_queue_run_at_work_on_a_hosted_mac_for_an_hour
    idle = { "QUEUE_TOKEN" => "app", "SPOONJOY_LOCAL_MAC" => "v1 #{Time.now.to_i} ready 61 5" }
    working = [{ "name" => "Swift tests", "status" => "in_progress", "labels" => ["macos-26-intel"], "runner_name" => "GitHub Actions 1" }]
    sweep = lambda do |minutes, **state|
      started = (Time.now - (minutes * 60)).utc.iso8601
      _, calls, error = sweep_local([QUEUED], env: idle, labels: ["xcode-27"], since: started, started: started, **state)
      assert_nil error
      assert_equal cancels(calls).size, requeues(calls).size
      cancels(calls)
    end
    assert_empty sweep[21, jobs: working]
    assert_empty sweep[21, jobs_later: working], "it got its Mac during the sweep"
    assert_equal ["11"], sweep[61, jobs: working], "its other job has had its hour"
    assert_equal ["11"], sweep[21, jobs: [working.first.merge("status" => "completed", "conclusion" => "success")]]
    assert_equal ["11"], sweep[21, jobs: [{ "name" => "Contracts", "status" => "in_progress", "labels" => ["ubuntu-24.04"] }]]
  end

  def test_the_sweep_leaves_a_build_that_just_got_a_mac
    [PULL, MAIN, QUEUED].each do |run|
      out, calls, = sweep_local([run], placed: true)
      assert_includes out, "its job has a Mac now", run["event"]
      assert_empty cancels(calls), run["event"]
    end
  end

  def sweep(event: "pull_request", attempt: 1, stuck: [queued("Reins journeys", 101)], busy: 1, open: true)
    RerunUnplacedMacJobs.decide_sweep(event: event, attempt: attempt, stuck: stuck, busy_hosted_macs: busy,
                                      pull_request_open: open)
  end

  # GitHub runs no pull_request workflow for a pull request with a merge conflict, closing included, so
  # pr-closed.yml never stops a conflicted pull request's runs: on 2026-12-15 #497 closed conflicted and its Native run
  # held lane c3 for over two hours, while Store scenes waited behind it.
  def test_cancels_a_pull_request_run_whose_pull_request_is_closed
    action, reason = sweep(open: false, stuck: [])
    assert_equal :cancel, action
    assert_includes reason, "closed"
    assert_equal :cancel, sweep(open: false).first, "a closed pull request's stuck job is cancelled, not restarted"
    assert_equal :none, sweep(event: "push", open: false).first
  end

  def test_restarts_a_pull_request_run_with_a_stuck_job_while_hosted_macs_are_free
    action, reason = sweep
    assert_equal :restart, action
    assert_includes reason, "Reins journeys"
  end

  def test_leaves_a_run_alone_when_the_cap_explains_the_wait_or_it_is_not_a_pull_request
    action, reason = sweep(busy: 5)
    assert_equal :none, action, "with all 5 of GitHub Free's macOS jobs busy, the wait is the cap, not a lost job"
    assert_includes reason, "5"
    assert_equal :none, sweep(event: "merge_group").first
    assert_equal :none, sweep(event: "push").first
    assert_equal :none, sweep(stuck: []).first
    assert_equal :none, sweep(attempt: 3).first
  end

  def test_the_workflow_watches_native_and_may_only_rerun
    wf = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/rerun-unplaced-mac-jobs.yml")))
    on = wf["on"] || wf[true]
    assert_equal ["Native", "TestFlight", "Feel of each build"], on.dig("workflow_run", "workflows")
    assert_equal ["completed"], on.dig("workflow_run", "types")
    assert_equal({ "actions" => "write", "checks" => "read" }, wf["permissions"])
    job = wf["jobs"].fetch("rerun")
    assert_match(/ubuntu/, job["runs-on"])
    assert_includes job["if"], %(["pull_request","merge_group"])
    assert_includes job["if"], %(contains(fromJSON('["workflow_run","push"]'), github.event.workflow_run.event) && github.event.workflow_run.head_branch == 'main')
    assert_includes job["if"], %(["failure","cancelled"]), "a run whose machine died ends as cancelled"
    app = job["steps"].find { |step| step["id"] == "app-token" }
    assert_match(%r{\Aactions/create-github-app-token@\h{40} }, "#{app['uses']} ")
  end

  def sweep_run_seven(pushed_meanwhile: false)
    calls = []
    run = { "id" => 7, "event" => "pull_request", "head_branch" => "g", "head_sha" => "abc", "run_attempt" => 1,
            "head_repository" => { "owner" => { "login" => "fork-owner" } }, "path" => ".github/workflows/native.yml", "status" => "pending" }
    stuck_job = queued("Swift tests", 90).merge("started_at" => "2000-01-01T00:00:00Z")
    fake = lambda do |*args|
      calls << args
      case args.join(" ")
      when /actions\/runs\?status=(\w+)/ then JSON.generate("workflow_runs" => Regexp.last_match(1) == "pending" ? [run] : [])
      when %r{runs/7/jobs}
        cancelled = calls.include?(%w[run cancel 7 --repo o/r])
        others = [{ "id" => 5, "name" => "Mac runner", "status" => "completed", "conclusion" => "success" },
                  { "name" => "App bundle", "status" => "in_progress" }, stuck_job]
        others = others.map { |job| job["conclusion"] ? job : job.merge("status" => "completed", "conclusion" => "cancelled") } if cancelled
        JSON.generate([{ "jobs" => others }])
      when %r{runs/7\z} then JSON.generate("status" => calls.count([:pause]) < 31 ? "in_progress" : "completed")
      when %r{repos/o/r/pulls .*head=fork-owner:g\z} then
        JSON.generate([{ "head" => { "sha" => pushed_meanwhile && calls.include?(%w[run cancel 7 --repo o/r]) ? "newer" : "abc" } }])
      else ""
      end
    end
    original = RerunUnplacedMacJobs.method(:gh)
    RerunUnplacedMacJobs.define_singleton_method(:gh, &fake)
    original_pause = RerunUnplacedMacJobs.method(:pause)
    RerunUnplacedMacJobs.define_singleton_method(:pause) { |_seconds| calls << [:pause] }
    out, = capture_io { RerunUnplacedMacJobs.sweep("GITHUB_REPOSITORY" => "o/r") }
    [out, calls]
  ensure
    RerunUnplacedMacJobs.define_singleton_method(:gh, original) if original
    RerunUnplacedMacJobs.define_singleton_method(:pause, original_pause) if original_pause
  end

  # A run whose other jobs wait in their lanes reports "pending", not "queued": on 2026-12-14 #488's App bundle sat
  # queued with no runner for over an hour, holding lane a, while every Native run in the repository read "pending"
  # and the sweep, listing only queued and in-progress runs, found nothing.
  # #553 took 5:01 to stop on 2026-12-22, and GitHub refuses to rerun a run that is still stopping.
  def test_the_sweep_restarts_a_stuck_job_in_a_run_that_reads_pending_once_it_has_stopped
    out, calls = sweep_run_seven
    assert_includes out, "run 7 (pull_request, g): restart"
    rerun = calls.index(%w[run rerun 7 --repo o/r])
    assert rerun, "the sweep's cancel stopped App bundle too, so everything reruns"
    assert_equal 31, calls.first(rerun).count([:pause])
  end

  def test_the_sweep_leaves_a_run_stopped_when_a_newer_commit_was_pushed_meanwhile
    _, calls = sweep_run_seven(pushed_meanwhile: true)
    assert_includes calls, %w[run cancel 7 --repo o/r]
    refute(calls.any? { |call| call.first(2) == %w[run rerun] }, "its rerun would cancel the newer commit's checks")
  end

  # #553's App bundle and Reins went back to the same pool on every rerun, because --failed keeps Mac runner's old pick.
  def test_a_rerun_picks_app_bundles_runner_again
    pick = { "id" => 5, "name" => "Mac runner", "conclusion" => "success" }
    [[{ "App bundle" => "cancelled" }, %w[run rerun --job 5 --repo o/r]],
     [{ "App bundle" => "cancelled", "Swift tests" => "cancelled" }, %w[run rerun 9 --repo o/r]],
     [{ "App bundle" => "success", "Swift tests" => "cancelled" }, %w[run rerun 9 --failed --repo o/r]],
     [{ "App bundle" => "skipped", "Swift tests" => "cancelled" }, %w[run rerun 9 --failed --repo o/r]]].each do |conclusions, expected|
      others = conclusions.map { |name, conclusion| { "name" => name, "conclusion" => conclusion } }
      calls = []
      original = RerunUnplacedMacJobs.method(:gh)
      RerunUnplacedMacJobs.define_singleton_method(:gh) { |*args| calls << args }
      RerunUnplacedMacJobs.rerun_elsewhere("o/r", 9, [pick, *others])
      assert_equal [expected], calls, conclusions.inspect
    ensure
      RerunUnplacedMacJobs.define_singleton_method(:gh, original)
    end
  end

  def test_the_sweep_goes_on_to_the_next_run_when_one_cannot_be_restarted
    calls = []
    runs = [7, 8].map do |id|
      { "id" => id, "event" => "pull_request", "head_branch" => "g", "head_sha" => "abc", "run_attempt" => 1,
        "path" => ".github/workflows/native.yml", "status" => "pending" }
    end
    stuck_job = queued("Swift tests", 90).merge("started_at" => "2000-01-01T00:00:00Z")
    fake = lambda do |*args|
      calls << args
      case args.join(" ")
      when /actions\/runs\?status=pending/ then JSON.generate("workflow_runs" => runs)
      when /actions\/runs\?status=/ then JSON.generate("workflow_runs" => [])
      when %r{runs/\d/jobs} then JSON.generate([{ "jobs" => [stuck_job] }])
      when %r{runs/\d\z} then JSON.generate("status" => "completed")
      when %r{repos/o/r/pulls } then JSON.generate([{ "head" => { "sha" => "abc" } }])
      when /\Arun rerun 7/ then raise "gh run rerun 7 failed"
      else ""
      end
    end
    original = RerunUnplacedMacJobs.method(:gh)
    RerunUnplacedMacJobs.define_singleton_method(:gh, &fake)
    error = nil
    capture_io { error = assert_raises(RuntimeError) { RerunUnplacedMacJobs.sweep("GITHUB_REPOSITORY" => "o/r") } }
    assert_includes error.message, "run 7: gh run rerun 7 failed"
    assert_includes calls, %w[run rerun 8 --failed --repo o/r]
    assert_operator calls.index(%w[run cancel 8 --repo o/r]), :<, calls.index { |call| call.first(2) == %w[run rerun] },
                    "stuck runs stop together, so their waits overlap"
  ensure
    RerunUnplacedMacJobs.define_singleton_method(:gh, original) if original
  end

  def test_the_sweep_cancels_a_closed_pull_requests_run_without_rerunning_it
    calls = []
    run = { "id" => 8, "event" => "pull_request", "head_branch" => "g", "head_sha" => "def", "run_attempt" => 1,
            "path" => ".github/workflows/native.yml", "status" => "pending" }
    fake = lambda do |*args|
      calls << args
      case args.join(" ")
      when /actions\/runs\?status=(\w+)/ then JSON.generate("workflow_runs" => Regexp.last_match(1) == "pending" ? [run] : [])
      when %r{runs/8/jobs} then JSON.generate([{ "jobs" => [] }])
      when %r{repos/o/r/pulls } then JSON.generate([])
      else ""
      end
    end
    original = RerunUnplacedMacJobs.method(:gh)
    RerunUnplacedMacJobs.define_singleton_method(:gh, &fake)
    out, = capture_io { RerunUnplacedMacJobs.sweep("GITHUB_REPOSITORY" => "o/r") }
    assert_includes out, "run 8 (pull_request, g): cancel"
    assert_includes calls, ["run", "cancel", "8", "--repo", "o/r"]
    refute(calls.any? { |call| call.first(2) == %w[run rerun] }, "a closed pull request's run is not rerun")
  ensure
    RerunUnplacedMacJobs.define_singleton_method(:gh, original) if original
  end

  # GitHub started the 10-minute schedule only 1 to 6 times a day (#562), so every finished Native run sweeps too.
  def test_the_workflow_sweeps_for_stuck_jobs_after_every_native_run
    wf = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/rerun-unplaced-mac-jobs.yml")))
    on = wf["on"] || wf[true]
    assert_equal [{ "cron" => "*/10 * * * *" }], on["schedule"]
    native = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/native.yml")))["jobs"].values
    required = native.select { |job| RerunUnplacedMacJobs::REQUIRED_MAC_JOBS.include?(job["name"]) }
    assert_equal RerunUnplacedMacJobs::REQUIRED_MAC_JOBS, required.map { |job| job["name"] }
    assert(required.none? { |job| job.key?("concurrency") }, "a lane's wait would read as stuck")
    assert on.key?("workflow_dispatch"), "a person can run the sweep at once"
    job = wf["jobs"].fetch("sweep")
    assert_match(/ubuntu/, job["runs-on"])
    assert_equal "github.event_name != 'merge_group'", job["if"], "every other trigger sweeps, a finished Native run included"
    sweep = job["steps"].find { |step| step["run"] == "ruby scripts/rerun-unplaced-mac-jobs.rb --sweep" }
    assert sweep
    assert on.key?("merge_group"), "a stalled queue finishes no Native run, so its own run starts the clock"
    assert_equal "rerun-unplaced-mac-jobs-sweep", job.dig("concurrency", "group"), "one sweep at a time"
    # Stopping a stuck queue run starts the next one, which must not end the sweep before the pull request is put back.
    refute job.dig("concurrency", "cancel-in-progress")
    wait = wf["jobs"].fetch("queue-wait")
    refute wait.key?("concurrency"), "the queue's second entry must not end the first one's wait"
    first = wait["steps"].first["run"][/\Asleep (\d+)\z/, 1].to_i
    assert_operator first, :>, RerunUnplacedMacJobs::QUEUE_STUCK_MINUTES * 60
    assert_includes wait["steps"].last["run"], "gh workflow run rerun-unplaced-mac-jobs.yml"
    gaps = wait["steps"].last["run"][/for wait in ([\d ]+);/, 1].split.map(&:to_i)
    assert_operator gaps.max, :<=, 600, "a run's last job at work can finish between two sweeps and leave it stuck"
    assert_operator first + gaps.sum, :>, RerunUnplacedMacJobs::QUEUE_WORKING_MINUTES * 60, "a run left at work is looked at again"
    assert_operator wait["timeout-minutes"] * 60, :>, first + gaps.sum
    assert_equal "${{ vars.SPOONJOY_LOCAL_MAC }}", sweep.dig("env", "SPOONJOY_LOCAL_MAC"), "without it no Mac ever reads as idle"
    assert_equal "${{ steps.app-token.outputs.token }}", sweep.dig("env", "QUEUE_TOKEN")
    assert_equal true, job["steps"].find { |step| step["id"] == "app-token" }["continue-on-error"], "the sweep does the rest without it"
    pick = native.find { |other| other["name"] == "App bundle" }
    assert_includes pick["runs-on"], "'#{RerunUnplacedMacJobs::LOCAL_MAC_LABEL}'"
  end
end
