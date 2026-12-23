# frozen_string_literal: true

require_relative "app_store_listing"

# Reads a version's release state and age rating. It only reads: the App Store workflow (app-store.yml) is the one
# way a version is sent and released.
module AppStoreRelease
  class Runner
    def initialize(client, bundle_id:, platform:, version_string:, log: $stdout)
      @client = client
      @bundle_id = bundle_id
      @platform = platform
      @version_string = version_string
      @log = log
    end

    def app_id
      @app_id ||= begin
        apps = @client.get("/v1/apps", "filter[bundleId]" => @bundle_id)["data"]
        raise AppStoreListing::Error, "No App Store Connect app has bundle ID #{@bundle_id}" if apps.empty?

        apps.first["id"]
      end
    end

    def version
      data = @client.get("/v1/apps/#{app_id}/appStoreVersions",
                         "filter[platform]" => @platform, "filter[versionString]" => @version_string)["data"]
      return nil if data.empty?

      v = data.first
      { "id" => v["id"], "state" => v.dig("attributes", "appStoreState") || v.dig("attributes", "appVersionState"),
        "releaseType" => v.dig("attributes", "releaseType") }
    end

    def age_ratings
      @client.get("/v1/apps/#{app_id}/appInfos")["data"].map do |info|
        "#{info.dig('attributes', 'state') || info.dig('attributes', 'appStoreState')}: #{info.dig('attributes', 'appStoreAgeRating').inspect}"
      end
    end

    def report(v)
      @log.puts "#{@platform} #{@version_string}: state #{v['state']}, release #{v['releaseType']}"
      age_ratings.each { |line| @log.puts "Age rating (app info #{line})" }
    end

    # Prints the version's state, release type and age rating.
    def status
      report(version || raise(AppStoreListing::Error, "No #{@platform} version #{@version_string} in App Store Connect"))
    end
  end
end
