# frozen_string_literal: true

# Reruns a Native run of a pull request, or of a push to main (TestFlight waits on it), when its
# only failures are jobs GitHub's hosted macOS pool never placed: they wait 15 to 35 minutes with no runner, then GitHub
# cancels them with "The job was not acquired by Runner of type hosted even after multiple attempts" (#450). Up to
# attempt 3; a run with any other failure is left for a person. A merge-queue run that fails only that way costs
# its pull request its place, so the pull request is put back in the queue instead, with a comment that counts toward
# the same 3 attempts (#514). The Ouro Current app enqueues: an entry the workflow's own token enqueues starts no
# merge_group run (ourostack/gatefold's requeue.yml), so it would stall.
# A job whose machine died partway counts the same as one never placed (#558). In a TestFlight run (#594), a job that
# publishes is retried only when it was never placed, because one that started may have uploaded its build. It is
# retried up to attempt 20, until main has a newer commit or 3 attempts have each lost a Mac partway. A Launch smoke
# that failed is never retried: passing on a second try would send a build that crashed to the App Store.
#
# Run: ruby scripts/rerun-unplaced-mac-jobs.rb (in rerun-unplaced-mac-jobs.yml; tests in
# scripts/test/rerun_unplaced_mac_jobs_test.rb)
#
# With --sweep (after every Native run, same workflow) it also catches a job GitHub neither places nor cancels: on
# 2026-11-24 #460's Reins journeys sat queued with no runner for over an hour while other macos-26 jobs were placed. A
# pull request's Native run whose required macOS job has been queued for a runner over STUCK_MINUTES, while fewer than
# HOSTED_MAC_CAP hosted macOS jobs run, is cancelled and its failed jobs rerun. The optional checks on main wait hours
# for their lane, and GitHub counts that wait in started_at, so they can't be told from stuck ones and are never
# restarted: no merge waits on them. A stuck merge-queue run is left alone too, because cancelling it would drop its
# pull request from the queue, unless Ari's Mac is idle and the job still has no hosted one QUEUE_STUCK_MINUTES into the run
# (QUEUE_WORKING_MINUTES while a hosted Mac works on another of its required jobs), or
# the job waits for Ari's Mac itself (pick-mac-runner.rb). When that Mac goes offline
# GitHub keeps the job for it, up to a day, and never offers it to another. So a build that has waited there over
# LOCAL_STUCK_MINUTES, with that Mac at work on nothing of ours meanwhile, is stopped in the Native run of a pull
# request, of main's newest commit or of a live queue entry, and the rerun, or the entry put back in the queue, picks a Mac again.
# A Native run whose pull request is closed, or has a newer commit, is cancelled:
# GitHub runs no pull_request workflow for a conflicted pull request, closing included, so neither pr-closed.yml nor
# Native's own cancel-in-progress stops those (#497's run held lane c3 for over two hours on 2026-12-15).
require "json"
require "open3"
require "time"
require_relative "pick-mac-runner"

module RerunUnplacedMacJobs
  UNPLACED = "was not acquired by Runner"
  TIMED_OUT = "exceeded the maximum execution time"
  # orphan-runs.yml stops what is left of a run once its entry has left the queue, so that says nothing about the job.
  ORPHANED = "The run was canceled by @github-actions[bot]"
  LAST_ATTEMPT = 3
  # An attempt took GitHub 18 to 53 minutes to give up on 2026-12-29. The third ended at 03:43 and nothing asked again,
  # while other jobs got Macs from 03:59 and testers' iPhones waited for main's next commit (#836).
  RELEASE_LAST_ATTEMPT = 20
  # Reins journeys waited 96 minutes for a Mac on 2026-12-22 and then passed (run 51002920856).
  STUCK_MINUTES = 100
  # Counted from when Ari's Mac last worked on a job of ours, if that is later: until then the others wait their turn,
  # however long a loaded Mac takes. If it dies partway, that job's time limit ends it.
  LOCAL_STUCK_MINUTES = 45
  # Nothing merges past a stuck entry, so everything behind it waits: #747's stood for over two hours on
  # 2026-12-27 with Ari's Mac idle. Its pull request goes to the back of the queue, and the next entry starts at once.
  # Counted from the run's start, as queue-wait's sweeps are: #720's App bundle was only queued 7 minutes into its run.
  QUEUE_STUCK_MINUTES = 20
  # While a hosted Mac works on another of its required jobs, a queue run is slow, not stuck. #819 and #820 lost their
  # Swift tests 10 to 12 minutes in at 02:02Z on 2026-12-29, and #821 its Reins journeys at 02:38Z with two checks passed (#811).
  QUEUE_WORKING_MINUTES = 60
  LOCAL_MAC_LABEL = "spoonjoy-local-mac"
  REQUIRED_MAC_JOBS = ["Swift tests", "Reins journeys", "Native scenario verifier", "App bundle"].freeze
  # GitHub Free runs at most 5 macOS jobs at once across the org (xcode-27 included); at the cap, waiting is expected.
  HOSTED_MAC_CAP = 5
  HOSTED_MAC_LABEL = /\A(macos-|xcode-)/

  module_function

  def hosted_mac?(job)
    Array(job["labels"]).any? { |label| label.match?(HOSTED_MAC_LABEL) }
  end

  def local_mac?(job)
    Array(job["labels"]).include?(LOCAL_MAC_LABEL)
  end

  # When Ari's Mac last worked on one of these jobs, or nil. A job stopped before it got there names no runner.
  def local_last_worked(jobs, now: Time.now)
    jobs.select { |job| local_mac?(job) && !job["runner_name"].to_s.empty? }
        .map { |job| job["status"] == "completed" ? Time.parse(job["completed_at"]) : now }.max
  end

  # Whether a queue run has had its time to get its jobs onto hosted Macs, so an idle local Mac should have them instead.
  def queue_run_overdue?(jobs, started, now: Time.now)
    working = jobs.any? { |job| REQUIRED_MAC_JOBS.include?(job["name"]) && job["status"] == "in_progress" && hosted_mac?(job) }
    now - Time.parse(started) > (working ? QUEUE_WORKING_MINUTES : QUEUE_STUCK_MINUTES) * 60
  end

  # Required macOS jobs waiting for a runner for more than hosted_limit minutes, or LOCAL_STUCK_MINUTES for Ari's Mac.
  def stuck_jobs(jobs, hosted_limit: STUCK_MINUTES, now: Time.now, last_worked: local_last_worked(jobs, now: now))
    jobs.select do |job|
      limit = local_mac?(job) ? LOCAL_STUCK_MINUTES : hosted_limit
      job["status"] == "queued" && job["runner_name"].to_s.empty? && (hosted_mac?(job) || local_mac?(job)) &&
        REQUIRED_MAC_JOBS.include?(job["name"]) &&
        now - [Time.parse(job["started_at"]), (last_worked if local_mac?(job))].compact.max > limit * 60
    end
  end

  # Whether a queue run picking now would get Ari's Mac with nothing of ours ahead of it.
  def local_mac_idle?(jobs, heartbeat, now: Time.now)
    return false if jobs.any? { |job| local_mac?(job) && job["status"] != "completed" }

    PickMacRunner.choose(trusted: true, heartbeat: heartbeat, now: now.to_i, active_local_runs: 0, merge_queue: true).first == "local"
  end

  # Returns [:cancel, :restart or :none, reason].
  def decide_sweep(event:, attempt:, stuck:, busy_hosted_macs:, pull_request_open:, moves: false)
    local = stuck.any? { |job| local_mac?(job) }
    if moves && stuck.any?
      return [:restart, "GitHub had not placed #{stuck.map { |job| job['name'] }.join(', ')} over #{QUEUE_STUCK_MINUTES} minutes into the run, while Ari's Mac was idle"]
    end
    return [:none, "#{event} runs are left alone unless a build waits for Ari's Mac, or a queue run could move there"] unless event == "pull_request" || local
    return [:cancel, "its pull request is closed or has a newer commit"] unless pull_request_open
    return [:none, "no job is stuck"] if stuck.empty?
    names = stuck.map { |job| job["name"] }.join(", ")
    if !local && busy_hosted_macs >= HOSTED_MAC_CAP
      return [:none, "#{busy_hosted_macs} hosted macOS jobs are running, the cap of #{HOSTED_MAC_CAP}: #{names} is waiting its turn"]
    end
    return [:none, "attempt #{attempt} was the last: #{names} is still stuck"] if attempt >= LAST_ATTEMPT
    return [:restart, "#{names} waited over #{LOCAL_STUCK_MINUTES} minutes for Ari's Mac"] if local

    [:restart, "GitHub has not placed #{names} for over #{STUCK_MINUTES} minutes while #{busy_hosted_macs} hosted macOS job(s) run"]
  end

  def unplaced?(job)
    job["conclusion"] == "cancelled" && job["runner_name"].to_s.empty? &&
      job["messages"].any? { |message| message.include?(UNPLACED) }
  end

  # A Mac that dies mid-job (#558) never closes the step it was in, and GitHub stops the job past its time limit. Both
  # signs are needed: a job somebody cancelled can leave a step open too, and an ordinary timeout closes them all.
  # One given to a Mac that was already gone has no steps (#792's Swift tests, 2026-12-28).
  def machine_died?(job)
    steps = Array(job["steps"])
    job["conclusion"] == "cancelled" && (steps.empty? || steps.any? { |step| step["status"] == "in_progress" }) &&
      job["messages"].any? { |message| message.include?(TIMED_OUT) }
  end

  # A job still waiting on others when its run is stopped ends cancelled too, with no message.
  def stopped_as_leftover?(job)
    job["conclusion"] == "cancelled" && (job["messages"].empty? || job["messages"].any? { |message| message.include?(ORPHANED) })
  end

  def step_failed?(job)
    Array(job["steps"]).any? { |step| step["conclusion"] == "failure" }
  end

  # testflight.yml's jobs that put a build out. "Build for TestFlight" isn't one: a build it uploaded before its Mac died
  # reaches nobody, so it can run again.
  PUBLISHERS = ["Publish internal TestFlight", "Upload Mac App Store build"].freeze
  REQUEUE_MARKER = "<!-- rerun-unplaced-mac-jobs:requeued -->"
  QUEUE_BRANCH = %r{\Agh-readonly-queue/[^/]+/pr-(\d+)-}

  # Leaves out each phone that Ouro Feel's own second go passed on a fresh runner. Running it again would take a Mac for
  # nothing, and in a TestFlight run upload the same build twice (#836).
  def without_recovered(jobs)
    passed = jobs.select { |job| job["conclusion"] == "success" }.map { |job| job["name"] }
    jobs.reject { |job| job["conclusion"] != "success" && passed.include?(job["name"].sub(/( at \S+)?\z/, ', on a fresh runner\1')) }
  end

  # A check waits on a pull request's run and a merge-queue entry's, and TestFlight on a push to main.
  # Native starts main's TestFlight run, and that one a build's Feel run, so their own event is workflow_run.
  def waited_on?(event, branch)
    %w[pull_request merge_group].include?(event) || (%w[workflow_run push].include?(event) && branch == "main")
  end

  # Returns [:rerun, :requeue or :none, reason]. For a merge-queue run, attempt counts the times its pull request was
  # put back, plus one.
  def decide(event:, attempt:, jobs:, branch:, last: LAST_ATTEMPT)
    return [:none, "#{event} runs of #{branch} are not rerun: nothing waits on them"] unless waited_on?(event, branch)

    # Saving a build's pages (feel-each-build.yml) checks nothing, so its failure is no reason to leave the phones out.
    failed = without_recovered(jobs).select { |job| %w[failure cancelled timed_out].include?(job["conclusion"]) && !job["name"].match?(%r{\APages(?: /|\z)}) }
    failed.reject! { |job| stopped_as_leftover?(job) } if event == "merge_group"
    unplaced, rest = failed.partition { |job| unplaced?(job) }
    died, other = rest.partition { |job| machine_died?(job) && !step_failed?(job) && !PUBLISHERS.include?(job["name"]) }
    names = ->(list) { list.map { |job| job["name"] }.join(", ") }
    return [:none, "no job went unplaced or lost its machine"] if unplaced.empty? && died.empty?
    return [:none, "#{names[other]} failed for another reason"] unless other.empty?

    what = [("GitHub never placed #{names[unplaced]}" if unplaced.any?),
            ("the machine running #{names[died]} died (#558)" if died.any?)].compact.join(" and ")
    return [:none, "attempt #{attempt} was the last: #{what}"] if attempt >= last

    [event == "merge_group" ? :requeue : :rerun, "#{what} on attempt #{attempt}"]
  end

  def gh(*args, token: nil)
    out, status = Open3.capture2(token ? { "GH_TOKEN" => token } : {}, "gh", *args)
    raise "gh #{args.first(3).join(' ')} failed" unless status.success?

    out
  end

  # Rerunning only the failed jobs keeps the Mac runner job's old pick, which sent App bundle back to the pool that never
  # placed it on all five attempts of #553. Rerunning Mac runner picks again, and App bundle, which needs it, follows, but
  # no other job does: when another job failed too, the whole run is rerun.
  def rerun_elsewhere(repo, run_id, jobs)
    left = without_recovered(jobs)
    unfinished = left.reject { |job| %w[success skipped].include?(job["conclusion"]) }
    failed = unfinished.map { |job| job["name"] }
    pick = jobs.find { |job| job["name"] == "Mac runner" }
    # --failed would run a recovered phone again, and what follows it. So one job at a time: this script looks again when that attempt ends.
    sent = jobs.any? { |job| job["name"] == PUBLISHERS.first && job["conclusion"] == "success" }
    how = if left.size < jobs.size && (sent || failed.size == 1) then ["--job", unfinished.first["id"].to_s]
          elsif !pick || !failed.include?("App bundle") then [run_id.to_s, "--failed"]
          elsif failed == ["App bundle"] then ["--job", pick["id"].to_s]
          else [run_id.to_s]
          end
    gh("run", "rerun", *how, "--repo", repo)
  end

  def queued_pull_request(repo, branch, token)
    number = branch[QUEUE_BRANCH, 1] or raise "#{branch} is not a merge-queue branch"
    owner, name = repo.split("/")
    query = "query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number)" \
            "{id number state isInMergeQueue mergeQueueEntry{headCommit{oid}} comments(last:100){nodes{body}}}}}"
    JSON.parse(gh("api", "graphql", "-f", "query=#{query}", "-F", "owner=#{owner}", "-F", "name=#{name}", "-F", "number=#{number}",
                  token: token)).dig("data", "repository", "pullRequest")
  end

  def pause(seconds) = sleep(seconds)

  def failed_entry?(pr, failed_sha)
    pr["isInMergeQueue"] && pr.dig("mergeQueueEntry", "headCommit", "oid") == failed_sha
  end

  # The run can finish before GitHub drops the entry that just failed. Wait for it to go, so it isn't read as
  # "already back in the queue" (#520). GitHub keeps a failed entry for as long as one ahead of it is waiting, and
  # builds later entries on top of it, so take it out when it stays (#581).
  def without_failed_entry(repo, branch, failed_sha, pr, token)
    2.times do |round|
      8.times do
        return pr unless failed_entry?(pr, failed_sha)

        pause(15)
        pr = queued_pull_request(repo, branch, token)
      end
      return pr unless failed_entry?(pr, failed_sha)
      next if round == 1

      puts "The queue still holds ##{pr['number']}'s failed entry after 2 minutes: taking it out"
      begin
        gh("api", "graphql", "-f", "query=mutation($id:ID!){dequeuePullRequest(input:{id:$id}){mergeQueueEntry{id}}}",
           "-f", "id=#{pr['id']}", token: token)
      rescue RuntimeError => e
        # GitHub may have dropped it, or merged the pull request, since the last read: the next read tells.
        puts "Taking it out failed: #{e.message}"
      end
      pr = queued_pull_request(repo, branch, token)
    end
    raise "The merge queue still holds ##{pr['number']}'s failed entry: take it out and put it back by hand"
  end

  # How many times the pull request was put back, plus one.
  def queue_attempt(pr)
    pr["comments"]["nodes"].count { |comment| comment["body"].include?(REQUEUE_MARKER) } + 1
  end

  def requeue(repo, pr, reason, token)
    return puts("##{pr['number']} is #{pr['state'].downcase}, not requeued") unless pr["state"] == "OPEN"
    return puts("##{pr['number']} is already back in the queue") if pr["isInMergeQueue"]

    gh("api", "graphql", "-f", "query=mutation($id:ID!){enqueuePullRequest(input:{pullRequestId:$id}){mergeQueueEntry{position}}}",
       "-f", "id=#{pr['id']}", token: token)
    gh("pr", "comment", pr["number"].to_s, "--repo", repo, "--body",
       "Put back in the merge queue: #{reason}, so its queue entry failed (#514).\n\n#{REQUEUE_MARKER}", token: token)
  end

  # Attempts that only waited for a Mac cost nothing. Ones whose Mac died held it for up to its time limit.
  def release_last_attempt(repo, run_id)
    jobs = JSON.parse(gh("api", "--paginate", "--slurp", "repos/#{repo}/actions/runs/#{run_id}/jobs?filter=all&per_page=100"))
               .flat_map { |page| page["jobs"] }
    lost = jobs.select { |job| job["conclusion"] == "cancelled" && !job["runner_name"].to_s.empty? }.map { |job| job["run_attempt"] }.uniq
    lost.size >= LAST_ATTEMPT ? LAST_ATTEMPT : RELEASE_LAST_ATTEMPT
  end

  def main(env = ENV)
    repo = env.fetch("GITHUB_REPOSITORY")
    run_id = env.fetch("RUN_ID")
    run = JSON.parse(gh("api", "repos/#{repo}/actions/runs/#{run_id}"))
    jobs = JSON.parse(gh("api", "--paginate", "--slurp", "repos/#{repo}/actions/runs/#{run_id}/attempts/#{run['run_attempt']}/jobs?per_page=100"))
               .flat_map { |page| page["jobs"] }
    jobs.each do |job|
      job["messages"] = []
      next unless job["conclusion"] == "cancelled"

      annotations = JSON.parse(gh("api", "repos/#{repo}/check-runs/#{job['id']}/annotations"))
      job["messages"] = annotations.map { |annotation| annotation["message"].to_s }
    end
    attempt = run["run_attempt"]
    if run["event"] == "merge_group"
      token = env["QUEUE_TOKEN"].to_s
      raise "No Ouro Current app token (vars.OURO_CURRENT_CLIENT_ID): put #{run['head_branch']}'s pull request back by hand" if token.empty?

      pr = queued_pull_request(repo, run["head_branch"], token)
      attempt = queue_attempt(pr)
    end
    release = run["display_title"].to_s.start_with?("TestFlight ")
    action, reason = decide(event: run["event"], attempt: attempt, jobs: jobs, branch: run["head_branch"],
                            last: release ? release_last_attempt(repo, run_id) : LAST_ATTEMPT)
    puts "#{action}: #{reason}"
    if action == :rerun
      # Rerunning an old commit's run would cancel the checks of a newer one.
      return puts("not rerun: its pull request closed, or there is a newer commit") if %w[pull_request push].include?(run["event"]) && !newest?(repo, run)

      return puts("not rerun: main has a newer commit, or another TestFlight run is waiting") if release && !testflight_turn?(repo, run)

      return puts("not rerun: a newer build has its own Feel run") if run["display_title"].to_s.start_with?("Feel of ") && newer_feel?(repo, run)

      rerun_elsewhere(repo, run_id, jobs)
    end
    return unless action == :requeue

    requeue(repo, without_failed_entry(repo, run["head_branch"], run["head_sha"], pr, token), reason, token)
  end
end

module RerunUnplacedMacJobs
  module_function

  def gh_jobs(repo, run_id)
    JSON.parse(gh("api", "--paginate", "--slurp", "repos/#{repo}/actions/runs/#{run_id}/jobs?filter=latest&per_page=100"))
        .flat_map { |page| page["jobs"] }
  end

  # When GitHub can't say, the run is left open: cancelling a live pull request's checks is the worse mistake.
  def pull_request_open?(repo, run)
    # By branch, because GitHub lists no pull requests for a fork's commit.
    head = "#{run.dig('head_repository', 'owner', 'login')}:#{run['head_branch']}"
    JSON.parse(gh("api", "-X", "GET", "repos/#{repo}/pulls", "-f", "state=open", "-f", "head=#{head}"))
        .any? { |pr| pr.dig("head", "sha") == run["head_sha"] }
  rescue RuntimeError, JSON::ParserError
    true
  end

  def newest?(repo, run)
    return pull_request_open?(repo, run) if run["event"] == "pull_request"

    JSON.parse(gh("api", "repos/#{repo}/commits/main"))["sha"] == run["head_sha"]
  end

  # TestFlight runs one at a time and keeps one waiting, so a retry would replace a waiting rollback or hold up a newer
  # commit. The run's name carries its commit (testflight.yml).
  def testflight_turn?(repo, run)
    newest = "TestFlight #{JSON.parse(gh('api', "repos/#{repo}/commits/main"))['sha']}"
    others = JSON.parse(gh("api", "repos/#{repo}/actions/workflows/testflight.yml/runs?per_page=30"))["workflow_runs"].reject do |other|
      other["id"] == run["id"] || other["status"] == "completed" || (other["event"] == "workflow_run" && other["display_title"] != newest)
    end
    others.empty? && run["display_title"] == newest
  end

  # Only the newest build waits for the phones' Mac lane (feel-each-build.yml). A run that found no build has no "Feel /" job.
  def newer_feel?(repo, run)
    JSON.parse(gh("api", "repos/#{repo}/actions/workflows/feel-each-build.yml/runs?per_page=30"))["workflow_runs"].any? do |other|
      other["id"] > run["id"] && gh_jobs(repo, other["id"]).any? { |job| job["name"].start_with?("Feel /") }
    end
  end

  # Cancels each Native run with a stuck job that can still be rerun or put back, then waits for each to stop and reruns its failed jobs, or puts its pull
  # request back in the queue.
  def sweep(env = ENV)
    repo = env.fetch("GITHUB_REPOSITORY")
    # Every unfinished run in the repository counts toward the hosted Macs in use (After TestFlight, Mac capture and
    # others too); only Native's runs are restarted. The token can't see other repositories, which run no
    # macOS jobs today. A run whose other jobs wait in their lanes reads "pending", even when one job is stuck.
    runs = %w[queued in_progress pending].flat_map do |status|
      JSON.parse(gh("api", "repos/#{repo}/actions/runs?status=#{status}&per_page=100"))["workflow_runs"]
    end.uniq { |run| run["id"] }
    jobs = runs.to_h { |run| [run["id"], gh_jobs(repo, run["id"])] }
    busy = jobs.values.flatten.count { |job| job["status"] == "in_progress" && hosted_mac?(job) }
    last_worked = local_last_worked(jobs.values.flatten)
    local_idle = local_mac_idle?(jobs.values.flatten, env["SPOONJOY_LOCAL_MAC"])
    cancelled = []
    failed = []
    token = env["QUEUE_TOKEN"].to_s
    runs.select { |run| run["path"].to_s.start_with?(".github/workflows/native.yml") }.each do |run|
      open = run["event"] != "pull_request" || pull_request_open?(repo, run)
      moves = run["event"] == "merge_group" && local_idle && queue_run_overdue?(jobs[run["id"]], run["run_started_at"])
      limit = moves ? 0 : STUCK_MINUTES
      action, reason = decide_sweep(event: run["event"], attempt: run["run_attempt"], stuck: stuck_jobs(jobs[run["id"]], hosted_limit: limit, last_worked: last_worked),
                                    busy_hosted_macs: busy, pull_request_open: open, moves: moves)
      puts "run #{run['id']} (#{run['event']}, #{run['head_branch']}): #{action}: #{reason}"
      next if action == :none

      if run["event"] == "merge_group"
        raise "no Ouro Current app token to put #{run['head_branch']}'s pull request back" if token.empty?

        # A queue run can outlast its entry: a person took the pull request out, or another check failed.
        pr = queued_pull_request(repo, run["head_branch"], token)
        failed_check = jobs[run["id"]].any? { |job| %w[failure cancelled timed_out].include?(job["conclusion"]) }
        next puts("run #{run['id']}: not stopped: its entry failed or left the queue") if failed_check || !failed_entry?(pr, run["head_sha"])
        next puts("run #{run['id']}: not stopped: attempt #{queue_attempt(pr)} was the last") if queue_attempt(pr) >= LAST_ATTEMPT
      end
      # An older main commit's run would take the one waiting place TestFlight has from the newest commit's.
      next puts("run #{run['id']}: not stopped: main has a newer commit") if run["event"] == "push" && !newest?(repo, run)
      if action == :restart
        latest = gh_jobs(repo, run["id"])
        next puts("run #{run['id']}: not stopped: a hosted Mac works on another of its jobs now") if moves && !queue_run_overdue?(latest, run["run_started_at"])
        next puts("run #{run['id']}: not stopped: its job has a Mac now") if stuck_jobs(latest, hosted_limit: limit).empty?
      end

      gh("run", "cancel", run["id"].to_s, "--repo", repo)
      cancelled << [run, reason] if action == :restart
    rescue RuntimeError => e
      failed << "run #{run['id']}: #{e.message}"
    end
    # The queue's first: a pull request left out of it is the worst thing to run out of time on.
    cancelled.partition { |run, _| run["event"] == "merge_group" }.flatten(1).each do |run, reason|
      # GitHub gives a cancelled job up to 5 minutes to stop, and refuses to rerun the run until then (#553 waited 5:01).
      36.times do
        break if JSON.parse(gh("api", "repos/#{repo}/actions/runs/#{run['id']}"))["status"] == "completed"

        pause 10
      end
      if run["event"] == "merge_group"
        pr = queued_pull_request(repo, run["head_branch"], token)
        next requeue(repo, without_failed_entry(repo, run["head_branch"], run["head_sha"], pr, token), reason, token)
      end
      # Rerunning an old commit's run would cancel the checks of one pushed meanwhile.
      next puts("run #{run['id']}: not rerun: its pull request closed, or there is a newer commit") unless newest?(repo, run)

      rerun_elsewhere(repo, run["id"], gh_jobs(repo, run["id"]))
    rescue RuntimeError => e
      failed << "run #{run['id']}: #{e.message}"
    end
    raise "Not cancelled or restarted, do it by hand: #{failed.join('; ')}" if failed.any?
  end
end

if $PROGRAM_NAME == __FILE__
  ARGV.include?("--sweep") ? RerunUnplacedMacJobs.sweep : RerunUnplacedMacJobs.main
end
