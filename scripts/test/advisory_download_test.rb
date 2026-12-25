# frozen_string_literal: true

# Run: ruby scripts/test/advisory_download_test.rb
require "minitest/autorun"
require "open3"
require_relative "../lib/advisory_download"

class AdvisoryDownloadTest < Minitest::Test
  Status = Struct.new(:success?)

  def download(*answers)
    waited = []
    result = nil
    capture_io do
      result = AdvisoryDownload.retrying("The fetch", sleeper: ->(seconds) { waited << seconds }) { ["", "HTTP 504", Status.new(answers.shift)] }
    end
    [result.last.success?, waited, answers.length]
  end

  def test_an_outage_is_tried_again_until_the_download_works
    assert_equal [true, [], 1], download(true, true)
    assert_equal [true, [5, 20], 0], download(false, false, true)
  end

  def test_three_failures_fail_the_scan
    assert_equal [false, [5, 20], 1], download(false, false, false, true)
  end

  def test_git_signs_in_to_github_only
    assert_equal({}, AdvisoryDownload.sign_in(nil))
    assert_equal({}, AdvisoryDownload.sign_in(""))
    header = lambda do |url|
      Open3.capture2(AdvisoryDownload.sign_in("secret"), "git", "config", "--get-urlmatch", "http.extraheader", url).first.strip
    end
    assert_equal "AUTHORIZATION: basic #{['x-access-token:secret'].pack('m0')}", header.call("https://github.com/rubysec/ruby-advisory-db.git")
    assert_equal "", header.call("https://example.com/rubysec/ruby-advisory-db.git")
  end
end
