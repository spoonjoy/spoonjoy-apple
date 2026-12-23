# frozen_string_literal: true

# Run: ruby scripts/test/testflight_builds_test.rb
#
# The App Store workflow sends only builds it can find on main, by a tag named for the build's number. TestFlight
# cannot push such a tag: GitHub refuses GITHUB_TOKEN any new ref at a commit whose workflow files differ from the
# ones it compares them with. A deployment names a commit without making a ref, so each build that is fit for the
# App Store is recorded as one, and read back as tags in the clone that needs them.
require "minitest/autorun"
require_relative "../lib/testflight_builds"

class TestflightBuildsTest < Minitest::Test
  A = "a" * 40
  B = "b" * 40
  C = "c" * 40

  def deployment(platform, build, sha, task: TestflightBuilds::TASK)
    { "task" => task, "sha" => sha, "payload" => { "platform" => platform, "build" => build } }
  end

  def test_a_record_names_the_commit_the_platform_and_the_build_and_asks_github_for_nothing_else
    body = TestflightBuilds.deployment_body("ios", "412", A)

    assert_equal A, body[:ref]
    assert_equal "testflight-builds", body[:environment]
    assert_equal({ platform: "ios", build: 412 }, body[:payload])
    assert_equal false, body[:auto_merge], "a deployment must never merge main into the commit"
    assert_equal [], body[:required_contexts], "a deployment must not wait on the commit's checks"
  end

  def test_a_record_is_refused_without_a_whole_commit_a_known_platform_and_a_build_number
    [["tv", "412", A], ["ios", "", A], ["ios", "4x", A], ["ios", "0", A], ["mac", "412", "abc1234"]].each do |platform, build, sha|
      assert_raises(ArgumentError, "#{platform} #{build.inspect} #{sha}") { TestflightBuilds.deployment_body(platform, build, sha) }
    end
  end

  def test_recorded_builds_are_read_back_per_platform_and_anything_else_is_skipped
    recorded = TestflightBuilds.builds([
      deployment("ios", 412, A),
      { "task" => TestflightBuilds::TASK, "sha" => B, "payload" => '{"platform":"mac","build":77}' },
      deployment("ios", 413, B, task: "deploy"),
      deployment("tv", 414, B),
      deployment("ios", "415", B),
      deployment("ios", 416, "abc1234"),
      { "task" => TestflightBuilds::TASK, "sha" => C, "payload" => "{" },
      { "task" => TestflightBuilds::TASK, "sha" => C, "payload" => nil }
    ])

    assert_equal [["ios", 412, A], ["mac", 77, B]], recorded
  end

  def test_each_platform_has_its_own_tags_because_iphone_and_mac_count_builds_separately
    make, warnings = TestflightBuilds.plan([["ios", 77, A], ["mac", 77, B]], {})

    assert_equal [["testflight/ios/77", A], ["testflight/mac/77", B]], make
    assert_empty warnings
  end

  def test_a_tag_already_in_the_clone_is_kept_and_the_newest_record_of_a_number_wins
    make, warnings = TestflightBuilds.plan([["ios", 78, C], ["ios", 78, B], ["ios", 77, B], ["ios", 76, A], ["ios", 76, A]],
                                           { "testflight/ios/77" => A, "testflight/ios/76" => A })

    assert_equal [["testflight/ios/78", C]], make
    assert_equal 2, warnings.length
    assert_match(/testflight\/ios\/78 is recorded at both ccccccc and bbbbbbb/, warnings[0])
    assert_match(/testflight\/ios\/77 is tagged at aaaaaaa but recorded at bbbbbbb/, warnings[1])
  end
end
