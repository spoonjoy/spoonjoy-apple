#!/usr/bin/env ruby
# frozen_string_literal: true

require "json"
require "open3"
require "pathname"
require "tmpdir"

ROOT = Pathname.new(__dir__).join("..").expand_path
COVERAGE_SCRIPT = ROOT.join("scripts/enforce-swift-coverage.rb")
WARNING_SCRIPT = ROOT.join("scripts/fail-on-warning.rb")
WORKFLOW = ROOT.join(".github/workflows/native.yml")

@failures = []

def record_failure(message)
  @failures << message
end

def run_command(*args)
  stdout, stderr, status = Open3.capture3(*args)
  [status.success?, stdout, stderr]
end

def write_coverage_json(path, percent:)
  covered = percent == 100.0 ? 10 : 9
  payload = {
    "data" => [
      {
        "files" => [
          {
            "filename" => ROOT.join("Sources/SpoonjoyCore/Foo.swift").to_s,
            "summary" => {
              "lines" => {
                "count" => 10,
                "covered" => covered,
                "percent" => percent
              }
            }
          },
          {
            "filename" => ROOT.join("Tests/SpoonjoyCoreTests/FooTests.swift").to_s,
            "summary" => {
              "lines" => {
                "count" => 10,
                "covered" => 0,
                "percent" => 0.0
              }
            }
          }
        ]
      }
    ]
  }
  path.write(JSON.pretty_generate(payload))
end

def check_coverage_script_behavior
  unless COVERAGE_SCRIPT.file?
    record_failure("#{COVERAGE_SCRIPT.relative_path_from(ROOT)} is missing")
    return
  end

  Dir.mktmpdir("spoonjoy-coverage-contract") do |dir|
    dir_path = Pathname.new(dir)
    passing_json = dir_path.join("passing.json")
    failing_json = dir_path.join("failing.json")
    missing_json = dir_path.join("missing.json")
    write_coverage_json(passing_json, percent: 100.0)
    write_coverage_json(failing_json, percent: 90.0)

    passing, = run_command(
      "ruby",
      COVERAGE_SCRIPT.to_s,
      "--coverage-json", passing_json.to_s,
      "--minimum", "100",
      "--include", "Sources/SpoonjoyCore"
    )
    record_failure("coverage script must pass when included files are at 100%") unless passing

    below_threshold, below_stdout, below_stderr = run_command(
      "ruby",
      COVERAGE_SCRIPT.to_s,
      "--coverage-json", failing_json.to_s,
      "--minimum", "100",
      "--include", "Sources/SpoonjoyCore"
    )
    if below_threshold
      record_failure("coverage script must fail below the minimum threshold")
    elsif !("#{below_stdout}\n#{below_stderr}".match?(/below|threshold|90/i))
      record_failure("coverage script below-threshold failure should explain the measured shortfall")
    end

    missing, missing_stdout, missing_stderr = run_command(
      "ruby",
      COVERAGE_SCRIPT.to_s,
      "--coverage-json", missing_json.to_s,
      "--minimum", "100",
      "--include", "Sources/SpoonjoyCore"
    )
    if missing
      record_failure("coverage script must fail when coverage JSON is missing")
    elsif !("#{missing_stdout}\n#{missing_stderr}".match?(/missing|not found|no such file/i))
      record_failure("coverage script missing-file failure should name the missing coverage JSON")
    end
  end
end

def check_warning_script_behavior
  unless WARNING_SCRIPT.file?
    record_failure("#{WARNING_SCRIPT.relative_path_from(ROOT)} is missing")
    return
  end

  Dir.mktmpdir("spoonjoy-warning-contract") do |dir|
    dir_path = Pathname.new(dir)
    clean_log = dir_path.join("clean.log")
    warning_log = dir_path.join("warning.log")
    scaler_diagnostic_log = dir_path.join("scaler-diagnostic.log")
    generic_io_service_diagnostic_log = dir_path.join("generic-io-service-diagnostic.log")
    other_driver_diagnostic_log = dir_path.join("other-driver-diagnostic.log")
    benign_failure_language_log = dir_path.join("benign-failure-language.log")
    clean_log.write("Build complete! (0.20s)\nTest run passed.\n")
    warning_log.write("Sources/SpoonjoyCore/Foo.swift:12:8: warning: variable was never mutated\n")
    scaler_diagnostic_log.write("IOServiceMatchingfailed for: AppleM2ScalerParavirtDriver\n")
    generic_io_service_diagnostic_log.write("IOServiceMatchingfailed\n")
    other_driver_diagnostic_log.write("IOServiceMatchingfailed for: UnexpectedScalerDriver\n")
    benign_failure_language_log.write("Test \"failed upload remains queued\" passed\n")
    app_intents_log = dir_path.join("app-intents-skipped.log")
    app_intents_log.write("2026-11-07 22:07:59.477 appintentsmetadataprocessor[17242:51798] warning: Metadata extraction skipped, no AppIntents.framework dependency found\n")
    other_app_intents_log = dir_path.join("app-intents-other.log")
    other_app_intents_log.write("2026-11-07 22:07:59.477 appintentsmetadataprocessor[17242:51798] warning: Unable to find AppShortcutsProvider\n")
    app_intents_skipped, = run_command("ruby", WARNING_SCRIPT.to_s, "--log", app_intents_log.to_s)
    record_failure("warning script must allow App Intents' metadata-skipped note") unless app_intents_skipped
    other_app_intents, = run_command("ruby", WARNING_SCRIPT.to_s, "--log", other_app_intents_log.to_s)
    record_failure("warning script must fail on any other App Intents warning") if other_app_intents

    clean, = run_command("ruby", WARNING_SCRIPT.to_s, "--log", clean_log.to_s)
    record_failure("warning script must pass a warning-free log") unless clean

    warned, warned_stdout, warned_stderr = run_command("ruby", WARNING_SCRIPT.to_s, "--log", warning_log.to_s)
    if warned
      record_failure("warning script must fail on branch-source warnings")
    elsif !("#{warned_stdout}\n#{warned_stderr}".match?(/warning/i))
      record_failure("warning script failure should report the warning line")
    end

    # Parallel tests interleave stderr into stdout, so the probe can land mid-line (#521's Swift tests).
    spliced_scaler_log = dir_path.join("spliced-scaler.log")
    spliced_scaler_log.write("◇ Test case passing 1 argument colour → Day.paper = cookboIOServiceMatchingfailed for: AppleM2ScalerParavirtDriver\n")
    spliced_other_log = dir_path.join("spliced-other.log")
    spliced_other_log.write("◇ Test case cookboIOServiceMatchingfailed for: UnexpectedScalerDriver\n")
    spliced_scaler, = run_command("ruby", WARNING_SCRIPT.to_s, "--log", spliced_scaler_log.to_s)
    record_failure("warning script must allow the scaler probe spliced into another line") unless spliced_scaler
    spliced_other, = run_command("ruby", WARNING_SCRIPT.to_s, "--log", spliced_other_log.to_s)
    record_failure("warning script must fail on another driver's probe spliced into a line") if spliced_other

    scaler_diagnostic, = run_command(
      "ruby",
      WARNING_SCRIPT.to_s,
      "--log",
      scaler_diagnostic_log.to_s
    )
    unless scaler_diagnostic
      record_failure("warning script must allowlist only the exact Apple M2 scaler virtualization diagnostic")
    end

    generic_diagnostic, generic_stdout, generic_stderr = run_command(
      "ruby",
      WARNING_SCRIPT.to_s,
      "--log",
      generic_io_service_diagnostic_log.to_s
    )
    if generic_diagnostic
      record_failure("warning script must fail on a generic IOServiceMatchingfailed diagnostic")
    elsif !("#{generic_stdout}\n#{generic_stderr}".include?("IOServiceMatchingfailed"))
      record_failure("warning script failure should report a generic IOServiceMatchingfailed diagnostic")
    end

    other_driver_diagnostic, other_driver_stdout, other_driver_stderr = run_command(
      "ruby",
      WARNING_SCRIPT.to_s,
      "--log",
      other_driver_diagnostic_log.to_s
    )
    if other_driver_diagnostic
      record_failure("warning script must fail when IOServiceMatchingfailed names another driver")
    elsif !("#{other_driver_stdout}\n#{other_driver_stderr}".include?("UnexpectedScalerDriver"))
      record_failure("warning script failure should report the unexpected IOService driver")
    end

    benign_failure_language, = run_command(
      "ruby",
      WARNING_SCRIPT.to_s,
      "--log",
      benign_failure_language_log.to_s
    )
    unless benign_failure_language
      record_failure("warning script must pass expected test output containing benign failure language")
    end
  end
end

def check_workflow_wiring
  unless WORKFLOW.file?
    record_failure("#{WORKFLOW.relative_path_from(ROOT)} is missing")
    return
  end

  workflow = WORKFLOW.read

  if workflow.include?("swift test --enable-code-coverage --show-codecov-path")
    record_failure("workflow must not combine coverage generation with --show-codecov-path")
  end

  unless workflow.include?("swift build --build-tests --enable-code-coverage -Xswiftc -warnings-as-errors")
    record_failure("workflow must build the package for coverage with warnings as errors")
  end

  unless workflow.include?("swift test --skip-build --enable-code-coverage --disable-xctest --parallel")
    record_failure("workflow must run the SwiftPM coverage generator on that build")
  end

  unless workflow.include?("swift test --show-codecov-path")
    record_failure("workflow must locate coverage JSON with a separate swift test --show-codecov-path step")
  end

  unless workflow.include?("ruby scripts/enforce-swift-coverage.rb --coverage-json")
    record_failure("workflow must run scripts/enforce-swift-coverage.rb")
  end

  unless workflow.include?("ruby scripts/fail-on-warning.rb --log")
    record_failure("workflow must run scripts/fail-on-warning.rb against saved logs")
  end
end

check_coverage_script_behavior
check_warning_script_behavior
check_workflow_wiring

if @failures.any?
  warn "FAIL: coverage/warning contract is not satisfied"
  @failures.each { |failure| warn "- #{failure}" }
  exit 1
end

puts "coverage/warning contract ok"
