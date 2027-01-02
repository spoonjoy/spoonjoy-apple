#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "open3"
require "tmpdir"
require "yaml"

# Runs scripts/fetch-swift-packages.sh against a stand-in `swift` that fails a set number of times.
class FetchSwiftPackagesTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = File.join(ROOT, "scripts/fetch-swift-packages.sh")
  ACTION = File.join(ROOT, ".github/actions/select-swift-toolchain/action.yml")

  def fetch(failures:, runner: "github-hosted", cache_path_error: false)
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "bin")
      cache = File.join(dir, "Library/Caches/org.swift.swiftpm/repositories/partial")
      FileUtils.mkdir_p([bin, cache])
      calls = File.join(dir, "calls")
      File.write(File.join(bin, "swift"), <<~SH)
        #!/bin/bash
        echo "$*" >> "#{calls}"
        if [[ #{cache_path_error} == true ]]; then
          if [[ "$*" == "package resolve" ]]; then
            echo "error: Git command config --get remote.origin.url failed: fatal: cannot change to missing repository: No such file or directory" >&2
            exit 1
          fi
          [[ "$*" == "package --disable-dependency-cache resolve" ]]
        else
          [[ "$(wc -l < "#{calls}")" -gt #{failures} ]]
        fi
      SH
      FileUtils.chmod(0o755, File.join(bin, "swift"))
      env = { "HOME" => dir, "PATH" => "#{bin}:#{ENV.fetch('PATH')}", "FETCH_RETRY_SECONDS" => "0",
              "RUNNER_ENVIRONMENT" => runner }
      output, status = Open3.capture2e(env, SCRIPT, chdir: dir)
      return { output: output, ok: status.success?, calls: File.readlines(calls, chomp: true), cache: Dir.exist?(cache) }
    end
  end

  def test_a_good_fetch_runs_once_and_keeps_the_cache
    result = fetch(failures: 0)
    assert result[:ok], result[:output]
    assert_equal ["package resolve"], result[:calls]
    assert result[:cache]
  end

  def test_a_failed_cached_fetch_retries_without_the_shared_cache
    result = fetch(failures: 2)
    assert result[:ok], result[:output]
    assert_equal 3, result[:calls].length
    assert_equal ["package resolve", "package --disable-dependency-cache resolve",
                  "package --disable-dependency-cache resolve"], result[:calls]
    assert result[:cache]
    assert_includes result[:output], "::warning::"
  end

  def test_a_missing_cache_path_is_retried_without_masking_the_fetch_error
    result = fetch(failures: 0, cache_path_error: true)
    assert result[:ok], result[:output]
    assert_equal ["package resolve", "package --disable-dependency-cache resolve"], result[:calls]
    assert_includes result[:output], "config --get remote.origin.url"
    assert result[:cache]
  end

  def test_aris_mac_keeps_the_cache_it_shares_with_his_other_work
    result = fetch(failures: 2, runner: "self-hosted")
    assert result[:ok], result[:output]
    assert_equal 3, result[:calls].length
    assert result[:cache]
  end

  # Runs the action's first step with stand-ins; `sudo` records its calls.
  def test_the_action_never_switches_the_xcode_of_aris_mac
    script = YAML.safe_load(File.read(ACTION)).dig("runs", "steps", 0, "run")
    Dir.mktmpdir do |dir|
      { "sudo" => "echo \"$*\" >> #{dir}/sudo-calls", "xcode-select" => "echo $DEVELOPER_DIR", "xcodebuild" => "true",
        "swift" => "echo Swift version 6.4" }.each do |name, body|
        File.write(File.join(dir, name), "#!/bin/bash\n#{body}\n")
        FileUtils.chmod(0o755, File.join(dir, name))
      end
      env = { "PATH" => "#{dir}:#{ENV.fetch('PATH')}", "RUNNER_ENVIRONMENT" => "self-hosted",
              "GITHUB_ENV" => File.join(dir, "env"), "GITHUB_PATH" => File.join(dir, "path") }
      output, status = Open3.capture2e(env, "bash", "-c", script)
      assert status.success?, output
      refute_path_exists File.join(dir, "sudo-calls")
      assert_includes File.read(env["GITHUB_ENV"]), "DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer"
    end
  end

  def test_three_failures_fail_the_job
    result = fetch(failures: 3)
    refute result[:ok]
    assert_equal 3, result[:calls].length
    assert_includes result[:output], "::error::"
  end

  def test_standalone_swiftpm_resolves_use_the_retry_helper
    assert_includes File.read(ACTION), "run: scripts/fetch-swift-packages.sh"
    [".github/workflows/app-intents-xray.yml", ".github/workflows/two-phones.yml"].each do |path|
      workflow = File.read(File.join(ROOT, path))
      assert_includes workflow, "scripts/fetch-swift-packages.sh"
      refute_includes workflow, "swift package resolve"
    end
  end
end
