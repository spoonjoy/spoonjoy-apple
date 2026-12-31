# frozen_string_literal: true

# Checks that every request the app builds has an answer recorded from spoonjoy-v2, or a written reason for having none.
# The app's tests decode each recorded answer, so a request with none can stop working without a test failing.
#
# It starts from each place that makes a request: a call to a builder that takes `pathComponents`, a `URLRequest`, or a
# fetch straight from an address. Each is compared, or passes on a request made elsewhere, or is a problem. So is a
# server path nothing above read. It reads text, so it takes any variable in a path for an id, and doesn't follow a
# request into a copy with another name.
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
    "POST /oauth/revoke" => "The app ends the sign-in and reads only whether it worked, never the answer's body.",
    "HEAD /" => "Siri asks whether the server can be reached. Any answer at all means yes."
  }.freeze

  # Files with one fetch straight from an address, and why it needs no recording.
  FETCHES = { "Sources/SpoonjoyCore/Media/ImagePipeline.swift" => "Downloads a picture from the address an answer gave." }.freeze

  # The type every builder ends in, whose own file makes the finished request.
  BUILDER = "APIRequestBuilder"

  Request = Struct.new(:endpoint, :place)
  # A function that takes `pathComponents`: where it takes them and the method when neither is labelled, where its text is,
  # its default for `method`, and the method it sends when a call names none.
  Builder = Struct.new(:name, :private, :path_at, :method_at, :body, :default, :sends)

  attr_reader :requests, :unreadable

  def initialize(root: ROOT, not_recorded: NOT_RECORDED, fetches: FETCHES)
    @root = root
    @not_recorded = not_recorded
    @fetches = fetches
    @requests = []
    @unreadable = []
    @fetched = []
    files = SOURCES.flat_map { |folder| Dir[File.join(root, folder, "**/*.swift")] }.sort.grep_v(%r{/(?:Journeys|UITests)/})
    texts = files.to_h { |path| [path.delete_prefix("#{root}/"), without_comments(File.read(path))] }
    builders = texts.transform_values { |text| builders(text) }
    shared = builders.values.flatten.reject(&:private)
    # One builder may call another, so each round reads one step further.
    builders.length.times do
      before = builders.values.flatten.map(&:sends)
      texts.each { |file, text| builders[file].each { |builder| builder.sends = sends(builder, text[builder.body], builders[file] | shared) } }
      break if before == builders.values.flatten.map(&:sends)
    end
    texts.each { |file, text| read(file, text, builders[file] | shared) }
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
      *(excused - sent.keys).map { |endpoint| "The app no longer sends #{endpoint}, so take it out of NOT_RECORDED." },
      *(@fetches.keys - @fetched).map { |file| "#{file} no longer fetches from an address, so take it out of FETCHES." }
    ]
  end

  private

  def any_id(endpoint) = endpoint.gsub(/\{[^}]*\}/, "{}")

  # Whole-line comments only, keeping the line count.
  def without_comments(text) = text.gsub(%r{^[ \t]*//.*$}, "").gsub(/[^\x00-\x7F]/, "?")

  def builders(text)
    text.to_enum(:scan, /([^\n]*)\bfunc\s+(\w+)(?:<[^>]*>)?\(/).filter_map do
      found = Regexp.last_match
      open = found.end(0) - 1
      finish = closing(text, open)
      parameters = split(text[open + 1...finish])
      next unless parameters.any? { |parameter| parameter.match?(/\bpathComponents:\s*\[String\]/) }

      start = text.index("{", finish)
      Builder.new(found[2], found[1].include?("private"), parameters.index { |parameter| parameter.start_with?("_ pathComponents:") },
                  parameters.index { |parameter| parameter.start_with?("_ method:") }, start..closing(text, start),
                  parameters.filter_map { |parameter| parameter[/\A(?:_ )?method:\s*APIRequestMethod\s*=\s*(\S+)\z/, 1] }.first)
    end
  end

  # The one method a builder's own text sends, or nil when it takes the method from its caller or could send several.
  def sends(builder, body, builders)
    calls = [Builder.new(BUILDER), *builders].group_by(&:name)
    methods = body.to_enum(:scan, /\b(#{calls.keys.join("|")})\(/).map do
      open = Regexp.last_match.end(0) - 1
      method_sent(calls[Regexp.last_match[1]], split(body[open + 1...closing(body, open)]), builder.default)
    end.uniq
    methods.first if methods.size == 1
  end

  # The method a call names, or else the one every builder of that name sends.
  def method_sent(builders, arguments, default = nil)
    named = argument(arguments, "method", builders.first.method_at)
    named = default if default && named == "method"
    return named[/\A\.(get|post|put|patch|delete)\z/, 1]&.upcase if named

    methods = builders.map(&:sends).uniq
    methods.first if methods.size == 1
  end

  def read(file, text, builders)
    at = ->(offset) { "#{file}:#{text[0...offset].count("\n") + 1}" }
    compare = lambda do |method, path, offset|
      method && path ? @requests << Request.new("#{method} #{path}", at.(offset)) : @unreadable << at.(offset)
    end
    own = builders(text)
    read_paths = []

    calls = [Builder.new(BUILDER), *builders].group_by(&:name)
    text.to_enum(:scan, /(?<!func )\b(#{calls.keys.join("|")})\(/).each do
      found = Regexp.last_match
      start = found.begin(0)
      open = found.end(0) - 1
      arguments = split(text[open + 1...closing(text, open)])
      builder = calls[found[1]].first
      list = argument(arguments, "pathComponents", builder.path_at)
      method = argument(arguments, "method", builder.method_at)
      labelled = arguments.any? { |argument| argument.start_with?("pathComponents:") }
      read_paths << (labelled ? text.match(/\bpathComponents:\s*/, open).end(0) : text.index(list, open)) if list
      next if list == "pathComponents" && own.any? { |function| function.body.cover?(start) }
      next if list&.match?(/\A\w+\.pathComponents\z/) && method == list.sub("pathComponents", "method")

      compare.(method_sent(calls[found[1]], arguments), list && path(list), start)
    end

    text.to_enum(:scan, /\b(\w+)\s*:\s*URLRequest\s*=\s*\.init\(|(?:\b(\w+)\s*(?::\s*URLRequest\s*)?=\s*)?\bURLRequest(?:\.init)?\(/).each do
      found = Regexp.last_match
      name = found[1] || found[2]
      start = text.rindex("URLRequest", found.end(0))
      finish = closing(text, found.end(0) - 1)
      url = argument(split(text[found.end(0)...finish]), "url", nil)
      read_paths << text.index('"', found.end(0)) if url&.include?('"')
      after = name ? text[finish...block_end(text, finish)] : ""
      methods = after.to_enum(:scan, /\b#{name}\.httpMethod\s*=\s*([^\n;]+)/).map { [Regexp.last_match[1].strip, block_end(after, Regexp.last_match.begin(0))] } if name
      methods ||= []
      next if methods.one? && methods.first.first.match?(/\A\w+\.method\.rawValue\z/) && url && !url.include?('"')

      # Set later under a condition, or on a request declared elsewhere: which one is sent can't be read here.
      sure = methods.length < 2 && methods.all? { |_, ends| ends == after.length } && !after.match?(/\b#{name}\.url\s*=[^=]/) &&
             (name.nil? || text[[found.begin(0) - 20, 0].max...found.begin(0)].match?(/\b(?:let|var)\s+\z/))
      method = methods.empty? ? "GET" : methods.first.first[/\A"([A-Z]+)"\z/, 1]
      compare.(sure ? method : nil, address(url), start)
    end

    fetches = text.to_enum(:scan, /\.(?:data|bytes|download)\(\s*from:|\.(?:data|download|upload|webSocket)Task\(/).map { Regexp.last_match.begin(0) }
    @fetched << file if fetches.any?
    fetches.drop(@fetches.key?(file) ? 1 : 0).each { |start| @unreadable << at.(start) }

    # A finished request made without a builder, unless it is a copy of one.
    text.to_enum(:scan, /\bAPIRequest\(/).each do
      next if File.basename(file) == "#{BUILDER}.swift"

      start = Regexp.last_match.begin(0)
      arguments = split(text[Regexp.last_match.end(0)...closing(text, Regexp.last_match.end(0) - 1)])
      @unreadable << at.(start) unless argument(arguments, "method", nil)&.match?(/\A\w+\.method\z/)
    end

    # A server path nothing above read: kept in a constant, or given to something this check doesn't know.
    text.to_enum(:scan, /\[\s*"(?:api|oauth)"|(?<=[(\s]path: )"\/?api\/|(?<=pathComponents: )(?!\[String\])\S/).each do
      start = Regexp.last_match.begin(0)
      @unreadable << at.(start) unless read_paths.include?(start) || text[0...start].match?(/(?:==|!=)\s*\z/)
    end
  end

  def argument(arguments, label, position)
    arguments.filter_map { |argument| argument[/\A#{label}:\s*(.*)\z/m, 1] }.first || (position && arguments[position])
  end

  # "/api/v1/health" from the address a request is made with, or nil when its path isn't written there.
  def address(url)
    return "/" if url&.match?(/\A[\w.()]+\.baseURL\z/)

    path = url&.[](/\A[\w.()]+\.appending\(\s*path:\s*"([^"\\]*)"\s*\)\z/, 1)
    path && "/#{path.delete_prefix("/")}"
  end

  # "/api/v1/recipes/{}" from an array written out, or nil when an element could be one of several paths.
  def path(list)
    return unless list.match?(/\A\[\s*"(?:api|oauth)"/) && closing(list, 0) == list.length - 1

    parts = split(list[1...-1])
    return if parts.any? { |part| part.match?(/\s\?\s|\?\?/) }

    "/" + parts.map { |part| part[/\A"([^"\\]*)"\z/, 1] || "{}" }.join("/")
  end

  # Where the block around `start` ends.
  def block_end(text, start)
    depth = 0
    (start...text.length).each do |index|
      depth += 1 if text[index] == "{"
      depth -= 1 if text[index] == "}"
      return index if depth.negative?
    end
    text.length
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
