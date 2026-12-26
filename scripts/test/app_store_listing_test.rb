# frozen_string_literal: true

# Run: ruby scripts/test/app_store_listing_test.rb
require "minitest/autorun"
require "stringio"
require "tmpdir"
require "zlib"
require_relative "../lib/app_store_listing"

class AppStoreListingTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  LISTING_PATH = File.join(ROOT, "distribution/app-store/listing.json")

  CHANGES_DIR = File.join(ROOT, "changes")
  # The version main builds; a version bump changes listing.json, never these tests.
  VERSION = JSON.parse(File.read(LISTING_PATH)).dig("version", "versionString")

  # The iOS listing as staging sees it, with What's New assembled from changes/.
  def listing
    @listing ||= AppStoreListing.with_whats_new(raw_listing, CHANGES_DIR)
  end

  def raw_listing
    @raw_listing ||= JSON.parse(File.read(LISTING_PATH))
  end

  def png(path, width, height, color_type: 2, trns: false)
    chunk = lambda do |type, data|
      [data.bytesize].pack("N") + type + data + [Zlib.crc32(type + data)].pack("N")
    end
    channels = { 2 => 3, 6 => 4 }.fetch(color_type)
    raw = ("\x00".b + ("\xFF".b * (width * channels))) * height
    bytes = "\x89PNG\r\n\x1A\n".b
    bytes += chunk.call("IHDR", [width, height, 8, color_type, 0, 0, 0].pack("NNCCCCC"))
    bytes += chunk.call("tRNS", "\x00\x00\x00\x00\x00\x00".b) if trns
    bytes += chunk.call("IDAT", Zlib::Deflate.deflate(raw))
    bytes += chunk.call("IEND", "".b)
    File.binwrite(path, bytes)
    path
  end

  def with_screenshots
    Dir.mktmpdir do |dir|
      listing["screenshots"].each_key { |folder| Dir.mkdir(File.join(dir, folder)) }
      yield dir
    end
  end

  def test_checked_in_listing_is_valid_without_screenshots
    with_screenshots { |dir| assert_equal [], AppStoreListing.validate(listing, dir) }
  end

  def test_rejects_overlong_fields_and_keywords
    bad = JSON.parse(JSON.generate(listing))
    bad["localizations"]["en-US"]["subtitle"] = "x" * 31
    bad["localizations"]["en-US"]["keywords"] = ("word," * 30).chomp(",")
    bad["localizations"]["en-US"]["supportUrl"] = "http://spoonjoy.app/support"
    bad["review"]["notes"] = "n" * 4001
    errors = with_screenshots { |dir| AppStoreListing.validate(bad, dir) }
    assert(errors.any? { |e| e.include?("subtitle is 31 characters") })
    assert(errors.any? { |e| e.include?("keywords are 149 bytes") })
    assert(errors.any? { |e| e.include?("supportUrl must be an https URL") })
    assert(errors.any? { |e| e.include?("review notes are 4001 characters") })
  end

  def test_rejects_wrong_sizes_alpha_and_bad_names
    with_screenshots do |dir|
      png(File.join(dir, "iphone-69", "01-kitchen.png"), 1320, 2868)
      png(File.join(dir, "iphone-69", "02-cook.png"), 1000, 2000)
      png(File.join(dir, "iphone-61", "01-kitchen.png"), 1206, 2622, color_type: 6)
      png(File.join(dir, "ipad-13", "01-spread.png"), 2752, 2064, trns: true)
      png(File.join(dir, "ipad-13", "Spread.png"), 2752, 2064)
      errors = AppStoreListing.validate(listing, dir)
      assert_equal 4, errors.length, errors.inspect
      assert(errors.any? { |e| e.include?("iphone-69/02-cook.png is 1000x2000") })
      assert(errors.any? { |e| e.include?("iphone-61/01-kitchen.png has transparency") })
      assert(errors.any? { |e| e.include?("ipad-13/01-spread.png has transparency") })
      assert(errors.any? { |e| e.include?("ipad-13/Spread.png must be named") })
    end
  end

  def test_png_info_reads_dimensions
    Dir.mktmpdir do |dir|
      info = AppStoreListing.png_info(png(File.join(dir, "a.png"), 12, 7))
      assert_equal [12, 7, false], [info.width, info.height, info.alpha]
    end
  end

  def empty_snapshot
    {
      "app" => { "id" => "app1", "contentRightsDeclaration" => nil },
      "appInfo" => { "id" => "info1", "primaryCategory" => nil, "secondaryCategory" => nil, "ageRatingId" => "age1",
                     "ageRating" => {}, "localization" => { "id" => "infoloc1", "attributes" => { "name" => "Spoonjoy" } } },
      "version" => nil,
      "build" => { "id" => "build88", "version" => "88" },
      "price" => { "scheduled" => false, "freePricePointId" => "pp-free" },
      "availability" => { "exists" => false, "territoryIds" => %w[USA GBR] }
    }
  end

  def shots
    { "iphone-69" => [{ "path" => "/x/01-kitchen.png", "checksum" => "c1", "size" => 1 }], "iphone-61" => [], "ipad-13" => [] }
  end

  def test_plan_for_a_fresh_app_covers_every_write_and_never_submits
    steps = AppStoreListing.plan(listing: listing, snapshot: empty_snapshot, screenshots: shots,
                                 secrets: { "demoAccountName" => "johnnyappleseed", "demoAccountPassword" => "s3cret" })
    actions = steps.map { |s| s["action"] }
    assert_equal %w[patch_app patch_categories patch_age_rating patch_app_info_localization create_version
                    attach_build create_version_localization create_review_detail set_free_price set_availability sync_screenshots], actions
    refute(actions.any? { |a| a.include?("submi") })
    create = steps.find { |s| s["action"] == "create_version" }
    refute create["attributes"].key?("phasedRelease"), "phasedRelease is its own App Store Connect object, not a version attribute"
    version_localization = steps.find { |s| s["action"] == "create_version_localization" }
    assert_equal listing["localizations"]["en-US"]["whatsNew"], version_localization["attributes"]["whatsNew"]
    review = steps.find { |s| s["action"] == "create_review_detail" }
    assert_equal "johnnyappleseed", review["attributes"]["demoAccountName"]
    assert_equal "$version", review["versionId"]
    assert_equal "$version_localization", steps.last["localizationId"]
  end

  def test_describe_redacts_the_demo_password
    steps = AppStoreListing.plan(listing: listing, snapshot: empty_snapshot, screenshots: shots,
                                 secrets: { "demoAccountPassword" => "s3cret" })
    text = AppStoreListing.describe(steps).join("\n")
    refute_includes text, "s3cret"
    assert_includes text, "demo password: redacted"
  end

  def test_plan_is_empty_when_everything_already_matches
    fields = listing["localizations"]["en-US"]
    snapshot = empty_snapshot.merge(
      "app" => { "id" => "app1", "contentRightsDeclaration" => listing["contentRightsDeclaration"] },
      "appInfo" => { "id" => "info1", "primaryCategory" => "FOOD_AND_DRINK", "secondaryCategory" => "LIFESTYLE",
                     "ageRatingId" => "age1", "ageRating" => listing["ageRating"],
                     "localization" => { "id" => "il", "attributes" => fields.slice(*AppStoreListing::APP_INFO_LOCALIZATION_FIELDS) } },
      "version" => {
        "id" => "v1", "attributes" => listing["version"], "buildId" => "build88", "phasedRelease" => { "id" => "pr1" },
        "localization" => { "id" => "vl", "attributes" => fields.slice(*AppStoreListing::VERSION_LOCALIZATION_FIELDS) },
        "reviewDetail" => { "id" => "rd", "attributes" => listing["review"].slice(*AppStoreListing::REVIEW_FIELDS) },
        "screenshotSets" => { "APP_IPHONE_67" => { "id" => "set1", "checksums" => ["c1"] } }
      },
      "price" => { "scheduled" => true },
      "availability" => { "exists" => true, "territoryIds" => [] }
    )
    assert_equal [], AppStoreListing.plan(listing: listing, snapshot: snapshot, screenshots: shots, secrets: {})
  end

  def test_changed_screenshots_replace_the_existing_set
    snapshot = empty_snapshot.merge("version" => {
      "id" => "v1", "attributes" => listing["version"], "buildId" => "build88", "localization" => { "id" => "vl", "attributes" => {} },
      "reviewDetail" => nil, "screenshotSets" => { "APP_IPHONE_67" => { "id" => "set1", "checksums" => ["old"] } }
    })
    step = AppStoreListing.plan(listing: listing, snapshot: snapshot, screenshots: shots, secrets: {}).last
    assert_equal ["sync_screenshots", "set1", "vl"], [step["action"], step["setId"], step["localizationId"]]
  end

  def mac_listing
    AppStoreListing.with_whats_new(AppStoreListing.for_platform(raw_listing, "MAC_OS"), CHANGES_DIR)
  end

  APP_LEVEL_ACTIONS = %w[patch_app patch_categories patch_age_rating create_app_info_localization patch_app_info_localization
                         set_free_price set_availability].freeze

  def test_ios_platform_returns_the_listing_unchanged
    assert_same listing, AppStoreListing.for_platform(listing, "IOS")
    assert_raises(AppStoreListing::Error) { AppStoreListing.for_platform(listing, "TV_OS") }
    assert_raises(AppStoreListing::Error) { AppStoreListing.for_platform(listing.reject { |k, _| k == "mac" }, "MAC_OS") }
  end

  def test_mac_listing_takes_its_section_over_the_ios_copy
    mac = mac_listing
    ios_fields = listing["localizations"]["en-US"]
    mac_fields = mac["localizations"]["en-US"]
    assert_equal "MAC_OS", mac["platform"]
    assert_equal listing["mac"]["localizations"]["en-US"]["description"], mac_fields["description"]
    assert_equal ios_fields.slice("name", "subtitle", "privacyPolicyUrl", "supportUrl", "marketingUrl"),
                 mac_fields.slice("name", "subtitle", "privacyPolicyUrl", "supportUrl", "marketingUrl")
    assert_equal listing["version"], mac["version"]
    assert_equal listing["mac"]["review"]["notes"], mac["review"]["notes"]
    assert_equal listing["review"].reject { |k, _| k == "notes" }, mac["review"].reject { |k, _| k == "notes" }
    assert_equal ["mac"], mac["screenshots"].keys
    assert_equal "APP_DESKTOP", mac["screenshots"]["mac"]["displayType"]
    refute mac.key?("mac")
    assert_equal "IOS", listing["platform"], "resolving the Mac listing must not change the iOS one"
  end

  def test_checked_in_mac_listing_is_valid_and_makes_no_ios_only_claims
    Dir.mktmpdir do |dir|
      Dir.mkdir(File.join(dir, "mac"))
      assert_equal [], AppStoreListing.validate(mac_listing, dir)
      png(File.join(dir, "mac", "01-kitchen.png"), 2880, 1800)
      png(File.join(dir, "mac", "02-spread.png"), 2752, 2064)
      errors = AppStoreListing.validate(mac_listing, dir)
      assert_equal ["mac/02-spread.png is 2752x2064; allowed: 2880x1800, 2560x1600, 1440x900, 1280x800"], errors
    end
    copy = mac_listing["localizations"]["en-US"].values_at("description", "promotionalText", "whatsNew").join("\n") + mac_listing["review"]["notes"]
    ["Lock Screen", "Dynamic Island", "Duo", "hinge", "stays awake", "system timer", "tap", "Command-N", "iPhone Duo"].each do |claim|
      refute_includes copy, claim
    end
  end

  def mac_snapshot(version: nil)
    { "version" => version, "build" => { "id" => "macbuild2", "version" => "2" } }
  end

  def test_a_listing_that_asks_for_phased_release_gets_one
    phased = JSON.parse(JSON.generate(listing))
    phased["version"]["phasedRelease"] = true
    steps = AppStoreListing.plan(listing: phased, snapshot: empty_snapshot, screenshots: shots, secrets: {})
    assert_equal ["$version"], steps.select { |s| s["action"] == "create_phased_release" }.map { |s| s["versionId"] }
  end

  def mac_shots
    { "mac" => [{ "path" => "/x/01-kitchen.png", "checksum" => "m1", "size" => 1 }] }
  end

  def test_mac_plan_stages_only_the_mac_version
    steps = AppStoreListing.plan(listing: mac_listing, snapshot: mac_snapshot, screenshots: mac_shots,
                                 secrets: { "demoAccountName" => "johnnyappleseed", "demoAccountPassword" => "s3cret" })
    actions = steps.map { |s| s["action"] }
    assert_equal %w[create_version attach_build create_version_localization create_review_detail sync_screenshots], actions
    assert_empty actions & APP_LEVEL_ACTIONS
    create = steps.first
    assert_equal ["Create macOS version #{VERSION}", "MAC_OS"], [create["summary"], create["platform"]]
    assert_equal "macbuild2", steps[1]["buildId"]
    localization = steps[2]["attributes"]
    assert_equal mac_listing["localizations"]["en-US"]["description"], localization["description"]
    assert_equal "https://spoonjoy.app/support", localization["supportUrl"]
    assembled = Changelog.whats_new(Changelog.load!(CHANGES_DIR), "mac")
    assembled.empty? ? refute(localization.key?("whatsNew")) : assert_equal(assembled, localization["whatsNew"])
    assert_equal listing["mac"]["review"]["notes"], steps[3]["attributes"]["notes"]
    assert_equal "APP_DESKTOP", steps.last["displayType"]
  end

  def test_mac_plan_for_an_existing_version_only_resends_the_password_once_staged
    mac = mac_listing
    fields = mac["localizations"]["en-US"]
    version = {
      "id" => "macv1", "attributes" => { "versionString" => "1.0", "copyright" => nil, "releaseType" => "MANUAL" },
      "buildId" => nil, "localization" => { "id" => "macvl", "attributes" => {} }, "reviewDetail" => nil, "screenshotSets" => {}
    }
    steps = AppStoreListing.plan(listing: mac, snapshot: mac_snapshot(version: version), screenshots: mac_shots,
                                 secrets: { "demoAccountPassword" => "s3cret" })
    assert_equal %w[patch_version attach_build patch_version_localization create_review_detail sync_screenshots],
                 steps.map { |s| s["action"] }
    assert_equal({ "versionString" => VERSION, "copyright" => "2026 Ari Mendelow", "releaseType" => "AFTER_APPROVAL" }, steps.first["attributes"])

    staged = version.merge(
      "attributes" => mac["version"], "buildId" => "macbuild2", "phasedRelease" => { "id" => "macpr" },
      "localization" => { "id" => "macvl", "attributes" => fields.slice(*AppStoreListing::VERSION_LOCALIZATION_FIELDS) },
      "reviewDetail" => { "id" => "macrd", "attributes" => mac["review"].slice(*AppStoreListing::REVIEW_FIELDS) },
      "screenshotSets" => { "APP_DESKTOP" => { "id" => "macset", "checksums" => ["m1"] } }
    )
    steps = AppStoreListing.plan(listing: mac, snapshot: mac_snapshot(version: staged), screenshots: mac_shots,
                                 secrets: { "demoAccountPassword" => "s3cret" })
    assert_equal ["- Update review details: demoAccountPassword (demo password: redacted)"], AppStoreListing.describe(steps)
  end

  # Records every GET so a test can prove which App Store Connect objects the Reader touched.
  class RecordingClient
    attr_reader :paths

    def initialize
      @paths = []
    end

    def get(path, query = {})
      @paths << path
      case path
      when "/v1/apps" then { "data" => [{ "id" => "app1" }] }
      when "/v1/builds"
        raise "wrong platform filter" unless query["filter[preReleaseVersion.platform]"] == "MAC_OS"

        { "data" => [{ "id" => "macbuild2" }] }
      else raise AppStoreListing::Error, "HTTP 404 #{path}"
      end
    end

    def get_all(path, query = {})
      @paths << path
      raise "wrong platform filter" if path.end_with?("/appStoreVersions") && query["filter[platform]"] != "MAC_OS"

      []
    end
  end

  def test_mac_reader_never_reads_app_level_data
    client = RecordingClient.new
    snapshot = AppStoreListing::Reader.new(client, mac_listing).snapshot(build_number: "2")
    assert_equal({ "version" => nil, "build" => { "id" => "macbuild2", "version" => "2" } }, snapshot)
    assert_equal ["/v1/apps", "/v1/apps/app1/appStoreVersions", "/v1/builds"], client.paths
  end

  def test_missing_mac_build_names_the_platform
    client = Class.new(RecordingClient) do
      def get(path, query = {})
        path == "/v1/builds" ? { "data" => [] } : super
      end
    end.new
    error = assert_raises(AppStoreListing::Error) { AppStoreListing::Reader.new(client, mac_listing).build("9") }
    assert_equal "No VALID macOS build 9 in App Store Connect", error.message
  end

  # Answers Reader GETs from a path => body table, so price checks run without the network.
  class FakePriceClient
    def initialize(responses)
      @responses = responses
    end

    def get(path, _query = {})
      @responses.fetch(path) { raise AppStoreListing::Error, "HTTP 404 #{path}" }
    end

    def get_all(path, query = {})
      get(path, query)["data"]
    end
  end

  def price_snapshot(customer_prices)
    responses = {
      "/v1/apps" => { "data" => [{ "id" => "app1" }] },
      "/v1/apps/app1/appPricePoints" => { "data" => [{ "id" => "pp-free", "attributes" => { "customerPrice" => "0.0" } }] }
    }
    unless customer_prices.nil?
      responses["/v1/apps/app1/appPriceSchedule"] = { "data" => { "id" => "sched1" } }
      responses["/v1/appPriceSchedules/sched1/manualPrices"] = {
        "data" => [],
        "included" => customer_prices.map { |price| { "type" => "appPricePoints", "attributes" => { "customerPrice" => price } } }
      }
    end
    AppStoreListing::Reader.new(FakePriceClient.new(responses), listing).send(:price)
  end

  def test_existing_free_schedule_needs_no_price_step
    assert_equal({ "scheduled" => true }, price_snapshot(["0.0"]))
  end

  def test_existing_paid_or_empty_schedule_is_replaced_with_free
    assert_equal({ "scheduled" => false, "freePricePointId" => "pp-free" }, price_snapshot(["4.99"]))
    assert_equal({ "scheduled" => false, "freePricePointId" => "pp-free" }, price_snapshot([]))
    assert_equal({ "scheduled" => false, "freePricePointId" => "pp-free" }, price_snapshot(nil))
  end

  def test_placeholder_schedule_whose_prices_404_is_replaced_with_free
    responses = {
      "/v1/apps" => { "data" => [{ "id" => "app1" }] },
      "/v1/apps/app1/appPricePoints" => { "data" => [{ "id" => "pp-free", "attributes" => { "customerPrice" => "0.0" } }] },
      "/v1/apps/app1/appPriceSchedule" => { "data" => { "id" => "app1" } }
    }
    snapshot = AppStoreListing::Reader.new(FakePriceClient.new(responses), listing).send(:price)
    assert_equal({ "scheduled" => false, "freePricePointId" => "pp-free" }, snapshot)
  end

  # App Store Connect rejects an age rating update that leaves any of these unanswered (HTTP 409).
  REQUIRED_AGE_RATING_ANSWERS = %w[
    advertising ageAssurance alcoholTobaccoOrDrugUseOrReferences contests gambling gamblingSimulated gunsOrOtherWeapons
    healthOrWellnessTopics horrorOrFearThemes lootBox matureOrSuggestiveThemes medicalOrTreatmentInformation messagingAndChat
    parentalControls profanityOrCrudeHumor sexualContentGraphicAndNudity sexualContentOrNudity socialMedia
    socialMediaAgeRestricted unrestrictedWebAccess userGeneratedContent violenceCartoonOrFantasy violenceRealistic
    violenceRealisticProlongedGraphicOrSadistic
  ].freeze

  def test_listing_answers_every_required_age_rating_question
    assert_empty REQUIRED_AGE_RATING_ANSWERS - listing.fetch("ageRating").keys
  end

  def test_der_signature_becomes_64_raw_bytes
    key = OpenSSL::PKey::EC.generate("prime256v1")
    der = key.sign(OpenSSL::Digest.new("SHA256"), "payload")
    raw = AppStoreListing::Client.der_to_raw(der)
    assert_equal 64, raw.bytesize
    r = OpenSSL::BN.new(raw[0, 32], 2)
    s = OpenSSL::BN.new(raw[32, 32], 2)
    rebuilt = OpenSSL::ASN1::Sequence.new([OpenSSL::ASN1::Integer.new(r), OpenSSL::ASN1::Integer.new(s)]).to_der
    assert key.verify(OpenSSL::Digest.new("SHA256"), rebuilt, "payload")
  end

  def test_staging_code_has_no_review_submission_path
    source = File.read(File.join(ROOT, "scripts/lib/app_store_listing.rb")) + File.read(File.join(ROOT, "scripts/stage-app-store-listing.rb"))
    refute_match(/reviewSubmission/, source)
  end
  def test_whats_new_comes_from_the_changelog_fragments_unless_listing_json_writes_it
    # A whatsNew written in listing.json is the tale a version was submitted with (iOS 1.2), and it wins.
    # Otherwise What's New comes from changes/.
    fragments = Changelog.load!(CHANGES_DIR)
    { listing => ["ios", raw_listing["localizations"]["en-US"]],
      mac_listing => ["mac", raw_listing["mac"]["localizations"]["en-US"]] }.each do |platform_listing, (platform, raw)|
      assembled = Changelog.whats_new(fragments, platform)
      expected = raw.key?("whatsNew") ? raw["whatsNew"] : (assembled.empty? ? nil : assembled)
      assert_equal expected, platform_listing["localizations"]["en-US"]["whatsNew"], platform
    end
    mac_own = JSON.parse(JSON.generate(raw_listing))
    mac_own["mac"]["localizations"]["en-US"]["whatsNew"] = "Mac's own."
    assert_equal "Mac's own.", AppStoreListing.for_platform(mac_own, "MAC_OS").dig("localizations", "en-US", "whatsNew")
    mac_own["mac"]["localizations"]["en-US"]["whatsNew"] = nil
    assert_nil AppStoreListing.with_whats_new(AppStoreListing.for_platform(mac_own, "MAC_OS"), CHANGES_DIR)
                             .dig("localizations", "en-US", "whatsNew"), "a Mac null survives"
    other_locale = JSON.parse(JSON.generate(raw_listing))
    other_locale["localizations"]["fr-FR"] = { "whatsNew" => "Seulement iOS." }
    refute AppStoreListing.for_platform(other_locale, "MAC_OS")["localizations"]["fr-FR"].key?("whatsNew"),
           "no locale passes the iOS tale to the Mac"
    ios_only = JSON.parse(JSON.generate(raw_listing))
    ios_only["localizations"]["en-US"]["whatsNew"] = "iOS only."
    refute_equal "iOS only.", AppStoreListing.with_whats_new(AppStoreListing.for_platform(ios_only, "MAC_OS"), CHANGES_DIR)
                                            .dig("localizations", "en-US", "whatsNew"), "the Mac never inherits the iOS tale"
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "amber.md"), "---\ntestflight: Amber.\n---\nThe button glows amber.\n")
      written = JSON.parse(JSON.generate(raw_listing))
      written["localizations"]["en-US"]["whatsNew"] = "Written by hand."
      assert_equal "Written by hand.", AppStoreListing.with_whats_new(written, dir)["localizations"]["en-US"]["whatsNew"]
      written["localizations"]["en-US"]["whatsNew"] = nil
      first_version = AppStoreListing.with_whats_new(written, dir)
      assert_nil first_version["localizations"]["en-US"]["whatsNew"]
      step = AppStoreListing.plan(listing: first_version, snapshot: empty_snapshot, screenshots: shots, secrets: {})
                            .find { |s| s["action"] == "create_version_localization" }
      refute step["attributes"].key?("whatsNew"), "null leaves What's New out of a first version"
      unwritten = JSON.parse(JSON.generate(raw_listing))
      unwritten["localizations"]["en-US"].delete("whatsNew")
      assert_equal "The button glows amber.", AppStoreListing.with_whats_new(unwritten, dir)["localizations"]["en-US"]["whatsNew"]
      File.write(File.join(dir, "broken.md"), "no front matter")
      error = assert_raises(AppStoreListing::Error) { AppStoreListing.with_whats_new(raw_listing, dir) }
      assert_match(/broken.md/, error.message)
    end
    Dir.mktmpdir do |empty|
      kept = AppStoreListing.with_whats_new(raw_listing, empty)["localizations"]["en-US"]
      assert_equal raw_listing["localizations"]["en-US"].key?("whatsNew"), kept.key?("whatsNew"),
                   "a commit without changes/ keeps whatever its listing.json says"
      assert_equal raw_listing["localizations"]["en-US"]["whatsNew"], kept["whatsNew"]
    end
  end

  def test_listing_ships_its_version_with_whats_new_to_everyone_once_approved
    [listing, mac_listing].each do |platform_listing|
      version = platform_listing["version"]
      assert_equal [VERSION, "AFTER_APPROVAL", false], version.values_at("versionString", "releaseType", "phasedRelease")
      # Empty until the version's first fragment lands; the stager then assembles it from changes/.
      whats_new = platform_listing["localizations"]["en-US"]["whatsNew"].to_s
      assert_operator whats_new.length, :<=, AppStoreListing::LIMITS.fetch("whatsNew")
    end
    # A fragment for both platforms gives iOS and Mac the same tale, as #280 intends. Only an iOS What's New
    # written by hand in listing.json must stay off the Mac.
    ios_written = raw_listing["localizations"]["en-US"]["whatsNew"]
    refute_equal ios_written, mac_listing["localizations"]["en-US"]["whatsNew"] unless ios_written.nil?
  end

  # The build App Store Connect attaches must carry the listing's version, or the upload lands on the wrong version.
  def test_the_app_and_widget_build_the_listing_version
    generator = File.read(File.join(ROOT, "scripts/generate-xcode-project.rb"))
    versions = generator.scan(/\["MARKETING_VERSION"\] = "([^"]+)"/).flatten.uniq
    assert_equal [listing["version"]["versionString"]], versions
    manifest = JSON.parse(File.read(File.join(ROOT, "distribution/apple-distribution.json")))
    manifest["channels"].each do |channel|
      next unless channel["store"]
      assert_equal listing["version"]["versionString"], channel["store"]["version"], "#{channel["id"]} store.version"
    end
    %w[Apps/Spoonjoy/Shared/Info.plist Apps/Spoonjoy/LiveActivity/Widget/Info.plist].each do |path|
      plist = File.read(File.join(ROOT, path))
      assert_match %r{<key>CFBundleShortVersionString</key>\s*<string>\$\(MARKETING_VERSION\)</string>}, plist, path
    end
  end

  def test_listing_no_longer_promises_adding_a_recipe_in_the_app
    copy = [listing["localizations"]["en-US"]["description"], mac_listing["localizations"]["en-US"]["description"]].join("\n")
    refute_includes copy, "Command-N"
    refute_match(/to add a recipe/i, copy)
  end

  def test_unwanted_or_existing_phased_release_plans_no_step
    unwanted = JSON.parse(JSON.generate(mac_listing))
    unwanted["version"]["phasedRelease"] = false
    steps = AppStoreListing.plan(listing: unwanted, snapshot: mac_snapshot, screenshots: mac_shots, secrets: {})
    refute_includes steps.map { |s| s["action"] }, "create_phased_release"
  end

  class FakeVersionClient
    def get(path, _query = {})
      case path
      when "/v1/apps" then { "data" => [{ "id" => "app1" }] }
      when "/v1/appStoreVersions/v1/appStoreVersionPhasedRelease"
        { "data" => { "id" => "pr1", "attributes" => { "phasedReleaseState" => "INACTIVE" } } }
      else { "data" => nil }
      end
    end

    def get_all(path, _query = {})
      return [] unless path == "/v1/apps/app1/appStoreVersions"

      [{ "id" => "v1", "attributes" => { "appStoreState" => "PREPARE_FOR_SUBMISSION", "versionString" => "1.1",
                                          "copyright" => "2026 Ari Mendelow", "releaseType" => "AFTER_APPROVAL" } }]
    end
  end

  def test_reader_reads_the_versions_phased_release
    version = AppStoreListing::Reader.new(FakeVersionClient.new, listing).send(:version)
    assert_equal({ "id" => "pr1", "state" => "INACTIVE" }, version["phasedRelease"])
  end

  def test_reader_treats_a_missing_phased_release_as_none
    client = Class.new(FakeVersionClient) do
      def get(path, query = {})
        raise AppStoreListing::Error, "HTTP 404 #{path}" if path.end_with?("/appStoreVersionPhasedRelease")

        super
      end
    end.new
    assert_nil AppStoreListing::Reader.new(client, listing).send(:version)["phasedRelease"]
  end

  def test_executor_creates_an_inactive_phased_release_for_the_new_version
    posts = []
    client = Object.new
    client.define_singleton_method(:post) do |path, body|
      posts << [path, body]
      { "data" => { "id" => path == "/v1/appStoreVersions" ? "newv" : "newpr" } }
    end
    client.define_singleton_method(:get_all) { |_path, _query = {}| [{ "id" => "newvl" }] }
    steps = [{ "action" => "create_version", "attributes" => { "versionString" => "1.1" }, "platform" => "IOS" },
             { "action" => "create_phased_release", "versionId" => "$version" }]
    AppStoreListing::Executor.new(client, "app1", log: StringIO.new).run(steps)
    path, body = posts.last
    assert_equal "/v1/appStoreVersionPhasedReleases", path
    assert_equal({ data: { type: "appStoreVersionPhasedReleases", attributes: { phasedReleaseState: "INACTIVE" },
                           relationships: { appStoreVersion: { data: { type: "appStoreVersions", id: "newv" } } } } }, body)
  end

  # Product page header and search results art (iOS 27 creative assets) go through the Asset Library API, not the web.
  def with_creative(names)
    with_screenshots do |dir|
      Dir.mkdir(File.join(dir, "creative"))
      creative = JSON.parse(JSON.generate(listing))
      creative["creativeAssets"] = names.transform_values { |name| "creative/#{name}" }
      yield creative, dir
    end
  end

  def test_creative_assets_accept_only_apple_sizes_without_alpha
    with_creative("PRODUCT_PAGE_HEADER_ASSET" => "header.png", "APP_STORE_SEARCH_RESULTS_ASSET" => "search.png") do |creative, dir|
      png(File.join(dir, "creative", "header.png"), 3840, 1646)
      png(File.join(dir, "creative", "search.png"), 2400, 1600)
      assert_equal [], AppStoreListing.validate(creative, dir)
      png(File.join(dir, "creative", "header.png"), 3840, 2160)
      png(File.join(dir, "creative", "search.png"), 5244, 2950, color_type: 6)
      errors = AppStoreListing.validate(creative, dir)
      assert(errors.any? { |e| e.include?("PRODUCT_PAGE_HEADER_ASSET creative/header.png is 3840x2160") }, errors.inspect)
      assert(errors.any? { |e| e.include?("search.png has transparency") }, errors.inspect)
    end
  end

  def test_creative_assets_reject_unknown_types_and_missing_files
    with_creative("PRODUCT_PAGE_HEADER_ASSET" => "absent.png", "HEADER" => "x.png") do |creative, dir|
      errors = AppStoreListing.validate(creative, dir)
      assert(errors.any? { |e| e.include?("creative/absent.png does not exist") }, errors.inspect)
      assert(errors.any? { |e| e.include?("unknown creative asset type HEADER") }, errors.inspect)
    end
  end

  def test_listing_without_creative_assets_plans_no_creative_step
    assert_equal({}, AppStoreListing.local_creative_assets(listing, "/nonexistent"))
    steps = AppStoreListing.plan(listing: listing, snapshot: empty_snapshot, screenshots: shots, secrets: {})
    refute(steps.any? { |s| s["action"] == "sync_creative_asset" })
  end

  def test_mac_listing_does_not_inherit_the_ios_creative_assets
    creative = JSON.parse(JSON.generate(listing))
    creative["creativeAssets"] = { "PRODUCT_PAGE_HEADER_ASSET" => "creative/header.png" }
    assert_equal({}, AppStoreListing.for_platform(creative, "MAC_OS")["creativeAssets"])
  end

  def creative_version(placements)
    { "id" => "v1", "attributes" => listing["version"], "buildId" => "build88", "localization" => { "id" => "vl", "attributes" => {} },
      "reviewDetail" => nil, "screenshotSets" => {}, "creativePlacements" => placements }
  end

  def test_creative_asset_is_placed_once_and_replaced_only_when_the_file_changes
    with_creative("PRODUCT_PAGE_HEADER_ASSET" => "header.png") do |creative, dir|
      png(File.join(dir, "creative", "header.png"), 3840, 1646)
      local = AppStoreListing.local_creative_assets(creative, dir)
      wanted = local.fetch("PRODUCT_PAGE_HEADER_ASSET")
      assert_match(/\A[0-9a-f]{32}-header\.png\z/, wanted["referenceName"])

      fresh = AppStoreListing.plan(listing: creative, snapshot: empty_snapshot.merge("version" => creative_version({})),
                                   screenshots: shots, secrets: {}, creative_assets: local)
      step = fresh.find { |s| s["action"] == "sync_creative_asset" }
      assert_equal ["PRODUCT_PAGE_HEADER_ASSET", nil, "vl"], [step["placementType"], step["placementId"], step["localizationId"]]

      same = { "PRODUCT_PAGE_HEADER_ASSET" => { "id" => "pl1", "referenceName" => wanted["referenceName"] } }
      unchanged = AppStoreListing.plan(listing: creative, snapshot: empty_snapshot.merge("version" => creative_version(same)),
                                       screenshots: shots, secrets: {}, creative_assets: local)
      refute(unchanged.any? { |s| s["action"] == "sync_creative_asset" })

      old = { "PRODUCT_PAGE_HEADER_ASSET" => { "id" => "pl1", "referenceName" => "web-upload.png" } }
      replaced = AppStoreListing.plan(listing: creative, snapshot: empty_snapshot.merge("version" => creative_version(old)),
                                      screenshots: shots, secrets: {}, creative_assets: local)
      assert_equal "pl1", replaced.find { |s| s["action"] == "sync_creative_asset" }["placementId"]
    end
  end

  class FakeCreativeClient
    attr_reader :calls

    def initialize(image_state: "APPROVED")
      @calls = []
      @image_state = image_state
    end

    def get(path, query = {})
      @calls << [:get, path, query]
      { "data" => [{ "id" => "pl1", "attributes" => { "placementType" => "PRODUCT_PAGE_HEADER_ASSET", "state" => "ACTIVE" },
                     "relationships" => { "image" => { "data" => { "type" => "appAssetLibraryImages", "id" => "img1" } } } },
                   { "id" => "pl2", "attributes" => { "placementType" => "APP_SCREENSHOT" }, "relationships" => {} }],
        "included" => [{ "type" => "appAssetLibraryImages", "id" => "img1",
                         "attributes" => { "referenceName" => "abc-header.png", "state" => @image_state } }] }
    end

    def delete(path)
      @calls << [:delete, path]
    end

    def post(path, body)
      @calls << [:post, path, body]
      return { "data" => { "id" => "newpl" } } if path == "/v1/appAssetLibraryPlacements"

      { "data" => { "id" => "newimg", "attributes" => { "uploadOperations" => [{ "method" => "PUT", "url" => "https://upload", "offset" => 0, "length" => 3 }] } } }
    end

    def patch(path, body)
      @calls << [:patch, path, body]
    end

    def upload(operation, bytes)
      @calls << [:upload, operation["url"], bytes.bytesize]
    end
  end

  def creative_listing
    JSON.parse(JSON.generate(listing)).merge("creativeAssets" => { "PRODUCT_PAGE_HEADER_ASSET" => "creative/header.png" })
  end

  def test_reader_maps_creative_placements_to_their_image_reference_names_in_one_request
    client = FakeCreativeClient.new
    placements = AppStoreListing::Reader.new(client, creative_listing).send(:creative_placements, "vl")
    assert_equal({ "PRODUCT_PAGE_HEADER_ASSET" => { "id" => "pl1", "referenceName" => "abc-header.png", "failed" => false } }, placements)
    assert_equal 1, client.calls.length
    assert_equal "/v1/appStoreVersionLocalizations/vl/placements", client.calls.first[1]
    assert_equal "image", client.calls.first[2]["include"]
  end

  def test_reader_makes_no_placement_request_without_creative_assets
    client = FakeCreativeClient.new
    assert_equal({}, AppStoreListing::Reader.new(client, listing).send(:creative_placements, "vl"))
    assert_equal({}, AppStoreListing::Reader.new(client, creative_listing).send(:creative_placements, nil))
    assert_equal [], client.calls
  end

  def test_a_failed_creative_asset_is_placed_again_even_when_unchanged
    client = FakeCreativeClient.new(image_state: "FAILED")
    existing = AppStoreListing::Reader.new(client, creative_listing).send(:creative_placements, "vl")
    file = { "path" => "/x/header.png", "checksum" => "abc", "size" => 1, "referenceName" => "abc-header.png" }
    steps = AppStoreListing.plan(listing: creative_listing, snapshot: empty_snapshot.merge("version" => creative_version(existing)),
                                 screenshots: shots, secrets: {}, creative_assets: { "PRODUCT_PAGE_HEADER_ASSET" => file })
    assert_equal "pl1", steps.find { |s| s["action"] == "sync_creative_asset" }["placementId"]
  end

  def test_creative_asset_on_a_new_version_targets_the_new_localization
    file = { "path" => "/x/header.png", "checksum" => "abc", "size" => 1, "referenceName" => "abc-header.png" }
    steps = AppStoreListing.plan(listing: creative_listing, snapshot: empty_snapshot, screenshots: shots, secrets: {},
                                 creative_assets: { "PRODUCT_PAGE_HEADER_ASSET" => file })
    step = steps.find { |s| s["action"] == "sync_creative_asset" }
    assert_equal ["$version_localization", nil], [step["localizationId"], step["placementId"]]
  end

  def test_a_placement_404_fails_the_run_instead_of_planning_a_new_version
    client = Class.new(FakeVersionClient) do
      def get_all(path, query = {})
        return [{ "id" => "vl", "attributes" => { "locale" => "en-US" } }] if path.end_with?("/appStoreVersionLocalizations")

        super
      end

      def get(path, query = {})
        raise AppStoreListing::Error, "HTTP 404 #{path}" if path.end_with?("/placements")

        super
      end
    end.new
    mac_creative = mac_listing.merge("creativeAssets" => { "PRODUCT_PAGE_HEADER_ASSET" => "creative/header.png" })
    assert_raises(AppStoreListing::Error) { AppStoreListing::Reader.new(client, mac_creative).snapshot }
    version = AppStoreListing::Reader.new(client, mac_listing).snapshot["version"]
    assert_equal ["v1", {}], [version["id"], version["creativePlacements"]]
  end

  def test_non_object_creative_assets_is_a_validation_error
    bad = JSON.parse(JSON.generate(listing)).merge("creativeAssets" => nil)
    errors = with_screenshots { |dir| AppStoreListing.validate(bad, dir) }
    assert_includes errors, "creativeAssets must be an object of placement type to file"
    assert_equal({}, AppStoreListing.local_creative_assets(bad, "/nonexistent"))
  end

  def test_executor_replaces_the_placement_with_a_newly_uploaded_library_image
    client = FakeCreativeClient.new
    Dir.mktmpdir do |dir|
      path = File.join(dir, "header.png")
      File.binwrite(path, "abc")
      step = { "action" => "sync_creative_asset", "summary" => "Set header", "placementType" => "PRODUCT_PAGE_HEADER_ASSET",
               "placementId" => "pl1", "localizationId" => "vl",
               "file" => { "path" => path, "checksum" => "c", "size" => 3, "referenceName" => "c-header.png" } }
      AppStoreListing::Executor.new(client, "app1", log: StringIO.new).run([step])
    end
    kinds = client.calls.map { |c| [c[0], c[1]] }
    assert_equal [[:post, "/v1/appAssetLibraryImages"], [:upload, "https://upload"], [:patch, "/v1/appAssetLibraryImages/newimg"],
                  [:delete, "/v1/appAssetLibraryPlacements/pl1"], [:post, "/v1/appAssetLibraryPlacements"]], kinds
    image = client.calls[0][2][:data]
    assert_equal({ category: "CREATIVE_ASSETS", fileName: "header.png", fileSize: 3, referenceName: "c-header.png" }, image[:attributes])
    assert_equal({ data: { type: "appAssetLibraries", id: "app1" } }, image[:relationships][:assetLibrary])
    placement = client.calls.last[2][:data]
    assert_equal({ placementType: "PRODUCT_PAGE_HEADER_ASSET", placementGroup: "DEFAULT_PROFILE" }, placement[:attributes])
    assert_equal "newimg", placement[:relationships][:image][:data][:id]
    assert_equal "vl", placement[:relationships][:appStoreVersionLocalization][:data][:id]
  end

  def test_api_errors_include_associated_errors
    body = JSON.generate("errors" => [{ "title" => "not in valid state", "detail" => "check associated errors",
                                        "meta" => { "associatedErrors" => { "/v1/appStoreVersions/x" => [
                                          { "code" => "ENTITY_ERROR.ATTRIBUTE.REQUIRED", "title" => "missing", "detail" => "whatsNew is required" }
                                        ] } } }])
    detail = AppStoreListing::Client.error_detail(body)
    assert_includes detail, "not in valid state: check associated errors"
    assert_includes detail, "/v1/appStoreVersions/x: ENTITY_ERROR.ATTRIBUTE.REQUIRED missing whatsNew is required"
    assert_equal "plain", AppStoreListing::Client.error_detail("plain")
  end

  # Holds one iPhone Duo set. Each read after the upload gets the next of `reads`, and the last one again after that.
  # A read that is an error is raised.
  class FakeScreenshotClient
    attr_reader :deleted

    def initialize(*reads, uploaded: false)
      @reads = reads
      @uploaded = uploaded
      @deleted = []
    end

    def get_all(_path, _query = {})
      return [{ "id" => "old" }] unless @uploaded

      read = @reads.length > 1 ? @reads.shift : @reads.first
      read.is_a?(Exception) ? raise(read) : read
    end

    def delete(path)
      @deleted << path
    end

    def post(_path, _body)
      { "data" => { "id" => "new", "attributes" => { "uploadOperations" => [] } } }
    end

    def patch(_path, _body)
      @uploaded = true
    end
  end

  def shot(state, checksum: "abc", errors: [], id: "new")
    { "id" => id, "attributes" => { "fileName" => "outer-01.png", "sourceFileChecksum" => checksum,
                                    "assetDeliveryState" => { "state" => state, "errors" => errors } } }
  end

  # [the failure or nil, how many times it waited]
  def run_duo_step(client, step)
    waits = 0
    AppStoreListing::Executor.new(client, "app1", log: StringIO.new, sleeper: ->(_) { waits += 1 }).run([step])
    [nil, waits]
  rescue AppStoreListing::Error => e
    [e.message, waits]
  end

  def replace_duo_set(*reads)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "outer-01.png")
      File.binwrite(path, "abc")
      run_duo_step(FakeScreenshotClient.new(*reads),
                   { "action" => "sync_screenshots", "summary" => "Replace", "displayType" => "APP_IPHONE_DUO", "setId" => "set1",
                     "localizationId" => "vl", "files" => [{ "path" => path, "checksum" => "abc" }] })
    end
  end

  def test_a_replaced_set_is_staged_once_apple_holds_it
    assert_equal [nil, 0], replace_duo_set([shot("COMPLETE")])
    assert_equal [nil, 3], replace_duo_set([], [shot("UPLOAD_COMPLETE", checksum: nil)], [shot("UPLOAD_COMPLETE")], [shot("COMPLETE")])
  end

  def test_a_set_that_does_not_stick_fails_and_says_what_apple_holds
    waits = AppStoreListing::Executor::SCREENSHOT_CHECKS - 1
    assert_equal ["Screenshots did not stick. APP_IPHONE_DUO should hold 1 (abc) and holds 1 (outer-01.png: COMPLETE, checksum old).", waits],
                 replace_duo_set([shot("COMPLETE", checksum: "old")])
    assert_equal ["Screenshots did not stick. APP_IPHONE_DUO should hold 1 (abc) and holds 0.", waits], replace_duo_set([])
  end

  def test_a_screenshot_apple_refuses_fails_at_once_but_a_deleted_one_does_not
    message, waits = replace_duo_set([shot("FAILED", errors: [{ "code" => "IMAGE_INCORRECT_DIMENSIONS" }])])
    assert_equal 0, waits
    assert_includes message, "outer-01.png: FAILED, checksum abc, IMAGE_INCORRECT_DIMENSIONS"
    assert_equal [nil, 1], replace_duo_set([shot("FAILED", id: "old"), shot("UPLOAD_COMPLETE")], [shot("COMPLETE")])
  end

  def test_an_outage_while_checking_does_not_fail_a_good_staging
    outage = AppStoreListing::Unavailable.new("GET answered HTTP 502")
    assert_equal [nil, 2], replace_duo_set(outage, Errno::ECONNRESET.new, [shot("COMPLETE")])
    assert_includes replace_duo_set(outage).first, "APP_IPHONE_DUO could not be read back: GET answered HTTP 502."
    assert_equal ["GET answered HTTP 403", 0], replace_duo_set(AppStoreListing::Error.new("GET answered HTTP 403"))
  end

  def test_a_check_that_hangs_stops_in_time_to_say_so
    now = 0
    client = FakeScreenshotClient.new(Net::ReadTimeout.new, uploaded: true)
    step = { "action" => "check_screenshots", "summary" => "Check", "displayType" => "APP_IPHONE_DUO", "setId" => "set1",
             "files" => [{ "path" => "/x/outer-01.png", "checksum" => "abc" }] }
    waits = 0
    error = assert_raises(AppStoreListing::Error) do
      AppStoreListing::Executor.new(client, "app1", log: StringIO.new, sleeper: ->(_) { waits += 1 }, clock: -> { now += 130 }).run([step])
    end
    assert_includes error.message, "APP_IPHONE_DUO could not be read back"
    assert_equal 2, waits
  end

  # Net::HTTP as the client uses it, answering every request with one status.
  def failure_for(status, klass)
    client = AppStoreListing::Client.new(key_id: "k", issuer_id: "i", private_key_pem: OpenSSL::PKey::EC.generate("prime256v1").to_pem)
    response = klass.new("1.1", status, "")
    response.instance_variable_set(:@read, true)
    response.body = "{}"
    original = Net::HTTP.method(:start)
    Net::HTTP.define_singleton_method(:start) { |*_arguments, **_options| response }
    assert_raises(AppStoreListing::Error) { client.get("/v1/apps") }.class
  ensure
    Net::HTTP.define_singleton_method(:start, original)
  end

  def test_only_apples_own_trouble_counts_as_an_outage
    assert_equal AppStoreListing::Unavailable, failure_for("502", Net::HTTPBadGateway)
    assert_equal AppStoreListing::Unavailable, failure_for("429", Net::HTTPTooManyRequests)
    assert_equal AppStoreListing::Error, failure_for("404", Net::HTTPNotFound)
  end

  # The step a second staging plans for a set whose checksums already match.
  def replanned(states)
    client = Class.new(FakeVersionClient) do
      define_method(:get_all) do |path, query = {}|
        case path
        when %r{/appStoreVersionLocalizations$} then [{ "id" => "vl", "attributes" => { "locale" => "en-US" } }]
        when %r{/appScreenshotSets$} then [{ "id" => "set1", "attributes" => { "screenshotDisplayType" => "APP_IPHONE_67" } }]
        when %r{/appScreenshots$}
          states.map { |state| { "attributes" => { "sourceFileChecksum" => "c1", "assetDeliveryState" => { "state" => state } } } }
        else super(path, query)
        end
      end
    end.new
    version = AppStoreListing::Reader.new(client, listing).send(:version)
    AppStoreListing.plan(listing: listing, snapshot: empty_snapshot.merge("version" => version), screenshots: shots, secrets: {})
                   .select { |step| step["displayType"] == "APP_IPHONE_67" }
  end

  def test_staging_again_replaces_a_refused_set_and_checks_one_still_processing
    assert_equal [], replanned(["COMPLETE"])
    assert_equal ["sync_screenshots"], replanned(["FAILED"]).map { |step| step["action"] }
    check = replanned(["UPLOAD_COMPLETE"])
    assert_equal ["check_screenshots"], check.map { |step| step["action"] }

    client = FakeScreenshotClient.new([shot("UPLOAD_COMPLETE", checksum: "c1")], [shot("COMPLETE", checksum: "c1")], uploaded: true)
    assert_equal [nil, 1], run_duo_step(client, check.first)
    assert_equal [], client.deleted
  end
end
