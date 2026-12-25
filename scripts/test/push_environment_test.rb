# frozen_string_literal: true

# A phone's push token works only with the Apple push service its build was signed for, so the app has to name that same
# service when it registers. It named the development one from every TestFlight and App Store build (#659), and
# `swift test` can't catch that, because it only ever compiles the Debug answer.
require "minitest/autorun"

class PushEnvironmentTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PROJECT = File.read(File.join(ROOT, "Spoonjoy.xcodeproj/project.pbxproj"))
  SOURCE = File.read(File.join(ROOT, "Sources/SpoonjoyCore/Features/Notifications/NotificationAPNsSurfaceRepository.swift"))

  # Configuration name => the push service it is signed for, for each target that has one.
  def signed
    PROJECT.scan(/isa = XCBuildConfiguration;.*?\n\t\t\tname = \w+;/m).filter_map do |configuration|
      service = configuration[/SPOONJOY_APS_ENVIRONMENT = (\w+);/, 1]
      [configuration[/name = (\w+);\z/, 1], service] if service
    end
  end

  def test_each_build_registers_with_the_push_service_it_is_signed_for
    debug, release = SOURCE.match(/var currentEnvironment: APNSEnvironment \{\s*#if DEBUG\s*\.(\w+)\s*#else\s*\.(\w+)\s*#endif/)&.captures
    named = { "Debug" => debug, "Release" => release }

    assert_equal %w[Debug Debug Release Release], signed.map(&:first).sort, "the iPhone and Mac apps are each signed for push"
    signed.each { |configuration, service| assert_equal service, named.fetch(configuration), configuration }
  end
end
