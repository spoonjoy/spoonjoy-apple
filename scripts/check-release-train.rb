#!/usr/bin/env ruby
# frozen_string_literal: true

# Holds iOS and Mac to one project version and one set of shared listing rules (scripts/lib/release_train.rb):
# one version across the Xcode project, its generator, listing.json and apple-distribution.json; no Mac version
# override; a written What's New for both platforms or neither; the same support, marketing and privacy URLs on both.
#
#   ruby scripts/check-release-train.rb
require_relative "lib/release_train"

errors = ReleaseTrain.static_errors(File.expand_path("..", __dir__))
if errors.empty?
  puts "iOS and Mac are on one release train."
  exit 0
end
warn "iOS and Mac are not on one release train:"
errors.each { |error| warn "- #{error}" }
exit 1
