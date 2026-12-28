#!/usr/bin/env ruby
# frozen_string_literal: true

require "json"
require "open3"
require "pathname"
require "rubygems"
require "bundler/setup"
require "xcodeproj"

ROOT = Pathname.new(__dir__).join("..").expand_path
PROJECT_NAME = "Spoonjoy"
PROJECT_PATH = ROOT.join("#{PROJECT_NAME}.xcodeproj")
APP_ROOT = ROOT.join("Apps/Spoonjoy")
INFO_PLIST = APP_ROOT.join("Shared/Info.plist")
ENTITLEMENTS = APP_ROOT.join("Shared/Spoonjoy.entitlements")
MAC_ENTITLEMENTS = APP_ROOT.join("macOS/SpoonjoyMac.entitlements")
SCHEME_DIR = PROJECT_PATH.join("xcshareddata/xcschemes")
IOS_SCHEME = SCHEME_DIR.join("Spoonjoy iOS.xcscheme")
MAC_SCHEME = SCHEME_DIR.join("Spoonjoy macOS.xcscheme")
IOS_TARGET = "#{PROJECT_NAME} iOS"
MAC_TARGET = "#{PROJECT_NAME} macOS"
IOS_BUNDLE_ID = "app.spoonjoy"
# One bundle ID for both apps, so a single App Store record sells iPhone, iPad and Mac (universal purchase).
MAC_BUNDLE_ID = IOS_BUNDLE_ID
ASSOCIATED_DOMAIN = "applinks:spoonjoy.app"
# ASWebAuthenticationSession https callbacks match through webcredentials, not applinks.
WEB_CREDENTIALS_DOMAIN = "webcredentials:spoonjoy.app"
URL_SCHEME = "spoonjoy"
PACKAGE_PRODUCT = "SpoonjoyCore"
UI_TEST_TARGET = "SpoonjoyShoppingUITests"
UI_TEST_BUNDLE_ID = "app.spoonjoy.shopping-uitests"
JOURNEYS_TARGET = "SpoonjoyJourneys"
JOURNEYS_BUNDLE_ID = "app.spoonjoy.journeys"
WIDE_JOURNEYS_TARGET = "SpoonjoyWideJourneys"
WIDE_JOURNEYS_BUNDLE_ID = "app.spoonjoy.wide-journeys"
DUO_JOURNEYS_TARGET = "SpoonjoyDuoJourneys"
DUO_JOURNEYS_BUNDLE_ID = "app.spoonjoy.duo-journeys"
PARITY_JOURNEYS_TARGET = "SpoonjoyParityJourneys"
PARITY_JOURNEYS_BUNDLE_ID = "app.spoonjoy.parity-journeys"
SIRI_JOURNEYS_TARGET = "SpoonjoySiriJourneys"
SIRI_JOURNEYS_BUNDLE_ID = "app.spoonjoy.siri-journeys"
SELF_HOSTED_JOURNEYS_TARGET = "SpoonjoySelfHostedJourneys"
SELF_HOSTED_JOURNEYS_BUNDLE_ID = "app.spoonjoy.self-hosted-journeys"
TWO_PHONES_JOURNEYS_TARGET = "SpoonjoyTwoPhonesJourneys"
WINDOW_JOURNEYS_TARGET = "SpoonjoyWindowJourneys"
TWO_PHONES_JOURNEYS_BUNDLE_ID = "app.spoonjoy.two-phones-journeys"
WINDOW_JOURNEYS_BUNDLE_ID = "app.spoonjoy.window-journeys"
MAC_JOURNEYS_TARGET = "SpoonjoyMacJourneys"
MAC_JOURNEYS_BUNDLE_ID = "app.spoonjoy.mac-journeys"
WIDGET_TARGET = "SpoonjoyCookTimerWidget"
WIDGET_BUNDLE_ID = "app.spoonjoy.cook-timer-widget"
WIDGET_INFO_PLIST = APP_ROOT.join("LiveActivity/Widget/Info.plist")
PRIVACY_MANIFEST = APP_ROOT.join("Shared/PrivacyInfo.xcprivacy")
# Siri AI app skills (Xcode 27.3 SDK): Siri reads Skills.skillsbundle, copied whole into each app.
SKILLS_BUNDLE = APP_ROOT.join("Shared/Skills.skillsbundle")

EXPECTED_FILES = [
  APP_ROOT.join("Shared/SpoonjoyApp.swift"),
  APP_ROOT.join("iOS/SpoonjoyiOSApp.swift"),
  APP_ROOT.join("macOS/SpoonjoyMacApp.swift"),
  APP_ROOT.join("UITests/SpoonjoyShoppingUITests.swift"),
  APP_ROOT.join("Journeys/SignInJourney.swift"),
  APP_ROOT.join("Shared/Assets.xcassets"),
  APP_ROOT.join("LiveActivity/Shared/SpoonjoyCookTimerActivity.swift"),
  APP_ROOT.join("LiveActivity/Widget/SpoonjoyCookTimerWidgetBundle.swift"),
  WIDGET_INFO_PLIST,
  INFO_PLIST,
  ENTITLEMENTS,
  MAC_ENTITLEMENTS,
  PRIVACY_MANIFEST,
  SKILLS_BUNDLE
].freeze

DEPLOYMENT_TARGETS = {
	  IOS_TARGET => {
	    "Debug" => {
	      "IPHONEOS_DEPLOYMENT_TARGET" => "27.0",
	      "SWIFT_ACTIVE_COMPILATION_CONDITIONS" => "DEBUG SPOONJOY_SIGNED_APPLE_AUTH"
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
	  MAC_TARGET => {
	    "Debug" => {
	      "MACOSX_DEPLOYMENT_TARGET" => "27.0",
	      "SWIFT_ACTIVE_COMPILATION_CONDITIONS" => "DEBUG SPOONJOY_SIGNED_APPLE_AUTH"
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
	}.freeze

def fail_check(message)
  warn "FAIL: #{message}"
  exit 1
end

def run_json!(*args)
  stdout, stderr, status = Open3.capture3(*args.map(&:to_s), chdir: ROOT.to_s)
  fail_check("#{args.join(" ")} failed\nSTDOUT:\n#{stdout}\nSTDERR:\n#{stderr}") unless status.success?
  JSON.parse(stdout)
end

def relative(path)
  Pathname.new(path).expand_path.relative_path_from(ROOT).to_s
end

def assert_setting(settings, key, expected, label)
  actual = settings[key]
  fail_check("#{label} expected #{key}=#{expected.inspect}, got #{actual.inspect}") unless actual == expected
end

def assert_absent_setting(settings, key, label)
  fail_check("#{label} must not set #{key}, got #{settings[key].inspect}") if settings.key?(key)
end

def assert_named_asset_exists(settings, key, extension, label, required: false)
  asset_name = settings[key]
  fail_check("#{label} missing #{key}") if required && (asset_name.nil? || asset_name.to_s.empty?)
  return if asset_name.nil? || asset_name.to_s.empty?

  asset_path = APP_ROOT.join("Shared/Assets.xcassets/#{asset_name}.#{extension}")
  fail_check("#{label} #{key} points at missing #{relative(asset_path)}") unless asset_path.directory?
end

def plist_json(path)
  fail_check("missing #{relative(path)}") unless path.file?

  run_json!("plutil", "-convert", "json", "-o", "-", path)
end

def host_major_minor
  stdout, stderr, status = Open3.capture3("sw_vers", "-productVersion")
  fail_check("sw_vers -productVersion failed\nSTDERR:\n#{stderr}") unless status.success?

  stdout.scan(/\d+/).first(2).map(&:to_i)
end

root_projects = ROOT.children.select { |path| path.extname == ".xcodeproj" }.map(&:basename).map(&:to_s)
unexpected_projects = root_projects - ["#{PROJECT_NAME}.xcodeproj"]
fail_check("unexpected root Xcode project(s): #{unexpected_projects.join(", ")}") unless unexpected_projects.empty?
fail_check("missing #{PROJECT_NAME}.xcodeproj") unless PROJECT_PATH.directory?
project_text = PROJECT_PATH.join("project.pbxproj").read
if project_text.match?(%r{SDKs/[A-Za-z]+[0-9]+\.[0-9]+\.sdk})
  fail_check("project contains version-pinned SDK framework paths; use current SDKROOT instead")
end

EXPECTED_FILES.each do |path|
  fail_check("missing #{relative(path)}") unless path.exist?
end
expected_schemes = [IOS_SCHEME, MAC_SCHEME]
missing_schemes = expected_schemes.reject(&:file?)
fail_check("missing shared scheme(s): #{missing_schemes.map { |path| relative(path) }.join(", ")}") unless missing_schemes.empty?
scheme_files = SCHEME_DIR.children.select { |path| path.extname == ".xcscheme" }.map(&:basename).map(&:to_s).sort
expected_scheme_files = expected_schemes.map(&:basename).map(&:to_s).sort
unexpected_schemes = scheme_files - expected_scheme_files
fail_check("unexpected shared scheme(s): #{unexpected_schemes.join(", ")}") unless unexpected_schemes.empty?

info_plist = plist_json(INFO_PLIST)
url_schemes = Array(info_plist["CFBundleURLTypes"]).flat_map { |entry| Array(entry["CFBundleURLSchemes"]) }
fail_check("#{relative(INFO_PLIST)} missing URL scheme #{URL_SCHEME}") unless url_schemes.include?(URL_SCHEME)
supported_orientations = Array(info_plist["UISupportedInterfaceOrientations"])
expected_orientations = %w[
  UIInterfaceOrientationPortrait
  UIInterfaceOrientationPortraitUpsideDown
  UIInterfaceOrientationLandscapeLeft
  UIInterfaceOrientationLandscapeRight
]
missing_orientations = expected_orientations - supported_orientations
fail_check("#{relative(INFO_PLIST)} missing supported interface orientation(s): #{missing_orientations.join(", ")}") unless missing_orientations.empty?

fail_check("#{relative(INFO_PLIST)} must set NSSupportsLiveActivities so the cook timer can start a Live Activity") unless info_plist["NSSupportsLiveActivities"] == true
fail_check("#{relative(INFO_PLIST)} must set UIApplicationSupportsMultipleScenes so each recipe can open in its own window") unless info_plist.dig("UIApplicationSceneManifest", "UIApplicationSupportsMultipleScenes") == true

widget_plist = plist_json(WIDGET_INFO_PLIST)
widget_point = widget_plist.dig("NSExtension", "NSExtensionPointIdentifier")
fail_check("#{relative(WIDGET_INFO_PLIST)} must declare the com.apple.widgetkit-extension extension point, got #{widget_point.inspect}") unless widget_point == "com.apple.widgetkit-extension"

entitlements = plist_json(ENTITLEMENTS)
associated_domains = Array(entitlements["com.apple.developer.associated-domains"])
fail_check("#{relative(ENTITLEMENTS)} missing #{ASSOCIATED_DOMAIN}") unless associated_domains.include?(ASSOCIATED_DOMAIN)
fail_check("#{relative(ENTITLEMENTS)} missing #{WEB_CREDENTIALS_DOMAIN}") unless associated_domains.include?(WEB_CREDENTIALS_DOMAIN)
mac_entitlements = plist_json(MAC_ENTITLEMENTS)
fail_check("#{relative(MAC_ENTITLEMENTS)} must enable App Sandbox for the Mac App Store") unless mac_entitlements["com.apple.security.app-sandbox"] == true
fail_check("#{relative(MAC_ENTITLEMENTS)} must allow outgoing network connections") unless mac_entitlements["com.apple.security.network.client"] == true
fail_check("#{relative(MAC_ENTITLEMENTS)} must allow the microphone for cook-mode voice") unless mac_entitlements["com.apple.security.device.audio-input"] == true
fail_check("#{relative(MAC_ENTITLEMENTS)} missing #{ASSOCIATED_DOMAIN}") unless Array(mac_entitlements["com.apple.developer.associated-domains"]).include?(ASSOCIATED_DOMAIN)
fail_check("#{relative(MAC_ENTITLEMENTS)} missing #{WEB_CREDENTIALS_DOMAIN}") unless Array(mac_entitlements["com.apple.developer.associated-domains"]).include?(WEB_CREDENTIALS_DOMAIN)
fail_check("#{relative(MAC_ENTITLEMENTS)} must keep Sign in with Apple") unless Array(mac_entitlements["com.apple.developer.applesignin"]) == ["Default"]

project = Xcodeproj::Project.open(PROJECT_PATH.to_s)
target_by_name = project.targets.each_with_object({}) { |target, index| index[target.name] = target }
ios_target = target_by_name[IOS_TARGET] || fail_check("missing target #{IOS_TARGET}")
mac_target = target_by_name[MAC_TARGET] || fail_check("missing target #{MAC_TARGET}")
ui_test_target = target_by_name[UI_TEST_TARGET] || fail_check("missing target #{UI_TEST_TARGET}")
fail_check("#{UI_TEST_TARGET} must be a UI test bundle") unless ui_test_target.symbol_type == :ui_test_bundle
fail_check("#{UI_TEST_TARGET} must depend on #{IOS_TARGET}") unless ui_test_target.dependencies.map { |dependency| dependency.target&.name }.compact == [IOS_TARGET]
ui_test_target.build_configuration_list.build_configurations.each do |configuration|
  settings = configuration.build_settings
  assert_setting(settings, "PRODUCT_BUNDLE_IDENTIFIER", UI_TEST_BUNDLE_ID, "#{UI_TEST_TARGET} #{configuration.name}")
  assert_setting(settings, "TEST_TARGET_NAME", IOS_TARGET, "#{UI_TEST_TARGET} #{configuration.name}")
  assert_setting(settings, "SWIFT_TREAT_WARNINGS_AS_ERRORS", "YES", "#{UI_TEST_TARGET} #{configuration.name}")
end

widget_target = target_by_name[WIDGET_TARGET] || fail_check("missing target #{WIDGET_TARGET}")
fail_check("#{WIDGET_TARGET} must be an app extension") unless widget_target.symbol_type == :app_extension
fail_check("#{IOS_TARGET} must depend on #{WIDGET_TARGET}") unless ios_target.dependencies.map { |dependency| dependency.target&.name }.compact.include?(WIDGET_TARGET)
embed_phase = ios_target.copy_files_build_phases.find { |phase| phase.name == "Embed Foundation Extensions" } || fail_check("#{IOS_TARGET} missing Embed Foundation Extensions phase")
fail_check("#{IOS_TARGET} must embed #{WIDGET_TARGET} in PlugIns") unless embed_phase.symbol_dst_subfolder_spec == :plug_ins &&
  embed_phase.files.map { |build_file| build_file.file_ref&.path }.include?("#{WIDGET_TARGET}.appex")
widget_target.build_configuration_list.build_configurations.each do |configuration|
  settings = configuration.build_settings
  label = "#{WIDGET_TARGET} #{configuration.name}"
  assert_setting(settings, "PRODUCT_BUNDLE_IDENTIFIER", WIDGET_BUNDLE_ID, label)
  assert_setting(settings, "INFOPLIST_FILE", relative(WIDGET_INFO_PLIST), label)
  assert_setting(settings, "SWIFT_TREAT_WARNINGS_AS_ERRORS", "YES", label)
  assert_setting(settings, "GCC_TREAT_WARNINGS_AS_ERRORS", "YES", label)
  assert_absent_setting(settings, "CODE_SIGN_ENTITLEMENTS", label)
  assert_setting(settings, "IPHONEOS_DEPLOYMENT_TARGET", configuration.name == "BootstrapDebug" ? "26.5" : "27.0", label)
  assert_setting(settings, "SWIFT_ACTIVE_COMPILATION_CONDITIONS", configuration.name == "Release" ? "SPOONJOY_WIDGET_EXTENSION" : "DEBUG SPOONJOY_WIDGET_EXTENSION", label)
end
fail_check("#{WIDGET_BUNDLE_ID} must sit under #{IOS_BUNDLE_ID} so the app's automatic signing covers it") unless WIDGET_BUNDLE_ID.start_with?("#{IOS_BUNDLE_ID}.")

def swift_files_under(dir)
  return [] unless dir.directory?

  dir.find.select { |path| path.file? && path.extname == ".swift" }.map(&:to_s).sort
end

# The wide-screen journeys (Journeys/Wide) are their own target, which the Duo tour runs, and the iPhone Duo journey
# (Journeys/Duo) is another, which the Duo journeys job runs, and the parity capture (Journeys/Parity) another, which
# the Parity job runs, and the Siri journey (Journeys/Siri) another, the only one that may import AppIntentsTesting;
# and the self-hosted server journey (Journeys/SelfHosted) another, which signs in to a server the workflow runs;
# the two-phone walk (Journeys/TwoPhones) another, whose two tests the Two phones job runs at once,
# and the iPad window test (Journeys/Window) another; every one of those shares Journeys/Support.
# The Mac journeys (Journeys/Mac) are another, for the Mac app, and share only the support files that name no touch.
wide_journey_files = swift_files_under(APP_ROOT.join("Journeys/Wide"))
duo_journey_files = swift_files_under(APP_ROOT.join("Journeys/Duo"))
parity_journey_files = swift_files_under(APP_ROOT.join("Journeys/Parity"))
siri_journey_files = swift_files_under(APP_ROOT.join("Journeys/Siri"))
self_hosted_journey_files = swift_files_under(APP_ROOT.join("Journeys/SelfHosted"))
two_phones_journey_files = swift_files_under(APP_ROOT.join("Journeys/TwoPhones"))
window_journey_files = swift_files_under(APP_ROOT.join("Journeys/Window"))
mac_journey_files = swift_files_under(APP_ROOT.join("Journeys/Mac"))
mac_shared_journey_files = %w[JourneyAccounts JourneyCopy JourneyID JourneyQA JourneyTestCase VerifyAfterRelaunch].map { |name| APP_ROOT.join("Journeys/Support/#{name}.swift").to_s }
support_journey_files = swift_files_under(APP_ROOT.join("Journeys/Support"))
layout_audit_collector = APP_ROOT.join("UITests/LayoutAuditCollector.swift").to_s
{
  # Every journey target also compiles the UI tests' layout audit, to hold screens to no truncated text.
  JOURNEYS_TARGET => [JOURNEYS_BUNDLE_ID, (swift_files_under(APP_ROOT.join("Journeys")) - wide_journey_files - duo_journey_files - parity_journey_files - siri_journey_files - self_hosted_journey_files - two_phones_journey_files - window_journey_files - mac_journey_files + [layout_audit_collector]).sort, "Apps/Spoonjoy/Journeys/**/*.swift outside Wide/, Duo/, Parity/, Siri/, SelfHosted/, TwoPhones/, Window/ and Mac/, and UITests/LayoutAuditCollector.swift"],
  SIRI_JOURNEYS_TARGET => [SIRI_JOURNEYS_BUNDLE_ID, (siri_journey_files + support_journey_files + [layout_audit_collector]).sort, "Apps/Spoonjoy/Journeys/{Siri,Support}/**/*.swift and UITests/LayoutAuditCollector.swift"],
  WIDE_JOURNEYS_TARGET => [WIDE_JOURNEYS_BUNDLE_ID, (wide_journey_files + support_journey_files + [layout_audit_collector]).sort, "Apps/Spoonjoy/Journeys/{Wide,Support}/**/*.swift and UITests/LayoutAuditCollector.swift"],
  DUO_JOURNEYS_TARGET => [DUO_JOURNEYS_BUNDLE_ID, (duo_journey_files + support_journey_files + [layout_audit_collector]).sort, "Apps/Spoonjoy/Journeys/{Duo,Support}/**/*.swift and UITests/LayoutAuditCollector.swift"],
  PARITY_JOURNEYS_TARGET => [PARITY_JOURNEYS_BUNDLE_ID, (parity_journey_files + support_journey_files + [layout_audit_collector]).sort, "Apps/Spoonjoy/Journeys/{Parity,Support}/**/*.swift and UITests/LayoutAuditCollector.swift"],
  SELF_HOSTED_JOURNEYS_TARGET => [SELF_HOSTED_JOURNEYS_BUNDLE_ID, (self_hosted_journey_files + support_journey_files + [layout_audit_collector]).sort, "Apps/Spoonjoy/Journeys/{SelfHosted,Support}/**/*.swift and UITests/LayoutAuditCollector.swift"],
  TWO_PHONES_JOURNEYS_TARGET => [TWO_PHONES_JOURNEYS_BUNDLE_ID, (two_phones_journey_files + support_journey_files + [layout_audit_collector]).sort, "Apps/Spoonjoy/Journeys/{TwoPhones,Support}/**/*.swift and UITests/LayoutAuditCollector.swift"],
  WINDOW_JOURNEYS_TARGET => [WINDOW_JOURNEYS_BUNDLE_ID, (window_journey_files + support_journey_files + [layout_audit_collector]).sort, "Apps/Spoonjoy/Journeys/{Window,Support}/**/*.swift and UITests/LayoutAuditCollector.swift"],
  MAC_JOURNEYS_TARGET => [MAC_JOURNEYS_BUNDLE_ID, (mac_journey_files + mac_shared_journey_files).sort, "Apps/Spoonjoy/Journeys/Mac/**/*.swift and the Journeys/Support files the Mac shares"]
}.each do |name, (bundle_id, expected_sources, description)|
  target = target_by_name[name] || fail_check("missing target #{name}")
  fail_check("#{name} must be a UI test bundle") unless target.symbol_type == :ui_test_bundle
  app_target = name == MAC_JOURNEYS_TARGET ? MAC_TARGET : IOS_TARGET
  fail_check("#{name} must depend only on #{app_target}") unless target.dependencies.map { |dependency| dependency.target&.name }.compact == [app_target]
  target.build_configuration_list.build_configurations.each do |configuration|
    settings = configuration.build_settings
    assert_setting(settings, "PRODUCT_BUNDLE_IDENTIFIER", bundle_id, "#{name} #{configuration.name}")
    assert_setting(settings, "TEST_TARGET_NAME", app_target, "#{name} #{configuration.name}")
    assert_setting(settings, "SWIFT_TREAT_WARNINGS_AS_ERRORS", "YES", "#{name} #{configuration.name}")
  end
  sources = target.source_build_phase.files.map { |build_file| build_file.file_ref&.real_path&.to_s }.compact.sort
  fail_check("#{name} sources must be exactly #{description}") unless sources == expected_sources
end

{
  IOS_SCHEME => { required: IOS_TARGET, forbidden: MAC_TARGET },
  MAC_SCHEME => { required: MAC_TARGET, forbidden: IOS_TARGET }
}.each do |scheme, targets|
  scheme_text = scheme.read
  fail_check("#{relative(scheme)} missing #{targets.fetch(:required)}") unless scheme_text.include?(targets.fetch(:required))
  fail_check("#{relative(scheme)} must not include #{targets.fetch(:forbidden)}") if scheme_text.include?(targets.fetch(:forbidden))
  fail_check("#{relative(scheme)} missing Launch/Profile runnable") unless scheme_text.include?("<BuildableProductRunnable")
end

{
  ios_target => [IOS_BUNDLE_ID, ENTITLEMENTS],
  mac_target => [MAC_BUNDLE_ID, MAC_ENTITLEMENTS]
}.each do |target, (bundle_id, target_entitlements)|
  expected_settings = DEPLOYMENT_TARGETS.fetch(target.name)
  expected_settings.each do |configuration, settings|
    build_configuration = target.build_configuration_list[configuration] || fail_check("missing #{target.name} #{configuration}")
    build_settings = build_configuration.build_settings
    label = "#{target.name} #{configuration}"

    assert_setting(build_settings, "PRODUCT_BUNDLE_IDENTIFIER", bundle_id, label)
    assert_setting(build_settings, "SWIFT_VERSION", "6.0", label)
    assert_setting(build_settings, "SWIFT_TREAT_WARNINGS_AS_ERRORS", "YES", label)
    assert_setting(build_settings, "GCC_TREAT_WARNINGS_AS_ERRORS", "YES", label)
    assert_setting(build_settings, "INFOPLIST_FILE", relative(INFO_PLIST), label)
    if configuration == "BootstrapDebug"
      assert_absent_setting(build_settings, "CODE_SIGN_ENTITLEMENTS", label)
    else
      assert_setting(build_settings, "CODE_SIGN_ENTITLEMENTS", relative(target_entitlements), label)
    end
    assert_setting(build_settings, "ENABLE_HARDENED_RUNTIME", "YES", label) if target == mac_target
    assert_named_asset_exists(build_settings, "ASSETCATALOG_COMPILER_APPICON_NAME", "appiconset", label, required: true)
    assert_named_asset_exists(build_settings, "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME", "colorset", label)

    settings.each do |key, expected|
      assert_setting(build_settings, key, expected, label)
    end
  end
end

def assert_package_product(target, product_name)
  dependencies = target.package_product_dependencies.select { |dependency| dependency.product_name == product_name }
  fail_check("#{target.name} missing package product dependency #{product_name}") if dependencies.empty?
  fail_check("#{target.name} has duplicate package product dependency #{product_name}") if dependencies.length > 1

  framework_entries = target.frameworks_build_phase.files.select do |build_file|
    build_file.product_ref&.product_name == product_name
  end
  fail_check("#{target.name} missing #{product_name} in Frameworks phase") if framework_entries.empty?
  fail_check("#{target.name} has duplicate #{product_name} Frameworks entries") if framework_entries.length > 1
end

[ios_target, mac_target, target_by_name[JOURNEYS_TARGET], target_by_name[WIDE_JOURNEYS_TARGET], target_by_name[DUO_JOURNEYS_TARGET], target_by_name[PARITY_JOURNEYS_TARGET], target_by_name[SELF_HOSTED_JOURNEYS_TARGET], target_by_name[TWO_PHONES_JOURNEYS_TARGET], target_by_name[WINDOW_JOURNEYS_TARGET], target_by_name[MAC_JOURNEYS_TARGET]].each { |target| assert_package_product(target, PACKAGE_PRODUCT) }

# OuroHX (ourostack/ouro-ui-apple) gives the apps and the widget their motion, haptics and cookbook colours. The
# project pins the exact version Package.swift pins, so the app and `swift test` build against the same tokens.
require_relative "lib/ouro_ui_pin"
OURO_HX_URL = OuroUIPin::URL
ouro_hx_pin = OuroUIPin.requirement(ROOT.join("Package.swift").read)
fail_check("Package.swift must pin #{OURO_HX_URL} exactly, with exact: \"<version>\" or revision: \"<40-hex commit>\"") unless ouro_hx_pin
ouro_hx_references = project.root_object.package_references.select do |reference|
  reference.isa == "XCRemoteSwiftPackageReference" && reference.repositoryURL == OURO_HX_URL
end
fail_check("project must reference #{OURO_HX_URL} once") unless ouro_hx_references.length == 1
ouro_hx_requirement = ouro_hx_references.first.requirement
fail_check("project must pin #{OURO_HX_URL} at exactly #{ouro_hx_pin.inspect}, got #{ouro_hx_requirement.inspect}") unless ouro_hx_requirement == ouro_hx_pin
[ios_target, mac_target, widget_target].each do |target|
  assert_package_product(target, "OuroHX")
  dependency = target.package_product_dependencies.find { |candidate| candidate.product_name == "OuroHX" }
  fail_check("#{target.name} must take OuroHX from #{OURO_HX_URL}") unless dependency.package == ouro_hx_references.first
end
# The UI tests carry Ouro Feel's recorder from the same pin and load it into the app to film a push; the app itself
# never links it, so the App Store build cannot carry it.
assert_package_product(ui_test_target, "OuroFeelRecorderInjectable")
assert_package_product(target_by_name[TWO_PHONES_JOURNEYS_TARGET], "OuroHXTesting")
[ios_target, mac_target, widget_target].each do |target|
  if target.package_product_dependencies.any? { |dependency| dependency.product_name.start_with?("OuroFeel") }
    fail_check("#{target.name} must not link Ouro Feel; the UI tests load its recorder into the app")
  end
end

mac_bootstrap = Gem::Version.new(
  mac_target.build_configuration_list["BootstrapDebug"].build_settings.fetch("MACOSX_DEPLOYMENT_TARGET")
)
host_version = Gem::Version.new(host_major_minor.join("."))
fail_check("BootstrapDebug macOS target #{mac_bootstrap} exceeds host #{host_version}") if mac_bootstrap > host_version

def target_source_paths(target)
  target.source_build_phase.files.map do |build_file|
    ref = build_file.file_ref
    next unless ref&.path&.end_with?(".swift")

    ref.real_path.to_s
  end.compact
end

ios_sources = target_source_paths(ios_target)
mac_sources = target_source_paths(mac_target)
widget_sources = target_source_paths(widget_target)
app_swift_files = APP_ROOT.find.select do |path|
  path.file? && path.extname == ".swift" &&
    !path.to_s.start_with?("#{APP_ROOT.join("UITests")}/") &&
    !path.to_s.start_with?("#{APP_ROOT.join("Journeys")}/")
end.map(&:to_s)

# The widget draws with the app's theme and its bundled fonts, so it compiles these two shared design files too.
WIDGET_SHARED_DESIGN = %w[
  Apps/Spoonjoy/Shared/Design/KitchenTableTheme.swift
  Apps/Spoonjoy/Shared/Design/SpoonjoyFonts.swift
].freeze

app_swift_files.each do |source|
  rel = relative(source)
  expected_targets =
    if rel.start_with?("Apps/Spoonjoy/Shared/")
      [IOS_TARGET, MAC_TARGET]
    elsif rel.start_with?("Apps/Spoonjoy/iOS/")
      [IOS_TARGET]
    elsif rel.start_with?("Apps/Spoonjoy/LiveActivity/Shared/")
      [IOS_TARGET, WIDGET_TARGET]
    elsif rel.start_with?("Apps/Spoonjoy/LiveActivity/Widget/")
      [WIDGET_TARGET]
    elsif rel.start_with?("Apps/Spoonjoy/macOS/")
      [MAC_TARGET]
    else
      fail_check("unexpected Apps/Spoonjoy Swift file location: #{rel}")
    end

  fail_check("#{rel} missing from #{IOS_TARGET}") if expected_targets.include?(IOS_TARGET) && !ios_sources.include?(source)
  fail_check("#{rel} missing from #{MAC_TARGET}") if expected_targets.include?(MAC_TARGET) && !mac_sources.include?(source)
  fail_check("#{rel} missing from #{WIDGET_TARGET}") if expected_targets.include?(WIDGET_TARGET) && !widget_sources.include?(source)
  fail_check("#{rel} unexpectedly in #{WIDGET_TARGET}") if !expected_targets.include?(WIDGET_TARGET) && widget_sources.include?(source) && !WIDGET_SHARED_DESIGN.include?(rel)
  fail_check("#{rel} unexpectedly in #{IOS_TARGET}") if !expected_targets.include?(IOS_TARGET) && ios_sources.include?(source)
  fail_check("#{rel} unexpectedly in #{MAC_TARGET}") if !expected_targets.include?(MAC_TARGET) && mac_sources.include?(source)
end

theme_source = APP_ROOT.join("Shared/Design/KitchenTableTheme.swift").to_s
fail_check("#{WIDGET_TARGET} must reuse KitchenTableTheme.swift so the Live Activity matches the app palette") unless widget_sources.include?(theme_source)
# The widget links only OuroHX (for the theme), so it compiles exactly these SpoonjoyCore files: the cook session's
# and the fonts' and type roles' the theme draws on.
widget_core_sources = %w[
  Sources/SpoonjoyCore/Features/CookMode/CookSessionSnapshot.swift
  Sources/SpoonjoyCore/Features/CookMode/CookTimerBoard.swift
  Sources/SpoonjoyCore/Features/CookMode/CookSessionIslandLayout.swift
  Sources/SpoonjoyCore/Design/KitchenFontFiles.swift
  Sources/SpoonjoyCore/Design/KitchenTypeRole.swift
  Sources/SpoonjoyCore/Design/ChefHandle.swift
].map { |path| ROOT.join(path).to_s }
widget_core_sources.each do |source|
  fail_check("#{relative(source)} missing from #{WIDGET_TARGET}") unless widget_sources.include?(source)
end
fail_check("#{WIDGET_TARGET} must not compile other Shared app code") unless (widget_sources - WIDGET_SHARED_DESIGN.map { |path| ROOT.join(path).to_s } - widget_core_sources).all? { |source| relative(source).start_with?("Apps/Spoonjoy/LiveActivity/") }

# App Store review rejects uploads (ITMS-91053) whose bundle uses a required-reason API without declaring it.
# The manifest must ship as a resource of both apps, and every required-reason API category the app or
# SpoonjoyCore code uses must be declared with a reason.
[ios_target, mac_target].each do |target|
  resource_paths = target.resources_build_phase.files.map { |build_file| build_file.file_ref&.real_path&.to_s }.compact
  fail_check("#{target.name} must copy #{relative(PRIVACY_MANIFEST)} as a resource") unless resource_paths.include?(PRIVACY_MANIFEST.to_s)
  fail_check("#{target.name} must copy #{relative(SKILLS_BUNDLE)} as a resource") unless resource_paths.include?(SKILLS_BUNDLE.to_s)
  skills_ref = target.resources_build_phase.files.map(&:file_ref).compact.find { |ref| ref.real_path.to_s == SKILLS_BUNDLE.to_s }
  fail_check("#{relative(SKILLS_BUNDLE)} must be a folder reference, so Xcode copies the whole bundle") unless skills_ref&.last_known_file_type == "folder"
end
widget_resources = widget_target.resources_build_phase.files.map { |build_file| build_file.file_ref&.real_path&.to_s }.compact
fail_check("#{WIDGET_TARGET} must not copy #{relative(SKILLS_BUNDLE)}; app skills belong to the apps") if widget_resources.include?(SKILLS_BUNDLE.to_s)
# Every target that draws Spoonjoy type registers the bundled faces at launch, so each one copies them.
font_files = APP_ROOT.join("Shared/Fonts").children.select { |path| path.extname == ".ttf" }.map(&:to_s)
fail_check("Apps/Spoonjoy/Shared/Fonts must hold the bundled faces") if font_files.empty?
[ios_target, mac_target, widget_target].each do |target|
  resource_paths = target.resources_build_phase.files.map { |build_file| build_file.file_ref&.real_path&.to_s }.compact
  font_files.each do |font|
    fail_check("#{target.name} must copy #{relative(font)} as a resource") unless resource_paths.include?(font)
  end
end
privacy_manifest = plist_json(PRIVACY_MANIFEST)
fail_check("#{relative(PRIVACY_MANIFEST)} must declare NSPrivacyTracking false") unless privacy_manifest["NSPrivacyTracking"] == false
fail_check("#{relative(PRIVACY_MANIFEST)} must declare an empty NSPrivacyTrackingDomains") unless privacy_manifest["NSPrivacyTrackingDomains"] == []
collected = Array(privacy_manifest["NSPrivacyCollectedDataTypes"])
fail_check("#{relative(PRIVACY_MANIFEST)} must declare NSPrivacyCollectedDataTypes") if collected.empty?
collected.each do |entry|
  type = entry["NSPrivacyCollectedDataType"]
  fail_check("#{relative(PRIVACY_MANIFEST)} collected data type #{type.inspect} must not be used for tracking") unless entry["NSPrivacyCollectedDataTypeTracking"] == false
  fail_check("#{relative(PRIVACY_MANIFEST)} collected data type #{type.inspect} must name a purpose") if Array(entry["NSPrivacyCollectedDataTypePurposes"]).empty?
end
declared_reasons = Array(privacy_manifest["NSPrivacyAccessedAPITypes"]).each_with_object({}) do |entry, index|
  index[entry["NSPrivacyAccessedAPIType"]] = Array(entry["NSPrivacyAccessedAPITypeReasons"])
end
required_reason_patterns = {
  "NSPrivacyAccessedAPICategoryUserDefaults" => /\bUserDefaults\b|@AppStorage\b|NSUbiquitousKeyValueStore\b/,
  "NSPrivacyAccessedAPICategoryFileTimestamp" => /\.(creationDate|modificationDate|contentModificationDate|contentAccessDate|attributeModificationDate|addedToDirectoryDate)(Key)?\b|attributesOfItem\(|\b(f|l)?stat\(|getattrlist\(/,
  "NSPrivacyAccessedAPICategorySystemBootTime" => /\bsystemUptime\b|\bmach_absolute_time\(/,
  "NSPrivacyAccessedAPICategoryDiskSpace" => /volume(Available|Total)Capacity|\.systemFreeSize\b|\.systemSize\b|attributesOfFileSystem\(|\bstatv?fs\(/,
  "NSPrivacyAccessedAPICategoryActiveKeyboards" => /\bactiveInputModes\b/
}
shipped_swift = (ROOT.join("Sources/SpoonjoyCore").find.to_a + APP_ROOT.find.to_a).select do |path|
  path.file? && path.extname == ".swift" &&
    !path.to_s.start_with?("#{APP_ROOT.join("UITests")}/") &&
    !path.to_s.start_with?("#{APP_ROOT.join("Journeys")}/")
end
required_reason_patterns.each do |category, pattern|
  user = shipped_swift.find { |path| path.read.match?(pattern) }
  next unless user

  fail_check("#{relative(user)} uses a #{category} API, so #{relative(PRIVACY_MANIFEST)} must declare it with a reason") if declared_reasons.fetch(category, []).empty?
end

puts "xcode project contract ok"
