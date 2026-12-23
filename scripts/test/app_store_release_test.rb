# frozen_string_literal: true

# Run: ruby scripts/test/app_store_release_test.rb
#
# The App Store release workflow only reads. The App Store workflow (app-store.yml) is the one way a version is
# released, so nothing here sets a release type or releases a version by hand.
require "minitest/autorun"
require "stringio"
require "yaml"
require_relative "../lib/app_store_release"

class AppStoreReleaseTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  # An App Store Connect that can only be read: a write would be a NoMethodError.
  class FakeClient
    def initialize(versions: [{ "id" => "v1", "attributes" => { "appStoreState" => "WAITING_FOR_REVIEW", "releaseType" => "AFTER_APPROVAL" } }])
      @versions = versions
    end

    def get(path, _query = {})
      case path
      when "/v1/apps" then { "data" => [{ "id" => "app1" }] }
      when "/v1/apps/app1/appStoreVersions" then { "data" => @versions }
      when "/v1/apps/app1/appInfos" then { "data" => [{ "attributes" => { "state" => "WAITING_FOR_REVIEW", "appStoreAgeRating" => "FOUR_PLUS" } }] }
      end
    end
  end

  def runner(client, log)
    AppStoreRelease::Runner.new(client, bundle_id: "app.spoonjoy", platform: "IOS", version_string: "1.0", log: log)
  end

  def test_status_reports_the_state_release_type_and_age_rating
    log = StringIO.new
    runner(FakeClient.new, log).status
    assert_equal "IOS 1.0: state WAITING_FOR_REVIEW, release AFTER_APPROVAL\nAge rating (app info WAITING_FOR_REVIEW: \"FOUR_PLUS\")\n", log.string
  end

  def test_a_missing_version_is_an_error
    error = assert_raises(AppStoreListing::Error) { runner(FakeClient.new(versions: []), StringIO.new).status }
    assert_match(/No IOS version 1.0/, error.message)
  end

  def test_nothing_here_writes_to_app_store_connect
    workflow = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/app-store-release.yml")), aliases: true)
    inputs = workflow.fetch(true).fetch("workflow_dispatch").fetch("inputs")
    assert_equal %w[status review-messages crash-diagnostics submission-diagnostics], inputs.fetch("action").fetch("options")
    refute inputs.key?("confirm")
    [File.join(ROOT, "scripts/app-store-release.rb"), File.join(ROOT, "scripts/lib/app_store_release.rb")].each do |path|
      refute_match(/\.(patch|post|delete)\(|--apply|set-release-type/, File.read(path), path)
    end
  end
end
