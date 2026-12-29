#!/usr/bin/env ruby
# frozen_string_literal: true

# Shows what the listing and screenshots would change on each platform's App Store page. It only reads.
#
#   ruby scripts/app-store-preview.rb --pictures DIR --commit SHA --output DIR
#
# DIR/ios and DIR/mac are the folders store-frames/release-pictures.mjs makes. Writes preview.md and both sides of any
# picture that differs. Ends 0 when everything was read, whether or not it differs, and 1 when something could not be.
# Credentials come from ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_BASE64; App Review's from the names in lib/app_store_preview.rb.

require "optparse"
require_relative "lib/app_store_preview"

options = {}
OptionParser.new do |opts|
  opts.on("--pictures DIR") { |value| options[:pictures] = value }
  opts.on("--commit SHA") { |value| options[:commit] = value }
  opts.on("--output DIR") { |value| options[:out] = value }
end.parse!
%i[pictures commit out].each { |name| abort "Missing --#{name == :out ? 'output' : name}" unless options[name] }

client = AppStorePreview::ReadOnlyClient.new(key_id: ENV.fetch("ASC_KEY_ID"), issuer_id: ENV.fetch("ASC_ISSUER_ID"),
                                             private_key_pem: Base64.decode64(ENV.fetch("ASC_KEY_BASE64")))
listing = JSON.parse(File.read(File.expand_path("../distribution/app-store/listing.json", __dir__)))
exit(AppStorePreview.run(client: client, listing: listing, **options) ? 0 : 1)
