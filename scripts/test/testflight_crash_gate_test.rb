# frozen_string_literal: true

# Run: ruby scripts/test/testflight_crash_gate_test.rb
#
# The fixtures are App Store Connect responses recorded on 2026-11-15 (links and relationships
# trimmed): build 174 (1.3, crashed at launch on Ari's iPhone), 156 (the 1.2 that shipped and crashed), 178 (1.2.2,
# the fix, never installed from TestFlight before it went to review).
require "json"
require "minitest/autorun"
require "open3"
require "time"
require_relative "../lib/testflight_crash_gate"
require_relative "../lib/app_store_candidate"

class TestflightCrashGateTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  FIXTURES = File.join(__dir__, "fixtures/testflight_crash_gate")
  BUILDS = { "174" => "86c842c6-17a6-4185-a03a-66f7b303d7de", "156" => "2fcdaa4a-7d34-496d-904c-b5934fb7bd1a",
             "178" => "0b8dd1a7-e63c-41fd-aca0-aca37a6da523" }.freeze

  def fixture(name)
    JSON.parse(File.read(File.join(FIXTURES, "#{name}.json")))
  end

  # Answers like AppStoreListing::Client from the recordings; a recorded error body raises as the client would.
  class RecordedClient
    attr_reader :paths

    def initialize(test)
      @test = test
      @paths = []
    end

    def answer(path)
      @paths << path
      number, = BUILDS.find { |_, build_id| path.include?(build_id) }
      body = case path
             when %r{\A/v1/builds/[^/]+\z} then @test.fixture("build-#{number}")
             when %r{/metrics/betaBuildUsages\z} then @test.fixture("usage-#{number}")
             when %r{/diagnosticSignatures\z} then @test.fixture("diagnostic-signatures-#{number}")
             else raise "unrecorded #{path}"
             end
      if body["errors"]
        raise AppStoreListing::Error, "GET #{path} answered HTTP #{body['errors'].first['status']}: #{body['errors'].first['detail']}"
      end

      body
    end

    def get(path, _query = {})
      answer(path)
    end

    def get_all(path, query = {})
      @paths << path
      raise "unrecorded #{path}" unless path == "/v1/apps/A/betaFeedbackCrashSubmissions"

      number = BUILDS.key(query.fetch("filter[build]"))
      @test.fixture("crash-feedback-#{number}")["data"]
    end
  end

  def facts(number)
    TestflightCrashGate::Reader.new(RecordedClient.new(self), app_id: "A").facts(BUILDS.fetch(number))
  end

  def test_reads_the_crashing_build_and_treats_apples_404_for_organizer_data_as_none
    found = facts("174")
    assert_equal({ "installCount" => 2, "crashCount" => 3, "sessionCount" => 1 }, found["usage"])
    assert_equal 2, found["crashFeedback"]
    assert_equal [], found["signatures"]
    assert_equal "174", found["buildNumber"]
  end

  def test_a_build_testflight_saw_crash_is_kept_from_the_app_store
    assert_equal ["TestFlight counted 3 crash(es) on build 174", "testers sent 2 crash report(s) for build 174"],
                 AppStoreCandidate.crash_reasons(facts("174"))
  end

  def test_a_build_nobody_installed_from_testflight_goes_on
    assert_empty AppStoreCandidate.crash_reasons(facts("178"))
  end

  def test_an_app_store_connect_error_stops_the_run_instead_of_passing_the_build
    client = RecordedClient.new(self)
    def client.get(path, _query = {})
      raise AppStoreListing::Error, "GET #{path} answered HTTP 500: boom" if path.end_with?("/diagnosticSignatures")

      answer(path)
    end
    found = TestflightCrashGate::Reader.new(client, app_id: "A").facts(BUILDS["156"])
    error = assert_raises(AppStoreCandidate::Error) { AppStoreCandidate.crash_reasons(found) }
    assert_match(/\AApp Store Connect could not be read for build 156: GET .* answered HTTP 500: boom\z/, error.message)
  end

  def test_an_empty_usage_response_reads_as_no_metrics_and_the_build_goes_on
    client = RecordedClient.new(self)
    def client.get(path, _query = {})
      return { "data" => [] } if path.end_with?("/betaBuildUsages")

      answer(path)
    end
    found = TestflightCrashGate::Reader.new(client, app_id: "A").facts(BUILDS["156"])
    assert_nil found["usage"]
    assert_empty AppStoreCandidate.crash_reasons(found)
  end
end
