# frozen_string_literal: true

# Decides whether a walk that runs on main once a day goes ahead, and makes sure a failed one is noticed. WALKS lists them.
#
# Run: ruby scripts/daily-walks.rb two-phones|self-hosted due|report (in each walk's workflow; tests in
# scripts/test/daily_walks_test.rb)
#
#   due     Before a scheduled walk: cancels this run when a walk really ran on main in the last RECENT_HOURS.
#   report  After a walk on main: one that failed opens the walk's issue, or comments on it; one that passed closes it. A
#           walk that never got a Mac tested nothing, so its run ends as cancelled, never as a pass. When none has got
#           one for SILENT_DAYS, or when `due` itself broke, that opens the issue too.
#
# A walk really ran when its job had a runner and has ended. Only success is a pass: a job stopped at its time limit ends
# as cancelled (run 51650481692), as does one that never got a Mac, which has no runner. One refused by a full
# lane ends as failed, with no runner either (#592). The issue is how anyone hears of it: the
# org's red-main reporter (ourostack/.github tools/red-main) reads only runs of pushes.
require "json"
require "open3"
require "time"
require_relative "lib/github_issues"

class DailyWalks
  # job is the name GitHub shows: a job in a workflow that another calls has the calling job's name in front.
  Walk = Struct.new(:workflow, :job, :title, :label, :about, :results, keyword_init: true)
  WALKS = {
    "two-phones" => Walk.new(workflow: "two-phones.yml", job: "Chef and cook on two phones",
                             title: "The two-phone walk needs a look", label: "two-phones", about: "The two-phone walk on main",
                             results: "Both phones' results are in the run's `two-phones-*` artifact."),
    "self-hosted" => Walk.new(workflow: "self-hosted-daily.yml", job: "Self-hosted server / Self-hosted server journey",
                              title: "The self-hosted server walk needs a look", label: "self-hosted-server",
                              about: "The self-hosted server walk on main",
                              results: "If the app got as far as opening, its screens and the server's log are in the run's `self-hosted-journey-xcresult-*` artifact. Otherwise the job's log says where it stopped.")
  }.freeze
  # A day's three tries start about 3 hours apart, so a walk stops the later ones. Longer would also stop the next day's
  # when a walk waited until the afternoon for its Mac.
  RECENT_HOURS = 12
  SILENT_DAYS = 3

  def self.gh(*args)
    out, status = Open3.capture2("gh", *args)
    raise "gh #{args.first(3).join(' ')} failed" unless status.success?

    out
  end

  def initialize(walk:, repo:, run_id:, issues:, gh: self.class.method(:gh), now: Time.now, pause: method(:sleep))
    @walk = walk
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

    stop("Already answered", "A walk already ran on main at #{walk['started_at']}: #{walk['html_url']}")
  end

  # due: how the job before the walk ended. When it broke, there was no walk, and the run is red already.
  def report(due:)
    if due != "success"
      tell(nil, "The check before the walk [failed](https://github.com/#{@repo}/actions/runs/#{@run_id}), so there was no walk.") unless @issues.open_issue(@walk.title)
      return
    end
    walk = jobs(@run_id).find { |job| job["name"] == @walk.job }
    return unplaced unless walk && ran?(walk)

    issue = @issues.open_issue(@walk.title)
    if walk["conclusion"] != "success"
      tell(issue, "The walk [failed](#{walk['html_url']}) on #{walk['head_sha']}. #{@walk.results}")
    elsif issue
      @issues.comment(issue["number"], "The walk [passed](#{walk['html_url']}) on #{walk['head_sha']}.")
      @issues.update(issue["number"], "state" => "closed")
    end
  end

  private

  def unplaced
    # The oldest run shows that the schedule has been going long enough to judge.
    going = runs.any? { |run| Time.parse(run["created_at"]) < @now - (SILENT_DAYS * 86_400) }
    if going && walks.none? { |job| Time.parse(job["started_at"]) > @now - (SILENT_DAYS * 86_400) } && !@issues.open_issue(@walk.title)
      tell(nil, "No walk has run on `main` for #{SILENT_DAYS} days: GitHub never gave one a Mac, or the lane it waits in was full. The latest try is https://github.com/#{@repo}/actions/runs/#{@run_id}.")
    end
    stop("No answer", "This walk never got a Mac, or the lane it waits in was full (#592): it neither passed nor failed")
  end

  def tell(issue, text)
    return @issues.comment(issue["number"], text) if issue

    @issues.ensure_label
    @issues.create(@walk.title, "#{text}\n\n`#{@walk.workflow}` tries the walk on `main` each day. This issue closes itself when one passes.")
  end

  # A run whose walk was skipped would show as a pass, as main's Feel did for three days (#596).
  # The title is what the org's list of waits goes by (ourostack/.github tools/waiting/waiting.mjs lists them).
  def stop(kind, reason)
    puts "::notice title=#{kind}::#{reason}"
    @gh.call("run", "cancel", @run_id.to_s, "--repo", @repo)
    @pause.call(240)
    raise "GitHub didn't cancel this run"
  end

  def ran?(job)
    !job["runner_name"].to_s.empty? && !job["conclusion"].nil?
  end

  # The walks that really ran, newest first.
  def walks
    @walks ||= runs.flat_map { |run| jobs(run["id"]) }.select { |job| job["name"] == @walk.job && ran?(job) }
                   .sort_by { |job| job["started_at"] }.reverse
  end

  # A run can wait most of a day for its Mac, so this reads a day further back than SILENT_DAYS.
  def runs
    since = (@now - ((SILENT_DAYS + 1) * 86_400)).utc.iso8601
    @runs ||= JSON.parse(@gh.call("api", "repos/#{@repo}/actions/workflows/#{@walk.workflow}/runs?branch=main&created=%3E#{since}&per_page=100"))["workflow_runs"]
  end

  def jobs(run_id)
    JSON.parse(@gh.call("api", "repos/#{@repo}/actions/runs/#{run_id}/jobs?filter=all&per_page=100"))["jobs"]
        .sort_by { |job| -job["run_attempt"].to_i }
  end
end

if $PROGRAM_NAME == __FILE__
  name, command = ARGV
  walk = DailyWalks::WALKS[name]
  abort "Usage: ruby scripts/daily-walks.rb #{DailyWalks::WALKS.keys.join('|')} due|report" unless walk && ARGV.size == 2 && %w[due report].include?(command)
  repo = ENV.fetch("GITHUB_REPOSITORY")
  issues = GitHubIssues.new(repo: repo, token: ENV.fetch("GH_TOKEN"), label: walk.label, description: walk.about)
  walks = DailyWalks.new(walk: walk, repo: repo, run_id: ENV.fetch("GITHUB_RUN_ID"), issues: issues)
  command == "due" ? walks.due : walks.report(due: ENV.fetch("DUE"))
end
