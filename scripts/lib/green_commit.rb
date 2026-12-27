# frozen_string_literal: true

# Publish only from green: a commit goes to TestFlight or the App Store only after its own Native push run on main
# passed every check main's branch protection requires. TestFlight's candidate verifier reads this list,
# and the App Store workflow sends only builds that TestFlight published.
module GreenCommit
  # Native's jobs for the required checks on main, by name. Keep in step with the branch protection and AGENTS.md.
  REQUIRED_CHECKS = [
    "Swift tests",
    "Native scenario verifier",
    "App bundle",
    "Contracts",
    "Reins journeys"
  ].freeze
  # A main commit from before Reins journeys (#212, 2026-11-06) that an explicit TestFlight rollback selects has no
  # such job; there it may be absent, never skipped or failed. Everything else on main needs every check.
  ADDED_LATER = ["Reins journeys"].freeze

  # The checks a commit's Native run must carry. rollback: an explicit, reasoned rollback to an older main commit.
  def self.required_for(jobs, rollback: false)
    return REQUIRED_CHECKS unless rollback

    names = Array(jobs).map { |job| job["name"] }
    REQUIRED_CHECKS.reject { |name| ADDED_LATER.include?(name) && !names.include?(name) }
  end
end
