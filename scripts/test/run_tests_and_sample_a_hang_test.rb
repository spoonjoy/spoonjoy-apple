# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "open3"
require "tmpdir"

class RunTestsAndSampleAHangTest < Minitest::Test
  SCRIPT = File.expand_path("../run-tests-and-sample-a-hang.rb", __dir__)

  def run_script(command, idle: "30")
    Dir.mktmpdir do |directory|
      sample = File.join(directory, "sample")
      File.write(sample, "#!/bin/sh\necho \"sampled $(ps -o command= -p $1)\"\n")
      FileUtils.chmod(0o755, sample)
      log = File.join(directory, "tests.log")
      environment = { "PATH" => "#{directory}:#{ENV.fetch("PATH")}", "SPOONJOY_TEST_IDLE_SECONDS" => idle }
      output, status = Open3.capture2e(environment, "ruby", SCRIPT, log, "sh", "-c", command)
      yield output, status, File.read(log)
    end
  end

  def test_output_reaches_the_log_unchanged_and_the_exit_status_is_kept
    run_script("echo passed; echo warned >&2; exit 3") do |output, status, log|
      assert_equal 3, status.exitstatus
      assert_equal "passed\nwarned\n", log
      assert_equal log, output
    end
  end

  def test_tests_that_pass_pass
    run_script("echo passed") { |_, status, _| assert_predicate status, :success? }
  end

  def test_a_command_that_crashes_fails
    run_script("kill -SEGV $$") { |_, status, _| assert_equal 128 + Signal.list["SEGV"], status.exitstatus }
  end

  def test_a_quiet_command_that_is_still_working_is_left_alone
    busy = "ruby -e 'finish = Time.now + 12; nil while Time.now < finish'"
    run_script("#{busy}; echo passed", idle: "5") do |output, status, _|
      assert_predicate status, :success?
      assert_equal "passed\n", output
    end
  end

  def test_a_hang_is_sampled_down_to_the_process_that_hangs_then_stopped_and_fails
    run_script("echo started; sleep 600 & wait", idle: "2") do |output, status, log|
      assert_equal 1, status.exitstatus
      assert_equal "started\n", log
      assert_includes output, "::error::The tests wrote nothing and did nothing for 2 seconds"
      assert_includes output, "sampled sleep 600"
    end
  end
end
