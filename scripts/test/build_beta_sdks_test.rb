# frozen_string_literal: true

# Run: ruby scripts/test/build_beta_sdks_test.rb
#
# Runs scripts/build-beta-sdks.rb against made-up Xcodes, with stand-ins for the commands it calls.
require "fileutils"
require "minitest/autorun"
require "open3"
require "tmpdir"

class BuildBetaSDKsTest < Minitest::Test
  SCRIPT = File.expand_path("../build-beta-sdks.rb", __dir__)
  STAND_INS = {
    "defaults" => 'cat "$2.$3"',
    "sudo" => 'printf "%s" "$3" > "$STATE/selected"',
    "xcrun" => "echo 27.9",
    "xcodebuild" => <<~'SH'
      xcode="$(cat "$STATE/selected")"
      case "$*" in
        -version) echo "Xcode at $xcode" ;;
        *-showBuildSettings*) [ -e "$xcode/guard-off" ] || echo "    SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG SPOONJOY_IOS_27_1_SDK" ;;
        *)
          basename "$xcode" >> "$STATE/built"
          [ ! -e "$xcode/hangs" ] || { sleep 60 & wait; }
          [ ! -e "$xcode/leaves-a-helper" ] || { perl -MPOSIX -e 'setsid(); sleep 30' & exit 0; }
          [ ! -e "$xcode/warns" ] || echo "File.swift:1:1: warning: deprecated"
          [ ! -e "$xcode/breaks" ] || exit 65
          while [ "$1" != "-derivedDataPath" ]; do shift; done
          mkdir -p "$2/Products/Spoonjoy.app"
          [ -e "$xcode/no-hinge" ] || echo HingeFoldReader > "$2/Products/Spoonjoy.app/Spoonjoy"
          ;;
      esac
    SH
  }.freeze

  def setup
    @dir = Dir.mktmpdir
    %w[bin apps work].each { |name| FileUtils.mkdir_p(File.join(@dir, name)) }
    STAND_INS.each do |name, body|
      path = File.join(@dir, "bin", name)
      File.write(path, "#!/bin/bash\n#{body}\n")
      File.chmod(0o755, path)
    end
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def xcode(name, version, build, *traits)
    app = File.join(@dir, "apps", "Xcode_#{name}.app")
    FileUtils.mkdir_p(File.join(app, "Contents"))
    File.write(File.join(app, "Contents/Info.CFBundleShortVersionString"), version)
    File.write(File.join(app, "Contents/version.ProductBuildVersion"), build)
    traits.each { |trait| FileUtils.touch(File.join(app, trait)) }
  end

  def build(minutes: 1)
    summary = File.join(@dir, "summary.md")
    env = { "PATH" => "#{@dir}/bin:#{ENV.fetch('PATH')}", "STATE" => @dir, "GITHUB_STEP_SUMMARY" => summary }
    out, status = Open3.capture2e(env, "ruby", SCRIPT, "--applications", "#{@dir}/apps", "--work-dir", "#{@dir}/work", "--minutes-per-build", minutes.to_s)
    built = File.join(@dir, "built")
    [status.exitstatus, out, File.exist?(summary) ? File.read(summary) : "", File.exist?(built) ? File.readlines(built, chomp: true) : []]
  end

  def test_builds_the_newest_bundle_of_every_version_from_27_1
    xcode("26.4", "26.4", "17E1")
    xcode("27.0", "27.0", "18A1")
    xcode("27.1", "27.1", "18B1")
    xcode("27.2_beta", "27.2", "18C1a")
    xcode("27.2_beta_2", "27.2", "18C2a")
    xcode("28.0_beta", "28.0", "19A1")
    File.symlink(File.join(@dir, "gone.app"), File.join(@dir, "apps/Xcode_27.3_beta.app"))
    code, out, summary, built = build
    assert_equal 0, code, out
    assert_equal %w[Xcode_27.1.app Xcode_27.2_beta_2.app Xcode_28.0_beta.app], built
    assert_equal 3, summary.scan("| Passed |").size
    assert_empty Dir[File.join(@dir, "work/beta-dd-*")], "each version's products are gone before the next build"
  end

  def test_the_newest_build_wins_whatever_its_bundle_is_called
    [%w[27D5021f 27D41], %w[27D41 27D100], %w[27D5012e 27D5021f]].each_with_index do |(older, newer), index|
      xcode("27.#{index + 1}_a", "27.#{index + 1}", older)
      xcode("27.#{index + 1}_b", "27.#{index + 1}", newer)
      xcode("28.#{index + 1}_a", "28.#{index + 1}", newer)
      xcode("28.#{index + 1}_b", "28.#{index + 1}", older)
    end
    code, out, _, built = build
    assert_equal 0, code, out
    assert_equal %w[27.1_b 27.2_b 27.3_b 28.1_a 28.2_a 28.3_a].map { |name| "Xcode_#{name}.app" }, built
  end

  def test_each_kind_of_failure_is_named_and_the_later_versions_still_build
    %w[breaks warns guard-off no-hinge].each.with_index(1) { |trait, minor| xcode("27.#{minor}", "27.#{minor}", "18B#{minor - 1}", trait) }
    xcode("27.9", "27.9", "18Z1")
    code, out, summary, built = build
    assert_equal 1, code, out
    assert_includes built, "Xcode_27.9.app"
    assert_match(/\| 27\.1 \| 18B0 \| The build failed \(exit 65\)/, summary)
    assert_match(/\| 27\.2 \| 18B1 \| The check for warnings failed/, summary)
    assert_match(/\| 27\.3 \| 18B2 \| The hinge guard/, summary)
    assert_match(/\| 27\.4 \| 18B3 \| Finding the hinge code/, summary)
    assert_match(/\| 27\.9 \| 18Z1 \| Passed/, summary)
    assert_includes out, "::error title=Beta SDK build (27.1)::"
  end

  # The limit is short, so a slow machine can run out of it before the build starts, or in the last version. What matters
  # is that neither kind of hang stops the script.
  def test_a_version_that_hangs_is_stopped_and_every_later_one_still_gets_a_result
    xcode("27.1", "27.1", "18B1", "hangs")
    xcode("27.2", "27.2", "18C1", "leaves-a-helper")
    xcode("27.3", "27.3", "18D1")
    code, out, summary, = build(minutes: 0.1)
    assert_equal 1, code, out
    assert_match(/\| 27\.1 .*was still going/, summary)
    assert_match(/\| 27\.2 .*was still going/, summary)
    assert_match(/\| 27\.3 \| 18D1 \|/, summary)
  end

  def test_finding_no_xcode_fails
    xcode("27.0", "27.0", "18A1")
    code, out, = build
    assert_equal 1, code
    assert_includes out, "No Xcode 27.1 or newer"
  end
end
