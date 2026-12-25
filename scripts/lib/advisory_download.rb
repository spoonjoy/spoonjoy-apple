# frozen_string_literal: true

# The Ruby advisory scan's two downloads: the scanner gem and the advisory database.
module AdvisoryDownload
  WAITS = [5, 20].freeze

  # Runs a download up to three times, so one outage doesn't fail the scan (#260). The block returns what
  # Open3.capture3 does, and so does this.
  def self.retrying(what, sleeper: ->(seconds) { sleep(seconds) })
    WAITS.each do |wait|
      result = yield
      return result if result.last.success?

      warn "#{what} failed; trying again in #{wait} s. #{result[1].strip}"
      sleeper.call(wait)
    end
    yield
  end

  # The environment that signs git in to github.com, and nowhere else, with the workflow's token: in a surge GitHub
  # turns anonymous requests away first. Empty without a token. Never on the command line, where a log could show it.
  def self.sign_in(token = ENV["GITHUB_TOKEN"])
    return {} if token.to_s.empty?

    { "GIT_CONFIG_COUNT" => "1", "GIT_CONFIG_KEY_0" => "http.https://github.com/.extraheader",
      "GIT_CONFIG_VALUE_0" => "AUTHORIZATION: basic #{["x-access-token:#{token}"].pack('m0')}" }
  end
end
