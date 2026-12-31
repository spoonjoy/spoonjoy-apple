# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "open3"
require "tmpdir"

class RunTestsAndSampleAHangTest < Minitest::Test
  SCRIPT = File.expand_path("../run-tests-and-sample-a-hang.rb", __dir__)

  def run_script(command, idle: "30", sampling: 0)
    Dir.mktmpdir do |directory|
      sample = File.join(directory, "sample")
      File.write(sample, "#!/bin/sh\necho \"sampled $(ps -o command= -p $1)\"\nsleep #{sampling}\n")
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

  # Never a whole second of work between two checks, as on a crowded Mac.
  def test_a_quiet_command_that_is_slowly_working_is_left_alone
    slow = <<~RUBY
      finish = Time.now + 12
      while Time.now < finish
        burn = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) + 0.5
        nil while Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) < burn
        sleep 0.4
      end
    RUBY
    run_script("ruby -e '#{slow}'; echo passed", idle: "5") do |output, status, _|
      assert_predicate status, :success?
      refute_includes output, "::error::"
    end
  end

  def test_tests_that_end_while_they_are_sampled_keep_their_output_and_result
    run_script("sleep 6; echo passed", idle: "2", sampling: 5) do |output, status, log|
      assert_predicate status, :success?
      assert_equal "passed\n", log
      refute_includes output, "::error::"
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
