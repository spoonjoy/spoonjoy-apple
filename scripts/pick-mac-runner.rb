# frozen_string_literal: true

# Picks where Native's Mac jobs run: Ari's Mac (the self-hosted runner labelled spoonjoy-local-mac) when it is up and
# not too busy, otherwise a hosted xcode-27 runner. GitHub's runs-on can't say "whichever is free", so the "Mac runner"
# job decides for App bundle, and the "Swift runner" job for Swift tests. App bundle waits behind one run there, and a
# merge-queue run's behind two, so that a pull request's waiting build seldom sends the queue's to the hosted runners.
# In the day to 2026-12-25 15:50Z no build here took over 10 minutes, and 8 sent to hosted runners because this Mac was
# busy were never placed.
#
# A pull request's App bundle that would need a hosted Mac answers "queue" and skips: the merge queue builds the exact
# commit that merges. On 2026-12-27 pull requests took 12 of the 22 xcode-27 Macs GitHub gave this repository and
# TestFlight got 3, so merged changes didn't reach testers (#739).
#
# Swift tests goes there only from a merge-queue run, by App bundle's rule. On 2026-12-27 the queue stood still for 50
# minutes waiting for Intel Macs while this Mac was idle. The queue tests two
# entries at once so that the second one's small jobs wait for a Linux runner while this Mac works on the first: on
# 2026-12-28 the Mac stood idle for up to 19 minutes at the start of each run (#811).
#
# On a push to main it first asks whether the merge queue already passed every required check on this very commit, as it had
# for all 74 pushes from 24 to 27 December 2026. Then it answers "tested" and the Mac jobs skip: repeating them took 15 hours of
# hosted Macs a day and held each TestFlight build back 53 minutes at the median. Any doubt runs them.
#
# Every run also answers "tested" when all that changed since a commit the queue passed is files the Mac jobs can't read,
# such as a workflow or a changelog line (GreenCommit.checks_for).
#
# The Mac publishes its state to the repository variable SPOONJOY_LOCAL_MAC ("v1 <unix time> <state> <free GiB>
# <5-minute load>", written by the runner's heartbeat launch agent), because a workflow's token can't read self-hosted
# runners. The job also counts this repository's other unfinished runs with a job on the local label. Anything
# unexpected picks hosted.
#
# Run: ruby scripts/pick-mac-runner.rb [swift] (in the workflow; tests in scripts/test/pick_mac_runner_test.rb)
require "json"
require "open3"
require "time"
require_relative "lib/green_commit"

module PickMacRunner
  LABEL = "spoonjoy-local-mac"
  # The heartbeat writes at least every 2 minutes; a sleeping or unplugged Mac stops writing.
  MAX_AGE_SECONDS = 300
  MAX_RUN_WAIT_SECONDS = 1800
  # The heartbeat's own limit for low-disk, which it doesn't report while the Mac is busy.
  MIN_FREE_GIB = 20
  # The highest 5-minute load a run accepts while the Mac runs something of ours ("busy"). A high load is a risk, not a
  # certain timeout: at 85 to 190 the four builds once took 32 minutes, past the job's timeout then, but others finished in
  # about 7 while the load reached 89 and 125. A build alone reaches 56.
  MAX_BUSY_LOAD = 60
  # A merge-queue run accepts any load, on an idle Mac ("loaded") too: the run before it can leave a high one behind.
  # Four jobs took 14 minutes at 122 to 140 (run 52121250102), and a hosted Mac can take an hour or never come (#599, #739).

  # Unfinished runs an App bundle may wait behind there.
  MAX_AHEAD = 1
  MAX_AHEAD_OF_MERGE_QUEUE = 2
  ACTIVE_JOB_STATUSES = %w[queued in_progress waiting pending requested].freeze

  OWNER = "arimendelow"

  module_function

  # Only trusted runs may use the Mac, because this repository is public: the merge queue, pushes to main,
  # and Ari opening, or pushing to, his own pull request from a branch of this repository. Reopening one or marking it
  # ready doesn't count: someone else may have pushed its last commit. The Mac's job-started hook has the same rule, but a
  # pull request that edits the workflow can get around both. What keeps strangers off the Mac is the repository setting
  # that holds every outside contributor's workflow run for approval, so never approve one that touches runs-on.
  def trusted_event?(event, ref, repo: nil, payload: {})
    return true if event == "merge_group"
    if event == "pull_request"
      pull = payload.fetch("pull_request", {})
      return !repo.nil? && %w[opened synchronize].include?(payload["action"]) && pull.dig("head", "repo", "full_name") == repo &&
             [pull.dig("user", "login"), payload.dig("sender", "login")] == [OWNER, OWNER]
    end

    event == "push" && ref == "refs/heads/main"
  end

  # Returns [runner, reason]; runner is "local" or "hosted".
  # vars.SPOONJOY_LOCAL_MAC is read when the run attempt starts (run_started), not when this job runs, so the heartbeat's
  # age is measured from then. A heartbeat read more than MAX_RUN_WAIT_SECONDS ago says too little about the Mac now.
  # A run may wait for a job ahead of it, so a busy Mac with disk and load to spare is fine. A merge-queue run may also
  # use an idle one the heartbeat calls loaded.
  def choose(trusted:, heartbeat:, now:, active_local_runs:, run_started: nil, merge_queue: false)
    return ["hosted", "this run may not use the local Mac"] unless trusted

    version, at, state, free, load = heartbeat.to_s.split
    return ["hosted", "no heartbeat from the local Mac"] unless version == "v1" && at.to_s.match?(/\A\d+\z/)

    read_at = run_started || now
    if now - read_at > MAX_RUN_WAIT_SECONDS
      return ["hosted", "this run attempt started over #{MAX_RUN_WAIT_SECONDS / 60} min ago, so the heartbeat it read is out of date"]
    end

    age = read_at - at.to_i
    # A merge-queue run stays through a gap: this Mac was up when its 433s-old heartbeat sent #747's to a hosted Mac (#739).
    return ["hosted", "the local Mac's heartbeat is #{age}s old"] if age > (merge_queue ? MAX_RUN_WAIT_SECONDS : MAX_AGE_SECONDS)
    load_fits = merge_queue ? %w[loaded busy].include?(state) : state == "busy" && load.to_i <= MAX_BUSY_LOAD
    has_room = load_fits && load.to_s.match?(/\A\d+\z/) && free.to_i >= MIN_FREE_GIB
    usable = state == "ready" || has_room
    return ["hosted", "the local Mac is #{state} (#{free} GiB free, load #{load || 'unknown'})"] unless usable
    return ["hosted", "the local Mac's state is unknown"] if active_local_runs.nil?
    if active_local_runs > (merge_queue ? MAX_AHEAD_OF_MERGE_QUEUE : MAX_AHEAD)
      return ["hosted", "#{active_local_runs} run(s) already waiting for or running on the local Mac"]
    end

    ["local", "#{active_local_runs} run(s) ahead of it there (#{free} GiB free, load #{load || 'unknown'})"]
  end

  def gh_json(path)
    out, err, status = Open3.capture3("gh", "api", "--paginate", "--slurp", path)
    raise "gh api #{path} failed: #{err.strip}" unless status.success?

    JSON.parse(out)
  end

  # This repository's unfinished runs, but for this one, with an unfinished job that asked for the local label.
  def active_local_runs(repo, own_run = nil)
    runs = %w[queued in_progress waiting pending requested].flat_map do |status|
      gh_json("repos/#{repo}/actions/runs?status=#{status}&per_page=100").flat_map { |page| page.fetch("workflow_runs") }
    end
    runs.uniq { |run| run.fetch("id") }.reject { |run| run.fetch("id").to_s == own_run }.count do |run|
      jobs = gh_json("repos/#{repo}/actions/runs/#{run.fetch('id')}/jobs?filter=latest&per_page=100")
             .flat_map { |page| page.fetch("jobs") }
      jobs.any? { |job| ACTIVE_JOB_STATUSES.include?(job["status"]) && Array(job["labels"]).include?(LABEL) }
    rescue RuntimeError => e
      # GitHub lists a run some seconds before it can list its jobs. Its jobs, if any, are only seconds old: count none.
      raise unless e.message.include?("(HTTP 404)")

      false
    end
  end

  # What GreenCommit asks GitHub.
  Queue = Struct.new(:repo) do
    def runs(sha)
      pages = PickMacRunner.gh_json("repos/#{repo}/actions/workflows/native.yml/runs?event=merge_group&head_sha=#{sha}&per_page=100")
      pages.flat_map { |page| page.fetch("workflow_runs") }
    end

    def jobs(run_id)
      PickMacRunner.gh_json("repos/#{repo}/actions/runs/#{run_id}/jobs?per_page=100").flat_map { |page| page.fetch("jobs") }
    end

    def parent(sha) = PickMacRunner.gh_json("repos/#{repo}/commits/#{sha}").first.fetch("parents").dig(0, "sha")
    def comparison(base, head) = PickMacRunner.gh_json("repos/#{repo}/compare/#{base}...#{head}").first
  end

  # Whether the merge queue's passes cover what the Mac jobs would test here; false when GitHub can't say. A queue run
  # never counts an earlier run of its own commit.
  def queue_tested?(env, out)
    !GreenCommit.checks_for(env.fetch("GITHUB_SHA"), Queue.new(env.fetch("GITHUB_REPOSITORY")), own: env["GITHUB_EVENT_NAME"] == "push").nil?
  rescue StandardError => e
    out.puts "Couldn't read the merge queue's result (#{e.message}); testing this commit again."
    false
  end

  # When this run attempt started, which is when it read vars.SPOONJOY_LOCAL_MAC; nil (age from now) if GitHub can't say.
  def attempt_started(env, out)
    path = "repos/#{env.fetch('GITHUB_REPOSITORY')}/actions/runs/#{env.fetch('GITHUB_RUN_ID')}/attempts/#{env.fetch('GITHUB_RUN_ATTEMPT')}"
    Time.parse(gh_json(path).first.fetch("run_started_at")).to_i
  rescue StandardError => e
    out.puts "Couldn't read when this run attempt started (#{e.message}); measuring the heartbeat from now."
    nil
  end

  # `swift` picks for Swift tests instead of App bundle: only a merge-queue run's goes there.
  def main(env = ENV, out: $stdout, swift: false)
    event = env.fetch("GITHUB_EVENT_NAME", "")
    ref = env.fetch("GITHUB_REF", "")
    job = swift ? "Swift tests" : "App bundle"
    if %w[push merge_group pull_request].include?(event) && queue_tested?(env, out)
      return answer("tested", "#{job}: skipped, because the merge queue already passed it on this commit, or on one that differs only in files it doesn't read.", env, out)
    end

    active = nil
    run_started = nil
    payload = env["GITHUB_EVENT_PATH"] ? JSON.parse(File.read(env["GITHUB_EVENT_PATH"])) : {}
    trusted = trusted_event?(event, ref, repo: env["GITHUB_REPOSITORY"], payload: payload)
    trusted &&= event == "merge_group" if swift
    if trusted
      begin
        active = active_local_runs(env.fetch("GITHUB_REPOSITORY"), env["GITHUB_RUN_ID"])
      rescue StandardError => e
        out.puts "Couldn't count runs on the local Mac (#{e.message}); picking hosted."
      end
      run_started = attempt_started(env, out)
    end
    runner, reason = choose(trusted: trusted, heartbeat: env["SPOONJOY_LOCAL_MAC"], now: Time.now.to_i,
                            active_local_runs: active, run_started: run_started, merge_queue: event == "merge_group")
    if event == "pull_request" && runner == "hosted" && !swift
      return answer("queue", "App bundle: skipped, because the merge queue builds it before this merges (#{reason}).", env, out)
    end

    answer(runner, "#{job}: #{runner == 'local' ? 'the local Mac' : 'a hosted runner'}, #{reason}.", env, out)
  end

  def answer(mac, line, env, out)
    out.puts line
    File.write(env["GITHUB_OUTPUT"], "mac=#{mac}\n", mode: "a") if env["GITHUB_OUTPUT"]
    File.write(env["GITHUB_STEP_SUMMARY"], "#{line}\n", mode: "a") if env["GITHUB_STEP_SUMMARY"]
    mac
  end
end

PickMacRunner.main(swift: ARGV == ["swift"]) if $PROGRAM_NAME == __FILE__
