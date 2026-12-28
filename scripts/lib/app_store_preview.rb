# frozen_string_literal: true

require "cgi"
require "fileutils"
require_relative "app_store_listing"

# Compares distribution/app-store/listing.json and its screenshots with what App Store Connect holds, and shows each
# difference with both sides (.github/workflows/app-store-preview.yml). It changes nothing: its client refuses every
# request that isn't a read.
#
# It compares the way apple-distribution-kit's listing.ts does (planListing), because that is what will send the listing
# (#576): the same version, the same fields, and the same idea of what is a difference.
#
# The page it writes is public, so it never holds a value of an App Review detail, from either side: Apple's notes and
# contacts are typed by hand, and could hold a password.
module AppStorePreview
  VERSION_FIELDS = %w[description keywords promotionalText supportUrl marketingUrl].freeze
  APP_FIELDS = %w[name subtitle privacyPolicyUrl].freeze
  SECRETS = { "demoAccountName" => "SPOONJOY_REVIEW_DEMO_USERNAME", "demoAccountPassword" => "SPOONJOY_REVIEW_DEMO_PASSWORD",
              "contactPhone" => "APP_REVIEW_CONTACT_PHONE" }.freeze
  EDITABLE = %w[PREPARE_FOR_SUBMISSION READY_FOR_REVIEW DEVELOPER_REJECTED REJECTED METADATA_REJECTED INVALID_BINARY].freeze
  NAMES = { "IOS" => "iPhone and iPad", "MAC_OS" => "Mac" }.freeze

  # App Store Connect, for reading only. Every request and upload of the client it extends goes through these two methods.
  class ReadOnlyClient < AppStoreListing::Client
    WAITS = [5, 20].freeze

    def upload(*)
      raise AppStoreListing::Error, "The preview only reads, so it refuses to upload."
    end

    private

    def request(klass, path, **options)
      raise AppStoreListing::Error, "The preview only reads, so it refuses to #{klass::METHOD} #{path}." unless klass == Net::HTTP::Get

      waits = WAITS.dup
      begin
        super
      rescue AppStoreListing::Unavailable
        raise if waits.empty?

        sleep waits.shift
        retry
      rescue JSON::ParserError, IOError, SystemCallError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError => e
        # Only the kind of trouble: a broken answer's message quotes the answer.
        raise AppStoreListing::Error, "GET #{path} could not be read (#{e.class})"
      end
    end
  end

  # One difference. apple and ours are the two sides, or nil for one that is only named.
  Difference = Struct.new(:what, :apple, :ours, keyword_init: true)
  # against: the version compared with. holds: why apple-distribution-kit wouldn't send the listing now. unread: why the comparison isn't whole.
  Result = Struct.new(:platform, :against, :differences, :holds, :notes, :unread, keyword_init: true)

  # One platform's comparison. pictures is the folder that holds a folder for each set. out gets the pictures that differ.
  class Comparison
    def initialize(client:, listing:, platform:, pictures:, out:, env: ENV)
      @client = client
      @platform = platform
      @listing = AppStoreListing.for_platform(listing, platform)
      @pictures = pictures
      @out = out
      @env = env
      @result = Result.new(platform: platform, differences: [], holds: [], notes: [], unread: [])
    end

    # Always a result, with what was found before anything went wrong.
    def run
      compare_all
      @result
    rescue StandardError => e
      @result.unread << AppStorePreview.reason(e)
      @result
    end

    private

    def compare_all
      @app = @client.get("/v1/apps", "filter[bundleId]" => @listing.fetch("bundleId"))["data"].first
      raise AppStoreListing::Error, "No App Store Connect app has bundle ID #{@listing['bundleId']}" unless @app

      version = newest_version
      @result.against = "#{version.dig('attributes', 'versionString')} (#{state(version)})"
      words = @client.get_all("/v1/appStoreVersions/#{version['id']}/appStoreVersionLocalizations")
      compare_words(words, VERSION_FIELDS)
      compare("Copyright", version.dig("attributes", "copyright"), @listing.dig("version", "copyright"))
      compare_review(version["id"])
      compare_shared if AppStoreListing.app_level?(@listing)
      compare_pictures(words.find { |row| row.dig("attributes", "locale") == @app.dig("attributes", "primaryLocale") })
    end

    def state(version)
      version.dig("attributes", "appStoreState") || version.dig("attributes", "appVersionState")
    end

    # The version the next release would start from: one open for editing, or else the newest Apple has.
    def newest_version
      versions = @client.get_all("/v1/apps/#{@app['id']}/appStoreVersions", "filter[platform]" => @platform)
      raise AppStoreListing::Error, "The app has no #{NAMES.fetch(@platform)} version to compare with" if versions.empty?

      versions.find { |version| EDITABLE.include?(state(version)) } ||
        versions.max_by { |version| Gem::Version.new(version.dig("attributes", "versionString")) }
    end

    # Apple trims the words it keeps, so space around them is no difference. A field the listing leaves out isn't sent.
    def compare(what, apple, ours)
      ours = ours.join("\n") if ours.is_a?(Array)
      return if ours.nil? || plain(apple) == plain(ours)

      @result.differences << Difference.new(what: what, apple: apple.nil? ? "" : apple.to_s, ours: ours.to_s)
    end

    def plain(value)
      value.is_a?(String) ? value.strip : value
    end

    def compare_words(rows, fields)
      @listing.fetch("localizations").each do |language, words|
        row = rows.find { |candidate| candidate.dig("attributes", "locale") == language }
        if row
          fields.each { |field| compare("#{language} #{field}", row.dig("attributes", field), words[field]) }
        else
          @result.holds << "The listing has #{language} and Apple's page doesn't."
        end
      end
      extra = rows.map { |row| row.dig("attributes", "locale") } - @listing.fetch("localizations").keys
      @result.notes << "Apple also has #{extra.join(', ')}, which the listing leaves alone." if extra.any?
    end

    def compare_review(version_id)
      held = @client.get("/v1/appStoreVersions/#{version_id}/appStoreReviewDetail")["data"]&.fetch("attributes", nil) || {}
      wanted = @listing.fetch("review").slice(*AppStoreListing::REVIEW_FIELDS).compact
      SECRETS.each { |field, name| wanted[field] = @env[name].strip unless @env[name].to_s.strip.empty? }
      password = wanted.delete("demoAccountPassword")
      wanted.each do |field, value|
        value = value.join("\n") if value.is_a?(Array)
        @result.differences << Difference.new(what: "App Review #{field}") if plain(held[field]) != plain(value)
      end
      @result.notes << "The demo account's password isn't compared, because Apple never shows it back." if password
      missing = SECRETS.keys.reject { |field| wanted.key?(field) || (field == "demoAccountPassword" && password) }
      @result.notes << "No secret here for App Review #{missing.join(', ')}, so it isn't compared." if missing.any?
    end

    # What both platforms share. Only the iPhone's listing sends it.
    def compare_shared
      compare("Content rights", @app.dig("attributes", "contentRightsDeclaration"), @listing["contentRightsDeclaration"])
      info, locked = app_information
      before = @result.differences.length
      compare_words(@client.get_all("/v1/appInfos/#{info}/appInfoLocalizations"), APP_FIELDS)
      @listing.fetch("categories").each do |which, wanted|
        compare("#{which.capitalize} category", @client.get("/v1/appInfos/#{info}/#{which}Category")["data"]&.fetch("id"), wanted)
      end
      rating = @client.get("/v1/appInfos/#{info}/ageRatingDeclaration").dig("data", "attributes")
      @listing.fetch("ageRating").each { |question, answer| compare("Age rating #{question}", rating[question], answer) }
      return if !locked || @result.differences.length == before

      @result.holds << "Apple can't take a change to the name, subtitle, privacy link, categories or age rating while a version of the app is with App Review."
    end

    # The app information a change would go to, and whether Apple has locked it. With only a live one, the next version opens another.
    def app_information
      order = lambda do |info|
        now = info.dig("attributes", "state")
        EDITABLE.include?(now) ? 0 : (now == "READY_FOR_DISTRIBUTION" ? 2 : 1)
      end
      info = @client.get_all("/v1/apps/#{@app['id']}/appInfos").reject { |row| row.dig("attributes", "state") == "REPLACED_WITH_NEW_INFO" }.min_by(&order)
      raise AppStoreListing::Error, "App Store Connect returned no app information" unless info

      [info["id"], order.call(info) == 1]
    end

    def compare_pictures(words)
      raise AppStoreListing::Error, "Apple's page has no words in the app's main language, which hold its screenshots" unless words

      sets = @client.get_all("/v1/appStoreVersionLocalizations/#{words['id']}/appScreenshotSets").to_h { |set| [set.dig("attributes", "screenshotDisplayType"), set["id"]] }
      return @result.unread << "Our screenshots could not be made, so no picture was compared. The run's earlier steps say why." unless Dir.exist?(@pictures)

      sent = @listing.fetch("screenshots").filter_map { |folder, spec| spec["displayType"] if compare_set(folder, spec, sets[spec["displayType"]]) }
      sets.except(*sent).each do |type, id|
        @result.notes << "#{type}: Apple has pictures and we have none to send, so they stay."
        @result.holds << "Apple's #{type} set has unfinished pictures, and we have none to put in their place." if shots(id).any? { |shot| delivery(shot) != "COMPLETE" }
      end
    end

    def shots(set_id)
      @client.get_all("/v1/appScreenshotSets/#{set_id}/appScreenshots").map { |shot| shot["attributes"] }
    end

    def delivery(shot)
      shot.dig("assetDeliveryState", "state")
    end

    # Whether we have pictures for the set.
    def compare_set(folder, spec, set_id)
      ours = Dir.glob(File.join(@pictures, folder, "*.png")).sort
      if ours.empty?
        @result.notes << "#{folder}: there are no photographs for our pictures."
        return false
      end

      sums = ours.map { |path| Digest::MD5.file(path).hexdigest }
      problems = AppStoreListing.validate_screenshots({ "screenshots" => { folder => spec } }, @pictures)
      problems << "#{folder} has the same picture twice" if sums.uniq.length < sums.length
      @result.holds.concat(problems)
      held = set_id ? shots(set_id) : []
      theirs = held.map { |shot| shot["sourceFileChecksum"] }
      if theirs == sums && held.none? { |shot| delivery(shot) == "FAILED" }
        @result.notes << "#{folder}: Apple has our pictures and is still working on them." if held.any? { |shot| delivery(shot) != "COMPLETE" }
        return true
      end

      sides = [[held.map { |shot| "#{shot['fileName']}#{' (Apple could not use it)' if delivery(shot) == 'FAILED'}" }, theirs], [ours.map { |path| File.basename(path) }, sums]]
      apple, wanted = sides.map { |names, checksums| names.zip(checksums).map.with_index(1) { |(name, sum), place| "#{place}. #{name} #{sum.to_s[0, 8]}" }.join("\n") }
      @result.differences << Difference.new(what: "Pictures #{folder} (#{spec['displayType']})", apple: apple, ours: wanted)
      keep_pictures(folder, ours, sums, held)
      true
    end

    # Both sides of the pictures that only one side has, for a person to look at.
    def keep_pictures(folder, ours, sums, held)
      place = ->(side) { File.join(@out, "pictures", @platform, folder, side).tap { |dir| FileUtils.mkdir_p(dir) } }
      theirs = held.map { |shot| shot["sourceFileChecksum"] }
      ours.zip(sums).each { |path, sum| FileUtils.cp(path, place.call("ours")) unless theirs.include?(sum) }
      held.each.with_index(1) do |shot, number|
        next if sums.include?(shot["sourceFileChecksum"]) || shot.dig("imageAsset", "templateUrl").nil?

        bytes = AppStorePreview.picture(shot["imageAsset"])
        next @result.notes << "#{folder}: Apple's picture #{number} could not be downloaded to look at." unless bytes

        File.binwrite(File.join(place.call("apple"), format("%02d-apple.png", number)), bytes)
      end
    end
  end

  # Why something could not be read, for a public page: never the rest of an answer, which could quote what Apple holds.
  def self.reason(error)
    return error.message[/\A.*? answered HTTP \d+/m] || error.message if error.is_a?(AppStoreListing::Error)

    "#{error.class} at line #{error.backtrace_locations&.find { |place| place.path == __FILE__ }&.lineno || '?'} of #{File.basename(__FILE__)}"
  end

  # Apple's copy of a picture, from its public image server, without our key; nil when it can't be had.
  def self.picture(asset)
    uri = URI(asset["templateUrl"].sub("{w}", asset["width"].to_s).sub("{h}", asset["height"].to_s).sub("{f}", "png"))
    return unless uri.is_a?(URI::HTTPS)

    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 60) { |http| http.request(Net::HTTP::Get.new(uri)) }
    response.body if response.is_a?(Net::HTTPSuccess)
  rescue SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError, Net::HTTPBadResponse, URI::Error
    nil
  end

  # The page for the run's summary. Every value from Apple or the listing is escaped.
  def self.page(results, commit:)
    lines = ["# What the listing would change on the App Store", "", "Our side is `listing.json` and the screenshots of #{commit}. Nothing was changed. " \
             "What's New isn't compared, because each version gets its own. Nor are price, availability and the header art. Apple-distribution-kit won't send two pictures that only look alike, and that isn't checked here.", ""]
    results.each do |result|
      lines << "## #{NAMES.fetch(result.platform)}" << ""
      lines << "Compared with Apple's #{result.against}." << "" if result.against
      result.unread.each { |reason| lines << "**Not all compared.** #{CGI.escapeHTML(reason)}" << "" }
      result.holds.each { |reason| lines << "**Apple-distribution-kit wouldn't send the listing now.** #{CGI.escapeHTML(reason)}" << "" }
      lines << "Nothing differs." << "" if [result.differences, result.unread, result.holds].all?(&:empty?)
      result.differences.each do |difference|
        lines << "**#{CGI.escapeHTML(difference.what)}**" << ""
        lines << (difference.ours ? sides(difference) : "Differs. Its value isn't shown, because this page is public.") << ""
      end
      result.notes.each { |note| lines << "- #{CGI.escapeHTML(note)}" }
      lines << ""
    end
    lines.join("\n")
  end

  # One line of HTML, because a blank line would end the table.
  def self.sides(difference)
    cells = [difference.apple, difference.ours].map { |text| "<td valign=\"top\">#{text.empty? ? '<i>nothing</i>' : CGI.escapeHTML(text).gsub(/\r?\n/, '<br>')}</td>" }
    "<table><tr><th>Apple has</th><th>The listing has</th></tr><tr>#{cells.join}</tr></table>"
  end

  # Writes preview.md and the pictures that differ into out. True when everything was read, whether or not it differs.
  def self.run(client:, listing:, pictures:, out:, commit:, env: ENV, log: $stdout)
    FileUtils.mkdir_p(out)
    results = NAMES.keys.map do |platform|
      Comparison.new(client: client, listing: listing, platform: platform, pictures: File.join(pictures, Changelog::STORE_PLATFORMS.fetch(platform)), out: out, env: env).run
    end
    File.write(File.join(out, "preview.md"), page(results, commit: commit))
    results.each do |result|
      log.puts "#{NAMES.fetch(result.platform)}: compared with #{result.against || 'nothing'}, #{result.differences.length} difference(s)"
      result.differences.each { |difference| log.puts "- #{difference.what}" }
      result.holds.each { |reason| log.puts "::warning::#{NAMES.fetch(result.platform)}: apple-distribution-kit wouldn't send the listing now. #{reason}" }
      result.unread.each { |reason| log.puts "::error::#{NAMES.fetch(result.platform)}: #{reason}" }
    end
    results.all? { |result| result.unread.empty? }
  end
end
