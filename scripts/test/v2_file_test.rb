# frozen_string_literal: true

# Run: ruby scripts/test/v2_file_test.rb
#
# GitHub's file server answered 503 to three tries made within 3 seconds, and the v2 API recordings check went red on a
# pull request that had nothing to do with it.
require "minitest/autorun"
require "minitest/mock"
require "open3"
require "socket"
require "tmpdir"
require "yaml"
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

  RAW = "https://raw.githubusercontent.com/spoonjoy/spoonjoy-v2/abc123/actions/a.mts"

  # Fetches RAW from a file server that is down and an API that gives these answers in turn.
  def fetch_with_file_server_down(*api_answers)
    asked = []
    get = lambda do |uri|
      asked << uri.to_s
      next unavailable if uri.host == "raw.githubusercontent.com"

      reply = api_answers.shift
      reply.is_a?(Exception) ? raise(reply) : reply
    end
    result = nil
    capture_io { result = V2File.fetch(RAW, get: get, nap: ->(_) {}) }
    [result, asked]
  rescue RuntimeError => e
    [e.message, asked]
  end

  def test_the_api_gives_the_file_while_the_file_server_is_down
    result, asked = fetch_with_file_server_down(answer(Net::HTTPOK, "200", "crème".b))
    assert_equal "crème", result
    assert_equal [RAW, "https://api.github.com/repos/spoonjoy/spoonjoy-v2/contents/actions/a.mts?ref=abc123"], asked
  end

  def test_an_api_that_refuses_or_drops_the_connection_does_not_end_the_tries
    result, asked = fetch_with_file_server_down(answer(Net::HTTPForbidden, "403"), Errno::ECONNRESET.new, answer(Net::HTTPOK, "200", "found"))
    assert_equal "found", result
    assert_equal 6, asked.length
  end

  def test_both_down_still_fails
    result, asked = fetch_with_file_server_down(*Array.new(5) { unavailable })
    assert_equal "#{RAW} answered 503; GitHub's API answered 503", result
    assert_equal 10, asked.length
  end

  # The headers V2File.get sends to this address with this GITHUB_TOKEN.
  def headers_sent(url, token)
    before = ENV["GITHUB_TOKEN"]
    ENV["GITHUB_TOKEN"] = token
    sent = nil
    http = Object.new
    http.define_singleton_method(:ignore_eof=) { |_value| nil }
    http.define_singleton_method(:get) { |_path, headers| sent = headers }
    Net::HTTP.stub(:start, ->(*_args, **_options, &block) { block.call(http) }) { V2File.get(URI(url)) }
    sent
  ensure
    ENV["GITHUB_TOKEN"] = before
  end

  def test_the_token_goes_to_the_api_and_nowhere_else
    assert_equal "Bearer t", headers_sent("https://api.github.com/x", "t")["Authorization"]
    refute headers_sent("https://api.github.com/x", "").key?("Authorization")
    refute headers_sent(RAW, "t").key?("Authorization")
  end

  def test_it_asks_the_api_for_the_file_itself
    assert_includes headers_sent("https://api.github.com/x", "t")["Accept"], "application/vnd.github.raw+json"
  end

  # A real server on this machine that promises 10 bytes and sends body, then hangs up.
  def test_a_download_that_stops_early_is_an_error
    server = TCPServer.new("127.0.0.1", 0)
    thread = Thread.new do
      client = server.accept
      client.readpartial(4096)
      client.write("HTTP/1.1 200 OK\r\nContent-Length: 10\r\nConnection: close\r\n\r\nhalf")
      client.close
    end
    start = Net::HTTP.method(:start)
    plain = ->(host, port, **options, &block) { start.call(host, port, **options, use_ssl: false, &block) }
    Net::HTTP.stub(:start, plain) do
      assert_raises(EOFError) { V2File.get(URI("http://127.0.0.1:#{server.addr[1]}/a")) }
    end
  ensure
    thread&.join(5)
    server&.close
  end

  def test_the_command_prints_the_file
    Dir.mktmpdir do |dir|
      fake = File.join(dir, "fake.rb")
      File.write(fake, <<~RUBY)
        require "net/http"
        def (Net::HTTP).start(*)
          Net::HTTPOK.new("1.1", "200", "").tap { |r| r.define_singleton_method(:body) { "crème" } }
        end
      RUBY
      out, status = Open3.capture2(RbConfig.ruby, "-r", fake, File.join(ROOT, "scripts/lib/v2_file.rb"), RAW)
      assert status.success?
      assert_equal "crème", out.force_encoding("UTF-8")
    end
  end

  # Runs the Actions check with a download that does this, and says whether it passed and whether it got as far as Node.
  def actions_check(download)
    Dir.mktmpdir do |dir|
      { "ruby" => download, "node" => "touch '#{dir}/node-ran'" }.each do |name, body|
        File.write(File.join(dir, name), "#!/bin/sh\n#{body}\n")
        File.chmod(0o755, File.join(dir, name))
      end
      _out, status = Open3.capture2e({ "PATH" => "#{dir}:#{ENV.fetch("PATH")}" }, File.join(ROOT, "scripts/check-actions-drift.sh"))
      [status.success?, File.exist?(File.join(dir, "node-ran"))]
    end
  end

  def test_the_actions_check_stops_when_the_download_fails
    file = File.join(ROOT, "actions/spoonjoy.actions.mts")
    assert_equal [true, true], actions_check("cat '#{file}'")
    assert_equal [false, false], actions_check("cat '#{file}'; exit 1")
    assert_equal [false, false], actions_check("head -c 500 '#{file}'")
  end

  def test_the_actions_check_reads_through_it_with_the_run_s_token
    workflow = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/actions.yml")), aliases: true)
    step = workflow["jobs"]["drift"]["steps"].find { |candidate| candidate["run"] == "scripts/check-actions-drift.sh" }
    assert_equal "${{ github.token }}", step.dig("env", "GITHUB_TOKEN")
    script = File.read(File.join(ROOT, "scripts/check-actions-drift.sh"))
    assert_includes script, "ruby scripts/lib/v2_file.rb"
    refute_match(/^\s*curl\b/, script)
  end

  def test_every_v2_check_reads_through_it
    checks = Dir[File.join(ROOT, "scripts/check-v2-*.rb")]
    refute_empty checks
    checks.each { |path| refute_includes File.read(path), "Net::HTTP", File.basename(path) }
  end
end
