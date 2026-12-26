#!/usr/bin/env ruby
# frozen_string_literal: true

# Prints which days Apple's "App Crashes" report covers and which columns it has (scripts/lib/app_crashes_report.rb).
#   ruby scripts/app-crashes-report.rb
# Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_BASE64. It only reads.
require "base64"
require "json"
require_relative "lib/app_crashes_report"

%w[ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_BASE64].each { |name| abort "Missing #{name}" if ENV[name].to_s.empty? }
listing = JSON.parse(File.read(File.expand_path("../distribution/app-store/listing.json", __dir__)))
asc = AppStoreListing::Client.new(
  key_id: ENV.fetch("ASC_KEY_ID"), issuer_id: ENV.fetch("ASC_ISSUER_ID"),
  private_key_pem: Base64.strict_decode64(ENV.fetch("ASC_KEY_BASE64").strip)
)
begin
  app = asc.get("/v1/apps", "filter[bundleId]" => listing.fetch("bundleId"))["data"].first
  abort "No App Store Connect app has bundle ID #{listing.fetch('bundleId')}" unless app
  puts AppCrashesReport.new(asc, app_id: app["id"]).outline
rescue AppStoreListing::Error => e
  abort e.message
rescue StandardError => e
  # Its message could repeat a signed address or a line of the report, and this log is public.
  abort "Could not read the report (#{e.class})"
end
