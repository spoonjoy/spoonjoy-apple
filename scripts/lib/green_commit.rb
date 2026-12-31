# frozen_string_literal: true

# Publish only from green: a commit goes to TestFlight or the App Store only after its own Native push run on main
# passed every check main's branch protection requires. The Mac checks that run skips, because the merge queue had already
# passed them on the same commit, count as the queue's run left them. So do those the queue skipped too, because every file
# changed since it last passed them is one they can't read (UNREAD_BY_MAC_CHECKS). TestFlight's candidate verifier reads
# this list, and the App Store workflow sends only builds that TestFlight published.
#
# Keep to Ruby 2.6 here and in the verifier: Swift tests runs the verifier with macOS's own /usr/bin/ruby.
module GreenCommit
  # Native's jobs for the required checks on main, by name. Keep in step with the branch protection and AGENTS.md.
  REQUIRED_CHECKS = [
    "Swift tests",
    "App bundle",
    "Contracts"
  ].freeze
  # The ones a commit can borrow from an earlier one. Contracts reads files they can't, and runs every time.
  MAC_CHECKS = ["Swift tests", "App bundle"].freeze
  FAILED = %w[failure timed_out].freeze
  # Jobs of their own until #811 made them steps of Swift tests. An older commit's queue run still has them.
  NOW_IN_SWIFT_TESTS = ["Reins journeys", "Native scenario verifier"].freeze
  NATIVE_WORKFLOW_PATH = ".github/workflows/native.yml"

  # Files Swift tests and App bundle can't read: both jobs delete them before they check anything, so one that starts to
  # open a file listed here fails. A change to only these can't change either job's answer. In the 50 pull requests merged
  # up to 2026-12-31 that was about one in four, and each still held the queue for both builds, 40 to 55 minutes
  # (ourostack/.github#1238). Anything not listed runs both. Before you add a file, check that no test looks for it with
  # a glob or only if it exists: such a test would pass without it.
  UNREAD_BY_MAC_CHECKS = %w[
    changes/** scripts/test/** walks/**
    AGENTS.md ouro-check.json .github/ouro-current.json .github/scripts/test_*.py
    scripts/parity-sheet.rb scripts/lib/parity_sheet.rb scripts/rerun-by-hand-runs.rb scripts/rerun-unplaced-mac-jobs.rb
    .github/workflows/*.yml
  ].freeze
  # The workflows those jobs read, and the one that defines them.
  WORKFLOWS_READ = %w[native journeys feel-each-build self-hosted-server two-phones testflight testflight-signing-dry-run]
                   .map { |name| ".github/workflows/#{name}.yml" }.freeze
  # GitHub lists at most 300 files of a comparison.
  MAX_FILES = 300
  # How far back to look for a commit the queue really tested.
  MAX_STEPS = 30

  def self.unread?(path)
    return false if WORKFLOWS_READ.include?(path)

    UNREAD_BY_MAC_CHECKS.any? { |pattern| File.fnmatch?(pattern.sub("/**", "/**/*"), path, File::FNM_PATHNAME | File::FNM_DOTMATCH) }
  end

  # Deletes them from a Mac job's checkout.
  def self.delete_unread_files(root = Dir.pwd)
    Dir.chdir(root) do
      files = Dir.glob("**/*", File::FNM_DOTMATCH).select { |path| !path.start_with?(".git/") && File.file?(path) && unread?(path) }
      raise "none of the files the Mac checks don't read is here" if files.empty?

      File.delete(*files)
      puts "Deleted #{files.length} files this job doesn't read, so it can be skipped when only they change."
    end
  end

  # The checks that stand for sha: the queue's own on that commit, or the Mac checks of the nearest one before it with
  # nothing between them but files those can't read. Otherwise nil, and so when the queue's last word on a commit in
  # between was a failed Mac check. own: false leaves out the queue's run of sha itself.
  # github answers runs(sha), jobs(run_id) and comparison(base, head), as GitHub's API does; parent(sha) is a sha.
  def self.checks_for(sha, github, own: true)
    earlier = false
    MAX_STEPS.times do
      if own || earlier
        runs = github.runs(sha)
        jobs = Hash.new { |known, id| known[id] = github.jobs(id) }
        checks = queue_checks(runs, sha: sha) { |id| jobs[id] }
        return earlier ? checks.slice(*MAC_CHECKS) : checks if checks
        return nil if jobs.values.flatten.any? { |job| MAC_CHECKS.include?(job["name"]) && FAILED.include?(job["conclusion"]) }
      end

      earlier = true
      parent = github.parent(sha)
      return nil if parent.nil?

      files = github.comparison(parent, sha)["files"]
      return nil unless files.is_a?(Array) && files.length < MAX_FILES
      return nil unless files.flat_map { |file| [file.fetch("filename"), file["previous_filename"]].compact }.all? { |path| unread?(path) }

      sha = parent
    end
    nil
  end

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

  # A push run's jobs, with each required Mac check it skipped replaced by the result that stands for it.
  def self.with_queue_checks(jobs, sha, github)
    skipped = Array(jobs).select { |job| job["conclusion"] == "skipped" && REQUIRED_CHECKS.include?(job["name"]) }
    checks = (checks_for(sha, github) if skipped.any?) || {}
    Array(jobs).map { |job| skipped.include?(job) ? checks.fetch(job["name"], job) : job }
  end
end
