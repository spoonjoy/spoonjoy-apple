# frozen_string_literal: true

require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "tmpdir"
require "yaml"

# Runs scripts/released-self-hosted-server.sh against a stand-in registry and `gh`.
class ReleasedSelfHostedServerTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = File.join(ROOT, "scripts/released-self-hosted-server.sh")
  SHA = "462f1db#{"0" * 33}"

  def run_script(version: "2026.12.27-462f1db", sha: SHA, refuse: nil)
    Dir.mktmpdir do |dir|
      replies = {
        "token?scope=repository:spoonjoy/spoonjoy:pull" => { token: "t" },
        "manifests/latest" => { manifests: [
          { digest: "sha256:proof", platform: { os: "unknown" } }, { digest: "sha256:linux", platform: { os: "linux" } }
        ] },
        "manifests/sha256:linux" => { config: { digest: "sha256:config" } },
        "blobs/sha256:config" => { config: { Labels: { "org.opencontainers.image.version" => version }.compact } }
      }
      File.write(File.join(dir, "replies.json"), JSON.generate(replies))
      write_tool(dir, "curl", <<~RUBY)
        url = ARGV.last
        exit 22 if #{refuse.inspect} && url.include?(#{refuse.inspect})
        key, reply = JSON.parse(File.read(File.join(__dir__, "replies.json"))).find { |path, _| url.end_with?("/" + path) }
        abort "no reply for \#{url}" unless key
        abort "no login for \#{url}" unless key.start_with?("token") || ARGV.include?("Authorization: Bearer t")
        puts JSON.generate(reply)
      RUBY
      write_tool(dir, "gh", <<~RUBY)
        abort "asked for \#{ARGV}" unless ARGV[0, 2] == ["api", "repos/spoonjoy/spoonjoy-v2/commits/462f1db"]
        puts #{sha.inspect}
      RUBY
      Open3.capture3({ "PATH" => "#{dir}:#{ENV.fetch("PATH")}" }, SCRIPT)
    end
  end

  def write_tool(dir, name, body)
    path = File.join(dir, name)
    File.write(path, "#!#{RbConfig.ruby}\nrequire \"json\"\n#{body}")
    FileUtils.chmod(0o755, path)
  end

  def test_prints_only_the_commit_the_released_image_was_built_from
    out, err, status = run_script
    assert status.success?, err
    assert_equal "#{SHA}\n", out
    assert_includes err, "2026.12.27-462f1db"
  end

  def test_fails_when_the_version_names_no_commit
    ["dev", "2026.12.27", "2026.12.27-main", nil].each do |version|
      out, _err, status = run_script(version: version)
      refute status.success?, "accepted #{version.inspect}"
      assert_empty out
    end
  end

  def test_fails_when_any_read_is_refused
    ["token?", "manifests/latest", "manifests/sha256:linux", "blobs/"].each do |path|
      out, _err, status = run_script(refuse: path)
      refute status.success?, "went on without #{path}"
      assert_empty out
    end
  end

  def test_fails_when_github_has_no_such_commit
    out, _err, status = run_script(sha: "")
    refute status.success?
    assert_empty out
  end

  def test_the_walk_checks_out_the_commit_this_finds
    steps = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/self-hosted-server.yml")), aliases: true)
                .fetch("jobs").fetch("self-hosted-journey").fetch("steps")
    find = steps.index { |step| step["run"].to_s.include?("scripts/released-self-hosted-server.sh") }
    checkout = steps.index { |step| step.dig("with", "repository") == "spoonjoy/spoonjoy-v2" }
    assert_operator find, :<, checkout
    assert_equal "${{ steps.#{steps[find].fetch("id")}.outputs.sha }}", steps[checkout].dig("with", "ref")
  end
end
