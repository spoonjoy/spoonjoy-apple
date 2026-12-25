# frozen_string_literal: true

require "net/http"
require "openssl"
require "uri"

# Reads a file of spoonjoy-v2's from GitHub for the check-v2-*.rb scripts. GitHub's file server sometimes answers 503 for a
# few seconds, so the tries are spread over about half a minute. An answer that won't change, such as 404, fails at once.
module V2File
  WAITS = [2, 4, 8, 16].freeze
  NETWORK_ERRORS = [Net::OpenTimeout, Net::ReadTimeout, SystemCallError, SocketError, EOFError, OpenSSL::SSL::SSLError].freeze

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
      raise problem unless wait

      warn "#{problem}; trying again in #{wait} s"
      nap.call(wait)
    end
  end

  def get(uri)
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 30) do |http|
      http.get(uri.request_uri, "User-Agent" => "spoonjoy-apple-v2-check")
    end
  end
end
