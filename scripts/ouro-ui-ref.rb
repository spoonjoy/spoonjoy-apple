#!/usr/bin/env ruby
# frozen_string_literal: true

# Prints the ref of Ouro UI for Apple that a Package.swift pins: a commit, or a release's tag. The Ouro Feel checks run that
# version's scripts (testflight.yml, feel-each-build.yml). With no exact pin it fails: an empty ref would mean main.
#
# Usage: ruby scripts/ouro-ui-ref.rb <Package.swift>
require_relative "lib/ouro_ui_pin"

path = ARGV.fetch(0) { abort "usage: ruby scripts/ouro-ui-ref.rb <Package.swift>" }
abort "::error title=No Ouro UI for Apple version::There is no #{path} to read it from." unless File.file?(path)
ref = OuroUIPin.ref(File.read(path)) or
  abort %(::error title=No Ouro UI for Apple version::#{path} must pin #{OuroUIPin::URL} with exact: "<version>" or revision: "<40-hex commit>".)
puts ref
