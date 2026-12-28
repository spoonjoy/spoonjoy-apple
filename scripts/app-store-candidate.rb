#!/usr/bin/env ruby
# frozen_string_literal: true

# Chooses the build of one platform that the App Store workflow sends, and writes the listing that goes with it: the
# listing.json of its commit, with its What's New (scripts/lib/app_store_candidate.rb says how and why).
#
#   ruby scripts/app-store-candidate.rb --platform IOS|MAC_OS --output PATH [--github-output PATH]
#
# Run it in a whole clone after `ruby scripts/testflight-builds.rb tags`. ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_BASE64
# must be set. SPOONJOY_REVIEW_DEMO_USERNAME, SPOONJOY_REVIEW_DEMO_PASSWORD and APP_REVIEW_CONTACT_PHONE join the App
# Review details when they are set, so the file at --output is as secret as they are. With --github-output it writes send=true when a build of this platform is tagged, so the workflow can
# skip a platform that has none yet, sha: the commit the listing and its screenshots come from, and live_sha and live_version: the commit and version number of the build that
# is live now (empty when unknown), which `changelog.rb retire` takes. It also writes live_crashed: the live version and
# build, such as "1.3.4 (188)", when TestFlight has a crash for it, and nothing when it has none. A build with a crash is
# never sent, so one on the live build came after it was chosen (#678).

require "base64"
require "json"
require "optparse"
require_relative "lib/app_store_candidate"
require_relative "lib/testflight_crash_gate"

# Reads the live build and each build's crash facts from App Store Connect.
class Store
  def initialize(client, bundle_id)
    @client = client
    @bundle_id = bundle_id
  end

  def app_id
    @app_id ||= @client.get("/v1/apps", "filter[bundleId]" => @bundle_id)["data"].first&.fetch("id") ||
                raise(AppStoreCandidate::Error, "No app with bundle id #{@bundle_id} in App Store Connect")
  end

  def live(platform)
    (@live ||= {})[platform] ||= @client.get("/v1/apps/#{app_id}/appStoreVersions", "filter[platform]" => platform,
                                             "filter[appStoreState]" => "READY_FOR_SALE", "include" => "build", "limit" => 1)
  end

  def live_build(platform)
    Array(live(platform)["included"]).find { |item| item["type"] == "builds" }&.dig("attributes", "version")
  end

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

    crash_reasons(platform, build)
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
%w[ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_BASE64].each { |name| abort "Missing #{name}" if ENV[name].to_s.empty? }

root = File.expand_path("..", __dir__)
client = AppStoreListing::Client.new(key_id: ENV.fetch("ASC_KEY_ID"), issuer_id: ENV.fetch("ASC_ISSUER_ID"),
                                     private_key_pem: Base64.strict_decode64(ENV.fetch("ASC_KEY_BASE64").strip))
begin
  store = Store.new(client, JSON.parse(File.read(File.join(root, AppStoreCandidate::LISTING))).fetch("bundleId"))
  plan = AppStoreCandidate.plan(platform: options[:platform], store: store, root: root)
rescue AppStoreCandidate::Error, AppStoreListing::Error => e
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
