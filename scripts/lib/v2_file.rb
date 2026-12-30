# frozen_string_literal: true

require "net/http"
require "openssl"
require "uri"

# Reads a file of spoonjoy-v2's from GitHub for the check-v2-*.rb scripts and check-actions-drift.sh. GitHub's file server
# sometimes answers 503 for a while, so the tries are spread over about half a minute, and each failed one asks GitHub's API
# for the same file. A lasting answer from the file server, such as 404, fails at once.
module V2File
  WAITS = [2, 4, 8, 16].freeze
  NETWORK_ERRORS = [Net::OpenTimeout, Net::ReadTimeout, SystemCallError, SocketError, EOFError, OpenSSL::SSL::SSLError].freeze

  RAW_FILE = %r{\Ahttps://raw\.githubusercontent\.com/(?<repo>[^/]+/[^/]+)/(?<ref>[^/]+)/(?<path>.+)\z}

  module_function

  def fetch(url, get: method(:get), nap: method(:sleep))
    [*WAITS, nil].each do |wait|
      begin
        response = get.call(URI(url))
        return response.body.dup.force_encoding(Encoding::UTF_8) if response.is_a?(Net::HTTPSuccess)

        problem = "#{url} answered #{response.code}"
        raise problem unless response.is_a?(Net::HTTPServerError) || response.is_a?(Net::HTTPTooManyRequests)
      rescue *NETWORK_ERRORS => e
        problem = "#{url}: #{e.class}: #{e.message}"
      end
      from_api, api_problem = fetch_from_api(url, get)
      return from_api if from_api

      problem = [problem, api_problem].compact.join("; ")
      raise problem unless wait

      warn "#{problem}; trying again in #{wait} s"
      nap.call(wait)
    end
  end

  # The same file from GitHub's API, or nil and why not. Without a GITHUB_TOKEN the API allows 60 calls an hour for everyone
  # at one address, and GitHub's machines share theirs, so a workflow should pass its token.
  def fetch_from_api(url, get)
    file = RAW_FILE.match(url) or return
    response = get.call(URI("https://api.github.com/repos/#{file[:repo]}/contents/#{file[:path]}?ref=#{file[:ref]}"))
    return [nil, "GitHub's API answered #{response.code}"] unless response.is_a?(Net::HTTPSuccess)

    response.body.dup.force_encoding(Encoding::UTF_8)
  rescue *NETWORK_ERRORS => e
    [nil, "GitHub's API: #{e.class}: #{e.message}"]
  end

  # The limits keep every try together under the Actions check's 5 minutes, even when both hosts take the call and say nothing.
  def get(uri)
    headers = { "User-Agent" => "spoonjoy-apple-v2-check", "Accept" => "application/vnd.github.raw+json, */*" }
    token = ENV["GITHUB_TOKEN"].to_s
    headers["Authorization"] = "Bearer #{token}" if uri.host == "api.github.com" && !token.empty?
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 15, max_retries: 0) do |http|
      http.ignore_eof = false # A download that stops early is an error, not a shorter file.
      http.get(uri.request_uri, headers)
    end
  end
end

$stdout.binmode.write(V2File.fetch(ARGV.fetch(0))) if $PROGRAM_NAME == __FILE__
