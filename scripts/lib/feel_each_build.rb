# frozen_string_literal: true

require "json"
require "open3"
require_relative "github_outage"

# Which phones a published iPhone build failed in "Feel of each build" (feel-each-build.yml), for the App Store workflow
# (#758). Only a phone whose own test failed counts, in a run that finished. Most runs are cancelled or wait hours for a
# Mac, so waiting for all six would stop most releases.
class FeelEachBuild
  class Error < StandardError; end

  # Ouro UI for Apple's feel-phones.yml names the job and the step, and its ci-broken-runner.sh the annotations. The step
  # decides, because a phone's job also fails when its Mac is lost. When the runner breaks during the test, the step passes
  # the first time and fails on the fresh runner, and only an annotation says that the app did neither.
  PHONE = /\AFeel \/ Spoonjoy on (.+?)(?:, on a fresh runner)? at \h{40}\z/
  TEST = "The app's Ouro Feel tests"
  BROKEN_RUNNER = /\A(Broken runner|Runner failed)/
  RESULTS = %w[success failure].freeze

  # phones: the names of those that failed. unread: links to failed runs in which no phone has a result.
  Result = Struct.new(:phones, :unread)
  Attempt = Struct.new(:path, :conclusion, :url)
  PhoneTest = Struct.new(:phone, :at, :conclusion, :job)

  def initialize(repository)
    @repository = repository
  end

  # since: a UTC day no later than the build's first run, so that only the runs from then on are listed.
  def result(sha, since:)
    runs = get("actions/workflows/feel-each-build.yml/runs?per_page=100&created=%3E%3D#{since}", "workflow_runs")
    finished, others = runs.select { |run| run["display_title"] == "Feel of TestFlight #{sha}" }.flat_map { |run| attempts(run) }
                           .partition { |attempt| RESULTS.include?(attempt.conclusion) }
    tests = finished.to_h { |attempt| [attempt, phone_tests(attempt)] }
    read = tests.reject { |_, found| found.empty? }.keys.map(&:url)
    unread = finished.select { |attempt| attempt.conclusion == "failure" }.map(&:url).uniq - read
    tests = tests.values.flatten
    return Result.new([], unread) if tests.none? { |test| failed?(test) }

    # A pass clears its phone even in a run that was cancelled or is still going; a failure there doesn't count.
    others = others.flat_map { |attempt| phone_tests(attempt) }
    # A rerun lists the jobs it kept again, under new ids and without their annotations, so the first of each is read.
    tests = (tests + others).group_by { |test| [test.phone, test.at] }.values
                            .reject { |copies| failed?(copies.first) && (copies - others).empty? }
                            .map { |copies| copies.min_by(&:job) }
    Result.new(tests.group_by(&:phone).select { |_, of_phone| failed_last?(of_phone) }.keys.sort, unread)
  end

  private

  def failed?(test) = test&.conclusion == "failure"

  # Whether the newest result that is the app's own is a failure.
  def failed_last?(tests)
    tests.any? { |test| failed?(test) } && failed?(tests.sort_by(&:at).reverse.find { |test| !broken_runner?(test) })
  end

  def broken_runner?(test)
    get("check-runs/#{test.job}/annotations?per_page=100").flatten.any? { |note| note["title"].to_s.match?(BROKEN_RUNNER) }
  end

  # A rerun hides how the attempt before it ended.
  def attempts(run)
    last = run["run_attempt"]
    (1..last).map do |number|
      path = "actions/runs/#{run['id']}/attempts/#{number}"
      Attempt.new(path, number == last ? run["conclusion"] : get(path).first["conclusion"], run["html_url"])
    end
  end

  # The result of each job that tested a phone.
  def phone_tests(attempt)
    get("#{attempt.path}/jobs?per_page=100", "jobs").filter_map do |job|
      phone = job["name"][PHONE, 1]
      test = phone && job["steps"].to_a.find { |step| step["name"] == TEST && RESULTS.include?(step["conclusion"]) }
      PhoneTest.new(phone.gsub("|", " or "), test["completed_at"], test["conclusion"], job["id"]) if test
    end
  end

  # Every page of an answer, or with a key, everything in that list.
  def get(path, list = nil)
    pages = GitHubOutage.retrying(Error) do
      out, err, status = Open3.capture3("gh", "api", "--paginate", "--slurp", "repos/#{@repository}/#{path}")
      raise Error, "GitHub could not be read: #{err.strip}" unless status.success?

      JSON.parse(out)
    end
    list ? pages.flat_map { |page| page.fetch(list) } : pages
  end
end
