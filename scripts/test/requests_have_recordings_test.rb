# frozen_string_literal: true

# Run: ruby scripts/test/requests_have_recordings_test.rb
#
# The app sent six requests that no recorded answer covered, and nothing said so (#876).
require "fileutils"
require "json"
require "minitest/autorun"
require "tmpdir"
require_relative "../check-requests-have-recordings"

class RequestsHaveRecordingsTest < Minitest::Test
  RECORDED = ["GET /api/v1/me", "PATCH /api/v1/recipes/{id}", "DELETE /api/v1/recipes/{id}/steps/{stepId}", "GET /api/v1/health"].freeze

  BUILDERS = <<~SWIFT
    public static func privateRead(
        method: APIRequestMethod = .get,
        pathComponents: [String],
        query: [String] = []
    ) -> APIRequestBuilder {
        APIRequestBuilder(method: method, pathComponents: pathComponents)
    }
    static func privateJSON(method: APIRequestMethod, pathComponents: [String], body: JSONValue) {
        APIRequestBuilder(method: method, pathComponents: pathComponents)
    }
    static func formRequest(pathComponents: [String], fields: [String]) {
        APIRequestBuilder(method: .post, pathComponents: pathComponents)
    }
    func json(_ method: APIRequestMethod, _ pathComponents: [String], excluding: Set<String> = []) {
        privateJSON(method: method, pathComponents: pathComponents, body: [:])
    }
    func bodyDelete(_ pathComponents: [String], excluding: Set<String>) {
        json(.delete, pathComponents)
    }
    func headerDelete(_ pathComponents: [String]) {
        bodyDelete(pathComponents, excluding: [])
    }
  SWIFT

  def problems(swift, not_recorded: {}, fetches: {})
    Dir.mktmpdir do |root|
      { "Sources/SpoonjoyCore/Builders.swift" => BUILDERS,
        "Sources/SpoonjoyCore/Requests.swift" => swift,
        RequestRecordings::INDEX => JSON.generate(RECORDED.map { |endpoint| { name: "a", endpoint: endpoint, status: 200 } }) }.each do |file, text|
        FileUtils.mkdir_p(File.dirname(File.join(root, file)))
        File.write(File.join(root, file), text)
      end
      RequestRecordings.new(root: root, not_recorded: not_recorded, fetches: fetches).problems
    end
  end

  def test_every_way_the_app_writes_a_request_is_compared
    assert_empty problems(<<~SWIFT)
      APIRequestSupport.privateRead(pathComponents: ["api", "v1", "me"])
      APIRequestSupport.privateJSON(
          method: .patch,
          pathComponents: ["api", "v1", "recipes", recipeID],
          body: ["title": title]
      )
      return try json(.patch, ["api", "v1", "recipes", requiredString("recipeId")], excluding: ["recipeId"])
      return try bodyDelete(["api", "v1", "recipes", requiredString("recipeId"), "steps", requiredString("stepId")], excluding: [])
      var request = URLRequest(url: baseURL.appending(path: "api/v1/health"))
      request.httpMethod = "GET"
      if parts == ["api", "v1", "anything"] {}
    SWIFT
  end

  def test_a_request_with_no_recording_is_named_with_its_place
    found = problems("\n" + 'APIRequestSupport.privateRead(pathComponents: ["api", "v1", "me", "badges"])')
    assert_equal ["Sources/SpoonjoyCore/Requests.swift:2: GET /api/v1/me/badges has no recorded answer from spoonjoy-v2."], found
  end

  def test_a_recorded_path_with_another_method_has_no_recording
    assert_match(/DELETE \/api\/v1\/me has no/, problems('headerDelete(["api", "v1", "me"])').join)
    assert_match(/POST \/api\/v1\/health has no/, problems(<<~SWIFT).join)
      var request = URLRequest(url: baseURL.appending(path: "api/v1/health"))
      request.httpMethod = "POST"
    SWIFT
  end

  def test_a_builder_sends_the_method_in_its_own_text
    helper = ->(name, method) { <<~SWIFT }
      private func #{name}(pathComponents: [String]) { APIRequestBuilder(method: #{method}, pathComponents: pathComponents) }
      func rename() { #{name}(pathComponents: ["api", "v1", "me"]) }
    SWIFT
    assert_match(/PUT \/api\/v1\/me has no/, problems(helper.("putRequest", ".put")).join)
    assert_empty problems(helper.("readAgain", ".get"))
    # Shares a name with a builder that sends POST, so the call could be either.
    assert_match(/can't tell which method and path/, problems(helper.("formRequest", ".get")).join)
    assert_match(/can't tell which method and path/, problems(helper.("chooses", "isNew ? .post : .get")).join)
    # One method it can read doesn't hide another it can't.
    [
      <<~SWIFT,
        func save(pathComponents: [String]) {
            if fresh { return APIRequestBuilder(method: .get, pathComponents: pathComponents) }
            return APIRequestBuilder(method: chosen, pathComponents: pathComponents)
        }
      SWIFT
      <<~SWIFT
        func save(pathComponents: [String]) { APIRequestBuilder(method: .get, pathComponents: pathComponents) }
        func save(pathComponents: [String]) { APIRequestBuilder(method: chosen, pathComponents: pathComponents) }
      SWIFT
    ].each { |save| assert_match(/can't tell which method and path/, problems("#{save}save(pathComponents: [\"api\", \"v1\", \"me\"])").join) }
  end

  def test_a_request_it_cannot_read_is_a_problem
    [
      'APIRequestSupport.privateJSON(method: chosen, pathComponents: ["api", "v1", "me"], body: [:])',
      'someNewHelper(["api", "v1", "me"])',
      'let mePath = ["api", "v1", "me"]',
      'APIRequestSupport.privateRead(pathComponents: mePath)',
      'APIRequestSupport.privateRead(pathComponents: pathComponents)',
      'APIRequestBuilder(method: .delete, pathComponents: other.pathComponents)',
      'headerDelete(badgePath)',
      'json(method, badgePath)',
      'APIRequestSupport.privateRead(pathComponents: base + ["me"])',
      'APIRequestSupport.privateRead(pathComponents: ["api", "v1"] + rest)',
      'APIRequestSupport.privateRead(pathComponents: ["api", "v1", isMe ? "me" : "you"])',
      'APIRequestSupport.privateRead(pathComponents: [root, "v1", "me"])',
      'try json(.patch, recipePath, excluding: [])',
      'URLRequest(url: healthAddress)',
      'URLRequest(url: baseURL.appending(components: "api", "v1", "health"))',
      "var request = URLRequest(url: baseURL.appending(path: \"api/v1/health\"))\nrequest.httpMethod = chosen",
      "var request = URLRequest(url: baseURL.appending(path: \"api/v1/health\"))\nif let photo { request.httpMethod = \"POST\" }",
      "var request = URLRequest(url: baseURL.appending(path: \"api/v1/health\"))\nrequest.url = other",
      "var request: URLRequest\nrequest = URLRequest(url: baseURL.appending(path: \"api/v1/health\"))",
      "var request = URLRequest(url: baseURL.appending(path: \"api/v1/health\"))\nrequest.httpMethod = other.method.rawValue",
      'try await session.data(for: .init(url: baseURL.appending(path: "api/v1/health")))',
      'try Data(contentsOf: baseURL.appending(path: "api/v1/health"))',
      '.init(method: .delete, pathComponents: other.pathComponents)',
      'APIRequest(method: .get, url: address)',
      'try await session.data(from: address)'
    ].each { |swift| assert_match(/can't tell which method and path/, problems(swift).join, swift) }
  end

  def test_a_request_is_judged_by_its_own_method
    read = <<~SWIFT
      func read() {
          let request = URLRequest(
              url: baseURL.appending(path: "api/v1/health")
          )
      }
    SWIFT
    remove = <<~SWIFT
      func remove() {
          var request: URLRequest = .init(url: baseURL.appending(path: "api/v1/health"))
          request.httpMethod = "DELETE"
      }
    SWIFT
    [read + remove, remove + read].each do |swift|
      found = problems(swift)
      assert_equal 1, found.length, found.join("\n")
      assert_match(/DELETE \/api\/v1\/health has no/, found.first)
    end
  end

  def test_passing_on_a_request_made_elsewhere_is_no_new_request
    assert_empty problems(<<~SWIFT)
      let copy = APIRequestBuilder(method: other.method, pathComponents: other.pathComponents)
      var urlRequest = URLRequest(url: request.url.url)
      urlRequest.httpMethod = request.method.rawValue
      let cachePath = "/api/v1/recipes"
    SWIFT
  end

  def test_asking_only_whether_the_server_answers_needs_a_written_reason
    probe = "var request = URLRequest(url: configuration.baseURL)\nrequest.httpMethod = \"HEAD\""
    assert_match(/HEAD \/ has no/, problems(probe).join)
    assert_empty problems(probe, not_recorded: { "HEAD /" => "Any answer means yes." })
  end

  def test_a_file_may_fetch_from_an_address_once_with_a_written_reason
    reason = { "Sources/SpoonjoyCore/Requests.swift" => "A picture." }
    fetch = "try await session.data(from: address)\n"
    assert_empty problems(fetch, fetches: reason)
    assert_match(/:2: /, problems(fetch * 2, fetches: reason).join)
    assert_match(/no longer fetches/, problems("", fetches: reason).join)
  end

  def test_a_written_reason_stands_in_for_a_recording_until_it_is_out_of_date
    reason = { "POST /oauth/revoke" => "The app reads only whether it worked." }
    revoke = 'formRequest(pathComponents: ["oauth", "revoke"], fields: fields)'
    assert_empty problems(revoke, not_recorded: reason)
    assert_match(/no longer sends POST \/oauth\/revoke/, problems("", not_recorded: reason).join)

    recorded = { "GET /api/v1/me" => "Not needed." }
    read = 'APIRequestSupport.privateRead(pathComponents: ["api", "v1", "me"])'
    assert_match(/GET \/api\/v1\/me is recorded now/, problems(read, not_recorded: recorded).join)
  end
end
