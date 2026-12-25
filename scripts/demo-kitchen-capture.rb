#!/usr/bin/env ruby
# frozen_string_literal: true

# Puts the App Review demo kitchen into the files a capture has just written, in place of its small fixture kitchen.
# Usage: scripts/demo-kitchen-capture.rb <native-app-state.json> <native-sync-store.json> <account id>

require_relative "lib/demo_kitchen_capture"

app_state, sync_store, account_id = ARGV
abort "usage: scripts/demo-kitchen-capture.rb <app state> <sync store> <account id>" unless account_id

listing = File.expand_path("../distribution/app-store", __dir__)
kitchen = DemoKitchenCapture.new(JSON.parse(File.read(File.join(listing, "review-demo-kitchen.json"))),
                                 covers: File.join(listing, "review-demo-covers"), account_id: account_id)
{ app_state => :app_state, sync_store => :sync_store }.each do |path, part|
  File.write(path, "#{JSON.pretty_generate(kitchen.public_send(part, JSON.parse(File.read(path))))}\n")
end
