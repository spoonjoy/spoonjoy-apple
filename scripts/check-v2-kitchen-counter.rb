#!/usr/bin/env ruby
# frozen_string_literal: true

# Checks that docs/source/spoonjoy-v2-kitchen-counter.json matches the kitchen counter contract on spoonjoy-v2's main
# branch (test/fixtures/native-contracts/kitchen-counter.json). The web runs that file through its kitchen page and
# KitchenCounterContractTests runs this copy through the app's own kitchen layout, so a stale copy would let the two
# drift: a scenario the web adds is news to bring over, and its test fails until the app runs it too.
#
# CI and people use scripts/v2-copies.rb, which runs this for the commit named in docs/source/spoonjoy-v2-commit.txt and
# keeps the two together. By itself:
#
#   ruby scripts/check-v2-kitchen-counter.rb            # fail if the copy differs from v2 main
#   ruby scripts/check-v2-kitchen-counter.rb --update   # replace the copy with v2 main's
#   ruby scripts/check-v2-kitchen-counter.rb --source ~/Projects/spoonjoy-v2/test/fixtures/native-contracts/kitchen-counter.json
#
# --ref picks another v2 branch, tag or commit. --source reads a local file instead of GitHub.

require "optparse"

require_relative "lib/v2_file"

ROOT = File.expand_path("..", __dir__)
LOCAL = File.join(ROOT, "docs/source/spoonjoy-v2-kitchen-counter.json")
REMOTE = "https://raw.githubusercontent.com/spoonjoy/spoonjoy-v2/%<ref>s/test/fixtures/native-contracts/kitchen-counter.json"

options = { ref: "main", update: false, source: nil }
OptionParser.new do |parser|
  parser.on("--update", "Write v2's contract into the local copy") { options[:update] = true }
  parser.on("--ref REF", "spoonjoy-v2 branch, tag or commit to compare against (default: main)") { |ref| options[:ref] = ref }
  parser.on("--source FILE", "Read the contract from a local file instead of GitHub") { |file| options[:source] = File.expand_path(file) }
end.parse!

remote = options[:source] ? File.read(options[:source], encoding: "UTF-8") : V2File.fetch(format(REMOTE, ref: options[:ref]))
source_label = options[:source] || "spoonjoy-v2 #{options[:ref]}"

if options[:update]
  File.write(LOCAL, remote)
  puts "Updated #{LOCAL} from #{source_label}."
  exit 0
end

if File.exist?(LOCAL) && File.read(LOCAL, encoding: "UTF-8") == remote
  puts "The spoonjoy-v2 kitchen counter contract matches #{source_label}."
  exit 0
end

warn "docs/source/spoonjoy-v2-kitchen-counter.json differs from #{source_label}."
# Exit 3 says it differs; a script that breaks exits 1.
exit 3
