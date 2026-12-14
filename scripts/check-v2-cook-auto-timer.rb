#!/usr/bin/env ruby
# frozen_string_literal: true

# Checks that docs/source/spoonjoy-v2-cook-auto-timer.json matches the cook auto-timer contract on spoonjoy-v2's main
# branch (test/fixtures/native-contracts/cook-auto-timer.json). The web plays that file through its cook controllers and
# CookAutoTimerContractTests plays this copy through the app's own cook code, so a stale copy would let the two drift:
# a scenario the web adds fails here until the app plays it too.
#
#   ruby scripts/check-v2-cook-auto-timer.rb            # fail if the copy differs from v2 main
#   ruby scripts/check-v2-cook-auto-timer.rb --update   # replace the copy with v2 main's
#   ruby scripts/check-v2-cook-auto-timer.rb --source ~/Projects/spoonjoy-v2/test/fixtures/native-contracts/cook-auto-timer.json
#
# --ref picks another v2 branch, tag or commit. --source reads a local file instead of GitHub.

require "net/http"
require "optparse"
require "uri"

ROOT = File.expand_path("..", __dir__)
LOCAL = File.join(ROOT, "docs/source/spoonjoy-v2-cook-auto-timer.json")
REMOTE = "https://raw.githubusercontent.com/spoonjoy/spoonjoy-v2/%<ref>s/test/fixtures/native-contracts/cook-auto-timer.json"

options = { ref: "main", update: false, source: nil }
OptionParser.new do |parser|
  parser.on("--update", "Write v2's contract into the local copy") { options[:update] = true }
  parser.on("--ref REF", "spoonjoy-v2 branch, tag or commit to compare against (default: main)") { |ref| options[:ref] = ref }
  parser.on("--source FILE", "Read the contract from a local file instead of GitHub") { |file| options[:source] = File.expand_path(file) }
end.parse!

def fetch(url, attempts: 3)
  uri = URI(url)
  attempts.times do |attempt|
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 30) do |http|
      http.get(uri.request_uri, "User-Agent" => "spoonjoy-apple-cook-auto-timer-check")
    end
    return response.body.force_encoding(Encoding::UTF_8) if response.is_a?(Net::HTTPSuccess)
    raise "#{url} answered #{response.code}" if response.is_a?(Net::HTTPNotFound) || attempt == attempts - 1
  rescue Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNRESET, SocketError
    raise if attempt == attempts - 1
  end
end

remote = options[:source] ? File.read(options[:source], encoding: "UTF-8") : fetch(format(REMOTE, ref: options[:ref]))
source_label = options[:source] || "spoonjoy-v2 #{options[:ref]}"

if options[:update]
  File.write(LOCAL, remote)
  puts "Updated #{LOCAL} from #{source_label}."
  exit 0
end

if File.exist?(LOCAL) && File.read(LOCAL, encoding: "UTF-8") == remote
  puts "The spoonjoy-v2 cook auto-timer contract matches #{source_label}."
  exit 0
end

warn "docs/source/spoonjoy-v2-cook-auto-timer.json differs from #{source_label}. Run " \
     "ruby scripts/check-v2-cook-auto-timer.rb --update, make CookAutoTimerContractTests pass, and commit both."
exit 1
