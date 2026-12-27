# frozen_string_literal: true

# Run: ruby scripts/test/testflight_builds_test.rb
#
# The App Store workflow sends only builds it can find on main, by a tag named for the build's number. TestFlight
# cannot push such a tag: GitHub refuses GITHUB_TOKEN any new ref at a commit whose workflow files differ from the
# ones it compares them with. A deployment names a commit without making a ref, so each build that is fit for the
# App Store is recorded as one, and read back as tags in the clone that needs them.
require "minitest/autorun"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"
require_relative "../lib/github_outage"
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

  # A small GitHub that keeps deployments and their statuses in $GH_STATE/records. $GH_FAIL picks the calls that fail:
  # "<n> <when> <message>" fails call n, and "0 ..." fails every call. "after" saves the write first, as a lost reply does.
  GH = <<~'RUBY'
    #!/usr/bin/env ruby
    require "json"
    state = ENV.fetch("GH_STATE")
    path = File.join(state, "records")
    records = File.exist?(path) ? JSON.parse(File.read(path)) : []
    body = ARGV.include?("--input") ? JSON.parse($stdin.read) : nil
    url = ARGV.find { |argument| argument.start_with?("repos/") }
    id = url[%r{deployments/(\d+)/statuses}, 1]&.to_i
    write = body || ARGV.include?("state=success")
    kind = "#{write ? 'write' : 'read'} #{id ? 'status' : 'record'}"
    File.write(File.join(state, "calls"), "#{kind}\n", mode: "a")
    fail_call, moment, message = ENV["GH_FAIL"].to_s.split(" ", 3)
    failing = fail_call && [0, File.readlines(File.join(state, "calls")).size].include?(fail_call.to_i)
    refuse = -> { warn message; exit 1 }
    refuse.call if failing && moment == "before"
    case kind
    when "read record" then answer = records.reverse.map { |record| JSON.generate(record) }.join("\n")
    when "read status" then answer = JSON.generate(records.find { |record| record["id"] == id }["statuses"])
    when "write record"
      records << { "id" => records.size + 1, "sha" => body["ref"], "task" => body["task"], "payload" => body["payload"], "statuses" => [] }
      answer = JSON.generate("id" => records.size)
    when "write status" then records.find { |record| record["id"] == id }["statuses"] << { "state" => "success" }
    end
    File.write(path, JSON.generate(records)) if write
    refuse.call if failing
    puts answer unless answer.to_s.empty?
  RUBY

  OUTAGE = "gh: Server Error (HTTP 502)"
  BOTH = [["ios", 273, A, 1], ["mac", 182, A, 1]].freeze

  # Runs testflight.yml's own step. Returns whether it passed, the records left as [platform, build, sha, statuses], the
  # calls made, the seconds waited and the log.
  def record_builds(fail: nil, records: [])
    workflow = YAML.safe_load(File.read(File.expand_path("../../.github/workflows/testflight.yml", __dir__)), aliases: true)
    step = workflow.dig("jobs", "record-builds", "steps").find { |found| found["name"] == "Record each build" }
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "gh"), GH, perm: 0o755)
      File.write(File.join(dir, "records"), JSON.generate(records))
      File.write(File.join(dir, "no_wait.rb"), "module Kernel\n  def sleep(s) = File.write(#{File.join(dir, 'waits').inspect}, \"\#{s}\\n\", mode: 'a')\nend\n")
      env = { "PATH" => "#{dir}:#{File.dirname(RbConfig.ruby)}:#{ENV.fetch('PATH')}", "RUBYOPT" => "-r#{dir}/no_wait.rb", "GH_STATE" => dir,
              "GH_FAIL" => fail, "GITHUB_REPOSITORY" => "o/r", "GITHUB_STEP_SUMMARY" => File.join(dir, "summary"),
              "SOURCE_SHA" => A, "IOS_BUILD" => "273", "MAC_BUILD" => "182", "LAUNCH_SMOKE" => "success" }
      log, status = Open3.capture2e(env, "bash", "-c", step.fetch("run"), chdir: File.expand_path("../..", __dir__))
      lines = ->(name) { File.exist?(File.join(dir, name)) ? File.readlines(File.join(dir, name), chomp: true) : [] }
      left = JSON.parse(File.read(File.join(dir, "records"))).map do |record|
        [record["payload"]["platform"], record["payload"]["build"], record["sha"], record["statuses"].size]
      end
      [status.success?, left, lines.call("calls"), lines.call("waits").map(&:to_i), log]
    end
  end

  def test_each_build_is_recorded_once_with_its_status
    passed, records, calls, waits, log = record_builds
    assert passed, log
    assert_equal BOTH, records
    assert_equal ["read record", "write record", "write status"] * 2, calls
    assert_empty waits
  end

  # Six calls record the two builds. A write is tried both ways: refused, and saved with the reply lost.
  def test_one_outage_at_any_call_still_leaves_one_record_of_each_build
    (1..6).each do |call|
      %w[before after].each do |moment|
        passed, records, _calls, waits, log = record_builds(fail: "#{call} #{moment} #{OUTAGE}")
        assert passed, "call #{call} #{moment}: #{log}"
        assert_equal BOTH, records, "call #{call} #{moment}"
        assert_equal [5], waits
      end
    end
  end

  def test_an_outage_that_does_not_end_fails_after_the_last_wait
    passed, records, calls, waits, log = record_builds(fail: "0 before #{OUTAGE}")
    refute passed
    assert_empty records
    assert_equal ["read record"] * 4, calls
    assert_equal GitHubOutage::WAITS, waits
    assert_match(/::error::Cannot record this build: .*HTTP 502/, log)
  end

  def test_any_other_refusal_fails_at_once
    [1, 2, 3].each do |call|
      passed, _records, calls, waits, log = record_builds(fail: "#{call} before gh: Resource not accessible by integration (HTTP 403)")
      refute passed
      assert_equal call, calls.size
      assert_empty waits
      assert_match(/::error::Cannot record this build: .*HTTP 403/, log)
    end
  end

  def test_a_build_recorded_at_another_commit_is_never_recorded_over
    other = { "id" => 1, "sha" => B, "task" => TestflightBuilds::TASK, "payload" => { "platform" => "ios", "build" => 273 }, "statuses" => [{ "state" => "success" }] }
    passed, records, calls, _waits, log = record_builds(records: [other])
    refute passed
    assert_equal [["ios", 273, B, 1]], records
    assert_equal ["read record"], calls
    assert_match(/already recorded at #{B}/, log)
  end

  # The Mac's 273 is not the iPhone's, and neither is an earlier iPhone build.
  def test_records_of_other_builds_do_not_count
    others = [["ios", 272], ["mac", 273]].map.with_index(1) do |(platform, build), id|
      { "id" => id, "sha" => B, "task" => TestflightBuilds::TASK, "payload" => { "platform" => platform, "build" => build }, "statuses" => [{ "state" => "success" }] }
    end
    passed, records, _calls, _waits, log = record_builds(records: others)
    assert passed, log
    assert_equal [["ios", 272, B, 1], ["mac", 273, B, 1], *BOTH], records
  end

  def test_a_second_run_of_the_step_writes_nothing_new
    done = [["ios", 273], ["mac", 182]].map.with_index(1) do |(platform, build), id|
      { "id" => id, "sha" => A, "task" => TestflightBuilds::TASK, "payload" => { "platform" => platform, "build" => build }, "statuses" => [{ "state" => "inactive" }, { "state" => "success" }] }
    end
    passed, _records, calls, _waits, log = record_builds(records: done)
    assert passed, log
    assert_equal ["read record", "read status"] * 2, calls
  end
end
