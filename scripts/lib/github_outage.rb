# frozen_string_literal: true

# Waits out GitHub's own brief outages in the scripts that publish a build (#471). Any other refusal is an answer, so it
# is final. A 502 can arrive after GitHub has saved a write, so a block that writes looks for its own write first.
module GitHubOutage
  # Seconds to wait before each new try.
  WAITS = [5, 15, 30].freeze
  ERROR = /HTTP 5\d\d|returned error: 5\d\d|timeout|timed out|operation too slow|connection re(set|fused)|\bEOF\b|TLS handshake|error connecting to|could not resolve host/i

  module_function

  def retrying(error_class, sleeper: ->(seconds) { sleep(seconds) })
    waits = WAITS.dup
    begin
      yield
    rescue error_class => error
      raise if waits.empty? || !error.message.match?(ERROR)

      warn "GitHub did not answer; trying again. #{error.message}"
      sleeper.call(waits.shift)
      retry
    end
  end
end
