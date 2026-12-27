#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "optparse"
require "time"
require_relative "lib/green_commit"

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
  # Seconds to wait before each new try of a read that GitHub answered with its own outage (#471).
  RETRY_WAITS = [5, 15, 30].freeze
  OUTAGE = /HTTP 5\d\d|returned error: 5\d\d|timeout|timed out|connection re(set|fused)|\bEOF\b|TLS handshake|error connecting to|could not resolve host/i

  def initialize(repository:, output_dir:, runner: CommandRunner.new, sleeper: ->(seconds) { sleep(seconds) })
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
    commit_present = @runner.capture(
      "git", "cat-file", "-e", "#{main_sha}^{commit}", allowed_statuses: [0, 1, 128]
    ).status.zero?
    retrying { @runner.capture("git", "fetch", "--no-tags", "--quiet", "origin", main_sha) } unless commit_present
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

  # The step of each testflight.yml job that puts its build on App Store Connect, by job ID.
  UPLOAD_STEPS = {
    "publish-internal" => "Publish exact candidate to Spoonjoy Internal",
    "publish-mac-app-store" => "Upload exact candidate to App Store Connect"
  }.freeze

  # Whether a newer TestFlight run has already uploaded this job's kind of build, or may have, in any of its attempts.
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

  def artifacts(run_id)
    gh_json("repos/#{@repository}/actions/runs/#{run_id}/artifacts", "-f", "per_page=100")
  end

  def release_notes_path(run_id, artifact_name)
    destination = File.join(@output_dir, artifact_name)
    retrying do
      FileUtils.rm_rf(destination)
      FileUtils.mkdir_p(destination)
      @runner.capture(
        "gh", "run", "download", run_id.to_s,
        "--repo", @repository,
        "--name", artifact_name,
        "--dir", destination
      )
    end
    File.join(destination, "testflight-release-notes.json")
  end

  private

  def gh_json(endpoint, *fields)
    result = retrying { @runner.capture("gh", "api", "--method", "GET", endpoint, *fields) }
    JSON.parse(result.stdout)
  rescue JSON::ParserError => error
    raise CandidateVerificationError, "GitHub returned invalid JSON for #{endpoint}: #{error.message}"
  end

  # Only an outage is tried again; any other refusal is an answer.
  def retrying
    waits = RETRY_WAITS.dup
    begin
      yield
    rescue CandidateVerificationError => error
      raise if waits.empty? || !error.message.match?(OUTAGE)

      warn "GitHub did not answer; trying again. #{error.message}"
      @sleeper.call(waits.shift)
      retry
    end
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

  def overtaken?
    File.exist?(File.join(@fixture_dir, "overtaken"))
  end

  def artifacts(_run_id)
    read_json("artifacts.json")
  end

  def release_notes_path(_run_id, _artifact_name)
    File.join(@fixture_dir, "testflight-release-notes.json")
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
  RELEASE_NOTE_JOB = "TestFlight release note"
  NATIVE_WORKFLOW_PATH = ".github/workflows/native.yml"
  RELEASE_NOTES_FILENAME = "testflight-release-notes.json"
  RELEASE_NOTES_SCHEMA_VERSION = 1
  MAX_RELEASE_NOTES_LENGTH = 4_000
  TIMESTAMP_TOLERANCE_SECONDS = 300

  def initialize(
    source_sha:,
    repository:,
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
    explicit_rollback_notes = rollback && !@rollback_notes.empty?
    run = select_native_run
    validate_required_jobs(run.fetch("id"), require_release_note: !explicit_rollback_notes, rollback: rollback)
    artifact, release_notes_path, release_notes = if explicit_rollback_notes
                                                     create_explicit_rollback_notes(run)
                                                   else
                                                     load_native_release_notes(run)
                                                   end

    write_attestation(
      { "mainSha" => main_sha, "rollback" => rollback, "rollbackReason" => rollback ? @rollback_reason : nil },
      run: run, artifact: artifact, release_notes_path: release_notes_path, release_notes: release_notes
    )
  end

  private

  def write_attestation(fields, run:, artifact:, release_notes_path:, release_notes:)
    attestation = {
      "schemaVersion" => 1,
      "sourceSha" => @source_sha
    }.merge(fields).merge(
      "nativeRunId" => run.fetch("id"),
      "nativeRunAttempt" => run.fetch("run_attempt"),
      "releaseNotesArtifactId" => artifact.fetch("id"),
      "releaseNotesArtifact" => artifact.fetch("name"),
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
      fail_with("rollback notes are only valid for an explicit rollback") unless @rollback_notes.empty?
      return false
    end

    fail_with("selected SHA is not current main; set allow_rollback for an explicit rollback") unless @allow_rollback
    fail_with("rollback reason is required for an older main commit") if @rollback_reason.empty?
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

  def validate_required_jobs(run_id, require_release_note:, rollback: false)
    jobs = GreenCommit.with_queue_checks(@evidence.jobs(run_id)["jobs"], @evidence.workflow_runs(@source_sha)["workflow_runs"],
                                         sha: @source_sha) { |id| @evidence.jobs(id)["jobs"] }
    required_jobs = GreenCommit.required_for(jobs, rollback: rollback).dup
    required_jobs << RELEASE_NOTE_JOB if require_release_note
    required_jobs.each do |required_name|
      matching = jobs.select { |job| job["name"] == required_name }
      fail_with("missing required Native job #{required_name}") if matching.empty?
      fail_with("required Native job #{required_name} is ambiguous") unless matching.length == 1

      job = matching.first
      unless job["status"] == "completed" && job["conclusion"] == "success"
        fail_with("required Native job #{required_name} was not successful")
      end
    end
  end

  def load_native_release_notes(run)
    artifact = select_release_note_artifact(run.fetch("id"))
    release_notes_path = @evidence.release_notes_path(run.fetch("id"), artifact.fetch("name"))
    release_notes = validate_release_notes(release_notes_path, run)
    [artifact, release_notes_path, release_notes]
  end

  def create_explicit_rollback_notes(run)
    validate_notes_text(@rollback_notes)
    artifact_name = "testflight-release-notes-#{@source_sha}"
    directory = File.join(@output_dir, artifact_name)
    FileUtils.mkdir_p(directory)
    release_notes_path = File.join(directory, RELEASE_NOTES_FILENAME)
    payload = {
      "schemaVersion" => RELEASE_NOTES_SCHEMA_VERSION,
      "sourceSha" => @source_sha,
      "nativeRunId" => run.fetch("id"),
      "nativeRunAttempt" => run.fetch("run_attempt"),
      "generatedAt" => Time.now.utc.iso8601,
      "notes" => @rollback_notes,
      "origin" => "explicitRollback"
    }
    File.write(release_notes_path, JSON.pretty_generate(payload) + "\n")
    [{ "id" => nil, "name" => artifact_name }, release_notes_path, @rollback_notes]
  end

  def select_release_note_artifact(run_id)
    expected_name = "testflight-release-notes-#{@source_sha}"
    artifacts = Array(@evidence.artifacts(run_id)["artifacts"])
    matching = artifacts.select { |artifact| artifact["name"] == expected_name }
    fail_with("missing release note artifact #{expected_name}") if matching.empty?
    fail_with("release note artifact #{expected_name} is ambiguous") unless matching.length == 1

    artifact = matching.first
    fail_with("release note artifact is expired") if artifact["expired"] == true
    integer_value(artifact, "id")
    artifact
  end

  def validate_release_notes(path, run)
    fail_with("missing release note artifact payload #{RELEASE_NOTES_FILENAME}") unless File.file?(path)
    payload = JSON.parse(File.read(path))
    fail_with("release note schema version is unsupported") unless payload["schemaVersion"] == RELEASE_NOTES_SCHEMA_VERSION
    fail_with("release note source SHA does not match selected source SHA") unless payload["sourceSha"] == @source_sha
    fail_with("release note Native run ID does not match selected run") unless payload["nativeRunId"] == run["id"]
    # A rerun of failed jobs keeps the note an earlier attempt wrote.
    unless (1..integer_value(run, "run_attempt")).include?(payload["nativeRunAttempt"])
      fail_with("release note Native run attempt is not one of the selected run's")
    end

    generated_at = parse_time(payload["generatedAt"], "release note generatedAt")
    run_created_at = parse_time(run["created_at"], "Native run created_at")
    run_updated_at = parse_time(run["updated_at"], "Native run updated_at")
    earliest = run_created_at - TIMESTAMP_TOLERANCE_SECONDS
    latest = run_updated_at + TIMESTAMP_TOLERANCE_SECONDS
    fail_with("release note timestamp is outside the selected Native run") unless generated_at.between?(earliest, latest)

    notes = payload["notes"]
    validate_notes_text(notes)
    notes.strip
  rescue JSON::ParserError => error
    raise CandidateVerificationError, "release note artifact payload is invalid JSON: #{error.message}"
  end

  def validate_notes_text(notes)
    fail_with("release notes must be a non-empty string") unless notes.is_a?(String) && !notes.strip.empty?
    fail_with("release notes exceed #{MAX_RELEASE_NOTES_LENGTH} characters") if notes.length > MAX_RELEASE_NOTES_LENGTH
    fail_with("release notes contain a null byte") if notes.include?("\0")
  end

  def parse_time(value, label)
    fail_with("#{label} is missing") unless value.is_a?(String)
    Time.iso8601(value)
  rescue ArgumentError
    raise CandidateVerificationError, "#{label} is not ISO 8601"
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
    end.parse!

    %i[source_sha repository].each do |key|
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
