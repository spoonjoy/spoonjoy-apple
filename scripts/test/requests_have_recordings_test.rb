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

  def problems(swift, not_recorded: {})
    Dir.mktmpdir do |root|
      { "Sources/SpoonjoyCore/Requests.swift" => swift,
        RequestRecordings::INDEX => JSON.generate(RECORDED.map { |endpoint| { name: "a", endpoint: endpoint, status: 200 } }) }.each do |file, text|
        FileUtils.mkdir_p(File.dirname(File.join(root, file)))
        File.write(File.join(root, file), text)
      end
      RequestRecordings.new(root: root, not_recorded: not_recorded).problems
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

  def test_a_request_it_cannot_read_is_a_problem
    [
      'APIRequestSupport.privateJSON(method: chosen, pathComponents: ["api", "v1", "me"], body: [:])',
      'someNewHelper(["api", "v1", "me"])',
      'APIRequestSupport.privateRead(pathComponents: mePath)',
      'APIRequestSupport.privateRead(pathComponents: base + ["me"])',
      'APIRequestSupport.privateRead(pathComponents: ["api", "v1"] + rest)',
      'APIRequestSupport.privateRead(pathComponents: ["api", "v1", isMe ? "me" : "you"])',
      'APIRequestSupport.privateRead(pathComponents: [root, "v1", "me"])',
      'try json(.patch, recipePath, excluding: [])',
      'URLRequest(url: baseURL.appending(path: "api/v1/health"))'
    ].each { |swift| assert_match(/can't tell which method and path/, problems(swift).join, swift) }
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
