# frozen_string_literal: true

# Run: ruby scripts/test/next_app_version_test.rb
#
# Every build carries the version number apple-distribution-kit gives for it. Apple closes a number once it approves
# it (error 90186, "The train version '1.3.1' is closed for new build submissions"), and main then published nothing
# until someone raised the project's number by hand (#505, #554).
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"

class NextAppVersionTest < Minitest::Test
  SCRIPT = File.expand_path("../next-app-version.sh", __dir__)

  def setup
    @dir = Dir.mktmpdir("next-app-version-")
    FileUtils.mkdir_p(File.join(@dir, "source/Spoonjoy.xcodeproj"))
    project("1.3.1", "1.3.1")
    @xcconfig = File.join(@dir, "signing.xcconfig")
    File.write(@xcconfig, "CODE_SIGN_STYLE = Manual\n")
    @kit = File.join(@dir, "kit")
    kit("echo 1.3.2")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def project(*versions)
    lines = versions.map { |version| "\t\t\t\tMARKETING_VERSION = #{version};\n" }
    File.write(File.join(@dir, "source/Spoonjoy.xcodeproj/project.pbxproj"), "// !$*UTF8*$!\n#{lines.join}")
  end

  # A stand-in for the kit: it notes its arguments, then runs body.
  def kit(body)
    File.write(@kit, "#!/usr/bin/env bash\necho \"$*\" > \"#{@dir}/kit-args\"\n#{body}\n")
    File.chmod(0o755, @kit)
  end

  def next_version(xcconfig: @xcconfig)
    Open3.capture3({ "APPLE_DISTRIBUTION_KIT_BIN" => @kit }, SCRIPT, File.join(@dir, "source"), "app.spoonjoy",
                   File.join(@dir, "config.json"), xcconfig)
  end

  def test_the_build_carries_the_number_the_kit_gives
    out, err, status = next_version
    assert status.success?, err
    assert_equal "1.3.2\n", out
    assert_equal "store next-version --bundle-id app.spoonjoy --project 1.3.1 --config #{@dir}/config.json\n",
                 File.read(File.join(@dir, "kit-args"))
    xcconfig = File.read(@xcconfig)
    assert_includes xcconfig, "CODE_SIGN_STYLE = Manual\n", "the signing settings stay"
    assert_match(/^MARKETING_VERSION = 1\.3\.2$/, xcconfig)
  end

  def test_a_project_whose_targets_disagree_is_refused
    project("1.3.1", "1.4")
    _, err, status = next_version
    refute status.success?
    assert_match(/one MARKETING_VERSION/, err)
    refute_includes File.read(@xcconfig), "MARKETING_VERSION"
  end

  def test_a_kit_that_fails_or_answers_no_number_stops_the_build
    kit("echo 'App Store Connect is down' >&2; exit 5")
    _, err, status = next_version
    refute status.success?
    assert_match(/next version number/, err)

    kit("echo soon")
    _, err, status = next_version
    refute status.success?
    assert_match(/next version number/, err)
    refute_includes File.read(@xcconfig), "MARKETING_VERSION"
  end

  def test_without_the_signing_settings_file_nothing_could_carry_the_number
    _, err, status = next_version(xcconfig: File.join(@dir, "missing.xcconfig"))
    refute status.success?
    assert_match(/xcconfig/, err)
  end
end
