# frozen_string_literal: true

# Reruns a run somebody started by hand on a branch when all that failed in it is jobs GitHub never gave a Mac. Such a
# run waits hours for its turn in the by-hand lane (journeys.yml), so on 2026-12-29 three in a row were dropped with
# nothing tested, and each stood still until somebody noticed. It goes to the back of the lane, up to attempt 10.
# A run whose branch has moved on or is gone, or that has any other failure, is left for whoever started it.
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
    failed = jobs.reject { |job| %w[success skipped neutral].include?(job["conclusion"]) }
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

  def main(env = ENV)
    repo = env.fetch("GITHUB_REPOSITORY")
    failed = []
    recent_failures(repo).each do |run|
      next unless branch_still_there?(repo, run)
      next unless only_unplaced?(with_messages(repo, RerunUnplacedMacJobs.gh_jobs(repo, run["id"])))

      name = "run #{run['id']} (#{run['name']}, #{run['head_branch']})"
      next puts("#{name}: not rerun: attempt #{run['run_attempt']} was the last") if run["run_attempt"] >= LAST_ATTEMPT

      gh("run", "rerun", run["id"].to_s, "--failed", "--repo", repo)
      puts "#{name}: rerun: GitHub never gave it a Mac on attempt #{run['run_attempt']}"
    rescue RuntimeError => e
      failed << "#{run['id']}: #{e.message}"
    end
    raise "Not rerun, do it by hand: #{failed.join('; ')}" if failed.any?
  end
end

RerunByHandRuns.main if $PROGRAM_NAME == __FILE__
