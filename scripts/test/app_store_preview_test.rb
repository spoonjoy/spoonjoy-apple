# frozen_string_literal: true

# Run: ruby scripts/test/app_store_preview_test.rb
#
# The preview shows both sides of every difference, sends nothing but reads, and never shows an App Review detail.
require "minitest/autorun"
require "minitest/mock"
require "stringio"
require "tmpdir"
require "yaml"
require_relative "../lib/app_store_preview"

class AppStorePreviewTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PRIVATE = %w[demo-user demo-password +15550100 +15550199 typed@app.example ours@app.example their-secret-note our-note Applename].freeze
  ENVIRONMENT = { "SPOONJOY_REVIEW_DEMO_USERNAME" => "demo-user", "SPOONJOY_REVIEW_DEMO_PASSWORD" => "demo-password",
                  "APP_REVIEW_CONTACT_PHONE" => "+15550100" }.freeze

  # Stands in for the network: answers each path from a table, and keeps what was asked.
  class Apple
    attr_reader :asked, :table
    attr_accessor :busy

    def initialize(table)
      @table = table
      @asked = []
      @busy = 0
    end

    def request(req)
      uri = req.uri || URI("https://api.appstoreconnect.apple.com#{req.path}")
      @asked << [req.method, uri.host, uri.path, req["Authorization"]]
      return answer(Net::HTTPServiceUnavailable, "503", "{}") if (@busy -= 1) >= 0

      found = table[uri.path + (uri.query.to_s[/filter%5Bplatform%5D=(\w+)/, 1] || "")]
      return answer(Net::HTTPNotFound, "404", '{"errors":[{"title":"Not found","detail":"no"}]}') if found.nil?

      answer(Net::HTTPOK, "200", found.is_a?(String) ? found : JSON.generate("data" => found))
    end

    def answer(type, code, body)
      type.new("1.1", code, "").tap do |response|
        response.instance_variable_set(:@read, true)
        response.body = body
      end
    end
  end

  def setup
    @dir = Dir.mktmpdir("app-store-preview")
    @out = File.join(@dir, "out")
    @png = {}
    { "ios/phone" => %w[01-a.png 02-b.png], "mac/desk" => %w[01-m.png] }.each do |folder, names|
      FileUtils.mkdir_p(File.join(@dir, "pictures", folder))
      names.each { |name| File.binwrite(File.join(@dir, "pictures", folder, name), @png[name] = "png #{name}") }
    end
    @apple = Apple.new(same_as_ours)
    @client = AppStorePreview::ReadOnlyClient.new(key_id: "K", issuer_id: "I", private_key_pem: OpenSSL::PKey::EC.generate("prime256v1").to_pem)
    @client.define_singleton_method(:sleep) { |_| nil }
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def listing
    { "bundleId" => "app.example", "platform" => "IOS", "version" => { "versionString" => "1.0", "copyright" => "2026 A" },
      "categories" => { "primary" => "FOOD_AND_DRINK", "secondary" => "LIFESTYLE" }, "contentRightsDeclaration" => "NONE", "ageRating" => { "gambling" => false },
      "review" => { "contactEmail" => "ours@app.example", "demoAccountRequired" => true, "notes" => "our-note" },
      "localizations" => { "en-US" => { "name" => "App", "subtitle" => "Cook", "privacyPolicyUrl" => "https://app.example/p",
                                        "description" => "Cook from it.\n\nHands free.", "keywords" => "cook" } },
      "screenshots" => { "phone" => { "displayType" => "PHONE" } },
      "mac" => { "localizations" => { "en-US" => { "keywords" => "desk" } }, "screenshots" => { "desk" => { "displayType" => "DESKTOP" } } } }
  end

  def row(id, attributes) = { "id" => id, "attributes" => attributes }

  def shot(name, body, state: "COMPLETE")
    row(name, "fileName" => name, "sourceFileChecksum" => Digest::MD5.hexdigest(body), "assetDeliveryState" => { "state" => state },
              "imageAsset" => { "templateUrl" => "https://images.example/#{name}/{w}x{h}bb.{f}", "width" => 10, "height" => 20 })
  end

  # App Store Connect holding exactly what the listing says, with a live version and, on the iPhone, one in review.
  def same_as_ours
    review = { "contactEmail" => "ours@app.example", "contactPhone" => "+15550100", "demoAccountName" => "demo-user", "demoAccountRequired" => true, "notes" => "our-note" }
    words = { "locale" => "en-US", "description" => "Cook from it.\n\nHands free.\n" }
    table = {
      "/v1/apps" => [row("app", "primaryLocale" => "en-US", "contentRightsDeclaration" => "NONE")],
      "/v1/apps/app/appStoreVersionsIOS" => [row("i9", "versionString" => "1.9", "appStoreState" => "READY_FOR_SALE", "copyright" => "2026 A"),
                                             row("i10", "versionString" => "1.10", "appStoreState" => "IN_REVIEW", "copyright" => "2026 A")],
      "/v1/apps/app/appStoreVersionsMAC_OS" => [row("m1", "versionString" => "1.2", "appVersionState" => "READY_FOR_DISTRIBUTION", "copyright" => "2026 A")],
      "/v1/apps/app/appInfos" => [row("old", "state" => "READY_FOR_DISTRIBUTION"), row("info", "state" => "IN_REVIEW")],
      "/v1/appInfos/info/appInfoLocalizations" => [row("il", "locale" => "en-US", "name" => "App", "subtitle" => "Cook", "privacyPolicyUrl" => "https://app.example/p")],
      "/v1/appInfos/info/primaryCategory" => { "id" => "FOOD_AND_DRINK" }, "/v1/appInfos/info/secondaryCategory" => { "id" => "LIFESTYLE" },
      "/v1/appInfos/info/ageRatingDeclaration" => row("age", "gambling" => false)
    }
    { "i9" => %w[cook PHONE], "i10" => %w[cook PHONE], "m1" => %w[desk DESKTOP] }.each do |id, (keywords, type)|
      table["/v1/appStoreVersions/#{id}/appStoreVersionLocalizations"] = [row("l#{id}", words.merge("keywords" => keywords))]
      table["/v1/appStoreVersions/#{id}/appStoreReviewDetail"] = row("r#{id}", review.dup)
      table["/v1/appStoreVersionLocalizations/l#{id}/appScreenshotSets"] = [row("s#{id}", "screenshotDisplayType" => type)]
      table["/v1/appScreenshotSets/s#{id}/appScreenshots"] = (type == "PHONE" ? %w[01-a.png 02-b.png] : %w[01-m.png]).map { |name| shot(name, @png[name]) }
    end
    table
  end

  # [whether everything was read, the page, the log]
  def preview
    apple = @apple
    log = StringIO.new
    start = Net::HTTP.method(:start)
    Net::HTTP.define_singleton_method(:start) { |*_args, **_options, &block| block.call(apple) }
    whole = AppStorePreview.run(client: @client, listing: listing, pictures: File.join(@dir, "pictures"), out: @out, commit: "abc", env: ENVIRONMENT, log: log)
    [whole, File.read(File.join(@out, "preview.md")), log.string]
  ensure
    Net::HTTP.define_singleton_method(:start, start)
  end

  def differ_everywhere
    @apple.table["/v1/apps"].first["attributes"]["contentRightsDeclaration"] = "SOME"
    @apple.table["/v1/appInfos/info/appInfoLocalizations"].first["attributes"].merge!("name" => "Old App")
    @apple.table["/v1/appInfos/info/primaryCategory"] = { "id" => "GAMES" }
    @apple.table["/v1/appInfos/info/ageRatingDeclaration"]["attributes"]["gambling"] = nil
    %w[i10 m1].each do |id|
      @apple.table["/v1/appStoreVersions/#{id}/appStoreVersionLocalizations"].first["attributes"].merge!("description" => "Typed by hand.\n\n<b>Bold</b>", "keywords" => nil)
      @apple.table["/v1/appStoreVersions/#{id}/appStoreReviewDetail"]["attributes"].merge!(
        "contactEmail" => "typed@app.example", "contactPhone" => "+15550199", "demoAccountName" => "Applename", "notes" => "their-secret-note"
      )
      @apple.table["/v1/appScreenshotSets/s#{id}/appScreenshots"][0] = shot("09-hand.png", "another picture")
    end
    @apple.table["/09-hand.png/10x20bb.png"] = "their bytes"
  end

  def test_a_page_that_matches_shows_nothing_and_names_the_version_it_was_compared_with
    whole, page, log = preview
    assert whole
    assert_equal 2, page.scan("Nothing differs.").length, page
    assert_includes page, "Apple's 1.10 (IN_REVIEW)"
    assert_includes page, "Apple's 1.2 (READY_FOR_DISTRIBUTION)"
    assert_equal 2, page.scan("password would be sent, as it is every time").length
    assert_match(/iPhone and iPad: compared with 1.10 \(IN_REVIEW\), 0 difference/, log)
  end

  def test_a_version_open_for_editing_is_the_one_the_next_release_starts_from
    @apple.table["/v1/apps/app/appStoreVersionsIOS"].first["attributes"]["appStoreState"] = "PREPARE_FOR_SUBMISSION"
    assert_includes preview[1], "Apple's 1.9 (PREPARE_FOR_SUBMISSION)"
  end

  def test_every_difference_shows_both_sides_and_still_ends_green
    differ_everywhere
    whole, page, = preview
    assert whole, "a difference is not a failure"
    iphone, mac = page.split("## Mac")
    [iphone, mac].each { |part| assert_includes part, "<td valign=\"top\">Typed by hand.<br><br>&lt;b&gt;Bold&lt;/b&gt;</td><td valign=\"top\">Cook from it.<br><br>Hands free.</td>" }
    assert_includes iphone, "<td valign=\"top\"><i>nothing</i></td><td valign=\"top\">cook</td>"
    assert_includes iphone, "<td valign=\"top\">GAMES</td><td valign=\"top\">FOOD_AND_DRINK</td>"
    ["Content rights", "en-US name", "Age rating gambling", "Pictures phone (PHONE)", "while a version of the app is with App Review"].each { |text| assert_includes iphone, text }
    ["Content rights", "en-US name", "category", "Age rating"].each { |text| refute_includes mac, text, "only the iPhone sends what both share" }
    assert_equal %w[apple/01-apple.png ours/01-a.png], Dir.chdir(File.join(@out, "pictures/IOS/phone")) { Dir.glob("*/*").sort }
  end

  def test_app_review_details_are_named_and_never_shown
    differ_everywhere
    _, page, log = preview
    %w[contactEmail contactPhone demoAccountName notes].each { |field| assert_equal 2, page.scan("**App Review #{field}**").length, field }
    PRIVATE.each { |value| refute_includes page + log, value }
  end

  # Everything differs, so every path that could want to put something right has run.
  def test_the_whole_preview_only_reads
    differ_everywhere
    preview
    assert_operator @apple.asked.length, :>, 15
    assert_equal ["GET"], @apple.asked.map(&:first).uniq
    elsewhere = @apple.asked.reject { |_, host,| host == "api.appstoreconnect.apple.com" }
    assert_equal [["images.example", nil]], elsewhere.map { |_, host, _, key| [host, key] }.uniq, "the picture server never gets our key"
  end

  def test_the_client_refuses_everything_but_a_read_before_it_reaches_the_network
    Net::HTTP.stub(:start, ->(*) { flunk "reached the network" }) do
      { post: ["/v1/x", {}], patch: ["/v1/x", {}], delete: ["/v1/x"], upload: [{ "url" => "https://x.example", "method" => "PUT" }, "bytes"] }.each do |name, arguments|
        assert_match(/only reads/, assert_raises(AppStoreListing::Error, name) { @client.public_send(name, *arguments) }.message)
      end
    end
    assert_empty AppStoreListing::Client.public_instance_methods(false) - %i[token get get_all post patch delete upload], "a new method is checked here too"
  end

  def test_what_cannot_be_read_ends_red_and_the_other_platform_is_still_shown
    @apple.table.delete("/v1/appStoreVersions/i10/appStoreReviewDetail")
    whole, page, log = preview
    refute whole
    iphone, mac = page.split("## Mac")
    assert_includes iphone, "Not all compared"
    refute_includes iphone, "Nothing differs."
    assert_includes mac, "Nothing differs."
    assert_match(/^::error::iPhone and iPad: /, log)
  end

  def test_a_short_trouble_at_apple_is_asked_again
    @apple.busy = 2
    assert preview.first
  end

  def test_pictures_that_could_not_be_made_end_red_and_the_words_are_still_compared
    FileUtils.rm_r(File.join(@dir, "pictures/mac"))
    @apple.table["/v1/appStoreVersions/m1/appStoreVersionLocalizations"].first["attributes"]["keywords"] = "old"
    whole, page, = preview
    refute whole
    assert_includes page, "Our screenshots could not be made"
    assert_includes page.split("## Mac").last, "en-US keywords"
  end

  def test_a_set_with_no_photographs_is_said_and_is_no_failure
    FileUtils.rm_r(File.join(@dir, "pictures/ios/phone"))
    whole, page, = preview
    assert whole
    assert_includes page, "phone: there are no photographs for our pictures, so Apple keeps its own."
  end

  # The workflow can't write to GitHub, and hands the keys only to the script above.
  def test_the_workflow_only_reads
    workflow = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/app-store-preview.yml")))
    assert_equal({ "contents" => "read", "actions" => "read" }, workflow["permissions"])
    job = workflow["jobs"].values.tap { |jobs| assert_equal 1, jobs.length }.first
    assert_nil job["permissions"]
    assert_match(/\Aubuntu/, job["runs-on"])
    with_keys = job["steps"].select { |step| step.to_s.include?("secrets.") }
    assert_equal ["ruby scripts/app-store-preview.rb"], with_keys.map { |step| step["run"][/\A\S+ \S+/] }
    refute_match(/&&|;|\n./, with_keys.first["run"])
    assert_equal %w[actions/checkout actions/upload-artifact ruby/setup-ruby], job["steps"].filter_map { |step| step["uses"]&.split("@")&.first }.sort
  end
end
