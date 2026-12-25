# frozen_string_literal: true

# Decides whether the two-phone walk (two-phones.yml) runs, and makes sure a failed one is noticed.
#
# Run: ruby scripts/two-phone-walks.rb due|report (in two-phones.yml; tests in scripts/test/two_phone_walks_test.rb)
#
#   due     Before a scheduled walk: cancels this run when a walk really ran on main in the last RECENT_HOURS.
#   report  After a walk on main: one that failed opens the issue TITLE, or comments on it; one that passed closes it. A
#           walk that never got a Mac tested nothing, so its run ends as cancelled, never as a pass. When none has got
#           one for SILENT_DAYS, or when `due` itself broke, that opens the issue too.
#
# A walk really ran when its job had a runner and has ended. Only success is a pass: a job stopped at its time limit ends
# as cancelled (run 51650481692), as does one that never got a Mac, which has no runner. The issue is how anyone hears of it: the
# org's red-main reporter (ourostack/.github tools/red-main) reads only runs of pushes.
require "json"
require "open3"
require "time"
require_relative "lib/github_issues"

class TwoPhoneWalks
  WORKFLOW = "two-phones.yml"
  JOB = "Chef and cook on two phones"
  TITLE = "The two-phone walk needs a look"
  # A day's three tries start about 3 hours apart, so a walk stops the later ones. Longer would also stop the next day's
  # when a walk waited until the afternoon for its Mac.
  RECENT_HOURS = 12
  SILENT_DAYS = 3

  def self.gh(*args)
    out, status = Open3.capture2("gh", *args)
    raise "gh #{args.first(3).join(' ')} failed" unless status.success?

    out
  end

  def initialize(repo:, run_id:, issues:, gh: self.class.method(:gh), now: Time.now, pause: method(:sleep))
    @repo = repo
    @run_id = Integer(run_id)
    @issues = issues
    @gh = gh
    @now = now
    @pause = pause
  end

  def due
    # Not this run's own: someone who reruns a failed walk wants another.
    walk = walks.find { |job| job["run_id"] != @run_id && Time.parse(job["started_at"]) > @now - (RECENT_HOURS * 3600) }
    return puts("No walk has run on main in the last #{RECENT_HOURS} hours: this one goes ahead") unless walk

    stop("A walk already ran on main at #{walk['started_at']}: #{walk['html_url']}")
  end

  # due: how the job before the walk ended. When it broke, there was no walk, and the run is red already.
  def report(due:)
    if due != "success"
      tell(nil, "The check before the walk [failed](https://github.com/#{@repo}/actions/runs/#{@run_id}), so there was no walk.") unless @issues.open_issue(TITLE)
      return
    end
    walk = jobs(@run_id).find { |job| job["name"] == JOB }
    return unplaced unless walk && ran?(walk)

    issue = @issues.open_issue(TITLE)
    if walk["conclusion"] != "success"
      tell(issue, "The walk [failed](#{walk['html_url']}) on #{walk['head_sha']}. Both phones' results are in the run's `two-phones-*` artifact.")
    elsif issue
      @issues.comment(issue["number"], "The walk [passed](#{walk['html_url']}) on #{walk['head_sha']}.")
      @issues.update(issue["number"], "state" => "closed")
    end
  end

  private

  def unplaced
    # The oldest run shows that the schedule has been going long enough to judge.
    going = runs.any? { |run| Time.parse(run["created_at"]) < @now - (SILENT_DAYS * 86_400) }
    if going && walks.none? { |job| Time.parse(job["started_at"]) > @now - (SILENT_DAYS * 86_400) } && !@issues.open_issue(TITLE)
      tell(nil, "No walk has run on `main` for #{SILENT_DAYS} days: GitHub never gave one a Mac. The latest try is https://github.com/#{@repo}/actions/runs/#{@run_id}.")
    end
    stop("GitHub never gave this walk a Mac: it neither passed nor failed")
  end

  def tell(issue, text)
    return @issues.comment(issue["number"], text) if issue

    @issues.ensure_label
    @issues.create(TITLE, "#{text}\n\n`two-phones.yml` tries the walk on `main` each day. This issue closes itself when one passes.")
  end

  # A run whose walk was skipped would show as a pass, as main's Feel did for three days (#596).
  def stop(reason)
    puts "::notice::#{reason}"
    @gh.call("run", "cancel", @run_id.to_s, "--repo", @repo)
    @pause.call(240)
    raise "GitHub didn't cancel this run"
  end

  def ran?(job)
    !job["runner_name"].to_s.empty? && !job["conclusion"].nil?
  end

  # The walks that really ran, newest first.
  def walks
    @walks ||= runs.flat_map { |run| jobs(run["id"]) }.select { |job| job["name"] == JOB && ran?(job) }
                   .sort_by { |job| job["started_at"] }.reverse
  end

  # A run can wait most of a day for its Mac, so this reads a day further back than SILENT_DAYS.
  def runs
    since = (@now - ((SILENT_DAYS + 1) * 86_400)).utc.iso8601
    @runs ||= JSON.parse(@gh.call("api", "repos/#{@repo}/actions/workflows/#{WORKFLOW}/runs?branch=main&created=%3E#{since}&per_page=100"))["workflow_runs"]
  end

  def jobs(run_id)
    JSON.parse(@gh.call("api", "repos/#{@repo}/actions/runs/#{run_id}/jobs?filter=all&per_page=100"))["jobs"]
        .sort_by { |job| -job["run_attempt"].to_i }
  end
end

if $PROGRAM_NAME == __FILE__
  repo = ENV.fetch("GITHUB_REPOSITORY")
  issues = GitHubIssues.new(repo: repo, token: ENV.fetch("GH_TOKEN"), label: "two-phones", description: "The two-phone walk on main")
  walks = TwoPhoneWalks.new(repo: repo, run_id: ENV.fetch("GITHUB_RUN_ID"), issues: issues)
  case ARGV
  when ["due"] then walks.due
  when ["report"] then walks.report(due: ENV.fetch("DUE"))
  else abort "Usage: ruby scripts/two-phone-walks.rb due|report"
  end
end
