# frozen_string_literal: true

require "json"
require "open3"
require_relative "github_outage"

# Which phones a published iPhone build failed in "Feel of each build" (feel-each-build.yml), for the App Store workflow
# (#758). Only a phone whose own test failed counts, in a run that finished. Most runs are cancelled or wait hours for a
# Mac, so waiting for all six would stop most releases.
class FeelEachBuild
  class Error < StandardError; end

  # Ouro UI for Apple's feel-phones.yml names the job and the step. The step decides, because a phone's job also fails
  # when its Mac is lost, and passes untested when its simulator is broken and a fresh runner takes the phone over.
  PHONE = /\AFeel \/ Spoonjoy on (.+?)(?:, on a fresh runner)? at \h{40}\z/
  TEST = "The app's Ouro Feel tests"
  RESULTS = %w[success failure].freeze

  # phones: the names of those that failed. unread: links to failed runs in which no phone has a result.
  Result = Struct.new(:phones, :unread)

  def initialize(repository)
    @repository = repository
  end

  # since: a UTC day no later than the build's first run, so that only the runs from then on are listed.
  def result(sha, since:)
    tests = []
    unread = []
    runs = get("workflows/feel-each-build.yml/runs?per_page=100&created=%3E%3D#{since}", "workflow_runs")
    runs.select { |run| run["display_title"] == "Feel of TestFlight #{sha}" }.each do |run|
      finished = finished_attempts(run)
      found = finished.keys.flat_map { |path| phone_tests(get("#{path}/jobs?per_page=100", "jobs")) }
      unread << run["html_url"] if found.empty? && finished.value?("failure")
      tests.concat(found)
    end
    # The newest result of each phone, so a pass on a rerun clears the failure before it.
    newest = tests.group_by(&:first).map { |_, results| results.max_by { |_, at, _| at } }
    Result.new(newest.select { |_, _, conclusion| conclusion == "failure" }.map(&:first).sort, unread)
  end

  private

  # The path and conclusion of each attempt that finished. A rerun hides how the attempt before it ended.
  def finished_attempts(run)
    last = run["run_attempt"]
    (1..last).to_h do |number|
      path = "runs/#{run['id']}/attempts/#{number}"
      [path, number == last ? run["conclusion"] : get(path).first["conclusion"]]
    end.select { |_, conclusion| RESULTS.include?(conclusion) }
  end

  # [phone, when its test ended, "success" or "failure"] for each job that tested one.
  def phone_tests(jobs)
    jobs.filter_map do |job|
      phone = job["name"][PHONE, 1]
      test = phone && job["steps"].to_a.find { |step| step["name"] == TEST && RESULTS.include?(step["conclusion"]) }
      [phone.gsub("|", " or "), test["completed_at"], test["conclusion"]] if test
    end
  end

  # Every page of an answer, or with a key, everything in that list.
  def get(path, list = nil)
    pages = GitHubOutage.retrying(Error) do
      out, err, status = Open3.capture3("gh", "api", "--paginate", "--slurp", "repos/#{@repository}/actions/#{path}")
      raise Error, "GitHub could not be read: #{err.strip}" unless status.success?

      JSON.parse(out)
    end
    list ? pages.flat_map { |page| page.fetch(list) } : pages
  end
end
