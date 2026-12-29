# frozen_string_literal: true

# Checks that every request the app builds has an answer recorded from spoonjoy-v2, or a written reason for having none.
# The app's tests decode each recorded answer, so a request with none can stop working without a test failing.
#
# Run: ruby scripts/check-requests-have-recordings.rb
#
# spoonjoy-v2 makes the recordings in test/contracts/native-api-recordings.test.ts. Once one is on its main, take it with
# `ruby scripts/v2-copies.rb update`.
require "json"

class RequestRecordings
  ROOT = File.expand_path("..", __dir__)
  SOURCES = %w[Sources/SpoonjoyCore Apps/Spoonjoy].freeze
  INDEX = "docs/source/spoonjoy-v2-api-recordings/index.json"

  NOT_RECORDED = {
    "GET /oauth/authorize" => "Opens the website's sign-in page in a browser. The app never reads the page.",
    "POST /oauth/revoke" => "The app ends the sign-in and reads only whether it worked, never the answer's body."
  }.freeze

  # What each builder sends when the call names no `method:`. A new builder belongs here before it can be used.
  METHODS = {
    "privateRead" => "GET",
    "publicRead" => "GET",
    "privateJSONDelete" => "DELETE",
    "queryDeleteNoBody" => "DELETE",
    "queryDeleteWithBody" => "DELETE",
    "bodyDelete" => "DELETE",
    "headerDelete" => "DELETE",
    "formRequest" => "POST",
    "jsonRequest" => "POST"
  }.freeze
  POSITIONAL = /\A(?:json|multipart)\z/

  Request = Struct.new(:endpoint, :place)

  attr_reader :requests, :unreadable

  def initialize(root: ROOT, not_recorded: NOT_RECORDED)
    @root = root
    @not_recorded = not_recorded
    @requests = []
    @unreadable = []
    SOURCES.flat_map { |folder| Dir[File.join(root, folder, "**/*.swift")] }.sort.each do |path|
      next if path.include?("/Journeys/")

      read(path.delete_prefix("#{root}/"), without_comments(File.read(path)))
    end
  end

  def problems
    recorded = JSON.parse(File.read(File.join(@root, INDEX))).map { |entry| any_id(entry.fetch("endpoint")) }.uniq
    excused = @not_recorded.keys.map { |endpoint| any_id(endpoint) }
    sent = @requests.group_by(&:endpoint)

    [
      *@unreadable.map { |place| "#{place}: can't tell which method and path this request uses. Write them out in the call." },
      *(sent.keys - recorded - excused).map do |endpoint|
        "#{sent[endpoint].map(&:place).join(', ')}: #{endpoint} has no recorded answer from spoonjoy-v2."
      end,
      *(excused & recorded).map { |endpoint| "#{endpoint} is recorded now, so take it out of NOT_RECORDED." },
      *(excused - sent.keys).map { |endpoint| "The app no longer sends #{endpoint}, so take it out of NOT_RECORDED." }
    ]
  end

  private

  def any_id(endpoint) = endpoint.gsub(/\{[^}]*\}/, "{}")

  # Whole-line comments only, keeping the line count.
  def without_comments(text) = text.gsub(%r{^[ \t]*//.*$}, "")

  def read(file, text)
    at = ->(offset) { "#{file}:#{text[0...offset].count("\n") + 1}" }

    text.to_enum(:scan, /\[\s*"(?:api|oauth)"/).each do
      start = Regexp.last_match.begin(0)
      next if text[0...start].match?(/(?:==|!=)\s*\z/)

      finish = closing(text, start)
      path = finish && path(text[start + 1...finish])
      method = method(text, start)
      if path && method && !text[finish + 1..].match?(/\A\s*(?:\+|\.)/)
        @requests << Request.new("#{method} #{path}", at.(start))
      else
        @unreadable << at.(start)
      end
    end

    # A path that isn't written out where the request is built. `pathComponents` itself is a builder passing its argument on.
    text.to_enum(:scan, /\bpathComponents:\s*+(?!\[|(?:\w+\.)?pathComponents\b)/).each { @unreadable << at.(Regexp.last_match.begin(0)) }
    text.to_enum(:scan, /\bpathComponents:\s*+\[(?!\s*"(?:api|oauth)"|String\])/).each { @unreadable << at.(Regexp.last_match.begin(0)) }
    text.to_enum(:scan, /(?<!func )\b(?:json|multipart)\(\s*\.\w+,\s*+(?!\[\s*"(?:api|oauth)")/).each do
      @unreadable << at.(Regexp.last_match.begin(0))
    end

    # Requests built from an address, outside the shared builders. Signing in comes back to the app at /oauth/callback.
    text.to_enum(:scan, %r{(?:\bappending\(path:|\bappendingPathComponent\(|\bURL\(string:|\.path\s*=)\s*"([^"]*)"}).each do
      found = Regexp.last_match
      path = found[1][%r{(?:\A|/)((?:api|oauth)/.*)\z}, 1]
      next if path.nil? || path == "oauth/callback"

      method = text[found.end(0)..][/httpMethod\s*=\s*([^\n]+)/, 1]&.[](/\A"([A-Z]+)"\s*\z/, 1)
      if method && !path.include?("\\(")
        @requests << Request.new("#{method} /#{path}", at.(found.begin(0)))
      else
        @unreadable << at.(found.begin(0))
      end
    end
  end

  # "/api/v1/recipes/{}" from the elements of the array, or nil when an element could be one of several paths.
  def path(list)
    parts = split(list)
    return if parts.any? { |part| part.match?(/\s\?\s|\?\?/) }

    "/" + parts.map { |part| part[/\A"([^"\\]*)"\z/, 1] || "{}" }.join("/")
  end

  def method(text, start)
    open = opening(text, start) or return
    name = text[0...open][/(\w+)\z/, 1]
    arguments = text[open + 1...(closing(text, open) || text.length)]
    named = split(arguments).filter_map { |argument| argument[/\Amethod:\s*(.*)\z/m, 1] }.first
    named ||= split(arguments).first if name&.match?(POSITIONAL)
    return METHODS[name] unless named

    named[/\A\.(get|post|put|patch|delete)\z/, 1]&.upcase
  end

  # The bracket that encloses `start`.
  def opening(text, start)
    depth = 0
    (start - 1).downto(0) do |index|
      case text[index]
      when ")", "]", "}" then depth += 1
      when "(", "[", "{"
        return (text[index] == "(" ? index : nil) if depth.zero?

        depth -= 1
      end
    end
    nil
  end

  def closing(text, start)
    depth = 0
    (start...text.length).each do |index|
      case text[index]
      when "(", "[", "{" then depth += 1
      when ")", "]", "}"
        depth -= 1
        return index if depth.zero?
      end
    end
    nil
  end

  def split(list)
    parts = [+""]
    depth = 0
    list.each_char do |character|
      depth += 1 if "([{".include?(character)
      depth -= 1 if ")]}".include?(character)
      character == "," && depth.zero? ? parts << +"" : parts.last << character
    end
    parts.map(&:strip).reject(&:empty?)
  end
end

if $PROGRAM_NAME == __FILE__
  recordings = RequestRecordings.new
  problems = recordings.problems
  abort problems.join("\n") if problems.any?
  puts "All #{recordings.requests.map(&:endpoint).uniq.count} requests the app builds have a recorded answer or a written reason."
end
