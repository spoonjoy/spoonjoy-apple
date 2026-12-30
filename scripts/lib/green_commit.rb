# frozen_string_literal: true

# Publish only from green: a commit goes to TestFlight or the App Store only after its own Native push run on main
# passed every check main's branch protection requires. The Mac checks that run skips, because the merge queue had already
# passed them on the same commit, count as the queue's run left them. TestFlight's candidate verifier reads this list,
# and the App Store workflow sends only builds that TestFlight published.
module GreenCommit
  # Native's jobs for the required checks on main, by name. Keep in step with the branch protection and AGENTS.md.
  REQUIRED_CHECKS = [
    "Swift tests",
    "App bundle",
    "Contracts"
  ].freeze
  # Jobs of their own until #811 made them steps of Swift tests. An older commit's queue run still has them.
  NOW_IN_SWIFT_TESTS = ["Reins journeys", "Native scenario verifier"].freeze
  NATIVE_WORKFLOW_PATH = ".github/workflows/native.yml"

  # The checks the merge queue ran on sha, as { name => job }, once they all passed; otherwise nil. The queue merges the
  # very commit it tested. Yields a run's id for its jobs. Reads the jobs, not the run, which may still be finishing.
  def self.queue_checks(runs, sha:)
    Array(runs).each do |run|
      next unless run["head_sha"] == sha && run["event"] == "merge_group" && run["path"] == NATIVE_WORKFLOW_PATH

      jobs = Array(yield(run["id"]))
      next if jobs.any? { |job| NOW_IN_SWIFT_TESTS.include?(job["name"]) && !%w[success skipped].include?(job["conclusion"]) }

      checks = jobs.select { |job| REQUIRED_CHECKS.include?(job["name"]) }
      next unless checks.map { |job| job["name"] }.sort == REQUIRED_CHECKS.sort
      return checks.to_h { |job| [job["name"], job] } if checks.all? { |job| job["status"] == "completed" && job["conclusion"] == "success" }
    end
    nil
  end

  # A push run's jobs, with each required check it skipped replaced by the queue's result for the same commit.
  def self.with_queue_checks(jobs, runs, sha:, &jobs_of)
    skipped = Array(jobs).select { |job| job["conclusion"] == "skipped" && REQUIRED_CHECKS.include?(job["name"]) }
    checks = (queue_checks(runs, sha: sha, &jobs_of) if skipped.any?) || {}
    Array(jobs).map { |job| skipped.include?(job) ? checks.fetch(job["name"], job) : job }
  end
end
