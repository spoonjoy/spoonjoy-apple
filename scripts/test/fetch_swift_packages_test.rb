#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "open3"
require "tmpdir"

# Runs scripts/fetch-swift-packages.sh against a stand-in `swift` that fails a set number of times.
class FetchSwiftPackagesTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = File.join(ROOT, "scripts/fetch-swift-packages.sh")
  ACTION = File.join(ROOT, ".github/actions/select-swift-toolchain/action.yml")

  def fetch(failures:)
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "bin")
      cache = File.join(dir, "Library/Caches/org.swift.swiftpm/repositories/partial")
      FileUtils.mkdir_p([bin, cache])
      calls = File.join(dir, "calls")
      File.write(File.join(bin, "swift"), <<~SH)
        #!/bin/bash
        echo "$*" >> "#{calls}"
        [[ "$(wc -l < "#{calls}")" -gt #{failures} ]]
      SH
      FileUtils.chmod(0o755, File.join(bin, "swift"))
      env = { "HOME" => dir, "PATH" => "#{bin}:#{ENV.fetch('PATH')}", "FETCH_RETRY_SECONDS" => "0" }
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

  def test_a_dropped_clone_is_cleared_and_fetched_again
    result = fetch(failures: 2)
    assert result[:ok], result[:output]
    assert_equal 3, result[:calls].length
    refute result[:cache]
    assert_includes result[:output], "::warning::"
  end

  def test_three_failures_fail_the_job
    result = fetch(failures: 3)
    refute result[:ok]
    assert_equal 3, result[:calls].length
    assert_includes result[:output], "::error::"
  end

  def test_every_swiftpm_job_fetches_through_it
    assert_includes File.read(ACTION), "run: scripts/fetch-swift-packages.sh"
  end
end
