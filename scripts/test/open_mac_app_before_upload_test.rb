# frozen_string_literal: true

require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "tmpdir"

# Runs scripts/ci-publish-mac-app-store.sh with a stand-in for the kit, the packaging and the check that opens the app.
# testflight.yml records a Mac build for the App Store only when that script leaves a publish summary (#757).
class OpenMacAppBeforeUploadTest < Minitest::Test
  PUBLISH = File.expand_path("../ci-publish-mac-app-store.sh", __dir__)

  KIT = <<~'SH'
    #!/usr/bin/env bash
    case "$*" in
      *altool-upload*) echo upload >> "$CALLS"; echo '{}' ;;
      *"--path /v1/apps "*) echo '{"result":{"data":[{"id":"1"}]}}' ;;
      *) echo '{"result":{"data":[{"id":"b7","attributes":{"version":"7","processingState":"VALID"}}]}}' ;;
    esac
  SH

  # Returns whether the script passed, the steps it took in order, whether it left a summary, and its log.
  # `opens` is the check's exit status, or nil when the check is missing.
  def publish(opens:)
    Dir.mktmpdir do |dir|
      control, source = %w[control source].map { |name| File.join(dir, name) }
      calls = File.join(dir, "calls")
      script(control, "ci-publish-mac-app-store.sh", File.read(PUBLISH))
      script(control, "next-app-version.sh", "#!/bin/sh\necho 1.0\n")
      script(control, "open-mac-app.sh", "#!/bin/sh\necho \"open ${1#\"$SPOONJOY_MAC_SOURCE_ROOT\"/}\" >> \"$CALLS\"\nexit #{opens}\n") if opens
      script(source, "apple-distribution-kit.sh", KIT)
      script(source, "check-apple-distribution-kit.sh", "#!/bin/sh\n")
      script(source, "package-mac-app-store.sh", <<~'SH')
        #!/usr/bin/env bash
        echo package >> "$CALLS"
        mkdir -p "$SPOONJOY_MAC_SOURCE_ROOT/build/apple/mac/app-store"
        touch "$SPOONJOY_MAC_SOURCE_ROOT/build/apple/mac/app-store/Spoonjoy.pkg"
      SH
      FileUtils.mkdir_p(File.join(source, "distribution"))
      File.write(File.join(source, "distribution/apple-distribution.json"), JSON.generate("team" => { "providerPublicId" => "p" }))
      key = File.join(dir, "key.p8")
      File.write(key, "")
      config = File.join(dir, "config.json")
      File.write(config, JSON.generate("keyId" => "k", "issuerId" => "i", "privateKeyPath" => key))
      commit = "git init -q && git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m t && git rev-parse HEAD"
      sha, = Open3.capture2("bash", "-c", commit, chdir: source)

      env = { "CALLS" => calls, "KIT_WHY" => "test", "SPOONJOY_MAC_SOURCE_ROOT" => source, "SPOONJOY_MAC_SOURCE_SHA" => sha.strip,
              "SPOONJOY_MAC_BUILD_NUMBER" => "7", "APPLE_DISTRIBUTION_KIT_CONFIG" => config,
              "SPOONJOY_MAC_ARTIFACT_DIR" => File.join(dir, "artifacts"), "SPOONJOY_MAC_SIGNING_XCCONFIG" => nil }
      log, status = Open3.capture2e(env, "bash", File.join(control, "scripts/ci-publish-mac-app-store.sh"))
      steps = File.exist?(calls) ? File.readlines(calls, chomp: true) : []
      [status.success?, steps, File.exist?(File.join(dir, "artifacts/mac-app-store-publish-summary.json")), log]
    end
  end

  def script(root, name, body)
    FileUtils.mkdir_p(File.join(root, "scripts"))
    File.write(File.join(root, "scripts", name), body, perm: 0o755)
  end

  OPEN = "open build/apple/mac/Spoonjoy.xcarchive/Products/Applications/Spoonjoy.app"

  def test_an_app_that_opens_is_uploaded_and_can_be_recorded
    passed, steps, summary, log = publish(opens: 0)
    assert passed, log
    assert_equal ["package", OPEN, "upload"], steps
    assert summary
  end

  def test_an_app_that_does_not_open_is_neither_uploaded_nor_recorded
    passed, steps, summary, log = publish(opens: 1)
    refute passed, log
    assert_equal ["package", OPEN], steps
    refute summary
  end

  def test_an_app_nobody_opened_is_neither_uploaded_nor_recorded
    passed, steps, summary, log = publish(opens: nil)
    refute passed, log
    assert_equal ["package"], steps
    refute summary
  end
end
