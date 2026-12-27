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
        abort "HTTP 422: No commit found" unless #{sha.inspect}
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
    [nil, ""].each do |sha|
      out, _err, status = run_script(sha: sha)
      refute status.success?, "accepted #{sha.inspect}"
      assert_empty out
    end
  end

  def steps
    @steps ||= YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/self-hosted-server.yml")), aliases: true)
                   .fetch("jobs").fetch("self-hosted-journey").fetch("steps")
  end

  def test_the_walk_checks_out_the_commit_this_finds
    find = steps.index { |step| step["run"].to_s.include?("scripts/released-self-hosted-server.sh") }
    checkout = steps.index { |step| step.dig("with", "repository") == "spoonjoy/spoonjoy-v2" }
    assert_operator find, :<, checkout
    assert_equal "${{ steps.#{steps[find].fetch("id")}.outputs.sha }}", steps[checkout].dig("with", "ref")
  end

  # Runs the walk's own start step, up to its account step, with a stand-in server that reports `running`.
  def start_server(released:, running:)
    step = steps.find { |candidate| candidate["name"].to_s.start_with?("Start the self-hosted server") }
    assert_equal "${{ steps.server.outputs.sha }}", step.dig("env", "RELEASED_SHA")
    assert_equal "off", step.dig("env", "SPOONJOY_PUSH_RELAY_URL")
    Dir.mktmpdir do |dir|
      write_tool(dir, "curl", <<~RUBY)
        url = ARGV.last
        puts JSON.generate(data: { sourceSha: #{running.inspect} }) if url == "http://spoonjoy/api/v1/health"
        print "404" if url == "http://other/api/v1/health"
      RUBY
      %w[node python3 nohup].each { |name| write_tool(dir, name, "") }
      env = { "PATH" => "#{dir}:#{ENV.fetch("PATH")}", "RUNNER_TEMP" => dir, "GITHUB_WORKSPACE" => dir, "RELEASED_SHA" => released,
              "SERVER_URL" => "http://spoonjoy", "NOT_SPOONJOY_URL" => "http://other" }
      Open3.capture2e(env, "bash", "-c", step.fetch("run"))
    end
  end

  def test_the_walk_goes_on_only_with_the_released_server
    out, status = start_server(released: SHA, running: SHA)
    assert status.success?, out
    [[SHA, "f" * 40], ["", "f" * 40], ["", ""]].each do |released, running|
      out, status = start_server(released: released, running: running)
      refute status.success?, "went on with #{running.inspect} for #{released.inspect}"
      assert_includes out, "not the released"
    end
  end

  # Runs the walk's own build step in a checkout of its own, with GITHUB_SHA naming the app's commit as Actions does.
  def test_the_server_is_built_to_report_its_own_commit
    step = steps.find { |candidate| candidate["name"] == "Build the self-hosted server" }
    assert_equal ".ci/spoonjoy-v2", step.fetch("working-directory")
    Dir.mktmpdir do |dir|
      server = File.join(dir, "server")
      FileUtils.mkdir_p([File.join(server, "self-host"), File.join(server, "build/server")])
      git = ["git", "-C", server, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"]
      system(*git, "init", "-q", exception: true)
      system(*git, "commit", "-q", "--allow-empty", "-m", "server", exception: true)
      head = Open3.capture2(*git, "rev-parse", "HEAD").first.strip
      write_tool(dir, "pnpm", 'File.write(File.join(__dir__, "built-as"), ENV["SPOONJOY_SOURCE_SHA"].to_s) if ARGV == %w[run build]')
      %w[corepack npm].each { |name| write_tool(dir, name, "") }
      out, status = Open3.capture2e({ "PATH" => "#{dir}:#{ENV.fetch("PATH")}", "GITHUB_SHA" => "a" * 40 },
                                    "bash", "-c", step.fetch("run"), chdir: server)
      assert status.success?, out
      assert_equal head, File.read(File.join(dir, "built-as"))
    end
  end
end
