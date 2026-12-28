#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "open3"
require "pathname"
require "tmpdir"
require "yaml"

ROOT = Pathname.new(__dir__).join("..").expand_path
GENERATOR = ROOT.join("scripts/generate-xcode-project.rb")
PROJECT_CONTRACT = ROOT.join("scripts/check-xcode-project-contract.rb")
GEMFILE = ROOT.join("Gemfile")
GEMFILE_LOCK = ROOT.join("Gemfile.lock")
WORKFLOW = ROOT.join(".github/workflows/native.yml")
LOCAL_MATRIX = ROOT.join("scripts/validate-native-local.sh")
BUNDLE_EXEC = [ROOT.join("scripts/bundle-exec.sh").to_s].freeze
REPO_OUTPUT_ROOTS = [
  ROOT.join("Spoonjoy.xcodeproj"),
  ROOT.join("Apps/Spoonjoy")
].freeze
NATIVE_SOURCE_EXEMPTION = ROOT.join("Apps/Spoonjoy/Shared/Native")

def fail_check(message)
  warn "FAIL: #{message}"
  exit 1
end

def run!(*args)
  stdout, stderr, status = Open3.capture3(*args.map(&:to_s), chdir: ROOT.to_s)
  fail_check("#{args.join(" ")} failed\nSTDOUT:\n#{stdout}\nSTDERR:\n#{stderr}") unless status.success?
  stdout
end

def generated_repo_outputs
  REPO_OUTPUT_ROOTS.flat_map do |root|
    next [] unless root.exist?

    if root.file?
      [root]
    else
      root.find.to_a
    end
  end.reject do |path|
    path == NATIVE_SOURCE_EXEMPTION || path.to_s.start_with?("#{NATIVE_SOURCE_EXEMPTION}/")
  end
end

def output_snapshot
  generated_repo_outputs.each_with_object({}) do |path, snapshot|
    snapshot[path.relative_path_from(ROOT).to_s] = path.file? ? path.mtime.to_f : :directory
  end
end

def assert_setting(block, setting, expected)
  match = block.match(/#{Regexp.escape(setting)} = ([^;]+);/)
  fail_check("missing #{setting} in build settings:\n#{block}") unless match
  actual = match[1].strip
  fail_check("expected #{setting} = #{expected}, got #{actual}") unless actual == expected
end

def assert_absent_setting(block, setting)
  fail_check("unexpected #{setting} in build settings:\n#{block}") if block.match?(/#{Regexp.escape(setting)} = [^;]+;/)
end

def build_configuration_objects(project_content)
  project_content.scan(%r{/\* (?<object_name>[^*]+) \*/ = \{
\s+isa = XCBuildConfiguration;
\s+buildSettings = \{(?<settings>.*?)\};
\s+name = (?<configuration>[^;]+);
\s+\};}m).map do |object_name, settings, configuration|
    {
      object_name: object_name.strip,
      settings: settings,
      configuration: configuration.strip.delete('"')
    }
  end
end

# The iOS and Mac apps share one bundle ID (universal purchase), so `sdkroot` tells their build settings apart.
def find_build_settings_block(project_content, bundle_id, configuration, sdkroot: nil)
  matches = build_configuration_objects(project_content).select do |object|
    object[:configuration] == configuration &&
      object[:settings].match?(/PRODUCT_BUNDLE_IDENTIFIER = "?#{Regexp.escape(bundle_id)}"?;/) &&
      (sdkroot.nil? || object[:settings].match?(/^\s*SDKROOT = #{Regexp.escape(sdkroot)};/m))
  end

  label = [bundle_id, sdkroot, configuration].compact.join(" ")
  fail_check("missing build settings for #{label}") if matches.empty?
  fail_check("multiple build settings for #{label}") if matches.length > 1

  matches.first[:settings]
end

fail_check("#{GENERATOR.relative_path_from(ROOT)} is missing") unless GENERATOR.file?
fail_check("#{PROJECT_CONTRACT.relative_path_from(ROOT)} is missing") unless PROJECT_CONTRACT.file?
fail_check("Gemfile is missing") unless GEMFILE.file?
fail_check("Gemfile.lock is missing") unless GEMFILE_LOCK.file?

gemfile = GEMFILE.read
gemfile_lock = GEMFILE_LOCK.read
fail_check("Gemfile must pin xcodeproj 1.27.0") unless gemfile.include?('gem "xcodeproj", "1.27.0"')
fail_check("Gemfile must pin CFPropertyList 3.0.8 for Ruby 3.3 CI compatibility") unless gemfile.include?('gem "CFPropertyList", "3.0.8"')
fail_check("Gemfile.lock must lock xcodeproj 1.27.0") unless gemfile_lock.include?("xcodeproj (1.27.0)")
fail_check("Gemfile.lock must lock CFPropertyList 3.0.8") unless gemfile_lock.include?("CFPropertyList (3.0.8)")
fail_check("Gemfile.lock must not lock CFPropertyList 3.0.9") if gemfile_lock.include?("CFPropertyList (3.0.9)")
fail_check("Gemfile.lock must record Bundler 2.4.22") unless gemfile_lock.include?("BUNDLED WITH\n   2.4.22")

{
  GENERATOR => "generate-xcode-project.rb",
  PROJECT_CONTRACT => "check-xcode-project-contract.rb"
}.each do |path, label|
  source = path.read
  fail_check("#{label} must load bundler/setup before xcodeproj") unless source.include?('require "bundler/setup"') &&
    source.index('require "bundler/setup"') < source.index('require "xcodeproj"')
end

workflow = WORKFLOW.read
select_xcode_action = ROOT.join(".github/actions/select-xcode/action.yml")
fail_check("missing .github/actions/select-xcode/action.yml") unless select_xcode_action.file?
select_xcode = select_xcode_action.read
matrix = ROOT.join("scripts/validate-native-local.sh").read
[
  "ruby/setup-ruby@8e41b362d2589a22a44c1cfa214b3c83052c195b # v1",
  "bundler-cache: true",
  "'spoonjoy-local-mac' || 'xcode-27'",
  "uses: ./.github/actions/select-xcode",
  "bundle exec ruby scripts/check-xcode-project-contract.rb",
  "bundle exec ruby scripts/check-xcode-generator-contract.rb"
].each do |token|
  fail_check("native workflow missing #{token}") unless workflow.include?(token)
end
[
  'xcode_version="$(xcodebuild -version)"',
  'minimum_xcode_version="27.1"',
  'sudo xcode-select -s /Applications/Xcode_27.1.app',
  'version="${first_line#Xcode }"'
].each do |token|
  fail_check("select-xcode action missing #{token}") unless select_xcode.include?(token)
end
Dir[ROOT.join(".github/workflows/*.yml").to_s].sort.each do |path|
  text = File.read(path)
  next unless text.include?("xcodebuild") || text.include?("runs-on: xcode-27") || text.match?(/runs-on:.*macos-/)
  if text.match?(/runs-on:.*macos-26/)
    # Only SwiftPM-only jobs in native.yml may use a macos-26 image (Xcode 26.x): no xcodebuild, and they must use the Swift toolchain action.
    fail_check("#{File.basename(path)} must not run on macos-26 (Xcode 26 default)") unless File.basename(path) == "native.yml"
    YAML.safe_load(text).fetch("jobs").each do |job_id, job|
      next unless job["runs-on"].to_s.include?("macos-26")
      fail_check("native.yml job #{job_id} may not run on macos-26") unless %w[swift-tests reins-journeys native-scenario-verifier].include?(job_id)
      job_text = job.fetch("steps").map { |step| "#{step["uses"]} #{step["run"]}" }.join("\n")
      fail_check("native.yml job #{job_id} on macos-26 must not call xcodebuild") if job_text.include?("xcodebuild")
      fail_check("native.yml job #{job_id} on macos-26 must use ./.github/actions/select-swift-toolchain") unless job_text.include?("./.github/actions/select-swift-toolchain")
    end
  end
  # beta-sdk.yml is the one workflow that builds with beta Xcodes; it never ships anything.
  if File.basename(path) == "beta-sdk.yml"
    fail_check("beta-sdk.yml must select a beta Xcode explicitly, resolved on its own runner by version") unless text.include?('sudo xcode-select -s "$pick"') && text.include?('want="${{ matrix.xcode }}"') && text.include?("fromJSON(needs.discover.outputs.xcodes)")
    next
  end
  fail_check("#{File.basename(path)} must select Xcode 27.1 explicitly") if text.include?("runs-on: xcode-27") && !text.include?("sudo xcode-select -s /Applications/Xcode_27.1.app") && !text.include?("uses: ./.github/actions/select-xcode")
  fail_check("#{File.basename(path)} still requires an Xcode 26 minimum") if text.include?('minimum_xcode_version="26')
end
# Siri AI app skills: the X-ray job lints the bundle both apps copy, strictly, at the pinned ouro-ui-apple.
xray_job = YAML.safe_load(ROOT.join(".github/workflows/app-intents-xray.yml").read).fetch("jobs").fetch("app-intents-xray-behaviour")
xray_steps = xray_job.fetch("steps").map { |step| step["run"].to_s }.join("\n")
fail_check("app-intents-xray.yml must build ouro-ax-skills") unless xray_steps.include?("--package-path .build/checkouts/ouro-ui-apple --product ouro-ax-skills")
fail_check("app-intents-xray.yml must lint Apps/Spoonjoy/Shared/Skills.skillsbundle with --strict") unless xray_steps.include?("ouro-ax-skills lint Apps/Spoonjoy/Shared/Skills.skillsbundle --strict")
fail_check("app-intents-xray.yml must hold the report to config/xray-expected.json") unless xray_steps.include?("ruby scripts/check-xray.rb")
fail_check("native workflow must not pipe xcodebuild -version into grep -q") if workflow.include?("xcodebuild -version | grep") || select_xcode.include?("xcodebuild -version | grep")
fail_check("local matrix must not pipe xcodebuild -version into grep -q") if matrix.include?("xcodebuild -version | grep")
fail_check("local matrix missing captured xcodebuild version check") unless matrix.include?('xcode_version="$(xcodebuild -version)"') &&
  matrix.include?('minimum_xcode_version="27.0"') &&
  matrix.include?('version="${first_line#Xcode }"')

local_matrix = LOCAL_MATRIX.read
[
  "scripts/bundle-check.sh",
  "scripts/bundle-exec.sh ruby scripts/check-xcode-project-contract.rb",
  "scripts/bundle-exec.sh ruby scripts/check-xcode-generator-contract.rb"
].each do |token|
  fail_check("local matrix missing #{token}") unless local_matrix.include?(token)
end

before_outputs = output_snapshot

run!("ruby", "-c", GENERATOR)

help = run!(*BUNDLE_EXEC, "ruby", GENERATOR, "--help")
[
  "--output-dir",
  "Spoonjoy.xcodeproj",
  "BootstrapDebug",
  "IPHONEOS_DEPLOYMENT_TARGET",
  "MACOSX_DEPLOYMENT_TARGET"
].each do |token|
  fail_check("--help output is missing #{token}") unless help.include?(token)
end

Dir.mktmpdir("spoonjoy-generator-contract") do |dir|
  one = Pathname.new(dir).join("one")
  two = Pathname.new(dir).join("two")
  run!(*BUNDLE_EXEC, "ruby", GENERATOR, "--output-dir", one)
  run!(*BUNDLE_EXEC, "ruby", GENERATOR, "--output-dir", two)

  fail_check("temp output one did not include Spoonjoy.xcodeproj") unless one.join("Spoonjoy.xcodeproj").directory?
  fail_check("temp output two did not include Spoonjoy.xcodeproj") unless two.join("Spoonjoy.xcodeproj").directory?

  project_text = one.join("Spoonjoy.xcodeproj/project.pbxproj")
  fail_check("temp output missing project.pbxproj") unless project_text.file?

  project_content = project_text.read
  fail_check("generated project missing AppIcon compiler setting") unless project_content.include?("ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;")
  fail_check("generated project must copy PrivacyInfo.xcprivacy into both apps") unless project_content.scan(%r{/\* PrivacyInfo\.xcprivacy in Resources \*/ = \{isa = PBXBuildFile;}).length == 2
  fail_check("generated project must copy Skills.skillsbundle into both apps") unless project_content.scan(%r{/\* Skills\.skillsbundle in Resources \*/ = \{isa = PBXBuildFile;}).length == 2
  scheme_dir = one.join("Spoonjoy.xcodeproj/xcshareddata/xcschemes")
  scheme_files = scheme_dir.children.select { |path| path.extname == ".xcscheme" }.map(&:basename).map(&:to_s).sort
  expected_scheme_files = ["Spoonjoy iOS.xcscheme", "Spoonjoy macOS.xcscheme"]
  fail_check("generated schemes were #{scheme_files.inspect}, expected #{expected_scheme_files.inspect}") unless scheme_files == expected_scheme_files

  {
    "Spoonjoy iOS.xcscheme" => { required: "Spoonjoy iOS", forbidden: "Spoonjoy macOS" },
    "Spoonjoy macOS.xcscheme" => { required: "Spoonjoy macOS", forbidden: "Spoonjoy iOS" }
  }.each do |scheme_name, targets|
    scheme_text = scheme_dir.join(scheme_name).read
    fail_check("#{scheme_name} missing #{targets.fetch(:required)}") unless scheme_text.include?(targets.fetch(:required))
    fail_check("#{scheme_name} must not include #{targets.fetch(:forbidden)}") if scheme_text.include?(targets.fetch(:forbidden))
    fail_check("#{scheme_name} missing Launch/Profile runnable") unless scheme_text.include?("<BuildableProductRunnable")
  end

  ios_scheme_text = scheme_dir.join("Spoonjoy iOS.xcscheme").read
  test_action = ios_scheme_text[%r{<TestAction\b.*?</TestAction>}m] || fail_check("Spoonjoy iOS scheme has no TestAction")
  unless test_action.match?(/<TestAction\s+buildConfiguration = "BootstrapDebug"/m)
    fail_check("Spoonjoy iOS UI tests must use BootstrapDebug so installed simulator runtimes remain eligible")
  end
  %w[SpoonjoyShoppingUITests SpoonjoyJourneys SpoonjoyWideJourneys SpoonjoyDuoJourneys SpoonjoyParityJourneys SpoonjoySelfHostedJourneys SpoonjoyTwoPhonesJourneys SpoonjoyWindowJourneys].each do |test_target|
    fail_check("Spoonjoy iOS scheme TestAction does not run #{test_target}") unless test_action.include?("BlueprintName = \"#{test_target}\"")
  end
  mac_test_action = scheme_dir.join("Spoonjoy macOS.xcscheme").read[%r{<TestAction\b.*?</TestAction>}m].to_s
  fail_check("Spoonjoy macOS scheme TestAction does not run SpoonjoyMacJourneys") unless mac_test_action.include?('BlueprintName = "SpoonjoyMacJourneys"')

  {
	    ["app.spoonjoy", "iphoneos"] => {
	      "Debug" => {
	        "IPHONEOS_DEPLOYMENT_TARGET" => "27.0",
	        "SWIFT_ACTIVE_COMPILATION_CONDITIONS" => "\"DEBUG SPOONJOY_SIGNED_APPLE_AUTH\""
	      },
	      "Release" => {
	        "IPHONEOS_DEPLOYMENT_TARGET" => "27.0",
	        "SWIFT_ACTIVE_COMPILATION_CONDITIONS" => "SPOONJOY_SIGNED_APPLE_AUTH"
	      },
	      "BootstrapDebug" => {
	        "IPHONEOS_DEPLOYMENT_TARGET" => "26.5",
	        "SWIFT_ACTIVE_COMPILATION_CONDITIONS" => "DEBUG"
	      }
	    },
	    ["app.spoonjoy", "macosx"] => {
	      "Debug" => {
	        "MACOSX_DEPLOYMENT_TARGET" => "27.0",
	        "SWIFT_ACTIVE_COMPILATION_CONDITIONS" => "\"DEBUG SPOONJOY_SIGNED_APPLE_AUTH\""
	      },
	      "Release" => {
	        "MACOSX_DEPLOYMENT_TARGET" => "27.0",
	        "SWIFT_ACTIVE_COMPILATION_CONDITIONS" => "SPOONJOY_SIGNED_APPLE_AUTH"
	      },
	      "BootstrapDebug" => {
	        "MACOSX_DEPLOYMENT_TARGET" => "26.2",
	        "SWIFT_ACTIVE_COMPILATION_CONDITIONS" => "DEBUG"
	      }
	    }
	  }.each do |(bundle_id, sdkroot), configurations|
    configurations.each do |configuration, settings|
      block = find_build_settings_block(project_content, bundle_id, configuration, sdkroot: sdkroot)
      if configuration == "BootstrapDebug"
        assert_absent_setting(block, "CODE_SIGN_ENTITLEMENTS")
      elsif sdkroot == "macosx"
        # The Mac App Store requires App Sandbox, which lives only in the Mac entitlements.
        assert_setting(block, "CODE_SIGN_ENTITLEMENTS", "Apps/Spoonjoy/macOS/SpoonjoyMac.entitlements")
        assert_setting(block, "ENABLE_HARDENED_RUNTIME", "YES")
      else
        assert_setting(block, "CODE_SIGN_ENTITLEMENTS", "Apps/Spoonjoy/Shared/Spoonjoy.entitlements")
      end
      settings.each do |setting, expected|
        assert_setting(block, setting, expected)
      end
    end
  end

  mac_entitlements = ROOT.join("Apps/Spoonjoy/macOS/SpoonjoyMac.entitlements")
  fail_check("Apps/Spoonjoy/macOS/SpoonjoyMac.entitlements is missing") unless mac_entitlements.file?
  mac_entitlements_text = mac_entitlements.read
  [
    "com.apple.security.app-sandbox",
    "com.apple.security.network.client",
    "com.apple.developer.applesignin",
    "com.apple.developer.associated-domains"
  ].each do |key|
    fail_check("Mac entitlements must enable #{key}") unless mac_entitlements_text.include?("<key>#{key}</key>")
  end
  info_plist_text = ROOT.join("Apps/Spoonjoy/Shared/Info.plist").read
  fail_check("Info.plist needs LSApplicationCategoryType for Mac App Store uploads") unless info_plist_text.include?("<key>LSApplicationCategoryType</key>")

  {
    # SPOONJOY_WIDGET_EXTENSION lets the shared cook-session file skip `import SpoonjoyCore` in the widget.
    "Debug" => { "IPHONEOS_DEPLOYMENT_TARGET" => "27.0", "SWIFT_ACTIVE_COMPILATION_CONDITIONS" => "\"DEBUG SPOONJOY_WIDGET_EXTENSION\"" },
    "Release" => { "IPHONEOS_DEPLOYMENT_TARGET" => "27.0", "SWIFT_ACTIVE_COMPILATION_CONDITIONS" => "SPOONJOY_WIDGET_EXTENSION" },
    "BootstrapDebug" => { "IPHONEOS_DEPLOYMENT_TARGET" => "26.5", "SWIFT_ACTIVE_COMPILATION_CONDITIONS" => "\"DEBUG SPOONJOY_WIDGET_EXTENSION\"" }
  }.each do |configuration, settings|
    block = find_build_settings_block(project_content, "app.spoonjoy.cook-timer-widget", configuration)
    assert_absent_setting(block, "CODE_SIGN_ENTITLEMENTS")
    fail_check("widget #{configuration} must use the widget Info.plist") unless block.match?(%r{^\s*INFOPLIST_FILE = Apps/Spoonjoy/LiveActivity/Widget/Info\.plist;}m)
    settings.each { |setting, expected| assert_setting(block, setting, expected) }
  end
  fail_check("generated project must embed the cook-timer widget in the iOS app") unless project_content.include?("Embed Foundation Extensions") &&
    project_content.include?("SpoonjoyCookTimerWidget.appex")

  diff_stdout, diff_stderr, diff_status = Open3.capture3("diff", "-ru", one.to_s, two.to_s)
  fail_check("generator output is not deterministic\nSTDOUT:\n#{diff_stdout}\nSTDERR:\n#{diff_stderr}") unless diff_status.success?
end

after_outputs = output_snapshot
changed_outputs = after_outputs.reject do |path, signature|
  before_outputs.key?(path) && before_outputs[path] == signature
end

unless changed_outputs.empty?
  fail_check("temp-output mode wrote or modified repo outputs: #{changed_outputs.keys.join(", ")}")
end

puts "xcode generator contract ok"
