# frozen_string_literal: true

# Run: ruby scripts/test/advisory_download_test.rb
require "minitest/autorun"
require "digest"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"
require_relative "../lib/advisory_download"

class AdvisoryDownloadTest < Minitest::Test
  Status = Struct.new(:success?)

  def download(*answers)
    waited = []
    result = nil
    capture_io do
      result = AdvisoryDownload.retrying("The fetch", sleeper: ->(seconds) { waited << seconds }) { ["", "HTTP 504", Status.new(answers.shift)] }
    end
    [result.last.success?, waited, answers.length]
  end

  def test_an_outage_is_tried_again_until_the_download_works
    assert_equal [true, [], 1], download(true, true)
    assert_equal [true, [5, 20], 0], download(false, false, true)
  end

  def test_three_failures_fail_the_scan
    assert_equal [false, [5, 20], 1], download(false, false, false, true)
  end

  def test_git_signs_in_to_github_only
    assert_equal({}, AdvisoryDownload.sign_in(nil))
    assert_equal({}, AdvisoryDownload.sign_in(""))
    header = lambda do |url|
      Open3.capture2(AdvisoryDownload.sign_in("secret"), "git", "config", "--get-urlmatch", "http.extraheader", url).first.strip
    end
    assert_equal "AUTHORIZATION: basic #{['x-access-token:secret'].pack('m0')}", header.call("https://github.com/rubysec/ruby-advisory-db.git")
    assert_equal "", header.call("https://example.com/rubysec/ruby-advisory-db.git")
  end

  # Runs the real scan with a gem, git and bundle whose first download each fails.
  def test_the_scan_waits_out_an_outage_and_signs_its_fetch_in
    ref = "c" * 40
    Dir.mktmpdir do |dir|
      command = lambda do |name, body|
        File.write(File.join(dir, name), "#!/bin/bash\n#{body}")
        File.chmod(0o755, File.join(dir, name))
      end
      fail_first = ->(name) { %([[ -e "#{dir}/#{name}-tried" ]] || { touch "#{dir}/#{name}-tried"; echo "HTTP 504" >&2; exit 1; }\n) }
      command.call("bundle", "echo 'bundler-audit 9.9.9'\n")
      command.call("gem", "#{fail_first.call('gem')}printf scanner > bundler-audit-9.9.9.gem\n")
      command.call("git", <<~SH)
        [[ "$*" == *rev-parse* ]] && echo #{ref}
        [[ "$*" == *" fetch "* ]] || exit 0
        #{fail_first.call('git')}
        echo "$GIT_CONFIG_VALUE_0" > "#{dir}/signed-in"
      SH
      command.call("scanner", "exit 0\n")
      File.write(File.join(dir, "no_wait.rb"), "module Kernel; def sleep(*) = 0; end\n")
      policy = { "scanner" => { "name" => "bundler-audit", "version" => "9.9.9", "gem_sha256" => Digest::SHA256.hexdigest("scanner") },
                 "allowlist" => { "max_days" => 90 },
                 "advisory_database" => { "repository" => "https://github.com/rubysec/ruby-advisory-db.git", "ref" => ref } }
      File.write(File.join(dir, "policy.yml"), YAML.dump(policy))
      File.write(File.join(dir, "allowlist.yml"), YAML.dump("advisories" => []))
      output, status = Open3.capture2e(
        { "PATH" => "#{dir}:#{ENV.fetch('PATH')}", "GITHUB_TOKEN" => "secret" },
        RbConfig.ruby, "-r", File.join(dir, "no_wait.rb"), File.expand_path("../scan-ruby-advisories.rb", __dir__),
        "--policy", File.join(dir, "policy.yml"), "--allowlist", File.join(dir, "allowlist.yml"),
        "--output", File.join(dir, "report.json"), "--scanner-command", File.join(dir, "scanner")
      )
      assert status.success?, output
      assert_path_exists File.join(dir, "gem-tried")
      assert_equal "AUTHORIZATION: basic #{['x-access-token:secret'].pack('m0')}\n", File.read(File.join(dir, "signed-in"))
    end
  end
end
