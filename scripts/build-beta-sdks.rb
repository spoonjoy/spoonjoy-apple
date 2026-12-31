#!/usr/bin/env ruby
# frozen_string_literal: true

# Usage: ruby scripts/build-beta-sdks.rb [--applications DIR] [--work-dir DIR] [--minutes-per-build N]
#
# Builds the iOS app with every Xcode 27.1 or newer on this Mac, one after another, for beta-sdk.yml. They share a Mac
# because each Mac job waits its turn in main's lane, and GitHub often never gives one a Mac (#685). A version that fails
# or runs out of time doesn't stop the next. Exits 1 when any version failed or none was found.
require "fileutils"
require "io/wait"
require "open3"
require "optparse"
require "tmpdir"

class BetaSDKBuilds
  Xcode = Struct.new(:version, :build, :path)
  Failed = Class.new(StandardError)
  PROJECT = ["-project", "Spoonjoy.xcodeproj", "-scheme", "Spoonjoy iOS", "-configuration", "BootstrapDebug"].freeze

  def initialize(applications:, work_dir:, minutes_per_build:, summary: ENV["GITHUB_STEP_SUMMARY"])
    @applications = applications
    @work_dir = work_dir
    @seconds = minutes_per_build * 60
    @summary = summary
  end

  def run
    found = xcodes
    if found.empty?
      puts "::error title=Beta SDK::No Xcode 27.1 or newer on this Mac; the hinge code cannot be compiled."
      return 1
    end
    results = found.map { |xcode| [xcode, attempt(xcode)] }
    report(results)
    results.all? { |_, problem| problem.nil? } ? 0 : 1
  end

  # The image renames and drops beta Xcodes over time, so they are read from the Mac: one per version, its newest build.
  # Stable 27.1 and later count too.
  def xcodes
    all = Dir[File.join(@applications, "Xcode_*.app")].sort.filter_map do |path|
      next puts("#{File.basename(path)} points at nothing") unless File.exist?(path)

      version = plist(path, "Info", "CFBundleShortVersionString")
      build = plist(path, "version", "ProductBuildVersion")
      puts "#{File.basename(path)} -> #{File.realpath(path)} (#{version || 'unknown'}, #{build || 'unknown'})"
      major, minor = version.to_s.split(".").map(&:to_i)
      next unless major && ([major, minor.to_i] <=> [27, 1]) >= 0

      Xcode.new("#{major}.#{minor.to_i}", build.to_s, path)
    end
    all.group_by(&:version).values.map { |same| same.max_by { |xcode| age(xcode.build) } }
       .sort_by { |xcode| xcode.version.split(".").map(&:to_i) }
  end

  private

  # Sorts one version's builds oldest first. Apple usually numbers betas from 5000 (27D5021f), and the release candidate and
  # final that follow them lower (27D41).
  def age(build)
    train, letter, number, suffix = build.match(/\A(\d+)([A-Z]+)(\d+)([a-z]*)\z/)&.captures
    return [0, "", 0, 0, ""] unless train

    [train.to_i, letter, number.to_i >= 5000 ? 0 : 1, number.to_i, suffix]
  end

  def plist(app, file, key)
    out, status = Open3.capture2("defaults", "read", File.join(app, "Contents", file), key, err: File::NULL)
    status.success? ? out.strip : nil
  end

  # nil when the version passed, otherwise what went wrong.
  def attempt(xcode)
    puts "::group::Xcode #{xcode.version} (#{xcode.build})"
    derived_data = File.join(@work_dir, "beta-dd-#{xcode.version}")
    deadline = now + @seconds
    execute(deadline, "Selecting Xcode", "sudo", "xcode-select", "-s", xcode.path)
    execute(deadline, "Reading the Xcode version", "xcodebuild", "-version")
    execute(deadline, "Reading the SDK version", "xcrun", "--sdk", "iphonesimulator", "--show-sdk-version")
    settings = execute(deadline, "Reading the build settings", "xcodebuild", *PROJECT, "-sdk", "iphonesimulator", "-showBuildSettings", echo: false)
    conditions = settings.lines.grep(/ SWIFT_ACTIVE_COMPILATION_CONDITIONS = /)
    puts conditions
    raise Failed, "The hinge guard (SPOONJOY_IOS_27_1_SDK) is off for this SDK" unless conditions.join.include?("SPOONJOY_IOS_27_1_SDK")

    log = File.join(@work_dir, "beta-ios-build-#{xcode.version}.log")
    execute(deadline, "The build", "xcodebuild", *PROJECT, "-destination", "generic/platform=iOS Simulator",
            "-derivedDataPath", derived_data, "CODE_SIGNING_ALLOWED=NO", "GCC_TREAT_WARNINGS_AS_ERRORS=YES", "build", log: log)
    execute(deadline, "The check for warnings", "ruby", File.join(__dir__, "fail-on-warning.rb"), "--log", log)
    app = Dir[File.join(derived_data, "**", "Spoonjoy.app")].find { |path| File.directory?(path) }
    raise Failed, "The build left no Spoonjoy.app" unless app

    execute(deadline, "Finding the hinge code (HingeFoldReader) in the app", "grep", "-rl", "HingeFoldReader", app)
    nil
  rescue Failed => e
    e.message
  rescue StandardError => e
    "The script failed: #{e.message} (#{e.class})"
  ensure
    # Three builds' products at once could fill the Mac's disk.
    FileUtils.rm_rf(derived_data) if derived_data
    puts "::endgroup::"
  end

  def execute(deadline, what, *command, log: nil, echo: true)
    output = +""
    file = log && File.open(log, "wb")
    reader, writer = IO.pipe
    pid = Process.spawn(*command, out: writer, err: writer, pgroup: true)
    writer.close
    loop do
      unless reader.wait_readable([deadline - now, 0].max)
        stop(pid)
        raise Failed, "#{what} was still going when this version's #{(@seconds / 60.0).round} minutes ran out"
      end
      chunk = reader.readpartial(65_536)
      output << chunk
      file&.write(chunk)
      print chunk if echo
    rescue EOFError
      break
    end
    _, status = Process.wait2(pid)
    raise Failed, "#{what} failed (#{status.exitstatus ? "exit #{status.exitstatus}" : "signal #{status.termsig}"})" unless status.success?

    output.force_encoding(Encoding::UTF_8).scrub
  ensure
    file&.close
    reader&.close
  end

  # The command leads a process group of its own, so this ends the compilers it started too. It may have ended already,
  # with a helper it left behind still holding its output; macOS then refuses the signal.
  def stop(pid)
    Process.kill("KILL", -pid)
  rescue Errno::EPERM, Errno::ESRCH
    nil
  ensure
    Process.detach(pid)
  end

  def report(results)
    lines = ["### Beta SDK builds", "", "| Xcode | Build | Result |", "| --- | --- | --- |"]
    results.each do |xcode, problem|
      lines << "| #{xcode.version} | #{xcode.build} | #{problem || 'Passed'} |"
      puts problem ? "::error title=Beta SDK build (#{xcode.version})::#{problem}" : "Xcode #{xcode.version} (#{xcode.build}): passed"
    end
    File.write(@summary, "#{lines.join("\n")}\n", mode: "a") if @summary
  end

  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  options = { applications: "/Applications", work_dir: ENV["RUNNER_TEMP"] || Dir.tmpdir, minutes_per_build: 30 }
  OptionParser.new do |parser|
    parser.on("--applications DIR") { |value| options[:applications] = value }
    parser.on("--work-dir DIR") { |value| options[:work_dir] = value }
    parser.on("--minutes-per-build N", Float) { |value| options[:minutes_per_build] = value }
  end.parse!
  exit BetaSDKBuilds.new(**options).run
end
