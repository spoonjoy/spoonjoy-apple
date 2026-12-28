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
      raise found if found.is_a?(Exception)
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
      names.each { |name| File.binwrite(File.join(@dir, "pictures", folder, name), @png[name] = png(name)) }
    end
    @apple = Apple.new(same_as_ours)
    @client = AppStorePreview::ReadOnlyClient.new(key_id: "K", issuer_id: "I", private_key_pem: OpenSSL::PKey::EC.generate("prime256v1").to_pem)
    @client.define_singleton_method(:sleep) { |_| nil }
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  # An opaque 10x20 PNG, as far as its header goes, different for each name.
  def png(name, color: 2)
    chunk = ->(type, data) { [data.bytesize].pack("N") + type + data + [0].pack("N") }
    "\x89PNG\r\n\x1A\n".b + chunk.call("IHDR", [10, 20, 8, color, 0, 0, 0].pack("NNC5")) + chunk.call("tEXt", name) + chunk.call("IDAT", "") + chunk.call("IEND", "")
  end

  def listing
    { "bundleId" => "app.example", "platform" => "IOS", "version" => { "versionString" => "1.0", "copyright" => "2026 A" },
      "categories" => { "primary" => "FOOD_AND_DRINK", "secondary" => "LIFESTYLE" }, "contentRightsDeclaration" => "NONE", "ageRating" => { "gambling" => false },
      "review" => { "contactEmail" => "ours@app.example", "demoAccountRequired" => true, "notes" => "our-note" },
      "localizations" => { "en-US" => { "name" => "App", "subtitle" => "Cook", "privacyPolicyUrl" => "https://app.example/p",
                                        "description" => "Cook from it.\n\nHands free.", "keywords" => "cook", "promotionalText" => "New", "supportUrl" => "https://app.example/s",
                                        "marketingUrl" => "https://app.example" } },
      "screenshots" => { "phone" => { "displayType" => "PHONE", "sizes" => [[10, 20]] } },
      "mac" => { "localizations" => { "en-US" => { "keywords" => "desk" } }, "screenshots" => { "desk" => { "displayType" => "DESKTOP", "sizes" => [[10, 20]] } } } }
  end

  def row(id, attributes) = { "id" => id, "attributes" => attributes }

  def shot(name, body, state: "COMPLETE")
    row(name, "fileName" => name, "sourceFileChecksum" => Digest::MD5.hexdigest(body), "assetDeliveryState" => { "state" => state },
              "imageAsset" => { "templateUrl" => "https://images.example/#{name}/{w}x{h}bb.{f}", "width" => 10, "height" => 20 })
  end

  # App Store Connect holding exactly what the listing says, with a live version and, on the iPhone, one in review.
  def same_as_ours
    review = { "contactEmail" => "ours@app.example", "contactPhone" => "+15550100", "demoAccountName" => "demo-user", "demoAccountRequired" => true, "notes" => "our-note" }
    words = { "locale" => "en-US", "description" => "Cook from it.\n\nHands free.\n", "promotionalText" => "New",
              "supportUrl" => "https://app.example/s", "marketingUrl" => "https://app.example" }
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
  def preview(env: ENVIRONMENT)
    apple = @apple
    log = StringIO.new
    start = Net::HTTP.method(:start)
    Net::HTTP.define_singleton_method(:start) { |*_args, **_options, &block| block.call(apple) }
    whole = AppStorePreview.run(client: @client, listing: listing, pictures: File.join(@dir, "pictures"), out: @out, commit: "abc", env: env, log: log)
    [whole, File.read(File.join(@out, "preview.md")), log.string]
  ensure
    Net::HTTP.define_singleton_method(:start, start)
  end

  def differ_everywhere
    @apple.table["/v1/apps"].first["attributes"]["contentRightsDeclaration"] = "SOME"
    @apple.table["/v1/appInfos/info/appInfoLocalizations"].first["attributes"].merge!("name" => "Old App", "subtitle" => "Old", "privacyPolicyUrl" => "https://old.example/p")
    @apple.table["/v1/appInfos/info/primaryCategory"] = { "id" => "GAMES" }
    @apple.table["/v1/appInfos/info/secondaryCategory"] = '{"data":null}'
    @apple.table["/v1/appInfos/info/ageRatingDeclaration"]["attributes"]["gambling"] = nil
    %w[IOS MAC_OS].each { |platform| @apple.table["/v1/apps/app/appStoreVersions#{platform}"].each { |version| version["attributes"]["copyright"] = "1999" } }
    %w[i10 m1].each do |id|
      @apple.table["/v1/appStoreVersions/#{id}/appStoreVersionLocalizations"].first["attributes"].merge!("description" => "Typed by hand.\n\n<b>Bold</b>", "keywords" => nil,
                                                                                                                    "promotionalText" => "Old", "supportUrl" => "https://old.example/s", "marketingUrl" => "")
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
    assert_equal 2, page.scan("password isn&#39;t compared, because Apple never shows it back").length
    assert_match(/iPhone and iPad: compared with 1.10 \(IN_REVIEW\), 0 difference/, log)
  end

  def test_a_version_open_for_editing_is_the_one_the_next_release_starts_from
    %w[PREPARE_FOR_SUBMISSION READY_FOR_REVIEW DEVELOPER_REJECTED REJECTED METADATA_REJECTED INVALID_BINARY].each do |state|
      @apple.table["/v1/apps/app/appStoreVersionsIOS"].first["attributes"]["appStoreState"] = state
      assert_includes preview[1], "Apple's 1.9 (#{state})"
    end
  end

  def test_every_difference_shows_both_sides_and_still_ends_green
    differ_everywhere
    whole, page, = preview
    assert whole, "a difference is not a failure"
    iphone, mac = page.split("## Mac")
    [iphone, mac].each { |part| assert_includes part, "<td valign=\"top\">Typed by hand.<br><br>&lt;b&gt;Bold&lt;/b&gt;</td><td valign=\"top\">Cook from it.<br><br>Hands free.</td>" }
    assert_includes iphone, "<td valign=\"top\"><i>nothing</i></td><td valign=\"top\">cook</td>"
    assert_includes iphone, "<td valign=\"top\">GAMES</td><td valign=\"top\">FOOD_AND_DRINK</td>"
    words = %w[description keywords promotionalText supportUrl marketingUrl].map { |field| "en-US #{field}" } + ["Copyright"]
    review = %w[contactEmail demoAccountName contactPhone notes].map { |field| "App Review #{field}" }
    shared = ["Content rights", "en-US name", "en-US subtitle", "en-US privacyPolicyUrl", "Primary category", "Secondary category", "Age rating gambling"]
    named = ->(part) { part.scan(/^\*\*(.+)\*\*$/).flatten.sort }
    assert_equal (words + review + shared + ["Pictures phone (PHONE)"]).sort, named.call(iphone)
    assert_equal (words + review + ["Pictures desk (DESKTOP)"]).sort, named.call(mac), "only the iPhone sends what both share"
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

  # Apple's answer can quote what somebody typed there, so a broken one is never shown.
  def test_a_broken_answer_or_a_dropped_connection_ends_red_keeps_the_rest_and_quotes_nothing
    @apple.table["/v1/appStoreVersions/i10/appStoreVersionLocalizations"].first["attributes"]["keywords"] = "old"
    ['{"data":{"attributes":{"notes":"their-secret-note", oops', EOFError.new("their-secret-note")].each do |trouble|
      @apple.table["/v1/appStoreVersions/i10/appStoreReviewDetail"] = trouble
      whole, page, log = preview
      refute whole
      assert_includes page, "Apple's 1.10 (IN_REVIEW)"
      assert_includes page, "**en-US keywords**"
      assert_includes log, "GET /v1/appStoreVersions/i10/appStoreReviewDetail could not be read"
      assert_includes page.split("## Mac").last, "Nothing differs."
      refute_includes page + log, "their-secret-note"
    end
  end

  def test_a_picture_that_cannot_be_downloaded_is_only_said
    differ_everywhere
    @apple.table["/09-hand.png/10x20bb.png"] = EOFError.new
    whole, page, = preview
    assert whole
    assert_includes page, "phone: Apple&#39;s picture 1 could not be downloaded to look at."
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
    assert_includes page, "PHONE: Apple has pictures and we have none to send, so they stay."
  end

  # What would make apple-distribution-kit hold the version. Nothing may read as "nothing differs", and nothing failed.
  def assert_waits(reason)
    whole, page, log = preview
    iphone = page.split("## Mac").first
    assert whole
    assert_includes iphone, "**Apple-distribution-kit wouldn't send the listing now.** #{CGI.escapeHTML(reason)}"
    refute_includes iphone, "Nothing differs."
    assert_includes log, "::warning::iPhone and iPad: apple-distribution-kit wouldn't send the listing now. #{reason}"
  end

  LOCKED = "Apple can't take a change to the name, subtitle, privacy link, categories or age rating while a version of the app is with App Review."

  def test_a_shared_change_waits_while_either_platforms_version_is_with_app_review
    @apple.table["/v1/appInfos/info/primaryCategory"] = { "id" => "GAMES" }
    assert_waits LOCKED
  end

  def test_a_shared_change_waits_for_nothing_when_every_version_is_live
    @apple.table["/v1/appInfos/info/primaryCategory"] = { "id" => "GAMES" }
    @apple.table["/v1/apps/app/appInfos"] = [row("info", "state" => "READY_FOR_DISTRIBUTION")]
    _, page, log = preview
    assert_includes page, "**Primary category**"
    refute_includes page + log, "with App Review"
    refute_includes page, "wouldn't send the listing now"
  end

  def test_a_language_apple_lacks_would_hold_a_release
    %w[i10 m1].each { |id| @apple.table["/v1/appStoreVersions/#{id}/appStoreVersionLocalizations"].first["attributes"]["locale"] = "fr-FR" }
    @apple.table["/v1/apps"].first["attributes"]["primaryLocale"] = "fr-FR"
    assert_waits "The listing has en-US and Apple's page doesn't."
  end

  def test_unfinished_pictures_in_a_set_we_do_not_send_would_hold_a_release
    @apple.table["/v1/appStoreVersionLocalizations/li10/appScreenshotSets"] << row("old", "screenshotDisplayType" => "OLD")
    @apple.table["/v1/appScreenshotSets/old/appScreenshots"] = [shot("01-o.png", "o", state: "AWAITING_UPLOAD")]
    assert_waits "Apple's OLD set has unfinished pictures, and we have none to put in their place."
  end

  def test_pictures_apple_would_refuse_would_hold_a_release
    path = File.join(@dir, "pictures/ios/phone/02-b.png")
    { png("clear", color: 6) => "phone/02-b.png has transparency; App Store screenshots must not", @png["01-a.png"] => "phone has the same picture twice" }.each do |body, reason|
      File.binwrite(path, body)
      assert_waits reason
    end
  end

  def test_our_own_pictures_still_being_processed_are_no_difference_until_apple_fails_one
    shots = @apple.table["/v1/appScreenshotSets/si10/appScreenshots"]
    shots.last["attributes"]["assetDeliveryState"]["state"] = "UPLOAD_COMPLETE"
    _, page, = preview
    assert_includes page, "phone: Apple has our pictures and is still working on them."
    refute_includes page, "Pictures phone"
    shots.last["attributes"]["assetDeliveryState"]["state"] = "FAILED"
    assert_includes preview[1], "Pictures phone (PHONE)"
  end

  def test_pictures_in_another_order_are_a_difference
    @apple.table["/v1/appScreenshotSets/si10/appScreenshots"].reverse!
    assert_includes preview[1], "Pictures phone (PHONE)"
  end

  def test_a_secret_this_run_does_not_have_is_said
    assert_includes preview(env: ENVIRONMENT.except("APP_REVIEW_CONTACT_PHONE"))[1], "No secret here for App Review contactPhone"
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
