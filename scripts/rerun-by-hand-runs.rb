# frozen_string_literal: true

# Reruns a run somebody started by hand on a branch when all that failed in it is jobs GitHub never gave a Mac. Such a
# run waits hours for its turn in the by-hand lane (journeys.yml), so on 2026-12-29 three in a row were dropped with
# nothing tested, and each stood still until somebody noticed. It goes to the back of the lane, up to attempt 10.
# A run whose branch has moved on or is gone, that was started again since, or that has any other failure, is left for
# whoever started it.
#
# Run: ruby scripts/rerun-by-hand-runs.rb (in rerun-unplaced-mac-jobs.yml's sweep; tests in
# scripts/test/rerun_by_hand_runs_test.rb)
require_relative "rerun-unplaced-mac-jobs"

module RerunByHandRuns
  LAST_ATTEMPT = 10
  # Older ones were dropped before this existed, or have been left on purpose.
  RECENT_HOURS = 12

  module_function

  def gh(...) = RerunUnplacedMacJobs.gh(...)

  def recent_failures(repo, now: Time.now)
    %w[push workflow_dispatch].product(%w[failure cancelled]).flat_map do |event, status|
      JSON.parse(gh("api", "repos/#{repo}/actions/runs?event=#{event}&status=#{status}&per_page=100"))["workflow_runs"]
    end.select { |run| run["head_branch"] != "main" && now - Time.parse(run["updated_at"]) < RECENT_HOURS * 3600 }
  end

  # Whether the run failed only for want of a Mac. A publisher is never rerun from here: TestFlight has rules of its own.
  def only_unplaced?(jobs)
    passed = jobs.select { |job| job["conclusion"] == "success" }.map { |job| job["name"] }
    failed = jobs.reject { |job| %w[success skipped neutral].include?(job["conclusion"]) }
    # ouro-ui-apple's feel-phones.yml gives a dropped phone a second job, so a pass there has already tested it.
    failed.reject! { |job| passed.include?("#{job['name']}, on a fresh runner") }
    # journeys.yml's Parity sheet fails for want of the pictures a dropped job would have taken, and reruns with it.
    pictures = failed.any? { |job| job["name"].match?(/Parity capture|Duo journeys/) && RerunUnplacedMacJobs.unplaced?(job) }
    failed.reject! { |job| job["name"].end_with?("Parity sheet") } if pictures
    failed.any? && failed.all? { |job| RerunUnplacedMacJobs.unplaced?(job) } &&
      jobs.none? { |job| RerunUnplacedMacJobs::PUBLISHERS.include?(job["name"]) }
  end

  def with_messages(repo, jobs)
    jobs.map do |job|
      waited = job["conclusion"] == "cancelled" && job["runner_name"].to_s.empty?
      notes = waited ? JSON.parse(gh("api", "repos/#{repo}/check-runs/#{job['id']}/annotations")) : []
      job.merge("messages" => notes.map { |note| note["message"].to_s })
    end
  end

  def branch_still_there?(repo, run)
    refs = JSON.parse(gh("api", "repos/#{repo}/git/matching-refs/heads/#{run['head_branch']}"))
    refs.any? { |ref| ref["ref"] == "refs/heads/#{run['head_branch']}" && ref.dig("object", "sha") == run["head_sha"] }
  end

  # Whether a later run of the same commit covers a dropped job. One started with another `only` input skips it.
  def started_again?(repo, run, jobs)
    path = "repos/#{repo}/actions/workflows/#{run['workflow_id']}/runs?head_sha=#{run['head_sha']}&per_page=100"
    later = JSON.parse(gh("api", path))["workflow_runs"]
                .select { |other| other["head_branch"] == run["head_branch"] && other["id"] > run["id"] }
    dropped = jobs.select { |job| RerunUnplacedMacJobs.unplaced?(job) }.map { |job| job["name"] }
    later.any? do |other|
      RerunUnplacedMacJobs.gh_jobs(repo, other["id"]).any? { |job| dropped.include?(job["name"]) && job["conclusion"] != "skipped" }
    end
  end

  def main(env = ENV)
    repo = env.fetch("GITHUB_REPOSITORY")
    failed = []
    recent_failures(repo).each do |run|
      next unless branch_still_there?(repo, run)

      jobs = with_messages(repo, RerunUnplacedMacJobs.gh_jobs(repo, run["id"]))
      next unless only_unplaced?(jobs)

      name = "run #{run['id']} (#{run['name']}, #{run['head_branch']})"
      next puts("#{name}: not rerun: attempt #{run['run_attempt']} was the last") if run["run_attempt"] >= LAST_ATTEMPT

      next puts("#{name}: not rerun: it was started again since") if started_again?(repo, run, jobs)

      gh("run", "rerun", run["id"].to_s, "--failed", "--repo", repo)
      puts "#{name}: rerun: GitHub never gave it a Mac on attempt #{run['run_attempt']}"
    rescue RuntimeError => e
      failed << "#{run['id']}: #{e.message}"
    end
    raise "Not rerun, do it by hand: #{failed.join('; ')}" if failed.any?
  end
end

RerunByHandRuns.main if $PROGRAM_NAME == __FILE__
