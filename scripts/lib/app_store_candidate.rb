# frozen_string_literal: true

require "json"
require "open3"
require_relative "app_store_listing"
require_relative "changelog"

# What the App Store workflow works out before it hands a platform to apple-distribution-kit's app-store action,
# which then sends the newest build tagged on main (testflight/ios/<build>, testflight/mac/<build>).
#
# 1. Which build. A build that is expired, that TestFlight counted a crash on, or that a tester sent a crash report
#    for, loses its tag in this clone, so the action sends the one before it. The crash part is what is left of the
#    TestFlight crash gate: iOS 1.2 crashed on launch in App Review and on real phones while every simulator check was
#    green (#355), and TestFlight had counted those crashes. The gate's 12-hour wait is gone, because it held every fix
#    back half a day to cover a crash that Launch smoke now catches before the build is recorded. A build nobody has
#    opened yet passes, as it did before. An iPhone build that failed "Feel of each build" on a phone is left out too
#    (feel_each_build.rb).
# 2. What's New for that build: the tales in changes/ that were added or changed between the commit of the build
#    live now and the commit of the build being sent, so an old tale never repeats, even before the workflow has
#    retired it (changelog.rb retire). A whatsNew written in the listing since the live build wins, as it always has.
#    A build with no tale (nothing in it that someone could notice) says so in one plain line.
# 3. The rest of the listing, from the same commit, so a change to a word or a picture reaches the App Store with the
#    build made from it (#576).
# 4. A build that differs from the live one only in changes/ is not sent, because retiring a tale must not cause a
#    release. Nor is any build before it: main has since taken back whatever that one changed.
module AppStoreCandidate
  PLAIN = "Small fixes and polish."
  # How many of the newest builds are looked at. Each costs three App Store Connect reads, and a few of GitHub's.
  CHECKED = 5
  LISTING = "distribution/app-store/listing.json"

  # What the iPhone and the Mac share on the App Store. Only the iPhone's listing sends it: an older Mac build would
  # otherwise put back what a newer iPhone build changed. While a Mac version is with App Review Apple can't take it, and
  # the action would hold the iPhone's version, so it is left to a later one.
  SHARED = %w[categories contentRightsDeclaration ageRating].freeze
  SHARED_WORDS = %w[name subtitle privacyPolicyUrl].freeze
  # App Review details that are secrets, so they are not in the listing file.
  SECRETS = { "demoAccountName" => "SPOONJOY_REVIEW_DEMO_USERNAME", "demoAccountPassword" => "SPOONJOY_REVIEW_DEMO_PASSWORD",
              "contactPhone" => "APP_REVIEW_CONTACT_PHONE" }.freeze

  class Error < StandardError; end

  # sha is the commit the listing and its pictures come from: the build's, or main's when there is no build to send.
  # live_sha is the commit of the build that is live now, or nil when nothing is live or the live build has no record.
  Plan = Struct.new(:build, :sha, :whats_new, :listing, :warnings, :live_sha, keyword_init: true)

  # Why a build must not go to the App Store, from TestflightCrashGate::Reader's facts; empty when nothing says so.
  def self.crash_reasons(facts)
    build = "build #{facts['buildNumber']}"
    raise Error, "App Store Connect could not be read for #{build}: #{facts['readError']}" if facts["readError"]

    reasons = []
    crashes = facts.dig("usage", "crashCount").to_i
    reasons << "TestFlight counted #{crashes} crash(es) on #{build}" if crashes.positive?
    feedback = facts["crashFeedback"].to_i
    reasons << "testers sent #{feedback} crash report(s) for #{build}" if feedback.positive?
    reasons
  end

  # store answers live_build(platform) with the live build's number or nil, reasons_against(platform, build),
  # with_app_review?(platform) and rejected?(platform).
  # root is a whole clone that holds the testflight/ tags.
  # env holds the App Review secrets of SECRETS.
  def self.plan(platform:, store:, root:, env: ENV)
    short = Changelog::STORE_PLATFORMS.fetch(platform)
    git = ->(*args) { run_git(root, *args) }
    warnings = []
    live = store.live_build(platform)
    builds = git.call("tag", "--merged", "origin/main", "--list", "testflight/#{short}/*").split("\n")
                .map { |tag| tag.split("/").last }.grep(/\A[0-9]+\z/).sort_by(&:to_i).reverse
    base = live && builds.include?(live) ? git.call("rev-parse", "testflight/#{short}/#{live}^{commit}") : nil
    newer = builds.select { |build| live.nil? || build.to_i > live.to_i }
    # The newest build that is the live app again, and every build before it, which main has taken back since.
    same = base && newer.index { |build| git.call("diff", "--name-only", base, "testflight/#{short}/#{build}", "--", ".", ":(exclude)changes").empty? }
    newer.slice!(same..).each { |build| git.call("tag", "--delete", "testflight/#{short}/#{build}") } if same
    chosen = nil
    newer.each_with_index do |build, index|
      reasons = index < CHECKED ? store.reasons_against(platform, build) : ["it is older than the #{CHECKED} newest builds, none of which can be sent"]
      if reasons.empty?
        chosen = build
        break
      end
      warnings << "Build #{build} is not sent: #{reasons.join('; ')}"
      git.call("tag", "--delete", "testflight/#{short}/#{build}")
    end
    head = git.call("rev-parse", chosen ? "testflight/#{short}/#{chosen}^{commit}" : "origin/main")
    # A rejected iPhone version still names them all, because they may be its fix. If Apple won't take one yet, the action
    # holds the version until the Mac review ends; leaving it out would send the version back unfixed.
    shared = platform == "IOS" && (!store.with_app_review?("MAC_OS") || store.rejected?("IOS"))
    listing = listing_at(git, head, platform, env, shared: shared)
    return Plan.new(build: nil, sha: head, whats_new: nil, listing: listing, warnings: warnings, live_sha: base) unless chosen

    if platform == "IOS" && !shared
      warnings << "A Mac version is with App Review, so the name, subtitle, privacy link, categories, age rating and content rights stay as Apple has them. A later iPhone version sends any change."
    end
    warnings << "#{platform} build #{live}, which is live, has no record, so What's New tells every waiting tale." if live && base.nil?
    text = whats_new(git, short, base, head)
    listing["localizations"]["en-US"]["whatsNew"] = text
    Plan.new(build: chosen, sha: head, whats_new: text, warnings: warnings, live_sha: base, listing: listing)
  end

  # One platform's listing at a commit, without What's New, and with what both platforms share only if asked.
  def self.listing_at(git, sha, platform, env, shared:)
    listing = AppStoreListing.for_platform(JSON.parse(git.call("show", "#{sha}:#{LISTING}")), platform)
    listing = listing.except("mac", *(shared ? [] : SHARED))
    # The build says its own version. The action would drop What's New for a listing that names another one.
    listing["version"]&.delete("versionString")
    listing["localizations"].each_value { |words| ["whatsNew", *(shared ? [] : SHARED_WORDS)].each { |name| words.delete(name) } }
    SECRETS.each { |name, key| listing["review"][name] = env[key].strip unless env[key].to_s.strip.empty? }
    listing
  end

  def self.whats_new(git, short, base, head)
    written = ->(rev) { Changelog.written_whats_new(JSON.parse(git.call("show", "#{rev}:#{LISTING}")))[short] }
    now = written.call(head)
    return now if now.is_a?(String) && !now.strip.empty? && (base.nil? || written.call(base) != now)

    paths = if base
              git.call("diff", "--name-only", "--diff-filter=AMR", base, head, "--", "changes")
            else
              git.call("ls-tree", "--name-only", "#{head}:changes").split("\n").map { |name| "changes/#{name}" }.join("\n")
            end
    fragments = paths.split("\n").select { |path| path.match?(%r{\Achanges/[^/]+\.md\z}) && path != "changes/README.md" }
                     .map { |path| Changelog.parse(path, git.call("show", "#{head}:#{path}")) }
    text = Changelog.whats_new(fragments, short)
    text.empty? ? PLAIN : text
  rescue Changelog::Error => e
    raise Error, "A tale in changes/ at #{head[0, 7]} cannot be read: #{e.message}"
  end

  def self.run_git(root, *args)
    out, err, status = Open3.capture3("git", "-C", root, *args)
    raise Error, "git #{args.join(' ')} failed: #{err.strip}" unless status.success?

    out.strip
  end
end
