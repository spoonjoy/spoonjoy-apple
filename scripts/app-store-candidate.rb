#!/usr/bin/env ruby
# frozen_string_literal: true

# Chooses the build of one platform that the App Store workflow sends, and writes the listing that goes with it: the
# listing.json of its commit, with its What's New (scripts/lib/app_store_candidate.rb says how and why).
#
#   ruby scripts/app-store-candidate.rb --platform IOS|MAC_OS --output PATH [--github-output PATH]
#
# Run it in a whole clone after `ruby scripts/testflight-builds.rb tags`. ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_BASE64
# must be set, and GH_TOKEN and GITHUB_REPOSITORY for the iPhone. SPOONJOY_REVIEW_DEMO_USERNAME, SPOONJOY_REVIEW_DEMO_PASSWORD and APP_REVIEW_CONTACT_PHONE join the App
# Review details when they are set, so the file at --output is as secret as they are. With --github-output it writes send=true when a build of this platform is tagged, so the workflow can
# skip a platform that has none yet, sha: the commit the listing and its screenshots come from, and live_sha and live_version: the commit and version number of the build that
# is live now (empty when unknown), which `changelog.rb retire` takes. It also writes live_crashed: the live version and
# build, such as "1.3.4 (188)", when TestFlight has a crash for it, and nothing when it has none. A build with a crash is
# never sent, so one on the live build came after it was chosen (#678).

require "json"
require "optparse"
require_relative "lib/app_store_candidate"
require_relative "lib/app_store_live"
require_relative "lib/feel_each_build"
require_relative "lib/testflight_crash_gate"

# Reads the live build and each build's crash facts from App Store Connect, and how it did on the phones from GitHub.
class Store < AppStoreLive
  # The states in which Apple keeps what both platforms share closed: sent, being reviewed, or approved but not live yet.
  WITH_APP_REVIEW = %w[WAITING_FOR_REVIEW IN_REVIEW ACCEPTED WAITING_FOR_EXPORT_COMPLIANCE PENDING_CONTRACT PENDING_APPLE_RELEASE
                       PENDING_DEVELOPER_RELEASE PROCESSING_FOR_APP_STORE].freeze

  def with_app_review?(platform)
    @client.get("/v1/apps/#{app_id}/appStoreVersions", "filter[platform]" => platform,
                                                       "filter[appStoreState]" => WITH_APP_REVIEW.join(","), "limit" => 1)["data"].any?
  end

  # The submission says so until it is sent again. The version stops saying it once a new build is attached, which the
  # action does before it finds that something has to wait.
  def rejected?(platform)
    @client.get("/v1/reviewSubmissions", "filter[app]" => app_id, "filter[platform]" => platform,
                                         "filter[state]" => "UNRESOLVED_ISSUES", "limit" => 1)["data"].any?
  end

  # A failed read is a warning, so it can't hold back the release that would fix the crash; the next hour asks again.
  def live_crashed(platform)
    build = live_build(platform)
    return unless build && crash_reasons(platform, build).any?

    "#{live(platform)['data'].first.dig('attributes', 'versionString')} (#{build})"
  rescue AppStoreCandidate::Error, AppStoreListing::Error => e
    puts "::warning::#{platform}: could not read the live build's crashes: #{e.message}"
  end

  # Why a build must not be sent. The action skips an expired build too, and would send an older one with its listing.
  def reasons_against(platform, build)
    return ["build #{build} is expired in TestFlight"] if find(platform, build)&.dig("attributes", "expired")

    crash_reasons(platform, build) + (platform == "IOS" ? feel_reasons(build) : [])
  end

  # "Feel of each build" tests the iPhone's builds only.
  def feel_reasons(build)
    sha, time = AppStoreCandidate.run_git(File.expand_path("..", __dir__), "log", "-1", "--format=%H %ct", "testflight/ios/#{build}").split
    result = FeelEachBuild.new(ENV.fetch("GITHUB_REPOSITORY")).result(sha, since: Time.at(time.to_i).utc.strftime("%F"))
    result.unread.each { |url| puts "::warning::IOS: build #{build}: no phone's result was found in #{url}. If its phones were tested, scripts/lib/feel_each_build.rb has an old name for their jobs." }
    result.phones.empty? ? [] : ["build #{build} failed \"Feel of each build\" on #{result.phones.join(', ')}"]
  end

  def find(platform, build)
    (@found ||= {})[[platform, build]] ||= @client.get("/v1/builds", "filter[app]" => app_id, "filter[version]" => build,
                                                       "filter[preReleaseVersion.platform]" => platform, "limit" => 1)["data"].first
  end

  def crash_reasons(platform, build)
    found = find(platform, build)
    return ["App Store Connect has no #{platform} build #{build}"] unless found

    AppStoreCandidate.crash_reasons(TestflightCrashGate::Reader.new(@client, app_id: app_id).facts(found.fetch("id")))
  end
end

options = {}
OptionParser.new do |opts|
  opts.on("--platform P", %w[IOS MAC_OS]) { |value| options[:platform] = value }
  opts.on("--output PATH") { |value| options[:output] = value }
  opts.on("--github-output PATH") { |value| options[:github_output] = value }
end.parse!
abort "--platform IOS|MAC_OS and --output are required" unless options[:platform] && options[:output]

root = File.expand_path("..", __dir__)
begin
  store = Store.from_env
  plan = AppStoreCandidate.plan(platform: options[:platform], store: store, root: root)
rescue AppStoreCandidate::Error, AppStoreListing::Error, FeelEachBuild::Error => e
  abort "::error::#{options[:platform]}: #{e.message}"
end
plan.warnings.each { |warning| puts "::warning::#{options[:platform]}: #{warning}" }
File.write(options[:output], "#{JSON.pretty_generate(plan.listing)}\n")
short = Changelog::STORE_PLATFORMS.fetch(options[:platform])
tagged = !AppStoreCandidate.run_git(root, "tag", "--merged", "origin/main", "--list", "testflight/#{short}/*").empty?
if options[:github_output]
  File.write(options[:github_output], "send=#{tagged}\nsha=#{plan.sha}\nlive_sha=#{plan.live_sha}\nlive_crashed=#{store.live_crashed(options[:platform])}\n", mode: "a")
end
summary = if plan.build
            "### #{options[:platform]}: build #{plan.build} is the newest fit for the App Store\n\nWhat's New, if it is not live already:\n\n#{plan.whats_new.gsub(/^/, '> ')}\n"
          else
            "### #{options[:platform]}: no build newer than the live one is fit for the App Store\n"
          end
puts summary
File.write(ENV["GITHUB_STEP_SUMMARY"], "#{summary}\n", mode: "a") if ENV["GITHUB_STEP_SUMMARY"]
