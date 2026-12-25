# frozen_string_literal: true

# Run: ruby scripts/test/v2_file_test.rb
#
# GitHub's file server answered 503 to three tries made within 3 seconds, and the v2 API recordings check went red on a
# pull request that had nothing to do with it.
require "minitest/autorun"
require_relative "../lib/v2_file"

class V2FileTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def answer(type, code, body = "")
    type.new("1.1", code, "").tap { |response| response.define_singleton_method(:body) { body } }
  end

  # Fetches with these answers in turn (an exception is raised), and returns the result and the waits it made.
  def fetch(*answers)
    naps = []
    get = lambda do |_uri|
      reply = answers.shift or flunk "one try too many"
      reply.is_a?(Exception) ? raise(reply) : reply
    end
    result = nil
    capture_io { result = V2File.fetch("https://example.com/a.json", get: get, nap: ->(seconds) { naps << seconds }) }
    [result, naps]
  rescue RuntimeError => e
    [e.message, naps]
  end

  def unavailable = answer(Net::HTTPServiceUnavailable, "503")

  def test_it_waits_out_an_outage
    assert_equal ["crème", [2, 4, 8, 16]], fetch(unavailable, Net::ReadTimeout.new, Errno::ECONNREFUSED.new, unavailable, answer(Net::HTTPOK, "200", "crème".b))
  end

  def test_an_outage_that_lasts_still_fails
    assert_equal ["https://example.com/a.json answered 503", V2File::WAITS], fetch(*Array.new(5) { unavailable })
  end

  def test_a_missing_file_fails_at_once
    assert_equal ["https://example.com/a.json answered 404", []], fetch(answer(Net::HTTPNotFound, "404"))
  end

  def test_every_v2_check_reads_through_it
    checks = Dir[File.join(ROOT, "scripts/check-v2-*.rb")]
    refute_empty checks
    checks.each { |path| refute_includes File.read(path), "Net::HTTP", File.basename(path) }
  end
end
