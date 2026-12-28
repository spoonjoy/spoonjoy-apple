#!/usr/bin/env ruby
# frozen_string_literal: true

# Records which commit each TestFlight build came from, and reads the records back (scripts/lib/testflight_builds.rb).
#
#   ruby scripts/testflight-builds.rb record ios|mac BUILD SHA   # by testflight.yml; needs deployments: write
#   ruby scripts/testflight-builds.rb tags                       # in a whole clone; needs deployments: read
#   ruby scripts/testflight-builds.rb list                       # platform, build and commit of each record
#
# GH_TOKEN and GITHUB_REPOSITORY must be set.

require "json"
require "open3"
require_relative "lib/github_outage"
require_relative "lib/testflight_builds"

class GitHubRefusal < StandardError; end

def gh(*args, body: nil)
  out, err, status = Open3.capture3("gh", "api", *args, *(body ? ["--input", "-"] : []), stdin_data: body ? JSON.generate(body) : "")
  raise GitHubRefusal, "gh api #{args.first} failed: #{err.strip}" unless status.success?

  out
end

def deployments(repository)
  gh("--paginate", "repos/#{repository}/deployments?environment=#{TestflightBuilds::ENVIRONMENT}&task=#{TestflightBuilds::TASK}&per_page=100",
     "--jq", ".[]|tojson").lines.map { |line| JSON.parse(line) }
end

def recorded(repository)
  TestflightBuilds.builds(deployments(repository))
rescue GitHubRefusal => e
  abort "::error::#{e.message}"
end

# Writes only what isn't there yet, so it can be run again after an outage that hid whether a write was saved. A build
# number already recorded at another commit is never recorded over. Returns the deployment's id.
def record(repository, platform, build, sha, body)
  same_build = deployments(repository).select { |found| TestflightBuilds.builds([found]).any? { |known| known.first(2) == [platform, build.to_i] } }
  other = same_build.find { |found| found["sha"] != sha }
  abort "::error::#{platform} build #{build} is already recorded at #{other['sha']}, so it was not recorded at #{sha}" if other

  id = same_build.first&.fetch("id")
  return id if id && JSON.parse(gh("repos/#{repository}/deployments/#{id}/statuses?per_page=100")).any? { |status| status["state"] == "success" }

  id ||= JSON.parse(gh("repos/#{repository}/deployments", body: body)).fetch("id")
  gh("repos/#{repository}/deployments/#{id}/statuses", "-f", "state=success", "-f", "description=On TestFlight as #{platform} build #{build}")
  id
end

def git(*args)
  out, err, status = Open3.capture3("git", *args)
  [out, err, status.success?]
end

repository = ENV["GITHUB_REPOSITORY"].to_s
case repository.empty? ? [] : ARGV
in ["record", platform, build, sha]
  begin
    body = TestflightBuilds.deployment_body(platform, build, sha)
    id = GitHubOutage.retrying(GitHubRefusal) { record(repository, platform, build, sha, body) }
  rescue ArgumentError, GitHubRefusal => e
    abort "::error::Cannot record this build: #{e.message}"
  end
  puts "Recorded #{sha[0, 7]} as #{platform} build #{build} (deployment #{id}, environment #{TestflightBuilds::ENVIRONMENT})"
in ["tags"]
  out, err, ok = git("for-each-ref", "--format=%(refname:strip=2) %(objectname)", "refs/tags/testflight/")
  abort "::error::git for-each-ref failed: #{err.strip}" unless ok
  make, warnings = TestflightBuilds.plan(recorded(repository), out.lines.to_h(&:split))
  made = make.select do |name, sha|
    # A build of a branch this clone does not hold is not main's, so it is left out.
    _, err, ok = git("tag", name, sha)
    warnings << "#{name} could not be tagged at #{sha[0, 7]}: #{err.strip}" unless ok
    ok
  end
  warnings.each { |warning| puts "::warning::#{warning}" }
  puts "#{made.length} recorded build(s) tagged in this clone#{made.empty? ? '' : ": #{made.map(&:first).join(', ')}"}"
in ["list"]
  recorded(repository).each { |platform, build, sha| puts "#{TestflightBuilds.tag(platform, build)} #{sha}" }
else
  abort File.read(__FILE__)[/^# Records.*?(?=^\n)/m].gsub(/^# ?/, "")
end
