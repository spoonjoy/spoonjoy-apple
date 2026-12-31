#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "optparse"
require "time"
require_relative "lib/app_store_live"
require_relative "lib/changelog"
require_relative "lib/github_outage"
require_relative "lib/green_commit"
require_relative "lib/testflight_builds"

# The changelog, git and GitHub all write UTF-8, whatever the runner's locale is.
Encoding.default_external = Encoding::UTF_8

class CandidateVerificationError < StandardError; end

class CommandRunner
  Result = Struct.new(:stdout, :stderr, :status, keyword_init: true)

  def capture(*arguments, allowed_statuses: [0])
    stdout, stderr, status = Open3.capture3(*arguments)
    unless allowed_statuses.include?(status.exitstatus)
      detail = [stdout, stderr].reject(&:empty?).join("\n").strip
      raise CandidateVerificationError,
            "command failed (#{arguments.join(" ")}): #{detail.empty? ? "exit #{status.exitstatus}" : detail}"
    end

    Result.new(stdout: stdout, stderr: stderr, status: status.exitstatus)
  end
end

class LiveCandidateEvidence
  # live_build answers with the number of the build that is live for App Store Connect's IOS or MAC_OS, or nil for none.
  def initialize(repository:, output_dir:, runner: CommandRunner.new, sleeper: ->(seconds) { sleep(seconds) },
                 live_build: ->(store_platform) { AppStoreLive.from_env.live_build(store_platform) })
    @live_build = live_build
    @sleeper = sleeper
    @repository = repository
    @output_dir = File.expand_path(output_dir)
    @runner = runner
  end

  def checked_out_sha
    @runner.capture("git", "rev-parse", "HEAD").stdout.strip
  end

  def main_ref
    gh_json("repos/#{@repository}/git/ref/heads/main")
  end

  def main_ancestor?(source_sha, main_sha)
    # main can move between checkout and this check, so the checkout may not have the commit yet.
    retrying { @runner.capture("git", "fetch", "--no-tags", "--quiet", "origin", main_sha) } unless commit_present?(main_sha)
    result = @runner.capture(
      "git", "merge-base", "--is-ancestor", source_sha, main_sha,
      allowed_statuses: [0, 1]
    )
    result.status.zero?
  end

  def workflow_runs(source_sha)
    gh_json(
      "repos/#{@repository}/actions/workflows/native.yml/runs",
      "-f", "head_sha=#{source_sha}",
      "-f", "per_page=100"
    )
  end

  def jobs(run_id)
    gh_json("repos/#{@repository}/actions/runs/#{run_id}/jobs", "-f", "per_page=100")
  end

  def commit(sha)
    gh_json("repos/#{@repository}/commits/#{sha}")
  end

  def comparison(base, head)
    gh_json("repos/#{@repository}/compare/#{base}...#{head}")
  end

  # The step of each testflight.yml job that puts its build on App Store Connect, by job ID.
  # The iPhone's publish-internal is the exception: it gives testers the build that build-internal put there.
  UPLOAD_STEPS = {
    "build-internal" => "Upload exact candidate for Spoonjoy Internal",
    "publish-internal" => "Publish exact candidate to Spoonjoy Internal",
    "publish-mac-app-store" => "Upload exact candidate to App Store Connect"
  }.freeze

  # Whether a newer TestFlight run has already done this job's step, or may have, in any of its attempts.
  # A step whose Mac died stays in progress for good (#558).
  # Only a rerun can find one: runs go one at a time, and testflight.yml's release gate starts only main's newest commit.
  def overtaken?
    return false unless ENV["GITHUB_RUN_ATTEMPT"].to_i > 1

    upload = UPLOAD_STEPS.fetch(ENV.fetch("GITHUB_JOB"))
    runs = gh_json("repos/#{@repository}/actions/workflows/testflight.yml/runs", "-f", "per_page=100").fetch("workflow_runs")
    runs.select { |run| run["run_number"] > Integer(ENV.fetch("GITHUB_RUN_NUMBER")) }.any? do |run|
      gh_json("repos/#{@repository}/actions/runs/#{run.fetch('id')}/jobs", "-f", "filter=all", "-f", "per_page=100").fetch("jobs")
        .flat_map { |job| job["steps"] || [] }
        .any? { |step| step["name"] == upload && (step["status"] == "in_progress" || ![nil, "skipped"].include?(step["conclusion"])) }
    end
  end

  # What to Test for the platform's testers: what changed since its last recorded build (scripts/lib/testflight_builds.rb).
  # The merge queue lands one pull request as several commits, and not every commit becomes a build, so the last commit
  # alone says too little (#689). With no recorded build, every waiting line is new, and with none waiting the note
  # says it can't tell what changed.
  def changelog_notes(platform)
    # By build number: rerunning an older run records its build a second time.
    newest_first = recorded_builds(1).select { |built_for, _, _| built_for == platform }.sort_by { |_, build, _| -build }
    _, _, last = newest_first.find { |_, _, sha| commit_present?(sha) }
    fragments = Changelog.load!("changes")
    added = last ? changed_since(last) : :unknown
    subject = @runner.capture("git", "log", "-1", "--format=%s", "HEAD").stdout
    Changelog.testflight_notes(fragments, added_slugs: added, subject: subject, platform: platform,
                                          not_live_slugs: not_live(platform, fragments))
  rescue Changelog::Error => error
    raise CandidateVerificationError, "the changelog has no notes for this build: #{error.message}"
  end

  private

  # GitHub lists the newest records first, a hundred to a page.
  RECORDS_PER_PAGE = 100
  RECORD_PAGES = 20

  def recorded_builds(page)
    (@records ||= {})[page] ||= gh_json("repos/#{@repository}/deployments", "-f", "environment=#{TestflightBuilds::ENVIRONMENT}",
                                        "-f", "task=#{TestflightBuilds::TASK}", "-f", "per_page=#{RECORDS_PER_PAGE}", "-f", "page=#{page}")
    TestflightBuilds.builds(@records[page])
  end

  def changed_since(sha)
    Changelog.added_slugs(@runner.capture("git", "diff", "--name-status", "--no-renames", sha, "HEAD", "--", "changes").stdout)
  end

  # The tales whose TestFlight line the platform's live build doesn't have; :all when nothing is live. When that can't
  # be found out, none: the note then says less rather than something untrue, and never holds a release back (#807).
  def not_live(platform, fragments)
    build = @live_build.call(Changelog::STORE_PLATFORMS.key(platform))
    return :all unless build

    sha = commit_of(platform, build)
    if sha
      changed = changed_since(sha)
      return fragments.select { |tale| changed.include?(tale.slug) && !line_at?(sha, tale, platform) }.map(&:slug)
    end

    without_waiting_list(platform, "build #{build}, which is live, has no record whose commit is here")
  rescue StandardError => error
    without_waiting_list(platform, "the live build could not be read: #{error.message}")
  end

  # Whether the commit tells the platform this same line. Only the line goes in the note, so an edit to the rest of the
  # file, such as adding the Mac to a tale the iPhone already has, doesn't make it wait again.
  def line_at?(sha, tale, platform)
    path = "changes/#{tale.slug}.md"
    copy = @runner.capture("git", "show", "#{sha}:#{path}", allowed_statuses: [0, 128])
    return false unless copy.status.zero?

    then_told = Changelog.parse(path, copy.stdout)
    then_told.for?(platform) && then_told.testflight == tale.testflight
  end

  def commit_of(platform, build)
    (1..RECORD_PAGES).each do |page|
      found = recorded_builds(page).find { |built_for, number, sha| built_for == platform && number.to_s == build && commit_present?(sha) }
      return found.last if found
      return if @records[page].length < RECORDS_PER_PAGE
    end
    nil
  end

  def without_waiting_list(platform, reason)
    puts "::warning::What to Test for #{platform} leaves out what isn't on the App Store yet: #{reason.lines.first.to_s.strip}"
    []
  end

  def commit_present?(sha)
    @runner.capture("git", "cat-file", "-e", "#{sha}^{commit}", allowed_statuses: [0, 1, 128]).status.zero?
  end

  def gh_json(endpoint, *fields)
    result = retrying { @runner.capture("gh", "api", "--method", "GET", endpoint, *fields) }
    JSON.parse(result.stdout)
  rescue JSON::ParserError => error
    raise CandidateVerificationError, "GitHub returned invalid JSON for #{endpoint}: #{error.message}"
  end

  def retrying(&read)
    GitHubOutage.retrying(CandidateVerificationError, sleeper: @sleeper, &read)
  end
end

# What GreenCommit asks GitHub, from either kind of evidence.
QueueEvidence = Struct.new(:evidence) do
  def runs(sha)
    evidence.workflow_runs(sha)["workflow_runs"]
  end

  def jobs(run_id)
    evidence.jobs(run_id)["jobs"]
  end

  def parent(sha)
    evidence.commit(sha).fetch("parents").dig(0, "sha")
  end

  def comparison(base, head)
    evidence.comparison(base, head)
  end
end

class FixtureCandidateEvidence
  def initialize(fixture_dir:)
    @fixture_dir = fixture_dir
  end

  def checked_out_sha
    read("checked-out-sha.txt").strip
  end

  def main_ref
    read_json("main-ref.json")
  end

  def main_ancestor?(_source_sha, _main_sha)
    read("is-main-ancestor.txt").strip == "true"
  end

  def workflow_runs(_source_sha)
    read_json("runs.json")
  end

  def jobs(run_id)
    read_json(File.exist?(File.join(@fixture_dir, "jobs-#{run_id}.json")) ? "jobs-#{run_id}.json" : "jobs.json")
  end

  # Without the file, the commit has no parent to look back to.
  def commit(sha)
    name = "commit-#{sha}.json"
    File.file?(File.join(@fixture_dir, name)) ? read_json(name) : { "parents" => [] }
  end

  def comparison(_base, head)
    read_json("comparison-#{head}.json")
  end

  def overtaken?
    File.exist?(File.join(@fixture_dir, "overtaken"))
  end

  def changelog_notes(_platform)
    read("changelog-notes.txt")
  end

  private

  def read(name)
    File.read(File.join(@fixture_dir, name))
  rescue Errno::ENOENT
    raise CandidateVerificationError, "missing fixture evidence #{name}"
  end

  def read_json(name)
    JSON.parse(read(name))
  rescue JSON::ParserError => error
    raise CandidateVerificationError, "invalid fixture JSON #{name}: #{error.message}"
  end
end

class TestFlightReleaseCandidateVerifier
  SHA_PATTERN = /\A[0-9a-f]{40}\z/
  REPOSITORY_PATTERN = %r{\A[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\z}
  # Every required check on main (scripts/lib/green_commit.rb).
  REQUIRED_NATIVE_JOBS = GreenCommit::REQUIRED_CHECKS
  NATIVE_WORKFLOW_PATH = ".github/workflows/native.yml"
  RELEASE_NOTES_FILENAME = "testflight-release-notes.json"
  RELEASE_NOTES_SCHEMA_VERSION = 1
  MAX_RELEASE_NOTES_LENGTH = 4_000

  def initialize(
    source_sha:,
    repository:,
    platform:,
    allow_rollback:,
    rollback_reason:,
    rollback_notes:,
    output_dir:,
    evidence:,
    superseded_ok: false,
    github_output: nil
  )
    @source_sha = source_sha
    @repository = repository
    @platform = platform
    @allow_rollback = allow_rollback
    @rollback_reason = rollback_reason.strip
    @rollback_notes = rollback_notes.strip
    @output_dir = File.expand_path(output_dir)
    @evidence = evidence
    @superseded_ok = superseded_ok
    @github_output = github_output
  end

  def verify
    validate_inputs
    validate_checkout
    main_sha = validate_main_membership
    return record_superseded(main_sha) if superseded?(main_sha)

    rollback = validate_release_mode(main_sha)
    run = select_native_run
    validate_required_jobs(run.fetch("id"))
    release_notes = rollback ? @rollback_notes : @evidence.changelog_notes(@platform).strip
    release_notes_path = write_release_notes(run, release_notes, origin: rollback ? "explicitRollback" : "changelog")

    write_attestation(
      { "mainSha" => main_sha, "rollback" => rollback, "rollbackReason" => rollback ? @rollback_reason : nil },
      run: run, release_notes_path: release_notes_path, release_notes: release_notes
    )
  end

  private

  def write_attestation(fields, run:, release_notes_path:, release_notes:)
    attestation = {
      "schemaVersion" => 1,
      "sourceSha" => @source_sha
    }.merge(fields).merge(
      "nativeRunId" => run.fetch("id"),
      "nativeRunAttempt" => run.fetch("run_attempt"),
      "releaseNotesPath" => release_notes_path,
      "releaseNotes" => release_notes
    )

    FileUtils.mkdir_p(@output_dir)
    attestation_path = File.join(@output_dir, "testflight-release-candidate.json")
    File.write(attestation_path, JSON.pretty_generate(attestation) + "\n")
    write_github_output(
      "source_sha" => @source_sha,
      "native_run_id" => run.fetch("id"),
      "release_notes_path" => release_notes_path,
      "candidate_attestation_path" => attestation_path
    )
    attestation
  end

  # An automatic run publishes its commit even when main moved on while it waited for a Mac. Stepping aside for the newer
  # commit published nothing for most of a day, because that one's run waited and stepped aside too (#616). Only a rerun
  # is skipped, once a newer run has uploaded, so an older build never follows a newer one.
  def superseded?(main_sha)
    @superseded_ok && !@allow_rollback && @source_sha != main_sha && @evidence.overtaken?
  end

  def record_superseded(main_sha)
    FileUtils.mkdir_p(@output_dir)
    record = { "schemaVersion" => 1, "sourceSha" => @source_sha, "mainSha" => main_sha, "superseded" => true }
    File.write(File.join(@output_dir, "testflight-release-candidate-superseded.json"), JSON.pretty_generate(record) + "\n")
    write_github_output("source_sha" => @source_sha, "superseded" => "true")
    record
  end

  def validate_inputs
    fail_with("source SHA must be exactly 40 lowercase hexadecimal characters") unless @source_sha.match?(SHA_PATTERN)
    fail_with("repository must be an owner/name slug") unless @repository.match?(REPOSITORY_PATTERN)
    fail_with("platform must be ios or mac") unless TestflightBuilds::PLATFORMS.include?(@platform)
  end

  def validate_checkout
    checked_out_sha = @evidence.checked_out_sha
    fail_with("checked-out SHA does not match selected source SHA") unless checked_out_sha == @source_sha
  end

  def validate_main_membership
    main_sha = @evidence.main_ref.dig("object", "sha")
    fail_with("GitHub main ref did not contain an exact SHA") unless main_sha.is_a?(String) && main_sha.match?(SHA_PATTERN)
    fail_with("selected SHA is not an ancestor of main") unless @evidence.main_ancestor?(@source_sha, main_sha)
    main_sha
  end

  def validate_release_mode(main_sha)
    automatic = @superseded_ok && !@allow_rollback
    rollback = @source_sha != main_sha && !automatic
    unless rollback
      # allow_rollback with main's own newest commit goes back to nothing, so it's an ordinary release.
      fail_with("rollback notes are only valid for an explicit rollback") unless @rollback_notes.empty? || @allow_rollback
      return false
    end

    fail_with("selected SHA is not current main; set allow_rollback for an explicit rollback") unless @allow_rollback
    fail_with("rollback reason is required for an older main commit") if @rollback_reason.empty?
    # The changelog says what is new, and a rollback takes things away, so only whoever asks for it can say what changed.
    fail_with("rollback notes are required: tell testers what this build goes back to") if @rollback_notes.empty?
    true
  end

  def select_native_run
    runs = Array(@evidence.workflow_runs(@source_sha)["workflow_runs"])
    exact_runs = runs.select do |run|
      run["head_sha"] == @source_sha &&
        run["head_branch"] == "main" &&
        run["event"] == "push" &&
        run["path"] == NATIVE_WORKFLOW_PATH
    end
    fail_with("no exact Native push run exists for selected main SHA") if exact_runs.empty?

    latest = exact_runs.max_by do |run|
      [integer_value(run, "run_number"), integer_value(run, "run_attempt"), integer_value(run, "id")]
    end
    unless latest["status"] == "completed" && latest["conclusion"] == "success"
      fail_with("latest exact Native push run #{latest.fetch("id")} was not successful")
    end
    latest
  end

  def validate_required_jobs(run_id)
    jobs = GreenCommit.with_queue_checks(@evidence.jobs(run_id)["jobs"], @source_sha, QueueEvidence.new(@evidence))
    GreenCommit::REQUIRED_CHECKS.each do |required_name|
      matching = jobs.select { |job| job["name"] == required_name }
      fail_with("missing required Native job #{required_name}") if matching.empty?
      fail_with("required Native job #{required_name} is ambiguous") unless matching.length == 1

      job = matching.first
      unless job["status"] == "completed" && job["conclusion"] == "success"
        fail_with("required Native job #{required_name} was not successful")
      end
    end
  end

  def write_release_notes(run, notes, origin:)
    validate_notes_text(notes)
    FileUtils.mkdir_p(@output_dir)
    path = File.join(@output_dir, RELEASE_NOTES_FILENAME)
    payload = {
      "schemaVersion" => RELEASE_NOTES_SCHEMA_VERSION,
      "sourceSha" => @source_sha,
      "nativeRunId" => run.fetch("id"),
      "nativeRunAttempt" => run.fetch("run_attempt"),
      "generatedAt" => Time.now.utc.iso8601,
      "notes" => notes,
      "origin" => origin
    }
    File.write(path, JSON.pretty_generate(payload) + "\n")
    path
  end

  def validate_notes_text(notes)
    fail_with("release notes must be a non-empty string") unless notes.is_a?(String) && !notes.strip.empty?
    fail_with("release notes exceed #{MAX_RELEASE_NOTES_LENGTH} characters") if notes.length > MAX_RELEASE_NOTES_LENGTH
    fail_with("release notes contain a null byte") if notes.include?("\0")
  end

  def integer_value(object, key)
    value = object[key]
    fail_with("#{key} must be an integer") unless value.is_a?(Integer)
    value
  end

  def write_github_output(values)
    return if @github_output.nil? || @github_output.empty?

    File.open(@github_output, "a") do |file|
      values.each do |key, value|
        string = value.to_s
        fail_with("GitHub output #{key} contains a newline") if string.include?("\n") || string.include?("\r")
        file.puts("#{key}=#{string}")
      end
    end
  end

  def fail_with(message)
    raise CandidateVerificationError, message
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    options = {
      allow_rollback: false,
      rollback_reason: "",
      rollback_notes: "",
      output_dir: "artifacts/apple/ci-testflight/release-candidate",
      github_output: ENV["GITHUB_OUTPUT"]
    }
    OptionParser.new do |parser|
      parser.banner = "Usage: verify-testflight-release-candidate.rb [options]"
      parser.on("--source-sha SHA") { |value| options[:source_sha] = value }
      parser.on("--repository OWNER/NAME") { |value| options[:repository] = value }
      parser.on("--platform PLATFORM", "ios or mac") { |value| options[:platform] = value }
      parser.on("--allow-rollback BOOLEAN") do |value|
        unless %w[true false].include?(value)
          raise OptionParser::InvalidArgument, "allow-rollback must be true or false"
        end
        options[:allow_rollback] = value == "true"
      end
      parser.on("--superseded-ok BOOLEAN") do |value|
        raise OptionParser::InvalidArgument, "superseded-ok must be true or false" unless %w[true false].include?(value)

        options[:superseded_ok] = value == "true"
      end
      parser.on("--rollback-reason REASON") { |value| options[:rollback_reason] = value }
      parser.on("--rollback-notes NOTES") { |value| options[:rollback_notes] = value }
      parser.on("--output-dir PATH") { |value| options[:output_dir] = value }
      parser.on("--github-output PATH") { |value| options[:github_output] = value }
      parser.on("--fixture-dir PATH") { |value| options[:fixture_dir] = value }
    end.parse!(ARGV.map { |argument| argument.dup.force_encoding(Encoding::UTF_8) })

    %i[source_sha repository platform].each do |key|
      raise CandidateVerificationError, "missing --#{key.to_s.tr("_", "-")}" if options[key].nil? || options[key].empty?
    end

    evidence = if options[:fixture_dir]
                 FixtureCandidateEvidence.new(fixture_dir: options[:fixture_dir])
               else
                 LiveCandidateEvidence.new(repository: options[:repository], output_dir: options[:output_dir])
               end
    verifier = TestFlightReleaseCandidateVerifier.new(
      source_sha: options[:source_sha],
      repository: options[:repository],
      platform: options[:platform],
      allow_rollback: options[:allow_rollback],
      rollback_reason: options[:rollback_reason],
      rollback_notes: options[:rollback_notes],
      output_dir: options[:output_dir],
      evidence: evidence,
      superseded_ok: options.fetch(:superseded_ok, false),
      github_output: options[:github_output]
    )
    attestation = verifier.verify
    if attestation["superseded"]
      # The title is what the org's list of waits goes by: ourostack/.github tools/waiting/waiting.mjs.
      puts "::notice title=Already answered::Skipping #{attestation.fetch("sourceSha")}: a newer TestFlight run has already uploaded its build."
      exit 0
    end
    puts "Verified TestFlight release candidate #{attestation.fetch("sourceSha")} from Native run #{attestation.fetch("nativeRunId")}."
  rescue CandidateVerificationError, OptionParser::ParseError, Errno::ENOENT => error
    warn "verify-testflight-release-candidate failed: #{error.message}"
    exit 1
  end
end
