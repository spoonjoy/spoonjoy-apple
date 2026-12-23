# frozen_string_literal: true

# Run: ruby scripts/test/app_store_candidate_test.rb
#
# Before the App Store workflow sends a build, it leaves out a build TestFlight counted a crash on, and writes the
# What's New for the build it will send: the tales added or changed since the build that is live now.
require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "tmpdir"
require_relative "../lib/app_store_candidate"

class AppStoreCandidateTest < Minitest::Test
  # A made-up App Store Connect: the live build's number, and the crash facts of each build.
  class Store
    attr_reader :asked

    def initialize(live:, crashes: {})
      @live = live
      @crashes = crashes
      @asked = []
    end

    def live_build(_platform) = @live

    def crash_reasons(_platform, build)
      @asked << build
      @crashes.fetch(build, [])
    end
  end

  def setup
    @dir = Dir.mktmpdir("app-store-candidate-")
    git("init", "-q", "-b", "main")
    git("config", "user.email", "test@example.com")
    git("config", "user.name", "Test")
    write("distribution/app-store/listing.json", JSON.generate("version" => { "phasedRelease" => true }, "localizations" => { "en-US" => {} },
                                                               "mac" => { "localizations" => { "en-US" => {} } }))
    write("changes/README.md", "How to write a tale.\n")
    write("changes/released/1.0/old.md", tale("An old tale.", order: 1))
    write("changes/shipped.md", tale("A tale that is already live.", order: 10))
    @live = commit("live", ios: 10, mac: 5)
    write("changes/first.md", tale("The first new tale.", order: 20))
    write("changes/mac-only.md", tale("A tale for the Mac.", order: 30, platforms: "[mac]"))
    @middle = commit("middle", ios: 11)
    write("changes/shipped.md", tale("A tale that is already live, told better.", order: 10))
    write("changes/second.md", tale("The second new tale.", order: 5))
    @newest = commit("newest", ios: 12, mac: 6)
    git("update-ref", "refs/remotes/origin/main", "HEAD")
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def git(*args)
    out, err, status = Open3.capture3("git", "-C", @dir, *args)
    raise "git #{args.join(' ')}: #{err}" unless status.success?

    out.strip
  end

  def write(path, text)
    FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
    File.write(File.join(@dir, path), text)
  end

  def tale(body, order:, platforms: "[ios, mac]")
    "---\ntestflight: #{body}\nplatforms: #{platforms}\norder: #{order}\n---\n#{body}\n"
  end

  def commit(message, ios: nil, mac: nil)
    git("add", "-A")
    git("commit", "-q", "-m", message)
    git("tag", "testflight/ios/#{ios}") if ios
    git("tag", "testflight/mac/#{mac}") if mac
    git("rev-parse", "HEAD")
  end

  def plan(platform, store)
    AppStoreCandidate.plan(platform: platform, store: store, root: @dir)
  end

  def tags
    git("tag", "--list", "testflight/*").split("\n")
  end

  def test_whats_new_tells_the_tales_added_or_changed_since_the_live_build_in_order
    result = plan("IOS", Store.new(live: "10"))

    assert_equal "12", result.build
    assert_equal "The second new tale.\n\nA tale that is already live, told better.\n\nThe first new tale.", result.whats_new
    assert_equal({ "version" => { "phasedRelease" => true }, "localizations" => { "en-US" => { "whatsNew" => result.whats_new } } }, result.listing)
  end

  def test_each_platform_gets_its_own_tales
    assert_equal "The second new tale.\n\nA tale that is already live, told better.\n\nThe first new tale.\n\nA tale for the Mac.",
                 plan("MAC_OS", Store.new(live: "5")).whats_new
  end

  def test_a_build_testflight_counted_a_crash_on_is_left_out_and_the_one_before_it_is_sent_with_its_own_tales
    store = Store.new(live: "10", crashes: { "12" => ["TestFlight counted 2 crash(es) on build 12"] })
    result = plan("IOS", store)

    assert_equal "11", result.build
    assert_equal "The first new tale.", result.whats_new, "the tales of the build left out are not told"
    assert_equal ["Build 12 is not sent: TestFlight counted 2 crash(es) on build 12"], result.warnings
    refute_includes tags, "testflight/ios/12"
    assert_includes tags, "testflight/mac/6", "the Mac's builds are untouched"
    assert_equal %w[12 11], store.asked, "builds at or before the live one are not asked about"
  end

  def test_nothing_newer_than_the_live_build_means_nothing_to_send
    result = plan("IOS", Store.new(live: "12"))

    assert_nil result.build
    assert_nil result.whats_new
    assert_equal({ "version" => { "phasedRelease" => true } }, result.listing)
  end

  def test_when_every_new_build_crashed_none_is_sent
    result = plan("IOS", Store.new(live: "10", crashes: { "12" => ["crash"], "11" => ["crash"] }))

    assert_nil result.build
    assert_equal ["testflight/ios/10"], tags.grep(/ios/)
  end

  def test_a_live_build_with_no_record_tells_every_waiting_tale
    result = plan("IOS", Store.new(live: "3"))

    assert_equal "The second new tale.\n\nA tale that is already live, told better.\n\nThe first new tale.", result.whats_new
    assert_includes result.warnings.join, "build 3, which is live, has no record"
  end

  def test_whats_new_written_in_the_listing_since_the_live_build_wins_over_the_tales
    write("distribution/app-store/listing.json", JSON.generate("version" => { "phasedRelease" => false }, "localizations" => { "en-US" => { "whatsNew" => "Written by hand." } },
                                                               "mac" => { "localizations" => { "en-US" => {} } }))
    commit("written", ios: 13, mac: 7)
    git("update-ref", "refs/remotes/origin/main", "HEAD")

    assert_equal "Written by hand.", plan("IOS", Store.new(live: "10")).whats_new
    assert_equal false, plan("IOS", Store.new(live: "10")).listing.dig("version", "phasedRelease")
    assert_match(/The first new tale/, plan("MAC_OS", Store.new(live: "5")).whats_new)

    write("Sources/fix.swift", "// a fix nobody could notice\n")
    commit("quiet", ios: 14)
    git("update-ref", "refs/remotes/origin/main", "HEAD")
    assert_equal AppStoreCandidate::PLAIN, plan("IOS", Store.new(live: "13")).whats_new,
                 "words already live with build 13 are not repeated, and a build with no tale says so plainly"
  end

  def test_only_builds_on_main_count
    git("checkout", "-q", "-b", "side")
    write("changes/side.md", tale("A tale from a branch.", order: 1))
    commit("side", ios: 99)

    assert_equal "12", plan("IOS", Store.new(live: "10")).build
  end

  def test_crash_reasons_come_from_testflights_count_and_from_testers_reports
    assert_empty AppStoreCandidate.crash_reasons("buildNumber" => "12", "usage" => nil, "crashFeedback" => 0)
    assert_empty AppStoreCandidate.crash_reasons("buildNumber" => "12", "usage" => { "crashCount" => 0 }, "crashFeedback" => 0)
    assert_equal ["TestFlight counted 2 crash(es) on build 12", "testers sent 1 crash report(s) for build 12"],
                 AppStoreCandidate.crash_reasons("buildNumber" => "12", "usage" => { "crashCount" => 2 }, "crashFeedback" => 1)
    assert_raises(AppStoreCandidate::Error) { AppStoreCandidate.crash_reasons("buildNumber" => "12", "readError" => "HTTP 500") }
  end
end
