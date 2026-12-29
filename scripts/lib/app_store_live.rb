# frozen_string_literal: true

require "base64"
require "json"
require_relative "app_store_listing"

# Asks App Store Connect which build of a platform is live on the App Store.
class AppStoreLive
  LISTING = File.expand_path("../../distribution/app-store/listing.json", __dir__)

  # A client with the key in ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_BASE64.
  def self.from_env(env = ENV)
    missing = %w[ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_BASE64].select { |name| env[name].to_s.empty? }
    raise AppStoreListing::Error, "Missing #{missing.join(', ')}" if missing.any?

    client = AppStoreListing::Client.new(key_id: env.fetch("ASC_KEY_ID"), issuer_id: env.fetch("ASC_ISSUER_ID"),
                                         private_key_pem: Base64.strict_decode64(env.fetch("ASC_KEY_BASE64").strip))
    new(client, JSON.parse(File.read(LISTING, encoding: "UTF-8")).fetch("bundleId"))
  end

  def initialize(client, bundle_id)
    @client = client
    @bundle_id = bundle_id
  end

  def app_id
    @app_id ||= @client.get("/v1/apps", "filter[bundleId]" => @bundle_id)["data"].first&.fetch("id") ||
                raise(AppStoreListing::Error, "No app with bundle id #{@bundle_id} in App Store Connect")
  end

  # platform is App Store Connect's name for it: IOS or MAC_OS.
  def live(platform)
    (@live ||= {})[platform] ||= @client.get("/v1/apps/#{app_id}/appStoreVersions", "filter[platform]" => platform,
                                             "filter[appStoreState]" => "READY_FOR_SALE", "include" => "build", "limit" => 1)
  end

  # The live build's number as a string, or nil when nothing is live.
  def live_build(platform)
    Array(live(platform)["included"]).find { |item| item["type"] == "builds" }&.dig("attributes", "version")
  end
end
