# frozen_string_literal: true

# Run: ruby scripts/test/app_store_candidate_test.rb
#
# Before the App Store workflow sends a build, it leaves out a build TestFlight counted a crash on, or that failed
# "Feel of each build" on a phone, and writes the What's New for the build it will send: the tales added or changed since
# the build that is live now.
require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../lib/app_store_candidate"

class AppStoreCandidateTest < Minitest::Test
  # A made-up App Store Connect: the live build's number, and the crash facts of each build.
  class Store
    attr_reader :asked

    def initialize(live:, crashes: {}, with_app_review: [], rejected: [])
      @live = live
      @with_app_review = with_app_review
      @rejected = rejected
      @crashes = crashes
      @asked = []
    end

    def live_build(_platform) = @live
    def with_app_review?(platform) = @with_app_review.include?(platform)
    def rejected?(platform) = @rejected.include?(platform)

    def reasons_against(_platform, build)
      @asked << build
      @crashes.fetch(build, [])
    end
  end

  def setup
    @dir = Dir.mktmpdir("app-store-candidate-")
    git("init", "-q", "-b", "main")
    git("config", "user.email", "test@example.com")
    git("config", "user.name", "Test")
    write("distribution/app-store/listing.json", listing_file)
    write("changes/README.md", "How to write a tale.\n")
    write("changes/released/1.0/old.md", tale("An old tale.", order: 1))
    write("changes/shipped.md", tale("A tale that is already live.", order: 10))
    @live = commit("live", ios: 10, mac: 5)
    write("changes/first.md", tale("The first new tale.", order: 20))
    write("changes/mac-only.md", tale("A tale for the Mac.", order: 30, platforms: "[mac]"))
    write("Sources/app.swift", "// middle\n")
    @middle = commit("middle", ios: 11)
    write("changes/shipped.md", tale("A tale that is already live, told better.", order: 10))
    write("changes/second.md", tale("The second new tale.", order: 5))
    write("Sources/app.swift", "// newest\n")
    @newest = commit("newest", ios: 12, mac: 6)
    git("update-ref", "refs/remotes/origin/main", "HEAD")
  end

  # A listing.json shaped like the real one, with words for each platform.
  def listing_file(description: "Cook from it.", phased: true, whats_new: nil)
    JSON.generate(
      "platform" => "IOS", "version" => { "versionString" => "1.3.2", "phasedRelease" => phased, "copyright" => "2026 A" },
      "categories" => { "primary" => "FOOD_AND_DRINK" }, "contentRightsDeclaration" => "SOME", "ageRating" => { "gambling" => false },
      "review" => { "notes" => "For the phone.", "contactEmail" => "a@app.example" },
      "localizations" => { "en-US" => { "name" => "App", "subtitle" => "Sub", "privacyPolicyUrl" => "https://app.example/privacy",
                                        "description" => description, "whatsNew" => whats_new }.compact },
      "screenshots" => { "phone" => { "displayType" => "PHONE" } },
      "mac" => { "localizations" => { "en-US" => { "keywords" => "desk" } }, "review" => { "notes" => "For the Mac." },
                 "screenshots" => { "mac" => { "displayType" => "DESKTOP" } } }
    )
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
    assert_equal result.whats_new, result.listing.dig("localizations", "en-US", "whatsNew")
  end

  # A caption or a keyword merged to main reaches the App Store with the build made from it (#576).
  def test_the_listing_goes_with_the_build_and_comes_from_its_commit
    write("distribution/app-store/listing.json", listing_file(description: "Cook from it, hands free."))
    listed = commit("new words", ios: 13)
    write("distribution/app-store/listing.json", listing_file(description: "Words no build has yet."))
    commit("newer words")
    git("update-ref", "refs/remotes/origin/main", "HEAD")

    result = plan("IOS", Store.new(live: "12"))
    assert_equal "13", result.build
    assert_equal listed, result.sha, "the pictures are made from the same commit"
    words = result.listing.dig("localizations", "en-US")
    assert_equal ["Cook from it, hands free.", "App"], words.values_at("description", "name")
    assert_equal ["For the phone.", ["phone"]], [result.listing.dig("review", "notes"), result.listing["screenshots"].keys]

    crashed = plan("IOS", Store.new(live: "10", crashes: { "13" => ["crash"] }))
    assert_equal "Cook from it.", crashed.listing.dig("localizations", "en-US", "description"), "the build before it keeps its own words"
  end

  # The action drops What's New when the listing names another version, and the build's version is counted up past the file's.
  def test_the_listing_names_no_version_so_its_whats_new_is_told_with_any
    %w[IOS MAC_OS].each { |platform| refute plan(platform, Store.new(live: "5")).listing["version"].key?("versionString"), platform }
  end

  def test_with_nothing_to_send_the_listing_is_mains
    write("distribution/app-store/listing.json", listing_file(description: "Words no build has yet."))
    head = commit("newer words")
    git("update-ref", "refs/remotes/origin/main", "HEAD")

    result = plan("IOS", Store.new(live: "12"))
    assert_equal [nil, head, "Words no build has yet."], [result.build, result.sha, result.listing.dig("localizations", "en-US", "description")]
  end

  # An older Mac build would otherwise put back what a newer iPhone build changed, or wait for it.
  def test_the_mac_sends_its_own_words_and_leaves_what_both_platforms_share_to_the_iphone
    listing = plan("MAC_OS", Store.new(live: "5")).listing
    assert_equal %w[description keywords whatsNew], listing.dig("localizations", "en-US").keys.sort
    assert_equal ["For the Mac.", "a@app.example"], listing["review"].values_at("notes", "contactEmail")
    assert_equal ["mac"], listing["screenshots"].keys
    assert_empty listing.keys & %w[categories ageRating contentRightsDeclaration mac]
    assert_empty %w[categories ageRating contentRightsDeclaration] - plan("IOS", Store.new(live: "10")).listing.keys
  end

  # Apple keeps the shared fields closed during a Mac review, and the action holds a version whose listing it can't send.
  def test_a_mac_version_with_app_review_does_not_hold_the_iphones_back
    result = plan("IOS", Store.new(live: "10", with_app_review: ["MAC_OS"]))
    listing = result.listing
    assert_match(/A Mac version is with App Review/, result.warnings.join)
    assert_equal %w[description whatsNew], listing.dig("localizations", "en-US").keys.sort
    assert_empty listing.keys & %w[categories ageRating contentRightsDeclaration]
    assert_equal "For the phone.", listing.dig("review", "notes"), "the iPhone's own words still go"
  end

  # Its fix may be one of the shared fields, so it waits for the Mac review rather than go back to Apple without it.
  def test_a_rejected_iphone_version_keeps_what_both_share_during_a_mac_review
    result = plan("IOS", Store.new(live: "10", with_app_review: ["MAC_OS"], rejected: ["IOS"]))
    assert_empty %w[categories ageRating contentRightsDeclaration] - result.listing.keys
    assert_equal "App", result.listing.dig("localizations", "en-US", "name")
    refute_match(/A Mac version is with App Review/, result.warnings.join)
  end

  def test_the_script_asks_apple_whether_a_mac_version_is_with_app_review_and_the_iphones_was_rejected
    { [false, false] => "App", [true, false] => nil, [true, true] => "App" }.each do |(reviewing, rejected), name|
      run_script(crashes: 0, mac_review: reviewing, ios_rejected: rejected)
      words = JSON.parse(File.read(File.join(@dir, "listing.out"))).dig("localizations", "en-US")
      name ? assert_equal(name, words["name"]) : assert_nil(words["name"])
    end
  end

  def test_an_expired_build_is_left_out_because_the_action_would_send_an_older_one_with_its_listing
    text, = run_script(crashes: 0, expired: "12")
    assert_match(/Build 12 is not sent: build 12 is expired in TestFlight/, text)
    assert_match(/build 11 is the newest fit/, text)
  end

  def test_a_live_build_that_expired_in_testflight_is_not_reported_as_crashing
    assert_match(/^live_crashed=$/, run_script(crashes: 0, expired: "10").last)
  end

  def test_the_demo_account_is_added_to_the_review_details_only_when_it_is_known
    secret = { "SPOONJOY_REVIEW_DEMO_USERNAME" => "cook", "SPOONJOY_REVIEW_DEMO_PASSWORD" => "apples", "APP_REVIEW_CONTACT_PHONE" => "" }
    review = AppStoreCandidate.plan(platform: "IOS", store: Store.new(live: "10"), root: @dir, env: secret).listing["review"]
    assert_equal %w[cook apples], review.values_at("demoAccountName", "demoAccountPassword")
    refute review.key?("contactPhone"), "an empty secret must not blank the phone number Apple has"
    refute AppStoreCandidate.plan(platform: "IOS", store: Store.new(live: "10"), root: @dir, env: {}).listing["review"].key?("demoAccountName")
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
    assert_equal true, result.listing.dig("version", "phasedRelease")
    assert_nil result.listing.dig("localizations", "en-US", "whatsNew")
  end

  def test_a_build_that_differs_from_the_live_one_only_in_changes_is_not_sent
    FileUtils.rm(File.join(@dir, "changes/first.md"))
    write("changes/shipped.md", tale("Told better still.", order: 10))
    commit("retire a tale", ios: 13)
    git("update-ref", "refs/remotes/origin/main", "HEAD")

    result = plan("IOS", Store.new(live: "12"))
    assert_nil result.build
    refute_includes tags, "testflight/ios/13", "the action sends the newest tag, so this one must go"
    assert_equal @newest, result.live_sha

    write("Sources/fix.swift", "// a fix\n")
    commit("a fix", ios: 14)
    git("update-ref", "refs/remotes/origin/main", "HEAD")
    assert_equal "14", plan("IOS", Store.new(live: "12")).build
  end

  # Build 13 is the live app again: main took back what 11 and 12 changed, so neither may go out in its place.
  def test_a_change_main_has_reverted_is_never_sent
    FileUtils.rm(File.join(@dir, "Sources/app.swift"))
    commit("revert", ios: 13)
    git("update-ref", "refs/remotes/origin/main", "HEAD")

    assert_nil plan("IOS", Store.new(live: "10")).build
    assert_equal ["testflight/ios/10"], tags.grep(/ios/)
  end

  # The real script, with only App Store Connect made up: the workflow reads these four lines.
  def test_the_script_writes_what_the_workflow_reads
    assert_equal "send=true\nsha=#{@newest}\nlive_sha=#{@live}\nlive_crashed=\n", run_script(crashes: 0).last
  end

  # Build 174's answers, recorded in November: it crashed at launch like 1.2, and TestFlight counted it.
  def test_the_script_names_a_live_build_that_testflight_saw_crash
    assert_equal "send=true\nsha=#{@newest}\nlive_sha=#{@live}\nlive_crashed=1.0 (10)\n", run_script(crashes: 3).last
  end

  def test_a_failed_crash_read_of_the_live_build_holds_nothing_back
    text, out = run_script(crashes: nil)
    assert_match(/^::warning::IOS: could not read the live build's crashes: .*HTTP 500/, text)
    assert_equal "send=true\nsha=#{@newest}\nlive_sha=#{@live}\nlive_crashed=\n", out
  end

  SE = "iPhone SE (3rd generation)"

  # Run 52377847876: the iPhone SE failed its test, and three phones that got no Mac passed on a fresh runner (#758).
  def test_a_build_that_failed_feel_on_a_phone_is_left_out_and_the_one_before_it_is_sent
    text, = run_feel(attempt("failure", phone(SE, "failure"), phone("iPhone 17", "success"), phone("iPhone Air", nil),
                             phone("iPhone Air", "success", again: true)))
    assert_match(/Build 12 is not sent: build 12 failed "Feel of each build" on iPhone SE \(3rd generation\)$/, text)
    assert_match(/build 11 is the newest fit/, text)
  end

  # Run 52524470479: every phone passed, and only the job that saves the pages had no Mac.
  def test_a_failed_job_that_tested_no_phone_does_not_count
    pages = phone("iPhone 17", "failure").merge("name" => "Pages / Spoonjoy pages from iPhone 17 at #{@newest}")
    assert_sent run_feel(attempt("failure", phone(SE, "success"), pages))
    assert_sent run_feel(attempt("failure", phone(SE, "success"), phone("iPhone 17", nil).merge("conclusion" => "failure")))
  end

  def test_a_cancelled_or_unfinished_feel_run_holds_nothing_back
    assert_sent run_feel(attempt("cancelled", phone(SE, "failure")))
    assert_sent run_feel(attempt(nil, phone(SE, "failure")))
    assert_sent run_feel
  end

  # A rerun takes hours to get a Mac, and it must not hide the failure that it is there to check.
  def test_a_failure_stands_until_the_phone_passes
    failed = attempt("failure", phone(SE, "failure", at: 1))
    refute_sent run_feel(failed, attempt(nil, phone(SE, nil)))
    refute_sent run_feel(failed, attempt("cancelled", phone(SE, nil)))
    assert_sent run_feel(failed, attempt("success", phone(SE, "success", at: 2)))
    assert_sent run_feel(failed, attempt("cancelled", phone(SE, "success", at: 2)))
    assert_sent run_feel(failed, attempt(nil, phone(SE, "success", at: 2)))
    # The cancelled run's own failure doesn't count.
    assert_sent run_feel(attempt("failure", phone(SE, "success", at: 1), phone("iPhone 17", "failure", at: 1, id: 3)),
                         attempt("cancelled", phone("iPhone 17", "success", at: 2, id: 4), phone(SE, "failure", at: 2)))
  end

  # The step fails when the fresh runner breaks too, and passes when the first one does, though the app did neither.
  def test_a_result_from_a_broken_runner_is_no_result
    assert_sent run_feel(attempt("failure", phone(SE, "failure", again: true, note: "Runner failed again")))
    refute_sent run_feel(attempt("failure", phone(SE, "failure", again: true, note: "The same test stopped on two fresh Macs")))
    refute_sent run_feel(attempt("failure", phone(SE, "failure", at: 1)),
                         attempt("failure", phone(SE, "success", at: 2, note: "Broken runner (requeued)"), phone(SE, nil, again: true)))
  end

  # GitHub lists a job that a rerun kept again, under a new id and without what the job said.
  def test_a_job_that_a_rerun_kept_is_still_from_a_broken_runner
    broken = { at: 2, note: "Broken runner (requeued)" }
    refute_sent run_feel(attempt("failure", phone(SE, "failure", at: 1)), attempt("cancelled", phone(SE, "success", **broken)),
                         attempt("failure", phone(SE, "success", at: 2, id: 9)))
    assert_sent run_feel(attempt("cancelled", phone(SE, "failure", again: true, note: "Runner failed again")),
                         attempt("failure", phone(SE, "failure", again: true, id: 9)))
  end

  def test_another_builds_failure_does_not_count
    assert_sent run_feel(attempt("failure", phone(SE, "failure")), sha: @live)
  end

  # Ouro names the jobs and the step, so a new name there must not switch this off unseen.
  def test_a_failed_run_with_no_phones_result_is_said
    text, = assert_sent(run_feel(attempt("failure", phone(SE, "failure").merge("name" => "Feel / A new name"))))
    assert_match(/^::warning::IOS: build 12: no phone's result was found in .*runs\/7/, text)
  end

  def test_when_github_cannot_say_nothing_is_sent_until_the_next_hour
    text, status = run_script(crashes: 0, github: nil, expect: false)
    refute status.success?
    assert_match(/::error::IOS: GitHub could not be read: .*HTTP 403/, text)
  end

  def assert_sent(result)
    assert_match(/build 12 is the newest fit/, result.first)
    result
  end

  def refute_sent(result) = assert_match(/build 11 is the newest fit/, result.first)

  # A phone's job as GitHub lists it. result is how its test step ended; nil when it never got a Mac.
  # note is the title of what the job says about it.
  def phone(name, result, again: false, at: 1, id: at, note: "Process completed")
    { "id" => id, "note" => note, "name" => "Feel / Spoonjoy on #{name}#{', on a fresh runner' if again} at #{@newest}", "conclusion" => result || "cancelled",
      "steps" => result ? [{ "name" => "The app's Ouro Feel tests", "conclusion" => result, "completed_at" => "2026-12-29T0#{at}:00:00Z" }] : [] }
  end

  # conclusion is nil while the attempt runs.
  def attempt(conclusion, *jobs) = { "conclusion" => conclusion, "jobs" => jobs }

  # Runs the script when build 12 has one Feel run with these attempts.
  def run_feel(*attempts, sha: @newest)
    run = { "id" => 7, "display_title" => "Feel of TestFlight #{sha}", "run_attempt" => attempts.size, "html_url" => "https://github.example/runs/7",
            "conclusion" => attempts.last&.fetch("conclusion") }
    github = { "runs" => { "workflow_runs" => attempts.empty? ? [] : [run] } }
    attempts.flat_map { |found| found["jobs"] }.each { |job| github["check-runs/#{job['id']}/annotations"] = [{ "title" => job["note"] }] if job["steps"].any? }
    attempts.each.with_index(1) do |found, number|
      github["runs/7/attempts/#{number}"] = found.slice("conclusion")
      github["runs/7/attempts/#{number}/jobs"] = found.slice("jobs")
    end
    run_script(crashes: 0, github: github)
  end

  # crashes: what TestFlight counts on the live build 10; nil when App Store Connect can't say. Other builds have none.
  # github: what GitHub answers about "Feel of each build", by the end of the path asked for; nil when it refuses.
  def run_script(crashes:, mac_review: false, ios_rejected: false, expired: nil, github: { "runs" => { "workflow_runs" => [] } }, expect: true)
    FileUtils.cp_r(File.expand_path("../../scripts", __dir__), @dir)
    listing = JSON.parse(File.read(File.join(@dir, AppStoreCandidate::LISTING))).merge("bundleId" => "app.example")
    File.write(File.join(@dir, AppStoreCandidate::LISTING), JSON.generate(listing))
    fake = File.join(@dir, "fake_store.rb")
    File.write(fake, <<~RUBY)
      require "#{@dir}/scripts/lib/app_store_listing"
      class AppStoreListing::Client
        def initialize(**) = nil
        def get(path, _query = {})
          return { "data" => [{ "id" => "1" }] } if path == "/v1/apps"
          if path == "/v1/builds"
            build = _query.fetch("filter[version]")
            return { "data" => [{ "id" => build, "attributes" => { "version" => build, "expired" => build == #{expired.inspect} } }] }
          end
          return { "data" => { "attributes" => { "version" => path.split("/").last } } } if path.match?(%r{\\A/v1/builds/\\d+\\z})
          if path == "/v1/builds/10/metrics/betaBuildUsages"
            raise AppStoreListing::Error, "GET \#{path} answered HTTP 500" if #{crashes.nil?}
            return { "data" => [{ "dataPoints" => [{ "values" => { "crashCount" => #{crashes.to_i} } }] }] }
          end
          # A version that was held after its new build was attached: only its submission still says it was rejected.
          if path == "/v1/reviewSubmissions"
            asked = _query.values_at("filter[platform]", "filter[state]")
            return { "data" => #{ios_rejected} && asked == %w[IOS UNRESOLVED_ISSUES] ? [{ "id" => "s" }] : [] }
          end
          return { "data" => [] } unless path.end_with?("/appStoreVersions")
          if _query["filter[platform]"] == "MAC_OS"
            asked = _query.fetch("filter[appStoreState]").split(",")
            return { "data" => #{mac_review} && asked.include?("IN_REVIEW") ? [{ "id" => "m" }] : [] }
          end
          { "data" => [{ "attributes" => { "versionString" => "1.0" } }],
            "included" => [{ "type" => "builds", "attributes" => { "version" => "10" } }] }
        end
        def get_all(*) = []
      end
    RUBY
    File.write(File.join(@dir, "github.json"), JSON.generate(github))
    FileUtils.mkdir_p(File.join(@dir, "bin"))
    File.write(File.join(@dir, "bin/gh"), <<~RUBY)
      #!#{RbConfig.ruby}
      require "json"
      github = JSON.parse(File.read("#{@dir}/github.json"))
      abort "gh: Forbidden (HTTP 403)" unless github
      path = ARGV.find { |word| word.start_with?("repos/owner/app/") }
      answer = github.fetch(path[%r{(check-)?runs[^?]*}])
      # The runs come on two pages, and what was asked for is on the second.
      puts JSON.generate(path.include?("/runs?") ? [{ "workflow_runs" => [] }, answer] : [answer])
    RUBY
    File.chmod(0o755, File.join(@dir, "bin/gh"))
    out = File.join(@dir, "out")
    FileUtils.rm_f(out)
    %w[11 12].zip([@middle, @newest]).each { |build, sha| git("tag", "-f", "testflight/ios/#{build}", sha) }
    text, status = Open3.capture2e({ "ASC_KEY_ID" => "x", "ASC_ISSUER_ID" => "x", "ASC_KEY_BASE64" => "eA==", "GITHUB_STEP_SUMMARY" => nil,
                                     "GITHUB_REPOSITORY" => "owner/app", "PATH" => "#{@dir}/bin:#{ENV.fetch('PATH')}" },
                                   RbConfig.ruby, "-r", fake, File.join(@dir, "scripts/app-store-candidate.rb"),
                                   "--platform", "IOS", "--output", File.join(@dir, "listing.out"), "--github-output", out)
    return [text, status] unless expect

    assert status.success?, text
    [text, File.read(out)]
  end

  # The workflow retires the tales that are live (changelog.rb retire), so the plan says which commit is live.
  def test_the_plan_names_the_commit_of_the_live_build
    assert_equal @live, plan("IOS", Store.new(live: "10")).live_sha
    assert_equal @newest, plan("IOS", Store.new(live: "12")).live_sha, "also when there is nothing to send"
    assert_nil plan("IOS", Store.new(live: "9")).live_sha, "a live build with no record has no known commit"
    assert_nil plan("IOS", Store.new(live: nil)).live_sha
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
    write("distribution/app-store/listing.json", listing_file(phased: false, whats_new: "Written by hand."))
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
